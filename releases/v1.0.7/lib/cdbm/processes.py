"""Managed processes and background workers"""

from __future__ import annotations
import contextlib
import datetime as dt
import json
import os
import pathlib
import shlex
import shutil
import signal
import subprocess
import threading
import time
import uuid
from . import backups as _backups
from . import core as _core
from . import webhooks as _webhooks
from .constants import ADDON_ROOT, DB_ROOT, GREEN, RESET, ROOT, SHELL_SCRIPT, YELLOW


# ==========================================================================
# Managed processes and background workers
# ==========================================================================

def process_meta_path(pid_file: pathlib.Path) -> pathlib.Path:
    return pid_file.with_name(pid_file.name + ".meta.json")


def read_proc_stat(pid: int) -> dict[str, int] | None:
    try:
        raw = pathlib.Path(f"/proc/{pid}/stat").read_text(encoding="utf-8")
        close = raw.rfind(")")
        fields = raw[close + 2:].split()
        return {"ppid": int(fields[1]), "pgid": int(fields[2]), "start_ticks": int(fields[19])}
    except (OSError, ValueError, IndexError):
        return None


def proc_cmdline(pid: int) -> list[str]:
    try:
        raw = pathlib.Path(f"/proc/{pid}/cmdline").read_bytes()
        return [x.decode("utf-8", errors="replace") for x in raw.split(b"\0") if x]
    except OSError:
        return []


def process_token_pids(token: str) -> list[int]:
    """Find every live process carrying this service's unique token.

    Unlike killing only the Bash PID, this also finds the embedded Python
    interpreter and terminal shells even when a desktop terminal reparents
    them into a different process group.
    """
    if not token:
        return []
    expected = f"DBM_PROCESS_TOKEN={token}".encode()
    found: list[int] = []
    try:
        entries = list(pathlib.Path("/proc").iterdir())
    except OSError:
        return found
    for entry in entries:
        if not entry.name.isdigit():
            continue
        try:
            env = (entry / "environ").read_bytes().split(b"\0")
            if expected in env:
                found.append(int(entry.name))
        except (OSError, ValueError):
            continue
    return found


def process_group_has_token(pgid: int, token: str) -> bool:
    return any((info := read_proc_stat(pid)) and info["pgid"] == pgid
               for pid in process_token_pids(token))


def pid_value(pid_file: pathlib.Path) -> int | None:
    try:
        raw = pid_file.read_text(encoding="utf-8").strip()
        if raw.startswith("{"):
            raw = str(json.loads(raw).get("pid", ""))
        return int(raw)
    except (OSError, ValueError, TypeError, json.JSONDecodeError):
        return None


def write_managed_pid(pid_file: pathlib.Path, proc: subprocess.Popen, token: str, role: str) -> None:
    info = read_proc_stat(proc.pid)
    if not info:
        raise RuntimeError(f"Could not read process identity for PID {proc.pid}.")
    pid_file.parent.mkdir(parents=True, exist_ok=True)
    _core.atomic_write_text(pid_file, f"{proc.pid}\n", 0o600)
    meta = {
        "pid": proc.pid,
        "pgid": info["pgid"],
        "start_ticks": info["start_ticks"],
        "token": token,
        "role": role,
        "script": str(SHELL_SCRIPT),
    }
    meta_path = process_meta_path(pid_file)
    _core.atomic_write_text(meta_path, json.dumps(meta, indent=2) + "\n", 0o600)
    os.chmod(pid_file, 0o600)
    os.chmod(meta_path, 0o600)


def remove_managed_pid(pid_file: pathlib.Path, token: str | None = None) -> None:
    meta_path = process_meta_path(pid_file)
    if token and meta_path.exists():
        try:
            if json.loads(meta_path.read_text(encoding="utf-8")).get("token") != token:
                return
        except Exception:
            return
    with contextlib.suppress(FileNotFoundError): pid_file.unlink()
    with contextlib.suppress(FileNotFoundError): meta_path.unlink()


def _is_embedded_manager_script(candidate: str) -> bool:
    try:
        path = pathlib.Path(candidate)
        if not path.is_file() or path.suffix.lower() != ".sh":
            return False
        content = path.read_text(encoding="utf-8", errors="ignore")
        return "#__DBM_PYTHON_BEGIN__" in content and "--db-manager-internal" in content
    except OSError:
        return False


def legacy_managed_command(pid: int, pid_file: pathlib.Path) -> bool:
    """Identify this application's older PID-file formats without trusting PID alone."""
    cmd = proc_cmdline(pid)
    if not cmd:
        return False
    if pid_file.name == "api.pid":
        api_type = pid_file.parent.name
        db = pid_file.parents[2].name
        # Previous unified editions ran `bash <manager.sh> --db-manager-internal --serve ...`.
        embedded = any(_is_embedded_manager_script(item) for item in cmd)
        if embedded and "--db-manager-internal" in cmd and "--serve" in cmd:
            return db in cmd and api_type in cmd
        # Earlier editions ran Python directly from the database's server.py.
        legacy_server = str(pid_file.parent / "server.py")
        return legacy_server in cmd and "server.py" in " ".join(cmd)
    if pid_file.name.startswith("backup_") and pid_file.name.endswith(".pid"):
        func = pid_file.name[len("backup_"):-len(".pid")]
        embedded = any(_is_embedded_manager_script(item) for item in cmd)
        if embedded and "--db-manager-internal" in cmd and "--worker" in cmd:
            # Database-scoped worker PID files carry the database in their path.
            if pid_file.parent.parent.name == "secrets" and pid_file.parent.parent.parent.name == "database":
                db = pid_file.parent.parent.parent.name
                return db in cmd and func in cmd
            # Old global workers had no database-scoped folder; match function and script.
            return func in cmd
        # The initial manager launched the generated backup_server.py directly.
        legacy_worker = str(pid_file.parent / "backup_server.py")
        return legacy_worker in cmd and func in cmd
    return False


def process_alive(pid_file: pathlib.Path) -> bool:
    if not pid_file.exists():
        return False
    pid = pid_value(pid_file)
    if pid is None:
        remove_managed_pid(pid_file)
        return False
    meta_path = process_meta_path(pid_file)
    if meta_path.exists():
        try:
            meta = json.loads(meta_path.read_text(encoding="utf-8"))
            pgid = int(meta.get("pgid", pid))
            token = str(meta.get("token", ""))
            if token and process_token_pids(token):
                return True
        except (OSError, ValueError, TypeError, json.JSONDecodeError):
            pass
        remove_managed_pid(pid_file)
        return False
    # Compatibility for PIDs created by previous versions: only treat a PID
    # as ours when its command line identifies this exact embedded service.
    return bool(read_proc_stat(pid) and legacy_managed_command(pid, pid_file))


def process_tree(root_pid: int) -> list[int]:
    """Return descendants of root_pid (children first) using /proc PPID data."""
    ppid_map: dict[int, list[int]] = {}
    try:
        entries = pathlib.Path("/proc").iterdir()
        for entry in entries:
            if entry.name.isdigit():
                info = read_proc_stat(int(entry.name))
                if info:
                    ppid_map.setdefault(info["ppid"], []).append(int(entry.name))
    except OSError:
        return [root_pid]
    ordered: list[int] = []
    stack = [(root_pid, False)]
    seen: set[int] = set()
    while stack:
        pid, visited = stack.pop()
        if visited:
            ordered.append(pid)
            continue
        if pid in seen:
            continue
        seen.add(pid)
        stack.append((pid, True))
        for child in ppid_map.get(pid, []):
            stack.append((child, False))
    return ordered


def stop_pid_file(pid_file: pathlib.Path) -> bool:
    if not pid_file.exists() and not process_meta_path(pid_file).exists():
        return False
    pid = pid_value(pid_file)
    meta_path = process_meta_path(pid_file)
    stopped = False
    meta = {}
    if meta_path.exists():
        try:
            meta = json.loads(meta_path.read_text(encoding="utf-8"))
        except Exception:
            meta = {}
    token = str(meta.get("token", ""))
    pgid = int(meta.get("pgid", pid or -1)) if str(meta.get("pgid", pid or -1)).lstrip("-").isdigit() else -1

    # Current managed daemons get a unique environment token and a dedicated
    # process group. Killing the group always terminates the Bash wrapper, the
    # embedded Python interpreter and any subprocesses it spawned.
    managed_pids = process_token_pids(token) if token else []
    if token and managed_pids:
        # Signal each token-owned process, not merely the recorded Bash PID or
        # its process group. This also handles GUI terminal clients that reparent
        # their visible shell into another session/process group.
        for managed_pid in managed_pids:
            with contextlib.suppress(ProcessLookupError, PermissionError):
                os.kill(managed_pid, signal.SIGTERM)
        deadline = time.monotonic() + 2.5
        while time.monotonic() < deadline and process_token_pids(token):
            time.sleep(0.1)
        for managed_pid in process_token_pids(token):
            with contextlib.suppress(ProcessLookupError, PermissionError):
                os.kill(managed_pid, signal.SIGKILL)
        stopped = True
    elif pid and read_proc_stat(pid) and legacy_managed_command(pid, pid_file):
        info = read_proc_stat(pid) or {}
        group = info.get("pgid", -1)
        if group == pid:
            with contextlib.suppress(ProcessLookupError, PermissionError): os.killpg(group, signal.SIGTERM)
            time.sleep(0.25)
            with contextlib.suppress(ProcessLookupError, PermissionError): os.killpg(group, signal.SIGKILL)
        else:
            # Old workers could share the terminal's process group. Never kill
            # that group; terminate only the identified service's process tree.
            tree = process_tree(pid)
            for child in tree:
                with contextlib.suppress(ProcessLookupError, PermissionError): os.kill(child, signal.SIGTERM)
            time.sleep(0.25)
            for child in tree:
                with contextlib.suppress(ProcessLookupError, PermissionError): os.kill(child, signal.SIGKILL)
        stopped = True
    else:
        # Handle the narrow upgrade case where the old Bash parent died but its
        # child Python server remains in the old dedicated process group.
        remaining = process_token_pids(token) if token else []
        if remaining:
            for managed_pid in remaining:
                with contextlib.suppress(ProcessLookupError, PermissionError): os.kill(managed_pid, signal.SIGTERM)
            time.sleep(0.25)
            for managed_pid in process_token_pids(token):
                with contextlib.suppress(ProcessLookupError, PermissionError): os.kill(managed_pid, signal.SIGKILL)
            stopped = True

    remove_managed_pid(pid_file)
    return stopped or pid is not None


def process_env(token: str) -> dict[str, str]:
    env = os.environ.copy()
    env["DB_MANAGER_SCRIPT"] = str(SHELL_SCRIPT)
    env["DBM_PROCESS_TOKEN"] = token
    return env


def stop_backup_worker(db: str, func: str) -> bool:
    d = _core.dirs(db)
    worker_stopped = stop_pid_file(d["secrets"] / f"backup_{func}.pid")
    viewer_stopped = stop_pid_file(d["secrets"] / f"backup_{func}_viewer.pid")
    return worker_stopped or viewer_stopped


def open_log_terminal(db: str, func: str, log_path: pathlib.Path) -> None:
    title = f"Custom DB Manager - {db} - {func}"
    quoted_log = shlex.quote(str(log_path))
    quoted_db = shlex.quote(db)
    shell_cmd = (
        "printf '\\033[0;36m==================================================\\033[0m\\n'; "
        "printf '\\033[1m        CUSTOM DB MANAGER CLI - Version 1.0.7   \\033[0m\\n'; "
        "printf '\\033[0;36m==================================================\\033[0m\\n'; "
        "printf \" Type 'help' for commands or 'exit' to quit.\\n\\n\"; "
        "printf ' Backup monitor for database: %s\\n' " + quoted_db + "; "
        "printf ' Closing this window also closes only the log viewer.\\n\\n'; "
        "tail -n 20 -F " + quoted_log
    )
    viewer_pid = _core.dirs(db)["secrets"] / f"backup_{func}_viewer.pid"
    stop_pid_file(viewer_pid)
    token = uuid.uuid4().hex
    env = process_env(token)
    candidates = []
    if shutil.which("gnome-terminal"):
        candidates.append(["gnome-terminal", "--wait", "--title", title, "--", "bash", "-lc", shell_cmd])
    if shutil.which("konsole"):
        candidates.append(["konsole", "--nofork", "--new-tab", "-p", f"tabtitle={title}", "-e", "bash", "-lc", shell_cmd])
    if shutil.which("xterm"):
        candidates.append(["xterm", "-T", title, "-e", "bash", "-lc", shell_cmd])
    if shutil.which("x-terminal-emulator"):
        candidates.append(["x-terminal-emulator", "-e", "bash", "-lc", shell_cmd])
    for cmd in candidates:
        try:
            proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                    stderr=subprocess.DEVNULL, start_new_session=True,
                                    close_fds=True, env=env)
            time.sleep(0.2)
            if proc.poll() is None:
                write_managed_pid(viewer_pid, proc, token, f"backup-viewer:{db}:{func}")
                return
        except Exception:
            continue
    _core.cprint(f"No graphical terminal was found. Backup logs are being saved to: {log_path}", YELLOW)


def start_worker(db: str, func: str, interval: str) -> None:
    d = _core.ensure_db_layout(db)
    secs = _core.parse_interval(interval)
    pid_file = d["secrets"] / f"backup_{func}.pid"
    if process_alive(pid_file):
        _core.cprint(f"Backup function '{func}' is already active (PID {pid_value(pid_file)}).", YELLOW)
        return
    log_path = d["secrets"] / f"backup_{func}.log"
    log_path.parent.mkdir(parents=True, exist_ok=True)
    log_handle = log_path.open("ab", buffering=0)
    token = uuid.uuid4().hex
    cmd = ["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--worker", db, func, str(secs)]
    # Always use a dedicated session/process group. This makes termination
    # deterministic even when background_daemon is false in older configs.
    proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=log_handle, stderr=log_handle,
                            start_new_session=True, cwd=pathlib.Path.cwd(), close_fds=True,
                            env=process_env(token))
    log_handle.close()
    time.sleep(0.25)
    if proc.poll() is not None:
        raise RuntimeError(f"Backup worker failed to start. Check {log_path}.")
    write_managed_pid(pid_file, proc, token, f"backup-worker:{db}:{func}")
    _core.cprint(f"Backup function '{func}' scheduled successfully with interval {interval} (PID: {proc.pid}).")
    open_log_terminal(db, func, log_path)


def worker_log(message: str) -> None:
    print(f"{GREEN}{message}{RESET}", flush=True)


def worker_enabled(db: str, func: str) -> bool:
    path = _core.dirs(db)["secrets"] / "backup_schedule.cfg"
    try:
        for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
            if "=" not in line: continue
            name, value = line.split("=", 1)
            if name.strip() == func:
                status, _, _interval = value.partition(":")
                return status.strip().lower() == "true"
    except OSError:
        return False
    return False


def worker_main(db: str, func: str, interval: int) -> None:
    _core.ensure_db_layout(db)
    worker_pid_file = _core.dirs(db)["secrets"] / f"backup_{func}.pid"
    viewer_pid_file = _core.dirs(db)["secrets"] / f"backup_{func}_viewer.pid"
    stop_event = threading.Event()
    previous_handlers = {}

    def request_stop(_signum, _frame):
        stop_event.set()

    for sig in (signal.SIGTERM, signal.SIGINT):
        with contextlib.suppress(Exception):
            previous_handlers[sig] = signal.signal(sig, request_stop)

    prefix = "BACKUP" if func == "backup" else "BCKUP_DEL"
    worker_log(f"[{prefix}] Worker started for database '{db}' (interval: {interval}s).")
    try:
        next_run = time.monotonic() + interval
        while not stop_event.is_set():
            if not worker_enabled(db, func):
                worker_log(f"[{prefix}] Schedule changed to false; stopping worker and closing its log CLI.")
                stop_pid_file(viewer_pid_file)
                break
            remaining = next_run - time.monotonic()
            if remaining > 0:
                stop_event.wait(min(1.0, remaining))
                continue
            try:
                if func == "backup":
                    stamp = dt.datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
                    prefix_name = _backups.cfg_value(_backups.read_backup_config(db), "default_backup_name", "auto") or "auto"
                    _backups.create_backup(db, f"{prefix_name}-{stamp}", force=False, automated=True, logger=worker_log)
                else:
                    _backups.run_cleanup(db, _backups.read_backup_config(db), worker_log)
            except Exception as exc:
                worker_log(f"[{prefix}] ERROR: {exc}")
                if func == "backup": _webhooks.emit_webhook_event(db, "backup.failed", {"error": str(exc), "automated": True})
            next_run = time.monotonic() + interval
    finally:
        stop_pid_file(viewer_pid_file)
        remove_managed_pid(worker_pid_file, os.environ.get("DBM_PROCESS_TOKEN"))
        for sig, handler in previous_handlers.items():
            with contextlib.suppress(Exception): signal.signal(sig, handler)


def system_process(db: str | None) -> None:
    found = False
    if DB_ROOT.exists():
        for base in sorted(p for p in DB_ROOT.iterdir() if p.is_dir()):
            name = base.name
            for kind in ("public", "secret"):
                pf = base / "api" / kind / "api.pid"
                if pf.exists():
                    if process_alive(pf):
                        found = True; print(f"  - API Server ({kind}): Database: {name} -> Running, PID: {pid_value(pf)}")
                    else: remove_managed_pid(pf)
            for func in ("backup", "backup_delete"):
                pf = base / "secrets" / f"backup_{func}.pid"
                if pf.exists():
                    if process_alive(pf):
                        found = True; print(f"  - Backup Process: Function: {func}, Database: {name} -> Running, PID: {pid_value(pf)}")
                    else: remove_managed_pid(pf)
                viewer = base / "secrets" / f"backup_{func}_viewer.pid"
                if viewer.exists():
                    if process_alive(viewer):
                        found = True; print(f"  - Backup Log CLI: Function: {func}, Database: {name} -> Open, PID: {pid_value(viewer)}")
                    else: remove_managed_pid(viewer)
    if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink():
        for addon_dir in sorted((path for path in ADDON_ROOT.iterdir() if path.is_dir() and not path.is_symlink()), key=lambda path: path.name.casefold()):
            pid_file = addon_dir / "worker.pid"
            if pid_file.exists():
                if process_alive(pid_file):
                    meta = {}
                    with contextlib.suppress(Exception): meta = json.loads(process_meta_path(pid_file).read_text(encoding="utf-8"))
                    token_state = "verified" if meta.get("token") and process_token_pids(str(meta["token"])) else "unverified"
                    found = True; print(f"  - Addon Worker: {addon_dir.name} -> Running, PID: {pid_value(pid_file)}, DBM_PROCESS_TOKEN: {token_state}")
                else: remove_managed_pid(pid_file)
    if not found: print("  (No active managed processes found)")


def system_terminate(force: bool) -> None:
    if not force:
        answer = input("Warning: terminate all managed processes and remove 'db_manage'. Proceed? (yes/no): ").strip().lower()
        if answer != "yes": _core.cprint("Action cancelled.", YELLOW); return
    if DB_ROOT.exists():
        for base in [p for p in DB_ROOT.iterdir() if p.is_dir()]:
            for kind in ("public", "secret"): stop_pid_file(base / "api" / kind / "api.pid")
            for func in ("backup", "backup_delete"): stop_backup_worker(base.name, func)
        for base in [p for p in DB_ROOT.iterdir() if p.is_dir()]:
            _webhooks.emit_webhook_event(base.name, "system.terminated", {"action": "system_terminate"}, wait=True)
    if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink():
        for addon_dir in [p for p in ADDON_ROOT.iterdir() if p.is_dir() and not p.is_symlink()]:
            stop_pid_file(addon_dir / "worker.pid")
    shutil.rmtree(ROOT, ignore_errors=True)
    (ROOT / "database").mkdir(mode=0o700, parents=True, exist_ok=True)
    (ROOT / "runtime").mkdir(mode=0o700, parents=True, exist_ok=True)
    ADDON_ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(ROOT, 0o700); os.chmod(DB_ROOT, 0o700); os.chmod(ROOT / "runtime", 0o700); os.chmod(ADDON_ROOT, 0o700)
    _core.cprint("System terminated successfully. Managed processes were stopped and db_manage was restored.")
    _core.show_cli_banner()


def _active_managed_processes() -> list[str]:
    active: list[str] = []
    if DB_ROOT.is_dir() and not DB_ROOT.is_symlink():
        for base in DB_ROOT.iterdir():
            if not base.is_dir() or base.is_symlink(): continue
            for api_type in ("public", "secret"):
                pid_file = base / "api" / api_type / "api.pid"
                if process_alive(pid_file): active.append(f"API {base.name}/{api_type} (PID {pid_value(pid_file)})")
            secrets_dir = base / "secrets"
            if secrets_dir.is_dir() and not secrets_dir.is_symlink():
                for pid_file in secrets_dir.glob("backup_*.pid"):
                    if process_alive(pid_file): active.append(f"Backup worker {base.name}/{pid_file.stem} (PID {pid_value(pid_file)})")
    if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink():
        for addon_dir in ADDON_ROOT.iterdir():
            if not addon_dir.is_dir() or addon_dir.is_symlink(): continue
            pid_file = addon_dir / "worker.pid"
            if process_alive(pid_file): active.append(f"Addon worker {addon_dir.name} (PID {pid_value(pid_file)})")
    return active
