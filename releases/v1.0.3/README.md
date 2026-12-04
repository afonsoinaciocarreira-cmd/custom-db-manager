# Custom DB Manager

**Version 1.0.3 — Remote Connections, CLI Reliability & Auditable Webhooks Edition**

[![Version](https://img.shields.io/badge/version-1.0.3-blue.svg)](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/releases/tag/v1.0.3)
[![Runtime](https://img.shields.io/badge/runtime-Bash%20%2B%20Python-3776AB.svg)](https://www.gnu.org/software/bash/)
[![Architecture](https://img.shields.io/badge/architecture-single--file-success.svg)](#architecture)
[![Remote Access](https://img.shields.io/badge/remote%20access-CDBM%20%2B%20HTTPS-0A7B83.svg)](#external-database-connections)
[![Webhooks](https://img.shields.io/badge/webhooks-HMAC--SHA256-orange.svg)](#webhooks)

Custom DB Manager is a local-first database management CLI built as one self-contained Bash file with its Python service layer embedded in that same file. It provides file-based database storage, interactive administration, an optional HTTP API, signed webhooks, managed backups, portable data interchange, and authenticated connections to other Custom DB Manager instances.

The application does not require a separate Python module, a third-party Python package, a hosted control plane, or a database server process for local storage.

**Repository:** [afonsoinaciocarreira-cmd/custom-db-manager](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager)  
**Release:** [v1.0.3](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/releases/tag/v1.0.3)

---

## Table of Contents

- [What's New in v1.0.3](#whats-new-in-v103)
- [Overview](#overview)
- [Key Capabilities](#key-capabilities)
- [Architecture](#architecture)
- [Requirements](#requirements)
- [Installation](#installation)
- [Getting Started](#getting-started)
- [Command Reference](#command-reference)
- [CLI Automation and JSON Output](#cli-automation-and-json-output)
- [Multi-Table and Multi-Column Operations](#multi-table-and-multi-column-operations)
- [HTTP API](#http-api)
- [External Database Connections](#external-database-connections)
- [Webhooks](#webhooks)
- [Data Import and Export](#data-import-and-export)
- [Backup and Recovery](#backup-and-recovery)
- [Storage Model](#storage-model)
- [Directory Structure](#directory-structure)
- [Operational Best Practices](#operational-best-practices)
- [Known Limitations](#known-limitations)
- [Security](#security)
- [Version and Distribution](#version-and-distribution)

---

## What's New in v1.0.3

### CLI & Usability

- **Readline history validation:** empty input and lines containing unregistered command names are excluded from `.cli_history`.
- **Prompt rendering:** non-printing ANSI prompt sequences are marked for Readline so history navigation does not leave stale or overlapping prompt text.
- **Bracketed paste:** terminal bracketed-paste support is enabled to keep multi-character paste operations compatible with cursor movement and line editing.
- **Context-aware Tab completion:** completion candidates are selected according to the command and argument position, including database, table, column, webhook, and connection names.
- **API key redaction:** `api_key list` displays key identifiers and partial SHA-256 fingerprints, never the original key values.
- **Batch operations:** existing table and data commands accept comma-separated table names; column creation and removal accept comma-separated column names.
- **Help consistency:** the duplicate `system_process` entry has been removed. The command reference below follows the exact category and command order shown by `help`.

### Webhooks & Audit Events

- Removed the redundant `webhook add`, `webhook config`, and `webhook remove` command forms. Use the dedicated `webhook_*` commands instead.
- Webhook HMAC secret entry uses masked terminal input in `webhook_secret add` and interactive `webhook_setup`.
- Webhook setup, edit, and configuration changes print a summary of the parameters written, with signing-secret identifiers kept hidden.
- `webhooks.log` delivery timestamps use the operating system's local timezone and include the UTC offset.
- Expanded the event catalogue across database, table, column, index, record, import/export, backup, API, webhook, connection, and system operations.
- Delivery success and failure are recorded locally in `webhooks.log` without recursively generating more webhook deliveries.

### Connection Management & Remote Access

- Added `conn_status`, `conn_delete`, `conn_test`, `conn_setup`, `conn_edit`, `conn_configs`, `conn_list`, and `conn_secret`.
- Added the versioned `.cdbm` remote-authorization file with target-instance metadata, issue time, scope, SHA-256 checksum, and HMAC-SHA512 integrity value.
- Remote authorization uses a 512-bit cryptographically random key. The target stores a SHA-256 verifier rather than the raw key.
- `api_setup` and `api_edit` expose the `RemoteAccess` policy. Remote access is disabled by default and requires HTTPS.
- Added authenticated `/_remote/handshake` and `/_remote/execute` API endpoints.
- Added transparent `--conn=<connection_name>` command routing with a strict remote-command allow-list, per-command scope checks, request limits, and an isolated child process. The remote interface does not execute arbitrary shell commands.
- Connection authorization files are copied into the source database's protected `secrets/` directory and are excluded from backups.

### Compatibility

- Existing v1.0.2 database directories remain in the same `db_manage/database/` layout.
- The release remains a single-file Bash application with embedded Python; no external `.py` file is required.
- Existing commands and stored database content are retained. The deprecated root-level webhook aliases are intentionally removed in v1.0.3.

---

## Overview

Custom DB Manager is designed for local administration and lightweight automation where a full database server is unnecessary. The CLI manages independent databases under the current working directory. Each database stores its own tables, configuration, API credentials, webhook definitions, connection records, history, and backup metadata.

The `.db` file is database metadata; table records are stored in the managed table directories. The storage engine uses local files, table-level locks, and atomic file replacement to coordinate normal CLI and API operations.

The HTTP API and remote-connection listener are optional. A local database remains usable without starting either service.

Custom DB Manager is not a SQL server, SQL parser, distributed database, or high-availability cluster. Its commands form a deliberately small administrative and data-operation interface.

## Key Capabilities

- Single-file Bash CLI with embedded Python service code.
- Per-database file-based storage and isolated configuration.
- Interactive command prompt with Readline history and context-aware completion.
- Non-interactive command execution for scripts, scheduled tasks, and automation.
- Multi-table and multi-column operations using comma-separated names.
- Optional public and secret HTTP APIs with two-key authentication and configurable public permissions.
- HTTPS-authenticated external database connections using `.cdbm` authorization files.
- Remote execution limited to registered commands and declared scopes.
- HMAC-SHA256 webhook delivery with retries and local delivery logs.
- Auditable success and failure events for supported resources.
- JSON/CSV import and export.
- Database backups with optional compression, encryption, integrity checks, signatures, retention, and scheduling.

## Architecture

The distributed program is `customdb.sh`. Bash provides the interactive shell, startup flow, Readline bindings, and process entry points. Python source is embedded between the internal payload markers and extracted when the program or one of its managed child processes starts.

The Python layer is responsible for storage operations, locks, import/export, backup handling, webhooks, HTTP APIs, and remote authorization. API servers, backup workers, and webhook-delivery workers relaunch the same `customdb.sh` file.

The application uses the process working directory as its data root. Run it from a stable directory so that `db_manage/` is consistently resolved.

## Requirements

- Linux or a compatible Unix-like environment with Bash and Readline support.
- Python 3.10 or later.
- `openssl` for generated HTTPS certificates and optional encrypted backups.
- `curl` for the `api_request` CLI helper.
- Network access only when using an HTTP API, webhooks, or external connections.

No third-party Python packages are required. Process supervision, file locking, and some filesystem operations use operating-system facilities such as `fcntl`, `flock`, `/proc`, and GNU-compatible `find`/`readlink`; the release is therefore intended for Linux environments rather than guaranteed portability to every operating system.

## Installation

Download the v1.0.3 release script:

```bash
mkdir -p ~/custom-db-manager
cd ~/custom-db-manager
curl -fsSL \
  https://raw.githubusercontent.com/afonsoinaciocarreira-cmd/custom-db-manager/refs/tags/v1.0.3/releases/v1.0.3/customdb.sh \
  -o customdb.sh
chmod 700 customdb.sh
./customdb.sh
```

The program creates `db_manage/` in the current working directory. Use a persistent directory and run the CLI as the operating-system account that should own the databases and their secrets. Root privileges are not required for ordinary local database operations.

To update an existing installation, back up `db_manage/`, replace the script with the v1.0.3 file, and run it from the same working directory. Do not delete the data directory when replacing the script.

## Getting Started

Start the CLI:

```bash
./customdb.sh
```

Create and select a database:

```text
create_database inventory
use inventory
```

Create a table and add a column:

```text
create_table products
create_column products sku
insert_into products sku "SKU-100"
select_from products
```

Type `help` at any time to display the command menu.

## Command Reference

The following commands are listed in the same category and command order as the program's `help` menu. Syntax shown here mirrors that menu.

### 🌐 API Interaction

1. `api_status <public|secret>` — Check API server status.
2. `api_start <public|secret>` — Start an API server.
3. `api_stop <public|secret> [--force]` — Stop an API server.
4. `api_delete <public|secret>` — Delete API files.
5. `api_request <public|secret> <cmd>` — Send an authenticated request to the configured API.
6. `api_setup <public|secret>` — Configure an API and its remote-access policy.
7. `api_edit <public|secret>` — Edit API configuration and its remote-access policy.
8. `api_permissions <perm> <true|false>` — Manage public API permissions.
9. `api_key <add|remove|list> [key]` — Add, remove, or list database API keys. Listing masks values.

### 🔔 Webhook Management

1. `webhook_list` — List registered webhooks.
2. `webhook_status <name>` — Show configuration and delivery history.
3. `webhook_start <name>` — Activate a webhook.
4. `webhook_stop <name>` — Pause a webhook.
5. `webhook_delete <name>` — Remove a webhook.
6. `webhook_test <name>` — Queue a signed test event.
7. `webhook_setup` — Register a webhook destination interactively.
8. `webhook_edit <name>` — Edit a registered webhook interactively.
9. `webhook_configs <name> [key] [value]` — Inspect or configure a webhook.
10. `webhook_secret <add|remove|list> [key]` — Manage HMAC signing secrets; secret entry is masked.
11. `webhook_events <event> <true|false>` — Enable or disable a supported event or event group.

The v1.0.3 command interface intentionally removes the older root-level forms `webhook add`, `webhook config`, and `webhook remove`. The equivalent operations are `webhook_setup`, `webhook_configs`, and `webhook_delete`.

### 🔗 Connection Management

1. `conn_status <name>` — Check external API status and latency.
2. `conn_delete <name>` — Remove an external database connection and its app-managed local authorization copy.
3. `conn_test <name>` — Test endpoint URL, TLS, authorization, and remote handshake.
4. `conn_setup` — Register an external database API interactively.
5. `conn_edit <name>` — Edit an external database API URL or authorization file.
6. `conn_configs <name> [key] [value]` — Inspect or configure connection settings.
7. `conn_list` — List registered external connections.
8. `conn_secret <add|remove|list> [key]` — Manage local external-connection secrets. Secret entry is masked.

### 📂 Database Management

1. `create_database <name>` — Create a database.
2. `drop_database <name>` — Delete a database.
3. `rename_database <name> <newname>` — Rename a database.
4. `show_databases` — List databases.
5. `describe <name>` — Show database metadata and table details.
6. `dump_db` — Show a full database dump.
7. `use <name>` — Select the active database.

### 🗄 Table Management

1. `create_table <name[,name...]>` — Create one or more tables.
2. `drop_table <name[,name...]>` — Delete one or more tables.
3. `rename_table <name> <newname>` — Rename a table.
4. `show_tables [table[,table...]]` — List tables or show table data.
5. `create_column <table[,table...]> <column[,column...]>` — Add columns to multiple tables.
6. `drop_column <table[,table...]> <column[,column...]>` — Remove columns from multiple tables.
7. `rename_column <table> <old> <new>` — Rename a column.
8. `show_columns <table[,table...]>` — List columns for one or more tables.

### ⚡ Data Operations

1. `insert_into <table[,table...]> <column> "<value>" [<column> "<value>"]` — Append data to one or more tables.
2. `select_from <table[,table...]> [--limit=N] [--offset=N]` — Query one or more tables.
3. `search <table[,table...]> <column> "<value>"` — Search records in one or more tables.
4. `index <table> <on|off|rebuild|status>` — Manage the table index.
5. `update <table[,table...]> <column> <old> <new>` — Update matching records in one or more tables.
6. `delete_from <table[,table...]>` — Delete all records from one or more tables.
7. `delete_record <table[,table...]> <column> <val>` — Delete matching records from one or more tables.

### 📦 Backup Management

1. `backup <name> [--force]` — Create a database backup.
2. `backups` — List available backups.
3. `backup_restore <name> [--force]` — Restore a backup.
4. `backup_delete <name> [--force]` — Delete a backup.
5. `backup_schedule <func> <true|false> <interval>` — Schedule backup functions.
6. `backup_configs <key> <value>` — Inspect or configure backup features.

### 🛠 System

1. `system_terminate [--force]` — Stop managed processes and reset `db_manage/`.
2. `system_process [kill <managed-process>]` — List managed processes or terminate one.
3. `import <path> [--dry-run]` — Import supported data files into the active database.
4. `export [path] [--format json|csv]` — Export the active database.
5. `clear` — Clear the terminal and redraw the startup banner.
6. `help` — Show the command menu.
7. `exit / quit` — Exit the application.

## CLI Automation and JSON Output

The Bash entry point supports non-interactive execution:

```bash
./customdb.sh --db crm --exec "backup nightly"
./customdb.sh --db crm --exec "select_from customers" --json
./customdb.sh --db crm --exec "webhook_list" --json
```

`--db` selects the local database for that invocation. `--exec` accepts one command string. `--json` requests JSON output for supported read commands: `select_from` (one table per JSON request), `search`, `show_tables`, and `webhook_list`. JSON output is designed for scripts and automation; unsupported command/flag combinations return an error object.

The same interface can be used from cron jobs, systemd units, and shell scripts. Use absolute paths where automation runs with a different working directory.

## Multi-Table and Multi-Column Operations

Existing table and data commands accept comma-separated table names. `create_column` and `drop_column` also accept a comma-separated list of columns; the listed columns are applied to each listed table.

```text
create_table users,orders
create_column users,orders email,phone
insert_into users,orders email "user@example.com" phone "555-0100"
select_from users,orders
search users,orders email "user@example.com"
update users,clients status active inactive
delete_record users,clients email "user@example.com"
delete_from temp1,temp2
drop_table temp1,temp2
```

Batch operations are executed table by table. They are not a cross-table transaction: if a later table or column fails, earlier changes may already have completed. Validate the target names before running destructive batches. JSON `select_from` currently accepts one table per request even though interactive text output supports multiple tables.

## HTTP API

Each database can have separate `public` and `secret` API configurations. API setup registers two distinct secret keys. Requests authenticate with the API's configured authorization mechanism; query-string key authentication is disabled by default. Public API permissions can be changed individually, and public read-only mode can be enabled.

API setup and edit also expose **RemoteAccess** (`true` or `false`). It defaults to `false`. Enabling it requires HTTPS. `api_key list` displays key identifiers and partial SHA-256 fingerprints rather than the real key material.

API services are optional. Configure the bind address, port, protocol, keys, and public permissions before starting an API. Protect the API with a firewall and use a certificate whose hostname or IP subject alternative name matches the address used by clients.

The CLI helper is:

```text
api_request <public|secret> <cmd>
```

The HTTP interface retains the v1.0.2 active-database routing and permission model, and adds the `conn_*` connection-management endpoints. All connection-management endpoints are restricted to the authenticated `secret` API; the corresponding public permissions are explicitly disabled by default. `conn_secret add` accepts its secret only in a POST JSON body field named `secret`, not in a URL. The remote-only `/_remote/handshake` and `/_remote/execute` endpoints are separate and require a valid `.cdbm` authorization file; ordinary API keys alone do not enable CDBM remote execution.

Connection endpoints use the command names from the CLI: `GET /conn_list`, `GET /conn_status/<name>`, `GET /conn_test/<name>`, `POST /conn_setup`, `POST /conn_edit`, `POST /conn_delete/<name>`, `GET|POST /conn_configs/<name>`, and `GET|POST /conn_secret`. Setup/edit requests pass `name`, `url`, and `auth_file` in JSON. Secret creation passes `action: "add"`, an optional `secret_id`, and the `secret` value in the POST JSON body; secret removal passes `action: "remove"` and `secret_id`.

## External Database Connections

External connections let a source Custom DB Manager instance invoke an allow-listed command on a target instance through the target's HTTPS API. Connections are registered inside the currently selected source database, so another local database does not inherit the connection record or its local authorization file.

### 1. Enable remote access on the target

On the target instance, select the database and configure its `public` or `secret` API:

```text
use target_database
api_setup secret
api_start secret
```

When prompted, set **Allow automated remote database access** to `true`. Use HTTPS. Start the configured API before running `conn_setup` on the source. The target creates a `.cdbm` file under:

```text
db_manage/database/<target_database>/secrets/<target_database>-<public|secret>-remote-access.cdbm
```

The file contains a format identifier and version, target instance/database/API metadata, issue timestamp, permission scope, a 512-bit random authorization key, a SHA-256 checksum, and an HMAC-SHA512 integrity value. The target stores a SHA-256 verifier and the corresponding instance/scope metadata in its own protected `secrets/` directory.

### 2. Configure trusted TLS

The first HTTPS start can generate a self-signed development certificate. That certificate is not automatically trusted by other machines. Before connecting from another host, install a certificate trusted by the source operating system's CA store, including a subject alternative name for the target hostname or IP address, and restart the API service.

The configured API address must be reachable from the source host and must match the base URL embedded in the `.cdbm` file. Do not disable TLS certificate verification to work around certificate errors.

### 3. Register the connection on the source

Transfer the `.cdbm` file to the source machine using a secure channel. Select the local database that should own the connection and run:

```text
use reporting
conn_setup
```

Enter a connection name, the target API base URL, and the path to the `.cdbm` file. The command validates the file, checks its checksum and HMAC, verifies that the URL matches the embedded target URL, performs the HTTPS handshake, and compares target identity and scope before writing the connection record.

The program stores an app-managed, permission-restricted copy in the source database's `secrets/` directory. Connection records and secret files are not included in database backup archives. `conn_edit` repeats the validation and handshake before replacing a stored connection. `conn_delete` removes the record and the matching app-managed authorization copy.

### 4. Execute a remote command transparently

Put `--conn=<name>` at the end of a command:

```text
select_from customers --conn=warehouse
insert_into inventory sku "SKU-200" --conn=warehouse
```

It can also precede the command:

```text
--conn=warehouse select_from customers
```

The command and its arguments are sent to the target API. Exactly one connection flag is allowed per command; nested remote routing is rejected.

Remote execution is not a remote shell. The target validates the CDBM key, target instance, scope, command allow-list, request size, and execution timeout, then runs the accepted command in an isolated child process. The supported remote command set is:

- **Read:** `describe`, `dump_db`, `show_tables`, `show_columns`, `search`, `select_from`, and `index <table> status`.
- **Schema:** `create_table`, `drop_table`, `rename_table`, `create_column`, `drop_column`, `rename_column`, and `index` mutations.
- **Data:** `insert_into`, `update`, `delete_from`, `delete_record`, `import`, and `export`.
- **Backup:** `backup`, `backups`, `backup_restore`, `backup_delete`, `backup_schedule`, and `backup_configs`.
- **API and webhooks:** `api_status`, `api_start`, `webhook_list`, `webhook_status`, `webhook_start`, `webhook_stop`, `webhook_delete`, `webhook_test`, `webhook_configs`, and `webhook_events`.

Remote database creation/deletion/rename, interactive `use`, nested `conn_*`, arbitrary shell execution, and system-wide termination are not available through this interface. `backup_restore` and `backup_delete` require explicit `--force`; remote `import` and `export` require explicit source/destination paths.

The CDBM endpoints are `/_remote/handshake` (GET) and `/_remote/execute` (POST) beneath the configured API base path. The source sends the authorization token only over HTTPS. Revoking RemoteAccess on the target disables the token and removes the target-side CDBM artifact/state.

## Webhooks

Webhooks send JSON event notifications to configured HTTP or HTTPS destinations. Delivery supports a configurable timeout, limited retries, an optional HMAC-SHA256 signing secret, and a delivery identifier. Use HTTPS for production endpoints.

### Event catalogue

The selectable event catalogue covers the following operations. `webhook_events <event> <true|false>` accepts an individual event, `*`, or a supported group wildcard such as `database.*`, `backup.*`, `api.*`, `webhook.*`, `conn.*`, or `system.*`.

| Resource | Events |
|---|---|
| `database` | `created`, `create_failed`, `selected`, `select_failed`, `renamed`, `rename_failed`, `dropped`, `drop_failed`, `dumped`, `dump_failed`, `listed`, `list_failed`, `described`, `describe_failed` |
| `table` | `created`, `create_failed`, `renamed`, `rename_failed`, `dropped`, `drop_failed`, `truncated`, `truncate_failed`, `listed`, `query_failed` |
| `column` | `created`, `create_failed`, `renamed`, `rename_failed`, `dropped`, `drop_failed`, `listed`, `list_failed` |
| `index` | `enabled`, `enable_failed`, `disabled`, `disable_failed`, `rebuilt`, `rebuild_failed`, `status_checked`, `operation_failed` |
| `record` | `inserted`, `insert_failed`, `queried`, `query_failed`, `searched`, `search_failed`, `updated`, `update_failed`, `deleted`, `delete_failed` |
| `data` | `import_started`, `imported`, `import_failed`, `export_started`, `exported`, `export_failed`, `dry_run_completed`, `validation_failed` |
| `backup` | `created`, `failed`, `listed`, `list_failed`, `restored`, `restore_failed`, `deleted`, `delete_failed`, `schedule_updated`, `schedule_update_failed`, `config_updated`, `config_update_failed`, `integrity_verified`, `integrity_failed` |
| `api` | `configured`, `configuration_failed`, `updated`, `update_failed`, `started`, `start_failed`, `stopped`, `stop_failed`, `deleted`, `delete_failed`, `permissions_updated`, `permission_update_failed`, `key_added`, `key_add_failed`, `key_removed`, `key_remove_failed`, `key_listed`, `key_list_failed`, `auth_failed`, `rate_limited`, `request_succeeded`, `request_failed`, `status_checked`, `status_failed`, `operation_failed`, `remote_access_enabled`, `remote_access_disabled`, `remote_access_failed` |
| `webhook` | `ping`, `added`, `create_failed`, `updated`, `update_failed`, `removed`, `delete_failed`, `secret_added`, `secret_add_failed`, `secret_removed`, `secret_remove_failed`, `secret_listed`, `secret_list_failed`, `events_updated`, `test_queued`, `test_failed`, `status_checked`, `status_failed`, `listed`, `list_failed`, `start_failed`, `stop_failed`, `config_checked`, `operation_failed` |
| `conn` | `created`, `create_failed`, `updated`, `update_failed`, `deleted`, `delete_failed`, `tested`, `test_failed`, `status_checked`, `status_failed`, `listed`, `list_failed`, `config_checked`, `config_updated`, `config_failed`, `secret_added`, `secret_add_failed`, `secret_removed`, `secret_remove_failed`, `secret_listed`, `secret_list_failed`, `handshake_succeeded`, `handshake_failed`, `remote_command_started`, `remote_command_succeeded`, `remote_command_failed`, `operation_failed` |
| `system` | `process_listed`, `process_list_failed`, `process_killed`, `process_kill_failed`, `terminated`, `terminate_failed` |

A table-specific subscription can be written as `record.inserted:orders`. The suffix filters by the `table` value in the event data. Subscriptions may also be a comma-separated list of event selectors.

### Delivery and logs

Webhook request payloads include the event name, database, UTC event timestamp, application version, and operation data. If a signing secret is assigned, the request includes `X-CustomDB-Signature: sha256=<hex-digest>`.

Delivery attempts are recorded in the database-local `webhooks.log`. Its `time` field uses the operating system's local timezone and UTC offset. The `audit_event` field records `webhook.delivery_succeeded` or `webhook.delivery_failed`. These delivery outcomes are local-only audit records and are deliberately not sent back through webhook fan-out, preventing recursive delivery loops.

Webhook signing secrets are entered through masked input in interactive setup and `webhook_secret add`. Secret values are stored locally with restrictive file permissions, but are not encrypted at rest. Treat the underlying `secrets/` directory as sensitive.

## Data Import and Export

Import accepts supported JSON/CSV files and export produces portable JSON or CSV output. The JSON interchange envelope identifies the format and format version and contains database/table metadata, columns, and records. Imports validate the input before writing. Use `--dry-run` to inspect the import plan without changing the destination database:

```text
import ./exports/source.json --dry-run
import ./exports/source.json
export ./exports --format json
export ./exports --format csv
```

Imports append rows to existing tables; they do not overwrite existing records. When imported IDs cannot safely be preserved, destination IDs are generated. Import size and row-count limits are enforced by the application.

Exports intentionally omit API credentials, private keys, runtime files, and backup archives. Keep exported files protected when they contain business or personal data.

## Backup and Recovery

Backups are stored per database, or in a configured external backup directory on a different filesystem. Backup configuration supports compression, optional AES-256-CBC encryption using OpenSSL PBKDF2, SHA-256 integrity manifests, HMAC-SHA256 manifest signatures, retention, and scheduling.

Use:

```text
backup nightly
backups
backup_restore nightly
backup_delete nightly
```

Where configured, restore verifies checksums and signatures before extracting data. Backups exclude `.cdbm` authorization files, target-side remote-access state, source connection records, connection secret stores, backup encryption and manifest key files, runtime PID files, logs, and nested backup archives. After restoring a backup, re-register external connections and re-create remote authorization through the target API as required.

Backups can contain API configuration and API keys, webhook configuration and signing secrets, and other database-local settings. Treat every backup as sensitive. Encryption, integrity verification, and signed manifests are configurable; they are not all enabled by default. Store backup encryption and manifest keys separately and securely. Losing an encryption key can make an encrypted backup unrecoverable.

## Storage Model

The default storage root is `db_manage/` relative to the directory from which the CLI is launched. Each database has its own metadata file, table directories, API configuration, secrets, backups, and command history. Table operations use file locks and atomic writes to reduce corruption when multiple local processes access the same database.

External connection records, connection secrets, and `.cdbm` authorization copies are stored per database and intentionally omitted from backup archives. API and webhook configuration files are retained in backups for operational restoration; archives may therefore contain API keys and webhook signing secrets unless backup encryption is enabled. Protect backup files as credentials-bearing data.

## Directory Structure

A typical installation has the following layout (some files are created only after the related feature is configured):

```text
db_manage/
├── database/
│   └── <database>/
│       ├── <database>.db
│       ├── .cli_history
│       ├── tables/
│       │   └── <table>/
│       │       ├── columns
│       │       ├── tables
│       │       └── index and shard metadata
│       ├── api/
│       │   ├── public/
│       │   └── secret/
│       ├── secrets/
│       │   ├── api and backup configuration
│       │   ├── webhooks.json
│       │   ├── webhook_secrets.json
│       │   ├── webhook_events.json
│       │   ├── connections.json
│       │   ├── conn_secrets.json
│       │   ├── connection-<name-hash>-<file-hash>.cdbm
│       │   └── remote_access_<public|secret>.json  (target side)
│       ├── backups/
│       └── webhooks.log
└── runtime/
    └── .cli_history  (before a database is selected)
```

The actual layout also contains lock files, backup worker metadata, API process files, and table storage metadata.

## Operational Best Practices

- Run the program from a stable working directory and use a dedicated operating-system account.
- Keep `db_manage/` and especially every database `secrets/` directory private.
- Use HTTPS with a trusted certificate for API services exposed beyond localhost.
- Keep remote access disabled unless a source instance genuinely needs it.
- Store `.cdbm` files and backup encryption keys separately from source code and shared folders.
- Use specific webhook subscriptions rather than `*` when an endpoint only needs a subset of events.
- Enable backup integrity checking and encryption for sensitive datasets, then test restoration regularly.
- Review `webhooks.log` and the event stream after changing webhook or connection configuration.
- Use `--force` only when the consequences of a restore or deletion are understood.

## Known Limitations

- The storage engine is file-based and does not implement full SQL, relational constraints, transactions, replication, clustering, or high availability.
- Multi-table and multi-column batches execute sequentially and are not atomic across all affected tables.
- JSON `select_from` currently accepts one table per request; the interactive CLI supports comma-separated tables.
- CDBM remote execution uses a fixed allow-list. It is not SSH, a general remote shell, or an unrestricted command tunnel.
- Remote backup restore and deletion require explicit force flags; remote import/export requires explicit paths.
- API and webhook secret material is protected by filesystem permissions but is not encrypted at rest by the application.
- Webhook delivery outcomes are logged locally rather than re-emitted as webhook events to avoid recursive delivery.
- TLS certificates must be trusted by connecting clients. The automatically generated self-signed certificate is intended for initial local development, not as a production trust configuration.
- The application has not been independently certified as a secure database server or subjected to a third-party penetration test.

## Security

See [SECURITY.md](SECURITY.md) for the threat model, secret handling, remote authorization format, network exposure guidance, vulnerability reporting, and known security boundaries.

## Version and Distribution

- **Application version:** `1.0.3`
- **Release directory:** `releases/v1.0.3/`
- **Primary executable:** `customdb.sh`
- **Architecture:** single Bash file with embedded Python source.
- **Release tag:** [v1.0.3](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/releases/tag/v1.0.3)
- **Installation source:** [releases/v1.0.3/customdb.sh](https://raw.githubusercontent.com/afonsoinaciocarreira-cmd/custom-db-manager/refs/tags/v1.0.3/releases/v1.0.3/customdb.sh)

The release package consists of `customdb.sh`, this README, and `SECURITY.md`.
