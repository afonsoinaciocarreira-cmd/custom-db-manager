"""External connections and remote access (.cdbm exchange)"""

from __future__ import annotations
from typing import Any
import base64
import contextlib
import datetime as dt
import getpass
import hashlib
import hmac
import json
import os
import pathlib
import shlex
import time
import urllib.error
import uuid
from . import api as _api
from . import core as _core
from . import dispatch as _dispatch
from . import webhooks as _webhooks
from .constants import APP_VERSION, BOLD, CDBM_FORMAT, CDBM_FORMAT_VERSION, CYAN, GREEN, REMOTE_COMMANDS, REMOTE_COMMAND_SCOPES, REMOTE_SCOPES, RESET


# ==========================================================================
# External connections and remote access (.cdbm exchange)
# ==========================================================================

def remote_command_scope(command: str, args: list[str]) -> str:
    scope = REMOTE_COMMAND_SCOPES.get(command, "")
    if command == "index" and len(args) > 1 and args[1].lower() != "status":
        return "schema.write"
    return scope


def connection_paths(db: str) -> dict[str, pathlib.Path]:
    d = _core.ensure_db_layout(db)
    return {"records": d["connections_cfg"], "secrets": d["connection_secrets"]}


def connection_records(db: str) -> dict[str, dict[str, Any]]:
    raw = _core._read_json_object(connection_paths(db)["records"])
    return {str(k): dict(v) for k, v in raw.items() if isinstance(v, dict)}


def write_connection_records(db: str, records: dict[str, dict[str, Any]]) -> None:
    _core.atomic_write_json(connection_paths(db)["records"], records, 0o600)


def connection_secret_records(db: str) -> dict[str, str]:
    raw = _core._read_json_object(connection_paths(db)["secrets"])
    return {str(k): str(v) for k, v in raw.items()}


def _cdbm_core(document: dict[str, Any]) -> dict[str, Any]:
    return {key: value for key, value in document.items() if key not in {"checksum_sha256", "signature_hmac_sha512"}}


def validate_cdbm_file(path: pathlib.Path) -> dict[str, Any]:
    path = path.expanduser().resolve(strict=True)
    if not path.is_file() or path.stat().st_size > 65536:
        raise ValueError("The CDBM authorization file must be a regular file no larger than 64 KiB.")
    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise ValueError(f"Cannot read CDBM authorization file: {exc}") from exc
    if not isinstance(document, dict) or document.get("format") != CDBM_FORMAT or document.get("format_version") != CDBM_FORMAT_VERSION:
        raise ValueError("Unsupported CDBM authorization format or version.")
    auth_key_text = str(document.get("auth_key", ""))
    try:
        auth_key = base64.b64decode(auth_key_text, validate=True)
    except Exception as exc:
        raise ValueError("The CDBM authentication key is not valid Base64.") from exc
    if len(auth_key) < 64:
        raise ValueError("The CDBM authentication key must contain at least 512 bits of entropy.")
    canonical = json.dumps(_cdbm_core(document), sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    checksum = hashlib.sha256(canonical).hexdigest()
    signature = hmac.new(auth_key, canonical, hashlib.sha512).hexdigest()
    if not hmac.compare_digest(checksum, str(document.get("checksum_sha256", ""))):
        raise ValueError("CDBM integrity checksum validation failed.")
    if not hmac.compare_digest(signature, str(document.get("signature_hmac_sha512", ""))):
        raise ValueError("CDBM HMAC-SHA512 signature validation failed.")
    target = document.get("target")
    if not isinstance(target, dict) or not target.get("instance_id") or not target.get("database") or not target.get("base_url"):
        raise ValueError("The CDBM file is missing target instance metadata.")
    if not isinstance(document.get("scope"), list) or not document["scope"]:
        raise ValueError("The CDBM file does not define an authorization scope.")
    return document


def _remote_url(value: str) -> str:
    parsed = urllib.parse.urlsplit(value.strip())
    if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password or parsed.query or parsed.fragment:
        raise ValueError("External connection URLs must be absolute HTTPS URLs without embedded credentials, query strings, or fragments.")
    if parsed.port and not (1 <= parsed.port <= 65535):
        raise ValueError("External connection URL contains an invalid port.")
    return value.strip().rstrip("/")


def _remote_access_state_path(db: str, api_type: str) -> pathlib.Path:
    return _core.dirs(db)["secrets"] / f"remote_access_{api_type}.json"


def _cdbm_export_path(db: str, api_type: str) -> pathlib.Path:
    return _core.dirs(db)["secrets"] / f"{db}-{api_type}-remote-access.cdbm"


def ensure_remote_access_authorization(db: str, api_type: str, cfg: dict[str, str], rotate: bool = False) -> pathlib.Path | None:
    enabled = str(cfg.get("RemoteAccess", "false")).lower() == "true"
    state_path = _remote_access_state_path(db, api_type)
    export_path = _cdbm_export_path(db, api_type)
    if not enabled:
        for path in (state_path, export_path):
            with contextlib.suppress(FileNotFoundError): path.unlink()
        return None
    if cfg.get("Protocol", "http").lower() != "https":
        raise ValueError("Automated remote access requires HTTPS with a certificate trusted by connecting clients.")
    base_url = f"https://{cfg.get('Address', 'localhost')}:{cfg.get('Port', '8080')}{_api.api_prefix(cfg)}"
    existing_valid = False
    if not rotate and state_path.exists() and export_path.exists():
        try:
            existing = validate_cdbm_file(export_path)
            state = _core._read_json_object(state_path)
            existing_key = base64.b64decode(existing["auth_key"], validate=True)
            existing_valid = (
                existing.get("target", {}).get("base_url", "").rstrip("/") == base_url.rstrip("/")
                and existing.get("target", {}).get("instance_id") == state.get("instance_id")
                and hmac.compare_digest(hashlib.sha256(existing_key).hexdigest(), str(state.get("auth_key_sha256", "")))
                and not state.get("revoked", False)
            )
        except Exception:
            existing_valid = False
    if existing_valid:
        return export_path
    instance_id = uuid.uuid4().hex
    auth_key = os.urandom(64)
    document = {
        "format": CDBM_FORMAT,
        "format_version": CDBM_FORMAT_VERSION,
        "issued_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "target": {"instance_id": instance_id, "database": db, "api_type": api_type, "base_url": base_url},
        "scope": list(REMOTE_SCOPES),
        "auth_key": base64.b64encode(auth_key).decode("ascii"),
    }
    canonical = json.dumps(document, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    document["checksum_sha256"] = hashlib.sha256(canonical).hexdigest()
    document["signature_hmac_sha512"] = hmac.new(auth_key, canonical, hashlib.sha512).hexdigest()
    _core.atomic_write_json(export_path, document, 0o600)
    _core.atomic_write_json(state_path, {
        "instance_id": instance_id,
        "auth_key_sha256": hashlib.sha256(auth_key).hexdigest(),
        "scope": list(REMOTE_SCOPES),
        "issued_at": document["issued_at"],
        "revoked": False,
    }, 0o600)
    return export_path


def _no_redirect_opener():
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, req, fp, code, msg, headers, newurl):
            return None
    return urllib.request.build_opener(NoRedirect)


def _load_connection_auth(connection: dict[str, Any]) -> tuple[dict[str, Any], bytes]:
    document = validate_cdbm_file(pathlib.Path(str(connection.get("auth_file", ""))))
    auth_key = base64.b64decode(document["auth_key"], validate=True)
    if document["target"]["instance_id"] != connection.get("instance_id"):
        raise ValueError("The selected CDBM file belongs to a different target instance.")
    return document, auth_key


def _connection_request(connection: dict[str, Any], endpoint: str, body: dict[str, Any] | None = None):
    document, auth_key = _load_connection_auth(connection)
    base_url = _remote_url(str(connection.get("url", "")))
    expected_base = str(document["target"].get("base_url", "")).rstrip("/")
    if not expected_base:
        raise ValueError("The CDBM file does not contain a target API base URL.")
    trusted = urllib.parse.urlsplit(_remote_url(expected_base))
    supplied = urllib.parse.urlsplit(base_url)
    trusted_port = trusted.port or 443
    supplied_port = supplied.port or 443
    if (trusted.scheme, (trusted.hostname or "").lower(), trusted_port, trusted.path.rstrip("/")) != (
            supplied.scheme, (supplied.hostname or "").lower(), supplied_port, supplied.path.rstrip("/")):
        raise ValueError("The configured connection URL does not match the target API URL embedded in the CDBM authorization file.")
    payload = json.dumps(body or {}, ensure_ascii=False, separators=(",", ":")).encode("utf-8") if body is not None else None
    method = "POST" if payload is not None else "GET"
    request = urllib.request.Request(base_url + endpoint, data=payload, method=method, headers={
        "Accept": "application/json",
        "Content-Type": "application/json; charset=utf-8",
        "User-Agent": f"CustomDB-Manager/{APP_VERSION}",
        "X-CDBM-Authorization": base64.b64encode(auth_key).decode("ascii"),
        "X-CDBM-Instance": str(document["target"]["instance_id"]),
    })
    timeout = max(1, min(30, int(connection.get("timeout", 10))))
    started = time.monotonic()
    try:
        with _no_redirect_opener().open(request, timeout=timeout) as response:
            raw = response.read(2_000_001)
            if len(raw) > 2_000_000: raise RuntimeError("Remote response exceeded the 2 MiB limit.")
            result = json.loads(raw.decode("utf-8"))
            return int(response.status), result, int((time.monotonic() - started) * 1000)
    except urllib.error.HTTPError as exc:
        raw = exc.read(2_000_001)
        try: result = json.loads(raw.decode("utf-8"))
        except Exception: result = {"status": "error", "error": f"HTTP {exc.code}"}
        return int(exc.code), result, int((time.monotonic() - started) * 1000)


def _connection_handshake(connection: dict[str, Any]) -> tuple[dict[str, Any], int]:
    document, _auth_key = _load_connection_auth(connection)
    code, result, latency = _connection_request(connection, "/_remote/handshake")
    if code != 200 or result.get("status") != "success" or result.get("remote_access") is not True:
        raise RuntimeError(str(result.get("error") or f"Remote handshake failed with HTTP {code}."))
    if result.get("instance_id") != connection.get("instance_id"):
        raise RuntimeError("Remote handshake instance identifier does not match the authorization file.")
    if result.get("database") != document["target"].get("database") or result.get("api_type") != document["target"].get("api_type"):
        raise RuntimeError("Remote handshake target metadata does not match the CDBM authorization file.")
    if set(result.get("scope", [])) != set(document.get("scope", [])):
        raise RuntimeError("Remote handshake permission scope does not match the CDBM authorization file.")
    return result, latency


def conn_list(db: str) -> None:
    records = connection_records(db)
    print(f"{CYAN}{BOLD}External Database Connections ({db}):{RESET}")
    if not records: print("  (No external connections registered)")
    for name, record in records.items():
        print(f"  - {name}: {record.get('url', '')} | target={record.get('database', '')} | instance={str(record.get('instance_id', ''))[:12]}… | timeout={record.get('timeout', 10)}s")


def _store_connection_cdbm(db: str, name: str, source: pathlib.Path) -> pathlib.Path:
    source = source.expanduser().resolve(strict=True)
    validate_cdbm_file(source)
    target_dir = _core.dirs(db)["secrets"].resolve()
    target_dir.mkdir(parents=True, exist_ok=True)
    name_token = hashlib.sha256(name.encode("utf-8")).hexdigest()[:12]
    content = source.read_bytes()
    fingerprint = hashlib.sha256(content).hexdigest()[:12]
    stored_path = target_dir / f"connection-{name_token}-{fingerprint}.cdbm"
    if source != stored_path.resolve(strict=False):
        _core.atomic_write_bytes(stored_path, content, 0o600)
    return stored_path.resolve()


def _remove_managed_connection_cdbm(db: str, name: str, value: str) -> None:
    if not value:
        return
    candidate = pathlib.Path(value)
    try:
        candidate.resolve().relative_to(_core.dirs(db)["secrets"].resolve())
    except (ValueError, OSError):
        return
    name_token = hashlib.sha256(name.encode("utf-8")).hexdigest()[:12]
    if candidate.name.startswith(f"connection-{name_token}-") and candidate.suffix == ".cdbm":
        with contextlib.suppress(FileNotFoundError):
            candidate.unlink()


def _connection_configure(db: str, name: str, url: str, auth_path: str, previous: dict[str, Any] | None = None) -> None:
    _core.valid_name(name, "connection name")
    url = _remote_url(url)
    source = pathlib.Path(auth_path).expanduser().resolve(strict=True)
    document = validate_cdbm_file(source)
    previous_auth = str((previous or {}).get("auth_file", ""))
    source = _store_connection_cdbm(db, name, source)
    copied_path = source if str(source) != previous_auth else None
    document = validate_cdbm_file(source)
    record = {
        "url": url,
        "auth_file": str(source),
        "instance_id": str(document["target"]["instance_id"]),
        "database": str(document["target"]["database"]),
        "api_type": str(document["target"].get("api_type", "secret")),
        "timeout": int((previous or {}).get("timeout", 10)),
        "created_at": (previous or {}).get("created_at", dt.datetime.now(dt.timezone.utc).isoformat()),
        "updated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
    }
    try:
        _connection_handshake(record)
    except Exception:
        if copied_path is not None:
            with contextlib.suppress(FileNotFoundError): copied_path.unlink()
        raise
    records = connection_records(db)
    records[name] = record
    write_connection_records(db, records)
    if previous_auth and previous_auth != str(source):
        _remove_managed_connection_cdbm(db, name, previous_auth)
    _core.cprint(f"External connection '{name}' registered and authenticated successfully.")
    print(f"{CYAN}Created connection parameters:{RESET}")
    for key in ("url", "database", "api_type", "instance_id", "auth_file", "timeout", "created_at", "updated_at"):
        print(f"  - {key}: {record.get(key, '')}")


def conn_setup(db: str, args: list[str]) -> None:
    if args:
        if len(args) != 3: raise ValueError("Usage: conn_setup <name> <https-api-url> <authorization.cdbm>")
        _connection_configure(db, args[0], args[1], args[2]); return
    _core.show_cli_banner()
    print(f"{CYAN}{BOLD}      EXTERNAL CONNECTION SETUP FOR: {db}      {RESET}\n")
    name = _dispatch.prompt_value("Connection name")
    url = _dispatch.prompt_value("Target API base URL (HTTPS)")
    auth_path = _dispatch.prompt_value("Path to target .cdbm authorization file")
    _connection_configure(db, name, url, auth_path)


def conn_edit(db: str, args: list[str]) -> None:
    if len(args) not in (1, 3): raise ValueError("Usage: conn_edit <name> [https-api-url authorization.cdbm]")
    records = connection_records(db)
    name = args[0]
    if name not in records: raise FileNotFoundError(f"External connection '{name}' does not exist.")
    current = records[name]
    if len(args) == 3:
        _connection_configure(db, name, args[1], args[2], current)
        _core.cprint(f"External connection '{name}' updated successfully.")
        return
    _core.show_cli_banner()
    print(f"{CYAN}{BOLD}      EDIT EXTERNAL CONNECTION: {name}      {RESET}\n")
    url = _dispatch.prompt_value("Target API base URL (HTTPS)", str(current.get("url", "")))
    auth_path = _dispatch.prompt_value("Path to target .cdbm authorization file", str(current.get("auth_file", "")))
    _connection_configure(db, name, url, auth_path, current)
    _core.cprint(f"External connection '{name}' updated successfully.")


def conn_configs(db: str, args: list[str]) -> None:
    if not args: raise ValueError("Usage: conn_configs <name> [key] [value]")
    records = connection_records(db)
    name = args[0]
    if name not in records: raise FileNotFoundError(f"External connection '{name}' does not exist.")
    record = records[name]
    if len(args) == 1:
        print(f"{CYAN}{BOLD}External Connection Configuration ({name}):{RESET}")
        for key, value in record.items():
            shown = "[protected CDBM file]" if key == "auth_file" else value
            print(f"  - {key}: {shown}")
        return
    if len(args) == 2:
        key = args[1]
        if key not in record: raise ValueError("Supported connection keys: url, timeout, auth_file.")
        value = "[protected CDBM file]" if key == "auth_file" else record[key]
        print(f"{key}={value}")
        return
    if len(args) != 3: raise ValueError("Usage: conn_configs <name> [key] [value]")
    key, value = args[1], args[2]
    if key == "url": record[key] = _remote_url(value)
    elif key == "timeout":
        if not value.isdigit() or not 1 <= int(value) <= 30: raise ValueError("timeout must be between 1 and 30 seconds.")
        record[key] = int(value)
    elif key == "auth_file":
        old_auth = str(record.get("auth_file", ""))
        source = pathlib.Path(value).expanduser().resolve(strict=True)
        document = validate_cdbm_file(source)
        stored = _store_connection_cdbm(db, name, source)
        record["auth_file"] = str(stored)
        record["instance_id"] = str(document["target"]["instance_id"])
        record["database"] = str(document["target"]["database"])
        record["api_type"] = str(document["target"].get("api_type", "secret"))
    else: raise ValueError("Supported connection keys: url, timeout, auth_file.")
    record["updated_at"] = dt.datetime.now(dt.timezone.utc).isoformat()
    try:
        _connection_handshake(record)
    except Exception:
        if key == "auth_file" and str(record.get("auth_file", "")) != old_auth:
            _remove_managed_connection_cdbm(db, name, str(record.get("auth_file", "")))
        raise
    records[name] = record
    write_connection_records(db, records)
    if key == "auth_file" and old_auth != str(record.get("auth_file", "")):
        _remove_managed_connection_cdbm(db, name, old_auth)
    _core.cprint(f"Connection '{name}' setting '{key}' updated and verified.")


def conn_status(db: str, args: list[str], test_only: bool = False) -> None:
    if len(args) != 1: raise ValueError(f"Usage: {'conn_test' if test_only else 'conn_status'} <name>")
    name = args[0]
    record = connection_records(db).get(name)
    if record is None: raise FileNotFoundError(f"External connection '{name}' does not exist.")
    result, latency = _connection_handshake(record)
    if test_only:
        _core.cprint(f"Connection '{name}' test succeeded. HTTPS authorization and remote-access handshake are valid.")
    else:
        print(f"{CYAN}{BOLD}External Connection Status: {name}{RESET}")
        print(f"  - Status: {GREEN}Online{RESET}")
        print(f"  - Target database: {result.get('database', record.get('database', ''))}")
        print(f"  - API type: {result.get('api_type', record.get('api_type', ''))}")
        print(f"  - Latency: {latency} ms")
        print(f"  - Remote access: enabled")


def conn_delete(db: str, args: list[str]) -> None:
    if len(args) != 1: raise ValueError("Usage: conn_delete <name>")
    name = args[0]
    records = connection_records(db)
    if name not in records: raise FileNotFoundError(f"External connection '{name}' does not exist.")
    auth_file = str(records[name].get("auth_file", ""))
    del records[name]
    write_connection_records(db, records)
    _remove_managed_connection_cdbm(db, name, auth_file)
    _core.cprint(f"External connection '{name}' removed successfully.")


def conn_secret_command(db: str, args: list[str], secret_value: str | None = None) -> None:
    records = connection_secret_records(db)
    if not args or args[0] == "list":
        print(f"{CYAN}{BOLD}External Connection Secrets ({db}):{RESET}")
        if not records: print("  (No connection secrets registered)")
        for name, value in records.items():
            fingerprint = hashlib.sha256(value.encode("utf-8")).hexdigest()[:12]
            print(f"  - {name}: [hidden] (sha256:{fingerprint})")
        return
    action = args[0].lower()
    if action == "add":
        if len(args) > 2: raise ValueError("Usage: conn_secret add [secret_id]")
        name = args[1] if len(args) == 2 else f"conn_secret_{len(records) + 1}"
        _core.valid_name(name, "connection secret identifier")
        if name in records: raise FileExistsError(f"Connection secret '{name}' already exists.")
        value = (secret_value if secret_value is not None else getpass.getpass("Enter external connection secret: ")).strip()
        if len(value) < 16 or any(ch in value for ch in "\r\n\x00"):
            raise ValueError("Connection secrets must contain at least 16 characters and no control line breaks.")
        records[name] = value
        _core.atomic_write_json(connection_paths(db)["secrets"], records, 0o600)
        _core.cprint(f"External connection secret '{name}' stored securely.")
        return
    if action == "remove":
        if len(args) != 2: raise ValueError("Usage: conn_secret remove <secret_id>")
        if args[1] not in records: raise FileNotFoundError(f"Connection secret '{args[1]}' does not exist.")
        del records[args[1]]
        _core.atomic_write_json(connection_paths(db)["secrets"], records, 0o600)
        _core.cprint(f"External connection secret '{args[1]}' removed.")
        return
    raise ValueError("Usage: conn_secret <add|remove|list> [secret_id]")


def remote_cli_exec(db: str, request_json: str) -> int:
    request = json.loads(request_json)
    if not isinstance(request, dict): raise ValueError("Remote command request must be a JSON object.")
    command = str(request.get("command", ""))
    args = request.get("args", [])
    if command not in REMOTE_COMMANDS or not isinstance(args, list) or any(not isinstance(x, str) for x in args):
        raise PermissionError("The requested remote command is not in the CDBM command allow-list.")
    required_scope = remote_command_scope(command, args)
    if not required_scope or required_scope not in REMOTE_SCOPES:
        raise PermissionError(f"The requested remote command '{command}' is outside the CDBM permission scope.")
    if any(item.startswith("--conn=") for item in args):
        raise ValueError("Nested remote connection routing is not allowed.")
    if command in {"backup_restore", "backup_delete", "drop_dir", "move_dir", "rename_dir", "drop_file", "move_file", "rename_file"} and "--force" not in args:
        raise PermissionError(f"Remote '{command}' requires the explicit --force flag.")
    if command == "export" and not args:
        raise PermissionError("Remote export requires an explicit destination path.")
    if command == "import" and not args:
        raise PermissionError("Remote import requires an explicit source path.")
    return _dispatch.dispatch(db, command, shlex.join(args))


def connection_execute(db: str, name: str, command: str, args: list[str]) -> int:
    record = connection_records(db).get(name)
    if record is None: raise FileNotFoundError(f"External connection '{name}' is not registered in database '{db}'.")
    if command not in REMOTE_COMMANDS:
        raise PermissionError(f"Command '{command}' is not supported for remote execution.")
    if command in {"drop_dir", "move_dir", "rename_dir", "drop_file", "move_file", "rename_file"} and "--force" not in args:
        raise PermissionError(f"Remote '{command}' requires the explicit --force flag.")
    _webhooks.emit_webhook_event(db, "conn.remote_command_started", {"connection": name, "command": command})
    try:
        _connection_handshake(record)
        code, result, latency = _connection_request(record, "/_remote/execute", {"command": command, "args": args})
        if code != 200 or result.get("status") != "success":
            raise RuntimeError(str(result.get("error") or f"Remote command failed with HTTP {code}."))
        output = str(result.get("output", ""))
        if output: print(output)
        _core.cprint(f"[REMOTE] '{command}' executed on '{name}' ({latency} ms).", CYAN)
        _webhooks.emit_webhook_event(db, "conn.remote_command_succeeded", {"connection": name, "command": command, "latency_ms": latency})
        return int(result.get("return_code", 0))
    except Exception as exc:
        _webhooks.emit_webhook_event(db, "conn.remote_command_failed", {"connection": name, "command": command, "error": str(exc)})
        raise
