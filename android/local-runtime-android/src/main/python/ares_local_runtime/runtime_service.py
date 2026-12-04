"""Production on-device Hermes + llama.cpp JNI service running inside `:local_hermes`.

Contains only the clean runtime extraction, offline network guard, startup, status,
model unload (for onTrimMemory), and cooperative shutdown routines — no test probe
endpoints, deterministic mock servers, or process-kill hooks.
"""

from __future__ import annotations

import asyncio
import hashlib
import json
import os
import secrets
import shutil
import socket
import sys
import tarfile
import threading
import time
import traceback
from pathlib import Path
from typing import Any

from ares_local_runtime.local_llama_server import JniLlamaBackend, LocalLlamaHttpServer
from ares_local_runtime.mobile_asgi import MobileHermesAsgiApp

_RUNTIME_LOCK = threading.Lock()
_RUNTIME_STATE: dict[str, Any] = {}
_OFFLINE_GUARD_INSTALLED = False
_OFFLINE_BLOCKED_COUNT = 0
_OFFLINE_BLOCKED_LOCK = threading.Lock()


def ensure_hermes_source_on_path(source_dir: str) -> str:
    """Prepend real-filesystem Hermes source directory to sys.path (never Chaquopy zip)."""
    resolved = str(Path(source_dir).resolve())
    if resolved not in sys.path:
        sys.path.insert(0, resolved)
    return resolved


def extract_hermes_snapshot(archive_path: str, manifest_path: str, snapshot_root: str) -> str:
    """Verify SHA-256 of bundled Hermes .tgz snapshot and extract onto the real Android filesystem."""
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
        return json.dumps(
            {
                "ok": True,
                "cached": True,
                "commit": commit,
                "source_dir": str(dest),
                "archive_sha256": actual_sha,
            }
        )

    staging = Path(snapshot_root) / f".staging-{commit}-{os.getpid()}"
    if staging.exists():
        shutil.rmtree(staging)
    staging.mkdir(parents=True, exist_ok=True)
    resolved_staging = staging.resolve()
    count = 0
    try:
        with tarfile.open(archive, "r:gz") as tf:
            for member in tf.getmembers():
                if member.name.startswith("/") or ".." in member.name.split("/"):
                    raise ValueError(f"Unsafe member path: {member.name}")
                if member.issym() or member.islnk():
                    raise ValueError(f"Symlink/hardlink disallowed in Hermes snapshot: {member.name}")
                if not member.isfile():
                    continue
                out = (staging / member.name).resolve()
                if not out.is_relative_to(resolved_staging):
                    raise ValueError(f"Member escaped snapshot dir: {member.name}")
                out.parent.mkdir(parents=True, exist_ok=True)
                src = tf.extractfile(member)
                if src is None:
                    continue
                with src, out.open("wb") as dst:
                    shutil.copyfileobj(src, dst)
                count += 1
        (staging / ".verified_sha256").write_text(expected_sha, encoding="utf-8")
        dest.parent.mkdir(parents=True, exist_ok=True)
        if dest.exists():
            shutil.rmtree(dest)
        staging.rename(dest)
    except Exception:
        shutil.rmtree(staging, ignore_errors=True)
        raise

    ensure_hermes_source_on_path(str(dest))
    return json.dumps(
        {
            "ok": True,
            "cached": False,
            "commit": commit,
            "file_count": count,
            "source_dir": str(dest),
            "archive_sha256": actual_sha,
        }
    )


def _is_loopback_host(host: Any) -> bool:
    if host is None:
        return True
    s = str(host).strip().lower()
    if s in ("", "127.0.0.1", "::1", "localhost"):
        return True
    return s.startswith("127.")


def install_offline_network_guard() -> dict[str, Any]:
    """Block all non-loopback network/DNS calls inside the `:local_hermes` worker process."""
    global _OFFLINE_GUARD_INSTALLED
    if _OFFLINE_GUARD_INSTALLED:
        return {"installed": True, "already_installed": True}

    orig_getaddrinfo = socket.getaddrinfo
    orig_create_connection = socket.create_connection
    orig_connect = socket.socket.connect
    orig_connect_ex = socket.socket.connect_ex

    def _note_block() -> None:
        global _OFFLINE_BLOCKED_COUNT
        with _OFFLINE_BLOCKED_LOCK:
            _OFFLINE_BLOCKED_COUNT += 1

    def _guarded_getaddrinfo(host, port, family=0, type=0, proto=0, flags=0):
        if not _is_loopback_host(host):
            _note_block()
            raise OSError(f"LOCAL_OFFLINE_GUARD: external DNS lookup denied for {host!r}")
        return orig_getaddrinfo(host, port, family, type, proto, flags)

    def _guarded_create_connection(address, *args, **kwargs):
        host = address[0] if isinstance(address, tuple) and address else address
        if not _is_loopback_host(host):
            _note_block()
            raise OSError(f"LOCAL_OFFLINE_GUARD: external connection denied for {address!r}")
        return orig_create_connection(address, *args, **kwargs)

    def _guarded_connect(self_sock, address):
        if self_sock.family in (socket.AF_INET, socket.AF_INET6) and isinstance(address, tuple) and address:
            if not _is_loopback_host(address[0]):
                _note_block()
                raise OSError(f"LOCAL_OFFLINE_GUARD: external socket.connect denied for {address!r}")
        return orig_connect(self_sock, address)

    def _guarded_connect_ex(self_sock, address):
        if self_sock.family in (socket.AF_INET, socket.AF_INET6) and isinstance(address, tuple) and address:
            if not _is_loopback_host(address[0]):
                _note_block()
                raise OSError(f"LOCAL_OFFLINE_GUARD: external socket.connect_ex denied for {address!r}")
        return orig_connect_ex(self_sock, address)

    socket.getaddrinfo = _guarded_getaddrinfo  # type: ignore[assignment]
    socket.create_connection = _guarded_create_connection  # type: ignore[assignment]
    socket.socket.connect = _guarded_connect  # type: ignore[method-assign]
    socket.socket.connect_ex = _guarded_connect_ex  # type: ignore[method-assign]
    _OFFLINE_GUARD_INSTALLED = True
    return {"installed": True, "already_installed": False}


def read_proc_memory_kb() -> dict[str, int]:
    out: dict[str, int] = {}
    try:
        for line in Path("/proc/self/status").read_text(encoding="utf-8").splitlines():
            for key in ("VmRSS:", "VmHWM:"):
                if line.startswith(key):
                    parts = line.split()
                    if len(parts) >= 2 and parts[1].isdigit():
                        out[key[:-1]] = int(parts[1])
    except OSError:
        pass
    try:
        for line in Path("/proc/meminfo").read_text(encoding="utf-8").splitlines():
            for key in ("MemTotal:", "MemAvailable:"):
                if line.startswith(key):
                    parts = line.split()
                    if len(parts) >= 2 and parts[1].isdigit():
                        out[key[:-1]] = int(parts[1])
    except OSError:
        pass
    return out


def start_local_hermes(
    home_dir: str,
    source_dir: str,
    model_path: str,
    model_id: str = "qwen3-0.6b-q8_0",
    n_ctx: int = 2048,
    n_threads: int = 2,
) -> str:
    """Boot private on-device Hermes + embedded llama.cpp JNI under the offline network guard."""
    with _RUNTIME_LOCK:
        if _RUNTIME_STATE.get("server") is not None:
            backend = _RUNTIME_STATE.get("backend")
            info = backend.model_info() if backend is not None else {"loaded": False}
            if info.get("loaded"):
                return json.dumps(
                    {
                        "ok": True,
                        "already_running": True,
                        "pid": os.getpid(),
                        "port": _RUNTIME_STATE["port"],
                        "token": _RUNTIME_STATE["token"],
                        "model_id": _RUNTIME_STATE["model_id"],
                        "n_ctx": int(info.get("n_ctx", _RUNTIME_STATE.get("n_ctx", n_ctx))),
                        "n_threads": int(info.get("n_threads", _RUNTIME_STATE.get("n_threads", n_threads))),
                    }
                )
            # Model was unloaded (e.g. via onTrimMemory): reload cleanly before reporting ready.
            _stop_locked()

        backend: JniLlamaBackend | None = None
        llama_srv: LocalLlamaHttpServer | None = None
        try:
            install_offline_network_guard()
            ensure_hermes_source_on_path(source_dir)

            safe_ctx = 4096 if int(n_ctx) >= 4096 else 2048
            safe_threads = max(1, min(int(n_threads), 4))

            backend = JniLlamaBackend()
            backend.init()
            model_info = backend.load_model(
                model_path,
                n_ctx=safe_ctx,
                n_batch=256,
                n_threads=safe_threads,
            )
            if not model_info.get("ok") or not model_info.get("loaded"):
                return json.dumps(
                    {
                        "ok": False,
                        "error_code": str(model_info.get("error_code") or "model_load_failed"),
                        "error": str(model_info.get("error") or "Failed to load local GGUF model"),
                    }
                )

            llama_srv = LocalLlamaHttpServer(
                backend,
                model_id=model_id,
                default_max_tokens=256,
                max_tokens_cap=512,
                min_output_reserve=64,
                default_enable_thinking=False,
            )
            llama_port = llama_srv.start()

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

            # Explicit basic-chat text-only local profile: platform_toolsets.cli: []
            # Zero cloud fallback; strictly targets the private authenticated loopback JNI server.
            config_yaml = "\n".join(
                [
                    "model:",
                    "  provider: custom",
                    f"  default: {model_id}",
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
                ]
            )
            (home / "config.yaml").write_text(config_yaml, encoding="utf-8")

            import uvicorn
            import hermes_cli.web_server as web_server

            # Always rotate the session token per start so prior clients are revoked.
            web_server._SESSION_TOKEN = hermes_token
            web_server.app.state.bound_host = "127.0.0.1"
            web_server.app.state.auth_required = False
            web_server.app.state.initial_profile = ""

            def _is_model_ready() -> bool:
                try:
                    return bool(backend is not None and backend.model_info().get("loaded"))
                except Exception:
                    return False

            guarded_app = MobileHermesAsgiApp(
                web_server.app,
                session_token=hermes_token,
                model_ready_fn=_is_model_ready,
            )

            sock = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            sock.bind(("127.0.0.1", 0))
            sock.listen(32)
            hermes_port = int(sock.getsockname()[1])

            config = uvicorn.Config(
                guarded_app,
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
                    err_box.append(f"{type(exc).__name__}: {exc}")
                    started_evt.set()
                finally:
                    try:
                        sock.close()
                    except OSError:
                        pass

            thread = threading.Thread(target=_runner, name="ares-local-hermes-uvicorn", daemon=True)
            thread.start()
            if not started_evt.wait(timeout=45.0):
                llama_srv.stop()
                backend.unload()
                return json.dumps(
                    {"ok": False, "error_code": "startup_timeout", "error": "Local Hermes startup timed out"}
                )
            if err_box:
                llama_srv.stop()
                backend.unload()
                return json.dumps({"ok": False, "error_code": "startup_failed", "error": err_box[0]})

            _RUNTIME_STATE.update(
                {
                    "server": server,
                    "thread": thread,
                    "backend": backend,
                    "llama_srv": llama_srv,
                    "port": hermes_port,
                    "token": hermes_token,
                    "model_id": model_id,
                    "n_ctx": int(model_info.get("n_ctx", safe_ctx)),
                    "n_threads": int(model_info.get("n_threads", safe_threads)),
                }
            )
            return json.dumps(
                {
                    "ok": True,
                    "pid": os.getpid(),
                    "port": hermes_port,
                    "token": hermes_token,
                    "model_id": model_id,
                    "n_ctx": int(model_info.get("n_ctx", safe_ctx)),
                    "n_threads": int(model_info.get("n_threads", safe_threads)),
                    "mem_kb": read_proc_memory_kb(),
                }
            )
        except BaseException as exc:
            if llama_srv is not None:
                try:
                    llama_srv.stop()
                except Exception:
                    pass
            if backend is not None:
                try:
                    backend.unload()
                except Exception:
                    pass
            return json.dumps(
                {
                    "ok": False,
                    "error_code": type(exc).__name__,
                    "error": str(exc),
                    "traceback_tail": traceback.format_exc().splitlines()[-8:],
                }
            )


def _stop_locked() -> dict[str, Any]:
    server = _RUNTIME_STATE.get("server")
    thread = _RUNTIME_STATE.get("thread")
    llama_srv = _RUNTIME_STATE.get("llama_srv")
    backend = _RUNTIME_STATE.get("backend")
    if server is None and llama_srv is None and backend is None:
        _RUNTIME_STATE.clear()
        return {"ok": True, "was_running": False, "pid": os.getpid()}

    t0 = time.monotonic()
    if server is not None:
        server.should_exit = True
    if llama_srv is not None:
        try:
            llama_srv.stop()
        except Exception:
            pass
    if thread is not None:
        thread.join(timeout=15.0)
    alive = bool(thread is not None and thread.is_alive())
    if backend is not None:
        try:
            backend.unload()
        except Exception:
            pass
    _RUNTIME_STATE.clear()
    return {
        "ok": not alive,
        "was_running": True,
        "stopped_cleanly": not alive,
        "elapsed_ms": int((time.monotonic() - t0) * 1000),
        "pid": os.getpid(),
        "mem_kb": read_proc_memory_kb(),
    }


def stop_local_hermes() -> str:
    """Cooperatively stop Hermes dashboard, local llama HTTP server, and unload JNI model."""
    with _RUNTIME_LOCK:
        return json.dumps(_stop_locked())


def unload_model_for_memory_pressure() -> str:
    """Safely release native llama.cpp weights & KV cache on Android onTrimMemory."""
    with _RUNTIME_LOCK:
        # Stopping cleanly frees both the native model and revokes the loopback server
        # so the Flutter client never sees a live endpoint with an unloaded model.
        result = _stop_locked()
        result["reason"] = "trim_memory"
        return json.dumps(result)


def get_runtime_status() -> str:
    """Return non-secret runtime health & memory metrics (NEVER includes tokens)."""
    with _RUNTIME_LOCK:
        server = _RUNTIME_STATE.get("server")
        backend = _RUNTIME_STATE.get("backend")
        model_info = backend.model_info() if backend is not None else {"loaded": False}
        running = server is not None and bool(model_info.get("loaded", False))
        port = int(_RUNTIME_STATE.get("port", 0)) if running else 0
        model_id = str(_RUNTIME_STATE.get("model_id", "")) if running else ""
        n_ctx = int(model_info.get("n_ctx", _RUNTIME_STATE.get("n_ctx", 0))) if running else 0
        n_threads = int(model_info.get("n_threads", _RUNTIME_STATE.get("n_threads", 0))) if running else 0
    with _OFFLINE_BLOCKED_LOCK:
        blocked_count = _OFFLINE_BLOCKED_COUNT
    return json.dumps(
        {
            "ok": True,
            "running": running,
            "model_loaded": bool(model_info.get("loaded", False)),
            "port": port,
            "model_id": model_id,
            "n_ctx": n_ctx,
            "n_threads": n_threads,
            "pid": os.getpid(),
            "offline_guard_active": _OFFLINE_GUARD_INSTALLED,
            "blocked_external_count": blocked_count,
            "mem_kb": read_proc_memory_kb(),
        }
    )
