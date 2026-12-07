"""Backups, retention and backup scheduling"""

from __future__ import annotations
import contextlib
import datetime as dt
import hashlib
import hmac
import os
import pathlib
import re
import shutil
import subprocess
import tarfile
import tempfile
from . import api as _api
from . import core as _core
from . import processes as _processes
from . import secrets as _secrets
from . import webhooks as _webhooks
from .constants import BOLD, CYAN, GREEN, RESET, ROOT, YELLOW


# ==========================================================================
# Backups, retention and backup scheduling
# ==========================================================================

def default_backup_config() -> dict[str, dict[str, str]]:
    return {
        "General": {"default_backup_name": "auto", "auto_compression": "true", "verify_integrity": "false", "backup_storage_path": ""},
        "Retention": {"max_backups": "10", "auto_cleanup": "false", "keep_daily": "false", "keep_weekly": "false"},
        "Schedule": {"default_interval": "1h", "background_daemon": "true", "notify_on_completion": "false"},
        "Security": {"encrypt_backups": "false", "storage_permissions": "700", "sign_manifest": "false"},
    }


def write_backup_config(path: pathlib.Path, cfg: dict[str, dict[str, str]]) -> None:
    lines = []
    for section, values in cfg.items():
        lines.append(f"[{section}]")
        lines.extend(f"{k}={v}" for k, v in values.items())
    path.parent.mkdir(parents=True, exist_ok=True)
    _core.atomic_write_text(path, "\n".join(lines) + "\n", 0o600)


def read_backup_config(db: str) -> dict[str, dict[str, str]]:
    d = _core.ensure_db_layout(db)
    cfg = default_backup_config()
    section = None
    for raw in d["backup_cfg"].read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("[") and line.endswith("]"):
            section = line[1:-1]
            cfg.setdefault(section, {})
        elif "=" in line and section:
            k, v = line.split("=", 1)
            cfg.setdefault(section, {})[k.strip()] = v.strip()
    return cfg


def cfg_value(cfg: dict[str, dict[str, str]], key: str, default: str = "") -> str:
    for values in cfg.values():
        if key in values:
            return values[key]
    return default


def backup_directory(db: str, cfg: dict[str, dict[str, str]] | None = None, create: bool = True) -> pathlib.Path:
    """Return the per-database backup directory, optionally on another filesystem.

    A configured external path must already exist and reside on a different
    filesystem from db_manage. This prevents a missing secondary disk from
    silently becoming an ordinary directory on the primary disk.
    """
    d = _core.dirs(db)
    if cfg is None:
        cfg = read_backup_config(db)
    raw = cfg_value(cfg, "backup_storage_path", "").strip()
    if not raw:
        target = d["backups"]
        if create:
            target.mkdir(parents=True, exist_ok=True)
        return target

    base = pathlib.Path(raw).expanduser()
    if not base.is_absolute():
        raise ValueError("backup_storage_path must be an absolute directory on the secondary disk.")
    try:
        base = base.resolve(strict=True)
    except OSError as exc:
        raise RuntimeError(f"Configured backup storage is unavailable: {raw} ({exc}).") from exc
    if not base.is_dir():
        raise ValueError("backup_storage_path must point to an existing directory.")
    try:
        primary_device = ROOT.resolve().stat().st_dev
        backup_device = base.stat().st_dev
    except OSError as exc:
        raise RuntimeError(f"Cannot verify backup storage filesystem: {exc}") from exc
    if backup_device == primary_device:
        raise ValueError("backup_storage_path must be on a different filesystem from the primary db_manage directory.")
    if not os.access(base, os.W_OK | os.X_OK):
        raise PermissionError(f"Backup storage directory is not writable: {base}")
    target = base / _core.valid_name(db, "database name")
    if create:
        target.mkdir(parents=True, exist_ok=True)
        os.chmod(target, 0o700)
    return target


def validate_backup_storage_path(value: str) -> str:
    value = value.strip()
    if not value:
        return ""
    base = pathlib.Path(value).expanduser()
    if not base.is_absolute():
        raise ValueError("backup_storage_path must be an absolute path. Use an empty value to restore local storage.")
    if not base.exists() or not base.is_dir():
        raise ValueError("The selected backup_storage_path must already exist and be mounted.")
    resolved = base.resolve(strict=True)
    if resolved.stat().st_dev == ROOT.resolve().stat().st_dev:
        raise ValueError("The selected directory is on the primary filesystem. Choose a directory on the secondary disk.")
    if not os.access(resolved, os.W_OK | os.X_OK):
        raise PermissionError(f"The selected directory is not writable: {resolved}")
    return str(resolved)


def migrate_backup_files(old_dir: pathlib.Path, new_dir: pathlib.Path) -> int:
    """Copy existing backup archives/manifests to the newly selected store."""
    if old_dir.resolve() == new_dir.resolve():
        return 0
    if not old_dir.is_dir():
        return 0
    new_dir.mkdir(parents=True, exist_ok=True)
    copied = 0
    for item in old_dir.iterdir():
        if not item.is_file():
            continue
        destination = new_dir / item.name
        if not destination.exists():
            shutil.copy2(item, destination)
            copied += 1
    return copied


def backup_candidates(db: str) -> list[pathlib.Path]:
    bdir = backup_directory(db, read_backup_config(db))
    files = [p for p in bdir.iterdir() if p.is_file() and p.suffix in (".tar", ".gz", ".enc") and not p.name.endswith((".sha256", ".sig"))]
    # .tar.gz has suffix .gz; .enc is encrypted.
    return sorted(files, key=lambda p: p.stat().st_mtime)


def archive_base(path: pathlib.Path) -> str:
    n = path.name
    for suffix in (".tar.gz.enc", ".tar.enc", ".tar.gz", ".tar"):
        if n.endswith(suffix): return n[:-len(suffix)]
    return path.stem


def apply_storage_permissions(db: str, cfg: dict[str, dict[str, str]]) -> None:
    raw = cfg_value(cfg, "storage_permissions", "700")
    if not re.fullmatch(r"0?[0-7]{3}", raw): raise ValueError("storage_permissions must be an octal mode such as 700 or 600.")
    mode = int(raw, 8)
    bdir = backup_directory(db, cfg)
    # The directory must retain owner write/execute rights so the manager can
    # create, enumerate and remove archives even when a restrictive file mode is chosen.
    directory_mode = mode | 0o300
    with contextlib.suppress(OSError): os.chmod(bdir, directory_mode)
    for f in bdir.iterdir():
        if f.is_file():
            with contextlib.suppress(OSError): os.chmod(f, mode & 0o666)


def run_cleanup(db: str, cfg: dict[str, dict[str, str]], write_log=None) -> int:
    files = backup_candidates(db)
    max_backups = int(cfg_value(cfg, "max_backups", "10"))
    if max_backups < 1: max_backups = 1
    keep_daily = cfg_value(cfg, "keep_daily", "false").lower() == "true"
    keep_weekly = cfg_value(cfg, "keep_weekly", "false").lower() == "true"
    protected: set[pathlib.Path] = set()
    if keep_daily:
        by_day: dict[str, pathlib.Path] = {}
        for p in files:
            day = dt.datetime.fromtimestamp(p.stat().st_mtime).date().isoformat()
            if day not in by_day or p.stat().st_mtime > by_day[day].stat().st_mtime: by_day[day] = p
        protected.update(by_day.values())
    if keep_weekly:
        by_week: dict[tuple[int, int], pathlib.Path] = {}
        for p in files:
            iso = dt.datetime.fromtimestamp(p.stat().st_mtime).isocalendar()
            key = (iso.year, iso.week)
            if key not in by_week or p.stat().st_mtime > by_week[key].stat().st_mtime: by_week[key] = p
        protected.update(by_week.values())
    keep = set(protected)
    for p in reversed(files):
        if len(keep) >= max(max_backups, len(protected)): break
        keep.add(p)
    removed = 0
    for p in files:
        if p not in keep:
            for side in (p.with_name(p.name + ".sha256"), p.with_name(p.name + ".sig")):
                with contextlib.suppress(FileNotFoundError): side.unlink()
            with contextlib.suppress(OSError):
                p.unlink()
                removed += 1
                _webhooks.emit_webhook_event(db, "backup.deleted", {"name": archive_base(p), "retention": True})
    if write_log: write_log(f"[BCKUP_DEL] Retention cleanup completed; removed {removed} backup(s).")
    return removed


def create_backup(db: str, name: str | None = None, force: bool = False, automated: bool = False,
                  logger=None) -> pathlib.Path:
    d = _core.ensure_db_layout(db)
    cfg = read_backup_config(db)
    prefix = cfg_value(cfg, "default_backup_name", "auto") or "auto"
    if not name:
        name = f"{prefix}-{dt.datetime.now().strftime('%Y-%m-%d_%H-%M-%S')}"
    _core.valid_backup_name(name)
    compressed = cfg_value(cfg, "auto_compression", "true").lower() == "true"
    encrypt = cfg_value(cfg, "encrypt_backups", "false").lower() == "true"
    verify = cfg_value(cfg, "verify_integrity", "false").lower() == "true"
    sign = cfg_value(cfg, "sign_manifest", "false").lower() == "true"
    suffix = ".tar.gz" if compressed else ".tar"
    if encrypt: suffix += ".enc"
    backup_dir = backup_directory(db, cfg)
    target = backup_dir / (name + suffix)
    if target.exists() and not force: raise FileExistsError(f"Backup '{name}' already exists. Use --force to overwrite it.")
    backup_dir.mkdir(parents=True, exist_ok=True)
    tmp_tar = None
    try:
        fd, tmp_name = tempfile.mkstemp(prefix=".backup-", suffix=".tar.gz" if compressed else ".tar", dir=backup_dir)
        os.close(fd); tmp_tar = pathlib.Path(tmp_name)
        mode = "w:gz" if compressed else "w"
        with tarfile.open(tmp_tar, mode) as tar:
            def archive_filter(info):
                rel = info.name
                if rel == f"{db}/backups" or rel.startswith(f"{db}/backups/"):
                    return None
                if rel.endswith("/secrets/backup_encryption.key") or rel.endswith("/secrets/backup_manifest.key"):
                    return None
                if rel.endswith("/secrets/.secrets_master.key"):
                    return None
                if rel.endswith(".cdbm") or "/secrets/remote_access_" in rel:
                    return None
                if rel.endswith("/secrets/connections.json") or rel.endswith("/secrets/conn_secrets.json"):
                    return None
                if rel.endswith(".pid") or rel.endswith(".log"):
                    return None
                return info
            tar.add(d["base"], arcname=db, filter=archive_filter)
        if encrypt:
            password_file = _secrets.key_file(db, "backup_encryption.key")
            _secrets.ensure_secret_file(password_file)
            enc_tmp = tmp_tar.with_suffix(tmp_tar.suffix + ".enc")
            run = subprocess.run(["openssl", "enc", "-aes-256-cbc", "-salt", "-pbkdf2", "-in", str(tmp_tar),
                                  "-out", str(enc_tmp), "-pass", f"file:{password_file}"], capture_output=True, text=True)
            if run.returncode: raise RuntimeError("Backup encryption failed: " + run.stderr.strip())
            tmp_tar.unlink(); tmp_tar = enc_tmp
        if target.exists(): target.unlink()
        tmp_tar.replace(target); tmp_tar = None
        os.chmod(target, int(cfg_value(cfg, "storage_permissions", "700"), 8))
        digest = hashlib.sha256(target.read_bytes()).hexdigest()
        if verify:
            target.with_name(target.name + ".sha256").write_text(f"{digest}  {target.name}\n", encoding="utf-8")
        if sign:
            secret = _secrets.ensure_secret_file(_secrets.key_file(db, "backup_manifest.key"))
            signature = hmac.new(secret, digest.encode(), hashlib.sha256).hexdigest()
            target.with_name(target.name + ".sig").write_text(signature + "\n", encoding="ascii")
        if cfg_value(cfg, "auto_cleanup", "false").lower() == "true":
            run_cleanup(db, cfg, logger)
        apply_storage_permissions(db, cfg)
        if automated:
            _webhooks.emit_webhook_event(db, "backup.created", {"name": name, "automated": True})
        message = f"[BACKUP] Backup '{name}' created successfully ({target.name})."
        if logger: logger(message)
        else: _core.cprint(message)
        if cfg_value(cfg, "notify_on_completion", "false").lower() == "true":
            subprocess.run(["notify-send", "Custom DB Manager", f"Backup {name} completed"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return target
    finally:
        if tmp_tar:
            with contextlib.suppress(FileNotFoundError): tmp_tar.unlink()


def find_backup(db: str, name: str) -> pathlib.Path:
    _core.valid_backup_name(name)
    matches = [p for p in backup_candidates(db) if archive_base(p) == name]
    if not matches: raise FileNotFoundError(f"Backup '{name}' does not exist in database '{db}'.")
    return matches[-1]


def verify_backup_file(db: str, path: pathlib.Path) -> None:
    cfg = read_backup_config(db)
    checksum = path.with_name(path.name + ".sha256")
    signature = path.with_name(path.name + ".sig")
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    checks_requested = (cfg_value(cfg, "verify_integrity", "false").lower() == "true" or checksum.exists()
                        or cfg_value(cfg, "sign_manifest", "false").lower() == "true" or signature.exists())
    try:
        if cfg_value(cfg, "verify_integrity", "false").lower() == "true" or checksum.exists():
            if not checksum.exists(): raise RuntimeError("Integrity verification is enabled, but the SHA-256 manifest is missing.")
            expected = checksum.read_text(encoding="utf-8").split()[0]
            if not hmac.compare_digest(digest, expected): raise RuntimeError("Backup integrity check failed (SHA-256 mismatch).")
        if cfg_value(cfg, "sign_manifest", "false").lower() == "true" or signature.exists():
            if not signature.exists(): raise RuntimeError("Backup signature is missing.")
            secret = _secrets.ensure_secret_file(_secrets.key_file(db, "backup_manifest.key"))
            expected_sig = hmac.new(secret, digest.encode(), hashlib.sha256).hexdigest()
            if not hmac.compare_digest(signature.read_text().strip(), expected_sig): raise RuntimeError("Backup signature validation failed.")
    except Exception as exc:
        _webhooks.emit_webhook_event(db, "backup.integrity_failed", {"backup": path.name, "error": str(exc)})
        raise
    if checks_requested:
        _webhooks.emit_webhook_event(db, "backup.integrity_verified", {"backup": path.name, "sha256": digest})


def decrypt_backup(db: str, path: pathlib.Path, out_path: pathlib.Path) -> pathlib.Path:
    if not path.name.endswith(".enc"):
        shutil.copy2(path, out_path); return out_path
    password_file = _secrets.key_file(db, "backup_encryption.key")
    if not password_file.exists(): raise RuntimeError("The database backup encryption key is missing; this archive cannot be decrypted.")
    result = subprocess.run(["openssl", "enc", "-d", "-aes-256-cbc", "-pbkdf2", "-in", str(path),
                             "-out", str(out_path), "-pass", f"file:{password_file}"], capture_output=True, text=True)
    if result.returncode: raise RuntimeError("Backup decryption failed: " + result.stderr.strip())
    return out_path


def safe_extract_db(archive: pathlib.Path, temp_dir: pathlib.Path, db: str) -> pathlib.Path:
    with tarfile.open(archive, "r:*") as tar:
        members = tar.getmembers()
        for m in members:
            p = pathlib.PurePosixPath(m.name)
            if p.is_absolute() or ".." in p.parts or not p.parts or p.parts[0] != db:
                raise RuntimeError("Backup archive contains an unsafe or unexpected path.")
        tar.extractall(temp_dir, members=members, filter="data")
    restored = temp_dir / db
    if not restored.is_dir() or not (restored / f"{db}.db").exists():
        raise RuntimeError("Backup archive does not contain a valid database structure.")
    return restored


def restore_backup(db: str, name: str, force: bool = False) -> None:
    d = _core.ensure_db_layout(db)
    active_backup_cfg = read_backup_config(db)
    active_backup_store = backup_directory(db, active_backup_cfg)
    active_storage_path = cfg_value(active_backup_cfg, "backup_storage_path", "")
    archive = find_backup(db, name)
    if not force:
        answer = input(f"Warning: Restore backup '{name}' and replace current database '{db}'? (yes/no): ").strip().lower()
        if answer != "yes":
            _core.cprint("Action cancelled.", YELLOW); return
    verify_backup_file(db, archive)
    active_apis = _api.running_api_types(db)
    schedule_was_active = {}
    schedule_values = {}
    for line in d["schedule_cfg"].read_text(encoding="utf-8", errors="replace").splitlines():
        if "=" in line:
            fn, val = line.split("=", 1)
            status, _, interval = val.partition(":")
            schedule_values[fn.strip()] = (status.strip(), interval.strip())
            schedule_was_active[fn.strip()] = _processes.process_alive(d["secrets"] / f"backup_{fn.strip()}.pid")
    persistent_keys = {}
    for secret_name in ("backup_encryption.key", "backup_manifest.key", ".secrets_master.key"):
        secret_path = d["secrets"] / secret_name
        if secret_path.exists(): persistent_keys[secret_name] = secret_path.read_bytes()
    for kind in ("public", "secret"):
        _processes.stop_pid_file(d["api"] / kind / "api.pid")
    for kind in ("backup", "backup_delete"):
        _processes.stop_backup_worker(db, kind)
    preserve_local_backups = active_backup_store.resolve() == d["backups"].resolve()
    with tempfile.TemporaryDirectory(prefix="customdb-restore-") as td:
        temp = pathlib.Path(td)
        decoded = temp / "restore.tar"
        decrypt_backup(db, archive, decoded)
        unpack = temp / "unpack"; unpack.mkdir()
        restored = safe_extract_db(decoded, unpack, db)
        preserved_backups = temp / "backups-preserved"
        if preserve_local_backups and d["backups"].exists():
            shutil.move(str(d["backups"]), str(preserved_backups))
        old = temp / "previous-database"
        if d["base"].exists(): shutil.move(str(d["base"]), str(old))
        try:
            shutil.move(str(restored), str(d["base"]))
            if preserved_backups.exists(): shutil.move(str(preserved_backups), str(d["backups"]))
            master_key_data = persistent_keys.get(".secrets_master.key")
            if master_key_data is not None:
                master_key_path = d["secrets"] / ".secrets_master.key"
                master_key_path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
                master_key_path.write_bytes(master_key_data)
                os.chmod(master_key_path, 0o600)
            _core.ensure_db_layout(db)
            # Keep the currently selected secondary-disk destination across restore.
            restored_cfg = read_backup_config(db)
            for section_values in restored_cfg.values():
                if "backup_storage_path" in section_values:
                    section_values["backup_storage_path"] = active_storage_path
            if not any("backup_storage_path" in values for values in restored_cfg.values()):
                restored_cfg.setdefault("General", {})["backup_storage_path"] = active_storage_path
            write_backup_config(d["backup_cfg"], restored_cfg)
            for secret_name, secret_data in persistent_keys.items():
                secret_path = d["secrets"] / secret_name
                secret_path.write_bytes(secret_data); os.chmod(secret_path, 0o600)
        except Exception:
            with contextlib.suppress(Exception):
                if d["base"].exists(): shutil.rmtree(d["base"])
                if old.exists(): shutil.move(str(old), str(d["base"]))
                if preserved_backups.exists(): shutil.move(str(preserved_backups), str(d["backups"]))
            raise
    for kind in active_apis:
        try: _api.api_start(db, kind)
        except Exception as exc: _core.cprint(f"Warning: API ({kind}) was not restarted: {exc}", YELLOW)
    restored_schedule = {}
    for line in d["schedule_cfg"].read_text(encoding="utf-8", errors="replace").splitlines():
        if "=" in line:
            fn, val = line.split("=", 1); status, _, interval = val.partition(":")
            restored_schedule[fn.strip()] = (status.strip(), interval.strip())
    for func, was_active in schedule_was_active.items():
        status, interval = restored_schedule.get(func, ("false", ""))
        if was_active and status == "true" and interval:
            with contextlib.suppress(Exception): _processes.start_worker(db, func, interval)
    # Match the CLI's internal clear behavior: redraw its startup banner instead
    # of invoking the operating-system clear utility and leaving a blank screen.
    _core.show_cli_banner()
    _core.cprint(f"All active API processes were stopped, database files were replaced, and backup '{name}' was restored successfully.")


def delete_backup(db: str, name: str) -> None:
    path = find_backup(db, name)
    path.unlink()
    for suffix in (".sha256", ".sig"):
        with contextlib.suppress(FileNotFoundError): path.with_name(path.name + suffix).unlink()
    _core.cprint(f"Backup '{name}' deleted successfully.")


def show_backups(db: str) -> None:
    files = backup_candidates(db)
    print(f"{CYAN}{BOLD}Available Backups for '{db}':{RESET}")
    if not files:
        print("  (No backups found)"); return
    headers = ("BACKUP NAME", "SIZE", "DATE")
    rows = []
    for p in files:
        size = p.stat().st_size
        human = f"{size / (1024*1024):.2f} MB" if size >= 1024*1024 else f"{size / 1024:.1f} KB"
        stamp = dt.datetime.fromtimestamp(p.stat().st_mtime).strftime("%Y-%m-%d %H:%M:%S")
        rows.append((archive_base(p), human, stamp))
    widths = [max(len(headers[i]), *(len(r[i]) for r in rows)) for i in range(3)]
    print("┌" + "┬".join("─" * (w + 2) for w in widths) + "┐")
    print("│ " + " │ ".join(f"{headers[i]:<{widths[i]}}" for i in range(3)) + " │")
    print("├" + "┼".join("─" * (w + 2) for w in widths) + "┤")
    for row in rows:
        print("│ " + " │ ".join(f"{row[i]:<{widths[i]}}" for i in range(3)) + " │")
    print("└" + "┴".join("─" * (w + 2) for w in widths) + "┘")


def backup_configs(db: str, args: list[str]) -> None:
    d = _core.ensure_db_layout(db)
    cfg = read_backup_config(db)
    if not args:
        print(f"{CYAN}{BOLD}Categorized Backup System Configurations ({db}):{RESET}")
        for section, values in cfg.items():
            print(f"\n  {YELLOW}[{section}]{RESET}")
            for k, v in values.items(): print(f"    - {CYAN}{k}{RESET}: {GREEN}{v}{RESET}")
        print("\nUse: backup_configs <key> [value]")
        return
    known_keys = {k for group in cfg.values() for k in group}
    if len(args) == 1:
        if args[0] not in known_keys: raise ValueError(f"Backup configuration key '{args[0]}' does not exist.")
        _core.cprint(f"{args[0]}={cfg_value(cfg, args[0])}", CYAN)
        if args[0] == "backup_storage_path":
            _core.cprint("An empty value uses db_manage/database/<database>/backups; an external path stores files in <path>/<database>.", YELLOW)
        return
    if len(args) != 2: raise ValueError("Usage: backup_configs <cfg> [val]")
    key, value = args
    known = {k for group in cfg.values() for k in group}
    if key not in known: raise ValueError(f"Backup configuration key '{key}' does not exist.")
    old_backup_dir = None
    if key == "backup_storage_path":
        try:
            old_backup_dir = backup_directory(db, cfg)
        except Exception:
            old_backup_dir = None
        value = validate_backup_storage_path(value)
    boolean_keys = {"auto_compression", "verify_integrity", "auto_cleanup", "keep_daily", "keep_weekly",
                    "background_daemon", "notify_on_completion", "encrypt_backups", "sign_manifest"}
    if key in boolean_keys: value = _core.parse_bool(value)
    elif key == "max_backups":
        if not value.isdigit() or int(value) < 1: raise ValueError("max_backups must be an integer >= 1.")
    elif key == "default_backup_name": _core.valid_backup_name(value)
    elif key == "default_interval": _core.parse_interval(value)
    elif key == "storage_permissions":
        if not re.fullmatch(r"0?[0-7]{3}", value): raise ValueError("storage_permissions must be an octal mode such as 700 or 600.")
    for group in cfg.values():
        if key in group: group[key] = value
    new_backup_dir = backup_directory(db, cfg)
    moved_count = 0
    if key == "backup_storage_path" and old_backup_dir is not None:
        moved_count = migrate_backup_files(old_backup_dir, new_backup_dir)
    write_backup_config(d["backup_cfg"], cfg)
    apply_storage_permissions(db, cfg)
    _core.cprint(f"Backup configuration '{key}' updated successfully to '{value}'.")
    if key == "backup_storage_path":
        _core.cprint(f"Backup destination: {new_backup_dir}", CYAN)
        if moved_count: _core.cprint(f"Copied {moved_count} existing backup file(s) to the new destination.")
    if key == "encrypt_backups":
        if value == "true": _secrets.ensure_secret_file(_secrets.key_file(db, "backup_encryption.key")); _core.cprint("A private encryption key was created for this database.", YELLOW)
    if key == "sign_manifest" and value == "true": _secrets.ensure_secret_file(_secrets.key_file(db, "backup_manifest.key"))


def backup_schedule(db: str, args: list[str]) -> None:
    d = _core.ensure_db_layout(db)
    if not args:
        print(f"{CYAN}{BOLD}Backup Schedule Functions ({db}):{RESET}")
        for line in d["schedule_cfg"].read_text(encoding="utf-8").splitlines():
            if not line.strip() or "=" not in line: continue
            name, val = line.split("=", 1)
            status, _, interval = val.partition(":")
            pid = d["secrets"] / f"backup_{name}.pid"
            proc = str(_processes.pid_value(pid)) if _processes.process_alive(pid) else "Stopped"
            viewer = d["secrets"] / f"backup_{name}_viewer.pid"
            viewer_status = "Open" if _processes.process_alive(viewer) else "Closed"
            print(f"  - {CYAN}{name}{RESET} -> Status: {YELLOW}{status}{RESET}, Interval: {interval}, Process: {proc}, Log CLI: {viewer_status}")
        return
    if len(args) not in (2, 3): raise ValueError("Usage: backup_schedule <backup|backup_delete> <true|false> [interval]")
    func, status = args[0], _core.parse_bool(args[1])
    if func not in ("backup", "backup_delete"): raise ValueError("Function must be 'backup' or 'backup_delete'.")
    cfg = read_backup_config(db)
    default = cfg_value(cfg, "default_interval", "1h") if func == "backup" else "1d"
    interval = args[2] if len(args) == 3 else default
    _core.parse_interval(interval)
    entries: dict[str, str] = {}
    for line in d["schedule_cfg"].read_text(encoding="utf-8", errors="replace").splitlines():
        if "=" in line:
            k, v = line.split("=", 1); entries[k.strip()] = v.strip()
    entries[func] = f"{status}:{interval}"
    _core.atomic_write_text(d["schedule_cfg"], "".join(f"{k}={v}\n" for k, v in entries.items()), 0o600)
    pid_file = d["secrets"] / f"backup_{func}.pid"
    if status == "true":
        _processes.stop_backup_worker(db, func)
        _processes.start_worker(db, func, interval)
    else:
        # Disable means stop both the hidden worker and its visible log CLI.
        _processes.stop_backup_worker(db, func)
        _core.cprint(f"Backup function '{func}' disabled successfully; its worker and log CLI were closed.")
