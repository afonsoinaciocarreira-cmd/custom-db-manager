# Security Policy — Custom DB Manager

**Application version:** `1.0.5`  
**Release directory:** `releases/v1.0.5/`  
**Primary source file:** `customdb.sh`  
**Architecture:** Single-file Bash application with embedded Python service layer  
**Review scope:** Local storage, CLI input/history, lifecycle installation and updating, local secret encryption, HTTP API, webhooks, backups, `.cdbm` remote authorization, external-connection execution, automatic workspace repair, `.cdbm-addon` package validation, official catalog metadata, addon workers, webhook transformation hooks, and addon secret storage

---

## Supported Versions

Security fixes are intended for the current supported release. Users should update to the latest published release after reviewing the release notes and backing up their database directory.

| Version | Security support |
|---|---|
| `1.0.5` | Current release |
| `1.0.4` and earlier | Upgrade recommended; no new fixes guaranteed |

## Reporting a Vulnerability

Do not disclose an unpatched vulnerability in a public issue or discussion. Use the repository's private vulnerability-reporting facility when available, or contact the maintainers through a private channel linked from the project repository.

A useful report includes the affected release, operating system, reproduction steps, expected and actual behavior, impact assessment, and relevant sanitized logs. Do not attach live API keys, webhook signing secrets, `.cdbm` files, database master keys, backup encryption keys, database dumps, or personal data.

The project maintainers should acknowledge a report, validate the behavior, determine severity, and coordinate a fix and disclosure timeline. No fixed response SLA is promised by this policy.

## Security Model and Scope

Custom DB Manager is a local-first file-based database utility. Its security depends on the operating-system account, filesystem permissions, process isolation, configured API exposure, TLS trust, protection of the working directory, safe custody of each database's master key, and the trustworthiness of every installed addon package.

The application is intended for trusted local administration and constrained service-to-service operations. It is not a hardened multi-tenant database server, a hosted identity provider, an enterprise key-management service, or a general-purpose remote execution platform.

The following boundaries are important:
- Databases and configuration files are local filesystem objects owned by the account running the program.
- Selected database-local secret files are encrypted at rest using OpenSSL AES-256-CBC with PBKDF2 and a per-database master key.
- Secret encryption does not cover every file in `db_manage/`; database records, metadata, logs, and exports remain ordinary filesystem data.
- Public API access is disabled until configured. Public API command permissions are individually configurable and default to restrictive values.
- CDBM remote access is disabled by default and requires HTTPS plus a separate authorization artifact.
- Remote commands are checked against an allow-list and a permission scope on the target before an isolated child process is started.
- Webhook destinations are user-configured outbound HTTP(S) endpoints. Their network reachability and trustworthiness remain an operator responsibility.
- Addon packages contain executable Python source. Package validation and capability declarations do not sandbox or constrain arbitrary Python code running under the application account.
- Addon worker processes are managed with PID metadata and a process token; this is lifecycle/process-identity management, not a security boundary between addon code and the host account.
- The automatic repair mechanism normalizes managed directories, files, permissions, and stale process metadata; it is not a backup or database consistency system.

## Filesystem Protection

The application stores database data under `db_manage/database/<database>/`. Sensitive material is stored under each database's `secrets/` directory. The program applies restrictive permissions: managed directories normally use `0700`, sensitive and data files normally use `0600`, and the installed `cdbm` executable uses `0755`. The workspace-level `db_manage/addons/` root and addon subdirectories use `0700`; addon packages, registry, configuration, worker metadata, logs, encrypted secret stores, and the addon secret master key use `0600`.

An unprivileged system installation uses `~/.local/bin/cdbm`; an installation executed as root uses `/usr/local/bin/cdbm`. The installer may add a managed PATH block to `.bashrc`, `.zshrc`, and `.profile`. Uninstallation removes only the application binary and that managed block; it does not remove `db_manage/`.

When running through `cdbm`, a silent background repair cycle periodically verifies the workspace structure and modes. Long-running API and backup worker processes also run their own repair cycle. Ordinary application operations invoke the repair checks at startup. Symbolic links are not traversed by the repair walker. The repair process does not intentionally rewrite user record values or table data.

Operators should:
- Run the application as a dedicated, unprivileged operating-system account.
- Restrict access to the whole `db_manage/` tree, not only individual key files.
- Protect backups, exports, `.cli_history`, API configuration, webhook logs, and process metadata according to the sensitivity of the data they contain.
- Avoid placing the working directory in a world-readable web root, shared folder, or source-code repository.
- Use a stable working directory and avoid running separate installations against the same writable data root unless the shared access model is understood.
- Keep an independent protected copy of each database's `.secrets_master.key` if encrypted local secrets must be recoverable after disk loss or migration. Keep a separate protected copy of `db_manage/addons/.addon_secrets_master.key` if encrypted addon credentials must be recoverable.

File permissions do not protect secrets from another process running as the same operating-system user or from an administrator with filesystem access.

## CLI Input, History, and Secrets

The Readline history handler excludes blank input and command lines containing unregistered top-level command names. ANSI prompt sequences are marked as non-printing for Readline, and bracketed paste is enabled to improve terminal editing behavior.

The history filter is not a complete semantic validator for every argument. A syntactically registered command can still be recorded even if its arguments are invalid. Do not type raw credentials into ordinary command arguments if they should not be retained in terminal history or shell process metadata.

API key values are hidden by `api_key list`, which displays key identifiers and partial SHA-256 fingerprints. `api_setup` and `api_edit` read their API keys through masked input. `webhook_secret add`, `webhook_setup`, and `conn_secret add` also use masked input for secret values.

Masking protects the terminal display only. It does not replace filesystem controls or secret encryption. The `api_key add <key>` command still accepts a value as a command argument; avoid using that form in shared terminals or automation logs.

Lifecycle flags (`--install`, `--update`, `--repair`, and `--uninstall`) are handled only at program startup. They are rejected inside the interactive prompt and are blocked while managed API servers, backup workers, or addon workers are active to avoid replacing or removing an executable while a managed process depends on it.

## HTTP API Security

Each database has independent `public` and `secret` API configuration. API setup requires two different non-empty secret keys. Query-string key authentication is disabled by default. Prefer the authorization header, restrict network exposure with a firewall, and enable only the public API permissions required by the workload.

The `public` API can be configured as read-only. Public permissions are separate from the CDBM remote-access policy. API keys alone do not authorize `/_remote/handshake` or `/_remote/execute`. The unauthenticated health-check endpoint has been removed; API clients must use the normal two-key authentication flow.

The default HTTPS certificate generated on first start is self-signed and should be treated as a local-development certificate. For connections between hosts, install a certificate trusted by the client operating system's CA store and ensure the certificate subject alternative name matches the endpoint hostname or IP address.

The `api_request` CLI helper verifies TLS certificates by default. When targeting the generated local certificate, it supplies the API's local `server.crt` through `--cacert`; for other HTTPS endpoints it relies on the host operating system's trusted CA store. `--insecure` is an explicit per-request override that disables verification and should be used only when the operator consciously accepts the risk. Do not disable TLS certificate verification to bypass certificate errors.

### HTTP Connection Management

The `conn_*` and `addon_*` HTTP endpoints are restricted to the authenticated `secret` API. Public API permission entries for connection management default to `false`; addon-management routes are rejected outright on the public API. Connection and addon secret creation accept values only in POST JSON body fields and never as URL/query parameters. Addon configuration writes and secret changes require POST. Treat the secret API as a privileged administrative interface and do not expose it to untrusted networks.

## HTTP Connection Management

The optional HTTP API and remote-connection services are managed per database. API start/stop operations use application-managed PID metadata and verify the identity of the process before signaling it. Stale PID files are cleared during process checks and workspace repair. Do not remove PID files manually while a service is active.

The API is bound to the database selected when it is configured. Requests cannot change the active database or use connection-management commands to escape that database scope. The service does not provide a general-purpose proxy or arbitrary local-file reader. Configure bind addresses and firewall rules deliberately, and expose only the required listener.

The repair loop does not stop healthy API listeners or alter their application settings. Lifecycle changes that replace or remove the installed executable are blocked while managed API servers or backup workers are running.

## Addon Package and Runtime Security

### Package validation and catalog trust

The `.cdbm-addon` package format uses the identifier `custom-db-manager-addon` and format version `1`. Installation accepts only the required fields documented in the release README, rejects unknown fields, validates strict semantic versions and the addon identifier, checks that permissions are unique and allow-listed, decodes the Base64 payload as strict UTF-8, enforces package/source size limits, validates Python syntax with `ast.parse()`, checks the entrypoint signature, and compares a SHA-256 digest calculated from the canonical JSON core (excluding `checksum_sha256`). The engine rejects packages whose `min_cdbm_version` exceeds the running `APP_VERSION`, and it refuses addon version downgrades or same-version content changes.

The official GitHub catalog is discovered through the repository Contents API. `addon_list --available` reads directory listings and each addon's `catalog.json` metadata manifest; it does not fetch the executable `.cdbm-addon` package. A package is fetched only after an operator explicitly invokes `addon_install <name>`. Short-name downloads use HTTPS with normal certificate verification, reject credential-bearing URLs, and reject redirects to non-HTTPS destinations. Local paths and explicit HTTPS URLs are also supported; custom packages require the same package validation.

A package SHA-256 checksum proves that the downloaded JSON core matches the digest embedded in that package. It does **not** prove publisher identity or authorship, and it is not a digital signature. HTTPS protects the transport connection to the configured endpoint; it does not independently establish that an addon is safe or that its source has been reviewed. The GitHub catalog manifest is metadata, not a signed trust root. Review official and custom addon source before installation.

### Executable code and permission model

Addon payloads are executable Python source. Webhook transformation handlers are executed in the main application process; managed `bot.worker` handlers run in a child process. In both cases the code runs with the operating-system privileges of the account running Custom DB Manager. Python code can import standard-library modules, access files and environment variables, open network connections, spawn subprocesses, or perform other actions available to that account.

The declared permissions (`webhook.transform`, `bot.worker`, `database.read`, `database.write`, and `secrets.read`) are capability declarations used by the engine to decide which addon entrypoints and engine-provided context functions are available. They are **not** a Python sandbox, syscall filter, container boundary, or operating-system account restriction. A malicious or compromised addon can bypass the context API and perform direct actions as the host account. Run the application with least privilege, install only reviewed code, and use a separate OS account or stronger process/container isolation when addons are not mutually trusted.

`ast.parse()` and entrypoint inspection check Python syntax and the declared function contract; they do not detect malicious code, unsafe imports, data exfiltration, denial-of-service logic, or exploitable dependencies. The payload is limited to 1 MiB and the package to 2 MiB, but these size checks do not constrain runtime CPU, memory, or network use.

Webhook handlers declaring `webhook.transform` receive the outgoing event payload and safe destination metadata. A handler may return a JSON-serializable dictionary to replace the payload, or `None` to leave it unchanged. Handler exceptions are logged and isolated from the core webhook delivery flow. This exception handling does not roll back side effects already performed by addon code.

Workers declaring `bot.worker` run through the managed worker lifecycle. The process uses `.pid`, `.meta.json`, and `DBM_PROCESS_TOKEN` metadata, appears in `system_process`, and is included in lifecycle safeguards. Workers can receive subscribed database event records and call the controlled `context["execute"]` interface. That interface allows only the documented read/write command allow-lists and checks `database.read` or `database.write`. It does not restrict direct Python access to the operating system. Worker event queues and logs are local mutable files, not immutable audit records.

### Addon secrets

Addon credentials are stored per addon in `db_manage/addons/<addon_id>/secrets.enc`. The independent workspace key is `db_manage/addons/.addon_secrets_master.key`. Both use restrictive filesystem permissions; the master key is created with `0600`. Secret encryption uses OpenSSL `enc -aes-256-cbc -salt -pbkdf2` and a `CDBM-ENC-V1` envelope. Terminal `addon_secret ... add` uses masked input. `addon_secret ... list` displays key identifiers and partial SHA-256 fingerprints rather than plaintext values. The `secrets.read` capability exposes only the requested key through `context["get_secret"]`.

The AES-256-CBC construction does not provide authenticated encryption. Protect the entire addon directory, its master key, the executable, and the operating-system account. A modified encrypted file may fail decryption or produce invalid data; the encryption envelope is not a tamper-proof integrity mechanism. Losing `.addon_secrets_master.key` makes addon secrets unrecoverable unless the matching key is restored from an independent protected copy.

Addon packages, addon configuration, worker state, `secrets.enc`, and the addon master key are outside individual database directories. Database-specific backup archives and exports therefore do not include addon secret stores or their master key. Plan separate protected backup and recovery for any addon configuration or credential material that must survive workspace loss.

### Addon API and audit events

All `addon_*` HTTP endpoints are accepted only on the authenticated `secret` API. Public API requests to addon routes are rejected. Secret API write operations require POST; `addon_secret add` receives the secret in a JSON body field and does not accept it in the URL. Keep the secret API behind trusted TLS, firewall controls, and a narrow administrative trust boundary.

Addon lifecycle and operation outcomes are included in the webhook event catalogue: `addon.installed`, `addon.install_failed`, `addon.enabled`, `addon.disabled`, `addon.started`, `addon.start_failed`, `addon.stopped`, `addon.stop_failed`, `addon.config_updated`, `addon.secret_added`, `addon.secret_removed`, `addon.deleted`, and `addon.operation_failed`. Local logs and webhook event records are writable by the application account and are not immutable or tamper-resistant evidence.

## CDBM Remote Authorization

### Artifact structure

The `.cdbm` format identifier is `custom-db-manager-remote-auth`, with format version `1`. A generated artifact contains:
- A format identifier and format version.
- An issue timestamp.
- Target instance identifier, database name, API type, and HTTPS base URL.
- An explicit command permission scope.
- A cryptographically random 64-byte (512-bit) authorization key.
- A SHA-256 checksum over the canonicalized document content.
- An HMAC-SHA512 integrity value computed with the authorization key.

The target stores the instance identifier, scope, issue time, revocation status, and a SHA-256 verifier of the authorization key in its own protected state file. It does not need to store the raw authorization key in the server-side state file.

The HMAC and checksum provide document consistency checks; they are not an asymmetric digital signature or a public-key certificate. Possession of the `.cdbm` file grants the bearer the ability to authenticate to the corresponding enabled target API. Protect the file as a high-value credential.

### Validation and handshake

Before a source database saves a connection, it validates the file format, version, Base64 key, minimum key length, checksum, HMAC, and target metadata. It also checks that the configured URL exactly matches the URL embedded in the artifact, performs the HTTPS handshake, and compares the reported target instance, database, API type, and scope with the artifact.

The source stores an app-managed copy inside the selected source database's `secrets/` directory. The connection registry and authorization copy are per database. `conn_delete` removes the connection record and its matching app-managed copy.

### Remote execution restrictions

The target accepts only the command names included in its explicit remote-command allow-list. It evaluates a required permission scope for each command, rejects nested `--conn=` routing, enforces request-size and execution-time limits, and starts the embedded CLI in a child process with standard input disconnected. It does not pass user input to a shell command string or expose an arbitrary shell.

Destructive remote backup restore and backup deletion require explicit `--force`. Remote import and export require explicit paths. Database lifecycle commands, connection management, interactive database selection, and system-wide termination are not available remotely.

### Revocation and rotation

Keep `RemoteAccess` set to `false` unless it is required. Disabling it through `api_edit` removes the target-side CDBM artifact and authorization state, causing existing copies to fail authorization. Re-running `api_setup` rotates the authorization token and generates a new artifact. After rotation, distribute the new file only to the intended source database and remove obsolete copies securely.

## Webhook Security

Webhook deliveries use HTTPS or HTTP destinations configured by the operator. When a signing secret is assigned, the body is signed with HMAC-SHA256 and the signature is sent in `X-CustomDB-Signature`. Receivers should verify the signature against the exact raw request body and use constant-time comparison where possible.

Webhook configuration supports a bounded retry count and timeout. Delivery errors and response status are written to `webhooks.log` with the operating system's local timezone offset. The event payload timestamp is UTC. Delivery outcomes are included in the local log as `audit_event` values (`webhook.delivery_succeeded` and `webhook.delivery_failed`). They are intentionally not sent through webhook fan-out, because doing so could create an unbounded recursive delivery loop.

Webhook URLs are outbound network destinations. Only configure endpoints that are trusted and reachable by the server, and apply network egress restrictions appropriate to the deployment. The program does not provide a complete network-layer SSRF defence for arbitrary operator-configured destinations.

Webhook signing secrets are encrypted at rest in `secrets/webhook_secrets.json`. Secret values are decrypted only for local application use and are not included in ordinary list/status output. The encrypted file and its master key remain sensitive; protect both the database directory and any external key escrow copy.

## API and Connection Secret Storage

The following local secret stores are encrypted at rest using OpenSSL `enc -aes-256-cbc -salt -pbkdf2`:
- `secrets/database.cfg` (database API-key registry).
- `secrets/secrets.env`.
- `secrets/webhook_secrets.json`.
- `secrets/conn_secrets.json`.

The API configuration files at `api/public/api.cfg` and `api/secret/api.cfg` retain their non-secret settings as ordinary configuration fields; `SecretKey1` and `SecretKey2` values are encrypted individually. Reads decrypt the values in memory, and writes encrypt them before the file is atomically replaced.

Each database gets a random `secrets/.secrets_master.key` file protected with `0600` permissions. The application automatically migrates existing v1.0.3 plaintext versions of the listed files on first access while retaining restrictive permissions. The migration does not change the CLI command interface.

The master key is deliberately excluded from database backup archives and JSON/CSV exports. In-place restore preserves the current database master key. Restoring encrypted secrets to a new host or empty workspace requires the matching master key from a separately protected copy. If encrypted files are detected while the master key is missing, the application refuses to create a replacement key; a replacement cannot decrypt the original ciphertext.

The AES-CBC construction does not provide authenticated encryption. Filesystem permissions, protected storage, independent integrity checks, and careful key custody remain necessary. The connection secret registry is not the CDBM token store and does not replace CDBM validation or HTTPS authentication.

## Backup, Import, and Export

Backups may be compressed and can optionally use OpenSSL AES-256-CBC with PBKDF2. Integrity manifests use SHA-256; optional manifest signatures use HMAC-SHA256. Keep encryption and manifest keys separate from backup archives.

Backup archives intentionally exclude `.cdbm` files, target-side `remote_access_*.json` state, `connections.json`, `conn_secrets.json`, the database `.secrets_master.key`, backup encryption/manifest key files, runtime PID files, log files, and nested backup archives. External connections therefore need to be re-established after restoring a database backup. This exclusion reduces accidental replication of bearer credentials and master keys but means a backup alone is not a complete cross-host restoration package.

API configuration files, the encrypted database API-key registry, webhook definitions, and encrypted webhook signing secrets may be retained in backups. The matching database master key must be stored separately if those encrypted values need to be restored on another host. In-place restoration preserves the current master key before rebuilding the database directory.

Imports validate file size, row count, dataset structure, table names, column names, and cell values before writing. Import appends records to existing tables rather than overwriting them. Exports omit API credentials, local secret stores, master keys, and runtime files, but exported application data can still be sensitive and must be protected.

## Audit Events and Logs

The webhook event catalogue includes success and failure events for supported database, table, column, index, record, data-transfer, backup, API, webhook, connection, addon, and system operations. Event filters can be controlled through `webhook_events`. API authentication failures, rate limits, remote handshake outcomes, and remote command outcomes are also recorded where the corresponding paths execute.

`webhooks.log` records webhook delivery attempts and local delivery-audit outcomes. It is not an immutable audit log: users with write access to the database directory can modify or delete it. Export or forward logs to a separately controlled system if tamper-resistant retention is required.

## Known Security Limitations

- AES-256-CBC with PBKDF2 encrypts selected secret files but does not provide authenticated encryption or protect all database data.
- Loss of `.secrets_master.key` makes the corresponding encrypted local secrets unrecoverable unless the original key is restored from an independent copy.
- Addon code runs with the privileges of the Custom DB Manager operating-system account; addon permission declarations are not a sandbox.
- `ast.parse()` verifies syntax and entrypoint structure only; it is not static analysis or a malware detector.
- Addon package checksums are not publisher signatures and do not establish trust in the package author.
- Addon AES-256-CBC/PBKDF2 encryption does not provide authenticated encryption. Loss of `db_manage/addons/.addon_secrets_master.key` makes encrypted addon credentials unrecoverable without a separate copy.
- Addon package files, configuration, encrypted secrets, and their master key are outside database-specific backups and exports.
- The master key is excluded from application backups and exports by design; key escrow is an operator responsibility.
- A stolen `.cdbm` file is a bearer credential until the target revokes or rotates it.
- The HMAC-SHA512 field is keyed with the secret included in the artifact; it provides integrity consistency, not a third-party-verifiable digital signature.
- The automatically generated self-signed HTTPS certificate is not a production trust configuration.
- `api_request --insecure` can disable TLS verification when explicitly requested; avoid it for security-sensitive traffic.
- The lifecycle updater validates the latest release tag, version, Bash syntax, and embedded Python payload over HTTPS but does not verify a publisher-signed release artifact.
- Webhook egress destinations are operator-controlled and are not protected by a comprehensive network egress/SSRF policy.
- Local audit logs are writable by the application account and are not tamper-proof.
- Automatic repair does not replace database backups, integrity verification, or a disaster-recovery plan.
- The application does not implement database replication, high availability, a complete RBAC identity system, or SQL-grade transactional semantics.
- This release has not been independently penetration-tested or certified as a secure database server.

## Operational Security Checklist

- [ ] Run under a dedicated, unprivileged OS account.
- [ ] Restrict access to `db_manage/` and every database `secrets/` directory.
- [ ] Keep API keys, webhook secrets, `.cdbm` files, backup keys, and database master keys out of source control.
- [ ] Keep an independent protected copy of each `.secrets_master.key` required for disaster recovery.
- [ ] Use a trusted TLS certificate before enabling remote access across hosts.
- [ ] Keep `RemoteAccess=false` unless a remote source database requires it.
- [ ] Distribute each `.cdbm` file only to its intended source database and revoke it when no longer needed.
- [ ] Restrict API and webhook network access with host and network firewalls.
- [ ] Enable backup integrity verification and encryption where appropriate.
- [ ] Test in-place restore and cross-host key-restoration procedures.
- [ ] Review webhook subscriptions and local delivery logs periodically.
- [ ] Keep the installed executable and system PATH permissions restricted to trusted administrators.

---

**Policy version:** `1.0.5`  
**Last reviewed:** `2026-12-05`  
**Release source:** [Custom DB Manager v1.0.5](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/releases/tag/v1.0.5)
