# Security Policy — Custom DB Manager

**Application version:** `1.0.3`  
**Release directory:** `releases/v1.0.3/`  
**Primary source file:** `customdb.sh`  
**Architecture:** Single-file Bash application with embedded Python service layer  
**Review scope:** Local storage, CLI input/history, HTTP API, webhooks, backups, `.cdbm` remote authorization, and external-connection execution

---

## Supported Versions

Security fixes are intended for the current supported release. Users should update to the latest published release after reviewing the release notes and backing up their database directory.

| Version | Security support |
|---|---|
| `1.0.3` | Current release |
| `1.0.2` and earlier | Upgrade recommended; no new fixes guaranteed |

## Reporting a Vulnerability

Do not disclose an unpatched vulnerability in a public issue or discussion. Use the repository's private vulnerability-reporting facility when available, or contact the maintainers through a private channel linked from the project repository.

A useful report includes the affected release, operating system, reproduction steps, expected and actual behavior, impact assessment, and relevant sanitized logs. Do not attach live API keys, webhook signing secrets, `.cdbm` files, backup encryption keys, database dumps, or personal data.

The project maintainers should acknowledge a report, validate the behavior, determine severity, and coordinate a fix and disclosure timeline. No fixed response SLA is promised by this policy.

## Security Model and Scope

Custom DB Manager is a local-first file-based database utility. Its security depends on the operating-system account, filesystem permissions, process isolation, configured API exposure, TLS trust, and protection of the working directory.

The application is intended for trusted local administration and constrained service-to-service operations. It is not a hardened multi-tenant database server, a hosted identity provider, an encrypted secret vault, or a general-purpose remote execution platform.

The following boundaries are important:

- Databases and configuration files are local filesystem objects owned by the account running the program.
- Database-local secrets are separated between databases, but they are not encrypted at rest by the application.
- Public API access is disabled until configured. Public API command permissions are individually configurable and default to restrictive values.
- CDBM remote access is disabled by default and requires HTTPS plus a separate authorization artifact.
- Remote commands are checked against an allow-list and a permission scope on the target before an isolated child process is started.
- Webhook destinations are user-configured outbound HTTP(S) endpoints. Their network reachability and trustworthiness remain an operator responsibility.

## Filesystem Protection

The application stores database data under `db_manage/database/<database>/`. Sensitive material is stored under each database's `secrets/` directory. The program applies restrictive permissions to secret files and the secrets directory where supported (normally `0600` for files and `0700` for the directory).

Operators should:

- Run the application as a dedicated, unprivileged operating-system account.
- Restrict access to the whole `db_manage/` tree, not only individual key files.
- Protect backups, exports, `.cli_history`, API configuration, webhook logs, and process metadata according to the sensitivity of the data they contain.
- Avoid placing the working directory in a world-readable web root, shared folder, or source-code repository.
- Use a stable working directory and avoid running separate installations against the same writable data root unless the shared access model is understood.

File permissions do not protect secrets from another process running as the same operating-system user or from an administrator with filesystem access.

## CLI Input, History, and Secrets

The Readline history handler excludes blank input and command lines containing unregistered top-level command names. ANSI prompt sequences are marked as non-printing for Readline, and bracketed paste is enabled to improve terminal editing behavior.

The history filter is not a complete semantic validator for every argument. A syntactically registered command can still be recorded even if its arguments are invalid. Do not type raw credentials into ordinary command arguments if they should not be retained in terminal history or shell process metadata.

API key values are hidden by `api_key list`, which displays key identifiers and partial SHA-256 fingerprints. `api_setup` and `api_edit` read their API keys through masked input. `webhook_secret add`, `webhook_setup`, and `conn_secret add` also use masked input for secret values.

Masking protects the terminal display only. It does not imply encryption at rest. API keys, webhook secrets, and connection secret values are stored in local configuration files with restrictive filesystem permissions. The `api_key add <key>` command still accepts a value as a command argument; avoid using that form in shared terminals or automation logs.

## HTTP API Security

Each database has independent `public` and `secret` API configuration. API setup requires two different non-empty secret keys. Query-string key authentication is disabled by default. Prefer the authorization header, restrict network exposure with a firewall, and enable only the public API permissions required by the workload.

The `public` API can be configured as read-only. Public permissions are separate from the CDBM remote-access policy. API keys alone do not authorize `/_remote/handshake` or `/_remote/execute`.

The default HTTPS certificate generated on first start is self-signed and should be treated as a local-development certificate. For connections between hosts, install a certificate trusted by the client operating system's CA store and ensure the certificate subject alternative name matches the endpoint hostname or IP address. Do not disable TLS certificate verification.

The `api_request` CLI helper currently uses `curl` with certificate verification disabled (`-k`) for its built-in local API convenience path. It should not be used as a model for external security-sensitive API clients. External CDBM connections use Python's default TLS certificate validation and do not disable verification.

## HTTP Connection Management

The `conn_*` HTTP endpoints are restricted to the authenticated `secret` API. Public API permission entries for connection management default to `false`. Connection secret creation accepts the value only in a POST JSON body field and never as a URL/query parameter.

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

Webhook configuration supports a bounded retry count and timeout. Delivery errors and response status are written to `webhooks.log` with the operating system's local timezone offset. The event payload timestamp is UTC.

Delivery outcomes are included in the local log as `audit_event` values (`webhook.delivery_succeeded` and `webhook.delivery_failed`). They are intentionally not sent through webhook fan-out, because doing so could create an unbounded recursive delivery loop.

Webhook URLs are outbound network destinations. Only configure endpoints that are trusted and reachable by the server, and apply network egress restrictions appropriate to the deployment. The program does not provide a complete network-layer SSRF defense for arbitrary operator-configured destinations.

Webhook signing secrets are stored as local configuration values and are not encrypted at rest. The masked prompt prevents casual terminal disclosure but does not replace filesystem access controls.

## API and Connection Secret Storage

API keys are kept in the database's local key/configuration files. Webhook secrets and connection secret entries are stored in their respective JSON files under `secrets/`. The remote CDBM authorization artifact is also a credential and is stored with restrictive permissions.

The application does not provide general-purpose encryption-at-rest for these local secrets. Use filesystem encryption, protected disks, restricted backups, and operating-system account controls where required by the deployment's risk profile.

The connection secret registry (`conn_secrets.json`) is a local protected store for connection-related secret values. It is not the CDBM token store and does not replace CDBM validation or HTTPS authentication.

## Backup, Import, and Export

Backups may be compressed and can optionally use OpenSSL AES-256-CBC with PBKDF2. Integrity manifests use SHA-256; optional manifest signatures use HMAC-SHA256. Keep encryption and manifest keys separate from backup archives.

Backup archives intentionally exclude `.cdbm` files, target-side `remote_access_*.json` state, `connections.json`, `conn_secrets.json`, backup encryption/manifest key files, runtime PID files, log files, and nested backup archives. External connections therefore need to be re-established after restoring a database backup. This exclusion reduces accidental replication of CDBM bearer credentials but means a backup alone is not a complete restoration of connection configuration.

API configuration files and the per-database API key registry are retained in backups. Webhook definitions and HMAC signing secrets are also retained. Unless backup encryption is enabled, these values are stored in the archive without application-level encryption; protect archive access and enable encryption for sensitive deployments. Backup encryption and manifest keys are themselves excluded from the archive and must be managed separately.

Imports validate file size, row count, dataset structure, table names, column names, and cell values before writing. Import appends records to existing tables rather than overwriting them. Exports omit API credentials and runtime files, but exported application data can still be sensitive and must be protected.

## Audit Events and Logs

The webhook event catalogue includes success and failure events for supported database, table, column, index, record, data-transfer, backup, API, webhook, connection, and system operations. Event filters can be controlled through `webhook_events`. API authentication failures, rate limits, remote handshake outcomes, and remote command outcomes are also recorded where the corresponding paths execute.

`webhooks.log` records webhook delivery attempts and local delivery-audit outcomes. It is not an immutable audit log: users with write access to the database directory can modify or delete it. Export or forward logs to a separately controlled system if tamper-resistant retention is required.

## Known Security Limitations

- Secrets are protected by filesystem permissions but are not encrypted at rest by the application.
- A stolen `.cdbm` file is a bearer credential until the target revokes or rotates it.
- The HMAC-SHA512 field is keyed with the secret included in the artifact; it provides integrity consistency, not a third-party-verifiable digital signature.
- The automatically generated self-signed HTTPS certificate is not a production trust configuration.
- The built-in `api_request` helper currently disables TLS verification with `curl -k`; use a separately verified HTTP client for security-sensitive external checks.
- Webhook egress destinations are operator-controlled and are not protected by a comprehensive network egress/SSRF policy.
- Local audit logs are writable by the application account and are not tamper-proof.
- The application does not implement database replication, high availability, a complete RBAC identity system, or SQL-grade transactional semantics.
- This release has not been independently penetration-tested or certified as a secure database server.

## Operational Security Checklist

- [ ] Run under a dedicated, unprivileged OS account.
- [ ] Restrict access to `db_manage/` and every database `secrets/` directory.
- [ ] Keep API keys, webhook secrets, `.cdbm` files, and backup keys out of source control.
- [ ] Use a trusted TLS certificate before enabling remote access across hosts.
- [ ] Keep `RemoteAccess=false` unless a remote source database requires it.
- [ ] Distribute each `.cdbm` file only to its intended source database and revoke it when no longer needed.
- [ ] Restrict API and webhook network access with host and network firewalls.
- [ ] Enable backup integrity verification and encryption where appropriate.
- [ ] Test backup restoration and connection re-registration procedures.
- [ ] Review webhook subscriptions and local delivery logs periodically.

---

**Policy version:** `1.0.3`  
**Last reviewed:** `2026-12-04`  
**Release source:** [Custom DB Manager v1.0.3](https://github.com/afonsoinaciocarreira-cmd/custom-db-manager/releases/tag/v1.0.3)
