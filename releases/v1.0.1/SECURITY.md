# Security Policy — Custom DB Manager

**Security and deployment guidance**  
**Software version reviewed:** 1.0.1  
**Reviewed format:** single Bash file with embedded Python code  
**Release directory:** `realises/v1.0.1/`  
**Primary source file:** `customdb.sh`

This document describes security-relevant behaviour present in the v1.0.1 source and establishes operational recommendations. It is not an independent penetration test, cryptographic audit, certification, regulatory-compliance declaration, or guarantee that the software is free of vulnerabilities.

---

## 1. Purpose and Scope

Custom DB Manager is a local-first data manager with an interactive CLI, file-based storage, an optional HTTP API, backup automation, and data import/export routines. Its security depends on the operating-system host, storage permissions, API configuration, handling of backup keys, and the trustworthiness of imported files.

The main assets are:

- Database records, table schemas, metadata, and export files.
- API configuration and the two keys used by each API instance.
- Backup archives and their integrity/signature sidecars.
- Backup encryption and HMAC signing keys.
- Configuration files, command history, and process metadata.
- Availability and integrity of the database directory and managed services.

The software does not implement a distributed platform, full enterprise identity service, or isolation boundary between mutually untrusted local users.

## 2. Threat Model

### Relevant Threats

- An unauthorised local user reading or modifying the `db_manage` tree.
- An unauthorised remote client invoking API endpoints.
- Credentials exposed through URLs, shell history, logs, or process arguments.
- Excessive permissions enabled on the public API or misuse of the privileged secret API.
- Loss, corruption, replacement, or unauthorised disclosure of database and export files.
- Loss of keys required to decrypt or validate backup archives.
- Malformed, oversized, hostile, or resource-intensive import files.
- SQL statements or database files supplied by an untrusted source.
- Concurrent writes, unexpected shutdown, or filesystem behaviour that does not meet the assumptions of the storage engine.
- Running an unverified script or a modified release artifact.

### Outside the Scope of Automatic Protection

The application does not, by itself, protect against a compromised operating-system account, malicious root access, host malware, physical theft, insecure backups copied outside the protected directory, interception over HTTP, host unavailability, simultaneous failure of multiple storage devices, or abuse by an authorised user with filesystem or administrative access.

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

---

## 4. Local File and Secret Protection

### Data Locations

Database data is stored under `db_manage/database/<database>/`. API settings reside under `api/public` and `api/secret`; backup secrets and configuration files reside under `secrets`.

The application applies restrictive permissions to selected sensitive items, including:

- `secrets` directory: `0700`;
- API and secret configuration files: normally `0600`;
- command history: `0600` where supported by the code;
- generated JSON export files: `0600`;
- generated CSV package directories/files: restrictive owner-only modes where created by the exporter.

These modes do not replace correct ownership, parent-directory permissions, mount options, access control, or backup security. Check the effective permissions after copying files to another filesystem.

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

Version 1.0.1 introduces import support for JSON, JSON Lines/NDJSON, CSV, TSV, row-oriented XML, read-only SQLite databases, and restricted SQLite-compatible SQL data dumps.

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
- Cell values containing line breaks, carriage returns, or NUL characters are rejected by the existing storage model.
- Existing destination records are not deleted by import.
- Missing tables are created and additional columns are added to existing tables.
- Source IDs are retained only when importing to a new table and when every supplied ID is a unique positive integer. Otherwise, destination IDs are generated.
- Each table update uses the existing table lock and atomic generation publication.

A multi-table import is not a database-wide transaction. A failure during a later table write may occur after earlier tables have already been committed. Create and verify a backup before importing important datasets.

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

The export format is designed for interoperability, not confidentiality or authenticity. It does not currently produce a cryptographic signature or checksum sidecar. When transferring exports between systems:

- use a trusted transport channel;
- verify file ownership and permissions;
- calculate and compare a SHA-256 digest through an independent trusted process when integrity confirmation is required;
- do not treat a filename or JSON metadata field as proof of authenticity.

---

## 7. HTTP API Security

### Mandatory Authentication

All implemented API requests require two distinct keys. The recommended format is:

```http
Authorization: Bearer <key1>/<key2>
```

The compatibility query-string form `?key=<key1>/<key2>` is also accepted. The key pair is compared using `hmac.compare_digest`. Malformed Authorization headers are rejected rather than silently falling back to query credentials.

### Avoid Credentials in URLs

Prefer the Authorization header. Query values may be exposed through shell history, browser history, reverse-proxy logs, diagnostics, and client tooling. The server avoids logging the full request path/query, but it cannot control external logs.

### Public and Secret API Types

- **`public`:** applies the `permissions.cfg` permission matrix. Known permissions start as `false` and must be explicitly enabled.
- **`secret`:** bypasses the permission matrix after successful two-key authentication. Treat it as a privileged administrative interface.

Recommended policy:

- keep the secret API on `localhost` whenever possible;
- do not expose the secret API directly to the Internet;
- enable only the public permissions required by each integration;
- use separate keys per database and integration;
- restrict access using host firewalls and network controls;
- review permissions whenever an integration changes.

A permission key does not automatically create an HTTP endpoint that is not implemented by the API.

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

The public API applies an in-memory limit of 10 requests per IP within 5 seconds. POST and PUT bodies are limited to 2 MiB. This is a basic per-process control; it is not a WAF, global quota, abuse-monitoring system, or denial-of-service protection. The secret API does not use the same per-IP rate limit.

---

## 8. Concurrency, Integrity, and Writes

The storage engine uses:

- `threading.RLock` for coordination within a process;
- `fcntl.flock` for coordination between processes on the same host;
- temporary files in the destination directory;
- `flush`/`fsync` where available;
- `os.replace` to publish files and manifests atomically;
- storage generations and manifests to identify the active table state.

These guarantees are limited:

- `flock` is advisory; every writer must follow the locking protocol.
- The intended scope is a same-host installation on a compatible filesystem.
- There is no distributed consensus or multi-host coordination.
- Atomic table publication does not create a transaction spanning multiple tables.
- There is no WAL-based point-in-time recovery mechanism.

Keep all processes accessing a database on the same host and through the same data tree.

---

## 9. Backup Protection

### Archive Contents

Backups archive the database directory and exclude the backup directory itself, PID files, logs, and the internal `backup_encryption.key` and `backup_manifest.key` secrets. API configuration and other database configuration files may be included. An unencrypted backup may therefore contain API credentials.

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

## 10. Process Management and Destructive Commands

API processes and backup workers are identified through PID files and process metadata, including a management token and process identity information. `system_process` lists managed processes; `system_process kill` accepts managed identifiers rather than arbitrary operating-system PIDs.

`system_terminate` is destructive: it stops managed processes, removes the `db_manage` directory tree, and recreates the base structure. Do not use it as a routine shutdown command or without a verified backup.

Other destructive commands include `drop_database`, `drop_table`, `delete_from`, `delete_record`, `backup_restore`, and `backup_delete`. Restrict access to these operations and require operational approval in shared environments.

Import is append-oriented, but it can create tables and columns and write substantial amounts of data. Export creates plain-text copies of the active database. Treat both commands as data-handling operations subject to the same access and retention policy as the original records.

---

## 11. Logging, History, and Sensitive Information

- Command history is stored per database in `.cli_history`, with a separate history for the no-database state.
- API logs avoid recording the full request path/query.
- Backup workers write separate log files; an optional terminal window displays those logs.
- `api_key list` prints registered keys and should only be used in a private terminal.
- Import/export success messages disclose paths, table names, and counts; do not share operational logs without reviewing them.
- Exported JSON and CSV files contain real application data and may be sensitive.

Do not include secrets in database names, backup names, automated shell scripts, public issue reports, or support logs.

---

## 12. Hardening Checklist

Before using an installation in a professional environment:

- [ ] Pin the exact script version and validate its provenance.
- [ ] Record the SHA-256 hash of the approved executable.
- [ ] Run under a dedicated, unprivileged system account.
- [ ] Restrict permissions on the script, `db_manage`, secrets, and API configuration files.
- [ ] Keep the API bound to `localhost` unless remote access is necessary.
- [ ] If remote access is required, apply firewall controls and trusted TLS.
- [ ] Prefer Authorization headers and avoid credentials in URLs.
- [ ] Use two strong, distinct API keys per API configuration.
- [ ] Keep the secret API off public networks.
- [ ] Review the public permission matrix.
- [ ] Enable backup encryption, integrity checks, and HMAC signing according to policy.
- [ ] Preserve encryption and signing keys in an independent secure location.
- [ ] Use a genuinely independent backup destination and test unmounted-disk failure behaviour.
- [ ] Test restore procedures.
- [ ] Back up the destination database before importing critical files.
- [ ] Validate imported table names, columns, record counts, and sample values.
- [ ] Treat imported SQL, SQLite, XML, JSON, and CSV files as untrusted input.
- [ ] Keep Python, OpenSSL, and the operating system updated.
- [ ] Do not assume multi-host support or high availability.

---

## 13. Incident Response

### Suspected API Key Exposure

1. Identify the affected database and API type.
2. Generate new distinct keys and update the API configuration with `api_edit`.
3. Restart and validate the affected API.
4. Update authorised clients and revoke the old key when no longer used.
5. Review listening addresses, public permissions, firewall rules, and available logs.
6. Preserve relevant evidence without publishing secret values.

### Suspected Export Disclosure

1. Identify which files and destinations were exposed.
2. Restrict or remove unauthorised access to the files and storage location.
3. Determine whether the export contains personal, commercial, or regulated information.
4. Follow the organisation's breach-response and notification procedures.
5. Generate a fresh export only after access controls have been corrected.

### Suspected Malicious or Corrupt Import

1. Stop further imports into the affected database.
2. Preserve the source file and relevant CLI logs in a restricted location.
3. Identify which tables completed successfully; multi-table imports are not globally transactional.
4. Restore from a known-good backup in an isolated environment where appropriate.
5. Validate record counts, schema, IDs, and representative values before returning to service.
6. Do not reprocess the same source until its format and origin have been reviewed.

---

## 14. Reporting a Vulnerability

For security-sensitive reports, use the repository's private vulnerability-reporting channel when available. Do not publish API keys, backup keys, production records, private exports, or exploit payloads in public issues.

Include the affected release, operating system, Python version, reproduction steps, expected behaviour, actual behaviour, and relevant logs with all secrets and personal data removed.

Repository: <https://github.com/afonsoinaciocarreira-cmd/custom-db-manager>

---

**Custom DB Manager v1.0.1 — Security depends on the host, configuration, file handling, and operational controls surrounding the application.**
