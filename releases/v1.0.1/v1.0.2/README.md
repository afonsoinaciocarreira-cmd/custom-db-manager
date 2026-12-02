# Custom DB Manager CLI — v1.0.2

**A self-contained Bash command-line database manager with an embedded Python service layer, per-database storage, HTTP APIs, backups, and asynchronous webhooks.**

Custom DB Manager is distributed as one executable `customdb.sh` file. Bash provides the interactive command experience; the same file contains the Python implementation used by the CLI, API servers, backup workers, and webhook delivery workers. No separate application module is required.

> **Release:** `v1.0.2`  
> **Release directory:** `releases/v1.0.2/`  
> **Runtime data directory:** `db_manage/` in the working directory from which the script is launched.

---

## What's new in v1.0.2

### CLI and automation

- Bash tab completion for commands, database names, active-database tables, and columns.
- Non-interactive execution with `--db <database> --exec "<command>"`, suitable for cron and shell automation.
- `--json` output for `select_from`, `search`, `show_tables`, and `webhook list`; JSON is also available for webhook status and webhook-secret listing.
- Secret arguments supplied to `api_key` and `webhook_secret` are redacted from the persisted CLI history.

### Data import and storage

- `import <path> --dry-run` parses and validates an import without changing tables or records. The result reports the source, table count, row count, new tables, and new columns.
- Newline and carriage-return characters are supported inside cell values, including quoted multiline CSV cells. NUL characters remain prohibited.
- Imported records are appended. Existing destination records are preserved; destination IDs are generated when source IDs cannot safely be preserved.

### HTTP API

- HTTP routes cover the database-scoped management, schema, record, import/export, backup, API configuration, webhook, and managed-process operations available to the active database.
- `GET /health` provides a small unauthenticated service-health response.
- `select_from` routes accept `limit` and `offset` query parameters.
- `allow_query_key=false` is the default. Clients should use `Authorization: Bearer ...`.
- The public API can be configured with `read_only=true` to deny write operations.
- API requests are bound to the database selected when the API server is configured and started. Database navigation and cross-database lifecycle operations are not exposed.

### Webhooks

- Per-database webhook registration, editing, testing, secret management, and configuration.
- Exact event subscriptions, group wildcards (`record.*`, `backup.*`, `api.*`), the global wildcard (`*`), and table-specific filters such as `record.inserted:contacts`.
- Asynchronous delivery, HMAC-SHA256 signatures, configurable timeouts, retry limits, and bounded per-database delivery logs.
- `webhook config` follows the same display/query/update pattern as `backup_configs`.

---

## Requirements

- Bash 4.3 or later with programmable completion/readline support for interactive tab completion.
- Python 3.12 or later. The program uses Python's standard library for its embedded service layer.
- Linux is the primary supported runtime. Process lifecycle management uses Linux `/proc` and `flock` facilities.
- OpenSSL is required when using encrypted backups or when the HTTPS server needs to generate its local self-signed certificate.
- A terminal emulator is optional and is only used for separate backup log-viewer windows when one is available.

The HTTP server, import/export engine, backup engine, and webhook sender do not require a third-party Python package. Network access is needed only for API clients and outbound webhook delivery; the local CLI and data engine operate without a cloud service.

## Installation

Download the release script and make it executable:

```bash
mkdir -p custom-db-manager
cd custom-db-manager
curl -fL \
  https://raw.githubusercontent.com/afonsoinaciocarreira-cmd/custom-db-manager/refs/heads/main/releases/v1.0.2/customdb.sh \
  -o customdb.sh
chmod 700 customdb.sh
./customdb.sh
```

The `db_manage/` directory is created in the current working directory. Run the program consistently from the same directory so that it uses the intended data store.

For an installation that is not yet published at the above repository path, copy `customdb.sh` from the supplied `releases/v1.0.2/` directory instead.

## Quick start

Start the interactive CLI:

```bash
./customdb.sh
```

Create and select a database, then create a table and insert records:

```text
create_database crm
use crm
create_table contacts
create_column contacts name email notes
insert_into contacts name "Alice"
select_from contacts
```

The `insert_into` command is append-only. It does not replace existing rows. Add other fields using the command's supported column/value syntax or the import/API interfaces.

## Command reference

Use `help` inside the CLI for the command list available in the running script.

### Database management

| Command | Purpose |
|---|---|
| `create_database <name>` | Create a database. |
| `drop_database <name>` | Delete a database. Destructive. |
| `rename_database <name> <newname>` | Rename a database. |
| `use <name>` | Select the active database. |
| `show_databases` | List databases. |
| `describe <name>` | Show database metadata. |
| `dump_db` | Display the active database dump. |

### Tables, columns, and records

| Command | Purpose |
|---|---|
| `create_table <name>` | Create a table. |
| `drop_table <name>` | Drop a table. Destructive. |
| `rename_table <name> <newname>` | Rename a table. |
| `show_tables [table] [--json]` | List tables or inspect a table. |
| `create_column <table> <column>` | Add a column. |
| `drop_column <table> <column>` | Remove a column. Destructive to values in that column. |
| `show_columns <table>` | List a table's columns. |
| `rename_column <table> <old> <new>` | Rename a column. |
| `insert_into <table> ...` | Append a record. |
| `select_from <table> [--limit=N] [--offset=N] [--json]` | Read records, optionally paginated. |
| `search <table> <column> <value> [--json]` | Search records. |
| `update <table> <column> <old> <new>` | Update matching values. |
| `delete_from <table>` | Delete all records from a table. Destructive. |
| `delete_record <table> <column> <value>` | Delete matching records. Destructive. |
| `index <table> <on\|off\|rebuild\|status>` | Manage a table's index. |

### Backup and recovery

| Command | Purpose |
|---|---|
| `backup [name] [--force]` | Create a database backup. |
| `backups` | List available backups. |
| `backup_restore <name> [--force]` | Restore a backup. Replaces current database contents. |
| `backup_delete <name> [--force]` | Delete a backup. |
| `backup_schedule <func> <true\|false> <interval>` | Configure scheduled backup jobs. |
| `backup_configs [key] [value]` | Display or update backup settings. |

Backup settings include compression, retention, integrity verification, manifest signing, encryption, storage permissions, and `backup_storage_path`. A configured secondary backup path must already exist, be writable, and be on a different filesystem from the main `db_manage` directory.

### API administration

| Command | Purpose |
|---|---|
| `api_setup <public\|secret>` | Configure an API listener. |
| `api_edit <public\|secret>` | Edit an API listener. |
| `api_start <public\|secret>` | Start an API listener. |
| `api_stop <public\|secret> [--force]` | Stop an API listener. |
| `api_delete <public\|secret>` | Stop and remove an API listener configuration. |
| `api_status <public\|secret>` | Show API status. |
| `api_permissions [permission] [true\|false]` | Inspect or change public API permissions. |
| `api_key <add\|remove\|list> [key]` | Manage database API keys. |
| `api_request <public\|secret> <endpoint>` | Send a GET request to a running listener using Bearer authentication. |

Each API listener requires two distinct configured keys. The `secret` listener bypasses the public permission matrix, so restrict its bind address and network access accordingly. The `public` listener uses an explicit permission file; new permission entries default to `false`.

During `api_setup` and `api_edit`, `allow_query_key` defaults to `false`. The public listener also offers `read_only`, defaulting to `false`. These settings are stored in that database's API configuration.

### Webhook management

| Command | Purpose |
|---|---|
| `webhook list [--json]` | List registered webhooks. |
| `webhook add <name> <url> [events] [--retries=N] [--secret=NAME]` | Register a destination. |
| `webhook remove <name>` | Remove a destination. |
| `webhook_edit <name> [--url=URL] [--events=LIST] [--status=active\|inactive] [--secret=NAME\|none] [--retries=N]` | Edit a destination. Without options, prompts for values. |
| `webhook_status <name> [--json]` | Show configuration and recent delivery history. |
| `webhook_test <name>` | Send a synchronous `webhook.ping` test. |
| `webhook_secret list` | List secret names (not secret values). |
| `webhook_secret add <secret>` | Register an HMAC signing secret. |
| `webhook_secret remove <secret\|webhook_secret_N>` | Remove an unused secret. |
| `webhook config [key] [value]` | Show all webhook settings, show one setting, or update one setting. |

Webhook configuration keys:

| Key | Default | Accepted values |
|---|---:|---|
| `default_retries` | `1` | `1`–`3` additional retries after the first attempt. |
| `timeout_seconds` | `5` | `1`–`60` seconds per attempt. |
| `max_log_entries` | `500` | `10`–`10000` retained log records. |

Examples:

```text
webhook_secret add "replace-with-a-long-random-secret-at-least-16-bytes"
webhook add crm_events https://hooks.example.net/customdb "record.*,backup.*" --retries=2 --secret=webhook_secret_1
webhook config default_retries 2
webhook config timeout_seconds 8
webhook list
webhook_status crm_events
webhook_test crm_events
```

Use a securely generated secret with at least 32 random bytes in production. A secret is referenced by its generated name; secret values are not returned by the listing command.

### System and data exchange

| Command | Purpose |
|---|---|
| `system_process` | List managed API and backup processes. |
| `system_process kill <database\|public\|secret\|backup\|backup_delete\|pid>` | Stop a managed process. CLI scope includes processes managed by this installation. |
| `system_terminate [--force]` | Stop managed services and remove the `db_manage` data directory. Destructive. |
| `import <path> [--dry-run]` | Import supported external data or validate without writing. |
| `export [path] [--format json\|csv]` | Export the active database. |
| `clear`, `help`, `exit`, `quit` | CLI presentation and session commands. |

## Non-interactive execution

The non-interactive entry point executes one command against an explicitly named, existing database and exits:

```bash
./customdb.sh --db crm --exec "select_from contacts --limit=50 --offset=0 --json"
./customdb.sh --db crm --exec "search contacts email alice@example.com --json"
./customdb.sh --db crm --exec "backup nightly-$(date +%F) --force"
./customdb.sh --db crm --exec "import /srv/imports/contacts.csv --dry-run"
```

The command parser honours shell-style quoting inside the `--exec` string. Use normal shell quoting around the complete command argument so Bash passes it as one argument to the script.

This mode is appropriate for scripts and cron jobs. It does not start an interactive prompt. Commands that change database selection or manage the installation's database catalogue are intentionally unavailable in this mode: `create_database`, `drop_database`, `rename_database`, `show_databases`, `use`, and `system_terminate` are rejected. The supplied database must already exist.

Example cron entry:

```cron
15 2 * * * /opt/customdb/customdb.sh --db crm --exec "backup nightly --force" >> /var/log/customdb-backup.log 2>&1
```

## JSON output and pagination

Use the supported JSON switches for machine-readable terminal output:

```bash
./customdb.sh --db crm --exec "select_from contacts --limit=100 --offset=0 --json"
./customdb.sh --db crm --exec "search contacts email alice@example.com --json"
./customdb.sh --db crm --exec "show_tables --json"
./customdb.sh --db crm --exec "webhook list --json"
```

The `select_from` JSON object includes `table`, `columns`, `total`, `limit`, `offset`, and `records`. `--limit` and `--offset` must be non-negative integers; the API limits a single page to at most 10,000 rows. Omitting `limit` returns all rows from the requested offset.

## Import, validation, and multiline values

Supported import inputs include the interchange JSON/JSONL formats, CSV, TSV, XML, and supported SQLite/SQLite-compatible SQL inputs. Directory imports can contain supported table files and package manifests. The import reader validates file size and record-count limits before applying data.

Validate before writing:

```bash
./customdb.sh --db crm --exec "import /srv/imports/crm-export --dry-run"
```

A successful dry-run prints a JSON validation report with:

- total source table count and row count;
- each table's name and whether it would be created;
- columns that would be added to an existing table;
- row counts per table.

A dry-run does not create tables, add columns, or append rows. A failed parse or validation returns an error and does not apply the import plan. A normal import appends records and preserves existing destination records. Importing multiple tables is not a single all-or-nothing transaction: a runtime write failure after validation may leave earlier tables imported.

Cell values may contain LF (`\n`) and CR (`\r`) characters. CSV fields must follow standard quoting rules to contain line breaks. NUL (`\0`) characters are rejected. Input limits include 256 MiB per import file and a maximum of 1,000,000 imported rows.

## HTTP API

### Base URL and health

The configured listener creates a database-specific base path in the form:

```text
http[s]://<address>:<port>/customdb/<api-name>/
```

`api-name` is derived from the configured API name. Use `api_status` to inspect the listener configuration and base path.

`GET /health` is intentionally unauthenticated and returns only service status, uptime, and version:

```json
{"status":"ok","uptime_seconds":12.345,"version":"1.0.2"}
```

All other API routes require authentication.

### Authentication

Preferred request header:

```http
Authorization: Bearer <key1>/<key2>
```

The two keys must be distinct and match the configured pair. A colon or comma separator is also accepted by the current authenticator. URL query authentication (`?key=...`) is disabled by default and is accepted only when `allow_query_key=true` is explicitly enabled. Credentials in URLs can leak through shell history, proxy logs, access logs, browser history, and monitoring systems; keep query authentication disabled.

Example:

```bash
curl --fail-with-body \
  -H 'Authorization: Bearer KEY_ONE/KEY_TWO' \
  'http://127.0.0.1:8080/customdb/api/select_from/contacts?limit=25&offset=0'
```

### API endpoint catalogue

All paths below are relative to the configured API base path. Query parameters and JSON request bodies are combined; JSON request bodies must be valid UTF-8 JSON. For write operations, send a JSON object with the fields shown.

| Method | Endpoint | Purpose |
|---|---|---|
| `GET` | `/` or `/status` | Listener status and table list. |
| `GET` | `/health` | Minimal unauthenticated health response. |
| `GET` | `/describe` | Metadata and table summaries for this database. |
| `GET` | `/dump_db` | Metadata and table list for this database. |
| `GET` | `/show_tables` | List tables. |
| `GET` | `/show_tables/<table>` | Return one table's columns and records. |
| `GET` | `/show_columns/<table>` | List table columns. |
| `GET` | `/select_from/<table>` or `/select/<table>` | Read records; accepts `limit` and `offset`. |
| `GET` | `/search/<table>?column=<column>&value=<value>` | Search records. |
| `POST` | `/insert_into/<table>` or `/insert/<table>` | Append a record using `data`, `record`, `values`, or record fields. |
| `PUT`, `PATCH` | `/update/<table>` | Update records matching `column` and `old`/`value` to `new`/`new_value`. |
| `DELETE` | `/delete_from/<table>` | Delete all records in a table. |
| `DELETE` | `/delete_record/<table>` | Delete records by `column` and `value`/`target`. |
| `POST` | `/create_table/<table>` | Create a table. |
| `DELETE` | `/drop_table/<table>` | Drop a table. |
| `PUT`, `PATCH` | `/rename_table/<table>` | Rename a table with `new_name` or `new`. |
| `POST` | `/create_column/<table>` | Add column(s) using `column`, `columns`, or `name`. |
| `DELETE` | `/drop_column/<table>` | Drop a column using `column` or `name`. |
| `PUT`, `PATCH` | `/rename_column/<table>` | Rename a column using `old`/`column` and `new`/`new_column`. |
| `GET`, `PUT`, `POST` | `/index/<table>` | Read index status or set `action=on`, `off`, or `rebuild`. |
| `POST` | `/import` | Import a server-side `path`/`source`; optionally set `dry_run=true`. |
| `GET`, `POST` | `/export` | Export the active database; supports `format=json\|csv`, `path`, and `force`. |
| `POST` | `/backup` | Create a backup; optional `name` and `force`. |
| `GET` | `/backups` | List backups. |
| `POST` | `/backup_restore/<name>` | Restore a backup. |
| `DELETE` | `/backup_delete/<name>` | Delete a backup. |
| `GET`, `PUT`, `POST` | `/backup_configs` | Read or set a backup configuration `key` and `value`. |
| `GET`, `PUT`, `POST` | `/backup_schedule` | Read or update `func`, `enabled`, and `interval`. |
| `GET`, `PUT`, `POST` | `/api_permissions` | Read or change a public permission with `permission` and `value`. |
| `GET`, `POST`, `DELETE` | `/api_key` | List redacted key records, add a key, or remove a key. |
| `GET` | `/api_status[/<public\|secret>]` | Inspect an API listener belonging to this database. |
| `POST` | `/api_start/<public\|secret>` | Start this database's API listener. |
| `POST` | `/api_stop/<public\|secret>` | Stop this database's other API listener. A listener cannot stop itself. |
| `DELETE` | `/api_delete/<public\|secret>` | Delete this database's other API configuration. A listener cannot delete itself. |
| `POST`, `PUT` | `/api_config/<public\|secret>` | Configure an API listener belonging to this database. |
| `GET`, `POST` | `/webhooks` | List or add webhooks. |
| `GET`, `PUT`, `PATCH`, `DELETE` | `/webhooks/<name>` | Inspect, edit, or remove a webhook. |
| `POST` | `/webhook_test/<name>` | Send a synchronous signed test event. |
| `GET`, `POST` | `/webhook_secrets` | List secret names or add a signing secret. |
| `DELETE` | `/webhook_secrets/<name>` | Remove an unused signing secret. |
| `GET`, `PUT`, `POST` | `/webhook_config` | Read or update webhook configuration. |
| `GET` | `/system_process` | List managed services belonging to this database. |
| `POST` | `/system_process/kill/<public\|secret\|backup\|backup_delete>` | Stop one of this database's supported managed processes. |
| `POST` | `/command` or `/commands` | Execute an allow-listed CLI operation against this database. |

The `/api_setup/<type>` and `/api_edit/<type>` aliases are also accepted for `POST` and `PUT` respectively; they update the listener configuration for the same database. API configuration accepts `allow_query_key`/`allowQueryKey` and `read_only`/`readOnly` field spellings.

#### Generic command endpoint

`POST /command` accepts a JSON object:

```json
{"command":"select_from","args":["contacts"]}
```

The allow-list contains active-database operations such as schema/record operations, import/export, backup management, API key/permission management, and webhook management. `describe` and `dump_db` accept no database name other than the configured one.

**Database isolation is intentional:** API endpoints do not create, drop, rename, enumerate, or switch databases. The following operations are prohibited through HTTP, including `/command`: `create_database`, `drop_database`, `rename_database`, `show_databases`, `use`, and `system_terminate`. The listener can only work against the database fixed at startup. `system_process` API routes are also restricted to that database's own managed services. This restriction does not remove those commands from the local interactive CLI where appropriate.

### Pagination

Use the optional `limit` and `offset` parameters:

```text
GET /select_from/contacts?limit=50&offset=100
```

`limit` and `offset` must be non-negative integers. `limit` may not exceed 10,000. The response includes the total matching table row count and the selected page.

### Public API permissions and read-only mode

The public API starts with every command permission set to `false`. Enable only the operations required by the integration:

```text
api_permissions select_from true
api_permissions show_tables true
api_permissions search true
```

The `secret` API listener bypasses this public permission matrix but still requires authentication. Do not expose it to untrusted networks.

When `read_only=true` is configured for the public API, HTTP write methods are rejected even if a public permission is enabled. Export requests and index-changing actions are also treated as writes. Read operations remain available when their permission is enabled. The setting does not apply to the `secret` API or to local CLI commands.

### API operational limits

- The public API applies a per-client-IP limit of 10 requests in a rolling five-second window.
- HTTP request bodies are limited to 2,000,000 bytes.
- API handlers use a threaded HTTP server.
- HTTPS mode uses a local certificate/key pair; the automatically generated certificate is self-signed and must not be treated as a publicly trusted certificate.
- API keys and configuration are stored per database with restrictive file permissions where supported.

## Webhook event catalogue

A webhook can subscribe to one or more exact event names, a group wildcard, or `*` for all events. Add `:<table>` to an event filter to restrict it to a table, for example `record.inserted:contacts`. Multiple filters are comma-separated in the subscription value.

| Group | Events |
|---|---|
| Database | `database.created`, `database.selected`, `database.renamed`, `database.dropped`, `database.dumped` |
| Tables | `table.created`, `table.renamed`, `table.dropped`, `table.truncated` |
| Columns | `column.created`, `column.renamed`, `column.dropped` |
| Indexes | `index.enabled`, `index.disabled`, `index.rebuilt` |
| Records | `record.inserted`, `record.queried`, `record.searched`, `record.updated`, `record.deleted` |
| Data exchange | `data.import_started`, `data.imported`, `data.import_failed`, `data.exported`, `data.export_failed` |
| Backups | `backup.created`, `backup.failed`, `backup.restored`, `backup.restore_failed`, `backup.deleted`, `backup.schedule_updated`, `backup.config_updated` |
| HTTP API | `api.configured`, `api.updated`, `api.started`, `api.stopped`, `api.deleted`, `api.permissions_updated`, `api.key_added`, `api.key_removed`, `api.auth_failed`, `api.rate_limited` |
| Webhooks | `webhook.ping`, `webhook.added`, `webhook.updated`, `webhook.removed`, `webhook.secret_added`, `webhook.secret_removed` |
| System | `system.process_killed`, `system.terminated` |

Group patterns include `database.*`, `table.*`, `column.*`, `index.*`, `record.*`, `data.*`, `backup.*`, `api.*`, `webhook.*`, and `system.*`.

Some lifecycle events are deliberately synchronous so the notification can be sent before the affected database or runtime state is removed. Ordinary operation notifications are queued to a separate worker. A worker failure or machine shutdown can still interrupt pending delivery; webhooks are best-effort notifications, not a durable message-broker guarantee.

### Webhook request format and signatures

Each delivery is an HTTP `POST` with a compact UTF-8 JSON body. The body includes the event name, database name, timestamp, unique delivery ID, optional table name, and event data. Headers include:

- `Content-Type: application/json`
- `User-Agent: CustomDB-Manager/1.0.2`
- `X-CustomDB-Event`
- `X-CustomDB-Delivery`
- `X-CustomDB-Signature: sha256=<hex>` when a secret is configured

The signature is HMAC-SHA256 over the exact request-body bytes. Receivers must verify the signature against the raw body before parsing or re-serializing JSON. A 2xx response indicates successful delivery. HTTP 5xx responses and network/timeout failures are retried up to the configured number of additional attempts; 4xx responses are not retried.

Each attempt appends a short record to the active database's `secrets/webhooks.log`, including timestamp, webhook name, event, table, HTTP status code, latency, error, and attempt number. The log is bounded by `max_log_entries`. Payload bodies and signing secrets are not written to this log.

## Storage layout

The main data directory is created relative to the current working directory:

```text
db_manage/
├── database/
│   └── <database>/
│       ├── <database>.db
│       ├── tables/
│       ├── api/
│       │   ├── public/
│       │   └── secret/
│       ├── backups/
│       └── secrets/
│           ├── database.cfg
│           ├── backup_configs.cfg
│           ├── backup_schedule.cfg
│           ├── webhook_configs.cfg
│           ├── webhooks.json
│           ├── webhook_secrets.json
│           ├── webhook_queue/
│           └── webhooks.log
└── runtime/
```

Table records are stored in JSON Lines data files, with generation/shard metadata and table-level locks. The engine publishes updates using atomic file replacement and coordinates cooperating CLI/API workers with file locks. Do not edit table data, indexes, manifests, or secret files by hand while the application is running.

## Upgrade from v1.0.1

1. Stop the public/secret API listeners and scheduled backup workers cleanly.
2. Create and verify a backup of each important database. Preserve the backup encryption and manifest-signing keys separately when those features are enabled.
3. Keep the existing `db_manage/` directory intact.
4. Replace the old script with the v1.0.2 `customdb.sh` file and keep its executable permissions restricted.
5. Start v1.0.2 from the same working directory and check each database with `describe`, `backups`, `api_status`, and `webhook config`.
6. Review API settings and public permissions before exposing any listener. Existing API configurations are interpreted with `allow_query_key=false` and `read_only=false` when those new keys are absent.
7. Run `import ... --dry-run` on representative files before importing them.

Do not delete or regenerate `db_manage/` during an upgrade. Existing data and credentials are runtime state, not release files.

## Security and operational guidance

- Read [`SECURITY.md`](SECURITY.md) before exposing an API listener or configuring webhook destinations.
- Keep `db_manage/` on a trusted local filesystem. Restrict its owner and permissions; do not share the secrets directory.
- Bind the public API to a trusted interface, use HTTPS with a properly managed certificate, and limit network access with a firewall or reverse proxy.
- Keep query-string authentication disabled. Use `Authorization: Bearer` and rotate both keys if a credential is exposed.
- Enable only the public API permissions that are needed. Enable `read_only=true` for integrations that only need to read.
- Treat the `secret` API listener as a privileged interface.
- Do not register webhook destinations that you do not control or trust. Webhook payloads may contain database record values.
- Keep independent backups and preserve the keys required to decrypt or verify them.
- Do not use `system_terminate` except when you intentionally want to stop managed services and remove the entire `db_manage/` directory.

## Release metadata

- **Version:** `1.0.2`
- **Release title:** `Custom DB Manager v1.0.2 — API Expansion, Automation & Webhooks`
- **Release tag:** `v1.0.2`
- **Release directory:** `releases/v1.0.2`

## License

Use and redistribution are governed by the license declared by the repository. Review the repository's license file before redistributing this release.
