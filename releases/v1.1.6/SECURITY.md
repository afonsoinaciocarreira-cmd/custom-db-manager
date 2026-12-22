# Security Policy — Custom DB Manager

**Application/documentation version:** `1.1.6`
**Release directory:** `releases/v1.1.6/`
**Primary source file:** `customdb.sh`
**Architecture:** Single-file Bash application with embedded Python service layer
**Review scope:** Local storage and per-column hashing, CLI input/history, lifecycle installation and updating, pre-watcher workspace bootstrap and baseline sealing, project-root persistence, local secret encryption and atomic master-key rotation, ephemeral addon secret buffers and reference tokens, execution-context log/error redaction, workspace directory and file operations, filesystem path resolution, authenticated whole-project purge inventory and multi-confirmation cleanup, signed full-instance migration bundles and encrypted key escrow, HTTP API and production response filtering, webhooks and the complete event-selector catalogue, backups and exports, `.cdbm` remote authorization, external-connection execution, categorized secret migration and permissions, API monitoring and intrusion prevention, signed full project-root integrity verification and restoration, process-shared atomic mutation coordination and manifest synchronization, verified workspace `.log` reads and authorized internal log writes, controlled workspace and remote-connection change approval, runtime process authentication and audited writes, exclusive API process locking, standalone executable mode preservation and canonical-core reconciliation, executable snapshot recovery, `.cdbm-addon` package validation, the 115-identifier native addon permission model, managed addon-root confinement and `--init-addon` templates, legacy Python addon execution, package building and source archival, isolated addon CLI sessions, addon secret storage, intelligent fuzzy autocomplete, remote server registration and health checks, encrypted server credentials, server dashboards and retained audit logs, server webhook events, and granular server operation permissions.
**Source baseline:** The v1.1.6 `customdb.sh` release file declares `APP_VERSION="1.1.6"` and the HTTP API contract major version `API_VERSION="1"`. This policy describes the v1.1.6 implementation and its stated limitations.

---
## Supported Versions

Security fixes are intended for the current supported release. Users should update to the latest published release after reviewing the release documentation and backing up their database directory.

| Version | Security support |
|---|---|
| `1.1.6` | Current release |
| `1.1.5` | Previous release; upgrade recommended for atomic integrity mutation coordination, dynamic record IDs, foreign-key enforcement, debug-only API version metadata, and managed addon-root confinement |
| `1.1.4` | Older release; upgrade recommended for intelligent autocomplete, managed server operations, encrypted server credentials, server audit events, and the expanded native permission catalogue |
| `1.1.3` | Older release; upgrade recommended to obtain ephemeral addon secrets, active-secret redaction, hashed columns, and executable protection fixes |
| `1.1.2` | Older release; upgrade recommended to obtain controlled purge, ordered bootstrap, and vault migration controls |
| `1.1.1` and earlier | Upgrade recommended; no new fixes guaranteed |


## Reporting a Vulnerability

Do not disclose an unpatched vulnerability in a public issue or discussion. Use the repository's private vulnerability-reporting facility when available, or contact the maintainers through a private channel linked from the project repository.

A useful report includes the affected release, operating system, reproduction steps, expected and actual behavior, impact assessment, and relevant sanitized logs. Do not attach live API keys, webhook signing secrets, `.cdbm` files, database master keys, addon master keys, backup encryption keys, database dumps, private addon source, or personal data.

The project maintainers should acknowledge a report, validate the behavior, determine severity, and coordinate a fix and disclosure timeline. No fixed response SLA is promised by this policy.

## Security Model and Scope

Custom DB Manager is a local-first file-based database utility. Its security depends on the operating-system account, filesystem permissions, process isolation, configured API exposure, TLS trust, protection of the resolved project root, integrity of the installed root sidecar, safe custody of each database's master key, and the trustworthiness of every installed addon package.

The application is intended for trusted local administration, automation, and full-stack web or SaaS backends operating via its authenticated HTTPS API. It is not a hardened multi-tenant database server, a hosted identity provider, an enterprise key-management service, or a general-purpose remote execution platform.

The following boundaries are important:
- Databases, configuration files, workspace files, addon state, and logs are local filesystem objects owned by the account running the program.
- Selected database-local secret files are encrypted at rest using OpenSSL AES-256-CBC with PBKDF2 or AES-256-GCM with a per-database master key, according to the persisted cipher selection.
- Protected table columns can store SHA-256, SHA-512, or HMAC-SHA-256 digests instead of plaintext; this is a one-way data transformation, not encryption, and query results expose the digest. Foreign-key columns must use plain storage; hashed columns cannot be foreign-key source or target columns.
- Secret encryption does not cover every file in `db_manage/`; database records, workspace files, metadata, logs, exports, and source archives remain ordinary filesystem data.
- Public API access is disabled until configured. Public API command permissions are individually configurable and default to restrictive values.
- API `ApiDebug=false` suppresses error diagnostics and returns the generic error message `Internal server error.` for every HTTP 4xx/5xx response while retaining the HTTP status code; it also omits application/API version fields and response headers. With `ApiDebug=true`, JSON responses and response headers expose `APP_VERSION` and the HTTP API contract major version `1`. This is response minimization, not a substitute for authentication and TLS.
- Before response formatting, the engine redacts registered active secret values and `cdbm-sec-ref:` tokens as `[REDACTED-SECRET]`; this precedes `ApiDebug=false` production filtering and also applies to supported application log and exception paths.
- The API monitor records incoming request metadata and outgoing response status/timing; sensitive credentials, query strings, and request/response bodies are intentionally redacted. Interactive starts use a detached per-database/API terminal or tmux window; headless starts use persistent log files without an interactive monitor window.
- The intrusion-prevention engine tracks 4xx/5xx responses by client IP using a 30-second rolling window, 10-error threshold, progressive 24-hour repeat-offence schedule, loopback exemption, and configurable trusted CIDRs.
- CDBM remote access is disabled by default and requires HTTPS plus a separate authorization artifact.
- Remote commands are checked against an allow-list and a permission scope on the target before an isolated child process is started.
- Webhook destinations are user-configured outbound HTTP(S) endpoints. Their network reachability and trustworthiness remain an operator responsibility.
- Legacy addon packages execute Python source with the privileges of the Custom DB Manager operating-system account. Their manifest capabilities do not sandbox arbitrary Python code.
- Native addon packages execute a restricted domain-specific language and expose permission-checked engine actions. The interpreter limits its language features, recursion, loop iterations, and expression evaluation; it is not an operating-system sandbox or a formal isolation boundary.
- Native addon `secret.get()` and `secret.read()` return mutable engine-managed buffers that are zero-filled when the active hook or command execution scope exits; `secret.ref()` creates an opaque, execution-scoped reference bound to the addon and its vault path.
- Addon permissions are capability declarations for engine-provided APIs. They do not reduce the operating-system privileges of the Custom DB Manager process.
- `addon_start` displays the manifest's complete declared permission list and requires explicit user authorization before execution. This is a user-consent control, not a substitute for source review or OS-level isolation.
- The native `addon.cli` interface runs in a separate terminal process/session in the reviewed source baseline. This separation prevents it from taking over the parent prompt, but the child continues to run as the same operating-system user.
- The automatic layout-repair mechanism normalizes managed directories, files, permissions, and stale process metadata; it is separate from the signed database-tree integrity guard and is not a backup or database transaction system. Managed addon packages, source templates, registries, configuration, worker logs, and addon secret state are confined to `db_manage/addons/`.
- The runtime uses a cryptographically random 256-bit in-memory nonce and process seal. Before privileged internal writes it cross-checks the current PID and parent PID, `/proc/<PID>/stat` start identity, `/proc/<PID>/exe`, interpreter identity, canonical Bash parent-script path, and the startup SHA-256. The nonce is not stored on disk or exposed in command-line arguments or environment variables. A Python audit hook is not a complete OS syscall monitor.
- API instances hold a non-blocking exclusive `flock` file descriptor for the lifetime of the server; this is a single-host cooperative lock, not distributed coordination.
- A Bash watcher keeps the original executable bytes in process memory and checks the canonical script path approximately once per second only when an interactive standalone executable is outside the resolved project root. It performs one atomic recovery attempt and exits. It enforces mode `0755` only for an installed executable whose basename is `cdbm`; direct `customdb.sh` execution preserves its initial `0700` or `0755` baseline. When the executable resides inside the project root, the project-root guard recognizes the primary `customdb.sh` as the canonical core even when started through the installed wrapper, and the two mechanisms do not compete to restore or remove the same executable.
- The signed project-root guard is a local recovery control, not a host-level security boundary. Its manifest key and snapshots are held in a private external state directory owned by the same project account. Root or a hostile process running as the same operating-system user can alter process memory, intercept authorized writes, replace files between scans, or otherwise bypass the application-level control.

## Filesystem Protection

The application stores database data under `db_manage/database/<database>/`. Sensitive material is stored under each database's `secrets/` directory. Managed directories normally use `0700`, sensitive and data files normally use `0600`, and the installed `cdbm` executable uses `0755`. A directly executed standalone `customdb.sh` preserves its initial supported executable baseline of `0700` or `0755`.

The installed `cdbm` executable resolves its canonical project root before processing commands and changes its working directory to that location. The installer stores the absolute root path in a sidecar file adjacent to the binary (`/usr/local/bin/cdbm.root` for a root installation or `~/.local/bin/cdbm.root` for an unprivileged installation). The sidecar is written with mode `0600`; it should be writable only by the account or administrator that controls the executable. Do not replace it with an untrusted path or a symbolic link.

A standalone script in a repository resolves the nearest ancestor containing `.git` or a `releases/` directory. A standalone copy outside a repository uses the directory containing the script. For an older installed `cdbm` without a root sidecar, the runtime uses `${XDG_DATA_HOME:-$HOME/.local/share}/custom-db-manager` as a stable fallback. The program does not infer a historical working directory or automatically migrate old `db_manage/` directories from arbitrary locations.

Before using a legacy workspace with this fallback, move the intended data to the resolved root while the application is stopped and preserve an independent backup.The integrity store is separate from this project-root selection: its external state path is keyed by the resolved root hash and must be retained alongside the project files.

The workspace file commands use a separate root at:

```text
db_manage/database/<database>/workspace/
```

All directory and file command paths are resolved relative to that workspace. The path validator rejects absolute paths, Windows drive-qualified paths, `..` traversal components, and symbolic links in the supplied path. The resolved result must remain within the active database workspace. A user-managed workspace file is not encrypted automatically; store secrets in the supported secret facilities rather than in ordinary text files.

Directory metadata and file metadata are kept in `.cdbm_fs_metadata.json`. The `visible` and `sync` attributes are metadata flags; they are not filesystem access-control rules, a background synchronization engine, or a guarantee that another process cannot access the path. Directory `quota_bytes` is enforced by workspace commands using the observed tree size; it does not reserve physical disk space or constrain external processes that write directly to the filesystem.

`edit_file` without `--set`, `--append`, or `--replace` launches the configured `$VISUAL` or `$EDITOR` program, falling back to `vi`. Only use an editor executable and environment configuration you trust.

The managed addon root is `db_manage/addons/`. Addon packages, registry, configuration, worker metadata, logs, encrypted secret stores, archived source files, and the addon secret master key are stored beneath this directory with restrictive permissions and must be treated as sensitive project artifacts. Build artifacts, including explicit `--output` paths, are rejected if their resolved destination escapes this managed root.

The reserved `db_manage/addons/addon-backup/` directory is excluded from package discovery, but its source files remain executable source code and must be treated as sensitive project artifacts.

An unprivileged system installation uses `~/.local/bin/cdbm`; an installation executed as root uses `/usr/local/bin/cdbm`. The installer may add a managed PATH block to `.bashrc`, `.zshrc`, and `.profile`. Uninstallation removes the application binary, its root sidecar, and that managed block; it does not remove `db_manage/`, managed addon packages, or source archives under `db_manage/addons/`.


### Atomic workspace rename controls

The `rename_file` and `rename_dir` commands use a shared locked atomic rename routine. Both paths are validated against the resolved workspace, symlink sources and unsafe destination parents are rejected, and source/destination must be on the same filesystem. With `--force`, an existing destination is first staged at a unique backup path; CDBM then performs `os.replace`, commits a staged `.cdbm_fs_metadata.json` update, and removes the staged destination only after success. On failure, it attempts to restore the source path, replaced destination, and previous metadata document. The metadata rewrite removes stale destination keys and remaps source keys once, including all descendants of a renamed directory. This is an application-level filesystem/metadata transaction with rollback, not a guarantee of crash-proof multi-file atomicity across arbitrary storage hardware. Keep a backup before forced replacement of important workspace content.

### Categorized secrets and migration

Each database uses the following protected layout:

```text
secrets/
├── backup/   # backup configuration, schedules, encryption and manifest keys, worker files
├── tokens/   # database key registry, secrets.env, master key, webhook/connection secret maps
├── cdbm/     # connections.json, security.cfg, remote_access_*.json, and *.cdbm files
└── config/   # webhooks.json and webhook_events.json
logs/         # a sibling of secrets/; monitor, intrusion-prevention, security, and webhook logs
```

At database initialization, the migration routine detects recognized files in the former flat `secrets/` directory and moves them into the categorized destinations. It does not intentionally overwrite a non-empty destination; operators should retain a separate backup before upgrading and verify the resulting stores after migration. The `secrets/` root and category directories are normalized to `0700`; directly contained regular files are normalized to `0600`. Per-database logs are also protected with `0700` directories and `0600` files. These modes restrict access according to the host filesystem and owner account; they do not provide encryption for every file.

`secrets/cdbm/` is deliberately used for remote connection configuration and authorization artifacts. Keep `connections.json`, `.cdbm` files, and `remote_access_*.json` out of source control and shared locations. `workspace/` remains user-managed content rather than a secret store.

### Runtime process authentication and executable recovery

The embedded Python process creates a random 256-bit nonce with `os.urandom()` during startup and computes an in-memory process seal. The nonce is not persisted and is not placed in process arguments or environment variables. Before audited Python write operations, the runtime verifies the seal, the current PID and parent PID, Linux `/proc/<pid>/stat` start identity, `/proc/<pid>/exe`, the interpreter path, the canonical parent script path, and the initial script SHA-256 digest. The audit hook covers Python file opens in write mode and selected filesystem mutation audit events. It does not cover every possible write path: direct syscalls, uninstrumented native extensions, or code that gains control of the same process can bypass the intended mediation. Root and a hostile same-UID process remain outside this control's protection boundary.

Each API process separately acquires an exclusive non-blocking `flock` against a private per-user lock file derived from the canonical script, database, and API type. The descriptor stays open for the server lifetime. This prevents a second cooperating CDBM API server from taking the same instance lock, but does not provide multi-host or distributed locking.

The Bash launcher retains the original executable bytes in memory. A one-second watcher is enabled only for an interactive standalone executable located outside the resolved project root; it restores a deleted, symlink-substituted, content-modified, or incorrectly permissioned script once, records an alert, and exits. For a script located inside the project root, the project-root integrity guard is the only authority for executable restoration. This separation prevents two concurrent watchers from treating each other’s canonical restoration as new tampering. Alerts are written to `db_manage/logs/security-alerts.log` and terminal standard error. The watcher remains periodic and is not instantaneous. Mode `0755` is enforced only when the running executable basename is `cdbm`; direct `customdb.sh` execution keeps the initial `0700` or `0755` mode, so a deliberate `chmod 700 customdb.sh` does not trigger a permission-only restoration loop. The project-root guard always recognizes the primary `customdb.sh` beneath `PROJECT_ROOT` as its canonical core executable, including when the installed wrapper starts the runtime, and does not remove that core file as an unauthorized copy.

### Full project-root integrity and scoped external-change approval

The integrity service creates or validates a signed version-2 canonical manifest for the entire resolved project root, not merely `db_manage/database/`. The manifest includes the root directory and all descendants: hidden objects, source and release files, documentation, addons, configuration, project runtime data, every database, logs, workspace content, symlinks, special filesystem objects, and permission metadata. Regular files are identified by content SHA-256; snapshots are stored in a content-addressed object store. The manifest and approval queue are authenticated with HMAC-SHA256.

Integrity state is moved outside the monitored root into `${XDG_STATE_HOME:-$HOME/.local/state}/custom-db-manager/integrity/<project-root-sha256>/` (or a validated private external fallback). The directory contains the manifest key, signed manifest, content snapshots, queue snapshots, approval queue, authorized-write ledger, initialization markers, and lock. The project-root hash separates different CDBM roots. Sensitive files are `0600`; state directories are `0700`. In this release, API process stdout/stderr is stored at `db_manage/database/<database>/api/<public|secret>/server.log`, while redacted request-monitor events are stored under the database's `logs/` directory. Both logs are covered by the project-root integrity guard. A separate external `custom-db-manager/api-logs/<project-root-sha256>/` branch is preserved by bundle migration if it exists, but is not the current runtime log destination.

The reconciler scans the complete project root every 0.5 seconds. It detects creation, modification, deletion, type changes, permission changes, ownership/group changes, special-object substitutions, and symlink-target changes. Each entry is stat-checked; a cached file hash is reused only when device, inode, mode, UID, GID, size, nanosecond `mtime`, and nanosecond `ctime` match. Changed files are re-hashed with before/after identity checks, and unstable reads are deferred. Restorations are performed in an audit-suppressed context and the restored object is checked against its canonical signature before success is reported.

Authorized writes continue to be recorded in a protected ledger with UID, PID, Linux process start identity, authorized project-relative paths, content/metadata authorization type, and expected post-write object type/hash/size/mode. The writer must still match its process start identity and account while active; after exit only a short bounded grace period is accepted. In v1.1.6, managed CLI dispatches, authenticated HTTP requests, and internal filesystem mutation scopes also acquire the process-shared mutation lock before changing managed paths and retain it until their manifest synchronization completes. The reconciler acquires the same lock before scanning, so a valid CDBM operation cannot be observed in an intermediate filesystem state. The ledger remains a secondary identity/path authorization record rather than a substitute for the operation lock.

The only approval roots are `db_manage/database/<database>/workspace/` and `db_manage/database/<database>/secrets/cdbm/`. External mutations within those subtrees are first reverted, then preserved as signed candidate snapshots in the approval queue. `integrity_status [--json]` inspects the baseline and queue. `integrity_review <item-id>` approves one candidate; `integrity_review all` approves the current batch; `--reject` discards the selected candidate. Changes anywhere else in the project root are restored without an approval exception.

On an upgrade from v1.0.9, the first v1.1.0 initialization validates the old manifest key ownership and mode, the HMAC signatures of the previous manifest and queue, every referenced content/queue snapshot digest, and all stored relative paths. It transfers verified snapshots to the external state store and maps the old database-relative manifest entries under `db_manage/database/` while taking a new full-root scan. The legacy in-project integrity directory is removed only after validation and transfer succeed. Invalid, missing, or unsafe legacy state causes migration to stop; it is not silently discarded in favor of a new baseline.

Critical integrity events are written to `db_manage/logs/integrity.log`. Workspace-visible security alerts are additionally appended to each database's `workspace/.cdbm_security_alerts.log`. `integrity_status` and `integrity_review` catch integrity, lock, permission, missing-snapshot, and filesystem exceptions and return a stable error code, plain-language issue, and actionable recovery step. Their `--json` output uses a structured `error` object; raw Python tracebacks and generic operating-system exception strings are not shown to operators.

This remains a local post-write recovery control with a 0.5-second polling interval. It is not a kernel immutable filesystem, a synchronous pre-commit hook, distributed coordination, or a defense against root/a hostile same-UID process controlling process memory or issuing privileged system calls. The external state store is still owned by the same OS account. The scan stat-checks the whole root even though unchanged content hashes are reused; large projects can still increase filesystem metadata I/O. Use host-level ownership controls, encrypted backups, and independent recovery copies as separate layers.


### Synchronous internal mutation coordination

v1.1.6 introduces a process-shared `mutation.lock` in the private external integrity state directory. Every cooperating CDBM mutation acquires this lock before changing project files. The project-root reconciler acquires the same lock before beginning its scan, rather than scanning first and consulting an authorization ledger afterward. The ordering prevents the watchdog from observing a valid write in its intermediate state and restoring it before CDBM commits the corresponding manifest update.

On successful completion, the operation synchronizes affected project-relative paths, descendants, created or deleted objects, content SHA-256 values, filesystem object types, and permission metadata with the signed canonical manifest before unlocking. The operation scope is re-entrant within one Python execution context; nested engine writes, workspace calls, addon helpers, and log appends remain under the outer boundary.

CLI dispatch, authenticated HTTP request handling, storage atomic writers, bootstrap and layout repair, addon initialization/build/lifecycle changes, native-addon filesystem actions, backup creation/retention, and managed backup/addon worker logs use the same operation boundary. Backup and addon workers do not persist output through an inherited direct file descriptor; the application appends their output through protected logging. Creation or modification of a CDBM-managed `*.log` inside `db_manage/database/<database>/workspace/` is synchronized before unlock. Reads of those workspace log files are checked against the existing canonical entry and recorded in the private `workspace-log-access.jsonl` audit; reads do not authorize or replace the baseline content.

A process that modifies project files without using the CDBM operation boundary is still untrusted. External tampering remains subject to immediate restoration or the configured workspace approval flow. This is cooperative, single-host locking, not distributed coordination or a filesystem kernel boundary. Root or a hostile process running as the same operating-system account can bypass the application. A crash or physical storage failure during a multi-file operation is not guaranteed to be an all-or-nothing transaction across arbitrary filesystems.

## Bootstrap, Purge Inventory, and Destructive Cleanup

Normal startup runs the bootstrap initializer before launching the project-root watcher. It creates and validates the managed workspace and history structure, completes the automatic layout-repair routine, and only then seals the initial canonical baseline. This ordering is intended to keep first-run application initialization from appearing as an unauthorized external write. The CLI displays the protection-active notice only after baseline creation succeeds.

The purge inventory and custom exclusion list are held in a private external state directory under `custom-db-manager/purge/<project-root-sha256>/`. Their HMAC authentication key is stored outside the project tree with restrictive permissions. The inventory includes the application version and canonical project-root identifier; an inventory for a different version or root is rejected. Custom exclusions are normalized project-relative paths and cannot point outside the current project root or override built-in protected paths.

The purge scanner enumerates the complete project root, but does not follow symbolic links. It skips `.git`, `.github`, `releases`, `backups`, `backup`, and `db_manage/addons/addon-backup/`, the executable name `customdb.sh`, designated protection folders, the resolved running executable and its adjacent `.root` sidecar, and configured exclusions. External backup destinations are outside the project root and are never scanned. Every scan action and eligible item is printed and logged before the final confirmation. The worker requires `START PURGE`, the exact destructive-scope acknowledgement, and `DELETE N ITEMS` where the count is obtained from the current scan. It rechecks containment, path type, symlink status, and exclusions during deletion. The executable and adjacent `.root` sidecar are deliberately retained until the operator presses ENTER after the deletion summary.

The inventory HMAC protects its contents from undetected modification by processes that do not possess the external key; it does not prevent root or a hostile same-UID process from reading the key, changing the running process, racing filesystem changes, or bypassing the application. The purge function is irreversible. It is not a backup mechanism and must not be used as a substitute for a verified migration bundle.

## Secret Rotation and Migration Bundle Security

`secrets_rotate` validates the configured cipher, stops when managed API/backup/addon workers are active, decrypts the recognized existing secret envelopes, stages new master keys and replacement secret stores, and writes a journal plus backup copies in the private external vault state. It then requires the exact interactive confirmation `ROTATE` before committing replacements. If an exception occurs or a later startup detects an incomplete journal, CDBM attempts to restore the previous bytes and modes. This is application-level rollback; it cannot guarantee recovery after physical storage failure, host-level interference, or destruction of both the project and external state store. Operators should keep separate secure key backups and verify each secret-dependent integration after rotation.

AES-256-GCM uses an authentication tag and detects invalid ciphertext/key combinations. AES-256-CBC with PBKDF2 is retained for compatibility and provides confidentiality but not authenticated encryption; integrity protection must be supplied by separate controls. The `db_manage/runtime/secret_cipher.cfg` selection is not itself secret, but it should be included in the migration set so subsequent writes use the intended format. Do not mix cipher changes with active database/API/addon writes.

`system_bundle export` creates a tar-based full-instance archive with a canonical JSON manifest, Ed25519 signature, SHA-256 file records, and a public verification key. The bundle includes the project tree and supported external integrity, optional API-log, vault, executable, and sidecar state. Current API process logs and request-monitor logs are included as project-root files; an external `api-logs/<project-root-sha256>/` tree is additionally preserved if present. By default, private key paths are omitted and listed in the manifest. `--include-keys` packages selected private keys in an encrypted AES-256-GCM escrow and prompts for a passphrase; the passphrase is not written into the archive. Do not transmit the escrow passphrase alongside the archive.

Restore validates the archive member list, manifest signature, object types, path boundaries, symlink targets, sizes, and SHA-256 digests before switching the project tree. The running executable must match the executable included in the bundle. A non-empty target requires `--force`. The replacement is staged and the prior project/external integrity state is retained for rollback; after successful installation, the bootstrap path reseals a fresh baseline. Restore of a bundle without escrow cannot recreate keys that were intentionally excluded; import them from a separate protected source. The bundle's embedded public key is not, by itself, proof of publisher identity. Compare the public-key fingerprint with a value obtained independently whenever authenticity against a maliciously replaced archive matters.

Bundles preserve file contents and supported filesystem object types and modes, but they do not promise to preserve host-specific UID/GID ownership across hosts. Restored files are owned according to the restoring process and host filesystem. The archive is a full-instance migration object, not a portable interchange file for unrelated database products. Do not restore an untrusted archive over a production project root.

## CLI Input, History, and Secrets

The interactive command line uses Readline completion and stores selected-database command history under `db_manage/runtime/history/`, outside the protected database tree; the legacy per-database history file is copied forward on first access. In v1.1.6, `cdbm-autocomplete` ranks the valid candidates for the current command context, completes a clear nearest match, displays the candidate set when scores are ambiguous, and immediately clears displayed suggestions when the input changes or ENTER submits a command. Suggestions do not execute commands; users must review the completed input before pressing ENTER. Candidate display may expose resource names and configuration keys, but secret values are not included in the completion catalogue. Sensitive values should be entered through masked secret prompts rather than command arguments, since command text may be present in shell history or terminal logs. The standalone installation block begins with `unset HISTFILE` before the remaining commands are not persisted to the current Bash session's history file. This does not disable terminal recording, shell auditing, process accounting, or history managed by an external wrapper.

`--force` changes confirmation and overwrite behavior for the commands documented in the README. In particular, recursive directory deletion and file overwrites can destroy data. Review the resolved target paths before using force flags.

Batch commands execute sequentially and are not an atomic transaction. A failure at a later target may occur after earlier targets have already been modified.

The interactive `config_dir` and `config_files` menus display metadata and accept property updates. Treat descriptions, tags, names, and other metadata as potentially visible to authorized API clients, webhook subscribers, addons, or local operators; do not store credentials or personal secrets in those fields.

Lifecycle flags are startup-only and may replace or remove the installed executable and shell PATH entries. Review the operation and resolved project root before running `--install`, `--update`, `--repair`, or `--uninstall`. `--uninstall` preserves database data but removes the command installation and its root sidecar.

## Hashed Column Storage Security

The `create_column` command accepts `--type=plain|sha256|sha512|hmac.` `plain` remains the default. The selected mode is stored in the table's `.column_types.json` metadata and is applied at the table-row publication boundary. `insert_into`, `update`, API writes, and CDBM remote writes therefore store the configured digest representation in protected columns rather than the submitted plaintext. Existing columns without type metadata remain plain; the setting is selected when a column is created and does not retroactively convert existing records.

`sha256` and `sha512` store deterministic, lowercase hexadecimal digests. These modes are unkeyed and unsalted. They prevent the original string from being read directly from the protected table row, but they do not prevent dictionary attacks, offline guessing, equality correlation, or disclosure of repeated values. Use high-entropy input where possible; do not treat a fast general-purpose hash as password hashing or encryption.

`hmac` stores HMAC-SHA-256 using the database master key. It is keyed and prevents an observer without the key from independently calculating matching digests, but it remains deterministic and irreversible. The master key must remain protected and separately recoverable. CDBM blocks `secrets_rotate` while any HMAC-protected column exists because the stored digest cannot be recalculated under a new key without the original plaintext. Plan key changes and data migration before enabling this mode.

`select_from` equality filters and `search` accept either the original query value or a precomputed digest with the expected hexadecimal length. API and remote comparisons use the same logic. Protected-column `select_from --where` supports `=` and `!=` only; pattern and numeric comparisons are not meaningful for one-way digests. Returned rows and API results expose the stored digest, never the original value.

Column hashing protects the database row representation after the engine receives the value. It does not erase the value from command arguments, custom CLI history, terminal capture, client memory, API client memory, reverse-proxy telemetry, or any separate copy made before the storage operation. This feature is not a substitute for transport security, least-privilege access, or careful handling of input values.

## Foreign-Key Integrity and Dynamic Record IDs

The `column_constraints <table> <column> --ref=<target_table>.<target_column>` option persists a reference in the child table's `.cdbm_schema.json` metadata. `--ref=none` clears the child reference. The target table/column must exist and the target must be its primary `id` column or have `--unique=true`. Self-referencing edges and any edge that closes a circular table-dependency path are rejected. Both columns must use `plain` storage; one-way SHA-256, SHA-512, and HMAC storage modes cannot participate in a foreign key.

The engine checks existing rows when a constraint is configured and revalidates every non-empty incoming child value during `insert_into`, `update`, and `import`. Empty values are treated as an unset reference unless the child column also has `--required=true`. A referenced unique target value cannot be changed or removed while child records still use it, and its uniqueness constraint cannot be disabled until dependent references are removed. A target record cannot be deleted or truncated while child rows reference its primary ID. Dropping a target table or column is blocked while non-empty dependent values exist; if all dependent values are empty, the engine can clear the now-unused child reference metadata during the schema operation. CDBM does not cascade deletes. Renaming an inbound-referenced target table/column is blocked until references are migrated or removed.

Every committed table generation re-sequences primary IDs to a continuous `1..N` range. When a target ID shifts, the engine updates all child columns that reference that ID before the outer operation completes. The next insert uses the recomputed sequence. A database-level coordination lock is acquired first; related table locks are then acquired in deterministic case-insensitive alphabetical order. Table generations, indexes, `.next_id`, schema metadata, cascaded child changes, and the project-root integrity manifest are synchronized within the same CDBM mutation operation.

The constraints are enforced through the CLI, HTTP request handlers, import path, and authenticated CDBM remote command path. The public API permission for `column_constraints` defaults to `false`; enable it explicitly only when required. These are cooperative single-host transactions. They do not provide distributed locking, cross-host foreign-key enforcement, or a crash-proof atomic commit across arbitrary filesystem/storage failures. Keep independent backups before schema changes and large data imports.

## HTTP API Security

The HTTP API is optional and is configured independently for each database. Each database may run both its own `public` and `secret` API service, with distinct configuration, keys, PID metadata, monitor logs, and process locks. Address/port pairs are checked across all configured database/API-type combinations and the socket is verified immediately before binding. Treat each `secret` API as a privileged administrative interface. Do not expose it to untrusted networks.

Public API permissions for workspace operations default to `false`. The `column_constraints` schema-mutation permission also defaults to `false` and requires explicit operator enablement. Enable only the operations required for a deployment. Public read-only mode blocks write operations. Directory and file reads are database-scoped to the configured API database and constrained to its `workspace/` root. Write classification includes creation, deletion, movement, rename, editing, and metadata mutation. `config_dir` and `config_files` inspection is read-only; setting a property or using `--sync=` is a write.

Requests authenticate through the configured API key mechanism. Query-string key authentication is disabled by default. API start/stop and connection actions are managed through application-owned process metadata. Each database and each API type (`public` and `secret`) has an independent process/monitor identity and lock. Configure unique bind address/port pairs, firewall rules, and TLS certificates deliberately.

Before the HTTP response is formatted, the thread-local secret filter checks registered active secret buffers and execution-scoped reference tokens and replaces matching values with `[REDACTED-SECRET]` in application-generated error text, tracebacks, and response data. This redaction runs before the `ApiDebug=false` branch below, so the production-mode generic error response is applied only after active-secret filtering. The same filter is applied before supported application log writes to `server.log`, `webhooks.log`, and `security-alerts.log`. The registry is scoped to the current execution context; values copied into unregistered representations or logged independently by external processes are outside that filter.

When `ApiDebug=false`, every HTTP error response with a 4xx or 5xx status is normalized to a compact JSON object containing `status=error` and the generic message `Internal server error.`. The original HTTP status code is retained. Stack traces, exception details, endpoint/database context, and internal diagnostics are not returned in the HTTP error body. Success responses are also filtered for internal metadata. With `ApiDebug=true`, diagnostic responses remain available, subject to active-secret redaction. JSON payloads expose `application_version` and `api_version` (the HTTP API contract major version `1`) where a JSON body is returned; response headers expose `X-CDBM-Application-Version` and `X-CDBM-API-Version`. With `ApiDebug=false`, all four version indicators are omitted from responses and headers. This filtering does not guarantee that operating-system logs, reverse proxies, network traces, or downstream services contain no sensitive information. Do not place secrets in exception messages or command output.

### API monitor and intrusion prevention

On API startup from a supported interactive environment, CDBM launches a **detached terminal window** or a dedicated tmux window; it does not attach to or take over the primary CDBM prompt. The detached monitor tails only the selected database/API type event log, displays request and response metadata, and polls the managed API PID. It prints a final stop message and exits when that API process stops. API stop/delete, database deletion/rename, and `system_terminate` clean up the corresponding monitor process metadata. The monitor is unique to each `<database>/<public|secret>` pair. The monitor records incoming requests and outgoing HTTP status and duration, including remote IP/port, IPv4/IPv6 family, loopback/private/public classification, method, normalized route without query string, authentication method, CDBM instance header, and bounded user-agent metadata. Credential values, query-string parameters, and request/response bodies are deliberately not logged. When no tmux session or supported graphical terminal is available, CDBM does not open a window or hijack the current terminal; the persistent event log remains available at `db_manage/database/<database>/logs/api-<type>-monitor.log`. API process stdout/stderr is stored at `db_manage/database/<database>/api/<public|secret>/server.log`; request-monitor events remain at `db_manage/database/<database>/logs/api-<public|secret>-monitor.log`. Both are inside the project root and are protected by the integrity guard. Optional external API-log state is preserved by full-instance bundles when present.

The intrusion-prevention component tracks each client's HTTP 4xx/5xx responses in a 30-second rolling window. Ten errors trigger a temporary ban. A 2xx response clears the current error window. First-time offenders receive 300 seconds; further offences within 24 hours escalate to 1,800, 7,200, 28,800, and 86,400 seconds. Loopback addresses are exempt. Additional trusted CIDRs are configured through the comma-, semicolon-, or whitespace-separated `trusted_subnets` key in `secrets/cdbm/security.cfg`. Ban state is persisted in `logs/intrusion-prevention-<type>.json`; security and alert records are written to `logs/security.log` and the API monitor log. This is an application-layer rate/abuse control, not a network firewall or a defence against distributed source rotation.

The `api_request` CLI helper verifies TLS certificates by default. When targeting the generated local certificate, it supplies the API's local `server.crt` through `--cacert`; for other HTTPS endpoints it relies on the host operating system's trusted CA store. `--insecure` is an explicit per-request override that disables verification and should be used only when the operator consciously accepts the risk.

## HTTP Connection Management

The `conn_*` and `addon_*` HTTP endpoints are restricted to the authenticated `secret` API. Public API permission entries for connection management default to `false`; addon-management routes are rejected outright on the public API. Connection and addon secret creation accept values only in POST JSON body fields and never as URL/query parameters. Addon configuration writes and secret changes require POST.

The API is bound to the database selected when it is configured. Requests cannot change the active database or use connection-management commands to escape that database scope. The service does not provide a general-purpose proxy or arbitrary local-file reader. Configure bind addresses and firewall rules deliberately, and expose only the required listener.

CDBM remote execution accepts only command names in an explicit allow-list. The target checks the required scope, rejects nested `--conn=` routing, enforces request-size and execution-time limits, and starts the embedded CLI in a child process with standard input disconnected. It does not pass user input to a shell command string or expose an arbitrary shell. Remote `drop_dir`, `move_dir`, `rename_dir`, `drop_file`, `move_file`, and `rename_file` require explicit `--force`. Native `conn` and `api.request` outbound operations can resolve execution-scoped secret references supplied in supported request values, parameters, and headers; resolution is performed by the engine rather than exposing the underlying value to the addon.

**Pre-action review:** before enabling `RemoteAccess`, changing an API exposure policy, or creating/updating a `conn_*` external connection, review the **Remote Interfaces Comparison Table** in `releases/v1.1.6/README.md`. Confirm whether the intended flow is an inbound `api_*` service or an outbound `conn_*` connection, verify the authentication material, and understand the database and command-scope boundary. Do not infer that the two interfaces grant equivalent access.

## Addon Package and Runtime Security

### Package validation and catalog trust

The `.cdbm-addon` package format uses the identifier `custom-db-manager-addon` and format version `1`. The manifest's `runtime` field is optional. When it is absent, the engine treats the package as `python-legacy-v1`; native packages declare `cdbm-native-v1`. The existing JSON envelope and `payload_b64` field are retained.

Installation validates required and supported fields, runtime identifier, strict semantic versions, addon identifier, unique allow-listed permissions, strict Base64/UTF-8 decoding, package/source size limits, entrypoint contract, and the SHA-256 digest calculated from the canonical JSON core (excluding `checksum_sha256`). Native source is additionally parsed by the native language parser. Legacy Python source is checked with `ast.parse()`.

The engine rejects packages whose `min_cdbm_version` exceeds the running `APP_VERSION`, and it refuses addon version downgrades or same-version content changes.

The official GitHub catalog is discovered through the repository Contents API. `addon_list --available` reads directory listings and each addon's `catalog.json` metadata manifest; it does not fetch the executable `.cdbm-addon` package. A package is fetched only after an operator explicitly invokes `addon_install <name>`. The managed `db_manage/addons/addon-backup/` directory is explicitly excluded from the available catalog listing. Local drop-in discovery and automatic repair also prune that directory.

A package SHA-256 checksum proves that the downloaded JSON core matches the digest embedded in that package. It does **not** prove publisher identity or authorship, and it is not a digital signature. HTTPS protects the transport connection to the configured endpoint; it does not independently establish that an addon is safe or that its source has been reviewed. The GitHub catalog manifest is metadata, not a signed trust root. Review official and custom addon source before installation.

**Pre-action review:** before `addon_install` or `addon_start`, review the **Addon Permissions Matrix** in `releases/v1.1.6/README.md`. Compare every declared permission with the actions the package can invoke and the corresponding runtime compatibility. `addon_start` displays the manifest permission list and requests consent; that consent is not a security sandbox and does not make an untrusted package safe.

### Legacy Python runtime

Packages created by previous releases that omit `runtime` continue to use `python-legacy-v1`. The entrypoint signature remains `def entrypoint(context, payload=None):`. Python code is loaded and executed by the legacy runtime with the operating-system privileges of the Custom DB Manager process. It can import standard-library modules, access files and environment variables, open network connections, spawn subprocesses, or perform other actions available to that account.

Legacy packages retain the compatibility identifiers `webhook.transform`, `bot.worker`, `database.read`, `database.write`, and `secrets.read`; the validator expands supported coarse database aliases to their granular operation-level permissions when commands pass through `context.execute`. These declarations are **not** a Python sandbox, syscall filter, container boundary, or operating-system account restriction. A malicious or compromised legacy addon can bypass the context API and perform direct actions as the host account. Some manifest capabilities have no equivalent permission-gated legacy helper; consult the README's Addon Permissions Matrix instead of assuming every permission identifier provides the same API in both runtimes.

Run the application with least privilege, install only reviewed code, and use a separate OS account or stronger process/container isolation when addons are not mutually trusted.

### Native language runtime

Native packages declare `runtime: "cdbm-native-v1"`. Their `payload_b64` field contains strict UTF-8 source in the native CDBM addon language, not Python. The runtime validates functions, event hooks, statements, and expressions before execution. It does not expose Python `exec`, `eval`, imports, arbitrary object attributes, or direct operating-system modules.

The native interpreter enforces a maximum recursion depth, instruction/evaluation step count, and loop-iteration bounds. Engine actions check the operation-specific manifest permission before database, table, column, index, record, data, backup, API, webhook, connection, addon, system, directory, file, server, secret, configuration, CLI, or worker operations. The permission catalogue contains 115 identifiers: 113 identifiers distributed across the 15 subsystem namespaces, plus `secret.read` and `bot.worker`. Older coarse identifiers remain accepted as compatibility aliases and are expanded by validation. The granular checks reduce the capabilities exposed through native actions but do not constitute a formal security boundary from the host process. The underlying application still runs with the OS account's privileges, and a defect in the interpreter or an overly powerful granted engine action could affect local data.

### Native operation permission identifiers

| Subsystem | Permission identifiers | Scope |
|---|---|---|
| `database` | `database.create`, `database.drop`, `database.rename`, `database.list`, `database.describe`, `database.dump`, `database.use` | Database lifecycle, enumeration, inspection, dump, and selection |
| `table` | `table.create`, `table.drop`, `table.rename`, `table.list` | Table operations and listing |
| `column` | `column.create`, `column.drop`, `column.rename`, `column.list` | Column schema operations and inspection |
| `index` | `index.enable`, `index.disable`, `index.rebuild`, `index.status` | Index activation, rebuild, and status |
| `record` | `record.insert`, `record.select`, `record.search`, `record.update`, `record.delete_all`, `record.delete_matching` | Record operations with separate all/matching delete permissions |
| `data` | `data.import`, `data.export` | Import and export |
| `backup` | `backup.create`, `backup.list`, `backup.restore`, `backup.delete`, `backup.schedule`, `backup.configure` | Backup operations and settings |
| `api` | `api.status`, `api.start`, `api.stop`, `api.delete`, `api.request`, `api.setup`, `api.edit`, `api.permissions`, `api.key_add`, `api.key_remove`, `api.key_list` | API lifecycle, configuration, permissions, and key operations |
| `webhook` | `webhook.list`, `webhook.status`, `webhook.start`, `webhook.stop`, `webhook.delete`, `webhook.test`, `webhook.setup`, `webhook.edit`, `webhook.configure`, `webhook.secret_add`, `webhook.secret_remove`, `webhook.secret_list`, `webhook.events`, `webhook.emit`, `webhook.transform` | Webhook lifecycle, configuration, credentials, events, emit, and transform |
| `conn` | `conn.status`, `conn.delete`, `conn.test`, `conn.setup`, `conn.edit`, `conn.configure`, `conn.list`, `conn.secret_add`, `conn.secret_remove`, `conn.secret_list`, `conn.execute` | External connection lifecycle, credentials, and remote execution |
| `addon` | `addon.list`, `addon.status`, `addon.start`, `addon.stop`, `addon.delete`, `addon.install`, `addon.enable`, `addon.disable`, `addon.configure`, `addon.secret_add`, `addon.secret_remove`, `addon.secret_list`, `addon.config_read`, `addon.config_write`, `addon.cli` | Addon lifecycle, secrets, configuration, and CLI |
| `system` | `system.terminate`, `system.process_list`, `system.process_kill`, `system.storage_usage` | Managed system/process operations and storage inspection |
| `directory` | `directory.create`, `directory.drop`, `directory.move`, `directory.rename`, `directory.show`, `directory.configure` | Workspace directory operations and metadata |
| `file` | `file.create`, `file.drop`, `file.move`, `file.rename`, `file.show`, `file.edit`, `file.configure` | Workspace file operations and metadata |
| `server` | `server.list`, `server.status`, `server.setup`, `server.edit`, `server.delete`, `server.configure`, `server.secret_add`, `server.secret_remove`, `server.secret_list`, `server.logs`, `server.cli` | Remote server registration, health checks, configuration, credential management, dashboards, and audit-log queries |
| Additional runtime capabilities | `secret.read`, `bot.worker` | Addon-owned secret reads and managed event workers |

The earlier coarse identifiers remain accepted as compatibility aliases and expand to their defined operation permissions. The native runtime is a restricted interpreter, not an operating-system sandbox.

### Addon CLI authorization and consent

Before execution, `addon_start` validates the package and registry checksum, displays the addon ID, runtime, and complete permissions/capabilities list, and asks the operator to authorize execution. If authorization is declined or no interactive TTY is available, the runtime is not started.

The `addon.cli` permission is valid only for native packages. Initializing `cli.open()` requires an active input and output TTY. The parent CLI starts a separate terminal emulator process for the addon session, or a new tmux window when no supported terminal emulator is available. The addon process revalidates the enabled package and checksum and performs the existing database-selection preflight in its own terminal.

If there is no separate terminal launcher or tmux session, startup fails without taking over the parent terminal. When `cli.open(default_db)` requests automatic database selection, the engine performs a preflight inspection before executing the addon entrypoint. A highlighted warning identifies the requesting addon and target database, and a separate explicit confirmation is required. If the user declines, initialization is cancelled and the previous database context remains unchanged.

The addon sub-CLI includes only `use`, `clear`, `help`, `exit`, and `quit` as built-in commands. Additional commands must be registered by the native addon runtime. The user-consent prompt and separate terminal process are operator safeguards and UI isolation; neither establishes a trust boundary against malicious addon source.

### Python AST transpiler and source archives

`--build-addon` reads the supplied Python file as UTF-8, parses it using Python's AST, and translates only the supported subset to native source. Imports, nested functions, unsupported expressions, multi-target assignments, multiple exception handlers, `finally`, and unsupported function-parameter forms are rejected. The converter is not a general-purpose Python compiler and does not guarantee semantic equivalence for arbitrary Python code.

The canonical package and catalog are written beneath `db_manage/addons/<addon_id>/`. The original source is archived under `db_manage/addons/addon-backup/<addon_id>/<version>/`; the registry, runtime package, configuration, logs, and encrypted addon secret state are contained under the same managed root. The archive subtree is excluded from addon package registration and catalog discovery. Explicit output paths outside `db_manage/addons/` are rejected.

### Managed addon root and starter-template initialization

The startup-only `--init-addon <name>` flag creates a starter source file at `db_manage/addons/<name>/<name>.py`. The generated source includes an `@on_cli_command("status")` hook with `status_command(context, args)`, an `@on_event("database.*")` hook with `database_event(context, payload)`, and the required `main(context, payload=None)` entrypoint. This command creates source only; it does not install, enable, or execute the addon. `--output=PATH` is accepted only when the resolved path remains below `db_manage/addons/`, and `--force` is required to replace an existing template.

Template creation, package building, catalog registration, addon installation, configuration/secret updates, enable/disable/reload, deletion, and managed worker-log writes use the integrity mutation boundary. The canonical package and catalog, runtime configuration, registry, encrypted addon secret records, `.addon_secrets_master.key`, worker metadata/logs, and source archives remain below `db_manage/addons/`. `--build-addon` rejects an output path that escapes this directory. The project-root `addons/` and `addon-backup/` destinations are not used for managed addon writes in v1.1.6.

This path confinement applies to CDBM-managed operations. Legacy Python addons still execute with the CDBM process's OS privileges and can use arbitrary Python filesystem/network/subprocess APIs; the restricted storage root does not sandbox addon code. Review legacy source and use OS account/container isolation for untrusted code.

### Addon secrets

Addon secrets are maintained separately from database-local secret stores. Protect the addon master key, encrypted addon secret records, addon configuration, and package/source files as a recovery set. Database `backup` and `export` do not include the addon master key or `db_manage/addons/` addon secret storage.

Native `secret.get(key)` and `secret.read(key)` require the declared `secret.read` permission and return mutable bytearray-backed buffers. The runtime registers each returned buffer to the active hook or command execution scope and overwrites the buffer with null bytes from a `finally` cleanup path when the scope exits, including exceptional exits. This shortens the lifetime of engine-managed buffers; it cannot guarantee erasure of immutable copies, decoded strings, interpreter internals, library copies, or values deliberately retained by addon code in another representation.

`secret.ref(key)` uses the same `secret.read` permission but returns only an opaque `cdbm-sec-ref:<token>` value. The temporary reference is tied to the originating addon identifier, its resolved vault path, and the current execution context. It does not expose the secret value and is rejected outside that context or if its vault binding no longer matches.

Native webhook, `conn`, and `api.request` outbound operations accept these references in supported body/payload values, parameters, and headers. The engine resolves the token while preparing the final outbound request, registers the resolved secret in the active redaction context, and clears engine-managed secret/body/header buffers after the transport attempt. Prefer `secret.ref()` when the secret is needed only by the remote endpoint. Do not log reference tokens or place them in persistent addon configuration; they are intended to be short-lived execution references, not durable credentials.

## Server Management Security

The server registry contains operator-configured outbound HTTP(S) endpoints. Treat endpoint definitions, target API paths, custom authentication headers, log endpoints, and polling settings as security-sensitive administrative state. Only trusted operators should be able to run `server_setup`, `server_edit`, `server_delete`, `server_configs`, or `server_secret`.

### Endpoint validation and outbound requests

- Server endpoint URLs must be absolute HTTP or HTTPS URLs and cannot include embedded username/password, query strings, or fragments.
- The configured TLS policy must match the endpoint scheme. HTTPS uses the platform's default certificate-verification context; server requests do not provide an option to disable certificate verification.
- Target API and log paths are constrained to paths relative to the configured endpoint and reject traversal, query, and fragment components.
- Requests use the configured timeout and reject response bodies larger than 2 MiB. The server client issues GET requests for health checks and dashboard polling.
- The operator remains responsible for endpoint trust and network egress. CDBM does not implement a comprehensive network-layer SSRF defence for arbitrary configured remote destinations. Do not allow untrusted users to register or modify endpoints.

### Encrypted server credentials

Server credentials are stored in `secrets/tokens/server_secrets.json`, which is included in the existing per-database encrypted secret-store set and uses the database master key. The regular file is protected with mode `0600` and its parent directory with mode `0700`. `server_configs` stores only the credential identifier in `auth_secret_ref`; the HTTP request resolves the stored value when building the outbound authorization header. `server_secret list` displays identifiers and a fixed stored-in-vault marker, never the secret value. A credential cannot be removed while a registered server configuration still references it.

The server request path clears its request header dictionaries and the local credential variable after transport. Active credentials are redacted from supported server error/log paths. As with other Python/network operations, this does not guarantee erasure of every immutable interpreter, library, allocator, kernel, or external-process copy. Do not print credentials, include them in URLs, or place them in remote log payloads.

### Server API permissions and webhook events

The public API permission map adds `server_list`, `server_status`, `server_configs`, and `server_logs`; each defaults to `false`. List/status/log inspection uses GET. `server_configs` reads use GET and updates require POST or PUT. Server setup/edit/delete, credential mutations, and detached dashboard launch are local CLI operations. Enabling health-check routes permits callers to trigger outbound requests to registered endpoints, so do not enable these permissions for untrusted networks.

The webhook catalogue includes 26 server events: registration/setup, update, delete, list, status, configuration, secret, dashboard, log receipt, query failures, and alert events. Subscriptions may use exact `server.*` event names or the `server.*` group selector. Event payloads contain operation metadata, not server credential values. Treat endpoint hostnames and remote log content as operationally sensitive.

Native addon operations use the following granular permission identifiers:

| Permission | Operation |
|---|---|
| `server.list` | List registered servers and current status. |
| `server.status` | Trigger a health check and inspect remote version/latency. |
| `server.setup` | Register a server. |
| `server.edit` | Modify a server definition. |
| `server.delete` | Remove a server definition. |
| `server.configure` | Read or update server configuration. |
| `server.secret_add` | Add encrypted server credentials. |
| `server.secret_remove` | Remove an unreferenced server credential. |
| `server.secret_list` | List credential identifiers without exposing values. |
| `server.logs` | Query retained server logs. |
| `server.cli` | Open the detached server dashboard. |

These identifiers constrain native addon engine operations; legacy Python addons remain unrestricted by their manifest and execute with the host account's privileges.

### Dashboard and log handling

`server_cli` requires tmux or a supported graphical terminal emulator. It polls the configured log endpoint (or target API path) at the configured interval; it is not a WebSocket or guaranteed lossless streaming service. Structured remote entries are accepted from response arrays named `logs`, `events`, `records`, or `entries`. Remote values are untrusted: the dashboard strips ANSI/control sequences before display, redacts active known server credentials, deduplicates repeated entries within the session, and stores local records as JSON Lines.

Local server logs reside beneath `logs/servers/`, use private file modes, and are not encrypted automatically. A per-file rotation threshold is approximately 4 MiB with one rotated file. `server_delete` retains local logs by design, allowing post-removal audit review through `server_logs`. Apply the same retention, access, backup, and sanitization policies as for other local audit data.

## Webhook Security

Webhook deliveries use HTTPS or HTTP destinations configured by the operator. When a signing secret is assigned, the body is signed with HMAC-SHA256 and the signature is sent in `X-CustomDB-Signature` as `sha256=<hex-digest>`. Receivers should verify the signature against the exact raw request body and use constant-time comparison where possible.

Webhook configuration supports a bounded retry count and timeout. Delivery errors and response status are written to `webhooks.log`; the runtime applies the active-secret redaction filter to webhook log entries before serialization and disk writes. Native webhook transformations may pass an execution-scoped `cdbm-sec-ref:<token>` in supported payload values or headers. The token is resolved for the outbound request and its engine-managed buffer is cleared after the transport attempt. Webhook URLs are outbound network destinations. Only configure endpoints that are trusted and reachable by the server, and apply network egress restrictions appropriate to the deployment. The program does not provide a complete network-layer SSRF defence for arbitrary operator-configured destinations.

The webhook event catalogue and selector parser are not interchangeable concepts. The catalogue contains individual `directory.*` and `file.*` events, but the validator rejects `directory.*` and `file.*` as group wildcard selectors. The global `*` and exact workspace event identifiers remain available. Table-scoped subscriptions use `event:<table_name>` and match the `table` field in the event data payload. Review the README's complete Webhooks table before choosing subscriptions; do not rely on a dotted table suffix or unsupported group wildcard.

Workspace audit events contain resource names and operation metadata. Do not put secret values in paths, descriptions, tags, or webhook-visible metadata. Local event logs are writable by the application account and are not immutable audit records.

## API and Connection Secret Storage

The following local secret stores are encrypted at rest as whole files using the active CDBM cipher mode: AES-256-CBC with PBKDF2 for compatibility or AES-256-GCM for authenticated encryption:

- `secrets/tokens/database.cfg` (database API-key registry).
- `secrets/tokens/secrets.env`.
- `secrets/tokens/webhook_secrets.json`.
- `secrets/tokens/conn_secrets.json`.
- `secrets/tokens/server_secrets.json` (managed remote-server credentials).

The following supporting files are **not** themselves encrypted as whole files and must be protected by filesystem ownership and permissions:

- `secrets/tokens/.secrets_master.key` (the per-database master key).
- `secrets/backup/backup_encryption.key` and `secrets/backup/backup_manifest.key` (backup encryption and manifest-signing keys).
- `secrets/cdbm/connections.json`, `secrets/cdbm/servers.json`, `secrets/cdbm/*.cdbm`, and `secrets/cdbm/remote_access_*.json` (connection/server definitions and remote authorization material).
- `secrets/config/server_configs.json` (server polling, alert, display, and encrypted credential-reference configuration).
- `secrets/config/webhooks.json` and `secrets/config/webhook_events.json` (internal webhook configuration).

The legacy migration routine moves recognized files from the former flat `secrets/` layout to these destinations at database initialization. Retain a protected offline copy of the master and backup keys before upgrading; do not assume that moving a file can recover a missing or corrupted key. Secret directories are set to `0700`, and their regular files to `0600`.

Database backups exclude the per-database master key, backup encryption/manifest keys, `.cdbm` authorization files, target-side remote-access state, source connection records, and connection secret stores. They do **not** exclude every API or webhook secret: the backup archive includes database-tree files that are not on its exclusion list, including webhook signing-secret storage and API-related files. JSON/CSV `export` omits all of these operational secret stores. Review the **Backup & Export Exclusion Matrix** in `releases/v1.1.6/README.md` before choosing a recovery method.

**Pre-action warning:** before running `backup`, `backup_restore`, or `export`, review the README's **Backup & Export Exclusion Matrix**. Ensure that `secrets/tokens/.secrets_master.key`, `secrets/backup/backup_encryption.key`, `secrets/backup/backup_manifest.key`, `.cdbm` remote authorization material, source connection records/secret stores, and addon master keys are retained in a separate protected recovery location when required. Do not assume that a successful database backup or data export contains every key required to restore the complete deployment.

AES-256-CBC provides confidentiality but not authenticated encryption. AES-256-GCM authenticates ciphertext, but key secrecy, file permissions, protected backups, integrity monitoring, and trusted local administration remain necessary.

## Backup and Recovery Security

Backups may contain table data, workspace files, database configuration, API-related files, and webhook definitions/signing-secret storage. Keep backup directories outside broadly accessible shared locations. Use optional encryption and integrity/signature features where configured, but store their keys outside the backup archive.

A successful restore does not restore excluded master keys, `.cdbm` authorization files, source connection credentials, or addon master keys. The restore routine preserves key files that already exist in the target database before replacing its contents; that behavior does not provision missing keys on a new host. An encrypted archive requires the original backup encryption key to decrypt, and configured HMAC manifest verification requires the manifest key. Re-register external connections and verify remote authorization after a restore. Test the restore procedure before relying on it for disaster recovery.

**Required operator check:** review the **Backup & Export Exclusion Matrix** in `releases/v1.1.6/README.md` before `backup`, `backup_restore`, or `export`. Back up excluded master keys, `.cdbm` artifacts, and secret stores separately. Note the important difference: the database backup includes some API/webhook secret material, while export does not; the source connection records and connection secret store are excluded from both.

## Operational Security Checklist
- Run CDBM as a dedicated least-privilege operating-system account.
- Keep `secrets/backup/`, `secrets/tokens/`, `secrets/cdbm/`, and `secrets/config/` private; verify the migration result and `0700`/`0600` modes after upgrades.
- Review `logs/security.log`, API monitor logs, and `logs/security-alerts.log` after suspicious activity or runtime-integrity alerts.
- Configure only the minimum required `trusted_subnets` CIDRs in `secrets/cdbm/security.cfg`; every trusted subnet is exempt from automatic IP quarantine.
- Treat the API monitor as metadata telemetry: request bodies and credentials are intentionally not logged.
- Keep the executable, parent directories, and project root protected; the in-memory snapshot watcher is periodic and does not replace host-level file permissions or integrity monitoring.
- Use `integrity_status` to inspect the signed database-tree baseline and pending approval queue; review workspace and connection-configuration candidates with `integrity_review` before making them canonical.
- Remember that detection is periodic (0.5 seconds), and that same-UID/root attackers remain outside the application-level integrity guard boundary.
- Preserve the external `custom-db-manager/integrity/<project-root-sha256>/` state store with the project root recovery set and retain independent backups. Do not delete the manifest key, manifest, snapshot objects, approval queue, or ledger manually.
- Review the granular native permission identifiers in the README and use the smallest operation-level capability set possible. Treat legacy Python addons as trusted code.
- Protect the installed executable, its `cdbm.root` sidecar, and the project root from untrusted write access.
- Restrict `db_manage/`, `db_manage/addons/`, secret files, and backup directories with appropriate filesystem permissions.
- Keep an offline, protected copy of required database and addon master keys and backup-encryption/signing keys.
- Stop managed API, backup, and addon workers before `secrets_rotate`; confirm the selected cipher and verify all affected secrets after rotation.
- Verify full-instance bundle SHA-256 output and test restore in an isolated target before migration. Keep the signing-key fingerprint independently.
- Do not pass `--include-keys` unless encrypted key escrow is required; keep its passphrase separately from the archive.
- Review the full `--purge` inventory and `purge_exclusions list` before the final deletion confirmation. Create and test an independent migration bundle first.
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
- Grant native addons `secret.read` only when required; prefer `secret.ref()` for secrets used solely in outbound webhook, connection, or API requests.
- Treat addon secret buffers as short-lived engine-managed memory, and avoid copying their contents into immutable strings, persistent configuration, logs, or addon state.
- Verify that `[REDACTED-SECRET]` is present in any diagnostic review where active addon secrets could be involved; do not assume the filter covers external processes or values copied outside its execution context.
- Choose `sha256`, `sha512`, or `hmac` only after reviewing their determinism, guessing risk, query limitations, and master-key rotation implications; retain protected database master-key recovery material for HMAC columns.
- Before `secrets_rotate`, confirm that no HMAC-protected columns remain; the engine refuses rotation while such columns exist.
- Use the README's standalone installation block with `unset HISTFILE` as its first command when shell-history-file persistence of the remaining install commands is not desired.
- When running the standalone script directly, preserve the intended `0700` or `0755` mode; the installed `cdbm` command uses `0755`.
