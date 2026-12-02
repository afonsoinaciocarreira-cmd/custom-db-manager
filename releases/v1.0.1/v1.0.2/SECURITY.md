# Security Policy — Custom DB Manager v1.0.2

This document describes the security boundaries and operational controls of Custom DB Manager v1.0.2. It is not a third-party security audit or a guarantee that the application is suitable for every threat environment.

## Supported version

Security fixes should be developed against the latest maintained release. This policy document is written for **v1.0.2** in `releases/v1.0.2/`.

## Reporting a vulnerability

Please do not publish credentials, database files, API keys, webhook signing secrets, or an exploit that exposes another party's data in a public issue. Report suspected vulnerabilities privately to the repository maintainer through a verified private contact channel or the repository's private vulnerability-reporting feature, when available.

Include the affected release, operating system, reproduction steps, expected impact, and any relevant sanitized logs. Do not include production secrets or personal data. Allow the maintainer reasonable time to investigate and prepare a fix before public disclosure.

## Security boundaries

### Local process and filesystem boundary

- The database directory is created relative to the process working directory. Treat that directory and its parent as trusted application storage.
- Per-database configuration and secret files are created with restrictive permissions where supported. The secrets directory is intended to be owner-only; key/config files and webhook logs use owner read/write permissions.
- The application coordinates its own processes with lock files and process identity metadata. `system_process` is intended to manage application-owned processes, not arbitrary operating-system processes.
- A user who can modify the script, runtime files, process environment, or database directory with the same operating-system privileges as the application can generally control the application. Do not run it under an account shared with untrusted users.
- Do not edit JSONL shards, table manifests, index files, API configuration, webhook data, or secret files manually while the service is running.

### HTTP API authentication

All API routes except `GET /health` require a valid pair of distinct API keys. The preferred authentication mechanism is:

```http
Authorization: Bearer <key1>/<key2>
```

The `allow_query_key` setting defaults to `false`. Query-string credentials are accepted only after an operator explicitly enables `allow_query_key=true`. This option is discouraged because URLs can be retained in browser history, proxy/access logs, monitoring systems, and shell history.

A malformed or invalid Authorization header is rejected. It does not silently fall back to a query-string key. Rotate both keys after suspected exposure and review any systems that may have recorded the credentials.

### Public and secret API listeners

- The `public` listener uses an explicit permission matrix. Every permission defaults to `false`; an operator must enable each required operation.
- The `secret` listener bypasses the public permission matrix. It remains authenticated, but should be treated as a privileged administrative interface and bound to a trusted interface/network.
- `read_only=true` on the public listener denies HTTP write methods and operations treated as writes, including export and index-changing actions. It does not constrain the secret listener or local CLI commands.
- The public listener applies a per-client-IP rate limit of 10 requests in a rolling five-second window.
- HTTP request bodies are limited to 2,000,000 bytes.
- `GET /health` is intentionally unauthenticated and returns only `status`, `uptime_seconds`, and `version`. It does not return database names, table names, credentials, or configuration.

### Strict API database isolation

Each HTTP listener is configured for one database and all supported API operations act on that database only. API routes do not permit callers to create, drop, rename, enumerate, or switch databases. The following commands are explicitly prohibited through HTTP, including the generic `/command` endpoint:

- `create_database`
- `drop_database`
- `rename_database`
- `show_databases`
- `use`
- `system_terminate`

The generic `/command` endpoint accepts an allow-list of database-scoped operations only. `describe` and `dump_db` are restricted to the configured database. API process-management routes can inspect and stop only the supported managed services belonging to that same database; arbitrary PIDs and other databases' services are not accepted.

This boundary does not replace operating-system access controls. A process running with filesystem privileges over the entire installation can still access other databases outside the HTTP API.

### Transport security

The API supports HTTP and HTTPS. HTTP does not encrypt credentials or database records in transit. Use HTTPS for any traffic that crosses a host boundary or an untrusted network. The automatically generated local certificate is self-signed; replace it with a certificate issued and managed for the actual service hostname before relying on certificate validation in production.

Where appropriate, put the service behind a firewall or a carefully configured reverse proxy. Do not expose the privileged `secret` listener directly to the public Internet.

## Webhook security

### Destination trust and outbound requests

A webhook destination is an outbound HTTP(S) request initiated by the database host. Only register destinations that are controlled by or explicitly trusted by the operator. A maliciously configured destination can receive database event data and may be able to target internal network services. Restrict who can create or edit webhooks, and enforce outbound network policy at the host or network layer.

Webhook events may include record values and operational metadata. Treat delivery destinations and their logs as recipients of potentially sensitive database information.

### HMAC-SHA256 signing

A webhook may reference a registered signing secret. The sender computes HMAC-SHA256 over the exact compact UTF-8 request-body bytes and sends:

```http
X-CustomDB-Signature: sha256=<hex-digest>
```

The receiver must:

1. Read the raw request body bytes.
2. Recompute HMAC-SHA256 with the shared secret.
3. Compare the received digest using a constant-time comparison.
4. Only then parse or act on the JSON payload.

Use a cryptographically random secret of at least 32 bytes. The CLI currently enforces a minimum of 16 UTF-8 bytes; the larger recommendation is intended for production strength. Store the secret outside source control and restrict access to the database secrets directory. Rotate the secret when an endpoint or operator is no longer trusted.

`webhook_secret list` returns secret names, not values. A secret cannot be removed while it is referenced by a webhook.

### Delivery and retries

Webhook notifications are queued for detached delivery workers, except selected lifecycle/test operations that are delivered synchronously. The system retries HTTP 5xx and network/timeout failures up to the configured number of additional attempts. 4xx responses are not retried.

Delivery is best-effort. A host shutdown, process termination, storage failure, or destination outage can interrupt queued work. Consumers should be idempotent and use the unique delivery ID to detect duplicate deliveries. The webhook system is not a durable broker and does not promise exactly-once processing.

`secrets/webhooks.log` records timestamp, webhook, event, table, HTTP status, latency, error, and attempt. It does not store the webhook body or signing-secret value. Protect the log because event names, table names, destination response errors, and operational timings can still be sensitive.

### Command-line secret exposure

The CLI redacts API key and webhook secret add/remove commands in its persisted history. However, a secret supplied as a command-line argument (including through `--exec`) may briefly be visible in process arguments or shell/session history outside the application's own history file. Prefer an isolated trusted terminal, restrict host access, and avoid placing production secrets directly in automation command strings. Review the process-visibility model of the operating system and scheduler used.

## Import and export

- `import --dry-run` parses and validates a source and reports the planned tables, rows, and added columns without writing database changes.
- Dry-run validation does not make a subsequent normal import transactional. A runtime failure during a multi-table import may leave earlier tables imported.
- Import accepts LF/CR within cell values. NUL characters are rejected. The input parser enforces per-file and row-count limits.
- Treat import files, CSV/XML/JSON packages, SQLite inputs, and export destinations as untrusted until validated. The importer should be run with the least operating-system privileges needed to read the source and write the target database.
- API import paths are resolved on the API host, not on the client machine. Do not expose an import-enabled API to callers that should not be able to read arbitrary host files into the database.
- Export files may contain all table data. Restrict their destination directories and retention accordingly.

## Backup and recovery protection

Backups may contain database records and database configuration. Protect archives as sensitive data, even when stored outside the database directory.

When enabled, backup encryption uses OpenSSL AES-256-CBC with PBKDF2; integrity verification uses SHA-256 manifests; manifest signing uses HMAC. AES-CBC provides confidentiality but is not an authenticated-encryption mode. Enable manifest signing and protect the signing key separately when authenticity verification is required. A plain SHA-256 sidecar can detect accidental corruption, but an attacker able to replace both the archive and the sidecar may also replace the digest.

The encryption and manifest-signing key files are deliberately excluded from backup archives. Keep independent protected copies of those keys. Without the matching encryption key, an encrypted backup cannot be restored; without the signing key, a signed manifest cannot be verified.

**Database backups include the database's other secret/configuration files.** This includes the API key/configuration files and `webhook_secrets.json` with registered webhook HMAC secret values. The archive filter excludes the backup encryption and manifest-signing key files, process ID files, log files, and the backup folder itself; it does not exclude webhook signing secrets. Treat every backup as a credential-bearing artifact. Enable backup encryption, restrict archive access, and use secure offline storage. Keep the encryption and manifest-signing keys separately from the archives.

Use independent storage and test restore procedures. A secondary `backup_storage_path` must be an existing writable directory on a different filesystem from the primary `db_manage` directory. A backup on the same failed disk is not an adequate disaster-recovery copy.

## Destructive and administrative commands

The following operations require special care:

- `drop_database`, `drop_table`, `drop_column`, `delete_from`, and `delete_record` remove data.
- `backup_restore` replaces the current database contents.
- `api_delete` removes API listener configuration and stops its service.
- `system_process kill` terminates a managed service.
- `system_terminate` stops managed services and removes the entire `db_manage` directory.

Use a verified backup before destructive operations. `system_terminate` should be considered an installation wipe operation, not a routine shutdown command.

## Recommended deployment checklist

- [ ] Run the service under a dedicated, non-privileged operating-system account.
- [ ] Restrict the owner and permissions of `db_manage/` and its parent directory.
- [ ] Keep source, database storage, API keys, webhook secrets, and backup keys out of public repositories.
- [ ] Use HTTPS with a valid certificate for remote API traffic.
- [ ] Keep `allow_query_key=false`.
- [ ] Enable only necessary public API permissions and set `read_only=true` for read-only integrations.
- [ ] Bind the `secret` listener to a trusted interface and network.
- [ ] Restrict outbound access for webhook delivery and register only approved destinations.
- [ ] Use strong webhook HMAC secrets and verify signatures against the raw request body.
- [ ] Keep protected independent backups and verify restore procedures.
- [ ] Monitor API/webhook logs while avoiding the recording of credentials or record payloads in external logs.

## Scope and limitations

Custom DB Manager v1.0.2 is a single-file utility with embedded service code. Its protections are designed for a controlled local or trusted-network deployment; they do not constitute a hardened multi-tenant database service. It does not provide user accounts, per-record authorization, a durable message broker, or a full database transaction across multiple imported tables. Operators remain responsible for host security, network controls, key management, backup retention, and webhook destination trust.
