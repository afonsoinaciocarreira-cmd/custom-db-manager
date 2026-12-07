"""Webhooks"""

from __future__ import annotations
from typing import Any
import contextlib
import datetime as dt
import getpass
import hashlib
import hmac
import json
import os
import pathlib
import re
import subprocess
import time
import urllib.error
import uuid
from . import addons as _addons
from . import core as _core
from . import dispatch as _dispatch
from .constants import APP_VERSION, BOLD, CYAN, GREEN, RESET, SHELL_SCRIPT, WEBHOOK_EVENT_CATALOG, YELLOW, _WEBHOOK_LOG_LOCK


# ==========================================================================
# Webhooks
# ==========================================================================

def webhook_paths(db: str) -> dict[str, pathlib.Path]:
    d = _core.ensure_db_layout(db)
    return {"webhooks": d["webhooks_cfg"], "secrets": d["webhook_secrets"],
            "events": d["webhook_events"], "log": d["webhook_log"]}


def webhook_records(db: str) -> dict[str, dict[str, Any]]:
    raw = _core._read_json_object(webhook_paths(db)["webhooks"])
    return {str(k): dict(v) for k, v in raw.items() if isinstance(v, dict)}


def webhook_write_records(db: str, records: dict[str, dict[str, Any]]) -> None:
    _core.atomic_write_json(webhook_paths(db)["webhooks"], records, 0o600)


def webhook_secret_records(db: str) -> dict[str, str]:
    raw = _core._read_json_object(webhook_paths(db)["secrets"])
    return {str(k): str(v) for k, v in raw.items()}


def webhook_event_enabled(db: str, event: str) -> bool:
    flags = _core._read_json_object(webhook_paths(db)["events"])
    return str(flags.get(event, "true")).lower() == "true"


def webhook_event_command(db: str, args: list[str]) -> None:
    if len(args) != 2:
        raise ValueError("Usage: webhook_events <event> <true|false>")
    event, state = args[0], _core.parse_bool(args[1])
    if event not in WEBHOOK_EVENT_CATALOG and not re.fullmatch(r"(?:database|table|column|index|record|data|backup|api|webhook|conn|system|addon)\.\*", event) and event != "*":
        raise ValueError(f"Webhook event '{event}' is not in the supported event catalog.")
    path = webhook_paths(db)["events"]
    flags = _core._read_json_object(path)
    flags[event] = state
    _core.atomic_write_json(path, flags, 0o600)
    _core.cprint(f"Webhook event '{event}' set to '{state}'.")


def webhook_selector_matches(selector: str, event: str, payload: dict[str, Any]) -> bool:
    name, sep, table_filter = selector.partition(":")
    if table_filter:
        if str(payload.get("table", "")) != table_filter:
            return False
    if name == "*":
        return True
    if name.endswith(".*"):
        return event.startswith(name[:-1])
    return name == event


def _append_webhook_log(db: str, entry: dict[str, Any]) -> None:
    path = webhook_paths(db)["log"]
    with _WEBHOOK_LOG_LOCK:
        path.parent.mkdir(parents=True, exist_ok=True)
        fd = os.open(path, os.O_CREAT | os.O_APPEND | os.O_WRONLY, 0o600)
        try:
            os.write(fd, (json.dumps(entry, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8"))
        finally:
            os.close(fd)


def _deliver_webhook(db: str, name: str, target: dict[str, Any], event: str,
                     payload: dict[str, Any], delivery_id: str) -> None:
    url = str(target.get("url", ""))
    if urllib.parse.urlsplit(url).scheme not in ("http", "https"):
        _append_webhook_log(db, {"time": dt.datetime.now().astimezone().isoformat(), "webhook": name,
                                 "event": event, "audit_event": "webhook.delivery_failed", "status_code": 0,
                                 "latency_ms": 0, "error": "Webhook URL must use HTTP or HTTPS.",
                                 "delivery_id": delivery_id})
        return
    paths = webhook_paths(db)
    secret_id = str(target.get("secret", ""))
    secret = webhook_secret_records(db).get(secret_id, "") if secret_id else ""
    try:
        payload = _addons.addon_transform_webhook_payload(db, name, target, event, payload)
    except Exception:
        pass
    body = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    signature = hmac.new(secret.encode("utf-8"), body, hashlib.sha256).hexdigest() if secret else ""
    retries = max(0, min(3, int(target.get("retries", 1))))
    timeout = max(1, min(30, int(target.get("timeout", 5))))
    last_status = 0
    last_error = ""
    latency_ms = 0
    for attempt in range(retries + 1):
        started = time.monotonic()
        req = urllib.request.Request(url, data=body, method="POST", headers={
            "Content-Type": "application/json; charset=utf-8",
            "User-Agent": f"CustomDB-Manager/{APP_VERSION}",
            "X-CustomDB-Event": event,
            "X-CustomDB-Delivery": delivery_id,
            "X-CustomDB-Signature": f"sha256={signature}" if signature else "",
        })
        try:
            with urllib.request.urlopen(req, timeout=timeout) as response:
                last_status = int(response.status)
                last_error = ""
        except urllib.error.HTTPError as exc:
            last_status = int(exc.code)
            last_error = f"HTTP {exc.code}"
        except Exception as exc:
            last_status = 0
            last_error = str(exc)
        latency_ms = int((time.monotonic() - started) * 1000)
        if 200 <= last_status < 300:
            break
        if last_status and last_status < 500:
            break
        if attempt < retries:
            time.sleep(min(0.25 * (attempt + 1), 0.75))
    delivery_event = "webhook.delivery_succeeded" if 200 <= last_status < 300 else "webhook.delivery_failed"
    _append_webhook_log(db, {"time": dt.datetime.now().astimezone().isoformat(), "webhook": name,
                             "event": event, "audit_event": delivery_event, "status_code": last_status,
                             "latency_ms": latency_ms, "error": last_error, "delivery_id": delivery_id})


def emit_webhook_event(db: str, event: str, data: dict[str, Any] | None = None, wait: bool = False) -> None:
    if not db or db == "none":
        return
    try:
        addon_payload = {"event": event, "database": db, "data": data or {}}
        _addons._addon_enqueue_worker_event(db, event, addon_payload)
    except Exception:
        pass
    workers: list[tuple[subprocess.Popen, float]] = []
    try:
        paths = webhook_paths(db)
        flags = _core._read_json_object(paths["events"])
        group = event.split(".", 1)[0] + ".*" if "." in event else "*"
        if str(flags.get("*", "true")).lower() != "true" or str(flags.get(group, "true")).lower() != "true" or str(flags.get(event, "true")).lower() != "true":
            return
        payload = {"event": event, "database": db,
                   "timestamp": dt.datetime.now(dt.timezone.utc).isoformat(),
                   "version": APP_VERSION, "data": data or {}}
        for name, record in webhook_records(db).items():
            if str(record.get("active", "false")).lower() != "true":
                continue
            subscriptions = record.get("events", ["*"])
            if isinstance(subscriptions, str): subscriptions = [x.strip() for x in subscriptions.split(",") if x.strip()]
            if not any(webhook_selector_matches(str(selector), event, payload.get("data", {})) for selector in subscriptions):
                continue
            delivery_id = uuid.uuid4().hex
            payload_json = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
            proc = subprocess.Popen(
                ["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--webhook-deliver",
                 db, name, event, payload_json, delivery_id],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                start_new_session=True, cwd=str(pathlib.Path.cwd()),
                env={**os.environ, "DB_MANAGER_SCRIPT": str(SHELL_SCRIPT)}, close_fds=True,
            )
            if wait:
                timeout = max(2, min(125, int(record.get("timeout", 5)) * (int(record.get("retries", 1)) + 1) + 2))
                workers.append((proc, float(timeout)))
        for proc, timeout in workers:
            try:
                proc.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                with contextlib.suppress(ProcessLookupError): proc.terminate()
                with contextlib.suppress(Exception): proc.wait(timeout=1)
    except Exception:
        return


def webhook_secret_command(db: str, args: list[str]) -> None:
    if not args or args[0].lower() == "list":
        records = webhook_secret_records(db)
        print(f"{CYAN}{BOLD}Webhook HMAC Secrets ({db}):{RESET}")
        if not records: print("  (No signing secrets registered)")
        for name, value in records.items():
            fingerprint = hashlib.sha256(value.encode("utf-8")).hexdigest()[:12]
            print(f"  - {CYAN}{name}{RESET}: [hidden] (sha256:{fingerprint})")
        return
    action = args[0].lower()
    if action == "add":
        if len(args) > 2: raise ValueError("Usage: webhook_secret add [secret_id]")
        records = webhook_secret_records(db)
        value = getpass.getpass("Enter webhook HMAC signing secret: ").strip()
        if len(value) < 16 or any(ch in value for ch in "\r\n\x00"):
            raise ValueError("HMAC secrets must contain at least 16 characters and no control line breaks.")
        if value in records.values(): raise ValueError("This signing secret is already registered.")
        name = args[1] if len(args) == 2 else ""
        if name:
            _core.valid_name(name, "webhook secret identifier")
            if name in records: raise FileExistsError(f"Webhook secret '{name}' already exists.")
        else:
            index = 1
            while f"webhook_secret_{index}" in records: index += 1
            name = f"webhook_secret_{index}"
        records[name] = value
        _core.atomic_write_json(webhook_paths(db)["secrets"], records, 0o600)
        _core.cprint(f"Webhook signing secret registered as '{name}'.")
        _core.cprint(f"Created parameters: id={name}, minimum_length=16, storage=per-database secrets, value=[hidden]", CYAN)
        return
    if action == "remove":
        if len(args) != 2: raise ValueError("Usage: webhook_secret remove <secret_id>")
        records = webhook_secret_records(db)
        name = args[1]
        if name not in records: raise FileNotFoundError("Webhook signing secret not found.")
        if any(str(item.get("secret", "")) == name for item in webhook_records(db).values()):
            raise ValueError("This secret is assigned to a webhook. Reassign or remove that webhook first.")
        del records[name]
        _core.atomic_write_json(webhook_paths(db)["secrets"], records, 0o600)
        _core.cprint(f"Webhook signing secret '{name}' removed successfully.")
        return
    raise ValueError("Usage: webhook_secret <add|remove|list> [secret_id]")


def _validate_webhook_record(name: str, url: str, events: list[str], secret_id: str,
                             retries: int = 1, timeout: int = 5) -> dict[str, Any]:
    _core.valid_name(name, "webhook name")
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        raise ValueError("Webhook URL must be an absolute HTTP or HTTPS URL.")
    if not events: events = ["*"]
    for event in events:
        pattern = event.partition(":")[0]
        if pattern not in WEBHOOK_EVENT_CATALOG and not re.fullmatch(r"(?:database|table|column|index|record|data|backup|api|webhook|conn|system|addon)\.\*", pattern) and pattern != "*":
            raise ValueError(f"Unsupported webhook event selector: {event}")
        if ":" in event and (not event.partition(":")[2] or "/" in event.partition(":")[2]):
            raise ValueError(f"Invalid table filter in webhook selector: {event}")
    if not 0 <= int(retries) <= 3: raise ValueError("Webhook retries must be between 0 and 3.")
    if not 1 <= int(timeout) <= 30: raise ValueError("Webhook timeout must be between 1 and 30 seconds.")
    return {"url": url, "events": events, "active": "true", "secret": secret_id,
            "retries": int(retries), "timeout": int(timeout),
            "created_at": dt.datetime.now(dt.timezone.utc).isoformat()}


def webhook_list(db: str, as_json: bool = False) -> None:
    records = webhook_records(db)
    if as_json:
        print(json.dumps({"status": "success", "database": db, "webhooks": records}, ensure_ascii=False, indent=2))
        return
    print(f"{CYAN}{BOLD}Registered Webhooks ({db}):{RESET}")
    if not records: print("  (No webhooks registered)")
    for name, record in records.items():
        print(f"  - {CYAN}{name}{RESET} -> Status: {GREEN if record.get('active') == 'true' else YELLOW}{record.get('active', 'false')}{RESET}, URL: {record.get('url', '')}, Events: {', '.join(record.get('events', []))}")


def webhook_setup(db: str, args: list[str]) -> None:
    if args:
        if len(args) < 2: raise ValueError("Usage: webhook_setup <name> <url> [events] [secret] [--retries=N]")
        name, url = args[0], args[1]
        option_args = [x for x in args[2:] if x.startswith("--")]
        value_args = [x for x in args[2:] if not x.startswith("--")]
        events = [x for x in value_args[0].split(",") if x] if value_args else ["*"]
        secret_id = value_args[1] if len(value_args) >= 2 else ""
        retries = next((int(x.split("=", 1)[1]) for x in option_args if x.startswith("--retries=")), 1)
        target = _validate_webhook_record(name, url, events, secret_id, retries)
    else:
        _core.show_cli_banner()
        print(f"{CYAN}{BOLD}      WEBHOOK SETUP FOR: {db}      {RESET}\n")
        name = _dispatch.prompt_value("Enter Webhook Name")
        url = _dispatch.prompt_value("Enter Destination URL")
        events_text = _dispatch.prompt_value("Enter Events (comma-separated or *)", "*")
        secret_value = getpass.getpass("HMAC signing secret (leave blank to skip): ").strip()
        secret_id = ""
        if secret_value:
            if len(secret_value) < 16 or any(ch in secret_value for ch in "\r\n\x00"):
                raise ValueError("HMAC secrets must contain at least 16 characters and no control line breaks.")
            secrets_store = webhook_secret_records(db)
            secret_id = next((key for key, value in secrets_store.items() if hmac.compare_digest(value, secret_value)), "")
            if not secret_id:
                index = 1
                while f"webhook_secret_{index}" in secrets_store: index += 1
                secret_id = f"webhook_secret_{index}"
                secrets_store[secret_id] = secret_value
                _core.atomic_write_json(webhook_paths(db)["secrets"], secrets_store, 0o600)
        retries = int(_dispatch.prompt_value("Retry attempts (0-3)", "1"))
        target = _validate_webhook_record(name, url, [x.strip() for x in events_text.split(",") if x.strip()], secret_id, retries)
    records = webhook_records(db)
    if name in records: raise FileExistsError(f"Webhook '{name}' already exists.")
    if secret_id and secret_id not in webhook_secret_records(db): raise ValueError(f"HMAC secret '{secret_id}' is not registered.")
    records[name] = target
    webhook_write_records(db, records)
    _core.cprint(f"Webhook '{name}' registered successfully.")
    print(f"{CYAN}Created webhook parameters:{RESET}")
    for key in ("url", "events", "active", "secret", "retries", "timeout", "created_at"):
        value = target.get(key, "")
        if key == "secret" and value: value = f"{value} [value hidden]"
        print(f"  - {key}: {value}")


def webhook_status(db: str, name: str) -> None:
    record = webhook_records(db).get(name)
    if record is None: raise FileNotFoundError(f"Webhook '{name}' does not exist.")
    print(f"{CYAN}{BOLD}Webhook Status: {name} ({db}){RESET}")
    for key in ("url", "active", "events", "secret", "retries", "timeout", "created_at"):
        value = record.get(key, "")
        if key == "secret" and value: value = f"{value} (value hidden)"
        print(f"  - {CYAN}{key}{RESET}: {value}")
    print("  Recent deliveries:")
    log_path = webhook_paths(db)["log"]
    if log_path.exists():
        entries = []
        for line in log_path.read_text(encoding="utf-8", errors="replace").splitlines()[-100:]:
            with contextlib.suppress(json.JSONDecodeError):
                item = json.loads(line)
                if item.get("webhook") == name: entries.append(item)
        for item in entries[-10:]:
            print(f"    - {item.get('time', '')} | {item.get('event', '')} | HTTP {item.get('status_code', 0)} | {item.get('latency_ms', 0)} ms | {item.get('error', '')}")
        if not entries: print("    (No delivery history)")
    else: print("    (No delivery history)")


def webhook_configs(db: str, args: list[str]) -> None:
    if not args: raise ValueError("Usage: webhook_configs <name> [key] [value]")
    name = args[0]
    records = webhook_records(db)
    if name not in records: raise FileNotFoundError(f"Webhook '{name}' does not exist.")
    record = records[name]
    if len(args) == 1:
        print(f"{CYAN}{BOLD}Webhook Configuration ({name}):{RESET}")
        for key, value in record.items():
            shown = f"{value} (hidden)" if key == "secret" and value else value
            print(f"  - {CYAN}{key}{RESET}: {shown}")
        print("Use: webhook_configs <name> <url|events|active|secret|retries|timeout> <value>")
        return
    if len(args) == 2:
        key = args[1]
        if key not in record: raise ValueError(f"Webhook configuration key '{key}' does not exist.")
        value = record[key]
        if key == "secret" and value: value = f"{value} [value hidden]"
        print(f"{key}={value}")
        return
    if len(args) != 3: raise ValueError("Usage: webhook_configs <name> <key> <value>")
    key, value = args[1], args[2]
    if key == "url":
        parsed = urllib.parse.urlsplit(value)
        if parsed.scheme not in ("http", "https") or not parsed.netloc: raise ValueError("Webhook URL must use HTTP or HTTPS.")
        record[key] = value
    elif key == "events":
        record[key] = [x.strip() for x in value.split(",") if x.strip()]
        _validate_webhook_record(name, record["url"], record[key], str(record.get("secret", "")), int(record.get("retries", 1)))
    elif key == "active": record[key] = _core.parse_bool(value)
    elif key == "secret":
        if value and value not in webhook_secret_records(db): raise ValueError("The selected webhook HMAC secret is not registered.")
        record[key] = value
    elif key == "retries":
        if not value.isdigit() or not 0 <= int(value) <= 3: raise ValueError("retries must be between 0 and 3.")
        record[key] = int(value)
    elif key == "timeout":
        if not value.isdigit() or not 1 <= int(value) <= 30: raise ValueError("timeout must be between 1 and 30 seconds.")
        record[key] = int(value)
    else: raise ValueError("Supported keys: url, events, active, secret, retries, timeout.")
    records[name] = record
    webhook_write_records(db, records)
    _core.cprint(f"Webhook '{name}' configuration '{key}' updated successfully.")
    print(f"{CYAN}Updated webhook parameters:{RESET}")
    for param in ("url", "events", "active", "secret", "retries", "timeout", "created_at"):
        value = records[name].get(param, "")
        if param == "secret" and value: value = f"{value} [value hidden]"
        print(f"  - {param}: {value}")


def webhook_edit(db: str, args: list[str]) -> None:
    if len(args) >= 3:
        webhook_configs(db, args)
        return
    if len(args) != 1: raise ValueError("Usage: webhook_edit <name>")
    name = args[0]
    records = webhook_records(db)
    if name not in records: raise FileNotFoundError(f"Webhook '{name}' does not exist.")
    current = records[name]
    _core.show_cli_banner()
    print(f"{CYAN}{BOLD}      EDIT WEBHOOK: {name}      {RESET}\n")
    url = _dispatch.prompt_value("Destination URL", current.get("url", ""))
    events = _dispatch.prompt_value("Events (comma-separated or *)", ",".join(current.get("events", ["*"])))
    active = _core.parse_bool(_dispatch.prompt_value("Active (true or false)", str(current.get("active", "true"))))
    secret_id = _dispatch.prompt_value("HMAC Secret ID (optional)", str(current.get("secret", "")))
    retries = int(_dispatch.prompt_value("Retry attempts (0-3)", str(current.get("retries", 1))))
    replacement = _validate_webhook_record(name, url, [x.strip() for x in events.split(",") if x.strip()], secret_id, retries,
                                           int(current.get("timeout", 5)))
    replacement["active"] = active
    replacement["created_at"] = current.get("created_at", replacement["created_at"])
    if secret_id and secret_id not in webhook_secret_records(db): raise ValueError(f"HMAC secret '{secret_id}' is not registered.")
    records[name] = replacement
    webhook_write_records(db, records)
    _core.cprint(f"Webhook '{name}' updated successfully.")
    print(f"{CYAN}Updated webhook parameters:{RESET}")
    for param in ("url", "events", "active", "secret", "retries", "timeout", "created_at"):
        value = records[name].get(param, "")
        if param == "secret" and value: value = f"{value} [value hidden]"
        print(f"  - {param}: {value}")


def webhook_command(db: str, command: str, args: list[str]) -> None:
    if command == "webhook_setup": webhook_setup(db, args); return
    if command == "webhook_secret": webhook_secret_command(db, args); return
    if command == "webhook_events": webhook_event_command(db, args); return
    if command == "webhook_list": webhook_list(db); return
    if command == "webhook_status":
        if len(args) != 1: raise ValueError("Usage: webhook_status <name>")
        webhook_status(db, args[0]); return
    if command in ("webhook_start", "webhook_stop"):
        if len(args) != 1: raise ValueError(f"Usage: {command} <name>")
        records = webhook_records(db)
        if args[0] not in records: raise FileNotFoundError(f"Webhook '{args[0]}' does not exist.")
        records[args[0]]["active"] = "true" if command == "webhook_start" else "false"
        webhook_write_records(db, records)
        _core.cprint(f"Webhook '{args[0]}' {'activated' if command == 'webhook_start' else 'paused'} successfully.")
        print(f"{CYAN}Updated parameters: name={args[0]}, active={records[args[0]]['active']}{RESET}")
        return
    if command == "webhook_delete":
        if len(args) != 1: raise ValueError("Usage: webhook_delete <name>")
        records = webhook_records(db)
        if args[0] not in records: raise FileNotFoundError(f"Webhook '{args[0]}' does not exist.")
        del records[args[0]]
        webhook_write_records(db, records)
        _core.cprint(f"Webhook '{args[0]}' deleted successfully.")
        return
    if command == "webhook_configs": webhook_configs(db, args); return
    if command == "webhook_edit": webhook_edit(db, args); return
    if command == "webhook_test":
        if len(args) != 1: raise ValueError("Usage: webhook_test <name>")
        record = webhook_records(db).get(args[0])
        if record is None: raise FileNotFoundError(f"Webhook '{args[0]}' does not exist.")
        target = dict(record)
        target["active"] = "true"
        payload = {"event": "webhook.ping", "database": db,
                   "timestamp": dt.datetime.now(dt.timezone.utc).isoformat(),
                   "version": APP_VERSION, "data": {"test": True, "webhook": args[0]}}
        delivery_id = uuid.uuid4().hex
        payload_json = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
        subprocess.Popen(["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--webhook-deliver",
                          db, args[0], "webhook.ping", payload_json, delivery_id],
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True, cwd=str(pathlib.Path.cwd()),
                         env={**os.environ, "DB_MANAGER_SCRIPT": str(SHELL_SCRIPT)}, close_fds=True)
        _core.cprint(f"Test event queued for webhook '{args[0]}'.", CYAN)
        return
    raise ValueError(f"Unknown webhook command: {command}")
