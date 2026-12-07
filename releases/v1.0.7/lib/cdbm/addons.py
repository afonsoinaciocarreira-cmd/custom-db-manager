"""Addons: installation, configuration, secrets, and workers"""

from __future__ import annotations
from typing import Any
import ast
import base64
import contextlib
import datetime as dt
import getpass
import hashlib
import hmac
import io
import json
import os
import pathlib
import re
import shlex
import shutil
import signal
import ssl
import subprocess
import sys
import threading
import time
import urllib.error
import uuid
from . import core as _core
from . import dispatch as _dispatch
from . import native as _native
from . import processes as _processes
from . import webhooks as _webhooks
from .constants import ADDON_REGISTRY, ADDON_ROOT, APP_VERSION, BOLD, CDBM_ADDON_CATALOG_API, CDBM_ADDON_FORMAT, CDBM_ADDON_FORMAT_VERSION, CDBM_ADDON_PERMISSIONS, CDBM_ADDON_RAW_ROOT, CYAN, DB_ROOT, PROJECT_ROOT, RESET, SHELL_SCRIPT, WEBHOOK_EVENT_CATALOG, YELLOW, _ADDON_DEFAULT_EVENTS, _ADDON_MAX_PACKAGE_BYTES, _ADDON_MAX_PAYLOAD_BYTES, _ADDON_READ_COMMANDS, _ADDON_SECRET_PREFIX, _ADDON_WRITE_COMMANDS


# ==========================================================================
# Addons and the native addon runtime
# ==========================================================================

def _addon_id(value: str) -> str:
    value = str(value).strip()
    if not re.fullmatch(r"[a-z][a-z0-9]*(?:-[a-z0-9]+)*", value):
        raise ValueError("Addon names must use lowercase letters, numbers, and single hyphens, and start with a letter.")
    return value


def _ensure_addon_root() -> None:
    if ADDON_ROOT.is_symlink():
        raise RuntimeError("The addon directory must not be a symbolic link.")
    ADDON_ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(ADDON_ROOT, 0o700)


def _addon_dir(addon_id: str) -> pathlib.Path:
    return ADDON_ROOT / _addon_id(addon_id)


def _addon_package_path(addon_id: str) -> pathlib.Path:
    return _addon_dir(addon_id) / f"{_addon_id(addon_id)}.cdbm-addon"


def _addon_worker_pid_path(addon_id: str) -> pathlib.Path:
    return _addon_dir(addon_id) / "worker.pid"


def _addon_registry_read() -> dict[str, Any]:
    _ensure_addon_root()
    if ADDON_REGISTRY.is_symlink():
        raise RuntimeError("The addon registry must not be a symbolic link.")
    if not ADDON_REGISTRY.exists():
        return {"format": CDBM_ADDON_FORMAT, "format_version": 1, "addons": {}}
    try:
        data = json.loads(ADDON_REGISTRY.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"The addon registry is unreadable: {exc}") from exc
    if not isinstance(data, dict) or not isinstance(data.get("addons"), dict):
        raise RuntimeError("The addon registry has an invalid structure.")
    return data


def _addon_registry_write(registry: dict[str, Any]) -> None:
    _ensure_addon_root()
    _core.atomic_write_json(ADDON_REGISTRY, registry, 0o600)
    os.chmod(ADDON_REGISTRY, 0o600)


def _addon_semver(value: Any, field: str) -> tuple[int, int, int]:
    if not isinstance(value, str) or not re.fullmatch(r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)", value):
        raise ValueError(f"Addon field '{field}' must be a semantic version in MAJOR.MINOR.PATCH form.")
    return tuple(int(part) for part in value.split("."))


def _addon_canonical_bytes(core: dict[str, Any]) -> bytes:
    return json.dumps(core, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def _addon_validate_package(raw: bytes) -> tuple[dict[str, Any], str]:
    if not isinstance(raw, (bytes, bytearray)) or not raw or len(raw) > _ADDON_MAX_PACKAGE_BYTES:
        raise ValueError("Addon package is empty or exceeds the 2 MiB package limit.")
    try:
        package = json.loads(bytes(raw).decode("utf-8", errors="strict"))
    except (UnicodeError, json.JSONDecodeError) as exc:
        raise ValueError(f"Addon package must be valid UTF-8 JSON: {exc}") from exc
    if not isinstance(package, dict):
        raise ValueError("Addon package root must be a JSON object.")
    required = {"format", "format_version", "addon_id", "name", "version", "min_cdbm_version",
                "description", "permissions", "entrypoint", "payload_b64", "checksum_sha256"}
    allowed = required | {"runtime"}
    missing = required - set(package)
    unknown = set(package) - allowed
    if missing:
        raise ValueError("Addon package is missing required fields: " + ", ".join(sorted(missing)))
    if unknown:
        raise ValueError("Addon package contains unsupported fields: " + ", ".join(sorted(unknown)))
    if package.get("format") != CDBM_ADDON_FORMAT or type(package.get("format_version")) is not int or package["format_version"] != CDBM_ADDON_FORMAT_VERSION:
        raise ValueError("Unsupported addon package format or format_version.")
    runtime = package.get("runtime", "python-legacy-v1")
    if runtime not in {"python-legacy-v1", "cdbm-native-v1"}:
        raise ValueError(f"Unsupported addon runtime identifier: {runtime!r}.")
    addon_id = _addon_id(package.get("addon_id", ""))
    if not isinstance(package.get("name"), str) or not package["name"].strip() or len(package["name"]) > 120:
        raise ValueError("Addon field 'name' must be a non-empty string of at most 120 characters.")
    if not isinstance(package.get("description"), str) or len(package["description"]) > 500:
        raise ValueError("Addon field 'description' must be a string of at most 500 characters.")
    version = _addon_semver(package.get("version"), "version")
    minimum = _addon_semver(package.get("min_cdbm_version"), "min_cdbm_version")
    current = _addon_semver(APP_VERSION, "APP_VERSION")
    permissions = package.get("permissions")
    if not isinstance(permissions, list) or any(not isinstance(item, str) for item in permissions):
        raise ValueError("Addon field 'permissions' must be an array of permission strings.")
    if len(permissions) != len(set(permissions)):
        raise ValueError("Addon permissions must not contain duplicates.")
    unknown_permissions = set(permissions) - CDBM_ADDON_PERMISSIONS
    if unknown_permissions:
        raise ValueError("Addon declares unsupported permissions: " + ", ".join(sorted(unknown_permissions)))
    if not (set(permissions) & {"webhook.transform", "bot.worker", "addon.cli"}):
        raise ValueError("Addon must declare at least one runtime capability: webhook.transform, bot.worker, or addon.cli.")
    if runtime == "python-legacy-v1" and "addon.cli" in permissions:
        raise ValueError("The addon.cli permission requires the cdbm-native-v1 runtime.")
    entrypoint = package.get("entrypoint")
    if not isinstance(entrypoint, str) or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", entrypoint):
        raise ValueError("Addon field 'entrypoint' must be a valid function identifier.")
    payload_b64 = package.get("payload_b64")
    if not isinstance(payload_b64, str) or len(payload_b64) > ((_ADDON_MAX_PAYLOAD_BYTES + 2) // 3) * 4 + 8:
        raise ValueError("Addon field 'payload_b64' is invalid or too large.")
    try:
        payload_bytes = base64.b64decode(payload_b64.encode("ascii"), validate=True)
        source = payload_bytes.decode("utf-8", errors="strict")
    except (UnicodeError, ValueError, base64.binascii.Error) as exc:
        raise ValueError("Addon payload_b64 must contain strict Base64-encoded UTF-8 source code.") from exc
    if not payload_bytes or len(payload_bytes) > _ADDON_MAX_PAYLOAD_BYTES:
        raise ValueError("Addon payload is empty or exceeds the 1 MiB source limit.")
    if runtime == "cdbm-native-v1":
        try:
            program = _native._NativeParser(source).parse()
        except Exception as exc:
            raise ValueError(f"Native addon language validation failed: {exc}") from exc
        if entrypoint not in program["functions"]:
            raise ValueError(f"Native addon entrypoint '{entrypoint}' is not declared as a function.")
        entrypoint_params = program["functions"][entrypoint]["params"]
        if (len(entrypoint_params) != 2 or [item[0] for item in entrypoint_params] != ["context", "payload"]
                or entrypoint_params[0][1] is not None or entrypoint_params[1][1] not in {"null", "None"}):
            raise ValueError(f"Native addon entrypoint '{entrypoint}' must use the signature fn {entrypoint}(context, payload = null) {{ ... }}.")
    else:
        try:
            tree = ast.parse(source, filename=f"{addon_id}.py", mode="exec")
        except SyntaxError as exc:
            raise ValueError(f"Addon Python syntax validation failed at line {exc.lineno}: {exc.msg}") from exc
        functions = [node for node in tree.body if isinstance(node, ast.FunctionDef) and node.name == entrypoint]
        if len(functions) != 1:
            raise ValueError(f"Addon entrypoint '{entrypoint}' must be defined exactly once as a top-level function.")
        fn = functions[0]
        if len(fn.args.args) != 2 or [arg.arg for arg in fn.args.args] != ["context", "payload"] or len(fn.args.defaults) != 1 or not isinstance(fn.args.defaults[0], ast.Constant) or fn.args.defaults[0].value is not None:
            raise ValueError(f"Addon entrypoint '{entrypoint}' must use the signature def {entrypoint}(context, payload=None):.")
    core = {key: value for key, value in package.items() if key != "checksum_sha256"}
    expected = hashlib.sha256(_addon_canonical_bytes(core)).hexdigest()
    supplied = package.get("checksum_sha256")
    if not isinstance(supplied, str) or not re.fullmatch(r"[0-9a-f]{64}", supplied) or not hmac.compare_digest(expected, supplied):
        raise ValueError("Addon SHA-256 checksum verification failed.")
    normalized = dict(package)
    normalized["addon_id"] = addon_id
    normalized["runtime"] = runtime
    normalized["permissions"] = list(permissions)
    normalized["version_tuple"] = version
    normalized["minimum_tuple"] = minimum
    return normalized, source


def _addon_package_metadata(package: dict[str, Any]) -> dict[str, Any]:
    return {key: package[key] for key in ("addon_id", "name", "version", "min_cdbm_version", "description", "permissions", "entrypoint", "runtime", "checksum_sha256")}


def _addon_read_package(path: pathlib.Path) -> tuple[dict[str, Any], str]:
    if path.is_symlink() or not path.is_file():
        raise ValueError("Addon package must be a regular, non-symlink file.")
    try:
        size = path.stat().st_size
        if size > _ADDON_MAX_PACKAGE_BYTES:
            raise ValueError("Addon package exceeds the 2 MiB package limit.")
        return _addon_validate_package(path.read_bytes())
    except OSError as exc:
        raise ValueError(f"Unable to read addon package: {exc}") from exc


def _addon_audit(event: str, data: dict[str, Any] | None = None, database: str | None = None) -> None:
    if event not in WEBHOOK_EVENT_CATALOG:
        return
    targets: list[str] = []
    if database and database != "none":
        with contextlib.suppress(Exception):
            target = _core.valid_name(database, "database name")
            if (DB_ROOT / target / f"{target}.db").is_file(): targets = [target]
    if not targets and DB_ROOT.is_dir() and not DB_ROOT.is_symlink():
        for path in DB_ROOT.iterdir():
            if path.is_dir() and not path.is_symlink() and (path / f"{path.name}.db").is_file():
                with contextlib.suppress(Exception):
                    targets.append(_core.valid_name(path.name, "database name"))
    for target in targets:
        with contextlib.suppress(Exception):
            _webhooks.emit_webhook_event(target, event, data or {})


def _addon_integrity(path: pathlib.Path, expected_id: str | None = None) -> tuple[dict[str, Any], str]:
    package, source = _addon_read_package(path)
    if expected_id and package["addon_id"] != expected_id:
        raise ValueError("Addon package identifier does not match the requested addon name.")
    return package, source


def _addon_install_bytes(raw: bytes, source_label: str, database: str | None = None,
                         discovered_source: pathlib.Path | None = None) -> str:
    package, _source = _addon_validate_package(raw)
    if package["minimum_tuple"] > _addon_semver(APP_VERSION, "APP_VERSION"):
        raise ValueError(f"Addon requires Custom DB Manager {package['min_cdbm_version']} or later; current engine is {APP_VERSION}.")
    addon_id = package["addon_id"]
    registry = _addon_registry_read()
    entries = registry["addons"]
    existing = entries.get(addon_id, {}) if isinstance(entries.get(addon_id, {}), dict) else {}
    old_version = existing.get("version")
    if old_version:
        old_tuple = _addon_semver(old_version, "installed version")
        if package["version_tuple"] < old_tuple:
            raise ValueError(f"Refusing to downgrade addon '{addon_id}' from {old_version} to {package['version']}.")
        if package["version_tuple"] == old_tuple and existing.get("checksum_sha256") != package["checksum_sha256"]:
            raise ValueError(f"Addon '{addon_id}' already has version {old_version} with a different checksum; use a new semantic version.")
        if package["version_tuple"] == old_tuple and existing.get("checksum_sha256") == package["checksum_sha256"]:
            return addon_id
    state_dir = _addon_dir(addon_id)
    if state_dir.is_symlink():
        raise RuntimeError(f"Addon state directory is a symbolic link: {state_dir}")
    state_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(state_dir, 0o700)
    worker_was_active = _processes.process_alive(_addon_worker_pid_path(addon_id))
    if worker_was_active:
        _processes.stop_pid_file(_addon_worker_pid_path(addon_id))
    package_path = _addon_package_path(addon_id)
    package_document = json.loads(raw.decode("utf-8", errors="strict"))
    _core.atomic_write_text(package_path, json.dumps(package_document, ensure_ascii=False, indent=2) + "\n", 0o600)
    os.chmod(package_path, 0o600)
    preserved_enabled = bool(existing.get("enabled", False))
    entry = {
        **_addon_package_metadata(package),
        "enabled": preserved_enabled,
        "installed_at": existing.get("installed_at") or dt.datetime.now(dt.timezone.utc).isoformat(),
        "updated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "source": source_label,
        "package_path": str(package_path.relative_to(ADDON_ROOT)),
    }
    if discovered_source:
        try: entry["discovered_source"] = str(discovered_source.resolve().relative_to(ADDON_ROOT.resolve()))
        except ValueError: pass
    elif existing.get("discovered_source"):
        entry["discovered_source"] = existing["discovered_source"]
    entries[addon_id] = entry
    _addon_registry_write(registry)
    if worker_was_active and preserved_enabled and "bot.worker" in package["permissions"]:
        with contextlib.suppress(Exception): addon_start(addon_id, database=database, emit_event=False, require_consent=True)
    _addon_audit("addon.installed", {"addon_id": addon_id, "version": package["version"], "source": source_label}, database)
    return addon_id


def _addon_fetch_https(url: str, max_bytes: int = _ADDON_MAX_PACKAGE_BYTES) -> bytes:
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password:
        raise ValueError("Addon URLs must use HTTPS and must not contain embedded credentials.")
    request = urllib.request.Request(url, headers={"Accept": "application/vnd.github+json, application/json", "User-Agent": f"CustomDB-Manager/{APP_VERSION}"})
    context = ssl.create_default_context()
    with urllib.request.urlopen(request, timeout=30, context=context) as response:
        final = urllib.parse.urlsplit(response.geturl())
        if final.scheme != "https":
            raise ValueError("Addon downloads must not redirect to non-HTTPS URLs.")
        data = response.read(max_bytes + 1)
    if len(data) > max_bytes:
        raise ValueError("Remote addon response exceeds the configured size limit.")
    return data


def addon_install(source: str, database: str | None = None) -> None:
    source = str(source).strip()
    if not source:
        raise ValueError("Usage: addon_install <name|path|url>")
    if source.startswith("https://"):
        raw = _addon_fetch_https(source)
        addon_id = _addon_install_bytes(raw, f"https:{urllib.parse.urlsplit(source).hostname}", database)
    elif "/" not in source and "\\" not in source and not source.endswith(".cdbm-addon"):
        short_name = _addon_id(source)
        url = f"{CDBM_ADDON_RAW_ROOT}/{short_name}/{short_name}.cdbm-addon"
        raw = _addon_fetch_https(url)
        addon_id = _addon_install_bytes(raw, "official-github-catalog", database)
        if addon_id != short_name:
            raise ValueError("The official package identifier does not match the requested addon name.")
    else:
        path = pathlib.Path(source).expanduser()
        if not path.is_absolute(): path = pathlib.Path.cwd() / path
        raw = path.read_bytes()
        addon_id = _addon_install_bytes(raw, "local-file", database)
    _core.cprint(f"Addon '{addon_id}' installed successfully. It remains disabled until 'addon_enable {addon_id}' is run.")


def addon_discover() -> None:
    _ensure_addon_root()
    registry = _addon_registry_read()
    entries = registry["addons"]
    candidates: list[pathlib.Path] = []
    for current, dirs_list, files in os.walk(ADDON_ROOT, followlinks=False):
        current_path = pathlib.Path(current)
        dirs_list[:] = [name for name in dirs_list if not (current_path / name).is_symlink()
                         and name not in {"__pycache__", "addon-backup"}]
        for name in files:
            path = current_path / name
            if name.endswith(".cdbm-addon") and not path.is_symlink(): candidates.append(path)
    candidates.sort(key=lambda path: (len(path.relative_to(ADDON_ROOT).parts), str(path).casefold()))
    seen: set[str] = set()
    for source_path in candidates:
        try:
            package, _source = _addon_read_package(source_path)
            addon_id = package["addon_id"]
            if addon_id in seen: continue
            seen.add(addon_id)
            if source_path.resolve() == _addon_package_path(addon_id).resolve():
                registry = _addon_registry_read()
                existing = registry["addons"].get(addon_id)
                if existing and existing.get("checksum_sha256") == package["checksum_sha256"]:
                    continue
                if existing and _addon_semver(existing.get("version", "0.0.0"), "installed version") >= package["version_tuple"]:
                    continue
                _addon_install_bytes(source_path.read_bytes(), "drop-in", discovered_source=source_path)
            else:
                registry = _addon_registry_read()
                existing = registry["addons"].get(addon_id)
                if existing and _addon_semver(existing.get("version", "0.0.0"), "installed version") >= package["version_tuple"]:
                    continue
                _addon_install_bytes(source_path.read_bytes(), "drop-in", discovered_source=source_path)
        except Exception as exc:
            with contextlib.suppress(Exception):
                log_path = ADDON_ROOT / "discovery.log"
                fd = os.open(log_path, os.O_CREAT | os.O_APPEND | os.O_WRONLY, 0o600)
                try: os.write(fd, (f"{dt.datetime.now(dt.timezone.utc).isoformat()} {source_path.name}: {exc}\n").encode("utf-8", errors="replace"))
                finally: os.close(fd)


def _addon_state_entry(addon_id: str) -> dict[str, Any]:
    addon_id = _addon_id(addon_id)
    registry = _addon_registry_read()
    entry = registry["addons"].get(addon_id)
    if not isinstance(entry, dict):
        raise FileNotFoundError(f"Addon '{addon_id}' is not registered. Use 'addon_install' or drop a .cdbm-addon package into db_manage/addons/.")
    return entry


def addon_list(args: list[str]) -> None:
    available = "--available" in args
    as_json = "--json" in args
    unknown = [item for item in args if item not in {"--available", "--json"}]
    if unknown: raise ValueError("Usage: addon_list [--available] [--json]")
    registry = _addon_registry_read()
    installed = []
    for addon_id, entry in sorted(registry["addons"].items()):
        worker = _processes.process_alive(_addon_worker_pid_path(addon_id))
        installed.append({"addon_id": addon_id, "name": entry.get("name", addon_id), "version": entry.get("version", ""),
                          "enabled": bool(entry.get("enabled", False)), "status": "enabled" if entry.get("enabled") else "disabled",
                          "permissions": entry.get("permissions", []), "worker_state": "running" if worker else "stopped",
                          "min_cdbm_version": entry.get("min_cdbm_version", ""), "runtime": entry.get("runtime", "python-legacy-v1"),
                          "checksum_sha256": entry.get("checksum_sha256", "")})
    result: dict[str, Any] = {"status": "success", "engine_version": APP_VERSION, "installed": installed}
    if available:
        try:
            result["available"] = _addon_catalog_available(registry)
        except Exception as exc:
            result["available"] = []
            result["catalog_error"] = str(exc)
    if as_json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return
    print(f"{BOLD}{CYAN}Installed Addons{RESET}")
    if not installed: print("  (No addons registered)")
    for item in installed:
        perms = ", ".join(item["permissions"]) or "none"
        print(f"  - {item['addon_id']} ({item['version']}) — {item['status']}; worker: {item['worker_state']}; permissions: {perms}")
    if available:
        print(f"\n{BOLD}{CYAN}Official GitHub Addon Catalog{RESET}")
        for item in result.get("available", []):
            compatible = "compatible" if item.get("compatible") else "incompatible"
            update = "; update available" if item.get("update_available") else ""
            print(f"  - {item['addon_id']} ({item['version']}) — {compatible}{update}")
        if result.get("catalog_error"):
            print(f"  Catalog unavailable: {result['catalog_error']}")


def _github_contents_json(url: str) -> Any:
    data = _addon_fetch_https(url, max_bytes=8 * 1024 * 1024)
    try: return json.loads(data.decode("utf-8"))
    except (UnicodeError, json.JSONDecodeError) as exc: raise ValueError(f"Invalid GitHub Contents API response: {exc}") from exc


def _addon_catalog_available(registry: dict[str, Any]) -> list[dict[str, Any]]:
    root_items = _github_contents_json(CDBM_ADDON_CATALOG_API)
    if not isinstance(root_items, list):
        raise ValueError("GitHub addon catalog root did not return a directory listing.")
    current_version = _addon_semver(APP_VERSION, "APP_VERSION")
    result: list[dict[str, Any]] = []
    for directory in root_items:
        if not isinstance(directory, dict) or directory.get("type") != "dir" or directory.get("name") == "addon-backup":
            continue
        try:
            addon_id = _addon_id(directory.get("name", ""))
        except ValueError:
            continue
        listing_url = directory.get("url")
        if not isinstance(listing_url, str) or not listing_url.startswith("https://api.github.com/"):
            continue
        listing = _github_contents_json(listing_url)
        if not isinstance(listing, list):
            continue
        manifest_item = next((item for item in listing if isinstance(item, dict)
                              and item.get("name") == "catalog.json" and item.get("type") == "file"), None)
        package_item = next((item for item in listing if isinstance(item, dict)
                             and item.get("name") == f"{addon_id}.cdbm-addon" and item.get("type") == "file"), None)
        if not manifest_item or not package_item:
            continue
        content_url = manifest_item.get("url")
        if not isinstance(content_url, str) or not content_url.startswith("https://api.github.com/"):
            continue
        response = _github_contents_json(content_url)
        if not isinstance(response, dict) or response.get("encoding") != "base64" or not isinstance(response.get("content"), str):
            raise ValueError(f"GitHub did not return inline catalog metadata for '{addon_id}'.")
        try:
            manifest_raw = base64.b64decode(response["content"], validate=False)
            manifest = json.loads(manifest_raw.decode("utf-8", errors="strict"))
        except (ValueError, UnicodeError, json.JSONDecodeError) as exc:
            raise ValueError(f"Catalog metadata for '{addon_id}' is not valid UTF-8 JSON.") from exc
        if not isinstance(manifest, dict):
            raise ValueError(f"Catalog metadata for '{addon_id}' must be a JSON object.")
        required = {"format", "format_version", "addon_id", "name", "version", "min_cdbm_version",
                    "description", "permissions", "checksum_sha256", "package_file"}
        allowed = required | {"runtime"}
        if not required.issubset(manifest) or set(manifest) - allowed:
            raise ValueError(f"Catalog metadata for '{addon_id}' has missing or unsupported fields.")
        runtime = manifest.get("runtime", "python-legacy-v1")
        if runtime not in {"python-legacy-v1", "cdbm-native-v1"}:
            raise ValueError(f"Catalog metadata for '{addon_id}' declares an unsupported runtime.")
        if manifest["format"] != "custom-db-manager-addon-catalog" or type(manifest["format_version"]) is not int or manifest["format_version"] != 1:
            raise ValueError(f"Catalog metadata for '{addon_id}' has an unsupported format.")
        if manifest["addon_id"] != addon_id or manifest["package_file"] != f"{addon_id}.cdbm-addon":
            raise ValueError(f"Catalog metadata for '{addon_id}' contains a mismatched package identity.")
        version = _addon_semver(manifest["version"], "catalog version")
        minimum = _addon_semver(manifest["min_cdbm_version"], "catalog min_cdbm_version")
        permissions = manifest["permissions"]
        if (not isinstance(permissions, list) or any(not isinstance(item, str) for item in permissions)
                or len(permissions) != len(set(permissions)) or set(permissions) - CDBM_ADDON_PERMISSIONS):
            raise ValueError(f"Catalog metadata for '{addon_id}' declares invalid permissions.")
        if not re.fullmatch(r"[0-9a-f]{64}", str(manifest["checksum_sha256"])):
            raise ValueError(f"Catalog metadata for '{addon_id}' has an invalid SHA-256 checksum.")
        if not isinstance(manifest["name"], str) or not manifest["name"].strip() or not isinstance(manifest["description"], str):
            raise ValueError(f"Catalog metadata for '{addon_id}' has invalid descriptive fields.")
        local = registry["addons"].get(addon_id, {})
        local_version = local.get("version", "") if isinstance(local, dict) else ""
        update_available = False
        if local_version:
            update_available = _addon_semver(local_version, "installed version") < version
        result.append({"addon_id": addon_id, "name": manifest["name"], "version": manifest["version"],
                       "min_cdbm_version": manifest["min_cdbm_version"], "description": manifest["description"],
                       "permissions": permissions, "runtime": runtime, "checksum_sha256": manifest["checksum_sha256"],
                       "compatible": minimum <= current_version, "installed_version": local_version,
                       "update_available": update_available, "installed": bool(local_version)})
    return result


def addon_status(addon_id: str) -> None:
    addon_id = _addon_id(addon_id)
    entry = _addon_state_entry(addon_id)
    path = ADDON_ROOT / str(entry.get("package_path", f"{addon_id}/{addon_id}.cdbm-addon"))
    integrity = "verified"
    integrity_error = ""
    try:
        package, _source = _addon_integrity(path, addon_id)
        if package["checksum_sha256"] != entry.get("checksum_sha256"):
            raise ValueError("Registry checksum does not match the package checksum.")
    except Exception as exc:
        integrity = "failed"
        integrity_error = str(exc)
    config_path = _addon_dir(addon_id) / "config.json"
    config = _core._read_json_object(config_path) if config_path.is_file() else {}
    worker_path = _addon_worker_pid_path(addon_id)
    worker_running = _processes.process_alive(worker_path)
    status = {"addon_id": addon_id, "name": entry.get("name"), "version": entry.get("version"),
              "min_cdbm_version": entry.get("min_cdbm_version"), "description": entry.get("description"),
              "status": "enabled" if entry.get("enabled") else "disabled", "permissions": entry.get("permissions", []),
              "entrypoint": entry.get("entrypoint"), "runtime": entry.get("runtime", "python-legacy-v1"),
              "checksum_sha256": entry.get("checksum_sha256"),
              "integrity": integrity, "integrity_error": integrity_error,
              "worker_state": "running" if worker_running else "stopped", "worker_pid": _processes.pid_value(worker_path) if worker_running else None,
              "configuration": config, "source": entry.get("source"), "installed_at": entry.get("installed_at"), "updated_at": entry.get("updated_at")}
    print(f"{BOLD}{CYAN}Addon: {addon_id}{RESET}")
    for key, value in status.items(): print(f"  {key}: {json.dumps(value, ensure_ascii=False) if isinstance(value, (dict, list)) else value}")


def _addon_set_enabled(addon_id: str, enabled: bool, database: str | None = None) -> None:
    addon_id = _addon_id(addon_id)
    registry = _addon_registry_read()
    entry = registry["addons"].get(addon_id)
    if not isinstance(entry, dict): raise FileNotFoundError(f"Addon '{addon_id}' is not registered.")
    if enabled:
        path = ADDON_ROOT / str(entry.get("package_path", f"{addon_id}/{addon_id}.cdbm-addon"))
        package, _source = _addon_integrity(path, addon_id)
        if package["checksum_sha256"] != entry.get("checksum_sha256"):
            raise ValueError("Addon integrity does not match the registry; reinstall the addon before enabling it.")
    if not enabled:
        _processes.stop_pid_file(_addon_worker_pid_path(addon_id))
    entry["enabled"] = enabled
    entry["updated_at"] = dt.datetime.now(dt.timezone.utc).isoformat()
    _addon_registry_write(registry)
    _addon_audit("addon.enabled" if enabled else "addon.disabled", {"addon_id": addon_id}, database)
    _core.cprint(f"Addon '{addon_id}' {'enabled' if enabled else 'disabled'} successfully.")


def _addon_master_key() -> pathlib.Path:
    _ensure_addon_root()
    path = ADDON_ROOT / ".addon_secrets_master.key"
    if path.is_symlink(): raise RuntimeError("Addon secret master key must not be a symbolic link.")
    if not path.exists():
        payload = base64.urlsafe_b64encode(os.urandom(48)) + b"\n"
        try:
            fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        except FileExistsError:
            pass
        else:
            with os.fdopen(fd, "wb") as stream:
                stream.write(payload); stream.flush(); os.fsync(stream.fileno())
    if not path.is_file() or not path.read_bytes().strip(): raise RuntimeError("Addon secret master key is unavailable or empty.")
    os.chmod(path, 0o600)
    return path


def _addon_crypt(payload: bytes, decrypt: bool = False) -> bytes:
    command = ["openssl", "enc", "-aes-256-cbc", "-salt", "-pbkdf2", "-a", "-A", "-pass", f"file:{_addon_master_key()}"]
    if decrypt: command.insert(2, "-d")
    try: result = subprocess.run(command, input=payload, capture_output=True, check=False)
    except FileNotFoundError as exc: raise RuntimeError("OpenSSL is required for addon secret encryption.") from exc
    if result.returncode:
        message = result.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError("Addon secret encryption/decryption failed" + (f": {message}" if message else "."))
    return result.stdout


def _addon_secret_store_path(addon_id: str) -> pathlib.Path:
    return _addon_dir(_addon_id(addon_id)) / "secrets.enc"


def _addon_secret_records(addon_id: str) -> dict[str, str]:
    path = _addon_secret_store_path(addon_id)
    if not path.exists(): return {}
    if path.is_symlink() or not path.is_file(): raise RuntimeError("Addon secret store must be a regular, non-symlink file.")
    raw = path.read_bytes()
    if not raw.startswith(_ADDON_SECRET_PREFIX): raise RuntimeError("Addon secret store has an unsupported encryption header.")
    decrypted = _addon_crypt(raw[len(_ADDON_SECRET_PREFIX):].strip(), decrypt=True)
    value = json.loads(decrypted.decode("utf-8", errors="strict"))
    if not isinstance(value, dict) or any(not isinstance(k, str) or not isinstance(v, str) for k, v in value.items()):
        raise RuntimeError("Addon secret store is corrupt.")
    return value


def _addon_secret_write(addon_id: str, records: dict[str, str]) -> None:
    directory = _addon_dir(_addon_id(addon_id))
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    clear = json.dumps(records, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")
    encrypted = _ADDON_SECRET_PREFIX + _addon_crypt(clear) + b"\n"
    _core.atomic_write_bytes(_addon_secret_store_path(addon_id), encrypted, 0o600)
    os.chmod(_addon_secret_store_path(addon_id), 0o600)


def addon_secret_command(addon_id: str, action: str, key: str | None = None,
                         secret_value: str | None = None, database: str | None = None) -> None:
    addon_id = _addon_id(addon_id)
    _addon_state_entry(addon_id)
    action = str(action).lower()
    if action not in {"add", "remove", "list"}: raise ValueError("Usage: addon_secret <name> <add|remove|list> [key]")
    records = _addon_secret_records(addon_id)
    if action == "list":
        if key: raise ValueError("Usage: addon_secret <name> list")
        print(f"{BOLD}{CYAN}Encrypted secrets for '{addon_id}'{RESET}")
        if not records: print("  (No addon secrets stored)")
        for item, value in sorted(records.items()):
            fingerprint = hashlib.sha256(value.encode("utf-8")).hexdigest()[:12]
            print(f"  - {item}: sha256:{fingerprint}")
        return
    if not key or not re.fullmatch(r"[A-Za-z][A-Za-z0-9_.-]{0,63}", key):
        raise ValueError("Addon secret keys must start with a letter and use up to 64 letters, numbers, '.', '_' or '-'.")
    if action == "add":
        value = secret_value if secret_value is not None else getpass.getpass(f"Secret value for '{key}': ")
        if not value: raise ValueError("Addon secret value cannot be empty.")
        if len(value.encode("utf-8")) > 4096: raise ValueError("Addon secret value exceeds 4096 UTF-8 bytes.")
        records[key] = value
        _addon_secret_write(addon_id, records)
        _addon_audit("addon.secret_added", {"addon_id": addon_id, "key_id": key}, database)
        _core.cprint(f"Addon secret '{key}' stored successfully.")
    else:
        if key not in records: raise FileNotFoundError(f"Addon secret '{key}' does not exist.")
        del records[key]
        _addon_secret_write(addon_id, records)
        _addon_audit("addon.secret_removed", {"addon_id": addon_id, "key_id": key}, database)
        _core.cprint(f"Addon secret '{key}' removed successfully.")


def _addon_secret_get(addon_id: str, key: str, permissions: set[str]) -> str:
    if "secrets.read" not in permissions: raise PermissionError("Addon did not declare the secrets.read permission.")
    records = _addon_secret_records(addon_id)
    if key not in records: raise KeyError(f"Addon secret '{key}' does not exist.")
    return records[key]


def addon_configs(addon_id: str, args: list[str], database: str | None = None) -> None:
    addon_id = _addon_id(addon_id)
    _addon_state_entry(addon_id)
    if len(args) > 2: raise ValueError("Usage: addon_configs <name> [key] [value]")
    path = _addon_dir(addon_id) / "config.json"
    if path.is_symlink(): raise RuntimeError("Addon configuration must not be a symbolic link.")
    config = _core._read_json_object(path) if path.is_file() else {}
    if not args:
        print(json.dumps(config, ensure_ascii=False, indent=2))
        return
    key = args[0]
    if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_.-]{0,63}", key): raise ValueError("Invalid addon configuration key.")
    if len(args) == 1:
        print(json.dumps({key: config.get(key)}, ensure_ascii=False, indent=2))
        return
    try: value = json.loads(args[1])
    except json.JSONDecodeError: value = args[1]
    config[key] = value
    _core.atomic_write_json(path, config, 0o600)
    os.chmod(path, 0o600)
    _addon_audit("addon.config_updated", {"addon_id": addon_id, "key": key}, database)
    _core.cprint(f"Configuration key '{key}' updated for addon '{addon_id}'.")


def _addon_context(addon_id: str, permissions: set[str], config: dict[str, Any],
                   stop_event: threading.Event | None = None, database: str | None = None,
                   destination: dict[str, Any] | None = None) -> dict[str, Any]:
    context: dict[str, Any] = {
        "addon_id": addon_id, "engine_version": APP_VERSION, "permissions": sorted(permissions),
        "config": config, "database": database, "destination": destination or {},
        "get_secret": lambda key: _addon_secret_get(addon_id, str(key), permissions),
        "execute": lambda target_db, command, args: _addon_execute_command(permissions, str(target_db), str(command), args),
    }
    if stop_event is not None:
        context.update({
            "should_stop": lambda: stop_event.is_set(),
            "wait": lambda seconds=1.0: stop_event.wait(max(0.0, min(float(seconds), 60.0))),
            "poll_events": lambda timeout=1.0, limit=100: _addon_poll_events(addon_id, timeout, limit, stop_event),
        })
    return context


def _addon_execute_command(permissions: set[str], database: str, command: str, args: Any) -> str:
    database = _core.valid_name(database, "database name")
    if not (DB_ROOT / database / f"{database}.db").is_file(): raise FileNotFoundError(f"Database '{database}' does not exist.")
    if not isinstance(args, (list, tuple)) or any(not isinstance(item, str) for item in args):
        raise ValueError("Addon command arguments must be a list of strings.")
    command = command.strip()
    required = None
    if command in _ADDON_READ_COMMANDS:
        required = "database.read"
    elif command in _ADDON_WRITE_COMMANDS:
        required = "database.write"
    elif command == "index" and len(args) == 2 and args[1].lower() == "status":
        required = "database.read"
    elif command == "index" and len(args) == 2 and args[1].lower() in {"on", "off", "rebuild"}:
        required = "database.write"
    if not required:
        raise PermissionError(f"Addon database command '{command}' is outside the runtime allow-list.")
    if required not in permissions:
        raise PermissionError(f"Addon did not declare the {required} permission.")
    output = io.StringIO()
    with contextlib.redirect_stdout(output):
        result = _dispatch.dispatch(database, command, shlex.join(list(args)))
    if result != 0: raise RuntimeError(output.getvalue().strip() or f"Addon command '{command}' failed.")
    return output.getvalue()


def _addon_event_queue_path(addon_id: str) -> pathlib.Path:
    return _addon_dir(addon_id) / "events.jsonl"


def _addon_event_matches(selectors: Any, event: str) -> bool:
    if not isinstance(selectors, list): selectors = _ADDON_DEFAULT_EVENTS
    if not selectors: return False
    for selector in selectors:
        if not isinstance(selector, str): continue
        if selector == "*" or selector == event or (selector.endswith(".*") and event.startswith(selector[:-1])):
            return True
    return False


def _addon_enqueue_worker_event(database: str, event: str, payload: dict[str, Any]) -> None:
    try:
        registry = _addon_registry_read()
        for addon_id, entry in registry["addons"].items():
            if not isinstance(entry, dict) or not entry.get("enabled") or "bot.worker" not in entry.get("permissions", []):
                continue
            if not _addon_event_matches((_core._read_json_object(_addon_dir(addon_id) / "config.json").get("events", _ADDON_DEFAULT_EVENTS)), event):
                continue
            queue = _addon_event_queue_path(addon_id)
            lock = queue.with_suffix(".lock")
            with _core.file_lock(lock):
                queue.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                existing = queue.read_bytes() if queue.exists() and not queue.is_symlink() else b""
                line = json.dumps({"event": event, "database": database, "timestamp": dt.datetime.now(dt.timezone.utc).isoformat(),
                                   "data": payload.get("data", {})}, ensure_ascii=False, separators=(",", ":")).encode("utf-8") + b"\n"
                combined = existing + line
                if len(combined) > 2 * 1024 * 1024:
                    combined = b"\n".join(combined.splitlines()[-5000:]) + b"\n"
                _core.atomic_write_bytes(queue, combined, 0o600)
    except Exception:
        return


def _addon_poll_events(addon_id: str, timeout: float = 1.0, limit: int = 100,
                       stop_event: threading.Event | None = None) -> list[dict[str, Any]]:
    deadline = time.monotonic() + max(0.0, min(float(timeout), 60.0))
    queue = _addon_event_queue_path(addon_id)
    while True:
        try:
            with _core.file_lock(queue.with_suffix(".lock")):
                raw_lines = queue.read_bytes().splitlines() if queue.exists() and not queue.is_symlink() else []
                batch, remaining = raw_lines[:max(1, min(int(limit), 500))], raw_lines[max(1, min(int(limit), 500)):]
                if batch:
                    _core.atomic_write_bytes(queue, b"".join(line + b"\n" for line in remaining), 0o600)
            if batch:
                result = []
                for line in batch:
                    try:
                        item = json.loads(line.decode("utf-8"))
                        if isinstance(item, dict): result.append(item)
                    except Exception: continue
                return result
        except Exception:
            return []
        if (stop_event and stop_event.is_set()) or time.monotonic() >= deadline: return []
        time.sleep(0.1)


def addon_build_command(args: list[str]) -> int:
    import argparse
    parser = argparse.ArgumentParser(prog="customdb.sh --build-addon", description="Transpile a supported Python addon into the native CDBM addon language.")
    parser.add_argument("source", help="Original Python addon source file")
    parser.add_argument("--addon-id", required=True)
    parser.add_argument("--name", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--description", required=True)
    parser.add_argument("--permissions", default="bot.worker,database.read")
    parser.add_argument("--entrypoint", default="main")
    parser.add_argument("--min-cdbm-version", default="1.0.7")
    parser.add_argument("--output", default="")
    options = parser.parse_args(args)
    addon_id = _addon_id(options.addon_id)
    version = _addon_semver(options.version, "version")
    minimum = _addon_semver(options.min_cdbm_version, "min_cdbm_version")
    if minimum > _addon_semver(APP_VERSION, "APP_VERSION"):
        raise ValueError("--min-cdbm-version cannot be greater than the current engine version.")
    source_input = pathlib.Path(options.source).expanduser()
    if source_input.is_symlink(): raise ValueError("Python source must be a regular, non-symlink file.")
    source_path = source_input.resolve(strict=True)
    if not source_path.is_file(): raise ValueError("Python source must be a regular, non-symlink file.")
    if source_path.stat().st_size > _ADDON_MAX_PAYLOAD_BYTES: raise ValueError("Python source exceeds the 1 MiB addon source limit.")
    python_source = source_path.read_text(encoding="utf-8", errors="strict")
    native_source = _native._native_source_from_python(python_source, options.entrypoint)
    native_bytes = native_source.encode("utf-8")
    if len(native_bytes) > _ADDON_MAX_PAYLOAD_BYTES: raise ValueError("Transpiled native payload exceeds 1 MiB.")
    permissions = sorted({item.strip() for item in options.permissions.split(",") if item.strip()})
    unknown = set(permissions) - CDBM_ADDON_PERMISSIONS
    if unknown: raise ValueError("Unsupported addon permissions: " + ", ".join(sorted(unknown)))
    if not (set(permissions) & {"webhook.transform", "bot.worker", "addon.cli"}):
        raise ValueError("At least one runtime capability is required: webhook.transform, bot.worker, or addon.cli.")
    package = {"format": CDBM_ADDON_FORMAT, "format_version": CDBM_ADDON_FORMAT_VERSION,
               "runtime": "cdbm-native-v1", "addon_id": addon_id, "name": options.name,
               "version": options.version, "min_cdbm_version": options.min_cdbm_version,
               "description": options.description, "permissions": permissions,
               "entrypoint": options.entrypoint,
               "payload_b64": base64.b64encode(native_bytes).decode("ascii")}
    core = _addon_canonical_bytes(package)
    package["checksum_sha256"] = hashlib.sha256(core).hexdigest()
    _addon_validate_package(json.dumps(package, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))
    project_addons_root = PROJECT_ROOT / "addons"
    if project_addons_root.is_symlink(): raise PermissionError("The centralized project addons directory must not be a symbolic link.")
    project_addons_root.mkdir(mode=0o700, parents=True, exist_ok=True)
    project_addon_dir = project_addons_root / addon_id
    if project_addon_dir.is_symlink(): raise PermissionError("The centralized addon package directory must not be a symbolic link.")
    project_addon_dir.mkdir(mode=0o700, exist_ok=True)
    canonical_output = project_addon_dir / f"{addon_id}.cdbm-addon"
    output_path = pathlib.Path(options.output).expanduser() if options.output else canonical_output
    if not output_path.is_absolute(): output_path = PROJECT_ROOT / output_path
    if output_path.exists() and output_path.is_dir(): raise IsADirectoryError("Package output path is a directory.")
    output_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    package_json = json.dumps(package, ensure_ascii=False, indent=2) + "\n"
    _core.atomic_write_text(output_path, package_json, 0o600)
    if output_path.resolve() != canonical_output.resolve():
        _core.atomic_write_text(canonical_output, package_json, 0o600)
    catalog = {"format": "custom-db-manager-addon-catalog", "format_version": 1,
               "addon_id": addon_id, "name": options.name, "version": options.version,
               "min_cdbm_version": options.min_cdbm_version, "description": options.description,
               "permissions": permissions, "checksum_sha256": package["checksum_sha256"],
               "package_file": f"{addon_id}.cdbm-addon", "runtime": "cdbm-native-v1"}
    catalog_json = json.dumps(catalog, ensure_ascii=False, indent=2) + "\n"
    catalog_path = output_path.parent / "catalog.json"
    _core.atomic_write_text(catalog_path, catalog_json, 0o600)
    canonical_catalog_path = project_addon_dir / "catalog.json"
    if canonical_catalog_path.resolve() != catalog_path.resolve():
        _core.atomic_write_text(canonical_catalog_path, catalog_json, 0o600)
    runtime_addon_dir = ADDON_ROOT / addon_id
    if runtime_addon_dir.is_symlink(): raise PermissionError("The runtime addon directory must not be a symbolic link.")
    runtime_addon_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
    runtime_package_path = runtime_addon_dir / f"{addon_id}.cdbm-addon"
    _core.atomic_write_text(runtime_package_path, package_json, 0o600)
    _core.atomic_write_text(runtime_addon_dir / "catalog.json", catalog_json, 0o600)
    _ensure_addon_root()
    addon_backup_root = ADDON_ROOT / "addon-backup"
    if addon_backup_root.is_symlink(): raise PermissionError("The addon-backup directory must not be a symbolic link.")
    addon_backup_id_root = addon_backup_root / addon_id
    backup_root = addon_backup_id_root / options.version
    addon_backup_root.mkdir(mode=0o700, parents=True, exist_ok=True)
    if addon_backup_id_root.is_symlink(): raise PermissionError("The addon source archive ID path must not be a symbolic link.")
    addon_backup_id_root.mkdir(mode=0o700, exist_ok=True)
    if backup_root.is_symlink(): raise PermissionError("The addon source archive version path must not be a symbolic link.")
    backup_root.mkdir(mode=0o700, exist_ok=True)
    os.chmod(addon_backup_root, 0o700)
    os.chmod(addon_backup_id_root, 0o700)
    os.chmod(backup_root, 0o700)
    backup_path = backup_root / source_path.name
    _core.atomic_write_bytes(backup_path, source_path.read_bytes(), 0o600)
    project_backup_root = PROJECT_ROOT / "addon-backup"
    if project_backup_root.is_symlink(): raise PermissionError("The centralized project addon-backup directory must not be a symbolic link.")
    project_backup_id_root = project_backup_root / addon_id
    project_backup_version_root = project_backup_id_root / options.version
    for directory in (project_backup_root, project_backup_id_root, project_backup_version_root):
        if directory.is_symlink(): raise PermissionError("The centralized addon source archive path must not contain symbolic links.")
        directory.mkdir(mode=0o700, parents=True, exist_ok=True)
        os.chmod(directory, 0o700)
    project_backup_path = project_backup_version_root / source_path.name
    _core.atomic_write_bytes(project_backup_path, source_path.read_bytes(), 0o600)
    repository_backup_path = None
    repository_roots = [PROJECT_ROOT, SHELL_SCRIPT.parent, pathlib.Path.cwd()]
    for repository_root in repository_roots:
        is_repository = (repository_root / ".git").exists() or (repository_root / "releases").is_dir()
        catalog_root = repository_root / "addons"
        if is_repository and catalog_root.is_dir() and not catalog_root.is_symlink() and catalog_root.resolve() != ADDON_ROOT.resolve():
            repository_archive = catalog_root / "addon-backup"
            if repository_archive.is_symlink(): raise PermissionError("The repository addon-backup directory must not be a symbolic link.")
            repository_id_root = repository_archive / addon_id
            repository_target = repository_id_root / options.version
            repository_archive.mkdir(mode=0o700, parents=True, exist_ok=True)
            if repository_id_root.is_symlink(): raise PermissionError("The repository addon source archive ID path must not be a symbolic link.")
            repository_id_root.mkdir(mode=0o700, exist_ok=True)
            if repository_target.is_symlink(): raise PermissionError("The repository addon source archive version path must not be a symbolic link.")
            repository_target.mkdir(mode=0o700, exist_ok=True)
            os.chmod(repository_archive, 0o700)
            os.chmod(repository_id_root, 0o700)
            os.chmod(repository_target, 0o700)
            repository_backup_path = repository_target / source_path.name
            _core.atomic_write_bytes(repository_backup_path, source_path.read_bytes(), 0o600)
            break
    print("Native addon package built successfully.")
    print(f"Addon ID: {addon_id}")
    print(f"Runtime: cdbm-native-v1")
    print(f"Package: {output_path}")
    print(f"Catalog metadata: {catalog_path}")
    print(f"Runtime package: {runtime_package_path}")
    print(f"Original source archive: {project_backup_path}")
    print(f"Managed source archive: {backup_path}")
    if repository_backup_path is not None:
        print(f"Repository source archive: {repository_backup_path}")
    print(f"SHA-256: {package['checksum_sha256']}")
    print("Note: unsupported Python syntax is rejected; verify the generated native source before distribution.")
    return 0


def addon_transform_webhook_payload(database: str, name: str, target: dict[str, Any], event: str,
                                    payload: dict[str, Any]) -> dict[str, Any]:
    transformed = json.loads(json.dumps(payload, ensure_ascii=False))
    try:
        registry = _addon_registry_read()
        for addon_id, entry in sorted(registry["addons"].items()):
            if not isinstance(entry, dict) or not entry.get("enabled") or "webhook.transform" not in entry.get("permissions", []):
                continue
            path = ADDON_ROOT / str(entry.get("package_path", f"{addon_id}/{addon_id}.cdbm-addon"))
            try:
                package, source = _addon_integrity(path, addon_id)
                parsed = urllib.parse.urlsplit(str(target.get("url", "")))
                safe_destination = {"name": name, "scheme": parsed.scheme, "host": parsed.hostname or "", "path": parsed.path}
                config_path = _addon_dir(addon_id) / "config.json"
                config = _core._read_json_object(config_path) if config_path.is_file() else {}
                context = _addon_context(addon_id, set(package["permissions"]), config, database=database, destination=safe_destination)
                if package.get("runtime", "python-legacy-v1") == "cdbm-native-v1":
                    approved_databases = _native._native_cli_preflight(addon_id, source, context)
                    runtime = _native.NativeAddonRuntime(addon_id, source, set(package["permissions"]), context,
                                                 database=database, preapproved_cli_databases=approved_databases)
                    candidate = runtime.run(package["entrypoint"], transformed)
                    hook_results = runtime.run_hooks("on_webhook", event, transformed)
                    for hook_value in hook_results:
                        if hook_value is not None: candidate = hook_value
                else:
                    namespace: dict[str, Any] = {"__name__": f"cdbm_addon_{addon_id.replace('-', '_')}"}
                    exec(compile(source, f"{addon_id}.py", "exec"), namespace, namespace)
                    handler = namespace[package["entrypoint"]]
                    candidate = handler(context, transformed)
                if candidate is not None:
                    if not isinstance(candidate, dict): raise TypeError("Webhook transform entrypoint must return a JSON object or None.")
                    json.dumps(candidate, ensure_ascii=False)
                    transformed = candidate
            except Exception as exc:
                with contextlib.suppress(Exception):
                    error_log = _addon_dir(addon_id) / "worker.log"
                    fd = os.open(error_log, os.O_CREAT | os.O_APPEND | os.O_WRONLY, 0o600)
                    try: os.write(fd, (f"{dt.datetime.now(dt.timezone.utc).isoformat()} transform error: {exc}\n").encode("utf-8", errors="replace"))
                    finally: os.close(fd)
    except Exception:
        return transformed
    return transformed


def _addon_authorize_execution(package: dict[str, Any], require_consent: bool = True) -> None:
    permissions = sorted(set(package.get("permissions", [])))
    print(f"{BOLD}{CYAN}ADDON EXECUTION AUTHORIZATION{RESET}")
    print(f"Addon: {package['addon_id']} ({package.get('name', package['addon_id'])})")
    print(f"Runtime: {package.get('runtime', 'python-legacy-v1')}")
    print("Requested permissions:")
    if permissions:
        for permission in permissions: print(f"  - {permission}")
    else:
        print("  - none")
    if not require_consent: return
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        raise PermissionError("Addon execution requires an interactive TTY so its declared permissions can be authorized.")
    answer = input("Authorize this addon to run with the permissions listed above? [y/N]: ").strip().lower()
    if answer not in {"y", "yes"}:
        raise PermissionError("Addon execution cancelled; the addon runtime was not started.")


def _launch_addon_cli_terminal(addon_id: str, database: str) -> int:
    child = ["bash", str(SHELL_SCRIPT), "--addon-cli-session", addon_id, database]
    title = f"CDBM Addon: {addon_id}"
    launch: list[str] | None = None
    candidates = (
        ("x-terminal-emulator", ["-e", *child]),
        ("gnome-terminal", ["--title", title, "--", *child]),
        ("konsole", ["--separate", "--title", title, "-e", *child]),
        ("xfce4-terminal", ["--disable-server", "--title", title, "--command", shlex.join(child)]),
        ("xterm", ["-T", title, "-e", *child]),
    )
    for executable, arguments in candidates:
        resolved = shutil.which(executable)
        if resolved:
            launch = [resolved, *arguments]
            break
    if launch is None and os.environ.get("TMUX") and shutil.which("tmux"):
        launch = [shutil.which("tmux") or "tmux", "new-window", "-n", title, shlex.join(child)]
    if launch is None:
        raise RuntimeError("No separate terminal launcher is available. Install a terminal emulator or run CDBM inside a tmux session before starting an addon CLI.")
    env = os.environ.copy()
    env["DB_MANAGER_SCRIPT"] = str(SHELL_SCRIPT)
    env["DB_MANAGER_ROOT"] = str(PROJECT_ROOT)
    process = subprocess.Popen(launch, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, cwd=str(PROJECT_ROOT), env=env,
                               start_new_session=True, close_fds=True)
    return int(process.pid)


def addon_cli_session_main(addon_id: str, database: str) -> int:
    addon_id = _addon_id(addon_id)
    entry = _addon_state_entry(addon_id)
    if not entry.get("enabled"):
        raise PermissionError(f"Addon '{addon_id}' is disabled. Run 'addon_enable {addon_id}' first.")
    package_path = ADDON_ROOT / str(entry.get("package_path", f"{addon_id}/{addon_id}.cdbm-addon"))
    package, source = _addon_integrity(package_path, addon_id)
    if package.get("checksum_sha256") != entry.get("checksum_sha256"):
        raise ValueError("Addon integrity does not match the registry.")
    permissions = set(package.get("permissions", []))
    if "addon.cli" not in permissions or package.get("runtime") != "cdbm-native-v1":
        raise PermissionError("The isolated terminal session requires a registered native addon with addon.cli permission.")
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        raise PermissionError("The isolated addon CLI requires an interactive terminal.")
    config_path = _addon_dir(addon_id) / "config.json"
    config = _core._read_json_object(config_path) if config_path.is_file() else {}
    context = _addon_context(addon_id, permissions, config, database=None if database == "none" else database)
    try:
        approved_databases = _native._native_cli_preflight(addon_id, source, context)
        runtime = _native.NativeAddonRuntime(addon_id, source, permissions, context,
                                     database=None if database == "none" else database,
                                     preapproved_cli_databases=approved_databases)
        runtime.run(package["entrypoint"], None)
        _addon_audit("addon.cli_exited", {"addon_id": addon_id, "mode": "isolated-terminal-cli"}, database)
        _core.cprint(f"Addon CLI '{addon_id}' exited.")
        return 0
    except _native.NativeAddonCancelled as exc:
        _core.cprint(str(exc), YELLOW)
        return 0


def addon_start(addon_id: str, database: str | None = None, emit_event: bool = True,
                require_consent: bool = True) -> None:
    addon_id = _addon_id(addon_id)
    entry = _addon_state_entry(addon_id)
    if not entry.get("enabled"): raise ValueError(f"Addon '{addon_id}' is disabled. Run 'addon_enable {addon_id}' first.")
    package_path = ADDON_ROOT / str(entry.get("package_path", f"{addon_id}/{addon_id}.cdbm-addon"))
    package, source = _addon_integrity(package_path, addon_id)
    if package["checksum_sha256"] != entry.get("checksum_sha256"): raise ValueError("Addon integrity does not match the registry.")
    permissions = set(package["permissions"])
    if not (permissions & {"bot.worker", "addon.cli"}):
        raise PermissionError(f"Addon '{addon_id}' has neither bot.worker nor addon.cli capability.")
    _addon_authorize_execution(package, require_consent=require_consent)
    if "addon.cli" in permissions:
        if package.get("runtime") != "cdbm-native-v1":
            raise PermissionError("The addon.cli permission is available only to native-language addons.")
        if not sys.stdin.isatty() or not sys.stdout.isatty():
            raise PermissionError("The addon.cli runtime requires an active interactive TTY.")
        terminal_pid = _launch_addon_cli_terminal(addon_id, database or "none")
        if emit_event:
            _addon_audit("addon.started", {"addon_id": addon_id, "mode": "isolated-terminal-cli", "terminal_pid": terminal_pid}, database)
        _core.cprint(f"Addon CLI '{addon_id}' opened in a separate terminal session (launcher PID {terminal_pid}).")
        return
    pid_path = _addon_worker_pid_path(addon_id)
    if _processes.process_alive(pid_path):
        _core.cprint(f"Addon worker '{addon_id}' is already running.", YELLOW)
        return
    if pid_path.exists() or _processes.process_meta_path(pid_path).exists(): _processes.remove_managed_pid(pid_path)
    state_dir = _addon_dir(addon_id)
    state_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
    log_path = state_dir / "worker.log"
    token = uuid.uuid4().hex
    command = ["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--addon-worker", addon_id, token]
    with open(log_path, "ab", buffering=0) as log_stream:
        proc = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=log_stream, stderr=subprocess.STDOUT,
                                cwd=str(pathlib.Path.cwd()), env=_processes.process_env(token), start_new_session=True, close_fds=True)
    try:
        _processes.write_managed_pid(pid_path, proc, token, f"addon:{addon_id}")
        time.sleep(0.15)
        if proc.poll() is not None:
            output = log_path.read_text(encoding="utf-8", errors="replace")[-2000:]
            _processes.remove_managed_pid(pid_path, token)
            raise RuntimeError(f"Addon worker exited during startup: {output.strip() or 'no worker output'}")
    except Exception:
        with contextlib.suppress(Exception): proc.terminate()
        raise
    if emit_event: _addon_audit("addon.started", {"addon_id": addon_id, "pid": proc.pid}, database)
    _core.cprint(f"Addon worker '{addon_id}' started (PID {proc.pid}).")


def addon_stop(addon_id: str, database: str | None = None, emit_event: bool = True) -> None:
    addon_id = _addon_id(addon_id)
    _addon_state_entry(addon_id)
    stopped = _processes.stop_pid_file(_addon_worker_pid_path(addon_id))
    if emit_event: _addon_audit("addon.stopped", {"addon_id": addon_id, "stopped": bool(stopped)}, database)
    _core.cprint(f"Addon worker '{addon_id}' {'stopped' if stopped else 'was not running'}.")


def addon_delete(addon_id: str, database: str | None = None) -> None:
    addon_id = _addon_id(addon_id)
    entry = _addon_state_entry(addon_id)
    addon_stop(addon_id, database, emit_event=False)
    discovered = entry.get("discovered_source")
    if discovered:
        candidate = (ADDON_ROOT / str(discovered)).resolve()
        try:
            candidate.relative_to(ADDON_ROOT.resolve())
            canonical = _addon_package_path(addon_id).resolve()
            if candidate != canonical and candidate.is_file() and not candidate.is_symlink(): candidate.unlink()
        except (ValueError, OSError): pass
    state_dir = _addon_dir(addon_id)
    if state_dir.is_symlink(): raise RuntimeError("Addon state directory is a symbolic link; refusing deletion.")
    shutil.rmtree(state_dir, ignore_errors=False)
    registry = _addon_registry_read()
    registry["addons"].pop(addon_id, None)
    _addon_registry_write(registry)
    _addon_audit("addon.deleted", {"addon_id": addon_id}, database)
    _core.cprint(f"Addon '{addon_id}' and its state were deleted.")


def addon_worker_main(addon_id: str, token: str) -> int:
    addon_id = _addon_id(addon_id)
    if not token or not hmac.compare_digest(os.environ.get("DBM_PROCESS_TOKEN", ""), token):
        raise PermissionError("Addon worker process token validation failed.")
    stop_event = threading.Event()
    for sig in (signal.SIGTERM, signal.SIGINT):
        with contextlib.suppress(Exception): signal.signal(sig, lambda _s, _f: stop_event.set())
    pid_path = _addon_worker_pid_path(addon_id)
    try:
        entry = _addon_state_entry(addon_id)
        if not entry.get("enabled") or "bot.worker" not in entry.get("permissions", []):
            raise PermissionError("Addon is not enabled for worker execution.")
        package_path = ADDON_ROOT / str(entry.get("package_path", f"{addon_id}/{addon_id}.cdbm-addon"))
        package, source = _addon_integrity(package_path, addon_id)
        if package["checksum_sha256"] != entry.get("checksum_sha256"): raise ValueError("Addon checksum changed after registration.")
        config_path = _addon_dir(addon_id) / "config.json"
        config = _core._read_json_object(config_path) if config_path.is_file() else {}
        context = _addon_context(addon_id, set(package["permissions"]), config, stop_event=stop_event)
        if package.get("runtime", "python-legacy-v1") == "cdbm-native-v1":
            approved_databases = _native._native_cli_preflight(addon_id, source, context)
            runtime = _native.NativeAddonRuntime(addon_id, source, set(package["permissions"]), context,
                                         stop_event=stop_event, preapproved_cli_databases=approved_databases)
            runtime.run(package["entrypoint"], None)
            has_worker_hooks = any(item["kind"] in {"on_event", "on_worker_tick"} for item in runtime.program["hooks"])
            while has_worker_hooks and not stop_event.is_set():
                runtime.run_hooks("on_worker_tick", None, None)
                runtime.worker_poll_events(1.0, 100)
                stop_event.wait(0.05)
        else:
            namespace: dict[str, Any] = {"__name__": f"cdbm_addon_worker_{addon_id.replace('-', '_')}"}
            exec(compile(source, f"{addon_id}.py", "exec"), namespace, namespace)
            handler = namespace[package["entrypoint"]]
            handler(context, None)
        return 0
    except Exception as exc:
        with contextlib.suppress(Exception):
            log_path = _addon_dir(addon_id) / "worker.log"
            fd = os.open(log_path, os.O_CREAT | os.O_APPEND | os.O_WRONLY, 0o600)
            try: os.write(fd, (f"{dt.datetime.now(dt.timezone.utc).isoformat()} worker error: {exc}\n").encode("utf-8", errors="replace"))
            finally: os.close(fd)
        return 1
    finally:
        _processes.remove_managed_pid(pid_path, token)
