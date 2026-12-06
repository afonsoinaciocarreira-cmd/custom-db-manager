# Security Policy — Custom DB Manager

**Application version:** `1.0.6`  
**Release directory:** `releases/v1.0.6/`  
**Primary source file:** `customdb.sh`  
**Architecture:** Single-file Bash application with embedded Python service layer  
**Review scope:** Local storage, CLI input/history, lifecycle installation and updating, local secret encryption, workspace directory and file operations, filesystem path resolution, HTTP API, webhooks, backups, `.cdbm` remote authorization, external-connection execution, automatic workspace repair, `.cdbm-addon` package validation, native addon interpretation, legacy Python addon execution, package building and source archival, addon CLI consent, and addon secret storage

---

## Supported Versions

Security fixes are intended for the current supported release. Users should update to the latest published release after reviewing the release notes and backing up their database directory.

| Version | Security support |
|---|---|
| `1.0.6` | Current release |
| `1.0.5` and earlier | Upgrade recommended; no new fixes guaranteed |

## Reporting a Vulnerability

Do not disclose an unpatched vulnerability in a public issue or discussion. Use the repository's private vulnerability-reporting facility when available, or contact the maintainers through a private channel linked from the project repository.

A useful report includes the affected release, operating system, reproduction steps, expected and actual behavior, impact assessment, and relevant sanitized logs. Do not attach live API keys, webhook signing secrets, `.cdbm` files, database master keys, addon master keys, backup encryption keys, database dumps, private addon source, or personal data.

The project maintainers should acknowledge a report, validate the behavior, determine severity, and coordinate a fix and disclosure timeline. No fixed response SLA is promised by this policy.

## Security Model and Scope

Custom DB Manager is a local-first file-based database utility. Its security depends on the operating-system account, filesystem permissions, process isolation, configured API exposure, TLS trust, protection of the working directory, safe custody of each database's master key, and the trustworthiness of every installed addon package.

The application is intended for trusted local administration and constrained service-to-service operations. It is not a hardened multi-tenant database server, a hosted identity provider, an enterprise key-management service, or a general-purpose remote execution platform.

The following boundaries are important:

- Databases, configuration files, workspace files, addon state, and logs are local filesystem objects owned by the account running the program.
- Selected database-local secret files are encrypted at rest using OpenSSL AES-256-CBC with PBKDF2 and a per-database master key.
- Secret encryption does not cover every file in `db_manage/`; database records, workspace files, metadata, logs, exports, and source archives remain ordinary filesystem data.
- Public API access is disabled until configured. Public API command permissions are individually configurable and default to restrictive values.
- CDBM remote access is disabled by default and requires HTTPS plus a separate authorization artifact.
- Remote commands are checked against an allow-list and a permission scope on the target before an isolated child process is started.
- Webhook destinations are user-configured outbound HTTP(S) endpoints. Their network reachability and trustworthiness remain an operator responsibility.
- Legacy addon packages execute Python source with the privileges of the Custom DB Manager operating-system account. Their manifest capabilities do not sandbox arbitrary Python code.
- Native addon packages execute a restricted domain-specific language and expose permission-checked engine actions. The interpreter limits its language features, recursion, loop iterations, and expression evaluation; it is not an operating-system sandbox or a formal isolation boundary.
- Addon permissions are capability declarations for engine-provided APIs. They do not reduce the operating-system privileges of the Custom DB Manager process.
- `addon_start` displays the manifest's complete declared permission list and requires explicit user authorization before execution. This is a user-consent control, not a substitute for source review or OS-level isolation.
- The automatic repair mechanism normalizes managed directories, files, permissions, and stale process metadata; it is not a backup or database consistency system.

## Filesystem Protection

The application stores database data under `db_manage/database/<database>/`. Sensitive material is stored under each database's `secrets/` directory. Managed directories normally use `0700`, sensitive and data files normally use `0600`, and the installed `cdbm` executable uses `0755`.

The workspace file commands use a separate root at:

```text
db_manage/database/<database>/workspace/
```

All directory and file command paths are resolved relative to that workspace. The path validator rejects absolute paths, Windows drive-qualified paths, `..` traversal components, and symbolic links in the supplied path. The resolved result must remain within the active database workspace. A user-managed workspace file is not encrypted automatically; store secrets in the supported secret facilities rather than in ordinary text files.

Directory metadata and file metadata are kept in `.cdbm_fs_metadata.json`. The `visible` and `sync` attributes are metadata flags; they are not filesystem access-control rules, a background synchronization engine, or a guarantee that another process cannot access the path. Directory `quota_bytes` is enforced by workspace commands using the observed tree size; it does not reserve physical disk space or constrain external processes that write directly to the filesystem.

`edit_file` without `--set`, `--append`, or `--replace` launches the configured `$VISUAL` or `$EDITOR` program, falling back to `vi`. Only use an editor executable and environment configuration you trust.

The workspace-level `db_manage/addons/` root and addon subdirectories use `0700`; addon packages, registry, configuration, worker metadata, logs, encrypted secret stores, archived source files, and the addon secret master key use `0600` where applicable. The reserved `addon-backup/` directory is excluded from package discovery, but its source files remain executable source code and must be treated as sensitive project artifacts.

An unprivileged system installation uses `~/.local/bin/cdbm`; an installation executed as root uses `/usr/local/bin/cdbm`. The installer may add a managed PATH block to `.bashrc`, `.zshrc`, and `.profile`. Uninstallation removes only the application binary and that managed block; it does not remove `db_manage/`.

## CLI Input, History, and Secrets

The interactive command line uses Readline completion and stores command history in the runtime or active database workspace. Sensitive values should be entered through masked secret prompts rather than command arguments, since command text may be present in shell history or terminal logs.

`--force` changes confirmation and overwrite behavior for the commands documented in the README. In particular, recursive directory deletion and file overwrites can destroy data. Review the resolved target paths before using force flags.

Batch commands execute sequentially and are not an atomic transaction. A failure at a later target may occur after earlier targets have already been modified.

## HTTP API Security

The HTTP API is optional and is configured independently for each database. Treat the `secret` API as a privileged administrative interface. Do not expose it to untrusted networks.

Public API permissions for workspace operations default to `false`. Enable only the operations required for a deployment. Public read-only mode blocks write operations. Directory and file reads are database-scoped to the configured API database and constrained to its `workspace/` root. Write classification includes creation, deletion, movement, rename, editing, and metadata mutation. `config_dir` and `config_files` inspection is read-only; setting a property or using `--sync=` is a write.

Requests authenticate through the configured API key mechanism. Query-string key authentication is disabled by default. API start/stop and connection actions are managed through application-owned process metadata. Configure bind addresses, firewall rules, and TLS certificates deliberately.

The `api_request` CLI helper verifies TLS certificates by default. When targeting the generated local certificate, it supplies the API's local `server.crt` through `--cacert`; for other HTTPS endpoints it relies on the host operating system's trusted CA store. `--insecure` is an explicit per-request override that disables verification and should be used only when the operator consciously accepts the risk.

## HTTP Connection Management

The `conn_*` and `addon_*` HTTP endpoints are restricted to the authenticated `secret` API. Public API permission entries for connection management default to `false`; addon-management routes are rejected outright on the public API. Connection and addon secret creation accept values only in POST JSON body fields and never as URL/query parameters. Addon configuration writes and secret changes require POST.

The API is bound to the database selected when it is configured. Requests cannot change the active database or use connection-management commands to escape that database scope. The service does not provide a general-purpose proxy or arbitrary local-file reader. Configure bind addresses and firewall rules deliberately, and expose only the required listener.

CDBM remote execution accepts only command names in an explicit allow-list. The target checks the required scope, rejects nested `--conn=` routing, enforces request-size and execution-time limits, and starts the embedded CLI in a child process with standard input disconnected. It does not pass user input to a shell command string or expose an arbitrary shell. Remote `drop_dir`, `move_dir`, `rename_dir`, `drop_file`, `move_file`, and `rename_file` require explicit `--force`.

## Addon Package and Runtime Security

### Package validation and catalog trust

The `.cdbm-addon` package format uses the identifier `custom-db-manager-addon` and format version `1`. The manifest's `runtime` field is optional. When it is absent, the engine treats the package as `python-legacy-v1`; native packages declare `cdbm-native-v1`. The existing JSON envelope and `payload_b64` field are retained.

Installation validates required and supported fields, runtime identifier, strict semantic versions, addon identifier, unique allow-listed permissions, strict Base64/UTF-8 decoding, package/source size limits, entrypoint contract, and the SHA-256 digest calculated from the canonical JSON core (excluding `checksum_sha256`). Native source is additionally parsed by the native language parser. Legacy Python source is checked with `ast.parse()`.

The engine rejects packages whose `min_cdbm_version` exceeds the running `APP_VERSION`, and it refuses addon version downgrades or same-version content changes.

The official GitHub catalog is discovered through the repository Contents API. `addon_list --available` reads directory listings and each addon's `catalog.json` metadata manifest; it does not fetch the executable `.cdbm-addon` package. A package is fetched only after an operator explicitly invokes `addon_install <name>`. The root `addon-backup/` directory is explicitly excluded from the available catalog listing. Local drop-in discovery and automatic repair also prune that directory.

A package SHA-256 checksum proves that the downloaded JSON core matches the digest embedded in that package. It does **not** prove publisher identity or authorship, and it is not a digital signature. HTTPS protects the transport connection to the configured endpoint; it does not independently establish that an addon is safe or that its source has been reviewed. The GitHub catalog manifest is metadata, not a signed trust root. Review official and custom addon source before installation.

### Legacy Python runtime

Packages created by previous releases that omit `runtime` continue to use `python-legacy-v1`. The entrypoint signature remains `def entrypoint(context, payload=None):`. Python code is loaded and executed by the legacy runtime with the operating-system privileges of the Custom DB Manager process. It can import standard-library modules, access files and environment variables, open network connections, spawn subprocesses, or perform other actions available to that account.

Declared permissions such as `webhook.transform`, `bot.worker`, `database.read`, `database.write`, and `secrets.read` gate the engine-provided entrypoints and context functions; they are **not** a Python sandbox, syscall filter, container boundary, or operating-system account restriction. A malicious or compromised legacy addon can bypass the context API and perform direct actions as the host account.

Run the application with least privilege, install only reviewed code, and use a separate OS account or stronger process/container isolation when addons are not mutually trusted.

### Native language runtime

Native packages declare `runtime: "cdbm-native-v1"`. Their `payload_b64` field contains strict UTF-8 source in the native CDBM addon language, not Python. The runtime validates functions, event hooks, statements, and expressions before execution. It does not expose Python `exec`, `eval`, imports, arbitrary object attributes, or direct operating-system modules.

The native interpreter enforces a maximum recursion depth, instruction/evaluation step count, and loop-iteration bounds. Engine actions check declared permissions before database, filesystem, webhook, secret, configuration, CLI, or worker operations. These controls reduce the language surface but do not constitute a formal security boundary from the host process. The underlying application still runs with the OS account's privileges, and a defect in the interpreter or an overly powerful granted engine action could affect local data.

### Addon CLI authorization and consent

Before execution, `addon_start` validates the package and registry checksum, displays the addon ID, runtime, and complete permissions/capabilities list, and asks the operator to authorize execution. If authorization is declined or no interactive TTY is available, the runtime is not started.

The `addon.cli` permission is valid only for native packages. Initializing `cli.open()` requires both an active input and output TTY. When `cli.open(default_db)` requests automatic database selection, the engine performs a preflight inspection before executing the addon entrypoint. A highlighted red warning identifies the requesting addon and target database, and a separate explicit confirmation is required. If the user declines, initialization is cancelled and the previous database context remains unchanged.

The addon sub-CLI includes only `use`, `clear`, `help`, `exit`, and `quit` as built-in commands. Additional commands must be registered by the native addon runtime. The user-consent prompt is an operator safeguard; it does not establish a trust boundary against malicious addon source.

### Python AST transpiler and source archives

`--build-addon` reads the supplied Python file as UTF-8, parses it using Python's AST, and translates only the supported subset to native source. Imports, nested functions, unsupported expressions, multi-target assignments, multiple exception handlers, `finally`, and unsupported function-parameter forms are rejected. The converter is not a general-purpose Python compiler and does not guarantee semantic equivalence for arbitrary Python code. Review and test generated native source before distributing a package.

The original Python source is preserved under `db_manage/addons/addon-backup/<addon_id>/<version>/`. When built from a repository checkout with an `addons/` catalog directory, a repository archive is also created under `addons/addon-backup/`. These archive directories are excluded from addon package registration and catalog discovery. Source archives do not replace version control, encrypted backups, or access controls.

### Addon secrets

Addon secrets are encrypted at rest using OpenSSL AES-256-CBC/PBKDF2 with a workspace-level master key. Secret values are decrypted only for local application use and are not included in ordinary list/status output. The encrypted store and master key remain sensitive; protect both the database directory and any external key escrow copy. Addon secret stores are outside database-specific backups and exports.

## Webhook Security

Webhook deliveries use HTTPS or HTTP destinations configured by the operator. When a signing secret is assigned, the body is signed with HMAC-SHA256 and the signature is sent in `X-CustomDB-Signature`. Receivers should verify the signature against the exact raw request body and use constant-time comparison where possible.

Webhook configuration supports a bounded retry count and timeout. Delivery errors and response status are written to `webhooks.log`. Webhook URLs are outbound network destinations. Only configure endpoints that are trusted and reachable by the server, and apply network egress restrictions appropriate to the deployment. The program does not provide a complete network-layer SSRF defence for arbitrary operator-configured destinations.

Workspace audit events contain resource names and operation metadata. Do not put secret values in paths, descriptions, tags, or webhook-visible metadata. Local event logs are writable by the application account and are not immutable audit records.

## API and Connection Secret Storage

The following local secret stores are encrypted at rest using OpenSSL `enc -aes-256-cbc -salt -pbkdf2`:

- `secrets/database.cfg` (database API-key registry).
- `secrets/secrets.env`.
- `secrets/webhook_secrets.json`.
- `secrets/conn_secrets.json`.

The API configuration files at `api/public/api.cfg` and `api/secret/api.cfg` retain their non-secret settings as ordinary configuration fields; `SecretKey1` and `SecretKey2` values are encrypted individually. Reads decrypt the values in memory, and writes encrypt them before the file is atomically replaced.

Each database gets a random master key at `secrets/.secrets_master.key` protected with `0600` permissions. The master key is deliberately excluded from database backup archives and JSON/CSV exports. In-place restore preserves the current database master key. Restoring encrypted secrets to a new host or empty workspace requires the matching master key from a separately protected copy. If encrypted files are detected while the master key is missing, the application refuses to create a replacement key; a replacement cannot decrypt the original ciphertext.

The AES-CBC construction does not provide authenticated encryption. Filesystem permissions, protected storage, independent integrity checks, and careful key custody remain necessary.

## Backup, Import, and Export

Backups may be compressed and can optionally use OpenSSL AES-256-CBC with PBKDF2. Integrity manifests use SHA-256; optional manifest signatures use HMAC-SHA256. Keep encryption and manifest keys separate from backup archives.

Backup archives intentionally exclude `.cdbm` files, target-side remote-access state, external connection records and secrets, the database `.secrets_master.key`, backup encryption/manifest key files, runtime PID files, log files, and nested backup archives. External connections therefore need to be re-established after restoring a database backup. Addon packages, source archives, addon configuration, addon secret stores, and the addon master key are workspace-level items outside database-specific backups and exports.

Imports validate file size, row count, dataset structure, table names, column names, and cell values before writing. Import appends records to existing tables rather than overwriting them. Exports omit API credentials, local secret stores, master keys, and runtime files, but exported application data can still be sensitive and must be protected.

## Audit Events and Logs

The webhook event catalogue includes success and failure events for supported database, table, column, index, record, data-transfer, backup, API, webhook, connection, addon, system, directory, and file operations. API authentication failures, rate limits, remote handshake outcomes, remote command outcomes, and workspace operations are recorded where the corresponding paths execute.

`webhooks.log` records webhook delivery attempts and local delivery-audit outcomes. It is not an immutable audit log: users with write access to the database directory can modify or delete it. Export or forward logs to a separately controlled system if tamper-resistant retention is required.

## Known Security Limitations

- AES-256-CBC with PBKDF2 encrypts selected secret files but does not provide authenticated encryption or protect all database data.
- Loss of `.secrets_master.key` makes the corresponding encrypted local secrets unrecoverable unless the original key is restored from an independent copy.
- Legacy addon code runs with the privileges of the Custom DB Manager operating-system account; addon permission declarations are not a sandbox.
- The native runtime restricts available language constructs and engine actions but is not a formal process/container isolation boundary.
- The Python-to-native compiler only translates its documented AST subset; unsupported Python syntax is rejected and arbitrary Python semantic equivalence is not guaranteed.
- Addon execution authorization and default database consent are interactive safeguards, not proof that addon code is trustworthy.
- Addon package checksums are not publisher signatures and do not establish trust in the package author.
- Addon AES-256-CBC/PBKDF2 encryption does not provide authenticated encryption. Loss of `db_manage/addons/.addon_secrets_master.key` makes encrypted addon credentials unrecoverable without a separate copy.
- Addon package files, configuration, encrypted secrets, source archives, and their master key are outside database-specific backups and exports.
- A stolen `.cdbm` file is a bearer credential until the target revokes or rotates it.
- The automatically generated self-signed HTTPS certificate is not a production trust configuration.
- `api_request --insecure` can disable TLS verification when explicitly requested; avoid it for security-sensitive traffic.
- The lifecycle updater validates the latest release tag, version, Bash syntax, and embedded Python payload over HTTPS but does not verify a publisher-signed release artifact.
- Webhook egress destinations are operator-controlled and are not protected by a comprehensive network egress/SSRF policy.
- Local audit logs are writable by the application account and are not tamper-proof.
- Automatic repair does not replace database backups, integrity verification, or a disaster-recovery plan.
- The application does not implement database replication, high availability, a complete RBAC identity system, or SQL-grade transactional semantics.

---

**Security contact and updates:** Use the project's private vulnerability-reporting channel linked from the [repository](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager). Review the release notes before upgrading and keep protected, independently recoverable copies of required master keys.
