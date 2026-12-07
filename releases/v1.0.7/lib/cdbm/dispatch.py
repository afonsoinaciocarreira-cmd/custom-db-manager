"""Command dispatch and entry point"""

from __future__ import annotations
import contextlib
import hmac
import json
import os
import pathlib
import shlex
import shutil
import sys
import threading
from . import addons as _addons
from . import api as _api
from . import backups as _backups
from . import core as _core
from . import keys as _keys
from . import metrics as _metrics
from . import processes as _processes
from . import remote as _remote
from . import secrets as _secrets
from . import storage as _storage
from . import transfer as _transfer
from . import webhooks as _webhooks
from . import workspace as _workspace
from .constants import ADDON_REGISTRY, ADDON_ROOT, CYAN, DB_ROOT, FS_COMMANDS, RED, ROOT, SHELL_SCRIPT, YELLOW


# ==========================================================================
# Command dispatch and entry point
# ==========================================================================

def parse_args(raw: str) -> list[str]:
    # '&' is retained as a legacy separator; normal whitespace is also accepted.
    raw = raw.replace("&", " ")
    try: return shlex.split(raw)
    except ValueError: return raw.split()


def prompt_value(label: str, default: str = "") -> str:
    suffix = f" [{default}]" if default else ""
    value = input(f"{label}{suffix}: ").strip()
    return value or default


def _dispatch_command(db: str, command: str, raw_args: str) -> int:
    """Return 0 when handled, 2 when the original Bash CLI should handle it."""
    _core.migrate_legacy_storage()
    command = command.strip()
    args = parse_args(raw_args)
    try:
        if command in FS_COMMANDS:
            return _workspace._fs_command(db, command, args)
        if command == "addon_list":
            _addons.addon_list(args); return 0
        if command == "addon_status":
            if len(args) != 1: raise ValueError("Usage: addon_status <name>")
            _addons.addon_status(args[0]); return 0
        if command == "addon_start":
            if len(args) != 1: raise ValueError("Usage: addon_start <name>")
            _addons.addon_start(args[0], db); return 0
        if command == "addon_stop":
            if len(args) != 1: raise ValueError("Usage: addon_stop <name>")
            _addons.addon_stop(args[0], db); return 0
        if command == "addon_delete":
            if len(args) != 1: raise ValueError("Usage: addon_delete <name>")
            _addons.addon_delete(args[0], db); return 0
        if command == "addon_install":
            if len(args) != 1: raise ValueError("Usage: addon_install <name|path|url>")
            _addons.addon_install(args[0], db); return 0
        if command == "addon_enable":
            if len(args) != 1: raise ValueError("Usage: addon_enable <name>")
            _addons._addon_set_enabled(args[0], True, db); return 0
        if command == "addon_disable":
            if len(args) != 1: raise ValueError("Usage: addon_disable <name>")
            _addons._addon_set_enabled(args[0], False, db); return 0
        if command == "addon_configs":
            if not args: raise ValueError("Usage: addon_configs <name> [key] [value]")
            _addons.addon_configs(args[0], args[1:], db); return 0
        if command == "addon_secret":
            if len(args) < 2 or len(args) > 3: raise ValueError("Usage: addon_secret <name> <add|remove|list> [key]")
            _addons.addon_secret_command(args[0], args[1], args[2] if len(args) == 3 else None, database=db); return 0
        if command == "create_database":
            parts = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            _storage.db_create(parts, event_db=db); return 0
        if command == "drop_database":
            parts = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            _storage.db_drop(parts, event_db=db); return 0
        if command == "use":
            if len(args) != 1: raise ValueError("Usage: use <name>")
            name = _core.valid_name(args[0], "database name")
            if not (_core.db_dir(name) / f"{name}.db").is_file():
                raise FileNotFoundError(f"Database '{name}' does not exist.")
            _core.ensure_db_layout(name)
            _core.cprint(f"Switched to database: {name}")
            _webhooks.emit_webhook_event(name, "database.selected", {"database": name})
            return 0
        if command == "rename_database":
            rename_args = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            _storage.db_rename(rename_args); return 0
        if command == "system_process":
            if args and args[0] == "kill":
                if len(args) != 2: raise ValueError("Usage: system_process kill <process|pid|addon:<name>>")
                target = args[1]
                killed = False
                if DB_ROOT.exists():
                    for base in [p for p in DB_ROOT.iterdir() if p.is_dir()]:
                        db_name = base.name
                        for api_type in ("public", "secret"):
                            pf = base / "api" / api_type / "api.pid"
                            matches = (target == db_name or target == api_type or target == f"{db_name}-{api_type}"
                                       or (target.isdigit() and _processes.pid_value(pf) == int(target)))
                            if matches and pf.exists():
                                killed = _processes.stop_pid_file(pf) or killed
                        for func in ("backup", "backup_delete"):
                            pf = base / "secrets" / f"backup_{func}.pid"
                            viewer_pf = base / "secrets" / f"backup_{func}_viewer.pid"
                            matches = (target == db_name or target in (func, f"backup_{func}")
                                       or (target.isdigit() and (_processes.pid_value(pf) == int(target) or _processes.pid_value(viewer_pf) == int(target))))
                            if matches:
                                killed = _processes.stop_backup_worker(db_name, func) or killed
                if target.startswith("addon:") or target.startswith("addon-"):
                    addon_name = target.split(":", 1)[1] if target.startswith("addon:") else target[6:]
                    killed = _processes.stop_pid_file(_addons._addon_worker_pid_path(addon_name)) or killed
                elif target.isdigit() and ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink():
                    for addon_dir in ADDON_ROOT.iterdir():
                        if addon_dir.is_dir() and not addon_dir.is_symlink():
                            pid_file = addon_dir / "worker.pid"
                            if _processes.pid_value(pid_file) == int(target):
                                killed = _processes.stop_pid_file(pid_file) or killed
                if not killed:
                    raise FileNotFoundError(f"Managed process '{target}' not found or could not be terminated. Arbitrary system PIDs are not accepted.")
                _core.cprint(f"Managed process '{target}' and its child processes were terminated successfully.")
            else:
                _processes.system_process(db)
            return 0
        if command == "system_terminate": _processes.system_terminate("--force" in args); return 0
        if command == "import":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            dry_run = "--dry-run" in args
            source_args = [x for x in args if x != "--dry-run"]
            if len(source_args) != 1: raise ValueError("Usage: import <path> [--dry-run]")
            _transfer.import_database(db, source_args[0], dry_run=dry_run)
            if dry_run:
                _webhooks.emit_webhook_event(db, "data.dry_run_completed", {"source": source_args[0]})
            return 0
        if command == "export":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _webhooks.emit_webhook_event(db, "data.export_started", {"command": "export"})
            _transfer.export_database(db, args); return 0
        if command == "api_key":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _api.api_key_command(db, args); return 0
        if command == "api_key_add":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _api.api_key_command(db, ["add"] + args); return 0
        if command == "api_key_remove":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _api.api_key_command(db, ["remove"] + args); return 0
        if command == "api_key_list":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _api.api_key_command(db, ["list"]); return 0
        if command in ("api_setup", "api_edit", "api_start", "api_stop", "api_delete", "api_status", "api_request"):
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            if command == "api_request": _api.api_request(db, args); return 0
            api_type = args[0] if args else "public"
            if command in ("api_setup", "api_edit") and len(args) >= 10:
                cfg_path = _api.api_cfg_path(db, api_type)
                name, protocol, address, port_text, debug, key1, key2, allow_query_key, read_only = args[1:10]
                remote_access = args[10].lower() if len(args) >= 11 else "false"
                if protocol not in ("http", "https"): raise ValueError("Protocol must be http or https.")
                if not port_text.isdigit() or not (1 <= int(port_text) <= 65535): raise ValueError("Port must be between 1 and 65535.")
                if debug not in ("true", "false") or allow_query_key not in ("true", "false") or read_only not in ("true", "false") or remote_access not in ("true", "false"):
                    raise ValueError("Debug, AllowQueryKey, ReadOnly and RemoteAccess values must be true or false.")
                if remote_access == "true" and protocol != "https":
                    raise ValueError("Automated remote access requires HTTPS.")
                key1, key2 = _keys.resolve_key(db, key1), _keys.resolve_key(db, key2)
                if not key1 or not key2 or hmac.compare_digest(key1, key2): raise ValueError("Two different, non-empty API keys are required.")
                _api.check_api_port_available(db, api_type, address, int(port_text))
                was_running = _processes.process_alive(cfg_path.parent / "api.pid")
                if was_running: _processes.stop_pid_file(cfg_path.parent / "api.pid")
                _keys.register_key(db, key1); _keys.register_key(db, key2)
                _api.write_kv(cfg_path, {"Name": name, "Protocol": protocol, "Address": address, "Port": port_text,
                                    "ApiDebug": debug, "SecretKey1": key1, "SecretKey2": key2,
                                    "AllowQueryKey": allow_query_key, "ReadOnly": read_only, "RemoteAccess": remote_access}, 0o600)
                auth_file = _remote.ensure_remote_access_authorization(db, api_type, _api.read_kv(cfg_path), rotate=(command == "api_setup"))
                if was_running: _api.api_start(db, api_type)
                if auth_file:
                    _core.cprint(f"CDBM remote authorization generated: {auth_file}", CYAN)
                _core.cprint(f"API ({api_type}) configuration {'created' if command == 'api_setup' else 'updated'} successfully.")
                return 0
            if api_type not in ("public", "secret"): raise ValueError("API type must be 'public' or 'secret'.")
            if command == "api_setup": _api.api_setup(db, api_type)
            elif command == "api_edit": _api.api_edit(db, api_type)
            elif command == "api_start": _api.api_start(db, api_type)
            elif command == "api_stop":
                pid_path = _api.api_cfg_path(db, api_type).parent / "api.pid"
                if not _processes.process_alive(pid_path):
                    _processes.stop_pid_file(pid_path)
                    _core.cprint(f"API ({api_type}) is not currently running.", YELLOW)
                else:
                    _processes.stop_pid_file(pid_path); _core.cprint(f"API ({api_type}) stopped successfully.")
            elif command == "api_delete":
                p = _api.api_cfg_path(db, api_type).parent
                if not (p / "api.cfg").exists(): raise FileNotFoundError(f"API ({api_type}) does not exist.")
                _processes.stop_pid_file(p / "api.pid")
                if p.exists(): shutil.rmtree(p)
                _core.cprint(f"API ({api_type}) deleted successfully.")
            elif command == "api_status": _api.api_status(db, api_type)
            return 0
        if command.startswith("webhook_"):
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _webhooks.webhook_command(db, command, args); return 0
        if command.startswith("conn_"):
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            if command == "conn_list": _remote.conn_list(db); return 0
            if command == "conn_setup": _remote.conn_setup(db, args); return 0
            if command == "conn_edit": _remote.conn_edit(db, args); return 0
            if command == "conn_configs": _remote.conn_configs(db, args); return 0
            if command == "conn_delete": _remote.conn_delete(db, args); return 0
            if command == "conn_test": _remote.conn_status(db, args, test_only=True); return 0
            if command == "conn_status": _remote.conn_status(db, args, test_only=False); return 0
            if command == "conn_secret": _remote.conn_secret_command(db, args); return 0
            raise ValueError(f"Unknown connection command: {command}")
        if command == "backup":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            force = "--force" in args
            names = [x for x in args if x != "--force"]
            if len(names) > 1: raise ValueError("Backup name cannot contain spaces. Usage: backup <name> [--force]")
            backup_name = names[0] if names else None
            if backup_name:
                _core.valid_backup_name(backup_name)
                cfg = _backups.read_backup_config(db)
                suffix = ".tar.gz" if _backups.cfg_value(cfg, "auto_compression", "true").lower() == "true" else ".tar"
                if _backups.cfg_value(cfg, "encrypt_backups", "false").lower() == "true": suffix += ".enc"
                existing = _backups.backup_directory(db, cfg) / (backup_name + suffix)
                if existing.exists() and not force:
                    answer = input(f"Warning: Backup '{backup_name}' already exists and will be overwritten. Proceed? (yes/no): ").strip().lower()
                    if answer != "yes": _core.cprint("Action cancelled.", YELLOW); return 0
                    force = True
            _backups.create_backup(db, backup_name, force=force); return 0
        if command == "backups":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _backups.show_backups(db); return 0
        if command == "backup_restore":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            force = "--force" in args; names = [x for x in args if x != "--force"]
            if len(names) != 1: raise ValueError("Usage: backup_restore <name> [--force]")
            _backups.restore_backup(db, names[0], force); return 0
        if command == "backup_delete":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            force = "--force" in args; names = [x for x in args if x != "--force"]
            if len(names) != 1: raise ValueError("Usage: backup_delete <name> [--force]")
            if not force:
                ans = input(f"Delete backup '{names[0]}'? (yes/no): ").strip().lower()
                if ans != "yes": _core.cprint("Action cancelled.", YELLOW); return 0
            _backups.delete_backup(db, names[0]); return 0
        if command == "backup_schedule":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _backups.backup_schedule(db, args); return 0
        if command == "backup_configs":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _backups.backup_configs(db, args); return 0
        if command == "show_databases":
            _storage.list_databases(); return 0
        if command == "storage_usage":
            _metrics.storage_usage(db, args); return 0
        if command in ("describe", "dump_db"):
            targets = args if command == "describe" and args else ([db] if not args else [args[0]])
            if not targets or targets == ["none"]: raise ValueError("Database name required. Usage: describe <name>")
            for target in targets:
                _storage.database_describe(target, metadata_only=(command == "describe"))
            return 0
        if command == "api_permissions":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _api.api_permissions_command(db, args); return 0
        if command == "show_tables":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _storage.table_show(db, args); return 0
        if command == "select_from":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _storage.select_tables(db, args); return 0
        if command == "search":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _storage.search_table(db, args); return 0
        if command == "index":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _storage.index_command(db, args); return 0
        if command == "insert_into":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            groups = [part.strip() for part in raw_args.split("&") if part.strip()]
            if not groups: raise ValueError('Usage: insert_into <table[,table...]> <column> "<value with spaces>" [<column> "<value>"]')
            for group in groups:
                item_args = parse_args(group)
                if len(item_args) < 3: raise ValueError("insert_into requires a table, at least one column, and one value.")
                tables = _storage._csv_names([item_args[0]])
                for table in tables:
                    _storage.table_insert(db, [table] + item_args[1:])
            return 0
        if command == "create_table":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            parts = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            _storage.table_create(db, parts); return 0
        if command == "drop_table":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            parts = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            _storage.table_drop(db, parts); return 0
        if command == "rename_table":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _storage.table_rename(db, args); return 0
        if command == "create_column":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _storage.column_create(db, args); return 0
        if command == "drop_column":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _storage.column_drop(db, args); return 0
        if command == "show_columns":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            if len(args) != 1: raise ValueError("Usage: show_columns <table[,table...]>")
            _storage.column_show(db, args[0]); return 0
        if command == "rename_column":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            _storage.column_rename(db, args); return 0
        if command == "update":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            if len(args) != 4: raise ValueError('Usage: update <table[,table...]> <column> "<old>" "<new>"')
            for table_name in _storage._csv_names([args[0]]): _storage.update_rows(db, [table_name] + args[1:])
            return 0
        if command == "delete_from":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            if not args: raise ValueError("Usage: delete_from <table[,table...]>")
            for table_name in _storage._csv_names(args):
                _storage.delete_rows(db, [table_name])
            return 0
        if command == "delete_record":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            groups = [parse_args(part) for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else [args]
            for group in groups:
                if group:
                    for table_name in _storage._csv_names([group[0]]): _storage.delete_record_rows(db, [table_name] + group[1:])
            return 0
    except KeyboardInterrupt:
        _core.cprint("Operation cancelled.", YELLOW); return 0
    except Exception as exc:
        _core.cprint(f"Error: {exc}", RED); return 1
    return 2


def _json_read_output(db: str, command: str, args: list[str]) -> bool:
    if command == "addon_list":
        _addons.addon_list(args + ["--json"])
        return True
    if command == "storage_usage":
        _metrics.storage_usage(db, args + ["--json"])
        return True
    if command == "select_from":
        tables, limit, offset, conditions, order_by, descending = _storage._parse_select_options(args)
        if not tables: raise ValueError('Usage: select_from <table[,table...]> [--where="<column>=<value>"] [--order-by=<column>] [--desc] [--limit=N] [--offset=N]')
        results = []
        for table in tables:
            cols, rows, _ = _storage.read_table(db, table)
            total = len(rows)
            rows = _storage._apply_select_filters(cols, rows, conditions, order_by, descending)
            matched = len(rows)
            rows = rows[offset:offset + limit] if limit is not None else rows[offset:]
            results.append({"table": table, "columns": cols, "records": [dict(zip(cols, row)) for row in rows],
                            "total": total, "matched": matched, "limit": limit, "offset": offset,
                            "order_by": order_by, "descending": descending,
                            "where": [{"column": col, "value": val} for col, val in conditions]})
        payload = results[0] if len(results) == 1 else {"tables": results}
        print(json.dumps({"status": "success", "database": db, **payload}, ensure_ascii=False, indent=2))
        return True
    if command == "search":
        if len(args) < 3: raise ValueError('Usage: search <table> <column> "<value>"')
        table, column, value = args[0], args[1], " ".join(args[2:])
        cols, rows, _ = _storage.read_table(db, table)
        matches = _storage.search_rows(db, table, column, value, cols, rows)
        print(json.dumps({"status": "success", "database": db, "table": table, "column": column,
                          "value": value, "total": len(matches),
                          "records": [dict(zip(cols, row)) for row in matches]}, ensure_ascii=False, indent=2))
        return True
    if command == "show_tables":
        tables = sorted(p.name for p in _core.dirs(db)["tables"].iterdir() if p.is_dir())
        print(json.dumps({"status": "success", "database": db, "tables": tables}, ensure_ascii=False, indent=2))
        return True
    if command == "webhook_list" and not args:
        _webhooks.webhook_list(db, as_json=True)
        return True
    if command in {"show_dir", "config_dir", "show_files", "config_files"}:
        return _workspace._fs_command(db, command, args + (["--json"] if "--json" not in args else [])) == 0
    return False


def dispatch(db: str, command: str, raw_args: str) -> int:
    """Execute a database-scoped command and publish success/failure audit events."""
    command = command.strip()
    args = parse_args(raw_args)
    if command.startswith("--conn="):
        connection_name = command.split("=", 1)[1].strip()
        if not connection_name: raise ValueError("--conn requires a registered connection name.")
        if not args: raise ValueError("Use --conn=<name> <command> [arguments].")
        remote_command, remote_args = args[0], args[1:]
        return _remote.connection_execute(db, connection_name, remote_command, remote_args)
    connection_flags = [item for item in args if item.startswith("--conn=")]
    if connection_flags:
        if len(connection_flags) != 1: raise ValueError("Specify exactly one --conn=<name> flag per command.")
        connection_name = connection_flags[0].split("=", 1)[1].strip()
        if not connection_name: raise ValueError("--conn requires a connection name.")
        remote_args = [item for item in args if not item.startswith("--conn=")]
        return _remote.connection_execute(db, connection_name, command, remote_args)
    json_requested = "--json" in args
    if json_requested:
        args = [x for x in args if x != "--json"]
        if db == "none" and command not in {"storage_usage", "addon_list"}:
            _core.cprint("Error: No active database. Use 'use <name>' first.", RED)
            return 1
        try:
            if _json_read_output(db, command, args):
                if command == "select_from":
                    for table_name in _storage._csv_names([x for x in args if not x.startswith("--")]):
                        _webhooks.emit_webhook_event(db, "record.queried", {"table": table_name, "command": command})
                elif command == "search":
                    _webhooks.emit_webhook_event(db, "record.searched", {"table": args[0] if args else "", "command": command})
                elif command == "show_tables":
                    _webhooks.emit_webhook_event(db, "table.listed", {"command": command, "output": "json"})
                elif command == "webhook_list":
                    _webhooks.emit_webhook_event(db, "webhook.listed", {"command": command, "output": "json"})
                return 0
        except Exception as exc:
            failure_event = _command_failure_event(command)
            if failure_event:
                _webhooks.emit_webhook_event(db, failure_event, {"command": command, "error": str(exc)})
            print(json.dumps({"status": "error", "error": str(exc)}, ensure_ascii=False))
            return 1
        print(json.dumps({"status": "error", "error": f"--json is not supported for '{command}'."}, ensure_ascii=False))
        return 1
    result = _dispatch_command(db, command, shlex.join(args))
    if result == 0:
        event_map = {
            "create_table": "table.created", "drop_table": "table.dropped", "rename_table": "table.renamed",
            "create_column": "column.created", "drop_column": "column.dropped", "rename_column": "column.renamed",
            "insert_into": "record.inserted", "select_from": "record.queried", "search": "record.searched",
            "update": "record.updated", "delete_record": "record.deleted", "delete_from": "table.truncated",
            "index": None, "backup": "backup.created", "backups": "backup.listed", "backup_restore": "backup.restored",
            "backup_delete": "backup.deleted", "backup_schedule": "backup.schedule_updated",
            "backup_configs": "backup.config_updated", "export": "data.exported", "import": None,
            "api_setup": "api.configured", "api_edit": "api.updated", "api_start": "api.started",
            "api_stop": "api.stopped", "api_delete": "api.deleted", "api_permissions": "api.permissions_updated",
            "api_key": None, "api_status": "api.status_checked", "api_request": "api.request_succeeded",
            "webhook_setup": "webhook.added", "webhook_start": "webhook.updated",
            "webhook_stop": "webhook.updated", "webhook_delete": "webhook.removed", "webhook_configs": "webhook.updated",
            "webhook_edit": "webhook.updated", "webhook_test": "webhook.test_queued", "webhook_events": "webhook.events_updated",
            "webhook_secret": None, "webhook_list": "webhook.listed", "webhook_status": "webhook.status_checked",
            "system_process": None, "storage_usage": None, "conn_setup": "conn.created", "conn_edit": "conn.updated",
            "conn_configs": "conn.config_updated", "conn_delete": "conn.deleted", "conn_test": "conn.tested",
            "conn_status": "conn.status_checked", "conn_list": "conn.listed", "conn_secret": None,
            "show_databases": "database.listed", "describe": "database.described", "dump_db": "database.dumped",
            "show_tables": "table.listed", "show_columns": "column.listed",
        }
        if command == "webhook_secret" and args:
            event = {"add": "webhook.secret_added", "remove": "webhook.secret_removed", "list": "webhook.secret_listed"}.get(args[0], "webhook.operation_failed")
            _webhooks.emit_webhook_event(db, event, {"action": args[0]})
        elif command == "conn_secret" and args:
            event = {"add": "conn.secret_added", "remove": "conn.secret_removed", "list": "conn.secret_listed"}.get(args[0], "conn.operation_failed")
            _webhooks.emit_webhook_event(db, event, {"action": args[0]})
        elif command == "api_key" and args:
            ev = {"add": "api.key_added", "remove": "api.key_removed", "list": "api.key_listed"}.get(args[0])
            if ev: _webhooks.emit_webhook_event(db, ev, {"action": args[0]})
        elif command == "webhook_configs" and len(args) < 3:
            _webhooks.emit_webhook_event(db, "webhook.config_checked", {"webhook": args[0] if args else ""})
        elif command == "conn_configs" and len(args) < 3:
            _webhooks.emit_webhook_event(db, "conn.config_checked", {"connection": args[0] if args else ""})
        elif command == "index" and len(args) == 2:
            ev = {"on": "index.enabled", "off": "index.disabled", "rebuild": "index.rebuilt", "status": "index.status_checked"}.get(args[1])
            if ev: _webhooks.emit_webhook_event(db, ev, {"table": args[0]})
        elif command == "system_process":
            event = "system.process_killed" if args and args[0] == "kill" else "system.process_listed"
            _webhooks.emit_webhook_event(db, event, {"target": args[1] if len(args) > 1 else ""})
        elif command == "webhook_events":
            _webhooks.emit_webhook_event(db, "webhook.events_updated", {"event": args[0] if args else "", "state": args[1] if len(args) > 1 else ""})
        elif event_map.get(command):
            event = event_map[command]
            if command in {"create_table", "drop_table", "select_from", "delete_from", "show_tables", "create_column", "drop_column", "show_columns", "search", "insert_into", "update", "delete_record"} and args:
                tables = _storage._csv_names([args[0]])
                for table_name in tables:
                    _webhooks.emit_webhook_event(db, event, {"command": command, "table": table_name})
            elif command == "show_databases":
                _webhooks.emit_webhook_event(db, event, {"command": command})
            elif command in {"api_setup", "api_edit"}:
                api_type = args[0] if args else "public"
                remote_state = _api.read_kv(_api.api_cfg_path(db, api_type)).get("RemoteAccess", "false").lower()
                _webhooks.emit_webhook_event(db, event, {"command": command, "api_type": api_type})
                _webhooks.emit_webhook_event(db, "api.remote_access_enabled" if remote_state == "true" else "api.remote_access_disabled",
                                   {"api_type": api_type})
            else:
                _webhooks.emit_webhook_event(db, event, {"command": command})
    else:
        failure_event = _command_failure_event(command)
        if command in {"api_key", "webhook_secret", "conn_secret"} and args:
            action = args[0].lower()
            if command == "api_key":
                failure_event = {"add": "api.key_add_failed", "remove": "api.key_remove_failed", "list": "api.key_list_failed"}.get(action, "api.operation_failed")
            elif command == "webhook_secret":
                failure_event = {"add": "webhook.secret_add_failed", "remove": "webhook.secret_remove_failed", "list": "webhook.secret_list_failed"}.get(action, "webhook.operation_failed")
            else:
                failure_event = {"add": "conn.secret_add_failed", "remove": "conn.secret_remove_failed", "list": "conn.secret_list_failed"}.get(action, "conn.operation_failed")
        elif command == "index" and len(args) > 1:
            failure_event = {"on": "index.enable_failed", "off": "index.disable_failed", "rebuild": "index.rebuild_failed"}.get(args[1].lower(), "index.operation_failed")
        elif command == "system_process" and not (args and args[0] == "kill"):
            failure_event = "system.process_list_failed"
        if failure_event:
            _webhooks.emit_webhook_event(db, failure_event, {"command": command, "error": "Command execution failed."})
        if command in {"api_setup", "api_edit"}:
            api_type = args[0] if args and args[0] in {"public", "secret"} else "public"
            remote_enabled = _api.read_kv(_api.api_cfg_path(db, api_type)).get("RemoteAccess", "false").lower() == "true"
            if remote_enabled:
                _webhooks.emit_webhook_event(db, "api.remote_access_failed", {"api_type": api_type, "command": command})
    return result


def _command_failure_event(command: str) -> str:
    mapping = {
        "create_database": "database.create_failed", "drop_database": "database.drop_failed",
        "rename_database": "database.rename_failed", "use": "database.select_failed",
        "describe": "database.describe_failed", "dump_db": "database.dump_failed",
        "create_table": "table.create_failed", "drop_table": "table.drop_failed",
        "rename_table": "table.rename_failed", "show_tables": "table.query_failed",
        "create_column": "column.create_failed", "drop_column": "column.drop_failed",
        "rename_column": "column.rename_failed", "show_columns": "column.list_failed",
        "insert_into": "record.insert_failed", "select_from": "record.query_failed",
        "search": "record.search_failed", "update": "record.update_failed",
        "delete_record": "record.delete_failed", "delete_from": "table.truncate_failed",
        "index": "index.operation_failed", "import": "data.import_failed", "export": "data.export_failed",
        "backup": "backup.failed", "backups": "backup.list_failed", "backup_restore": "backup.restore_failed",
        "backup_delete": "backup.delete_failed", "backup_schedule": "backup.schedule_update_failed",
        "backup_configs": "backup.config_update_failed", "api_setup": "api.configuration_failed",
        "api_edit": "api.update_failed", "api_start": "api.start_failed", "api_stop": "api.stop_failed",
        "api_delete": "api.delete_failed", "api_permissions": "api.permission_update_failed",
        "api_request": "api.request_failed", "api_status": "api.status_failed",
        "api_key": "api.key_add_failed", "webhook_setup": "webhook.create_failed",
        "webhook_edit": "webhook.update_failed", "webhook_configs": "webhook.update_failed",
        "webhook_delete": "webhook.delete_failed", "webhook_secret": "webhook.secret_add_failed",
        "webhook_events": "webhook.operation_failed", "webhook_test": "webhook.test_failed",
        "webhook_list": "webhook.list_failed", "webhook_status": "webhook.status_failed",
        "webhook_start": "webhook.start_failed", "webhook_stop": "webhook.stop_failed",
        "conn_setup": "conn.create_failed", "conn_edit": "conn.update_failed",
        "conn_configs": "conn.config_failed", "conn_delete": "conn.delete_failed",
        "conn_test": "conn.test_failed", "conn_status": "conn.status_failed", "conn_list": "conn.list_failed",
        "conn_secret": "conn.secret_add_failed", "show_databases": "database.list_failed",
        "system_process": "system.process_kill_failed",
        "addon_install": "addon.install_failed", "addon_start": "addon.start_failed", "addon_stop": "addon.stop_failed",
        "addon_list": "addon.operation_failed", "addon_status": "addon.operation_failed",
        "addon_operation": "addon.operation_failed", "addon_enable": "addon.operation_failed",
        "addon_disable": "addon.operation_failed", "addon_delete": "addon.operation_failed",
        "addon_configs": "addon.operation_failed", "addon_secret": "addon.operation_failed",
        "system_terminate": "system.terminate_failed",
        "create_dir": "directory.create_failed", "drop_dir": "directory.delete_failed",
        "move_dir": "directory.move_failed", "rename_dir": "directory.rename_failed",
        "show_dir": "directory.list_failed", "config_dir": "directory.config_failed",
        "create_file": "file.create_failed", "drop_file": "file.delete_failed",
        "move_file": "file.move_failed", "rename_file": "file.rename_failed",
        "show_files": "file.list_failed", "edit_file": "file.edit_failed", "config_files": "file.config_failed",
    }
    return mapping.get(command, "")


def _auto_repair_workspace() -> None:
    if ROOT.is_symlink() or DB_ROOT.is_symlink() or ADDON_ROOT.is_symlink():
        return
    with contextlib.suppress(OSError):
        ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
        DB_ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
        (ROOT / "runtime").mkdir(mode=0o700, parents=True, exist_ok=True)
        ADDON_ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
        os.chmod(ROOT, 0o700); os.chmod(DB_ROOT, 0o700); os.chmod(ROOT / "runtime", 0o700); os.chmod(ADDON_ROOT, 0o700)
    if DB_ROOT.is_dir() and not DB_ROOT.is_symlink():
        for base in sorted(DB_ROOT.iterdir(), key=lambda item: item.name.casefold()):
            if not base.is_dir() or base.is_symlink(): continue
            try:
                _core.valid_name(base.name, "database name")
                _core.ensure_db_layout(base.name)
                d = _core.dirs(base.name)
                for directory in (d["base"], d["tables"], d["api"], d["secrets"], d["backups"],
                                  d["api"] / "public", d["api"] / "secret"):
                    if directory.exists() and directory.is_dir() and not directory.is_symlink(): os.chmod(directory, 0o700)
                for path in (d["keys_cfg"], d["secrets_env"], d["webhook_secrets"], d["connection_secrets"],
                             d["webhooks_cfg"], d["webhook_events"], d["connections_cfg"], d["backup_cfg"],
                             d["schedule_cfg"], _secrets._secret_master_path(base.name)):
                    if path.exists() and path.is_file() and not path.is_symlink(): os.chmod(path, 0o600)
                for api_type in ("public", "secret"):
                    cfg = d["api"] / api_type / "api.cfg"
                    for path in (cfg, d["api"] / api_type / "permissions.cfg", d["api"] / api_type / "server.key", d["api"] / api_type / "server.pem"):
                        if path.exists() and path.is_file() and not path.is_symlink(): os.chmod(path, 0o600)
                    with contextlib.suppress(Exception): _processes.process_alive(d["api"] / api_type / "api.pid")
                for stale_pid in d["secrets"].glob("backup_*.pid"):
                    with contextlib.suppress(Exception): _processes.process_alive(stale_pid)
                for current, dirs_list, files in os.walk(d["base"], followlinks=False):
                    current_path = pathlib.Path(current)
                    safe_dirs = []
                    for name in dirs_list:
                        directory = current_path / name
                        if directory.is_symlink(): continue
                        if name == "addon-backup":
                            with contextlib.suppress(OSError): os.chmod(directory, 0o700)
                            continue
                        safe_dirs.append(name)
                        with contextlib.suppress(OSError): os.chmod(directory, 0o700)
                    dirs_list[:] = safe_dirs
                    for name in files:
                        path = current_path / name
                        if path.is_symlink(): continue
                        mode = 0o700 if name.endswith(".sh") else 0o600
                        with contextlib.suppress(OSError): os.chmod(path, mode)
            except Exception:
                continue
    runtime = ROOT / "runtime"
    if runtime.is_dir() and not runtime.is_symlink():
        for current, dirs_list, files in os.walk(runtime, followlinks=False):
            current_path = pathlib.Path(current)
            safe_dirs = []
            for name in dirs_list:
                directory = current_path / name
                if directory.is_symlink(): continue
                safe_dirs.append(name)
                with contextlib.suppress(OSError): os.chmod(directory, 0o700)
            dirs_list[:] = safe_dirs
            for name in files:
                path = current_path / name
                if path.is_symlink(): continue
                with contextlib.suppress(OSError): os.chmod(path, 0o600)
        for path in runtime.rglob("*.pid"):
            with contextlib.suppress(Exception): _processes.process_alive(path)
        for path in runtime.rglob("*.pid.meta.json"):
            pid_path = path.with_name(path.name.removesuffix(".meta.json"))
            if not pid_path.exists():
                with contextlib.suppress(OSError): path.unlink()
    if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink():
        addon_backup_root = ADDON_ROOT / "addon-backup"
        if addon_backup_root.is_symlink():
            addon_backup_root = None
        if addon_backup_root is not None:
            addon_backup_root.mkdir(mode=0o700, parents=True, exist_ok=True)
            os.chmod(addon_backup_root, 0o700)
        for current, dirs_list, files in os.walk(ADDON_ROOT, followlinks=False):
            current_path = pathlib.Path(current)
            safe_dirs = []
            for name in dirs_list:
                directory = current_path / name
                if directory.is_symlink(): continue
                if name == "addon-backup":
                    with contextlib.suppress(OSError): os.chmod(directory, 0o700)
                    continue
                safe_dirs.append(name)
                with contextlib.suppress(OSError): os.chmod(directory, 0o700)
            dirs_list[:] = safe_dirs
            for name in files:
                path = current_path / name
                if path.is_symlink(): continue
                with contextlib.suppress(OSError): os.chmod(path, 0o600)
        with contextlib.suppress(OSError): os.chmod(ADDON_ROOT / ".addon_secrets_master.key", 0o600)
        with contextlib.suppress(OSError): os.chmod(ADDON_REGISTRY, 0o600)
        with contextlib.suppress(Exception): _addons.addon_discover()


def _start_background_auto_repair() -> threading.Event | None:
    if SHELL_SCRIPT.name != "cdbm":
        return None
    stop_event = threading.Event()
    def repair_loop() -> None:
        while not stop_event.wait(60):
            with contextlib.suppress(Exception): _auto_repair_workspace()
    threading.Thread(target=repair_loop, name="cdbm-auto-repair", daemon=True).start()
    return stop_event


def main() -> int:
    if len(sys.argv) >= 4 and sys.argv[1] == "--addon-cli-session":
        return _addons.addon_cli_session_main(sys.argv[2], sys.argv[3])
    if len(sys.argv) >= 2 and sys.argv[1] == "--build-addon":
        return _addons.addon_build_command(sys.argv[2:])
    if len(sys.argv) >= 2 and sys.argv[1] == "--complete-addons":
        registry = _addons._addon_registry_read()
        for name in sorted(registry["addons"]): print(name)
        return 0
    if len(sys.argv) >= 2 and sys.argv[1] == "--complete-addon-install":
        registry = _addons._addon_registry_read()
        for name in sorted(registry["addons"]): print(name)
        return 0
    if len(sys.argv) >= 3 and sys.argv[1] == "--complete-addon-config-keys":
        addon_id = _addons._addon_id(sys.argv[2])
        config = _core._read_json_object(_addons._addon_dir(addon_id) / "config.json")
        for name in sorted(config): print(name)
        return 0
    if len(sys.argv) >= 3 and sys.argv[1] == "--complete-addon-secret-keys":
        addon_id = _addons._addon_id(sys.argv[2])
        for name in sorted(_addons._addon_secret_records(addon_id)): print(name)
        return 0
    if len(sys.argv) >= 4 and sys.argv[1] == "--addon-worker":
        return _addons.addon_worker_main(sys.argv[2], sys.argv[3])
    if len(sys.argv) >= 3 and sys.argv[1] == "--complete-api-keys":
        db = _core.valid_name(sys.argv[2], "database name")
        for name, _ in _keys.key_records(db): print(name)
        return 0
    if len(sys.argv) >= 4 and sys.argv[1] == "--complete-secret-names":
        db, kind = _core.valid_name(sys.argv[2], "database name"), sys.argv[3]
        records = _webhooks.webhook_secret_records(db) if kind == "webhook" else _remote.connection_secret_records(db) if kind == "connection" else None
        if records is None: return 2
        for name in records: print(name)
        return 0
    if len(sys.argv) >= 2 and sys.argv[1] == "--lifecycle-check":
        active = _processes._active_managed_processes()
        if active:
            for item in active: print(f"[LIFECYCLE] Active managed process: {item}", file=sys.stderr)
            return 3
        return 0
    if len(sys.argv) >= 2 and sys.argv[1] == "--auto-repair":
        _auto_repair_workspace()
        return 0
    _auto_repair_workspace()
    if len(sys.argv) >= 7 and sys.argv[1] == "--webhook-deliver":
        db, name, event, payload_json, delivery_id = sys.argv[2:7]
        payload = json.loads(payload_json)
        record = _webhooks.webhook_records(db).get(name)
        if record is None: return 0
        _webhooks._deliver_webhook(db, name, record, event, payload, delivery_id)
        return 0
    if len(sys.argv) >= 2 and sys.argv[1] == "--serve":
        repair_stop = _start_background_auto_repair()
        try: _api.server_main(sys.argv[2], sys.argv[3])
        finally:
            if repair_stop is not None: repair_stop.set()
        return 0
    if len(sys.argv) >= 2 and sys.argv[1] == "--worker":
        repair_stop = _start_background_auto_repair()
        try: _processes.worker_main(sys.argv[2], sys.argv[3], int(sys.argv[4]))
        finally:
            if repair_stop is not None: repair_stop.set()
        return 0
    if len(sys.argv) >= 4 and sys.argv[1] == "--remote-exec":
        return _remote.remote_cli_exec(sys.argv[2], sys.argv[3])
    if len(sys.argv) >= 4 and sys.argv[2] == "__noninteractive__":
        db = sys.argv[1]
        tokens = shlex.split(sys.argv[3])
        json_flag = len(sys.argv) >= 5 and sys.argv[4].lower() == "true"
        if not tokens: raise ValueError("The --exec command string is empty.")
        command = tokens[0]
        raw_args = shlex.join(tokens[1:])
        if json_flag and "--json" not in tokens: raw_args = (raw_args + " --json").strip()
        return dispatch(db, command, raw_args)
    if len(sys.argv) < 4: return 2
    return dispatch(sys.argv[1], sys.argv[2], sys.argv[3])
