# Custom DB Manager

**Version 1.0.1 — Single-File Unified Edition**

[![Version](https://img.shields.io/badge/version-1.0.1-informational)](#version-and-distribution) [![Runtime](https://img.shields.io/badge/runtime-Bash%20%2B%20Python-blue)](#requirements) [![Architecture](https://img.shields.io/badge/architecture-single--file-success)](#architecture) [![Import%2FExport](https://img.shields.io/badge/interchange-JSON%20%7C%20CSV%20%7C%20SQLite-orange)](#data-import-and-export)

Custom DB Manager is a local-first data management application distributed as a single executable `.sh` file. It combines an interactive Bash command-line interface, an embedded Python storage and service layer, an optional HTTP/HTTPS API, and automated backup capabilities.

The project is designed for personal, development, laboratory, and controlled professional workflows that need local data ownership and a straightforward administration interface. It does not require an external database daemon or third-party Python package.

> **Product scope:** Custom DB Manager is a local, file-based data manager. It is not a SQL server and does not provide distributed replication, clustering, automatic high availability, a complete identity/role system, or a full relational constraint engine. Evaluate workload, concurrency, recovery, and compliance requirements before using it as part of a critical system.

---

## Table of Contents

- [What's New in v1.0.1](#whats-new-in-v101)
- [Overview](#overview)
- [Key Capabilities](#key-capabilities)
- [Architecture](#architecture)
- [Requirements](#requirements)
- [Installation](#installation)
- [Getting Started](#getting-started)
- [Command Reference](#command-reference)
- [Data Import and Export](#data-import-and-export)
- [Interchange Formats](#interchange-formats)
- [Storage Model](#storage-model)
- [HTTP API](#http-api)
- [Backup and Recovery](#backup-and-recovery)
- [Directory Structure](#directory-structure)
- [Operational Best Practices](#operational-best-practices)
- [Known Limitations](#known-limitations)
- [Security](#security)
- [Version and Distribution](#version-and-distribution)

---

## What's New in v1.0.1

Version 1.0.1 adds a portable data interchange workflow while preserving the existing single-file architecture and storage layout.

- **`import <path>`** imports supported files or an export-package directory into the currently selected database.
- **`export [path] [--format json|csv]`** exports the active database. When no destination is supplied, the CLI asks where the export should be stored.
- **Portable JSON export:** one `<database-name>.json` file contains all tables, ordered columns, record values, and interchange metadata.
- **CSV package export:** one directory named after the database contains one CSV file per table and a `manifest.json` file.
- **Foreign data support:** JSON, JSON Lines/NDJSON, CSV, TSV, row-oriented XML, SQLite database files, and restricted SQLite-compatible SQL data dumps can be imported.
- **Append-safe import:** existing destination records are retained. Missing tables are created, new source columns are added, and imported rows are appended.
- **Identifier handling:** source IDs are preserved when importing into a new table if they are positive, unique numeric values. Otherwise, or when importing into an existing table, destination IDs are generated safely.
- **Import feedback:** the CLI reports the number of tables and records successfully inserted.

No existing API, backup, process-management, sharding, or table-management command is intentionally removed by this release.

---

## Overview

Custom DB Manager manages multiple databases under a `db_manage` directory relative to the working directory from which the application is launched. Each database has its own data, API settings, credentials, backup settings, and command history.

The primary use cases include:

- **Personal data:** structured lists, collections, inventories, and project records.
- **Development and testing:** local application data, prototypes, integration tests, and laboratory datasets.
- **Small professional workflows:** internal catalogues, operational records, and controlled-volume data services.
- **Interoperability:** importing standard data files and exporting complete datasets for processing by other tools.
- **Automation:** command-driven administration, scheduled backups, and optional API integrations.

Suitability depends on data volume, concurrency, data criticality, continuity requirements, and the controls implemented around the host.

## Key Capabilities

### Database and Table Management

- Create, list, select, describe, rename, and remove databases.
- Create, list, inspect, rename, and remove tables.
- Create, list, rename, and remove columns.
- Insert, update, query, search, and delete records.
- Display table data and database structure in the terminal.

### Structured Storage

- Ordered table columns and text-based cell values.
- Numeric, increasing primary identifiers.
- Append-oriented insertion for ordinary record creation.
- JSON Lines (JSONL) record storage split into blocks of 1,000 IDs.
- Storage generations and a manifest, with atomic publication of each table state.
- Optional persistent column index.
- Compatibility logic for the previous line-based table format.

`append-only` describes how a new insert is allocated. It does not make the database an immutable ledger: explicit update and deletion commands remain available.

### Concurrency and Local Consistency

The storage layer combines `threading.RLock` and `fcntl.flock` to coordinate table access between threads and processes on the same host. Writes use temporary files, synchronisation where supported, and atomic replacement of the active manifest.

These mechanisms are intended for a local installation. They are not distributed locks and do not provide multi-host database coordination.

### HTTP API

- Per-database `public` and `secret` API configurations.
- Two distinct API keys required for authentication.
- `Authorization: Bearer` authentication and legacy query-key compatibility.
- Configurable public endpoint permissions.
- Basic in-memory request rate limiting for the public API.
- JSON responses and an HTML status page.

### Backup and Recovery

- Manual and scheduled database backups.
- Optional archive compression.
- Optional OpenSSL encryption.
- Optional SHA-256 integrity verification.
- Optional HMAC-SHA256 manifest signing.
- Configurable retention, including daily and weekly preservation.
- Local backup storage or a validated secondary filesystem.
- Restore workflows that attempt to restart previously active services.

### Data Interchange

- JSON exports containing the complete logical database content.
- CSV packages with one standard CSV file per table.
- Import of common structured data formats from other systems.
- Schema expansion and append operations for existing destination tables.

---

## Architecture

The distribution consists of one Bash file. The Python implementation used by the storage engine, HTTP API, backups, import/export routines, and helper processes is embedded between internal payload markers in that same file. Bash extracts the embedded code when needed; no separate project Python module is required.

| Component | Responsibility |
|---|---|
| Bash CLI | Interactive prompt, command history, banner, and command routing. |
| Embedded Python layer | Data operations, storage, API, backups, import/export, and managed processes. |
| JSONL storage | Table records organised into generations and partitions. |
| Table manifest | Identifies the active generation, partitions, columns, record count, and index. |
| Locks | Coordinate local table operations across threads and processes. |
| HTTP API | Authenticated operations exposed over HTTP or HTTPS. |
| Backup workers | Scheduled backup and retention routines. |
| Interchange layer | Parses supported external formats and produces portable JSON or CSV output. |

API servers and backup workers run as managed background processes in separate sessions/process groups. The CLI records process identity metadata to monitor and terminate its own managed services.

---

## Requirements

### Recommended Environment

- Linux (the primary target for process-management and filesystem routines).
- Bash.
- Python 3.10 or later; Python 3.12 or later is recommended.
- A local filesystem with compatible POSIX permissions, `flock`, atomic replacement, and file synchronisation semantics.

### Optional External Programs

| Program | Use |
|---|---|
| `curl` | `api_request` helper and download instructions. |
| `openssl` | HTTPS certificate generation and optional backup encryption/decryption. |
| `notify-send` | Optional desktop completion notifications. |
| `gnome-terminal`, `konsole`, `xterm`, or `x-terminal-emulator` | Optional backup log viewer terminal. |

The storage engine, API, and interchange parsers use Python's standard library. SQLite import uses the standard-library `sqlite3` module; it does not install or launch a database server.

---

## Installation

Use a persistent working directory. The `db_manage` folder is created relative to the current working directory, so always launch the program from the same directory to access the same databases.

```bash
mkdir -p "$HOME/custom-db-manager"
cd "$HOME/custom-db-manager"

curl -fL \
  'https://raw.githubusercontent.com/afonsoinaciocarreira-cmd/custom-db-manager/refs/tags/v1.0.1/releases/v1.0.1/customdb.sh' \
  -o customdb.sh

chmod 700 customdb.sh
./customdb.sh
```

The versioned URL assumes that the `v1.0.1` tag has been created after the release files are committed to the repository. Until then, use the local release file or the repository branch path.

To launch explicitly through Bash:

```bash
bash customdb.sh
```

### Updating from v1.0.0

1. Exit the CLI and stop managed API/backup processes.
2. Create and verify a backup of each important database.
3. Keep a separate copy of the complete `db_manage` directory.
4. Install the v1.0.1 script in the same working directory.
5. Check file permissions and run the new script.
6. Verify important tables and test a backup restore before returning to normal operations.

The v1.0.1 interchange feature does not require a storage-format migration for existing tables.

---

## Getting Started

### Create and Select a Database

```text
create_database crm
use crm
```

### Create a Table and Columns

```text
create_table contacts
create_column contacts name email company
```

The `id` column is created automatically and is reserved as the primary identifier.

### Insert a Record

```text
insert_into contacts name "Ana Silva" email "ana@example.com" company "Acme Group"
```

Quoted values preserve embedded spaces.

### Query, Search, Update, and Delete

```text
show_tables contacts
select_from contacts
search contacts company "Acme Group"
update contacts company "Acme Group" "Acme Europe"
delete_record contacts email "ana@example.com"
```

To remove every record from a table:

```text
delete_from contacts
```

---

## Command Reference

Enter `help` in the CLI to display the built-in command menu. Commands operating on database data generally require an active database selected through `use <name>`.

### System and Navigation

| Command | Description |
|---|---|
| `help` | Displays the command reference. |
| `clear` | Clears the terminal and redraws the startup banner. |
| `exit` / `quit` | Exits the CLI. |
| `system_process` | Lists application-managed processes. |
| `system_process kill <managed-process-or-pid>` | Terminates an identified managed process; arbitrary system PIDs are not accepted. |
| `system_terminate [--force]` | Stops managed processes and removes/recreates `db_manage`. This is destructive. |
| `import <path>` | Imports a supported data file or a directory containing supported files into the active database. |
| `export [path] [--format json\|csv] [--force]` | Exports the active database. Without a path, the CLI asks for a destination. |

### Databases

| Command | Description |
|---|---|
| `create_database <name>` | Creates a database. |
| `show_databases` | Lists available databases. |
| `use <name>` | Selects the active database. |
| `describe <name>` | Displays metadata and a structural summary. |
| `dump_db` | Displays the active database dump. |
| `rename_database <name> <newname>` | Renames a database. |
| `drop_database <name>` | Removes a database and its files. |

### Tables and Columns

| Command | Description |
|---|---|
| `create_table <name>` | Creates a table with the reserved `id` column. |
| `show_tables` | Lists tables in the active database. |
| `show_tables <table>` | Displays a table's records and columns. |
| `rename_table <name> <newname>` | Renames a table. |
| `drop_table <name>` | Removes a table. |
| `create_column <table> <column> [<column> ...]` | Adds one or more columns. |
| `show_columns <table>` | Lists a table's columns. |
| `rename_column <table> <old> <new>` | Renames a column. |
| `drop_column <table> <column>` | Removes a column; `id` cannot be removed. |

### Record Operations

| Command | Description |
|---|---|
| `insert_into <table> <column> "<value>" [<column> "<value>"]` | Appends a record. |
| `select_from <table>` | Displays records. |
| `search <table> <column> "<value>"` | Searches a column and may use its index. |
| `index <table> <on\|off\|rebuild\|status>` | Manages the optional persistent index. |
| `update <table> <column> "<old>" "<new>"` | Updates matching values. |
| `delete_record <table> <column> <value>` | Deletes matching records. |
| `delete_from <table>` | Deletes all records from a table. |

### API

| Command | Description |
|---|---|
| `api_setup <public\|secret>` | Configures an API and requests two distinct keys. |
| `api_edit <public\|secret>` | Edits the API configuration and keys. |
| `api_start <public\|secret>` | Starts the API server. |
| `api_stop <public\|secret>` | Stops the API server. |
| `api_status <public\|secret>` | Displays API status and parameters. |
| `api_delete <public\|secret>` | Stops and removes an API configuration. |
| `api_permissions` | Lists public API permissions. |
| `api_permissions <perm> <true\|false>` | Enables or disables a public API permission. |
| `api_key list` | Lists registered database keys. |
| `api_key add <key>` | Registers an API key. |
| `api_key remove <key\|secret_key_N>` | Removes an unused key. |
| `api_request <public\|secret> <endpoint>` | Sends a request through a configured API. |

### Backups

| Command | Description |
|---|---|
| `backup [<name>] [--force]` | Creates a backup of the active database. |
| `backups` | Lists available backups. |
| `backup_restore <name> [--force]` | Restores a backup and replaces the active database files. |
| `backup_delete <name> [--force]` | Removes a backup. |
| `backup_schedule <backup\|backup_delete> <true\|false> [<interval>]` | Enables or disables scheduled backup/cleanup. |
| `backup_configs` | Displays backup settings. |
| `backup_configs <key>` | Displays one setting. |
| `backup_configs <key> <value>` | Updates a setting. |

Supported interval examples include `30sec`, `5min`, `1h`, `1d`, and `1w`.

---

## Data Import and Export

Import and export operate on the **currently selected database**. Run `use <database>` before either command.

### Import a File

```text
use crm
import "/home/user/data/contacts.csv"
```

The import command reads and interprets the source before applying records. It recognises the source table structure, validates table/column names and cell values, creates missing tables, adds missing columns to existing tables, and appends the imported records.

### Import a Directory

```text
import "/home/user/exports/customer-data"
```

A directory can contain a Custom DB Manager CSV package or multiple supported files. Files are read in filename order. When several files resolve to the same table name, their columns and records are combined before insertion.

### Export a Database

```text
export
```

When no destination is provided, the CLI presents three choices:

1. **Database-specific folder:** `db_manage/database/<database>/exports/`
2. **Shared export folder:** `db_manage/exports/`
3. **Custom directory:** any directory the current operating-system account can write to

JSON is the default output format:

```text
export --format json
```

The output is named `<database-name>.json`.

For CSV interoperability:

```text
export --format csv
```

The output is a directory named exactly after the database. It contains a `manifest.json` file and one CSV file per table under `tables/`.

A custom directory can be supplied directly:

```text
export "/media/backup/database-exchange" --format json
export "/media/backup/database-exchange" --format csv
```

Use `--force` to replace an existing export without an interactive overwrite prompt:

```text
export "/media/backup/database-exchange" --format json --force
```

### Import Behaviour

- Existing destination records are **not deleted or replaced**.
- New source tables are created automatically.
- New source columns are added to an existing destination table; destination-only columns are retained and are blank in newly imported rows.
- Imported records are appended to the destination table.
- A new table can retain source IDs when all imported IDs are positive, unique numeric values.
- Existing destination tables always allocate new destination IDs to avoid collisions.
- If source IDs are missing, malformed, duplicated, or unsafe to preserve, new IDs are allocated.
- Values are stored as text in the Custom DB Manager engine. `null` becomes an empty cell; booleans become `true` or `false`; nested JSON objects/arrays are stored as compact JSON text; SQLite BLOB values are represented using a `base64:` prefix.
- Cell values containing line breaks or NUL characters are rejected because the current storage model does not permit them.
- Each table is committed through the existing atomic table-generation mechanism. A multi-table import is **not** a single database-wide transaction; keep a backup before a large or critical import.

The CLI prints a success message for each table and a final summary containing imported table and record counts.

---

## Interchange Formats

| Format | Import support | Export support | Notes |
|---|---|---|---|
| JSON (`.json`) | Yes | Yes | Recommended multi-table interchange format. Supports the Custom DB Manager format and common JSON table/record structures. |
| JSON Lines / NDJSON (`.jsonl`, `.ndjson`) | Yes | No | Each non-empty line must contain one JSON record object or array. The filename stem becomes the table name. |
| CSV (`.csv`) | Yes | Yes | CSV input requires a header row. CSV output is generated per table inside a package directory. |
| TSV (`.tsv`) | Yes | No | Tab-separated input with a header row. |
| XML (`.xml`) | Yes | No | Row-oriented XML is interpreted as a set of records using element attributes and child elements. |
| SQLite (`.sqlite`, `.sqlite3`, `.db`) | Yes | No | Existing SQLite files are opened read-only; user tables are imported. |
| SQLite-compatible SQL (`.sql`) | Yes | No | Restricted data dumps using `CREATE TABLE`, `INSERT`, and `REPLACE` statements, transaction wrappers, and limited harmless PRAGMA/index statements. Arbitrary SQL is not executed. |

### Portable JSON Structure

A JSON export uses ordinary UTF-8 JSON. Its top-level metadata identifies the format and version, database name, export timestamp, value representation, and a `tables` array. Each table contains its name, ordered `columns`, and `records` as objects whose properties match the column names.

A simplified example:

```json
{
  "format": "custom-db-manager-interchange",
  "format_version": 1,
  "exporter": "Custom DB Manager",
  "exporter_version": "1.0.1",
  "database": "crm",
  "encoding": "UTF-8",
  "value_type": "string",
  "tables": [
    {
      "name": "contacts",
      "columns": ["id", "name", "email"],
      "records": [
        {"id": "1", "name": "Ana Silva", "email": "ana@example.com"}
      ]
    }
  ]
}
```

The structure is standard JSON and can be read by general-purpose programming languages, ETL tools, document databases, and relational database import pipelines. A receiving system may need a small mapping step to create its own destination schema.

### CSV Package Structure

```text
<database-name>/
├── manifest.json
└── tables/
    ├── table_0001.csv
    ├── table_0002.csv
    └── ...
```

Each CSV has a header row matching the source table columns. The manifest maps each CSV file to its original table name and column list. Other systems can import the individual CSV files without implementing the Custom DB Manager storage engine.

### Compatibility Boundaries

No single format can preserve every database vendor's proprietary features. Import transfers table-shaped data, not a complete database engine definition. It does not recreate vendor-specific indexes, triggers, stored procedures, permissions, views, generated columns, foreign-key enforcement, or application logic. SQL support is intentionally restricted to SQLite-compatible data dumps; MySQL, PostgreSQL, SQL Server, Oracle, and vendor-specific backup archives should first be exported to CSV or JSON, or converted to a supported SQLite-compatible representation.

Excel workbooks, Parquet, compressed archives, and proprietary binary backup formats are not directly imported in this release. Convert those sources to CSV or JSON with the originating application or an established conversion tool first.

---

## Storage Model

### Table Structure

Each table contains:

- `columns`: the ordered table schema;
- `.table.lock`: thread/process synchronisation file;
- `.next_id`: the next identifier to allocate;
- `.index_enabled`: optional index state;
- `.storage/manifest.json`: active-generation manifest;
- `.storage/generations/<generation>/`: JSONL partitions and, when enabled, the index.

### Partitioning

Records are assigned to blocks of **1,000 IDs**. Each partition is a JSON Lines file containing one JSON object per record, including the record ID and ordered row values. The manifest identifies the active generation, partition map, columns, record count, maximum ID, shard size, and optional index file.

A completed generation is published through an atomic manifest update. Older generations are removed after the new manifest has been committed.

### Indexing

When enabled, the index is stored as `index.json` in the active generation and maps column values to record IDs. Use `index <table> on|off|rebuild|status` to manage it.

### Legacy Compatibility

When a table only contains the earlier line-based format, the read layer interprets the old lines and initialises modern storage. Unquoted values containing spaces may be ambiguous in the legacy format. Back up and inspect migrated records before relying on them.

---

## HTTP API

### Configuration

API settings are stored per database and per API type (`public` or `secret`). For example:

```text
use crm
api_setup public
```

The setup assistant requests an API name, protocol (`http` or `https`), listening address, port, debug mode, and two distinct secret keys. Initial values include `localhost` as the listening address and port `8080`; review the configuration before exposing the service.

The API base path is:

```text
http(s)://<address>:<port>/customdb/<api-slug>/
```

### Authentication

The recommended authentication method is:

```http
Authorization: Bearer <key1>/<key2>
```

The compatibility query parameter `?key=<key1>/<key2>` remains available. Prefer the header because URLs can be recorded in shell history, browser history, diagnostics, and proxy logs.

### Request Example

```bash
curl --fail -X POST \
  -H 'Authorization: Bearer KEY_ONE/KEY_TWO' \
  -H 'Content-Type: application/json' \
  -d '{"data":{"name":"Ana Silva","company":"Acme Europe"}}' \
  'http://127.0.0.1:8080/customdb/crm-api/insert_into/contacts/'
```

### Implemented Endpoints

| Endpoint | Function | Public permission |
|---|---|---|
| `/` and `/status` | API status and table list | Authentication only |
| `/dump_db` | Metadata and table/record dump | `dump_db` |
| `/show_tables` | Lists tables | `show_tables` |
| `/select_from/<table>` and `/select/<table>` | Reads a table | `select_from` |
| `/insert_into/<table>` and `/insert/<table>` | Appends a record | `insert_into` |
| `/create_table/<table>` | Creates a table | `create_table` |
| `/drop_table/<table>` | Removes a table | `drop_table` |
| `/delete_from/<table>` | Deletes all records in a table | `delete_from` |
| `/delete_record/<table>/<record>` | Deletes matching records | `delete_record` |

All requests require authentication. `POST` and `PUT` request bodies are limited to 2 MB. The `public` API has an in-memory limit of 10 requests per IP address in a 5-second window.

### Public and Secret APIs

- **`public`:** checks `permissions.cfg`; permissions start as `false` and must be explicitly enabled.
- **`secret`:** bypasses the permission matrix after authentication and must be treated as a privileged interface.

The API does not expose every CLI command. Having a permission key does not create an HTTP endpoint that is not implemented.

---

## Backup and Recovery

Backups archive the active database directory while excluding the backup directory itself, process PID files, logs, and the internal backup encryption/signing keys.

The backup system can use:

- TAR or compressed TAR archives;
- OpenSSL AES-256-CBC with PBKDF2 when encryption is enabled;
- SHA-256 sidecar verification;
- HMAC-SHA256 sidecar signing;
- retention and scheduled cleanup;
- a configured secondary filesystem for archive storage.

Encryption, integrity verification, and signing are optional configuration settings. Review `backup_configs` and configure them according to the sensitivity of the data. The separate encryption and signing keys must be preserved securely; they are not recoverable from the backup archive.

Test restore procedures in an isolated environment before relying on backups for continuity.

---

## Directory Structure

A typical installation has the following layout:

```text
db_manage/
├── database/
│   └── <database>/
│       ├── <database>.db
│       ├── tables/
│       │   └── <table>/
│       │       ├── columns
│       │       ├── .table.lock
│       │       ├── .next_id
│       │       └── .storage/
│       ├── api/
│       │   ├── public/
│       │   └── secret/
│       ├── backups/
│       ├── exports/
│       └── secrets/
├── exports/
└── runtime/
```

The database-local `exports/` folder is the first export destination. The shared `db_manage/exports/` folder is the second destination. Both can be selected at export time; a custom path is also supported.

---

## Operational Best Practices

- Run the program from one persistent working directory.
- Run as a dedicated, unprivileged operating-system account.
- Protect the script and `db_manage` tree from untrusted write access.
- Keep regular backups and test restores.
- Use a separate physical destination for important backups.
- Store API secrets outside version control and use separate keys per database/integration.
- Keep the `secret` API on loopback or a tightly controlled network.
- Prefer HTTPS with a trusted certificate for remote API traffic.
- Export/import using standard JSON or CSV when moving data between unrelated database products.
- Validate table counts and representative records after every migration.
- Do not use shared network storage as a multi-host database without independent filesystem and concurrency testing.

---

## Known Limitations

- Linux is the target environment; the implementation uses Unix/Linux-specific process and locking facilities.
- Storage operations are local and file-based, not distributed.
- Cell values are represented as text; source database types and constraints are not recreated.
- Imported line breaks and NUL characters are rejected by the current cell model.
- Import has a 256 MiB per-file size limit and a 1,000,000-record total limit per import operation.
- SQL import is restricted to SQLite-compatible data statements and is not a general SQL migration engine.
- A multi-table import is not a database-wide transaction.
- The API has a limited endpoint set and does not provide a complete authentication/authorisation platform.
- Backup encryption keys must be preserved independently.
- No automatic high availability, clustering, or multi-host write coordination is provided.

---

## Security

See [`SECURITY.md`](SECURITY.md) for the threat model, import/export security notes, API hardening guidance, backup key handling, and incident response recommendations.

This documentation describes the controls implemented in the v1.0.1 source. It is not an independent security audit, certification, or guarantee of invulnerability.

---

## Version and Distribution

- **Release:** `v1.0.1`
- **Release title:** `Custom DB Manager v1.0.1 — Portable Data Interchange Edition`
- **Release directory:** `releases/v1.0.1/`
- **Main executable:** `customdb.sh`
- **Runtime:** Bash + embedded Python
- **License:** MIT (subject to the repository's `LICENSE` file)

Project repository: <https://github.com/afonsoinaciocarreira-cmd/custom-db-manager>

Versioned source path: <https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/tree/v1.0.1/releases/v1.0.1>

---

**Custom DB Manager — Local control. Portable data. Straightforward administration.**
