"""Core primitives: names, locking, atomic writes, layout, console output"""

from __future__ import annotations
from typing import Any
import contextlib
import fcntl
import json
import os
import pathlib
import re
import shutil
import tempfile
import threading
import time
from . import api as _api
from . import backups as _backups
from . import processes as _processes
from . import secrets as _secrets
from .constants import BOLD, CYAN, DB_ROOT, GREEN, RED, RESET, ROOT, YELLOW, _SECRET_FILE_PREFIX, _TABLE_LOCKS, _TABLE_LOCKS_GUARD


# ==========================================================================
# Core primitives: names, locking, atomic writes, layout, console output
# ==========================================================================

def atomic_write_bytes(path: pathlib.Path, payload: bytes, mode: int | None = None) -> None:
    if _secrets._is_whole_encrypted_secret(path):
        payload = _secrets._encrypt_secret_file_bytes(path, payload)
    elif path.name == "api.cfg":
        payload = _secrets._encrypt_api_config_bytes(path, payload)
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temp_name = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=str(path.parent))
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
        if mode is not None:
            os.chmod(temp_name, mode)
        os.replace(temp_name, path)
        with contextlib.suppress(OSError):
            dir_fd = os.open(path.parent, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
            try:
                os.fsync(dir_fd)
            finally:
                os.close(dir_fd)
    except Exception:
        with contextlib.suppress(FileNotFoundError):
            os.unlink(temp_name)
        raise


def atomic_write_text(path: pathlib.Path, value: str, mode: int | None = None) -> None:
    atomic_write_bytes(path, value.encode("utf-8"), mode)


def atomic_write_json(path: pathlib.Path, value: Any, mode: int | None = None) -> None:
    atomic_write_text(path, json.dumps(value, ensure_ascii=False, separators=(",", ":")) + "\n", mode)


@contextlib.contextmanager
def file_lock(lock_path: pathlib.Path, create_parent: bool = True):
    key = str(lock_path.resolve())
    with _TABLE_LOCKS_GUARD:
        thread_lock = _TABLE_LOCKS.setdefault(key, threading.RLock())
    with thread_lock:
        if create_parent:
            lock_path.parent.mkdir(parents=True, exist_ok=True)
        elif not lock_path.parent.is_dir():
            raise FileNotFoundError(f"Lock parent directory no longer exists: {lock_path.parent}")
        fd = os.open(lock_path, os.O_CREAT | os.O_RDWR, 0o600)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            yield
        finally:
            with contextlib.suppress(OSError):
                fcntl.flock(fd, fcntl.LOCK_UN)
            os.close(fd)


def table_lock(folder: pathlib.Path):
    if not folder.is_dir():
        raise FileNotFoundError(f"Table directory does not exist: {folder}")
    return file_lock(folder / ".table.lock", create_parent=False)


def clean_cell_value(value: Any) -> str:
    value = str(value)
    if "\x00" in value:
        raise ValueError("Column values cannot contain NUL characters.")
    return value


def cprint(text: str, color: str = GREEN) -> None:
    print(f"{color}{text}{RESET}")


def show_cli_banner() -> None:
    print(f"{CYAN}=================================================={RESET}")
    print(f"{BOLD}        CUSTOM DB MANAGER CLI - Version 1.0.7   {RESET}")
    print(f"{CYAN}=================================================={RESET}")
    print(f" Type '{YELLOW}help{RESET}' for commands or '{RED}exit{RESET}' to quit.\n")


def valid_name(name: str, what: str = "name") -> str:
    # Preserve the original CLI's support for spaces in database/table names,
    # while preventing path traversal or control characters.
    if (not name or name in {".", ".."} or "/" in name or "\x00" in name
            or len(name.encode("utf-8")) > 200 or any(ord(ch) < 32 for ch in name)):
        raise ValueError(f"Invalid {what}: path separators and control characters are not allowed.")
    return name


def valid_backup_name(name: str) -> str:
    if not name or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,63}", name):
        raise ValueError("Invalid backup name: spaces are not allowed; use letters, numbers, '.', '_' or '-'.")
    return name


def db_dir(db: str) -> pathlib.Path:
    valid_name(db, "database name")
    return DB_ROOT / db


def dirs(db: str) -> dict[str, pathlib.Path]:
    base = db_dir(db)
    return {
        "base": base,
        "tables": base / "tables",
        "api": base / "api",
        "secrets": base / "secrets",
        "backups": base / "backups",
        "history": base / ".cli_history",
        "backup_cfg": base / "secrets" / "backup_configs.cfg",
        "schedule_cfg": base / "secrets" / "backup_schedule.cfg",
        "keys_cfg": base / "secrets" / "database.cfg",
        "secrets_env": base / "secrets" / "secrets.env",
        "webhooks_cfg": base / "secrets" / "webhooks.json",
        "webhook_secrets": base / "secrets" / "webhook_secrets.json",
        "webhook_events": base / "secrets" / "webhook_events.json",
        "webhook_log": base / "webhooks.log",
        "connections_cfg": base / "secrets" / "connections.json",
        "connection_secrets": base / "secrets" / "conn_secrets.json",
    }


def migrate_legacy_storage() -> None:
    """Migrate former global settings into independent per-database copies once."""
    runtime = ROOT / "runtime"
    marker = runtime / ".legacy_storage_migrated"
    if marker.exists():
        return
    legacy_secrets = ROOT / "secrets"
    legacy_backups = ROOT / "backups"
    runtime.mkdir(parents=True, exist_ok=True)
    databases = [p for p in DB_ROOT.iterdir() if p.is_dir()] if DB_ROOT.exists() else []
    if legacy_secrets.exists():
        # Old global backup daemons must not continue operating on the old layout.
        for pid_file in legacy_secrets.glob("backup_*.pid"):
            # Use the same safe identity-aware process-tree termination as the
            # current service manager; never signal a bare, potentially reused PID.
            with contextlib.suppress(Exception):
                _processes.stop_pid_file(pid_file)
        for base in databases:
            target = base / "secrets"
            target.mkdir(parents=True, exist_ok=True)
            for filename in ("secrets.env", "database.cfg", "backup_configs.cfg", "backup_schedule.cfg"):
                source = legacy_secrets / filename
                dest = target / filename
                if source.is_file() and (not dest.exists() or dest.stat().st_size == 0):
                    shutil.copy2(source, dest)
                    os.chmod(dest, 0o600)
            schedule = target / "backup_schedule.cfg"
            if schedule.exists():
                # Do not silently start legacy global jobs against a different database.
                lines = []
                for line in schedule.read_text(encoding="utf-8", errors="replace").splitlines():
                    if "=" in line:
                        name, value = line.split("=", 1)
                        _, sep, interval = value.partition(":")
                        lines.append(f"{name}=false:{interval if sep and interval else '1h'}")
                if lines: atomic_write_text(schedule, "\n".join(lines) + "\n", 0o600)
        archived_name = "pending-global-secrets" if not databases else "legacy-global-secrets"
        archived = runtime / archived_name
        if archived.exists(): archived = runtime / f"{archived_name}-{int(time.time())}"
        with contextlib.suppress(OSError): legacy_secrets.rename(archived)
    if legacy_backups.exists():
        archived = runtime / "legacy-global-backups"
        if archived.exists(): archived = runtime / f"legacy-global-backups-{int(time.time())}"
        with contextlib.suppress(OSError): legacy_backups.rename(archived)
    atomic_write_text(marker, "migrated\n", 0o600)


def ensure_db_layout(db: str) -> dict[str, pathlib.Path]:
    migrate_legacy_storage()
    d = dirs(db)
    for key in ("tables", "api", "secrets", "backups"):
        d[key].mkdir(parents=True, exist_ok=True)
    pending = ROOT / "runtime" / "pending-global-secrets"
    if pending.is_dir():
        for filename in ("secrets.env", "database.cfg", "backup_configs.cfg", "backup_schedule.cfg"):
            src, dst = pending / filename, d["secrets"] / filename
            if src.is_file() and (not dst.exists() or dst.stat().st_size == 0):
                shutil.copy2(src, dst); os.chmod(dst, 0o600)
        schedule = d["secrets"] / "backup_schedule.cfg"
        if schedule.exists():
            safe_lines = []
            for line in schedule.read_text(encoding="utf-8", errors="replace").splitlines():
                if "=" in line:
                    fn, value = line.split("=", 1); _, sep, interval = value.partition(":")
                    safe_lines.append(f"{fn}=false:{interval if sep and interval else '1h'}")
            if safe_lines: atomic_write_text(schedule, "\n".join(safe_lines) + "\n", 0o600)
        archived = ROOT / "runtime" / "legacy-global-secrets"
        if archived.exists(): archived = ROOT / "runtime" / f"legacy-global-secrets-{int(time.time())}"
        with contextlib.suppress(OSError): pending.rename(archived)
    _api.write_backup_server_stub(db, d["secrets"])
    for api_type in ("public", "secret"):
        api_dir = d["api"] / api_type
        api_dir.mkdir(parents=True, exist_ok=True)
        _api.write_api_server_stub(db, api_type, api_dir)
        if api_type == "public":
            perm = api_dir / "permissions.cfg"
            if not perm.exists():
                atomic_write_text(
                    perm,
                    "show_tables=false\ndump_db=false\nselect_from=false\ninsert_into=false\n"
                    "create_table=false\ndrop_table=false\ndelete_from=false\ndelete_record=false\n"
                    "create_column=false\ndrop_column=false\nshow_columns=false\nrename_column=false\n"
                    "update=false\nrename_table=false\n", 0o600)
    if (d["api"] / "public" / "permissions.cfg").exists():
        current_permissions = _api.read_kv(d["api"] / "public" / "permissions.cfg")
        required_permissions = {"show_tables": "false", "dump_db": "false", "select_from": "false", "insert_into": "false",
                               "create_table": "false", "drop_table": "false", "delete_from": "false", "delete_record": "false",
                               "create_column": "false", "drop_column": "false", "show_columns": "false", "rename_column": "false",
                               "update": "false", "rename_table": "false", "search": "false", "index": "false", "import": "false",
                               "export": "false", "backup": "false", "backups": "false", "backup_restore": "false", "backup_delete": "false",
                               "backup_schedule": "false", "backup_configs": "false", "api_status": "false", "api_start": "false",
                               "api_stop": "false", "api_delete": "false", "api_setup": "false", "api_edit": "false",
                               "api_permissions": "false", "api_key": "false", "webhook_setup": "false",
                               "webhook_status": "false", "webhook_start": "false", "webhook_stop": "false", "webhook_delete": "false",
                               "webhook_configs": "false", "webhook_test": "false", "webhook_edit": "false", "webhook_events": "false",
                               "webhook_secret": "false", "system_process": "false", "describe": "false", "webhook_list": "false",
                               "conn_status": "false", "conn_delete": "false", "conn_test": "false", "conn_setup": "false",
                               "conn_edit": "false", "conn_configs": "false", "conn_list": "false", "conn_secret": "false",
                               "create_dir": "false", "drop_dir": "false", "move_dir": "false", "rename_dir": "false",
                               "show_dir": "false", "config_dir": "false", "create_file": "false", "drop_file": "false",
                               "move_file": "false", "rename_file": "false", "show_files": "false", "edit_file": "false",
                               "config_files": "false"}
        merged_permissions = {**required_permissions, **current_permissions}
        if merged_permissions != current_permissions:
            _api.write_kv(d["api"] / "public" / "permissions.cfg", merged_permissions, 0o600)
    if not (d["base"] / f"{db}.db").exists():
        atomic_write_text(d["base"] / f"{db}.db",
                          json.dumps({"database": db, "tables": {}}, indent=2) + "\n", 0o600)
    if not d["backup_cfg"].exists() or d["backup_cfg"].stat().st_size == 0:
        _backups.write_backup_config(d["backup_cfg"], _backups.default_backup_config())
    if not d["schedule_cfg"].exists() or d["schedule_cfg"].stat().st_size == 0:
        atomic_write_text(d["schedule_cfg"], "backup=false:1h\nbackup_delete=false:1d\n", 0o600)
    if not d["keys_cfg"].exists():
        d["keys_cfg"].touch(mode=0o600)
    if not d["secrets_env"].exists():
        d["secrets_env"].touch(mode=0o600)
    if not d["webhooks_cfg"].exists(): atomic_write_json(d["webhooks_cfg"], {}, 0o600)
    if not d["webhook_secrets"].exists(): atomic_write_json(d["webhook_secrets"], {}, 0o600)
    if not d["webhook_events"].exists(): atomic_write_json(d["webhook_events"], {}, 0o600)
    if not d["connections_cfg"].exists(): atomic_write_json(d["connections_cfg"], {}, 0o600)
    if not d["connection_secrets"].exists(): atomic_write_json(d["connection_secrets"], {}, 0o600)
    _secrets._ensure_secret_master_key(db)
    for secret_path in (d["keys_cfg"], d["secrets_env"], d["webhook_secrets"], d["connection_secrets"]):
        if secret_path.exists() and not secret_path.read_bytes().startswith(_SECRET_FILE_PREFIX):
            atomic_write_bytes(secret_path, secret_path.read_bytes(), 0o600)
    with contextlib.suppress(OSError):
        os.chmod(d["secrets"], 0o700)
        os.chmod(d["keys_cfg"], 0o600)
        os.chmod(d["secrets_env"], 0o600)
    return d


def _read_json_object(path: pathlib.Path) -> dict[str, Any]:
    try:
        value = json.loads(_secrets._read_secret_aware_bytes(path).decode("utf-8")) if path.exists() else {}
    except (OSError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"Cannot read configuration file '{path}': {exc}") from exc
    if not isinstance(value, dict):
        raise ValueError(f"Configuration file '{path}' must contain a JSON object.")
    return value


def parse_interval(value: str) -> int:
    m = re.fullmatch(r"\s*(\d+)\s*(sec|s|min|m|h|d|w|y)?\s*", value.lower())
    if not m:
        raise ValueError("Invalid interval. Use values such as 30sec, 5min, 1h, 1d or 1w.")
    n = int(m.group(1))
    unit = m.group(2) or "sec"
    factors = {"sec": 1, "s": 1, "min": 60, "m": 60, "h": 3600, "d": 86400, "w": 604800, "y": 31536000}
    if n < 1:
        raise ValueError("Interval must be greater than zero.")
    return n * factors[unit]


def parse_bool(value: str) -> str:
    v = value.lower()
    if v not in ("true", "false"):
        raise ValueError("Value must be 'true' or 'false'.")
    return v
