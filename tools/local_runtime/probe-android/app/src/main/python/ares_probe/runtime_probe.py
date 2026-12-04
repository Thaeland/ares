"""On-device Android ARM64 CPython 3.14 Hermes mobile-runtime verification probe."""

from __future__ import annotations

import asyncio
import hashlib
import hmac
import http.server
import importlib
import json
import os
import platform
import secrets
import shutil
import socket
import socketserver
import sqlite3
import ssl
import sys
import tarfile
import tempfile
import threading
import time
import traceback
import urllib.error
import urllib.request
from pathlib import Path
from typing import Any

_SERVICE_LOCK = threading.Lock()
_SERVICE_STATE: dict[str, Any] = {}
_DASHBOARD_LOCK = threading.Lock()
_DASHBOARD_STATE: dict[str, Any] = {}


def ensure_hermes_source_on_path(source_dir: str) -> str:
    """Prepend real-filesystem Hermes source directory to sys.path (never Chaquopy zip)."""
    resolved = str(Path(source_dir).resolve())
    if resolved not in sys.path:
        sys.path.insert(0, resolved)
    return resolved


def extract_hermes_snapshot(archive_path: str, manifest_path: str, snapshot_root: str) -> str:
    """Verify SHA-256 of bundled Hermes tarball and extract onto the real Android filesystem."""
    archive = Path(archive_path)
    manifest = json.loads(Path(manifest_path).read_text(encoding="utf-8"))
    expected_sha = str(manifest["archive_sha256"])
    commit = str(manifest["commit"])

    h = hashlib.sha256()
    with archive.open("rb") as fh:
        for chunk in iter(lambda: fh.read(1024 * 1024), b""):
            h.update(chunk)
    actual_sha = h.hexdigest()
    if actual_sha != expected_sha:
        raise ValueError(f"Hermes snapshot SHA-256 mismatch: expected {expected_sha}, got {actual_sha}")

    dest = Path(snapshot_root) / commit / "source"
    marker = dest / ".verified_sha256"
    if marker.is_file() and marker.read_text(encoding="utf-8").strip() == expected_sha:
        ensure_hermes_source_on_path(str(dest))
        return json.dumps({
            "ok": True,
            "cached": True,
            "commit": commit,
            "source_dir": str(dest),
            "archive_sha256": actual_sha,
        })

    if dest.exists():
        shutil.rmtree(dest)
    dest.mkdir(parents=True, exist_ok=True)
    resolved_dest = dest.resolve()
    count = 0
    with tarfile.open(archive, "r:gz") as tf:
        for member in tf.getmembers():
            if member.name.startswith("/") or ".." in member.name.split("/"):
                raise ValueError(f"Unsafe member path: {member.name}")
            if member.issym() or member.islnk():
                raise ValueError(f"Symlink/hardlink disallowed in Hermes snapshot: {member.name}")
            if not member.isfile():
                continue
            out = (dest / member.name).resolve()
            if not out.is_relative_to(resolved_dest):
                raise ValueError(f"Member escaped snapshot dir: {member.name}")
            out.parent.mkdir(parents=True, exist_ok=True)
            src = tf.extractfile(member)
            if src is None:
                continue
            with src, out.open("wb") as dst:
                shutil.copyfileobj(src, dst)
            count += 1

    marker.write_text(expected_sha, encoding="utf-8")
    ensure_hermes_source_on_path(str(dest))
    return json.dumps({
        "ok": True,
        "cached": False,
        "commit": commit,
        "file_count": count,
        "source_dir": str(dest),
        "archive_sha256": actual_sha,
    })


def probe_interpreter() -> str:
    """Verify CPython 3.14, Android platform/ABI, sys.executable, and SQLite FTS5."""
    conn = sqlite3.connect(":memory:")
    try:
        conn.execute("CREATE VIRTUAL TABLE docs USING fts5(title, body)")
        conn.execute("INSERT INTO docs(title, body) VALUES (?, ?)", ("hermes", "android arm64 fts5 works"))
        row = conn.execute("SELECT title, body FROM docs WHERE docs MATCH 'arm64'").fetchone()
        fts5_ok = row == ("hermes", "android arm64 fts5 works")
        compile_opts = [r[0] for r in conn.execute("PRAGMA compile_options").fetchall()]
    finally:
        conn.close()

    exe = sys.executable
    exe_exists = bool(exe and os.path.exists(exe))
    exe_is_executable = bool(exe and os.access(exe, os.X_OK)) if exe_exists else False

    payload = {
        "python_version": sys.version,
        "version_info": list(sys.version_info[:3]),
        "sys_platform": sys.platform,
        "platform_machine": platform.machine(),
        "platform_release": platform.release(),
        "sys_executable": exe,
        "sys_executable_exists": exe_exists,
        "sys_executable_is_executable": exe_is_executable,
        "sqlite_version": sqlite3.sqlite_version,
        "sqlite_fts5_ok": fts5_ok,
        "sqlite_has_fts5_option": "ENABLE_FTS5" in compile_opts,
        "pid": os.getpid(),
    }
    return json.dumps(payload)


def probe_native_wheels() -> str:
    """Verify newly built Android ARM64 cp314 wheels (pydantic-core, jiter, psutil) + full mobile closure."""
    checks: dict[str, Any] = {}

    # 1. Newly cross-compiled Android ARM64 cp314 wheels
    import pydantic_core
    from pydantic_core import SchemaValidator, core_schema
    sv = SchemaValidator(core_schema.int_schema())
    checks["pydantic_core"] = {
        "ok": True,
        "version": pydantic_core.__version__,
        "validated_int": sv.validate_python("42"),
        "file": getattr(pydantic_core, "__file__", ""),
    }

    import pydantic
    from pydantic import BaseModel

    class _ProbeModel(BaseModel):
        name: str
        count: int

    inst = _ProbeModel.model_validate_json('{"name":"hermes-android","count":7}')
    checks["pydantic"] = {
        "ok": inst.name == "hermes-android" and inst.count == 7,
        "version": pydantic.__version__,
    }

    import jiter
    parsed = jiter.from_json(b'{"android":true,"n":314}')
    checks["jiter"] = {
        "ok": parsed == {"android": True, "n": 314},
        "version": jiter.__version__,
        "file": getattr(jiter, "__file__", ""),
    }

    import openai
    client = openai.OpenAI(api_key="probe-test-key", base_url="http://127.0.0.1:9/v1")
    checks["openai"] = {
        "ok": str(client.base_url).startswith("http://127.0.0.1:9"),
        "version": openai.__version__,
    }

    import psutil
    proc = psutil.Process(os.getpid())
    checks["psutil"] = {
        "ok": proc.pid == os.getpid() and bool(psutil.LINUX),
        "version": psutil.__version__,
        "pid": proc.pid,
        "linux_flag": bool(psutil.LINUX),
        "file": getattr(psutil, "__file__", ""),
    }

    import fastapi
    test_app = fastapi.FastAPI()
    checks["fastapi"] = {
        "ok": isinstance(test_app, fastapi.FastAPI),
        "version": fastapi.__version__,
    }

    # 2. Upstream PEP 738 android_24_arm64_v8a wheels
    import aiohttp
    checks["aiohttp"] = {"ok": True, "version": aiohttp.__version__, "file": getattr(aiohttp, "__file__", "")}

    import markupsafe
    escaped = str(markupsafe.escape("<script>x</script>"))
    checks["markupsafe"] = {
        "ok": escaped == "&lt;script&gt;x&lt;/script&gt;",
        "version": markupsafe.__version__,
        "escape_ok": escaped == "&lt;script&gt;x&lt;/script&gt;",
        "has_speedups": hasattr(markupsafe, "_speedups"),
    }

    # Verify excluded broken/GPL packages are NOT installed
    for excluded in ("resvg_py", "pillow_heif", "watchfiles", "httptools"):
        try:
            importlib.import_module(excluded)
            checks[f"excluded_{excluded}"] = {"excluded": False}
        except ModuleNotFoundError:
            checks[f"excluded_{excluded}"] = {"excluded": True}

    # Key pure-Python Hermes dependencies
    for mod_name in (
        "uvicorn",
        "starlette",
        "httpx",
        "requests",
        "websockets",
        "jinja2",
        "ruamel.yaml",
        "rich",
        "prompt_toolkit",
        "croniter",
        "snowballstemmer",
        "packaging",
        "markdown",
        "jwt",
        "truststore",
        "certifi",
        "multipart",
        "ptyprocess",
    ):
        m = importlib.import_module(mod_name)
        checks[mod_name] = {"ok": True, "version": getattr(m, "__version__", None)}

    return json.dumps({"ok": True, "checks": checks})


def probe_tls_and_random(source_dir: str, trusted_url: str = "https://pypi.org/simple/certifi/") -> str:
    """Verify secure randomness, Hermes agent.ssl_verify.install_truststore(), trusted HTTPS, and bad-cert rejection."""
    ensure_hermes_source_on_path(source_dir)
    rand_bytes = secrets.token_bytes(32)
    rand_hex = rand_bytes.hex()

    truststore_result: dict[str, Any] = {}
    try:
        from agent import ssl_verify
        installed = ssl_verify.install_truststore()
        truststore_result = {
            "imported": True,
            "install_truststore_returned": bool(installed),
            "source_file": getattr(ssl_verify, "__file__", ""),
        }
    except Exception as exc:
        truststore_result = {
            "imported": False,
            "error_type": type(exc).__name__,
            "error": str(exc),
        }

    default_https: dict[str, Any] = {}
    try:
        req = urllib.request.Request(trusted_url, method="HEAD", headers={"User-Agent": "ares-local-probe/0.2"})
        with urllib.request.urlopen(req, timeout=15) as resp:
            default_https = {"ok": True, "status": resp.status}
    except Exception as exc:
        default_https = {"ok": False, "error_type": type(exc).__name__, "error": str(exc)}

    import certifi
    import httpx

    httpx_certifi: dict[str, Any] = {}
    try:
        ctx = ssl.create_default_context(cafile=certifi.where())
        with httpx.Client(verify=ctx, timeout=15.0) as client:
            r = client.head(trusted_url, headers={"User-Agent": "ares-local-probe/0.2"})
            httpx_certifi = {"ok": True, "status": r.status_code, "certifi_path": certifi.where()}
    except Exception as exc:
        httpx_certifi = {"ok": False, "error_type": type(exc).__name__, "error": str(exc)}

    bad_cert_rejected = False
    bad_cert_error = ""
    untrusted_ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    untrusted_ctx.verify_mode = ssl.CERT_REQUIRED
    untrusted_ctx.check_hostname = True
    req = urllib.request.Request(trusted_url, method="HEAD")
    try:
        with urllib.request.urlopen(req, timeout=15, context=untrusted_ctx):
            bad_cert_rejected = False
    except urllib.error.URLError as exc:
        reason = exc.reason
        bad_cert_rejected = isinstance(reason, ssl.SSLCertVerificationError)
        bad_cert_error = f"{type(reason).__name__}: {reason}"
    except ssl.SSLCertVerificationError as exc:
        bad_cert_rejected = True
        bad_cert_error = f"{type(exc).__name__}: {exc}"

    return json.dumps({
        "random_bytes_len": len(rand_bytes),
        "random_non_zero": any(b != 0 for b in rand_bytes),
        "random_hex_len": len(rand_hex),
        "truststore": truststore_result,
        "default_https": default_https,
        "httpx_certifi": httpx_certifi,
        "bad_cert_rejected": bad_cert_rejected,
        "bad_cert_error": bad_cert_error,
    })


def probe_hermes_persistence(home_dir: str, source_dir: str) -> str:
    """Exercise REAL Hermes persistence_assembly SQLite + FTS5 loaded from REAL filesystem (no zip rglob workaround)."""
    ensure_hermes_source_on_path(source_dir)
    home = Path(home_dir)
    home.mkdir(parents=True, exist_ok=True)
    os.environ["HERMES_HOME"] = str(home)
    os.environ["HOME"] = str(home)

    import persistence_assembly
    import persistence.sqlite as _psq
    from persistence.core.identity import SessionId
    from persistence.conversation.messages import NewMessage
    from persistence.conversation.sessions import NewSession

    # Real filesystem extraction MUST make rglob("*.py") discover all repository modules natively!
    sqlite_file = Path(_psq.__file__)
    rglob_count = len(list(sqlite_file.parent.rglob("*.py")))

    sid = SessionId("android-real-fs-session-1")
    scope = persistence_assembly.profile_scope(home=home)
    with persistence_assembly.open_persistence(scope) as store:
        store.sessions.create(
            NewSession(
                session_id=sid,
                source="android-probe",
                model="deterministic-probe-only",
            )
        )
        store.messages.append(sid, NewMessage(role="user", content="Ping from real-filesystem Hermes on Android ARM64"))
        store.messages.append(sid, NewMessage(role="assistant", content="Pong persisted natively via rglob SQLiteStore"))

    persistence_assembly.close_all_stores()

    with persistence_assembly.open_persistence(scope) as reopened:
        rows = reopened.messages.read_transcript(sid)
        messages = [{"role": r.role, "content": r.content} for r in rows]
        db_location = str(persistence_assembly.store_location(scope))
        db_exists = Path(db_location).is_file()
        db_size = Path(db_location).stat().st_size if db_exists else 0

    persistence_assembly.close_all_stores()

    return json.dumps({
        "ok": True,
        "sqlite_module_file": str(sqlite_file),
        "sqlite_file_on_real_fs": sqlite_file.is_file(),
        "rglob_py_count": rglob_count,
        "db_location": db_location,
        "db_exists": db_exists,
        "db_size": db_size,
        "message_count": len(messages),
        "messages": messages,
    })


def probe_real_hermes_core_imports(home_dir: str, source_dir: str) -> str:
    """Import REAL run_agent.AIAgent, hermes_cli.web_server.app, local_models.router, and mobile_runtime."""
    ensure_hermes_source_on_path(source_dir)
    home = Path(home_dir)
    home.mkdir(parents=True, exist_ok=True)
    os.environ["HERMES_HOME"] = str(home)
    os.environ["HOME"] = str(home)

    targets = [
        ("run_agent", "AIAgent"),
        ("hermes_cli.web_server", "app"),
        ("hermes_cli.web_routers.local_models", "router"),
        ("hermes_platform.mobile_runtime", "mobile_runtime_profile"),
    ]
    results: dict[str, Any] = {}
    for mod_name, attr_name in targets:
        try:
            mod = importlib.import_module(mod_name)
            obj = getattr(mod, attr_name)
            mod_file = getattr(mod, "__file__", "")
            results[f"{mod_name}.{attr_name}"] = {
                "ok": True,
                "repr": repr(obj)[:200],
                "module_file": mod_file,
                "on_real_fs": bool(mod_file and Path(mod_file).is_file()),
            }
        except BaseException as exc:
            tb = traceback.format_exc()
            results[f"{mod_name}.{attr_name}"] = {
                "ok": False,
                "error_type": type(exc).__name__,
                "error_message": str(exc),
                "missing_module": getattr(exc, "name", None),
                "traceback_tail": tb.splitlines()[-15:],
            }

    from hermes_platform import mobile_runtime
    results["_meta"] = {
        "mobile_profile": mobile_runtime.mobile_runtime_profile(),
        "cryptography_in_sys_modules": "cryptography" in sys.modules,
        "cffi_in_sys_modules": "cffi" in sys.modules,
        "pydantic_core_loaded": "pydantic_core" in sys.modules,
        "jiter_loaded": "jiter" in sys.modules,
        "psutil_loaded": "psutil" in sys.modules,
    }
    return json.dumps(results)


class _DeterministicOpenAIHandler(http.server.BaseHTTPRequestHandler):
    """Deterministic local HTTP stub for transport/agent integration testing (NOT a local LLM)."""

    protocol_version = "HTTP/1.1"
    request_counter = 0
    counter_lock = threading.Lock()

    def log_message(self, format: str, *args: Any) -> None:
        return

    def _send_json(self, status: int, payload: dict[str, Any]) -> None:
        body = json.dumps(payload).encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self) -> None:
        if self.path.rstrip("/") in ("/v1/models", "/models"):
            self._send_json(200, {
                "object": "list",
                "data": [{"id": "deterministic-test-model", "object": "model", "owned_by": "ares-probe"}],
            })
            return
        self._send_json(200, {"status": "ok", "kind": "deterministic-test-inference-server"})

    def do_POST(self) -> None:
        length = int(self.headers.get("Content-Length", "0") or "0")
        raw = self.rfile.read(length) if length > 0 else b"{}"
        try:
            body = json.loads(raw.decode("utf-8"))
        except Exception:
            body = {}

        messages = body.get("messages") or []
        last_user = ""
        for msg in reversed(messages):
            if msg.get("role") == "user":
                content = msg.get("content", "")
                if isinstance(content, list):
                    content = " ".join(str(p.get("text", "")) for p in content if isinstance(p, dict))
                last_user = str(content)
                break

        with self.counter_lock:
            type(self).request_counter += 1
            call_num = type(self).request_counter

        reply_text = f"DETERMINISTIC_TEST_SERVER_ACK #{call_num}: {last_user[:120]}"
        model_id = str(body.get("model") or "deterministic-test-model")
        stream = bool(body.get("stream", False))
        created = int(time.time())
        cid = f"chatcmpl-probe-{call_num}"

        if stream:
            chunks = [
                {
                    "id": cid,
                    "object": "chat.completion.chunk",
                    "created": created,
                    "model": model_id,
                    "choices": [{"index": 0, "delta": {"role": "assistant", "content": reply_text}, "finish_reason": None}],
                },
                {
                    "id": cid,
                    "object": "chat.completion.chunk",
                    "created": created,
                    "model": model_id,
                    "choices": [{"index": 0, "delta": {}, "finish_reason": "stop"}],
                    "usage": {"prompt_tokens": 12, "completion_tokens": 8, "total_tokens": 20},
                },
            ]
            sse_payload = "".join(f"data: {json.dumps(c)}\n\n" for c in chunks) + "data: [DONE]\n\n"
            encoded = sse_payload.encode("utf-8")
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Cache-Control", "no-cache")
            self.send_header("Content-Length", str(len(encoded)))
            self.end_headers()
            self.wfile.write(encoded)
            self.wfile.flush()
            return

        self._send_json(200, {
            "id": cid,
            "object": "chat.completion",
            "created": created,
            "model": model_id,
            "choices": [{
                "index": 0,
                "message": {"role": "assistant", "content": reply_text},
                "finish_reason": "stop",
            }],
            "usage": {"prompt_tokens": 12, "completion_tokens": 8, "total_tokens": 20},
        })


class _ThreadedHTTPServer(socketserver.ThreadingMixIn, http.server.HTTPServer):
    daemon_threads = True
    allow_reuse_address = True


def start_hermes_dashboard_service(home_dir: str, source_dir: str) -> str:
    """Start REAL Hermes hermes_cli.web_server.app + app_lifespan in `:local_hermes_probe`."""
    with _DASHBOARD_LOCK:
        if _DASHBOARD_STATE.get("server") is not None:
            return json.dumps({
                "ok": True,
                "already_running": True,
                "port": _DASHBOARD_STATE["port"],
                "mock_llm_port": _DASHBOARD_STATE["mock_llm_port"],
                "token": _DASHBOARD_STATE["token"],
                "pid": os.getpid(),
            })

        try:
            ensure_hermes_source_on_path(source_dir)
            home = Path(home_dir)
            home.mkdir(parents=True, exist_ok=True)
            workspace = home / "workspace"
            workspace.mkdir(parents=True, exist_ok=True)

            # 1. Start deterministic local OpenAI-compatible test inference server on 127.0.0.1:0
            mock_httpd = _ThreadedHTTPServer(("127.0.0.1", 0), _DeterministicOpenAIHandler)
            mock_port = mock_httpd.server_address[1]
            mock_thread = threading.Thread(target=mock_httpd.serve_forever, name="probe-mock-llm", daemon=True)
            mock_thread.start()

            # 2. Configure isolated Hermes profile pointing at deterministic test server
            token = secrets.token_urlsafe(32)
            os.environ["HERMES_HOME"] = str(home)
            os.environ["HOME"] = str(home)
            os.environ["OPENAI_API_KEY"] = "deterministic-test-key"
            os.environ["HERMES_DASHBOARD_SESSION_TOKEN"] = token

            config_yaml = "\n".join([
                "model:",
                "  provider: custom",
                "  default: deterministic-test-model",
                f"  base_url: http://127.0.0.1:{mock_port}/v1",
                "terminal:",
                f"  cwd: {workspace}",
                "dashboard:",
                "  turn_isolation: false",
                "local_runtime:",
                "  enabled: false",
                "",
            ])
            (home / "config.yaml").write_text(config_yaml, encoding="utf-8")

            # 3. Import REAL Hermes dashboard FastAPI app & preserve real session-token auth
            import uvicorn
            import hermes_cli.web_server as web_server

            live_token = web_server._SESSION_TOKEN
            web_server.app.state.bound_host = "127.0.0.1"
            web_server.app.state.auth_required = False
            web_server.app.state.initial_profile = ""

            sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            sock.bind(("127.0.0.1", 0))
            sock.listen(32)
            port = sock.getsockname()[1]

            config = uvicorn.Config(
                web_server.app,
                host="127.0.0.1",
                port=port,
                lifespan="on",
                ws="websockets",
                http="h11",
                log_level="warning",
                log_config=None,
            )
            server = uvicorn.Server(config)
            started_evt = threading.Event()
            err_box: list[str] = []

            def _runner() -> None:
                async def _serve() -> None:
                    orig_startup = server.startup

                    async def _wrapped_startup(sockets=None):
                        await orig_startup(sockets=sockets)
                        started_evt.set()

                    server.startup = _wrapped_startup  # type: ignore[method-assign]
                    await server.serve(sockets=[sock])

                try:
                    asyncio.run(_serve())
                except BaseException as exc:
                    err_box.append(f"{type(exc).__name__}: {exc}\n{traceback.format_exc()}")
                    started_evt.set()
                finally:
                    try:
                        sock.close()
                    except OSError:
                        pass

            thread = threading.Thread(target=_runner, name="hermes-dashboard-uvicorn", daemon=True)
            thread.start()
            if not started_evt.wait(timeout=30.0):
                mock_httpd.shutdown()
                return json.dumps({"ok": False, "error": "Hermes dashboard lifespan startup timeout (30s)"})
            if err_box:
                mock_httpd.shutdown()
                return json.dumps({"ok": False, "error": err_box[0]})

            _DASHBOARD_STATE.update({
                "server": server,
                "thread": thread,
                "mock_httpd": mock_httpd,
                "mock_thread": mock_thread,
                "port": port,
                "mock_llm_port": mock_port,
                "token": live_token,
            })
            return json.dumps({
                "ok": True,
                "port": port,
                "mock_llm_port": mock_port,
                "token": live_token,
                "pid": os.getpid(),
                "web_server_file": getattr(web_server, "__file__", ""),
                "cryptography_in_sys_modules": "cryptography" in sys.modules,
                "cffi_in_sys_modules": "cffi" in sys.modules,
            })
        except BaseException as exc:
            return json.dumps({
                "ok": False,
                "error_type": type(exc).__name__,
                "error": str(exc),
                "traceback": traceback.format_exc(),
            })


def stop_hermes_dashboard_service() -> str:
    """Cooperatively stop the real Hermes dashboard server + deterministic test server."""
    with _DASHBOARD_LOCK:
        server = _DASHBOARD_STATE.get("server")
        thread = _DASHBOARD_STATE.get("thread")
        mock_httpd = _DASHBOARD_STATE.get("mock_httpd")
        if server is None:
            return json.dumps({"ok": True, "was_running": False, "pid": os.getpid()})
        t0 = time.monotonic()
        server.should_exit = True
        if thread is not None:
            thread.join(timeout=15.0)
        alive = bool(thread is not None and thread.is_alive())
        if mock_httpd is not None:
            try:
                mock_httpd.shutdown()
                mock_httpd.server_close()
            except Exception:
                pass
        elapsed_ms = int((time.monotonic() - t0) * 1000)
        crypto_loaded = "cryptography" in sys.modules
        cffi_loaded = "cffi" in sys.modules
        _DASHBOARD_STATE.clear()
        return json.dumps({
            "ok": not alive,
            "stopped_cleanly": not alive,
            "elapsed_ms": elapsed_ms,
            "pid": os.getpid(),
            "worker_cryptography_in_sys_modules": crypto_loaded,
            "worker_cffi_in_sys_modules": cffi_loaded,
        })


def probe_hermes_dashboard_ws_rpc_roundtrip(port: int, token: str, home_dir: str) -> str:
    """Exercise REAL Hermes dashboard authenticated HTTP + WS + JSON-RPC create/submit/persist/resume."""
    import httpx
    import websockets

    async def _run() -> dict[str, Any]:
        base = f"http://127.0.0.1:{port}"
        ws_base = f"ws://127.0.0.1:{port}"
        out: dict[str, Any] = {
            "transport_integration_only": True,
            "not_local_model_generation_proof": True,
        }

        # 1. HTTP authentication checks on real Hermes dashboard
        async with httpx.AsyncClient(timeout=15.0) as client:
            r_health = await client.get(f"{base}/api/health")
            r_unauth = await client.get(f"{base}/api/sessions")
            r_wrong = await client.get(f"{base}/api/sessions", headers={"Authorization": "Bearer wrong-token"})
            r_ok = await client.get(f"{base}/api/sessions", headers={"Authorization": f"Bearer {token}"})
            out["http"] = {
                "health_status": r_health.status_code,
                "unauth_sessions_status": r_unauth.status_code,
                "wrong_token_sessions_status": r_wrong.status_code,
                "valid_token_sessions_status": r_ok.status_code,
            }

        # 2. Unauthenticated WS /api/ws MUST be rejected
        unauth_ws_rejected = False
        unauth_ws_detail = ""
        try:
            async with websockets.connect(f"{ws_base}/api/ws", open_timeout=10) as ws_bad:
                try:
                    await asyncio.wait_for(ws_bad.recv(), timeout=5.0)
                    unauth_ws_rejected = False
                except Exception as close_exc:
                    unauth_ws_rejected = True
                    unauth_ws_detail = f"{type(close_exc).__name__}: {close_exc}"
        except Exception as exc:
            unauth_ws_rejected = True
            unauth_ws_detail = f"{type(exc).__name__}: {exc}"
        out["unauth_ws_rejected"] = unauth_ws_rejected
        out["unauth_ws_detail"] = unauth_ws_detail

        async def _rpc(ws, req_id: int, method: str, params: dict[str, Any], *, timeout: float = 45.0):
            await ws.send(json.dumps({"id": req_id, "method": method, "params": params}))
            events: list[dict[str, Any]] = []
            deadline = time.monotonic() + timeout
            while time.monotonic() < deadline:
                raw = await asyncio.wait_for(ws.recv(), timeout=max(0.5, deadline - time.monotonic()))
                frame = json.loads(raw)
                if frame.get("id") == req_id:
                    return frame, events
                events.append(frame)
            raise TimeoutError(f"RPC {method} (id={req_id}) timed out")

        # 3. Authenticated WS #1: gateway.ready -> cli.exec blocked -> session.create -> prompt.submit
        def _extract_event(frame: dict[str, Any]) -> tuple[str, dict[str, Any]]:
            # Hermes tui_gateway WS wire format:
            # {"jsonrpc": "2.0", "method": "event", "params": {"type": "...", "payload": {...}}}
            if frame.get("method") == "event" and isinstance(frame.get("params"), dict):
                p = frame["params"]
                ev_type = str(p.get("type") or "")
                payload = p.get("payload") if isinstance(p.get("payload"), dict) else p
                return ev_type, payload
            ev_type = str(frame.get("event") or frame.get("type") or frame.get("method") or "")
            payload = frame.get("data") or frame.get("params") or {}
            return ev_type, (payload if isinstance(payload, dict) else {})

        async with websockets.connect(f"{ws_base}/api/ws?token={token}", open_timeout=15) as ws1:
            ready_frame = json.loads(await asyncio.wait_for(ws1.recv(), timeout=15.0))
            ready_type, _ = _extract_event(ready_frame)
            out["ws_ready_event"] = ready_type

            # Verify mobile seam blocks cli.exec rather than invoking app_process64
            cli_resp, _ = await _rpc(ws1, 1, "cli.exec", {"argv": ["--version"]}, timeout=15.0)
            out["cli_exec_result"] = cli_resp.get("result") or cli_resp.get("error")

            # Create real Hermes session
            create_resp, _ = await _rpc(ws1, 2, "session.create", {"source": "android-probe"}, timeout=30.0)
            if "error" in create_resp:
                raise RuntimeError(f"session.create failed: {create_resp}")
            create_res = create_resp["result"]
            session_id = create_res["session_id"]
            stored_session_id = create_res.get("stored_session_id") or session_id
            out["created_session_id"] = session_id
            out["stored_session_id"] = stored_session_id

            # Submit prompt to real AIAgent backed by deterministic test inference server
            prompt_text = "Verify real Hermes dashboard session on Android ARM64"
            submit_resp, pre_events = await _rpc(
                ws1,
                3,
                "prompt.submit",
                {"session_id": session_id, "text": prompt_text},
                timeout=45.0,
            )
            if "error" in submit_resp:
                raise RuntimeError(f"prompt.submit failed: {submit_resp}")

            # Drain events until turn completion / idle (bounded timeout)
            collected_events = list(pre_events)
            assistant_chunks: list[str] = []
            turn_done = False

            def _scan_event(ev_obj: dict[str, Any]) -> bool:
                ev_name, payload = _extract_event(ev_obj)
                for k in ("delta", "text", "content", "final_response", "response"):
                    v = payload.get(k)
                    if isinstance(v, str) and v:
                        assistant_chunks.append(v)
                if ev_name in ("turn.complete", "turn.done", "prompt.complete", "message.complete", "turn.error"):
                    return True
                if ev_name == "session.status" and payload.get("status") == "idle" and assistant_chunks:
                    return True
                return False

            for ev in collected_events:
                if _scan_event(ev):
                    turn_done = True
                    break

            deadline = time.monotonic() + 45.0
            while time.monotonic() < deadline and not turn_done:
                try:
                    raw = await asyncio.wait_for(ws1.recv(), timeout=3.0)
                except asyncio.TimeoutError:
                    if any("DETERMINISTIC_TEST_SERVER_ACK" in c for c in assistant_chunks):
                        break
                    continue
                ev = json.loads(raw)
                collected_events.append(ev)
                if _scan_event(ev):
                    turn_done = True
                    break

            out["turn_events_seen"] = [_extract_event(e)[0] for e in collected_events[:40]]
            out["assistant_preview"] = "".join(assistant_chunks)[:300]

            # Save / close session cleanly so transcript is guaranteed flushed to SQLite state.db
            save_resp, _ = await _rpc(ws1, 4, "session.save", {"session_id": session_id}, timeout=15.0)
            out["save_ok"] = "error" not in save_resp
            close_resp, _ = await _rpc(ws1, 5, "session.close", {"session_id": session_id}, timeout=15.0)
            out["close_ok"] = "error" not in close_resp

        # 4. Authenticated WS #2 (fresh connection): session.list + session.resume from SQLite state.db
        async with websockets.connect(f"{ws_base}/api/ws?token={token}", open_timeout=15) as ws2:
            _ = json.loads(await asyncio.wait_for(ws2.recv(), timeout=15.0))
            list_resp, _ = await _rpc(ws2, 10, "session.list", {"limit": 20}, timeout=15.0)
            sessions_list = (list_resp.get("result") or {}).get("sessions") or []
            out["listed_session_count"] = len(sessions_list)
            listed_ids = [s.get("id") or s.get("session_id") for s in sessions_list if isinstance(s, dict)]
            out["listed_session_ids"] = listed_ids[:10]

            resume_target = stored_session_id if stored_session_id in listed_ids else (listed_ids[0] if listed_ids else session_id)
            resume_resp, _ = await _rpc(
                ws2,
                11,
                "session.resume",
                {"session_id": resume_target, "source": "android-probe"},
                timeout=30.0,
            )
            if "error" in resume_resp:
                raise RuntimeError(f"session.resume failed: {resume_resp}")
            resume_res = resume_resp["result"]
            msgs = resume_res.get("messages") or []
            out["resumed_session_id"] = resume_res.get("session_id")
            out["resumed_message_count"] = resume_res.get("message_count", len(msgs))
            out["resumed_messages"] = [
                {"role": m.get("role"), "text": str(m.get("text") if m.get("text") is not None else (m.get("content") or ""))[:200]}
                for m in msgs
                if isinstance(m, dict)
            ]

        state_db = Path(home_dir) / "state.db"
        out["state_db_exists"] = state_db.is_file()
        out["state_db_bytes"] = state_db.stat().st_size if state_db.is_file() else 0
        out["ok"] = True
        return out

    try:
        res = asyncio.run(_run())
        return json.dumps(res)
    except BaseException as exc:
        return json.dumps({
            "ok": False,
            "error_type": type(exc).__name__,
            "error": str(exc),
            "traceback": traceback.format_exc(),
        })


def start_loopback_uvicorn_service() -> str:
    """Minimal baseline substrate proof inside `:local_hermes_probe`."""
    import uvicorn
    from starlette.applications import Starlette
    from starlette.requests import Request
    from starlette.responses import JSONResponse
    from starlette.routing import Route

    with _SERVICE_LOCK:
        if _SERVICE_STATE.get("server") is not None:
            return json.dumps({
                "ok": True,
                "already_running": True,
                "port": _SERVICE_STATE["port"],
                "token": _SERVICE_STATE["token"],
                "pid": os.getpid(),
            })

        token = secrets.token_urlsafe(32)

        async def health(request: Request) -> JSONResponse:
            return JSONResponse({"status": "ok", "substrate": "starlette-uvicorn-probe"})

        async def protected(request: Request) -> JSONResponse:
            auth = request.headers.get("authorization", "")
            if not hmac.compare_digest(auth.encode("utf-8"), f"Bearer {token}".encode("utf-8")):
                return JSONResponse({"detail": "Unauthorized"}, status_code=401)
            return JSONResponse({"authenticated": True, "pid": os.getpid(), "python": sys.version_info[:3]})

        app = Starlette(routes=[
            Route("/api/health", health, methods=["GET"]),
            Route("/api/protected", protected, methods=["GET"]),
        ])

        sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        sock.bind(("127.0.0.1", 0))
        sock.listen(16)
        port = sock.getsockname()[1]

        config = uvicorn.Config(app, host="127.0.0.1", port=port, log_level="warning", log_config=None)
        server = uvicorn.Server(config)
        started_evt = threading.Event()
        err_box: list[str] = []

        def _runner() -> None:
            async def _serve() -> None:
                orig_startup = server.startup

                async def _wrapped_startup(sockets=None):
                    await orig_startup(sockets=sockets)
                    started_evt.set()

                server.startup = _wrapped_startup  # type: ignore[method-assign]
                await server.serve(sockets=[sock])

            try:
                asyncio.run(_serve())
            except Exception as exc:
                err_box.append(f"{type(exc).__name__}: {exc}")
                started_evt.set()
            finally:
                try:
                    sock.close()
                except OSError:
                    pass

        thread = threading.Thread(target=_runner, name="probe-uvicorn", daemon=True)
        thread.start()
        if not started_evt.wait(timeout=10.0):
            return json.dumps({"ok": False, "error": "uvicorn startup timeout"})
        if err_box:
            return json.dumps({"ok": False, "error": err_box[0]})

        _SERVICE_STATE.update({
            "server": server,
            "thread": thread,
            "port": port,
            "token": token,
        })
        return json.dumps({"ok": True, "port": port, "token": token, "pid": os.getpid()})


def stop_loopback_uvicorn_service() -> str:
    """Cooperatively stop the baseline uvicorn substrate server."""
    with _SERVICE_LOCK:
        server = _SERVICE_STATE.get("server")
        thread = _SERVICE_STATE.get("thread")
        if server is None:
            return json.dumps({"ok": True, "was_running": False, "pid": os.getpid()})
        t0 = time.monotonic()
        server.should_exit = True
        if thread is not None:
            thread.join(timeout=5.0)
        alive = bool(thread is not None and thread.is_alive())
        elapsed_ms = int((time.monotonic() - t0) * 1000)
        _SERVICE_STATE.clear()
        return json.dumps({"ok": not alive, "stopped_cleanly": not alive, "elapsed_ms": elapsed_ms, "pid": os.getpid()})


# ---------------------------------------------------------------------------
# A6: Offline Hermes + Real Embedded llama.cpp JNI (Qwen3-0.6B-Q8_0) Proof
# ---------------------------------------------------------------------------

_OFFLINE_LOCK = threading.Lock()
_OFFLINE_STATE: dict[str, Any] = {}
_OFFLINE_GUARD_INSTALLED = False
_OFFLINE_BLOCKED_ATTEMPTS: list[str] = []
_OFFLINE_BLOCKED_LOCK = threading.Lock()


def _is_loopback_host(host: Any) -> bool:
    if host is None:
        return True
    s = str(host).strip().lower()
    if s in ("", "127.0.0.1", "::1", "localhost"):
        return True
    if s.startswith("127."):
        return True
    return False


def install_offline_network_guard() -> dict[str, Any]:
    """Deny any non-loopback TCP/UDP/DNS network attempts inside this worker process.

    Does NOT alter global emulator networking or other apps; enforces offline-only
    isolation strictly inside `:local_hermes_probe`.
    """
    global _OFFLINE_GUARD_INSTALLED
    if _OFFLINE_GUARD_INSTALLED:
        return {"installed": True, "already_installed": True}

    orig_getaddrinfo = socket.getaddrinfo
    orig_create_connection = socket.create_connection
    orig_connect = socket.socket.connect
    orig_connect_ex = socket.socket.connect_ex

    def _record_block(op: str, target: Any) -> None:
        with _OFFLINE_BLOCKED_LOCK:
            _OFFLINE_BLOCKED_ATTEMPTS.append(f"{op}:{target}")

    def _guarded_getaddrinfo(host, port, family=0, type=0, proto=0, flags=0):
        if not _is_loopback_host(host):
            _record_block("getaddrinfo", f"{host}:{port}")
            raise OSError(f"OFFLINE_GUARD_BLOCKED: external DNS lookup denied for {host!r}")
        return orig_getaddrinfo(host, port, family, type, proto, flags)

    def _guarded_create_connection(address, *args, **kwargs):
        host = address[0] if isinstance(address, tuple) and address else address
        if not _is_loopback_host(host):
            _record_block("create_connection", f"{address}")
            raise OSError(f"OFFLINE_GUARD_BLOCKED: external connection denied for {address!r}")
        return orig_create_connection(address, *args, **kwargs)

    def _guarded_connect(self_sock, address):
        if self_sock.family in (socket.AF_INET, socket.AF_INET6) and isinstance(address, tuple) and address:
            if not _is_loopback_host(address[0]):
                _record_block("connect", f"{address}")
                raise OSError(f"OFFLINE_GUARD_BLOCKED: external socket.connect denied for {address!r}")
        return orig_connect(self_sock, address)

    def _guarded_connect_ex(self_sock, address):
        if self_sock.family in (socket.AF_INET, socket.AF_INET6) and isinstance(address, tuple) and address:
            if not _is_loopback_host(address[0]):
                _record_block("connect_ex", f"{address}")
                raise OSError(f"OFFLINE_GUARD_BLOCKED: external socket.connect_ex denied for {address!r}")
        return orig_connect_ex(self_sock, address)

    socket.getaddrinfo = _guarded_getaddrinfo  # type: ignore[assignment]
    socket.create_connection = _guarded_create_connection  # type: ignore[assignment]
    socket.socket.connect = _guarded_connect  # type: ignore[method-assign]
    socket.socket.connect_ex = _guarded_connect_ex  # type: ignore[method-assign]
    _OFFLINE_GUARD_INSTALLED = True

    # Self-test the guard against a non-loopback address and clear only the self-test record.
    guard_selftest_blocked = False
    try:
        socket.create_connection(("1.1.1.1", 443), timeout=1.0)
    except OSError as exc:
        guard_selftest_blocked = "OFFLINE_GUARD_BLOCKED" in str(exc)
    with _OFFLINE_BLOCKED_LOCK:
        _OFFLINE_BLOCKED_ATTEMPTS.clear()

    return {"installed": True, "selftest_blocked_external": guard_selftest_blocked}


def read_proc_memory_kb() -> dict[str, int]:
    """Read actual Linux /proc/self/status RSS/HWM and /proc/meminfo MemAvailable in KiB."""
    out: dict[str, int] = {}
    try:
        for line in Path("/proc/self/status").read_text(encoding="utf-8").splitlines():
            for key in ("VmRSS:", "VmHWM:", "VmSize:", "RssAnon:", "RssFile:"):
                if line.startswith(key):
                    parts = line.split()
                    if len(parts) >= 2 and parts[1].isdigit():
                        out[key[:-1]] = int(parts[1])
    except OSError:
        pass
    try:
        for line in Path("/proc/meminfo").read_text(encoding="utf-8").splitlines():
            if line.startswith("MemAvailable:"):
                parts = line.split()
                if len(parts) >= 2 and parts[1].isdigit():
                    out["MemAvailable"] = int(parts[1])
                break
    except OSError:
        pass
    return out


def start_hermes_offline_llama_service(
    home_dir: str,
    source_dir: str,
    model_path: str,
    n_ctx: int = 4096,
    n_threads: int = 2,
) -> str:
    """Start REAL Hermes dashboard backed by REAL embedded llama.cpp JNI (Qwen3) under offline guard."""
    from ares_probe.local_llama_server import JniLlamaBackend, LocalLlamaHttpServer

    with _OFFLINE_LOCK:
        if _OFFLINE_STATE.get("server") is not None:
            return json.dumps({
                "ok": True,
                "already_running": True,
                "pid": os.getpid(),
                "port": _OFFLINE_STATE["port"],
                "token": _OFFLINE_STATE["token"],
                "llama_port": _OFFLINE_STATE["llama_port"],
                "llama_token": _OFFLINE_STATE["llama_token"],
            })

        try:
            guard_info = install_offline_network_guard()
            ensure_hermes_source_on_path(source_dir)
            mem_before_load = read_proc_memory_kb()

            # 1. Load genuine Qwen3 GGUF via JNI inside this worker process (NO fake server!).
            backend = JniLlamaBackend()
            backend.init()
            model_info = backend.load_model(
                model_path,
                n_ctx=int(n_ctx),
                n_batch=256,
                n_threads=int(n_threads),
            )
            if not model_info.get("ok") or not model_info.get("loaded"):
                return json.dumps({"ok": False, "error": f"JNI loadModel failed: {model_info}"})
            mem_after_load = read_proc_memory_kb()

            # 2. Start authenticated OpenAI-compatible loopback HTTP server backed by JNI.
            llama_srv = LocalLlamaHttpServer(
                backend,
                model_id="qwen3-0.6b-q8_0",
                default_max_tokens=96,
                max_tokens_cap=160,
                min_output_reserve=64,
                default_enable_thinking=False,
            )
            llama_port = llama_srv.start()

            # 3. Configure isolated Hermes profile with EXPLICIT mobile text-only local profile
            # (platform_toolsets.cli: [] — zero silent truncation, zero cloud fallback!).
            home = Path(home_dir)
            home.mkdir(parents=True, exist_ok=True)
            workspace = home / "workspace"
            workspace.mkdir(parents=True, exist_ok=True)

            hermes_token = secrets.token_urlsafe(32)
            local_base_url = f"http://127.0.0.1:{llama_port}/v1"
            os.environ["HERMES_HOME"] = str(home)
            os.environ["HOME"] = str(home)
            os.environ["OPENAI_BASE_URL"] = local_base_url
            os.environ["OPENAI_API_KEY"] = llama_srv.token
            os.environ["HERMES_DASHBOARD_SESSION_TOKEN"] = hermes_token

            config_yaml = "\n".join([
                "model:",
                "  provider: custom",
                "  default: qwen3-0.6b-q8_0",
                f"  base_url: {local_base_url}",
                "platform_toolsets:",
                "  cli: []",
                "terminal:",
                f"  cwd: {workspace}",
                "dashboard:",
                "  turn_isolation: false",
                "local_runtime:",
                "  enabled: false",
                "",
            ])
            (home / "config.yaml").write_text(config_yaml, encoding="utf-8")

            # 4. Boot REAL Hermes dashboard FastAPI app + real app_lifespan.
            import uvicorn
            import hermes_cli.web_server as web_server

            live_token = web_server._SESSION_TOKEN
            web_server.app.state.bound_host = "127.0.0.1"
            web_server.app.state.auth_required = False
            web_server.app.state.initial_profile = ""

            sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            sock.bind(("127.0.0.1", 0))
            sock.listen(32)
            hermes_port = sock.getsockname()[1]

            config = uvicorn.Config(
                web_server.app,
                host="127.0.0.1",
                port=hermes_port,
                lifespan="on",
                ws="websockets",
                http="h11",
                log_level="warning",
                log_config=None,
            )
            server = uvicorn.Server(config)
            started_evt = threading.Event()
            err_box: list[str] = []

            def _runner() -> None:
                async def _serve() -> None:
                    orig_startup = server.startup

                    async def _wrapped_startup(sockets=None):
                        await orig_startup(sockets=sockets)
                        started_evt.set()

                    server.startup = _wrapped_startup  # type: ignore[method-assign]
                    await server.serve(sockets=[sock])

                try:
                    asyncio.run(_serve())
                except BaseException as exc:
                    err_box.append(f"{type(exc).__name__}: {exc}\n{traceback.format_exc()}")
                    started_evt.set()
                finally:
                    try:
                        sock.close()
                    except OSError:
                        pass

            thread = threading.Thread(target=_runner, name="hermes-offline-uvicorn", daemon=True)
            thread.start()
            if not started_evt.wait(timeout=45.0):
                llama_srv.stop()
                backend.unload()
                return json.dumps({"ok": False, "error": "Hermes offline dashboard lifespan startup timeout"})
            if err_box:
                llama_srv.stop()
                backend.unload()
                return json.dumps({"ok": False, "error": err_box[0]})

            mem_after_hermes = read_proc_memory_kb()
            with _OFFLINE_BLOCKED_LOCK:
                blocked_now = list(_OFFLINE_BLOCKED_ATTEMPTS)

            _OFFLINE_STATE.update({
                "server": server,
                "thread": thread,
                "backend": backend,
                "llama_srv": llama_srv,
                "port": hermes_port,
                "token": live_token,
                "llama_port": llama_port,
                "llama_token": llama_srv.token,
            })
            return json.dumps({
                "ok": True,
                "pid": os.getpid(),
                "port": hermes_port,
                "token": live_token,
                "llama_port": llama_port,
                "llama_token": llama_srv.token,
                "model_info": model_info,
                "offline_guard": guard_info,
                "blocked_external_attempts": blocked_now,
                "mem_kb_before_load": mem_before_load,
                "mem_kb_after_load": mem_after_load,
                "mem_kb_after_hermes": mem_after_hermes,
                "web_server_file": getattr(web_server, "__file__", ""),
            })
        except BaseException as exc:
            return json.dumps({
                "ok": False,
                "error_type": type(exc).__name__,
                "error": str(exc),
                "traceback": traceback.format_exc(),
            })


def get_hermes_offline_llama_telemetry() -> str:
    with _OFFLINE_LOCK:
        llama_srv = _OFFLINE_STATE.get("llama_srv")
        backend = _OFFLINE_STATE.get("backend")
        telemetry = llama_srv.snapshot_telemetry() if llama_srv is not None else []
        model_info = backend.model_info() if backend is not None else {"loaded": False}
    with _OFFLINE_BLOCKED_LOCK:
        blocked = list(_OFFLINE_BLOCKED_ATTEMPTS)
    return json.dumps({
        "ok": True,
        "pid": os.getpid(),
        "telemetry": telemetry,
        "model_info": model_info,
        "blocked_external_attempts": blocked,
        "mem_kb": read_proc_memory_kb(),
    })


def probe_llama_unload_reload_in_worker(model_path: str, n_ctx: int = 4096, n_threads: int = 2) -> str:
    """Exercise JNI unload and reload cleanly inside the live offline worker."""
    with _OFFLINE_LOCK:
        backend = _OFFLINE_STATE.get("backend")
        if backend is None:
            return json.dumps({"ok": False, "error": "backend not initialized"})
        unloaded = backend.unload()
        mem_unloaded = read_proc_memory_kb()
        reloaded = backend.load_model(model_path, n_ctx=int(n_ctx), n_batch=256, n_threads=int(n_threads))
        mem_reloaded = read_proc_memory_kb()
        return json.dumps({
            "ok": (not unloaded.get("loaded", True)) and bool(reloaded.get("loaded", False)),
            "unloaded_info": unloaded,
            "reloaded_info": reloaded,
            "mem_kb_unloaded": mem_unloaded,
            "mem_kb_reloaded": mem_reloaded,
        })


def stop_hermes_offline_llama_service() -> str:
    """Cooperatively stop Hermes dashboard, local llama HTTP server, and unload JNI model."""
    with _OFFLINE_LOCK:
        server = _OFFLINE_STATE.get("server")
        thread = _OFFLINE_STATE.get("thread")
        llama_srv = _OFFLINE_STATE.get("llama_srv")
        backend = _OFFLINE_STATE.get("backend")
        if server is None:
            return json.dumps({"ok": True, "was_running": False, "pid": os.getpid()})

        t0 = time.monotonic()
        telemetry = llama_srv.snapshot_telemetry() if llama_srv is not None else []
        server.should_exit = True
        if thread is not None:
            thread.join(timeout=20.0)
        alive = bool(thread is not None and thread.is_alive())
        if llama_srv is not None:
            llama_srv.stop()
        if backend is not None:
            try:
                backend.unload()
            except Exception:
                pass
        elapsed_ms = int((time.monotonic() - t0) * 1000)
        mem_after = read_proc_memory_kb()
        _OFFLINE_STATE.clear()
        with _OFFLINE_BLOCKED_LOCK:
            blocked = list(_OFFLINE_BLOCKED_ATTEMPTS)
        return json.dumps({
            "ok": not alive,
            "stopped_cleanly": not alive,
            "elapsed_ms": elapsed_ms,
            "pid": os.getpid(),
            "telemetry": telemetry,
            "blocked_external_attempts": blocked,
            "mem_kb_after_stop": mem_after,
        })


def _extract_ws_event(frame: dict[str, Any]) -> tuple[str, dict[str, Any]]:
    if frame.get("method") == "event" and isinstance(frame.get("params"), dict):
        p = frame["params"]
        ev_type = str(p.get("type") or "")
        payload = p.get("payload") if isinstance(p.get("payload"), dict) else p
        return ev_type, payload
    ev_type = str(frame.get("event") or frame.get("type") or frame.get("method") or "")
    payload = frame.get("data") or frame.get("params") or {}
    return ev_type, (payload if isinstance(payload, dict) else {})


async def _ws_rpc(ws, req_id: int, method: str, params: dict[str, Any], *, timeout: float = 60.0):
    await ws.send(json.dumps({"id": req_id, "method": method, "params": params}))
    events: list[dict[str, Any]] = []
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        raw = await asyncio.wait_for(ws.recv(), timeout=max(0.5, deadline - time.monotonic()))
        frame = json.loads(raw)
        if frame.get("id") == req_id:
            return frame, events
        events.append(frame)
    raise TimeoutError(f"RPC {method} (id={req_id}) timed out")


async def _drain_hermes_turn(ws, pre_events: list[dict[str, Any]], *, timeout: float = 180.0) -> dict[str, Any]:
    collected = list(pre_events)
    delta_chunks: list[str] = []
    final_text = ""
    turn_error = ""
    done = False

    def _inspect(ev_obj: dict[str, Any]) -> bool:
        nonlocal final_text, turn_error
        ev_name, payload = _extract_ws_event(ev_obj)
        if ev_name == "message.delta":
            for k in ("delta", "text", "content"):
                v = payload.get(k)
                if isinstance(v, str) and v:
                    delta_chunks.append(v)
                    break
        elif ev_name in ("message.complete", "turn.complete", "turn.done", "prompt.complete"):
            for k in ("content", "text", "final_response", "response"):
                v = payload.get(k)
                if isinstance(v, str) and v:
                    final_text = v
                    break
            return True
        elif ev_name == "turn.error":
            turn_error = str(payload.get("error") or payload.get("message") or payload)
            return True
        return False

    for ev in collected:
        if _inspect(ev):
            done = True
            break

    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline and not done:
        try:
            raw = await asyncio.wait_for(ws.recv(), timeout=5.0)
        except asyncio.TimeoutError:
            continue
        ev = json.loads(raw)
        collected.append(ev)
        if _inspect(ev):
            done = True
            break

    streamed_text = "".join(delta_chunks)
    effective_text = final_text or streamed_text
    return {
        "done": done,
        "turn_error": turn_error,
        "events_seen": [_extract_ws_event(e)[0] for e in collected[:60]],
        "delta_event_count": len(delta_chunks),
        "streamed_text": streamed_text[:600],
        "final_text": effective_text[:600],
    }


def probe_offline_hermes_phase1(
    hermes_port: int,
    hermes_token: str,
    llama_port: int,
    llama_token: str,
    home_dir: str,
) -> str:
    """Phase 1 of A6: auth/guard checks, overlap rejection, stream cancel, and real Qwen3 Hermes turn #1."""
    import httpx
    import websockets

    async def _run() -> dict[str, Any]:
        h_base = f"http://127.0.0.1:{hermes_port}"
        h_ws_base = f"ws://127.0.0.1:{hermes_port}"
        l_base = f"http://127.0.0.1:{llama_port}"
        out: dict[str, Any] = {}

        # 1. Local llama.cpp HTTP auth checks (strict Bearer-only, reject query-string tokens!)
        async with httpx.AsyncClient(timeout=20.0) as client:
            l_unauth = await client.get(f"{l_base}/v1/models")
            l_wrong = await client.get(f"{l_base}/v1/models", headers={"Authorization": "Bearer wrong-token"})
            l_query = await client.get(f"{l_base}/v1/models?token={llama_token}")
            l_ok = await client.get(f"{l_base}/v1/models", headers={"Authorization": f"Bearer {llama_token}"})
            l_chat_wrong = await client.post(
                f"{l_base}/v1/chat/completions",
                headers={"Authorization": "Bearer wrong-token"},
                json={"model": "qwen3-0.6b-q8_0", "messages": [{"role": "user", "content": "hi"}]},
            )
            out["llama_http_auth"] = {
                "unauth_models_status": l_unauth.status_code,
                "wrong_token_models_status": l_wrong.status_code,
                "query_token_models_status": l_query.status_code,
                "valid_token_models_status": l_ok.status_code,
                "wrong_token_chat_status": l_chat_wrong.status_code,
                "models_body": l_ok.json() if l_ok.status_code == 200 else {},
            }

            # 2. Hermes dashboard HTTP auth checks
            h_health = await client.get(f"{h_base}/api/health")
            h_unauth = await client.get(f"{h_base}/api/sessions")
            h_wrong = await client.get(f"{h_base}/api/sessions", headers={"Authorization": "Bearer wrong-token"})
            h_ok = await client.get(f"{h_base}/api/sessions", headers={"Authorization": f"Bearer {hermes_token}"})
            out["hermes_http_auth"] = {
                "health_status": h_health.status_code,
                "unauth_sessions_status": h_unauth.status_code,
                "wrong_token_sessions_status": h_wrong.status_code,
                "valid_token_sessions_status": h_ok.status_code,
            }

        # 3. Direct streaming cancellation + overlapping-request 409 check on JNI-backed server
        async with httpx.AsyncClient(timeout=120.0) as client:
            overlap_status = 0
            overlap_body = ""
            cancel_chunks = 0
            async with client.stream(
                "POST",
                f"{l_base}/v1/chat/completions",
                headers={"Authorization": f"Bearer {llama_token}"},
                json={
                    "model": "qwen3-0.6b-q8_0",
                    "stream": True,
                    "max_tokens": 96,
                    "temperature": 0.2,
                    "messages": [{"role": "user", "content": "Count from 1 to 40 separated by commas."}],
                },
            ) as stream_resp:
                async for line in stream_resp.aiter_lines():
                    if not line.startswith("data: ") or line == "data: [DONE]":
                        continue
                    chunk = json.loads(line[6:])
                    delta_text = ((chunk.get("choices") or [{}])[0].get("delta") or {}).get("content") or ""
                    if delta_text:
                        cancel_chunks += 1
                        if cancel_chunks == 1:
                            # While stream #1 is actively generating, issue overlapping call #2 -> must 409 busy!
                            r_overlap = await client.post(
                                f"{l_base}/v1/chat/completions",
                                headers={"Authorization": f"Bearer {llama_token}"},
                                json={
                                    "model": "qwen3-0.6b-q8_0",
                                    "stream": False,
                                    "max_tokens": 16,
                                    "messages": [{"role": "user", "content": "overlapping"}],
                                },
                            )
                            overlap_status = r_overlap.status_code
                            overlap_body = r_overlap.text[:300]
                        if cancel_chunks >= 3:
                            # Close stream early to trigger HTTP/JNI cancellation!
                            break
            # Brief settle so server finishes cancel + endGeneration before Hermes turn
            await asyncio.sleep(1.5)
            out["overlap_and_cancel"] = {
                "overlap_status": overlap_status,
                "overlap_body": overlap_body,
                "chunks_before_cancel": cancel_chunks,
            }

        # 4. Hermes WS auth rejection (unauth + wrong token) & embedded mobile /api/pty refusal (4403)
        unauth_ws_rejected = False
        try:
            async with websockets.connect(f"{h_ws_base}/api/ws", open_timeout=10) as ws_bad:
                await asyncio.wait_for(ws_bad.recv(), timeout=5.0)
        except Exception:
            unauth_ws_rejected = True

        wrong_ws_rejected = False
        try:
            async with websockets.connect(f"{h_ws_base}/api/ws?token=wrong-token", open_timeout=10) as ws_wrong:
                await asyncio.wait_for(ws_wrong.recv(), timeout=5.0)
        except Exception:
            wrong_ws_rejected = True

        pty_blocked_code = 0
        pty_blocked_reason = ""
        try:
            async with websockets.connect(f"{h_ws_base}/api/pty?token={hermes_token}", open_timeout=10) as ws_pty:
                await asyncio.wait_for(ws_pty.recv(), timeout=5.0)
        except Exception as exc:
            rcvd = getattr(exc, "rcvd", None)
            if rcvd is not None:
                pty_blocked_code = int(getattr(rcvd, "code", 0) or 0)
                pty_blocked_reason = str(getattr(rcvd, "reason", "") or "")
            else:
                pty_blocked_reason = f"{type(exc).__name__}: {exc}"
        out["ws_guards"] = {
            "unauth_ws_rejected": unauth_ws_rejected,
            "wrong_token_ws_rejected": wrong_ws_rejected,
            "pty_blocked_code": pty_blocked_code,
            "pty_blocked_reason": pty_blocked_reason,
        }

        # 5. Authenticated Hermes WS: cli.exec blocked -> session.create -> REAL Qwen3 Turn #1 -> save & close
        t_turn1 = time.monotonic()
        async with websockets.connect(f"{h_ws_base}/api/ws?token={hermes_token}", open_timeout=15) as ws1:
            ready_frame = json.loads(await asyncio.wait_for(ws1.recv(), timeout=15.0))
            ready_type, _ = _extract_ws_event(ready_frame)
            out["ws_ready_event"] = ready_type

            cli_resp, _ = await _ws_rpc(ws1, 1, "cli.exec", {"argv": ["--version"]}, timeout=15.0)
            out["cli_exec_result"] = cli_resp.get("result") or cli_resp.get("error")

            create_resp, _ = await _ws_rpc(ws1, 2, "session.create", {"source": "android-offline-probe"}, timeout=30.0)
            if "error" in create_resp:
                raise RuntimeError(f"session.create failed: {create_resp}")
            create_res = create_resp["result"]
            session_id = create_res["session_id"]
            stored_session_id = create_res.get("stored_session_id") or session_id
            out["created_session_id"] = session_id
            out["stored_session_id"] = stored_session_id

            prompt1 = "Remember the code word ALBATROSS-7 and reply with one brief friendly sentence."
            submit_resp, pre_events = await _ws_rpc(
                ws1,
                3,
                "prompt.submit",
                {"session_id": session_id, "text": prompt1},
                timeout=180.0,
            )
            if "error" in submit_resp:
                raise RuntimeError(f"prompt.submit failed: {submit_resp}")
            turn1 = await _drain_hermes_turn(ws1, pre_events, timeout=180.0)
            turn1["wall_ms"] = int((time.monotonic() - t_turn1) * 1000)
            out["turn1"] = turn1

            save_resp, _ = await _ws_rpc(ws1, 4, "session.save", {"session_id": session_id}, timeout=20.0)
            close_resp, _ = await _ws_rpc(ws1, 5, "session.close", {"session_id": session_id}, timeout=20.0)
            out["save_ok"] = "error" not in save_resp
            out["close_ok"] = "error" not in close_resp

        state_db = Path(home_dir) / "state.db"
        out["state_db_exists"] = state_db.is_file()
        out["state_db_bytes"] = state_db.stat().st_size if state_db.is_file() else 0
        out["ok"] = True
        return out

    try:
        return json.dumps(asyncio.run(_run()), ensure_ascii=False)
    except BaseException as exc:
        return json.dumps({
            "ok": False,
            "error_type": type(exc).__name__,
            "error": str(exc),
            "traceback": traceback.format_exc(),
        })


def probe_offline_hermes_phase2_resume(
    hermes_port: int,
    hermes_token: str,
    stored_session_id: str,
    home_dir: str,
) -> str:
    """Phase 2 of A6 (after true worker process death & restart): resume same history & generate Qwen3 follow-up."""
    import websockets

    async def _run() -> dict[str, Any]:
        h_ws_base = f"ws://127.0.0.1:{hermes_port}"
        out: dict[str, Any] = {}
        t_turn2 = time.monotonic()
        async with websockets.connect(f"{h_ws_base}/api/ws?token={hermes_token}", open_timeout=15) as ws2:
            ready_frame = json.loads(await asyncio.wait_for(ws2.recv(), timeout=15.0))
            out["ws_ready_event"] = _extract_ws_event(ready_frame)[0]

            list_resp, _ = await _ws_rpc(ws2, 20, "session.list", {"limit": 20}, timeout=20.0)
            sessions_list = (list_resp.get("result") or {}).get("sessions") or []
            listed_ids = [s.get("id") or s.get("session_id") for s in sessions_list if isinstance(s, dict)]
            out["listed_session_count"] = len(sessions_list)
            out["listed_session_ids"] = listed_ids[:10]

            resume_target = stored_session_id if stored_session_id in listed_ids else (listed_ids[0] if listed_ids else stored_session_id)
            resume_resp, _ = await _ws_rpc(
                ws2,
                21,
                "session.resume",
                {"session_id": resume_target, "source": "android-offline-probe"},
                timeout=30.0,
            )
            if "error" in resume_resp:
                raise RuntimeError(f"session.resume failed after process restart: {resume_resp}")
            resume_res = resume_resp["result"]
            resumed_sid = resume_res.get("session_id")
            msgs = resume_res.get("messages") or []
            out["resumed_session_id"] = resumed_sid
            out["resumed_message_count"] = resume_res.get("message_count", len(msgs))
            out["resumed_messages"] = [
                {
                    "role": m.get("role"),
                    "text": str(m.get("text") if m.get("text") is not None else (m.get("content") or ""))[:300],
                }
                for m in msgs
                if isinstance(m, dict)
            ]

            prompt2 = "What code word did I ask you to remember earlier? Reply briefly."
            submit_resp, pre_events = await _ws_rpc(
                ws2,
                22,
                "prompt.submit",
                {"session_id": resumed_sid, "text": prompt2},
                timeout=180.0,
            )
            if "error" in submit_resp:
                raise RuntimeError(f"follow-up prompt.submit failed: {submit_resp}")
            turn2 = await _drain_hermes_turn(ws2, pre_events, timeout=180.0)
            turn2["wall_ms"] = int((time.monotonic() - t_turn2) * 1000)
            out["turn2"] = turn2

            save_resp, _ = await _ws_rpc(ws2, 23, "session.save", {"session_id": resumed_sid}, timeout=20.0)
            close_resp, _ = await _ws_rpc(ws2, 24, "session.close", {"session_id": resumed_sid}, timeout=20.0)
            out["save_ok"] = "error" not in save_resp
            out["close_ok"] = "error" not in close_resp

        state_db = Path(home_dir) / "state.db"
        out["state_db_exists"] = state_db.is_file()
        out["state_db_bytes"] = state_db.stat().st_size if state_db.is_file() else 0
        out["ok"] = True
        return out

    try:
        return json.dumps(asyncio.run(_run()), ensure_ascii=False)
    except BaseException as exc:
        return json.dumps({
            "ok": False,
            "error_type": type(exc).__name__,
            "error": str(exc),
            "traceback": traceback.format_exc(),
        })
