"""Data import and export"""

from __future__ import annotations
from typing import Any
import csv
import datetime as dt
import json
import os
import pathlib
import re
import shutil
import sqlite3
import tempfile
import time
import uuid
import xml.etree.ElementTree as ET
from . import core as _core
from . import dispatch as _dispatch
from . import storage as _storage
from . import webhooks as _webhooks
from .constants import APP_VERSION, CYAN, DB_ROOT, INTERCHANGE_FORMAT, INTERCHANGE_VERSION, MAX_IMPORT_BYTES, MAX_IMPORT_ROWS, RESET, ROOT, YELLOW


# ==========================================================================
# Data import and export
# ==========================================================================

def _portable_value(value: Any) -> str:
    if value is None:
        return ""
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (dict, list, tuple)):
        return json.dumps(value, ensure_ascii=False, separators=(",", ":"))
    if isinstance(value, bytes):
        import base64
        return "base64:" + base64.b64encode(value).decode("ascii")
    return str(value)


def _normalise_import_dataset(name: str, columns: Any, records: Any) -> dict[str, Any]:
    name = _core.valid_name(str(name).strip(), "import table name")
    if not isinstance(records, list):
        raise ValueError(f"Records for table '{name}' must be an array.")
    source_columns: list[str] = []
    if isinstance(columns, list):
        for raw_column in columns:
            column = _core.valid_name(str(raw_column).strip(), "import column name")
            if column in source_columns:
                raise ValueError(f"Duplicate column '{column}' in imported table '{name}'.")
            source_columns.append(column)
    elif columns not in (None, ""):
        raise ValueError(f"Columns for table '{name}' must be an array.")

    raw_records: list[dict[str, Any]] = []
    for index, record in enumerate(records, 1):
        if isinstance(record, dict):
            mapping = {str(key): value for key, value in record.items()}
            for key in mapping:
                column = _core.valid_name(key.strip(), "import column name")
                if column not in source_columns:
                    source_columns.append(column)
        elif isinstance(record, (list, tuple)):
            if not source_columns and record:
                source_columns = [f"column_{i + 1}" for i in range(len(record))]
            if len(record) > len(source_columns):
                raise ValueError(f"Record {index} in table '{name}' has more values than the declared columns.")
            mapping = {source_columns[i]: value for i, value in enumerate(record)}
        elif len(source_columns) == 1:
            mapping = {source_columns[0]: record}
        else:
            raise ValueError(f"Record {index} in table '{name}' must be an object or an array.")
        cleaned: dict[str, str] = {}
        for key, value in mapping.items():
            column = _core.valid_name(str(key).strip(), "import column name")
            cleaned[column] = _core.clean_cell_value(_portable_value(value))
        raw_records.append(cleaned)

    if not source_columns and raw_records:
        source_columns = list(raw_records[0])
    for column in source_columns:
        _core.valid_name(column, "import column name")
    return {"name": name, "columns": source_columns, "records": raw_records}


def _datasets_from_json(data: Any, fallback_name: str) -> list[dict[str, Any]]:
    datasets: list[dict[str, Any]] = []
    if isinstance(data, list):
        return [_normalise_import_dataset(fallback_name, None, data)]
    if not isinstance(data, dict):
        raise ValueError("JSON import must contain an object or an array.")

    tables = data.get("tables")
    if isinstance(tables, list):
        for item in tables:
            if not isinstance(item, dict):
                raise ValueError("Each entry in the JSON 'tables' array must be an object.")
            name = item.get("name") or item.get("table") or item.get("table_name")
            if not name:
                raise ValueError("A table name is missing from the JSON export.")
            columns = item.get("columns")
            records = item.get("records", item.get("rows", item.get("data", [])))
            datasets.append(_normalise_import_dataset(str(name), columns, records))
        return datasets

    if isinstance(tables, dict):
        for name, payload in tables.items():
            if isinstance(payload, dict):
                columns = payload.get("columns")
                records = payload.get("records", payload.get("rows", payload.get("data", [])))
            else:
                columns, records = None, payload
            datasets.append(_normalise_import_dataset(str(name), columns, records))
        return datasets

    record_key = next((key for key in ("records", "rows", "data") if isinstance(data.get(key), list)), None)
    if record_key is not None:
        name = data.get("table") or data.get("table_name") or data.get("name") or fallback_name
        return [_normalise_import_dataset(str(name), data.get("columns"), data[record_key])]

    if data and all(isinstance(value, (list, dict)) for value in data.values()):
        for name, payload in data.items():
            if isinstance(payload, dict) and any(k in payload for k in ("records", "rows", "data")):
                columns = payload.get("columns")
                records = payload.get("records", payload.get("rows", payload.get("data", [])))
            else:
                columns, records = None, payload if isinstance(payload, list) else [payload]
            datasets.append(_normalise_import_dataset(str(name), columns, records))
        return datasets

    return [_normalise_import_dataset(fallback_name, list(data.keys()), [data])]


def _read_csv_dataset(path: pathlib.Path, table_name: str | None = None,
                      declared_columns: list[str] | None = None) -> dict[str, Any]:
    with path.open("r", encoding="utf-8-sig", newline="") as stream:
        sample = stream.read(8192)
        stream.seek(0)
        if declared_columns is None:
            try:
                dialect = csv.Sniffer().sniff(sample, delimiters=",;\t|")
            except csv.Error:
                dialect = csv.excel_tab if path.suffix.lower() == ".tsv" else csv.excel
            reader = csv.DictReader(stream, dialect=dialect)
            if not reader.fieldnames or any(not str(field or "").strip() for field in reader.fieldnames):
                raise ValueError(f"CSV file '{path.name}' must have a non-empty header row.")
            columns = [str(field).strip() for field in reader.fieldnames]
        else:
            columns = [str(column) for column in declared_columns]
            reader = csv.DictReader(stream, fieldnames=columns)
            first = next(reader, None)
            if first and [str(first.get(col, "")) for col in columns] == columns:
                pass
            elif first is not None:
                stream.seek(0)
                reader = csv.DictReader(stream, fieldnames=columns)
        records: list[dict[str, Any]] = []
        for line_no, row in enumerate(reader, 2):
            if None in row:
                raise ValueError(f"CSV file '{path.name}' has extra fields near line {line_no}.")
            records.append({column: row.get(column, "") or "" for column in columns})
            if len(records) > MAX_IMPORT_ROWS:
                raise ValueError(f"CSV file '{path.name}' exceeds the {MAX_IMPORT_ROWS:,}-record import limit.")
    return _normalise_import_dataset(table_name or path.stem, columns, records)


def _split_sql_statements(source: str) -> list[str]:
    statements: list[str] = []
    buffer: list[str] = []
    quote: str | None = None
    line_comment = False
    block_comment = False
    i = 0
    while i < len(source):
        char = source[i]
        nxt = source[i + 1] if i + 1 < len(source) else ""
        if line_comment:
            if char == "\n":
                line_comment = False
                buffer.append("\n")
            i += 1
            continue
        if block_comment:
            if char == "*" and nxt == "/":
                block_comment = False
                buffer.append(" ")
                i += 2
            else:
                i += 1
            continue
        if quote:
            buffer.append(char)
            closing = "]" if quote == "[" else quote
            if char == closing:
                if nxt == closing and quote != "[":
                    buffer.append(nxt)
                    i += 2
                    continue
                quote = None
            i += 1
            continue
        if char == "-" and nxt == "-":
            line_comment = True
            i += 2
            continue
        if char == "/" and nxt == "*":
            block_comment = True
            i += 2
            continue
        if char in ("'", '"', "`", "["):
            quote = char
            buffer.append(char)
            i += 1
            continue
        if char == ";":
            statement = "".join(buffer).strip()
            if statement:
                statements.append(statement)
            buffer.clear()
        else:
            buffer.append(char)
        i += 1
    if quote or block_comment:
        raise ValueError("SQL import contains an unterminated quoted value or comment.")
    trailing = "".join(buffer).strip()
    if trailing:
        raise ValueError("SQL import ends with an incomplete statement (missing semicolon).")
    return statements


def _datasets_from_sql(path: pathlib.Path, source: str) -> list[dict[str, Any]]:
    memory = sqlite3.connect(":memory:")
    started = time.monotonic()
    memory.set_progress_handler(lambda: 1 if time.monotonic() - started > 8 else 0, 1000)
    try:
        accepted = 0
        for statement in _split_sql_statements(source):
            normalised = statement.lstrip()
            upper = normalised.upper()
            if upper.startswith(("BEGIN", "COMMIT", "END", "ROLLBACK")):
                continue
            if re.match(r"^PRAGMA\s+(?:foreign_keys|defer_foreign_keys)\s*=\s*(?:ON|OFF)\s*$", normalised, re.IGNORECASE):
                continue
            if re.match(r"^CREATE\s+(?:UNIQUE\s+)?INDEX\b", normalised, re.IGNORECASE):
                continue
            if re.match(r"^CREATE\s+TABLE\b", normalised, re.IGNORECASE):
                if re.search(r"\bAS\s+SELECT\b", normalised, re.IGNORECASE):
                    raise ValueError("SQL import does not allow CREATE TABLE AS SELECT statements.")
            elif re.match(r"^INSERT\s+(?:OR\s+\w+\s+)?INTO\b", normalised, re.IGNORECASE):
                if re.match(r"^INSERT\s+INTO\s+[\"`\[]?sqlite_", normalised, re.IGNORECASE):
                    continue
            elif re.match(r"^REPLACE\s+INTO\b", normalised, re.IGNORECASE):
                if re.match(r"^REPLACE\s+INTO\s+[\"`\[]?sqlite_", normalised, re.IGNORECASE):
                    continue
            else:
                raise ValueError("SQL import only accepts CREATE TABLE, INSERT, REPLACE and transaction wrapper statements. Other SQL commands are blocked.")
            if len(normalised.encode("utf-8")) > 8 * 1024 * 1024:
                raise ValueError("A SQL statement exceeds the 8 MiB safety limit.")
            try:
                memory.execute(statement)
                accepted += 1
            except sqlite3.Error as exc:
                raise ValueError(f"SQL import could not interpret a statement: {exc}") from exc
        if not accepted:
            raise ValueError("The SQL file contains no supported table or data statements.")
        table_names = [row[0] for row in memory.execute(
            "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
        )]
        datasets = []
        total_rows = 0
        for table_name in table_names:
            escaped = '"' + table_name.replace('"', '""') + '"'
            columns = [row[1] for row in memory.execute(f"PRAGMA table_info({escaped})")]
            result = memory.execute(f"SELECT * FROM {escaped}")
            records = []
            for row in result:
                records.append({columns[i]: row[i] for i in range(len(columns))})
                total_rows += 1
                if total_rows > MAX_IMPORT_ROWS:
                    raise ValueError(f"SQL import exceeds the {MAX_IMPORT_ROWS:,}-record limit.")
            datasets.append(_normalise_import_dataset(table_name, columns, records))
        if not datasets:
            raise ValueError("The SQL file did not produce any importable user tables.")
        return datasets
    finally:
        memory.close()


def _datasets_from_sqlite(path: pathlib.Path) -> list[dict[str, Any]]:
    uri = path.resolve().as_uri() + "?mode=ro"
    connection = sqlite3.connect(uri, uri=True)
    connection.execute("PRAGMA query_only=ON")
    started = time.monotonic()
    connection.set_progress_handler(lambda: 1 if time.monotonic() - started > 8 else 0, 1000)
    try:
        table_names = [row[0] for row in connection.execute(
            "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
        )]
        if not table_names:
            raise ValueError("The SQLite database contains no importable user tables.")
        datasets = []
        total_rows = 0
        for table_name in table_names:
            escaped = '"' + table_name.replace('"', '""') + '"'
            columns = [row[1] for row in connection.execute(f"PRAGMA table_info({escaped})")]
            records = []
            for row in connection.execute(f"SELECT * FROM {escaped}"):
                records.append({columns[i]: row[i] for i in range(len(columns))})
                total_rows += 1
                if total_rows > MAX_IMPORT_ROWS:
                    raise ValueError(f"SQLite import exceeds the {MAX_IMPORT_ROWS:,}-record limit.")
            datasets.append(_normalise_import_dataset(table_name, columns, records))
        return datasets
    except sqlite3.Error as exc:
        raise ValueError(f"Could not read SQLite database '{path.name}': {exc}") from exc
    finally:
        connection.close()


def _datasets_from_xml(path: pathlib.Path, source: str) -> list[dict[str, Any]]:
    try:
        root = ET.fromstring(source)
    except ET.ParseError as exc:
        raise ValueError(f"Invalid XML file '{path.name}': {exc}") from exc
    elements = list(root)
    if not elements:
        elements = [root]
    records: list[dict[str, Any]] = []
    for element in elements:
        mapping: dict[str, Any] = dict(element.attrib)
        for child in list(element):
            mapping[child.tag] = "".join(child.itertext()).strip()
        if not mapping:
            mapping[element.tag] = (element.text or "").strip()
        records.append(mapping)
    return [_normalise_import_dataset(path.stem, None, records)]


def _load_import_file(path: pathlib.Path) -> list[dict[str, Any]]:
    if not path.exists() or not path.is_file():
        raise FileNotFoundError(f"Import file does not exist: {path}")
    size = path.stat().st_size
    if size > MAX_IMPORT_BYTES:
        raise ValueError(f"Import file exceeds the {MAX_IMPORT_BYTES // (1024 * 1024)} MiB size limit.")
    with path.open("rb") as stream:
        signature = stream.read(32)
    if signature.startswith(b"SQLite format 3\x00"):
        return _datasets_from_sqlite(path)
    suffix = path.suffix.lower()
    if suffix in (".csv", ".tsv"):
        return [_read_csv_dataset(path)]
    raw = path.read_text(encoding="utf-8-sig")
    if suffix in (".jsonl", ".ndjson"):
        records = []
        for line_no, line in enumerate(raw.splitlines(), 1):
            if not line.strip():
                continue
            try:
                records.append(json.loads(line))
            except json.JSONDecodeError as exc:
                raise ValueError(f"Invalid JSON Lines record at line {line_no}: {exc}") from exc
            if len(records) > MAX_IMPORT_ROWS:
                raise ValueError(f"JSON Lines import exceeds the {MAX_IMPORT_ROWS:,}-record limit.")
        return [_normalise_import_dataset(path.stem, None, records)]
    if suffix == ".sql":
        return _datasets_from_sql(path, raw)
    if suffix == ".xml" or raw.lstrip().startswith("<?xml"):
        return _datasets_from_xml(path, raw)
    if suffix == ".json" or raw.lstrip().startswith(("{", "[")):
        try:
            return _datasets_from_json(json.loads(raw), path.stem)
        except json.JSONDecodeError as exc:
            raise ValueError(f"Invalid JSON file '{path.name}': {exc}") from exc
    try:
        return [_read_csv_dataset(path)]
    except (UnicodeDecodeError, csv.Error, ValueError) as exc:
        raise ValueError(f"Unsupported import format for '{path.name}'. Use JSON, JSONL/NDJSON, CSV, TSV, XML, SQLite, or a SQLite-compatible SQL dump. {exc}") from exc


def _load_import_directory(folder: pathlib.Path) -> list[dict[str, Any]]:
    manifest_path = folder / "manifest.json"
    if manifest_path.is_file():
        try:
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            raise ValueError(f"Invalid CSV package manifest: {exc}") from exc
        if manifest.get("format") == "custom-db-manager-csv-package":
            datasets = []
            for item in manifest.get("tables", []):
                if not isinstance(item, dict) or not item.get("name") or not item.get("file"):
                    raise ValueError("The CSV package manifest contains an invalid table entry.")
                relative = pathlib.PurePosixPath(str(item["file"]))
                if relative.is_absolute() or ".." in relative.parts:
                    raise ValueError("The CSV package manifest contains an unsafe file path.")
                source = (folder / pathlib.Path(*relative.parts)).resolve()
                if folder.resolve() not in source.parents:
                    raise ValueError("The CSV package references a file outside its package directory.")
                if source.stat().st_size > MAX_IMPORT_BYTES:
                    raise ValueError(f"CSV table '{item['name']}' exceeds the import size limit.")
                datasets.append(_read_csv_dataset(source, str(item["name"]), item.get("columns")))
            return datasets

    allowed = {".json", ".jsonl", ".ndjson", ".csv", ".tsv", ".xml", ".sql", ".sqlite", ".sqlite3", ".db"}
    files = sorted(item for item in folder.iterdir() if item.is_file() and item.suffix.lower() in allowed)
    if not files:
        raise ValueError(f"No supported import files were found in directory: {folder}")
    datasets: list[dict[str, Any]] = []
    for item in files:
        if item.name == "manifest.json":
            continue
        datasets.extend(_load_import_file(item))
    return datasets


def _merge_import_datasets(datasets: list[dict[str, Any]]) -> list[dict[str, Any]]:
    merged: dict[str, dict[str, Any]] = {}
    for dataset in datasets:
        name = _core.valid_name(str(dataset["name"]), "import table name")
        if name not in merged:
            merged[name] = {"name": name, "columns": list(dataset["columns"]), "records": list(dataset["records"])}
            continue
        target = merged[name]
        for column in dataset["columns"]:
            if column not in target["columns"]:
                target["columns"].append(column)
        target["records"].extend(dataset["records"])
    total = sum(len(item["records"]) for item in merged.values())
    if total > MAX_IMPORT_ROWS:
        raise ValueError(f"Import exceeds the {MAX_IMPORT_ROWS:,}-record total limit.")
    if not merged:
        raise ValueError("No importable tables were found in the selected source.")
    for dataset in merged.values():
        for record in dataset["records"]:
            for key, value in record.items():
                _core.valid_name(key, "import column name")
                _core.clean_cell_value(_portable_value(value))
    return list(merged.values())


def import_database(db: str, source: str, dry_run: bool = False) -> None:
    source_path = pathlib.Path(source).expanduser()
    if not dry_run:
        _webhooks.emit_webhook_event(db, "data.import_started", {"source": source_path.name, "dry_run": False})
    try:
        if not source_path.exists():
            raise FileNotFoundError(f"Import path does not exist: {source_path}")
        if source_path.is_dir():
            datasets = _load_import_directory(source_path)
        else:
            datasets = _load_import_file(source_path)
        datasets = _merge_import_datasets(datasets)
    except Exception as exc:
        _webhooks.emit_webhook_event(db, "data.validation_failed", {"source": source_path.name, "error": str(exc)})
        raise
    table_count = 0
    record_count = 0
    regenerated_tables: list[str] = []
    plan = []
    for dataset in datasets:
        folder = DB_ROOT / db / "tables" / dataset["name"]
        exists = folder.is_dir()
        current_columns = []
        current_rows = []
        if exists:
            lock_path = folder / ".table.lock"
            if lock_path.exists():
                with _core.file_lock(lock_path, create_parent=False):
                    current_columns = _storage._read_columns_unlocked(folder)
                    current_rows = _storage._legacy_rows_unlocked(folder, current_columns)
                    manifest = _storage._read_manifest_unlocked(folder)
                    if manifest is not None:
                        current_rows = _storage._load_shard_rows_unlocked(folder, manifest, current_columns)
            else:
                current_columns = _storage._read_columns_unlocked(folder)
                current_rows = _storage._legacy_rows_unlocked(folder, current_columns)
                manifest = _storage._read_manifest_unlocked(folder)
                if manifest is not None:
                    current_rows = _storage._load_shard_rows_unlocked(folder, manifest, current_columns)
        source_columns = list(dataset["columns"])
        if "id" not in source_columns: source_columns.insert(0, "id")
        plan.append({"table": dataset["name"], "records": len(dataset["records"]),
                     "new_table": not exists,
                     "new_columns": [col for col in source_columns if col != "id" and col not in current_columns],
                     "existing_records": len(current_rows)})
    if dry_run:
        print(json.dumps({"status": "valid", "database": db, "source": str(source_path),
                          "table_count": len(plan), "record_count": sum(x["records"] for x in plan),
                          "plan": plan, "writes_performed": False}, ensure_ascii=False, indent=2))
        return
    _core.cprint(f"[IMPORT] Source interpreted successfully: {source_path}", CYAN)
    for dataset in datasets:
        name = dataset["name"]
        d = _core.ensure_db_layout(db)
        folder = d["tables"] / name
        is_new = not folder.is_dir()
        if is_new:
            _storage.table_create(db, [name])
        imported_columns = list(dataset["columns"])
        if "id" not in imported_columns:
            imported_columns.insert(0, "id")
        with _storage.edit_table(db, name) as (columns, rows, _):
            for column in imported_columns:
                if column == "id":
                    continue
                _core.valid_name(column, "import column name")
                if column not in columns:
                    columns.append(column)
                    for existing in rows:
                        existing.append("")

            next_id = max((int(row[0]) for row in rows if row and row[0].isdigit()), default=0) + 1
            source_ids = [str(item.get("id", "")) for item in dataset["records"]]
            preserve_ids = bool(is_new and source_ids and all(value.isdigit() and int(value) > 0 for value in source_ids)
                                and len(set(source_ids)) == len(source_ids))
            if not preserve_ids and dataset["records"]:
                regenerated_tables.append(name)
            next_auto_id = next_id
            for record in dataset["records"]:
                row = [""] * len(columns)
                if preserve_ids:
                    row[0] = str(int(record["id"]))
                else:
                    row[0] = str(next_auto_id)
                    next_auto_id += 1
                for column, value in record.items():
                    if column == "id":
                        continue
                    if column not in columns:
                        raise ValueError(f"Column '{column}' could not be added to table '{name}'.")
                    row[columns.index(column)] = _core.clean_cell_value(_portable_value(value))
                rows.append(row)
            inserted = len(dataset["records"])
        table_count += 1
        record_count += inserted
        _core.cprint(f"[IMPORT] Table '{name}': {inserted:,} record(s) inserted successfully.")
    _core.cprint(f"[IMPORT] SUCCESS: {record_count:,} record(s) imported into {table_count} table(s) in database '{db}'.")
    _core.cprint("[IMPORT] Existing destination records were preserved; imported rows were appended.", YELLOW)
    if regenerated_tables:
        _core.cprint("[IMPORT] Destination IDs were generated for tables: " + ", ".join(regenerated_tables), YELLOW)
    _webhooks.emit_webhook_event(db, "data.imported", {"source": source_path.name, "table_count": table_count, "record_count": record_count})


def _choose_export_directory(db: str) -> pathlib.Path:
    local = _core.dirs(db)["base"] / "exports"
    shared = ROOT / "exports"
    print(f"{CYAN}Choose an export destination:{RESET}")
    print(f"  1. Database folder: {local}")
    print(f"  2. Shared exports folder: {shared}")
    print("  3. Custom directory")
    choice = _dispatch.prompt_value("Destination (1/2/3)", "1")
    if choice == "1":
        target = local
    elif choice == "2":
        target = shared
    elif choice == "3":
        custom = _dispatch.prompt_value("Enter destination directory")
        if not custom:
            raise ValueError("A custom export directory is required.")
        target = pathlib.Path(custom).expanduser()
    else:
        raise ValueError("Choose 1, 2, or 3 for the export destination.")
    target.mkdir(parents=True, exist_ok=True)
    if not target.is_dir():
        raise ValueError(f"Export destination is not a directory: {target}")
    return target.resolve()


def _database_export_payload(db: str) -> dict[str, Any]:
    d = _core.ensure_db_layout(db)
    tables = []
    for folder in sorted((p for p in d["tables"].iterdir() if p.is_dir()), key=lambda p: p.name.casefold()):
        columns, rows, _ = _storage.read_table(db, folder.name)
        records = [{column: (row[index] if index < len(row) else "")
                    for index, column in enumerate(columns)} for row in rows]
        tables.append({"name": folder.name, "columns": columns, "records": records})
    return {
        "format": INTERCHANGE_FORMAT,
        "format_version": INTERCHANGE_VERSION,
        "exporter": "Custom DB Manager",
        "exporter_version": APP_VERSION,
        "database": db,
        "exported_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "encoding": "UTF-8",
        "value_type": "string",
        "tables": tables,
    }


def _export_json(db: str, destination: pathlib.Path, force: bool) -> pathlib.Path | None:
    target = destination / f"{db}.json"
    if target.exists() and not force:
        answer = input(f"Export file '{target}' already exists. Replace it? (yes/no): ").strip().lower()
        if answer != "yes":
            _core.cprint("Export cancelled.", YELLOW)
            return target
    _core.atomic_write_json(target, _database_export_payload(db), 0o600)
    return target


def _export_csv_package(db: str, destination: pathlib.Path, force: bool) -> pathlib.Path | None:
    target = destination / db
    if target.exists() and not force:
        answer = input(f"CSV export folder '{target}' already exists. Replace it? (yes/no): ").strip().lower()
        if answer != "yes":
            _core.cprint("Export cancelled.", YELLOW)
            return None
    if target.exists() and not target.is_dir():
        raise ValueError(f"CSV export target exists and is not a directory: {target}")
    stage = pathlib.Path(tempfile.mkdtemp(prefix=f".{db}.export-", dir=str(destination)))
    previous = None
    try:
        table_dir = stage / "tables"
        table_dir.mkdir(mode=0o700)
        entries = []
        d = _core.ensure_db_layout(db)
        table_folders = sorted((p for p in d["tables"].iterdir() if p.is_dir()), key=lambda p: p.name.casefold())
        for index, folder in enumerate(table_folders, 1):
            columns, rows, _ = _storage.read_table(db, folder.name)
            filename = f"table_{index:04d}.csv"
            csv_path = table_dir / filename
            with csv_path.open("w", encoding="utf-8", newline="") as stream:
                writer = csv.writer(stream, dialect="excel", lineterminator="\n")
                writer.writerow(columns)
                for row in rows:
                    writer.writerow([row[i] if i < len(row) else "" for i in range(len(columns))])
            os.chmod(csv_path, 0o600)
            entries.append({"name": folder.name, "file": f"tables/{filename}", "columns": columns,
                            "record_count": len(rows)})
        manifest = {"format": "custom-db-manager-csv-package", "format_version": INTERCHANGE_VERSION,
                    "database": db, "exporter": "Custom DB Manager", "exporter_version": APP_VERSION,
                    "encoding": "UTF-8", "tables": entries}
        _core.atomic_write_json(stage / "manifest.json", manifest, 0o600)
        if target.exists():
            previous = destination / f".{db}.previous-{uuid.uuid4().hex}"
            target.rename(previous)
        try:
            stage.rename(target)
        except Exception:
            if previous and previous.exists():
                previous.rename(target)
                previous = None
            raise
        if previous and previous.exists():
            shutil.rmtree(previous)
        return target
    finally:
        if stage.exists():
            shutil.rmtree(stage, ignore_errors=True)


def export_database(db: str, args: list[str]) -> None:
    output_format = "json"
    force = False
    destination_arg = None
    index = 0
    while index < len(args):
        item = args[index]
        if item == "--force":
            force = True
        elif item == "--format":
            index += 1
            if index >= len(args):
                raise ValueError("Usage: export [path] [--format json|csv] [--force]")
            output_format = args[index].lower()
        elif item.startswith("--format="):
            output_format = item.split("=", 1)[1].lower()
        elif item.startswith("-"):
            raise ValueError(f"Unknown export option: {item}")
        elif destination_arg is None:
            destination_arg = item
        else:
            raise ValueError("Usage: export [path] [--format json|csv] [--force]")
        index += 1
    if output_format not in ("json", "csv"):
        raise ValueError("Export format must be 'json' or 'csv'.")
    destination = pathlib.Path(destination_arg).expanduser() if destination_arg else _choose_export_directory(db)
    destination.mkdir(parents=True, exist_ok=True)
    if not destination.is_dir():
        raise ValueError(f"Export destination is not a directory: {destination}")
    destination = destination.resolve()
    result = (_export_json(db, destination, force) if output_format == "json"
              else _export_csv_package(db, destination, force))
    if result is not None and result.exists():
        _core.cprint(f"[EXPORT] SUCCESS: database '{db}' exported as {output_format.upper()}.")
        _core.cprint(f"[EXPORT] Output: {result}", CYAN)
        _core.cprint("[EXPORT] API credentials, private keys, runtime files, and backup archives are not included.", YELLOW)
