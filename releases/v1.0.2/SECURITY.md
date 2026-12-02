# Security Policy — Custom DB Manager

**Security and deployment guidance**  
**Software version reviewed:** 1.0.2  
**Reviewed format:** single Bash file with embedded Python code  
**Release directory:** `releases/v1.0.2/`  
**Primary source file:** `customdb.sh`

This document describes security-relevant behaviour present in the v1.0.2 source and establishes operational recommendations. It is not an independent penetration test, cryptographic audit, certification, regulatory-compliance declaration, or guarantee that the software is free of vulnerabilities.

---

## 1. Purpose and Scope

Custom DB Manager is a local-first data manager with an interactive CLI, file-based storage, an optional HTTP API, backup automation, data import/export, and asynchronous webhooks. Its security depends on the operating-system host, storage permissions, API configuration, handling of API and backup keys, webhook destinations, imported files, and the trustworthiness of connected systems.

The main assets are:

- Database records, table schemas, metadata, and export files.
- API configuration and the two keys used by each API instance.
- Backup archives and their integrity/signature sidecars.
- Backup encryption and HMAC signing keys.
- Webhook configuration, HMAC secrets, and delivery logs.
- Configuration files, command history, and process metadata.
- Availability and integrity of the database directory and managed services.

The software does not implement a distributed platform, full enterprise identity service, or isolation boundary between mutually untrusted local users.

## 2. Threat Model

### Relevant Threats

- An unauthorised local user reading or modifying the `db_manage` tree.
- An unauthorised remote client invoking API endpoints.
- Credentials exposed through URLs, shell history, logs, process arguments, or terminal output.
- Excessive permissions enabled on the public API or misuse of the privileged secret API.
- API clients attempting to access a database other than the one associated with the API process.
- Loss, corruption, replacement, or unauthorised disclosure of database and export files.
- Loss of keys required to decrypt or validate backup archives.
- Malformed, oversized, hostile, or resource-intensive import files.
- SQL statements or database files supplied by an untrusted source.
- Untrusted webhook URLs, server-side request forgery, intercepted webhook traffic, or replayed/duplicated notifications.
- Concurrent writes, unexpected shutdown, or filesystem behaviour that does not meet the assumptions of the storage engine.
- Running an unverified script or a modified release artifact.

### Outside the Scope of Automatic Protection

The application does not, by itself, protect against a compromised operating-system account, malicious root access, host malware, physical theft, insecure backups copied outside the protected directory, interception over plain HTTP, host unavailability, simultaneous failure of multiple storage devices, DNS manipulation, malicious webhook destinations, or abuse by an authorised user with filesystem or administrative access.

---

## 3. Operating System and Filesystem

Linux is the recommended operational target. The code uses Unix/Linux mechanisms including `fcntl.flock`, POSIX permissions, process signals, and information from `/proc`.

Use a local filesystem that correctly supports advisory locks, `fsync`, and atomic replacement. Do not assume that network filesystems, cloud-synchronised folders, removable volumes, or multi-host shared mounts provide equivalent semantics. The software does not provide distributed locking or multi-host write coordination.

### Least-Privilege Execution

- Run the CLI as a dedicated operating-system account.
- Do not run as `root` merely to bypass permission issues.
- Do not allow untrusted users to modify the executable, parent directories, or `db_manage`.
- Protect the working directory because `db_manage` is created relative to the current working directory.
- Keep all access to a database on the same host and within the same data tree.
- Use restrictive permissions for the executable and stored data.
- Restrict access to terminals and processes running the CLI, API servers, backup workers, and webhook workers.

---

## 4. Local File and Secret Protection

### Data Locations

Database data is stored under `db_manage/database/<database>/`. API settings reside under `api/public` and `api/secret`; backup and webhook secrets and configuration files reside under `secrets`.

The application applies restrictive permissions to selected sensitive items, including:

- `secrets` directory: `0700`;
- API and secret configuration files: normally `0600`;
- webhook JSON configuration and signing-secret files: `0600`;
- command history: `0600` where supported by the code;
- generated JSON export files: `0600`;
- generated CSV package directories/files: restrictive owner-only modes where created by the exporter.

These modes do not replace correct ownership, parent-directory permissions, mount options, access control, or backup security. Check the effective permissions after copying files to another filesystem.

### Webhook Signing Secrets

Webhook signing secrets are stored as values in the per-database `secrets/webhook_secrets.json` file. The application protects the file with restrictive permissions, but the values are not encrypted at rest by the webhook subsystem.

- Use unique, high-entropy secrets of at least 16 characters.
- Restrict local read access to the database's `secrets` directory.
- Do not put secret values in webhook URLs, event names, issue reports, or shared command examples.
- Normal webhook status/list output reports secret identifiers rather than the raw secret value.
- Rotate a secret if it may have been exposed. Update the webhook to use the replacement before removing an old secret.
- `webhook_secret add <secret>` places the secret in the CLI command text; the command may be retained in shell history or visible to users with sufficient local process/terminal access. Prefer a private terminal and protect history files.

### Exported Data Is Sensitive

An export contains logical table data and schema information. JSON and CSV are plain-text, unencrypted interchange formats. They do not contain the API secret keys, private backup encryption/signing keys, process state, or backup archives, but the records themselves may contain personal, commercial, or operational information.

- Store exports only in directories approved for the data classification.
- Restrict access to custom export destinations.
- Encrypt removable media or external storage when required by policy.
- Securely remove temporary or obsolete exports according to the organisation's retention policy.
- Do not commit production exports to public source control.

Exporting data does not encrypt it. File permissions are not a substitute for encryption at rest when the threat model requires it.

---

## 5. Import Security and Data Validation

Version 1.0.2 retains import support for JSON, JSON Lines/NDJSON, CSV, TSV, row-oriented XML, read-only SQLite databases, and restricted SQLite-compatible SQL data dumps. The new `--dry-run` mode validates the import source and reports a proposed table/record plan without writing database changes.

### File and Record Limits

The importer enforces:

- a 256 MiB maximum size for an individual import file;
- a total limit of 1,000,000 imported records per import operation;
- an 8 MiB maximum size for an individual SQL statement;
- an execution time limit for SQL processing in the in-memory SQLite parser.

These limits reduce exposure to accidental oversized inputs and some resource-exhaustion cases. They are not a complete denial-of-service defence. A directory can contain multiple files, and the total size of all files in that directory is not a strict aggregate byte limit in this release.

### Validation and Write Behaviour

- Imported table and column names are validated before they are used in the Custom DB Manager data tree.
- Path traversal entries in the generated CSV package manifest are rejected.
- Unsupported formats and malformed records are rejected with an error message.
- Cell values may contain newline (`\n`) and carriage-return (`\r`) characters; NUL characters are rejected.
- JSONL serialization escapes embedded line breaks so that each stored record remains one JSONL line.
- Existing destination records are not deleted by import.
- Missing tables are created and additional columns are added to existing tables.
- Source IDs are retained only when importing to a new table and when every supplied ID is a unique positive integer. Otherwise, destination IDs are generated.
- Each table update uses the existing table lock and atomic generation publication.
- `--dry-run` does not reserve IDs, add columns, create tables, or write records.

A multi-table import is not a database-wide transaction. A failure during a later table write may occur after earlier tables have already been committed. A dry-run is a validation snapshot, not a lock or guarantee that the data will remain unchanged before the actual import. Create and verify a backup before importing important datasets.

### SQL Import Restrictions

The `.sql` importer is intentionally not a general SQL execution facility. It processes an isolated in-memory SQLite database and permits only the supported table-creation and data-insertion statement families, together with limited transaction wrappers and harmless SQLite dump metadata. Index creation statements are ignored. Arbitrary SQL commands such as `DROP`, `ALTER`, `ATTACH`, `DETACH`, `PRAGMA` outside the explicitly recognised settings, extension loading, and other DDL/DML are not accepted.

SQL files from MySQL, PostgreSQL, SQL Server, Oracle, or other products are not guaranteed to be compatible. Export those sources to CSV or JSON using the source database's own export tooling. Do not assume that a proprietary database backup can be safely interpreted as a generic interchange file.

### SQLite File Import

Existing SQLite files are opened in read-only mode. The importer enumerates user tables and reads their columns and rows; it does not modify the source file. SQLite parsing still processes a file supplied by the user, so treat untrusted database files as untrusted input and keep the runtime libraries patched.

### XML and Structured Input

XML is interpreted as simple row-oriented records. It is not a general XML database migration engine. Validate the source structure before import and avoid processing files from untrusted origins on a privileged host.

### Data Type and Schema Boundaries

Custom DB Manager stores cells as text. Import does not recreate the source database's exact numeric/date/binary types, indexes, triggers, stored procedures, views, generated columns, constraints, permissions, or foreign-key enforcement. Nested JSON values are represented as compact JSON text; SQLite BLOB values are represented as Base64-prefixed text. Review the resulting schema and records before using the imported data operationally.

---

## 6. Export Integrity and Confidentiality

The JSON exporter writes a standard UTF-8 interchange file named `<database>.json`. The CSV exporter creates a directory named after the database containing per-table CSV files and a manifest. The CSV package is staged before the destination is replaced.

The exports contain data, ordered column names, and basic interchange metadata. They do not include API credentials, private backup keys, runtime PID metadata, or backup archives.

The exports are designed for interoperability, not confidentiality or authenticity. They do not currently produce a cryptographic signature or checksum sidecar. When transferring exports between systems:

- use a trusted transport channel;
- verify file ownership and permissions;
- calculate and compare a SHA-256 digest through an independent trusted process when integrity confirmation is required;
- do not treat a filename or JSON metadata field as proof of authenticity.

---

## 7. HTTP API Security

### Mandatory Authentication

All authenticated API endpoints require two distinct keys. The recommended format is:

```http
Authorization: Bearer <key1>/<key2>
```

The compatibility query-string form `?key=<key1>/<key2>` is disabled by default. It is accepted only when `AllowQueryKey=true` is explicitly configured. The key pair is compared using `hmac.compare_digest`. A supplied but malformed Authorization header is rejected rather than silently falling back to query credentials.

### Avoid Credentials in URLs

Keep `AllowQueryKey=false` and prefer the Authorization header. Query values may be exposed through shell history, browser history, reverse-proxy logs, diagnostics, and client tooling. The server avoids logging the full request path/query, but it cannot control external logs.

### Public Health Endpoint

`/health` does not require authentication. It returns only:

- `status`;
- `uptime_seconds`;
- `version`.

It does not include database names, table names, record values, API keys, webhook configuration, or other database metadata. Do not extend public health responses with sensitive state without reviewing the threat model.

### Public and Secret API Types

- **`public`:** applies the `permissions.cfg` permission matrix. Known permissions start as `false` and must be explicitly enabled. `ReadOnly=true` blocks write operations through this API even if a write permission is enabled.
- **`secret`:** bypasses the permission matrix after successful two-key authentication. It is a privileged administrative interface. Public read-only mode does not restrict the secret API.

Recommended policy:

- keep the secret API on `localhost` whenever possible;
- do not expose the secret API directly to the Internet;
- enable only the public permissions required by each integration;
- use separate keys per database and integration;
- restrict access using host firewalls and network controls;
- review permissions whenever an integration changes;
- enable public read-only mode when the integration only needs to query data.

A permission key does not automatically create an HTTP endpoint that is not implemented by the API.

### Active-Database Isolation

Each API process is bound to the database for which it was configured. API endpoints do not expose `use`, `create_database`, `drop_database`, `rename_database`, or `show_databases`. They also reject `system_terminate` and `api_request` forwarding.

`describe` and `dump_db` API routes ignore database names supplied in the URL or request arguments and operate only on the API's own database. The API `system_process` endpoint is restricted to that database's managed processes; it cannot enumerate or terminate processes belonging to other databases. These API restrictions do not remove database administration commands from the interactive CLI.

### Listening Address and Network Exposure

The setup assistant defaults to `localhost`. Configure another address only when remote access is required and protected. Do not bind to `0.0.0.0` or a public interface without understanding the exposure and applying appropriate firewall restrictions.

### TLS / HTTPS

The API supports HTTP and HTTPS. When configured for HTTPS, OpenSSL can generate a self-signed certificate for local use. A self-signed certificate does not establish public trust.

For remote professional use:

- prefer a certificate issued by a trusted certificate authority;
- validate certificate name, chain, validity, and renewal;
- protect private-key files;
- do not disable certificate validation to bypass warnings;
- consider a correctly configured reverse proxy for TLS termination.

HTTPS support does not constitute a complete enterprise TLS configuration or independent cryptographic audit.

### Rate Limiting and Request Size

The public API applies an in-memory limit of 10 requests per IP within 5 seconds. POST and PUT bodies are limited to 2 MiB. This is a basic per-process control; it is not a WAF, global quota, abuse-monitoring system, or denial-of-service protection. The secret API does not use the same per-IP rate limit. The unauthenticated `/health` endpoint is intentionally lightweight.

---

## 8. Webhook Security

### Outbound Destination Trust

Webhook URLs are configured by the database operator and are contacted by the host running Custom DB Manager. An attacker who can create or modify webhook registrations may cause the application to make outbound HTTP requests to destinations reachable by the host. This creates a server-side request forgery (SSRF) and data-exfiltration risk.

- Register only destinations approved by the operator.
- Do not accept webhook URL settings from untrusted users or records.
- Prefer HTTPS with normal certificate validation.
- Restrict outbound network access at the host or network boundary where appropriate.
- Do not assume that the application blocks loopback, private, link-local, metadata-service, or internal network addresses.
- Avoid including personal or confidential values in event data unless the destination is authorised to receive them.

The webhook implementation does not provide a general outbound destination allowlist or DNS-rebinding defence.

### Payload Authentication and Transport

When a webhook is assigned a registered signing secret, each delivery includes `X-CustomDB-Signature: sha256=<hex-digest>`. The digest is HMAC-SHA256 over the exact UTF-8 JSON body. Receivers must verify the signature against the raw body bytes before parsing or trusting event fields, and should use a constant-time comparison.

HMAC authenticates integrity and possession of a shared secret; it does not encrypt the payload. Plain HTTP exposes event content and signatures to network interception. Use HTTPS for destinations beyond a trusted local network.

The application adds a delivery identifier in `X-CustomDB-Delivery`. Receivers should store processed IDs and implement idempotency because retries or ambiguous network failures can lead to duplicate delivery.

### Secret Storage and Rotation

Webhook secrets are stored in plaintext in `secrets/webhook_secrets.json`, protected by restrictive file permissions. They are not encrypted at rest by the webhook subsystem. Use high-entropy values, restrict local file access, and rotate secrets after suspected disclosure. Secret values supplied as CLI arguments can also enter shell history and may be visible to privileged local process inspection.

### Retries, Logs, and Delivery Guarantees

Retries are bounded from 0 to 3 additional attempts. HTTP 5xx responses and connection/timeouts are retryable; ordinary HTTP 4xx responses stop retrying. Each attempt uses the configured timeout (1–30 seconds).

Delivery runs asynchronously in a separate process. `webhooks.log` records the final HTTP status code, latency, error text, timestamp, webhook name, event, and delivery ID. The log is useful for operational inspection but is not a durable queue or guaranteed-delivery mechanism. There is no automatic dead-letter queue, long-term retention policy, or receiver-side deduplication. Protect the log because event names, destination identifiers, and error messages may reveal operational details.

---

## 9. Storage Consistency and Concurrent Access

The storage engine uses thread-level reentrant locks and `flock` lock files, then publishes completed table generations through manifest replacement. These mechanisms reduce partial table writes and coordinate cooperating processes on the same host.

Important boundaries:

- `flock` is advisory; every writer must follow the locking protocol.
- The intended scope is a same-host installation on a compatible filesystem.
- There is no distributed consensus or multi-host coordination.
- Atomic table publication does not create a transaction spanning multiple tables.
- There is no WAL-based point-in-time recovery mechanism.

Keep all processes accessing a database on the same host and through the same data tree.

---

## 10. Backup Protection

### Archive Contents

Backups archive the database directory and exclude the backup directory itself, PID files, logs, and the internal `backup_encryption.key` and `backup_manifest.key` secrets. API configuration and other database configuration files may be included. An unencrypted backup may therefore contain API credentials and webhook configuration. Review archive handling and access as carefully as the live database.

### Encryption

When `encrypt_backups=true`, the application uses OpenSSL with AES-256-CBC, salt, and PBKDF2. The generated key is stored in `secrets/backup_encryption.key` and excluded from the archive.

**Critical:** the encryption key is not recoverable from the archive. Keep an independent protected copy. If the primary disk fails and the only key copy was on that disk, encrypted backups may be unrecoverable.

CBC encryption does not independently authenticate archive contents. Enable SHA-256 verification and HMAC signing when required, and preserve the HMAC key independently.

### Verification and Signing

- `verify_integrity=true` writes a `.sha256` sidecar and validates it during restore.
- `sign_manifest=true` writes a `.sig` sidecar using HMAC-SHA256 over the archive digest.

HMAC is a symmetric authentication mechanism. It is not an asymmetric digital signature and does not provide non-repudiation.

### Secondary Storage and Retention

`backup_storage_path` requires an existing, mounted, writable absolute directory on a filesystem different from the primary `db_manage` filesystem. The program stores backups under `<backup_storage_path>/<database>/` and fails when the configured destination is unavailable or unsuitable.

Retention settings such as `auto_cleanup`, `max_backups`, `keep_daily`, and `keep_weekly` can remove older backups. Configure them deliberately and test restore procedures regularly.

---

## 11. Process Management and Destructive Commands

API processes, backup workers, and webhook delivery workers are created as application-managed processes. API and backup process identity uses PID files and management metadata, including a token and process identity information. `system_process` lists managed processes; CLI `system_process kill` accepts managed identifiers rather than arbitrary operating-system PIDs. The HTTP API form of `system_process` is restricted to processes belonging to the API's own database.

`system_terminate` is destructive: it stops managed processes, removes the `db_manage` directory tree, and recreates the base structure. Do not use it as a routine shutdown command or without a verified backup.

Other destructive commands include `drop_database`, `drop_table`, `delete_from`, `delete_record`, `backup_restore`, and `backup_delete`. Restrict access to these operations and require operational approval in shared environments.

Import is append-oriented, but it can create tables and columns and write substantial amounts of data. Export creates plain-text copies of the active database. Treat both commands as data-handling operations subject to the same access and retention policy as the original records.

---

## 12. Logging, History, and Sensitive Information

- Command history is stored per database in `.cli_history`, with a separate history for the no-database state.
- API logs avoid recording the full request path/query.
- Backup workers write separate log files; an optional terminal window displays those logs.
- Webhook delivery history is appended to the per-database `webhooks.log` file.
- `api_key list` prints registered keys and should only be used in a private terminal.
- Webhook secret values are hidden from ordinary list/status output but are passed as CLI arguments when adding them; protect the terminal and history.
- Import/export success messages disclose paths, table names, and counts; do not share operational logs without reviewing them.
- Exported JSON and CSV files contain real application data.
- Webhook payloads and error messages may include operational details; review destination permissions and log access.

Do not include secrets in database names, backup names, automated shell scripts, public issue reports, or support logs.

---

## 13. Deployment Checklist

Before using the application with important data or remote integrations:

- [ ] Run under a dedicated, unprivileged operating-system account.
- [ ] Restrict access to the executable, working directory, and `db_manage` tree.
- [ ] Keep the secret API bound to localhost or a restricted administrative network.
- [ ] Keep `AllowQueryKey=false` and use `Authorization: Bearer`.
- [ ] Enable only the required public API permissions.
- [ ] Enable `ReadOnly=true` for a public API that should not write.
- [ ] Use HTTPS for remote API and webhook connections.
- [ ] Confirm every webhook URL is trusted and approved for outbound access.
- [ ] Use high-entropy HMAC secrets and protect their local configuration file.
- [ ] Back up independently the encryption/signing keys needed for recovery.
- [ ] Test backup restore and monitor webhook delivery logs.
- [ ] Use import dry-run, then back up before applying critical imports.
- [ ] Make webhook receivers idempotent using `X-CustomDB-Delivery`.

---

## 14. Reporting a Security Issue

Do not publish API keys, webhook secrets, backup keys, production database exports, or unredacted logs in a public issue. Provide a concise description, affected version, reproduction steps that do not disclose real credentials or data, and relevant sanitized output through the repository's private security-reporting channel when available.

---

**Custom DB Manager v1.0.2**  
Single-file CLI automation, active-database-scoped API operations, and event-driven webhooks.
