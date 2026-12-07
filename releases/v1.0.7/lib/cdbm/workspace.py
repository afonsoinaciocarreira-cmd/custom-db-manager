"""Workspace file system (fs_* commands)"""

from __future__ import annotations
from typing import Any
import contextlib
import datetime as dt
import json
import os
import pathlib
import re
import shlex
import shutil
import subprocess
import sys
from . import core as _core
from . import metrics as _metrics
from . import webhooks as _webhooks
from .constants import DB_ROOT, FS_COMMANDS, ROOT, YELLOW, _FS_META_NAME


# ==========================================================================
# Workspace file system (fs_* commands)
# ==========================================================================

def _workspace_file_bytes(root: pathlib.Path) -> int:
    total = 0
    for item in _metrics._regular_tree_entries(root):
        if item["type"] == "file": total += item["bytes"]
    return total


def _workspace_root(db: str) -> pathlib.Path:
    db = _core.valid_name(db, "database name")
    database_dir = DB_ROOT / db
    database_file = database_dir / f"{db}.db"
    if ROOT.is_symlink() or DB_ROOT.is_symlink() or database_dir.is_symlink() or database_file.is_symlink():
        raise PermissionError("The database workspace path must not contain a symbolic-link root.")
    if db == "none" or not database_file.is_file():
        raise ValueError("An existing active database is required for workspace file operations.")
    database_root = DB_ROOT.resolve(strict=True)
    database_base = database_dir.resolve(strict=True)
    if not database_base.is_relative_to(database_root):
        raise PermissionError("The database directory escapes the managed database root.")
    root = database_dir / "workspace"
    if root.is_symlink():
        raise PermissionError("The database workspace root must not be a symbolic link.")
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    resolved_root = root.resolve(strict=True)
    if not resolved_root.is_relative_to(database_base):
        raise PermissionError("The resolved workspace escapes the active database directory.")
    os.chmod(resolved_root, 0o700)
    return resolved_root


def _workspace_path(db: str, value: str, allow_root: bool = False) -> pathlib.Path:
    root = _workspace_root(db)
    raw = str(value).strip()
    if not raw or "\x00" in raw or "\\" in raw or raw.startswith("/") or re.match(r"^[A-Za-z]:", raw):
        raise ValueError("Workspace paths must be non-empty relative paths using '/' separators.")
    parts = pathlib.PurePosixPath(raw).parts
    if any(part in {"..", ""} for part in parts):
        raise PermissionError("Path traversal is not permitted inside the database workspace.")
    if not parts or all(part == "." for part in parts):
        if allow_root:
            return root
        raise ValueError("The workspace root cannot be used as an operation target.")
    current = root
    for index, part in enumerate(parts):
        if part == ".":
            continue
        current = current / part
        if current.is_symlink():
            raise PermissionError(f"Symbolic links are not allowed in managed workspace paths: {raw}")
        if index < len(parts) - 1 and current.exists() and not current.is_dir():
            raise NotADirectoryError(f"Workspace path component is not a directory: {part}")
    resolved = current.resolve(strict=False)
    if not resolved.is_relative_to(root):
        raise PermissionError("Resolved path escapes the database workspace boundary.")
    return current


def _workspace_relative(root: pathlib.Path, path: pathlib.Path) -> str:
    return path.relative_to(root).as_posix()


def _workspace_metadata_path(db: str) -> pathlib.Path:
    root = _workspace_root(db)
    path = root / _FS_META_NAME
    if path.is_symlink():
        raise PermissionError("Workspace metadata must not be a symbolic link.")
    return path


def _workspace_metadata(db: str) -> dict[str, Any]:
    path = _workspace_metadata_path(db)
    if not path.exists():
        return {"format": "custom-db-manager-workspace-metadata", "format_version": 1,
                "directories": {}, "files": {}}
    data = _core._read_json_object(path)
    if data.get("format") != "custom-db-manager-workspace-metadata" or data.get("format_version") != 1:
        raise ValueError("Workspace metadata has an unsupported format.")
    if not isinstance(data.get("directories"), dict) or not isinstance(data.get("files"), dict):
        raise ValueError("Workspace metadata has an invalid structure.")
    return data


def _workspace_metadata_write(db: str, data: dict[str, Any]) -> None:
    _core.atomic_write_json(_workspace_metadata_path(db), data, 0o600)


def _workspace_meta_get(db: str, kind: str, path: pathlib.Path) -> dict[str, Any]:
    root = _workspace_root(db)
    data = _workspace_metadata(db)
    record = data[kind].get(_workspace_relative(root, path), {})
    return dict(record) if isinstance(record, dict) else {}


def _workspace_meta_set(db: str, kind: str, path: pathlib.Path, key: str, value: Any) -> None:
    root = _workspace_root(db)
    data = _workspace_metadata(db)
    relative = _workspace_relative(root, path)
    record = data[kind].setdefault(relative, {})
    record[key] = value
    record["updated_at"] = dt.datetime.now(dt.timezone.utc).isoformat()
    _workspace_metadata_write(db, data)


def _workspace_meta_remove(db: str, kind: str, path: pathlib.Path) -> None:
    root = _workspace_root(db)
    data = _workspace_metadata(db)
    relative = _workspace_relative(root, path)
    prefix = relative + "/"
    for key in list(data[kind]):
        if key == relative or key.startswith(prefix):
            data[kind].pop(key, None)
    _workspace_metadata_write(db, data)


def _workspace_meta_move(db: str, kind: str, source: pathlib.Path, target: pathlib.Path) -> None:
    root = _workspace_root(db)
    data = _workspace_metadata(db)
    source_rel = _workspace_relative(root, source)
    target_rel = _workspace_relative(root, target)
    prefix = source_rel + "/"
    changes = []
    for key, value in list(data[kind].items()):
        if key == source_rel or key.startswith(prefix):
            suffix = key[len(source_rel):]
            changes.append((key, target_rel + suffix, value))
    for old, new, value in changes:
        data[kind].pop(old, None)
        data[kind][new] = value
    _workspace_metadata_write(db, data)


def _workspace_walk(root: pathlib.Path, kind: str) -> list[pathlib.Path]:
    found: list[pathlib.Path] = []
    for current, dirs_list, files in os.walk(root, topdown=True, followlinks=False):
        base = pathlib.Path(current)
        dirs_list[:] = [name for name in dirs_list if not (base / name).is_symlink()]
        if kind == "directories":
            found.extend(base / name for name in sorted(dirs_list))
        else:
            found.extend(base / name for name in sorted(files)
                         if name != _FS_META_NAME and not (base / name).is_symlink() and (base / name).is_file())
    return found


def _workspace_tree_bytes(path: pathlib.Path) -> int:
    total = 0
    if path.is_file() and not path.is_symlink():
        return path.stat().st_size
    if path.is_dir() and not path.is_symlink():
        for item in _workspace_walk(path, "files"):
            with contextlib.suppress(OSError):
                total += item.stat().st_size
    return total


def _workspace_quota_check(db: str, path: pathlib.Path, added_bytes: int = 0) -> None:
    root = _workspace_root(db)
    current = path if path.is_dir() else path.parent
    while current == root or current.is_relative_to(root):
        if current == root or current.is_dir():
            meta = _workspace_meta_get(db, "directories", current) if current != root else {}
            quota = meta.get("quota_bytes")
            if quota is not None:
                maximum = int(quota)
                usage = _workspace_tree_bytes(current)
                if usage + max(0, added_bytes) > maximum:
                    raise OSError(f"Workspace quota exceeded for '{_workspace_relative(root, current) or '.'}' ({usage + max(0, added_bytes)} > {maximum} bytes).")
        if current == root:
            break
        current = current.parent


def _workspace_parse_flags(args: list[str], allowed: set[str]) -> tuple[list[str], dict[str, Any]]:
    targets: list[str] = []
    flags: dict[str, Any] = {}
    i = 0
    while i < len(args):
        item = args[i]
        if item.startswith("--"):
            name, sep, value = item.partition("=")
            if name not in allowed:
                raise ValueError(f"Unsupported option: {name}")
            if name in {"--force", "--desc", "--json"}:
                if sep and value:
                    raise ValueError(f"{name} does not accept a value.")
                flags[name[2:].replace("-", "_")] = True
            else:
                if not sep:
                    i += 1
                    if i >= len(args): raise ValueError(f"{name} requires a value.")
                    value = args[i]
                key = name[2:].replace("-", "_")
                if name == "--replace":
                    if i + 1 >= len(args): raise ValueError("--replace requires both old and new values.")
                    flags[key] = (value, args[i + 1])
                    i += 1
                else:
                    flags[key] = value
        else:
            targets.append(item)
        i += 1
    return targets, flags


def _workspace_csv(values: list[str]) -> list[str]:
    result: list[str] = []
    for value in values:
        for item in str(value).split(","):
            item = item.strip()
            if item and item not in result:
                result.append(item)
    return result


def _workspace_record(db: str, path: pathlib.Path, kind: str) -> dict[str, Any]:
    root = _workspace_root(db)
    st = path.stat()
    meta = _workspace_meta_get(db, kind, path)
    is_dir = path.is_dir()
    size = _workspace_tree_bytes(path) if is_dir else st.st_size
    child_files = len(_workspace_walk(path, "files")) if is_dir else 0
    child_dirs = len(_workspace_walk(path, "directories")) if is_dir else 0
    return {"path": _workspace_relative(root, path), "name": path.name,
            "type": "directory" if is_dir else "file", "size_bytes": size,
            "created_at": dt.datetime.fromtimestamp(st.st_ctime, dt.timezone.utc).isoformat(),
            "modified_at": dt.datetime.fromtimestamp(st.st_mtime, dt.timezone.utc).isoformat(),
            "permissions": oct(st.st_mode & 0o777), "visible": meta.get("visible", True),
            "sync": meta.get("sync", False), "quota_bytes": meta.get("quota_bytes"),
            "description": meta.get("description", ""),
            "file_count": child_files, "directory_count": child_dirs}


def _workspace_filter_records(records: list[dict[str, Any]], flags: dict[str, Any]) -> list[dict[str, Any]]:
    where = flags.get("where")
    if where:
        key, sep, value = str(where).partition("=")
        if not sep or not key:
            raise ValueError("--where must use key=value.")
        def matches(record: dict[str, Any]) -> bool:
            actual = record.get(key)
            if actual is None: return False
            return str(actual).casefold() == value.casefold()
        records = [record for record in records if matches(record)]
    order_by = flags.get("order_by")
    if order_by:
        if not any(order_by in record for record in records):
            raise ValueError(f"Unknown --order-by field: {order_by}")
        records.sort(key=lambda record: (record.get(order_by) is None, str(record.get(order_by, "")).casefold()),
                     reverse=bool(flags.get("desc")))
    offset = int(flags.get("offset", 0))
    limit = int(flags["limit"]) if flags.get("limit") is not None else None
    if offset < 0 or (limit is not None and limit < 0):
        raise ValueError("--limit and --offset must be non-negative integers.")
    return records[offset:offset + limit] if limit is not None else records[offset:]


def _workspace_emit(db: str, event: str, path: str, **extra: Any) -> None:
    _webhooks.emit_webhook_event(db, event, {"path": path, **extra})


def _workspace_confirm(prompt: str, force: bool) -> bool:
    if force: return True
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        raise PermissionError("This operation requires an interactive confirmation or explicit --force.")
    return input(prompt + " (y/N): ").strip().lower() in {"y", "yes"}


def _workspace_config_menu(db: str, command: str, names: list[str], allowed: list[str]) -> int:
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        return 0
    kind = "directories" if command == "config_dir" else "files"
    root = _workspace_root(db)
    for name in names:
        path = root if name == "." else _workspace_path(db, name, allow_root=(name == "."))
        while True:
            record = _workspace_meta_get(db, kind, path)
            if path.is_dir():
                record = {**record, "permissions": oct(path.stat().st_mode & 0o777),
                          "size_bytes": _workspace_tree_bytes(path)}
            elif path.is_file():
                record = {**record, "permissions": oct(path.stat().st_mode & 0o777),
                          "size_bytes": path.stat().st_size}
            print("\n==================================================")
            print(f"{command.replace('_', ' ').upper()} — {'.' if name == '.' else name}")
            print("==================================================")
            stat = path.stat()
            item_type = "Directory" if path.is_dir() else "File" if path.is_file() else "Workspace root"
            modified = dt.datetime.fromtimestamp(stat.st_mtime).astimezone().isoformat(timespec="seconds")
            print(f"  Type: {item_type} | Size: {record.get('size_bytes', 0)} bytes | Modified: {modified}")
            for index, key in enumerate(allowed, 1):
                print(f"  {index}. {key:<16} {json.dumps(record.get(key), ensure_ascii=False)}")
            print("  0. Return")
            choice = input("Select a property to edit [0]: ").strip()
            if not choice or choice == "0":
                break
            if choice.isdigit() and 1 <= int(choice) <= len(allowed):
                key = allowed[int(choice) - 1]
            elif choice in allowed:
                key = choice
            else:
                _core.cprint("Invalid property selection.", YELLOW)
                continue
            current = record.get(key)
            entered = input(f"New value for {key} (current: {json.dumps(current, ensure_ascii=False)}; blank cancels; -- clears text): ")
            if entered == "":
                continue
            if entered == "--":
                entered = ""
            _fs_command(db, command, [name, key, entered])
    return 0


def _fs_command(db: str, command: str, args: list[str]) -> int:
    if command not in FS_COMMANDS:
        return 2
    root = _workspace_root(db)
    if command == "create_dir":
        targets, flags = _workspace_parse_flags(args, {"--force"})
        names = _workspace_csv(targets)
        if not names: raise ValueError("Usage: create_dir <dir[,dir...]> [--force]")
        for name in names:
            target = _workspace_path(db, name)
            if target.exists():
                if target.is_dir() and flags.get("force") and not any(target.iterdir()):
                    _workspace_meta_remove(db, "directories", target)
                    _workspace_meta_set(db, "directories", target, "sync", False)
                    _core.cprint(f"Existing empty directory definition reset: {name}", YELLOW)
                    continue
                raise FileExistsError(f"Workspace directory already exists: {name}")
            target.mkdir(parents=bool(flags.get("force")), exist_ok=False, mode=0o700)
            _workspace_meta_set(db, "directories", target, "sync", False)
            _workspace_emit(db, "directory.created", name)
            _core.cprint(f"Directory created: {name}")
        return 0
    if command == "drop_dir":
        targets, flags = _workspace_parse_flags(args, {"--force"})
        names = _workspace_csv(targets)
        if not names: raise ValueError("Usage: drop_dir <dir[,dir...]> [--force]")
        for name in names:
            target = _workspace_path(db, name)
            if not target.is_dir() or target.is_symlink():
                raise FileNotFoundError(f"Workspace directory does not exist: {name}")
            if not flags.get("force") and any(target.iterdir()):
                raise OSError(f"Directory '{name}' is not empty. Use --force for recursive deletion.")
            if not _workspace_confirm(f"Delete directory '{name}'?", bool(flags.get("force"))):
                _core.cprint(f"Directory deletion cancelled: {name}", YELLOW)
                continue
            if flags.get("force"):
                shutil.rmtree(target)
            else:
                target.rmdir()
            _workspace_meta_remove(db, "directories", target)
            _workspace_meta_remove(db, "files", target)
            _workspace_emit(db, "directory.deleted", name)
            _core.cprint(f"Directory deleted: {name}")
        return 0
    if command in {"move_dir", "rename_dir"}:
        targets, flags = _workspace_parse_flags(args, {"--force"})
        if command == "move_dir":
            if len(targets) != 2: raise ValueError("Usage: move_dir <src[,src...]> <dest> [--force]")
            sources, dest_name = _workspace_csv([targets[0]]), targets[1]
        else:
            if len(targets) != 2: raise ValueError("Usage: rename_dir <old> <new> [--force]")
            sources, dest_name = [targets[0]], targets[1]
        destination = _workspace_path(db, dest_name)
        if len(sources) > 1 and (not destination.exists() or not destination.is_dir()):
            raise ValueError("A multi-source move requires an existing destination directory.")
        if destination.exists() and not destination.is_dir():
            raise NotADirectoryError(f"Destination is not a directory: {dest_name}")
        for name in sources:
            source = _workspace_path(db, name)
            if not source.is_dir() or source.is_symlink(): raise FileNotFoundError(f"Workspace directory does not exist: {name}")
            target = destination / source.name if destination.is_dir() and command == "move_dir" else destination
            if target == source or source in target.parents: raise ValueError("A directory cannot be moved into itself or one of its descendants.")
            if target.exists():
                if not flags.get("force"): raise FileExistsError(f"Destination already exists: {_workspace_relative(root, target)}")
                if target.is_dir(): shutil.rmtree(target)
                else: target.unlink()
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(str(source), str(target))
            _workspace_meta_move(db, "directories", source, target)
            _workspace_meta_move(db, "files", source, target)
            event = "directory.moved" if command == "move_dir" else "directory.renamed"
            _workspace_emit(db, event, _workspace_relative(root, target), source=name)
            _core.cprint(f"Directory {command.removesuffix('_dir')}d: {name} -> {_workspace_relative(root, target)}")
        return 0
    if command == "show_dir":
        targets, flags = _workspace_parse_flags(args, {"--where", "--order-by", "--desc", "--limit", "--offset", "--json"})
        names = _workspace_csv(targets)
        if not names:
            paths = _workspace_walk(root, "directories")
        else:
            paths = []
            for name in names:
                path = _workspace_path(db, name)
                if not path.is_dir() or path.is_symlink(): raise FileNotFoundError(f"Workspace directory does not exist: {name}")
                paths.append(path)
                paths.extend(_workspace_walk(path, "directories"))
        records = [_workspace_record(db, path, "directories") for path in paths if path != root]
        records = _workspace_filter_records(records, flags)
        if flags.get("json"):
            print(json.dumps({"status": "success", "database": db, "directories": records}, ensure_ascii=False, indent=2))
        else:
            for item in records: print(f"{item['path']}/  {item['size_bytes']} bytes  {item['permissions']}  sync={item['sync']}")
            if not records: _core.cprint("No directories found.", YELLOW)
        _workspace_emit(db, "directory.listed", ",".join(names) if names else ".", count=len(records))
        return 0
    if command == "config_dir":
        targets, flags = _workspace_parse_flags(args, {"--sync", "--json"})
        if len(targets) >= 3:
            names, key, value = _workspace_csv([targets[0]]), targets[1], targets[2]
        elif len(targets) == 2:
            names, key, value = _workspace_csv([targets[0]]), targets[1], None
        elif len(targets) == 1:
            names, key, value = _workspace_csv([targets[0]]), None, None
        else:
            names, key, value = ["."], None, None
        if flags.get("sync") is not None:
            value = str(flags["sync"]).lower()
            if value not in {"true", "false"}: raise ValueError("--sync must be true or false.")
            key = "sync"
        allowed = {"permissions", "visible", "quota_bytes", "sync", "description"}
        interactive_menu = key is None and flags.get("sync") is None and not flags.get("json")
        output = []
        for name in names:
            path = root if name == "." else _workspace_path(db, name, allow_root=False)
            if not path.is_dir() or path.is_symlink(): raise FileNotFoundError(f"Workspace directory does not exist: {name}")
            if key is not None:
                if key not in allowed: raise ValueError(f"Unsupported directory property: {key}")
                if value is not None:
                    if key in {"visible", "sync"}: value_out: Any = _core.parse_bool(value)
                    elif key == "quota_bytes":
                        value_out = int(value)
                        if value_out < 0: raise ValueError("quota_bytes must be non-negative.")
                        if _workspace_tree_bytes(path) > value_out: raise ValueError("The current directory size exceeds the requested quota.")
                    elif key == "permissions":
                        if not re.fullmatch(r"0?[0-7]{3}", str(value)): raise ValueError("permissions must be an octal mode such as 700 or 0750.")
                        value_out = str(value).lstrip("0") or "0"
                        os.chmod(path, int(value_out, 8))
                    else: value_out = str(value)
                    _workspace_meta_set(db, "directories", path, key, value_out)
                    _workspace_emit(db, "directory.config_updated", name, key=key)
                record = _workspace_meta_get(db, "directories", path)
                if value is None: record = {**record, "permissions": oct(path.stat().st_mode & 0o777), "size_bytes": _workspace_tree_bytes(path)}
            else:
                record = _workspace_meta_get(db, "directories", path)
                record = {**record, "permissions": oct(path.stat().st_mode & 0o777), "size_bytes": _workspace_tree_bytes(path)}
            output.append({"path": "." if path == root else _workspace_relative(root, path), "config": record})
        if flags.get("json"):
            print(json.dumps({"status": "success", "database": db, "directories": output}, ensure_ascii=False, indent=2))
        elif interactive_menu and sys.stdin.isatty() and sys.stdout.isatty():
            return _workspace_config_menu(db, command, names, ["permissions", "visible", "quota_bytes", "sync", "description"])
        else:
            for item in output: print(f"{item['path']}: {json.dumps(item['config'], ensure_ascii=False)}")
        return 0
    if command == "create_file":
        targets, flags = _workspace_parse_flags(args, {"--content", "--force"})
        names = _workspace_csv(targets)
        content = flags.get("content", "")
        if not names: raise ValueError('Usage: create_file <file[,file...]> [--content=\"<data>\"] [--force]')
        for name in names:
            target = _workspace_path(db, name)
            if target.exists() and not flags.get("force"): raise FileExistsError(f"Workspace file already exists: {name}")
            if target.exists() and not target.is_file(): raise IsADirectoryError(f"Target is not a regular file: {name}")
            _workspace_quota_check(db, target, len(str(content).encode("utf-8")))
            if flags.get("force"):
                target.parent.mkdir(parents=True, exist_ok=True)
            elif not target.parent.is_dir():
                raise FileNotFoundError(f"Parent directory does not exist for workspace file: {name}")
            _core.atomic_write_text(target, str(content), 0o600)
            _workspace_meta_set(db, "files", target, "sync", False)
            _workspace_emit(db, "file.created", name, size_bytes=target.stat().st_size)
            _core.cprint(f"File created: {name}")
        return 0
    if command == "drop_file":
        targets, flags = _workspace_parse_flags(args, {"--force"})
        names = _workspace_csv(targets)
        if not names: raise ValueError("Usage: drop_file <file[,file...]> [--force]")
        for name in names:
            target = _workspace_path(db, name)
            if not target.exists():
                if flags.get("force"):
                    _core.cprint(f"File not found; ignored: {name}", YELLOW)
                    continue
                raise FileNotFoundError(f"Workspace file does not exist: {name}")
            if not target.is_file() or target.is_symlink(): raise ValueError(f"Target is not a regular file: {name}")
            if not _workspace_confirm(f"Delete file '{name}'?", bool(flags.get("force"))):
                _core.cprint(f"File deletion cancelled: {name}", YELLOW)
                continue
            target.unlink()
            _workspace_meta_remove(db, "files", target)
            _workspace_emit(db, "file.deleted", name)
            _core.cprint(f"File deleted: {name}")
        return 0
    if command in {"move_file", "rename_file"}:
        targets, flags = _workspace_parse_flags(args, {"--force"})
        if len(targets) != 2: raise ValueError(f"Usage: {command} <src[,src...]> <dest> [--force]")
        sources = _workspace_csv([targets[0]])
        destination = _workspace_path(db, targets[1])
        if len(sources) > 1 and (not destination.exists() or not destination.is_dir()):
            raise ValueError("A multi-source move requires an existing destination directory.")
        for name in sources:
            source = _workspace_path(db, name)
            if not source.is_file() or source.is_symlink(): raise FileNotFoundError(f"Workspace file does not exist: {name}")
            target = destination / source.name if command == "move_file" and destination.is_dir() else destination
            if target.exists():
                if not flags.get("force"): raise FileExistsError(f"Destination already exists: {_workspace_relative(root, target)}")
                if target.is_dir(): raise IsADirectoryError(f"Destination is a directory: {target}")
                target.unlink()
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.move(str(source), str(target))
            _workspace_meta_move(db, "files", source, target)
            _workspace_emit(db, "file.moved" if command == "move_file" else "file.renamed",
                            _workspace_relative(root, target), source=name)
            _core.cprint(f"File {command.removesuffix('_file')}d: {name} -> {_workspace_relative(root, target)}")
        return 0
    if command == "show_files":
        targets, flags = _workspace_parse_flags(args, {"--where", "--order-by", "--desc", "--limit", "--offset", "--json"})
        names = _workspace_csv(targets)
        if not names:
            paths = _workspace_walk(root, "files")
        else:
            paths = []
            for name in names:
                path = _workspace_path(db, name)
                if path.is_dir() and not path.is_symlink(): paths.extend(_workspace_walk(path, "files"))
                elif path.is_file() and not path.is_symlink(): paths.append(path)
                else: raise FileNotFoundError(f"Workspace file or directory does not exist: {name}")
        records = [_workspace_record(db, path, "files") for path in paths if path.name != _FS_META_NAME]
        if names:
            for record in records:
                path = _workspace_path(db, record["path"])
                if path.is_file() and path.stat().st_size <= 65536:
                    try: record["content"] = path.read_text(encoding="utf-8")
                    except UnicodeError: record["content"] = None
        records = _workspace_filter_records(records, flags)
        if flags.get("json"):
            print(json.dumps({"status": "success", "database": db, "files": records}, ensure_ascii=False, indent=2))
        else:
            for item in records: print(f"{item['path']}  {item['size_bytes']} bytes  {item['permissions']}  sync={item['sync']}")
            if not records: _core.cprint("No files found.", YELLOW)
        _workspace_emit(db, "file.listed", ",".join(names) if names else ".", count=len(records))
        return 0
    if command == "edit_file":
        targets, flags = _workspace_parse_flags(args, {"--set", "--append", "--replace", "--force"})
        names = _workspace_csv(targets)
        if not names: raise ValueError('Usage: edit_file <file[,file...]> [--set=\"<content>\"] [--append=\"<content>\"] [--replace=\"<old>\" \"<new>\"] [--force]')
        mutation = next((name for name in ("set", "append", "replace") if name in flags), None)
        if sum(name in flags for name in ("set", "append", "replace")) > 1:
            raise ValueError("Use only one of --set, --append, or --replace per command.")
        if mutation == "replace":
            old, new = flags["replace"]
        for name in names:
            target = _workspace_path(db, name)
            if not target.is_file() or target.is_symlink(): raise FileNotFoundError(f"Workspace file does not exist: {name}")
            if mutation:
                try: existing = target.read_text(encoding="utf-8")
                except UnicodeError as exc: raise ValueError(f"File is not UTF-8 text: {name}") from exc
                if mutation == "set": updated = str(flags["set"])
                elif mutation == "append": updated = existing + str(flags["append"])
                else:
                    if old not in existing and not flags.get("force"): raise ValueError(f"Replacement text was not found in '{name}'.")
                    updated = existing.replace(str(old), str(new))
                _workspace_quota_check(db, target, max(0, len(updated.encode("utf-8")) - target.stat().st_size))
                _core.atomic_write_text(target, updated, target.stat().st_mode & 0o777)
            else:
                if not sys.stdin.isatty() or not sys.stdout.isatty(): raise PermissionError("edit_file without --set/--append/--replace requires an interactive terminal and $EDITOR.")
                editor = os.environ.get("VISUAL") or os.environ.get("EDITOR") or "vi"
                subprocess.run(shlex.split(editor) + [str(target)], check=True)
            _workspace_emit(db, "file.edited", name, size_bytes=target.stat().st_size)
            _core.cprint(f"File edited: {name}")
        return 0
    if command == "config_files":
        targets, flags = _workspace_parse_flags(args, {"--sync", "--json"})
        if len(targets) >= 3:
            names, key, value = _workspace_csv([targets[0]]), targets[1], targets[2]
        elif len(targets) == 2:
            names, key, value = _workspace_csv([targets[0]]), targets[1], None
        elif len(targets) == 1:
            names, key, value = _workspace_csv([targets[0]]), None, None
        else:
            names, key, value = ["."], None, None
        if flags.get("sync") is not None:
            value, key = str(flags["sync"]).lower(), "sync"
            if value not in {"true", "false"}: raise ValueError("--sync must be true or false.")
        allowed = {"permissions", "visible", "sync", "description", "tags"}
        interactive_menu = key is None and flags.get("sync") is None and not flags.get("json")
        output = []
        for name in names:
            path = root if name == "." else _workspace_path(db, name)
            if path != root and (not path.is_file() or path.is_symlink()): raise FileNotFoundError(f"Workspace file does not exist: {name}")
            if key is not None:
                if key not in allowed: raise ValueError(f"Unsupported file property: {key}")
                if value is not None:
                    if key in {"visible", "sync"}: value_out: Any = _core.parse_bool(value)
                    elif key == "permissions":
                        if not re.fullmatch(r"0?[0-7]{3}", str(value)): raise ValueError("permissions must be an octal mode such as 600 or 0640.")
                        value_out = str(value).lstrip("0") or "0"
                        os.chmod(path, int(value_out, 8))
                    elif key == "tags": value_out = [x.strip() for x in str(value).split(",") if x.strip()]
                    else: value_out = str(value)
                    _workspace_meta_set(db, "files", path, key, value_out)
                    _workspace_emit(db, "file.config_updated", name, key=key)
                record = _workspace_meta_get(db, "files", path)
            else:
                record = _workspace_meta_get(db, "files", path)
            if path.is_file(): record = {**record, "permissions": oct(path.stat().st_mode & 0o777), "size_bytes": path.stat().st_size}
            output.append({"path": "." if path == root else _workspace_relative(root, path), "config": record})
        if flags.get("json"):
            print(json.dumps({"status": "success", "database": db, "files": output}, ensure_ascii=False, indent=2))
        elif interactive_menu and sys.stdin.isatty() and sys.stdout.isatty():
            return _workspace_config_menu(db, command, names, ["permissions", "visible", "sync", "description", "tags"])
        else:
            for item in output: print(f"{item['path']}: {json.dumps(item['config'], ensure_ascii=False)}")
        return 0
    return 2
