"""HTTP API server and API configuration"""

from __future__ import annotations
from typing import Any
import base64
import contextlib
import getpass
import hashlib
import hmac
import html
import http.server
import io
import json
import os
import pathlib
import re
import shlex
import shutil
import socket
import subprocess
import sys
import threading
import time
import urllib.error
import uuid
from . import addons as _addons
from . import core as _core
from . import dispatch as _dispatch
from . import keys as _keys
from . import metrics as _metrics
from . import processes as _processes
from . import remote as _remote
from . import secrets as _secrets
from . import storage as _storage
from . import webhooks as _webhooks
from .constants import ADDON_ROOT, BOLD, CYAN, DB_ROOT, GREEN, REMOTE_COMMANDS, RESET, SHELL_SCRIPT, YELLOW


# ==========================================================================
# HTTP API server and API configuration
# ==========================================================================

def write_api_server_stub(db: str, api_type: str, api_dir: pathlib.Path) -> None:
    path = api_dir / "server.py"
    content = (
        "#!/usr/bin/env bash\n"
        "# DB_MANAGER_EXT_SERVER_STUB\n"
        f"exec bash {shlex.quote(str(SHELL_SCRIPT))} --db-manager-internal --serve {shlex.quote(db)} {shlex.quote(api_type)}\n"
    )
    _core.atomic_write_text(path, content, 0o700)


def write_backup_server_stub(db: str, secrets_dir: pathlib.Path) -> None:
    path = secrets_dir / "backup_server.py"
    content = (
        "#!/usr/bin/env bash\n"
        "# DB_MANAGER_EXT_BACKUP_STUB\n"
        f"exec bash {shlex.quote(str(SHELL_SCRIPT))} --db-manager-internal --worker {shlex.quote(db)} \"$1\" \"${{2:-300}}\"\n"
    )
    _core.atomic_write_text(path, content, 0o700)


def api_cfg_path(db: str, api_type: str) -> pathlib.Path:
    if api_type not in ("public", "secret"):
        raise ValueError("API type must be 'public' or 'secret'.")
    return _core.ensure_db_layout(db)["api"] / api_type / "api.cfg"


def read_kv(path: pathlib.Path) -> dict[str, str]:
    data: dict[str, str] = {}
    if path.exists():
        payload = _secrets._read_secret_aware_bytes(path)
        for raw in payload.decode("utf-8", errors="replace").splitlines():
            if "=" in raw:
                k, v = raw.split("=", 1)
                data[k.strip()] = v.strip()
    return data


def write_kv(path: pathlib.Path, data: dict[str, str], mode: int = 0o600) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    _core.atomic_write_text(path, "".join(f"{k}={v}\n" for k, v in data.items()), mode)


def api_pair(db: str, api_type: str) -> tuple[str, str]:
    cfg = read_kv(api_cfg_path(db, api_type))
    k1 = cfg.get("SecretKey1", "")
    k2 = cfg.get("SecretKey2", "")
    if not k1 or not k2 or hmac.compare_digest(k1, k2):
        raise ValueError(f"API ({api_type}) must have two different secret keys configured.")
    return k1, k2


def api_prefix(cfg: dict[str, str]) -> str:
    name = cfg.get("Name", "api")
    slug = re.sub(r"[^A-Za-z0-9_.-]+", "-", name.strip()).strip("-._") or "api"
    return "/customdb/" + urllib.parse.quote(slug, safe="-._")


def _parse_page_integer(value: Any, label: str, default: int | None, maximum: int) -> int | None:
    if value is None or value == "": return default
    try: number = int(value)
    except (TypeError, ValueError): raise ValueError(f"{label} must be an integer.")
    if number < 0 or number > maximum: raise ValueError(f"{label} must be between 0 and {maximum}.")
    return number


def _http_endpoint_command(path: str, params: dict[str, Any], body: dict[str, Any]) -> tuple[str | None, list[str]]:
    parts = [urllib.parse.unquote(x) for x in path.strip("/").split("/") if x]
    if not parts: return None, []
    command = parts[0]
    allowed = {
        "describe", "dump_db", "show_tables", "show_columns", "search", "index", "rename_table", "create_column",
        "drop_column", "rename_column", "update", "import", "export", "backup", "backups",
        "backup_restore", "backup_delete", "backup_schedule", "backup_configs", "api_status", "api_start",
        "api_stop", "api_delete", "api_setup", "api_edit", "api_permissions", "api_key",
        "webhook_list", "webhook_setup", "webhook_status", "webhook_start", "webhook_stop",
        "webhook_delete", "webhook_configs", "webhook_test", "webhook_edit",
        "webhook_events", "webhook_secret", "conn_status", "conn_delete", "conn_test",
        "conn_setup", "conn_edit", "conn_configs", "conn_list", "conn_secret", "system_process",
        "addon_list", "addon_status", "addon_start", "addon_stop", "addon_delete", "addon_install",
        "addon_enable", "addon_disable", "addon_configs", "addon_secret",
        "create_dir", "drop_dir", "move_dir", "rename_dir", "show_dir", "config_dir",
        "create_file", "drop_file", "move_file", "rename_file", "show_files", "edit_file", "config_files",
    }
    if command not in allowed: return None, []
    args = parts[1:]
    if command in ("describe", "dump_db"):
        args = []
    elif "args" in body:
        raw = body["args"]
        if isinstance(raw, list): args = [str(x) for x in raw]
        elif isinstance(raw, str): args = shlex.split(raw)
        else: raise ValueError("Request field 'args' must be a string or array.")
    elif command == "search": args += [str(params.get("column", "")), str(params.get("value", ""))]
    elif command == "update": args += [str(params.get("column", "")), str(params.get("old", "")), str(params.get("new", ""))]
    elif command in ("create_column", "drop_column", "rename_column"):
        if not args and params.get("table"): args.append(str(params["table"]))
        if params.get("column"): args.append(str(params["column"]))
        if command == "rename_column" and params.get("new_column"): args.append(str(params["new_column"]))
    elif command == "import":
        source = params.get("path") or params.get("source")
        if not args and source: args.append(str(source))
        if str(params.get("dry_run", "false")).lower() == "true": args.append("--dry-run")
    elif command == "export":
        destination = params.get("path") or params.get("destination")
        if destination: args.append(str(destination))
        else: args.append(str(DB_ROOT / "__ACTIVE_DATABASE__" / "exports"))
        if params.get("format"): args.extend(["--format", str(params["format"])])
        if str(params.get("force", "false")).lower() == "true": args.append("--force")
    elif command == "backup":
        if params.get("name"): args.append(str(params["name"]))
        if str(params.get("force", "false")).lower() == "true": args.append("--force")
    elif command in ("backup_restore", "backup_delete", "webhook_status", "webhook_start", "webhook_stop", "webhook_delete", "webhook_configs", "webhook_test", "webhook_edit"):
        if not args and params.get("name"): args.append(str(params["name"]))
        if command in ("webhook_configs", "webhook_edit"):
            if params.get("key"): args.append(str(params["key"]))
            if params.get("value") is not None: args.append(str(params["value"]))
    elif command == "backup_schedule":
        if not args and params.get("function"):
            args = [str(params["function"]), str(params.get("enabled", ""))]
        if args and params.get("interval"): args.append(str(params["interval"]))
    elif command == "backup_configs":
        if not args and params.get("key"): args.append(str(params["key"]))
        if params.get("value") is not None: args.append(str(params["value"]))
    elif command in ("api_status", "api_start", "api_stop", "api_delete", "api_setup", "api_edit"):
        api_type = str(params.get("api_type", args[0] if args else "public"))
        if command in ("api_setup", "api_edit") and not args:
            values = [api_type, str(params.get("name", "api")), str(params.get("protocol", "http")),
                      str(params.get("address", "localhost")), str(params.get("port", "8080")),
                      str(params.get("debug", "true")), str(params.get("key1", "")), str(params.get("key2", "")),
                      str(params.get("allow_query_key", "false")), str(params.get("read_only", "false")),
                      str(params.get("remote_access", "false"))]
            args = values
        elif not args: args = [api_type]
    elif command == "api_permissions":
        if not args: args = [str(params.get("permission", "")), str(params.get("enabled", ""))]
    elif command == "api_key":
        if not args: args = [str(params.get("action", "list"))]
        if params.get("key"): args.append(str(params["key"]))
    elif command == "webhook_setup":
        if not args: args = [str(params.get("name", "")), str(params.get("url", "")), str(params.get("events", "*"))]
        if params.get("secret"): args.append(str(params["secret"]))
        if params.get("retries") is not None: args.append(f"--retries={params['retries']}")
    elif command in ("webhook_events",):
        if not args: args = [str(params.get("event", "")), str(params.get("enabled", ""))]
    elif command == "webhook_secret":
        if not args: args = [str(params.get("action", "list"))]
        if params.get("secret"): args.append(str(params["secret"]))
    elif command in ("conn_status", "conn_test", "conn_delete"):
        if not args and params.get("name"): args = [str(params["name"])]
    elif command in ("conn_setup", "conn_edit"):
        if not args and params.get("name"):
            args = [str(params["name"]), str(params.get("url", "")), str(params.get("auth_file", ""))]
    elif command == "conn_configs":
        if not args and params.get("name"): args = [str(params["name"])]
        if params.get("key"): args.append(str(params["key"]))
        if params.get("value") is not None: args.append(str(params["value"]))
    elif command == "conn_secret":
        if not args: args = [str(params.get("action", "list"))]
        if params.get("secret_id"): args.append(str(params["secret_id"]))
    elif command == "system_process" and not args:
        action = str(params.get("action", "list")).lower()
        if action == "kill": args = ["kill", str(params.get("process", params.get("name", "")))]
    elif command == "addon_list":
        if str(params.get("available", "false")).lower() == "true" and "--available" not in args: args.append("--available")
        if str(params.get("json", "false")).lower() == "true" and "--json" not in args: args.append("--json")
    elif command in {"addon_status", "addon_start", "addon_stop", "addon_delete", "addon_enable", "addon_disable"}:
        if not args and params.get("name"): args.append(str(params["name"]))
    elif command == "addon_install":
        if not args and (params.get("source") or params.get("name")): args.append(str(params.get("source") or params.get("name")))
    elif command == "addon_configs":
        if not args and params.get("name"): args = [str(params["name"])]
        if params.get("key") is not None: args.append(str(params["key"]))
        if params.get("value") is not None: args.append(str(params["value"]))
    elif command == "addon_secret":
        if not args and params.get("name"): args = [str(params["name"]), str(params.get("action", "list"))]
        if len(args) < 3 and params.get("key"): args.append(str(params["key"]))
    if command in ("backup_restore", "backup_delete") and "--force" not in args:
        if str(params.get("force", "false")).lower() == "true":
            args.append("--force")
        else:
            raise ValueError(f"API requests for {command} must explicitly include force=true or --force; interactive confirmations are not available over HTTP.")
    if command == "webhook_edit" and len(args) < 3:
        raise ValueError("HTTP webhook_edit requires name, key, and value; interactive prompts are available only in the CLI.")
    return command, args


def _http_is_write(path: str, params: dict[str, Any], body: dict[str, Any]) -> bool:
    parts = [urllib.parse.unquote(x) for x in path.strip("/").split("/") if x]
    if not parts:
        return False
    command = parts[0]
    args = parts[1:]
    if isinstance(body.get("args"), list):
        args = [str(x) for x in body["args"]]
    elif isinstance(body.get("args"), str):
        args = shlex.split(body["args"])
    if command in {"insert", "insert_into", "create_table", "drop_table", "rename_table", "create_column",
                   "drop_column", "rename_column", "update", "delete_from", "delete_record", "backup",
                   "backup_restore", "backup_delete", "api_setup", "api_edit", "api_start", "api_stop",
                   "api_delete", "webhook_setup", "webhook_start", "webhook_stop", "webhook_delete",
                   "webhook_edit", "webhook_events", "webhook_test", "export",
                   "conn_setup", "conn_edit", "conn_delete", "addon_start", "addon_stop", "addon_delete",
                   "addon_install", "addon_enable", "addon_disable", "create_dir", "drop_dir", "move_dir", "rename_dir",
                   "create_file", "drop_file", "move_file", "rename_file", "edit_file"}:
        return True
    if command in {"config_dir", "config_files"}:
        return len(args) >= 3 or (params.get("key") is not None and params.get("value") is not None) or any(x.startswith("--sync=") for x in args)
    if command == "addon_configs": return len(args) >= 3 or (bool(params.get("key")) and params.get("value") is not None)
    if command == "addon_secret": return len(args) >= 2 and str(args[1]).lower() in {"add", "remove"}
    if command == "import":
        return str(params.get("dry_run", body.get("dry_run", "false"))).lower() != "true" and "--dry-run" not in args
    if command == "index":
        return len(args) > 1 and args[1].lower() != "status"
    if command == "backup_schedule":
        return len(args) >= 2 or bool(params.get("function") and params.get("enabled"))
    if command == "backup_configs":
        return len(args) >= 2 or bool(params.get("key") and params.get("value") is not None)
    if command == "api_permissions":
        return len(args) >= 2 or bool(params.get("permission") and params.get("enabled") is not None)
    if command == "api_key":
        action = (args[0] if args else str(params.get("action", "list"))).lower()
        return action in {"add", "remove"}
    if command == "webhook_configs":
        return len(args) >= 3 or bool(params.get("key") and params.get("value") is not None)
    if command == "webhook_secret":
        action = (args[0] if args else str(params.get("action", "list"))).lower()
        return action in {"add", "remove"}
    if command == "conn_configs":
        return len(args) >= 3 or bool(params.get("key") and params.get("value") is not None)
    if command == "conn_secret":
        action = (args[0] if args else str(params.get("action", "list"))).lower()
        return action in {"add", "remove"}
    if command == "system_process":
        return (bool(args and args[0].lower() == "kill")
                or str(params.get("action", "")).lower() == "kill")
    return False


def api_system_process(db: str, args: list[str]) -> dict[str, Any]:
    d = _core.ensure_db_layout(db)
    process_files = {
        "public": d["api"] / "public" / "api.pid",
        "secret": d["api"] / "secret" / "api.pid",
        "backup": d["secrets"] / "backup_backup.pid",
        "backup_delete": d["secrets"] / "backup_backup_delete.pid",
    }
    if not args:
        processes = []
        for name, pid_file in process_files.items():
            running = _processes.process_alive(pid_file)
            if running:
                processes.append({"name": name, "status": "running", "pid": _processes.pid_value(pid_file)})
        if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink():
            for addon_dir in ADDON_ROOT.iterdir():
                if addon_dir.is_dir() and not addon_dir.is_symlink():
                    pid_file = addon_dir / "worker.pid"
                    if _processes.process_alive(pid_file):
                        meta = {}
                        with contextlib.suppress(Exception): meta = json.loads(_processes.process_meta_path(pid_file).read_text(encoding="utf-8"))
                        processes.append({"name": f"addon:{addon_dir.name}", "status": "running", "pid": _processes.pid_value(pid_file),
                                          "DBM_PROCESS_TOKEN": "verified" if meta.get("token") and _processes.process_token_pids(str(meta["token"])) else "unverified"})
        _webhooks.emit_webhook_event(db, "system.process_listed", {"source": "api", "count": len(processes)})
        return {"status": "success", "database": db, "processes": processes}
    if len(args) != 2 or args[0].lower() != "kill":
        raise ValueError("Usage: /system_process or /system_process/kill/<public|secret|backup|backup_delete|pid>")
    target = args[1]
    if target.startswith("addon:"):
        addon_id = _addons._addon_id(target.split(":", 1)[1])
        stopped = _processes.stop_pid_file(_addons._addon_worker_pid_path(addon_id))
        if not stopped: raise FileNotFoundError(f"Addon worker '{addon_id}' was not found in the workspace.")
        _webhooks.emit_webhook_event(db, "system.process_killed", {"process": target})
        return {"status": "success", "database": db, "message": f"Managed process '{target}' terminated successfully."}
    matches = []
    for name, pid_file in process_files.items():
        if target == name or (target.isdigit() and _processes.pid_value(pid_file) == int(target)):
            matches.append((name, pid_file))
    if len(matches) != 1:
        raise FileNotFoundError(f"Managed process '{target}' was not found in active database '{db}'.")
    name, pid_file = matches[0]
    stopped = _processes.stop_backup_worker(db, name) if name in ("backup", "backup_delete") else _processes.stop_pid_file(pid_file)
    if not stopped:
        raise RuntimeError(f"Managed process '{name}' could not be terminated.")
    _webhooks.emit_webhook_event(db, "system.process_killed", {"process": name})
    return {"status": "success", "database": db, "message": f"Managed process '{name}' terminated successfully."}


def server_main(db: str, api_type: str) -> None:
    d = _core.ensure_db_layout(db)
    cfg_file = api_cfg_path(db, api_type)
    cfg = read_kv(cfg_file)
    if not cfg:
        raise RuntimeError(f"API ({api_type}) is not configured.")
    key1, key2 = api_pair(db, api_type)
    port = int(cfg.get("Port", "8080"))
    address = cfg.get("Address", "localhost") or "localhost"
    proto = cfg.get("Protocol", "http").lower()
    debug = cfg.get("ApiDebug", "true").lower() == "true"
    base_path = api_prefix(cfg)
    tables_dir = d["tables"]
    perm_file = d["api"] / "public" / "permissions.cfg"

    server_started_at = time.monotonic()

    class Handler(http.server.BaseHTTPRequestHandler):
        server_version = "CustomDB/1.0.7"

        def log_message(self, fmt: str, *args: Any) -> None:
            # Avoid logging query strings: the URL contains the two credentials.
            sys.stderr.write(f"{self.client_address[0]} - {self.command} request\n")

        def version_string(self) -> str:
            return super().version_string() if debug else "CustomDB"

        def send_error(self, code: int, message: str | None = None, explain: str | None = None) -> None:
            if debug:
                super().send_error(code, message, explain)
                return
            description = self.responses.get(code, ("Request failed", ""))[0]
            self.send_json(code, {"status": "error", "error": description})

        def _debug_off_payload(self, code: int, data: dict[str, Any]) -> dict[str, Any]:
            internal_fields = {
                "api_type", "endpoint", "database", "method", "return_code", "debug",
                "debug_log", "debug_logs", "traceback", "stack", "stack_trace", "stacktrace",
                "exception", "exception_type", "internal", "internal_metadata", "request_id",
                "server_version", "server_started_at", "latency_ms", "base_path",
            }
            def clean(value: Any) -> Any:
                if isinstance(value, dict):
                    return {str(key): clean(item) for key, item in value.items()
                            if str(key).casefold() not in internal_fields and not str(key).startswith("_")}
                if isinstance(value, list):
                    return [clean(item) for item in value]
                return value
            if code >= 400 or str(data.get("status", "")).casefold() == "error":
                message = data.get("error") or data.get("message") or "The request could not be completed."
                return {"status": "error", "error": str(message)}
            return clean(data)

        def send_json(self, code: int, data: dict[str, Any]) -> None:
            if debug:
                if "message" in data:
                    data["message"] += " - Powered by Afonso Carreira.Inc"
                else:
                    data["message"] = "Powered by Afonso Carreira.Inc"
                data["api_type"] = api_type
            else:
                data = self._debug_off_payload(code, data)
            payload = json.dumps(data, indent=2, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(payload)

        def send_html(self, code: int, data: dict[str, Any]) -> None:
            if not debug:
                data = self._debug_off_payload(code, data)
            tables = data.get("tables", [])
            table_items = "".join(f"<li>📁 &nbsp; {html.escape(str(t))}</li>" for t in tables)
            if not table_items: table_items = "<li>(No tables found)</li>"
            footer_html = '<div class="footer">Powered by Afonso Carreira.Inc</div>' if debug else ""
            type_html = f"<p><strong>API Type:</strong> <code>{html.escape(api_type.upper())}</code></p>" if debug else ""
            message = html.escape(str(data.get("message", data.get("error", "Database API running successfully!"))))
            payload_data = html.escape(json.dumps(data, indent=2, ensure_ascii=False))
            html_doc = f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="UTF-8"><title>Database API Dashboard</title>
<style>body {{ font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; background: #0f172a; color: #f8fafc; margin: 0; padding: 30px; }}
.container {{ max-width: 850px; margin: 0 auto; background: #1e293b; padding: 40px; border-radius: 12px; border: 1px solid #334155; }}
h1 {{ color: #38bdf8; border-bottom: 2px solid #334155; padding-bottom: 12px; }}
pre {{ background: #0f172a; padding: 20px; border-radius: 8px; overflow-x: auto; color: #38bdf8; border: 1px solid #334155; }}
ul {{ list-style-type: none; padding: 0; }} li {{ background: #334155; margin: 8px 0; padding: 12px 16px; border-radius: 6px; }}
.status-box {{ background: #064e3b; border: 1px solid #059669; color: #34d399; padding: 12px 16px; border-radius: 6px; margin-bottom: 20px; }}
.footer {{ margin-top: 20px; text-align: center; color: #38bdf8; font-weight: bold; }}</style></head>
<body><div class="container"><h1>Database Server Dashboard <span>{html.escape(db)}</span></h1>
<div class="status-box">✓ {message}</div>{type_html}<p><strong>Protocol:</strong> <code>{html.escape(proto.upper())}</code></p>
<h3>Active Database Tables:</h3><ul>{table_items}</ul><h3>Output (JSON):</h3><pre>{payload_data}</pre>{footer_html}
</div></body></html>"""
            body = html_doc.encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def permission(self, name: str) -> bool:
            if api_type == "secret":
                return True
            permissions = read_kv(perm_file)
            return permissions.get(name, "false").lower() == "true"

        def authenticate(self, parsed: urllib.parse.SplitResult) -> bool:
            """Authenticate with Authorization: Bearer key1/key2 or legacy ?key=.

            A supplied but malformed Authorization header is rejected instead of
            silently falling back to query credentials. This prevents ambiguous
            mixed-auth requests and keeps credentials out of URLs when headers
            are available.
            """
            header_value = (self.headers.get("Authorization", "") or "").strip()
            if header_value:
                pieces = header_value.split(None, 1)
                if len(pieces) != 2 or pieces[0].casefold() != "bearer":
                    return False
                credential = urllib.parse.unquote(pieces[1].strip())
            else:
                if cfg.get("AllowQueryKey", "false").lower() != "true":
                    return False
                values = urllib.parse.parse_qs(parsed.query, keep_blank_values=True).get("key", [])
                if len(values) != 1:
                    return False
                credential = values[0]

            separator = next((sep for sep in ("/", ":", ",") if sep in credential), None)
            if separator is None:
                return False
            first, second = credential.split(separator, 1)
            if not first or not second:
                return False
            return (hmac.compare_digest(first.strip(), key1)
                    and hmac.compare_digest(second.strip(), key2))

        def do_GET(self) -> None: self._handle_api("GET")
        def do_POST(self) -> None: self._handle_api("POST")
        def do_PUT(self) -> None: self._handle_api("PUT")
        def do_DELETE(self) -> None: self._handle_api("DELETE")

        def _remote_authorized(self) -> tuple[bool, dict[str, Any]]:
            if cfg.get("RemoteAccess", "false").lower() != "true":
                return False, {}
            state_path = _remote._remote_access_state_path(db, api_type)
            try:
                state = _core._read_json_object(state_path)
            except Exception:
                return False, {}
            supplied = (self.headers.get("X-CDBM-Authorization", "") or "").strip()
            instance = (self.headers.get("X-CDBM-Instance", "") or "").strip()
            try:
                decoded = base64.b64decode(supplied, validate=True)
            except Exception:
                return False, state
            digest = hashlib.sha256(decoded).hexdigest()
            return (not state.get("revoked", False)
                    and hmac.compare_digest(digest, str(state.get("auth_key_sha256", "")))
                    and hmac.compare_digest(instance, str(state.get("instance_id", "")))), state

        def _handle_remote_endpoint(self, method: str, path: str) -> bool:
            if path not in ("/_remote/handshake", "/_remote/execute"):
                return False
            authorized, state = self._remote_authorized()
            if not authorized:
                _webhooks.emit_webhook_event(db, "conn.handshake_failed", {"api_type": api_type, "endpoint": path})
                _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "status_code": 401})
                self.send_json(401, {"status": "error", "error": "Remote authorization failed or remote-access is disabled."})
                return True
            if path == "/_remote/handshake":
                if method != "GET":
                    _webhooks.emit_webhook_event(db, "conn.handshake_failed", {"api_type": api_type, "reason": "method_not_allowed"})
                    _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": 405})
                    self.send_json(405, {"status": "error", "error": "Remote handshake accepts GET only."})
                    return True
                _webhooks.emit_webhook_event(db, "conn.handshake_succeeded", {"api_type": api_type})
                _webhooks.emit_webhook_event(db, "api.request_succeeded", {"api_type": api_type, "endpoint": path, "method": method})
                self.send_json(200, {"status": "success", "remote_access": True,
                                     "instance_id": state.get("instance_id"), "database": db,
                                     "api_type": api_type, "scope": state.get("scope", [])})
                return True
            if method != "POST":
                _webhooks.emit_webhook_event(db, "conn.remote_command_failed", {"api_type": api_type, "reason": "method_not_allowed"})
                _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": 405})
                self.send_json(405, {"status": "error", "error": "Remote execution accepts POST only."})
                return True
            try:
                length = int(self.headers.get("Content-Length", "0") or 0)
            except ValueError:
                _webhooks.emit_webhook_event(db, "conn.remote_command_failed", {"api_type": api_type, "reason": "invalid_content_length"})
                _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": 400})
                self.send_json(400, {"status": "error", "error": "Remote request Content-Length must be an integer."})
                return True
            if length <= 0 or length > 2_000_000:
                _webhooks.emit_webhook_event(db, "conn.remote_command_failed", {"api_type": api_type, "reason": "invalid_content_length", "content_length": length})
                _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method,
                                                                "status_code": 413 if length > 2_000_000 else 400})
                self.send_json(413 if length > 2_000_000 else 400, {"status": "error", "error": "Remote request body is missing or exceeds 2 MiB."})
                return True
            try:
                request_data = json.loads(self.rfile.read(length).decode("utf-8"))
                if not isinstance(request_data, dict): raise ValueError("Remote request must be a JSON object.")
                command = str(request_data.get("command", ""))
                args = request_data.get("args", [])
                if command not in REMOTE_COMMANDS or not isinstance(args, list) or any(not isinstance(x, str) for x in args):
                    raise PermissionError("Remote command is outside the authorised command allow-list.")
                required_scope = _remote.remote_command_scope(command, args)
                if not required_scope or required_scope not in state.get("scope", []):
                    raise PermissionError(f"The CDBM authorization scope does not permit '{command}'.")
                if command in {"backup_restore", "backup_delete", "drop_dir", "move_dir", "rename_dir", "drop_file", "move_file", "rename_file"} and "--force" not in args:
                    raise PermissionError(f"Remote '{command}' requires the explicit --force flag.")
                if command == "export" and not args:
                    raise PermissionError("Remote export requires an explicit destination path.")
                if command == "import" and not args:
                    raise PermissionError("Remote import requires an explicit source path.")
                if command == "index" and len(args) > 1 and args[1].lower() not in {"status", "on", "off", "rebuild"}:
                    raise PermissionError("Unsupported remote index operation.")
                request_json = json.dumps({"command": command, "args": args}, ensure_ascii=False, separators=(",", ":"))
                _webhooks.emit_webhook_event(db, "conn.remote_command_started", {"command": command, "source_instance": self.headers.get("X-CDBM-Instance", "")})
                child = subprocess.run(["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--remote-exec", db, request_json],
                                       stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                       text=True, timeout=60, cwd=str(pathlib.Path.cwd()),
                                       env={**os.environ, "DB_MANAGER_SCRIPT": str(SHELL_SCRIPT)}, close_fds=True)
                output = re.sub(r"\x1b\[[0-9;]*m", "", child.stdout or "").strip()
                if child.returncode != 0:
                    _webhooks.emit_webhook_event(db, "conn.remote_command_failed", {"command": command, "return_code": child.returncode,
                                                                           "error": output or "Remote command failed."})
                    _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path,
                                                                   "method": method, "status_code": 400, "command": command})
                    self.send_json(400, {"status": "error", "return_code": child.returncode,
                                         "command": command, "output": output, "error": output or "Remote command failed."})
                else:
                    _webhooks.emit_webhook_event(db, "conn.remote_command_succeeded", {"command": command, "source_instance": self.headers.get("X-CDBM-Instance", "")})
                    _webhooks.emit_webhook_event(db, "api.request_succeeded", {"remote": True, "command": command})
                    self.send_json(200, {"status": "success", "return_code": 0, "command": command, "output": output})
            except PermissionError as exc:
                _webhooks.emit_webhook_event(db, "conn.remote_command_failed", {"command": request_data.get("command", "") if 'request_data' in locals() else "", "error": str(exc)})
                _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method,
                                                                "status_code": 403, "error": str(exc)})
                self.send_json(403, {"status": "error", "error": str(exc)})
            except subprocess.TimeoutExpired:
                _webhooks.emit_webhook_event(db, "conn.remote_command_failed", {"error": "Remote command timed out."})
                _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": 504})
                self.send_json(504, {"status": "error", "error": "Remote command timed out."})
            except Exception as exc:
                _webhooks.emit_webhook_event(db, "conn.remote_command_failed", {"error": str(exc)})
                _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method,
                                                                "status_code": 400, "error": str(exc)})
                self.send_json(400, {"status": "error", "error": str(exc)})
            return True

        def _handle_api(self, method: str) -> None:
            parsed = urllib.parse.urlsplit(self.path)
            path = parsed.path
            if path == base_path or path == base_path + "/":
                path = "/"
            elif path.startswith(base_path + "/"):
                path = path[len(base_path):]
            else:
                _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": parsed.path, "method": method, "status_code": 404})
                self.send_json(404, {"status": "error", "error": "Invalid API base path."})
                return
            path = path.rstrip("/") or "/"
            if self._handle_remote_endpoint(method, path):
                return
            if not self.authenticate(parsed):
                _webhooks.emit_webhook_event(db, "api.auth_failed", {"api_type": api_type})
                _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": 401})
                self.send_json(401, {"status": "error", "error": "Unauthorized: use Authorization: Bearer <key1>/<key2>. Query-key authentication is disabled unless AllowQueryKey=true."})
                return
            if api_type == "public":
                now = time.monotonic()
                with self.server.rate_limit_lock:
                    recent = self.server.requests_by_ip
                    arr = [t for t in recent.get(self.client_address[0], []) if now - t < 5]
                    if len(arr) >= 10:
                        _webhooks.emit_webhook_event(db, "api.rate_limited", {"api_type": api_type})
                        _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": 429})
                        self.send_json(429, {"status": "error", "error": "Rate limit exceeded."})
                        return
                    arr.append(now)
                    recent[self.client_address[0]] = arr
            body: dict[str, Any] = {}
            if method in ("POST", "PUT"):
                try:
                    length = int(self.headers.get("Content-Length", "0") or 0)
                except ValueError:
                    _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": 400, "error": "Invalid Content-Length."})
                    self.send_json(400, {"status": "error", "error": "Content-Length must be an integer."})
                    return
                if length < 0 or length > 2_000_000:
                    status_code = 413 if length > 2_000_000 else 400
                    _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": status_code, "error": "Invalid request body size."})
                    self.send_json(status_code, {"status": "error", "error": "Request body is invalid or too large."})
                    return
                raw = self.rfile.read(length) if length else b""
                if raw:
                    try:
                        body = json.loads(raw.decode("utf-8"))
                        if not isinstance(body, dict): body = {"data": body}
                    except Exception:
                        body = {"raw_body": raw.decode("utf-8", errors="ignore")}
            query = {k: v[0] if len(v) == 1 else v for k, v in urllib.parse.parse_qs(parsed.query).items() if k != "key"}
            params = {**query, **body}
            out: dict[str, Any] = {"status": "success", "database": db, "method": method,
                                   "endpoint": path, "protocol": proto}
            code = 200
            try:
                first_segment = path.strip("/").split("/", 1)[0]
                blocked_endpoints = {"create_database", "drop_database", "rename_database", "show_databases", "use", "system_terminate", "api_request"}
                if first_segment.startswith("conn_") and api_type != "secret":
                    raise PermissionError("Connection-management endpoints are available only through the authenticated secret API.")
                if first_segment.startswith("addon_") and api_type != "secret":
                    raise PermissionError("Addon-management endpoints are available only through the authenticated secret API.")
                if first_segment in blocked_endpoints:
                    raise PermissionError(f"API restriction: endpoint '{path}' is not available. The API is scoped to the currently selected database.")
                write_operation = _http_is_write(path, params, body)
                if api_type == "public" and cfg.get("ReadOnly", "false").lower() == "true" and write_operation:
                    raise PermissionError("Public API is in read-only mode; write operations are disabled.")
                if write_operation and method == "GET":
                    code = 405
                    raise PermissionError("Write endpoints require POST, PUT, or DELETE.")
                if path in ("/", "/status"):
                    tables = sorted(p.name for p in tables_dir.iterdir() if p.is_dir())
                    out.update({"message": "Database API running successfully!", "tables": tables,
                                "base_path": base_path})
                    accept_header = self.headers.get("Accept", "")
                    if "text/html" in accept_header or path == "/":
                        _webhooks.emit_webhook_event(db, "api.request_succeeded", {"api_type": api_type, "endpoint": path, "method": method})
                        self.send_html(code, out)
                        return
                elif path == "/dump_db":
                    if not self.permission("dump_db"): raise PermissionError("Permission denied for 'dump_db'.")
                    meta_file = d["base"] / f"{db}.db"
                    metadata: Any = meta_file.read_text(encoding="utf-8") if meta_file.exists() else ""
                    with contextlib.suppress(Exception): metadata = json.loads(metadata)
                    out.update({"message": f"Universal database dump for '{db}'.", "metadata": metadata,
                                "tables": sorted(p.name for p in tables_dir.iterdir() if p.is_dir())})
                    _webhooks.emit_webhook_event(db, "database.dumped", {"database": db})
                elif path == "/describe":
                    if not self.permission("describe"): raise PermissionError("Permission denied for 'describe'.")
                    meta_file = d["base"] / f"{db}.db"
                    try: metadata = json.loads(meta_file.read_text(encoding="utf-8")) if meta_file.exists() else {}
                    except Exception: metadata = {}
                    table_summaries = [_metrics.table_metrics(db, item.name) for item in sorted(tables_dir.iterdir(), key=lambda item: item.name.casefold()) if item.is_dir() and not item.is_symlink()]
                    out.update({"metadata": metadata, "tables": table_summaries, "table_count": len(table_summaries)})
                    _webhooks.emit_webhook_event(db, "database.described", {"database": db, "source": "api"})
                elif path == "/show_tables":
                    if not self.permission("show_tables"): raise PermissionError("Permission denied for 'show_tables'.")
                    out["tables"] = sorted(p.name for p in tables_dir.iterdir() if p.is_dir())
                    _webhooks.emit_webhook_event(db, "table.listed", {"tables": out["tables"], "source": "api"})
                elif path.startswith(("/select_from/", "/select/")):
                    if not self.permission("select_from"): raise PermissionError("Permission denied for 'select_from'.")
                    table = _core.valid_name(urllib.parse.unquote(path.rstrip("/").split("/")[-1]), "table name")
                    cols, rows, _ = _storage.read_table(db, table)
                    filter_column = query.get("column")
                    filter_value = query.get("value")
                    if filter_column is not None:
                        if filter_column not in cols: raise ValueError(f"Column '{filter_column}' does not exist.")
                        rows = _storage.search_rows(db, table, filter_column, str(filter_value if filter_value is not None else ""), cols, rows)
                    total = len(rows)
                    limit = _parse_page_integer(query.get("limit"), "limit", default=None, maximum=100000)
                    offset = _parse_page_integer(query.get("offset"), "offset", default=0, maximum=10**9)
                    rows = rows[offset:offset + limit] if limit is not None else rows[offset:]
                    out.update({"table": table, "columns": cols, "records": rows, "total": total,
                                "limit": limit, "offset": offset})
                    _webhooks.emit_webhook_event(db, "record.queried", {"table": table, "limit": limit, "offset": offset})
                elif path.startswith(("/insert_into/", "/insert/")):
                    if not self.permission("insert_into"): raise PermissionError("Permission denied for 'insert_into'.")
                    table = _core.valid_name(urllib.parse.unquote(path.rstrip("/").split("/")[-1]), "table name")
                    values = params.get("data") or params.get("record") or body.get("raw_body")
                    if values is None or values == "": raise ValueError("Missing data to insert.")
                    # api_append_record holds the table's RLock + flock across
                    # schema lookup, ID allocation, shard write and manifest publish.
                    inserted = api_append_record(db, table, values)
                    out.update({"message": f"Data successfully appended to table '{table}'.",
                                "inserted_data": inserted, "append_only": True,
                                "storage": "locked_atomic"})
                    _webhooks.emit_webhook_event(db, "record.inserted", {"table": table, "record_id": inserted[0] if inserted else ""})
                elif path.startswith("/create_table/"):
                    if not self.permission("create_table"): raise PermissionError("Permission denied for 'create_table'.")
                    table = _core.valid_name(path.rstrip("/").split("/")[-1], "table name")
                    tdir = tables_dir / table
                    with _core.file_lock(d["base"] / ".schema.lock"):
                        if tdir.exists(): code = 409; raise FileExistsError(f"Table '{table}' already exists.")
                        tdir.mkdir(parents=True)
                        _core.atomic_write_text(tdir / "columns", "id\n", 0o600)
                        (tdir / "tables").touch()
                        _core.atomic_write_text(tdir / ".index_enabled", "true\n", 0o600)
                        _core.atomic_write_text(tdir / ".next_id", "1\n", 0o600)
                    out["message"] = f"Table '{table}' created successfully."
                    _webhooks.emit_webhook_event(db, "table.created", {"table": table})
                elif path.startswith("/drop_table/"):
                    if not self.permission("drop_table"): raise PermissionError("Permission denied for 'drop_table'.")
                    table = _core.valid_name(path.rstrip("/").split("/")[-1], "table name")
                    tdir = tables_dir / table
                    with _core.file_lock(d["base"] / ".schema.lock"):
                        if not tdir.is_dir(): code = 404; raise FileNotFoundError(f"Table '{table}' does not exist.")
                        with _core.table_lock(tdir):
                            shutil.rmtree(tdir)
                    out["message"] = f"Table '{table}' dropped successfully."
                    _webhooks.emit_webhook_event(db, "table.dropped", {"table": table})
                elif path.startswith("/delete_from/"):
                    if not self.permission("delete_from"): raise PermissionError("Permission denied for 'delete_from'.")
                    table = _core.valid_name(path.rstrip("/").split("/")[-1], "table name")
                    tdir = tables_dir / table
                    if not tdir.exists(): code = 404; raise FileNotFoundError(f"Table '{table}' does not exist.")
                    with _storage.edit_table(db, table) as (_cols, rows, _data_file):
                        deleted_count = len(rows)
                        rows.clear()
                    out["message"] = f"All {deleted_count} records deleted from table '{table}'."
                    _webhooks.emit_webhook_event(db, "table.truncated", {"table": table, "deleted_records": deleted_count})
                elif path.startswith("/delete_record/"):
                    if not self.permission("delete_record"): raise PermissionError("Permission denied for 'delete_record'.")
                    bits = [urllib.parse.unquote(x) for x in path.strip("/").split("/")]
                    if len(bits) < 2: code = 400; raise ValueError("Use /delete_record/<table>/<record> or /delete_record/<table>/<column>/<value>")
                    table = _core.valid_name(bits[1], "table name")
                    if len(bits) >= 4:
                        column, target = bits[2], "/".join(bits[3:])
                    elif len(bits) == 2 and query.get("column") is not None:
                        column, target = str(query.get("column")), str(query.get("value", ""))
                    else:
                        column, target = "", "/".join(bits[2:])
                    if column:
                        with _storage.edit_table(db, table) as (cols, rows, _data_file):
                            if column not in cols: raise ValueError(f"Column '{column}' does not exist in table '{table}'.")
                            index = cols.index(column)
                            remaining = [row for row in rows if row[index] != target]
                            removed_count = len(rows) - len(remaining)
                            if not removed_count: code = 404; raise FileNotFoundError("Record not found.")
                            rows[:] = remaining
                    else:
                        if not target: code = 400; raise ValueError("A record value or column/value filter is required.")
                        removed_count = api_delete_record(db, table, target)
                        if not removed_count:
                            code = 404
                            raise FileNotFoundError("Record not found.")
                    out.update({"message": "Record deleted successfully.",
                                "deleted_records": removed_count, "storage": "locked_atomic"})
                    _webhooks.emit_webhook_event(db, "record.deleted", {"table": table, "deleted_records": removed_count})
                else:
                    command, command_args = _http_endpoint_command(path, params, body)
                    command_args = [x.replace(str(DB_ROOT / "__ACTIVE_DATABASE__"), str(DB_ROOT / db)) for x in command_args]
                    if command is None:
                        code = 404
                        raise FileNotFoundError(f"Endpoint '{path}' is not implemented.")
                    permission_name = "insert_into" if command == "insert" else command
                    if not self.permission(permission_name):
                        raise PermissionError(f"Permission denied for '{permission_name}'.")
                    if command == "system_process":
                        process_result = api_system_process(db, command_args)
                        out.update(process_result)
                    elif command == "conn_secret" and command_args and command_args[0].lower() == "add":
                        if method != "POST":
                            code = 405
                            raise PermissionError("Connection secret creation requires POST with a JSON 'secret' field.")
                        secret_value = body.get("secret")
                        if not isinstance(secret_value, str) or not secret_value:
                            raise ValueError("Connection secret creation requires a non-empty JSON 'secret' field.")
                        try:
                            with contextlib.redirect_stdout(io.StringIO()) as captured:
                                _remote.conn_secret_command(db, command_args, secret_value=secret_value)
                        except Exception as exc:
                            _webhooks.emit_webhook_event(db, "conn.secret_add_failed", {"action": "add", "source": "api", "error": str(exc)})
                            raise
                        output_text = re.sub(r"\x1b\[[0-9;]*m", "", captured.getvalue()).strip()
                        _webhooks.emit_webhook_event(db, "conn.secret_added", {"action": "add", "source": "api"})
                        out.update({"message": "Connection secret stored successfully.", "command": command,
                                    "output": output_text})
                    elif command == "addon_secret":
                        if len(command_args) < 2:
                            raise ValueError("Usage: addon_secret <name> <add|remove|list> [key]")
                        addon_id, action = command_args[0], command_args[1].lower()
                        secret_value = body.get("secret")
                        if action in {"add", "remove"} and method != "POST":
                            code = 405
                            raise PermissionError("Addon secret changes require the POST method.")
                        if action == "add" and (not isinstance(secret_value, str) or not secret_value):
                            code = 400
                            raise ValueError("Addon secret creation requires a non-empty JSON 'secret' field.")
                        with contextlib.redirect_stdout(io.StringIO()) as captured:
                            _addons.addon_secret_command(addon_id, action, command_args[2] if len(command_args) > 2 else None,
                                                 secret_value=secret_value if action == "add" else None, database=db)
                        output_text = re.sub(r"\x1b\[[0-9;]*m", "", captured.getvalue()).strip()
                        out.update({"message": "Addon secret operation completed.", "command": command,
                                    "output": output_text})
                    else:
                        with contextlib.redirect_stdout(io.StringIO()) as captured:
                            command_rc = _dispatch.dispatch(db, command, shlex.join(command_args))
                        output_text = re.sub(r"\x1b\[[0-9;]*m", "", captured.getvalue()).strip()
                        if command_rc != 0:
                            code = 400
                            raise ValueError(output_text or f"Command '{command}' failed.")
                        out.update({"message": f"Command '{command}' executed successfully.", "command": command,
                                    "output": output_text})
            except PermissionError as exc:
                code = code if code != 200 else 403
                out = {"status": "error", "database": db, "endpoint": path, "error": str(exc)}
            except FileNotFoundError as exc:
                code = code if code != 200 else 404; out = {"status": "error", "database": db, "endpoint": path, "error": str(exc)}
            except FileExistsError as exc:
                code = 409; out = {"status": "error", "database": db, "endpoint": path, "error": str(exc)}
            except Exception as exc:
                code = code if code != 200 else 400; out = {"status": "error", "database": db, "endpoint": path, "error": str(exc)}
            if 200 <= code < 400:
                _webhooks.emit_webhook_event(db, "api.request_succeeded", {"api_type": api_type, "endpoint": path, "method": method})
            else:
                _webhooks.emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method,
                                                                "status_code": code, "error": out.get("error", "Request failed")})
                direct_failure_events = (
                    ("/dump_db", "database.dump_failed"),
                    ("/show_tables", "table.query_failed"),
                    ("/select_from/", "record.query_failed"), ("/select/", "record.query_failed"),
                    ("/insert_into/", "record.insert_failed"), ("/insert/", "record.insert_failed"),
                    ("/create_table/", "table.create_failed"), ("/drop_table/", "table.drop_failed"),
                    ("/delete_from/", "table.truncate_failed"), ("/delete_record/", "record.delete_failed"),
                    ("/system_process/kill", "system.process_kill_failed"), ("/system_process", "system.process_list_failed"),
                )
                failure_event = next((event for prefix, event in direct_failure_events
                                      if path == prefix or path.startswith(prefix)), "")
                if failure_event:
                    _webhooks.emit_webhook_event(db, failure_event, {"endpoint": path, "method": method,
                                                            "status_code": code, "error": out.get("error", "Request failed")})
            self.send_json(code, out)

    class ThreadedHTTPServer(http.server.ThreadingHTTPServer):
        daemon_threads = True
        allow_reuse_address = True

    server = ThreadedHTTPServer((address, port), Handler)
    server.requests_by_ip = {}
    server.rate_limit_lock = threading.Lock()
    if proto == "https":
        api_dir = cfg_file.parent
        cert = api_dir / "server.crt"
        key = api_dir / "server.key"
        pem = api_dir / "server.pem"
        if not cert.exists() or not key.exists():
            subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-keyout", str(key),
                            "-out", str(cert), "-days", "365", "-nodes", "-subj", "/CN=localhost"],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            pem.write_bytes(cert.read_bytes() + key.read_bytes())
            os.chmod(key, 0o600); os.chmod(pem, 0o600)
        import ssl
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(str(cert), str(key))
        server.socket = context.wrap_socket(server.socket, server_side=True)
    print(f"[API] {db}/{api_type} listening at {proto}://{address}:{port}{base_path}/", flush=True)
    server.serve_forever()


def check_api_port_available(db: str, api_type: str, address: str, port: int) -> None:
    if DB_ROOT.exists():
        for base in DB_ROOT.iterdir():
            if not base.is_dir(): continue
            for kind in ("public", "secret"):
                if base.name == db and kind == api_type: continue
                cfg_path = base / "api" / kind / "api.cfg"
                cfg = read_kv(cfg_path)
                if cfg and cfg.get("Port", "8080") == str(port) and cfg.get("Address", "localhost") == address:
                    raise ValueError(f"Address '{address}' and port {port} are already configured for database '{base.name}' API '{kind}'.")


def api_setup(db: str, api_type: str) -> None:
    _core.ensure_db_layout(db)
    _core.show_cli_banner()
    print(f"{CYAN}{BOLD}      API SETUP ({api_type.upper()}) FOR: {db}      {RESET}\n")
    name = _dispatch.prompt_value("Enter API Name", "api")
    if not name.strip(): raise ValueError("API name is required.")
    protocol = _dispatch.prompt_value("Enter Protocol (http or https)", "http").lower()
    if protocol not in ("http", "https"): raise ValueError("Protocol must be http or https.")
    address = _dispatch.prompt_value("Enter API Address", "localhost")
    port_text = _dispatch.prompt_value("Enter API Port", "8080")
    if not port_text.isdigit() or not (1 <= int(port_text) <= 65535): raise ValueError("Port must be between 1 and 65535.")
    port = int(port_text)
    check_api_port_available(db, api_type, address, port)
    debug = _dispatch.prompt_value("Enter API Debug (true or false)", "true").lower()
    if debug not in ("true", "false"): raise ValueError("API Debug must be true or false.")
    allow_query_key = _dispatch.prompt_value("Allow query-string key authentication (true or false)", "false").lower()
    if allow_query_key not in ("true", "false"): raise ValueError("Allow query key must be true or false.")
    read_only = "false"
    if api_type == "public":
        read_only = _dispatch.prompt_value("Public API read-only mode (true or false)", "false").lower()
        if read_only not in ("true", "false"): raise ValueError("Read-only mode must be true or false.")
    remote_access = _dispatch.prompt_value("Allow automated remote database access (true or false)", "false").lower()
    if remote_access not in ("true", "false"): raise ValueError("Remote access must be true or false.")
    if remote_access == "true" and protocol != "https":
        raise ValueError("Automated remote access requires HTTPS and a trusted server certificate.")
    _keys.show_keys(db)
    key1 = _keys.resolve_key(db, getpass.getpass("Enter FIRST API Secret Key: ").strip())
    key2 = _keys.resolve_key(db, getpass.getpass("Enter SECOND API Secret Key: ").strip())
    if not key1 or not key2: raise ValueError("Both secret keys are required.")
    if any(ch in key1 + key2 for ch in "\n=/\r"): raise ValueError("API keys cannot contain '/', '=' or line breaks.")
    if hmac.compare_digest(key1, key2): raise ValueError("The two API keys must be different.")
    _keys.register_key(db, key1); _keys.register_key(db, key2)
    cfg_path = api_cfg_path(db, api_type)
    was_running = _processes.process_alive(cfg_path.parent / "api.pid")
    if was_running: _processes.stop_pid_file(cfg_path.parent / "api.pid")
    cfg = {"Name": name, "Protocol": protocol, "Address": address, "Port": str(port),
           "ApiDebug": debug, "AllowQueryKey": allow_query_key, "ReadOnly": read_only,
           "RemoteAccess": remote_access, "SecretKey1": key1, "SecretKey2": key2}
    write_kv(cfg_path, cfg, 0o600)
    auth_file = _remote.ensure_remote_access_authorization(db, api_type, cfg, rotate=True)
    if was_running: api_start(db, api_type)
    _core.cprint(f"API ({api_type}) setup completed successfully with two secret keys.")
    if auth_file:
        _core.cprint("==================================================", CYAN)
        _core.cprint("REMOTE ACCESS AUTHORIZATION GENERATED", CYAN)
        _core.cprint(f"CDBM file: {auth_file}", CYAN)
        _core.cprint("Transfer this file to the source database secrets/ directory and run conn_setup.", YELLOW)
        _core.cprint("==================================================", CYAN)
    _core.cprint(f"Base path: {protocol}://{address}:{port}{api_prefix(cfg)}/", CYAN)


def api_edit(db: str, api_type: str) -> None:
    _core.show_cli_banner()
    path = api_cfg_path(db, api_type)
    cfg = read_kv(path)
    if not cfg: raise ValueError(f"API ({api_type}) is not configured.")
    cfg["Name"] = _dispatch.prompt_value("Enter new Name", cfg.get("Name", "api"))
    cfg["Protocol"] = _dispatch.prompt_value("Enter new Protocol", cfg.get("Protocol", "http")).lower()
    if cfg["Protocol"] not in ("http", "https"): raise ValueError("Protocol must be http or https.")
    cfg["Address"] = _dispatch.prompt_value("Enter new Address", cfg.get("Address", "localhost"))
    port = _dispatch.prompt_value("Enter new Port", cfg.get("Port", "8080"))
    if not port.isdigit() or not (1 <= int(port) <= 65535): raise ValueError("Invalid port.")
    check_api_port_available(db, api_type, cfg["Address"], int(port))
    cfg["Port"] = port
    cfg["ApiDebug"] = _dispatch.prompt_value("Enter new API Debug", cfg.get("ApiDebug", "true")).lower()
    if cfg["ApiDebug"] not in ("true", "false"): raise ValueError("API Debug must be true or false.")
    cfg["AllowQueryKey"] = _dispatch.prompt_value("Allow query-string key authentication", cfg.get("AllowQueryKey", "false")).lower()
    if cfg["AllowQueryKey"] not in ("true", "false"): raise ValueError("AllowQueryKey must be true or false.")
    if api_type == "public":
        cfg["ReadOnly"] = _dispatch.prompt_value("Public API read-only mode", cfg.get("ReadOnly", "false")).lower()
        if cfg["ReadOnly"] not in ("true", "false"): raise ValueError("ReadOnly must be true or false.")
    cfg["RemoteAccess"] = _dispatch.prompt_value("Allow automated remote database access", cfg.get("RemoteAccess", "false")).lower()
    if cfg["RemoteAccess"] not in ("true", "false"): raise ValueError("RemoteAccess must be true or false.")
    if cfg["RemoteAccess"] == "true" and cfg["Protocol"] != "https":
        raise ValueError("Automated remote access requires HTTPS and a trusted server certificate.")
    _keys.show_keys(db)
    cfg["SecretKey1"] = _keys.resolve_key(db, getpass.getpass("Enter FIRST API Secret Key: ").strip())
    cfg["SecretKey2"] = _keys.resolve_key(db, getpass.getpass("Enter SECOND API Secret Key: ").strip())
    if not cfg["SecretKey1"] or not cfg["SecretKey2"] or hmac.compare_digest(cfg["SecretKey1"], cfg["SecretKey2"]):
        raise ValueError("Two different, non-empty secret keys are required.")
    if any(ch in cfg["SecretKey1"] + cfg["SecretKey2"] for ch in "\n=/\r"):
        raise ValueError("API keys cannot contain '/', '=' or line breaks.")
    _keys.register_key(db, cfg["SecretKey1"]); _keys.register_key(db, cfg["SecretKey2"])
    was_running = _processes.process_alive(path.parent / "api.pid")
    if was_running: _processes.stop_pid_file(path.parent / "api.pid")
    write_kv(path, cfg, 0o600)
    auth_file = _remote.ensure_remote_access_authorization(db, api_type, cfg, rotate=False)
    if was_running: api_start(db, api_type)
    _core.cprint("API configuration updated successfully.")
    if auth_file:
        _core.cprint(f"CDBM authorization file: {auth_file}", CYAN)
    elif cfg.get("RemoteAccess", "false").lower() != "true":
        _core.cprint("Automated remote access is disabled and any previous CDBM authorization has been revoked.", YELLOW)


def api_start(db: str, api_type: str) -> None:
    d = _core.ensure_db_layout(db)
    cfg_path = api_cfg_path(db, api_type)
    cfg = read_kv(cfg_path)
    if not cfg: raise ValueError(f"API ({api_type}) is not configured. Run api_setup {api_type} first.")
    api_pair(db, api_type)
    api_dir = cfg_path.parent
    pid_file = api_dir / "api.pid"
    if _processes.process_alive(pid_file): raise ValueError(f"API ({api_type}) is already running (PID {_processes.pid_value(pid_file)}).")
    address = cfg.get("Address", "localhost")
    port = int(cfg.get("Port", "8080"))
    with socket.socket() as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try: s.bind((address, port))
        except OSError as exc: raise ValueError(f"Address '{address}' and port {port} are unavailable: {exc}")
    log = (api_dir / "server.log").open("ab")
    token = uuid.uuid4().hex
    proc = subprocess.Popen(["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--serve", db, api_type],
                            stdin=subprocess.DEVNULL, stdout=log, stderr=log,
                            start_new_session=True, cwd=pathlib.Path.cwd(), env=_processes.process_env(token), close_fds=True)
    time.sleep(0.35)
    if proc.poll() is not None:
        log.close()
        raise RuntimeError(f"API failed to start. Check {api_dir / 'server.log'}.")
    _processes.write_managed_pid(pid_file, proc, token, f"api:{db}:{api_type}")
    log.close()
    _core.cprint(f"API ({api_type}) server started successfully on port {port} (PID: {proc.pid})!")
    _core.cprint(f"URL: {cfg.get('Protocol', 'http')}://{address}:{port}{api_prefix(cfg)}/", CYAN)
    _core.cprint("Authentication: Authorization: Bearer <key1>/<key2>", CYAN)


def api_status(db: str, api_type: str) -> None:
    path = api_cfg_path(db, api_type)
    cfg = read_kv(path)
    pid = path.parent / "api.pid"
    if not cfg: raise ValueError(f"API ({api_type}) is not configured.")
    running = _processes.process_alive(pid)
    print(f"{CYAN}{BOLD}=================================================={RESET}")
    print(f"{CYAN}{BOLD}       API SERVER STATUS ({api_type.upper()})       {RESET}")
    print(f"{CYAN}{BOLD}=================================================={RESET}")
    for label, value in (("Name", cfg.get("Name", "")), ("Type", api_type.upper()),
                         ("Status", "Running" if running else "Stopped"),
                         ("PID", str(_processes.pid_value(pid)) if running else "-"),
                         ("Protocol", cfg.get("Protocol", "http")), ("Address", cfg.get("Address", "localhost")),
                         ("Port", cfg.get("Port", "8080")), ("Base Path", api_prefix(cfg)),
                         ("Debug", cfg.get("ApiDebug", "true")),
                         ("Allow Query Key", cfg.get("AllowQueryKey", "false")),
                         ("Read Only", cfg.get("ReadOnly", "false")),
                         ("Remote Access", cfg.get("RemoteAccess", "false"))):
        print(f"  {BOLD}{label + ':':<15}{RESET} {GREEN if label == 'Status' and running else YELLOW}{value}{RESET}")
    print(f"{CYAN}=================================================={RESET}")


def api_request(db: str, args: list[str]) -> None:
    insecure = "--insecure" in args
    args = [item for item in args if item != "--insecure"]
    if len(args) < 2: raise ValueError("Usage: api_request <public|secret> <endpoint> [--insecure]")
    api_type = args[0]
    cfg_path = api_cfg_path(db, api_type)
    cfg = read_kv(cfg_path)
    if not cfg: raise ValueError(f"API ({api_type}) is not configured.")
    pid_file = cfg_path.parent / "api.pid"
    if not _processes.process_alive(pid_file): raise ValueError(f"API ({api_type}) is not running.")
    key1, key2 = api_pair(db, api_type)
    endpoint = " ".join(args[1:]).strip().lstrip("/").replace(" ", "/")
    protocol = cfg.get("Protocol", "http").lower()
    address = cfg.get("Address", "localhost")
    port = cfg.get("Port", "8080")
    local_cert = cfg_path.parent / "server.crt"
    request_host = address
    if protocol == "https" and not insecure and address in {"127.0.0.1", "::1"} and local_cert.is_file():
        request_host = "localhost"
    base = f"{protocol}://{request_host}:{port}{api_prefix(cfg)}"
    key_value = urllib.parse.quote(key1, safe="") + "/" + urllib.parse.quote(key2, safe="")
    url = f"{base}/{endpoint}/" if endpoint else f"{base}/"
    command = ["curl", "-sS", "--max-time", "10", "-H", f"Authorization: Bearer {key_value}"]
    if protocol == "https":
        if insecure:
            command.append("--insecure")
        elif request_host == "localhost" and local_cert.is_file():
            command.extend(["--cacert", str(local_cert)])
    command.append(url)
    result = subprocess.run(command, text=True, capture_output=True)
    if result.returncode:
        raise RuntimeError(result.stderr.strip() or "API request failed.")
    print(result.stdout)


def api_key_command(db: str, args: list[str]) -> None:
    if not args or args[0] == "list":
        _keys.show_keys(db); return
    action = args[0].lower()
    if action == "add":
        if len(args) != 2: raise ValueError("Usage: api_key add <key>")
        value = args[1]
        if not value or any(ch in value for ch in "\n=/") or "\r" in value: raise ValueError("Invalid key value. Keys cannot contain '/', '=' or line breaks.")
        records = _keys.key_records(db)
        if any(value == v for _, v in records): raise ValueError("This secret key already exists.")
        idx = 1
        names = {k for k, _ in records}
        while f"secret_key_{idx}" in names: idx += 1
        records.append((f"secret_key_{idx}", value)); _keys.write_key_records(db, records)
        _core.cprint(f"Secret key added successfully as secret_key_{idx}.")
    elif action == "remove":
        if len(args) != 2: raise ValueError("Usage: api_key remove <key|secret_key_N>")
        target = args[1]
        records = _keys.key_records(db)
        match = next(((k, v) for k, v in records if k == target or v == target), None)
        if match:
            for api_type in ("public", "secret"):
                api_cfg = read_kv(api_cfg_path(db, api_type))
                if match[1] in (api_cfg.get("SecretKey1"), api_cfg.get("SecretKey2")):
                    raise ValueError(f"Key '{target}' is currently used by API '{api_type}'. Edit/delete that API configuration first.")
        new = [(k, v) for k, v in records if k != target and v != target]
        if len(new) == len(records): raise ValueError(f"Secret key '{target}' was not found.")
        _keys.write_key_records(db, new); _core.cprint(f"Secret key '{target}' removed successfully.")
    else:
        raise ValueError("Usage: api_key <add|remove|list> <key>")


def running_api_types(db: str) -> list[str]:
    result = []
    for kind in ("public", "secret"):
        if _processes.process_alive(_core.db_dir(db) / "api" / kind / "api.pid"): result.append(kind)
    return result


def api_append_record(db: str, table: str, values: Any) -> list[str]:
    """Append an API record under one cross-thread/process critical section.

    The schema read, mapping validation, ID allocation, shard generation and
    manifest publication happen while the same table lock is held. The storage
    generation and manifest are written atomically by _commit_rows_unlocked().
    """
    folder, _, _ = _storage.table_paths(db, table)
    if not folder.is_dir():
        raise FileNotFoundError(f"Table '{table}' does not exist.")
    with _core.table_lock(folder):
        cols, _, _ = _storage._read_table_unlocked(folder)
        if isinstance(values, dict):
            mapping = {str(k): v for k, v in values.items()}
        elif isinstance(values, list):
            start = 1 if cols and cols[0] == "id" else 0
            mapping = {cols[start + i]: value for i, value in enumerate(values)
                       if start + i < len(cols)}
        else:
            raw = _core.clean_cell_value(values)
            parts = raw.split("|")
            start = 1 if cols and cols[0] == "id" else 0
            mapping = {cols[start + i]: value for i, value in enumerate(parts)
                       if start + i < len(cols)}

        col_mapping: dict[int, str] = {}
        for column, value in mapping.items():
            if column not in cols:
                raise ValueError(f"Column '{column}' does not exist in table '{table}'.")
            if column == "id":
                raise ValueError("The primary id column is generated automatically.")
            col_mapping[cols.index(column)] = _core.clean_cell_value(value)
        if not col_mapping:
            raise ValueError("No valid column values were provided.")
        return _storage._append_mapping_unlocked(folder, cols, col_mapping)


def api_delete_record(db: str, table: str, target: str) -> int:
    """Delete matching API record(s) with flock + atomic manifest publication."""
    folder, _, _ = _storage.table_paths(db, table)
    if not folder.is_dir():
        raise FileNotFoundError(f"Table '{table}' does not exist.")
    with _core.table_lock(folder):
        cols, rows, _ = _storage._read_table_unlocked(folder)
        remaining = [row for row in rows
                     if json.dumps(row, ensure_ascii=False) != target and " ".join(row) != target]
        removed = len(rows) - len(remaining)
        if removed:
            _storage._commit_rows_unlocked(folder, cols, remaining)
        return removed


def api_permissions_command(db: str, args: list[str]) -> None:
    d = _core.ensure_db_layout(db)
    path = d["api"] / "public" / "permissions.cfg"
    defaults = {"show_tables": "false", "dump_db": "false", "select_from": "false", "insert_into": "false",
                "create_table": "false", "drop_table": "false", "delete_from": "false", "delete_record": "false",
                "create_column": "false", "drop_column": "false", "show_columns": "false", "rename_column": "false",
                "update": "false", "rename_table": "false", "show_columns": "false", "search": "false", "index": "false",
                "import": "false", "export": "false", "backup": "false", "backups": "false", "backup_restore": "false",
                "backup_delete": "false", "backup_schedule": "false", "backup_configs": "false", "api_status": "false",
                "api_start": "false", "api_stop": "false", "api_delete": "false", "api_setup": "false", "api_edit": "false",
                "api_permissions": "false", "api_key": "false", "webhook_setup": "false",
                "webhook_status": "false", "webhook_start": "false", "webhook_stop": "false", "webhook_delete": "false",
                "webhook_configs": "false", "webhook_test": "false", "webhook_edit": "false", "webhook_events": "false",
                "webhook_secret": "false", "system_process": "false", "describe": "false", "webhook_list": "false",
                "create_dir": "false", "drop_dir": "false", "move_dir": "false", "rename_dir": "false",
                "show_dir": "false", "config_dir": "false", "create_file": "false", "drop_file": "false",
                "move_file": "false", "rename_file": "false", "show_files": "false", "edit_file": "false",
                "config_files": "false"}
    current = defaults.copy(); current.update(read_kv(path))
    if not args:
        print(f"{CYAN}{BOLD}Public API Permissions for '{db}':{RESET}")
        for key, val in current.items(): print(f"  - {CYAN}{key}{RESET}: {YELLOW}{val}{RESET}")
        return
    if len(args) != 2: raise ValueError("Usage: api_permissions <permission> <true|false>")
    name, value = args
    if name not in defaults: raise ValueError(f"Permission '{name}' does not exist.")
    current[name] = _core.parse_bool(value)
    write_kv(path, current, 0o600)
    _core.cprint(f"Permission '{name}' updated successfully to '{value}'.")
