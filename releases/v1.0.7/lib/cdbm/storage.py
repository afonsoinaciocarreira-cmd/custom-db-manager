"""Database and table storage"""

from __future__ import annotations
from typing import Any
import contextlib
import decimal
import json
import pathlib
import shlex
import shutil
import uuid
from . import api as _api
from . import core as _core
from . import metrics as _metrics
from . import processes as _processes
from . import webhooks as _webhooks
from .constants import BOLD, CYAN, DB_ROOT, GREEN, RED, RESET, SHARD_SIZE, STORAGE_VERSION, YELLOW


# ==========================================================================
# Database and table storage
# ==========================================================================

def db_create(args: list[str], event_db: str | None = None) -> None:
    if not args: raise ValueError("Usage: create_database <name>")
    for name in args:
        _core.valid_name(name, "database name")
        target = _core.db_dir(name)
        if target.exists():
            _core.cprint(f"Error: Database '{name}' already exists.", RED); continue
        _core.ensure_db_layout(name)
        _core.cprint(f"Database '{name}' created successfully.")
        if event_db and event_db != "none" and _core.db_dir(event_db).is_dir():
            _webhooks.emit_webhook_event(event_db, "database.created", {"database": name})


def db_drop(args: list[str], event_db: str | None = None) -> None:
    if not args: raise ValueError("Usage: drop_database <name>")
    for name in args:
        target = _core.db_dir(name)
        if not target.exists(): _core.cprint(f"Error: Database '{name}' does not exist.", RED); continue
        for kind in ("public", "secret"):
            _processes.stop_pid_file(target / "api" / kind / "api.pid")
        for func in ("backup", "backup_delete"):
            _processes.stop_backup_worker(name, func)
        notified: set[str] = set()
        for subscriber_db in (event_db, name):
            if subscriber_db and subscriber_db != "none" and subscriber_db not in notified and _core.db_dir(subscriber_db).is_dir():
                _webhooks.emit_webhook_event(subscriber_db, "database.dropped", {"database": name}, wait=True)
                notified.add(subscriber_db)
        shutil.rmtree(target)
        _core.cprint(f"Database '{name}' dropped successfully.")


def db_rename(args: list[str]) -> None:
    if len(args) != 2: raise ValueError("Usage: rename_database <name> <newname>")
    old, new = args
    src, dst = _core.db_dir(old), _core.db_dir(new)
    if not src.exists(): raise FileNotFoundError(f"Database '{old}' does not exist.")
    if dst.exists(): raise FileExistsError(f"Database '{new}' already exists.")
    active_apis = _api.running_api_types(old)
    active_workers = {}
    schedule_values = {}
    schedule_file = src / "secrets" / "backup_schedule.cfg"
    if schedule_file.exists():
        for line in schedule_file.read_text(encoding="utf-8", errors="replace").splitlines():
            if "=" in line:
                fn, value = line.split("=", 1)
                status, _, interval = value.partition(":")
                schedule_values[fn.strip()] = (status.strip(), interval.strip())
                active_workers[fn.strip()] = _processes.process_alive(src / "secrets" / f"backup_{fn.strip()}.pid")
    for kind in ("public", "secret"): _processes.stop_pid_file(src / "api" / kind / "api.pid")
    for func in ("backup", "backup_delete"): _processes.stop_backup_worker(old, func)
    src.rename(dst)
    meta = dst / f"{old}.db"
    if meta.exists():
        data = json.loads(meta.read_text(encoding="utf-8")); data["database"] = new
        _core.atomic_write_text(dst / f"{new}.db", json.dumps(data, indent=2) + "\n", 0o600)
        meta.unlink()
    _webhooks.emit_webhook_event(new, "database.renamed", {"old_name": old, "new_name": new})
    _core.cprint(f"Database '{old}' renamed to '{new}' successfully.")
    for kind in active_apis:
        try: _api.api_start(new, kind)
        except Exception as exc: _core.cprint(f"Warning: API ({kind}) was not restarted: {exc}", YELLOW)
    for func, was_active in active_workers.items():
        status, interval = schedule_values.get(func, ("false", ""))
        if was_active and status == "true" and interval:
            with contextlib.suppress(Exception): _processes.start_worker(new, func, interval)


def table_show(db: str, args: list[str]) -> None:
    d = _core.ensure_db_layout(db)
    if args:
        for table in _csv_names(args):
            cols, records, _ = read_table(db, table)
            rows = [cols] + records
            n = len(cols)
            widths = [max(4, *(len(str(r[i])) for r in rows)) for i in range(n)]
            def rowfmt(row: list[str]) -> str:
                return "│ " + " │ ".join(str(row[i]).ljust(widths[i]) for i in range(n)) + " │"
            print(f"{CYAN}{BOLD}Complete Table View: '{table}'{RESET}")
            print("┌" + "┬".join("─" * (w + 2) for w in widths) + "┐")
            print(rowfmt(cols))
            print("├" + "┼".join("─" * (w + 2) for w in widths) + "┤")
            if records:
                for idx, row in enumerate(records):
                    print(rowfmt(row))
                    if idx < len(records) - 1:
                        print("├" + "┼".join("─" * (w + 2) for w in widths) + "┤")
            else:
                print("│ " + "No records".ljust(sum(widths) + 3 * n - 1) + " │")
            print("└" + "┴".join("─" * (w + 2) for w in widths) + "┘")
    else:
        tables = sorted(p.name for p in d["tables"].iterdir() if p.is_dir())
        if not tables:
            print("  (No tables found)")
            return
        print(f"{CYAN}{BOLD}Tables in '{db}':{RESET}")
        for name in tables:
            print(f"  - {name}")


def parse_insert_mapping(cols: list[str], args: list[str]) -> dict[int, str]:
    if not args:
        raise ValueError("No values were provided for insert_into.")
    rest = args[:]
    mapping: dict[int, str] = {}
    if len(rest) == 1 and "|" in rest[0]:
        values = rest[0].split("|")
        start = 1 if cols and cols[0] == "id" else 0
        for i, value in enumerate(values):
            if start + i < len(cols): mapping[start + i] = _core.clean_cell_value(value)
    elif rest[0] in cols:
        if len(rest) % 2:
            raise ValueError('Column/value pairs are incomplete. Quote values containing spaces, e.g. insert_into people name "John Doe".')
        i = 0
        while i < len(rest):
            col, value = rest[i], rest[i + 1]
            if col not in cols: raise ValueError(f"Column '{col}' does not exist.")
            if col == "id": raise ValueError("The primary id column is generated automatically.")
            mapping[cols.index(col)] = _core.clean_cell_value(value)
            i += 2
    else:
        start = 1 if cols and cols[0] == "id" else 0
        for i, value in enumerate(rest):
            if start + i < len(cols): mapping[start + i] = _core.clean_cell_value(value)
    if not mapping:
        raise ValueError("No valid column values were provided.")
    return mapping


def table_insert(db: str, args: list[str]) -> None:
    if len(args) < 2:
        raise ValueError('Usage: insert_into <table> <column> "<value with spaces>" [<column> "<value>"]')
    table = _core.valid_name(args[0], "table name")
    d = _core.ensure_db_layout(db)
    folder = d["tables"] / table
    if not folder.is_dir(): raise FileNotFoundError(f"Table '{table}' does not exist.")
    with _core.table_lock(folder):
        cols, _, _ = _read_table_unlocked(folder)
        mapping = parse_insert_mapping(cols, args[1:])
        row = _append_mapping_unlocked(folder, cols, mapping)
    values_desc = ", ".join(f"{cols[i]}='{row[i]}'" for i in mapping)
    _core.cprint(f"Table '{table}': appended record ID {row[0]} ({values_desc}).")


def table_paths(db: str, table: str) -> tuple[pathlib.Path, pathlib.Path, pathlib.Path]:
    d = _core.ensure_db_layout(db)
    table = _core.valid_name(table, "table name")
    folder = d["tables"] / table
    return folder, folder / "columns", folder / "tables"


def _storage_paths(folder: pathlib.Path) -> tuple[pathlib.Path, pathlib.Path, pathlib.Path]:
    storage = folder / ".storage"
    return storage, storage / "manifest.json", storage / "generations"


def _read_columns_unlocked(folder: pathlib.Path) -> list[str]:
    path = folder / "columns"
    cols = [x.strip() for x in path.read_text(encoding="utf-8", errors="replace").splitlines() if x.strip()] if path.exists() else ["id"]
    return cols or ["id"]


def _legacy_rows_unlocked(folder: pathlib.Path, cols: list[str]) -> list[list[str]]:
    legacy = folder / "tables"
    rows: list[list[str]] = []
    if not legacy.exists(): return rows
    next_id = 1
    for line in legacy.read_text(encoding="utf-8", errors="replace").splitlines():
        if not line.strip(): continue
        # Legacy rows were whitespace-delimited. shlex preserves cells that
        # were quoted by compatible writers (e.g. "New York") while retaining
        # backwards compatibility with older simple, unquoted rows.
        try:
            values = shlex.split(line, comments=False, posix=True)
        except ValueError as exc:
            raise RuntimeError(f"Invalid legacy row in {legacy}: {exc}") from exc
        values.extend([""] * max(0, len(cols) - len(values)))
        row = values[:len(cols)]
        if cols[0] == "id":
            try:
                rid = int(row[0])
                if rid <= 0: raise ValueError
            except (ValueError, TypeError):
                row[0] = str(next_id)
            next_id = max(next_id, int(row[0]) + 1)
        rows.append(row)
    return rows


def _read_manifest_unlocked(folder: pathlib.Path) -> dict[str, Any] | None:
    _, manifest_path, _ = _storage_paths(folder)
    if not manifest_path.is_file(): return None
    try:
        data = json.loads(manifest_path.read_text(encoding="utf-8"))
        if data.get("version") != STORAGE_VERSION or not isinstance(data.get("shards"), dict):
            raise ValueError("Unsupported table storage manifest.")
        return data
    except Exception as exc:
        raise RuntimeError(f"Table storage manifest is corrupt: {manifest_path}: {exc}") from exc


def _load_shard_rows_unlocked(folder: pathlib.Path, manifest: dict[str, Any], cols: list[str]) -> list[list[str]]:
    storage, _, generations = _storage_paths(folder)
    generation_dir = generations / str(manifest["generation"])
    rows_with_ids: list[tuple[int, list[str]]] = []
    for _, filename in sorted(manifest["shards"].items(), key=lambda item: int(item[0])):
        shard_path = generation_dir / filename
        if not shard_path.is_file():
            raise RuntimeError(f"Missing table shard: {shard_path}")
        with shard_path.open("r", encoding="utf-8") as stream:
            for line_no, line in enumerate(stream, 1):
                if not line.strip(): continue
                try:
                    item = json.loads(line)
                    row = [str(v) for v in item["values"]]
                    rid = int(item["id"])
                    if not row: row = [str(rid)]
                    row.extend([""] * max(0, len(cols) - len(row)))
                    row = row[:len(cols)]
                    if cols[0] == "id": row[0] = str(rid)
                    rows_with_ids.append((rid, row))
                except Exception as exc:
                    raise RuntimeError(f"Invalid JSONL record in {shard_path}:{line_no}: {exc}") from exc
    rows_with_ids.sort(key=lambda pair: pair[0])
    return [row for _, row in rows_with_ids]


def _index_enabled_unlocked(folder: pathlib.Path) -> bool:
    marker = folder / ".index_enabled"
    if not marker.exists():
        _core.atomic_write_text(marker, "true\n", 0o600)
        return True
    return marker.read_text(encoding="utf-8", errors="replace").strip().lower() != "false"


def _build_index(cols: list[str], rows: list[list[str]]) -> dict[str, dict[str, list[int]]]:
    index: dict[str, dict[str, list[int]]] = {col: {} for col in cols}
    for row in rows:
        if not row: continue
        try: rid = int(row[0])
        except (ValueError, TypeError): continue
        for i, col in enumerate(cols):
            value = row[i] if i < len(row) else ""
            index[col].setdefault(value, []).append(rid)
    return index


def _commit_rows_unlocked(folder: pathlib.Path, cols: list[str], rows: list[list[str]]) -> None:
    """Write a complete new generation, then atomically publish its manifest.

    Readers see either the previous generation or the complete new generation;
    an interrupted write leaves only an ignored temporary generation behind.
    """
    storage, manifest_path, generations = _storage_paths(folder)
    generations.mkdir(parents=True, exist_ok=True)
    previous = _read_manifest_unlocked(folder)
    generation = uuid.uuid4().hex
    generation_dir = generations / generation
    generation_dir.mkdir(mode=0o700)
    try:
        grouped: dict[int, list[dict[str, Any]]] = {}
        max_id = 0
        seen_ids: set[int] = set()
        for source_row in rows:
            row = [_core.clean_cell_value(v) for v in source_row[:len(cols)]]
            row.extend([""] * max(0, len(cols) - len(row)))
            try: rid = int(row[0])
            except (ValueError, TypeError): raise ValueError("Every stored record must have a numeric primary ID.")
            if rid < 1: raise ValueError("Primary record IDs must be positive.")
            if rid in seen_ids: raise ValueError(f"Duplicate primary record ID detected: {rid}.")
            seen_ids.add(rid)
            max_id = max(max_id, rid)
            block = (rid - 1) // SHARD_SIZE
            grouped.setdefault(block, []).append({"id": rid, "values": row})
        shard_map: dict[str, str] = {}
        for block, items in sorted(grouped.items()):
            filename = f"shard_{block:08d}.jsonl"
            content = "".join(json.dumps(item, ensure_ascii=False, separators=(",", ":")) + "\n" for item in sorted(items, key=lambda x: x["id"]))
            _core.atomic_write_text(generation_dir / filename, content, 0o600)
            shard_map[str(block)] = filename
        index_name = None
        if _index_enabled_unlocked(folder):
            index_name = "index.json"
            _core.atomic_write_json(generation_dir / index_name, _build_index(cols, rows), 0o600)
        manifest = {"version": STORAGE_VERSION, "generation": generation, "shards": shard_map,
                    "columns": list(cols), "index": index_name, "record_count": len(rows),
                    "max_id": max_id, "shard_size": SHARD_SIZE}
        _core.atomic_write_json(manifest_path, manifest, 0o600)
        next_id_file = folder / ".next_id"
        try: next_id = int(next_id_file.read_text().strip())
        except (OSError, ValueError): next_id = max_id + 1
        _core.atomic_write_text(next_id_file, f"{max(next_id, max_id + 1)}\n", 0o600)
        # The manifest is committed. Old generations are now safe to remove.
        for old_dir in generations.iterdir():
            if old_dir.is_dir() and old_dir.name != generation:
                shutil.rmtree(old_dir, ignore_errors=True)
    except Exception:
        shutil.rmtree(generation_dir, ignore_errors=True)
        raise


def _ensure_storage_unlocked(folder: pathlib.Path, cols: list[str]) -> dict[str, Any]:
    manifest = _read_manifest_unlocked(folder)
    if manifest is not None:
        return manifest
    storage, _, generations = _storage_paths(folder)
    storage.mkdir(parents=True, exist_ok=True)
    generations.mkdir(parents=True, exist_ok=True)
    rows = _legacy_rows_unlocked(folder, cols)
    _commit_rows_unlocked(folder, cols, rows)
    manifest = _read_manifest_unlocked(folder)
    if manifest is None: raise RuntimeError("Could not initialize table storage.")
    return manifest


def _read_table_unlocked(folder: pathlib.Path) -> tuple[list[str], list[list[str]], pathlib.Path]:
    if not folder.is_dir(): raise FileNotFoundError(f"Table directory does not exist: {folder}")
    manifest = _read_manifest_unlocked(folder)
    if manifest is not None and isinstance(manifest.get("columns"), list) and manifest["columns"]:
        cols = [str(c) for c in manifest["columns"]]
    else:
        cols = _read_columns_unlocked(folder)
    manifest = _ensure_storage_unlocked(folder, cols)
    # The manifest is authoritative, so an interrupted schema update cannot
    # expose new columns with an old shard generation (or vice versa).
    cols = [str(c) for c in manifest.get("columns", cols)]
    rows = _load_shard_rows_unlocked(folder, manifest, cols)
    return cols, rows, folder / "tables"


def _append_mapping_unlocked(folder: pathlib.Path, cols: list[str], mapping: dict[int, str]) -> list[str]:
    _, rows, _ = _read_table_unlocked(folder)
    next_id_file = folder / ".next_id"
    try: next_id = int(next_id_file.read_text(encoding="utf-8").strip())
    except (OSError, ValueError): next_id = max((int(r[0]) for r in rows if r and r[0].isdigit()), default=0) + 1
    next_id = max(next_id, max((int(r[0]) for r in rows if r and r[0].isdigit()), default=0) + 1)
    row = [""] * len(cols)
    if cols and cols[0] == "id": row[0] = str(next_id)
    for idx, value in mapping.items():
        if idx < 0 or idx >= len(cols): raise ValueError("Invalid column index for insert.")
        if idx == 0 and cols[0] == "id": raise ValueError("The primary id column is generated automatically.")
        row[idx] = _core.clean_cell_value(value)
    # Append-only semantics: never search for or overwrite an empty row slot.
    rows.append(row)
    _core.atomic_write_text(next_id_file, f"{next_id + 1}\n", 0o600)
    _commit_rows_unlocked(folder, cols, rows)
    return row


def append_record(db: str, table: str, mapping: dict[str, Any]) -> list[str]:
    folder, columns_file, _ = table_paths(db, table)
    if not folder.is_dir(): raise FileNotFoundError(f"Table '{table}' does not exist.")
    with _core.table_lock(folder):
        cols, _, _ = _read_table_unlocked(folder)
        col_mapping: dict[int, str] = {}
        for col, value in mapping.items():
            if col not in cols: raise ValueError(f"Column '{col}' does not exist in table '{table}'.")
            idx = cols.index(col)
            if col == "id": raise ValueError("The primary id column is generated automatically.")
            col_mapping[idx] = _core.clean_cell_value(value)
        if not col_mapping: raise ValueError("No valid column values were provided.")
        return _append_mapping_unlocked(folder, cols, col_mapping)


def read_table(db: str, table: str) -> tuple[list[str], list[list[str]], pathlib.Path]:
    """Read a consistent table snapshot; JSONL cells preserve embedded spaces."""
    folder, _, _ = table_paths(db, table)
    if not folder.is_dir():
        raise FileNotFoundError(f"Table '{table}' does not exist in database '{db}'.")
    with _core.table_lock(folder):
        cols, rows, data_file = _read_table_unlocked(folder)
        rows = [[str(value) for value in row] for row in rows]
        return cols, rows, data_file


def write_table(columns: list[str], rows: list[list[str]], data_file: pathlib.Path) -> None:
    folder = data_file.parent
    with _core.table_lock(folder):
        if not columns: columns = ["id"]
        _core.atomic_write_text(folder / "columns", "".join(c + "\n" for c in columns), 0o600)
        _ensure_storage_unlocked(folder, columns)
        _commit_rows_unlocked(folder, columns, rows)


@contextlib.contextmanager
def edit_table(db: str, table: str):
    folder, _, data_file = table_paths(db, table)
    if not folder.is_dir(): raise FileNotFoundError(f"Table '{table}' does not exist in database '{db}'.")
    with _core.table_lock(folder):
        cols, rows, _ = _read_table_unlocked(folder)
        yield cols, rows, data_file
        _core.atomic_write_text(folder / "columns", "".join(c + "\n" for c in cols), 0o600)
        _commit_rows_unlocked(folder, cols, rows)


def replace_table_rows(db: str, table: str, cols: list[str], rows: list[list[str]]) -> None:
    folder, _, _ = table_paths(db, table)
    with _core.table_lock(folder):
        _ensure_storage_unlocked(folder, cols)
        _commit_rows_unlocked(folder, cols, rows)


def search_rows(db: str, table: str, column: str, value: str,
                cols: list[str] | None = None, rows: list[list[str]] | None = None) -> list[list[str]]:
    folder, _, _ = table_paths(db, table)
    with _core.table_lock(folder):
        current_cols, current_rows, _ = _read_table_unlocked(folder)
        # Always search the same locked snapshot as the index manifest; callers
        # cannot pass a stale row snapshot from before a concurrent update.
        if column not in current_cols: raise ValueError(f"Column '{column}' does not exist in table '{table}'.")
        manifest = _read_manifest_unlocked(folder) or {}
        index_name = manifest.get("index")
        if index_name:
            generation_dir = _storage_paths(folder)[2] / str(manifest["generation"])
            index_path = generation_dir / index_name
            try:
                index = json.loads(index_path.read_text(encoding="utf-8"))
                ids = set(index.get(column, {}).get(value, []))
                return [row for row in current_rows if row and int(row[0]) in ids]
            except (OSError, ValueError, TypeError, json.JSONDecodeError):
                pass
        idx = current_cols.index(column)
        return [row for row in current_rows if idx < len(row) and row[idx] == value]


def search_table(db: str, args: list[str]) -> None:
    if len(args) < 3: raise ValueError('Usage: search <table[,table...]> <column> "<value with spaces>"')
    tables = _csv_names([args[0]])
    column = args[1]
    value = " ".join(args[2:])
    for table in tables:
        cols, rows = read_table(db, table)[:2]
        matches = search_rows(db, table, column, value, cols, rows)
        print(f"{CYAN}{BOLD}Search results: {table}.{column} = '{value}'{RESET}")
        if not matches:
            print("  (No matching records)")
            continue
        for row in matches:
            print("  " + json.dumps(dict(zip(cols, row)), ensure_ascii=False))


def index_command(db: str, args: list[str]) -> None:
    if len(args) != 2: raise ValueError("Usage: index <table> <on|off|rebuild|status>")
    table, action = args[0], args[1].lower()
    folder, _, _ = table_paths(db, table)
    if not folder.is_dir(): raise FileNotFoundError(f"Table '{table}' does not exist.")
    with _core.table_lock(folder):
        cols, rows, _ = _read_table_unlocked(folder)
        marker = folder / ".index_enabled"
        if action == "status":
            enabled = _index_enabled_unlocked(folder)
            manifest = _read_manifest_unlocked(folder) or {}
            print(f"Index for '{table}': {'enabled' if enabled and manifest.get('index') else 'disabled'}")
            return
        if action not in ("on", "off", "rebuild"):
            raise ValueError("Index action must be on, off, rebuild or status.")
        _core.atomic_write_text(marker, ("false" if action == "off" else "true") + "\n", 0o600)
        _commit_rows_unlocked(folder, cols, rows)
        _core.cprint(f"Index for table '{table}' is now {'disabled' if action == 'off' else 'enabled and rebuilt'}.")


def list_databases() -> None:
    items = sorted(p.name for p in DB_ROOT.iterdir() if p.is_dir() and (p / f"{p.name}.db").is_file()) if DB_ROOT.exists() else []
    if not items:
        _core.cprint("Error: No databases exist.", RED)
        return
    print(f"{CYAN}{BOLD}Available databases:{RESET}")
    for name in items:
        print(f"  - {GREEN}{name}{RESET}")


def database_describe(db: str, metadata_only: bool = False) -> None:
    db = _core.valid_name(db, "database name")
    if not (_core.db_dir(db) / f"{db}.db").is_file():
        raise FileNotFoundError(f"Database '{db}' does not exist.")
    d = _core.ensure_db_layout(db)
    meta = d["base"] / f"{db}.db"
    print(f"{CYAN}{BOLD}Database Structure for '{db}':{RESET}")
    if meta.exists():
        try:
            print(json.dumps(json.loads(meta.read_text(encoding="utf-8")), indent=2, ensure_ascii=False))
        except Exception:
            print(meta.read_text(encoding="utf-8", errors="replace"))
    if metadata_only:
        summaries = [_metrics.table_metrics(db, folder.name) for folder in sorted(d["tables"].iterdir(), key=lambda item: item.name.casefold()) if folder.is_dir() and not folder.is_symlink()]
        print(f"\n{CYAN}{BOLD}Table Metrics ({len(summaries)} table(s)){RESET}")
        _metrics._storage_box("TABLE SUMMARY", ["Table", "Records", "Columns", "Index", "Disk Footprint"],
                     [[item["table"], str(item["record_count"]), str(item["column_count"]), item["index_status"], _metrics._format_bytes(item["disk_bytes"])] for item in summaries])
        return
    for folder in sorted(p for p in d["tables"].iterdir() if p.is_dir()):
        cols, rows, _ = read_table(db, folder.name)
        print(f"\n{CYAN}{BOLD}Table: {folder.name}{RESET}")
        matrix = [cols] + rows
        widths = [max(4, *(len(row[i]) for row in matrix)) for i in range(len(cols))]
        def fmt(row: list[str]) -> str:
            return "│ " + " │ ".join(row[i].ljust(widths[i]) for i in range(len(cols))) + " │"
        print("┌" + "┬".join("─" * (w + 2) for w in widths) + "┐")
        print(fmt(cols))
        print("├" + "┼".join("─" * (w + 2) for w in widths) + "┤")
        if rows:
            for row in rows:
                print(fmt(row))
        else:
            print(fmt([""] * len(cols)))
        print("└" + "┴".join("─" * (w + 2) for w in widths) + "┘")


def _csv_names(values: list[str]) -> list[str]:
    return [piece.strip() for value in values for piece in str(value).split(",") if piece.strip()]


def table_create(db: str, names: list[str]) -> None:
    names = _csv_names(names)
    if not names:
        raise ValueError("Usage: create_table <name>")
    d = _core.ensure_db_layout(db)
    with _core.file_lock(d["base"] / ".schema.lock"):
        for name in names:
            folder = d["tables"] / _core.valid_name(name, "table name")
            if folder.exists():
                _core.cprint(f"Error: Table '{name}' already exists.", RED)
                continue
            folder.mkdir(parents=True)
            _core.atomic_write_text(folder / "columns", "id\n", 0o600)
            (folder / "tables").touch()
            _core.atomic_write_text(folder / ".index_enabled", "true\n", 0o600)
            _core.atomic_write_text(folder / ".next_id", "1\n", 0o600)
            _core.cprint(f"Table '{name}' created successfully.")


def table_drop(db: str, names: list[str]) -> None:
    names = _csv_names(names)
    if not names:
        raise ValueError("Usage: drop_table <name>")
    d = _core.ensure_db_layout(db)
    with _core.file_lock(d["base"] / ".schema.lock"):
        for name in names:
            folder = d["tables"] / _core.valid_name(name, "table name")
            if not folder.is_dir():
                _core.cprint(f"Error: Table '{name}' does not exist.", RED)
                continue
            with _core.table_lock(folder):
                shutil.rmtree(folder)
            _core.cprint(f"Table '{name}' dropped successfully.")


def table_rename(db: str, args: list[str]) -> None:
    if len(args) != 2:
        raise ValueError("Usage: rename_table <name> <newname>")
    old, new = args
    d = _core.ensure_db_layout(db)
    src = d["tables"] / _core.valid_name(old, "table name")
    dst = d["tables"] / _core.valid_name(new, "table name")
    with _core.file_lock(d["base"] / ".schema.lock"):
        if not src.is_dir(): raise FileNotFoundError(f"Table '{old}' does not exist.")
        if dst.exists(): raise FileExistsError(f"Table '{new}' already exists.")
        with _core.table_lock(src):
            src.rename(dst)
    _core.cprint(f"Table '{old}' renamed to '{new}' successfully.")


def column_create(db: str, args: list[str]) -> None:
    if len(args) < 2: raise ValueError("Usage: create_column <table[,table...]> <column[,column...]>")
    tables = _csv_names([args[0]])
    names = _csv_names(args[1:])
    for table in tables:
        with edit_table(db, table) as (cols, rows, _):
            for name in names:
                _core.valid_name(name, "column name")
                if name in cols:
                    _core.cprint(f"Error: Column '{name}' already exists in table '{table}'.", RED)
                    continue
                cols.append(name)
                for row in rows: row.append("")
                _core.cprint(f"Column '{name}' added to table '{table}'.")


def column_drop(db: str, args: list[str]) -> None:
    if len(args) < 2: raise ValueError("Usage: drop_column <table[,table...]> <column[,column...]>")
    tables = _csv_names([args[0]])
    names = _csv_names(args[1:])
    for table in tables:
        with edit_table(db, table) as (cols, rows, _):
            for name in names:
                if name not in cols: raise ValueError(f"Column '{name}' does not exist in table '{table}'.")
                if name == "id": raise ValueError("Cannot drop primary id column.")
                index = cols.index(name)
                cols.pop(index)
                for row in rows:
                    if index < len(row): row.pop(index)
                _core.cprint(f"Column '{name}' dropped from table '{table}'.")


def column_show(db: str, table: str) -> None:
    for table_name in _csv_names([table]):
        cols, _, _ = read_table(db, table_name)
        width = max(15, max((len(c) for c in cols), default=0), len("COLUMNS"))
        print(f"{CYAN}{BOLD}Columns: {table_name}{RESET}")
        print("┌" + "─" * (width + 2) + "┐")
        print("│ " + f"{'COLUMNS':<{width}}" + " │")
        print("├" + "─" * (width + 2) + "┤")
        for col in cols: print("│ " + f"{col:<{width}}" + " │")
        print("└" + "─" * (width + 2) + "┘")


def column_rename(db: str, args: list[str]) -> None:
    if len(args) != 3: raise ValueError("Usage: rename_column <table> <column> <newcolumn>")
    table, old, new = args
    _core.valid_name(new, "column name")
    with edit_table(db, table) as (cols, rows, _):
        if old not in cols: raise ValueError(f"Column '{old}' does not exist.")
        if new in cols: raise ValueError(f"Column '{new}' already exists.")
        cols[cols.index(old)] = new
    _core.cprint(f"Column '{old}' renamed to '{new}'.")


def _parse_select_options(names: list[str]) -> tuple[list[str], int | None, int, list[tuple[str, str]], str | None, bool]:
    tables: list[str] = []
    limit = None
    offset = 0
    conditions: list[tuple[str, str]] = []
    order_by = None
    descending = False
    index = 0
    while index < len(names):
        item = names[index]
        if item.startswith("--limit="):
            limit = _api._parse_page_integer(item.split("=", 1)[1], "limit", None, 100000)
        elif item == "--limit":
            raise ValueError("Use --limit=N.")
        elif item.startswith("--offset="):
            offset = _api._parse_page_integer(item.split("=", 1)[1], "offset", 0, 10**9) or 0
        elif item == "--offset":
            raise ValueError("Use --offset=N.")
        elif item.startswith("--where="):
            condition = item.split("=", 1)[1]
            if "=" not in condition: raise ValueError('Each --where condition must use --where="<column>=<value>".')
            column, value = condition.split("=", 1)
            if not column: raise ValueError("The --where column cannot be empty.")
            conditions.append((column, value))
        elif item == "--where":
            index += 1
            if index >= len(names) or "=" not in names[index]: raise ValueError('Use --where="<column>=<value>".')
            column, value = names[index].split("=", 1)
            if not column: raise ValueError("The --where column cannot be empty.")
            conditions.append((column, value))
        elif item.startswith("--order-by="):
            order_by = item.split("=", 1)[1]
        elif item == "--order-by":
            index += 1
            if index >= len(names): raise ValueError("Use --order-by=<column>.")
            order_by = names[index]
        elif item == "--desc":
            descending = True
        elif item.startswith("--"):
            raise ValueError(f"Unknown select_from option: {item}")
        else:
            tables.extend(_csv_names([item]))
        index += 1
    return tables, limit, offset, conditions, order_by, descending


def _apply_select_filters(cols: list[str], rows: list[list[str]], conditions: list[tuple[str, str]],
                          order_by: str | None, descending: bool) -> list[list[str]]:
    indexes: list[tuple[int, str]] = []
    for column, _ in conditions:
        if column not in cols: raise ValueError(f"Column '{column}' does not exist in the target table.")
        indexes.append((cols.index(column), column))
    for column, expected_value in conditions:
        idx = cols.index(column)
        rows = [row for row in rows if (row[idx] if idx < len(row) else "") == expected_value]
    if order_by:
        if order_by not in cols: raise ValueError(f"Column '{order_by}' does not exist in the target table.")
        idx = cols.index(order_by)
        values = [(row[idx] if idx < len(row) else "") for row in rows]
        nonempty = [value for value in values if value != ""]
        numeric = bool(nonempty)
        parsed: dict[str, decimal.Decimal] = {}
        if numeric:
            for value in nonempty:
                try: parsed[value] = decimal.Decimal(value)
                except decimal.InvalidOperation:
                    numeric = False
                    break
        if numeric:
            rows = sorted(rows, key=lambda row: (row[idx] == "" if idx < len(row) else True,
                                                decimal.Decimal(0) if idx >= len(row) or row[idx] == "" else parsed[row[idx]]),
                          reverse=False)
            if descending:
                nonempty_rows = [row for row in rows if idx < len(row) and row[idx] != ""]
                empty_rows = [row for row in rows if idx >= len(row) or row[idx] == ""]
                nonempty_rows.reverse()
                rows = nonempty_rows + empty_rows
        else:
            rows = sorted(rows, key=lambda row: (row[idx] if idx < len(row) else "").casefold(), reverse=descending)
    return rows


def select_tables(db: str, names: list[str]) -> None:
    filtered, limit, offset, conditions, order_by, descending = _parse_select_options(names)
    if not filtered:
        raise ValueError('Usage: select_from <table[,table...]> [--where="<column>=<value>"] [--order-by=<column>] [--desc] [--limit=N] [--offset=N]')
    for name in filtered:
        cols, rows, _ = read_table(db, name)
        total = len(rows)
        rows = _apply_select_filters(cols, rows, conditions, order_by, descending)
        matched = len(rows)
        page = rows[offset:offset + limit] if limit is not None else rows[offset:]
        sort_text = f", order by {order_by}{' DESC' if descending else ' ASC'}" if order_by else ""
        print(f"{CYAN}{BOLD}Table: {name} ({len(page)} of {matched} matching record(s), {total} total, offset {offset}{sort_text}){RESET}")
        for row in page:
            print("  " + json.dumps(dict(zip(cols, row)), ensure_ascii=False))


def update_rows(db: str, args: list[str]) -> None:
    if len(args) != 4: raise ValueError('Usage: update <table> <column> "<value>" "<newvalue>"')
    table, col, old, new = args
    old = _core.clean_cell_value(old)
    new = _core.clean_cell_value(new)
    with edit_table(db, table) as (cols, rows, _):
        if col not in cols: raise ValueError(f"Column '{col}' does not exist.")
        idx = cols.index(col)
        count = 0
        for row in rows:
            if row[idx] == old:
                row[idx] = new
                count += 1
    _core.cprint(f"Updated {count} record(s).")


def delete_rows(db: str, args: list[str]) -> None:
    if len(args) != 1: raise ValueError("Usage: delete_from <table>")
    table = args[0]
    with edit_table(db, table) as (cols, rows, _):
        count = len(rows)
        rows.clear()
    _core.cprint(f"All {count} record(s) deleted from table '{table}'.")


def delete_record_rows(db: str, args: list[str]) -> None:
    if len(args) < 2: raise ValueError("Usage: delete_record <table> <column> <value> OR delete_record <table> <record>")
    table = args[0]
    with edit_table(db, table) as (cols, rows, _):
        if len(args) >= 3 and args[1] in cols:
            col, target = args[1], " ".join(args[2:])
            idx = cols.index(col)
            remaining = [row for row in rows if row[idx] != target]
            removed = len(rows) - len(remaining)
            if not removed: raise FileNotFoundError(f"Record not found in column '{col}'.")
        else:
            target = " ".join(args[1:])
            remaining = [row for row in rows if " ".join(row) != target and json.dumps(row, ensure_ascii=False) != target]
            removed = len(rows) - len(remaining)
            if not removed: raise FileNotFoundError(f"Record '{target}' not found.")
        rows[:] = remaining
    _core.cprint(f"{removed} record(s) deleted from table '{table}'.")
