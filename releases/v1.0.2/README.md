# Custom DB Manager

**Version 1.0.2 — CLI Automation, API & Webhooks Edition**

[![Version](https://img.shields.io/badge/version-1.0.2-informational)](#version-and-distribution) [![Runtime](https://img.shields.io/badge/runtime-Bash%20%2B%20Python-blue)](#requirements) [![Architecture](https://img.shields.io/badge/architecture-single--file-success)](#architecture) [![API](https://img.shields.io/badge/API-active--database--scoped-orange)](#http-api) [![Webhooks](https://img.shields.io/badge/webhooks-HMAC--SHA256-success)](#webhooks)

Custom DB Manager is a local-first data management application distributed as a single executable `.sh` file. It combines an interactive Bash command-line interface, an embedded Python storage and service layer, an optional HTTP/HTTPS API, automated backup capabilities, portable data interchange, and asynchronous webhooks.

The project is designed for personal, development, laboratory, and controlled professional workflows that need local data ownership and a straightforward administration interface. It does not require an external database daemon or third-party Python package.

> **Product scope:** Custom DB Manager is a local, file-based data manager. It is not a SQL server and does not provide distributed replication, clustering, automatic high availability, a complete identity/role system, or a full relational constraint engine. Evaluate workload, concurrency, recovery, and compliance requirements before using it as part of a critical system.

---

## Table of Contents

- [What's New in v1.0.2](#whats-new-in-v102)
- [Overview](#overview)
- [Key Capabilities](#key-capabilities)
- [Architecture](#architecture)
- [Requirements](#requirements)
- [Installation](#installation)
- [Getting Started](#getting-started)
- [Command Reference](#command-reference)
- [CLI Automation and JSON Output](#cli-automation-and-json-output)
- [Data Import and Export](#data-import-and-export)
- [Interchange Formats](#interchange-formats)
- [Storage Model](#storage-model)
- [HTTP API](#http-api)
- [Webhooks](#webhooks)
- [Backup and Recovery](#backup-and-recovery)
- [Directory Structure](#directory-structure)
- [Operational Best Practices](#operational-best-practices)
- [Known Limitations](#known-limitations)
- [Security](#security)
- [Version and Distribution](#version-and-distribution)

---

## What's New in v1.0.2

Version 1.0.2 expands CLI automation, HTTP API coverage, and event-driven integrations while preserving the single-file distribution and existing command categories.

### CLI and Usability

- **Tab completion:** command names, database names, table names, columns, and webhook names/subcommands can be completed in the interactive Bash prompt.
- **Non-interactive execution:** `--db <name> --exec "<command>"` runs a command without opening the interactive prompt. This is suitable for shell scripts and cron jobs.
- **Machine-readable output:** `--json` is available for `select_from`, `search`, `show_tables`, and `webhook list`.
- **Pagination:** `select_from` accepts `--limit=N` and `--offset=N`.

### Data Engine and Import

- **Import dry-run:** `import <path> --dry-run` parses and validates an import source and reports its table/record plan without applying database changes.
- **Multiline cells:** newline and carriage-return characters are supported in text cell values. NUL characters remain rejected.

### HTTP API

- **Active-database command endpoints:** the API exposes the supported remaining CLI operations against the database for which that API server was configured.
- **Strict database scope:** database switching and cross-database management commands are deliberately not exposed. The `describe` and `dump_db` API routes always operate on the API's own database, regardless of path or request arguments.
- **Pagination:** `/select_from/<table>` and `/select/<table>` accept optional `limit` and `offset` query parameters.
- **Health endpoint:** `/health` returns only `status`, `uptime_seconds`, and `version`; it does not require API credentials.
- **Safer authentication defaults:** `AllowQueryKey=false` is the default. Use `Authorization: Bearer` unless query-key compatibility is explicitly enabled.
- **Public read-only mode:** `ReadOnly=true` prevents write operations through the public API, even when individual write permissions are enabled.

### Webhooks

- **Asynchronous delivery:** webhook notifications are dispatched independently of the command that generated the event.
- **Event coverage:** database, table, column, index, record, import/export, backup, API, webhook, and managed-process events are available.
- **Filtering:** subscriptions can target one event, a group wildcard such as `record.*`, all events using `*`, or an event for one table such as `record.inserted:contacts`.
- **HMAC-SHA256:** optional signing secrets add a verifiable signature to each delivery.
- **Delivery history:** `webhooks.log` stores delivery status, response code, latency, error, and delivery ID.
- **Bounded retries:** each webhook can retry up to three times after HTTP 5xx responses or timeouts.

No existing command category is renamed or removed in this release.

---

## Overview

Custom DB Manager manages multiple databases under a `db_manage` directory relative to the working directory from which the application is launched. Each database has its own data, API settings, credentials, backup settings, webhook configuration, and command history.

The primary use cases include:

- **Personal data:** structured lists, collections, inventories, and project records.
- **Development and testing:** local application data, prototypes, integration tests, and laboratory datasets.
- **Small professional workflows:** internal catalogues, operational records, and controlled-volume data services.
- **Interoperability:** importing standard data files and exporting complete datasets for processing by other tools.
- **Automation:** non-interactive CLI commands, scheduled backups, API integrations, and webhook notifications.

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
- Multiline UTF-8 text values stored as escaped JSON strings in JSONL records.

`append-only` describes how a new insert is allocated. It does not make the database an immutable ledger: explicit update and deletion commands remain available.

### Concurrency and Local Consistency

The storage layer combines `threading.RLock` and `fcntl.flock` to coordinate table access between threads and processes on the same host. Writes use temporary files, synchronisation where supported, and atomic replacement of the active manifest.

These mechanisms are intended for a local installation. They are not distributed locks and do not provide multi-host database coordination.

### HTTP API

- Per-database `public` and `secret` API configurations.
- Two distinct API keys required for authenticated API requests.
- `Authorization: Bearer` authentication; query-key authentication is opt-in.
- Configurable public endpoint permissions and public read-only mode.
- Active-database-only command endpoints.
- Basic in-memory request rate limiting for the public API.
- JSON responses, an HTML status page, and a minimal health endpoint.

### Webhooks

- Per-database webhook registrations and signing secrets.
- Event, group-wildcard, global-wildcard, and table-specific subscriptions.
- HMAC-SHA256 payload signatures.
- Asynchronous delivery with configurable timeout and retries.
- Per-database delivery log and status inspection.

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
- Pre-import validation through `--dry-run`.

---

## Architecture

The distribution consists of one Bash file. The Python implementation used by the storage engine, HTTP API, backups, import/export routines, webhook delivery workers, and helper processes is embedded between internal payload markers in that same file. Bash extracts the embedded code when needed; no separate project Python module is required.

| Component | Responsibility |
|---|---|
| Bash CLI | Interactive prompt, command history, banner, completion, and command routing. |
| Embedded Python layer | Data operations, storage, API, backups, import/export, webhooks, and managed processes. |
| JSONL storage | Table records organised into generations and partitions. |
| Table manifest | Identifies the active generation, partitions, columns, record count, and index. |
| Locks | Coordinate local table operations across threads and processes. |
| HTTP API | Authenticated operations exposed over HTTP or HTTPS. |
| Backup workers | Scheduled backup and retention routines. |
| Webhook workers | Asynchronous event delivery and delivery logging. |
| Interchange layer | Parses supported external formats and produces portable JSON or CSV output. |

API servers, backup workers, and webhook deliveries run as managed background processes in separate sessions/process groups where applicable. The CLI records process identity metadata for the services it manages.

---

## Requirements

### Recommended Environment

- Linux (the primary target for process-management and filesystem routines).
- Bash with Readline support for interactive tab completion.
- Python 3.10 or later; Python 3.12 or later is recommended.
- A local filesystem with compatible POSIX permissions, `flock`, atomic replacement, and file synchronisation semantics.

### Optional External Programs

| Program | Use |
|---|---|
| `curl` | `api_request` helper and download instructions. |
| `openssl` | HTTPS certificate generation and optional backup encryption/decryption. |
| `notify-send` | Optional desktop completion notifications. |
| `gnome-terminal`, `konsole`, `xterm`, or `x-terminal-emulator` | Optional backup log viewer terminal. |

The storage engine, API, webhook client, and interchange parsers use Python's standard library. SQLite import uses the standard-library `sqlite3` module; it does not install or launch a database server.

---

## Installation

Use a persistent working directory. The `db_manage` folder is created relative to the current working directory, so always launch the program from the same directory to access the same databases.

```bash
mkdir -p "$HOME/custom-db-manager"
cd "$HOME/custom-db-manager"

curl -fL \
  'https://raw.githubusercontent.com/afonsoinaciocarreira-cmd/custom-db-manager/refs/tags/v1.0.2/releases/v1.0.2/customdb.sh' \
  -o customdb.sh

chmod 700 customdb.sh
./customdb.sh
```

The versioned URL assumes that the `v1.0.2` tag has been created after the release files are committed to the repository. Until then, use the local release file or the repository branch path.

To launch explicitly through Bash:

```bash
bash customdb.sh
```

### Updating from v1.0.1

1. Exit the CLI and stop managed API/backup processes.
2. Create and verify a backup of each important database.
3. Keep a separate copy of the complete `db_manage` directory.
4. Install the v1.0.2 script in the same working directory.
5. Check file permissions and run the new script.
6. Review API defaults and permissions, then validate important tables and test a backup restore.

The v1.0.2 release preserves the existing table storage format. Existing databases do not need to be recreated. The first run creates the per-database webhook configuration files and adds newly recognised API permission keys with a disabled (`false`) default where they are missing.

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

Quoted values preserve embedded spaces and can include line breaks when entered through a shell-safe command string.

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
| `import <path> [--dry-run]` | Imports a supported data file or validates the import plan without writing. |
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
| `select_from <table> [--limit=N] [--offset=N]` | Displays records, optionally paginated. |
| `search <table> <column> "<value>"` | Searches a column and may use its index. |
| `index <table> <on\|off\|rebuild\|status>` | Manages the optional persistent index. |
| `update <table> <column> "<old>" "<new>"` | Updates matching values. |
| `delete_record <table> <column> <value>` | Deletes matching records. |
| `delete_from <table>` | Deletes all records from a table. |

### API

| Command | Description |
|---|---|
| `api_setup <public\|secret>` | Configures an API and requests two distinct keys, query-key policy, and public read-only policy. |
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
| `api_request <public\|secret> <endpoint>` | Sends a request through a configured API. Query-key authentication is not used by the helper. |

### Webhooks

| Command | Description |
|---|---|
| `webhook list` | Lists webhooks registered in the active database. |
| `webhook add <name> <url> [events]` | Registers a webhook; use `*` to subscribe to all events. An optional secret ID and `--retries=N` can also be supplied. |
| `webhook remove <name>` | Removes a registered webhook. |
| `webhook config <name> [key] [value]` | Displays or changes a webhook setting. |
| `webhook_setup [<name> <url> [events] [secret] [--retries=N]]` | Creates a webhook interactively or with arguments. |
| `webhook_status <name>` | Displays configuration and recent delivery history. |
| `webhook_start <name>` | Activates a webhook. |
| `webhook_stop <name>` | Pauses a webhook. |
| `webhook_delete <name>` | Deletes a webhook. |
| `webhook_configs <name> [key] [value]` | Shows or updates configuration; `webhook_config` is an alias. |
| `webhook_test <name>` | Queues a `webhook.ping` delivery to the selected webhook. |
| `webhook_edit <name>` | Opens the interactive editor; with key/value arguments it updates one setting. |
| `webhook_events <event> <true\|false>` | Enables or disables an event or wildcard group. |
| `webhook_secret list` | Lists registered secret identifiers without displaying secret values. |
| `webhook_secret add <secret>` | Registers a signing secret and returns its identifier. |
| `webhook_secret remove <secret\|webhook_secret_N>` | Removes an unused signing secret. |

Webhook configuration keys are `url`, `events`, `active`, `secret`, `retries`, and `timeout`. Retry attempts must be between 0 and 3. Timeout must be between 1 and 30 seconds.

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

## CLI Automation and JSON Output

### Non-Interactive Mode

The shell entry point accepts `--db` and `--exec` so commands can be launched directly from scripts and schedulers.

```bash
./customdb.sh --db crm --exec "backup"
./customdb.sh --db crm --exec "select_from contacts --limit=50 --offset=0" --json
./customdb.sh --db crm --exec "webhook list" --json
```

The selected database must already exist. The supplied command is executed in that database context; the application does not enter the interactive prompt. Do not pass untrusted shell fragments as command text.

### JSON Read Output

The `--json` flag supports these read commands:

```bash
./customdb.sh --db crm --exec "select_from contacts --limit=25 --offset=50" --json
./customdb.sh --db crm --exec 'search contacts company "Acme Group"' --json
./customdb.sh --db crm --exec "show_tables" --json
./customdb.sh --db crm --exec "webhook list" --json
```

JSON results include a `status` field and the relevant database/table/records or webhook data. For `select_from`, `total`, `limit`, and `offset` describe the result window. Unsupported commands do not silently return terminal text as JSON; they return a JSON error.

The same `--json` output can be requested in the interactive CLI by adding `--json` to the supported read command.

### Tab Completion

Press Tab in the interactive CLI to complete command names, database names, tables, columns, and relevant webhook names or subcommands. Completion depends on Bash Readline and the current working directory.

---

## Data Import and Export

Import and export operate on the **currently selected database**. Run `use <database>` before either command.

### Import a File

```text
use crm
import "/home/user/data/contacts.csv"
```

The import command reads and interprets the source before applying records. It recognises the source table structure, validates table/column names and cell values, creates missing tables, adds missing columns to existing tables, and appends the imported records.

### Validate Before Import

```text
import "/home/user/data/contacts.csv" --dry-run
```

Dry-run reports the validated table and record plan and confirms that no database writes were performed. It does not reserve IDs, create tables, add columns, or alter existing rows. Run the normal `import` command separately to apply the plan. A dry-run does not lock the database against changes made by another process after validation.

### Import a Directory

```text
import "/home/user/exports/customer-data"
```

A directory can contain supported files or a Custom DB Manager CSV export package. The importer skips package manifest files when processing ordinary data files and merges compatible datasets with the same table name.

### Append Behaviour

- Existing destination records are retained.
- Missing destination tables are created.
- New source columns are added to the destination schema.
- Imported records are appended.
- Source IDs are retained only when importing to a new table and when every supplied ID is a unique positive integer. Otherwise, destination IDs are generated.
- Each table write uses the table's locking and generation-publication mechanism.

A multi-table import is not a database-wide transaction. A failure during a later table write may occur after earlier tables have already been committed. Create and verify a backup before importing important datasets.

### Export

```text
export
export "/home/user/exports/crm.json" --format json --force
export "/home/user/exports/crm-csv" --format csv --force
```

JSON export creates a portable UTF-8 document. CSV export creates a directory containing a manifest and one CSV file per table. If no destination is supplied, the CLI presents destination choices.

---

## Interchange Formats

| Format | Import | Export | Notes |
|---|---:|---:|---|
| JSON (`.json`) | Yes | Yes | Portable database package or table-shaped JSON. |
| JSON Lines (`.jsonl`, `.ndjson`) | Yes | No | One JSON record per line. |
| CSV (`.csv`) | Yes | Yes | CSV input requires a header row. CSV output is generated per table inside a package directory. |
| TSV (`.tsv`) | Yes | No | Tab-separated input with a header row. |
| XML (`.xml`) | Yes | No | Row-oriented XML is interpreted as a set of records using element attributes and child elements. |
| SQLite (`.sqlite`, `.sqlite3`, `.db`) | Yes | No | Existing SQLite files are opened read-only; user tables are imported. |
| SQLite-compatible SQL (`.sql`) | Yes | No | Restricted data dumps using supported table-creation and insertion statements. Arbitrary SQL is not executed. |

### Portable JSON Structure

A JSON export uses ordinary UTF-8 JSON. Its top-level metadata identifies the format and version, database name, export timestamp, value representation, and a `tables` array. Each table contains its name, ordered `columns`, and `records` as objects whose properties match the column names.

A simplified example:

```json
{
  "format": "custom-db-manager-interchange",
  "format_version": 1,
  "exporter": "Custom DB Manager",
  "exporter_version": "1.0.2",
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

No single format can preserve every database vendor's proprietary features. Import transfers table-shaped data, not a complete database engine definition. It does not recreate vendor-specific indexes, triggers, stored procedures, permissions, views, generated columns, foreign-key enforcement, or application logic.

SQL support is intentionally restricted to SQLite-compatible data dumps; MySQL, PostgreSQL, SQL Server, Oracle, and vendor-specific backup archives should first be exported to CSV or JSON, or converted to a supported SQLite-compatible representation.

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

### Multiline Cell Values

Cell values are stored as strings inside JSONL records. Newline and carriage-return characters are escaped by JSON serialization and restored when records are read. NUL characters are rejected. CSV import follows CSV quoting rules, so a quoted field may span physical lines.

### Indexing

When enabled, the index is stored as `index.json` in the active generation and maps column values to record IDs. Use `index <table> on|off|rebuild|status` to manage it.

### Legacy Compatibility

When a table only contains the earlier line-based format, the read layer interprets the old lines and initialises modern storage. Unquoted values containing spaces may be ambiguous in the legacy format. Back up and inspect migrated records before relying on them.

---

## HTTP API

### Configure an API

Select the active database, then configure the public or secret API:

```text
use crm
api_setup public
```

The setup flow requests an API name, protocol, listening address and port, debug setting, two distinct API keys, and the authentication settings. `AllowQueryKey` defaults to `false`. For the public API, `ReadOnly` defaults to `false` and can be enabled independently of permissions.

The API base path uses the configured API name, for example:

```text
http://127.0.0.1:8080/customdb/api/
```

### Authentication

Authenticated endpoints require both configured API keys. The recommended format is:

```http
Authorization: Bearer <key1>/<key2>
```

The compatibility query parameter `?key=<key1>/<key2>` is rejected unless `AllowQueryKey=true` is explicitly configured. Prefer the header to avoid credentials appearing in URLs, browser history, shell history, or intermediary logs.

`/health` is intentionally unauthenticated and returns only the health status, process uptime, and software version.

### API Types and Permissions

- **`public`:** endpoint permissions are controlled by `permissions.cfg`; known permissions are disabled by default. `ReadOnly=true` blocks write operations even when a write permission is enabled.
- **`secret`:** authenticated requests bypass the public permission matrix. Treat this API as a privileged administrative interface. Public read-only mode does not restrict the secret API.

Public permission keys can be listed or modified with `api_permissions`. Enable only the operations required by an integration.

### Endpoint Reference

All paths below are relative to the configured API base path.

| Endpoint | Methods | Purpose |
|---|---|---|
| `/health` | `GET` | Unauthenticated status, uptime, and version only. |
| `/` and `/status` | `GET` | API status and active database table list. `/` can return the HTML status page. |
| `/dump_db` | `GET` | Metadata and structural dump for the API's database only. |
| `/describe` | `GET` | Metadata summary for the API's database only. |
| `/show_tables` | `GET` | Lists tables in the API's database. |
| `/show_tables/<table>` | `GET` | Displays one table. |
| `/show_columns/<table>` | `GET` | Lists columns for one table. |
| `/select_from/<table>` and `/select/<table>` | `GET` | Reads records; supports `limit` and `offset`. |
| `/search/<table>` | `GET` | Searches using `column` and `value` query parameters. |
| `/insert_into/<table>` and `/insert/<table>` | `POST` | Appends a record supplied in the JSON request body. |
| `/create_table/<table>` | `POST` | Creates a table. |
| `/drop_table/<table>` | `POST` or `DELETE` | Removes a table. |
| `/rename_table/<table>/<newname>` | `POST` | Renames a table. |
| `/create_column/<table>/<column>` | `POST` | Adds a column. |
| `/drop_column/<table>/<column>` | `POST` | Removes a column. |
| `/rename_column/<table>/<old>/<new>` | `POST` | Renames a column. |
| `/update/<table>` | `POST` | Updates matching values using `column`, `old`, and `new`. |
| `/delete_from/<table>` | `POST` or `DELETE` | Removes all records from a table. |
| `/delete_record/<table>/<column>/<value>` | `POST` or `DELETE` | Deletes records matching a column value. |
| `/index/<table>/<on\|off\|rebuild\|status>` | `GET` or `POST` | Manages or inspects a table index. |
| `/import` | `POST` | Imports a supplied file path; `dry_run=true` validates without writing. |
| `/export` | `POST` | Exports the API's database to a supplied destination. |
| `/backup` | `POST` | Creates a backup of the API's database. |
| `/backups` | `GET` | Lists available backups. |
| `/backup_restore/<name>` | `POST` | Restores a backup. The request must explicitly set `force=true` or include `--force` in `args`; HTTP cannot answer an interactive confirmation. |
| `/backup_delete/<name>` | `POST` or `DELETE` | Deletes a backup. The request must explicitly set `force=true` or include `--force` in `args`. |
| `/backup_schedule` | `GET` or `POST` | Lists schedules with no arguments, or updates a schedule with `function`, `enabled`, and optional `interval`. |
| `/backup_configs` | `GET` or `POST` | Lists/reads backup settings or updates a key with `key` and `value`. |
| `/api_status/<public\|secret>` | `GET` | Displays this database's API status. |
| `/api_setup`, `/api_edit` | `POST` | Configure an API using the documented structured fields, including both keys. |
| `/api_start`, `/api_stop`, `/api_delete` | `POST` | Starts, stops, or removes this database's API configuration. |
| `/api_permissions` | `GET` or `POST` | Lists public permissions or updates one permission. |
| `/api_key` | `GET` or `POST` | Lists, adds, or removes keys registered for this database. |
| `/webhook`, `/webhook_list` | `GET` | Lists webhooks in the active database. |
| `/webhook_setup` | `POST` | Registers a webhook using `name`, `url`, optional `events`, `secret`, and `retries`. |
| `/webhook_status/<name>`, `/webhook_configs/<name>` | `GET` | Displays a webhook's status or configuration. |
| `/webhook_start/<name>`, `/webhook_stop/<name>`, `/webhook_delete/<name>` | `POST` | Activates, pauses, or deletes a webhook. |
| `/webhook_config/<name>/<key>/<value>` | `GET` or `POST` | Reads or updates a setting. |
| `/webhook_edit/<name>/<key>/<value>` | `POST` | Updates one setting without an interactive prompt. |
| `/webhook_test/<name>` | `POST` | Queues a `webhook.ping` delivery. |
| `/webhook_events/<event>/<true\|false>` | `POST` | Enables or disables an event selector. |
| `/webhook_secret` | `GET` or `POST` | Lists, adds, or removes signing secrets. |
| `/system_process` | `GET` or `POST` | Lists or stops managed processes belonging to this database only. |

For command-style endpoints, request parameters can be supplied in the path, query string, or a JSON body. When using a JSON body, `args` may be a string or an array of command arguments. Responses are JSON and include the active database, endpoint, method, status, and command output or result. Read operations use `GET`; write operations require `POST`, `PUT`, or `DELETE`. Public API permissions remain disabled by default and must be explicitly enabled with `api_permissions`.

### Pagination

```http
GET /customdb/api/select_from/contacts?limit=50&offset=100
Authorization: Bearer <key1>/<key2>
```

The response contains `records`, `total`, `limit`, and `offset`. `total` is the number of records matching the query before the requested page is applied.

### Active-Database Isolation

Each API process is tied to the database selected when it is configured. API endpoints do not expose `use`, `create_database`, `drop_database`, `rename_database`, or `show_databases`. The API also blocks `system_terminate` and the `api_request` forwarding command.

`describe` and `dump_db` ignore target database names supplied in a path or request body and always return information for the API's own database. The API version of `system_process` is similarly limited to that database's managed processes. This restriction is intentional and is separate from the broader interactive CLI, where database administration remains available.

### Request Limits

- The public API applies an in-memory limit of 10 requests per client IP within 5 seconds.
- POST and PUT request bodies are limited to 2 MiB.
- The public API permission matrix defaults to disabled for known endpoints.
- Public `ReadOnly=true` rejects operations classified as writes; it does not disable read endpoints.

---

## Webhooks

### Register a Destination

Webhooks are stored independently for each database. Select the database before creating or managing destinations.

```text
use crm
webhook_secret add "a-long-random-secret-with-at-least-16-characters"
webhook add contact_sink https://example.net/hooks/customdb record.inserted:contacts webhook_secret_1 --retries=2
webhook_status contact_sink
```

The `webhook_secret add` command returns an identifier such as `webhook_secret_1`. Configure the webhook with that identifier; the secret value itself is not printed in normal status output. A signing secret must contain at least 16 characters.

The command `webhook config <name> [key] [value]` follows the same inspect-or-update pattern as `backup_configs`. The plural command `webhook_configs <name> [key] [value]` and the alias `webhook_config` are also available. Over HTTP, `webhook_edit` is non-interactive and therefore requires a `name`, `key`, and `value`; the CLI-only interactive editor is not invoked by an API request.

### Webhook Configuration

Supported keys:

| Key | Meaning |
|---|---|
| `url` | HTTP or HTTPS destination URL. |
| `events` | Comma-separated event names, event groups, or `*`. Table filters can be used. |
| `active` | `true` or `false`. |
| `secret` | Registered secret identifier, or an empty value to disable signing. |
| `retries` | Number of retry attempts, from 0 to 3. |
| `timeout` | Per-attempt timeout, from 1 to 30 seconds. |

`webhook_start` and `webhook_stop` activate or pause a destination. `webhook_test <name>` queues a `webhook.ping` event for that destination. `webhook_status <name>` reports its configuration and recent delivery history.

### Event Filtering

The subscription selector can be:

- an exact event, such as `record.inserted`;
- a group wildcard, such as `record.*` or `backup.*`;
- `*` to match all events;
- a table-filtered event, such as `record.inserted:contacts`.

Table filters apply to events that carry a `table` value. You can enable or disable individual events or wildcard groups with `webhook_events <event> <true|false>`.

### Supported Events

The event catalogue maps to operations in the application:

| Group | Events |
|---|---|
| Databases (`database.*`) | `database.created`, `database.selected`, `database.renamed`, `database.dropped`, `database.dumped` |
| Tables (`table.*`) | `table.created`, `table.renamed`, `table.dropped`, `table.truncated` |
| Columns (`column.*`) | `column.created`, `column.renamed`, `column.dropped` |
| Indexes (`index.*`) | `index.enabled`, `index.disabled`, `index.rebuilt` |
| Records (`record.*`) | `record.inserted`, `record.queried`, `record.searched`, `record.updated`, `record.deleted` |
| Data exchange (`data.*`) | `data.import_started`, `data.imported`, `data.import_failed`, `data.exported`, `data.export_failed` |
| Backups (`backup.*`) | `backup.created`, `backup.failed`, `backup.restored`, `backup.restore_failed`, `backup.deleted`, `backup.schedule_updated`, `backup.config_updated` |
| HTTP API (`api.*`) | `api.configured`, `api.updated`, `api.started`, `api.stopped`, `api.deleted`, `api.permissions_updated`, `api.key_added`, `api.key_removed`, `api.auth_failed`, `api.rate_limited` |
| Webhooks (`webhook.*`) | `webhook.ping`, `webhook.added`, `webhook.updated`, `webhook.removed`, `webhook.secret_added`, `webhook.secret_removed` |
| System (`system.*`) | `system.process_killed`, `system.terminated` |

### Payload and Signature

Each delivery is a JSON `POST` containing the event name, database, UTC timestamp, software version, and event data. The request includes:

- `X-CustomDB-Event`: event name;
- `X-CustomDB-Delivery`: unique delivery identifier;
- `X-CustomDB-Signature`: `sha256=<hex-digest>` when a signing secret is configured.

The signature is HMAC-SHA256 over the exact UTF-8 JSON request body. The receiver should calculate the HMAC over the raw body bytes and compare it using a constant-time comparison. When no secret is configured, the signature header is empty.

### Delivery and Logs

Delivery runs in a separate process so the originating CLI/API operation does not wait for the remote endpoint. The worker retries HTTP 5xx responses and connection/timeouts according to the configured count; ordinary HTTP 4xx responses are not retried. Delivery records are appended to:

```text
db_manage/database/<database>/webhooks.log
```

Each log record includes the webhook name, event, final HTTP status code, latency in milliseconds, error text, time, and delivery ID. Delivery attempts are bounded; this release does not provide a durable message queue, guaranteed delivery, automatic dead-letter processing, or deduplication at the receiver. Use the delivery ID to implement idempotency when necessary.

---

## Backup and Recovery

Backups are stored per database, or under a configured secondary filesystem. The backup system can optionally compress archives, encrypt them with OpenSSL, generate SHA-256 sidecars, and sign archive digests with HMAC-SHA256.

Before enabling automated retention or encryption:

1. Create a test backup.
2. Verify the archive and any configured checksum/signature.
3. Restore it into a controlled environment.
4. Keep independent protected copies of encryption and signing keys.
5. Confirm that the secondary storage path remains mounted and writable.

A backup that cannot be decrypted because its only encryption key was lost is not recoverable. A successful archive creation is not a substitute for a tested restore procedure.

---

## Directory Structure

```text
working-directory/
└── db_manage/
    ├── database/
    │   └── <database>/
    │       ├── <database>.db
    │       ├── tables/
    │       ├── api/
    │       │   ├── public/
    │       │   └── secret/
    │       ├── secrets/
    │       │   ├── database.cfg
    │       │   ├── backup_configs.cfg
    │       │   ├── backup_schedule.cfg
    │       │   ├── webhooks.json
    │       │   ├── webhook_secrets.json
    │       │   └── webhook_events.json
    │       ├── backups/
    │       ├── exports/
    │       ├── webhooks.log
    │       └── .cli_history
    ├── runtime/
    └── exports/
```

The exact contents vary with configured services. The `secrets` directory contains API key records, backup keys, and webhook signing secrets; keep it private.

---

## Operational Best Practices

- Run the application from a stable working directory.
- Restrict access to the script and the complete `db_manage` tree.
- Use a dedicated operating-system account for production-like workloads.
- Keep the secret API bound to localhost unless a protected administrative network is required.
- Enable only the public API permissions needed by the integration.
- Keep `AllowQueryKey=false` and use the Authorization header.
- Enable `ReadOnly=true` on a public API that should serve reads only.
- Prefer HTTPS for remote API and webhook traffic.
- Use HMAC signing secrets for webhook destinations that need message authenticity.
- Back up webhook configuration and secrets as part of the database configuration lifecycle.
- Keep independent copies of backup encryption/signing keys.
- Perform restore tests and review retention settings.
- Use `--dry-run` before importing important files; make a backup before applying multi-table imports.
- Check webhook delivery history and make receivers idempotent using the delivery ID.

---

## Known Limitations

- Linux is the primary target; process management uses Linux/Unix-specific facilities.
- Bash Readline completion requires an interactive Readline-enabled terminal.
- The storage engine is file-based and does not implement relational foreign keys, query planning, or a full SQL language.
- Locks coordinate local processes on compatible filesystems; they are not distributed locks.
- Multi-table imports are not a single database-wide transaction.
- The HTTP API is intended for controlled integrations, not as a hardened public Internet database service.
- The `secret` API bypasses public permissions and public read-only mode after authentication.
- The health endpoint is deliberately public and returns only three operational fields.
- Webhook delivery is asynchronous and best-effort. There is no persistent queue, guaranteed delivery, or receiver-side deduplication.
- Webhook URLs are user-configured outbound destinations; deployments must assess destination trust and network access.
- A per-database webhook can observe that database's operations. Events emitted when a database is first created cannot be received by a webhook that did not yet exist in that database.
- Import supports the documented interchange formats; it does not recreate vendor-specific database objects or binary backups.

---

## Security

See [`SECURITY.md`](SECURITY.md) for the security policy, authentication model, file-permission guidance, webhook signing considerations, and operational recommendations. Security depends on the host, filesystem, network exposure, and the trustworthiness of imported files and webhook destinations.

## Version and Distribution

- **Application version:** `1.0.2`
- **Release title:** `Custom DB Manager v1.0.2 — CLI Automation, API & Webhooks Edition`
- **Release tag:** `v1.0.2`
- **Distribution:** one executable Bash file with embedded Python source.
- **Release directory:** `releases/v1.0.2/`
- **Files:** `customdb.sh`, `README.md`, and `SECURITY.md`.

The release tag should point to the commit containing the complete `releases/v1.0.2/` directory. The versioned installation command above becomes available after that tag is published.
