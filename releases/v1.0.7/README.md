# Custom DB Manager

**Version 1.0.7 — Workspace Configuration UX & Runtime Reliability Edition**

[![Version](https://img.shields.io/badge/version-1.0.7-blue.svg)](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/releases/tag/v1.0.7)
[![Runtime](https://img.shields.io/badge/runtime-Bash%20%2B%20Python-3776AB.svg)](https://www.gnu.org/software/bash/)
[![Architecture](https://img.shields.io/badge/architecture-bash%20%2B%20package-success.svg)](#architecture)
[![Remote Access](https://img.shields.io/badge/remote%20access-CDBM%20%2B%20HTTPS-0A7B83.svg)](#external-database-connections)
[![Webhooks](https://img.shields.io/badge/webhooks-HMAC--SHA256-orange.svg)](#webhooks)
[![Addons](https://img.shields.io/badge/addons-native%20%2B%20legacy-8A2BE2.svg)](#addons-and-custom-addon-development)

Custom DB Manager is a local-first database management CLI distributed as one self-contained Bash file with its Python service layer embedded in the same file. It provides file-based databases, interactive administration, an optional HTTP API, signed webhooks, managed backups, portable data interchange, authenticated connections between Custom DB Manager instances, workspace file and directory operations, and a versioned addon runtime supporting both legacy Python packages and the native CDBM addon language.

The application does not require a separate Python module, a third-party Python package, a hosted control plane, or a database server process for local storage.

**Repository:** [afonsoinaciocarreira-cmd/custom-db-manager](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager)  
**Release:** [v1.0.7](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/releases/tag/v1.0.7)

---

## Table of Contents

- [What's New in v1.0.7](#whats-new-in-v107)
- [Overview](#overview)
- [Key Capabilities](#key-capabilities)
- [Architecture](#architecture)
- [Requirements](#requirements)
- [Installation](#installation)
- [Getting Started](#getting-started)
- [Command Reference](#command-reference)
- [CLI Automation and JSON Output](#cli-automation-and-json-output)
- [Workspace Directory and File Management](#workspace-directory-and-file-management)
- [Multi-Target Operations](#multi-target-operations)
- [HTTP API](#http-api)
- [External Database Connections](#external-database-connections)
- [Webhooks](#webhooks)
- [Addons and Custom Addon Development](#addons-and-custom-addon-development)
- [Native Addon Language](#native-addon-language)
- [Native Addon CLI](#native-addon-cli)
- [Native Package Builder and Source Archival](#native-package-builder-and-source-archival)
- [Data Import and Export](#data-import-and-export)
- [Backup and Recovery](#backup-and-recovery)
- [Storage Model](#storage-model)
- [Directory Structure](#directory-structure)
- [Operational Best Practices](#operational-best-practices)
- [Known Limitations](#known-limitations)
- [Security](#security)
- [Version and Distribution](#version-and-distribution)

---

## What's New in v1.0.7

### Workspace Configuration UX and Documentation

- **Interactive directory configuration:** `config_dir` without modification parameters now opens a structured terminal menu showing the current permission mode, visibility, quota, synchronization flag, description, size, and modification time.
- **Interactive file configuration:** `config_files` without modification parameters now opens a structured terminal menu showing permission mode, visibility, synchronization flag, description, tags, file size, and modification time.
- **Consistent updates:** menu selections use the same validated metadata update path as positional configuration commands. Existing `config_dir`, `config_files`, `--sync=`, and `--json` command forms remain available.
- **Sorting example correction:** the workspace documentation now uses `quota_bytes` as a valid directory ordering field and records the v1.0.6 documentation correction beside the example.

### API Production Mode and Workspace Root Enforcement

- **Production API responses:** when `ApiDebug=false`, success and error responses omit internal API metadata, debug fields, tracebacks, stack details, and server-version disclosure. Error payloads contain the essential status and human-readable error message.
- **HTTP error normalization:** default HTTP handler errors use the same production response policy instead of emitting the server's diagnostic HTML page.
- **Stable project root:** the installed `cdbm` executable now resolves and enters its recorded project root before running commands. Its adjacent `cdbm.root` sidecar stores the canonical root path; the current caller directory no longer determines where `db_manage/` is created.
- **Standalone root selection:** a standalone script in a repository resolves the project root from repository markers; a standalone copy outside a repository uses its own containing directory.

### Native Addon Build and CLI Runtime

- **Centralized package output:** `--build-addon` writes the canonical `.cdbm-addon` package and `catalog.json` beneath the project-level `addons/<addon_id>/` directory, while retaining the managed runtime copy under `db_manage/addons/`.
- **Centralized source archive:** the original `.py` source is automatically archived under `addon-backup/<addon_id>/<version>/`; no manual file movement is required.
- **Isolated addon CLI:** `addon_start` opens an addon with `addon.cli` in a separate terminal emulator process or a new tmux window. The main Custom DB Manager prompt remains available.

### Compatibility and Release Notes

- Existing database storage, commands, APIs, webhook flows, backups, external connections, legacy addon packages, and the `.cdbm-addon` package envelope remain supported.
- The native addon language, permission checks, execution authorization, and database-selection consent checks remain in effect. Terminal separation is a process/UI isolation improvement, not an operating-system security sandbox.
- The official release package consists of `customdb.sh`, the `lib/cdbm/` Python package, `README.md`, and `SECURITY.md`.

---

## Overview

Custom DB Manager is designed for local administration and lightweight automation where a full database server is unnecessary. The CLI manages independent databases under a single, resolved project root. Each database stores its own tables, configuration, encrypted local secret files, API credentials, webhook definitions, connection records, history, backup metadata, and workspace files.

The `.db` file is database metadata; table records are stored in the managed table directories. The storage engine uses local files, table-level locks, and atomic file replacement to coordinate normal CLI and API operations. Database-local secrets are encrypted at rest using OpenSSL AES-256-CBC with PBKDF2 and a protected per-database master key.

The HTTP API and remote-connection listener are optional. A local database remains usable without starting either service. The executable can be run as the standalone `customdb.sh` file or installed as the `cdbm` command.

Custom DB Manager is not a SQL server, SQL parser, distributed database, or high-availability cluster. Its commands form a deliberately small administrative and data-operation interface.

## Key Capabilities

- Bash CLI with a modular Python service package in `lib/cdbm/`.
- Per-database file-based storage and isolated configuration.
- Interactive command prompt with Readline history and context-aware completion.
- Non-interactive command execution for scripts, scheduled tasks, and automation.
- System-wide `cdbm` command installation with update, repair, and uninstall lifecycle flags.
- A pinned project root for the installed command, independent of the caller's current working directory.
- AES-256-CBC/PBKDF2 encryption at rest for selected database-local secret files and API key fields.
- Multi-table and multi-column operations using comma-separated names.
- Filtered, sorted, paginated queries with text and JSON output.
- Database-scoped workspace directories and files with path-boundary enforcement.
- Directory and file metadata, synchronization flags, directory byte quotas, and storage usage metrics.
- Interactive workspace configuration menus with a parameter-based and JSON-compatible alternative.
- Optional public and secret HTTP APIs with two-key authentication and configurable public permissions.
- A production API response mode that suppresses internal diagnostic details when `ApiDebug=false`.
- HTTPS-authenticated external database connections using `.cdbm` authorization files.
- Remote execution limited to registered commands and declared scopes.
- HMAC-SHA256 webhook delivery with retries and local delivery logs.
- Validated `.cdbm-addon` packages, official catalog discovery, automatic drop-in registration, webhook transformation hooks, and managed event workers.
- A native addon language with a permission-gated engine action library.
- Native addon CLI sessions launched in a separate terminal process.
- Embedded Python AST-to-native package builder with centralized package output and source archival.
- Per-addon JSON configuration and separately encrypted addon credential stores.
- Auditable success and failure events for supported resources.
- JSON/CSV import and export.
- Database backups with optional compression, encryption, integrity checks, signatures, retention, and scheduling.

## Architecture

The distributed program is `customdb.sh` plus the Python package in `lib/cdbm/`. Bash provides the interactive shell, startup flow, Readline bindings, lifecycle flags, root resolution, and process entry points. Bash starts the package with `python3 -m cdbm`, with `lib/` on `PYTHONPATH`; the package is not installed into the system Python.

The Python layer is responsible for storage operations, locks, encrypted secret-file access, import/export, backup handling, webhooks, addon validation and execution, the native addon interpreter, package building, managed addon workers, HTTP APIs, storage inspection, and remote authorization. API servers, backup workers, webhook-delivery workers, and addon workers relaunch the Bash driver, which starts the package again. The installed command `cdbm` finds its package in `<prefix>/share/custom-db-manager/lib/`, next to its `bin/` directory.

The installed `cdbm` executable resolves its project root before processing a command and changes to that directory. The installer stores the canonical absolute path in a sidecar file adjacent to the executable (`cdbm.root`). The sidecar is written with mode `0600`. The `db_manage/` workspace and project-level addon directories are therefore anchored to the installation's recorded project root, not to whichever directory happened to launch `cdbm`.

When `customdb.sh` is run directly from a repository checkout, the nearest ancestor containing `.git` or a `releases/` directory is treated as the project root. A standalone copy outside a repository uses the directory containing the script. An older installed `cdbm` without a root sidecar initializes a stable fallback under `${XDG_DATA_HOME:-$HOME/.local/share}/custom-db-manager`; existing workspaces in former caller directories are not automatically moved.

The Bash driver and the `cdbm` package form one program. The API server, backup workers, webhook workers, and addon workers invoke the same driver and inherit the resolved project root. The package must stay with the driver: the checkout's `lib/` directory, or the installed share directory.

## Requirements

- Linux or a compatible Unix-like environment with Bash and Readline support.
- Python 3.10 or later.
- OpenSSL for local secret encryption at rest, generated HTTPS certificates, and optional encrypted backups.
- `curl` for the `api_request` helper. The lifecycle updater uses `curl` when available and falls back to Python `urllib`.
- A terminal emulator for opening a graphical/separate `addon.cli` session, or an active tmux session for the tmux fallback.
- Network access only when updating from GitHub or using an HTTP API, webhooks, or external connections.

No third-party Python packages are required. Process supervision, file locking, and some filesystem operations use operating-system facilities such as `fcntl`, `flock`, `/proc`, and GNU-compatible `find`/`readlink`; the release is therefore intended for Linux environments rather than guaranteed portability to every operating system.

## Installation

### Standalone script

Get the v1.0.7 release. The script needs its `lib/cdbm/` package, so take the whole release directory from the tag (the repository's source archives omit `releases/`):

```bash
git clone --depth 1 --branch v1.0.7 https://github.com/afonsoinaciocarreira-cmd/custom-db-manager.git
cd custom-db-manager/releases/v1.0.7
chmod 700 customdb.sh
./customdb.sh
```

A standalone copy outside a repository uses its containing directory as the project root. When the script is inside the project checkout, it resolves the project root from the repository markers described above. Run the program as the operating-system account that should own the databases and their secrets. Root privileges are not required for ordinary local database operations.

### Install the `cdbm` system command

Run the lifecycle flag from a normal shell, not from inside the interactive prompt:

```bash
./customdb.sh --install
```

An unprivileged installation uses `~/.local/bin/cdbm`. An installation executed as root uses `/usr/local/bin/cdbm`. The executable is installed with mode `0755`; the installer checks and configures PATH entries in `.bashrc`, `.zshrc`, and `.profile` when needed. It also writes the project-root sidecar adjacent to the installed executable. Open a new shell or reload the relevant shell configuration after installation.

```bash
cdbm
cdbm --update
cdbm --repair
cdbm --uninstall
```

- `--install` installs or replaces the `cdbm` executable and its `lib/cdbm/` package, records the resolved project root, and configures PATH.
- `--update` queries the latest published GitHub release, compares semantic versions, downloads the release's script and `lib/cdbm/` package, validates both, and then replaces the installed executable and package. Git is not required.
- `--repair` validates and restores the executable, permissions, PATH configuration, and `db_manage/` workspace structure. It preserves an existing root sidecar.
- `--uninstall` removes the installed executable, its root sidecar, and the PATH block managed by the installer. It preserves `db_manage/` and all database data.

Each lifecycle flag must be supplied alone at startup. Lifecycle operations are blocked while managed API servers or backup workers are active. Typing one at the interactive prompt is rejected with instructions to run it from the system shell. Lifecycle actions clear the terminal, display the official banner, and stream timestamped status messages before returning to the shell.

After installation, `cdbm` can be invoked from any directory and still accesses the same project workspace. It no longer creates a new `db_manage/` tree in the caller's current directory. For an older installation that has no `cdbm.root` sidecar, the first v1.0.7 launch uses the stable XDG fallback described in [Architecture](#architecture); copy any required legacy database workspace into that root before using it. The updater does not guess which historical caller directory should be migrated.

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

Create a workspace folder and file:

```text
create_dir exports/reports --force
create_file exports/reports/summary.txt --content="Inventory summary"
show_files exports/reports --json
```

Inspect exact workspace storage, including database-level and per-table details:

```text
storage_usage
storage_usage --db=inventory --table=products --json
```

Type `help` at any time to display the command menu. The system-wide lifecycle flags are startup-only options; they are not interactive database commands.

## Command Reference

The following commands are listed in the exact category and command order shown by the program's `help` menu. The default `help` page is page 1; use `help --page=2` for Directory and Files commands.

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

1. `addon_list [--available] [--json]` — List installed/discovered addons or inspect available official catalog metadata, compatibility, runtime, and newer versions without downloading addon packages.
2. `addon_status <name>` — Display addon metadata, package integrity, permissions, runtime, configuration, and worker status.
3. `addon_start <name>` — Authorize and start an enabled addon worker or open an isolated addon CLI terminal.
4. `addon_stop <name>` — Stop an active addon worker cleanly.
5. `addon_delete <name>` — Stop the worker and remove the addon package, state, configuration, and encrypted secrets.
6. `addon_install <name|path|url>` — Install or update an official addon by short name, a local `.cdbm-addon` file, or an HTTPS URL.
7. `addon_enable <name>` — Enable an installed addon.
8. `addon_disable <name>` — Disable an addon and stop its active worker without deleting its package or configuration.
9. `addon_configs <name> [key] [value]` — Display the full settings object, read one key, or set a value. Values are parsed as JSON when valid JSON; otherwise they are stored as strings.
10. `addon_secret <name> <add|remove|list> [key]` — Add a masked/encrypted secret, remove a secret, or list key IDs and partial SHA-256 fingerprints.

All `addon_*` HTTP routes are restricted to the authenticated `secret` API. Secret creation and configuration writes require POST. The public API cannot manage addons.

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
3. `storage_usage [--db=<name>] [--table=<name>] [--column=<name>] [--row=<id>] [--files-only|--summary|--json]` — Inspect exact project, database, table, and workspace storage usage.
4. `import <path> [--dry-run]` — Import supported data files.
5. `export [path] [--format json|csv]` — Export the active database.
6. `clear` — Clear screen.
7. `help` — Show this help menu.
8. `exit / quit` — Exit application.

`storage_usage` also accepts `--database` as an alias for `--db`, and `--record` or `--line` as aliases for `--row`. The supported modifiers are `--files-only`, `--summary`, and `--json`. Tab completion includes available filters and workspace names.

### 📁 Directory

1. `create_dir <dir[,dir...]> [--force]` — Create one or more workspace directories. `--force` creates missing parent directories and can reset an existing empty directory definition.
2. `drop_dir <dir[,dir...]> [--force]` — Delete one or more directories. Non-empty directories require `--force`, which recursively removes them without an interactive confirmation.
3. `move_dir <src[,src...]> <dest> [--force]` — Move one or more directories to a target directory or path. An existing target requires `--force`.
4. `rename_dir <old> <new> [--force]` — Rename a directory. An existing target requires `--force`.
5. `show_dir [dir[,dir...]] [--where=key=value] [--order-by=field] [--desc] [--limit=N] [--offset=N] [--json]` — List directories or inspect directory contents and metadata with filtering, ordering, and pagination.
6. `config_dir [dir[,dir...]] [key] [value] [--sync=<true|false>] [--json]` — Inspect or configure directory metadata. Supported keys are `permissions`, `visible`, `quota_bytes`, `sync`, and `description`.

### 📄 Files

1. `create_file <file[,file...]> [--content="<data>"] [--force]` — Create files, optionally with inline UTF-8 content. `--force` creates missing parents and permits overwriting an existing file.
2. `drop_file <file[,file...]> [--force]` — Delete files. `--force` bypasses confirmation and ignores missing-file warnings.
3. `move_file <src[,src...]> <dest> [--force]` — Move one or more files to a target directory or path. An existing target requires `--force`.
4. `rename_file <old> <new> [--force]` — Rename a file. An existing target requires `--force`.
5. `show_files [file[,file...]] [--where=key=value] [--order-by=field] [--desc] [--limit=N] [--offset=N] [--json]` — List files or inspect file content and metadata, including size, timestamps, and permissions.
6. `edit_file <file[,file...]> [--set="<content>"] [--append="<content>"] [--replace="<old>" "<new>"] [--force]` — Open the configured interactive editor or apply non-interactive content mutations.
7. `config_files [file[,file...]] [key] [value] [--sync=<true|false>] [--json]` — Inspect or configure file metadata. Supported keys are `permissions`, `visible`, `sync`, `description`, and `tags`.

## CLI Automation and JSON Output

The Bash entry point supports non-interactive execution through either the standalone script or installed command:

```bash
./customdb.sh --db crm --exec "backup nightly"
cdbm --db crm --exec "select_from customers --where=status=active --order-by=created_at --desc --limit=50" --json
cdbm --db crm --exec "show_files exports --order-by=size_bytes --desc" --json
cdbm --db crm --exec "config_dir reports --json" --json
cdbm --db crm --exec "webhook_list" --json
```

`--db` selects the local database for that invocation. `--exec` accepts one command string. `--json` requests machine-readable output for supported read/configuration commands: `addon_list`, `select_from`, `search`, `show_tables`, `webhook_list`, `storage_usage`, `show_dir`, `config_dir`, `show_files`, and `config_files`. JSON responses contain no startup banner or terminal formatting. Unsupported command/flag combinations return a standard error object.

JSON is intended for command output and automation; it does not convert arbitrary interactive prompts into non-interactive operations. `select_from` supports repeatable `--where="<column>=<value>"` conditions combined with AND semantics. Every referenced column is validated. Filters are applied before sorting and pagination. `--order-by=<column>` sorts numerically when all non-empty values are numeric; otherwise it sorts using case-insensitive lexical ordering. Ascending is the default and `--desc` reverses the sort. `--limit=N` and `--offset=N` retain their existing pagination behavior.

`show_dir` and `show_files` accept `--where=key=value`, `--order-by=field`, `--desc`, `--limit=N`, and `--offset=N`. `--json` emits a structured response. `config_dir` and `config_files` can return configuration in JSON while reading or updating supported metadata keys. Use the same CLI interface from cron jobs, systemd units, and shell scripts; the project root remains stable regardless of the caller's current directory.

## Workspace Directory and File Management

Directory and file commands operate on the selected database's workspace root:

```text
db_manage/database/<database>/workspace/
```

Select a database with `use <name>` before running workspace commands. The workspace is separate from the database engine's internal `tables/`, `secrets/`, `api/`, and `backups/` paths. It is intended for user-managed documents, exports, attachments, and project files.

All supplied paths are relative to this workspace. Absolute paths, Windows drive paths, `..` path components, and symbolic links are rejected. Resolved targets must remain inside the workspace root. File content is UTF-8 text for `create_file` and non-interactive `edit_file` operations. `show_files` can display text content for a named file subject to the runtime's bounded content-read size.

Directory configuration keys:

| Key | Purpose |
|---|---|
| `permissions` | Apply an octal filesystem mode, such as `700` or `0750`. |
| `visible` | Store the visibility metadata flag. |
| `quota_bytes` | Set a non-negative byte quota for a directory; the current tree must fit. |
| `sync` | Track the synchronization metadata flag. |
| `description` | Store a descriptive metadata string. |

File configuration keys:

| Key | Purpose |
|---|---|
| `permissions` | Apply an octal filesystem mode, such as `600` or `0640`. |
| `visible` | Store the visibility metadata flag. |
| `sync` | Track the synchronization metadata flag. |
| `description` | Store a descriptive metadata string. |
| `tags` | Store comma-separated tags as a metadata array. |

When `config_dir` or `config_files` is invoked without a property/value modification, the interactive terminal displays the current values and a numbered property menu. Select a property, enter its new value, and repeat to edit additional metadata. Press Enter or choose `0` to leave the menu. Enter `--` to clear a text value. Existing positional updates and `--sync=` remain available. Use `--json` for a non-interactive structured inspection; when standard input or output is not a TTY, the command prints the current metadata instead of opening a prompt.

Examples:

```text
create_dir reports/annual --force
create_dir reports/monthly,reports/quarterly --force
create_file reports/annual/summary.txt --content="Annual report"
edit_file reports/annual/summary.txt --append="\nApproved"
config_dir reports/annual quota_bytes 10485760 --json
config_dir reports/annual --sync=true --json
config_files reports/annual/summary.txt permissions 600 --json
show_dir reports --order-by=quota_bytes --desc --json
show_files reports --where=visible=true --limit=25 --json
move_file reports/annual/summary.txt reports/quarterly --force
```

*Note: Due to a technical oversight by the developer in the v1.0.6 documentation, `--order-by=size` was mistakenly listed in the `show_dir` example; directory ordering uses valid directory metadata fields such as `quota_bytes`.*

## Multi-Target Operations

Commands that accept comma-separated names process each target sequentially. This applies to supported table, column, directory, file, inspection, and configuration operations. For example:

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
create_dir reports/annual,reports/monthly --force
create_file reports/annual/a.txt,reports/monthly/b.txt --content="pending"
```

Batch operations are executed target by target. They are not a transaction across all affected tables, directories, or files: if a later target fails, earlier changes may already have completed. Validate the target names before running destructive batches.

## HTTP API

Each database can have separate `public` and `secret` API configurations. API setup registers two distinct secret keys. Requests authenticate with the API's configured authorization mechanism; query-string key authentication is disabled by default. Public API permissions can be changed individually, and public read-only mode can be enabled.

API setup and edit also expose **RemoteAccess** (`true` or `false`). It defaults to `false`. Enabling it requires HTTPS. `api_key list` displays key identifiers and partial SHA-256 fingerprints rather than the real key material.

API services are optional. Configure the bind address, port, protocol, keys, and public permissions before starting an API. Protect the API with a firewall and use a certificate whose hostname or IP subject alternative name matches the address used by clients.

The CLI helper is:

```text
api_request <public|secret> <cmd> [--insecure]
```

HTTPS certificate verification is enabled by default. For the generated local HTTPS certificate, the helper supplies the configured local `server.crt` through `--cacert`; for other HTTPS endpoints it uses the host operating system's trusted CA store. `--insecure` is available only as an explicit per-request choice and disables verification for that request. Do not use it as a routine workaround for invalid certificates.

The authenticated API includes database-scoped routes for existing database, table, column, record, backup, API, webhook, and connection operations, plus directory and file workspace operations. Workspace routes resolve their targets within the selected database's `workspace/` directory. Public API permissions for write operations default to `false`; an operator must explicitly enable the required permissions. Public read-only mode blocks mutations. Configuration inspection remains read-only, while metadata changes are treated as writes.

### Production response mode (`ApiDebug=false`)

When API configuration sets `ApiDebug=false`, the HTTP service returns production-oriented responses. Success payloads retain the operational result data required by the caller but omit request-context fields, internal API labels, endpoint diagnostics, debug fields, stack/traceback data, and internal metadata. Error responses are normalized to the essential status and human-readable error message. Default HTTP handler errors follow the same policy rather than exposing the framework's diagnostic HTML response. The server header does not disclose the CDBM or Python version in this mode.

With `ApiDebug=true`, the existing diagnostic decoration remains enabled. Production response filtering does not replace TLS, authentication, public permission controls, firewall policy, or safe error handling in addon code.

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

The file contains a format identifier and version, target instance/database/API metadata, issue timestamp, permission scope, a random authorization key, a SHA-256 checksum, and an HMAC-SHA512 integrity value. The target stores a SHA-256 verifier and the corresponding instance/scope metadata in its own protected `secrets/` directory.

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
show_files reports --json --conn=warehouse
```

It can also precede the command:

```text
--conn=warehouse select_from customers
```

Exactly one connection flag is allowed per command; nested remote routing is rejected. Remote execution is not a remote shell. The target validates the CDBM key, target instance, scope, command allow-list, request size, and execution timeout, then runs the accepted command in an isolated child process. The workspace commands use the same per-database workspace boundary and permission scope as local execution.

Remote `drop_dir`, `move_dir`, `rename_dir`, `drop_file`, `move_file`, and `rename_file` require explicit `--force`. Remote database creation/deletion/rename, interactive `use`, nested `conn_*`, arbitrary shell execution, and system-wide termination are not available through this interface. The CDBM endpoints are `/_remote/handshake` (GET) and `/_remote/execute` (POST) beneath the configured API base path. The source sends the authorization token only over HTTPS. Revoking RemoteAccess on the target disables the token and removes the target-side CDBM artifact/state.

## Webhooks

Webhooks send JSON event notifications to configured HTTP or HTTPS destinations. Delivery supports a configurable timeout, limited retries, an optional HMAC-SHA256 signing secret, and a delivery identifier. Use HTTPS for production endpoints.

The selectable event catalogue includes the existing database, table, column, index, record, data, backup, API, webhook, connection, addon, and system events, plus workspace events:

| Resource | Workspace events |
|---|---|
| `directory` | `created`, `create_failed`, `deleted`, `delete_failed`, `moved`, `move_failed`, `renamed`, `rename_failed`, `listed`, `list_failed`, `config_updated`, `config_failed` |
| `file` | `created`, `create_failed`, `deleted`, `delete_failed`, `moved`, `move_failed`, `renamed`, `rename_failed`, `listed`, `list_failed`, `edited`, `edit_failed`, `config_updated`, `config_failed` |

Enable or disable events with `webhook_events <event> <true|false>`. The workspace event groups can be selected with `directory.*` and `file.*`. Wildcards and event selectors can be combined in webhook subscriptions.

Webhook request payloads include the event name, database, UTC event timestamp, application version, and operation data. If a signing secret is assigned, the request includes `X-CustomDB-Signature: sha256=<hex-digest>`.

Delivery attempts are recorded in the database-local `webhooks.log`. Delivery outcomes are local-only audit records and are deliberately not sent back through webhook fan-out, preventing recursive delivery loops. Webhook signing secrets are encrypted at rest using the existing database secret-storage mechanism.

## Addons and Custom Addon Development

Custom DB Manager supports first-party catalog packages and personal or enterprise `.cdbm-addon` builds. The JSON envelope remains `custom-db-manager-addon`, `format_version: 1`. The optional `runtime` manifest field selects the execution model:

| Runtime identifier | Behavior |
|---|---|
| `python-legacy-v1` | Existing packages without a runtime field continue to use the legacy Python execution path. |
| `cdbm-native-v1` | The decoded UTF-8 payload is parsed and interpreted by the native CDBM addon language runtime. |

The runtime field is included in the canonical checksum when present. Its absence is preserved as the legacy representation for checksum validation and is normalized internally to `python-legacy-v1` after validation.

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

`addon_list --available` reads catalog metadata and reports runtime, engine compatibility, and installed-version updates without downloading the executable `.cdbm-addon` package. A package is fetched only after an operator explicitly invokes `addon_install <name>`. Local paths and explicit HTTPS URLs are also supported. Newly installed/discovered packages remain disabled until explicitly enabled.

The reserved `addons/addon-backup/` directory is not an addon catalog entry. It stores original Python source archives and is excluded from official catalog listing, local drop-in package discovery, and automatic workspace registration.

### Package manifest and canonical checksum

The package keeps the same JSON envelope and fields used by previous releases. Native packages include the optional runtime identifier:

```json
{
  "format": "custom-db-manager-addon",
  "format_version": 1,
  "runtime": "cdbm-native-v1",
  "addon_id": "audit-exporter",
  "name": "Audit Exporter",
  "version": "1.0.0",
  "min_cdbm_version": "1.0.7",
  "description": "Exports selected audit data for downstream review.",
  "permissions": ["addon.cli", "database.read"],
  "entrypoint": "main",
  "payload_b64": "<base64-encoded-native-UTF-8-source>",
  "checksum_sha256": "<canonical-sha256>"
}
```

The `payload_b64` field stores strict Base64-encoded UTF-8 source. For legacy packages it contains Python source; for native packages it contains the CDBM native language. The engine validates the selected runtime, required manifest fields, unique allow-listed permissions, semantic versions, entrypoint signature, payload encoding, source size, and SHA-256 checksum before installation or execution.

The package checksum is calculated from the complete package document except `checksum_sha256`. Serialize that core object using Python's canonicalization rules below, encode it as UTF-8, and hash those bytes with SHA-256:

```python
canonical = json.dumps(
    core,
    sort_keys=True,
    ensure_ascii=False,
    separators=(",", ":"),
).encode("utf-8")
checksum_sha256 = hashlib.sha256(canonical).hexdigest()
```

Do not hash the indented on-disk JSON text. Do not include `checksum_sha256` in the hashed object. Do not normalize Unicode, change field names, reorder array elements, or replace `ensure_ascii=False` / compact separators with other JSON settings. A SHA-256 checksum detects package-content mismatch; it is not a publisher signature.

### Legacy Python runtime

Legacy packages without a `runtime` field continue to use the Python runtime and the existing `entrypoint(context, payload=None)` contract. The legacy runtime preserves previous addon behavior and is not sandboxed. Python code runs with the operating-system privileges of the account running Custom DB Manager. Install only legacy packages whose source you have reviewed and trust.

### Native runtime entrypoint and actions

Native addons declare `runtime: "cdbm-native-v1"` and use an entrypoint with this exact signature:

```text
fn main(context, payload = null) {
    return {"accepted": true};
}
```

The native runtime provides engine action namespaces. Each action checks the relevant manifest permission before use:

| Namespace | Actions | Permission requirement |
|---|---|---|
| `db` | `use()`, `describe()` | `database.read` or `addon.cli` for `db.use()`; `database.read` for `db.describe()` |
| `table` | `create()`, `drop()` | `database.write` |
| `record` | `insert()`, `select()`, `search()`, `update()`, `delete()` | `database.write` for mutations; `database.read` for reads |
| `dir` | `create()`, `drop()`, `move()`, `rename()`, `show()`, `config()` | `filesystem.write` for mutations; `filesystem.read` for inspection |
| `file` | `create()`, `drop()`, `move()`, `rename()`, `edit()`, `config()`, `show()` | `filesystem.write` for mutations; `filesystem.read` for inspection |
| `webhook` | `emit()`, `transform()` | `webhook.emit` and `webhook.transform` respectively |
| `secret` | `get()` | `secrets.read` |
| `config` | `get()`, `set()` | `config.read` and `config.write` respectively |
| `cli` | `open()`, `register_command()`, `set_help()`, `print()`, `prompt()` | Interactive CLI operations require `addon.cli`; output can be printed with `cli.print()` |
| `worker` | `poll_events()`, `wait()`, `should_stop()` | `bot.worker` |

The runtime also supplies bounded built-ins for common operations, including `range`, `len`, `str`, `int`, `float`, `bool`, `min`, `max`, `sum`, `sorted`, `enumerate`, `zip`, `abs`, `round`, `any`, and `all`. Native expression evaluation uses a restricted AST evaluator and does not expose Python imports, `eval`, `exec`, arbitrary attribute access, or direct operating-system modules.

### Native addon hooks

The runtime recognizes these top-level hook declarations:

```text
on_event("record.inserted") {
    cli.print("A record was inserted.");
}

on_webhook("record.*") {
    return payload;
}

on_cli_command("status") {
    cli.print("Audit exporter is ready.");
}

on_worker_tick() {
    worker.poll_events(1.0, 100);
}
```

Hook filters accept an exact event/command selector or supported wildcard form. The corresponding hook function receives the addon context and payload.

### Configuration, permissions, and source example

The supported permission identifiers include:

- `webhook.transform`
- `bot.worker`
- `database.read`
- `database.write`
- `secrets.read`
- `addon.cli`
- `filesystem.read`
- `filesystem.write`
- `webhook.emit`
- `config.read`
- `config.write`

Declare only the capabilities the addon needs. `addon.cli` is valid only for the native runtime. It requires an active interactive TTY; initialization is blocked when the manifest does not declare the capability or when no TTY is available.

A small native-compatible Python source example:

```python
def main(context, payload=None):
    records = context["database"]
    cli.print(f"Audit export started for {records}")
    return {"status": "ready"}
```

The embedded builder translates supported Python constructs to the native language. It does not import or package external Python modules.

## Native Addon CLI

Before `addon_start` runs an addon, the engine prints the addon identity, runtime, and complete declared permission list. The operator must explicitly approve the listed capabilities. Declining, or launching without a TTY, aborts execution before the addon runtime starts.

For addons that call `cli.open(default_db)`, static analysis of the native program is performed before initialization. The engine verifies that the requested default database exists, displays a highlighted warning naming the addon and database, and asks for explicit consent. Declining cancels initialization and leaves the previous database context unchanged.

In v1.0.7, an addon declaring `addon.cli` is launched in a separate terminal emulator process. Supported launchers are detected from the available terminal environment; an active tmux session is used as a fallback. The main `cdbm` prompt is not replaced by the addon prompt. If no separate terminal launcher is available, `addon_start` returns an error instead of taking over the current terminal.

The addon sub-CLI exposes only `use <db>`, `clear`, `help`, and `exit` / `quit` as built-in commands. Addons may register native command handlers with `cli.register_command()` and replace the displayed help text with `cli.set_help()`. The addon prompt manages its own input lifecycle; addon authors do not need to implement the terminal input loop.

Terminal separation is an execution and user-interface improvement, not a security sandbox. Addon code continues to run with the operating-system privileges of the Custom DB Manager account.

## Native Package Builder and Source Archival

The single-file executable includes the package builder. Run it from the normal shell:

```bash
./customdb.sh --build-addon ./audit_exporter.py \
  --addon-id audit-exporter \
  --name "Audit Exporter" \
  --version 1.0.0 \
  --description "Exports selected audit data for downstream review." \
  --permissions bot.worker,database.read \
  --entrypoint main
```

The builder reads the complete UTF-8 source file, parses it with Python `ast`, translates the supported subset into native source, validates the result with the native parser, encodes the source into `payload_b64`, and calculates the canonical checksum.

The canonical project package and catalog are written automatically to:

```text
addons/<addon_id>/<addon_id>.cdbm-addon
addons/<addon_id>/catalog.json
```

The original Python source is archived automatically under:

```text
addon-backup/<addon_id>/<version>/<original-source.py>
```

The builder also places a runtime copy under `db_manage/addons/<addon_id>/` so the addon can be discovered and managed by the current workspace. An explicit `--output` path is still honored; the canonical project package is also generated. No manual copying or moving of the package or source file is required. The `addon-backup/` directory is excluded from addon catalog discovery and package registration.

The converter is deliberately conservative, not a universal Python compiler. It supports module-level function declarations, supported event-hook decorators, simple variable assignments, initialized annotations, augmented assignment, expressions, `if` / `elif` / `else`, bounded `for` iteration, bounded `while` loops, `break`, `continue`, `pass`, `return`, and a single `try` / `except` handler without `finally` or `else`.

Imports, nested functions, multiple exception handlers, `finally`, `for-else`, `while-else`, function varargs/kwargs, keyword-only parameters, multi-target assignments, and unsupported expressions are rejected. Inspect and test the generated native source before publishing the package.

### Configuration and secrets

`addon_configs <name>` displays the full configuration object. `addon_configs <name> <key>` reads one key; adding `<value>` stores a value, parsing valid JSON values as JSON and other values as strings. `addon_secret <name> add <key>` prompts for the secret with masked terminal input. `addon_secret <name> remove <key>` deletes it. `addon_secret <name> list` displays only key identifiers and partial SHA-256 fingerprints.

Addon packages, runtime configuration, worker state, source archives, and encrypted secret stores are managed under `db_manage/addons/`. Project-level build packages and source archives are stored in `addons/` and `addon-backup/`. Addon secret stores and master keys are outside database-specific backups and exports; preserve the addon secret master key and any required addon configuration separately when planning disaster recovery.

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

## Storage Model

Databases are directory-based and do not require a running database server. Each table has its own metadata and record storage. Table locks coordinate local and API access, while atomic file replacement protects individual metadata and data updates. The database-level `.db` file stores database metadata; it is not a monolithic copy of every table record.

Selected secret files are encrypted with OpenSSL AES-256-CBC and PBKDF2 using a per-database master key. The encryption scheme uses CBC mode and does not provide authenticated encryption; protect file integrity and access to the entire workspace.

`storage_usage` measures the resolved project root without following symbolic links. Filesystem totals use exact raw file sizes. The database workspace includes user-managed files and directories and their metadata. Logical database measurements are separate breakdowns and should not be added again to the physical filesystem totals.

## Directory Structure

A typical project root has the following layout (some files are created only after the related feature is configured):

```text
<project-root>/
├── db_manage/
│   ├── database/
│   │   └── <database>/
│   │       ├── <database>.db
│   │       ├── .cli_history
│   │       ├── tables/
│   │       │   └── <table>/
│   │       │       ├── columns
│   │       │       ├── tables
│   │       │       └── index and shard metadata
│   │       ├── workspace/
│   │       │   ├── .cdbm_fs_metadata.json
│   │       │   └── user-managed files and directories
│   │       ├── api/
│   │       │   ├── public/
│   │       │   └── secret/
│   │       ├── secrets/
│   │       └── backups/
│   ├── addons/                  # Managed runtime addon mirror and state
│   └── runtime/
│       └── .cli_history         # Before a database is selected
├── addons/                      # Canonical project-level addon packages
│   └── <addon_id>/
│       ├── <addon_id>.cdbm-addon
│       └── catalog.json
└── addon-backup/
    └── <addon_id>/<version>/<original-source.py>
```

The installed executable's `cdbm.root` sidecar is stored adjacent to `cdbm`, not inside the project root. The actual layout also contains lock files, backup worker metadata, API process files, table storage metadata, addon queue/lock files, addon configuration, logs, and encrypted addon secrets.

## Operational Best Practices

- Use a dedicated operating-system account and a stable project root.
- Keep `db_manage/` and especially every database `secrets/` directory private.
- Install `cdbm` with the least privilege required; use the unprivileged `~/.local/bin` target for ordinary accounts.
- Keep an independent, encrypted/offline copy of each database's `.secrets_master.key`. Do not place it inside the same backup archive or source repository as the database.
- Protect the installed `cdbm.root` sidecar because it determines the persistent workspace location.
- Use HTTPS with a trusted certificate for API services exposed beyond localhost.
- Keep remote access disabled unless a source instance genuinely needs it.
- Store `.cdbm` files and backup encryption keys separately from source code and shared folders.
- Use specific webhook subscriptions rather than `*` when an endpoint only needs a subset of events.
- Enable backup integrity checking and encryption for sensitive datasets, then test restoration regularly.
- Review `webhooks.log` and the event stream after changing webhook, connection, workspace, or addon configuration.
- Keep directory and file operations inside the database workspace and avoid storing secrets in user-managed plain-text files.
- Use `--force` only when the consequences of a restore, recursive deletion, overwrite, or remote file operation are understood.
- Install addons only from code sources you have reviewed; package checksums validate internal consistency, not publisher identity.
- Prefer native addons for new development. Treat legacy Python addons as fully trusted executable code.

## Known Limitations

- The project remains a local-first, single-host storage engine; it does not provide distributed transactions, replication, or high availability.
- The Bash launcher and several filesystem/process features target Linux and GNU-compatible utilities.
- Workspace metadata flags such as `visible` and `sync` are application metadata, not operating-system access controls or a background synchronization engine. Directory quotas are enforced by CDBM operations and do not reserve physical disk space or constrain external writers.
- Batch operations are sequential and are not atomic across all requested targets.
- API `debug=off` filters HTTP responses; it does not replace TLS, authentication, firewall policy, or careful application error design.
- The v1.0.7 `addon.cli` experience requires a supported terminal emulator or an active tmux session. It deliberately does not fall back to hijacking the existing CLI terminal.
- Legacy Python addons run with the host account's privileges. Native addons use a restricted interpreter but are not an OS sandbox.
- The Python-to-native builder supports a defined AST subset and rejects unsupported Python constructs instead of translating them with altered behavior.
- AES-256-CBC/PBKDF2 encryption does not provide authenticated encryption. Keep protected offline copies of required master keys.

## Security

Review [SECURITY.md](SECURITY.md) for the security model, filesystem protections, API controls, addon runtime boundaries, secret storage, and vulnerability reporting guidance. Do not expose the privileged `secret` API to untrusted networks. Treat legacy Python addons as trusted executable code.

## Version and Distribution

**Current release:** `v1.0.7`  
**Release directory:** `releases/v1.0.7/`  
**Installation script:** [`customdb.sh`](https://raw.githubusercontent.com/afonsoinaciocarreira-cmd/custom-db-manager/refs/tags/v1.0.7/releases/v1.0.7/customdb.sh)

The official release package consists exclusively of:

- `releases/v1.0.7/customdb.sh`
- `releases/v1.0.7/README.md`
- `releases/v1.0.7/SECURITY.md`

See the [v1.0.7 GitHub release](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/releases/tag/v1.0.7) for the published release information.
