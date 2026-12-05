"""Persistent, merge-only Hermes ``config.yaml`` management for the embedded Android runtime.

The mobile V1 profile rewrote ``config.yaml`` on every start (text-only, zero tools, local only).
The full runtime instead creates the file once and afterwards only refreshes the keys Ares owns:

* ``providers.ares-local`` — the on-device llama.cpp server (loopback URL/port and per-start bearer
  change every start, so this entry is replaced wholesale);
* ``terminal.cwd`` — the app-private workspace;
* ``dashboard.turn_isolation: false`` — no subprocess turn isolation in the embedded process;
* ``local_runtime.enabled: false`` — Hermes' desktop llama-server supervisor cannot run on Android.

Everything else (``model.default``/``model.provider``, other providers, toolsets, fallback chains,
comments) is the user's and is preserved byte-for-byte where ruamel's round-trip allows.
Credentials live in ``$HERMES_HOME/.env`` / ``auth.json`` and are never touched here.
"""

from __future__ import annotations

import os
import time
from pathlib import Path
from typing import Any, MutableMapping

MANAGED_PROVIDER_KEY = "ares-local"
DEFAULT_LOCAL_MODEL_ID = "qwen3-0.6b-q8_0"
CONFIG_NAME = "config.yaml"


def managed_provider_entry(*, local_base_url: str, local_api_key: str, model_id: str,
                           context_length: int) -> dict[str, Any]:
    """The ``providers.ares-local`` entry. No ``name`` key: Hermes uses ``name`` as the provider id."""
    return {
        "base_url": local_base_url,
        "api_key": local_api_key,
        "api_mode": "chat_completions",
        "model": model_id,
        "context_length": int(context_length),
    }


def _is_loopback_url(url: Any) -> bool:
    s = str(url or "").strip().lower()
    for prefix in ("http://127.", "http://localhost", "http://[::1]"):
        if s.startswith(prefix):
            return True
    return False


def is_legacy_v1_profile(cfg: MutableMapping[str, Any], model_id: str) -> bool:
    """True only for the exact shape the V1 runtime rewrote on every start.

    That file was wholly Ares-owned (custom provider at a loopback port that no longer exists,
    ``platform_toolsets.cli: []``). A user's own custom loopback endpoint or tool choice is not it.
    """
    model = cfg.get("model")
    toolsets = cfg.get("platform_toolsets")
    if not isinstance(model, MutableMapping) or not isinstance(toolsets, MutableMapping):
        return False
    return (
        str(model.get("provider") or "") == "custom"
        and str(model.get("default") or "") == model_id
        and _is_loopback_url(model.get("base_url"))
        and isinstance(toolsets.get("cli"), list)
        and toolsets.get("cli") == []
        and set(toolsets.keys()) == {"cli"}
    )


def _ensure_map(parent: MutableMapping[str, Any], key: str, factory) -> MutableMapping[str, Any]:
    value = parent.get(key)
    if not isinstance(value, MutableMapping):
        value = factory()
        parent[key] = value
    return value


def merge_managed_config(cfg: MutableMapping[str, Any] | None, *, local_base_url: str, local_api_key: str,
                         model_id: str, context_length: int, workspace: str,
                         map_factory=dict) -> tuple[MutableMapping[str, Any], dict[str, Any]]:
    """Apply the managed keys to ``cfg`` in place (a new map when ``cfg`` is None).

    Returns ``(cfg, info)``; ``info`` is non-secret.
    """
    created = cfg is None
    if cfg is None:
        cfg = map_factory()
        model = map_factory()
        model["provider"] = MANAGED_PROVIDER_KEY
        model["default"] = model_id
        cfg["model"] = model

    migrated = False
    if not created and is_legacy_v1_profile(cfg, model_id):
        model = map_factory()
        model["provider"] = MANAGED_PROVIDER_KEY
        model["default"] = model_id
        cfg["model"] = model
        del cfg["platform_toolsets"]
        migrated = True

    providers = _ensure_map(cfg, "providers", map_factory)
    entry = map_factory()
    for k, v in managed_provider_entry(local_base_url=local_base_url, local_api_key=local_api_key,
                                       model_id=model_id, context_length=context_length).items():
        entry[k] = v
    providers[MANAGED_PROVIDER_KEY] = entry

    _ensure_map(cfg, "terminal", map_factory)["cwd"] = str(workspace)
    _ensure_map(cfg, "dashboard", map_factory)["turn_isolation"] = False
    _ensure_map(cfg, "local_runtime", map_factory)["enabled"] = False

    raw_model = cfg.get("model")
    model_cfg: MutableMapping[str, Any] = raw_model if isinstance(raw_model, MutableMapping) else {}
    info = {
        "created": created,
        "migrated_legacy_v1": migrated,
        "managed_provider": MANAGED_PROVIDER_KEY,
        "default_provider": str(model_cfg.get("provider") or ""),
        "default_model": str(model_cfg.get("default") or ""),
    }
    return cfg, info


def _yaml():
    from ruamel.yaml import YAML

    y = YAML(typ="rt")
    y.preserve_quotes = True
    y.width = 4096
    y.indent(mapping=2, sequence=4, offset=2)
    return y


def _atomic_write_private(path: Path, text: str) -> None:
    tmp = path.with_name(f".{path.name}.tmp-{os.getpid()}")
    fd = os.open(str(tmp), os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as fh:
            fh.write(text)
            fh.flush()
            os.fsync(fh.fileno())
        os.chmod(str(tmp), 0o600)
        os.replace(str(tmp), str(path))
    except BaseException:
        try:
            os.unlink(str(tmp))
        except OSError:
            pass
        raise


def write_runtime_config(home: Path | str, *, local_base_url: str, local_api_key: str, model_id: str,
                         context_length: int, workspace: Path | str) -> dict[str, Any]:
    """Create ``$HERMES_HOME/config.yaml`` on first run, else merge only the managed keys."""
    from io import StringIO

    from ruamel.yaml.comments import CommentedMap

    home = Path(home)
    home.mkdir(parents=True, exist_ok=True)
    path = home / CONFIG_NAME
    y = _yaml()
    existing = None
    backup_path = ""
    if path.is_file():
        raw = path.read_text(encoding="utf-8")
        try:
            loaded = y.load(raw) if raw.strip() else None
        except Exception:
            loaded = None
            backup = home / f"config.yaml.unparseable-{int(time.time())}"
            backup.write_text(raw, encoding="utf-8")
            os.chmod(str(backup), 0o600)
            backup_path = str(backup)
        if isinstance(loaded, MutableMapping):
            existing = loaded
        elif loaded is not None and not backup_path:
            backup = home / f"config.yaml.not-a-mapping-{int(time.time())}"
            backup.write_text(raw, encoding="utf-8")
            os.chmod(str(backup), 0o600)
            backup_path = str(backup)

    cfg, info = merge_managed_config(existing, local_base_url=local_base_url, local_api_key=local_api_key,
                                     model_id=model_id, context_length=context_length,
                                     workspace=str(workspace), map_factory=CommentedMap)
    buf = StringIO()
    y.dump(cfg, buf)
    _atomic_write_private(path, buf.getvalue())
    info["backup_path"] = backup_path
    info["path"] = str(path)
    return info
