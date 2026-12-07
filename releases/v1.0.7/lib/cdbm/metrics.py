"""Storage usage metrics"""

from __future__ import annotations
from typing import Any
import json
import os
import pathlib
from . import addons as _addons
from . import core as _core
from . import storage as _storage
from .constants import ADDON_ROOT, BOLD, CYAN, DB_ROOT, RESET


# ==========================================================================
# Storage usage metrics
# ==========================================================================

def _format_bytes(value: int) -> str:
    units = ("B", "KB", "MB", "GB", "TB")
    amount = float(value)
    for unit in units:
        if amount < 1024 or unit == units[-1]:
            return f"{value:,} B" if unit == "B" else f"{amount:.2f} {unit} ({value:,} B)"
        amount /= 1024
    return f"{value:,} B"


def _storage_box(title: str, headers: list[str], rows: list[list[str]]) -> None:
    rows = [[str(value) for value in row] for row in rows]
    widths = [max(len(str(headers[i])), *(len(row[i]) for row in rows)) if rows else len(str(headers[i])) for i in range(len(headers))]
    total = sum(widths) + 3 * len(widths) + 1
    print(f"{CYAN}{BOLD}{title}{RESET}")
    print("┌" + "┬".join("─" * (width + 2) for width in widths) + "┐")
    print("│ " + " │ ".join(str(headers[i]).ljust(widths[i]) for i in range(len(headers))) + " │")
    print("├" + "┼".join("─" * (width + 2) for width in widths) + "┤")
    for row in rows:
        print("│ " + " │ ".join(row[i].ljust(widths[i]) for i in range(len(headers))) + " │")
    if not rows:
        print("│ " + " │ ".join("-".ljust(widths[i]) for i in range(len(headers))) + " │")
    print("└" + "┴".join("─" * (width + 2) for width in widths) + "┘")


def _regular_tree_entries(root: pathlib.Path) -> list[dict[str, Any]]:
    entries: list[dict[str, Any]] = []
    if not root.exists(): return entries
    for current, directory_names, file_names in os.walk(root, topdown=True, followlinks=False):
        base = pathlib.Path(current)
        retained = []
        for name in sorted(directory_names):
            path = base / name
            try: info = path.lstat()
            except OSError: continue
            is_link = path.is_symlink()
            entries.append({"path": str(path.relative_to(root)), "type": "symlink" if is_link else "directory",
                            "bytes": int(info.st_size), "file_bytes": int(info.st_size) if is_link else 0})
            if not path.is_symlink(): retained.append(name)
        directory_names[:] = retained
        for name in sorted(file_names):
            path = base / name
            try: info = path.lstat()
            except OSError: continue
            kind = "symlink" if path.is_symlink() else ("file" if path.is_file() else "other")
            entries.append({"path": str(path.relative_to(root)), "type": kind, "bytes": int(info.st_size), "file_bytes": int(info.st_size) if kind in {"file", "symlink"} else 0})
    return entries


def table_metrics(db: str, table: str) -> dict[str, Any]:
    folder = _core.dirs(db)["tables"] / _core.valid_name(table, "table name")
    if not folder.is_dir() or folder.is_symlink(): raise FileNotFoundError(f"Table '{table}' does not exist.")
    columns, rows, _ = _storage.read_table(db, table)
    disk_bytes = sum(item["file_bytes"] for item in _regular_tree_entries(folder))
    return {"table": table, "record_count": len(rows), "column_count": len(columns),
            "index_status": "enabled" if _storage._index_enabled_unlocked(folder) else "disabled",
            "disk_bytes": disk_bytes, "columns": columns}


def storage_usage(active_db: str, args: list[str]) -> None:
    options: dict[str, Any] = {"db": None, "table": None, "column": None, "row": None,
                               "files_only": False, "summary": False, "json": False}
    aliases = {"--db": "db", "--database": "db", "--table": "table", "--column": "column",
               "--row": "row", "--record": "row", "--line": "row"}
    i = 0
    while i < len(args):
        item = args[i]
        if item in {"--files-only", "--summary", "--json"}:
            options[{"--files-only": "files_only", "--summary": "summary", "--json": "json"}[item]] = True
        elif item in aliases:
            i += 1
            if i >= len(args): raise ValueError(f"{item} requires a value.")
            options[aliases[item]] = args[i]
        elif "=" in item and item.startswith("--"):
            key, value = item.split("=", 1)
            key_name = aliases.get(key)
            if not key_name: raise ValueError(f"Unknown storage_usage option: {key}")
            options[key_name] = value
        else:
            raise ValueError(f"Unknown storage_usage option: {item}")
        i += 1
    if options["db"]:
        options["db"] = _core.valid_name(str(options["db"]), "database name")
    if options["table"]:
        options["table"] = _core.valid_name(str(options["table"]), "table name")
    if not options["json"]:
        _core.show_cli_banner()
    root = pathlib.Path.cwd().resolve()
    tree = _regular_tree_entries(root)
    project_file_bytes = sum(entry["file_bytes"] for entry in tree)
    db_items = []
    if options["db"] and not (DB_ROOT / str(options["db"])).is_dir():
        raise FileNotFoundError(f"Database '{options['db']}' does not exist.")
    if DB_ROOT.exists() and not DB_ROOT.is_symlink():
        for base in sorted(DB_ROOT.iterdir(), key=lambda item: item.name.casefold()):
            if not base.is_dir() or base.is_symlink(): continue
            if options["db"] and base.name != options["db"]: continue
            try: _core.valid_name(base.name, "database name")
            except ValueError: continue
            files = _regular_tree_entries(base)
            file_bytes = sum(entry["file_bytes"] for entry in files)
            table_root = base / "tables"
            tables = []
            if table_root.is_dir() and not table_root.is_symlink():
                for table_dir in sorted(table_root.iterdir(), key=lambda item: item.name.casefold()):
                    if not table_dir.is_dir() or table_dir.is_symlink(): continue
                    if options["table"] and table_dir.name != options["table"]: continue
                    if options["files_only"]:
                        tables.append({"table": table_dir.name, "filesystem": _regular_tree_entries(table_dir)})
                        continue
                    try:
                        cols, rows, _ = _storage.read_table(base.name, table_dir.name)
                    except Exception as exc:
                        tables.append({"table": table_dir.name, "error": str(exc)})
                        continue
                    if options["column"] and options["column"] not in cols:
                        raise ValueError(f"Column '{options['column']}' does not exist in table '{table_dir.name}'.")
                    col_items = []
                    for col_index, column in enumerate(cols):
                        if options["column"] and column != options["column"]: continue
                        value_bytes = sum(len((row[col_index] if col_index < len(row) else "").encode("utf-8")) for row in rows)
                        definition_bytes = len(column.encode("utf-8")) + 1
                        col_items.append({"column": column, "definition_bytes": definition_bytes,
                                          "value_bytes": value_bytes, "total_logical_bytes": definition_bytes + value_bytes})
                    row_items = []
                    for row in rows:
                        row_id = row[0] if row else ""
                        if options["row"] is not None and row_id != str(options["row"]): continue
                        values = row[:len(cols)] + [""] * max(0, len(cols) - len(row))
                        serialized = json.dumps({"id": int(row_id) if row_id.isdigit() else row_id, "values": values},
                                                ensure_ascii=False, separators=(",", ":")) + "\n"
                        row_items.append({"id": row_id, "logical_bytes": len(serialized.encode("utf-8")),
                                          "file_bytes": len(serialized.encode("utf-8"))})
                    tables.append({"table": table_dir.name, "record_count": len(rows), "column_count": len(cols),
                                   "index_status": "enabled" if _storage._index_enabled_unlocked(table_dir) else "disabled",
                                   "disk_bytes": sum(entry["bytes"] for entry in _regular_tree_entries(table_dir) if entry["type"] == "file"),
                                   "columns": col_items, "rows": row_items,
                                   "filesystem": _regular_tree_entries(table_dir)})
            workspace = base / "workspace"
            workspace_tree = _regular_tree_entries(workspace) if workspace.is_dir() and not workspace.is_symlink() else []
            workspace_bytes = sum(item.get("file_bytes", 0) for item in workspace_tree)
            workspace_file_count = sum(1 for item in workspace_tree if item.get("type") == "file")
            workspace_dir_count = sum(1 for item in workspace_tree if item.get("type") == "directory")
            db_items.append({"database": base.name, "total_bytes": file_bytes, "filesystem": files, "tables": tables,
                             "workspace_usage": {"root": str(workspace), "bytes": workspace_bytes,
                                                 "file_count": workspace_file_count, "directory_count": workspace_dir_count,
                                                 "filesystem": workspace_tree}})
    addon_files = _regular_tree_entries(ADDON_ROOT) if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink() else []
    addon_registry = _addons._addon_registry_read() if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink() else {"addons": {}}
    addon_metrics = {"directory": str(ADDON_ROOT), "addon_count": len(addon_registry.get("addons", {})),
                     "file_count": sum(1 for entry in addon_files if entry.get("type") == "file"),
                     "file_bytes": sum(entry.get("bytes", 0) for entry in addon_files if entry.get("type") == "file"),
                     "filesystem": addon_files}
    payload = {"status": "success", "workspace_root": str(root), "project_file_bytes": project_file_bytes,
               "project_file_bytes_human": _format_bytes(project_file_bytes), "scope": "workspace root only; symbolic links are not traversed",
               "database_count": len(db_items), "databases": db_items, "addons": addon_metrics,
               "options": options}
    if options["json"]:
        print(json.dumps(payload, ensure_ascii=False, indent=2))
        return
    print(f"{BOLD}{CYAN}PROJECT ROOT SUMMARY{RESET}")
    _storage_box("PROJECT STORAGE", ["Workspace Root", "Exact File Bytes", "Human-Readable"],
                 [[str(root), str(project_file_bytes), _format_bytes(project_file_bytes)]])
    if options["summary"]:
        _storage_box("DATABASE TOTALS", ["Database", "Exact File Bytes", "Human-Readable"],
                     [[item["database"], str(item["total_bytes"]), _format_bytes(item["total_bytes"])] for item in db_items])
        _storage_box("ADDON STORAGE", ["Registered Addons", "Files", "Exact File Bytes", "Human-Readable"],
                     [[str(addon_metrics["addon_count"]), str(addon_metrics["file_count"]), str(addon_metrics["file_bytes"]), _format_bytes(addon_metrics["file_bytes"]) ]])
    elif not options["files_only"]:
        _storage_box("PROJECT FILESYSTEM TREE", ["Path", "Type", "Raw Bytes"],
                     [[entry["path"], entry["type"], str(entry["bytes"])] for entry in tree])
    if not options["summary"]:
        for database in db_items:
            print(f"\n{BOLD}{CYAN}DATABASE SUMMARY: {database['database']}{RESET}")
            _storage_box("DATABASE STORAGE", ["Database", "Exact File Bytes", "Human-Readable"],
                         [[database["database"], str(database["total_bytes"]), _format_bytes(database["total_bytes"])]])
            if not options["files_only"]:
                for table in database["tables"]:
                    if "error" in table:
                        print(f"[STORAGE] {table['table']}: {table['error']}")
                        continue
                    if "record_count" in table:
                        print(f"\n{BOLD}Table: {table['table']} — {table['record_count']:,} records, {table['column_count']} columns, index {table['index_status']}, {_format_bytes(table['disk_bytes'])}{RESET}")
                        if table.get("columns"):
                            _storage_box("COLUMN BYTE FOOTPRINT", ["Column", "Definition Bytes", "Value Bytes", "Total Logical Bytes"],
                                         [[col["column"], str(col["definition_bytes"]), str(col["value_bytes"]), str(col["total_logical_bytes"])] for col in table["columns"]])
                        if table.get("rows"):
                            _storage_box("RECORD BYTE FOOTPRINT", ["Record ID", "Serialized UTF-8 Bytes"],
                                         [[row["id"], str(row["logical_bytes"])] for row in table["rows"]])
            if not options["summary"]:
                _storage_box("DATABASE FILESYSTEM TREE", ["Path", "Type", "Raw Bytes"],
                             [[entry["path"], entry["type"], str(entry["bytes"])] for entry in database["filesystem"]])
    if options["files_only"]:
        _storage_box("WORKSPACE FILESYSTEM TREE", ["Path", "Type", "Raw Bytes"],
                     [[entry["path"], entry["type"], str(entry["bytes"])] for entry in tree])
