### Tag version

`v1.1.1`

### Release title

Custom DB Manager v1.1.1 — Native Addon CLI, Advanced Data Constraints & Security Operations Edition

### Description

# What's New in v1.1.1

### Native Addon Language and Developer Workflow

- **Self-documenting command registration:** Native addons can declare help categories with `cli.register_category("name")` and register commands with `cli.register_command("name", "description", "category")`. The category argument is optional; commands without a category are grouped under `Uncategorized`. The generated sub-CLI help menu lists built-in commands first, followed by explicitly declared categories in declaration order, categories introduced directly through command registration, and the `Uncategorized` section. `cli.set_help()` remains available as an advanced manual override.
- **Native argument parsing:** `cli.parse_args(payload)` structures positional arguments and flags, including `--where`, `--force`, and `--json`, for use inside `@on_cli_command` handlers.
- **Sub-CLI completion:** Readline completion dynamically includes commands registered by the active addon.
- **Isolated addon state:** `state.get()` and `state.set()` provide lightweight per-addon JSON key-value persistence for cursors, counters, and cache metadata without using database tables or workspace files.
- **Hot reload and starter templates:** `addon_reload <name>` revalidates an installed package and restarts its active worker. `--init-addon <name>` generates a commented Python starter source with CLI and event-hook examples.
- **Package inspection:** `addon_inspect <file.cdbm-addon>` reports package metadata, declared permissions, SHA-256 checksum, and extracted native source before installation.
- **AST verification:** `--build-addon` accepts two- and three-argument `cli.register_command()` calls and provides mutually exclusive `--check` and `--emit-native` modes to validate or preview generated native code without writing package files.

### Commands, CLI, Logs, and Help

- **Direct integrity log inspection:** `integrity_logs [--limit=N] [--json]` reads recent integrity and workspace security records directly from the CLI.
- **Unified audit export:** `audit_export [--from=YYYY-MM-DD] [--to=YYYY-MM-DD] [--json]` consolidates supported integrity, API security/block, and webhook delivery records into a date-filtered JSON report.
- **Automatic log rotation:** `integrity.log` and `api-*-monitor.log` use configurable size-based rotation and bounded archive retention. `CDBM_LOG_MAX_BYTES` controls the threshold and `CDBM_LOG_ARCHIVES` controls retained archives.
- **Expanded JSON output:** `describe`, `show_databases`, and `addon_status` provide structured `--json` output; `api_metrics` supports JSON serialization.
- **Atomic batch operations:** Supported database and workspace mutation commands accept `--atomic`. CDBM snapshots the active database tree and restores it when a target reports failure. Sequential behavior remains the default when the flag is omitted.

### Integrity, Security, and Encryption

- **Temporary integrity pause:** `integrity_pause <seconds>` records an authenticated, expiring maintenance pause with a maximum duration of 24 hours.
- **Signed path exclusions:** `integrity_exclusions [list|add|remove] [path] [--json]` manages authenticated, project-root-relative exclusions for selected temporary or cache paths.
- **Authenticated encryption:** AES-256-GCM is available for new secret-file writes through `CDBM_SECRET_CIPHER=aes-256-gcm` and for encrypted backups through `backup_cipher=aes-256-gcm`. AES-256-CBC/PBKDF2 remains the compatibility default.
- **Reduced integrity/log contention:** Protected log appends use a separate non-blocking rotation lock. Integrity status can read a verified snapshot while the exclusive guard lock is busy, and background reconciliation retries transient busy states rather than terminating the API service.

### Database and Query Enhancements

- **Advanced query operators:** `select_from --where` supports `!=`, `>`, `<`, and `~=` in addition to equality. Numeric values use numeric comparison; non-numeric `>` and `<` comparisons use case-insensitive lexical ordering. `~=` performs a case-insensitive substring match.
- **Schema constraints:** `column_constraints <table> <column> [--unique=true|false] [--required=true|false]` configures uniqueness and required-value checks. Existing rows are validated when a constraint is enabled, and subsequent record writes are checked at commit time.
- **Upsert imports:** `import <path> --upsert <key>` updates an existing record with a matching key or inserts a new record when no match exists. Imports without `--upsert` retain their existing incremental behavior.

### Webhooks, HTTP API, and Remote Connections

- **Expanded event selectors:** Webhook subscriptions accept `directory.*` and `file.*` group selectors, as well as prefix patterns such as `addon.custom.*` for dynamically emitted addon events.
- **Resource-oriented REST routes:** Authenticated `GET /db/<table>` and `POST /db/<table>` routes provide table reads and record insertion alongside the existing CLI command executor. GET supports filtering and pagination; POST remains subject to API permissions and read-only policy.
- **API key rotation:** `api_key rotate` issues replacement API credentials, supports a configurable grace period for previous keys, and can refresh remote `.cdbm` authorization artifacts.
- **API metrics:** `api_metrics <public|secret> [--json]` aggregates request volume, average latency, and blocked IP addresses over the previous 24 hours.

### Compatibility, Operational Boundaries & Distribution

- The application retains its single-file Bash launcher with embedded Python service layer. No separate project Python module or third-party Python package is required at runtime.
- Existing AES-256-CBC/PBKDF2 secret files remain readable. Changing the cipher selection does not retroactively re-encrypt existing files. Preserve database and backup master keys in protected offline storage.
- `--atomic` is a local rollback mechanism for supported database-scoped operations, not a distributed transaction. It does not undo external webhook deliveries or other effects outside the snapshotted database tree.
- Native addons run in a restricted interpreter but are not an operating-system sandbox. Legacy Python addons remain trusted executable code with the privileges of the Custom DB Manager account. The AST converter supports a defined subset of Python and rejects unsupported constructs.
- Integrity exclusions deliberately remove selected paths from reconciliation and should be limited to disposable caches or temporary data. The integrity guard remains an application-level control, not a tamper-proof boundary against root or a hostile process running under the same operating-system account.

The official public release package consists exclusively of:

- `releases/v1.1.1/customdb.sh`
- `releases/v1.1.1/README.md`
- `releases/v1.1.1/SECURITY.md`
