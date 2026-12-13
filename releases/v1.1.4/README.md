# Custom DB Manager

**Version 1.1.4 — Ephemeral Addon Secrets, Hashed Column Storage & Runtime Protection Edition**

[![Version](https://img.shields.io/badge/version-1.1.4-blue.svg)](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/releases/tag/v1.1.4)
[![Runtime](https://img.shields.io/badge/runtime-Bash%20%2B%20Python-3776AB.svg)](https://www.gnu.org/software/bash/)
[![Architecture](https://img.shields.io/badge/architecture-single--file-success.svg)](#architecture)
[![Remote Access](https://img.shields.io/badge/remote%20access-CDBM%20%2B%20HTTPS-0A7B83.svg)](#external-database-connections)
[![Webhooks](https://img.shields.io/badge/webhooks-HMAC--SHA256-orange.svg)](#webhooks)
[![Addons](https://img.shields.io/badge/addons-native%20%2B%20legacy-8A2BE2.svg)](#addons-and-custom-addon-development)

Custom DB Manager is a local-first database management CLI distributed as one self-contained Bash file with its Python service layer embedded in the same file.
It provides file-based databases, interactive administration, an optional HTTP API, signed webhooks, managed backups, portable data interchange, authenticated connections between Custom DB Manager instances, workspace file and directory operations, and a versioned addon runtime supporting both legacy Python packages and the native CDBM addon language.
The application does not require a separate Python module, a third-party Python package, a hosted control plane, or a database server process for local storage.

**Repository:** [afonsoinaciocarreira-cmd/custom-db-manager](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager)
**Release:** [v1.1.4](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/releases/tag/v1.1.4)

---
## Table of Contents
- [What's New in v1.1.4](#whats-new-in-v114)
- [What's New in v1.1.3](#whats-new-in-v113)
- [Previous Release Baseline: v1.1.2](#previous-release-baseline-v112)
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
- [Column Storage Hashing](#column-storage-hashing)
- [HTTP API](#http-api)
- [API Monitor and Intrusion Prevention](#api-monitor-and-intrusion-prevention)
- [Database-tree Integrity and Change Approval](#database-tree-integrity-and-change-approval)
- [Bootstrap and Protection Baseline](#bootstrap-and-protection-baseline)
- [cdbm-protect Executable Mode Handling](#cdbm-protect-executable-mode-handling)
- [Controlled Instance Purge](#controlled-instance-purge)
- [Secret Rotation and Full-Instance Bundles](#secret-rotation-and-full-instance-bundles)
- [External Database Connections](#external-database-connections)
- [Webhooks](#webhooks)
- [Addons and Custom Addon Development](#addons-and-custom-addon-development)
- [Native Addon Runtime](#native-runtime-entrypoint-and-actions)
- [Native Addon Secret Access and Reference Tokens](#native-addon-secret-access-and-reference-tokens)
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
## What's New in v1.1.4

### Ephemeral Addon Secrets and Reference Tokens
- **Mutable secret reads:** native addon `secret.get(key)` and `secret.read(key)` require `secret.read` and return mutable byte buffers rather than immutable secret strings. Buffers are registered to the active hook or command execution scope and overwritten with null bytes in a `finally` path when that scope exits, including exceptional exits.
- **Opaque reference tokens:** `secret.ref(key)` requires `secret.read` and returns a random `cdbm-sec-ref:<token>` reference bound to the requesting addon identifier and its resolved vault path. The token contains no secret value and is valid only in its originating execution context.
- **Outbound-only resolution:** webhook, connection (`conn`), and native `api.request` operations accept reference tokens in supported request values, parameters, and headers. The engine resolves a token only while preparing the outbound request, keeps the resolved value in mutable engine-managed buffers, and clears those buffers and request material after the transport attempt.

### Context-Scoped Secret Redaction
- **Active-secret registry:** a thread-local execution registry tracks the mutable secret buffers and reference tokens currently in scope.
- **Redaction marker:** matching active secret values and tokens are replaced with `[REDACTED-SECRET]` in application-generated exception text, tracebacks, output streams, HTTP response data, and supported log writes.
- **Pre-production filtering:** redaction is applied before HTTP response formatting and therefore before the `ApiDebug=false` production response filter. The application log paths covered by this handling include `server.log`, `webhooks.log`, and `security-alerts.log`.
- **Scope boundary:** the filter covers values registered in the active execution context. It is not a general data-loss-prevention system for values copied into unregistered immutable strings, transformed into another representation, or written independently by external processes.

### Multi-Mode Hashed Column Storage
- **Column mode selection:** `create_column` accepts `--type=plain|sha256|sha512|hmac`. `plain` is the default and preserves existing unhashed text behavior.
- **Automatic storage transformation:** new column modes are recorded in table-level `.column_types.json` metadata. Values written through `insert_into` and `update` are converted to the configured digest representation before the table generation is published.
- **Digest comparison:** `select_from`, `search`, and the corresponding API/remote comparison paths accept either the original comparison value or a correctly formatted precomputed digest. Protected-column `select_from --where` comparisons are equality-based (`=` or `!=`); pattern and numeric ordering operators are not supported for hashed values.
- **Keyed mode:** `hmac` uses HMAC-SHA-256 with the database master key. `secrets_rotate` refuses to rotate database master keys while an HMAC-protected column exists, because the one-way digest cannot be regenerated from the original plaintext.
- **Storage boundary:** protected table rows contain digest values rather than the submitted plaintext. Query results expose the stored digest; hashing is not encryption and the original value cannot be recovered from the digest.

### cdbm-protect Executable Mode and Canonical-Core Fixes
- **Standalone mode preservation:** the Bash runtime watcher enforces mode `0755` only when the running executable basename is `cdbm`. When invoked directly as `customdb.sh`, it preserves the initial baseline mode (`0700` or `0755`), preventing a false-positive tamper loop after `chmod 700 customdb.sh`.
- **Canonical core recognition:** the project-root integrity guard consistently recognizes the primary `customdb.sh` inside `PROJECT_ROOT` as the canonical core executable, including when execution starts through the installed `cdbm` wrapper. It is not treated as an unauthorized duplicate.

### History-Safe Standalone Installation
- The standalone installation block starts with `unset HISTFILE` before directory creation, download, permission changes, or execution. This prevents the subsequent installation commands in the block from being persisted through the current Bash session's `HISTFILE`.

### Compatibility and Release Scope
- Preserves the single-file Bash + embedded Python architecture, existing command names and order, existing storage behavior for `plain` columns, API routes, webhook event catalogue, remote connection scopes, addon package envelope, backups, workspace operations, and established CLI workflows.
- Existing columns without protected type metadata continue to use `plain`; the `--type=` option is applied when a column is created and does not retroactively convert existing records.
- SHA-256 and SHA-512 modes are deterministic, unkeyed hashes. Use HMAC for keyed digests and remember that low-entropy values can be guessed offline.
- Engine-managed byte-buffer zeroing reduces secret lifetime but cannot guarantee physical erasure of every interpreter, library, operating-system, or addon-created copy.
- The official public release package consists exclusively of `customdb.sh`, `README.md`, and `SECURITY.md`.

---
## Previous Release Baseline: v1.1.2

### Atomic Workspace Rename and Metadata Consistency
- **Single filesystem rename transaction:** `rename_file` and `rename_dir` use the shared atomic rename path, an exclusive per-database workspace lock, same-filesystem validation, and `os.replace` rather than copy-then-delete behavior.
- **Metadata follows the filesystem operation:** `.cdbm_fs_metadata.json` is staged from a copy, source keys are remapped to the destination, stale destination metadata is removed, and the metadata file is committed only after the filesystem rename succeeds.
- **Controlled replacement and rollback:** `--force` stages an existing destination before replacement. If the rename or metadata commit fails, CDBM attempts to restore the original source, destination, and metadata snapshot. Incomplete rollback produces an explicit recovery diagnostic rather than silently leaving duplicate records.
- **Path and object validation:** source and destination paths must remain inside the selected database workspace; metadata files, symbolic-link sources, unsafe destination parents, cross-filesystem moves, and renaming a directory into itself are rejected.

### Full Project-Root Integrity, Snapshots, and Tamper Protection
- **Canonical project-root manifest:** the signed version-2 manifest records the resolved project-root directory and every descendant, including hidden files, source files, release documentation, addons, configuration, logs, database content, workspace data, symlinks, special filesystem objects, and permission metadata.
- **Content-addressed recovery:** regular-file snapshots are stored by SHA-256 digest. The HMAC-SHA256 signed manifest, signing key, approval queue, queue snapshots, write ledger, and lock are stored in a private external state directory keyed by the canonical project-root hash.
- **0.5-second reconciliation:** the guard scans the complete root every 0.5 seconds, validates object type and permissions, and restores unauthorized creation, modification, deletion, permission changes, and symlink substitutions. A stat-identity cache reuses a previously verified content digest only when device, inode, mode, owner, group, size, `mtime`, and `ctime` remain unchanged.
- **Process-bound write ledger:** authenticated internal writes record the writer UID, PID, Linux process start identity, authorized paths, operation class, and expected post-write content or metadata. Active writers receive a bounded authorization window and a short exit grace period; stale or mismatched process identities are not trusted.
- **Scoped external-change review:** only database `workspace/` and `secrets/cdbm/` paths are eligible for the approval queue. External candidates are restored to the canonical state first, retained as signed snapshots, and then individually or collectively approved/rejected with `integrity_review`.
- **No self-triggered restoration loop:** canonical restoration and integrity-state maintenance run with explicit audit suppression. The Bash executable watcher is enabled only for an interactive standalone executable outside the protected project root; the project-root guard remains the sole authority for an executable located inside the root. The Bash watcher performs one restoration attempt and exits instead of repeatedly restoring its own writes.
- **Legacy state migration:** a verified v1.0.9 database-tree manifest, key, snapshots, and approval queue are validated and migrated into the external project-root state before the old in-project integrity directory is removed. Invalid signatures, missing snapshots, unsafe paths, or unsafe ownership/modes stop migration instead of silently reinitializing the baseline.
- **Reliable one-shot reconciliation:** non-interactive `--exec` operations reconcile the project root before and after command dispatch, except integrity inspection/review and lifecycle cases that own a long-lived guard. Locks are released before command execution; this closes the authorization race observed during database creation and immediate selection.
- **Sanitized integrity diagnostics:** `integrity_status` and `integrity_review` return stable error codes, plain-language explanations, and corrective actions. `--json` produces the same structured diagnostic contract without exposing Python tracebacks or raw operating-system exception text.

### Detached Per-Database API Monitoring and Lifecycle Isolation
- **Independent API instances:** each database can run both `public` and `secret` APIs with separate configuration, keys, PID metadata, lock identity, monitor log, and lifecycle state. Address/port conflicts are checked across configured database/API pairs; the server also verifies that the requested socket can be bound before launch.
- **Detached live monitor:** `api_start` opens a separate tmux window when launched inside tmux, or a supported graphical terminal window when a desktop display is available. The primary CDBM CLI prompt remains available for normal commands.
- **PID-bound terminal lifecycle:** the monitor follows the managed API PID, tails only that database/API type's monitor log, prints a final stop message, and exits when the API stops. `api_stop`, `api_delete`, database deletion/rename, and `system_terminate` clean up the matching monitor and managed process metadata.
- **Independent log streams:** redacted request/response events remain in `db_manage/database/<database>/logs/api-<type>-monitor.log`; API process stdout/stderr is written to `db_manage/database/<database>/api/<type>/server.log`. Both streams are part of the project-root baseline and are included in full-instance bundles. A supported optional external `custom-db-manager/api-logs/<project-root-hash>/` state tree is also preserved by bundle export when it exists.
- **Headless-safe fallback:** when neither tmux nor a supported GUI terminal is available, CDBM does not hijack the current prompt or claim that a window was opened. It prints the persistent monitor-log location while the API continues to enforce its security controls.
- **Telemetry minimization retained:** monitor records include peer and request metadata, HTTP status, and elapsed time; credentials, authorization values, query-string values, and request/response bodies remain excluded.

### Native Runtime Coverage and Operational Reliability
- **Complete granular dispatch surface:** the `cdbm-native-v1` runtime exposes the 102 operation-level permission identifiers across all 14 subsystem namespaces, plus `secret.read` and `bot.worker` (104 identifiers total). The entrypoint/actions reference now lists each native namespace and every exposed method, including the compatibility convenience namespaces.
- **Per-operation enforcement:** native dispatch checks the declared operation permission at invocation time. The builder, package validator, and interpreter use the same allow-list; unsupported permissions or source constructs are rejected.
- **Database creation/selection stability:** internal file creation and baseline reconciliation now use process-bound authorization and ordered scan/ledger handling, preventing the guard from blocking `create_database` followed immediately by `use`.
- **Process cleanup:** managed API and monitor processes use dedicated process identity tokens and are stopped through their managed PID metadata. The stop path terminates service descendants before their waiting Bash parents so child processes can be reaped.

### Compatibility and Release Scope
- Preserved the single-file Bash + embedded Python architecture, existing command names and help order, storage formats, API routes, webhook flows, backups, remote connections, addon package envelope, and established CLI workflows.
- The full project-root guard remains a local post-write recovery control with a 0.5-second polling interval; it is not a kernel-level immutable filesystem, distributed lock service, or defense against root/a hostile process running under the same operating-system account.
- The API monitor and addon CLI require a supported terminal emulator or active tmux session for a separate terminal UI. Headless execution retains persistent logs and never takes over the primary CLI prompt.
- Native addons use a restricted interpreter and fine-grained engine permissions but are not an OS sandbox. Legacy Python addons continue to execute with the host account's privileges.
- The official public release package consists exclusively of `customdb.sh`, `README.md`, and `SECURITY.md`.
---
## What's New in v1.1.3

### cdbm-bootstrap: Ordered Workspace Initialization and Baseline Sealing
- **Pre-watcher initialization:** startup creates and validates `db_manage/`, `db_manage/runtime/history/`, and `db_manage/runtime/.cli_history` before starting the project-root integrity watcher.
- **Complete installation before trust:** the initial `cdbm-protect` manifest is sealed only after the managed workspace and automatic layout repair have completed. This prevents first-boot directory creation from being misclassified as unauthorized activity.
- **Visible protection state:** the interactive CLI prints an explicit `[CDBM-PROTECT] ACTIVE` notice after bootstrap and baseline sealing complete.
- **Restore integration:** full-instance restore runs bootstrap in mode-preserving recovery mode and seals a fresh baseline for the restored project root before normal operation resumes.

### cdbm-purge: Isolated and Explicitly Confirmed Instance Cleanup
- **Separate purge process:** `--purge` launches the cleanup worker in a dedicated terminal or tmux window; the normal interactive CLI is not repurposed as the destructive worker.
- **Version-scoped authenticated inventory:** purge inventory and custom exclusions are stored outside the project root and authenticated. Inventory is bound to the current application version and canonical project-root identity.
- **Three confirmation gates:** the operator must confirm scan start, acknowledge the destructive scope, review the complete detected item list, and provide a final count-bound deletion confirmation before data removal begins.
- **Protected path handling:** built-in exclusions include VCS metadata, release directories, backup locations, `addon-backup/`, the running executable and its root sidecar, and explicitly configured exclusions. The scan covers the complete project root, does not follow symbolic links, and never traverses external backup destinations.
- **Audited completion:** scan and deletion actions are printed live and appended to a private temporary log. After deletion, the worker waits for ENTER before removing the executable, its `.root` sidecar, and temporary purge/protection/vault state.

### cdbm-vault: Atomic Secret Rotation and Signed Instance Migration
- **Master-key rotation:** `secrets_rotate` stages new database and addon master keys and re-encrypts supported database secret stores, webhook and connection secrets, API configuration/key-grace material, and addon secret vaults.
- **Selectable encryption:** `--cipher=aes-256-gcm` selects authenticated AES-GCM; `--cipher=aes-256-cbc` retains the compatible OpenSSL AES-CBC/PBKDF2 format. The selected mode is persisted for subsequent secret writes.
- **Rollback journal:** replacements and previous file contents are staged outside the project root. A protected transaction journal allows interrupted or failed rotations to restore the prior state. Managed API, backup, and addon workers must be stopped before rotation.
- **Full-instance bundles:** `system_bundle export` creates a migration archive with a canonical manifest, Ed25519 signature, and SHA-256 verification records for project-root and supported external state artifacts, including databases, workspaces, logs, CLI history, addon data, the `cdbm.root` sidecar, and integrity/API process state.
- **Optional encrypted key escrow:** `--include-keys` includes otherwise omitted private key material in an AES-256-GCM encrypted escrow protected by an operator passphrase. Without this option, key files remain excluded and must be retained separately.
- **Verified restore and resealing:** `system_bundle restore` validates the signed manifest and every archive member before staging the replacement. It uses rollback-aware project replacement, restores supported external state, and seals a new local protection baseline.

### Compatibility and Release Scope
- Preserves the single-file Bash + embedded Python architecture and the existing database storage, API, connection, webhook, backup, workspace, import/export, and addon interfaces.
- Adds only the `secrets_rotate`, `system_bundle`, `purge_exclusions`, and `--purge` interfaces; `--purge-worker`, `--purge-launch`, and `--bootstrap` are internal startup paths.
- The official public release package consists exclusively of `customdb.sh`, `README.md`, and `SECURITY.md`.

## Overview

Custom DB Manager is designed for local administration and lightweight automation where a full database server is unnecessary. The CLI manages independent databases under a single, resolved project root. Each database stores its own tables, configuration, encrypted local secret files, API credentials, webhook definitions, connection records, history, backup metadata, and workspace files.
The `.db` file is database metadata; table records are stored in the managed table directories. The storage engine uses local files, table-level locks, and atomic file replacement to coordinate normal CLI and API operations. Database-local secrets are encrypted at rest using a protected per-database master key. AES-256-CBC/PBKDF2 remains available for compatibility; AES-256-GCM is also supported for authenticated encryption and can be selected with `secrets_rotate`.
The HTTP API and remote-connection listener are optional. A local database remains usable without starting either service. The executable can be run as the standalone `customdb.sh` file or installed as the `cdbm` command.

Custom DB Manager is not a SQL server, SQL parser, distributed database, or high-availability cluster. Its commands form a deliberately small administrative and data-operation interface.

## Key Capabilities
- Single-file Bash CLI with embedded Python service code.
- Per-database file-based storage and isolated configuration.
- Interactive command prompt with Readline history and context-aware completion.
- Non-interactive command execution for scripts, scheduled tasks, and automation.
- System-wide `cdbm` command installation with update, repair, and uninstall lifecycle flags.
- A pinned project root for the installed command, independent of the caller's current working directory.
- AES-256-CBC/PBKDF2-compatible or AES-256-GCM encryption at rest for selected database-local and addon secret stores, with atomic master-key rotation.
- Signed, SHA-256-verified full-instance migration bundles with optional encrypted key escrow.
- Ordered bootstrap initialization that seals the project-root integrity baseline only after workspace setup is complete.
- Isolated, multi-confirmation instance purge with authenticated version-scoped inventory and configurable protected paths.
- Multi-table and multi-column operations using comma-separated names.
- Per-column plain, SHA-256, SHA-512, and HMAC-SHA-256 storage processing.
- Filtered, sorted, paginated queries with text and JSON output.
- Database-scoped workspace directories and files with path-boundary enforcement.
- Directory and file metadata, synchronization flags, directory byte quotas, and storage usage metrics.
- Interactive workspace configuration menus with a parameter-based and JSON-compatible alternative.
- Optional public and secret HTTP APIs with two-key authentication and configurable public permissions.
- A production API response mode that suppresses internal diagnostic details when `ApiDebug=false`.
- HTTPS-authenticated external database connections using `.cdbm` authorization files.
- Remote execution limited to registered commands and declared scopes.
- HMAC-SHA256 webhook delivery with retries and local delivery logs.
- A source-defined webhook catalogue containing 196 selectable events across 14 resource groups.
- Validated `.cdbm-addon` packages, official catalog discovery, automatic drop-in registration, webhook transformation hooks, and managed event workers.
- A native addon language with a permission-gated engine action library.
- Ephemeral mutable addon-secret reads, execution-scoped reference tokens, and active-secret redaction.
- Native addon CLI sessions launched in a separate terminal process.
- Embedded Python AST-to-native package builder with centralized package output and source archival.

## Architecture

The Bash layer owns process startup, the interactive command loop, shell completion, history, and installation lifecycle handling. It extracts the embedded Python source from the same file and passes it to Python 3 for storage operations, HTTP handlers, background workers, import/export, backups, webhook delivery, and addon management. The application does not import an external project `.py` module.

The project root is resolved before the application creates or accesses `db_manage/`:
- An installed `cdbm` executable reads its adjacent `cdbm.root` sidecar. The path must be an absolute existing directory and the sidecar must not be a symbolic link.
- When the installed sidecar is absent, the fallback root is `${XDG_DATA_HOME:-$HOME/.local/share}/custom-db-manager`.
- When `customdb.sh` is run directly from a repository checkout, the nearest ancestor containing `.git` or a `releases/` directory is treated as the project root.
- A standalone copy outside a repository uses its containing directory as the project root.

The Bash and Python layers form one self-contained program. The API server, backup workers, webhook workers, and addon workers invoke the same script and inherit the resolved project root. No external `.py` source module is needed at runtime.

## Requirements
- Linux or a compatible Unix-like environment with Bash and Readline support.
- Python 3.10 or later.
- OpenSSL for compatible AES-256-CBC secret encryption, Ed25519 bundle signing, and optional encrypted backups. AES-256-GCM uses the host OpenSSL crypto library through the embedded runtime.
- `curl` for the `api_request` helper. The lifecycle updater uses `curl` when available and falls back to Python `urllib`.
- A terminal emulator for opening a graphical/separate `addon.cli` session, or an active tmux session for the tmux fallback.
- Network access only when updating from GitHub or using an HTTP API, webhooks, or external connections.

No third-party Python packages are required. Process supervision, file locking, and some filesystem operations use operating-system facilities such as `fcntl`, `flock`, `/proc`, and GNU-compatible `find`/`readlink`; the release is therefore intended for Linux environments rather than guaranteed portability to every operating system.

## Installation

### Standalone script

Download the v1.1.4 release script:

```bash
unset HISTFILE
mkdir -p ~/custom-db-manager
cd ~/custom-db-manager
curl -fsSL \
  https://raw.githubusercontent.com/afonsoinaciocarreira-cmd/custom-db-manager/refs/tags/v1.1.4/releases/v1.1.4/customdb.sh \
  -o customdb.sh
chmod 700 customdb.sh
./customdb.sh
```

The first command, `unset HISTFILE`, disables Bash history-file persistence for the remaining commands in the current shell session. It does not suppress terminal recording or history mechanisms managed outside that shell. The script resolves its project root before creating `db_manage/`. When run from a repository checkout, the nearest repository/release root is used. A standalone copy outside a repository uses the directory containing the script. Run the program as the operating-system account that should own the databases and their secrets. Root privileges are not required for ordinary local database operations.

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

The lifecycle options are startup-only and must be used alone. Installation/update operations are blocked while managed API or backup processes are active. `--purge` launches an isolated destructive workflow and independently checks for active managed workers.

### CLI Lifecycle & Execution Flags

| Flag | Execution context | Behavior and side effects |
|---|---|---|
| `--install` | Startup-only; normal system shell | Validates and copies the executable to `/usr/local/bin/cdbm` when run as root or `~/.local/bin/cdbm` otherwise; sets mode `0755`; writes the adjacent `cdbm.root` sidecar with mode `0600`; adds a managed PATH block to supported shell startup files. |
| `--update` | Startup-only; normal system shell | Queries the latest GitHub release, compares semantic versions, downloads the release `customdb.sh`, validates Bash syntax and embedded Python, checks the embedded version against the tag, then atomically replaces the installed executable and verifies PATH configuration. Only a strictly newer version is installed. |
| `--repair` | Startup-only; normal system shell | Validates the running source file, restores the installed executable atomically, enforces mode `0755`, preserves an existing root sidecar, repairs PATH configuration, and runs the workspace/runtime auto-repair routine. |
| `--uninstall` | Startup-only; normal system shell | Removes the installed `cdbm` binary, its `cdbm.root` sidecar, and the managed PATH block. It deliberately preserves `db_manage/`, project-level addon packages, and source archives. |
| `--db <name>` | Non-interactive entrypoint; combined with `--exec` | Selects the existing database for a one-shot command. The database must already exist; it does not create or switch the persistent interactive session. |
| `--exec <command>` | Non-interactive entrypoint; combined with `--db` | Executes the supplied CLI command through the embedded Python dispatcher and exits with its return status. It is suitable for shell scripts, cron, and systemd jobs; it does not open the interactive prompt. |
| `--json` | Non-interactive entrypoint; combined with `--db` and `--exec` | Requests JSON-oriented output from commands that implement JSON output. It does not convert arbitrary interactive prompts or every command into JSON. |
| `--build-addon <source.py>` | Separate startup/build entrypoint; normal system shell | Parses the selected Python source with the embedded AST converter, validates the generated native program, creates the canonical `.cdbm-addon` package and `catalog.json` beneath `addons/<addon_id>/`, creates the managed runtime copy, and archives the original source beneath `addon-backup/<addon_id>/<version>/`. Builder metadata options include `--addon-id`, `--name`, `--version`, `--description`, `--permissions`, `--entrypoint`, `--min-cdbm-version`, and `--output`. |
| `--purge` | Startup-only; launches a separate terminal or tmux worker | Starts the isolated instance purge workflow. The worker requires an interactive TTY, performs two initial confirmations, prints the complete current-version eligible inventory, and requires a final item-count confirmation before deleting managed project data. The executable and `.root` sidecar are removed only after the worker finishes and the operator presses ENTER. |

For non-interactive execution, `--db` and `--exec` are both required. `--json` is optional and may be placed with the other flags:

```bash
cdbm --db crm --exec "backup nightly"
cdbm --db crm --exec "select_from customers --where=status=active --limit=50" --json
```

The v1.1.4 source validates lifecycle and non-interactive entrypoints before execution. Do not mix startup-only lifecycle flags with an interactive command or a one-shot database command.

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

The following reference preserves the exact category and command order printed by the program's `help --page=1` menu. The Directory and Files tables preserve the exact order printed by `help --page=2`. In v1.1.4, `create_column` additionally accepts `[--type=plain|sha256|sha512|hmac]` before `[--atomic]`; the complete signature and storage behavior are documented in [Column Storage Hashing](#column-storage-hashing). The command remains in its existing Table Management position.

### Help page 1 — Database Commands

| Category | Commands (in displayed order) |
|---|---|
| API Interaction | `api_status <public\|secret>`<br>`api_start <public\|secret>`<br>`api_stop <public\|secret> [--force]`<br>`api_delete <public\|secret>`<br>`api_request <public\|secret> <cmd> [--insecure]`<br>`api_setup <public\|secret>`<br>`api_edit <public\|secret>`<br>`api_permissions <perm> <true\|false>`<br>`api_key <add\|remove\|list\|rotate> [options]`<br>`api_metrics <public\|secret> [--json]` |
| Webhook Management | `webhook_list`<br>`webhook_status <name>`<br>`webhook_start <name>`<br>`webhook_stop <name>`<br>`webhook_delete <name>`<br>`webhook_test <name>`<br>`webhook_setup`<br>`webhook_edit <name>`<br>`webhook_configs <name> [key] [value]`<br>`webhook_secret <add\|remove\|list> [key]`<br>`webhook_events <event> <true\|false>` |
| Connection Management | `conn_status <name>`<br>`conn_delete <name>`<br>`conn_test <name>`<br>`conn_setup`<br>`conn_edit <name>`<br>`conn_configs <name> [key] [value]`<br>`conn_list`<br>`conn_secret <add\|remove\|list> [key]` |
| Addon Management | `addon_list [--available] [--json]`<br>`addon_status <name> [--json]`<br>`addon_start <name>`<br>`addon_stop <name>`<br>`addon_delete <name>`<br>`addon_install <name\|path\|url>`<br>`addon_enable <name>`<br>`addon_disable <name>`<br>`addon_configs <name> [key] [value]`<br>`addon_secret <name> <add\|remove\|list> [key]`<br>`addon_reload <name>`<br>`addon_inspect <file.cdbm-addon>` |
| Database Management | `create_database <name>`<br>`drop_database <name>`<br>`rename_database <name> <newname>`<br>`show_databases [--json]`<br>`describe <name> [--json]`<br>`dump_db`<br>`use <name>` |
| Table Management | `create_table <name[,name...]> [--atomic]`<br>`drop_table <name[,name...]> [--atomic]`<br>`rename_table <name> <newname> [--atomic]`<br>`show_tables [table[,table...]]`<br>`create_column <table[,table...]> <column[,column...]> [--atomic]`<br>`drop_column <table[,table...]> <column[,column...]> [--atomic]`<br>`rename_column <table> <old> <new>`<br>`show_columns <table[,table...]>`<br>`column_constraints <table> <column> [--unique=true\|false] [--required=true\|false] [--atomic]` |
| Data Operations | `insert_into <table[,table...]> <column> "<value>" [<column> "<value>"] [--atomic]`<br>`select_from <table[,table...]> [--where=<column><operator><value>] [--order-by=column] [--desc] [--limit=N] [--offset=N]`<br>`search <table[,table...]> <column> "<value>"`<br>`index <table> <on\|off\|rebuild\|status>`<br>`update <table[,table...]> <column> <old> <new> [--atomic]`<br>`delete_from <table[,table...]> [--atomic]`<br>`delete_record <table[,table...]> <column> <val> [--atomic]` |
| Backup Management | `backup <name> [--force]`<br>`backups`<br>`backup_restore <name> [--force]`<br>`backup_delete <name> [--force]`<br>`backup_schedule <func> <true\|false> <interval>`<br>`backup_configs <key> <value>` |
| Security & Integrity | `integrity_status [--json]`<br>`integrity_review [item-id\|all] [--reject] [--json]`<br>`integrity_pause <seconds>`<br>`integrity_exclusions [list\|add\|remove] [path] [--json]`<br>`integrity_logs [--limit=N] [--json]`<br>`audit_export [--from=DATE] [--to=DATE] [--json]` |
| System | `system_terminate [--force]`<br>`system_process [kill <managed-process>]`<br>`storage_usage [--db=<name>] [--table=<name>] [--column=<name>] [--row=<id>] [--files-only\|--summary\|--json]`<br>`secrets_rotate [--cipher=aes-256-gcm\|aes-256-cbc]`<br>`system_bundle <export\|restore> <archive-path> [--include-keys] [--force]`<br>`purge_exclusions [list\|add\|remove] [path] [--json]`<br>`--purge (startup flag)`<br>`import <path> [--dry-run] [--upsert <key>] [--atomic]`<br>`export [path] [--format json\|csv]`<br>`clear`<br>`help`<br>`exit / quit` |

### Help page 2 — Directory and Files Commands

| Category | Commands (in displayed order) |
|---|---|
| Directory | `create_dir <dir[,dir...]> [--force] [--atomic]`<br>`drop_dir <dir[,dir...]> [--force] [--atomic]`<br>`move_dir <src[,src...]> <dest> [--force] [--atomic]`<br>`rename_dir <old> <new> [--force] [--atomic]`<br>`show_dir [dir[,dir...]] [--where=key=value] [--order-by=field] [--desc] [--limit=N] [--offset=N] [--json]`<br>`config_dir [dir[,dir...]] [key] [value] [--sync=<true\|false>] [--json]` |
| Files | `create_file <file[,file...]> [--content="<data>"] [--force] [--atomic]`<br>`drop_file <file[,file...]> [--force] [--atomic]`<br>`move_file <src[,src...]> <dest> [--force] [--atomic]`<br>`rename_file <old> <new> [--force] [--atomic]`<br>`show_files [file[,file...]] [--where=key=value] [--order-by=field] [--desc] [--limit=N] [--offset=N] [--json]`<br>`edit_file <file[,file...]> [--set="<content>"] [--append="<content>"] [--replace="<old>" "<new>"] [--force] [--atomic]`<br>`config_files [file[,file...]] [key] [value] [--sync=<true\|false>] [--json]` |

Use `help --page=1` for database commands and `help --page=2` for Directory and Files commands. `--purge` is a startup-only flag; `purge_exclusions` is an interactive command and can also be used from non-interactive dispatch where supported.

## CLI Automation and JSON Output

The Bash entry point supports non-interactive execution through either the standalone script or installed command:

```bash
./customdb.sh --db crm --exec "backup nightly"
cdbm --db crm --exec "select_from customers --where=status=active --order-by=created_at --desc --limit=50" --json
cdbm --db crm --exec "show_files exports --order-by=size_bytes --desc" --json
cdbm --db crm --exec "config_dir reports --json" --json
cdbm --db crm --exec "webhook_list" --json
```

`--db` selects an existing database and `--exec` supplies one CLI command string. Both are required for non-interactive execution. The optional `--json` flag requests structured output from supported commands; JSON is not a universal serializer for every command and does not suppress arbitrary interactive prompts unless that command implements a non-interactive form.

JSON is intended for command output and automation. `select_from` supports repeatable `--where="<column>=<value>"` conditions combined with AND semantics. Every referenced column is validated. Filters are applied before sorting and pagination. `--order-by=<column>` sorts numerically when all non-empty values are numeric; otherwise it sorts using case-insensitive lexical ordering. Ascending is the default and `--desc` reverses the sort. `--limit=N` and `--offset=N` retain their existing pagination behavior.

`show_dir` and `show_files` accept `--where=key=value`, `--order-by=field`, `--desc`, `--limit=N`, and `--offset=N`. `--json` emits a structured response. `config_dir` and `config_files` can return configuration in JSON while reading or updating supported metadata keys. `storage_usage` supports JSON output and targeted database/table/column/row inspection. Use the same CLI interface from cron jobs, systemd units, and shell scripts; the project root remains stable regardless of the caller's current directory.

## Workspace Directory and File Management

Directory and file commands operate on the selected database's workspace root:

```text
db_manage/database/<database>/workspace/
```

Select a database with `use <name>` before running workspace commands. The workspace is separate from the database engine's internal `tables/`, `secrets/`, `api/`, and `backups/` paths. It is intended for user-managed documents, exports, attachments, and project files.

The workspace path validator rejects absolute paths, Windows drive-qualified paths, `..` traversal components, and symbolic links in supplied paths. The resolved result must remain within the active database workspace. Directory and file names are interpreted relative to this root.

Directory metadata and file metadata are stored in `.cdbm_fs_metadata.json`. Supported directory properties include:

| Property | Meaning |
|---|---|
| `permissions` | POSIX permission mode represented as an octal value. |
| `visible` | Application metadata flag used by directory listings. It is not an operating-system access-control rule. |
| `quota_bytes` | Maximum observed directory-tree size enforced by workspace commands. It does not reserve disk space or constrain external writers. |
| `sync` | Metadata flag indicating an application's synchronization preference; it does not start a background synchronization engine. |
| `description` | Operator-supplied directory description. |

Supported file properties include `permissions`, `visible`, `sync`, `description`, and `tags`. File metadata also reports size and timestamps. `visible` and `sync` are application metadata, not filesystem permissions or a guarantee that another process cannot access the path.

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

When `config_dir` or `config_files` is invoked without modification parameters, the interactive configuration menu displays the current metadata and allows the operator to select a property. Positional configuration, `--sync=`, and `--json` forms remain available. `edit_file` without `--set`, `--append`, or `--replace` opens the configured `$VISUAL` or `$EDITOR`, falling back to `vi`.

### Atomic rename semantics in v1.1.0

`rename_file <old> <new> [--force]` and `rename_dir <old> <new> [--force]` share one atomic rename implementation. CDBM validates both resolved paths, rejects symbolic-link sources and unsafe destination parents, checks that the source and destination parent are on the same filesystem, and serializes the operation with a per-database workspace lock. The filesystem move uses `os.replace`; a destination being replaced with `--force` is first moved to a unique temporary backup name. The `.cdbm_fs_metadata.json` update is staged from the previous metadata snapshot and committed after the filesystem rename. On failure, CDBM attempts to roll back the source, prior destination, and metadata snapshot. The operation does not intentionally copy the renamed file or directory into a second permanent location, and the source metadata keys are remapped exactly once to the destination path. Batch `move_*` commands remain sequential and are not changed into a multi-target transaction.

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

## Column Storage Hashing

Version 1.1.4 adds an optional storage mode to `create_column`:

```text
create_column <table[,table...]> <column[,column...]> [--type=plain|sha256|sha512|hmac] [--atomic]
```

The `--type=` option may be used when creating one or more columns. Supported modes are:

| Mode | Stored representation | Key material |
|---|---|---|
| `plain` | Original text; this is the default. | None |
| `sha256` | Lowercase SHA-256 hexadecimal digest. | None |
| `sha512` | Lowercase SHA-512 hexadecimal digest. | None |
| `hmac` | Lowercase HMAC-SHA-256 hexadecimal digest. | The active database master key. |

Examples:

```text
create_column customers email --type=sha256
create_column customers tax_id --type=hmac
create_column customers display_name --type=plain
```

Column modes are recorded in the table's `.column_types.json` metadata. When rows are committed, values in protected columns are transformed to their digest representation before the new table generation is published. This applies to `insert_into` and `update`; API and CDBM remote write paths use the same storage engine. Existing columns without type metadata remain `plain`, and selecting a mode on a newly created column does not retroactively convert data in an existing column.

`select_from` equality conditions and `search` support comparisons against either the original input value or a precomputed digest in the expected hexadecimal format. API and remote comparisons use the same matching logic. For protected columns, `select_from --where` permits `=` and `!=` only; pattern matching and numeric comparison operators cannot be applied to one-way digests. Returned rows contain the stored digest, not the original value.

`sha256` and `sha512` are deterministic unkeyed hashes. They are not encryption, do not conceal repeated values, and can be guessed offline when the input has low entropy. `hmac` uses HMAC-SHA-256 with the database master key and provides a keyed digest, but it remains deterministic and is not reversible. Keep the database master key protected and separately backed up.

`secrets_rotate` is blocked while any database contains an HMAC-protected column. Because the original plaintext is not retained in the table row, CDBM cannot recompute those digests under a replacement master key. Plan an explicit data migration before enabling HMAC mode in an environment that requires future master-key rotation. Column hashing does not protect plaintext supplied through command arguments, terminal capture, shell history, external client memory, or other copies created before the storage engine receives a value.

## HTTP API

Each database can run independent `public` and `secret` API services. Each API type has separate configuration, two distinct secret keys, PID/monitor metadata, instance lock, and event monitor log. A configured address/port pair cannot be reused by another database/API type within the same project. API setup registers two distinct secret keys. Requests authenticate with the API's configured authorization mechanism; query-string key authentication is disabled by default. Public API permissions can be changed individually, and public read-only mode can be enabled.

API setup and edit also expose **RemoteAccess** (`true` or `false`). It defaults to `false`. Enabling it requires HTTPS. `api_key list` displays key identifiers and partial SHA-256 fingerprints rather than the real key material.

API services are optional. Configure the bind address, port, protocol, keys, and public permissions before starting an API. Protect the API with a firewall and use a certificate whose hostname or IP subject alternative name matches the address used by clients.

The CLI helper is:

```text
api_request <public|secret> <cmd> [--insecure]
```

HTTPS certificate verification is enabled by default. For the generated local HTTPS certificate, the helper supplies the configured local `server.crt` through `--cacert`; for other HTTPS endpoints it uses the host operating system's trusted CA store. `--insecure` is available only as an explicit per-request choice and disables verification for that request. Do not use it as a routine workaround for invalid certificates.

The authenticated API includes database-scoped routes for existing database, table, column, record, backup, API, webhook, and connection operations, plus directory and file workspace operations. Workspace routes resolve their targets within the selected database's `workspace/` directory. Public API permissions for write operations default to `false`; an operator must explicitly enable the required permissions. Public read-only mode blocks mutations. Configuration inspection remains read-only, while metadata changes are treated as writes.

### Production response mode (`ApiDebug=false`)

When API configuration sets `ApiDebug=false`, the HTTP service returns production-oriented responses. Success payloads retain the operational result data required by the caller but omit request-context fields, internal API labels, endpoint diagnostics, debug fields, stack/traceback data, and internal metadata. Every HTTP error response (4xx and 5xx), including errors generated by the default request handler, is returned as compact JSON with the exact message `Internal server error.`; the original HTTP status code is retained. The framework's diagnostic HTML and exception details are not returned. The server header does not disclose the CDBM or Python version in this mode.

Before any HTTP response is formatted, the v1.1.4 execution-context redaction filter replaces occurrences of registered active secret values and their `cdbm-sec-ref:` tokens with `[REDACTED-SECRET]` in exception text, tracebacks, and response data. This happens before the `ApiDebug=false` production filter, so production-mode normalization cannot preserve a raw registered secret that appeared in an application error. The same active-secret filter is applied to supported application log writes, including `server.log`, `webhooks.log`, and `security-alerts.log`.

With `ApiDebug=true`, the existing diagnostic decoration remains enabled, subject to the same active-secret redaction. Production response filtering and secret redaction do not replace TLS, authentication, public permission controls, firewall policy, or safe error handling in addon code.

## API Monitor and Intrusion Prevention

When an API is started from a supported interactive terminal, CDBM starts a dedicated monitor process that displays incoming requests and outgoing status records in a structured terminal layout. The monitor identifies the peer IP address and port, address family and source class, HTTP method, normalized route, authentication method, CDBM instance header, bounded user-agent metadata, response status, and elapsed time. Query strings, credentials, authorization values, and request/response bodies are deliberately excluded from the monitor. When the API is started without an interactive TTY, the monitor terminal is not launched; the API continues to write its persistent monitor log and enforces the same security controls.

In v1.1.0 the monitor opens in a **detached terminal window**: a new tmux window is preferred when the parent CLI is running inside tmux; otherwise CDBM tries supported desktop terminal emulators when `DISPLAY` or `WAYLAND_DISPLAY` is available. The monitor does not take over the main CLI terminal. It is registered separately for each `<database>/<public|secret>` instance, follows that instance's managed API PID, and closes when that PID stops. `api_stop`, `api_delete`, database removal/rename, and `system_terminate` clean up the matching monitor metadata. If the host is headless and no tmux session exists, CDBM leaves the main prompt free and reports the persistent event-log path instead of pretending to have opened a window.

Each database's public and secret APIs have independent configuration, credentials, PID/monitor metadata, instance lock, event monitor log, and process output log. The configured address/port pair is checked against other database/API instances and the operating system socket is checked immediately before startup. Request events are written to `db_manage/database/<database>/logs/api-<type>-monitor.log`; process stdout/stderr is written to `db_manage/database/<database>/api/<type>/server.log`. Both log files are project-root artifacts and are included in a full-instance bundle. An optional external `custom-db-manager/api-logs/<project-root-hash>/` state tree is also archived/restored when present, for deployments that maintain such external logs.

The native intrusion-prevention engine keeps per-IP error state in memory and persists ban state under each database's `logs/` directory. The monitor provides an incoming/outgoing event for each handled request, but intentionally redacts credentials, query-string values, and request/response bodies. Ten consecutive 4xx/5xx responses within a 30-second sliding window trigger a quarantine. A 2xx response immediately clears that client's current error sequence. The first ban lasts 300 seconds; repeat offences within a 24-hour cycle escalate to 1,800, 7,200, 28,800, and 86,400 seconds. Loopback addresses are exempt. Additional trusted networks are configured through the `trusted_subnets` setting in `secrets/cdbm/security.cfg`. Ban alerts use the `[BLOCKED] IP x.x.x.x - Repeated errors` format in the API monitor. This is application-layer abuse prevention, not a network firewall or protection against distributed source rotation.

## Database-tree Integrity and Change Approval

At runtime, CDBM maintains a signed canonical manifest and content-addressed snapshots for the **entire resolved project root**, not only the database directory. The baseline includes the root itself and every descendant below it: hidden files, source code, release directories and documentation, addons, project configuration, project-level runtime files, `db_manage/`, all databases, logs, workspace files, symlinks, special filesystem objects, and permission metadata. The external integrity state store is deliberately located outside this protected root so that the reconciler does not recursively monitor or restore its own manifest, lock, ledger, or snapshots.

The external state directory defaults to `${XDG_STATE_HOME:-$HOME/.local/state}/custom-db-manager/integrity/<project-root-sha256>/`. If the configured state location is unusable or resolves inside the project root, CDBM selects a private external fallback. The state directory contains the HMAC key, signed manifest, content-addressed `objects/`, `queue-objects/`, approval queue, authorized-write ledger, initialization markers, and lock. Directories use restrictive `0700` modes and sensitive files use `0600`. The SHA-256 project-root identifier prevents unrelated project roots from sharing an integrity state namespace.

A background reconciler checks the complete tree every 0.5 seconds. It detects unauthorized file creation, content changes, deletion, directory changes, mode/ownership changes, special-object substitutions, and symlink replacement. Regular-file content is represented by SHA-256 snapshots. A stat-identity cache reuses a known digest only when device, inode, mode, UID, GID, size, `mtime`, and `ctime` are unchanged; changed identities are re-hashed, and a file that changes while being read is deferred rather than accepted from an unstable snapshot. Restoration runs under an explicit audit-suppression context and verifies the restored object against its canonical entry before reporting completion.

CDBM-authenticated internal writes are recorded in an HMAC-protected authorization ledger with the writer UID, PID, process start identity, operation class, authorized project-relative paths, and expected post-write object type/hash/size/metadata. The reconciler scans the project tree and then reads the ledger so that a write beginning during a long scan is visible to that same reconciliation cycle. Authorization is bounded to an active writer identity and a short exit grace period; a stale PID, reused PID with a different process start identity, wrong UID, or mismatched expected content is not accepted. One-shot `--exec` commands reconcile before and after dispatch without holding the integrity lock for the entire database operation.

Only paths inside a database's `workspace/` subtree or `secrets/cdbm/` subtree are eligible for external-change approval. A detected external create, modify, metadata change, or deletion is first reverted to the canonical state and its candidate snapshot is stored in the signed approval queue. Run `integrity_status [--json]` to inspect the baseline and pending items. Run `integrity_review <item-id>` to approve one item, `integrity_review all` to approve the pending batch, or add `--reject` to reject a candidate. Approval applies only the selected candidate snapshots and updates the canonical manifest. All other project-root paths, including executable code and release files, are restored immediately without an approval exception.

A v1.0.9 installation may contain a legacy signed baseline under `db_manage/runtime/integrity/`. On first v1.1.0 initialization, CDBM validates the old key ownership/mode, v1 manifest and approval-queue HMACs, object digests, and relative paths; it copies validated snapshots into the external store and maps legacy database-relative entries under `db_manage/database/` while establishing the full project-root baseline. The legacy integrity directory is removed only after the migration data has been verified and transferred. Missing or invalid legacy state stops migration; CDBM does not silently discard the old trust state and create a replacement baseline.

Critical events are written to `db_manage/logs/integrity.log` and, for workspace-visible security events, to `workspace/.cdbm_security_alerts.log`. The CLI has no graphical editor window; the workspace file remains the durable workspace-visible alert surface. The Bash executable snapshot watcher is now limited to interactive standalone executables located outside the project root. If the executable is inside the project root, the root-wide integrity guard is the only watcher for it. The standalone watcher performs one atomic restoration attempt and exits, preventing the restored file from being reinterpreted as a second tamper event by a competing watcher.

`integrity_status` and `integrity_review` catch integrity-state, lock, permission, missing-snapshot, and filesystem failures. Text output contains an error code, a plain-language issue, and an actionable recovery instruction; `--json` returns the same fields under an `error` object. These commands do not expose Python tracebacks or generic raw OS error text.

This mechanism is a local post-write detection and recovery control, not a kernel-level immutable filesystem, synchronous pre-commit hook, distributed lock service, or cryptographic boundary against a hostile process running under the same operating-system account or against root. The external state store and project files remain subject to host-account and administrator privileges. The 0.5-second interval is not instantaneous; stat scanning still touches every project entry and large trees can increase disk I/O, although unchanged file content hashes are reused.


## Bootstrap and Protection Baseline

Every normal CLI startup performs a bootstrap phase before the project-root integrity watcher is launched. Bootstrap validates and creates the managed `db_manage/` root, the database directory, `db_manage/runtime/history/`, `db_manage/runtime/.cli_history`, and the project-level addon directory. It applies restrictive directory and history-file permissions and runs the workspace layout-repair routine before the first canonical baseline is sealed.

The initial `cdbm-protect` baseline is established only after this initialization completes. This ordering prevents directories and history files created by the application's own first-run setup from being reported as unauthorized external changes. Once sealing succeeds, the CLI prints a `[CDBM-PROTECT] ACTIVE` notice. The watcher then starts against the completed baseline. `--bootstrap` is an internal maintenance entrypoint used by startup and restore paths; it is not an interactive command.

### cdbm-protect Executable Mode Handling

The Bash runtime watcher distinguishes the installed `cdbm` command from direct standalone execution. It enforces mode `0755` only when the running executable basename is `cdbm`. When the file is invoked directly as `customdb.sh`, the watcher records and preserves its initial supported baseline mode (`0700` or `0755`). A standalone launch such as `chmod 700 customdb.sh && ./customdb.sh` therefore does not trigger a permission-only tamper restoration loop.

The project-root integrity guard also treats the primary `customdb.sh` inside `PROJECT_ROOT` as the canonical core executable when the application is invoked through the installed wrapper. The canonical source is reconciled as the core rather than being classified and deleted as an unauthorized duplicate.

## Controlled Instance Purge

`--purge` is a startup-only destructive operation. It launches a separate worker in a new terminal emulator window or tmux window where supported. If no separate interactive terminal can be opened, the program reports that it cannot launch the worker; it does not convert the normal CLI prompt into a background cleanup session. The worker requires a TTY and refuses to proceed while managed API, backup, or addon workers are active.

The worker requires three distinct interactive gates: `START PURGE`, the exact acknowledgement `I UNDERSTAND THIS REMOVES CDBM DATA`, and a final confirmation of the form `DELETE N ITEMS`, where `N` is the number of eligible entries found. It prints each scan action and then the complete detected inventory before asking for the final deletion confirmation. A mismatch or interruption cancels further deletion.

The authenticated inventory and custom exclusions are stored outside the project root and are scoped to the current `APP_VERSION` and canonical project-root identifier. `purge_exclusions` manages custom paths relative to the project root:

```text
purge_exclusions list [--json]
purge_exclusions add <relative-path> [--json]
purge_exclusions remove <relative-path> [--json]
```

The scanner traverses the complete project root without following symbolic links. Built-in protected path segments include `.git`, `.github`, `releases`, `backups`, `backup`, `addon-backup`, the executable name `customdb.sh`, and designated protection directories; the resolved running executable and its adjacent `.root` sidecar are also reserved. Custom exclusions apply to matching project-relative paths and descendants. External backup destinations are outside the project root and are never scanned. The worker retains the executable and sidecar until data deletion has completed; after it prints the removal summary, it waits for ENTER, then removes the external purge/protection/vault state, the adjacent `.root` sidecar, the running executable, and the temporary cleanup logs before exiting.

> **Destructive-operation warning:** this workflow permanently removes eligible current-instance data. Create and verify an independent full-instance bundle or external backup before starting it. Inspect the complete detected path list and configured exclusions; do not rely on the command name or confirmation prompts as a substitute for reviewing the inventory.

## Secret Rotation and Full-Instance Bundles

### Atomic master-key rotation

Use `secrets_rotate` to rotate per-database master keys and the addon secret master key and to re-encrypt the supported secret stores:

```text
secrets_rotate
secrets_rotate --cipher=aes-256-gcm
secrets_rotate --cipher=aes-256-cbc
```

The command stages replacement keys, re-encrypted database token/secret maps, webhook and connection secrets, API key-grace material, API configuration secrets, and addon `secrets.enc` stores. It stages the previous content and a protected recovery journal outside the project root, requests the exact confirmation `ROTATE`, and atomically replaces the affected files. On failure or interrupted execution, the next bootstrap attempts journal-based rollback. Stop managed API, backup, and addon workers before rotation; the command refuses to proceed while these workers are active.

AES-256-GCM provides authenticated encryption and is recommended for new secret writes where all clients are compatible. AES-256-CBC/PBKDF2 is retained for compatibility with existing deployments and does not provide authenticated encryption. Keep protected offline copies of required keys and test secret access after rotation. The selected cipher is persisted under `db_manage/runtime/secret_cipher.cfg`; `CDBM_SECRET_CIPHER` can override the runtime selection.

### Full-instance export and restore

Create a migration bundle with:

```bash
cdbm --exec "system_bundle export /secure/exports/instance.tar.gz"
cdbm --exec "system_bundle export /secure/exports/instance-with-keys.tar.gz --include-keys"
```

Restore on a compatible target using the matching v1.1.4 executable:

```bash
cdbm --exec "system_bundle restore /secure/exports/instance.tar.gz --force"
cdbm --exec "system_bundle restore /secure/exports/instance-with-keys.tar.gz --include-keys --force"
```

The archive contains a canonical manifest, an Ed25519 signature, a public verification key, and SHA-256 records for each included payload entry. Export covers the resolved project root and supported external state, including databases, workspaces, logs, runtime history, addons, addon backups, the `cdbm.root` sidecar, the executable when installed outside the project root, project-root integrity snapshots/queues, API process logs, and CDBM vault state. Unsafe or escaping project-root symlinks are rejected rather than followed.

Private key material is excluded by default. `--include-keys` enables an optional AES-256-GCM encrypted escrow and requires an operator passphrase; the passphrase is not stored in the archive. Restore verifies the signature and SHA-256 manifest entries before replacing the target, rejects unsafe archive paths and unsupported object types, stages the new project tree, and maintains a rollback copy until installation succeeds. A non-empty destination requires `--force`. The archive's executable must match the running executable, so use the same release binary at the destination. After restore, CDBM restores supported external artifacts and automatically seals a fresh local project-root baseline.

The bundle is a full-instance migration artifact, not a database-portable export. Preserve the archive and any passphrase/keys with restrictive permissions. The embedded public key supports integrity verification of the signed manifest; verify its fingerprint through a separately trusted channel when publisher authenticity is required. File contents, supported directory layout, and permission modes are migrated; host-specific ownership identities are not guaranteed to match across systems. Review `SECURITY.md` before exporting escrow or restoring an untrusted archive.

## External Database Connections

External connections allow one Custom DB Manager instance to send an approved command to another instance through its configured HTTPS API. They are not a general-purpose remote shell or an unrestricted API proxy.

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

### Remote Interfaces Comparison Table

Review this comparison before enabling `RemoteAccess`, exposing an API listener, or registering an external connection. `api_*` configures an inbound service; `conn_*` configures outbound access from a source database to an authorized target database.

| Dimension | HTTP API (`api_*`) | External Database Connections (`conn_*`) |
|---|---|---|
| Primary use case | Accept authenticated HTTP requests from clients for the database bound to an API service. | Send allow-listed CLI operations from a source CDBM instance to a separately authorized target CDBM database. |
| Transport and authentication | Inbound HTTP/HTTPS; API key authentication with separate `public` and `secret` configurations. HTTPS certificate verification is expected for remote clients. | Outbound HTTPS to the target API; source holds a validated `.cdbm` authorization artifact and sends its target-bound authorization token over TLS. |
| Command execution scope | Existing API routes and API-approved commands for the database selected when the API was configured; public writes require explicit permissions, while `secret` is privileged. | Target-side command allow-list plus the permission scope encoded in the target-issued `.cdbm` artifact; no arbitrary shell, nested `--conn=`, or database lifecycle operations. |
| Database isolation | Each API service is bound to its configured database; requests cannot switch the active database. | The authorization artifact identifies the target instance and database; the target validates that database and scope before each remote execution. The connection record itself belongs to the selected source database. |

## Webhooks

Webhooks send JSON event notifications to configured HTTP or HTTPS destinations. Delivery supports a configurable timeout, limited retries, an optional HMAC-SHA256 signing secret, and a delivery identifier. Use HTTPS for production endpoints. The source-defined `WEBHOOK_EVENT_CATALOG` contains **196 selectable event identifiers** in the following 14 resource groups:

| Resource | Supported events |
|---|---|
| `database` | `database.create_failed`, `database.created`, `database.describe_failed`, `database.described`, `database.drop_failed`, `database.dropped`, `database.dump_failed`, `database.dumped`, `database.list_failed`, `database.listed`, `database.rename_failed`, `database.renamed`, `database.select_failed`, `database.selected` |
| `table` | `table.create_failed`, `table.created`, `table.drop_failed`, `table.dropped`, `table.listed`, `table.query_failed`, `table.rename_failed`, `table.renamed`, `table.truncate_failed`, `table.truncated` |
| `column` | `column.create_failed`, `column.created`, `column.drop_failed`, `column.dropped`, `column.list_failed`, `column.listed`, `column.rename_failed`, `column.renamed` |
| `index` | `index.disable_failed`, `index.disabled`, `index.enable_failed`, `index.enabled`, `index.operation_failed`, `index.rebuild_failed`, `index.rebuilt`, `index.status_checked` |
| `record` | `record.delete_failed`, `record.deleted`, `record.insert_failed`, `record.inserted`, `record.queried`, `record.query_failed`, `record.search_failed`, `record.searched`, `record.update_failed`, `record.updated` |
| `data` | `data.dry_run_completed`, `data.export_failed`, `data.export_started`, `data.exported`, `data.import_failed`, `data.import_started`, `data.imported`, `data.validation_failed` |
| `backup` | `backup.config_update_failed`, `backup.config_updated`, `backup.created`, `backup.delete_failed`, `backup.deleted`, `backup.failed`, `backup.integrity_failed`, `backup.integrity_verified`, `backup.list_failed`, `backup.listed`, `backup.restore_failed`, `backup.restored`, `backup.schedule_update_failed`, `backup.schedule_updated` |
| `api` | `api.auth_failed`, `api.configuration_failed`, `api.configured`, `api.delete_failed`, `api.deleted`, `api.key_add_failed`, `api.key_added`, `api.key_list_failed`, `api.key_listed`, `api.key_remove_failed`, `api.key_removed`, `api.operation_failed`, `api.permission_update_failed`, `api.permissions_updated`, `api.rate_limited`, `api.remote_access_disabled`, `api.remote_access_enabled`, `api.remote_access_failed`, `api.request_failed`, `api.request_succeeded`, `api.start_failed`, `api.started`, `api.status_checked`, `api.status_failed`, `api.stop_failed`, `api.stopped`, `api.update_failed`, `api.updated` |
| `webhook` | `webhook.added`, `webhook.config_checked`, `webhook.create_failed`, `webhook.delete_failed`, `webhook.events_updated`, `webhook.list_failed`, `webhook.listed`, `webhook.operation_failed`, `webhook.ping`, `webhook.removed`, `webhook.secret_add_failed`, `webhook.secret_added`, `webhook.secret_list_failed`, `webhook.secret_listed`, `webhook.secret_remove_failed`, `webhook.secret_removed`, `webhook.start_failed`, `webhook.status_checked`, `webhook.status_failed`, `webhook.stop_failed`, `webhook.test_failed`, `webhook.test_queued`, `webhook.update_failed`, `webhook.updated` |
| `conn` | `conn.config_checked`, `conn.config_failed`, `conn.config_updated`, `conn.create_failed`, `conn.created`, `conn.delete_failed`, `conn.deleted`, `conn.handshake_failed`, `conn.handshake_succeeded`, `conn.list_failed`, `conn.listed`, `conn.operation_failed`, `conn.remote_command_failed`, `conn.remote_command_started`, `conn.remote_command_succeeded`, `conn.secret_add_failed`, `conn.secret_added`, `conn.secret_list_failed`, `conn.secret_listed`, `conn.secret_remove_failed`, `conn.secret_removed`, `conn.status_checked`, `conn.status_failed`, `conn.test_failed`, `conn.tested`, `conn.update_failed`, `conn.updated` |
| `addon` | `addon.config_updated`, `addon.deleted`, `addon.disabled`, `addon.enabled`, `addon.install_failed`, `addon.installed`, `addon.operation_failed`, `addon.secret_added`, `addon.secret_removed`, `addon.start_failed`, `addon.started`, `addon.stop_failed`, `addon.stopped` |
| `system` | `system.process_kill_failed`, `system.process_killed`, `system.process_list_failed`, `system.process_listed`, `system.terminate_failed`, `system.terminated` |
| `directory` | `directory.config_failed`, `directory.config_updated`, `directory.create_failed`, `directory.created`, `directory.delete_failed`, `directory.deleted`, `directory.list_failed`, `directory.listed`, `directory.move_failed`, `directory.moved`, `directory.rename_failed`, `directory.renamed` |
| `file` | `file.config_failed`, `file.config_updated`, `file.create_failed`, `file.created`, `file.delete_failed`, `file.deleted`, `file.edit_failed`, `file.edited`, `file.list_failed`, `file.listed`, `file.move_failed`, `file.moved`, `file.rename_failed`, `file.renamed` |

### Subscription and wildcard rules

- **Exact event selectors:** any identifier listed in the catalogue can be subscribed to individually, for example `record.inserted` or `directory.created`.
- **Global wildcard:** `*` matches every catalogue event, including directory and file workspace events.
- **Accepted resource wildcards:** `database.*`, `table.*`, `column.*`, `index.*`, `record.*`, `data.*`, `backup.*`, `api.*`, `webhook.*`, `conn.*`, `addon.*`, and `system.*` are accepted by the current selector validator.
- **Workspace wildcard limitation:** `directory.*` and `file.*` are not accepted group selectors by the current validator, even though individual `directory.*` and `file.*` event names appear in the catalogue. Use the global `*` or list the required individual workspace events.
- **Comma-separated subscriptions:** `webhook_setup` and the webhook `events` configuration accept a comma-separated selector list. Subscription matching is OR-based: a delivery is selected when at least one selector matches. For example, `record.inserted:orders,record.updated:orders` subscribes to two event kinds for one table.
- **Table-scoped selectors:** use a colon suffix, such as `record.inserted:orders`. The matcher compares `orders` to the `table` value in the event's data payload. A dotted suffix such as `record.inserted.orders` is not the supported syntax. The table suffix is meaningful only when the event payload contains a matching `table` key.
- **Event enable/disable command:** `webhook_events <event> <true|false>` accepts exactly one selector per invocation. It supports `*`, an exact catalogue event, or one of the accepted resource wildcards listed above. It does not parse a comma-separated selector list, and it rejects `directory.*` and `file.*` as group selectors.
- **Global/group/event gates:** outbound webhook delivery is eligible only when the global `*` flag, the event resource-group flag, and the exact event flag are not set to `false`. Unconfigured flags default to enabled. Individual selectors and wildcard switches are per database. Addon worker event queuing is a separate path and occurs before the outbound webhook fan-out gates are evaluated.

Examples:

```text
webhook_events record.inserted false
webhook_events record.inserted true
webhook_events database.* false
webhook_events * true
webhook_setup order-events https://hooks.example.invalid/cdbm "record.inserted:orders,record.updated:orders" signing-key
webhook_configs order-events events "record.inserted:orders,record.updated:orders"
```

The `webhook_events` command changes one global/group/exact event gate. The comma-separated form above belongs to a webhook subscription, not to the toggle command.

Native addons granted `webhook.emit` can emit custom event names at runtime. These dynamically emitted names are not part of the 196-entry static catalogue and cannot be individually registered through the current selector validator. A `*` subscription can still match them; named event and group selectors remain limited to the supported catalogue and accepted group prefixes.

Webhook request payloads include the event name, database, UTC event timestamp, application version, and operation data. The request headers include `X-CustomDB-Event`, `X-CustomDB-Delivery`, and `X-CustomDB-Signature`. If a signing secret is assigned, the signature value uses `sha256=<hex-digest>` over the exact request body. Delivery attempts are recorded in the database-local `webhooks.log`. Delivery outcomes are local-only audit records and are deliberately not sent back through webhook fan-out, preventing recursive delivery loops. Webhook signing secrets are encrypted at rest using the existing database secret-storage mechanism. The supported timeout is 1–30 seconds and the retry count is 0–3.

## Addons and Custom Addon Development

Custom addons are distributed as `.cdbm-addon` packages. The package envelope contains an addon identifier, name, version, minimum CDBM version, description, permission list, entrypoint, Base64 payload, and canonical SHA-256 checksum. The optional `runtime` field distinguishes the native language from the backward-compatible Python runtime.

### Runtime identifiers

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

The native runtime registers the operation namespaces below, plus convenience namespaces that expose existing guarded engine helpers. Operation namespaces check the matching permission identifier shown in the Addon Permissions Matrix before dispatch. Compatibility helper namespaces apply the same underlying checks in their helper methods.

| Namespace | Implemented actions/methods | Authorization behavior |
|---|---|---|
| `database` | `create()`, `drop()`, `rename()`, `list()`, `describe()`, `dump()`, `use()` | Each action requires its corresponding `database.*` identifier. |
| `table` | `create()`, `drop()`, `rename()`, `list()` | Each action requires its corresponding `table.*` identifier. |
| `column` | `create()`, `drop()`, `rename()`, `list()` | Each action requires its corresponding `column.*` identifier. |
| `index` | `enable()`, `disable()`, `rebuild()`, `status()` | Each action requires its corresponding `index.*` identifier. |
| `record` | `insert()`, `select()`, `search()`, `update()`, `delete_all()`, `delete_matching()`, `delete()` | Reads and mutations use the corresponding `record.*` permission; `delete()` selects `record.delete_all` or `record.delete_matching` from its arguments. |
| `data` | `import()`, `export()` | Requires `data.import` or `data.export`. |
| `backup` | `create()`, `list()`, `restore()`, `delete()`, `schedule()`, `configure()` | Each action requires its corresponding `backup.*` identifier. |
| `api` | `status()`, `start()`, `stop()`, `delete()`, `request()`, `setup()`, `edit()`, `permissions()`, `key_add()`, `key_remove()`, `key_list()` | Each action requires its corresponding `api.*` identifier. |
| `webhook` | `list()`, `status()`, `start()`, `stop()`, `delete()`, `test()`, `setup()`, `edit()`, `configure()`, `secret_add()`, `secret_remove()`, `secret_list()`, `events()`, `emit()`, `transform()` | Each action requires its corresponding `webhook.*` identifier. |
| `conn` | `status()`, `delete()`, `test()`, `setup()`, `edit()`, `configure()`, `list()`, `secret_add()`, `secret_remove()`, `secret_list()`, `execute()` | Each action requires its corresponding `conn.*` identifier. |
| `addon` | `list()`, `status()`, `start()`, `stop()`, `delete()`, `install()`, `enable()`, `disable()`, `configure()`, `secret_add()`, `secret_remove()`, `secret_list()`, `config_read()`, `config_write()`, `cli()` | Each action requires its corresponding `addon.*` identifier. |
| `system` | `terminate()`, `process_list()`, `process_kill()`, `storage_usage()` | Each action requires its corresponding `system.*` identifier. |
| `directory` | `create()`, `drop()`, `move()`, `rename()`, `show()`, `configure()` | Each action requires its corresponding `directory.*` identifier. |
| `file` | `create()`, `drop()`, `move()`, `rename()`, `show()`, `edit()`, `configure()` | Each action requires its corresponding `file.*` identifier. |
| `db` | `use()`, `describe()` | Convenience aliases guarded by `database.use` and `database.describe`. |
| `dir` | `create()`, `drop()`, `move()`, `rename()`, `show()`, `config()` | Convenience aliases guarded by the matching `directory.*` operation identifier. |
| `secret` | `get()`, `read()` | Reads are restricted by the addon-secret read capability and `secret.read` operation check, respectively. |
| `config` | `get()`, `set()` | Requires `addon.config_read` or `addon.config_write`. |
| `cli` | `open()`, `register_command()`, `set_help()`, `print()`, `prompt()` | Interactive session, command registration, help, and prompt operations require `addon.cli`; `print()` writes addon CLI output. |
| `worker` | `poll_events()`, `wait()`, `should_stop()` | Requires `bot.worker`. |
| `bot` | `worker()` | Alias for the managed worker capability; requires `bot.worker`. |

The runtime also supplies the bounded built-ins `range`, `len`, `str`, `int`, `float`, `bool`, `min`, `max`, `sum`, `sorted`, `enumerate`, `zip`, `abs`, `round`, `any`, and `all`. The recursion, evaluation-step, and loop-iteration limits apply to interpreted addon execution. The 14 operation namespaces expose all 102 operation permissions; `secret.read` and `bot.worker` complete the 104-identifier manifest permission catalogue.

### Native Addon Secret Access and Reference Tokens

Version 1.1.4 retains the native `secret.get(key)` and `secret.read(key)` methods and adds `secret.ref(key)`. All three operations require the addon's `secret.read` permission.

`secret.get()` and `secret.read()` return a mutable bytearray-backed secret buffer. The engine registers the buffer to the active addon hook or command execution scope and overwrites its contents with null bytes when that scope exits, including when an exception interrupts the hook. Addon code should use the buffer only within that execution and should avoid creating immutable copies of its contents.

`secret.ref(key)` returns an opaque value in the form `cdbm-sec-ref:<token>`. The reference is associated with the requesting addon identifier and its resolved secret-vault path; it does not expose the underlying secret bytes. A reference is valid only in the originating execution context and cannot be carried into an unrelated later hook or process.

The native `webhook`, `conn`, and `api.request` actions accept these references in supported outbound payload values, request parameters, and headers. CDBM resolves the reference during outbound request preparation, keeps the resolved value in engine-managed mutable buffers, and clears those buffers and resolved request material after the transport attempt. Prefer references over reading a secret into an addon variable when the value is needed only for an outbound request.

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

Declare only the capabilities the addon needs. `addon.cli` is valid only for the native runtime. It requires an active interactive TTY; initialization is blocked when the manifest does not declare the capability or when no TTY is available. The addon manifest must also declare at least one runtime capability: `webhook.transform`, `bot.worker`, or `addon.cli`.

#### Addon Permissions Matrix

The native runtime exposes **102 operation permissions across the 14 system subsystems**, plus the `secret.read` and `bot.worker` capabilities, for **104 permission identifiers** in total. Every identifier is accepted only through the explicit manifest allow-list and checked by the native runtime before its corresponding operation is dispatched. Native namespace function names below show the one-to-one action mapping; the manifest identifier is the required permission string.

| Subsystem | Permission identifiers and corresponding native functions |
|---|---|
| `database` | `database.create` → `database.create()`; `database.drop` → `database.drop()`; `database.rename` → `database.rename()`; `database.list` → `database.list()`; `database.describe` → `database.describe()`; `database.dump` → `database.dump()`; `database.use` → `database.use()` |
| `table` | `table.create` → `table.create()`; `table.drop` → `table.drop()`; `table.rename` → `table.rename()`; `table.list` → `table.list()` |
| `column` | `column.create` → `column.create()`; `column.drop` → `column.drop()`; `column.rename` → `column.rename()`; `column.list` → `column.list()` |
| `index` | `index.enable` → `index.enable()`; `index.disable` → `index.disable()`; `index.rebuild` → `index.rebuild()`; `index.status` → `index.status()` |
| `record` | `record.insert` → `record.insert()`; `record.select` → `record.select()`; `record.search` → `record.search()`; `record.update` → `record.update()`; `record.delete_all` → `record.delete_all()`; `record.delete_matching` → `record.delete_matching()` |
| `data` | `data.import` → `data.import()`; `data.export` → `data.export()` |
| `backup` | `backup.create` → `backup.create()`; `backup.list` → `backup.list()`; `backup.restore` → `backup.restore()`; `backup.delete` → `backup.delete()`; `backup.schedule` → `backup.schedule()`; `backup.configure` → `backup.configure()` |
| `api` | `api.status` → `api.status()`; `api.start` → `api.start()`; `api.stop` → `api.stop()`; `api.delete` → `api.delete()`; `api.request` → `api.request()`; `api.setup` → `api.setup()`; `api.edit` → `api.edit()`; `api.permissions` → `api.permissions()`; `api.key_add` → `api.key_add()`; `api.key_remove` → `api.key_remove()`; `api.key_list` → `api.key_list()` |
| `webhook` | `webhook.list` → `webhook.list()`; `webhook.status` → `webhook.status()`; `webhook.start` → `webhook.start()`; `webhook.stop` → `webhook.stop()`; `webhook.delete` → `webhook.delete()`; `webhook.test` → `webhook.test()`; `webhook.setup` → `webhook.setup()`; `webhook.edit` → `webhook.edit()`; `webhook.configure` → `webhook.configure()`; `webhook.secret_add` → `webhook.secret_add()`; `webhook.secret_remove` → `webhook.secret_remove()`; `webhook.secret_list` → `webhook.secret_list()`; `webhook.events` → `webhook.events()`; `webhook.emit` → `webhook.emit()`; `webhook.transform` → `webhook.transform()` |
| `conn` | `conn.status` → `conn.status()`; `conn.delete` → `conn.delete()`; `conn.test` → `conn.test()`; `conn.setup` → `conn.setup()`; `conn.edit` → `conn.edit()`; `conn.configure` → `conn.configure()`; `conn.list` → `conn.list()`; `conn.secret_add` → `conn.secret_add()`; `conn.secret_remove` → `conn.secret_remove()`; `conn.secret_list` → `conn.secret_list()`; `conn.execute` → `conn.execute()` |
| `addon` | `addon.list` → `addon.list()`; `addon.status` → `addon.status()`; `addon.start` → `addon.start()`; `addon.stop` → `addon.stop()`; `addon.delete` → `addon.delete()`; `addon.install` → `addon.install()`; `addon.enable` → `addon.enable()`; `addon.disable` → `addon.disable()`; `addon.configure` → `addon.configure()`; `addon.secret_add` → `addon.secret_add()`; `addon.secret_remove` → `addon.secret_remove()`; `addon.secret_list` → `addon.secret_list()`; `addon.config_read` → `addon.config_read()`; `addon.config_write` → `addon.config_write()`; `addon.cli` → `addon.cli()` |
| `system` | `system.terminate` → `system.terminate()`; `system.process_list` → `system.process_list()`; `system.process_kill` → `system.process_kill()`; `system.storage_usage` → `system.storage_usage()` |
| `directory` | `directory.create` → `directory.create()`; `directory.drop` → `directory.drop()`; `directory.move` → `directory.move()`; `directory.rename` → `directory.rename()`; `directory.show` → `directory.show()`; `directory.configure` → `directory.configure()` |
| `file` | `file.create` → `file.create()`; `file.drop` → `file.drop()`; `file.move` → `file.move()`; `file.rename` → `file.rename()`; `file.show` → `file.show()`; `file.edit` → `file.edit()`; `file.configure` → `file.configure()` |
| Additional native capabilities | `secret.read` → `secret.get()`; `bot.worker` → `worker.poll_events()`, `worker.wait()`, and `worker.should_stop()` |

The native builder validates the same permission catalogue when converting supported Python AST constructs through `--build-addon`. Unsupported permission identifiers and unsupported AST constructs are rejected rather than silently downgraded. The legacy Python runtime remains a separately restricted-by-contract compatibility path but is not an operating-system sandbox; legacy Python code executes with the host account's privileges.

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

In the v1.1.0 source baseline, an addon declaring `addon.cli` is launched in a separate terminal emulator process. Supported launchers are detected from the available terminal environment; an active tmux session is used as a fallback. The main `cdbm` prompt is not replaced by the addon prompt. If no separate terminal launcher is available, `addon_start` returns an error instead of taking over the current terminal.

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

The builder also places a runtime copy under the managed addon workspace so the addon can be discovered and managed by the current workspace. An explicit `--output` path is still honored; the canonical project package is also generated. No manual copying or moving of the package or source file is required. The `addon-backup/` directory is excluded from addon catalog discovery and package registration.

The converter is deliberately conservative, not a universal Python compiler. It supports module-level function declarations, supported event-hook decorators, simple variable assignments, initialized annotations, augmented assignment, expressions, `if` / `elif` / `else`, bounded `for` iteration, bounded `while` loops, `break`, `continue`, `pass`, `return`, and a single `try` / `except` handler without `finally` or `else`.

Imports, nested functions, multiple exception handlers, `finally`, `for-else`, `while-else`, function varargs/kwargs, keyword-only parameters, multi-target assignments, and unsupported expressions are rejected. Inspect and test the generated native source before publishing the package.

### Configuration and secrets

`addon_configs <name>` displays the full configuration object. `addon_configs <name> <key>` reads one key; adding `<value>` stores a value, parsing valid JSON values as JSON and other values as strings. `addon_secret <name> add <key>` prompts for the secret with masked terminal input. `addon_secret <name> remove <key>` deletes it. `addon_secret <name> list` displays only key identifiers and partial SHA-256 fingerprints.

Addon packages, runtime configuration, worker state, source archives, and encrypted secret stores are managed under the project-level addon storage and its managed runtime copy. Project-level build packages and source archives are stored in `addons/` and `addon-backup/`. Addon secret stores and the addon master key are outside database-specific backups and exports; preserve the addon secret master key and any required addon configuration separately when planning disaster recovery.

## Data Import and Export

Import accepts supported JSON/CSV files and export produces portable JSON or CSV output. The JSON interchange envelope identifies the format and format version and contains database/table metadata, columns, and records. Imports validate the input before writing. Use `--dry-run` to inspect the import plan without changing the destination database:

```text
import ./exports/source.json --dry-run
import ./exports/source.json
export ./exports --format json
export ./exports --format csv
```

Imports append rows to existing tables; they do not overwrite existing records. When imported IDs cannot safely be preserved, destination IDs are generated. Import size and row-count limits are enforced by the application.

Exports intentionally contain table names, column definitions, and records. They omit API credentials, private keys, runtime files, backup archives, workspace files, remote-connection artifacts, and addon secrets. Keep exported files protected when they contain business or personal data.

## Backup and Recovery

Backups are stored per database, or in a configured external backup directory on a different filesystem. Backup configuration supports compression, optional AES-256-CBC encryption using OpenSSL PBKDF2, SHA-256 integrity manifests, HMAC-SHA256 manifest signatures, retention, and scheduling.

Use:

```text
backup nightly
backups
backup_restore nightly
backup_delete nightly
```

Where configured, restore verifies checksums and signatures before extracting data. Backups are made from the database directory tree, with explicit exclusions applied to nested backup archives, selected secret keys, remote authorization artifacts, connection stores, PID files, and logs.

### Backup & Export Exclusion Matrix

The table below reflects the source's archive filter and export payload construction. “Included” means the artifact is part of the database backup archive; it does not mean every item is encrypted by the application.

| Artifact or data class | `backup` archive | JSON/CSV `export` | Disaster-recovery action |
|---|---|---|---|
| Table directories, table/column metadata, indexes, and records | Included from the database `tables/` tree. | Table names, column definitions, and records are included; internal index/runtime files are not exported. | Retain a protected database backup; use JSON/CSV when portable table data is sufficient. |
| Database metadata and database-local configuration | Included from the database directory tree, subject to the exclusion rules below. | Excluded, apart from the database name and interchange metadata in the export envelope. | Restore from the database archive; configure operational settings separately when using exports. |
| `workspace/` files and `.cdbm_fs_metadata.json` | Included. | Excluded. | A database backup contains the workspace; an export-only recovery also needs a separate workspace copy. |
| `secrets/tokens/.secrets_master.key` | **Excluded.** | **Excluded.** | Keep an independent protected copy. A restore into an existing database preserves its currently present key; a new host/database needs the original key restored separately to decrypt the database's encrypted secrets. |
| `secrets/backup/backup_encryption.key` | **Excluded.** | **Excluded.** | Preserve it outside the archive. It is required to decrypt an encrypted `.enc` backup. |
| `secrets/backup/backup_manifest.key` | **Excluded.** | **Excluded.** | Preserve it separately when HMAC manifest signing is enabled; it is required to validate the signature. |
| `.cdbm` remote authorization files and `secrets/cdbm/remote_access_*` state | **Excluded.** | **Excluded.** | Re-enable RemoteAccess on the target, issue a new `.cdbm` artifact, transfer it securely, and register it again with `conn_setup` on the source. |
| API configuration, API key registry, and API TLS certificate/private-key files | Included unless an item matches an explicit archive exclusion (the remote authorization state above is excluded). | **Excluded.** | Protect the backup archive as sensitive material. An export-based migration must configure API credentials and TLS independently. |
| Webhook definitions and `secrets/tokens/webhook_secrets.json` signing secrets | Included. | **Excluded.** | A database backup preserves these files; ensure the database master key is available to decrypt encrypted secret stores. Recreate webhook configuration and signing secrets after an export-only migration. |
| `secrets/cdbm/connections.json` and `secrets/tokens/conn_secrets.json` | **Excluded.** | **Excluded.** | Securely transfer or reissue the target `.cdbm` authorization artifact, then recreate the source connection with `conn_setup`. |
| Addon packages, configuration, worker state, encrypted addon secret stores, and `.addon_secrets_master.key` | Outside the database tree; **not included**. | **Excluded.** | Back up the project-level addon package/state directories and addon master key separately. Restore the key and corresponding addon secret data together. |
| Nested `backups/` directory, `.pid` files, and `.log` files | **Excluded.** | **Excluded.** | Preserve backup archives, checksum/signature sidecars, or audit logs separately when required by the retention or compliance policy. |

`backup_restore` preserves key files that already exist in the target database before replacing its data and writes those keys back after extraction. This behavior does not recover keys that were never present on a replacement host. For encrypted backups, the backup encryption key must be available before decryption; when signature verification is enabled, the manifest key must also be available. The database `.secrets_master.key` is required to recover encrypted database-local secrets.

After restoring onto a new host, re-register external connections and re-create remote authorization through the target API as required. Addon package state and addon secrets must be recovered from their separate project-level backup. Test the complete recovery procedure before relying on it for disaster recovery.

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
│   │       ├── tables/
│   │       │   └── <table>/
│   │       │       ├── columns
│   │       │       ├── tables
│   │       │       ├── .column_types.json  # Per-column storage modes
│   │       │       └── index and shard metadata
│   │       ├── workspace/
│   │       │   ├── .cdbm_fs_metadata.json
│   │       │   └── user-managed files and directories
│   │       ├── api/
│   │       │   ├── public/
│   │       │   └── secret/
│   │       ├── secrets/
│   │       │   ├── backup/
│   │       │   ├── tokens/
│   │       │   ├── cdbm/
│   │       │   └── config/
│   │       ├── logs/             # API monitor, security, and intrusion-prevention logs
│   │       └── backups/
│   ├── logs/                    # Project-level integrity and runtime security alerts
│   ├── addons/                  # Managed addon runtime/state mirror
│   └── runtime/
│       ├── integrity/           # Legacy location only; active cdbm-protect state is external
│       ├── history/             # Per-database CLI history
│       │   └── <database>.cli_history
│       ├── .cli_history         # Global CLI history before a database is selected
│       └── secret_cipher.cfg    # Persisted secret-store cipher selection
├── addons/                      # Canonical project-level addon packages and secrets
│   └── <addon_id>/
│       ├── <addon_id>.cdbm-addon
│       ├── catalog.json
│       └── encrypted addon state and secrets
└── addon-backup/
    └── <addon_id>/<version>/<original-source.py>
```

The installed executable's `cdbm.root` sidecar is stored adjacent to `cdbm`, not inside the project root. The actual layout also contains lock files, backup worker metadata, API process files, table storage metadata, addon queue/lock files, addon configuration, logs, and encrypted addon secrets.

The signed integrity state and supported vault, purge, and optional external API-log state are kept outside the project root under the selected private state home (normally `${XDG_STATE_HOME:-$HOME/.local/state}/custom-db-manager/`):

```text
custom-db-manager/
├── integrity/<project-root-sha256>/  # Signed baseline, snapshots, queue and write ledger
├── purge/<project-root-sha256>/      # Version-scoped authenticated purge inventory and exclusions
├── vault/<project-root-sha256>/      # Bundle signing keys, rotation journal and rollback staging
├── restored-history/                # Previous external integrity state retained across restore
└── api-logs/<project-root-sha256>/  # Optional external API-log state; migrated when present
```

In the current executable, API process stdout/stderr is stored at `db_manage/database/<database>/api/<public|secret>/server.log`; redacted request/response telemetry is stored at `db_manage/database/<database>/logs/api-<public|secret>-monitor.log`. Both are project-root files managed by `cdbm-protect`. The optional external `api-logs/` branch is included in signed bundles when an installation has such state, but it is not the active output destination of this release.

## Operational Best Practices
- Use a dedicated operating-system account and a stable project root.
- Keep `db_manage/`, every database `secrets/` category, the project `logs/` directory, and the external `custom-db-manager/` state directory private.
- Install `cdbm` with the least privilege required; use the unprivileged `~/.local/bin` target for ordinary accounts.
- Keep an independent, encrypted/offline copy of each database's `.secrets_master.key`. Do not place it inside the same backup archive or source repository as the database.
- Protect the installed `cdbm.root` sidecar because it determines the persistent workspace location.
- Use HTTPS with a trusted certificate for API services exposed beyond localhost.
- Keep remote access disabled unless a source instance genuinely needs it.
- Store `.cdbm` files and backup encryption keys separately from source code and shared folders.
- Use specific webhook subscriptions rather than `*` when an endpoint only needs a subset of events.
- Enable backup integrity checking and encryption for sensitive datasets, then test restoration regularly.
- Review the API monitor, intrusion-prevention, webhook, and integrity logs after changing API, connection, workspace, or addon configuration.
- Check `integrity_status` after upgrades or unexpected filesystem activity, and review queued workspace or remote-connection changes before approving them.
- Preserve the external `custom-db-manager/integrity/<project-root-sha256>/` manifest key, manifest, snapshots, approval queue, and ledger as a recovery set; do not delete or edit integrity state manually.
- Review `purge_exclusions list` and the full purge inventory before approving a purge; keep external backup destinations outside the managed purge roots.
- Stop managed API, backup, and addon workers before running `secrets_rotate`; verify application access to each secret-backed subsystem afterwards.
- Keep the system-bundle signing fingerprint and escrow passphrase separately from migration archives. Verify the archive hash and restore a test copy before a production migration.
- Keep `db_manage/runtime/secret_cipher.cfg` with the project when migrating; it records the secret-encryption mode selected by `secrets_rotate`.
- Keep directory and file operations inside the database workspace and avoid storing secrets in user-managed plain-text files.
- Use `--force` only when the consequences of a restore, recursive deletion, overwrite, or remote file operation are understood.
- Install addons only from code sources you have reviewed; package checksums validate internal consistency, not publisher identity.
- Prefer native addons for new development. Treat legacy Python addons as fully trusted executable code.
- Prefer `secret.ref()` for native addon credentials used only in webhook, connection, or API requests; grant `secret.read` only to addons that require secret access.
- Protect database master keys separately when using HMAC-protected columns, and plan key rotation before creating those columns.

## Known Limitations
- The project remains a local-first, single-host storage engine; it does not provide distributed transactions, replication, or high availability.
- The Bash launcher and several filesystem/process features target Linux and GNU-compatible utilities.
- Workspace metadata flags such as `visible` and `sync` are application metadata, not operating-system access controls or a background synchronization engine. Directory quotas are enforced by CDBM operations and do not reserve physical disk space or constrain external writers.
- Batch operations are sequential and are not atomic across all requested targets.
- The project-root integrity guard uses a 0.5-second polling interval; detection and restoration are not instantaneous. Every project entry is still stat-checked, while unchanged regular-file hashes are reused when the complete stat identity matches. Large project trees can still increase filesystem metadata I/O.
- The integrity manifest key and canonical snapshots are stored in a private external state directory owned by the same project account. The mechanism can detect and recover from accidental or external same-host changes, but it is not a tamper-proof boundary against root or a hostile process with the same operating-system account.
- External changes under `workspace/` and `secrets/cdbm/` are reverted before approval; approve or reject the queued candidate through the CLI. A graphical workspace editor window is not part of this CLI application; alerts are written to `workspace/.cdbm_security_alerts.log`.
- API `debug=off` returns a generic `Internal server error.` message for HTTP errors; it does not replace TLS, authentication, firewall policy, or careful application error design.
- The `addon.cli` experience, detached API monitor window, and automatic filesystem approval prompt require a supported terminal emulator or an active tmux session. Without one, the API monitor and approval workflow retain persistent logs/queue data but do not open a terminal UI.
- Legacy Python addons run with the host account's privileges. Native addons use a restricted interpreter but are not an OS sandbox.
- The Python-to-native builder supports a defined AST subset and rejects unsupported Python constructs instead of translating them with altered behavior.
- AES-256-CBC/PBKDF2 encryption does not provide authenticated encryption. AES-256-GCM is available for authenticated secret encryption; retain compatible readers and protected offline key copies during migrations.
- The purge confirmation workflow is intentionally destructive and cannot recover data after the executable and temporary state have been removed. Keep an independent full-instance bundle.
- Full-instance bundles require the matching executable release. The bundle signature and embedded public key establish internal integrity; publisher identity still requires an independently trusted public-key fingerprint.
- Full-instance restore maps files to the destination host's current operating-system ownership; numeric UID/GID identity is not promised to remain bit-for-bit across hosts.
- The current webhook validator does not accept `directory.*` or `file.*` as group wildcard selectors; select individual workspace events or use `*`.
- SHA-256 and SHA-512 column modes are unkeyed deterministic hashes and are vulnerable to offline guessing when values have low entropy; they are not encryption.
- Protected-column filtering is equality-based; `select_from --where` does not support pattern or numeric comparison operators on hashed columns.
- HMAC-protected columns prevent `secrets_rotate` from changing the database master key while those columns exist; the one-way digests cannot be recomputed from stored rows.
- Secret-buffer zeroing and redaction cover engine-managed buffers and registered values in the active execution context; they cannot guarantee erasure or redaction of every copy made by addons, libraries, the operating system, terminal capture, or external processes.

## Security

Review [SECURITY.md](SECURITY.md) for the security model, filesystem protections, API controls, addon runtime boundaries, secret storage, and vulnerability reporting guidance. Before sensitive operations, also review the **Remote Interfaces Comparison Table**, **Addon Permissions Matrix**, and **Backup & Export Exclusion Matrix** in this README. Do not expose the privileged `secret` API to untrusted networks. Treat legacy Python addons as trusted executable code.

## Version and Distribution

**Current documentation release:** `v1.1.4`  
**Release directory:** `releases/v1.1.4/`  
**Installation script:** [`customdb.sh`](https://raw.githubusercontent.com/afonsoinaciocarreira-cmd/custom-db-manager/refs/tags/v1.1.4/releases/v1.1.4/customdb.sh)

The official release package consists exclusively of:

- `releases/v1.1.4/customdb.sh`
- `releases/v1.1.4/README.md`
- `releases/v1.1.4/SECURITY.md`

The release script declares `APP_VERSION="1.1.4"`. The package listing above defines the complete official public release contents.

See the [v1.1.4 GitHub release](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/releases/tag/v1.1.4) for the published release information.
