# Custom DB Manager

**Version 1.0.5 — Extensible Addons, Official Catalog & Managed Runtime Edition**

[![Version](https://img.shields.io/badge/version-1.0.5-blue.svg)](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/releases/tag/v1.0.5)
[![Runtime](https://img.shields.io/badge/runtime-Bash%20%2B%20Python-3776AB.svg)](https://www.gnu.org/software/bash/)
[![Architecture](https://img.shields.io/badge/architecture-single--file-success.svg)](#architecture)
[![Remote Access](https://img.shields.io/badge/remote%20access-CDBM%20%2B%20HTTPS-0A7B83.svg)](#external-database-connections)
[![Webhooks](https://img.shields.io/badge/webhooks-HMAC--SHA256-orange.svg)](#webhooks)
[![Addons](https://img.shields.io/badge/addons-.cdbm--addon-8A2BE2.svg)](#addons-and-custom-addon-development)

Custom DB Manager is a local-first database management CLI built as one self-contained Bash file with its Python service layer embedded in that same file. It provides file-based database storage, interactive administration, an optional HTTP API, signed webhooks, managed backups, portable data interchange, authenticated connections to other Custom DB Manager instances, and an extensible addon runtime.

The application does not require a separate Python module, a third-party Python package, a hosted control plane, or a database server process for local storage.

**Repository:** [afonsoinaciocarreira-cmd/custom-db-manager](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager)  
**Release:** [v1.0.5](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/releases/tag/v1.0.5)

---

## Table of Contents

- [What's New in v1.0.5](#whats-new-in-v105)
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
- [Addons and Custom Addon Development](#addons-and-custom-addon-development)
- [Data Import and Export](#data-import-and-export)
- [Backup and Recovery](#backup-and-recovery)
- [Storage Model](#storage-model)
- [Directory Structure](#directory-structure)
- [Operational Best Practices](#operational-best-practices)
- [Known Limitations](#known-limitations)
- [Security](#security)
- [Version and Distribution](#version-and-distribution)

---

## What's New in v1.0.5

### System-Wide CLI Installation & Lifecycle
- **Native `cdbm` command:** install the single-file application as a system-wide command at `~/.local/bin/cdbm` for an unprivileged installation or `/usr/local/bin/cdbm` when installed as root.
- **Automatic PATH configuration:** installation and repair check the user's `.bashrc`, `.zshrc`, and `.profile` files and add a managed PATH block only when needed.
- **Standalone lifecycle flags:** `--install`, `--update`, `--repair`, and `--uninstall` run before the interactive prompt and must be invoked as standalone startup arguments.
- **Native release update:** `--update` queries the GitHub Releases API, compares semantic versions, downloads the release script without requiring Git, validates Bash syntax and both embedded-Python markers, checks the embedded version, and atomically replaces the installed executable.
- **Lifecycle safeguards and reporting:** managed API, backup, and addon worker processes block lifecycle changes. Lifecycle operations clear the terminal, render the application banner, and print timestamped status steps before returning to the shell.
- **Safe removal:** `--uninstall` removes the installed command and only the PATH block managed by Custom DB Manager. It does not remove `db_manage/` or database contents.

### Secret Protection & Automatic Repair
- **AES-256-CBC secret encryption at rest:** database-local `database.cfg`, `secrets.env`, `webhook_secrets.json`, and `conn_secrets.json` are encrypted with OpenSSL PBKDF2. API `SecretKey1` and `SecretKey2` values are encrypted individually within `api.cfg`.
- **Per-database master key:** first initialization creates `secrets/.secrets_master.key` with `0600` permissions. The master key is excluded from database exports and backup archives.
- **Transparent reads and writes:** secret payloads are decrypted in memory and encrypted before writes. Existing v1.0.3 plaintext secret files are migrated automatically on first access.
- **Loss protection:** if encrypted data exists but its master key is missing, the program refuses to generate a replacement key so that ciphertext is not silently made unrecoverable.
- **Silent automatic repair:** when launched as `cdbm`, the application periodically repairs default workspace directories, runtime files, restrictive permissions, and stale PID metadata. Long-running API and backup child processes also run the repair loop. User record contents are not rewritten by permission normalization.

### HTTP API & Query Improvements
- **Health route removal:** the unauthenticated health-check route has been removed. API requests use the normal two-key authentication flow.
- **Strict TLS verification:** `api_request` validates HTTPS certificates by default, uses the configured local `server.crt` as a CA file for the generated local certificate, and otherwise relies on the operating system CA store. `--insecure` is an explicit opt-in override.
- **Filtered and sorted queries:** `select_from` accepts repeatable `--where="<column>=<value>"` AND conditions, `--order-by=<column>`, and `--desc`, in addition to `--limit=N` and `--offset=N`. The same filters and sort rules are available in JSON output.
- **Expanded database description:** `describe <name>` and the authenticated `/describe` route include each table's record count, column count, index state, and disk footprint. `dump_db` output remains unchanged.

### Storage Inspection & Compatibility
- **`storage_usage`:** added under the `System` category, with exact byte totals, human-readable units, database/table/column/row filters, aliases, filesystem-only and summary modes, and JSON output.
- **Workspace boundary:** storage inspection stays inside the current project/workspace root and does not follow symbolic links to paths outside it.
- **Completion:** `storage_usage` options and names are included in Tab completion; encrypted secret registries remain completable without exposing their values.
- **Compatibility:** existing v1.0.3 commands, database layout, connection authorization, webhooks, backup scheduling, import/export, and table storage remain available. No external Python module or third-party Python package is introduced.


### Proprietary Addon Packages & Official Catalog
- **`.cdbm-addon` format:** introduced the versioned `custom-db-manager-addon` UTF-8 JSON package format (`format_version: 1`) with strict metadata, declared capabilities, an embedded Base64 Python payload, and a canonical SHA-256 checksum.
- **Canonical integrity validation:** package installation verifies the exact canonical JSON checksum, semantic versions, package fields, allowed permissions, strict Base64/UTF-8 decoding, payload size, Python AST syntax, and the required `entrypoint(context, payload=None)` contract.
- **Official GitHub catalog:** `addon_list --available` inspects the repository's root `addons/` catalog and each addon's `catalog.json` metadata. It reports engine compatibility and installed-version updates without downloading the executable `.cdbm-addon` package.
- **Explicit installation:** `addon_install <name|path|url>` installs an official addon by short name, or accepts a local package path or explicit HTTPS URL. Tab completion offers installed addon IDs and matching local `.cdbm-addon` files; official catalog IDs can be copied from `addon_list --available`. Package transfer and installation occur only after this explicit command.
- **Automatic drop-in discovery:** startup and workspace repair scan `db_manage/addons/` for package files, validate them, and register valid packages without manual registration. Newly installed/discovered packages remain disabled until explicitly enabled.

### Addon Management & Runtime Hooks
- **Dedicated CLI category:** added ten `addon_*` commands directly after Connection Management in the help menu, command registration, context-aware completion (installed addon names and local package paths), dispatch, and README command reference.
- **Authenticated API administration:** addon management endpoints are exposed only through the authenticated `secret` API. Secret creation and configuration changes require POST requests; the public API cannot invoke addon management.
- **Webhook transformation:** enabled addons declaring `webhook.transform` can transform outgoing event payloads for a destination. Addon exceptions are isolated and do not abort the core delivery path.
- **Managed background workers:** addons declaring `bot.worker` can receive subscribed database events and use the controlled context interface. Worker PID and metadata files are tracked with `DBM_PROCESS_TOKEN`, visible through `system_process`, and considered by lifecycle safeguards.
- **Encrypted addon credentials:** `addon_secret` stores masked terminal credentials using OpenSSL AES-256-CBC/PBKDF2 with the `CDBM-ENC-V1` envelope. Listing reveals key identifiers and partial SHA-256 fingerprints, not plaintext values.
- **Audit and storage visibility:** addon lifecycle, configuration, secret, and failure events are added to the webhook event catalogue. `storage_usage` now reports addon directory, file-count, and byte metrics; addon secrets remain outside database backups and exports.

---

## Overview

Custom DB Manager is designed for local administration and lightweight automation where a full database server is unnecessary. The CLI manages independent databases under the current working directory. Each database stores its own tables, configuration, encrypted local secret files, API credentials, webhook definitions, connection records, history, and backup metadata.

The `.db` file is database metadata; table records are stored in the managed table directories. The storage engine uses local files, table-level locks, and atomic file replacement to coordinate normal CLI and API operations. Database-local secrets are encrypted at rest using OpenSSL AES-256-CBC with PBKDF2 and a protected per-database master key.

The HTTP API and remote-connection listener are optional. A local database remains usable without starting either service. The executable can be run as the standalone `customdb.sh` file or installed as the `cdbm` command.

Custom DB Manager is not a SQL server, SQL parser, distributed database, or high-availability cluster. Its commands form a deliberately small administrative and data-operation interface.

## Key Capabilities

- Single-file Bash CLI with embedded Python service code.
- Per-database file-based storage and isolated configuration.
- Interactive command prompt with Readline history and context-aware completion.
- Non-interactive command execution for scripts, scheduled tasks, and automation.
- System-wide `cdbm` command installation with update, repair, and uninstall lifecycle flags.
- Silent periodic workspace auto-repair when running through the installed command.
- AES-256-CBC/PBKDF2 encryption at rest for database-local secret files and API key fields.
- Multi-table and multi-column operations using comma-separated names.
- Filtered, sorted, paginated `select_from` queries with text and JSON output.
- Byte-accurate storage inspection across project files, databases, tables, columns, and records.
- Expanded table metrics in `describe` and the authenticated `/describe` API route.
- Optional public and secret HTTP APIs with two-key authentication and configurable public permissions.
- HTTPS-authenticated external database connections using `.cdbm` authorization files.
- Remote execution limited to registered commands and declared scopes.
- HMAC-SHA256 webhook delivery with retries and local delivery logs.
- Validated `.cdbm-addon` packages, official catalog discovery, automatic drop-in registration, webhook transformation hooks, and managed event workers.
- Per-addon JSON configuration and separately encrypted addon credential stores.
- Auditable success and failure events for supported resources.
- JSON/CSV import and export.
- Database backups with optional compression, encryption, integrity checks, signatures, retention, and scheduling.

## Architecture

The distributed program is `customdb.sh`. Bash provides the interactive shell, startup flow, Readline bindings, lifecycle flags, and process entry points. Python source is embedded between the internal payload markers and extracted when the program or one of its managed child processes starts.

The Python layer is responsible for storage operations, locks, encrypted secret-file access, import/export, backup handling, webhooks, addon validation and execution, managed addon workers, HTTP APIs, storage inspection, and remote authorization. API servers, backup workers, and webhook-delivery workers relaunch the same single-file executable. The installed command is named `cdbm`; no separate Python module is installed.

The application uses the process working directory as its data root. Run it from a stable project directory so that `db_manage/` is consistently resolved. The system-wide `cdbm` binary can be invoked from any directory, but each working directory has its own relative `db_manage/` workspace.

## Requirements

- Linux or a compatible Unix-like environment with Bash and Readline support.
- Python 3.10 or later.
- OpenSSL for local secret encryption at rest, generated HTTPS certificates, and optional encrypted backups.
- `curl` for the `api_request` helper. The lifecycle updater uses `curl` when available and falls back to Python `urllib`.
- Network access only when updating from GitHub or using an HTTP API, webhooks, or external connections.

No third-party Python packages are required. Process supervision, file locking, and some filesystem operations use operating-system facilities such as `fcntl`, `flock`, `/proc`, and GNU-compatible `find`/`readlink`; the release is therefore intended for Linux environments rather than guaranteed portability to every operating system.

## Installation

### Standalone script

Download the v1.0.5 release script:

```bash
mkdir -p ~/custom-db-manager
cd ~/custom-db-manager
curl -fsSL \
  https://raw.githubusercontent.com/afonsoinaciocarreira-cmd/custom-db-manager/refs/tags/v1.0.5/releases/v1.0.5/customdb.sh \
  -o customdb.sh
chmod 700 customdb.sh
./customdb.sh
```

The program creates `db_manage/` in the current working directory. Use a persistent directory and run the CLI as the operating-system account that should own the databases and their secrets. Root privileges are not required for ordinary local database operations.

### Install the `cdbm` system command

Run the lifecycle flag from a normal shell, not from inside the interactive prompt:

```bash
./customdb.sh --install
```

An unprivileged installation uses `~/.local/bin/cdbm`. An installation executed as root uses `/usr/local/bin/cdbm`. The executable is installed with mode `0755`; the installer checks and configures PATH entries in `.bashrc`, `.zshrc`, and `.profile` when needed. Open a new shell or reload the relevant shell configuration after installation.

```bash
cdbm
cdbm --update
cdbm --repair
cdbm --uninstall
```

- `--install` installs or replaces the `cdbm` executable and configures PATH.
- `--update` queries the latest published GitHub release, compares semantic versions, validates the downloaded single-file payload, and atomically updates the installed executable. Git is not required.
- `--repair` validates and restores the executable, permissions, PATH configuration, and `db_manage/` workspace structure.
- `--uninstall` removes the installed executable and the PATH block managed by the installer. It strictly preserves `db_manage/` and all database data.

Each lifecycle flag must be supplied alone at startup. Lifecycle operations are blocked while managed API servers or backup workers are active. Typing one at the interactive prompt is rejected with instructions to run it from the system shell. Lifecycle actions clear the terminal, display the official banner, and stream timestamped status messages before returning to the shell.

The `cdbm` command is available from any directory on the system. The data root remains relative to the current working directory: run it from the same stable workspace to access the same databases. Running it from another directory creates or uses a separate `db_manage/` workspace.

Replacing or updating the executable does not require deleting `db_manage/`. Keep an independent protected copy of each database's `secrets/.secrets_master.key`; application backups deliberately exclude that key.

## Getting Started

Start the standalone script or installed command:

```bash
./customdb.sh
# or, after installation
cdbm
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

Inspect exact workspace storage, including database-level and per-table details:

```text
storage_usage
storage_usage --db=inventory --table=products --json
```

Type `help` at any time to display the command menu. The system-wide lifecycle flags are startup-only options; they are not interactive database commands.

## Command Reference

The following commands are listed in the exact category and command order shown by the program's `help` menu. Syntax mirrors the current help output.

### 🌐 API Interaction

1. `api_status <public|secret>` — Check API server status.
2. `api_start <public|secret>` — Start API server.
3. `api_stop <public|secret> [--force]` — Stop API server.
4. `api_delete <public|secret>` — Delete API files.
5. `api_request <public|secret> <cmd> [--insecure]` — Run a CLI command through the API. TLS verification is enabled by default; `--insecure` is an explicit override.
6. `api_setup <public|secret>` — Configure API and remote-access policy.
7. `api_edit <public|secret>` — Edit API and remote-access policy.
8. `api_permissions <perm> <true|false>` — Manage public API permissions.
9. `api_key <add|remove|list> [key]` — Manage database API keys. Listing masks values.

### 🔔 Webhook Management

1. `webhook_list` — List registered webhooks.
2. `webhook_status <name>` — Show configuration and delivery history.
3. `webhook_start <name>` — Activate a webhook.
4. `webhook_stop <name>` — Pause a webhook.
5. `webhook_delete <name>` — Remove a webhook.
6. `webhook_test <name>` — Send a signed test event.
7. `webhook_setup` — Register a webhook destination.
8. `webhook_edit <name>` — Edit a registered webhook.
9. `webhook_configs <name> [key] [value]` — Inspect or configure a webhook.
10. `webhook_secret <add|remove|list> [key]` — Manage HMAC signing secrets.
11. `webhook_events <event> <true|false>` — Enable or disable an event.

The command interface intentionally removes the older root-level forms `webhook add`, `webhook config`, and `webhook remove`. Use `webhook_setup`, `webhook_configs`, and `webhook_delete` instead.

### 🔗 Connection Management

1. `conn_status <name>` — Check external API status and latency.
2. `conn_delete <name>` — Remove an external connection.
3. `conn_test <name>` — Test endpoint URL and authorization.
4. `conn_setup` — Register an external database API.
5. `conn_edit <name>` — Edit URL or authorization file.
6. `conn_configs <name> [key] [value]` — Inspect or configure a connection.
7. `conn_list` — List registered external connections.
8. `conn_secret <add|remove|list> [key]` — Manage external connection secrets.


### 🧩 Addon Management

1. `addon_list [--available] [--json]` — List installed/discovered addons or inspect available official catalog metadata, compatibility, and newer versions without downloading addon packages.
2. `addon_status <name>` — Display addon metadata, package integrity, permissions, configuration, and worker status.
3. `addon_start <name>` — Start the managed worker of an enabled addon declaring `bot.worker`.
4. `addon_stop <name>` — Stop an active addon worker cleanly.
5. `addon_delete <name>` — Stop the worker and remove the addon package, state, configuration, and encrypted secrets.
6. `addon_install <name|path|url>` — Install or update an official addon by short name, a local `.cdbm-addon` file, or an HTTPS URL.
7. `addon_enable <name>` — Enable an installed addon.
8. `addon_disable <name>` — Disable an addon and stop its active worker without deleting its package or configuration.
9. `addon_configs <name> [key] [value]` — Display all settings, read one key, or set a value. Values are parsed as JSON when valid JSON; otherwise they are stored as strings.
10. `addon_secret <name> <add|remove|list> [key]` — Add a masked/encrypted secret, remove a secret, or list key IDs and partial SHA-256 fingerprints.

All `addon_*` HTTP routes are restricted to the authenticated `secret` API. Addon secret creation and configuration writes require POST. The public API cannot manage addons.

### 📂 Database Management

1. `create_database <name>` — Create a new database.
2. `drop_database <name>` — Delete a database.
3. `rename_database <name> <newname>` — Rename a database.
4. `show_databases` — List all databases.
5. `describe <name>` — Show database metadata and table metrics.
6. `dump_db` — Show full database dump.
7. `use <name>` — Select active database.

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

1. `insert_into <table[,table...]> <column> "<value>" [<column> "<value>"]` — Append data.
2. `select_from <table[,table...]> [--where=column=value] [--order-by=column] [--desc] [--limit=N] [--offset=N]` — Query one or more tables.
3. `search <table[,table...]> <column> "<value>"` — Search records.
4. `index <table> <on|off|rebuild|status>` — Manage the table index.
5. `update <table[,table...]> <column> <old> <new>` — Update records.
6. `delete_from <table[,table...]>` — Delete all records.
7. `delete_record <table[,table...]> <column> <val>` — Delete matching records.

### 📦 Backup Management

1. `backup <name> [--force]` — Create a database backup.
2. `backups` — List backups.
3. `backup_restore <name> [--force]` — Restore a backup.
4. `backup_delete <name> [--force]` — Delete a backup.
5. `backup_schedule <func> <true|false> <interval>` — Schedule backup functions.
6. `backup_configs <key> <value>` — Show or configure backup features.

### 🛠 System

1. `system_terminate [--force]` — Stop processes and reset `db_manage/`.
2. `system_process [kill <managed-process>]` — List or terminate managed processes.
3. `storage_usage [--db=<name>] [--table=<name>] [--column=<name>] [--row=<id>] [--files-only|--summary|--json]` — Inspect exact project and database storage usage.
4. `import <path> [--dry-run]` — Import supported data files.
5. `export [path] [--format json|csv]` — Export the active database.
6. `clear` — Clear screen.
7. `help` — Show this help menu.
8. `exit / quit` — Exit application.

`storage_usage` also accepts `--database` as an alias for `--db`, and `--record` or `--line` as aliases for `--row`. The supported modifiers are `--files-only`, `--summary`, and `--json`. Tab completion includes available filters and workspace names.

## CLI Automation and JSON Output

The Bash entry point supports non-interactive execution through either the standalone script or installed command:

```bash
./customdb.sh --db crm --exec "backup nightly"
cdbm --db crm --exec "select_from customers --where=status=active --order-by=created_at --desc --limit=50" --json
cdbm --db crm --exec "storage_usage --database=crm --table=customers" --json
cdbm --db crm --exec "webhook_list" --json
```

`--db` selects the local database for that invocation. `--exec` accepts one command string. `--json` requests machine-readable output for supported read commands: `addon_list`, `select_from`, `search`, `show_tables`, `webhook_list`, and `storage_usage`. `storage_usage --json` can also be used from the interactive prompt without selecting an active database. JSON responses contain no startup banner or terminal formatting. Unsupported command/flag combinations return an error object.

`select_from` supports repeatable `--where="<column>=<value>"` conditions combined with AND semantics. Every referenced column is validated. Filters are applied before sorting and pagination. `--order-by=<column>` sorts numerically when all non-empty values are numeric; otherwise it sorts using case-insensitive lexical ordering. Ascending is the default and `--desc` reverses the sort. `--limit=N` and `--offset=N` retain their existing pagination behavior. Multiple tables are supported in both interactive and JSON modes.

`storage_usage` supports `--db=<name>` / `--database=<name>`, `--table=<name>`, `--column=<name>`, and `--row=<id>` / `--record=<id>` / `--line=<id>`. Combine filters as needed. `--files-only` shows filesystem entries, `--summary` shows high-level workspace and database totals, and `--json` produces structured output suitable for `jq`.

The same interface can be used from cron jobs, systemd units, and shell scripts. Use a stable working directory (or explicitly change to the intended workspace) before invoking `cdbm`, because `db_manage/` remains relative to the process working directory. Lifecycle flags (`--install`, `--update`, `--repair`, and `--uninstall`) are startup-only operations and cannot be combined with `--db` or `--exec`.

## Multi-Table and Multi-Column Operations

Existing table and data commands accept comma-separated table names. `create_column` and `drop_column` also accept a comma-separated list of columns; the listed columns are applied to each listed table. `select_from` filtering and sorting options are applied to each selected table. Its JSON response contains one result object for a single table or a `tables` array for multiple tables.

```text
create_table users,orders
create_column users,orders email,phone
insert_into users,orders email "user@example.com" phone "555-0100"
select_from users,orders --where=status=active --order-by=created_at --desc
search users,orders email "user@example.com"
update users,clients status active inactive
delete_record users,clients email "user@example.com"
delete_from temp1,temp2
drop_table temp1,temp2
```

Batch operations are executed table by table. They are not a cross-table transaction: if a later table or column fails, earlier changes may already have completed. Validate the target names before running destructive batches.

## HTTP API

Each database can have separate `public` and `secret` API configurations. API setup registers two distinct secret keys. Requests authenticate with the API's configured authorization mechanism; query-string key authentication is disabled by default. Public API permissions can be changed individually, and public read-only mode can be enabled.

API setup and edit also expose **RemoteAccess** (`true` or `false`). It defaults to `false`. Enabling it requires HTTPS. `api_key list` displays key identifiers and partial SHA-256 fingerprints rather than the real key material.

API services are optional. Configure the bind address, port, protocol, keys, and public permissions before starting an API. Protect the API with a firewall and use a certificate whose hostname or IP subject alternative name matches the address used by clients.

The CLI helper is:

```text
api_request <public|secret> <cmd> [--insecure]
```

HTTPS certificate verification is enabled by default. For the generated local HTTPS certificate, the helper supplies the configured local `server.crt` through `--cacert`; for other HTTPS endpoints it uses the host operating system's trusted CA store. `--insecure` is available only as an explicit per-request choice and disables verification for that request. Do not use it as a routine workaround for invalid certificates.

The authenticated API includes database-scoped routes for `describe`, `dump_db`, `show_tables`, and the supported database, table, column, record, backup, API, webhook, and connection operations. The `/describe` response includes each table's record count, column count, index status, and disk footprint. `dump_db` output is unchanged. The unauthenticated health-check endpoint has been removed; API clients must use normal two-key authentication.

The API retains the active-database routing and permission model. The `public` API uses its permission matrix and can be set read-only. The `secret` API is a privileged interface after successful authentication. The API process is bound to the database for which it was configured and cannot select or administer another database through database lifecycle commands.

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

The selectable event catalogue covers the following operations. `webhook_events <event> <true|false>` accepts an individual event, `*`, or a supported group wildcard such as `database.*`, `backup.*`, `api.*`, `webhook.*`, `conn.*`, `addon.*`, or `system.*`.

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
| `addon` | `installed`, `install_failed`, `enabled`, `disabled`, `started`, `start_failed`, `stopped`, `stop_failed`, `config_updated`, `secret_added`, `secret_removed`, `deleted`, `operation_failed` |
| `system` | `process_listed`, `process_list_failed`, `process_killed`, `process_kill_failed`, `terminated`, `terminate_failed` |

A table-specific subscription can be written as `record.inserted`. The suffix filters by the `table` value in the event data. Subscriptions may also be a comma-separated list of event selectors.

### Delivery and logs

Webhook request payloads include the event name, database, UTC event timestamp, application version, and operation data. If a signing secret is assigned, the request includes `X-CustomDB-Signature: sha256=<hex-digest>`.

Delivery attempts are recorded in the database-local `webhooks.log`. Its `time` field uses the operating system's local timezone and UTC offset. The `audit_event` field records `webhook.delivery_succeeded` or `webhook.delivery_failed`. These delivery outcomes are local-only audit records and are deliberately not sent back through webhook fan-out, preventing recursive delivery loops.

Webhook signing secrets are entered through masked input in interactive setup and `webhook_secret add`. The complete `webhook_secrets.json` payload is encrypted at rest with AES-256-CBC/PBKDF2 using the database-local master key. The file remains protected by `0600` permissions and its containing `secrets/` directory by `0700`.

## Addons and Custom Addon Development

Custom DB Manager supports first-party catalog packages and personal or enterprise `.cdbm-addon` builds. Addons are executable Python source packages embedded in a versioned JSON envelope. The engine validates a package before installation, but addons must still be treated as trusted software; the declared permission list is not an operating-system sandbox.

### Official GitHub catalog and explicit installation

Official packages are maintained in the repository root, not inside the versioned release directory:

```text
addons/
└── <addon_id>/
    ├── catalog.json
    ├── <addon_id>.cdbm-addon
    ├── README.md
    └── SECURITY.md
```

`addon_list --available` queries the GitHub Contents API for the root `addons/` directory, inspects each addon's `catalog.json`, and compares its version and `min_cdbm_version` with the running engine and any locally installed version. The catalog manifest contains metadata and the expected package checksum; it is not the executable package. Discovery reads only this metadata and does not download, extract, validate, or install the `.cdbm-addon` payload. No package is transferred or installed until the operator explicitly runs `addon_install <name>`.

For an official addon, use its short directory name:

```text
addon_list --available
addon_install discord-bridge
addon_status discord-bridge
addon_enable discord-bridge
```

The short name resolves to the repository's versioned branch raw HTTPS URL. The client requires normal TLS certificate verification. Custom builds can be installed from a local path or explicit HTTPS URL:

```text
addon_install ./discord-bridge.cdbm-addon
addon_install https://example.invalid/addons/discord-bridge.cdbm-addon
```

The example URL above is illustrative; replace it with a real HTTPS package URL. Custom/unofficial packages are not automatically trusted because they are hosted outside the official catalog. Installation and update do not automatically enable a package. Review it, inspect `addon_status`, and explicitly enable it.

### Automatic drop-in discovery

The engine manages addons under `db_manage/addons/`. At CLI startup and during `_auto_repair_workspace()`, it recursively scans this directory for `.cdbm-addon` files, validates the package format, engine compatibility, checksum, and Python syntax, and registers valid packages in `db_manage/addons/registry.json`. No manual registration command is required. Newly discovered packages are registered disabled. The addon root and addon directories use mode `0700`; managed files use mode `0600`. Symbolic links are not followed during discovery.

A manually copied package can be placed in a subdirectory or directly under `db_manage/addons/`. The package's `addon_id` determines its registry identity. Discovery copies a valid drop-in into the canonical managed location when required and retains the original drop-in source file. Invalid, incompatible, or tampered packages are not registered and are recorded in the addon discovery log.

### `.cdbm-addon` package schema

The package is a single UTF-8 JSON object. The validator requires exactly the following fields; missing and additional fields are rejected:

| Field | Type and contract |
|---|---|
| `format` | String: `custom-db-manager-addon`. |
| `format_version` | Integer: `1` (a JSON boolean is not accepted as an integer). |
| `addon_id` | Lowercase identifier matching `^[a-z][a-z0-9]*(?:-[a-z0-9]+)*$`; it starts with a letter and uses lowercase letters, digits, and single hyphens. |
| `name` | Non-empty human-readable string, maximum 120 characters. |
| `version` | Strict semantic version `MAJOR.MINOR.PATCH`, with no leading zeroes except the number zero. |
| `min_cdbm_version` | Strict semantic version specifying the minimum engine version; installation requires `min_cdbm_version <= APP_VERSION`. |
| `description` | String summary, maximum 500 characters. |
| `permissions` | Unique array containing only declared capabilities from the allow-list below. At least one runtime capability is required. |
| `entrypoint` | Python top-level function identifier. |
| `payload_b64` | Strict Base64 encoding of non-empty UTF-8 Python source, maximum 1 MiB after decoding. |
| `checksum_sha256` | 64-character lowercase hexadecimal SHA-256 digest of the canonicalized core document, excluding this field. |

Allowed permission strings are:

- `webhook.transform` — allow the engine to call the declared entrypoint before delivering outgoing webhook payloads.
- `bot.worker` — allow the engine to start a managed background worker process and provide the worker context functions.
- `database.read` — allow only the database read commands exposed through the worker's `context[
`database.read` — allow the read-only commands in the table below.
- `database.write` — allow the write commands in the table below.
- `secrets.read` — allow `context["get_secret"]` to retrieve one secret that the addon declared by key; it does not expose the complete secret store.

The package must declare at least one runtime capability (`webhook.transform` or `bot.worker`). Additional permissions do not grant any Python-level sandboxing. They gate the engine-provided capabilities, especially the controlled database command interface and secret accessor.

The entrypoint must be a module-level function with this exact signature:

```python
def handle(context, payload=None):
    ...
```

The engine checks this contract with `ast.parse()` and an AST signature inspection. Syntax validation is not a security review or static analysis.

### Canonical SHA-256 calculation

The package checksum is calculated from the complete package document **except** `checksum_sha256`. Serialize that core object using Python's exact canonicalization rules below, encode it as UTF-8, and hash those bytes with SHA-256:

```python
canonical = json.dumps(
    core,
    sort_keys=True,
    ensure_ascii=False,
    separators=(",", ":"),
).encode("utf-8")
checksum_sha256 = hashlib.sha256(canonical).hexdigest()
```

Do not hash the indented on-disk JSON text. Do not include `checksum_sha256` in the hashed object. Do not normalize Unicode, change field names, reorder array elements, or replace `ensure_ascii=False` / compact separators with other JSON settings. The README example below uses the same canonicalization code as the engine validator.

### Runtime entrypoint and context

For `webhook.transform`, the engine loads the validated Python source, calls the entrypoint as `handle(context, payload)`, and supplies the outgoing JSON payload. Return a JSON-serializable dictionary to replace the payload, or return `None` to leave it unchanged. A non-dictionary return or addon exception is logged for that addon and does not abort core webhook delivery.

For `bot.worker`, the managed child process calls `handle(context, None)`. The worker context provides:

| Context member | Purpose |
|---|---|
| `addon_id`, `engine_version`, `permissions` | Addon identity, running engine version, and declared permissions. |
| `config` | The addon's JSON configuration object. |
| `database` | Database associated with the command that started the worker, when one is selected. |
| `should_stop()` | Returns whether the managed worker has received a stop request. |
| `wait(seconds=1.0)` | Interruptible wait, bounded by the engine. |
| `poll_events(timeout=1.0, limit=100)` | Read subscribed database events from the addon's queue. |
| `execute(database, command, args)` | Execute a command only through the engine's read/write allow-lists and matching declared permission. `args` must be a list of strings. |
| `get_secret(key)` | Read one stored addon secret only when `secrets.read` is declared. |
| `destination` | For webhook transformations, safe destination metadata (name, scheme, host, and path). |

Worker event subscriptions are configured through the addon's `events` configuration key as an array of event names or wildcards. When the key is not set, the engine uses its default event groups. Set an empty array to subscribe to no events. Events are queued locally in `events.jsonl` and consumed through `poll_events`.

The `database.read` command allow-list is `describe`, `dump_db`, `show_tables`, `show_columns`, `select_from`, and `search`; `index <table> status` is also read-only. The `database.write` allow-list is `insert_into`, `update`, `delete_from`, `delete_record`, `create_table`, `drop_table`, `rename_table`, `create_column`, `drop_column`, and `rename_column`; `index <table> on|off|rebuild` is also permitted. Every command is bound to an existing database name passed to the context function. Commands outside these lists are rejected.

### Complete manual build from scratch

This example creates a small addon that can transform webhook event payloads and run a worker that listens for database events. It uses no third-party Python modules.

**1. Create the Python handler.**

```bash
cat > discord_bridge.py <<'PYTHON'
def handle(context, payload=None):
    if payload is None:
        while not context["should_stop"]():
            for event in context["poll_events"](timeout=1.0, limit=100):
                print(event["event"], flush=True)
        return None

    result = dict(payload)
    result["source"] = "discord-bridge"
    return result
PYTHON
```

**2. Build the exact package fields and checksum.** Run this from the directory containing `discord_bridge.py`:

```bash
python3 - <<'PYTHON'
import base64
import hashlib
import json
from pathlib import Path

source = Path("discord_bridge.py").read_text(encoding="utf-8")
core = {
    "format": "custom-db-manager-addon",
    "format_version": 1,
    "addon_id": "discord-bridge",
    "name": "Discord Bridge",
    "version": "1.0.0",
    "min_cdbm_version": "1.0.5",
    "description": "Example webhook transformer and database event worker.",
    "permissions": ["webhook.transform", "bot.worker"],
    "entrypoint": "handle",
    "payload_b64": base64.b64encode(source.encode("utf-8")).decode("ascii"),
}
canonical = json.dumps(
    core, sort_keys=True, ensure_ascii=False, separators=(",", ":")
).encode("utf-8")
package = dict(core)
package["checksum_sha256"] = hashlib.sha256(canonical).hexdigest()
Path("discord-bridge.cdbm-addon").write_text(
    json.dumps(package, ensure_ascii=False, indent=2) + "\n",
    encoding="utf-8",
)
PYTHON
```

**3. Install, inspect, enable, and start the addon.**

```text
addon_install ./discord-bridge.cdbm-addon
addon_status discord-bridge
addon_enable discord-bridge
addon_start discord-bridge
system_process
```

Use `addon_stop discord-bridge` to stop the worker and `addon_disable discord-bridge` to disable the addon. `addon_delete discord-bridge` removes its managed package, state, configuration, and encrypted credentials. The example's permissions do not include database access or secret access; add `database.read`, `database.write`, or `secrets.read` only when the code genuinely needs those engine-provided capabilities, then rebuild the checksum.

**4. Publish an official catalog entry.** For an official repository addon, place the `.cdbm-addon`, its `README.md`, and its `SECURITY.md` under `addons/<addon_id>/`. Add a `catalog.json` file with exactly these metadata fields:

```json
{
  "format": "custom-db-manager-addon-catalog",
  "format_version": 1,
  "addon_id": "discord-bridge",
  "name": "Discord Bridge",
  "version": "1.0.0",
  "min_cdbm_version": "1.0.5",
  "description": "Example webhook transformer and database event worker.",
  "permissions": ["webhook.transform", "bot.worker"],
  "checksum_sha256": "<copy the package checksum_sha256 value>",
  "package_file": "discord-bridge.cdbm-addon"
}
```

The catalog metadata file is inspected by `addon_list --available`; the package file is transferred only when a user explicitly executes `addon_install discord-bridge`. Keep the manifest version, minimum engine version, permissions, and checksum synchronized with the package.

### Configuration and secrets

`addon_configs <name>` displays the full configuration object. `addon_configs <name> <key>` reads one key; adding `<value>` stores the value, parsing valid JSON values as JSON and other values as strings. Worker event subscriptions are set through the `events` key, for example:

```text
addon_configs discord-bridge events '["record.inserted", "database.*"]'
```

`addon_secret <name> add <key>` prompts for the secret with masked terminal input. `addon_secret <name> remove <key>` deletes it. `addon_secret <name> list` displays only key identifiers and partial SHA-256 fingerprints. The secret values are encrypted at rest in each addon's `secrets.enc` file; the master key is stored separately under `db_manage/addons/`.

Addon packages, runtime configuration, worker state, and encrypted secret stores are managed under `db_manage/addons/`. Addon secret stores are outside database-specific backups and exports; preserve the addon secret master key and any required addon configuration separately when planning disaster recovery.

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

Where configured, restore verifies checksums and signatures before extracting data. Backups exclude `.cdbm` authorization files, target-side remote-access state, source connection records, connection secret stores, the per-database `.secrets_master.key`, backup encryption and manifest key files, runtime PID files, logs, and nested backup archives. After restoring a backup, re-register external connections and re-create remote authorization through the target API as required.

API configuration and encrypted API key values, database key registries, webhook definitions, and encrypted webhook signing secrets may be included in the archive. They remain encrypted at rest in the archive, but the master key is not included. An in-place restore preserves the database's current master key. To restore encrypted secrets on a different host or into a clean workspace, securely transfer the matching `.secrets_master.key` from an independent protected copy before first access. Without the matching key, encrypted secrets cannot be decrypted. The application will refuse to silently generate a replacement key when it detects encrypted data without its key.

Exports intentionally omit local secret files and the master key. Treat every backup and export as sensitive. Backup encryption, integrity verification, and signed manifests are configurable; they are not all enabled by default. Store backup encryption, manifest, and database master keys separately and securely. Losing a required key can make encrypted data or backups unrecoverable.

## Storage Model

The default storage root is `db_manage/` relative to the directory from which the CLI is launched. Each database has its own metadata file, table directories, API configuration, secrets, backups, and command history. Addons are managed separately in the workspace-level `db_manage/addons/` directory, not inside an individual database. Table operations use file locks and atomic writes to reduce corruption when multiple local processes access the same database.

The application encrypts `database.cfg`, `secrets.env`, `webhook_secrets.json`, and `conn_secrets.json` as complete file payloads using OpenSSL AES-256-CBC with PBKDF2. `SecretKey1` and `SecretKey2` values in API configuration files are encrypted individually; non-secret API settings remain readable configuration fields. Secret reads decrypt in memory, and writes encrypt before atomically publishing the file. Existing plaintext v1.0.3 files migrate to encrypted format on first access.

Each database has a random master key at `secrets/.secrets_master.key` with mode `0600`. The key is excluded from exports and backup archives. Keep an independent secure copy if secrets must be recoverable on another host. The encryption scheme uses CBC mode and does not provide authenticated encryption; protect file integrity and access to the entire workspace.

External connection records, connection secrets, and `.cdbm` authorization copies are stored per database and intentionally omitted from backup archives. Addon packages, configuration, worker state, addon secret stores, and the addon secret master key are workspace-level items and are not included in database-specific backup archives or exports. API and webhook configuration files retained in backups may contain encrypted secret material. Protect backup files as credential-bearing data.

`storage_usage` measures the current project/workspace root without following symbolic links. Filesystem totals use exact raw file sizes; the report also shows database directory entries, table disk footprints, UTF-8 column-definition/value footprints, and serialized JSONL record sizes. Column and row logical measurements are breakdowns of stored data and should not be added again to the physical filesystem totals.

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
│       │   ├── .secrets_master.key  (0600; excluded from backups and exports)
│       │   ├── encrypted database.cfg and secrets.env
│       │   ├── api and backup configuration
│       │   ├── webhooks.json
│       │   ├── encrypted webhook_secrets.json
│       │   ├── webhook_events.json
│       │   ├── connections.json
│       │   ├── encrypted conn_secrets.json
│       │   ├── connection-<name-hash>-<file-hash>.cdbm
│       │   └── remote_access_<public|secret>.json  (target side)
│       ├── backups/
│       └── webhooks.log
└── runtime/
    └── .cli_history  (before a database is selected)
```

The actual layout also contains lock files, backup worker metadata, API process files, table storage metadata, and addon queue/lock files.

## Operational Best Practices

- Run the program from a stable working directory and use a dedicated operating-system account.
- Keep `db_manage/` and especially every database `secrets/` directory private.
- Install `cdbm` with the least privilege required; use the unprivileged `~/.local/bin` target for ordinary accounts.
- Keep an independent, encrypted/offline copy of each database's `.secrets_master.key`. Do not place it inside the same backup archive or source repository as the database.
- Use HTTPS with a trusted certificate for API services exposed beyond localhost.
- Keep remote access disabled unless a source instance genuinely needs it.
- Store `.cdbm` files and backup encryption keys separately from source code and shared folders.
- Use specific webhook subscriptions rather than `*` when an endpoint only needs a subset of events.
- Enable backup integrity checking and encryption for sensitive datasets, then test restoration regularly.
- Review `webhooks.log` and the event stream after changing webhook, connection, or addon configuration.
- Install addons only from code sources you have reviewed; package checksums validate internal consistency, not publisher identity.
- Declare only the addon permissions that its worker or webhook handler needs, and monitor workers through `system_process`.
- Stop addon workers before lifecycle changes; active addon workers are included in lifecycle safeguards.
- Keep an independent protected copy of `db_manage/addons/.addon_secrets_master.key` if addon credentials must be recoverable.
- Use `--force` only when the consequences of a restore or deletion are understood.
- Run `cdbm --repair` from the shell when restoring the executable or managed workspace; periodic automatic repair is silent while the installed command and its managed services are running.

## Known Limitations

- The storage engine is file-based and does not implement full SQL, relational constraints, database-wide transactions, replication, clustering, or high availability.
- Multi-table and multi-column batches execute sequentially and are not atomic across all affected tables.
- The storage inspector reports file `st_size` and logical UTF-8/JSONL byte lengths; it does not estimate filesystem allocation blocks, compression ratios, or device-level wear.
- Storage inspection is scoped to the current working-directory workspace and deliberately does not follow symbolic links. A system-installed executable outside that workspace is not traversed or counted.
- AES-256-CBC with PBKDF2 encrypts local secret files but does not provide authenticated encryption. Keep the protected workspace and master key safe from unauthorised modification.
- Losing a database's `.secrets_master.key` makes that database's encrypted local secrets unrecoverable unless the matching key is restored from an independent copy. The key is intentionally absent from database backups and exports.
- The automatic repair loop fixes managed filesystem structure and permissions; it is not a general database consistency checker or a substitute for backups.
- The lifecycle updater validates version, syntax, and embedded payload structure over HTTPS, but release artifacts are not independently verified with a published cryptographic signature.
- `api_request --insecure` intentionally bypasses TLS verification for that request; use it only when the operator accepts the risk.
- CDBM remote execution uses a fixed allow-list. It is not SSH, a general remote shell, or an unrestricted command tunnel.
- Remote backup restore and deletion require explicit force flags; remote import/export requires explicit paths.
- Webhook delivery outcomes are logged locally rather than re-emitted as webhook events to avoid recursive delivery.
- TLS certificates must be trusted by connecting clients. The automatically generated self-signed certificate is intended for initial local development, not as a production trust configuration.
- Addons execute Python code as the operating-system account running Custom DB Manager. The declared permission set gates only engine-provided capabilities; it is not a process sandbox and does not prevent arbitrary Python or operating-system actions. Install only reviewed and trusted addon code.
- `ast.parse()` checks Python syntax and the declared entrypoint shape; it is not static security analysis or proof of safe behavior.
- Addon SHA-256 checksums detect package-content mismatch but are not publisher signatures. HTTPS protects transport to the repository endpoint; it does not independently prove who authored or reviewed an addon.
- Addon secret encryption uses AES-256-CBC/PBKDF2 and does not provide authenticated encryption. Loss of `db_manage/addons/.addon_secrets_master.key` makes encrypted addon credentials unrecoverable unless the matching key is restored.
- Addon secret stores and their master key are excluded from database-specific backups and exports.
- The application has not been independently certified as a secure database server or subjected to a third-party penetration test.

## Security

See [SECURITY.md](SECURITY.md) for the threat model, addon trust model, secret handling, remote authorization format, network exposure guidance, vulnerability reporting, and known security boundaries.

## Version and Distribution

- **Application version:** `1.0.5`
- **Release directory:** `releases/v1.0.5/`
- **Primary standalone file:** `customdb.sh`
- **Installed command:** `cdbm`
- **Architecture:** single Bash file with embedded Python source.
- **Release tag:** [v1.0.5](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/releases/tag/v1.0.5)
- **Installation source:** [releases/v1.0.5/customdb.sh](https://raw.githubusercontent.com/afonsoinaciocarreira-cmd/custom-db-manager/refs/tags/v1.0.5/releases/v1.0.5/customdb.sh)

The release package consists of `customdb.sh`, this README, and `SECURITY.md`.