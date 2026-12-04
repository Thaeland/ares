"""On-device Phase A feasibility probe executed inside Chaquopy CPython 3.14 on Android ARM64."""

from __future__ import annotations

import asyncio
import hmac
import importlib
import json
import os
import platform
import secrets
import socket
import sqlite3
import ssl
import sys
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


def probe_interpreter() -> str:
    """A3.1: Verify CPython 3.14, Android platform/ABI, sys.executable, and SQLite FTS5."""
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
    """A3.2a: Verify all resolving Hermes v0.23.6 Android 3.14 native + pure wheels load on ARM64."""
    checks: dict[str, Any] = {}

    # Native PEP 738 android_24_arm64_v8a wheels
    import aiohttp
    checks["aiohttp"] = {"version": aiohttp.__version__, "file": getattr(aiohttp, "__file__", "")}

    import markupsafe
    escaped = str(markupsafe.escape("<script>x</script>"))
    checks["markupsafe"] = {
        "version": markupsafe.__version__,
        "escape_ok": escaped == "&lt;script&gt;x&lt;/script&gt;",
        "has_speedups": hasattr(markupsafe, "_speedups"),
    }

    try:
        import resvg_py
        svg = '<svg xmlns="http://www.w3.org/2000/svg" width="8" height="8"><rect width="8" height="8" fill="red"/></svg>'
        png_bytes = resvg_py.svg_to_bytes(svg_string=svg)
        checks["resvg_py"] = {
            "ok": True,
            "png_header_ok": png_bytes[:8] == b"\x89PNG\r\n\x1a\n",
            "png_len": len(png_bytes),
        }
    except Exception as exc:
        checks["resvg_py"] = {
            "ok": False,
            "error_type": type(exc).__name__,
            "error": str(exc),
        }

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


def probe_tls_and_random(trusted_url: str = "https://pypi.org/simple/certifi/") -> str:
    """A3.4: Verify secure randomness, Hermes agent.ssl_verify.install_truststore(), trusted HTTPS, and bad-cert rejection."""
    rand_bytes = secrets.token_bytes(32)
    rand_hex = rand_bytes.hex()

    # Exercise real unmodified Hermes agent.ssl_verify.install_truststore()
    truststore_result: dict[str, Any] = {}
    try:
        from agent import ssl_verify
        installed = ssl_verify.install_truststore()
        truststore_result = {
            "imported": True,
            "install_truststore_returned": bool(installed),
            "default_verify_paths": {
                "cafile": ssl.get_default_verify_paths().cafile,
                "capath": ssl.get_default_verify_paths().capath,
                "openssl_cafile": ssl.get_default_verify_paths().openssl_cafile,
                "openssl_cafile_env": ssl.get_default_verify_paths().openssl_cafile_env,
            },
        }
    except Exception as exc:
        truststore_result = {
            "imported": False,
            "error_type": type(exc).__name__,
            "error": str(exc),
        }

    # Test 1: Trusted HTTPS fetch with default SSLContext (after Hermes install_truststore())
    default_https: dict[str, Any] = {}
    try:
        req = urllib.request.Request(trusted_url, method="HEAD", headers={"User-Agent": "ares-local-probe/0.1"})
        with urllib.request.urlopen(req, timeout=15) as resp:
            default_https = {"ok": True, "status": resp.status}
    except Exception as exc:
        default_https = {"ok": False, "error_type": type(exc).__name__, "error": str(exc)}

    # Test 2: Trusted HTTPS fetch with certifi CA bundle via httpx
    import certifi
    import httpx

    httpx_certifi: dict[str, Any] = {}
    try:
        ctx = ssl.create_default_context(cafile=certifi.where())
        with httpx.Client(verify=ctx, timeout=15.0) as client:
            r = client.head(trusted_url, headers={"User-Agent": "ares-local-probe/0.1"})
            httpx_certifi = {"ok": True, "status": r.status_code, "certifi_path": certifi.where()}
    except Exception as exc:
        httpx_certifi = {"ok": False, "error_type": type(exc).__name__, "error": str(exc)}

    # Test 3: Bad/untrusted certificate MUST fail verification (use an empty/untrusted CA file against trusted_url)
    bad_cert_rejected = False
    bad_cert_error = ""
    with tempfile.NamedTemporaryFile("w", suffix=".pem", delete=False) as tmp_ca:
        # Valid PEM format? Use a separate known-unrelated root or empty context with no default CAs loaded.
        tmp_ca_path = tmp_ca.name
    try:
        untrusted_ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
        untrusted_ctx.verify_mode = ssl.CERT_REQUIRED
        untrusted_ctx.check_hostname = True
        # Deliberately load zero CAs so any server cert fails chain validation.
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
    finally:
        try:
            os.unlink(tmp_ca_path)
        except OSError:
            pass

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


def probe_hermes_persistence(home_dir: str) -> str:
    """A3.2b: Exercise REAL unmodified Hermes v0.23.6 persistence_assembly SQLite + FTS5 on Android."""
    home = Path(home_dir)
    home.mkdir(parents=True, exist_ok=True)
    os.environ["HERMES_HOME"] = str(home)
    os.environ["HOME"] = str(home)

    import persistence_assembly
    import persistence.sqlite as _psq
    from persistence.core.identity import SessionId
    from persistence.conversation.messages import NewMessage
    from persistence.conversation.sessions import NewSession

    # Observe Chaquopy AssetFinder pitfall: persistence/sqlite/__init__.py uses Path(__file__).parent.rglob("*.py")
    rglob_count = len(list(Path(_psq.__file__).parent.rglob("*.py")))
    # Force SQLiteBackend lazy init, then explicitly import repo modules if zip AssetFinder returned 0 rglob matches.
    _ = _psq.SQLiteBackend
    if rglob_count == 0:
        for repo_mod in (
            "persistence.sqlite.conversation.sessions",
            "persistence.sqlite.conversation.messages",
            "persistence.sqlite.conversation.search",
            "persistence.sqlite.housekeeping.state_meta",
            "persistence.sqlite.housekeeping.profile_identity",
            "persistence.sqlite.health",
        ):
            try:
                importlib.import_module(repo_mod)
            except Exception:
                pass

    sid = SessionId("android-probe-session-1")
    scope = persistence_assembly.profile_scope(home=home)
    with persistence_assembly.open_persistence(scope) as store:
        store.sessions.create(
            NewSession(
                session_id=sid,
                source="android-probe",
                model="deterministic-probe-only",
            )
        )
        store.messages.append(sid, NewMessage(role="user", content="Ping from Android ARM64 CPython 3.14"))
        store.messages.append(sid, NewMessage(role="assistant", content="Pong persisted in Hermes state.db"))

    persistence_assembly.close_all_stores()

    # Reopen cold to verify durable SQLite persistence across close/reopen
    with persistence_assembly.open_persistence(scope) as reopened:
        rows = reopened.messages.read_transcript(sid)
        messages = [{"role": r.role, "content": r.content} for r in rows]
        db_location = str(persistence_assembly.store_location(scope))
        db_exists = Path(db_location).is_file()
        db_size = Path(db_location).stat().st_size if db_exists else 0

    persistence_assembly.close_all_stores()

    return json.dumps({
        "ok": True,
        "assetfinder_rglob_py_count": rglob_count,
        "db_location": db_location,
        "db_exists": db_exists,
        "db_size": db_size,
        "message_count": len(messages),
        "messages": messages,
    })


def probe_real_hermes_core_imports(home_dir: str) -> str:
    """A3.2/A3.3: Attempt REAL unmodified run_agent.AIAgent, hermes_cli.web_server.app, and local_models router."""
    home = Path(home_dir)
    home.mkdir(parents=True, exist_ok=True)
    os.environ["HERMES_HOME"] = str(home)
    os.environ["HOME"] = str(home)

    targets = [
        ("run_agent", "AIAgent"),
        ("hermes_cli.web_server", "app"),
        ("hermes_cli.web_routers.local_models", "router"),
    ]
    results: dict[str, Any] = {}
    for mod_name, attr_name in targets:
        try:
            mod = importlib.import_module(mod_name)
            obj = getattr(mod, attr_name)
            results[f"{mod_name}.{attr_name}"] = {
                "ok": True,
                "repr": repr(obj)[:200],
            }
        except BaseException as exc:
            tb = traceback.format_exc()
            results[f"{mod_name}.{attr_name}"] = {
                "ok": False,
                "error_type": type(exc).__name__,
                "error_message": str(exc),
                "missing_module": getattr(exc, "name", None),
                "traceback_tail": tb.splitlines()[-12:],
            }
    return json.dumps(results)


def start_loopback_uvicorn_service() -> str:
    """Substrate proof inside `:local_hermes_probe`: ephemeral 127.0.0.1:0 bind + 32B bearer auth."""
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

        # Bind OS-assigned ephemeral port on 127.0.0.1 and hand the open socket to uvicorn (no TOCTOU race).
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
                # Signal readiness once uvicorn starts accepting on the bound socket.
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
    """Cooperatively stop the uvicorn probe server in `:local_hermes_probe`."""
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
