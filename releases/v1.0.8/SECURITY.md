# Security Policy — Custom DB Manager

**Application/documentation version:** `1.0.8`
**Release directory:** `releases/v1.0.8/`
**Primary source file:** `customdb.sh`
**Architecture:** Single-file Bash application with embedded Python service layer
**Review scope:** Local storage, CLI input/history, lifecycle installation and updating, project-root persistence, local secret encryption, workspace directory and file operations, filesystem path resolution, HTTP API and production response filtering, webhooks and the complete event-selector catalogue, backups and exports, `.cdbm` remote authorization, external-connection execution, automatic workspace repair, `.cdbm-addon` package validation, native addon interpretation, legacy Python addon execution, package building and source archival, isolated addon CLI sessions, and addon secret storage.
**Source baseline:** Functional engine logic remains unchanged from v1.0.7; customdb.sh (APP_VERSION="1.0.8") was updated solely for version alignment and documentation consistency.

---
## Supported Versions

Security fixes are intended for the current supported release. Users should update to the latest published release after reviewing the release documentation and backing up their database directory.

| Version | Security support |
|---|---|
| `1.0.8` | Current release |
| `1.0.7` and earlier | Upgrade recommended; no new fixes guaranteed |

This policy's `1.0.8` designation aligns the documentation release with the updated `APP_VERSION` `1.0.8` identifier in `customdb.sh`, while the underlying functional engine logic remains unchanged from `v1.0.7`.

## Reporting a Vulnerability

Do not disclose an unpatched vulnerability in a public issue or discussion. Use the repository's private vulnerability-reporting facility when available, or contact the maintainers through a private channel linked from the project repository.

A useful report includes the affected release, operating system, reproduction steps, expected and actual behavior, impact assessment, and relevant sanitized logs. Do not attach live API keys, webhook signing secrets, `.cdbm` files, database master keys, addon master keys, backup encryption keys, database dumps, private addon source, or personal data.

The project maintainers should acknowledge a report, validate the behavior, determine severity, and coordinate a fix and disclosure timeline. No fixed response SLA is promised by this policy.

## Security Model and Scope

Custom DB Manager is a local-first file-based database utility. Its security depends on the operating-system account, filesystem permissions, process isolation, configured API exposure, TLS trust, protection of the resolved project root, integrity of the installed root sidecar, safe custody of each database's master key, and the trustworthiness of every installed addon package.

The application is intended for trusted local administration and constrained service-to-service operations. It is not a hardened multi-tenant database server, a hosted identity provider, an enterprise key-management service, or a general-purpose remote execution platform.

The following boundaries are important:
- Databases, configuration files, workspace files, addon state, and logs are local filesystem objects owned by the account running the program.
- Selected database-local secret files are encrypted at rest using OpenSSL AES-256-CBC with PBKDF2 and a per-database master key.
- Secret encryption does not cover every file in `db_manage/`; database records, workspace files, metadata, logs, exports, and source archives remain ordinary filesystem data.
- Public API access is disabled until configured. Public API command permissions are individually configurable and default to restrictive values.
- API `ApiDebug=false` removes internal diagnostic fields from HTTP response bodies and avoids disclosing the CDBM/Python version in the server header. It is response minimization, not a security boundary or substitute for authentication and TLS.
- CDBM remote access is disabled by default and requires HTTPS plus a separate authorization artifact.
- Remote commands are checked against an allow-list and a permission scope on the target before an isolated child process is started.
- Webhook destinations are user-configured outbound HTTP(S) endpoints. Their network reachability and trustworthiness remain an operator responsibility.
- Legacy addon packages execute Python source with the privileges of the Custom DB Manager operating-system account. Their manifest capabilities do not sandbox arbitrary Python code.
- Native addon packages execute a restricted domain-specific language and expose permission-checked engine actions. The interpreter limits its language features, recursion, loop iterations, and expression evaluation; it is not an operating-system sandbox or a formal isolation boundary.
- Addon permissions are capability declarations for engine-provided APIs. They do not reduce the operating-system privileges of the Custom DB Manager process.
- `addon_start` displays the manifest's complete declared permission list and requires explicit user authorization before execution. This is a user-consent control, not a substitute for source review or OS-level isolation.
- The native `addon.cli` interface runs in a separate terminal process/session in the reviewed source baseline. This separation prevents it from taking over the parent prompt, but the child continues to run as the same operating-system user.
- The automatic repair mechanism normalizes managed directories, files, permissions, and stale process metadata; it is not a backup or database consistency system.

## Filesystem Protection

The application stores database data under `db_manage/database/<database>/`. Sensitive material is stored under each database's `secrets/` directory. Managed directories normally use `0700`, sensitive and data files normally use `0600`, and the installed `cdbm` executable uses `0755`.

The installed `cdbm` executable resolves its canonical project root before processing commands and changes its working directory to that location. The installer stores the absolute root path in a sidecar file adjacent to the binary (`/usr/local/bin/cdbm.root` for a root installation or `~/.local/bin/cdbm.root` for an unprivileged installation). The sidecar is written with mode `0600`; it should be writable only by the account or administrator that controls the executable. Do not replace it with an untrusted path or a symbolic link.

A standalone script in a repository resolves the nearest ancestor containing `.git` or a `releases/` directory. A standalone copy outside a repository uses the directory containing the script. For an older installed `cdbm` without a root sidecar, the current v1.0.8 engine source uses `${XDG_DATA_HOME:-$HOME/.local/share}/custom-db-manager` as a stable fallback. The program does not infer a historical working directory or automatically migrate old `db_manage/` directories from arbitrary locations.

Before using a legacy workspace with this fallback, move the intended data to the resolved root while the application is stopped and preserve an independent backup.

The workspace file commands use a separate root at:

```text
db_manage/database/<database>/workspace/
```

All directory and file command paths are resolved relative to that workspace. The path validator rejects absolute paths, Windows drive-qualified paths, `..` traversal components, and symbolic links in the supplied path. The resolved result must remain within the active database workspace. A user-managed workspace file is not encrypted automatically; store secrets in the supported secret facilities rather than in ordinary text files.

Directory metadata and file metadata are kept in `.cdbm_fs_metadata.json`. The `visible` and `sync` attributes are metadata flags; they are not filesystem access-control rules, a background synchronization engine, or a guarantee that another process cannot access the path. Directory `quota_bytes` is enforced by workspace commands using the observed tree size; it does not reserve physical disk space or constrain external processes that write directly to the filesystem.

`edit_file` without `--set`, `--append`, or `--replace` launches the configured `$VISUAL` or `$EDITOR` program, falling back to `vi`. Only use an editor executable and environment configuration you trust.

The workspace-level addon storage and addon subdirectories use restrictive permissions where applicable. Addon packages, registry, configuration, worker metadata, logs, encrypted secret stores, archived source files, and the addon secret master key must be treated as sensitive project artifacts. Project-level build artifacts are stored under `addons/` and `addon-backup/` beneath the resolved project root.

The reserved `addon-backup/` directory is excluded from package discovery, but its source files remain executable source code and must be treated as sensitive project artifacts.

An unprivileged system installation uses `~/.local/bin/cdbm`; an installation executed as root uses `/usr/local/bin/cdbm`. The installer may add a managed PATH block to `.bashrc`, `.zshrc`, and `.profile`. Uninstallation removes the application binary, its root sidecar, and that managed block; it does not remove `db_manage/`, project-level addon packages, or source archives.

## CLI Input, History, and Secrets

The interactive command line uses Readline completion and stores command history in the runtime or active database workspace. Sensitive values should be entered through masked secret prompts rather than command arguments, since command text may be present in shell history or terminal logs.

`--force` changes confirmation and overwrite behavior for the commands documented in the README. In particular, recursive directory deletion and file overwrites can destroy data. Review the resolved target paths before using force flags.

Batch commands execute sequentially and are not an atomic transaction. A failure at a later target may occur after earlier targets have already been modified.

The interactive `config_dir` and `config_files` menus display metadata and accept property updates. Treat descriptions, tags, names, and other metadata as potentially visible to authorized API clients, webhook subscribers, addons, or local operators; do not store credentials or personal secrets in those fields.

Lifecycle flags are startup-only and may replace or remove the installed executable and shell PATH entries. Review the operation and resolved project root before running `--install`, `--update`, `--repair`, or `--uninstall`. `--uninstall` preserves database data but removes the command installation and its root sidecar.

## HTTP API Security

The HTTP API is optional and is configured independently for each database. Treat the `secret` API as a privileged administrative interface. Do not expose it to untrusted networks.

Public API permissions for workspace operations default to `false`. Enable only the operations required for a deployment. Public read-only mode blocks write operations. Directory and file reads are database-scoped to the configured API database and constrained to its `workspace/` root. Write classification includes creation, deletion, movement, rename, editing, and metadata mutation. `config_dir` and `config_files` inspection is read-only; setting a property or using `--sync=` is a write.

Requests authenticate through the configured API key mechanism. Query-string key authentication is disabled by default. API start/stop and connection actions are managed through application-owned process metadata. Configure bind addresses, firewall rules, and TLS certificates deliberately.

When `ApiDebug=false`, the HTTP handler filters response data recursively, removes request-context and internal diagnostic fields, normalizes error payloads to a status and user-facing message, and uses a generic server identification header. This limits accidental diagnostic disclosure in normal API responses. It does not guarantee that application logs, operating-system logs, reverse proxies, network traces, or downstream services contain no sensitive information. Do not rely on debug-off mode to protect secrets placed in error messages or command output.

The `api_request` CLI helper verifies TLS certificates by default. When targeting the generated local certificate, it supplies the API's local `server.crt` through `--cacert`; for other HTTPS endpoints it relies on the host operating system's trusted CA store. `--insecure` is an explicit per-request override that disables verification and should be used only when the operator consciously accepts the risk.

## HTTP Connection Management

The `conn_*` and `addon_*` HTTP endpoints are restricted to the authenticated `secret` API. Public API permission entries for connection management default to `false`; addon-management routes are rejected outright on the public API. Connection and addon secret creation accept values only in POST JSON body fields and never as URL/query parameters. Addon configuration writes and secret changes require POST.

The API is bound to the database selected when it is configured. Requests cannot change the active database or use connection-management commands to escape that database scope. The service does not provide a general-purpose proxy or arbitrary local-file reader. Configure bind addresses and firewall rules deliberately, and expose only the required listener.

CDBM remote execution accepts only command names in an explicit allow-list. The target checks the required scope, rejects nested `--conn=` routing, enforces request-size and execution-time limits, and starts the embedded CLI in a child process with standard input disconnected. It does not pass user input to a shell command string or expose an arbitrary shell. Remote `drop_dir`, `move_dir`, `rename_dir`, `drop_file`, `move_file`, and `rename_file` require explicit `--force`.

**Pre-action review:** before enabling `RemoteAccess`, changing an API exposure policy, or creating/updating a `conn_*` external connection, review the **Remote Interfaces Comparison Table** in `releases/v1.0.8/README.md`. Confirm whether the intended flow is an inbound `api_*` service or an outbound `conn_*` connection, verify the authentication material, and understand the database and command-scope boundary. Do not infer that the two interfaces grant equivalent access.

## Addon Package and Runtime Security

### Package validation and catalog trust

The `.cdbm-addon` package format uses the identifier `custom-db-manager-addon` and format version `1`. The manifest's `runtime` field is optional. When it is absent, the engine treats the package as `python-legacy-v1`; native packages declare `cdbm-native-v1`. The existing JSON envelope and `payload_b64` field are retained.

Installation validates required and supported fields, runtime identifier, strict semantic versions, addon identifier, unique allow-listed permissions, strict Base64/UTF-8 decoding, package/source size limits, entrypoint contract, and the SHA-256 digest calculated from the canonical JSON core (excluding `checksum_sha256`). Native source is additionally parsed by the native language parser. Legacy Python source is checked with `ast.parse()`.

The engine rejects packages whose `min_cdbm_version` exceeds the running `APP_VERSION`, and it refuses addon version downgrades or same-version content changes.

The official GitHub catalog is discovered through the repository Contents API. `addon_list --available` reads directory listings and each addon's `catalog.json` metadata manifest; it does not fetch the executable `.cdbm-addon` package. A package is fetched only after an operator explicitly invokes `addon_install <name>`. The root `addon-backup/` directory is explicitly excluded from the available catalog listing. Local drop-in discovery and automatic repair also prune that directory.

A package SHA-256 checksum proves that the downloaded JSON core matches the digest embedded in that package. It does **not** prove publisher identity or authorship, and it is not a digital signature. HTTPS protects the transport connection to the configured endpoint; it does not independently establish that an addon is safe or that its source has been reviewed. The GitHub catalog manifest is metadata, not a signed trust root. Review official and custom addon source before installation.

**Pre-action review:** before `addon_install` or `addon_start`, review the **Addon Permissions Matrix** in `releases/v1.0.8/README.md`. Compare every declared permission with the actions the package can invoke and the corresponding runtime compatibility. `addon_start` displays the manifest permission list and requests consent; that consent is not a security sandbox and does not make an untrusted package safe.

### Legacy Python runtime

Packages created by previous releases that omit `runtime` continue to use `python-legacy-v1`. The entrypoint signature remains `def entrypoint(context, payload=None):`. Python code is loaded and executed by the legacy runtime with the operating-system privileges of the Custom DB Manager process. It can import standard-library modules, access files and environment variables, open network connections, spawn subprocesses, or perform other actions available to that account.

Declared permissions such as `webhook.transform`, `bot.worker`, `database.read`, `database.write`, and `secrets.read` gate the engine-provided entrypoints and context functions; they are **not** a Python sandbox, syscall filter, container boundary, or operating-system account restriction. A malicious or compromised legacy addon can bypass the context API and perform direct actions as the host account. Some manifest capabilities have no equivalent permission-gated legacy helper; consult the README's Addon Permissions Matrix instead of assuming every permission identifier provides the same API in both runtimes.

Run the application with least privilege, install only reviewed code, and use a separate OS account or stronger process/container isolation when addons are not mutually trusted.

### Native language runtime

Native packages declare `runtime: "cdbm-native-v1"`. Their `payload_b64` field contains strict UTF-8 source in the native CDBM addon language, not Python. The runtime validates functions, event hooks, statements, and expressions before execution. It does not expose Python `exec`, `eval`, imports, arbitrary object attributes, or direct operating-system modules.

The native interpreter enforces a maximum recursion depth, instruction/evaluation step count, and loop-iteration bounds. Engine actions check declared permissions before database, filesystem, webhook, secret, configuration, CLI, or worker operations. These controls reduce the language surface but do not constitute a formal security boundary from the host process. The underlying application still runs with the OS account's privileges, and a defect in the interpreter or an overly powerful granted engine action could affect local data.

### Addon CLI authorization and consent

Before execution, `addon_start` validates the package and registry checksum, displays the addon ID, runtime, and complete permissions/capabilities list, and asks the operator to authorize execution. If authorization is declined or no interactive TTY is available, the runtime is not started.

The `addon.cli` permission is valid only for native packages. Initializing `cli.open()` requires an active input and output TTY. In the current v1.0.8 engine source baseline, the parent CLI starts a separate terminal emulator process for the addon session, or a new tmux window when no supported terminal emulator is available. The addon process revalidates the enabled package and checksum and performs the existing database-selection preflight in its own terminal.

If there is no separate terminal launcher or tmux session, startup fails without taking over the parent terminal. When `cli.open(default_db)` requests automatic database selection, the engine performs a preflight inspection before executing the addon entrypoint. A highlighted warning identifies the requesting addon and target database, and a separate explicit confirmation is required. If the user declines, initialization is cancelled and the previous database context remains unchanged.

The addon sub-CLI includes only `use`, `clear`, `help`, `exit`, and `quit` as built-in commands. Additional commands must be registered by the native addon runtime. The user-consent prompt and separate terminal process are operator safeguards and UI isolation; neither establishes a trust boundary against malicious addon source.

### Python AST transpiler and source archives

`--build-addon` reads the supplied Python file as UTF-8, parses it using Python's AST, and translates only the supported subset to native source. Imports, nested functions, unsupported expressions, multi-target assignments, multiple exception handlers, `finally`, and unsupported function-parameter forms are rejected. The converter is not a general-purpose Python compiler and does not guarantee semantic equivalence for arbitrary Python code.

The canonical package and catalog are written beneath the project-level `addons/<addon_id>/` path. The original source is archived under `addon-backup/<addon_id>/<version>/`; a managed runtime copy is also stored with the runtime state. These archive directories are excluded from addon package registration and catalog discovery.

### Addon secrets

Addon secrets are maintained separately from database-local secret stores. Protect the addon master key, encrypted addon secret records, addon configuration, and package/source files as a recovery set. Database `backup` and `export` do not include the addon master key or project-level addon secret storage.

## Webhook Security

Webhook deliveries use HTTPS or HTTP destinations configured by the operator. When a signing secret is assigned, the body is signed with HMAC-SHA256 and the signature is sent in `X-CustomDB-Signature` as `sha256=<hex-digest>`. Receivers should verify the signature against the exact raw request body and use constant-time comparison where possible.

Webhook configuration supports a bounded retry count and timeout. Delivery errors and response status are written to `webhooks.log`. Webhook URLs are outbound network destinations. Only configure endpoints that are trusted and reachable by the server, and apply network egress restrictions appropriate to the deployment. The program does not provide a complete network-layer SSRF defence for arbitrary operator-configured destinations.

The webhook event catalogue and selector parser are not interchangeable concepts. The current v1.0.8 engine source contains individual `directory.*` and `file.*` events but rejects `directory.*` and `file.*` as group wildcard selectors. The global `*` and exact workspace event identifiers remain available. Table-scoped subscriptions use `event:<table_name>` and match the `table` field in the event data payload. Review the README's complete Webhooks table before choosing subscriptions; do not rely on a dotted table suffix or unsupported group wildcard.

Workspace audit events contain resource names and operation metadata. Do not put secret values in paths, descriptions, tags, or webhook-visible metadata. Local event logs are writable by the application account and are not immutable audit records.

## API and Connection Secret Storage

The following local secret stores are encrypted at rest using OpenSSL `enc -aes-256-cbc -salt -pbkdf2`:

- `secrets/database.cfg` (database API-key registry).
- `secrets/secrets.env`.
- `secrets/webhook_secrets.json`.
- `secrets/conn_secrets.json`.

Encryption keys and `.cdbm` authorization material must be protected separately. Database backups exclude the per-database master key, backup encryption/manifest keys, `.cdbm` authorization files, target-side remote-access state, source connection records, and connection secret stores. They do **not** exclude every API or webhook secret: the backup archive includes database-tree files that are not on its exclusion list, including webhook signing-secret storage and API-related files. JSON/CSV `export` omits all of these operational secret stores. Review the **Backup & Export Exclusion Matrix** in `releases/v1.0.8/README.md` before choosing a recovery method.

**Pre-action warning:** before running `backup`, `backup_restore`, or `export`, review the README's **Backup & Export Exclusion Matrix**. Ensure that `.secrets_master.key`, `backup_encryption.key`, `backup_manifest.key`, `.cdbm` remote authorization material, source connection records/secret stores, and addon master keys are retained in a separate protected recovery location when required. Do not assume that a successful database backup or data export contains every key required to restore the complete deployment.

AES-256-CBC provides confidentiality but not authenticated encryption. File access controls, protected backups, integrity monitoring, and trusted local administration remain necessary.

## Backup and Recovery Security

Backups may contain table data, workspace files, database configuration, API-related files, and webhook definitions/signing-secret storage. Keep backup directories outside broadly accessible shared locations. Use optional encryption and integrity/signature features where configured, but store their keys outside the backup archive.

A successful restore does not restore excluded master keys, `.cdbm` authorization files, source connection credentials, or addon master keys. The restore routine preserves key files that already exist in the target database before replacing its contents; that behavior does not provision missing keys on a new host. An encrypted archive requires the original backup encryption key to decrypt, and configured HMAC manifest verification requires the manifest key. Re-register external connections and verify remote authorization after a restore. Test the restore procedure before relying on it for disaster recovery.

**Required operator check:** review the **Backup & Export Exclusion Matrix** in `releases/v1.0.8/README.md` before `backup`, `backup_restore`, or `export`. Back up excluded master keys, `.cdbm` artifacts, and secret stores separately. Note the important difference: the database backup includes some API/webhook secret material, while export does not; the source connection records and connection secret store are excluded from both.

## Operational Security Checklist
- Run CDBM as a dedicated least-privilege operating-system account.
- Protect the installed executable, its `cdbm.root` sidecar, and the project root from untrusted write access.
- Restrict `db_manage/`, project addon folders, secret files, and backup directories with appropriate filesystem permissions.
- Keep an offline, protected copy of required database and addon master keys and backup-encryption/signing keys.
- Expose the `secret` API only to trusted networks and use trusted TLS certificates.
- Keep query-string API key authentication disabled unless a deployment has a documented reason to enable it.
- Enable only the required public API permissions and use read-only mode where possible.
- Treat API debug-off response filtering as minimization, not as the primary security control.
- Before enabling `RemoteAccess` or configuring external `conn_*` records, review the README's **Remote Interfaces Comparison Table** and confirm the target database/scope and TLS/authentication boundary.
- Before authorizing, installing, or starting addons with `addon_install` / `addon_start`, review the README's **Addon Permissions Matrix** and inspect the exact permission set and runtime. Treat consent and checksums as safeguards, not proof of trust.
- Review legacy Python addon source before installation and keep native addon permissions minimal.
- Do not interpret terminal-process separation as addon sandboxing.
- Verify webhook destinations, select supported exact/group selectors, and minimize event subscriptions.
- Before `backup`, `backup_restore`, or `export`, review the README's **Backup & Export Exclusion Matrix** and retain excluded keys/artifacts separately.
- Test encrypted backup restoration and retain excluded keys separately.
- Never commit live credentials, `.cdbm` files, master keys, unencrypted backup data, or sensitive source archives to a public repository.
