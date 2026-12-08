# Contributing to Custom DB Manager

## Why This Document Is Not Included in Releases

`CONTRIBUTING.md` is a repository-maintained policy document. It is intentionally not treated as a release deliverable and must not be copied into, frozen within, or maintained as a separate versioned release asset.

The contribution rules may need to change as the source code, security requirements, review procedures, and project standards evolve. Keeping a separate copy in a release package could leave contributors relying on outdated instructions and create avoidable misinformation. The authoritative version is therefore the copy maintained in the repository's default branch. Always consult that version before preparing a fork or submitting a pull request.

GitHub-generated source archives may include tracked repository files automatically. This policy concerns separately packaged release assets and frozen copies of this document; it does not change GitHub's automatic source-archive behaviour.

---

## 1. Scope and Mandatory Compliance

These rules apply to every contributor, fork, branch, issue proposing a code change, and pull request intended for this repository.

Custom DB Manager is distributed as a single Bash `.sh` application with its Python implementation embedded in the same file. It provides a local file-based database manager, an optional per-database HTTP API, and backup and process-management functionality. Contributions must preserve the application's established architecture, operational behaviour, storage integrity, and security boundaries.

**Compliance is mandatory.** A pull request that does not satisfy the requirements in this document may be rejected without being merged. Depending on the seriousness of the issue, the contributor may also receive a formal warning or have future contributions restricted.

Submitting a pull request means that the contributor has read, understood, and followed these rules. Reviewers are not required to rewrite, repair, or complete a non-compliant submission on the contributor's behalf.

## 2. Project Architecture: Non-Negotiable Rules

### 2.1 Preserve the Single-File Distribution Model

- The deliverable remains `customdb.sh`.
- Bash is responsible for the interactive CLI, command routing, startup behaviour, and launching internal application processes.
- The Python implementation must remain embedded inside `customdb.sh`, between the exact markers `#__DBM_PYTHON_BEGIN__` and `#__DBM_PYTHON_END__`.
- Do not move application logic into separate `.py` files, split the application into a package, or require additional project source files at runtime unless the maintainers have explicitly approved an architectural change.
- Do not remove, rename, duplicate, or modify the embedded-Python markers. The Bash extraction mechanism and internal entry point depend on them.
- API servers and backup workers must continue to be launchable through the same application file and its internal entry point.
- Do not introduce a second executable entry point or an alternative installation layout without prior maintainer approval.

A proposed architectural change must explain why the existing single-file model cannot safely support the requirement, identify migration and distribution consequences, and receive approval before implementation.

### 2.2 Respect the Supported Runtime

- The current implementation is Linux-targeted and uses Linux/Unix process and filesystem facilities. Do not claim that a change provides Windows or macOS support unless that support is actually implemented and verified.
- Bash and Python 3 are required. Python 3.12 or later is the recommended validation environment, consistent with the project's current documentation.
- Core functionality must continue to use the Python standard library. Do not add third-party Python package requirements without explicit approval.
- Optional external programs must remain optional and limited to the feature that needs them. Do not make an optional utility a mandatory dependency for normal CLI or storage operations.
- Do not silently change startup requirements, execution permissions, working-directory assumptions, or the location and meaning of the `db_manage` data directory.

### 2.3 Preserve Existing CLI Behaviour

- Keep existing command names, argument order, quoting behaviour, exit behaviour, prompt, banner, and help output compatible unless a change is explicitly approved.
- Do not silently remove, rename, or repurpose an existing command or option.
- New commands must include argument validation, useful usage errors, and corresponding entries in the built-in `help` output and relevant documentation.
- User-facing output must remain clear, consistent, and suitable for terminal use. Preserve existing colour handling and avoid output that corrupts non-interactive use or piped command execution.
- Commands that modify or delete data must retain deliberate validation and confirmation behaviour. Never turn a destructive operation into an implicit or ambiguous action.

## 3. Code Quality and Implementation Standards

### 3.1 Bash Standards

- Use quoted variable expansions unless word splitting or glob expansion is explicitly required.
- Prefer `[[ ... ]]` for Bash conditional expressions and use explicit error handling for commands that can fail.
- Quote paths and user-controlled arguments. Never construct executable shell commands by concatenating untrusted input.
- Use arrays when passing multiple arguments to commands or subprocesses.
- Check command availability before relying on an external executable.
- Keep functions focused and avoid unnecessary global state.
- Preserve terminal-safe behaviour when standard input or output is not attached to a TTY.
- Do not suppress errors indiscriminately. Suppression is acceptable only where failure is intentionally non-fatal and the reason is clear.

### 3.2 Embedded Python Standards

- Follow the existing Python style: descriptive `snake_case` names, focused functions, type annotations where useful, and clear exception handling.
- Use `pathlib.Path` for filesystem paths and explicit UTF-8 encoding for text files.
- Use argument lists with `subprocess.Popen` or `subprocess.run`; do not introduce `shell=True` for user-controlled commands.
- Validate input at the boundary where it enters the application. Database names, table names, backup names, column names, API parameters, and filesystem paths must not enable path traversal, control-character injection, or unintended file access.
- Keep user data as data. Do not evaluate it as Python, Bash, or another executable language.
- Handle expected failures with specific exceptions and actionable messages. Avoid broad exception handling that hides corruption, permission errors, or failed security checks.
- Do not introduce unnecessary abstractions, duplicated implementations, dead code, debugging output, or unexplained magic values.
- Keep comments accurate. Update or remove comments when implementation details change.

### 3.3 Dependencies and Third-Party Code

- Do not add a dependency merely to replace functionality that can be handled safely by the existing standard library.
- Any proposed dependency must include its purpose, maintenance status, licence, security implications, installation impact, and reason it cannot be avoided.
- Do not commit copied third-party code, generated bundles, vendor directories, or binaries without prior approval and clear licence information.
- Never introduce telemetry, analytics, remote execution, hidden network communication, or external data collection without explicit maintainer approval and clear disclosure.

## 4. Data Storage, Consistency, and Compatibility

The storage engine is a critical part of this project. A change that appears to work in a simple demonstration may still corrupt existing databases or make recovery impossible.

Contributors must:

- Preserve the existing database and table directory conventions and per-database configuration boundaries.
- Preserve the reserved primary `id` column, positive unique record identifiers, and the established record insertion semantics.
- Preserve compatibility with existing storage generations, manifests, shards, indexes, and supported legacy storage formats.
- Treat the manifest and active storage generation as a consistency boundary. Do not publish partially written table state.
- Use the established atomic-write approach for persistent state changes. Do not replace atomic commits with direct writes that can leave truncated or partially updated files after a crash.
- Preserve thread and process coordination. Table operations must continue to respect the existing in-process locks and filesystem lock mechanism where applicable.
- Validate records and column values before writing them. Do not permit embedded line breaks, NUL characters, malformed identifiers, duplicate primary IDs, or invalid table structure to bypass validation.
- Preserve index correctness. Any change that affects inserts, updates, deletes, schema changes, or storage migration must account for index creation, maintenance, status, and rebuild behaviour.
- Make storage-format changes explicit. They require a documented migration path, backward-compatibility analysis, rollback considerations, and tests using data created by an earlier version.
- Never run destructive tests against a contributor's real database or an existing `db_manage` directory.

A pull request that changes persistence, migration, locking, identifiers, indexing, or recovery behaviour must include specific tests and a clear explanation of its impact on existing user data.

## 5. API, Authentication, and Permissions

The HTTP API is a security-sensitive component. Convenience must never take precedence over authentication or authorisation.

- Preserve the distinction between the `public` and `secret` API types.
- Preserve the requirement for two different API keys. Do not weaken the key comparison, permit identical keys, or create an authentication bypass.
- Preserve the supported `Authorization: Bearer` authentication mechanism and the existing compatibility behaviour for the `?key=` parameter unless a security-reviewed change explicitly replaces it.
- Do not expose credentials in normal output, logs, exception messages, URLs, test fixtures, screenshots, or committed files.
- Preserve public API permission checks and request-rate controls. New endpoints must define and enforce their permission requirements.
- Preserve restrictions on administrative or otherwise prohibited operations. Do not expose database-wide administration through an endpoint without explicit approval and a documented threat assessment.
- Validate HTTP methods, paths, query parameters, request bodies, content lengths, and decoded input. Reject malformed or ambiguous authentication rather than silently accepting it.
- Return appropriate HTTP status codes and structured responses without disclosing secrets, filesystem paths, internal process details, or sensitive configuration.
- Do not bind a service more broadly, change its default exposure, or weaken transport-security behaviour without explicit review.
- Include tests for authorised requests, missing credentials, invalid credentials, malformed credentials, insufficient permissions, prohibited endpoints, oversized bodies, and rate-limit behaviour whenever the relevant code is affected.

## 6. Secrets, Permissions, Backups, and Process Management

### 6.1 Secrets and File Permissions

- Never hard-code API keys, passwords, encryption keys, tokens, private keys, or real user data.
- Do not commit local configuration, secret files, certificates, private keys, database contents, backup archives, PID files, logs, or runtime state.
- Preserve restrictive permissions for secret-bearing files and directories. Do not broaden file permissions without a documented security justification.
- Avoid displaying secret values in CLI output. Any change to secret-management behaviour requires explicit security review.
- Use constant-time comparisons for secret material where the existing implementation does so; do not replace them with ordinary equality checks.

### 6.2 Backup and Restore

- Preserve backup isolation per database and the existing retention and scheduling behaviour.
- Preserve integrity verification and the supported optional compression, encryption, hashing, and signature features.
- Do not silently alter archive formats, encryption parameters, key handling, retention rules, or restore semantics.
- A restore operation must not report success until validation and the required replacement operations have completed successfully.
- Test backup creation, listing, verification, deletion, and restoration in an isolated test directory. Include failure cases where the change affects them.
- Never use real production or personal data in tests or examples.

### 6.3 Managed Processes

- Preserve the application's identity-aware process tracking and safe shutdown behaviour for API servers and backup workers.
- Do not replace managed-process checks with unsafe PID-only termination, broad `pkill`/`killall` calls, or process-group termination that could affect unrelated applications.
- Ensure startup failures, interrupted shutdowns, stale metadata, and worker cleanup are handled safely.
- Do not introduce background processes, persistent services, or automatic network listeners without documenting their purpose, lifecycle, permissions, and security impact.

## 7. Documentation, Interface, and Scope of Changes

Every behavioural change must be documented where users are expected to discover it.

- Update `README.md` when installation, requirements, commands, API behaviour, storage, backup behaviour, or known limitations change.
- Update the built-in CLI help whenever commands, arguments, or options change.
- Document new configuration keys, defaults, accepted values, and failure behaviour.
- Keep examples executable and use synthetic data only.
- Do not claim features, compatibility, security guarantees, performance, or test coverage that have not been implemented and verified.
- Keep each pull request focused. Do not combine unrelated refactoring, formatting changes, feature work, and bug fixes into one submission.
- Do not make unrelated changes to release version strings, branding, project metadata, or distribution instructions.
- Do not include generated files, editor state, local test data, temporary files, or unrelated formatting churn.

## 8. Fork and Pull Request Procedure

All contributions intended for this repository must be submitted through a fork and a pull request. Direct, unreviewed changes to the upstream default branch are not accepted as a contribution process.

### 8.1 Before Starting

1. Read this entire document and review the current `customdb.sh` from the default branch.
2. Check existing issues and pull requests to avoid duplicating work.
3. For substantial changes, open an issue or contact the maintainers first to discuss scope and compatibility.
4. Fork the repository and create a dedicated branch from the latest default branch.
5. Keep the branch limited to one coherent change.

Recommended branch prefixes:

- `feature/` — new functionality.
- `fix/` — bug fixes.
- `security/` — security-related corrections.
- `docs/` — documentation-only changes.
- `refactor/` — internal restructuring that preserves behaviour.

### 8.2 Commit Standards

- Use concise, descriptive commit messages written in English.
- Prefer an imperative summary that explains the change, such as `fix: validate backup archive names` or `docs: clarify API authentication requirements`.
- Do not include unrelated changes in a commit merely to reduce the number of commits.
- Do not rewrite or conceal relevant history when doing so would make the review harder.

### 8.3 Pull Request Requirements

Every pull request must:

- Target the repository's current default branch.
- Explain the problem, the reason for the proposed solution, and the exact behaviour being changed.
- Describe affected commands, storage components, API routes, configuration values, processes, and user-visible output.
- Identify any compatibility, migration, data-loss, performance, or security implications.
- List the tests actually performed, the environment used, and their results. Do not state that tests passed if they were not run.
- Include relevant test cases or a reproducible manual test procedure.
- Update the relevant documentation and built-in help output.
- Contain no secrets, real credentials, personal data, production database files, or unrelated generated content.
- Be complete, reproducible, and ready for review. Incomplete placeholders, unexplained workarounds, and requests for maintainers to finish the implementation are not acceptable.

### 8.4 Mandatory Submission Checklist

Before requesting review, verify every applicable item:

- [ ] The change follows the single-file Bash plus embedded-Python architecture.
- [ ] The embedded Python marker lines and internal launch mechanism remain intact.
- [ ] Existing CLI commands and documented behaviour remain compatible, or every approved breaking change is fully explained.
- [ ] Input validation, filesystem safety, and error handling are implemented.
- [ ] Storage integrity, locking, migration, and recovery have been considered where relevant.
- [ ] API authentication, permissions, and rate limits have been preserved where relevant.
- [ ] Secrets and local runtime data are not included.
- [ ] Tests were run in an isolated working directory and their results are reported accurately.
- [ ] README and built-in help updates have been made where required.
- [ ] The pull request is focused, readable, and contains no unrelated changes.
- [ ] The contributor has reviewed the final diff and can explain every changed line.

Reviewers may close a pull request that does not meet the mandatory requirements. Reopening or resubmitting it without correcting the identified issues does not count as a completed correction.

## 9. Testing Requirements

Contributors are responsible for testing their own changes before opening a pull request. A successful syntax check alone is not sufficient for a change that affects application behaviour.

At minimum, run the checks relevant to the modified code:

### 9.1 Bash Syntax

```bash
bash -n customdb.sh
```

### 9.2 Embedded Python Syntax

The Python block must be validated independently without changing the source file:

```bash
python3 - <<'PY'
from pathlib import Path

source = Path("customdb.sh").read_text(encoding="utf-8")
start_marker = "#__DBM_PYTHON_BEGIN__\n"
end_marker = "#__DBM_PYTHON_END__"
start = source.index(start_marker) + len(start_marker)
end = source.index(end_marker, start)
compile(source[start:end], "customdb.sh:embedded-python", "exec")
print("Embedded Python syntax: OK")
PY
```

### 9.3 Isolated Functional Testing

Run functional tests from a disposable working directory so that the application's `db_manage` directory and test databases cannot interfere with real data. A basic smoke test should cover the relevant sequence of database creation, selection, table creation, column operations, insert, query, update, delete, and clean exit.

When applicable, also test:

- Invalid database, table, column, and backup names.
- Quoted values, whitespace, empty values, and rejected control characters.
- Duplicate IDs, index enable/disable/rebuild, and storage migration.
- Interrupted writes and recovery from incomplete operations.
- Multiple CLI/API operations against the same table.
- API authentication, authorisation, prohibited routes, and rate limiting.
- Backup creation, integrity verification, encryption where enabled, and restore.
- API/worker startup, status reporting, shutdown, stale PID metadata, and cleanup.

Do not test destructive behaviour against a working personal or production installation. Do not submit a pull request that knowingly leaves failing tests, data corruption, security regressions, or unresolved runtime errors.

## 10. Review, Rejection, and Contributor Conduct

Every submission is evaluated by the project maintainers and the people responsible for the relevant technical area. Review may include code quality, architecture, correctness, compatibility, documentation, reproducibility, and security.

The following may result in rejection:

- Failure to follow any mandatory requirement in this document.
- Missing tests, misleading test reports, or behaviour that cannot be reproduced.
- Security weaknesses, exposed secrets, unsafe process handling, or unauthorised data access.
- Unapproved architectural changes or unnecessary runtime dependencies.
- Incomplete implementations, undocumented breaking changes, or avoidable compatibility regressions.
- Repeatedly resubmitting changes without addressing review feedback.
- Abusive conduct, deliberate misrepresentation, or attempts to bypass the review process.

Depending on the severity and context, a rejected submission may receive a formal warning. Contributors are expected to respond professionally, correct the identified issues, and communicate clearly with reviewers.

### Two Correction Opportunities

Support provides **two opportunities** for a contributor to correct mistakes or bring a non-compliant submission into line with the stated requirements. The reviewer or support team will identify the issues that need correction.

If the contributor continues to violate the requirements or fails to correct the issues after those two opportunities, the project may impose a **permanent project-level blacklist**. This may prevent the contributor from receiving further project support or having future contributions considered. The measure applies to participation in this project and its collaboration channels; it is not a claim about access to GitHub itself.

Serious security violations, malicious submissions, deliberate abuse, or attempts to compromise users or project infrastructure may be escalated immediately and do not have to receive two correction opportunities first.

## 11. Questions and Support Before Submission

If anything in these rules is unclear, do not guess and do not submit code based on an assumption. Contact the company's support team by email or through the official WhatsApp channel **before making the change or opening the pull request**. This is the expected way to clarify requirements and avoid violating a rule unintentionally.

Email: [afonso.inacio.carreira@gmail.com](mailto:afonso.inacio.carreira@gmail.com)  
WhatsApp: [Official Custom DB Manager community and support](https://chat.whatsapp.com/K3v44QEMqhXD37Yhtg0iQq)

When requesting guidance, describe the intended change, the affected part of the application, the tests you plan to run, and any uncertainty about the rules. Never send passwords, API keys, private keys, production records, or other confidential data to support channels.

## 12. Mandatory Security Review and Retention Period

Passing the initial pull request review does **not** mean that a contribution is approved for release or integration.

For security and operational reasons, submitted code must be tested before it can be accepted. A submission that passes the initial review will be placed in a mandatory **1–2 week review and retention period** for a more complete examination by the designated cybersecurity team. During this period, the team may inspect the implementation, reproduce tests, perform additional functional and security checks, request changes, or reject the submission if a risk is identified.

The retention period is a review window, not an automatic approval deadline. No contributor should assume that a change will be merged, released, or deployed merely because the period has elapsed. Final acceptance is subject to the maintainers' decision and completion of the required security review. Contributors must remain available to answer questions and provide corrections when requested.

This process is mandatory for all code contributions. It exists to protect the application, its users, stored data, and the integrity of the project.

---

<p align="center">
  <a href="https://chat.whatsapp.com/K3v44QEMqhXD37Yhtg0iQq">
    <img src="https://img.shields.io/badge/Official%20Support-WhatsApp-18181B?style=for-the-badge&logo=whatsapp&logoColor=white" alt="Official WhatsApp Support" />
  </a>
</p>

