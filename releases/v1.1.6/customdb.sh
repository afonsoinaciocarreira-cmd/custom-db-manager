#!/usr/bin/env bash
# ============================================================================
# CUSTOM DB MANAGER CLI - Version 1.1.6 (single-file unified edition)
# Bash CLI + embedded Python service layer. No external .py module is required.
# ============================================================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
GRAY='\033[0;90m'
BOLD='\033[1m'
NC='\033[0m'
readonly APP_VERSION="1.1.6"

CURRENT_DB="none"
HOST=$(hostname 2>/dev/null || echo "localhost")
SCRIPT_FILE=$(readlink -f -- "${BASH_SOURCE[0]}" 2>/dev/null || printf '%s' "${BASH_SOURCE[0]}")
SCRIPT_DIR=$(cd -- "$(dirname -- "$SCRIPT_FILE")" 2>/dev/null && pwd -P)

_cdbm_project_root_file() {
    printf '%s.root' "$1"
}

_cdbm_resolve_project_root() {
    local root_file candidate
    root_file=$(_cdbm_project_root_file "$SCRIPT_FILE")
    if [ "$(basename -- "$SCRIPT_FILE")" = "cdbm" ]; then
        if [ -e "$root_file" ] || [ -L "$root_file" ]; then
            [ -f "$root_file" ] && [ ! -L "$root_file" ] || return 1
            IFS= read -r candidate < "$root_file" || return 1
            [[ "$candidate" = /* ]] && [ -d "$candidate" ] || return 1
            (cd -- "$candidate" && pwd -P)
        else
            candidate="${XDG_DATA_HOME:-$HOME/.local/share}/custom-db-manager"
            mkdir -p -- "$candidate" || return 1
            (cd -- "$candidate" && pwd -P)
        fi
    else
        [ -n "$SCRIPT_DIR" ] && [ -d "$SCRIPT_DIR" ] || return 1
        candidate="$SCRIPT_DIR"
        local level=0
        while [ "$level" -lt 5 ]; do
            if [ -e "$candidate/.git" ] || [ -d "$candidate/releases" ]; then
                (cd -- "$candidate" && pwd -P)
                return 0
            fi
            [ "$candidate" != "/" ] || break
            candidate=$(dirname -- "$candidate")
            ((level++))
        done
        (cd -- "$SCRIPT_DIR" && pwd -P)
    fi
}

_cdbm_store_project_root() {
    local target="$1" root="$2" root_file tmp
    root_file=$(_cdbm_project_root_file "$target")
    [ -d "$root" ] && [ ! -L "$root" ] || return 1
    root=$(cd -- "$root" && pwd -P) || return 1
    [ ! -L "$root_file" ] || return 1
    tmp=$(mktemp "${root_file}.tmp.XXXXXX") || return 1
    if ! printf '%s\n' "$root" > "$tmp" || ! chmod 0600 "$tmp" || ! mv -f -- "$tmp" "$root_file"; then
        rm -f -- "$tmp"
        return 1
    fi
}

CDBM_PROJECT_ROOT=$(_cdbm_resolve_project_root) || {
    printf '%b\n' "${RED}Error: Unable to resolve the configured Custom DB Manager project root. Check the cdbm.root file or run the standalone installer again.${NC}" >&2
    exit 1
}
cd -- "$CDBM_PROJECT_ROOT" || {
    printf '%b\n' "${RED}Error: Unable to enter the Custom DB Manager project root: $CDBM_PROJECT_ROOT${NC}" >&2
    exit 1
}
export DB_MANAGER_ROOT="$CDBM_PROJECT_ROOT"

# Python code is embedded below this Bash program and extracted directly from
# this same file. The delivered application is therefore one self-contained
# .sh file; API and backup child processes relaunch this file as well.
_dbm_python() {
    DB_MANAGER_SCRIPT="$SCRIPT_FILE" python3 - "$@" < <(
        sed -n '/^#__DBM_PYTHON_BEGIN__$/,/^#__DBM_PYTHON_END__$/p' "$SCRIPT_FILE" | sed '1d;$d'
    )
}

clear() {
    if [ -t 1 ]; then printf '\033[H\033[2J\033[3J'; fi
    printf '%b' "${CYAN}==================================================${NC}\n"
    printf '%b' "${BOLD}        CUSTOM DB MANAGER CLI - Version ${APP_VERSION}   ${NC}\n"
    printf '%b' "${CYAN}==================================================${NC}\n"
    printf '%b' " Type '${YELLOW}help${NC}' for commands or '${RED}exit${NC}' to quit.\n\n"
}

show_banner() { clear; }

_cdbm_log() {
    local tag="$1"; shift
    printf '[%s] [%s] %s\n' "$(date '+%Y-%m-%dT%H:%M:%S%z')" "$tag" "$*"
}

_cdbm_target() {
    if [ "$(basename -- "$SCRIPT_FILE")" = "cdbm" ]; then
        printf '%s' "$SCRIPT_FILE"
    elif [ "${EUID:-$(id -u)}" -eq 0 ]; then
        printf '%s' /usr/local/bin/cdbm
    else
        printf '%s' "$HOME/.local/bin/cdbm"
    fi
}

_cdbm_validate_file() {
    local file="$1"
    [ -f "$file" ] || return 1
    bash -n "$file" || return 1
    python3 - "$file" <<'PYVALIDATE'
import ast, pathlib, re, sys
p = pathlib.Path(sys.argv[1])
s = p.read_text(encoding="utf-8")
a, b = "\n#__DBM_PYTHON_BEGIN__\n", "\n#__DBM_PYTHON_END__\n"
if s.count(a) != 1 or s.count(b) != 1 or s.index(a) >= s.index(b):
    raise SystemExit("Embedded Python payload markers are missing or duplicated.")
payload = s.split(a, 1)[1].split(b, 1)[0]
ast.parse(payload)
m = re.search(r'^APP_VERSION\s*=\s*["\']([^"\']+)["\']', payload, re.M)
if not m:
    raise SystemExit("APP_VERSION could not be read from the embedded payload.")
PYVALIDATE
}

_cdbm_path_add() {
    local target_dir="$1"
    python3 - "$HOME" "$target_dir" <<'PYPATHADD'
from pathlib import Path
import sys
home, directory = Path(sys.argv[1]), sys.argv[2]
start, end = "# >>> Custom DB Manager PATH >>>", "# <<< Custom DB Manager PATH <<<"
block = f'{start}\ncase ":$PATH:" in *":{directory}:"*) ;; *) export PATH="{directory}:$PATH" ;; esac\n{end}\n'
def re_path_exported(text, directory):
    return any(line.lstrip().startswith("export PATH=") and directory in line for line in text.splitlines())
for name in (".bashrc", ".zshrc", ".profile"):
    path = home / name
    try:
        text = path.read_text(encoding="utf-8") if path.exists() else ""
    except OSError:
        continue
    if directory in text and re_path_exported(text, directory):
        continue
    if start in text and end in text:
        before, tail = text.split(start, 1)
        _, after = tail.split(end, 1)
        text = before.rstrip() + "\n" + after.lstrip("\n")
    text = text.rstrip() + ("\n\n" if text.strip() else "") + block
    created = not path.exists()
    path.write_text(text, encoding="utf-8")
    if created: path.chmod(0o600)
PYPATHADD
}

_cdbm_path_remove() {
    python3 - "$HOME" <<'PYPATHREMOVE'
from pathlib import Path
import sys
home = Path(sys.argv[1])
start, end = "# >>> Custom DB Manager PATH >>>", "# <<< Custom DB Manager PATH <<<"
for name in (".bashrc", ".zshrc", ".profile"):
    path = home / name
    if not path.is_file():
        continue
    try: text = path.read_text(encoding="utf-8")
    except OSError: continue
    changed = False
    while start in text and end in text:
        before, tail = text.split(start, 1)
        _, after = tail.split(end, 1)
        text = before.rstrip() + "\n" + after.lstrip("\n")
        changed = True
    if changed: path.write_text(text, encoding="utf-8")
PYPATHREMOVE
}

_cdbm_copy_binary() {
    local source="$1" target="$2" tmp
    mkdir -p "$(dirname -- "$target")" || return 1
    tmp=$(mktemp "${target}.tmp.XXXXXX") || return 1
    if ! cp -- "$source" "$tmp"; then rm -f -- "$tmp"; return 1; fi
    chmod 0755 "$tmp" || { rm -f -- "$tmp"; return 1; }
    if ! _cdbm_validate_file "$tmp"; then rm -f -- "$tmp"; return 1; fi
    mv -f -- "$tmp" "$target"
    chmod 0755 "$target"
}

_cdbm_latest_release() {
    local api='https://api.github.com/repos/afonsoinaciocarreira-cmd/custom-db-manager/releases/latest' payload
    if command -v curl >/dev/null 2>&1; then
        payload=$(curl -fsSL --connect-timeout 10 --max-time 30 -H 'Accept: application/vnd.github+json' -H 'User-Agent: Custom-DB-Manager' "$api") || return 1
    else
        payload=$(python3 - "$api" <<'PYFETCH'
import sys, urllib.request
req=urllib.request.Request(sys.argv[1], headers={"Accept":"application/vnd.github+json", "User-Agent":"Custom-DB-Manager"})
with urllib.request.urlopen(req, timeout=30) as r: sys.stdout.write(r.read().decode("utf-8"))
PYFETCH
) || return 1
    fi
    printf '%s' "$payload" | python3 -c 'import json,sys; print(json.load(sys.stdin).get("tag_name", ""))'
}

_cdbm_update() {
    local tag latest current target url tmp remote_version
    _cdbm_log UPDATE 'Querying the latest published GitHub release.'
    tag=$(_cdbm_latest_release) || { _cdbm_log UPDATE 'Unable to query the latest GitHub release.'; return 1; }
    [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { _cdbm_log UPDATE "Invalid latest release tag: $tag"; return 1; }
    current=$(sed -n 's/^APP_VERSION[[:space:]]*=[[:space:]]*["'"'"']\([^"'"'"']*\)["'"'"'].*/\1/p' <(sed -n '/^#__DBM_PYTHON_BEGIN__$/,/^#__DBM_PYTHON_END__$/p' "$SCRIPT_FILE" | sed '1d;$d') | head -n1)
    latest="${tag#v}"
    if ! python3 - "$current" "$latest" <<'PYVER'
import re,sys
p=lambda s: tuple(int(x) for x in s.split(".")) if re.fullmatch(r"\d+\.\d+\.\d+", s) else None
c,l=map(p,sys.argv[1:])
raise SystemExit(0 if c and l and l>c else 1)
PYVER
    then
        _cdbm_log UPDATE "Installed version $current is already current or newer than $tag."
        return 0
    fi
    target=$(_cdbm_target)
    url="https://raw.githubusercontent.com/afonsoinaciocarreira-cmd/custom-db-manager/refs/tags/${tag}/releases/${tag}/customdb.sh"
    mkdir -p "$(dirname -- "$target")" || return 1
    tmp=$(mktemp "${target}.update.XXXXXX") || return 1
    _cdbm_log UPDATE "Downloading release $tag from GitHub."
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 10 --max-time 180 "$url" -o "$tmp" || { rm -f "$tmp"; _cdbm_log UPDATE 'Download failed.'; return 1; }
    else
        python3 - "$url" "$tmp" <<'PYDOWNLOAD'
import sys, urllib.request
with urllib.request.urlopen(sys.argv[1], timeout=180) as r, open(sys.argv[2], "wb") as f: f.write(r.read())
PYDOWNLOAD
        [ "$?" -eq 0 ] || { rm -f "$tmp"; return 1; }
    fi
    _cdbm_log UPDATE 'Validating Bash syntax and embedded Python payload integrity.'
    if ! _cdbm_validate_file "$tmp"; then rm -f "$tmp"; _cdbm_log UPDATE 'Downloaded release failed validation.'; return 1; fi
    remote_version=$(sed -n '/^#__DBM_PYTHON_BEGIN__$/,/^#__DBM_PYTHON_END__$/p' "$tmp" | sed '1d;$d' | sed -n 's/^APP_VERSION[[:space:]]*=[[:space:]]*["'"'"']\([^"'"'"']*\)["'"'"'].*/\1/p' | head -n1)
    [ "$remote_version" = "$latest" ] || { rm -f "$tmp"; _cdbm_log UPDATE "Tag/version mismatch: $tag contains $remote_version."; return 1; }
    _cdbm_log UPDATE 'Setting executable permissions and atomically replacing the installed binary.'
    chmod 0755 "$tmp" && mv -f -- "$tmp" "$target" && chmod 0755 "$target" || { rm -f "$tmp"; return 1; }
    _cdbm_validate_file "$target" || { _cdbm_log UPDATE 'Post-install integrity verification failed.'; return 1; }
    _cdbm_log UPDATE "Installed and verified $tag at $target."
}

_cdbm_lifecycle() {
    local action="$1" target tag_dir
    case "$action" in
        --install) tag_dir=INSTALL ;;
        --update) tag_dir=UPDATE ;;
        --repair) tag_dir=REPAIR ;;
        --uninstall) tag_dir=UNINSTALL ;;
        *) return 2 ;;
    esac
    show_banner
    _cdbm_log "$tag_dir" 'Checking prerequisites and managed process state.'
    if ! command -v python3 >/dev/null 2>&1; then _cdbm_log "$tag_dir" 'Python 3 is required.'; return 1; fi
    if ! _dbm_python --lifecycle-check; then
        _cdbm_log "$tag_dir" 'Lifecycle operation blocked while managed API or backup processes are active.'
        return 1
    fi
    target=$(_cdbm_target)
    case "$action" in
        --install)
            _cdbm_log INSTALL "Validating and copying the executable to $target."
            _cdbm_copy_binary "$SCRIPT_FILE" "$target" || { _cdbm_log INSTALL 'Installation failed validation or replacement.'; return 1; }
            _cdbm_store_project_root "$target" "$CDBM_PROJECT_ROOT" || { _cdbm_log INSTALL 'Unable to persist the canonical project root.'; return 1; }
            _cdbm_log INSTALL 'Configuring the target binary directory in supported shell startup files.'
            _cdbm_path_add "$(dirname -- "$target")" || return 1
            _cdbm_log INSTALL 'Binary permissions set to 0755; shell PATH configuration verified.'
            _cdbm_log INSTALL 'Installation completed successfully.'
            ;;
        --update)
            _cdbm_update || return 1
            if [ ! -e "$(_cdbm_project_root_file "$target")" ]; then
                _cdbm_store_project_root "$target" "$CDBM_PROJECT_ROOT" || { _cdbm_log UPDATE 'Unable to persist the canonical project root.'; return 1; }
            fi
            _cdbm_path_add "$(dirname -- "$target")" || return 1
            _cdbm_log UPDATE 'Shell PATH configuration verified.'
            ;;
        --repair)
            _cdbm_log REPAIR 'Verifying the source binary and embedded Python payload.'
            _cdbm_validate_file "$SCRIPT_FILE" || { _cdbm_log REPAIR 'The running source file is invalid; no replacement was made.'; return 1; }
            _cdbm_log REPAIR 'Restoring the executable atomically and enforcing mode 0755.'
            _cdbm_copy_binary "$SCRIPT_FILE" "$target" || return 1
            if [ ! -e "$(_cdbm_project_root_file "$target")" ]; then
                _cdbm_store_project_root "$target" "$CDBM_PROJECT_ROOT" || { _cdbm_log REPAIR 'Unable to persist the canonical project root.'; return 1; }
            fi
            _cdbm_log REPAIR 'Re-verifying and updating supported shell PATH configuration.'
            _cdbm_path_add "$(dirname -- "$target")" || return 1
            _cdbm_validate_file "$target" || { _cdbm_log REPAIR 'Post-repair executable integrity verification failed.'; return 1; }
            _cdbm_log REPAIR 'Binary, permissions, and PATH configuration repaired.'
            _dbm_python --auto-repair || { _cdbm_log REPAIR 'Database workspace repair reported an error.'; return 1; }
            _cdbm_log REPAIR 'Workspace structure and managed runtime permissions verified.'
            ;;
        --uninstall)
            _cdbm_log UNINSTALL "Removing the cdbm binary at $target."
            if [ -e "$target" ]; then rm -f -- "$target" || return 1; else _cdbm_log UNINSTALL 'No installed cdbm binary was found.'; fi
            rm -f -- "$(_cdbm_project_root_file "$target")" || return 1
            _cdbm_path_remove || return 1
            _cdbm_log UNINSTALL 'Managed PATH block removed where present; db_manage data was preserved.'
            ;;
    esac
    return 0
}

_cdbm_protect_canonical_snapshot=""
_cdbm_protect_snapshot_hash=""
_cdbm_protect_watch_pid=""
_CDBM_REPAIR_PID=""
_cdbm_protect_pid=""

_cdbm_runtime_cleanup() {
    local pid
    for pid in "$_cdbm_protect_watch_pid" "${_DBM_REPAIR_PID:-}" "${_cdbm_protect_pid:-}"; do
        if [[ "$pid" =~ ^[0-9]+$ ]]; then
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
        fi
    done
}

case "${1:-}" in
    --install|--update|--repair|--uninstall) ;;
    *)
        if [ -f "$SCRIPT_FILE" ] && command -v sha256sum >/dev/null 2>&1; then
            _cdbm_protect_canonical_snapshot="$(cat -- "$SCRIPT_FILE"; printf '\001')"
            _cdbm_protect_canonical_snapshot="${_cdbm_protect_canonical_snapshot%$'\001'}"
            _cdbm_protect_snapshot_hash=$(printf '%s' "$_cdbm_protect_canonical_snapshot" | sha256sum | awk '{print $1}')
            _cdbm_protect_runtime_watch() {
                local current_hash current_mode tmp log_dir log_file stamp expected_mode initial_mode
                if [ "$(basename -- "$SCRIPT_FILE")" = "cdbm" ]; then
                    expected_mode="755"
                else
                    initial_mode=$(stat -c '%a' -- "$SCRIPT_FILE" 2>/dev/null || printf '700')
                    case "$initial_mode" in 700|755) expected_mode="$initial_mode" ;; *) expected_mode="700" ;; esac
                fi
                log_dir="$CDBM_PROJECT_ROOT/db_manage/logs"
                mkdir -p -- "$log_dir" 2>/dev/null || exit 1
                [ ! -L "$log_dir" ] || exit 1
                chmod 0700 "$log_dir" 2>/dev/null || true
                log_file="$log_dir/security-alerts.log"
                while :; do
                    sleep 1
                    current_hash=$(sha256sum -- "$SCRIPT_FILE" 2>/dev/null | awk '{print $1}')
                    current_mode=$(stat -c '%a' -- "$SCRIPT_FILE" 2>/dev/null || printf '')
                    if [ "$current_hash" != "$_cdbm_protect_snapshot_hash" ] || [ ! -f "$SCRIPT_FILE" ] || [ -L "$SCRIPT_FILE" ] || [ "$current_mode" != "$expected_mode" ]; then
                        tmp=$(mktemp "${SCRIPT_FILE}.restore.XXXXXX" 2>/dev/null) || continue
                        if printf '%s' "$_cdbm_protect_canonical_snapshot" > "$tmp" && chmod "$expected_mode" "$tmp" && mv -f -- "$tmp" "$SCRIPT_FILE"; then
                            stamp=$(date '+%Y-%m-%dT%H:%M:%S%z')
                            _dbm_python --integrity-authorize "$log_file" content >/dev/null 2>&1 || true
                            printf '%s [CRITICAL] cdbm-protect detected executable tampering and restored the canonical in-memory snapshot.\n' "$stamp" >> "$log_file"
                            chmod 0600 "$log_file" 2>/dev/null || true
                            _dbm_python --tamper-alert "cdbm-protect detected executable tampering and restored the canonical in-memory snapshot." >/dev/null 2>&1 || true
                            printf '\033[1;37;41m[SECURITY ALERT] CDBM-PROTECT DETECTED EXECUTABLE TAMPERING — CANONICAL SNAPSHOT RESTORED.\033[0m\n' >&2
                        else
                            rm -f -- "$tmp"
                            printf '\033[1;31m[CRITICAL] cdbm-protect detected executable tampering; automatic restoration failed.\033[0m\n' >&2
                        fi
                    fi
                done
            }
            _cdbm_protect_runtime_watch &
            _cdbm_protect_watch_pid=$!
            trap _cdbm_runtime_cleanup EXIT
            trap '_cdbm_runtime_cleanup; exit 130' INT
            trap '_cdbm_runtime_cleanup; exit 143' TERM
        fi
        ;;
esac

# Internal entry point used by API servers and independent backup workers.
if [ "${1:-}" = "--db-manager-internal" ]; then
    shift
    _dbm_python "$@"
    exit $?
fi
if [ "${1:-}" = "--addon-cli-session" ]; then
    shift
    _dbm_python --addon-cli-session "$@"
    exit $?
fi
if [ "${1:-}" = "--build-addon" ]; then
    shift
    _dbm_python --build-addon "$@"
    exit $?
fi
if [ "${1:-}" = "--init-addon" ]; then
    shift
    _dbm_python --init-addon "$@"
    exit $?
fi

case "${1:-}" in
    --install|--update|--repair|--uninstall)
        [ "$#" -eq 1 ] || { printf '%b\n' "${RED}Error: lifecycle flags must be used alone.${NC}" >&2; exit 2; }
        _cdbm_lifecycle "$1"
        exit $?
        ;;
    --purge)
        [ "$#" -eq 1 ] || { printf '%b\n' "${RED}Error: --purge must be used alone.${NC}" >&2; exit 2; }
        command -v python3 >/dev/null 2>&1 || { printf '%b\n' "${RED}Error: Python 3 is required to run the purge launcher.${NC}" >&2; exit 1; }
        _dbm_python --purge-launch
        exit $?
        ;;
    --purge-worker)
        [ "$#" -eq 1 ] || { printf '%b\n' "${RED}Error: --purge-worker must be used alone.${NC}" >&2; exit 2; }
        command -v python3 >/dev/null 2>&1 || { printf '%b\n' "${RED}Error: Python 3 is required to run the purge worker.${NC}" >&2; exit 1; }
        _dbm_python --purge-worker
        exit $?
        ;;
    --integrity-watch)
        [ "$#" -eq 1 ] || { printf '%b\n' "${RED}Error: --integrity-watch must be used alone.${NC}" >&2; exit 2; }
        command -v python3 >/dev/null 2>&1 || exit 1
        _dbm_python --integrity-watch
        exit $?
        ;;
esac

if ! command -v python3 >/dev/null 2>&1; then
    printf '%b\n' "${RED}Error: Python 3 is required to run Custom DB Manager.${NC}" >&2
    exit 1
fi

umask 077
mkdir -m 700 -p db_manage/database db_manage/runtime
chmod 700 db_manage db_manage/database db_manage/runtime 2>/dev/null || true
set -o history
HISTSIZE=100000
HISTFILESIZE=100000
shopt -s histappend 2>/dev/null || true

show_help() {
    local page="${1:-1}"
    if [[ "$page" == "2" ]]; then
        printf '%b' "\n${CYAN}==================================================${NC}\n"
        printf '%b' "${BOLD}       DIRECTORY, FILE & SERVER MANAGEMENT COMMANDS (HELP)           ${NC}\n"
        printf '%b' "${CYAN}==================================================${NC}\n\n"
        printf '%b' " ${YELLOW}[ 📁 DIRECTORY ]${NC}\n"
        printf '%b' "   ${CYAN}create_dir <dir[,dir...]> [--force] [--atomic]${NC}       ${GRAY}- Create one or more workspace directories${NC}\n"
        printf '%b' "   ${CYAN}drop_dir <dir[,dir...]> [--force] [--atomic]${NC}         ${GRAY}- Delete directories; --force is recursive${NC}\n"
        printf '%b' "   ${CYAN}move_dir <src[,src...]> <dest> [--force] [--atomic]${NC} ${GRAY}- Move one or more directories${NC}\n"
        printf '%b' "   ${CYAN}rename_dir <old> <new> [--force] [--atomic]${NC}         ${GRAY}- Rename a workspace directory${NC}\n"
        printf '%b' "   ${CYAN}show_dir [dir[,dir...]] [--where=key=value] [--order-by=field] [--desc] [--limit=N] [--offset=N] [--json]${NC} ${GRAY}- List directories and metadata${NC}\n"
        printf '%b' "   ${CYAN}config_dir [dir[,dir...]] [key] [value] [--sync=<true|false>] [--json]${NC} ${GRAY}- Inspect or configure directory properties${NC}\n\n"
        printf '%b' " ${YELLOW}[ 📄 FILES ]${NC}\n"
        printf '%b' "   ${CYAN}create_file <file[,file...]> [--content=\"<data>\"] [--force] [--atomic]${NC} ${GRAY}- Create files with optional initial content${NC}\n"
        printf '%b' "   ${CYAN}drop_file <file[,file...]> [--force] [--atomic]${NC}        ${GRAY}- Delete files${NC}\n"
        printf '%b' "   ${CYAN}move_file <src[,src...]> <dest> [--force] [--atomic]${NC} ${GRAY}- Move one or more files${NC}\n"
        printf '%b' "   ${CYAN}rename_file <old> <new> [--force] [--atomic]${NC}         ${GRAY}- Rename a workspace file${NC}\n"
        printf '%b' "   ${CYAN}show_files [file[,file...]] [--where=key=value] [--order-by=field] [--desc] [--limit=N] [--offset=N] [--json]${NC} ${GRAY}- List files, contents, and metadata${NC}\n"
        printf '%b' "   ${CYAN}edit_file <file[,file...]> [--set=\"<content>\"] [--append=\"<content>\"] [--replace=\"<old>\" \"<new>\"] [--force] [--atomic]${NC} ${GRAY}- Edit files or apply content mutations${NC}\n"
        printf '%b' "   ${CYAN}config_files [file[,file...]] [key] [value] [--sync=<true|false>] [--json]${NC} ${GRAY}- Inspect or configure file metadata${NC}\n\n"
        printf '%b' " ${YELLOW}[ 🖥 SERVER MANAGEMENT ]${NC}\n"
        printf '%b' "   ${CYAN}server_list [--json]${NC}                       ${GRAY}- List registered servers and current health status${NC}\n"
        printf '%b' "   ${CYAN}server_status <name> [--json]${NC}              ${GRAY}- Check availability, latency, remote version, and connection status${NC}\n"
        printf '%b' "   ${CYAN}server_setup${NC}                               ${GRAY}- Register a server through the interactive endpoint and TLS wizard${NC}\n"
        printf '%b' "   ${CYAN}server_edit <name>${NC}                         ${GRAY}- Update server parameters and revalidate the handshake${NC}\n"
        printf '%b' "   ${CYAN}server_delete <name>${NC}                       ${GRAY}- Remove a server and its unshared credentials; retain audit logs${NC}\n"
        printf '%b' "   ${CYAN}server_configs <name> [key] [value] [--json]${NC} ${GRAY}- Inspect or update server polling, alert, API, and authentication settings${NC}\n"
        printf '%b' "   ${CYAN}server_secret <add|remove|list> [key]${NC}      ${GRAY}- Manage encrypted server credentials without displaying values${NC}\n"
        printf '%b' "   ${CYAN}server_cli <name>${NC}                          ${GRAY}- Open the detached real-time server API dashboard${NC}\n"
        printf '%b' "   ${CYAN}server_logs <name> [--limit=N] [--json]${NC}    ${GRAY}- Query local server activity, alert, and audit logs${NC}\n\n"
        printf '%b' "Use '${YELLOW}help --page=1${NC}' for core commands.\n"
        printf '%b' "${CYAN}==================================================${NC}\n\n"
        return 0
    fi
    if [[ "$page" != "1" ]]; then
        printf '%b\n' "${RED}Error: help accepts only --page=1 or --page=2.${NC}"
        return 2
    fi
    printf '%b' "\n${CYAN}==================================================${NC}\n"
    printf '%b' "${BOLD}            DATABASE COMMANDS (HELP)              ${NC}\n"
    printf '%b' "${CYAN}==================================================${NC}\n\n"
    printf '%b' " ${YELLOW}[ 🌐 API INTERACTION ]${NC}\n"
    printf '%b' "   ${CYAN}api_status <public|secret>${NC}          ${GRAY}- Check API server status${NC}\n"
    printf '%b' "   ${CYAN}api_start <public|secret>${NC}           ${GRAY}- Start API server${NC}\n"
    printf '%b' "   ${CYAN}api_stop <public|secret> [--force]${NC}  ${GRAY}- Stop API server${NC}\n"
    printf '%b' "   ${CYAN}api_delete <public|secret>${NC}          ${GRAY}- Delete API files${NC}\n"
    printf '%b' "   ${CYAN}api_request <public|secret> <cmd> [--header=Name:Value] [--param=name=value] [--insecure]${NC}   ${GRAY}- Run CLI command through the API${NC}\n"
    printf '%b' "   ${CYAN}api_setup <public|secret>${NC}           ${GRAY}- Configure API and remote-access policy${NC}\n"
    printf '%b' "   ${CYAN}api_edit <public|secret>${NC}            ${GRAY}- Edit API and remote-access policy${NC}\n"
    printf '%b' "   ${CYAN}api_permissions <perm> <true|false>${NC} ${GRAY}- Manage public API permissions${NC}\n"
    printf '%b' "   ${CYAN}api_key <add|remove|list|rotate> [options]${NC} ${GRAY}- Manage database API keys and grace-period rotation${NC}\n"
    printf '%b' "   ${CYAN}api_metrics <public|secret> [--json]${NC} ${GRAY}- Review request volume, latency, and blocked IPs over 24 hours${NC}\n\n"
    printf '%b' " ${YELLOW}[ 🔔 WEBHOOK MANAGEMENT ]${NC}\n"
    printf '%b' "   ${CYAN}webhook_list${NC}                         ${GRAY}- List registered webhooks${NC}\n"
    printf '%b' "   ${CYAN}webhook_status <name>${NC}               ${GRAY}- Show configuration and delivery history${NC}\n"
    printf '%b' "   ${CYAN}webhook_start <name>${NC}                ${GRAY}- Activate a webhook${NC}\n"
    printf '%b' "   ${CYAN}webhook_stop <name>${NC}                 ${GRAY}- Pause a webhook${NC}\n"
    printf '%b' "   ${CYAN}webhook_delete <name>${NC}               ${GRAY}- Remove a webhook${NC}\n"
    printf '%b' "   ${CYAN}webhook_test <name>${NC}                 ${GRAY}- Send a signed test event${NC}\n"
    printf '%b' "   ${CYAN}webhook_setup${NC}                       ${GRAY}- Register a webhook destination${NC}\n"
    printf '%b' "   ${CYAN}webhook_edit <name>${NC}                 ${GRAY}- Edit a registered webhook${NC}\n"
    printf '%b' "   ${CYAN}webhook_configs <name> [key] [value]${NC} ${GRAY}- Inspect or configure a webhook${NC}\n"
    printf '%b' "   ${CYAN}webhook_secret <add|remove|list> [key]${NC} ${GRAY}- Manage HMAC signing secrets${NC}\n"
    printf '%b' "   ${CYAN}webhook_events <event> <true|false>${NC} ${GRAY}- Enable or disable an event${NC}\n\n"
    printf '%b' " ${YELLOW}[ 🔗 CONNECTION MANAGEMENT ]${NC}\n"
    printf '%b' "   ${CYAN}conn_status <name>${NC}                  ${GRAY}- Check external API status and latency${NC}\n"
    printf '%b' "   ${CYAN}conn_delete <name>${NC}                  ${GRAY}- Remove an external connection${NC}\n"
    printf '%b' "   ${CYAN}conn_test <name>${NC}                    ${GRAY}- Test endpoint URL and authorization${NC}\n"
    printf '%b' "   ${CYAN}conn_setup${NC}                          ${GRAY}- Register an external database API${NC}\n"
    printf '%b' "   ${CYAN}conn_edit <name>${NC}                    ${GRAY}- Edit URL or authorization file${NC}\n"
    printf '%b' "   ${CYAN}conn_configs <name> [key] [value]${NC}   ${GRAY}- Inspect or configure a connection${NC}\n"
    printf '%b' "   ${CYAN}conn_list${NC}                           ${GRAY}- List registered external connections${NC}\n"
    printf '%b' "   ${CYAN}conn_secret <add|remove|list> [key]${NC} ${GRAY}- Manage external connection secrets${NC}\n\n"
    printf '%b' " ${YELLOW}[ 🧩 ADDON MANAGEMENT ]${NC}\n"
    printf '%b' "   ${CYAN}addon_list [--available] [--json]${NC}  ${GRAY}- List installed addons or inspect the official catalog${NC}\n"
    printf '%b' "   ${CYAN}addon_status <name> [--json]${NC}               ${GRAY}- Show addon metadata, integrity, configuration, and worker status${NC}\n"
    printf '%b' "   ${CYAN}addon_start <name>${NC}                ${GRAY}- Start a managed addon worker${NC}\n"
    printf '%b' "   ${CYAN}addon_stop <name>${NC}                 ${GRAY}- Stop a managed addon worker${NC}\n"
    printf '%b' "   ${CYAN}addon_delete <name>${NC}               ${GRAY}- Delete an addon package, state, and secrets${NC}\n"
    printf '%b' "   ${CYAN}addon_install <name|path|url>${NC}     ${GRAY}- Install or update an official or custom addon${NC}\n"
    printf '%b' "   ${CYAN}addon_enable <name>${NC}               ${GRAY}- Enable a registered addon${NC}\n"
    printf '%b' "   ${CYAN}addon_disable <name>${NC}              ${GRAY}- Disable an addon and stop its worker${NC}\n"
    printf '%b' "   ${CYAN}addon_configs <name> [key] [value]${NC} ${GRAY}- Inspect or update addon configuration${NC}\n"
    printf '%b' "   ${CYAN}addon_secret <name> <add|remove|list> [key]${NC} ${GRAY}- Manage encrypted addon credentials${NC}\n"
    printf '%b' "   ${CYAN}addon_reload <name>${NC}               ${GRAY}- Reload an addon package and restart its active worker${NC}\n"
    printf '%b' "   ${CYAN}addon_inspect <file.cdbm-addon>${NC}  ${GRAY}- Verify package metadata, permissions, checksum, and native source${NC}\n\n"
    printf '%b' " ${YELLOW}[ 📂 DATABASE MANAGEMENT ]${NC}\n"
    printf '%b' "   ${CYAN}create_database <name>${NC}              ${GRAY}- Create a new database${NC}\n"
    printf '%b' "   ${CYAN}drop_database <name>${NC}                ${GRAY}- Delete a database${NC}\n"
    printf '%b' "   ${CYAN}rename_database <name> <newname>${NC}    ${GRAY}- Rename a database${NC}\n"
    printf '%b' "   ${CYAN}show_databases [--json]${NC}             ${GRAY}- List all databases${NC}\n"
    printf '%b' "   ${CYAN}describe <name> [--json]${NC}            ${GRAY}- Show database metadata and table metrics${NC}\n"
    printf '%b' "   ${CYAN}dump_db${NC}                             ${GRAY}- Show full database dump${NC}\n"
    printf '%b' "   ${CYAN}use <name>${NC}                          ${GRAY}- Select active database${NC}\n\n"
    printf '%b' " ${YELLOW}[ 🗄 TABLE MANAGEMENT ]${NC}\n"
    printf '%b' "   ${CYAN}create_table <name[,name...]> [--atomic]${NC}      ${GRAY}- Create one or more tables${NC}\n"
    printf '%b' "   ${CYAN}drop_table <name[,name...]> [--atomic]${NC}        ${GRAY}- Delete one or more tables${NC}\n"
    printf '%b' "   ${CYAN}rename_table <name> <newname> [--atomic]${NC}       ${GRAY}- Rename a table${NC}\n"
    printf '%b' "   ${CYAN}show_tables [table[,table...]]${NC}      ${GRAY}- List tables or show table data${NC}\n"
    printf '%b' "   ${CYAN}create_column <table[,table...]> <column[,column...]> [--type=plain|sha256|sha512|hmac] [--atomic]${NC} ${GRAY}- Add columns with optional storage hashing${NC}\n"
    printf '%b' "   ${CYAN}drop_column <table[,table...]> <column[,column...]> [--atomic]${NC}   ${GRAY}- Remove columns from multiple tables${NC}\n"
    printf '%b' "   ${CYAN}rename_column <table> <old> <new>${NC}   ${GRAY}- Rename a column${NC}\n"
    printf '%b' "   ${CYAN}show_columns <table[,table...]>${NC}     ${GRAY}- List columns for one or more tables${NC}\n"
    printf '%b' "   ${CYAN}column_constraints <table> <column> [--unique=true|false] [--required=true|false] [--ref=<table>.<column>|none] [--atomic]${NC} ${GRAY}- Configure schema-level validation constraints${NC}\n\n"
    printf '%b' " ${YELLOW}[ ⚡ DATA OPERATIONS ]${NC}\n"
    printf '%b' "   ${CYAN}insert_into <table[,table...]> <column> \"<value>\" [<column> \"<value>\"] [--atomic]${NC} ${GRAY}- Append data${NC}\n"
    printf '%b' "   ${CYAN}select_from <table[,table...]> [--where=<column><operator><value>] [--order-by=column] [--desc] [--limit=N] [--offset=N]${NC} ${GRAY}- Query one or more tables${NC}\n"
    printf '%b' "   ${CYAN}search <table[,table...]> <column> \"<value>\"${NC} ${GRAY}- Search records${NC}\n"
    printf '%b' "   ${CYAN}index <table> <on|off|rebuild|status>${NC} ${GRAY}- Manage the table index${NC}\n"
    printf '%b' "   ${CYAN}update <table[,table...]> <column> <old> <new> [--atomic]${NC} ${GRAY}- Update records${NC}\n"
    printf '%b' "   ${CYAN}delete_from <table[,table...]> [--atomic]${NC}       ${GRAY}- Delete all records${NC}\n"
    printf '%b' "   ${CYAN}delete_record <table[,table...]> <column> <val> [--atomic]${NC} ${GRAY}- Delete matching records${NC}\n\n"
    printf '%b' " ${YELLOW}[ 📦 BACKUP MANAGEMENT ]${NC}\n"
    printf '%b' "   ${CYAN}backup <name> [--force]${NC}             ${GRAY}- Create a database backup${NC}\n"
    printf '%b' "   ${CYAN}backups${NC}                             ${GRAY}- List backups${NC}\n"
    printf '%b' "   ${CYAN}backup_restore <name> [--force]${NC}     ${GRAY}- Restore a backup${NC}\n"
    printf '%b' "   ${CYAN}backup_delete <name> [--force]${NC}      ${GRAY}- Delete a backup${NC}\n"
    printf '%b' "   ${CYAN}backup_schedule <func> <true|false> <interval>${NC} ${GRAY}- Schedule backup functions${NC}\n"
    printf '%b' "   ${CYAN}backup_configs <key> <value>${NC}        ${GRAY}- Show or configure backup features${NC}\n\n"
    printf '%b' " ${YELLOW}[ 🛡 SECURITY & INTEGRITY ]${NC}\n"
    printf '%b' "   ${CYAN}integrity_status [--json]${NC}          ${GRAY}- Inspect the canonical project-root baseline and pending approvals${NC}\n"
    printf '%b' "   ${CYAN}integrity_review [item-id|all] [--reject] [--json]${NC} ${GRAY}- Review one change or approve/reject a batch${NC}\n"
    printf '%b' "   ${CYAN}integrity_pause <seconds>${NC}          ${GRAY}- Pause reconciliation for a bounded maintenance window${NC}\n"
    printf '%b' "   ${CYAN}integrity_exclusions [list|add|remove] [path] [--json]${NC} ${GRAY}- Manage authenticated project-root path exclusions${NC}\n"
    printf '%b' "   ${CYAN}integrity_logs [--limit=N] [--json]${NC} ${GRAY}- Inspect recent integrity and workspace security records${NC}\n"
    printf '%b' "   ${CYAN}audit_export [--from=DATE] [--to=DATE] [--json]${NC} ${GRAY}- Export unified integrity, API-block, and webhook audit records${NC}\n\n"
    printf '%b' " ${YELLOW}[ 🛠 SYSTEM ]${NC}\n"
    printf '%b' "   ${CYAN}system_terminate [--force]${NC}          ${GRAY}- Stop processes and reset db_manage${NC}\n"
    printf '%b' "   ${CYAN}system_process [kill <managed-process>]${NC} ${GRAY}- List or terminate managed processes${NC}\n"
    printf '%b' "   ${CYAN}storage_usage [--db=<name>] [--table=<name>] [--column=<name>] [--row=<id>] [--files-only|--summary|--json]${NC} ${GRAY}- Inspect exact project and database storage usage${NC}\n"
    printf '%b' "   ${CYAN}secrets_rotate [--cipher=aes-256-gcm|aes-256-cbc]${NC} ${GRAY}- Rotate database and addon secret master keys${NC}\n"
    printf '%b' "   ${CYAN}system_bundle <export|restore> <archive-path> [--include-keys] [--force]${NC} ${GRAY}- Export or restore a signed full-instance migration bundle${NC}\n"
    printf '%b' "   ${CYAN}purge_exclusions [list|add|remove] [path] [--json]${NC} ${GRAY}- Manage paths protected from the isolated purge workflow${NC}\n"
    printf '%b' "   ${CYAN}--purge (startup flag)${NC}              ${GRAY}- Launch the separately confirmed instance purge workflow${NC}\n"
    printf '%b' "   ${CYAN}import <path> [--dry-run] [--upsert <key>] [--atomic]${NC}           ${GRAY}- Import supported data files${NC}\n"
    printf '%b' "   ${CYAN}export [path] [--format json|csv]${NC}   ${GRAY}- Export the active database${NC}\n"
    printf '%b' "   ${CYAN}clear${NC}                               ${GRAY}- Clear screen${NC}\n"
    printf '%b' "   ${CYAN}help${NC}                                ${GRAY}- Show this help menu${NC}\n"
    printf '%b' "   ${CYAN}exit / quit${NC}                         ${GRAY}- Exit application${NC}\n\n"
    printf '%b' "${CYAN}==================================================${NC}\n\n"
}


history_file_for_db() {
    if [ "$CURRENT_DB" = "none" ]; then
        printf '%s' "db_manage/runtime/.cli_history"
    else
        printf '%s' "db_manage/runtime/history/$CURRENT_DB.cli_history"
    fi
}

load_database_history() {
    local hf legacy history_dir
    hf=$(history_file_for_db)
    history_dir=$(dirname -- "$hf")
    _dbm_python --integrity-authorize "$history_dir" content >/dev/null 2>&1 || return 1
    mkdir -p "$history_dir" || return 1
    if [ "$CURRENT_DB" != "none" ]; then
        legacy="db_manage/database/$CURRENT_DB/.cli_history"
        if [ -f "$legacy" ] && [ ! -e "$hf" ] && [ ! -L "$hf" ]; then
            _dbm_python --integrity-authorize "$hf" content >/dev/null 2>&1 || return 1
            cp -- "$legacy" "$hf" 2>/dev/null || true
            chmod 600 "$hf" 2>/dev/null || true
        fi
    fi
    history -c
    [ -f "$hf" ] && history -r "$hf"
    HISTFILE="/dev/null"
}

save_database_history() {
    local hf last_entry
    hf=$(history_file_for_db)
    _dbm_python --integrity-authorize "$hf" content >/dev/null 2>&1 || return 1
    last_entry=$(HISTTIMEFORMAT= history 1 2>/dev/null | sed -E 's/^[[:space:]]*[0-9]+[[:space:]]*//')
    [ "$last_entry" = "$1" ] || history -s "$1"
    printf '%s\n' "$1" >> "$hf"
    chmod 600 "$hf" 2>/dev/null || true
}

is_registered_command_line() {
    local item command_name seen=0
    local -a command_items
    IFS='|' read -r -a command_items <<< "$1"
    for item in "${command_items[@]}"; do
        item=$(trim_text "$item")
        [ -n "$item" ] || continue
        seen=1
        command_name="${item%%[[:space:]]*}"
        if [[ "$command_name" == --conn=* ]]; then
            [[ "$item" == *" "* ]] || return 1
            item=$(trim_text "${item#* }")
            [ -n "$item" ] || return 1
            command_name="${item%%[[:space:]]*}"
        fi
        case "$command_name" in
            help|clear|exit|quit|use|create_database|drop_database|rename_database|show_databases|describe|dump_db|create_table|drop_table|rename_table|show_tables|create_column|drop_column|rename_column|show_columns|column_constraints|insert_into|select_from|search|index|update|delete_from|delete_record|backup|backups|backup_restore|backup_delete|backup_schedule|backup_configs|api_status|api_start|api_stop|api_delete|api_request|api_setup|api_edit|api_permissions|api_key|api_metrics|webhook_list|webhook_status|webhook_start|webhook_stop|webhook_delete|webhook_test|webhook_setup|webhook_edit|webhook_configs|webhook_secret|webhook_events|conn_status|conn_delete|conn_test|conn_setup|conn_edit|conn_configs|conn_list|conn_secret|addon_list|addon_status|addon_start|addon_stop|addon_delete|addon_install|addon_enable|addon_disable|addon_configs|addon_secret|addon_reload|addon_inspect|integrity_status|integrity_review|integrity_pause|integrity_exclusions|integrity_logs|audit_export|secrets_rotate|system_bundle|purge_exclusions|import|export|system_terminate|system_process|storage_usage|create_dir|drop_dir|move_dir|rename_dir|show_dir|config_dir|create_file|drop_file|move_file|rename_file|show_files|edit_file|config_files|server_list|server_status|server_setup|server_edit|server_delete|server_configs|server_secret|server_cli|server_logs)
                ;;
            *) return 1 ;;
        esac
    done
    [ "$seen" -eq 1 ]
}

trim_text() {
    local v="$1"
    v="${v#"${v%%[![:space:]]*}"}"
    v="${v%"${v##*[![:space:]]}"}"
    printf '%s' "$v"
}

if [ "${1:-}" = "--db" ] || [ "${1:-}" = "--exec" ] || [ "${1:-}" = "--json" ]; then
    _DBM_DB=""
    _DBM_EXEC=""
    _DBM_JSON="false"
    while [ "$#" -gt 0 ]; do
        case "$1" in
            --db)
                [ "$#" -ge 2 ] || { printf '%b\n' "${RED}Error: --db requires a database name.${NC}" >&2; exit 2; }
                _DBM_DB="$2"; shift 2 ;;
            --exec)
                [ "$#" -ge 2 ] || { printf '%b\n' "${RED}Error: --exec requires a command string.${NC}" >&2; exit 2; }
                _DBM_EXEC="$2"; shift 2 ;;
            --json) _DBM_JSON="true"; shift ;;
            *) printf '%b\n' "${RED}Error: Unknown option '$1'.${NC}" >&2; exit 2 ;;
        esac
    done
    [ -n "$_DBM_DB" ] || { printf '%b\n' "${RED}Error: --db <name> is required.${NC}" >&2; exit 2; }
    [ -n "$_DBM_EXEC" ] || { printf '%b\n' "${RED}Error: --exec <command> is required.${NC}" >&2; exit 2; }
    [ -f "db_manage/database/$_DBM_DB/$_DBM_DB.db" ] || { printf '%b\n' "${RED}Error: Database '$_DBM_DB' does not exist.${NC}" >&2; exit 1; }
    _dbm_python "$_DBM_DB" "__noninteractive__" "$_DBM_EXEC" "$_DBM_JSON"
    exit $?
fi

_cdbm_autocomplete_complete() {
    local left="${READLINE_LINE:0:READLINE_POINT}" right="${READLINE_LINE:READLINE_POINT}" current="" command_name="" candidates="" prefix="" common="" candidate="" db_path="" conn_flag="false" trailing_space="false" word_count=0 new_left=""
    [[ -z "${left//[[:space:]]/}" ]] && return
    local -a words=() matches=()
    read -r -a words <<< "$left"
    current="${left##* }"
    if [[ "$left" =~ [[:space:]]$ ]]; then
        trailing_space="true"
        current=""
    fi
    word_count=${#words[@]}
    [ "$trailing_space" = "true" ] && ((word_count++))
    command_name="${words[0]:-}"
    db_path="db_manage/database/$CURRENT_DB"
    _dbm_complete_tables() {
        find "$db_path/tables" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null
    }
    _dbm_complete_columns() {
        local table_list="$1" table file first="true" result=""
        local -a table_items=()
        IFS=',' read -r -a table_items <<< "$table_list"
        for table in "${table_items[@]}"; do
            table="${table//[[:space:]]/}"
            file="$db_path/tables/$table/columns"
            [ -f "$file" ] || return 0
            if [ "$first" = "true" ]; then
                result="$(sort -u "$file")"
                first="false"
            else
                result="$(comm -12 <(printf '%s\n' "$result" | sort -u) <(sort -u "$file"))"
            fi
        done
        printf '%s\n' "$result"
    }
    _dbm_complete_json_names() {
        case "$1" in
            */webhook_secrets.json) _dbm_python --complete-secret-names "$CURRENT_DB" webhook 2>/dev/null ;;
            */conn_secrets.json) _dbm_python --complete-secret-names "$CURRENT_DB" connection 2>/dev/null ;;
            */server_secrets.json) _dbm_python --complete-secret-names "$CURRENT_DB" server 2>/dev/null ;;
            *) python3 -c 'import json,pathlib,sys; p=pathlib.Path(sys.argv[1]); d=json.loads(p.read_text()) if p.exists() else {}; print("\n".join(d.keys()))' "$1" 2>/dev/null ;;
        esac
    }
    _dbm_complete_events() {
        python3 -c 'import ast,pathlib,sys; s=pathlib.Path(sys.argv[1]).read_text().splitlines(); a=next(i for i,x in enumerate(s) if x=="#__DBM_PYTHON_BEGIN__"); b=next(i for i,x in enumerate(s) if x=="#__DBM_PYTHON_END__"); t=ast.parse("\n".join(s[a+1:b])); n=next(x for x in t.body if isinstance(x,ast.Assign) and any(isinstance(y,ast.Name) and y.id=="WEBHOOK_EVENT_CATALOG" for y in x.targets)); print("\n".join(sorted(x.value for x in ast.walk(n.value) if isinstance(x,ast.Constant) and isinstance(x.value,str))))' "$SCRIPT_FILE" 2>/dev/null
    }
    if [[ "$current" == --conn=* ]]; then
        candidates="$(_dbm_complete_json_names "$db_path/secrets/cdbm/connections.json")"
        prefix="${current#--conn=}"
        conn_flag="true"
    elif [[ "$command_name" == --conn=* ]]; then
        if [ "${#words[@]}" -le 1 ] || { [ "${#words[@]}" -eq 2 ] && [ "$trailing_space" != "true" ]; }; then
            candidates="describe dump_db show_tables show_columns search index rename_table storage_usage create_column drop_column rename_column update import export backup backups backup_restore backup_delete backup_schedule backup_configs api_status api_start webhook_list webhook_status webhook_start webhook_stop webhook_delete webhook_test webhook_configs webhook_events create_table drop_table select_from insert_into delete_from delete_record create_dir drop_dir move_dir rename_dir show_dir config_dir create_file drop_file move_file rename_file show_files edit_file config_files server_list server_status server_setup server_edit server_delete server_configs server_secret server_cli server_logs"
        else
            command_name="${words[1]}"
            words=("${words[@]:1}")
            word_count=${#words[@]}
            [ "$trailing_space" = "true" ] && ((word_count++))
        fi
    fi
    if [ "$conn_flag" != "true" ] && [ -z "$candidates" ]; then
        if [ "$word_count" -le 1 ] && [ "$trailing_space" != "true" ]; then
            candidates="help clear exit quit use create_database drop_database rename_database show_databases describe dump_db create_table drop_table rename_table show_tables create_column drop_column show_columns rename_column column_constraints insert_into select_from search index update delete_from delete_record backup backups backup_restore backup_delete backup_schedule backup_configs api_status api_start api_stop api_delete api_request api_setup api_edit api_permissions api_key api_metrics import export integrity_status integrity_review integrity_pause integrity_exclusions integrity_logs audit_export secrets_rotate system_bundle purge_exclusions system_terminate system_process storage_usage webhook_list webhook_status webhook_start webhook_stop webhook_delete webhook_test webhook_setup webhook_edit webhook_configs webhook_secret webhook_events conn_status conn_delete conn_test conn_setup conn_edit conn_configs conn_list conn_secret addon_list addon_status addon_start addon_stop addon_delete addon_install addon_enable addon_disable addon_configs addon_secret addon_reload addon_inspect create_dir drop_dir move_dir rename_dir show_dir config_dir create_file drop_file move_file rename_file show_files edit_file config_files server_list server_status server_setup server_edit server_delete server_configs server_secret server_cli server_logs"
        else
            case "$command_name" in
                use|describe|drop_database|rename_database)
                    [ "$word_count" -eq 2 ] && candidates="$(find db_manage/database -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null)" ;;
                create_table)
                    candidates="" ;;
                drop_table|show_tables|select_from|delete_from|rename_table)
                    [ "$word_count" -eq 2 ] && candidates="$(_dbm_complete_tables)" ;;
                create_column|drop_column)
                    if [[ "$current" == --type=* ]]; then
                        candidates="--type=plain --type=sha256 --type=sha512 --type=hmac"
                        prefix="$current"
                    elif [ "$word_count" -eq 2 ]; then candidates="$(_dbm_complete_tables)"
                    elif [ "$word_count" -eq 3 ]; then candidates="$(_dbm_complete_columns "${words[1]}")"; fi ;;
                show_columns)
                    [ "$word_count" -eq 2 ] && candidates="$(_dbm_complete_tables)" ;;
                rename_column|search|update|delete_record)
                    if [ "$word_count" -eq 2 ]; then candidates="$(_dbm_complete_tables)"
                    elif [ "$word_count" -eq 3 ]; then candidates="$(_dbm_complete_columns "${words[1]}")"; fi ;;
                insert_into)
                    if [ "$word_count" -eq 2 ]; then candidates="$(_dbm_complete_tables)"
                    elif (( word_count >= 3 && ( (word_count - 2) % 2 == 1 ) )); then candidates="$(_dbm_complete_columns "${words[1]}")"; fi ;;
                index)
                    if [ "$word_count" -eq 2 ]; then candidates="$(_dbm_complete_tables)"
                    elif [ "$word_count" -eq 3 ]; then candidates="on off rebuild status"; fi ;;
                storage_usage)
                    local st_table="" st_db="$CURRENT_DB" st_db_path="db_manage/database/$CURRENT_DB"
                    for item in "${words[@]}"; do
                        case "$item" in
                            --db=*|--database=*) st_db="${item#*=}" ;;
                            --table=*) st_table="${item#*=}" ;;
                        esac
                    done
                    st_db_path="db_manage/database/$st_db"
                    if [[ "$current" == --db=* || "$current" == --database=* ]]; then
                        candidates="$(find db_manage/database -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null)"
                        prefix="${current#*=}"
                        mapfile -t matches < <(compgen -W "$candidates" -- "$prefix")
                        candidates=""
                        for candidate in "${matches[@]}"; do candidates+="${current%%=*}=$candidate "; done
                        prefix="$current"
                    elif [[ "$current" == --table=* ]]; then
                        candidates="$(find "$st_db_path/tables" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null)"
                        prefix="${current#*=}"
                        mapfile -t matches < <(compgen -W "$candidates" -- "$prefix"); candidates=""
                        for candidate in "${matches[@]}"; do candidates+="--table=$candidate "; done
                        prefix="$current"
                    elif [[ "$current" == --column=* ]]; then
                        [ -n "$st_table" ] && candidates="$(sort -u "$st_db_path/tables/$st_table/columns" 2>/dev/null)"
                        prefix="${current#*=}"
                        mapfile -t matches < <(compgen -W "$candidates" -- "$prefix"); candidates=""
                        for candidate in "${matches[@]}"; do candidates+="--column=$candidate "; done
                        prefix="$current"
                    elif [[ "$current" == --row=* || "$current" == --record=* || "$current" == --line=* ]]; then candidates=""
                    else candidates="--db= --database= --table= --column= --row= --record= --line= --files-only --summary --json"; fi ;;
                create_dir|drop_dir|move_dir|rename_dir|show_dir|config_dir|create_file|drop_file|move_file|rename_file|show_files|edit_file|config_files)
                    if [[ "$current" == --sync=* ]]; then
                        candidates="--sync=true --sync=false"
                    elif [[ "$current" == --where=* ]]; then
                        candidates="--where=path= --where=name= --where=size_bytes= --where=permissions= --where=visible= --where=sync= --where=description= --where=tags= --where=quota_bytes="
                    elif [[ "$current" == --order-by=* ]]; then
                        candidates="--order-by=path --order-by=name --order-by=size_bytes --order-by=created_at --order-by=modified_at --order-by=permissions --order-by=visible --order-by=sync --order-by=quota_bytes"
                    elif [[ "$current" == --* ]]; then
                        candidates="--force --sync=true --sync=false --json --where= --order-by= --desc --limit= --offset= --content= --set= --append= --replace="
                    elif [[ "$command_name" == config_dir && "$word_count" -ge 4 && "${words[2]:-}" =~ ^(visible|sync)$ ]]; then
                        candidates="true false"
                    elif [[ "$command_name" == config_files && "$word_count" -ge 4 && "${words[2]:-}" =~ ^(visible|sync)$ ]]; then
                        candidates="true false"
                    elif [[ "$command_name" == config_dir && "$word_count" -ge 3 ]]; then
                        candidates="permissions visible quota_bytes sync description"
                    elif [[ "$command_name" == config_files && "$word_count" -ge 3 ]]; then
                        candidates="permissions visible sync description tags"
                    else
                        candidates="$(find "db_manage/database/$CURRENT_DB/workspace" -mindepth 1 -maxdepth 6 -printf '%P\n' 2>/dev/null | sed '/^\.cdbm_fs_metadata\.json$/d')"
                        if [ -d "db_manage/database/$CURRENT_DB/workspace" ]; then
                            candidates+=" $(find "db_manage/database/$CURRENT_DB/workspace" -mindepth 1 -maxdepth 6 -type d -printf '%P/\n' 2>/dev/null)"
                        fi
                    fi ;;
                api_status|api_start|api_stop|api_delete|api_setup|api_edit)
                    [ "$word_count" -eq 2 ] && candidates="public secret" ;;
                api_permissions)
                    if [ "$word_count" -eq 2 ]; then candidates="$(sed -n 's/^\([^=]*\)=.*/\1/p' "$db_path/api/public/permissions.cfg" 2>/dev/null)"
                    elif [ "$word_count" -eq 3 ]; then candidates="true false"; fi ;;
                api_key)
                    if [ "$word_count" -eq 2 ]; then candidates="add remove list"
                    elif [ "$word_count" -eq 3 ] && [[ "${words[1]}" == remove ]]; then candidates="$(_dbm_python --complete-api-keys "$CURRENT_DB" 2>/dev/null)"; fi ;;
                webhook_status|webhook_start|webhook_stop|webhook_delete|webhook_test|webhook_configs|webhook_edit)
                    if [ "$word_count" -eq 2 ]; then candidates="$(_dbm_complete_json_names "$db_path/secrets/config/webhooks.json")"
                    elif [ "$word_count" -eq 3 ] && [[ "$command_name" == webhook_configs ]]; then candidates="url events active secret retries timeout"
                    elif [ "$word_count" -eq 4 ] && [[ "$command_name" == webhook_configs ]]; then
                        case "${words[2]}" in
                            active) candidates="true false" ;;
                            secret) candidates="$(_dbm_complete_json_names "$db_path/secrets/tokens/webhook_secrets.json")" ;;
                            events) candidates="* database.* table.* column.* index.* record.* data.* backup.* api.* webhook.* conn.* addon.* system.* $(_dbm_complete_events)" ;;
                            retries) candidates="0 1 2 3" ;;
                            timeout) candidates="1 5 10 15 30" ;;
                        esac
                    fi ;;
                webhook_secret)
                    if [ "$word_count" -eq 2 ]; then candidates="add remove list"
                    elif [ "$word_count" -eq 3 ] && [[ "${words[1]}" == remove ]]; then candidates="$(_dbm_complete_json_names "$db_path/secrets/tokens/webhook_secrets.json")"; fi ;;
                webhook_events)
                    if [ "$word_count" -eq 2 ]; then candidates="* database.* table.* column.* index.* record.* data.* backup.* api.* webhook.* conn.* addon.* system.* $(_dbm_complete_events)"
                    elif [ "$word_count" -eq 3 ]; then candidates="true false"; fi ;;
                conn_status|conn_delete|conn_test|conn_edit|conn_configs)
                    if [ "$word_count" -eq 2 ]; then candidates="$(_dbm_complete_json_names "$db_path/secrets/cdbm/connections.json")"
                    elif [ "$word_count" -eq 3 ] && [[ "$command_name" == conn_configs ]]; then candidates="url timeout auth_file"; fi ;;
                conn_secret)
                    if [ "$word_count" -eq 2 ]; then candidates="add remove list"
                    elif [ "$word_count" -eq 3 ] && [[ "${words[1]}" == remove ]]; then candidates="$(_dbm_complete_json_names "$db_path/secrets/tokens/conn_secrets.json")"; fi ;;
                server_status|server_edit|server_delete|server_configs|server_cli|server_logs)
                    if [ "$word_count" -eq 2 ]; then candidates="$(_dbm_complete_json_names "$db_path/secrets/cdbm/servers.json")"
                    elif [ "$word_count" -eq 3 ] && [[ "$command_name" == server_configs ]]; then candidates="poll_interval alert_threshold_ms timeout logs_endpoint api_name auth_header auth_scheme auth_secret_ref"
                    elif [ "$word_count" -eq 4 ] && [[ "$command_name" == server_configs && "${words[2]}" == auth_secret_ref ]]; then candidates="$(_dbm_complete_json_names "$db_path/secrets/tokens/server_secrets.json")"
                    elif [ "$word_count" -eq 3 ] && [[ "$command_name" == server_logs ]]; then candidates="--limit="; fi ;;
                server_secret)
                    if [ "$word_count" -eq 2 ]; then candidates="add remove list"
                    elif [ "$word_count" -eq 3 ] && [[ "${words[1]}" =~ ^(remove|list)$ ]]; then candidates="$(_dbm_complete_json_names "$db_path/secrets/tokens/server_secrets.json")"; fi ;;
                server_list) [ "$word_count" -eq 2 ] && candidates="--json" ;;
                addon_status|addon_start|addon_stop|addon_delete|addon_enable|addon_disable|addon_configs|addon_secret)
                    if [ "$word_count" -eq 2 ]; then candidates="$(_dbm_python --complete-addons 2>/dev/null)"
                    elif [ "$word_count" -eq 3 ] && [[ "$command_name" == addon_secret ]]; then candidates="add remove list"
                    elif [ "$word_count" -eq 3 ] && [[ "$command_name" == addon_configs ]]; then candidates="$(_dbm_python --complete-addon-config-keys "${words[1]}" 2>/dev/null)"
                    elif [ "$word_count" -eq 4 ] && [[ "$command_name" == addon_secret && "${words[2]}" == remove ]]; then candidates="$(_dbm_python --complete-addon-secret-keys "${words[1]}" 2>/dev/null)"; fi ;;
                addon_list) [ "$word_count" -eq 2 ] && candidates="--available --json" ;;
                addon_install)
                    if [ "$word_count" -eq 2 ]; then candidates="$(_dbm_python --complete-addon-install 2>/dev/null) $(compgen -f -- "$current")"; fi ;;
                backup_restore|backup_delete)
                    [ "$word_count" -eq 2 ] && candidates="$(find "$db_path/backups" -maxdepth 1 -type f -printf '%f\n' 2>/dev/null | sed -E 's/\.(tar\.gz|tar)(\.enc)?$//')" ;;
                backup_schedule)
                    if [ "$word_count" -eq 2 ]; then candidates="backup backup_delete"
                    elif [ "$word_count" -eq 3 ]; then candidates="true false"; fi ;;
                backup_configs)
                    [ "$word_count" -eq 2 ] && candidates="default_backup_name auto_compression verify_integrity backup_storage_path max_backups auto_cleanup keep_daily keep_weekly default_interval background_daemon notify_on_completion encrypt_backups storage_permissions sign_manifest" ;;
                system_process)
                    if [ "$word_count" -eq 2 ]; then candidates="kill"
                    elif [ "$word_count" -eq 3 ] && [[ "${words[1]}" == kill ]]; then candidates="public secret backup backup_delete addon:$(_dbm_python --complete-addons 2>/dev/null | sed 's/^/addon:/')"; fi ;;
                import|export)
                    candidates="$(compgen -f -- "$current")" ;;
            esac
        fi
    fi
    if [ "$conn_flag" != "true" ]; then prefix="$current"; fi
    if [[ "$current" == *,* ]] && [ "$conn_flag" != "true" ]; then
        local before_comma="${current%,*}," comma_prefix="${current##*,}"
        mapfile -t matches < <(compgen -W "$candidates" -- "$comma_prefix")
        candidates=""
        for candidate in "${matches[@]}"; do candidates+="$before_comma$candidate "; done
        prefix="$current"
    fi
    if [ -n "$candidates" ]; then
        mapfile -t matches < <(compgen -W "$candidates" -- "$prefix")
        _cdbm_autocomplete_print_suggestions() {
            local first="true" suggestion
            _CDBM_SUGGESTIONS_VISIBLE="true"
            printf '\0337\n\033[J' >&2
            for suggestion in "$@"; do
                if [ "$first" = "true" ]; then first="false"; else printf '\033[0;90m, \033[0m' >&2; fi
                printf '\033[1;36m%s\033[0m' "$suggestion" >&2
            done
            printf '\0338' >&2
        }
        if [ "${#matches[@]}" -eq 0 ] && [ -n "$prefix" ]; then
            local fuzzy_result fuzzy_mode
            fuzzy_result=$(printf '%s\n' "$candidates" | python3 -c 'import difflib,sys; q=sys.argv[1].casefold(); items=list(dict.fromkeys(x for line in sys.stdin for x in line.split() if x)); ranked=sorted(((difflib.SequenceMatcher(None,q,x.casefold()).ratio(),x) for x in items),key=lambda p:(-p[0],p[1].casefold()));
if not ranked: raise SystemExit(0)
best=ranked[0][0]; second=ranked[1][0] if len(ranked)>1 else 0; close=[x for score,x in ranked if score >= 0.45][:10]
if best >= 0.45 and best-second>=0.08: print("SINGLE\t"+ranked[0][1])
elif close: print("MULTI\t"+"\t".join(close))' "$prefix" 2>/dev/null)
            fuzzy_mode="${fuzzy_result%%$'\t'*}"
            if [[ "$fuzzy_result" == SINGLE$'\t'* ]]; then
                _cdbm_autocomplete_clear_suggestions
                candidate="${fuzzy_result#*$'\t'}"
                if [ "$conn_flag" = "true" ]; then new_left="${left%"$current"}--conn=$candidate "; else new_left="${left%"$prefix"}$candidate "; fi
                READLINE_LINE="$new_left$right"
                READLINE_POINT=${#new_left}
            elif [[ "$fuzzy_result" == MULTI$'\t'* ]]; then
                IFS=$'\t' read -r -a matches <<< "${fuzzy_result#*$'\t'}"
                _cdbm_autocomplete_print_suggestions "${matches[@]}"
                READLINE_LINE="$left$right"
                READLINE_POINT=${#left}
            fi
            return
        fi
        if [ "${#matches[@]}" -eq 1 ]; then
            printf '\033[J' >&2
            if [ "$conn_flag" = "true" ]; then
                new_left="${left%"$current"}--conn=${matches[0]} "
            else
                new_left="${left%"$prefix"}${matches[0]} "
            fi
            READLINE_LINE="$new_left$right"
            READLINE_POINT=${#new_left}
        elif [ "${#matches[@]}" -gt 1 ]; then
            _cdbm_autocomplete_print_suggestions "${matches[@]}"
            READLINE_LINE="$left$right"
            READLINE_POINT=${#left}
        fi
    fi
}
_CDBM_SUGGESTIONS_VISIBLE="false"

_cdbm_autocomplete_clear_suggestions() {
    if [ "$_CDBM_SUGGESTIONS_VISIBLE" = "true" ]; then
        _CDBM_SUGGESTIONS_VISIBLE="false"
        printf '\033[s\033[B\r\033[J\033[u' >&2
    fi
}

_cdbm_autocomplete_insert_character() {
    local code="$1" character
    printf -v character "\\$(printf '%03o' "$code")"
    _cdbm_autocomplete_clear_suggestions
    READLINE_LINE="${READLINE_LINE:0:READLINE_POINT}${character}${READLINE_LINE:READLINE_POINT}"
    READLINE_POINT=$((READLINE_POINT + 1))
}

_cdbm_autocomplete_backspace() {
    _cdbm_autocomplete_clear_suggestions
    if [ "$READLINE_POINT" -gt 0 ]; then
        READLINE_LINE="${READLINE_LINE:0:READLINE_POINT-1}${READLINE_LINE:READLINE_POINT}"
        READLINE_POINT=$((READLINE_POINT - 1))
    fi
}

_cdbm_autocomplete_delete_forward() {
    _cdbm_autocomplete_clear_suggestions
    if [ "$READLINE_POINT" -lt "${#READLINE_LINE}" ]; then
        READLINE_LINE="${READLINE_LINE:0:READLINE_POINT}${READLINE_LINE:READLINE_POINT+1}"
    fi
}

_cdbm_autocomplete_kill_line() {
    _cdbm_autocomplete_clear_suggestions
    READLINE_LINE=""
    READLINE_POINT=0
}

_cdbm_autocomplete_kill_word() {
    _cdbm_autocomplete_clear_suggestions
    local left="${READLINE_LINE:0:READLINE_POINT}"
    local right="${READLINE_LINE:READLINE_POINT}"
    left="${left%"${left##*[![:space:]]}"}"
    left="${left%"${left##*[[:space:]]}"}"
    READLINE_LINE="$left$right"
    READLINE_POINT=${#left}
}

bind 'set enable-bracketed-paste off' 2>/dev/null || true
bind 'set enable-meta-key on' 2>/dev/null || true
bind -x '"\C-i": _cdbm_autocomplete_complete' 2>/dev/null || true
bind -x '"\C-h": _cdbm_autocomplete_backspace' 2>/dev/null || true
bind -x '"\C-?": _cdbm_autocomplete_backspace' 2>/dev/null || true
bind -x '"\C-d": _cdbm_autocomplete_delete_forward' 2>/dev/null || true
bind -x '"\e[3~": _cdbm_autocomplete_delete_forward' 2>/dev/null || true
bind -x '"\C-u": _cdbm_autocomplete_kill_line' 2>/dev/null || true
bind -x '"\C-w": _cdbm_autocomplete_kill_word' 2>/dev/null || true
bind -x '"\e[200~": _cdbm_autocomplete_clear_suggestions' 2>/dev/null || true
bind -x '"\e[0~": _cdbm_autocomplete_clear_suggestions' 2>/dev/null || true
bind '"\e[999~": accept-line' 2>/dev/null || true
bind '"\C-m": "\e[0~\e[999~"' 2>/dev/null || true
bind '"\C-j": "\e[0~\e[999~"' 2>/dev/null || true

for _cdbm_key_code in {32..126}; do
    printf -v _cdbm_key_seq '\\%03o' "$_cdbm_key_code"
    bind -x "\"${_cdbm_key_seq}\": _cdbm_autocomplete_insert_character $_cdbm_key_code" 2>/dev/null || true
done
unset _cdbm_key_code 

_cdbm_bootstrap_notice=$(_dbm_python --bootstrap) || {
    printf '%b\n' "${RED}Error: CDBM bootstrap could not complete; integrity monitoring was not started.${NC}" >&2
    exit 1
}
_cdbm_protect_pid=""
if [ -f "$SCRIPT_FILE" ]; then
    _dbm_python --integrity-watch >/dev/null 2>&1 &
    _cdbm_protect_pid=$!
fi
show_banner
printf '%b\n\n' "${GREEN}${_cdbm_bootstrap_notice}${NC}"
load_database_history

_DBM_REPAIR_PID=""
if [ "$(basename -- "$SCRIPT_FILE")" = "cdbm" ]; then
    ( while :; do sleep 60; _dbm_python --auto-repair >/dev/null 2>&1 || true; done ) &
    _DBM_REPAIR_PID=$!
    trap _cdbm_runtime_cleanup EXIT INT TERM
fi

while true; do
    line=""
    printf -v _dbm_prompt '%b' "\001${CYAN}\002${HOST}\001${NC}\002@\001${BLUE}\002${CURRENT_DB}\001${NC}\002 -> "
    if ! IFS= read -e -r -p "$_dbm_prompt" line; then
        _cdbm_autocomplete_clear_suggestions
        printf '%b\n' "${GREEN}Exiting. Goodbye!${NC}"
        exit 0
    fi
    _cdbm_autocomplete_clear_suggestions
    line=$(trim_text "$line")
    [ -z "$line" ] && continue
    if is_registered_command_line "$line"; then save_database_history "$line"; fi

    OLD_IFS="$IFS"
    IFS='|' read -r -a command_items <<< "$line"
    IFS="$OLD_IFS"

    for cmd_item in "${command_items[@]}"; do
        cmd_item=$(trim_text "$cmd_item")
        [ -z "$cmd_item" ] && continue
        command="${cmd_item%%[[:space:]]*}"
        if [ "$command" = "$cmd_item" ]; then
            args=""
        else
            args="${cmd_item#"$command"}"
            args=$(trim_text "$args")
        fi

        case "$command" in
            --install|--update|--repair|--uninstall)
                printf '%b\n' "${RED}Lifecycle flags cannot run inside the interactive CLI. Run 'cdbm $command' from the system shell.${NC}"
                ;;
            exit|quit)
                printf '%b\n' "${GREEN}Exiting. Goodbye!${NC}"
                exit 0
                ;;
            help)
                help_page="${args#--page=}"
                if [[ "$args" == --page=* ]]; then show_help "$help_page"; elif [ -z "$args" ]; then show_help 1; else printf '%b\n' "${RED}Error: Usage: help [--page=1|2]${NC}"; fi
                ;;
            clear)
                clear
                ;;
            use)
                use_name="$args"
                use_name="${use_name#\"}"; use_name="${use_name%\"}"
                use_name="${use_name#\'}"; use_name="${use_name%\'}"
                if [ -z "$use_name" ]; then
                    printf '%b\n' "${RED}Error: Database name required. Usage: use <name>${NC}"
                elif [ ! -f "db_manage/database/$use_name/$use_name.db" ]; then
                    printf '%b\n' "${RED}Error: Database '$use_name' does not exist.${NC}"
                else
                    _dbm_python "$CURRENT_DB" use "$(printf '%q' "$use_name" | sed "s/^'//;s/'$//")"
                    if [ $? -eq 0 ]; then CURRENT_DB="$use_name"; load_database_history; fi
                fi
                ;;
            system_terminate)
                _dbm_python "$CURRENT_DB" "$command" "$args"
                if [ "$CURRENT_DB" != "none" ] && [ ! -f "db_manage/database/$CURRENT_DB/$CURRENT_DB.db" ]; then
                    CURRENT_DB="none"
                    load_database_history
                fi
                show_banner
                ;;
            drop_database)
                _dbm_python "$CURRENT_DB" "$command" "$args"
                if [ "$CURRENT_DB" != "none" ] && [ ! -f "db_manage/database/$CURRENT_DB/$CURRENT_DB.db" ]; then
                    CURRENT_DB="none"
                    load_database_history
                fi
                ;;
            rename_database)
                _old_name="${args%%[[:space:]]*}"
                _new_name="${args#"$_old_name"}"
                _new_name=$(trim_text "$_new_name")
                _old_name="${_old_name#\"}"; _old_name="${_old_name%\"}"
                _new_name="${_new_name#\"}"; _new_name="${_new_name%\"}"
                _dbm_python "$CURRENT_DB" "$command" "$args"
                if [ "$CURRENT_DB" = "$_old_name" ] && [ -f "db_manage/database/$_new_name/$_new_name.db" ]; then
                    CURRENT_DB="$_new_name"
                    load_database_history
                fi
                ;;
            *)
                _dbm_python "$CURRENT_DB" "$command" "$args"
                _rc=$?
                if [ "$_rc" -eq 2 ]; then
                    printf '%b\n' "${RED}Unknown command: '$command'. Type 'help' for available commands.${NC}"
                fi
                ;;
        esac
    done
done

# The following here-document is a protected payload: it is Python source code,
# not a second file. _dbm_python extracts it from this .sh file at run time.
: <<'__DB_MANAGER_PYTHON_PAYLOAD__'
#__DBM_PYTHON_BEGIN__
#!/usr/bin/env python3
from __future__ import annotations
import contextlib
import copy
import ast
import ctypes
import ctypes.util
import secrets
import ssl
import csv
import base64
import binascii
import decimal
import io
import datetime as dt
import fcntl
import getpass
import hashlib
import html
import hmac
import ipaddress
import collections
import stat
import http.server
import json
import os
import operator
import pathlib
import pwd
import re
import shlex
import shutil
import sqlite3
import signal
import socket
import subprocess
import sys
import tarfile
import tempfile
import threading
import time
import urllib.parse
import urllib.request
import urllib.error
import uuid
import xml.etree.ElementTree as ET
from typing import Any

# The Python implementation is embedded inside the distributed Bash file.
# Bash passes its absolute path through DB_MANAGER_SCRIPT so API/backup workers
# can relaunch this same single file without an external Python module.
SHELL_SCRIPT = pathlib.Path(os.environ.get("DB_MANAGER_SCRIPT", os.path.abspath(sys.argv[0]))).resolve()
try:
    _dbm_tty_in = open("/dev/tty", "r", encoding="utf-8", errors="replace")
    if _dbm_tty_in.isatty():
        sys.stdin = _dbm_tty_in
except OSError:
    pass

PROJECT_ROOT = pathlib.Path(os.environ.get("DB_MANAGER_ROOT", pathlib.Path.cwd())).expanduser().resolve()
ROOT = PROJECT_ROOT / "db_manage"
DB_ROOT = ROOT / "database"
_STATE_HOME_DEFAULT = pathlib.Path.home() / ".local" / "state"
_STATE_HOME_RAW = pathlib.Path(os.environ.get("XDG_STATE_HOME", _STATE_HOME_DEFAULT)).expanduser()
_PROJECT_ROOT_ID = hashlib.sha256(os.fsencode(str(PROJECT_ROOT))).hexdigest()
_state_candidates = [
    _STATE_HOME_RAW if _STATE_HOME_RAW.is_absolute() else _STATE_HOME_DEFAULT,
    _STATE_HOME_DEFAULT,
    pathlib.Path("/var/tmp") / f"custom-db-manager-{os.getuid()}",
    pathlib.Path("/tmp") / f"custom-db-manager-{os.getuid()}",
]
_STATE_HOME = None
for _candidate in _state_candidates:
    _candidate = pathlib.Path(os.path.abspath(str(_candidate)))
    try:
        if os.path.commonpath((str(PROJECT_ROOT), str(_candidate))) != str(PROJECT_ROOT):
            _STATE_HOME = _candidate
            break
    except ValueError:
        _STATE_HOME = _candidate
        break
if _STATE_HOME is None:
    raise RuntimeError("Unable to place integrity state outside the resolved project root.")
cdbm_protect_state_root = _STATE_HOME / "custom-db-manager" / "integrity" / _PROJECT_ROOT_ID
CDBM_PURGE_STATE_ROOT = _STATE_HOME / "custom-db-manager" / "purge" / _PROJECT_ROOT_ID
CDBM_VAULT_STATE_ROOT = _STATE_HOME / "custom-db-manager" / "vault" / _PROJECT_ROOT_ID
CDBM_API_LOG_STATE_ROOT = _STATE_HOME / "custom-db-manager" / "api-logs" / _PROJECT_ROOT_ID
_CDBM_SECRET_LOCAL = threading.local()
_CDBM_SECRET_TOKEN_PATTERN = re.compile(r"cdbm-sec-ref:[A-Za-z0-9_-]{32,128}")


class _CDBMSecretBuffer(bytearray):
    def __str__(self) -> str:
        return self.decode("utf-8", errors="strict")


def _cdbm_secret_state() -> dict[str, Any] | None:
    return getattr(_CDBM_SECRET_LOCAL, "state", None)


def _cdbm_secret_register_buffer(value: bytes | bytearray, *, transport: bool = False) -> _CDBMSecretBuffer:
    state = _cdbm_secret_state()
    if state is None:
        state = {"depth": 0, "buffers": [], "transport_buffers": [], "references": {}}
        _CDBM_SECRET_LOCAL.state = state
    buffer = _CDBMSecretBuffer(value)
    state["buffers"].append(buffer)
    if transport:
        state.setdefault("transport_buffers", []).append(buffer)
    return buffer


def _cdbm_secret_buffer_checkpoint() -> int:
    state = _cdbm_secret_state()
    return len(state.get("transport_buffers", [])) if state else 0


def _cdbm_secret_wipe_transport_since(checkpoint: int) -> None:
    state = _cdbm_secret_state()
    if not state:
        return
    buffers = state.setdefault("transport_buffers", [])
    checkpoint = max(0, min(int(checkpoint), len(buffers)))
    selected = buffers[checkpoint:]
    for buffer in selected:
        if isinstance(buffer, bytearray):
            buffer[:] = b"\x00" * len(buffer)
    del buffers[checkpoint:]


def _cdbm_redact_text(value: Any) -> str:
    text = str(value)
    state = _cdbm_secret_state()
    if not state:
        return text
    candidates: list[str] = []
    for buffer in state.get("buffers", []):
        if buffer:
            with contextlib.suppress(UnicodeError):
                candidates.append(bytes(buffer).decode("utf-8", errors="strict"))
    candidates.extend(str(token) for token in state.get("references", {}))
    for secret in sorted({item for item in candidates if item}, key=len, reverse=True):
        text = text.replace(secret, "[REDACTED-SECRET]")
    return text


def _cdbm_redact_object(value: Any) -> Any:
    if isinstance(value, str):
        return _cdbm_redact_text(value)
    if isinstance(value, bytes):
        return _cdbm_redact_text(value.decode("utf-8", errors="replace"))
    if isinstance(value, dict):
        return {_cdbm_redact_text(key): _cdbm_redact_object(item) for key, item in value.items()}
    if isinstance(value, list):
        return [_cdbm_redact_object(item) for item in value]
    if isinstance(value, tuple):
        return tuple(_cdbm_redact_object(item) for item in value)
    return value


@contextlib.contextmanager
def _cdbm_secret_execution_scope():
    state = _cdbm_secret_state()
    owner = state is None or int(state.get("depth", 0)) == 0
    if state is None:
        state = {"depth": 0, "buffers": [], "transport_buffers": [], "references": {}}
        _CDBM_SECRET_LOCAL.state = state
    buffer_checkpoint = len(state["buffers"])
    state["depth"] += 1
    try:
        yield
    except BaseException as exc:
        sanitized = _cdbm_redact_text(str(exc))
        if sanitized != str(exc):
            exc.args = (sanitized,)
        raise
    finally:
        state["depth"] -= 1
        current_buffers = state["buffers"][buffer_checkpoint:]
        if owner and state["depth"] == 0:
            for buffer in state["buffers"]:
                if isinstance(buffer, bytearray):
                    buffer[:] = b"\x00" * len(buffer)
            state["buffers"].clear()
            state["transport_buffers"].clear()
            state["references"].clear()
            with contextlib.suppress(AttributeError):
                del _CDBM_SECRET_LOCAL.state
        else:
            current_ids = {id(buffer) for buffer in current_buffers}
            for buffer in current_buffers:
                if isinstance(buffer, bytearray):
                    buffer[:] = b"\x00" * len(buffer)
            del state["buffers"][buffer_checkpoint:]
            state["transport_buffers"] = [buffer for buffer in state.get("transport_buffers", [])
                                          if id(buffer) not in current_ids]


class _CDBMRedactingStream:
    def __init__(self, stream: Any):
        self._stream = stream

    def write(self, value: str) -> int:
        return self._stream.write(_cdbm_redact_text(value))

    def writelines(self, values: Any) -> None:
        self._stream.writelines(_cdbm_redact_text(value) for value in values)

    def __getattr__(self, name: str) -> Any:
        return getattr(self._stream, name)


if not isinstance(sys.stdout, _CDBMRedactingStream):
    sys.stdout = _CDBMRedactingStream(sys.stdout)
if not isinstance(sys.stderr, _CDBMRedactingStream):
    sys.stderr = _CDBMRedactingStream(sys.stderr)

RESET = "\033[0m"
RED = "\033[0;31m"
GREEN = "\033[0;32m"
BLUE = "\033[0;34m"
YELLOW = "\033[1;33m"
CYAN = "\033[0;36m"
GRAY = "\033[0;90m"
BOLD = "\033[1m"

def _proc_identity(pid: int) -> tuple[int, str] | None:
    try:
        raw = pathlib.Path(f"/proc/{pid}/stat").read_text(encoding="utf-8")
        close = raw.rfind(")")
        fields = raw[close + 2:].split()
        start_ticks = int(fields[19])
        executable = str(pathlib.Path(f"/proc/{pid}/exe").resolve())
        return start_ticks, executable
    except (OSError, ValueError, IndexError):
        return None

def _proc_arguments(pid: int) -> list[str]:
    try:
        return [item.decode("utf-8", errors="replace") for item in pathlib.Path(f"/proc/{pid}/cmdline").read_bytes().split(b"\0") if item]
    except OSError:
        return []

class _RuntimeAuthority:
    def __init__(self) -> None:
        self._nonce = os.urandom(32)
        self._seal = hmac.new(self._nonce, b"custom-db-manager-internal-write-v1", hashlib.sha256).digest()
        self.pid = os.getpid()
        self.parent_pid = os.getppid()
        self.self_identity = _proc_identity(self.pid)
        self.parent_identity = _proc_identity(self.parent_pid)
        self.script_path = SHELL_SCRIPT.resolve()
        self.script_hash = self._hash_script()
        self.interpreter_path = str(pathlib.Path("/proc/self/exe").resolve())

    def _hash_script(self) -> str:
        return hashlib.sha256(self.script_path.read_bytes()).hexdigest()

    def verify(self) -> bool:
        try:
            if not hmac.compare_digest(self._seal, hmac.new(self._nonce, b"custom-db-manager-internal-write-v1", hashlib.sha256).digest()):
                return False
            if os.getpid() != self.pid or os.getppid() != self.parent_pid:
                return False
            if _proc_identity(self.pid) != self.self_identity or _proc_identity(self.parent_pid) != self.parent_identity:
                return False
            if str(pathlib.Path("/proc/self/exe").resolve()) != self.interpreter_path:
                return False
            if not self.parent_identity or pathlib.Path(self.parent_identity[1]).name not in {"bash", "bash5"}:
                return False
            parent_args = _proc_arguments(self.parent_pid)
            script_found = False
            for argument in parent_args:
                with contextlib.suppress(OSError, RuntimeError):
                    if pathlib.Path(argument).resolve() == self.script_path:
                        script_found = True
                        break
            if not script_found or not self.script_path.is_file():
                return False
            return hmac.compare_digest(self._hash_script(), self.script_hash)
        except (OSError, RuntimeError, ValueError):
            return False

    def authorize_write(self) -> None:
        if not self.verify():
            raise PermissionError("Internal runtime authentication failed; the write operation was rejected.")

_RUNTIME_AUTHORITY = _RuntimeAuthority()
_CDBM_CONTROLLED_RESTORE = False

def _runtime_authorize_write() -> None:
    if _CDBM_CONTROLLED_RESTORE:
        return
    _RUNTIME_AUTHORITY.authorize_write()


_cdbm_protect_audit_local = threading.local()
_cdbm_protect_auth_fd: int | None = None
_CDBM_MUTATION_LOCAL = threading.local()


def _cdbm_protect_operation_note_paths(paths: list[Any], access: str) -> None:
    state = getattr(_CDBM_MUTATION_LOCAL, "state", None)
    if not isinstance(state, dict):
        return
    target = state["writes"] if access in {"content", "metadata"} else state["reads"]
    for value in paths:
        relative = _cdbm_protect_normalize_audit_path(value)
        if relative:
            target.add(relative)


def _cdbm_is_workspace_log_path(value: Any) -> bool:
    relative = _cdbm_protect_normalize_audit_path(value)
    if not relative:
        return False
    parts = pathlib.PurePosixPath(relative).parts
    return (len(parts) >= 5 and parts[0:2] == ("db_manage", "database")
            and parts[3] == "workspace" and pathlib.PurePosixPath(relative).suffix.casefold() == ".log")


def _cdbm_protect_normalize_audit_path(value: Any) -> str | None:
    if not isinstance(value, (str, bytes, os.PathLike)):
        return None
    try:
        raw = os.fsdecode(os.fspath(value))
        if not raw or "\x00" in raw:
            return None
        absolute = os.path.abspath(raw)
        root = os.path.abspath(str(PROJECT_ROOT))
        if os.path.commonpath((root, absolute)) != root:
            return None
        relative = os.path.relpath(absolute, root).replace(os.sep, "/")
        if relative in {"", "."}:
            return "@root"
        if any(part in {"", ".", ".."} for part in pathlib.PurePosixPath(relative).parts):
            return None
        return relative
    except (OSError, TypeError, ValueError):
        return None


def _cdbm_protect_record_authorized_paths(paths: list[Any], kind: str, event: str) -> None:
    global _cdbm_protect_auth_fd
    if getattr(_cdbm_protect_audit_local, "active", False):
        return
    _cdbm_protect_operation_note_paths(paths, kind)
    normalized = sorted({item for value in paths if (item := _cdbm_protect_normalize_audit_path(value)) is not None})
    if not normalized:
        return
    expectations: dict[str, dict[str, Any]] = {}
    if event == "os.rename" and len(paths) >= 2:
        destination = _cdbm_protect_normalize_audit_path(paths[1])
        try:
            source = pathlib.Path(os.fsdecode(os.fspath(paths[0])))
            source_info = source.lstat()
            if destination and stat.S_ISREG(source_info.st_mode) and not stat.S_ISLNK(source_info.st_mode):
                digest = hashlib.sha256()
                with source.open("rb") as stream:
                    for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                        digest.update(chunk)
                expectations[destination] = {"kind": "file", "size": source_info.st_size, "sha256": digest.hexdigest()}
            elif destination and stat.S_ISDIR(source_info.st_mode):
                expectations[destination] = {"kind": "dir"}
            elif destination and stat.S_ISLNK(source_info.st_mode):
                expectations[destination] = {"kind": "symlink", "target": os.readlink(source)}
        except (OSError, TypeError, ValueError):
            pass
    _cdbm_protect_audit_local.active = True
    try:
        audit_root = cdbm_protect_state_root
        audit_root.mkdir(mode=0o700, parents=True, exist_ok=True)
        for directory in (audit_root, *audit_root.parents):
            if directory == pathlib.Path(directory.anchor):
                continue
            info = directory.lstat()
            if stat.S_ISLNK(info.st_mode) or not stat.S_ISDIR(info.st_mode):
                raise PermissionError("Integrity state path contains an unsafe directory component.")
        os.chmod(audit_root, 0o700)
        if _cdbm_protect_auth_fd is None:
            flags = os.O_WRONLY | os.O_APPEND | os.O_CREAT | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_CLOEXEC", 0)
            _cdbm_protect_auth_fd = os.open(audit_root / "authorized-writes.jsonl", flags, 0o600)
            os.fchmod(_cdbm_protect_auth_fd, 0o600)
        fcntl.flock(_cdbm_protect_auth_fd, fcntl.LOCK_EX)
        try:
            record = json.dumps({"timestamp": time.time(), "kind": kind, "event": event,
                                 "pid": os.getpid(), "paths": normalized, "expectations": expectations}, separators=(",", ":")).encode("utf-8") + b"\n"
            if os.fstat(_cdbm_protect_auth_fd).st_size > 16 * 1024 * 1024:
                os.ftruncate(_cdbm_protect_auth_fd, 0)
            os.write(_cdbm_protect_auth_fd, record)
        finally:
            fcntl.flock(_cdbm_protect_auth_fd, fcntl.LOCK_UN)
    except OSError:
        pass
    finally:
        _cdbm_protect_audit_local.active = False


def _cdbm_protect_audit_hook(event: str, args: tuple[Any, ...]) -> None:
    if event == "open":
        mode = args[1] if len(args) > 1 else None
        flags = args[2] if len(args) > 2 and isinstance(args[2], int) else 0
        writable_mode = isinstance(mode, str) and any(ch in mode for ch in "wax+")
        writable_flags = bool(flags & (os.O_WRONLY | os.O_RDWR | os.O_CREAT | os.O_TRUNC | os.O_APPEND))
        if writable_mode or writable_flags:
            _runtime_authorize_write()
            _cdbm_protect_record_authorized_paths([args[0]] if args else [], "content", event)
        elif args and _cdbm_is_workspace_log_path(args[0]):
            _cdbm_protect_operation_note_paths([args[0]], "read")
    elif event in {"os.rename", "os.remove", "os.mkdir", "os.rmdir", "os.link", "os.symlink", "os.truncate"}:
        _runtime_authorize_write()
        selected = list(args[:2]) if event in {"os.rename", "os.link"} else ([args[1]] if event == "os.symlink" and len(args) > 1 else list(args[:1]))
        _cdbm_protect_record_authorized_paths(selected, "content", event)
    elif event in {"os.chmod", "os.chown", "os.utime"}:
        _runtime_authorize_write()
        _cdbm_protect_record_authorized_paths(list(args[:1]), "metadata", event)


sys.addaudithook(_cdbm_protect_audit_hook)

# Cross-thread and cross-process synchronization. Each table has its own lock,
# while the lock file is held with flock() so API workers and the CLI coordinate.
_TABLE_LOCKS: dict[str, threading.RLock] = {}
_TABLE_LOCKS_GUARD = threading.Lock()
_CDBM_FILE_LOCK_LOCAL = threading.local()
_CDBM_TABLE_EDIT_LOCAL = threading.local()
_CDBM_FK_OVERRIDE_LOCAL = threading.local()
SHARD_SIZE = 1000
STORAGE_VERSION = 2
INTERCHANGE_FORMAT = "custom-db-manager-interchange"
INTERCHANGE_VERSION = 1
MAX_IMPORT_BYTES = 256 * 1024 * 1024
MAX_IMPORT_ROWS = 1_000_000
APP_VERSION = "1.1.6"
API_VERSION = "1"
CDBM_ADDON_FORMAT = "custom-db-manager-addon"
CDBM_ADDON_FORMAT_VERSION = 1
CDBM_ADDON_CATALOG_API = "https://api.github.com/repos/afonsoinaciocarreira-cmd/custom-db-manager/contents/addons"
CDBM_ADDON_RAW_ROOT = "https://raw.githubusercontent.com/afonsoinaciocarreira-cmd/custom-db-manager/refs/heads/main/addons"
CDBM_ADDON_OPERATION_PERMISSIONS = {
    "database.create": ("create_database", "create"), "database.drop": ("drop_database", "drop"),
    "database.rename": ("rename_database", "rename"), "database.list": ("show_databases", "list"),
    "database.describe": ("describe", "describe"), "database.dump": ("dump_db", "dump"),
    "database.use": ("use", "use"),
    "table.create": ("create_table", "create"), "table.drop": ("drop_table", "drop"),
    "table.rename": ("rename_table", "rename"), "table.list": ("show_tables", "list"),
    "column.create": ("create_column", "create"), "column.drop": ("drop_column", "drop"),
    "column.rename": ("rename_column", "rename"), "column.list": ("show_columns", "list"),
    "index.enable": ("index", "enable"), "index.disable": ("index", "disable"),
    "index.rebuild": ("index", "rebuild"), "index.status": ("index", "status"),
    "record.insert": ("insert_into", "insert"), "record.select": ("select_from", "select"),
    "record.search": ("search", "search"), "record.update": ("update", "update"),
    "record.delete_all": ("delete_from", "delete_all"), "record.delete_matching": ("delete_record", "delete_matching"),
    "data.import": ("import", "import"), "data.export": ("export", "export"),
    "backup.create": ("backup", "create"), "backup.list": ("backups", "list"),
    "backup.restore": ("backup_restore", "restore"), "backup.delete": ("backup_delete", "delete"),
    "backup.schedule": ("backup_schedule", "schedule"), "backup.configure": ("backup_configs", "configure"),
    "api.status": ("api_status", "status"), "api.start": ("api_start", "start"),
    "api.stop": ("api_stop", "stop"), "api.delete": ("api_delete", "delete"),
    "api.request": ("api_request", "request"), "api.setup": ("api_setup", "setup"),
    "api.edit": ("api_edit", "edit"), "api.permissions": ("api_permissions", "permissions"),
    "api.key_add": ("api_key", "key_add"), "api.key_remove": ("api_key", "key_remove"),
    "api.key_list": ("api_key", "key_list"),
    "webhook.list": ("webhook_list", "list"), "webhook.status": ("webhook_status", "status"),
    "webhook.start": ("webhook_start", "start"), "webhook.stop": ("webhook_stop", "stop"),
    "webhook.delete": ("webhook_delete", "delete"), "webhook.test": ("webhook_test", "test"),
    "webhook.setup": ("webhook_setup", "setup"), "webhook.edit": ("webhook_edit", "edit"),
    "webhook.configure": ("webhook_configs", "configure"), "webhook.secret_add": ("webhook_secret", "secret_add"),
    "webhook.secret_remove": ("webhook_secret", "secret_remove"), "webhook.secret_list": ("webhook_secret", "secret_list"),
    "webhook.events": ("webhook_events", "events"), "webhook.emit": (None, "emit"),
    "webhook.transform": (None, "transform"),
    "conn.status": ("conn_status", "status"), "conn.delete": ("conn_delete", "delete"),
    "conn.test": ("conn_test", "test"), "conn.setup": ("conn_setup", "setup"),
    "conn.edit": ("conn_edit", "edit"), "conn.configure": ("conn_configs", "configure"),
    "conn.list": ("conn_list", "list"), "conn.secret_add": ("conn_secret", "secret_add"),
    "conn.secret_remove": ("conn_secret", "secret_remove"), "conn.secret_list": ("conn_secret", "secret_list"),
    "conn.execute": (None, "execute"),
    "addon.list": ("addon_list", "list"), "addon.status": ("addon_status", "status"),
    "addon.start": ("addon_start", "start"), "addon.stop": ("addon_stop", "stop"),
    "addon.delete": ("addon_delete", "delete"), "addon.install": ("addon_install", "install"),
    "addon.enable": ("addon_enable", "enable"), "addon.disable": ("addon_disable", "disable"),
    "addon.configure": ("addon_configs", "configure"), "addon.secret_add": ("addon_secret", "secret_add"),
    "addon.secret_remove": ("addon_secret", "secret_remove"), "addon.secret_list": ("addon_secret", "secret_list"),
    "system.terminate": ("system_terminate", "terminate"), "system.process_list": ("system_process", "process_list"),
    "system.process_kill": ("system_process", "process_kill"), "system.storage_usage": ("storage_usage", "storage_usage"),
    "server.list": ("server_list", "list"), "server.status": ("server_status", "status"),
    "server.setup": ("server_setup", "setup"), "server.edit": ("server_edit", "edit"),
    "server.delete": ("server_delete", "delete"), "server.configure": ("server_configs", "configure"),
    "server.secret_add": ("server_secret", "secret_add"), "server.secret_remove": ("server_secret", "secret_remove"),
    "server.secret_list": ("server_secret", "secret_list"), "server.logs": ("server_logs", "logs"),
    "server.cli": ("server_cli", "cli"),
    "directory.create": ("create_dir", "create"), "directory.drop": ("drop_dir", "drop"),
    "directory.move": ("move_dir", "move"), "directory.rename": ("rename_dir", "rename"),
    "directory.show": ("show_dir", "show"), "directory.configure": ("config_dir", "configure"),
    "file.create": ("create_file", "create"), "file.drop": ("drop_file", "drop"),
    "file.move": ("move_file", "move"), "file.rename": ("rename_file", "rename"),
    "file.show": ("show_files", "show"), "file.edit": ("edit_file", "edit"),
    "file.configure": ("config_files", "configure"),
    "secret.read": (None, "secret_read"), "addon.config_read": (None, "config_read"),
    "addon.config_write": (None, "config_write"), "addon.cli": (None, "cli"),
    "bot.worker": (None, "worker"),
}
CDBM_ADDON_PERMISSIONS = frozenset(CDBM_ADDON_OPERATION_PERMISSIONS)
CDBM_ADDON_LEGACY_PERMISSIONS = frozenset({"database.read", "database.write", "secrets.read",
    "filesystem.read", "filesystem.write", "config.read", "config.write", "webhook.emit",
    "webhook.transform", "addon.cli", "bot.worker"})

_CDBM_LEGACY_PERMISSION_EXPANSIONS = {
    "database.read": {"database.list", "database.describe", "database.dump", "database.use", "table.list",
        "column.list", "record.select", "record.search", "index.status", "backup.list", "api.status",
        "webhook.list", "webhook.status", "conn.status", "conn.list", "addon.list", "addon.status",
        "system.process_list", "system.storage_usage", "server.list", "server.status", "server.logs", "directory.show", "file.show"},
    "database.write": {"database.create", "database.drop", "database.rename", "table.create", "table.drop", "table.rename",
        "column.create", "column.drop", "column.rename", "index.enable", "index.disable", "index.rebuild",
        "record.insert", "record.update", "record.delete_all", "record.delete_matching", "data.import", "data.export"},
    "filesystem.read": {"directory.show", "file.show"},
    "filesystem.write": {name for name in CDBM_ADDON_OPERATION_PERMISSIONS if name.startswith(("directory.", "file.")) and name not in {"directory.show", "file.show"}},
    "secrets.read": {"secret.read"}, "config.read": {"addon.config_read"},
    "config.write": {"addon.config_write"},
    "webhook.emit": {"webhook.emit"}, "webhook.transform": {"webhook.transform"},
    "addon.cli": {"addon.cli"}, "bot.worker": {"bot.worker"},
}

def _addon_expand_permissions(values: Any) -> set[str]:
    if not isinstance(values, (list, tuple, set)):
        raise ValueError("Addon permissions must be a sequence of permission identifiers.")
    expanded: set[str] = set()
    for value in values:
        if not isinstance(value, str):
            raise ValueError("Addon permission identifiers must be strings.")
        if value in CDBM_ADDON_LEGACY_PERMISSIONS:
            expanded.update(_CDBM_LEGACY_PERMISSION_EXPANSIONS.get(value, {value}))
        elif value in CDBM_ADDON_PERMISSIONS:
            expanded.add(value)
        else:
            raise ValueError(f"Unsupported addon permission: {value!r}.")
    return expanded

ADDON_ROOT = ROOT / "addons"
ADDON_REGISTRY = ADDON_ROOT / "registry.json"
_ADDON_SECRET_PREFIX = b"CDBM-ENC-V1\n"
_ADDON_SECRET_GCM_PREFIX = b"CDBM-ADDON-ENC-GCM-V1\n"
_ADDON_MAX_PACKAGE_BYTES = 2 * 1024 * 1024
_ADDON_MAX_PAYLOAD_BYTES = 1024 * 1024
_ADDON_DEFAULT_EVENTS = ["database.*", "table.*", "column.*", "index.*", "record.*", "data.*", "backup.*", "api.*", "webhook.*", "conn.*", "server.*", "system.*"]
WEBHOOK_EVENT_CATALOG = {
    "database.created", "database.create_failed", "database.selected", "database.select_failed",
    "database.renamed", "database.rename_failed", "database.dropped", "database.drop_failed",
    "database.dumped", "database.dump_failed", "database.listed", "database.list_failed", "database.described", "database.describe_failed",
    "table.created", "table.create_failed", "table.renamed", "table.rename_failed",
    "table.dropped", "table.drop_failed", "table.truncated", "table.truncate_failed",
    "table.listed", "table.query_failed",
    "column.created", "column.create_failed", "column.renamed", "column.rename_failed",
    "column.dropped", "column.drop_failed", "column.listed", "column.list_failed",
    "index.enabled", "index.enable_failed", "index.disabled", "index.disable_failed",
    "index.rebuilt", "index.rebuild_failed", "index.status_checked", "index.operation_failed",
    "record.inserted", "record.insert_failed", "record.queried", "record.query_failed",
    "record.searched", "record.search_failed", "record.updated", "record.update_failed",
    "record.deleted", "record.delete_failed",
    "data.import_started", "data.imported", "data.import_failed", "data.export_started",
    "data.exported", "data.export_failed", "data.dry_run_completed", "data.validation_failed",
    "backup.created", "backup.failed", "backup.listed", "backup.list_failed",
    "backup.restored", "backup.restore_failed", "backup.deleted", "backup.delete_failed",
    "backup.schedule_updated", "backup.schedule_update_failed", "backup.config_updated",
    "backup.config_update_failed", "backup.integrity_verified", "backup.integrity_failed",
    "api.configured", "api.configuration_failed", "api.updated", "api.update_failed",
    "api.started", "api.start_failed", "api.stopped", "api.stop_failed", "api.deleted",
    "api.delete_failed", "api.permissions_updated", "api.permission_update_failed",
    "api.key_added", "api.key_add_failed", "api.key_removed", "api.key_remove_failed",
    "api.auth_failed", "api.rate_limited", "api.request_succeeded", "api.request_failed", "api.status_checked", "api.status_failed", "api.key_listed", "api.key_list_failed", "api.operation_failed",
    "api.remote_access_enabled", "api.remote_access_disabled", "api.remote_access_failed",
    "webhook.ping", "webhook.added", "webhook.create_failed", "webhook.updated",
    "webhook.update_failed", "webhook.removed", "webhook.delete_failed",
    "webhook.secret_added", "webhook.secret_add_failed", "webhook.secret_removed",
    "webhook.secret_remove_failed", "webhook.secret_listed", "webhook.events_updated", "webhook.test_queued",
    "webhook.status_checked", "webhook.status_failed", "webhook.listed", "webhook.list_failed", "webhook.secret_list_failed", "webhook.start_failed",
    "webhook.stop_failed", "webhook.test_failed", "webhook.operation_failed", "webhook.config_checked",
    "conn.created", "conn.create_failed", "conn.updated", "conn.update_failed",
    "conn.deleted", "conn.delete_failed", "conn.tested", "conn.test_failed",
    "conn.status_checked", "conn.status_failed", "conn.listed", "conn.list_failed", "conn.config_checked", "conn.config_updated", "conn.config_failed",
    "conn.secret_added", "conn.secret_add_failed", "conn.secret_removed", "conn.secret_remove_failed", "conn.secret_listed", "conn.secret_list_failed",
    "conn.handshake_succeeded", "conn.handshake_failed", "conn.remote_command_started",
    "conn.remote_command_succeeded", "conn.remote_command_failed", "conn.operation_failed",
    "system.process_listed", "system.process_list_failed", "system.process_killed", "system.process_kill_failed",
    "system.terminated", "system.terminate_failed",
    "server.registered", "server.setup_failed", "server.updated", "server.update_failed",
    "server.deleted", "server.delete_failed", "server.listed", "server.list_failed",
    "server.status_checked", "server.status_failed", "server.config_checked", "server.config_updated",
    "server.config_failed", "server.secret_added", "server.secret_add_failed",
    "server.secret_removed", "server.secret_remove_failed", "server.secret_listed",
    "server.secret_list_failed", "server.cli_opened", "server.cli_failed",
    "server.logs_queried", "server.logs_query_failed", "server.log_received", "server.alert", "server.delete_cancelled",
    "addon.installed", "addon.install_failed", "addon.enabled", "addon.disabled",
    "addon.started", "addon.start_failed", "addon.stopped", "addon.stop_failed",
    "addon.config_updated", "addon.secret_added", "addon.secret_removed", "addon.deleted",
    "addon.operation_failed",
    "directory.created", "directory.create_failed", "directory.deleted", "directory.delete_failed",
    "directory.moved", "directory.move_failed", "directory.renamed", "directory.rename_failed",
    "directory.listed", "directory.list_failed", "directory.config_updated", "directory.config_failed",
    "file.created", "file.create_failed", "file.deleted", "file.delete_failed",
    "file.moved", "file.move_failed", "file.renamed", "file.rename_failed",
    "file.listed", "file.list_failed", "file.edited", "file.edit_failed",
    "file.config_updated", "file.config_failed",
}
_WEBHOOK_LOG_LOCK = threading.Lock()


_SECRET_FILE_NAMES = {"database.cfg", "secrets.env", "webhook_secrets.json", "conn_secrets.json", "server_secrets.json", "api-key-grace-public.json", "api-key-grace-secret.json"}
_SECRET_FILE_PREFIX = b"CDBM-ENC-V1\n"
_SECRET_GCM_FILE_PREFIX = b"CDBM-ENC-GCM-V1\n"
_SECRET_VALUE_PREFIX = "CDBM-ENC-V1:"
_SECRET_GCM_VALUE_PREFIX = "CDBM-ENC-GCM-V1:"
_BACKUP_GCM_PREFIX = b"CDBM-BACKUP-GCM-V1\n"


def _database_for_secret_path(path: pathlib.Path) -> str | None:
    try:
        relative = path.absolute().relative_to(DB_ROOT.absolute())
        return relative.parts[0] if len(relative.parts) >= 2 else None
    except (ValueError, OSError):
        return None


def _secret_master_path(db: str) -> pathlib.Path:
    return cdbm_engine_dirs(db)["tokens"] / ".secrets_master.key"


def _ensure_secret_master_key(db: str) -> pathlib.Path:
    key_path = _secret_master_path(db)
    key_path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    if key_path.is_symlink():
        raise RuntimeError(f"The local secrets master key must not be a symbolic link: {key_path}")
    if not key_path.exists():
        d = cdbm_engine_dirs(db)
        encrypted_state = False
        for candidate in (d["keys_cfg"], d["secrets_env"], d["webhook_secrets"], d["connection_secrets"], d["server_secrets"], d["cdbm"] / "api-key-grace-public.json", d["cdbm"] / "api-key-grace-secret.json"):
            if candidate.is_file() and candidate.read_bytes().startswith((_SECRET_FILE_PREFIX, _SECRET_GCM_FILE_PREFIX)):
                encrypted_state = True
                break
        if not encrypted_state:
            for api_type in ("public", "secret"):
                cfg = d["api"] / api_type / "api.cfg"
                if cfg.is_file() and any(prefix.encode("ascii") in cfg.read_bytes() for prefix in (_SECRET_VALUE_PREFIX, _SECRET_GCM_VALUE_PREFIX)):
                    encrypted_state = True
                    break
        if encrypted_state:
            raise RuntimeError(
                f"The master key for database '{db}' is missing. Encrypted secrets were left untouched; "
                "restore the original secrets/tokens/.secrets_master.key from a secure external copy."
            )
        key_data = base64.urlsafe_b64encode(os.urandom(48)) + b"\n"
        try:
            fd = os.open(key_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        except FileExistsError:
            pass
        else:
            with os.fdopen(fd, "wb") as stream:
                stream.write(key_data)
                stream.flush()
                os.fsync(stream.fileno())
    if not key_path.is_file():
        raise RuntimeError(f"The local secrets master key is not a regular file: {key_path}")
    os.chmod(key_path, 0o600)
    if not key_path.read_bytes().strip():
        raise RuntimeError(f"The local secrets master key is empty: {key_path}")
    return key_path


def _aes_256_gcm(payload: bytes, password: bytes, decrypt: bool = False) -> bytes:
    library_name = ctypes.util.find_library("crypto")
    if not library_name: raise RuntimeError("OpenSSL libcrypto is required for AES-256-GCM encryption.")
    lib = ctypes.CDLL(library_name)
    void = ctypes.c_void_p
    lib.EVP_CIPHER_CTX_new.restype = void
    lib.EVP_CIPHER_CTX_free.argtypes = [void]
    lib.EVP_aes_256_gcm.restype = void
    lib.EVP_EncryptInit_ex.argtypes = [void, void, void, void, void]
    lib.EVP_DecryptInit_ex.argtypes = [void, void, void, void, void]
    lib.EVP_CIPHER_CTX_ctrl.argtypes = [void, ctypes.c_int, ctypes.c_int, void]
    lib.EVP_EncryptUpdate.argtypes = [void, void, ctypes.POINTER(ctypes.c_int), void, ctypes.c_int]
    lib.EVP_DecryptUpdate.argtypes = [void, void, ctypes.POINTER(ctypes.c_int), void, ctypes.c_int]
    lib.EVP_EncryptFinal_ex.argtypes = [void, void, ctypes.POINTER(ctypes.c_int)]
    lib.EVP_DecryptFinal_ex.argtypes = [void, void, ctypes.POINTER(ctypes.c_int)]
    if decrypt:
        if len(payload) < 44: raise ValueError("AES-256-GCM payload is truncated.")
        salt, nonce, tag, raw = payload[:16], payload[16:28], payload[28:44], payload[44:]
    else:
        salt, nonce, raw = os.urandom(16), os.urandom(12), payload
        tag = b""
    key = hashlib.pbkdf2_hmac("sha256", password, salt, 200000, dklen=32)
    ctx = lib.EVP_CIPHER_CTX_new()
    if not ctx: raise RuntimeError("OpenSSL could not allocate an AES-GCM context.")
    key_buf = ctypes.create_string_buffer(key, len(key))
    nonce_buf = ctypes.create_string_buffer(nonce, len(nonce))
    try:
        cipher = lib.EVP_aes_256_gcm()
        init = lib.EVP_DecryptInit_ex if decrypt else lib.EVP_EncryptInit_ex
        if init(ctx, cipher, None, None, None) != 1: raise RuntimeError("AES-GCM cipher initialization failed.")
        if lib.EVP_CIPHER_CTX_ctrl(ctx, 0x9, len(nonce), None) != 1: raise RuntimeError("AES-GCM nonce configuration failed.")
        if init(ctx, None, None, key_buf, nonce_buf) != 1: raise RuntimeError("AES-GCM key initialization failed.")
        output = bytearray()
        for offset in range(0, len(raw), 1024 * 1024):
            chunk = raw[offset:offset + 1024 * 1024]
            source = ctypes.create_string_buffer(chunk, len(chunk))
            target = ctypes.create_string_buffer(len(chunk) + 32)
            written = ctypes.c_int(0)
            update = lib.EVP_DecryptUpdate if decrypt else lib.EVP_EncryptUpdate
            if update(ctx, target, ctypes.byref(written), source, len(chunk)) != 1:
                raise RuntimeError("AES-GCM data processing failed.")
            output.extend(target.raw[:written.value])
        final_buffer = ctypes.create_string_buffer(32)
        final_written = ctypes.c_int(0)
        if decrypt:
            tag_buf = ctypes.create_string_buffer(tag, len(tag))
            if lib.EVP_CIPHER_CTX_ctrl(ctx, 0x11, len(tag), tag_buf) != 1:
                raise RuntimeError("AES-GCM authentication tag configuration failed.")
            final_ok = lib.EVP_DecryptFinal_ex(ctx, final_buffer, ctypes.byref(final_written))
            if final_ok != 1: raise ValueError("AES-256-GCM authentication failed; data or key is invalid.")
        else:
            if lib.EVP_EncryptFinal_ex(ctx, final_buffer, ctypes.byref(final_written)) != 1:
                raise RuntimeError("AES-GCM finalization failed.")
            tag_buf = ctypes.create_string_buffer(16)
            if lib.EVP_CIPHER_CTX_ctrl(ctx, 0x10, 16, tag_buf) != 1:
                raise RuntimeError("AES-GCM authentication tag extraction failed.")
            tag = tag_buf.raw[:16]
        output.extend(final_buffer.raw[:final_written.value])
        return bytes(output) if decrypt else salt + nonce + tag + bytes(output)
    finally:
        lib.EVP_CIPHER_CTX_free(ctx)


def _secret_cipher_mode() -> str:
    configured = os.environ.get("CDBM_SECRET_CIPHER", "").strip().lower()
    config_path = ROOT / "runtime" / "secret_cipher.cfg"
    if configured:
        mode = configured
    elif config_path.is_file() and not config_path.is_symlink():
        mode = config_path.read_text(encoding="utf-8", errors="strict").strip().lower()
    else:
        mode = "aes-256-cbc"
    if mode not in {"aes-256-cbc", "aes-256-gcm"}:
        raise ValueError("The configured secret cipher must be aes-256-cbc or aes-256-gcm.")
    return mode


def _openssl_secret(payload: bytes, db: str, decrypt: bool = False) -> bytes:
    key_path = _ensure_secret_master_key(db)
    command = ["openssl", "enc", "-aes-256-cbc", "-salt", "-pbkdf2", "-a", "-A", "-pass", f"file:{key_path}"]
    if decrypt:
        command.insert(2, "-d")
    try:
        result = subprocess.run(command, input=payload, capture_output=True, check=False)
    except FileNotFoundError as exc:
        raise RuntimeError("OpenSSL is required for database secret encryption.") from exc
    if result.returncode:
        message = result.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError("Local secret encryption/decryption failed" + (f": {message}" if message else "."))
    return result.stdout


def _is_whole_encrypted_secret(path: pathlib.Path) -> bool:
    return path.name in _SECRET_FILE_NAMES and _database_for_secret_path(path) is not None


def _encrypt_secret_file_bytes(path: pathlib.Path, payload: bytes) -> bytes:
    if not _is_whole_encrypted_secret(path) or payload.startswith((_SECRET_FILE_PREFIX, _SECRET_GCM_FILE_PREFIX)):
        return payload
    db = _database_for_secret_path(path)
    assert db is not None
    if _secret_cipher_mode() == "aes-256-gcm":
        blob = _aes_256_gcm(payload, _ensure_secret_master_key(db).read_bytes())
        return _SECRET_GCM_FILE_PREFIX + base64.b64encode(blob) + b"\n"
    encrypted = _openssl_secret(payload, db)
    return _SECRET_FILE_PREFIX + encrypted + b"\n"


def _decrypt_secret_file_bytes(path: pathlib.Path, payload: bytes, migrate: bool = True) -> bytes:
    if not _is_whole_encrypted_secret(path):
        return payload
    db = _database_for_secret_path(path)
    assert db is not None
    if payload.startswith(_SECRET_GCM_FILE_PREFIX):
        blob = base64.b64decode(payload[len(_SECRET_GCM_FILE_PREFIX):].strip(), validate=True)
        return _aes_256_gcm(blob, _ensure_secret_master_key(db).read_bytes(), decrypt=True)
    if payload.startswith(_SECRET_FILE_PREFIX):
        return _openssl_secret(payload[len(_SECRET_FILE_PREFIX):].strip(), db, decrypt=True)
    if migrate:
        cdbm_engine_atomic_write_bytes(path, payload, 0o600)
    return payload


def _encrypt_api_config_bytes(path: pathlib.Path, payload: bytes) -> bytes:
    if path.name != "api.cfg" or _database_for_secret_path(path) is None:
        return payload
    db = _database_for_secret_path(path)
    assert db is not None
    lines = payload.decode("utf-8", errors="strict").splitlines()
    result = []
    for line in lines:
        if "=" not in line:
            result.append(line)
            continue
        key, value = line.split("=", 1)
        if key.strip() in {"SecretKey1", "SecretKey2"} and value and not value.startswith((_SECRET_VALUE_PREFIX, _SECRET_GCM_VALUE_PREFIX)):
            if _secret_cipher_mode() == "aes-256-gcm":
                cipher = _aes_256_gcm(value.encode("utf-8"), _ensure_secret_master_key(db).read_bytes())
                value = _SECRET_GCM_VALUE_PREFIX + base64.b64encode(cipher).decode("ascii")
            else:
                cipher = _openssl_secret(value.encode("utf-8"), db)
                value = _SECRET_VALUE_PREFIX + base64.b64encode(cipher).decode("ascii")
        result.append(f"{key}={value}")
    return ("\n".join(result) + ("\n" if lines else "")).encode("utf-8")


def _decrypt_api_config_bytes(path: pathlib.Path, payload: bytes, migrate: bool = True) -> bytes:
    if path.name != "api.cfg" or _database_for_secret_path(path) is None:
        return payload
    db = _database_for_secret_path(path)
    assert db is not None
    lines = payload.decode("utf-8", errors="replace").splitlines()
    result = []
    changed = False
    for line in lines:
        if "=" not in line:
            result.append(line)
            continue
        key, value = line.split("=", 1)
        if key.strip() in {"SecretKey1", "SecretKey2"} and value.startswith(_SECRET_GCM_VALUE_PREFIX):
            cipher = base64.b64decode(value[len(_SECRET_GCM_VALUE_PREFIX):], validate=True)
            value = _aes_256_gcm(cipher, _ensure_secret_master_key(db).read_bytes(), decrypt=True).decode("utf-8")
        elif key.strip() in {"SecretKey1", "SecretKey2"} and value.startswith(_SECRET_VALUE_PREFIX):
            cipher = base64.b64decode(value[len(_SECRET_VALUE_PREFIX):], validate=True)
            value = _openssl_secret(cipher, db, decrypt=True).decode("utf-8")
        elif key.strip() in {"SecretKey1", "SecretKey2"} and value:
            changed = True
        result.append(f"{key}={value}")
    if changed and migrate:
        cdbm_engine_atomic_write_bytes(path, payload, 0o600)
    return ("\n".join(result) + ("\n" if lines else "")).encode("utf-8")


def _read_secret_aware_bytes(path: pathlib.Path) -> bytes:
    payload = path.read_bytes()
    if _is_whole_encrypted_secret(path):
        return _decrypt_secret_file_bytes(path, payload)
    if path.name == "api.cfg" and _database_for_secret_path(path) is not None:
        decoded = _decrypt_api_config_bytes(path, payload)
        if decoded != payload:
            return decoded
        return decoded
    return payload


def _cdbm_engine_atomic_write_bytes_impl(path: pathlib.Path, payload: bytes, mode: int | None = None) -> None:
    _runtime_authorize_write()
    if _is_whole_encrypted_secret(path):
        payload = _encrypt_secret_file_bytes(path, payload)
    elif path.name == "api.cfg":
        payload = _encrypt_api_config_bytes(path, payload)
    path.parent.mkdir(parents=True, exist_ok=True)
    fd, temp_name = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=str(path.parent))
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
        if mode is not None:
            os.chmod(temp_name, mode)
        os.replace(temp_name, path)
        with contextlib.suppress(OSError):
            dir_fd = os.open(path.parent, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
            try:
                os.fsync(dir_fd)
            finally:
                os.close(dir_fd)
    except Exception:
        with contextlib.suppress(FileNotFoundError):
            os.unlink(temp_name)
        raise


def cdbm_engine_atomic_write_bytes(path: pathlib.Path, payload: bytes, mode: int | None = None) -> None:
    with cdbm_protect_operation("atomic-file-write"):
        _cdbm_engine_atomic_write_bytes_impl(path, payload, mode)


def cdbm_engine_atomic_write_text(path: pathlib.Path, value: str, mode: int | None = None) -> None:
    cdbm_engine_atomic_write_bytes(path, value.encode("utf-8"), mode)


def cdbm_engine_atomic_write_json(path: pathlib.Path, value: Any, mode: int | None = None) -> None:
    cdbm_engine_atomic_write_text(path, json.dumps(value, ensure_ascii=False, separators=(",", ":")) + "\n", mode)


@contextlib.contextmanager
def cdbm_engine_file_lock(lock_path: pathlib.Path, create_parent: bool = True):
    key = str(lock_path.resolve())
    with _TABLE_LOCKS_GUARD:
        thread_lock = _TABLE_LOCKS.setdefault(key, threading.RLock())
    with thread_lock:
        held = getattr(_CDBM_FILE_LOCK_LOCAL, "held", None)
        if held is None:
            held = {}
            _CDBM_FILE_LOCK_LOCAL.held = held
        if key in held:
            held[key] += 1
            try:
                yield
            finally:
                held[key] -= 1
            return
        if create_parent:
            lock_path.parent.mkdir(parents=True, exist_ok=True)
        elif not lock_path.parent.is_dir():
            raise FileNotFoundError(f"Lock parent directory no longer exists: {lock_path.parent}")
        fd = os.open(lock_path, os.O_CREAT | os.O_RDWR | getattr(os, "O_NOFOLLOW", 0), 0o600)
        try:
            info = os.fstat(fd)
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
                raise PermissionError("Lock file must be a regular file owned by the current user.")
            os.fchmod(fd, 0o600)
            fcntl.flock(fd, fcntl.LOCK_EX)
            held[key] = 1
            try:
                yield
            finally:
                held.pop(key, None)
                with contextlib.suppress(OSError):
                    fcntl.flock(fd, fcntl.LOCK_UN)
        finally:
            os.close(fd)


def cdbm_engine_table_lock(folder: pathlib.Path):
    if not folder.is_dir():
        raise FileNotFoundError(f"Table directory does not exist: {folder}")
    return cdbm_engine_file_lock(folder / ".table.lock", create_parent=False)


def clean_cell_value(value: Any) -> str:
    value = str(value)
    if "\x00" in value:
        raise ValueError("Column values cannot contain NUL characters.")
    return value


def cprint(text: str, color: str = GREEN) -> None:
    print(f"{color}{text}{RESET}")


def show_cli_banner() -> None:
    print(f"{CYAN}=================================================={RESET}")
    print(f"{BOLD}        CUSTOM DB MANAGER CLI - Version {APP_VERSION}   {RESET}")
    print(f"{CYAN}=================================================={RESET}")
    print(f" Type '{YELLOW}help{RESET}' for commands or '{RED}exit{RESET}' to quit.\n")


def valid_name(name: str, what: str = "name") -> str:
    # Preserve the original CLI's support for spaces in database/table names,
    # while preventing path traversal or control characters.
    if (not name or name in {".", ".."} or "/" in name or "\x00" in name
            or len(name.encode("utf-8")) > 200 or any(ord(ch) < 32 for ch in name)):
        raise ValueError(f"Invalid {what}: path separators and control characters are not allowed.")
    return name


def valid_backup_name(name: str) -> str:
    if not name or not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,63}", name):
        raise ValueError("Invalid backup name: spaces are not allowed; use letters, numbers, '.', '_' or '-'.")
    return name


# cdbm-engine owns local database layout, indexed table storage, schema validation, and atomic rollback.
def cdbm_engine_db_dir(db: str) -> pathlib.Path:
    valid_name(db, "database name")
    return DB_ROOT / db


def cdbm_engine_dirs(db: str) -> dict[str, pathlib.Path]:
    base = cdbm_engine_db_dir(db)
    secrets = base / "secrets"
    backup_secrets = secrets / "backup"
    tokens = secrets / "tokens"
    cdbm = secrets / "cdbm"
    secret_config = secrets / "config"
    logs = base / "logs"
    return {
        "base": base, "tables": base / "tables", "api": base / "api",
        "secrets": secrets, "backup_secrets": backup_secrets, "tokens": tokens,
        "cdbm": cdbm, "secret_config": secret_config, "logs": logs,
        "backups": base / "backups", "history": base / ".cli_history",
        "backup_cfg": backup_secrets / "backup_configs.cfg",
        "schedule_cfg": backup_secrets / "backup_schedule.cfg",
        "keys_cfg": tokens / "database.cfg", "secrets_env": tokens / "secrets.env",
        "webhooks_cfg": secret_config / "webhooks.json",
        "webhook_secrets": tokens / "webhook_secrets.json",
        "webhook_events": secret_config / "webhook_events.json",
        "webhook_log": logs / "webhooks.log",
        "connections_cfg": cdbm / "connections.json",
        "connection_secrets": tokens / "conn_secrets.json",
        "servers_cfg": cdbm / "servers.json",
        "server_configs": secret_config / "server_configs.json",
        "server_secrets": tokens / "server_secrets.json",
        "server_logs": logs / "servers",
    }


def cdbm_engine_migrate_database_secret_layout(d: dict[str, pathlib.Path]) -> None:
    secret_root = d["secrets"]
    for key in ("backup_secrets", "tokens", "cdbm", "secret_config", "logs"):
        d[key].mkdir(mode=0o700, parents=True, exist_ok=True)
        os.chmod(d[key], 0o700)
    moves: dict[str, pathlib.Path] = {
        "backup_configs.cfg": d["backup_cfg"], "backup_schedule.cfg": d["schedule_cfg"],
        "backup_encryption.key": d["backup_secrets"] / "backup_encryption.key",
        "backup_manifest.key": d["backup_secrets"] / "backup_manifest.key",
        "backup_server.py": d["backup_secrets"] / "backup_server.py",
        "database.cfg": d["keys_cfg"], "secrets.env": d["secrets_env"],
        ".secrets_master.key": d["tokens"] / ".secrets_master.key",
        "webhook_secrets.json": d["webhook_secrets"], "conn_secrets.json": d["connection_secrets"],
        "webhooks.json": d["webhooks_cfg"], "webhook_events.json": d["webhook_events"],
        "connections.json": d["connections_cfg"], "security.cfg": d["cdbm"] / "security.cfg",
    }
    if secret_root.is_dir() and not secret_root.is_symlink():
        for name, target in moves.items():
            source = secret_root / name
            if not source.exists() or source.is_symlink() or not source.is_file():
                continue
            target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
            if target.exists():
                if target.is_file() and target.read_bytes() == source.read_bytes():
                    source.unlink()
                continue
            os.replace(source, target)
        for pattern in ("remote_access_*.json", "*.cdbm"):
            for source in secret_root.glob(pattern):
                if source.is_file() and not source.is_symlink():
                    target = d["cdbm"] / source.name
                    if not target.exists(): os.replace(source, target)
        for pattern in ("backup_*.pid", "backup_*.pid.meta.json", "backup_*.log"):
            for source in secret_root.glob(pattern):
                if source.is_file() and not source.is_symlink():
                    target = d["backup_secrets"] / source.name
                    if not target.exists(): os.replace(source, target)
    for folder in (secret_root, d["backup_secrets"], d["tokens"], d["cdbm"], d["secret_config"], d["logs"]):
        with contextlib.suppress(OSError): os.chmod(folder, 0o700)
    for folder in (secret_root, d["backup_secrets"], d["tokens"], d["cdbm"], d["secret_config"], d["logs"]):
        if folder.is_dir() and not folder.is_symlink():
            for child in folder.iterdir():
                if child.is_file() and not child.is_symlink():
                    with contextlib.suppress(OSError): os.chmod(child, 0o600)


def cdbm_engine_migrate_legacy_storage() -> None:
    """Migrate former global settings into independent per-database copies once."""
    runtime = ROOT / "runtime"
    marker = runtime / ".legacy_storage_migrated"
    if marker.exists():
        return
    legacy_secrets = ROOT / "secrets"
    legacy_backups = ROOT / "backups"
    runtime.mkdir(parents=True, exist_ok=True)
    databases = [p for p in DB_ROOT.iterdir() if p.is_dir()] if DB_ROOT.exists() else []
    if legacy_secrets.exists():
        # Old global backup daemons must not continue operating on the old layout.
        for pid_file in legacy_secrets.glob("backup_*.pid"):
            # Use the same safe identity-aware process-tree termination as the
            # current service manager; never signal a bare, potentially reused PID.
            with contextlib.suppress(Exception):
                stop_pid_file(pid_file)
        for base in databases:
            target = base / "secrets"
            target.mkdir(mode=0o700, parents=True, exist_ok=True)
            layout = cdbm_engine_dirs(base.name)
            cdbm_engine_migrate_database_secret_layout(layout)
            for filename, dest in (("secrets.env", layout["secrets_env"]), ("database.cfg", layout["keys_cfg"]),
                                   ("backup_configs.cfg", layout["backup_cfg"]), ("backup_schedule.cfg", layout["schedule_cfg"])):
                source = legacy_secrets / filename
                if source.is_file() and (not dest.exists() or dest.stat().st_size == 0):
                    shutil.copy2(source, dest)
                    os.chmod(dest, 0o600)
            schedule = layout["schedule_cfg"]
            if schedule.exists():
                # Do not silently start legacy global jobs against a different database.
                lines = []
                for line in schedule.read_text(encoding="utf-8", errors="replace").splitlines():
                    if "=" in line:
                        name, value = line.split("=", 1)
                        _, sep, interval = value.partition(":")
                        lines.append(f"{name}=false:{interval if sep and interval else '1h'}")
                if lines: cdbm_engine_atomic_write_text(schedule, "\n".join(lines) + "\n", 0o600)
        archived_name = "pending-global-secrets" if not databases else "legacy-global-secrets"
        archived = runtime / archived_name
        if archived.exists(): archived = runtime / f"{archived_name}-{int(time.time())}"
        with contextlib.suppress(OSError): legacy_secrets.rename(archived)
    if legacy_backups.exists():
        archived = runtime / "legacy-global-backups"
        if archived.exists(): archived = runtime / f"legacy-global-backups-{int(time.time())}"
        with contextlib.suppress(OSError): legacy_backups.rename(archived)
    cdbm_engine_atomic_write_text(marker, "migrated\n", 0o600)


def write_api_server_stub(db: str, api_type: str, api_dir: pathlib.Path) -> None:
    path = api_dir / "server.py"
    content = (
        "#!/usr/bin/env bash\n"
        "# DB_MANAGER_EXT_SERVER_STUB\n"
        f"exec bash {shlex.quote(str(SHELL_SCRIPT))} --db-manager-internal --serve {shlex.quote(db)} {shlex.quote(api_type)}\n"
    )
    cdbm_engine_atomic_write_text(path, content, 0o700)


def write_backup_server_stub(db: str, secrets_dir: pathlib.Path) -> None:
    path = secrets_dir / "backup_server.py"
    content = (
        "#!/usr/bin/env bash\n"
        "# DB_MANAGER_EXT_BACKUP_STUB\n"
        f"exec bash {shlex.quote(str(SHELL_SCRIPT))} --db-manager-internal --worker {shlex.quote(db)} \"$1\" \"${{2:-300}}\"\n"
    )
    cdbm_engine_atomic_write_text(path, content, 0o600)


def cdbm_engine_ensure_db_layout(db: str) -> dict[str, pathlib.Path]:
    _runtime_authorize_write()
    cdbm_engine_migrate_legacy_storage()
    d = cdbm_engine_dirs(db)
    for key in ("tables", "api", "secrets", "backups", "logs"):
        d[key].mkdir(mode=0o700, parents=True, exist_ok=True)
    cdbm_engine_migrate_database_secret_layout(d)
    pending = ROOT / "runtime" / "pending-global-secrets"
    if pending.is_dir():
        for filename in ("secrets.env", "database.cfg", "backup_configs.cfg", "backup_schedule.cfg"):
            destinations = {"secrets.env": d["secrets_env"], "database.cfg": d["keys_cfg"],
                            "backup_configs.cfg": d["backup_cfg"], "backup_schedule.cfg": d["schedule_cfg"]}
            src, dst = pending / filename, destinations[filename]
            if src.is_file() and (not dst.exists() or dst.stat().st_size == 0):
                shutil.copy2(src, dst); os.chmod(dst, 0o600)
        schedule = d["schedule_cfg"]
        if schedule.exists():
            safe_lines = []
            for line in schedule.read_text(encoding="utf-8", errors="replace").splitlines():
                if "=" in line:
                    fn, value = line.split("=", 1); _, sep, interval = value.partition(":")
                    safe_lines.append(f"{fn}=false:{interval if sep and interval else '1h'}")
            if safe_lines: cdbm_engine_atomic_write_text(schedule, "\n".join(safe_lines) + "\n", 0o600)
        archived = ROOT / "runtime" / "legacy-global-secrets"
        if archived.exists(): archived = ROOT / "runtime" / f"legacy-global-secrets-{int(time.time())}"
        with contextlib.suppress(OSError): pending.rename(archived)
    write_backup_server_stub(db, d["backup_secrets"])
    for api_type in ("public", "secret"):
        api_dir = d["api"] / api_type
        api_dir.mkdir(parents=True, exist_ok=True)
        write_api_server_stub(db, api_type, api_dir)
        if api_type == "public":
            perm = api_dir / "permissions.cfg"
            if not perm.exists():
                cdbm_engine_atomic_write_text(
                    perm,
                    "show_tables=false\ndump_db=false\nselect_from=false\ninsert_into=false\n"
                    "create_table=false\ndrop_table=false\ndelete_from=false\ndelete_record=false\n"
                    "create_column=false\ndrop_column=false\nshow_columns=false\nrename_column=false\n"
                    "update=false\nrename_table=false\n", 0o600)
    if (d["api"] / "public" / "permissions.cfg").exists():
        current_permissions = read_kv(d["api"] / "public" / "permissions.cfg")
        required_permissions = {"show_tables": "false", "dump_db": "false", "select_from": "false", "insert_into": "false",
                               "create_table": "false", "drop_table": "false", "delete_from": "false", "delete_record": "false",
                               "create_column": "false", "drop_column": "false", "show_columns": "false", "rename_column": "false",
                               "column_constraints": "false", "update": "false", "rename_table": "false", "search": "false", "index": "false", "import": "false",
                               "export": "false", "backup": "false", "backups": "false", "backup_restore": "false", "backup_delete": "false",
                               "backup_schedule": "false", "backup_configs": "false", "api_status": "false", "api_start": "false",
                               "api_stop": "false", "api_delete": "false", "api_setup": "false", "api_edit": "false",
                               "api_permissions": "false", "api_key": "false", "webhook_setup": "false",
                               "webhook_status": "false", "webhook_start": "false", "webhook_stop": "false", "webhook_delete": "false",
                               "webhook_configs": "false", "webhook_test": "false", "webhook_edit": "false", "webhook_events": "false",
                               "webhook_secret": "false", "system_process": "false", "describe": "false", "webhook_list": "false",
                               "conn_status": "false", "conn_delete": "false", "conn_test": "false", "conn_setup": "false",
                               "conn_edit": "false", "conn_configs": "false", "conn_list": "false", "conn_secret": "false",
                               "create_dir": "false", "drop_dir": "false", "move_dir": "false", "rename_dir": "false",
                               "show_dir": "false", "config_dir": "false", "create_file": "false", "drop_file": "false",
                               "move_file": "false", "rename_file": "false", "show_files": "false", "edit_file": "false",
                               "config_files": "false", "server_list": "false", "server_status": "false",
                               "server_setup": "false", "server_edit": "false", "server_delete": "false",
                               "server_configs": "false", "server_secret": "false", "server_cli": "false", "server_logs": "false"}
        merged_permissions = {**required_permissions, **current_permissions}
        if merged_permissions != current_permissions:
            write_kv(d["api"] / "public" / "permissions.cfg", merged_permissions, 0o600)
    if not (d["base"] / f"{db}.db").exists():
        cdbm_engine_atomic_write_text(d["base"] / f"{db}.db",
                          json.dumps({"database": db, "tables": {}}, indent=2) + "\n", 0o600)
    if not d["backup_cfg"].exists() or d["backup_cfg"].stat().st_size == 0:
        write_backup_config(d["backup_cfg"], default_backup_config())
    if not d["schedule_cfg"].exists() or d["schedule_cfg"].stat().st_size == 0:
        cdbm_engine_atomic_write_text(d["schedule_cfg"], "backup=false:1h\nbackup_delete=false:1d\n", 0o600)
    if not d["keys_cfg"].exists():
        d["keys_cfg"].touch(mode=0o600)
    if not d["secrets_env"].exists():
        d["secrets_env"].touch(mode=0o600)
    if not d["webhooks_cfg"].exists(): cdbm_engine_atomic_write_json(d["webhooks_cfg"], {}, 0o600)
    if not d["webhook_secrets"].exists(): cdbm_engine_atomic_write_json(d["webhook_secrets"], {}, 0o600)
    if not d["webhook_events"].exists(): cdbm_engine_atomic_write_json(d["webhook_events"], {}, 0o600)
    if not d["connections_cfg"].exists(): cdbm_engine_atomic_write_json(d["connections_cfg"], {}, 0o600)
    if not d["connection_secrets"].exists(): cdbm_engine_atomic_write_json(d["connection_secrets"], {}, 0o600)
    if not d["server_secrets"].exists(): cdbm_engine_atomic_write_json(d["server_secrets"], {}, 0o600)
    _ensure_secret_master_key(db)
    for secret_path in (d["keys_cfg"], d["secrets_env"], d["webhook_secrets"], d["connection_secrets"], d["server_secrets"]):
        if secret_path.exists() and not secret_path.read_bytes().startswith((_SECRET_FILE_PREFIX, _SECRET_GCM_FILE_PREFIX)):
            cdbm_engine_atomic_write_bytes(secret_path, secret_path.read_bytes(), 0o600)
    with contextlib.suppress(OSError):
        os.chmod(d["secrets"], 0o700)
        os.chmod(d["keys_cfg"], 0o600)
        os.chmod(d["secrets_env"], 0o600)
    return d


def default_backup_config() -> dict[str, dict[str, str]]:
    return {
        "General": {"default_backup_name": "auto", "auto_compression": "true", "verify_integrity": "false", "backup_storage_path": ""},
        "Retention": {"max_backups": "10", "auto_cleanup": "false", "keep_daily": "false", "keep_weekly": "false"},
        "Schedule": {"default_interval": "1h", "background_daemon": "true", "notify_on_completion": "false"},
        "Security": {"encrypt_backups": "false", "backup_cipher": "aes-256-cbc", "storage_permissions": "700", "sign_manifest": "false"},
    }


def write_backup_config(path: pathlib.Path, cfg: dict[str, dict[str, str]]) -> None:
    lines = []
    for section, values in cfg.items():
        lines.append(f"[{section}]")
        lines.extend(f"{k}={v}" for k, v in values.items())
    path.parent.mkdir(parents=True, exist_ok=True)
    cdbm_engine_atomic_write_text(path, "\n".join(lines) + "\n", 0o600)


def read_backup_config(db: str) -> dict[str, dict[str, str]]:
    d = cdbm_engine_ensure_db_layout(db)
    cfg = default_backup_config()
    section = None
    for raw in d["backup_cfg"].read_text(encoding="utf-8", errors="replace").splitlines():
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        if line.startswith("[") and line.endswith("]"):
            section = line[1:-1]
            cfg.setdefault(section, {})
        elif "=" in line and section:
            k, v = line.split("=", 1)
            cfg.setdefault(section, {})[k.strip()] = v.strip()
    return cfg


def cfg_value(cfg: dict[str, dict[str, str]], key: str, default: str = "") -> str:
    for values in cfg.values():
        if key in values:
            return values[key]
    return default


def backup_directory(db: str, cfg: dict[str, dict[str, str]] | None = None, create: bool = True) -> pathlib.Path:
    """Return the per-database backup directory, optionally on another filesystem.

    A configured external path must already exist and reside on a different
    filesystem from db_manage. This prevents a missing secondary disk from
    silently becoming an ordinary directory on the primary disk.
    """
    d = cdbm_engine_dirs(db)
    if cfg is None:
        cfg = read_backup_config(db)
    raw = cfg_value(cfg, "backup_storage_path", "").strip()
    if not raw:
        target = d["backups"]
        if create:
            target.mkdir(parents=True, exist_ok=True)
        return target

    base = pathlib.Path(raw).expanduser()
    if not base.is_absolute():
        raise ValueError("backup_storage_path must be an absolute directory on the secondary disk.")
    try:
        base = base.resolve(strict=True)
    except OSError as exc:
        raise RuntimeError(f"Configured backup storage is unavailable: {raw} ({exc}).") from exc
    if not base.is_dir():
        raise ValueError("backup_storage_path must point to an existing directory.")
    try:
        primary_device = ROOT.resolve().stat().st_dev
        backup_device = base.stat().st_dev
    except OSError as exc:
        raise RuntimeError(f"Cannot verify backup storage filesystem: {exc}") from exc
    if backup_device == primary_device:
        raise ValueError("backup_storage_path must be on a different filesystem from the primary db_manage directory.")
    if not os.access(base, os.W_OK | os.X_OK):
        raise PermissionError(f"Backup storage directory is not writable: {base}")
    target = base / valid_name(db, "database name")
    if create:
        target.mkdir(parents=True, exist_ok=True)
        os.chmod(target, 0o700)
    return target


def validate_backup_storage_path(value: str) -> str:
    value = value.strip()
    if not value:
        return ""
    base = pathlib.Path(value).expanduser()
    if not base.is_absolute():
        raise ValueError("backup_storage_path must be an absolute path. Use an empty value to restore local storage.")
    if not base.exists() or not base.is_dir():
        raise ValueError("The selected backup_storage_path must already exist and be mounted.")
    resolved = base.resolve(strict=True)
    if resolved.stat().st_dev == ROOT.resolve().stat().st_dev:
        raise ValueError("The selected directory is on the primary filesystem. Choose a directory on the secondary disk.")
    if not os.access(resolved, os.W_OK | os.X_OK):
        raise PermissionError(f"The selected directory is not writable: {resolved}")
    return str(resolved)


def migrate_backup_files(old_dir: pathlib.Path, new_dir: pathlib.Path) -> int:
    """Copy existing backup archives/manifests to the newly selected store."""
    if old_dir.resolve() == new_dir.resolve():
        return 0
    if not old_dir.is_dir():
        return 0
    new_dir.mkdir(parents=True, exist_ok=True)
    copied = 0
    for item in old_dir.iterdir():
        if not item.is_file():
            continue
        destination = new_dir / item.name
        if not destination.exists():
            shutil.copy2(item, destination)
            copied += 1
    return copied


def webhook_paths(db: str) -> dict[str, pathlib.Path]:
    d = cdbm_engine_ensure_db_layout(db)
    return {"webhooks": d["webhooks_cfg"], "secrets": d["webhook_secrets"],
            "events": d["webhook_events"], "log": d["webhook_log"]}


def _read_json_object(path: pathlib.Path) -> dict[str, Any]:
    try:
        value = json.loads(_read_secret_aware_bytes(path).decode("utf-8")) if path.exists() else {}
    except (OSError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"Cannot read configuration file '{path}': {exc}") from exc
    if not isinstance(value, dict):
        raise ValueError(f"Configuration file '{path}' must contain a JSON object.")
    return value


def webhook_records(db: str) -> dict[str, dict[str, Any]]:
    raw = _read_json_object(webhook_paths(db)["webhooks"])
    return {str(k): dict(v) for k, v in raw.items() if isinstance(v, dict)}


def webhook_write_records(db: str, records: dict[str, dict[str, Any]]) -> None:
    cdbm_engine_atomic_write_json(webhook_paths(db)["webhooks"], records, 0o600)


def webhook_secret_records(db: str) -> dict[str, str]:
    raw = _read_json_object(webhook_paths(db)["secrets"])
    return {str(k): str(v) for k, v in raw.items()}


def webhook_event_enabled(db: str, event: str) -> bool:
    flags = _read_json_object(webhook_paths(db)["events"])
    return str(flags.get(event, "true")).lower() == "true"


def webhook_event_command(db: str, args: list[str]) -> None:
    if len(args) != 2:
        raise ValueError("Usage: webhook_events <event> <true|false>")
    event, state = args[0], parse_bool(args[1])
    if event not in WEBHOOK_EVENT_CATALOG and not re.fullmatch(r"(?:database|table|column|index|record|data|backup|api|webhook|conn|system|addon|directory|file|server)\.\*|addon\.custom\.\*", event) and event != "*":
        raise ValueError(f"Webhook event '{event}' is not in the supported event catalog.")
    path = webhook_paths(db)["events"]
    flags = _read_json_object(path)
    flags[event] = state
    cdbm_engine_atomic_write_json(path, flags, 0o600)
    cprint(f"Webhook event '{event}' set to '{state}'.")


def webhook_selector_matches(selector: str, event: str, payload: dict[str, Any]) -> bool:
    name, sep, table_filter = selector.partition(":")
    if table_filter:
        if str(payload.get("table", "")) != table_filter:
            return False
    if name == "*":
        return True
    if name.endswith(".*"):
        return event.startswith(name[:-1])
    return name == event


def _append_webhook_log(db: str, entry: dict[str, Any]) -> None:
    entry = _cdbm_redact_object(entry)
    path = webhook_paths(db)["log"]
    with _WEBHOOK_LOG_LOCK:
        path.parent.mkdir(parents=True, exist_ok=True)
        fd = os.open(path, os.O_CREAT | os.O_APPEND | os.O_WRONLY, 0o600)
        try:
            os.write(fd, (json.dumps(entry, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8"))
        finally:
            os.close(fd)


def _deliver_webhook(db: str, name: str, target: dict[str, Any], event: str,
                     payload: dict[str, Any], delivery_id: str) -> None:
    with _cdbm_secret_execution_scope():
        _deliver_webhook_scoped(db, name, target, event, payload, delivery_id)


def _deliver_webhook_scoped(db: str, name: str, target: dict[str, Any], event: str,
                            payload: dict[str, Any], delivery_id: str) -> None:
    body_buffer: bytearray | None = None
    delivery_checkpoint = _cdbm_secret_buffer_checkpoint()
    try:
        url = _cdbm_resolve_secret_text(target.get("url", ""))
        if urllib.parse.urlsplit(url).scheme not in ("http", "https"):
            _append_webhook_log(db, {"time": dt.datetime.now().astimezone().isoformat(), "webhook": name,
                                     "event": event, "audit_event": "webhook.delivery_failed", "status_code": 0,
                                     "latency_ms": 0, "error": "Webhook URL must use HTTP or HTTPS.",
                                     "delivery_id": delivery_id})
            return
        secret_id = str(target.get("secret", ""))
        if secret_id.startswith("cdbm-sec-ref:"):
            signing_secret = _cdbm_resolve_secret_reference(secret_id)
        else:
            signing_value = webhook_secret_records(db).get(secret_id, "") if secret_id else ""
            signing_secret = _cdbm_secret_register_buffer(bytearray(signing_value, "utf-8")) if signing_value else bytearray()
        dynamic_headers: dict[str, Any] = {}
        try:
            payload = addon_transform_webhook_payload(db, name, target, event, payload)
            candidate_headers = payload.pop("_cdbm_headers", {}) if isinstance(payload, dict) else {}
            if isinstance(candidate_headers, dict):
                dynamic_headers = candidate_headers
            elif candidate_headers:
                raise ValueError("Webhook transform '_cdbm_headers' must be a JSON object.")
        except Exception as exc:
            _append_webhook_log(db, {"time": dt.datetime.now().astimezone().isoformat(), "webhook": name,
                                     "event": event, "audit_event": "webhook.transform_failed", "status_code": 0,
                                     "latency_ms": 0, "error": str(exc), "delivery_id": delivery_id})
        retries = max(0, min(3, int(target.get("retries", 1))))
        timeout = max(1, min(30, int(target.get("timeout", 5))))
        last_status = 0
        last_error = ""
        latency_ms = 0
        for attempt in range(retries + 1):
            started = time.monotonic()
            transport_checkpoint = _cdbm_secret_buffer_checkpoint()
            request_payload = _cdbm_resolve_secret_object(payload)
            body_buffer = bytearray(json.dumps(request_payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))
            signature = hmac.new(signing_secret, body_buffer, hashlib.sha256).hexdigest() if signing_secret else ""
            headers = {
                "Content-Type": "application/json; charset=utf-8",
                "User-Agent": f"CustomDB-Manager/{APP_VERSION}",
                "X-CustomDB-Event": event,
                "X-CustomDB-Delivery": delivery_id,
                "X-CustomDB-Signature": f"sha256={signature}" if signature else "",
            }
            custom_headers = _cdbm_resolve_secret_object(target.get("headers", {}))
            current_dynamic_headers = _cdbm_resolve_secret_object(dynamic_headers)
            for header_source in (custom_headers, current_dynamic_headers):
                if isinstance(header_source, dict):
                    for header_name, header_value in header_source.items():
                        if not re.fullmatch(r"[!#$%&'*+.^_`|~0-9A-Za-z-]{1,128}", str(header_name)):
                            raise ValueError("Webhook custom header name is invalid.")
                        if isinstance(header_value, (dict, list, tuple)):
                            raise ValueError("Webhook header values must be scalar text values.")
                        headers[str(header_name)] = str(header_value)
            req = urllib.request.Request(url, data=body_buffer, method="POST", headers=headers)
            try:
                response = urllib.request.urlopen(req, timeout=timeout)
            except urllib.error.HTTPError as exc:
                body_buffer[:] = b"\x00" * len(body_buffer)
                last_status = int(exc.code)
                last_error = f"HTTP {exc.code}"
            except Exception as exc:
                body_buffer[:] = b"\x00" * len(body_buffer)
                last_status = 0
                last_error = _cdbm_redact_text(str(exc))
            else:
                body_buffer[:] = b"\x00" * len(body_buffer)
                try:
                    with response:
                        last_status = int(response.status)
                        last_error = ""
                except Exception as exc:
                    last_status = 0
                    last_error = _cdbm_redact_text(str(exc))
            finally:
                body_buffer[:] = b"\x00" * len(body_buffer)
                body_buffer = None
                req.headers.clear()
                req.unredirected_hdrs.clear()
                req.data = None
                headers.clear()
                _cdbm_clear_resolved_value(request_payload)
                _cdbm_clear_resolved_value(custom_headers)
                _cdbm_clear_resolved_value(current_dynamic_headers)
                _cdbm_secret_wipe_transport_since(transport_checkpoint)
            latency_ms = int((time.monotonic() - started) * 1000)
            if 200 <= last_status < 300:
                break
            if last_status and last_status < 500:
                break
            if attempt < retries:
                time.sleep(min(0.25 * (attempt + 1), 0.75))
        delivery_event = "webhook.delivery_succeeded" if 200 <= last_status < 300 else "webhook.delivery_failed"
        _append_webhook_log(db, {"time": dt.datetime.now().astimezone().isoformat(), "webhook": name,
                                 "event": event, "audit_event": delivery_event, "status_code": last_status,
                                 "latency_ms": latency_ms, "error": last_error, "delivery_id": delivery_id})
    finally:
        if body_buffer is not None:
            body_buffer[:] = b"\x00" * len(body_buffer)
        _cdbm_secret_wipe_transport_since(delivery_checkpoint)

def emit_webhook_event(db: str, event: str, data: dict[str, Any] | None = None, wait: bool = False) -> None:
    if not db or db == "none":
        return
    try:
        addon_payload = {"event": event, "database": db, "data": data or {}}
        _addon_enqueue_worker_event(db, event, addon_payload)
    except Exception:
        pass
    workers: list[tuple[subprocess.Popen, float]] = []
    try:
        paths = webhook_paths(db)
        flags = _read_json_object(paths["events"])
        group = event.split(".", 1)[0] + ".*" if "." in event else "*"
        if str(flags.get("*", "true")).lower() != "true" or str(flags.get(group, "true")).lower() != "true" or str(flags.get(event, "true")).lower() != "true":
            return
        payload = {"event": event, "database": db,
                   "timestamp": dt.datetime.now(dt.timezone.utc).isoformat(),
                   "version": APP_VERSION, "data": data or {}}
        for name, record in webhook_records(db).items():
            if str(record.get("active", "false")).lower() != "true":
                continue
            subscriptions = record.get("events", ["*"])
            if isinstance(subscriptions, str): subscriptions = [x.strip() for x in subscriptions.split(",") if x.strip()]
            if not any(webhook_selector_matches(str(selector), event, payload.get("data", {})) for selector in subscriptions):
                continue
            delivery_id = uuid.uuid4().hex
            payload_json = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
            proc = subprocess.Popen(
                ["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--webhook-deliver",
                 db, name, event, payload_json, delivery_id],
                stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                start_new_session=True, cwd=str(pathlib.Path.cwd()),
                env={**os.environ, "DB_MANAGER_SCRIPT": str(SHELL_SCRIPT)}, close_fds=True,
            )
            if wait:
                timeout = max(2, min(125, int(record.get("timeout", 5)) * (int(record.get("retries", 1)) + 1) + 2))
                workers.append((proc, float(timeout)))
        for proc, timeout in workers:
            try:
                proc.wait(timeout=timeout)
            except subprocess.TimeoutExpired:
                with contextlib.suppress(ProcessLookupError): proc.terminate()
                with contextlib.suppress(Exception): proc.wait(timeout=1)
    except Exception:
        return


def webhook_secret_command(db: str, args: list[str]) -> None:
    if not args or args[0].lower() == "list":
        records = webhook_secret_records(db)
        print(f"{CYAN}{BOLD}Webhook HMAC Secrets ({db}):{RESET}")
        if not records: print("  (No signing secrets registered)")
        for name, value in records.items():
            fingerprint = hashlib.sha256(value.encode("utf-8")).hexdigest()[:12]
            print(f"  - {CYAN}{name}{RESET}: [hidden] (sha256:{fingerprint})")
        return
    action = args[0].lower()
    if action == "add":
        if len(args) > 2: raise ValueError("Usage: webhook_secret add [secret_id]")
        records = webhook_secret_records(db)
        value = getpass.getpass("Enter webhook HMAC signing secret: ").strip()
        if len(value) < 16 or any(ch in value for ch in "\r\n\x00"):
            raise ValueError("HMAC secrets must contain at least 16 characters and no control line breaks.")
        if value in records.values(): raise ValueError("This signing secret is already registered.")
        name = args[1] if len(args) == 2 else ""
        if name:
            valid_name(name, "webhook secret identifier")
            if name in records: raise FileExistsError(f"Webhook secret '{name}' already exists.")
        else:
            index = 1
            while f"webhook_secret_{index}" in records: index += 1
            name = f"webhook_secret_{index}"
        records[name] = value
        cdbm_engine_atomic_write_json(webhook_paths(db)["secrets"], records, 0o600)
        cprint(f"Webhook signing secret registered as '{name}'.")
        cprint(f"Created parameters: id={name}, minimum_length=16, storage=per-database secrets, value=[hidden]", CYAN)
        return
    if action == "remove":
        if len(args) != 2: raise ValueError("Usage: webhook_secret remove <secret_id>")
        records = webhook_secret_records(db)
        name = args[1]
        if name not in records: raise FileNotFoundError("Webhook signing secret not found.")
        if any(str(item.get("secret", "")) == name for item in webhook_records(db).values()):
            raise ValueError("This secret is assigned to a webhook. Reassign or remove that webhook first.")
        del records[name]
        cdbm_engine_atomic_write_json(webhook_paths(db)["secrets"], records, 0o600)
        cprint(f"Webhook signing secret '{name}' removed successfully.")
        return
    raise ValueError("Usage: webhook_secret <add|remove|list> [secret_id]")


def _validate_webhook_record(name: str, url: str, events: list[str], secret_id: str,
                             retries: int = 1, timeout: int = 5) -> dict[str, Any]:
    valid_name(name, "webhook name")
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme not in ("http", "https") or not parsed.netloc:
        raise ValueError("Webhook URL must be an absolute HTTP or HTTPS URL.")
    if not events: events = ["*"]
    for event in events:
        pattern = event.partition(":")[0]
        if pattern not in WEBHOOK_EVENT_CATALOG and not re.fullmatch(r"(?:database|table|column|index|record|data|backup|api|webhook|conn|server|system|addon|directory|file)\.\*|addon\.custom\.\*", pattern) and pattern != "*":
            raise ValueError(f"Unsupported webhook event selector: {event}")
        if ":" in event and (not event.partition(":")[2] or "/" in event.partition(":")[2]):
            raise ValueError(f"Invalid table filter in webhook selector: {event}")
    if not 0 <= int(retries) <= 3: raise ValueError("Webhook retries must be between 0 and 3.")
    if not 1 <= int(timeout) <= 30: raise ValueError("Webhook timeout must be between 1 and 30 seconds.")
    return {"url": url, "events": events, "active": "true", "secret": secret_id,
            "retries": int(retries), "timeout": int(timeout),
            "created_at": dt.datetime.now(dt.timezone.utc).isoformat()}


def webhook_list(db: str, as_json: bool = False) -> None:
    records = webhook_records(db)
    if as_json:
        print(json.dumps({"status": "success", "database": db, "webhooks": records}, ensure_ascii=False, indent=2))
        return
    print(f"{CYAN}{BOLD}Registered Webhooks ({db}):{RESET}")
    if not records: print("  (No webhooks registered)")
    for name, record in records.items():
        print(f"  - {CYAN}{name}{RESET} -> Status: {GREEN if record.get('active') == 'true' else YELLOW}{record.get('active', 'false')}{RESET}, URL: {record.get('url', '')}, Events: {', '.join(record.get('events', []))}")


def webhook_setup(db: str, args: list[str]) -> None:
    if args:
        if len(args) < 2: raise ValueError("Usage: webhook_setup <name> <url> [events] [secret] [--retries=N]")
        name, url = args[0], args[1]
        option_args = [x for x in args[2:] if x.startswith("--")]
        value_args = [x for x in args[2:] if not x.startswith("--")]
        events = [x for x in value_args[0].split(",") if x] if value_args else ["*"]
        secret_id = value_args[1] if len(value_args) >= 2 else ""
        retries = next((int(x.split("=", 1)[1]) for x in option_args if x.startswith("--retries=")), 1)
        target = _validate_webhook_record(name, url, events, secret_id, retries)
    else:
        show_cli_banner()
        print(f"{CYAN}{BOLD}      WEBHOOK SETUP FOR: {db}      {RESET}\n")
        name = prompt_value("Enter Webhook Name")
        url = prompt_value("Enter Destination URL")
        events_text = prompt_value("Enter Events (comma-separated or *)", "*")
        secret_value = getpass.getpass("HMAC signing secret (leave blank to skip): ").strip()
        secret_id = ""
        if secret_value:
            if len(secret_value) < 16 or any(ch in secret_value for ch in "\r\n\x00"):
                raise ValueError("HMAC secrets must contain at least 16 characters and no control line breaks.")
            secrets_store = webhook_secret_records(db)
            secret_id = next((key for key, value in secrets_store.items() if hmac.compare_digest(value, secret_value)), "")
            if not secret_id:
                index = 1
                while f"webhook_secret_{index}" in secrets_store: index += 1
                secret_id = f"webhook_secret_{index}"
                secrets_store[secret_id] = secret_value
                cdbm_engine_atomic_write_json(webhook_paths(db)["secrets"], secrets_store, 0o600)
        retries = int(prompt_value("Retry attempts (0-3)", "1"))
        target = _validate_webhook_record(name, url, [x.strip() for x in events_text.split(",") if x.strip()], secret_id, retries)
    records = webhook_records(db)
    if name in records: raise FileExistsError(f"Webhook '{name}' already exists.")
    if secret_id and secret_id not in webhook_secret_records(db): raise ValueError(f"HMAC secret '{secret_id}' is not registered.")
    records[name] = target
    webhook_write_records(db, records)
    cprint(f"Webhook '{name}' registered successfully.")
    print(f"{CYAN}Created webhook parameters:{RESET}")
    for key in ("url", "events", "active", "secret", "retries", "timeout", "created_at"):
        value = target.get(key, "")
        if key == "secret" and value: value = f"{value} [value hidden]"
        print(f"  - {key}: {value}")


def webhook_status(db: str, name: str) -> None:
    record = webhook_records(db).get(name)
    if record is None: raise FileNotFoundError(f"Webhook '{name}' does not exist.")
    print(f"{CYAN}{BOLD}Webhook Status: {name} ({db}){RESET}")
    for key in ("url", "active", "events", "secret", "retries", "timeout", "created_at"):
        value = record.get(key, "")
        if key == "secret" and value: value = f"{value} (value hidden)"
        print(f"  - {CYAN}{key}{RESET}: {value}")
    print("  Recent deliveries:")
    log_path = webhook_paths(db)["log"]
    if log_path.exists():
        entries = []
        for line in log_path.read_text(encoding="utf-8", errors="replace").splitlines()[-100:]:
            with contextlib.suppress(json.JSONDecodeError):
                item = json.loads(line)
                if item.get("webhook") == name: entries.append(item)
        for item in entries[-10:]:
            print(f"    - {item.get('time', '')} | {item.get('event', '')} | HTTP {item.get('status_code', 0)} | {item.get('latency_ms', 0)} ms | {item.get('error', '')}")
        if not entries: print("    (No delivery history)")
    else: print("    (No delivery history)")


def webhook_configs(db: str, args: list[str]) -> None:
    if not args: raise ValueError("Usage: webhook_configs <name> [key] [value]")
    name = args[0]
    records = webhook_records(db)
    if name not in records: raise FileNotFoundError(f"Webhook '{name}' does not exist.")
    record = records[name]
    if len(args) == 1:
        print(f"{CYAN}{BOLD}Webhook Configuration ({name}):{RESET}")
        for key, value in record.items():
            shown = f"{value} (hidden)" if key == "secret" and value else ("[configured; values hidden]" if key == "headers" else value)
            print(f"  - {CYAN}{key}{RESET}: {shown}")
        print("Use: webhook_configs <name> <url|events|active|secret|retries|timeout|headers> <value>")
        return
    if len(args) == 2:
        key = args[1]
        if key not in record: raise ValueError(f"Webhook configuration key '{key}' does not exist.")
        value = record[key]
        if key == "secret" and value: value = f"{value} [value hidden]"
        if key == "headers": value = "[configured; values hidden]"
        print(f"{key}={value}")
        return
    if len(args) != 3: raise ValueError("Usage: webhook_configs <name> <key> <value>")
    key, value = args[1], args[2]
    if key == "url":
        parsed = urllib.parse.urlsplit(value)
        if parsed.scheme not in ("http", "https") or not parsed.netloc: raise ValueError("Webhook URL must use HTTP or HTTPS.")
        record[key] = value
    elif key == "events":
        record[key] = [x.strip() for x in value.split(",") if x.strip()]
        _validate_webhook_record(name, record["url"], record[key], str(record.get("secret", "")), int(record.get("retries", 1)))
    elif key == "active": record[key] = parse_bool(value)
    elif key == "secret":
        if value and value not in webhook_secret_records(db): raise ValueError("The selected webhook HMAC secret is not registered.")
        record[key] = value
    elif key == "retries":
        if not value.isdigit() or not 0 <= int(value) <= 3: raise ValueError("retries must be between 0 and 3.")
        record[key] = int(value)
    elif key == "timeout":
        if not value.isdigit() or not 1 <= int(value) <= 30: raise ValueError("timeout must be between 1 and 30 seconds.")
        record[key] = int(value)
    elif key == "headers":
        try: header_map = json.loads(value)
        except json.JSONDecodeError as exc: raise ValueError("headers must be a JSON object.") from exc
        if not isinstance(header_map, dict): raise ValueError("headers must be a JSON object.")
        for header_name, header_value in header_map.items():
            if not isinstance(header_name, str) or not re.fullmatch(r"[!#$%&'*+.^_`|~0-9A-Za-z-]{1,128}", header_name):
                raise ValueError("Webhook header name is invalid.")
            if not isinstance(header_value, (str, int, float, bool)): raise ValueError("Webhook header values must be scalar.")
        record[key] = header_map
    else: raise ValueError("Supported keys: url, events, active, secret, retries, timeout, headers.")
    records[name] = record
    webhook_write_records(db, records)
    cprint(f"Webhook '{name}' configuration '{key}' updated successfully.")
    print(f"{CYAN}Updated webhook parameters:{RESET}")
    for param in ("url", "events", "active", "secret", "retries", "timeout", "created_at"):
        value = records[name].get(param, "")
        if param == "secret" and value: value = f"{value} [value hidden]"
        print(f"  - {param}: {value}")


def webhook_edit(db: str, args: list[str]) -> None:
    if len(args) >= 3:
        webhook_configs(db, args)
        return
    if len(args) != 1: raise ValueError("Usage: webhook_edit <name>")
    name = args[0]
    records = webhook_records(db)
    if name not in records: raise FileNotFoundError(f"Webhook '{name}' does not exist.")
    current = records[name]
    show_cli_banner()
    print(f"{CYAN}{BOLD}      EDIT WEBHOOK: {name}      {RESET}\n")
    url = prompt_value("Destination URL", current.get("url", ""))
    events = prompt_value("Events (comma-separated or *)", ",".join(current.get("events", ["*"])))
    active = parse_bool(prompt_value("Active (true or false)", str(current.get("active", "true"))))
    secret_id = prompt_value("HMAC Secret ID (optional)", str(current.get("secret", "")))
    retries = int(prompt_value("Retry attempts (0-3)", str(current.get("retries", 1))))
    replacement = _validate_webhook_record(name, url, [x.strip() for x in events.split(",") if x.strip()], secret_id, retries,
                                           int(current.get("timeout", 5)))
    replacement["active"] = active
    replacement["created_at"] = current.get("created_at", replacement["created_at"])
    if secret_id and secret_id not in webhook_secret_records(db): raise ValueError(f"HMAC secret '{secret_id}' is not registered.")
    records[name] = replacement
    webhook_write_records(db, records)
    cprint(f"Webhook '{name}' updated successfully.")
    print(f"{CYAN}Updated webhook parameters:{RESET}")
    for param in ("url", "events", "active", "secret", "retries", "timeout", "created_at"):
        value = records[name].get(param, "")
        if param == "secret" and value: value = f"{value} [value hidden]"
        print(f"  - {param}: {value}")


def webhook_command(db: str, command: str, args: list[str]) -> None:
    if command == "webhook_setup": webhook_setup(db, args); return
    if command == "webhook_secret": webhook_secret_command(db, args); return
    if command == "webhook_events": webhook_event_command(db, args); return
    if command == "webhook_list": webhook_list(db); return
    if command == "webhook_status":
        if len(args) != 1: raise ValueError("Usage: webhook_status <name>")
        webhook_status(db, args[0]); return
    if command in ("webhook_start", "webhook_stop"):
        if len(args) != 1: raise ValueError(f"Usage: {command} <name>")
        records = webhook_records(db)
        if args[0] not in records: raise FileNotFoundError(f"Webhook '{args[0]}' does not exist.")
        records[args[0]]["active"] = "true" if command == "webhook_start" else "false"
        webhook_write_records(db, records)
        cprint(f"Webhook '{args[0]}' {'activated' if command == 'webhook_start' else 'paused'} successfully.")
        print(f"{CYAN}Updated parameters: name={args[0]}, active={records[args[0]]['active']}{RESET}")
        return
    if command == "webhook_delete":
        if len(args) != 1: raise ValueError("Usage: webhook_delete <name>")
        records = webhook_records(db)
        if args[0] not in records: raise FileNotFoundError(f"Webhook '{args[0]}' does not exist.")
        del records[args[0]]
        webhook_write_records(db, records)
        cprint(f"Webhook '{args[0]}' deleted successfully.")
        return
    if command == "webhook_configs": webhook_configs(db, args); return
    if command == "webhook_edit": webhook_edit(db, args); return
    if command == "webhook_test":
        if len(args) != 1: raise ValueError("Usage: webhook_test <name>")
        record = webhook_records(db).get(args[0])
        if record is None: raise FileNotFoundError(f"Webhook '{args[0]}' does not exist.")
        target = dict(record)
        target["active"] = "true"
        payload = {"event": "webhook.ping", "database": db,
                   "timestamp": dt.datetime.now(dt.timezone.utc).isoformat(),
                   "version": APP_VERSION, "data": {"test": True, "webhook": args[0]}}
        delivery_id = uuid.uuid4().hex
        payload_json = json.dumps(payload, ensure_ascii=False, separators=(",", ":"))
        subprocess.Popen(["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--webhook-deliver",
                          db, args[0], "webhook.ping", payload_json, delivery_id],
                         stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True, cwd=str(pathlib.Path.cwd()),
                         env={**os.environ, "DB_MANAGER_SCRIPT": str(SHELL_SCRIPT)}, close_fds=True)
        cprint(f"Test event queued for webhook '{args[0]}'.", CYAN)
        return
    raise ValueError(f"Unknown webhook command: {command}")


def parse_interval(value: str) -> int:
    m = re.fullmatch(r"\s*(\d+)\s*(sec|s|min|m|h|d|w|y)?\s*", value.lower())
    if not m:
        raise ValueError("Invalid interval. Use values such as 30sec, 5min, 1h, 1d or 1w.")
    n = int(m.group(1))
    unit = m.group(2) or "sec"
    factors = {"sec": 1, "s": 1, "min": 60, "m": 60, "h": 3600, "d": 86400, "w": 604800, "y": 31536000}
    if n < 1:
        raise ValueError("Interval must be greater than zero.")
    return n * factors[unit]


def parse_bool(value: str) -> str:
    v = value.lower()
    if v not in ("true", "false"):
        raise ValueError("Value must be 'true' or 'false'.")
    return v


def key_records(db: str) -> list[tuple[str, str]]:
    d = cdbm_engine_ensure_db_layout(db)
    result = []
    for line in read_kv(d["keys_cfg"]).items():
        k, v = line
        if k.startswith("secret_key_") and v:
            result.append((k, v))
    return result


def write_key_records(db: str, records: list[tuple[str, str]]) -> None:
    d = cdbm_engine_ensure_db_layout(db)
    write_kv(d["keys_cfg"], {k: v for k, v in records}, 0o600)


def register_key(db: str, value: str) -> None:
    if not value or any(ch in value for ch in "\n=/\r"):
        raise ValueError("API keys cannot contain '/', '=' or line breaks.")
    records = key_records(db)
    if any(existing == value for _, existing in records): return
    idx = 1
    names = {name for name, _ in records}
    while f"secret_key_{idx}" in names: idx += 1
    records.append((f"secret_key_{idx}", value))
    write_key_records(db, records)


def resolve_key(db: str, raw: str) -> str:
    for name, value in key_records(db):
        if raw == name:
            return value
    return raw


def show_keys(db: str) -> None:
    records = key_records(db)
    print(f"{CYAN}{BOLD}Configured API Secret Keys ({db}):{RESET}")
    if not records:
        print("  (No secret keys found)")
    for name, value in records:
        fingerprint = hashlib.sha256(value.encode("utf-8")).hexdigest()[:12]
        print(f"  - {CYAN}{name}{RESET}: [hidden] (sha256:{fingerprint})")


def api_cfg_path(db: str, api_type: str) -> pathlib.Path:
    if api_type not in ("public", "secret"):
        raise ValueError("API type must be 'public' or 'secret'.")
    return cdbm_engine_ensure_db_layout(db)["api"] / api_type / "api.cfg"


def read_kv(path: pathlib.Path) -> dict[str, str]:
    data: dict[str, str] = {}
    if path.exists():
        payload = _read_secret_aware_bytes(path)
        for raw in payload.decode("utf-8", errors="replace").splitlines():
            if "=" in raw:
                k, v = raw.split("=", 1)
                data[k.strip()] = v.strip()
    return data


def write_kv(path: pathlib.Path, data: dict[str, str], mode: int = 0o600) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    cdbm_engine_atomic_write_text(path, "".join(f"{k}={v}\n" for k, v in data.items()), mode)


def api_pair(db: str, api_type: str) -> tuple[str, str]:
    cfg = read_kv(api_cfg_path(db, api_type))
    k1 = cfg.get("SecretKey1", "")
    k2 = cfg.get("SecretKey2", "")
    if not k1 or not k2 or hmac.compare_digest(k1, k2):
        raise ValueError(f"API ({api_type}) must have two different secret keys configured.")
    return k1, k2


def api_prefix(cfg: dict[str, str]) -> str:
    name = cfg.get("Name", "api")
    slug = re.sub(r"[^A-Za-z0-9_.-]+", "-", name.strip()).strip("-._") or "api"
    return "/customdb/" + urllib.parse.quote(slug, safe="-._")


def _parse_page_integer(value: Any, label: str, default: int | None, maximum: int) -> int | None:
    if value is None or value == "": return default
    try: number = int(value)
    except (TypeError, ValueError): raise ValueError(f"{label} must be an integer.")
    if number < 0 or number > maximum: raise ValueError(f"{label} must be between 0 and {maximum}.")
    return number


def _http_endpoint_command(path: str, params: dict[str, Any], body: dict[str, Any]) -> tuple[str | None, list[str]]:
    parts = [urllib.parse.unquote(x) for x in path.strip("/").split("/") if x]
    if not parts: return None, []
    command = parts[0]
    allowed = {
        "describe", "dump_db", "show_tables", "show_columns", "search", "index", "rename_table", "create_column",
        "drop_column", "rename_column", "column_constraints", "update", "import", "export", "backup", "backups",
        "backup_restore", "backup_delete", "backup_schedule", "backup_configs", "api_status", "api_start",
        "api_stop", "api_delete", "api_setup", "api_edit", "api_permissions", "api_key",
        "webhook_list", "webhook_setup", "webhook_status", "webhook_start", "webhook_stop",
        "webhook_delete", "webhook_configs", "webhook_test", "webhook_edit",
        "webhook_events", "webhook_secret", "conn_status", "conn_delete", "conn_test",
        "conn_setup", "conn_edit", "conn_configs", "conn_list", "conn_secret", "system_process",
        "addon_list", "addon_status", "addon_start", "addon_stop", "addon_delete", "addon_install",
        "addon_enable", "addon_disable", "addon_configs", "addon_secret",
        "create_dir", "drop_dir", "move_dir", "rename_dir", "show_dir", "config_dir",
        "create_file", "drop_file", "move_file", "rename_file", "show_files", "edit_file", "config_files",
        "server_list", "server_status", "server_configs", "server_logs",
    }
    if command not in allowed: return None, []
    args = parts[1:]
    if command in ("describe", "dump_db"):
        args = []
    elif "args" in body:
        raw = body["args"]
        if isinstance(raw, list): args = [str(x) for x in raw]
        elif isinstance(raw, str): args = shlex.split(raw)
        else: raise ValueError("Request field 'args' must be a string or array.")
    elif command == "search": args += [str(params.get("column", "")), str(params.get("value", ""))]
    elif command == "update": args += [str(params.get("column", "")), str(params.get("old", "")), str(params.get("new", ""))]
    elif command in ("create_column", "drop_column", "rename_column"):
        if not args and params.get("table"): args.append(str(params["table"]))
        if params.get("column"): args.append(str(params["column"]))
        if command == "rename_column" and params.get("new_column"): args.append(str(params["new_column"]))
    elif command == "import":
        source = params.get("path") or params.get("source")
        if not args and source: args.append(str(source))
        if str(params.get("dry_run", "false")).lower() == "true": args.append("--dry-run")
    elif command == "export":
        destination = params.get("path") or params.get("destination")
        if destination: args.append(str(destination))
        else: args.append(str(DB_ROOT / "__ACTIVE_DATABASE__" / "exports"))
        if params.get("format"): args.extend(["--format", str(params["format"])])
        if str(params.get("force", "false")).lower() == "true": args.append("--force")
    elif command == "backup":
        if params.get("name"): args.append(str(params["name"]))
        if str(params.get("force", "false")).lower() == "true": args.append("--force")
    elif command in ("backup_restore", "backup_delete", "webhook_status", "webhook_start", "webhook_stop", "webhook_delete", "webhook_configs", "webhook_test", "webhook_edit"):
        if not args and params.get("name"): args.append(str(params["name"]))
        if command in ("webhook_configs", "webhook_edit"):
            if params.get("key"): args.append(str(params["key"]))
            if params.get("value") is not None: args.append(str(params["value"]))
    elif command == "backup_schedule":
        if not args and params.get("function"):
            args = [str(params["function"]), str(params.get("enabled", ""))]
        if args and params.get("interval"): args.append(str(params["interval"]))
    elif command == "backup_configs":
        if not args and params.get("key"): args.append(str(params["key"]))
        if params.get("value") is not None: args.append(str(params["value"]))
    elif command in ("api_status", "api_start", "api_stop", "api_delete", "api_setup", "api_edit"):
        api_type = str(params.get("api_type", args[0] if args else "public"))
        if command in ("api_setup", "api_edit") and not args:
            values = [api_type, str(params.get("name", "api")), str(params.get("protocol", "http")),
                      str(params.get("address", "localhost")), str(params.get("port", "8080")),
                      str(params.get("debug", "true")), str(params.get("key1", "")), str(params.get("key2", "")),
                      str(params.get("allow_query_key", "false")), str(params.get("read_only", "false")),
                      str(params.get("remote_access", "false"))]
            args = values
        elif not args: args = [api_type]
    elif command == "api_permissions":
        if not args: args = [str(params.get("permission", "")), str(params.get("enabled", ""))]
    elif command == "api_key":
        if not args: args = [str(params.get("action", "list"))]
        if params.get("key"): args.append(str(params["key"]))
    elif command == "webhook_setup":
        if not args: args = [str(params.get("name", "")), str(params.get("url", "")), str(params.get("events", "*"))]
        if params.get("secret"): args.append(str(params["secret"]))
        if params.get("retries") is not None: args.append(f"--retries={params['retries']}")
    elif command in ("webhook_events",):
        if not args: args = [str(params.get("event", "")), str(params.get("enabled", ""))]
    elif command == "webhook_secret":
        if not args: args = [str(params.get("action", "list"))]
        if params.get("secret"): args.append(str(params["secret"]))
    elif command in ("conn_status", "conn_test", "conn_delete"):
        if not args and params.get("name"): args = [str(params["name"])]
    elif command in ("conn_setup", "conn_edit"):
        if not args and params.get("name"):
            args = [str(params["name"]), str(params.get("url", "")), str(params.get("auth_file", ""))]
    elif command == "conn_configs":
        if not args and params.get("name"): args = [str(params["name"])]
        if params.get("key"): args.append(str(params["key"]))
        if params.get("value") is not None: args.append(str(params["value"]))
    elif command == "conn_secret":
        if not args: args = [str(params.get("action", "list"))]
        if params.get("secret_id"): args.append(str(params["secret_id"]))
    elif command == "system_process" and not args:
        action = str(params.get("action", "list")).lower()
        if action == "kill": args = ["kill", str(params.get("process", params.get("name", "")))]
    elif command == "addon_list":
        if str(params.get("available", "false")).lower() == "true" and "--available" not in args: args.append("--available")
        if str(params.get("json", "false")).lower() == "true" and "--json" not in args: args.append("--json")
    elif command in {"addon_status", "addon_start", "addon_stop", "addon_delete", "addon_enable", "addon_disable"}:
        if not args and params.get("name"): args.append(str(params["name"]))
    elif command == "addon_install":
        if not args and (params.get("source") or params.get("name")): args.append(str(params.get("source") or params.get("name")))
    elif command == "addon_configs":
        if not args and params.get("name"): args = [str(params["name"])]
        if params.get("key") is not None: args.append(str(params["key"]))
        if params.get("value") is not None: args.append(str(params["value"]))
    elif command == "addon_secret":
        if not args and params.get("name"): args = [str(params["name"]), str(params.get("action", "list"))]
        if len(args) < 3 and params.get("key"): args.append(str(params["key"]))
    elif command == "server_list":
        if str(params.get("json", "false")).lower() == "true" and "--json" not in args: args.append("--json")
    elif command in ("server_status", "server_logs"):
        if not args and params.get("name"): args.append(str(params["name"]))
        if command == "server_logs" and params.get("limit") is not None: args.append(f"--limit={params['limit']}")
        if str(params.get("json", "false")).lower() == "true" and "--json" not in args: args.append("--json")
    elif command == "server_configs":
        if not args and params.get("name"): args = [str(params["name"])]
        if params.get("key") is not None: args.append(str(params["key"]))
        if params.get("value") is not None: args.append(str(params["value"]))
        if str(params.get("json", "false")).lower() == "true" and "--json" not in args: args.append("--json")
    if command in ("backup_restore", "backup_delete") and "--force" not in args:
        if str(params.get("force", "false")).lower() == "true":
            args.append("--force")
        else:
            raise ValueError(f"API requests for {command} must explicitly include force=true or --force; interactive confirmations are not available over HTTP.")
    if command == "webhook_edit" and len(args) < 3:
        raise ValueError("HTTP webhook_edit requires name, key, and value; interactive prompts are available only in the CLI.")
    return command, args


def _http_is_write(path: str, params: dict[str, Any], body: dict[str, Any]) -> bool:
    parts = [urllib.parse.unquote(x) for x in path.strip("/").split("/") if x]
    if not parts:
        return False
    command = parts[0]
    args = parts[1:]
    if isinstance(body.get("args"), list):
        args = [str(x) for x in body["args"]]
    elif isinstance(body.get("args"), str):
        args = shlex.split(body["args"])
    if command in {"insert", "insert_into", "create_table", "drop_table", "rename_table", "create_column",
                   "drop_column", "rename_column", "update", "delete_from", "delete_record", "backup",
                   "backup_restore", "backup_delete", "api_setup", "api_edit", "api_start", "api_stop",
                   "api_delete", "webhook_setup", "webhook_start", "webhook_stop", "webhook_delete",
                   "webhook_edit", "webhook_events", "webhook_test", "export",
                   "conn_setup", "conn_edit", "conn_delete", "addon_start", "addon_stop", "addon_delete",
                   "addon_install", "addon_enable", "addon_disable", "create_dir", "drop_dir", "move_dir", "rename_dir",
                   "create_file", "drop_file", "move_file", "rename_file", "edit_file"}:
        return True
    if command in {"config_dir", "config_files"}:
        return len(args) >= 3 or (params.get("key") is not None and params.get("value") is not None) or any(x.startswith("--sync=") for x in args)
    if command == "addon_configs": return len(args) >= 3 or (bool(params.get("key")) and params.get("value") is not None)
    if command == "addon_secret": return len(args) >= 2 and str(args[1]).lower() in {"add", "remove"}
    if command == "server_configs": return len(args) >= 3 or bool(params.get("name") and params.get("key") is not None and params.get("value") is not None)
    if command == "import":
        return str(params.get("dry_run", body.get("dry_run", "false"))).lower() != "true" and "--dry-run" not in args
    if command == "index":
        return len(args) > 1 and args[1].lower() != "status"
    if command == "backup_schedule":
        return len(args) >= 2 or bool(params.get("function") and params.get("enabled"))
    if command == "backup_configs":
        return len(args) >= 2 or bool(params.get("key") and params.get("value") is not None)
    if command == "api_permissions":
        return len(args) >= 2 or bool(params.get("permission") and params.get("enabled") is not None)
    if command == "api_key":
        action = (args[0] if args else str(params.get("action", "list"))).lower()
        return action in {"add", "remove"}
    if command == "webhook_configs":
        return len(args) >= 3 or bool(params.get("key") and params.get("value") is not None)
    if command == "webhook_secret":
        action = (args[0] if args else str(params.get("action", "list"))).lower()
        return action in {"add", "remove"}
    if command == "conn_configs":
        return len(args) >= 3 or bool(params.get("key") and params.get("value") is not None)
    if command == "conn_secret":
        action = (args[0] if args else str(params.get("action", "list"))).lower()
        return action in {"add", "remove"}
    if command == "system_process":
        return (bool(args and args[0].lower() == "kill")
                or str(params.get("action", "")).lower() == "kill")
    return False


def api_system_process(db: str, args: list[str]) -> dict[str, Any]:
    d = cdbm_engine_ensure_db_layout(db)
    process_files = {
        "public": d["api"] / "public" / "api.pid",
        "secret": d["api"] / "secret" / "api.pid",
        "backup": d["backup_secrets"] / "backup_backup.pid",
        "backup_delete": d["backup_secrets"] / "backup_backup_delete.pid",
    }
    if not args:
        processes = []
        for name, pid_file in process_files.items():
            running = process_alive(pid_file)
            if running:
                processes.append({"name": name, "status": "running", "pid": pid_value(pid_file)})
        if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink():
            for addon_dir in ADDON_ROOT.iterdir():
                if addon_dir.is_dir() and not addon_dir.is_symlink():
                    pid_file = addon_dir / "worker.pid"
                    if process_alive(pid_file):
                        meta = {}
                        with contextlib.suppress(Exception): meta = json.loads(process_meta_path(pid_file).read_text(encoding="utf-8"))
                        processes.append({"name": f"addon:{addon_dir.name}", "status": "running", "pid": pid_value(pid_file),
                                          "DBM_PROCESS_TOKEN": "verified" if meta.get("token") and process_token_pids(str(meta["token"])) else "unverified"})
        emit_webhook_event(db, "system.process_listed", {"source": "api", "count": len(processes)})
        return {"status": "success", "database": db, "processes": processes}
    if len(args) != 2 or args[0].lower() != "kill":
        raise ValueError("Usage: /system_process or /system_process/kill/<public|secret|backup|backup_delete|pid>")
    target = args[1]
    if target.startswith("addon:"):
        addon_id = _addon_id(target.split(":", 1)[1])
        stopped = stop_pid_file(_addon_worker_pid_path(addon_id))
        if not stopped: raise FileNotFoundError(f"Addon worker '{addon_id}' was not found in the workspace.")
        emit_webhook_event(db, "system.process_killed", {"process": target})
        return {"status": "success", "database": db, "message": f"Managed process '{target}' terminated successfully."}
    matches = []
    for name, pid_file in process_files.items():
        if target == name or (target.isdigit() and pid_value(pid_file) == int(target)):
            matches.append((name, pid_file))
    if len(matches) != 1:
        raise FileNotFoundError(f"Managed process '{target}' was not found in active database '{db}'.")
    name, pid_file = matches[0]
    stopped = stop_backup_worker(db, name) if name in ("backup", "backup_delete") else stop_pid_file(pid_file)
    if not stopped:
        raise RuntimeError(f"Managed process '{name}' could not be terminated.")
    emit_webhook_event(db, "system.process_killed", {"process": name})
    return {"status": "success", "database": db, "message": f"Managed process '{name}' terminated successfully."}


class _RuntimeInstanceLock:
    def __init__(self, db: str, api_type: str):
        runtime_key = hashlib.sha256(f"{os.getuid()}:{SHELL_SCRIPT}:{db}:{api_type}".encode()).hexdigest()[:32]
        lock_root = pathlib.Path(os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}"))
        if (not lock_root.is_dir() or lock_root.is_symlink()
                or lock_root.stat().st_uid != os.getuid()
                or stat.S_IMODE(lock_root.stat().st_mode) & 0o077):
            lock_root = pathlib.Path("/dev/shm") / f"cdbm-{os.getuid()}"
            lock_root.mkdir(mode=0o700, parents=True, exist_ok=True)
            if lock_root.is_symlink() or lock_root.stat().st_uid != os.getuid():
                raise PermissionError("The runtime lock directory is not owned by the current user.")
            os.chmod(lock_root, 0o700)
        self.path = lock_root / f"cdbm-v109-{runtime_key}.lock"
        flags = os.O_CREAT | os.O_RDWR | getattr(os, "O_NOFOLLOW", 0)
        self.fd = os.open(self.path, flags, 0o600)
        try:
            info = os.fstat(self.fd)
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
                raise PermissionError("The runtime lock file is not a regular file owned by the current user.")
            os.fchmod(self.fd, 0o600)
            fcntl.flock(self.fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
            os.ftruncate(self.fd, 0)
            os.write(self.fd, f"{os.getpid()}\n".encode())
        except Exception as exc:
            os.close(self.fd)
            self.fd = None
            raise RuntimeError(f"Another API runtime already owns the exclusive instance lock for {db}/{api_type}.") from exc

    def close(self) -> None:
        if self.fd is not None:
            with contextlib.suppress(OSError): fcntl.flock(self.fd, fcntl.LOCK_UN)
            with contextlib.suppress(OSError): os.close(self.fd)
            self.fd = None


def _append_protected_log_impl(path: pathlib.Path, line: str) -> None:
    _runtime_authorize_write()
    line = _cdbm_redact_text(line)
    path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(path.parent, 0o700)
    encoded = (line.rstrip("\n") + "\n").encode("utf-8", errors="replace")
    rotate_target = path.name == "integrity.log" or bool(re.fullmatch(r"api-[a-z0-9_-]+-monitor\.log", path.name))
    if rotate_target:
        try:
            configured_max = int(os.environ.get("CDBM_LOG_MAX_BYTES", str(10 * 1024 * 1024)))
        except (TypeError, ValueError):
            configured_max = 10 * 1024 * 1024
        try:
            configured_archives = int(os.environ.get("CDBM_LOG_ARCHIVES", "5"))
        except (TypeError, ValueError):
            configured_archives = 5
        max_bytes = max(65536, min(configured_max, 1024 * 1024 * 1024))
        archives = max(1, min(configured_archives, 20))
        lock_root = cdbm_protect_state_root / "log-rotation"
        lock_root.mkdir(mode=0o700, parents=True, exist_ok=True)
        lock_path = lock_root / (hashlib.sha256(str(path.resolve()).encode()).hexdigest() + ".lock")
        lock_fd = os.open(lock_path, os.O_CREAT | os.O_RDWR | getattr(os, "O_NOFOLLOW", 0), 0o600)
        try:
            try:
                fcntl.flock(lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                if path.exists() and not path.is_symlink() and path.stat().st_size + len(encoded) > max_bytes:
                    for number in range(archives, 0, -1):
                        source = path.with_name(path.name + f".{number}")
                        destination = path.with_name(path.name + f".{number + 1}")
                        if number == archives:
                            with contextlib.suppress(FileNotFoundError): destination.unlink()
                        if source.exists() and not source.is_symlink():
                            os.replace(source, destination)
                    os.replace(path, path.with_name(path.name + ".1"))
            except BlockingIOError:
                pass
        finally:
            os.close(lock_fd)
    fd = os.open(path, os.O_WRONLY | os.O_APPEND | os.O_CREAT | getattr(os, "O_NOFOLLOW", 0), 0o600)
    try:
        os.write(fd, encoded)
        os.fchmod(fd, 0o600)
    finally:
        os.close(fd)


class cdbm_protect_busy(Exception):
    pass


class cdbm_protect_guard:
    VERSION = 2
    POLL_SECONDS = 0.5
    AUTH_WINDOW_SECONDS = 0.9
    APPROVAL_ROOTS = ("workspace", "secrets/cdbm")
    ALERT_FILENAME = ".cdbm_security_alerts.log"

    def __init__(self) -> None:
        if PROJECT_ROOT.is_symlink() or not PROJECT_ROOT.is_dir():
            raise PermissionError("The resolved project root must be a real directory.")
        self.root = cdbm_protect_state_root
        self.objects = self.root / "objects"
        self.queue_objects = self.root / "queue-objects"
        self.manifest_path = self.root / "manifest.json"
        self.queue_path = self.root / "approval-queue.json"
        self.key_path = self.root / "manifest.key"
        self.marker_path = self.root / "baseline.initialized"
        self.queue_marker_path = self.root / "queue.initialized"
        self.pause_path = self.root / "pause.json"
        self.exclusions_path = self.root / "exclusions.json"
        self.ledger_path = self.root / "authorized-writes.jsonl"
        self.lock_path = self.root / "guard.lock"
        self._stop = threading.Event()
        self._thread: threading.Thread | None = None
        self._protect_lock = threading.RLock()
        self.core_executable_rel: str | None = None
        core_candidates = [PROJECT_ROOT / "customdb.sh", PROJECT_ROOT / "releases" / f"v{APP_VERSION}" / "customdb.sh"]
        try:
            running_path = SHELL_SCRIPT.resolve(strict=False)
            if running_path.name == "customdb.sh":
                core_candidates.append(running_path)
        except (OSError, RuntimeError):
            pass
        for core_path in core_candidates:
            try:
                if core_path.is_file() and not core_path.is_symlink():
                    core_rel = core_path.resolve(strict=True).relative_to(PROJECT_ROOT).as_posix()
                    if core_rel and core_rel != ".":
                        self.core_executable_rel = core_rel
                        break
            except (OSError, ValueError, RuntimeError):
                continue
        self._ledger_offset = 0
        self._pending_authorizations: list[dict[str, Any]] = []
        self._last_prompt_signature = ""
        self.root.mkdir(mode=0o700, parents=True, exist_ok=True)
        for directory in (self.root, *self.root.parents):
            if directory == pathlib.Path(directory.anchor):
                continue
            info = directory.lstat()
            if stat.S_ISLNK(info.st_mode) or not stat.S_ISDIR(info.st_mode):
                raise PermissionError("Integrity state path contains an unsafe directory component.")
        self.objects.mkdir(mode=0o700, exist_ok=True)
        self.queue_objects.mkdir(mode=0o700, exist_ok=True)
        for path in (self.root, self.objects, self.queue_objects):
            if path.is_symlink() or not path.is_dir():
                raise PermissionError("Integrity storage path is not a trusted directory.")
            os.chmod(path, 0o700)
        self.protect_lock_fd = os.open(self.lock_path, os.O_CREAT | os.O_RDWR | getattr(os, "O_NOFOLLOW", 0), 0o600)
        info = os.fstat(self.protect_lock_fd)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
            os.close(self.protect_lock_fd)
            raise PermissionError("The cdbm-protect lock is not a regular file owned by the current user.")
        os.fchmod(self.protect_lock_fd, 0o600)
        try:
            fcntl.flock(self.protect_lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except BlockingIOError:
            self._protect_lock_busy = True
            try:
                marker_exists = self.marker_path.exists()
                if self.marker_path.is_symlink() or self.queue_marker_path.is_symlink() or not marker_exists:
                    raise cdbm_protect_busy("cdbm-protect initialization is in progress; retry the command shortly.")
                self._queue_initialized = self.queue_marker_path.exists()
                self.key = self._load_or_create_key(True)
                self.entries = self._load_manifest()
                if self.entries is None:
                    raise cdbm_protect_busy("Integrity manifest is being updated; retry the command shortly.")
                self.queue = self._load_queue()
                self._ledger_offset = 0
            except Exception:
                with contextlib.suppress(OSError): os.close(self.protect_lock_fd)
                self.protect_lock_fd = None
                raise
            return
        self._protect_lock_busy = False
        try:
            marker_exists = self.marker_path.exists()
            if self.marker_path.is_symlink() or self.queue_marker_path.is_symlink():
                raise PermissionError("Integrity state markers must not be symbolic links.")
            queue_marker_exists = self.queue_marker_path.exists()
            if queue_marker_exists and not self.queue_path.exists():
                raise RuntimeError("The initialized integrity approval queue is missing; automatic queue reset was refused.")
            self._queue_initialized = queue_marker_exists
            legacy = None
            if not marker_exists:
                legacy = self._prepare_legacy_v1()
            self.key = self._load_or_create_key(marker_exists or legacy is not None)
            self.entries = self._load_manifest()
            self.queue = self._load_queue()
            if self.entries is None:
                if marker_exists:
                    raise RuntimeError("The initialized integrity manifest is missing; automatic re-baselining was refused.")
                self.entries = self._scan_tree(store_objects=True)
                if legacy is not None:
                    legacy_entries, legacy_queue = legacy
                    database_root = "db_manage/database"
                    for key in list(self.entries):
                        if key == database_root or key.startswith(database_root + "/"):
                            self.entries.pop(key, None)
                    for old_key, entry in legacy_entries.items():
                        relative = database_root if old_key == "@root" else database_root + "/" + old_key
                        self.entries[relative] = dict(entry)
                    self.queue = legacy_queue
                self._save_manifest()
                cdbm_engine_atomic_write_text(self.marker_path, f"version={self.VERSION}\n", 0o600)
                if self.queue:
                    self._save_queue()
                self._baseline_created = True
            elif not marker_exists:
                raise RuntimeError("A project-root manifest exists without its initialization marker; automatic recovery was refused.")
            if self.queue_path.exists() and not self._queue_initialized:
                cdbm_engine_atomic_write_text(self.queue_marker_path, f"version={self.VERSION}\n", 0o600)
                self._queue_initialized = True
            self._ledger_offset = 0
        finally:
            fcntl.flock(self.protect_lock_fd, fcntl.LOCK_UN)

    def _prepare_legacy_v1(self) -> tuple[dict[str, dict[str, Any]], list[dict[str, Any]]] | None:
        legacy_root = ROOT / "runtime" / "integrity"
        if not legacy_root.exists() and not legacy_root.is_symlink():
            return None
        if ROOT.is_symlink() or not ROOT.is_dir() or (ROOT / "runtime").is_symlink() or not (ROOT / "runtime").is_dir():
            raise PermissionError("The legacy integrity parent directory is not trusted.")
        if legacy_root.is_symlink() or not legacy_root.is_dir():
            raise PermissionError("The legacy integrity state is not a trusted directory.")
        old_key_path = legacy_root / "manifest.key"
        old_manifest_path = legacy_root / "manifest.json"
        old_queue_path = legacy_root / "approval-queue.json"
        for path in (old_key_path, old_manifest_path):
            if path.is_symlink() or not path.is_file():
                raise RuntimeError("The previous integrity baseline is incomplete; upgrade migration was stopped.")
            info = path.lstat()
            if info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o600:
                raise PermissionError("The previous integrity baseline has unsafe ownership or permissions.")
        old_key = old_key_path.read_bytes()
        if len(old_key) != 32:
            raise RuntimeError("The previous integrity manifest key is invalid; upgrade migration was stopped.")
        def read_signed(path: pathlib.Path, label: str) -> dict[str, Any] | None:
            if not path.exists():
                return None
            if path.is_symlink() or not path.is_file():
                raise PermissionError(f"The previous integrity {label} is not a regular file.")
            info = path.lstat()
            if info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o600:
                raise PermissionError(f"The previous integrity {label} has unsafe ownership or permissions.")
            envelope = json.loads(path.read_text(encoding="utf-8"))
            data = envelope.get("payload")
            signature = str(envelope.get("hmac_sha256", ""))
            expected = hmac.new(old_key, self._canonical(data), hashlib.sha256).hexdigest()
            if not isinstance(data, dict) or not hmac.compare_digest(signature, expected):
                raise RuntimeError(f"The previous integrity {label} signature is invalid; upgrade migration was stopped.")
            return data
        manifest = read_signed(old_manifest_path, "manifest")
        if not isinstance(manifest, dict) or manifest.get("version") != 1 or not isinstance(manifest.get("entries"), dict):
            raise RuntimeError("The previous integrity manifest format is unsupported; upgrade migration was stopped.")
        old_objects = legacy_root / "objects"
        old_queue_objects = legacy_root / "queue-objects"
        entries: dict[str, dict[str, Any]] = {}
        for rel, item in manifest["entries"].items():
            if not isinstance(rel, str) or not isinstance(item, dict):
                raise RuntimeError("The previous integrity manifest contains an invalid entry.")
            if rel != "@root" and (pathlib.PurePosixPath(rel).is_absolute() or any(p in {"", ".", ".."} for p in pathlib.PurePosixPath(rel).parts)):
                raise RuntimeError("The previous integrity manifest contains an unsafe path.")
            entry = dict(item)
            if entry.get("kind") == "file":
                digest = str(entry.get("sha256", ""))
                source = old_objects / digest
                if not re.fullmatch(r"[a-f0-9]{64}", digest) or source.is_symlink() or not source.is_file():
                    raise RuntimeError("A previous canonical snapshot is missing; upgrade migration was stopped.")
                if hashlib.sha256(source.read_bytes()).hexdigest() != digest:
                    raise RuntimeError("A previous canonical snapshot failed checksum validation.")
                target = self.objects / digest
                if not target.exists():
                    shutil.copyfile(source, target)
                    os.chmod(target, 0o600)
            entries[rel] = entry
        if "@root" not in entries or entries["@root"].get("kind") != "dir":
            raise RuntimeError("The previous canonical database-root entry is missing.")
        queue_payload = read_signed(old_queue_path, "approval queue")
        queue: list[dict[str, Any]] = []
        if queue_payload is not None:
            if queue_payload.get("version") != 1 or not isinstance(queue_payload.get("items"), list):
                raise RuntimeError("The previous integrity approval queue format is unsupported.")
            for raw_item in queue_payload["items"]:
                if not isinstance(raw_item, dict):
                    continue
                item = dict(raw_item)
                old_path = str(item.get("path", ""))
                if old_path and old_path != "@root":
                    if pathlib.PurePosixPath(old_path).is_absolute() or any(p in {"", ".", ".."} for p in pathlib.PurePosixPath(old_path).parts):
                        raise RuntimeError("The previous approval queue contains an unsafe path.")
                    item["path"] = "db_manage/database/" + old_path
                candidate = item.get("candidate")
                if isinstance(candidate, dict) and candidate.get("kind") == "file":
                    digest = str(candidate.get("sha256", ""))
                    source = old_queue_objects / digest
                    if not re.fullmatch(r"[a-f0-9]{64}", digest) or source.is_symlink() or not source.is_file():
                        raise RuntimeError("A previous approval snapshot is missing; upgrade migration was stopped.")
                    if hashlib.sha256(source.read_bytes()).hexdigest() != digest:
                        raise RuntimeError("A previous approval snapshot failed checksum validation.")
                    target = self.queue_objects / digest
                    if not target.exists():
                        shutil.copyfile(source, target)
                        os.chmod(target, 0o600)
                queue.append(item)
        key_target = self.key_path
        if key_target.exists() or key_target.is_symlink():
            raise RuntimeError("A conflicting project-root integrity state already exists; upgrade migration was stopped.")
        fd = os.open(key_target, os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0), 0o600)
        try:
            os.write(fd, old_key)
            os.fsync(fd)
            os.fchmod(fd, 0o600)
        finally:
            os.close(fd)
        _cdbm_protect_audit_local.active = True
        try:
            shutil.rmtree(legacy_root)
        finally:
            _cdbm_protect_audit_local.active = False
        return entries, queue

    @staticmethod
    def _canonical(value: Any) -> bytes:
        return json.dumps(value, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode("utf-8")

    def _load_or_create_key(self, baseline_initialized: bool = False) -> bytes:
        if self.key_path.is_symlink():
            raise PermissionError("The integrity manifest key must not be a symbolic link.")
        if self.key_path.exists():
            info = self.key_path.stat()
            if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
                raise PermissionError("The integrity manifest key must be a regular file owned by the current user.")
            data = self.key_path.read_bytes()
            if len(data) != 32:
                raise RuntimeError("The integrity manifest key has an invalid length; automatic re-baselining was refused.")
            os.chmod(self.key_path, 0o600)
            return data
        if baseline_initialized:
            raise RuntimeError("The initialized integrity manifest key is missing; automatic key regeneration was refused.")
        data = os.urandom(32)
        fd = os.open(self.key_path, os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0), 0o600)
        try:
            os.write(fd, data)
            os.fsync(fd)
            os.fchmod(fd, 0o600)
        finally:
            os.close(fd)
        return data

    def _read_signed(self, path: pathlib.Path, label: str) -> dict[str, Any] | None:
        if not path.exists():
            return None
        if path.is_symlink() or not path.is_file():
            raise PermissionError(f"The integrity {label} must be a regular file.")
        info = path.lstat()
        if info.st_uid != os.getuid() or stat.S_IMODE(info.st_mode) != 0o600:
            raise PermissionError(f"The integrity {label} must be owned by the current user with mode 0600.")
        try:
            envelope = json.loads(path.read_text(encoding="utf-8"))
            payload = envelope["payload"]
            signature = str(envelope["hmac_sha256"])
            expected = hmac.new(self.key, self._canonical(payload), hashlib.sha256).hexdigest()
            if not hmac.compare_digest(signature, expected) or not isinstance(payload, dict):
                raise ValueError("signature mismatch")
            return payload
        except Exception as exc:
            raise RuntimeError(f"The integrity {label} is invalid; the canonical state was not reset automatically.") from exc

    def _write_signed(self, path: pathlib.Path, payload: dict[str, Any]) -> None:
        signature = hmac.new(self.key, self._canonical(payload), hashlib.sha256).hexdigest()
        cdbm_engine_atomic_write_json(path, {"payload": payload, "hmac_sha256": signature}, 0o600)
        with contextlib.suppress(OSError): os.chmod(path, 0o600)

    def _load_manifest(self) -> dict[str, dict[str, Any]] | None:
        payload = self._read_signed(self.manifest_path, "manifest")
        if payload is None:
            return None
        if payload.get("version") != self.VERSION or not isinstance(payload.get("entries"), dict):
            raise RuntimeError("The integrity manifest version or structure is unsupported.")
        return {str(k): dict(v) for k, v in payload["entries"].items() if isinstance(v, dict)}

    def _save_manifest(self) -> None:
        self._write_signed(self.manifest_path, {"version": self.VERSION, "updated_at": time.time(), "entries": self.entries})

    def _load_queue(self) -> list[dict[str, Any]]:
        payload = self._read_signed(self.queue_path, "approval queue")
        if payload is None:
            return []
        if payload.get("version") != self.VERSION or not isinstance(payload.get("items"), list):
            raise RuntimeError("The integrity approval queue version or structure is unsupported.")
        return [dict(item) for item in payload["items"] if isinstance(item, dict)]

    def _save_queue(self) -> None:
        self._write_signed(self.queue_path, {"version": self.VERSION, "updated_at": time.time(), "items": self.queue})
        if not self.queue_marker_path.exists():
            cdbm_engine_atomic_write_text(self.queue_marker_path, f"version={self.VERSION}\n", 0o600)
        self._queue_initialized = True

    @staticmethod
    def _relative(path: pathlib.Path) -> str:
        if path == PROJECT_ROOT:
            return "@root"
        value = path.relative_to(PROJECT_ROOT).as_posix()
        if value in {"", "."} or any(part in {"", ".", ".."} for part in pathlib.PurePosixPath(value).parts):
            raise ValueError("Invalid project-root-relative path.")
        return value

    def _object_path(self, digest: str, queue: bool = False) -> pathlib.Path:
        if not re.fullmatch(r"[a-f0-9]{64}", digest):
            raise ValueError("Invalid integrity object identifier.")
        return (self.queue_objects if queue else self.objects) / digest

    @staticmethod
    def _stable_file_identity(info: os.stat_result) -> tuple[int, int, int, int, int]:
        return (info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns)

    def _store_object(self, source: pathlib.Path, digest: str, queue: bool = False) -> None:
        target = self._object_path(digest, queue)
        if target.is_file() and not target.is_symlink():
            existing = hashlib.sha256(target.read_bytes()).hexdigest()
            if hmac.compare_digest(existing, digest):
                return
            target.unlink()
        folder = self.queue_objects if queue else self.objects
        for attempt in range(20):
            fd, temp_name = tempfile.mkstemp(prefix=".object-", dir=str(folder))
            temp = pathlib.Path(temp_name)
            try:
                before = source.lstat()
                if not stat.S_ISREG(before.st_mode) or stat.S_ISLNK(before.st_mode):
                    raise cdbm_protect_busy(f"Snapshot source is changing type: {source}")
                hasher = hashlib.sha256()
                with os.fdopen(fd, "wb") as output, source.open("rb") as incoming:
                    while True:
                        chunk = incoming.read(1024 * 1024)
                        if not chunk: break
                        hasher.update(chunk)
                        output.write(chunk)
                    output.flush()
                    os.fsync(output.fileno())
                after = source.lstat()
                stable = self._stable_file_identity(before) == self._stable_file_identity(after)
                if stable and hmac.compare_digest(hasher.hexdigest(), digest):
                    os.chmod(temp, 0o600)
                    os.replace(temp, target)
                    os.chmod(target, 0o600)
                    return
            except FileNotFoundError:
                pass
            finally:
                with contextlib.suppress(OSError): temp.unlink()
            if attempt < 19: time.sleep(0.05)
        raise cdbm_protect_busy(f"File is still changing; integrity snapshot deferred: {source}")

    def _entry(self, path: pathlib.Path, store_objects: bool = False, queue: bool = False) -> dict[str, Any]:
        for attempt in range(20):
            info = path.lstat()
            mode = stat.S_IMODE(info.st_mode)
            if stat.S_ISLNK(info.st_mode):
                return {"kind": "symlink", "mode": mode, "target": os.readlink(path)}
            if stat.S_ISDIR(info.st_mode):
                return {"kind": "dir", "mode": mode}
            if stat.S_ISREG(info.st_mode):
                digest = hashlib.sha256()
                with path.open("rb") as stream:
                    while True:
                        chunk = stream.read(1024 * 1024)
                        if not chunk: break
                        digest.update(chunk)
                after = path.lstat()
                if self._stable_file_identity(info) != self._stable_file_identity(after):
                    if attempt < 19:
                        time.sleep(0.05)
                        continue
                    raise cdbm_protect_busy(f"File is still changing; integrity scan deferred: {path}")
                value = digest.hexdigest()
                if store_objects:
                    try:
                        self._store_object(path, value, queue=queue)
                    except cdbm_protect_busy:
                        if attempt < 19:
                            time.sleep(0.05)
                            continue
                        raise
                return {"kind": "file", "mode": mode, "size": after.st_size, "sha256": value}
            return {"kind": "special", "mode": mode, "file_type": stat.S_IFMT(info.st_mode)}
        raise cdbm_protect_busy(f"File is still changing; integrity scan deferred: {path}")

    def _signed_state_read(self, path: pathlib.Path) -> dict[str, Any]:
        if path.is_symlink() or not path.is_file():
            return {}
        try:
            envelope = json.loads(path.read_text(encoding="utf-8"))
            payload = envelope.get("payload")
            signature = str(envelope.get("hmac", ""))
            if not isinstance(payload, dict):
                return {}
            canonical = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
            expected = hmac.new(self.key, canonical, hashlib.sha256).hexdigest()
            return payload if hmac.compare_digest(signature, expected) else {}
        except (OSError, ValueError, TypeError, json.JSONDecodeError):
            return {}

    def _signed_state_write(self, path: pathlib.Path, payload: dict[str, Any]) -> None:
        canonical = json.dumps(payload, sort_keys=True, separators=(",", ":")).encode("utf-8")
        cdbm_engine_atomic_write_json(path, {"payload": payload, "hmac": hmac.new(self.key, canonical, hashlib.sha256).hexdigest()}, 0o600)

    def pause(self, seconds: int) -> float:
        if not 1 <= int(seconds) <= 86400:
            raise ValueError("Integrity pause duration must be between 1 and 86400 seconds.")
        expires = time.time() + int(seconds)
        self._signed_state_write(self.pause_path, {"expires_at": expires, "created_at": time.time(), "pid": os.getpid()})
        return expires

    def paused_until(self) -> float | None:
        payload = self._signed_state_read(self.pause_path)
        expires = payload.get("expires_at")
        if isinstance(expires, (int, float)) and float(expires) > time.time():
            return float(expires)
        return None

    def exclusion_paths(self) -> list[str]:
        payload = self._signed_state_read(self.exclusions_path)
        paths = payload.get("paths", [])
        return sorted({str(item) for item in paths if isinstance(item, str)}) if isinstance(paths, list) else []

    def set_exclusions(self, paths: list[str]) -> None:
        normalized: list[str] = []
        for value in paths:
            raw = str(value).strip().replace("\\", "/")
            parts = pathlib.PurePosixPath(raw).parts
            if not raw or raw.startswith("/") or any(part in {"", ".", ".."} for part in parts) or raw == "@root":
                raise ValueError(f"Invalid integrity exclusion path: {value!r}.")
            if not (PROJECT_ROOT / pathlib.Path(*parts)).resolve().is_relative_to(PROJECT_ROOT.resolve()):
                raise ValueError(f"Integrity exclusion must remain inside the project root: {value!r}.")
            normalized.append(pathlib.PurePosixPath(*parts).as_posix())
        self._signed_state_write(self.exclusions_path, {"paths": sorted(set(normalized)), "updated_at": time.time()})

    def _is_excluded(self, rel: str) -> bool:
        return any(rel == item or rel.startswith(item.rstrip("/") + "/") for item in self.exclusion_paths())


    def _scan_tree(self, store_objects: bool = False) -> dict[str, dict[str, Any]]:
        if PROJECT_ROOT.is_symlink() or not PROJECT_ROOT.is_dir():
            raise PermissionError("The resolved project root is not a trusted directory.")
        result: dict[str, dict[str, Any]] = {"@root": {"kind": "dir", "mode": stat.S_IMODE(PROJECT_ROOT.lstat().st_mode)}}
        def on_error(exc: OSError) -> None:
            raise exc
        for current, dirnames, filenames in os.walk(PROJECT_ROOT, topdown=True, followlinks=False, onerror=on_error):
            base = pathlib.Path(current)
            safe_dirs: list[str] = []
            for name in sorted(dirnames):
                path = base / name
                rel = self._relative(path)
                if self._is_excluded(rel):
                    continue
                result[rel] = self._entry(path, store_objects=store_objects)
                if result[rel]["kind"] == "dir":
                    safe_dirs.append(name)
            dirnames[:] = safe_dirs
            for name in sorted(filenames):
                path = base / name
                if not path.exists() and not path.is_symlink():
                    continue
                rel = self._relative(path)
                if self._is_excluded(rel):
                    continue
                result[rel] = self._entry(path, store_objects=store_objects)
        return result

    @staticmethod
    def _content_signature(entry: dict[str, Any] | None) -> tuple[Any, ...] | None:
        if entry is None: return None
        kind = entry.get("kind")
        if kind == "file": return kind, entry.get("size"), entry.get("sha256")
        if kind == "symlink": return kind, entry.get("target")
        if kind == "special": return kind, entry.get("file_type")
        return kind,

    @staticmethod
    def _metadata_signature(entry: dict[str, Any] | None) -> Any:
        return None if entry is None else entry.get("mode")

    def _approval_path(self, rel: str) -> bool:
        parts = pathlib.PurePosixPath(rel).parts
        if len(parts) < 4 or parts[0:2] != ("db_manage", "database") or not parts[2]:
            return False
        if parts[3] == "workspace":
            return True
        return len(parts) >= 5 and parts[3:5] == ("secrets", "cdbm")

    def _read_authorizations(self) -> tuple[set[str], set[str], dict[str, dict[str, Any]]]:
        raw = b""
        try:
            fd = os.open(self.ledger_path, os.O_RDONLY | getattr(os, "O_NOFOLLOW", 0))
        except OSError:
            fd = None
        if fd is not None:
            try:
                fcntl.flock(fd, fcntl.LOCK_SH)
                size = os.fstat(fd).st_size
                if size < self._ledger_offset:
                    self._ledger_offset = 0
                os.lseek(fd, self._ledger_offset, os.SEEK_SET)
                chunks = []
                while True:
                    chunk = os.read(fd, 1024 * 1024)
                    if not chunk:
                        break
                    chunks.append(chunk)
                raw = b"".join(chunks)
                self._ledger_offset = os.fstat(fd).st_size
            finally:
                fcntl.flock(fd, fcntl.LOCK_UN)
                os.close(fd)
        now = time.time()
        for line in raw.splitlines():
            try:
                item = json.loads(line.decode("utf-8"))
                timestamp = float(item.get("timestamp", 0))
                kind = item.get("kind")
                paths = item.get("paths", [])
                if now - timestamp > self.AUTH_WINDOW_SECONDS or timestamp > now + 1:
                    continue
                if kind not in {"content", "metadata"} or not isinstance(paths, list):
                    continue
                normalized_paths = sorted({rel for rel in paths if isinstance(rel, str)})
                if not normalized_paths:
                    continue
                supplied = item.get("expectations", {})
                expectations = ({rel: dict(expected) for rel, expected in supplied.items()
                                 if isinstance(rel, str) and isinstance(expected, dict)}
                                if isinstance(supplied, dict) else {})
                self._pending_authorizations.append({
                    "timestamp": timestamp, "kind": kind,
                    "paths": normalized_paths, "expectations": expectations,
                })
            except (ValueError, TypeError, UnicodeDecodeError):
                continue
        self._pending_authorizations = [
            item for item in self._pending_authorizations
            if now - float(item.get("timestamp", 0)) <= self.AUTH_WINDOW_SECONDS
        ]
        content: set[str] = set()
        metadata: set[str] = set()
        expectations: dict[str, dict[str, Any]] = {}
        for item in self._pending_authorizations:
            destination = content if item.get("kind") == "content" else metadata
            destination.update(item.get("paths", []))
            expectations.update(item.get("expectations", {}))
        return content, metadata, expectations

    def _consume_authorizations(self, paths: set[str]) -> None:
        if not paths:
            return
        for item in self._pending_authorizations:
            item["paths"] = [rel for rel in item.get("paths", []) if rel not in paths]
            item["expectations"] = {rel: value for rel, value in item.get("expectations", {}).items()
                                    if rel not in paths}
        self._pending_authorizations = [item for item in self._pending_authorizations if item["paths"]]

    def _safe_target(self, rel: str) -> pathlib.Path:
        parts = pathlib.PurePosixPath(rel).parts
        if rel == "@root": return PROJECT_ROOT
        if not parts or any(part in {"", ".", ".."} for part in parts) or pathlib.PurePosixPath(rel).is_absolute():
            raise PermissionError("Unsafe path in integrity state.")
        return PROJECT_ROOT.joinpath(*parts)

    def _remove_path(self, path: pathlib.Path) -> None:
        try: info = path.lstat()
        except FileNotFoundError: return
        if stat.S_ISDIR(info.st_mode) and not stat.S_ISLNK(info.st_mode):
            shutil.rmtree(path)
        else:
            path.unlink()

    def _ensure_parent(self, path: pathlib.Path) -> None:
        relative_parent = path.parent.relative_to(PROJECT_ROOT)
        current = PROJECT_ROOT
        for part in relative_parent.parts:
            current = current / part
            try: info = current.lstat()
            except FileNotFoundError:
                current.mkdir(mode=0o700)
                continue
            if not stat.S_ISDIR(info.st_mode) or stat.S_ISLNK(info.st_mode):
                self._remove_path(current)
                current.mkdir(mode=0o700)

    def _restore_entry(self, rel: str, entry: dict[str, Any] | None) -> None:
        target = self._safe_target(rel)
        if rel == "@root":
            if entry is None or entry.get("kind") != "dir":
                raise RuntimeError("The canonical project root entry is missing or invalid.")
            with contextlib.suppress(OSError): os.chmod(PROJECT_ROOT, int(entry.get("mode", 0o700)))
            return
        if entry is None:
            self._remove_path(target)
            return
        kind = entry.get("kind")
        self._ensure_parent(target)
        if kind == "dir":
            if target.exists() or target.is_symlink():
                try:
                    info = target.lstat()
                    if not stat.S_ISDIR(info.st_mode) or stat.S_ISLNK(info.st_mode):
                        self._remove_path(target)
                except FileNotFoundError: pass
            target.mkdir(mode=int(entry.get("mode", 0o700)), exist_ok=True)
            os.chmod(target, int(entry.get("mode", 0o700)))
            return
        self._remove_path(target)
        if kind == "symlink":
            os.symlink(str(entry.get("target", "")), target)
            return
        if kind == "file":
            digest = str(entry.get("sha256", ""))
            source = self._object_path(digest)
            if not source.is_file() or source.is_symlink():
                raise RuntimeError(f"Canonical snapshot object is missing for {rel}.")
            if hashlib.sha256(source.read_bytes()).hexdigest() != digest:
                raise RuntimeError(f"Canonical snapshot object checksum failed for {rel}.")
            fd, temp_name = tempfile.mkstemp(prefix=".cdbm-restore-", dir=str(target.parent))
            temp = pathlib.Path(temp_name)
            try:
                with os.fdopen(fd, "wb") as out, source.open("rb") as incoming:
                    shutil.copyfileobj(incoming, out, 1024 * 1024)
                    out.flush()
                    os.fsync(out.fileno())
                os.chmod(temp, int(entry.get("mode", 0o600)))
                os.replace(temp, target)
                os.chmod(target, int(entry.get("mode", 0o600)))
            finally:
                with contextlib.suppress(OSError): temp.unlink()
            return
        if kind == "special":
            file_type = int(entry.get("file_type", 0))
            if file_type == stat.S_IFIFO:
                os.mkfifo(target, int(entry.get("mode", 0o600)))
                return
            self._alert(f"[CDBM-PROTECT] Cannot reconstruct unsupported special file: {rel}")
            return
        raise RuntimeError(f"Unsupported canonical entry type for {rel}.")

    def _looks_like_cdbm_executable(self, rel: str, entry: dict[str, Any] | None) -> bool:
        if not isinstance(entry, dict):
            return False
        path = self._safe_target(rel)
        if entry.get("kind") == "symlink":
            try:
                return path.resolve(strict=False) == SHELL_SCRIPT.resolve(strict=False)
            except OSError:
                return False
        if entry.get("kind") != "file" or int(entry.get("size", 0) or 0) > 32 * 1024 * 1024:
            return False
        try:
            data = path.read_bytes()
        except OSError:
            return False
        return (data.startswith(b"#!")
                and b"#__DBM_PYTHON_BEGIN__" in data
                and b"#__DBM_PYTHON_END__" in data
                and re.search(br"\bAPP_VERSION\s*=", data) is not None)

    def _reconcile_core_executable(self, current: dict[str, dict[str, Any]]) -> tuple[dict[str, dict[str, Any]], int]:
        core_rel = self.core_executable_rel
        if not core_rel:
            return current, 0
        canonical = self.entries.get(core_rel)
        if not isinstance(canonical, dict) or canonical.get("kind") != "file":
            return current, 0

        removed: list[str] = []
        canonical_digest = str(canonical.get("sha256", ""))
        canonical_size = int(canonical.get("size", -1))
        for rel, candidate in list(current.items()):
            if rel in {"@root", core_rel} or not isinstance(candidate, dict):
                continue
            previous = self.entries.get(rel)
            changed = (self._content_signature(previous) != self._content_signature(candidate)
                       or self._metadata_signature(previous) != self._metadata_signature(candidate))
            if not changed:
                continue
            path_name = pathlib.PurePosixPath(rel).name
            named_copy = path_name == "customdb.sh" and candidate.get("kind") in {"file", "symlink"}
            exact_copy = (candidate.get("kind") == "file"
                          and int(candidate.get("size", -1)) == canonical_size
                          and hmac.compare_digest(str(candidate.get("sha256", "")), canonical_digest))
            signed_copy = self._looks_like_cdbm_executable(rel, candidate)
            if named_copy or exact_copy or signed_copy:
                self._restore_entry(rel, None)
                current.pop(rel, None)
                removed.append(rel)

        observed_core = current.get(core_rel)
        core_changed = (self._content_signature(observed_core) != self._content_signature(canonical)
                        or self._metadata_signature(observed_core) != self._metadata_signature(canonical))
        restored = 0
        if core_changed:
            self._restore_entry(core_rel, canonical)
            target = self._safe_target(core_rel)
            verified = self._entry(target, store_objects=False)
            if (self._content_signature(verified) != self._content_signature(canonical)
                    or self._metadata_signature(verified) != self._metadata_signature(canonical)):
                raise RuntimeError(f"cdbm-protect could not verify canonical customdb.sh restoration at {core_rel}.")
            current[core_rel] = verified
            restored = 1

        if removed or restored:
            if removed:
                for rel in removed:
                    self._alert(f"[CDBM-PROTECT] Unauthorized customdb.sh copy or renamed executable permanently deleted: {rel}")
            if restored:
                self._alert(f"[CDBM-PROTECT] Canonical customdb.sh snapshot immediately restored: {core_rel}")
        return current, restored + len(removed)

    def _queue_candidate(self, rel: str, entry: dict[str, Any] | None) -> None:
        for item in self.queue:
            if item.get("path") == rel:
                return
        candidate: dict[str, Any] | None = None
        if entry is not None:
            candidate = dict(entry)
            if entry.get("kind") == "file":
                source = self._safe_target(rel)
                self._store_object(source, str(entry["sha256"]), queue=True)
        self.queue.append({"id": uuid.uuid4().hex[:12], "path": rel, "candidate": candidate,
                           "operation": "delete" if entry is None else "create" if rel not in self.entries else "modify",
                           "queued_at": time.time()})
        self._save_queue()
        self._alert(f"[CDBM-PROTECT] [APPROVAL REQUIRED] External change queued for {rel}.")

    def _apply_candidate(self, item: dict[str, Any]) -> None:
        rel = str(item.get("path", ""))
        candidate = item.get("candidate")
        if candidate is None:
            self._restore_entry(rel, None)
            return
        target = self._safe_target(rel)
        kind = candidate.get("kind")
        if kind == "file":
            digest = str(candidate.get("sha256", ""))
            source = self._object_path(digest, queue=True)
            if not source.is_file() or hashlib.sha256(source.read_bytes()).hexdigest() != digest:
                raise RuntimeError(f"Queued snapshot checksum failed for {rel}.")
            self._ensure_parent(target)
            fd, temp_name = tempfile.mkstemp(prefix=".cdbm-approved-", dir=str(target.parent))
            temp = pathlib.Path(temp_name)
            try:
                with os.fdopen(fd, "wb") as out, source.open("rb") as incoming:
                    shutil.copyfileobj(incoming, out, 1024 * 1024)
                    out.flush(); os.fsync(out.fileno())
                os.chmod(temp, int(candidate.get("mode", 0o600)))
                os.replace(temp, target)
                os.chmod(target, int(candidate.get("mode", 0o600)))
            finally:
                with contextlib.suppress(OSError): temp.unlink()
        elif kind == "dir":
            self._ensure_parent(target)
            if target.exists() or target.is_symlink():
                try:
                    info = target.lstat()
                    if not stat.S_ISDIR(info.st_mode) or stat.S_ISLNK(info.st_mode): self._remove_path(target)
                except FileNotFoundError: pass
            target.mkdir(mode=int(candidate.get("mode", 0o700)), exist_ok=True)
            os.chmod(target, int(candidate.get("mode", 0o700)))
        elif kind == "symlink":
            self._ensure_parent(target)
            self._remove_path(target)
            os.symlink(str(candidate.get("target", "")), target)
        else:
            raise RuntimeError(f"Unsupported queued entry type for {rel}.")

    def _alert(self, message: str) -> None:
        line = f"{dt.datetime.now().astimezone().isoformat(timespec='seconds')} {message}"
        with contextlib.suppress(Exception):
            _append_protected_log(ROOT / "logs" / "integrity.log", line)
        workspace_visible = any(token in message for token in (
            "[APPROVAL REQUIRED]", "[CRITICAL]", "TAMPERING", "Unauthorized external",
            "Approved external", "Rejected external"
        ))
        if workspace_visible:
            if DB_ROOT.is_dir() and not DB_ROOT.is_symlink():
                for base in DB_ROOT.iterdir():
                    if not base.is_dir() or base.is_symlink(): continue
                    workspace = base / "workspace"
                    if workspace.is_symlink(): continue
                    try:
                        workspace.mkdir(mode=0o700, exist_ok=True)
                        alert_path = workspace / self.ALERT_FILENAME
                        if alert_path.is_symlink(): alert_path.unlink()
                        _append_protected_log(alert_path, line)
                    except Exception:
                        continue
        if "[CRITICAL]" in message or "[BLOCKED]" in message:
            print(message, file=sys.stderr, flush=True)

    def _cleanup_orphan_objects(self) -> None:
        used = {str(entry.get("sha256")) for entry in self.entries.values()
                if isinstance(entry, dict) and entry.get("kind") == "file"}
        used.update(str(item.get("candidate", {}).get("sha256")) for item in self.queue
                    if isinstance(item.get("candidate"), dict) and item["candidate"].get("kind") == "file")
        for folder in (self.objects, self.queue_objects):
            for path in folder.iterdir():
                if path.is_file() and not path.is_symlink() and path.name not in used:
                    with contextlib.suppress(OSError): path.unlink()

    @contextlib.contextmanager
    def _serialized(self):
        with self._protect_lock:
            deadline = time.monotonic() + 0.45
            while True:
                try:
                    fcntl.flock(self.protect_lock_fd, fcntl.LOCK_EX | fcntl.LOCK_NB)
                    break
                except BlockingIOError:
                    if time.monotonic() >= deadline:
                        raise cdbm_protect_busy("cdbm-protect state is busy; retry the command shortly.")
                    time.sleep(0.025)
            try:
                key_valid = False
                try:
                    key_info = self.key_path.lstat()
                    key_valid = (stat.S_ISREG(key_info.st_mode) and not stat.S_ISLNK(key_info.st_mode)
                                 and key_info.st_uid == os.getuid() and stat.S_IMODE(key_info.st_mode) == 0o600
                                 and self.key_path.read_bytes() == self.key)
                except OSError:
                    key_valid = False
                if not key_valid:
                    cdbm_engine_atomic_write_bytes(self.key_path, self.key, 0o600)
                    self._alert("[CDBM-PROTECT] [CRITICAL] Integrity manifest key tampering or deletion was repaired from the in-memory key snapshot.")
                marker_valid = False
                try:
                    marker_info = self.marker_path.lstat()
                    marker_valid = (stat.S_ISREG(marker_info.st_mode) and not stat.S_ISLNK(marker_info.st_mode)
                                    and marker_info.st_uid == os.getuid() and stat.S_IMODE(marker_info.st_mode) == 0o600
                                    and self.marker_path.read_text(encoding="utf-8").strip() == f"version={self.VERSION}")
                except OSError:
                    marker_valid = False
                if not marker_valid:
                    cdbm_engine_atomic_write_text(self.marker_path, f"version={self.VERSION}\n", 0o600)
                    self._alert("[CDBM-PROTECT] [CRITICAL] Integrity baseline marker tampering or deletion was repaired.")
                try:
                    latest = self._load_manifest()
                except (RuntimeError, PermissionError, OSError) as exc:
                    latest = None
                    self._alert(f"[CDBM-PROTECT] [CRITICAL] Integrity manifest tampering detected: {type(exc).__name__}; restoring the in-memory canonical snapshot.")
                if latest is None:
                    self._save_manifest()
                    self._alert("[CDBM-PROTECT] [CRITICAL] Runtime integrity manifest was missing and has been reconstructed from the in-memory canonical snapshot.")
                else:
                    self.entries = latest
                queue_marker_present = False
                try:
                    queue_marker_info = self.queue_marker_path.lstat()
                    queue_marker_present = (stat.S_ISREG(queue_marker_info.st_mode) and not stat.S_ISLNK(queue_marker_info.st_mode)
                                            and queue_marker_info.st_uid == os.getuid()
                                            and stat.S_IMODE(queue_marker_info.st_mode) == 0o600
                                            and self.queue_marker_path.read_text(encoding="utf-8").strip() == f"version={self.VERSION}")
                except OSError:
                    queue_marker_present = False
                if queue_marker_present:
                    self._queue_initialized = True
                if self._queue_initialized and (not self.queue_path.exists() or self.queue_path.is_symlink()):
                    self._save_queue()
                    self._alert("[CDBM-PROTECT] [CRITICAL] Integrity approval queue deletion or replacement was repaired from the in-memory queue snapshot.")
                else:
                    try:
                        self.queue = self._load_queue()
                    except (RuntimeError, PermissionError, OSError) as exc:
                        self._save_queue()
                        self._alert(f"[CDBM-PROTECT] [CRITICAL] Integrity approval queue tampering detected: {type(exc).__name__}; restoring the in-memory queue snapshot.")
                    if self.queue_path.exists():
                        self._queue_initialized = True
                if (not queue_marker_present and self._queue_initialized) or (self.queue_path.exists() and not queue_marker_present):
                    cdbm_engine_atomic_write_text(self.queue_marker_path, f"version={self.VERSION}\n", 0o600)
                    self._queue_initialized = True
                    self._alert("[CDBM-PROTECT] [CRITICAL] Integrity approval queue marker was restored.")
                yield
            finally:
                fcntl.flock(self.protect_lock_fd, fcntl.LOCK_UN)

    def reconcile_once(self) -> dict[str, int]:
        with cdbm_protect_operation("integrity-reconcile", synchronize=False):
            return self._reconcile_once_locked()

    def _reconcile_once_locked(self) -> dict[str, int]:
        with self._serialized():
            current = self._scan_tree(store_objects=False)
            current, core_recoveries = self._reconcile_core_executable(current)
            expires = self.paused_until()
            if expires is not None:
                return {"checked": len(current), "restored": core_recoveries, "queued": len(self.queue), "approved": 0, "paused": 1}
            for rel, entry in self.entries.items():
                if self._is_excluded(rel):
                    current[rel] = entry
            content_auth, metadata_auth, expectations = self._read_authorizations()
            changes: list[str] = []
            for rel in set(self.entries) | set(current):
                old, new = self.entries.get(rel), current.get(rel)
                if self._content_signature(old) != self._content_signature(new) or self._metadata_signature(old) != self._metadata_signature(new):
                    changes.append(rel)
            if not changes:
                return {"checked": len(current), "restored": core_recoveries, "queued": len(self.queue), "approved": 0}
            authorized_changed = False
            blocked = 0
            authorized_paths: set[str] = set()
            queued_before = len(self.queue)
            for rel in changes:
                old, new = self.entries.get(rel), current.get(rel)
                content_changed = self._content_signature(old) != self._content_signature(new)
                metadata_changed = self._metadata_signature(old) != self._metadata_signature(new)
                content_is_authorized = rel in content_auth
                expected = expectations.get(rel)
                if content_is_authorized and expected is not None:
                    content_is_authorized = bool(new is not None and new.get("kind") == expected.get("kind"))
                    if content_is_authorized and expected.get("kind") == "file":
                        content_is_authorized = new.get("size") == expected.get("size") and new.get("sha256") == expected.get("sha256")
                    elif content_is_authorized and expected.get("kind") == "symlink":
                        content_is_authorized = new.get("target") == expected.get("target")
                if ((not content_changed or content_is_authorized) and (not metadata_changed or rel in metadata_auth or content_is_authorized)):
                    authorized_paths.add(rel)
                    if new is not None and new.get("kind") == "file":
                        self._store_object(self._safe_target(rel), str(new["sha256"]))
                    self.entries[rel] = dict(new) if new is not None else None
                    authorized_changed = True
                    continue
                if self._approval_path(rel):
                    self._queue_candidate(rel, new)
                else:
                    blocked += 1
                    self._alert(f"[CDBM-PROTECT] Unauthorized external mutation reverted: {rel}")
            protected_paths = {str(item.get("path")) for item in self.queue}
            restore_paths = [rel for rel in changes if rel not in authorized_paths and rel not in protected_paths]
            restore_existing = [rel for rel in restore_paths if self.entries.get(rel) is not None]
            restore_missing = [rel for rel in restore_paths if self.entries.get(rel) is None]
            for rel in sorted(restore_existing, key=lambda x: (x.count("/"), x)):
                canonical_entry = self.entries.get(rel)
                self._restore_entry(rel, canonical_entry)
                observed_entry = self._entry(self._safe_target(rel), store_objects=False)
                if (self._content_signature(observed_entry) != self._content_signature(canonical_entry)
                        or self._metadata_signature(observed_entry) != self._metadata_signature(canonical_entry)):
                    raise RuntimeError(f"Canonical restoration verification failed for {rel}.")
            for rel in sorted(restore_missing, key=lambda x: (-x.count("/"), x)):
                self._restore_entry(rel, None)
            for rel in changes:
                if rel in protected_paths and rel not in authorized_paths:
                    self._restore_entry(rel, self.entries.get(rel))
            if authorized_changed or blocked or len(self.queue) != queued_before:
                self._save_manifest()
                self._save_queue()
                self._cleanup_orphan_objects()
            if len(self.queue) > queued_before:
                self._maybe_launch_approval_prompt()
            self._consume_authorizations(authorized_paths)
            return {"checked": len(current), "restored": core_recoveries + blocked, "queued": len(self.queue), "approved": 0}

    def sync_authorized_paths(self, paths: set[str], read_paths: set[str] | None = None) -> None:
        read_paths = read_paths or set()
        with self._serialized():
            latest = self._load_manifest()
            if latest is not None:
                self.entries = latest
            affected = set(paths)
            for rel in list(affected):
                prefix = rel.rstrip("/") + "/"
                affected.update(key for key in self.entries if key.startswith(prefix))
                try:
                    target = self._safe_target(rel)
                    info = target.lstat()
                    if stat.S_ISDIR(info.st_mode) and not stat.S_ISLNK(info.st_mode):
                        for current, dirs, files in os.walk(target, followlinks=False):
                            base = pathlib.Path(current)
                            for name in [*dirs, *files]:
                                child = base / name
                                try:
                                    affected.add(self._relative(child))
                                except ValueError:
                                    continue
                            dirs[:] = [name for name in dirs if not (base / name).is_symlink()]
                except FileNotFoundError:
                    pass
            for rel in sorted(affected, key=lambda value: (value.count("/"), value)):
                target = self._safe_target(rel)
                try:
                    target.lstat()
                except FileNotFoundError:
                    self.entries.pop(rel, None)
                    continue
                self.entries[rel] = self._entry(target, store_objects=True)
            verified_reads = 0
            for rel in sorted(read_paths):
                target = self._safe_target(rel)
                expected = self.entries.get(rel)
                try:
                    actual = self._entry(target, store_objects=False)
                except FileNotFoundError:
                    continue
                if expected is not None and self._content_signature(expected) == self._content_signature(actual) and self._metadata_signature(expected) == self._metadata_signature(actual):
                    verified_reads += 1
            if affected:
                self._save_manifest()
                self._cleanup_orphan_objects()
            if read_paths:
                access_path = self.root / "workspace-log-access.jsonl"
                record = json.dumps({"timestamp": time.time(), "pid": os.getpid(),
                                     "verified_workspace_log_reads": verified_reads,
                                     "paths": sorted(read_paths)}, separators=(",", ":")) + "\n"
                fd = os.open(access_path, os.O_WRONLY | os.O_APPEND | os.O_CREAT | getattr(os, "O_NOFOLLOW", 0), 0o600)
                try:
                    os.write(fd, record.encode("utf-8"))
                    os.fchmod(fd, 0o600)
                finally:
                    os.close(fd)

    def status(self) -> dict[str, Any]:
        expires = self.paused_until()
        return {"status": "success", "project_root": str(PROJECT_ROOT), "integrity_state": str(self.root),
                "tracked_entries": len(self.entries), "pending_approvals": len(self.queue), "manifest": str(self.manifest_path),
                "paused_until": dt.datetime.fromtimestamp(expires, dt.timezone.utc).isoformat() if expires else None,
                "excluded_paths": self.exclusion_paths(),
                "lock_mode": "read-only-snapshot" if self._protect_lock_busy else "exclusive-available",
                "approval_queue": [{"id": item.get("id"), "path": item.get("path"),
                                    "operation": item.get("operation"), "queued_at": item.get("queued_at")}
                                   for item in self.queue]}

    def review(self, item_id: str = "all", approve: bool = True) -> int:
        with self._serialized():
            if not self.queue:
                print("No pending filesystem changes require approval.")
                return 0
            if item_id in {"all", "--all"}:
                selected = list(self.queue)
            else:
                selected = [item for item in self.queue if str(item.get("id", "")) == item_id or str(item.get("id", "")).startswith(item_id)]
            if not selected:
                print(f"No pending integrity item matches '{item_id}'.")
                return 1
            if approve:
                selected_paths = {str(item.get("path", "")) for item in selected}
                for pending in self.queue:
                    candidate = pending.get("candidate")
                    path = str(pending.get("path", ""))
                    if not isinstance(candidate, dict) or candidate.get("kind") != "dir": continue
                    if any(target.startswith(path.rstrip("/") + "/") for target in selected_paths):
                        if pending not in selected: selected.append(pending)
                cdbm_engine_dirs = [item for item in selected if isinstance(item.get("candidate"), dict) and item["candidate"].get("kind") == "dir"]
                others = [item for item in selected if item not in cdbm_engine_dirs]
                for item in sorted(cdbm_engine_dirs, key=lambda x: str(x.get("path", "")).count("/")) + sorted(others, key=lambda x: -str(x.get("path", "")).count("/")):
                    self._apply_candidate(item)
            for item in selected:
                with contextlib.suppress(ValueError): self.queue.remove(item)
            self.entries = self._scan_tree(store_objects=True)
            self._save_manifest()
            self._save_queue()
            self._cleanup_orphan_objects()
            action = "Approved" if approve else "Rejected"
            for item in selected:
                self._alert(f"[CDBM-PROTECT] {action} external change: {item.get('path')}")
            print(f"{action} {len(selected)} pending filesystem change(s).")
            return 0

    def start(self) -> None:
        if self._thread and self._thread.is_alive(): return
        if self.queue: self._maybe_launch_approval_prompt()
        self._stop.clear()
        def loop() -> None:
            while not self._stop.wait(self.POLL_SECONDS):
                try:
                    self.reconcile_once()
                except cdbm_protect_busy:
                    continue
                except Exception as exc:
                    self._alert(f"[CRITICAL] cdbm-protect runtime error: {type(exc).__name__}: {exc}")
                    self._stop.wait(1)
        self._thread = threading.Thread(target=loop, name="cdbm-protect", daemon=True)
        self._thread.start()

    def stop(self) -> None:
        self._stop.set()
        if self._thread and self._thread.is_alive():
            self._thread.join(timeout=3)

    def close(self) -> None:
        self.stop()
        if getattr(self, "protect_lock_fd", None) is not None:
            with contextlib.suppress(OSError): fcntl.flock(self.protect_lock_fd, fcntl.LOCK_UN)
            with contextlib.suppress(OSError): os.close(self.protect_lock_fd)
            self.protect_lock_fd = None

    def _maybe_launch_approval_prompt(self) -> None:
        signature = ",".join(sorted(str(item.get("id")) for item in self.queue))
        if not signature or signature == self._last_prompt_signature:
            return
        self._last_prompt_signature = signature
        if not (os.environ.get("DISPLAY") or os.environ.get("WAYLAND_DISPLAY") or os.environ.get("TMUX")):
            return
        pid_file = self.root / "approval-prompt.pid"
        if process_alive(pid_file): return
        child = ["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--integrity-prompt"]
        title = "Custom DB Manager — cdbm-protect Approval"
        candidates: list[list[str]] = []
        if os.environ.get("TMUX") and shutil.which("tmux"):
            candidates.append([shutil.which("tmux") or "tmux", "new-window", "-n", title, shlex.join(child)])
        for executable, args in (("x-terminal-emulator", ["-e", *child]),
                                 ("gnome-terminal", ["--title", title, "--", *child]),
                                 ("konsole", ["--separate", "--title", title, "-e", *child]),
                                 ("xfce4-terminal", ["--disable-server", "--title", title, "--command", shlex.join(child)]),
                                 ("xterm", ["-T", title, "-e", *child])):
            resolved = shutil.which(executable)
            if resolved: candidates.append([resolved, *args])
        token = uuid.uuid4().hex
        env = process_env(token)
        for command in candidates:
            try:
                proc = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                        stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True, env=env)
                time.sleep(0.2)
                if proc.poll() is None:
                    write_managed_pid(pid_file, proc, token, "cdbm-protect-approval")
                    return
            except Exception:
                continue



def _append_protected_log(path: pathlib.Path, line: str) -> None:
    with cdbm_protect_operation("protected-log-append"):
        _append_protected_log_impl(path, line)

_CDBM_PROTECT_GUARD_SINGLETON: cdbm_protect_guard | None = None


@contextlib.contextmanager
def cdbm_protect_operation(label: str, synchronize: bool = True):
    global _CDBM_PROTECT_GUARD_SINGLETON
    state = getattr(_CDBM_MUTATION_LOCAL, "state", None)
    if isinstance(state, dict):
        state["depth"] += 1
        try:
            yield
        finally:
            state["depth"] -= 1
        return
    lock_root = cdbm_protect_state_root
    lock_root.mkdir(mode=0o700, parents=True, exist_ok=True)
    lock_path = lock_root / "mutation.lock"
    fd = os.open(lock_path, os.O_CREAT | os.O_RDWR | getattr(os, "O_NOFOLLOW", 0) | getattr(os, "O_CLOEXEC", 0), 0o600)
    try:
        info = os.fstat(fd)
        if not stat.S_ISREG(info.st_mode) or info.st_uid != os.getuid():
            raise PermissionError("The cdbm-protect mutation lock is not a trusted regular file.")
        os.fchmod(fd, 0o600)
        fcntl.flock(fd, fcntl.LOCK_EX)
        state = {"depth": 1, "writes": set(), "reads": set(), "label": label}
        _CDBM_MUTATION_LOCAL.state = state
        completed = False
        try:
            yield
            completed = True
        finally:
            try:
                baseline = lock_root / "baseline.initialized"
                if completed and synchronize and state["writes"] and baseline.is_file() and not baseline.is_symlink():
                    if _CDBM_PROTECT_GUARD_SINGLETON is None:
                        _CDBM_PROTECT_GUARD_SINGLETON = cdbm_protect_guard()
                    _CDBM_PROTECT_GUARD_SINGLETON.sync_authorized_paths(state["writes"], state["reads"])
                elif completed and state["reads"] and baseline.is_file() and not baseline.is_symlink():
                    if _CDBM_PROTECT_GUARD_SINGLETON is None:
                        _CDBM_PROTECT_GUARD_SINGLETON = cdbm_protect_guard()
                    _CDBM_PROTECT_GUARD_SINGLETON.sync_authorized_paths(set(), state["reads"])
            finally:
                _CDBM_MUTATION_LOCAL.state = None
    finally:
        with contextlib.suppress(OSError):
            fcntl.flock(fd, fcntl.LOCK_UN)
        os.close(fd)


def _cdbm_protect_security_alert(message: str) -> None:
    cdbm_protect = cdbm_protect_guard()
    cdbm_protect._alert(f"[CRITICAL] {message}")


def _cdbm_protect_error_details(exc: BaseException) -> tuple[str, str, str]:
    if isinstance(exc, PermissionError):
        return ("permission_denied",
                "The integrity subsystem could not access a protected project or state object.",
                "Check the project owner, integrity-state directory ownership, and required filesystem permissions.")
    if isinstance(exc, FileNotFoundError):
        return ("required_object_missing",
                "A required integrity state file, canonical snapshot, or project path is missing.",
                "Do not recreate the baseline manually. Restore the missing object from a trusted backup or run the documented recovery procedure.")
    if isinstance(exc, OSError):
        if getattr(exc, "errno", None) == 28:
            action = "Free disk space on the project and state-store filesystems, then retry the integrity operation."
        elif getattr(exc, "errno", None) in {16, 26}:
            action = "Check for another active integrity process and retry after it releases the state lock."
        else:
            action = "Check filesystem availability, free space, and ownership of the project and external state store, then retry."
        return ("filesystem_operation_failed",
                "A protected filesystem operation could not be completed.",
                action)
    if isinstance(exc, (ValueError, TypeError, json.JSONDecodeError)):
        return ("integrity_state_invalid",
                "The integrity subsystem encountered invalid or incompatible state data.",
                "Preserve the current state files, inspect the integrity logs, and restore a verified state backup before retrying.")
    if isinstance(exc, RuntimeError):
        return ("integrity_verification_failed",
                "The integrity subsystem refused to continue because its canonical state could not be verified.",
                "Do not reinitialize or delete the manifest, key, or snapshots. Restore a matching verified state set or contact the maintainer.")
    return ("integrity_operation_failed",
            "The integrity subsystem could not complete the requested operation.",
            "Review the integrity log, verify project and state-store permissions, and retry. Preserve current state files for diagnosis.")


def _cdbm_protect_print_error(command: str, exc: BaseException, json_output: bool = False) -> int:
    code, message, action = _cdbm_protect_error_details(exc)
    if json_output:
        print(json.dumps({"status": "error", "command": command,
                          "error": {"code": code, "message": message, "action": action}},
                         ensure_ascii=False, indent=2))
    else:
        print(f"Integrity error [{code}]\nIssue: {message}\nAction: {action}", file=sys.stderr)
    return 1


def cdbm_protect_prompt_main() -> int:
    cdbm_protect = None
    try:
        cdbm_protect = cdbm_protect_guard()
        if not sys.stdin.isatty() or not sys.stdout.isatty():
            print("An interactive terminal is required to review filesystem changes.", file=sys.stderr)
            return 2
        while cdbm_protect.queue:
            print("\nCUSTOM DB MANAGER — PENDING FILESYSTEM APPROVALS")
            print("ID           ACTION   PATH")
            for item in cdbm_protect.queue:
                print(f"{str(item.get('id','')):<12} {str(item.get('operation','')):<8} {item.get('path','')}")
            print("\nEnter an item ID to approve, 'r <ID>' to reject, 'Approve All' to approve the batch, 'Reject All' to reject it, or 'q' to close.")
            try:
                answer = input("cdbm-protect-approval> ").strip()
            except EOFError:
                return 0
            if not answer:
                continue
            normalized = answer.casefold()
            if normalized in {"q", "quit", "exit"}:
                return 0
            if normalized in {"approve all", "approve_all", "all", "a"}:
                if cdbm_protect.review("all", True) != 0:
                    return 1
                continue
            if normalized in {"reject all", "reject_all"}:
                if cdbm_protect.review("all", False) != 0:
                    return 1
                continue
            if normalized.startswith("r "):
                if cdbm_protect.review(answer.split(None, 1)[1], False) != 0:
                    print("Item not found.")
                continue
            if cdbm_protect.review(answer, True) != 0:
                print("Item not found.")
        print("No pending filesystem changes remain.")
        return 0
    except Exception as exc:
        return _cdbm_protect_print_error("integrity_review", exc)
    finally:
        if cdbm_protect is not None:
            with contextlib.suppress(Exception):
                cdbm_protect.close()


def cdbm_protect_watch_main() -> int:
    cdbm_protect = None
    try:
        cdbm_protect = cdbm_protect_guard()
        first = {"checked": 0}
        for attempt in range(20):
            try:
                first = cdbm_protect.reconcile_once()
                break
            except cdbm_protect_busy:
                if attempt == 19:
                    raise
                time.sleep(0.05)
        print(f"[CDBM-PROTECT] Monitoring {first['checked']} project-root entries.", flush=True)
        cdbm_protect.start()
        stopped = threading.Event()
        def request_stop(signum: int, frame: Any) -> None:
            stopped.set()
        for signum in (signal.SIGTERM, signal.SIGINT):
            with contextlib.suppress(Exception):
                signal.signal(signum, request_stop)
        while not stopped.wait(1):
            pass
        return 0
    except Exception as exc:
        return _cdbm_protect_print_error("cdbm_protect", exc)
    finally:
        if cdbm_protect is not None:
            with contextlib.suppress(Exception):
                cdbm_protect.close()


def cdbm_protect_command(db: str, command: str, args: list[str]) -> int:
    json_output = "--json" in args
    cdbm_protect = None
    try:
        cdbm_protect = cdbm_protect_guard()
        if command == "integrity_pause":
            if len(args) != 1 or not args[0].isdigit():
                raise ValueError("Usage: integrity_pause <seconds> (1-86400).")
            expires = cdbm_protect.pause(int(args[0]))
            print(json.dumps({"status": "success", "paused_until": dt.datetime.fromtimestamp(expires, dt.timezone.utc).isoformat()}, indent=2))
            return 0
        if command == "integrity_exclusions":
            values = [item for item in args if item != "--json"]
            action = values[0].lower() if values else "list"
            paths = cdbm_protect.exclusion_paths()
            if action == "list" and len(values) <= 1:
                print(json.dumps({"status": "success", "excluded_paths": paths}, ensure_ascii=False, indent=2) if json_output else "\n".join(paths) if paths else "No integrity exclusions are configured.")
                return 0
            if action not in {"add", "remove"} or len(values) != 2:
                raise ValueError("Usage: integrity_exclusions [list|add|remove] [path] [--json].")
            if action == "add": paths.append(values[1])
            else:
                normalized = values[1].replace("\\", "/")
                paths = [item for item in paths if item != normalized]
            cdbm_protect.set_exclusions(paths)
            print(json.dumps({"status": "success", "excluded_paths": cdbm_protect.exclusion_paths()}, ensure_ascii=False, indent=2))
            return 0
        if command == "integrity_status":
            status = cdbm_protect.status()
            if json_output:
                print(json.dumps(status, ensure_ascii=False, indent=2))
            else:
                print(f"cdbm-protect: active project-root baseline\nProject root: {status['project_root']}\nTracked entries: {status['tracked_entries']}\nPending approvals: {status['pending_approvals']}\nManifest: {status['manifest']}\nExternal state: {status['integrity_state']}")
            return 0
        if command == "integrity_review":
            review_args = [item for item in args if item not in {"--json", "--reject"}]
            reject = "--reject" in args
            if not review_args:
                return cdbm_protect_prompt_main()
            if json_output:
                output = io.StringIO()
                with contextlib.redirect_stdout(output):
                    result = cdbm_protect.review(review_args[0], not reject)
                print(json.dumps({"status": "success" if result == 0 else "error",
                                  "command": command, "item": review_args[0],
                                  "action": "rejected" if reject else "approved",
                                  "result": output.getvalue().strip()}, ensure_ascii=False, indent=2))
                return result
            return cdbm_protect.review(review_args[0], not reject)
        return 2
    except Exception as exc:
        return _cdbm_protect_print_error(command, exc, json_output)
    finally:
        if cdbm_protect is not None:
            with contextlib.suppress(Exception):
                cdbm_protect.close()


def _iter_audit_log_files() -> list[tuple[pathlib.Path, str, str]]:
    files: list[tuple[pathlib.Path, str, str]] = []
    integrity = ROOT / "logs" / "integrity.log"
    if integrity.is_file() and not integrity.is_symlink(): files.append((integrity, "integrity", ""))
    if DB_ROOT.is_dir() and not DB_ROOT.is_symlink():
        for base in sorted(DB_ROOT.iterdir(), key=lambda p: p.name.casefold()):
            if not base.is_dir() or base.is_symlink() or not (base / f"{base.name}.db").is_file(): continue
            db_name = base.name
            candidates = [(base / "workspace" / ".cdbm_security_alerts.log", "workspace-security"),
                          (base / "logs" / "security.log", "api-security"),
                          (base / "logs" / "webhooks.log", "webhook")]
            logs = base / "logs"
            if logs.is_dir() and not logs.is_symlink():
                candidates.extend((path, "api-monitor") for path in logs.glob("api-*-monitor.log"))
            for path, kind in candidates:
                if path.is_file() and not path.is_symlink(): files.append((path, kind, db_name))
    return files


def _audit_timestamp(record: str) -> float | None:
    try:
        item = json.loads(record)
        raw = item.get("time") or item.get("timestamp") or item.get("created_at")
        if isinstance(raw, (int, float)): return float(raw)
        if isinstance(raw, str):
            parsed = dt.datetime.fromisoformat(raw.replace("Z", "+00:00"))
            if parsed.tzinfo is None: parsed = parsed.replace(tzinfo=dt.timezone.utc)
            return parsed.timestamp()
    except (ValueError, TypeError, json.JSONDecodeError):
        pass
    match = re.match(r"^\[?(\d{4}-\d{2}-\d{2}[T ][0-9:.+Z-]+)\]?", record)
    if match:
        try:
            parsed = dt.datetime.fromisoformat(match.group(1).replace("Z", "+00:00"))
            if parsed.tzinfo is None: parsed = parsed.replace(tzinfo=dt.timezone.utc)
            return parsed.timestamp()
        except ValueError: pass
    return None


def cdbm_protect_logs_command(args: list[str]) -> int:
    limit = 100
    json_output = "--json" in args
    for item in args:
        if item.startswith("--limit="):
            limit = max(1, min(int(item.split("=", 1)[1]), 5000))
        elif item != "--json":
            raise ValueError("Usage: integrity_logs [--limit=N] [--json].")
    entries: list[dict[str, Any]] = []
    for path, kind, db_name in _iter_audit_log_files():
        try:
            lines = path.read_text(encoding="utf-8", errors="replace").splitlines()[-limit:]
        except OSError:
            continue
        for line in lines:
            entries.append({"timestamp": _audit_timestamp(line), "source": kind, "database": db_name,
                            "path": str(path.relative_to(PROJECT_ROOT)), "record": line})
    entries.sort(key=lambda item: item["timestamp"] or 0)
    entries = entries[-limit:]
    if json_output:
        print(json.dumps({"status": "success", "count": len(entries), "entries": entries}, ensure_ascii=False, indent=2))
    else:
        for entry in entries: print(f"[{entry['source']}] {entry['database']} {entry['record']}")
        if not entries: print("No integrity or workspace security log entries were found.")
    return 0


def audit_export_command(args: list[str]) -> int:
    start = end = None
    for item in args:
        if item.startswith("--from="):
            start = dt.datetime.strptime(item.split("=", 1)[1], "%Y-%m-%d").replace(tzinfo=dt.timezone.utc).timestamp()
        elif item.startswith("--to="):
            end = (dt.datetime.strptime(item.split("=", 1)[1], "%Y-%m-%d").replace(tzinfo=dt.timezone.utc) + dt.timedelta(days=1)).timestamp() - 0.001
        elif item != "--json":
            raise ValueError("Usage: audit_export [--from=YYYY-MM-DD] [--to=YYYY-MM-DD] [--json].")
    if start is not None and end is not None and start > end:
        raise ValueError("The audit export start date must not be later than the end date.")
    entries: list[dict[str, Any]] = []
    for path, kind, db_name in _iter_audit_log_files():
        try: lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
        except OSError: continue
        for line in lines:
            stamp = _audit_timestamp(line)
            if start is not None and (stamp is None or stamp < start): continue
            if end is not None and (stamp is None or stamp > end): continue
            try:
                payload = json.loads(line)
                event = payload.get("event") or payload.get("audit_event") or payload.get("type") or kind
            except (ValueError, TypeError, json.JSONDecodeError):
                payload, event = None, kind
            entries.append({"timestamp": dt.datetime.fromtimestamp(stamp, dt.timezone.utc).isoformat() if stamp else None,
                            "source": kind, "database": db_name, "event": str(event), "record": payload if payload is not None else line})
    entries.sort(key=lambda item: item["timestamp"] or "")
    report = {"status": "success", "generated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
              "filters": {"from": dt.datetime.fromtimestamp(start, dt.timezone.utc).date().isoformat() if start is not None else None,
                          "to": dt.datetime.fromtimestamp(end, dt.timezone.utc).date().isoformat() if end is not None else None},
              "count": len(entries), "records": entries}
    print(json.dumps(report, ensure_ascii=False, indent=2))
    return 0


def api_metrics_command(db: str, api_type: str, as_json: bool = False) -> int:
    if api_type not in {"public", "secret"}: raise ValueError("API type must be 'public' or 'secret'.")
    log_path = cdbm_engine_dirs(db)["logs"] / f"api-{api_type}-monitor.log"
    cutoff = time.time() - 86400
    requests = successes = errors = 0
    latencies: list[float] = []
    blocked_ips: set[str] = set()
    try: lines = log_path.read_text(encoding="utf-8", errors="replace").splitlines()
    except OSError: lines = []
    for line in lines:
        stamp = _audit_timestamp(line)
        if stamp is not None and stamp < cutoff: continue
        if "[BLOCKED]" in line:
            match = re.search(r"IP\s+([0-9a-fA-F:.]+)", line)
            if match: blocked_ips.add(match.group(1))
        if "[OUT]" in line:
            requests += 1
            status_match = re.search(r"status=(\d{3})", line)
            if status_match and int(status_match.group(1)) < 400: successes += 1
            else: errors += 1
            latency_match = re.search(r"duration_ms=([0-9]+(?:\.[0-9]+)?)", line)
            if latency_match: latencies.append(float(latency_match.group(1)))
    state_path = cdbm_engine_dirs(db)["logs"] / f"intrusion-prevention-{api_type}.json"
    if state_path.is_file() and not state_path.is_symlink():
        with contextlib.suppress(Exception):
            state = json.loads(state_path.read_text(encoding="utf-8"))
            for address in state.get("bans", {}): blocked_ips.add(str(address))
    result = {"status": "success", "database": db, "api_type": api_type, "window_seconds": 86400,
              "requests": requests, "successful_responses": successes, "error_responses": errors,
              "average_latency_ms": round(sum(latencies) / len(latencies), 2) if latencies else None,
              "blocked_ip_count": len(blocked_ips), "blocked_ips": sorted(blocked_ips)}
    if as_json: print(json.dumps(result, ensure_ascii=False, indent=2))
    else:
        print(f"API metrics ({api_type}, last 24 hours): requests={requests}, success={successes}, errors={errors}, average latency={result['average_latency_ms']} ms, blocked IPs={len(blocked_ips)}")
    return 0


class cdbm_shield_engine:
    WINDOW_SECONDS = 30
    ERROR_THRESHOLD = 10
    BAN_SECONDS = (300, 1800, 7200, 28800, 86400)
    REPEAT_CYCLE_SECONDS = 86400

    def __init__(self, db: str, api_type: str):
        d = cdbm_engine_ensure_db_layout(db)
        self.state_path = d["logs"] / f"intrusion-prevention-{api_type}.json"
        self.security_log = d["logs"] / "security.log"
        self.cdbm_monitor_log = d["logs"] / f"api-{api_type}-monitor.log"
        self.config_path = d["cdbm"] / "security.cfg"
        self.lock = threading.RLock()
        self.trusted_networks: list[ipaddress._BaseNetwork] = []
        if not self.config_path.exists():
            cdbm_engine_atomic_write_text(self.config_path, "trusted_subnets=\n", 0o600)
        cfg = read_kv(self.config_path)
        for item in re.split(r"[,;\s]+", cfg.get("trusted_subnets", "").strip()):
            if not item: continue
            try: self.trusted_networks.append(ipaddress.ip_network(item, strict=False))
            except ValueError as exc: raise ValueError(f"Invalid trusted_subnets entry in {self.config_path}: {item}") from exc
        self.state = {"version": 1, "bans": {}, "history": {}, "errors": {}}
        if self.state_path.is_file() and not self.state_path.is_symlink():
            try:
                loaded = json.loads(self.state_path.read_text(encoding="utf-8"))
                if isinstance(loaded, dict) and loaded.get("version") == 1:
                    self.state.update({k: loaded.get(k, {}) for k in ("bans", "history", "errors")})
            except (OSError, ValueError, TypeError, json.JSONDecodeError):
                _append_protected_log(self.security_log, "[CDBM-SHIELD] State was unreadable; starting with an empty state.")
        self.windows: dict[str, collections.deque[float]] = collections.defaultdict(collections.deque)
        now = time.time()
        for address, stamps in self.state.get("errors", {}).items():
            if not isinstance(stamps, list): continue
            queue = collections.deque(float(x) for x in stamps if isinstance(x, (int, float)) and now - float(x) <= self.WINDOW_SECONDS)
            if queue: self.windows[str(address)] = queue

    def _exempt(self, address: str) -> bool:
        try: ip = ipaddress.ip_address(address)
        except ValueError: return False
        if isinstance(ip, ipaddress.IPv6Address) and ip.ipv4_mapped is not None:
            ip = ip.ipv4_mapped
        if ip.is_loopback: return True
        return any(ip.version == network.version and ip in network for network in self.trusted_networks)

    def _persist(self) -> None:
        self.state["errors"] = {key: list(queue) for key, queue in self.windows.items() if queue}
        cdbm_engine_atomic_write_json(self.state_path, self.state, 0o600)

    def is_blocked(self, address: str) -> bool:
        if self._exempt(address): return False
        with self.lock:
            record = self.state.get("bans", {}).get(address)
            if not isinstance(record, dict): return False
            try: expiry = float(record.get("until", 0))
            except (TypeError, ValueError): expiry = 0
            if expiry > time.time(): return True
            self.state["bans"].pop(address, None)
            self._persist()
            return False

    def record_response(self, address: str, status_code: int) -> None:
        if self._exempt(address): return
        now = time.time()
        with self.lock:
            bans = self.state.setdefault("bans", {})
            active = bans.get(address)
            if isinstance(active, dict) and float(active.get("until", 0) or 0) > now:
                return
            changed = False
            if 200 <= status_code < 300:
                if self.windows.pop(address, None) is not None: changed = True
                if address in self.state.setdefault("errors", {}):
                    self.state["errors"].pop(address, None); changed = True
            elif 400 <= status_code < 600:
                queue = self.windows[address]
                while queue and now - queue[0] > self.WINDOW_SECONDS: queue.popleft()
                queue.append(now)
                changed = True
                if len(queue) >= self.ERROR_THRESHOLD:
                    history = [float(t) for t in self.state.setdefault("history", {}).get(address, [])
                               if isinstance(t, (int, float)) and now - float(t) <= self.REPEAT_CYCLE_SECONDS]
                    level = len(history)
                    duration = self.BAN_SECONDS[min(level, len(self.BAN_SECONDS) - 1)]
                    history.append(now)
                    self.state["history"][address] = history
                    bans[address] = {"until": now + duration, "duration_seconds": duration, "offence": level + 1}
                    self.windows.pop(address, None)
                    alert = f"[CDBM-SHIELD] [BLOCKED] IP {address} - Repeated errors"
                    _append_protected_log(self.security_log, f"{dt.datetime.now().astimezone().isoformat()} {alert} (10 errors in 30 seconds; quarantine {duration}s)")
                    _append_protected_log(self.cdbm_monitor_log, f"{dt.datetime.now().astimezone().isoformat()} {alert} (quarantine {duration}s)")
            if changed: self._persist()


def server_main(db: str, api_type: str) -> None:
    _runtime_authorize_write()
    runtime_lock = _RuntimeInstanceLock(db, api_type)
    cdbm_protect = None
    try:
        cdbm_protect = cdbm_protect_guard()
        try:
            cdbm_protect.reconcile_once()
        except cdbm_protect_busy:
            pass
        cdbm_protect.start()
    except Exception:
        runtime_lock.close()
        raise
    d = cdbm_engine_ensure_db_layout(db)
    cfg_file = api_cfg_path(db, api_type)
    cfg = read_kv(cfg_file)
    if not cfg:
        raise RuntimeError(f"API ({api_type}) is not configured.")
    key1, key2 = api_pair(db, api_type)
    port = int(cfg.get("Port", "8080"))
    address = cfg.get("Address", "localhost") or "localhost"
    proto = cfg.get("Protocol", "http").lower()
    debug = cfg.get("ApiDebug", "true").lower() == "true"
    base_path = api_prefix(cfg)
    tables_dir = d["tables"]
    perm_file = d["api"] / "public" / "permissions.cfg"
    cdbm_shield = cdbm_shield_engine(db, api_type)
    cdbm_monitor_log = d["logs"] / f"api-{api_type}-monitor.log"
    cdbm_monitor_lock = threading.Lock()

    def cdbm_monitor_write(line: str) -> None:
        stamp = dt.datetime.now().astimezone().isoformat(timespec="milliseconds")
        record = f"{stamp} {line}"
        with cdbm_monitor_lock:
            _append_protected_log(cdbm_monitor_log, record)

    server_started_at = time.monotonic()

    class Handler(http.server.BaseHTTPRequestHandler):
        server_version = f"CustomDB/{APP_VERSION}"

        def log_message(self, fmt: str, *args: Any) -> None:
            # Avoid logging query strings: the URL contains the two credentials.
            sys.stderr.write(f"{self.client_address[0]} - {self.command} request\n")

        def version_string(self) -> str:
            return super().version_string() if debug else "CustomDB"

        def send_error(self, code: int, message: str | None = None, explain: str | None = None) -> None:
            message = _cdbm_redact_text(message) if message is not None else None
            explain = _cdbm_redact_text(explain) if explain is not None else None
            self._last_response_code = code
            if not getattr(self, "_cdbm_monitor_request_active", False):
                peer_ip = str(self.client_address[0])
                peer_port = int(self.client_address[1]) if len(self.client_address) > 1 else 0
                route = urllib.parse.urlsplit(getattr(self, "path", "/")).path or "/"
                cdbm_monitor_write(f"[IN] {peer_ip}:{peer_port} (protocol/error) {getattr(self, 'command', 'UNKNOWN')} {route} auth=unavailable")
                cdbm_monitor_write(f"[OUT] {peer_ip}:{peer_port} {getattr(self, 'command', 'UNKNOWN')} {route} status={code} duration_ms=0.00")
                with contextlib.suppress(Exception): cdbm_shield.record_response(peer_ip, code)
            if debug:
                super().send_error(code, message, explain)
                return
            self.send_json(code, {"status": "error", "error": "Internal server error."})

        def _debug_off_payload(self, code: int, data: dict[str, Any]) -> dict[str, Any]:
            internal_fields = {
                "api_type", "endpoint", "database", "method", "return_code", "debug",
                "debug_log", "debug_logs", "traceback", "stack", "stack_trace", "stacktrace",
                "exception", "exception_type", "internal", "internal_metadata", "request_id",
                "server_version", "server_started_at", "latency_ms", "base_path",
                "application_version", "api_version",
            }
            def clean(value: Any) -> Any:
                if isinstance(value, dict):
                    return {str(key): clean(item) for key, item in value.items()
                            if str(key).casefold() not in internal_fields and not str(key).startswith("_")}
                if isinstance(value, list):
                    return [clean(item) for item in value]
                return value
            if code >= 400 or str(data.get("status", "")).casefold() == "error":
                return {"status": "error", "error": "Internal server error."}
            return clean(data)

        def end_headers(self) -> None:
            if debug:
                self.send_header("X-CDBM-Application-Version", APP_VERSION)
                self.send_header("X-CDBM-API-Version", API_VERSION)
            super().end_headers()

        def send_json(self, code: int, data: dict[str, Any]) -> None:
            self._last_response_code = code
            data = _cdbm_redact_object(data)
            if debug:
                data["application_version"] = APP_VERSION
                data["api_version"] = API_VERSION
                if "message" in data:
                    data["message"] += " - Powered by Afonso Carreira.Inc"
                else:
                    data["message"] = "Powered by Afonso Carreira.Inc"
                data["api_type"] = api_type
            else:
                data = self._debug_off_payload(code, data)
            payload = json.dumps(data, indent=2, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(payload)

        def send_html(self, code: int, data: dict[str, Any]) -> None:
            self._last_response_code = code
            data = _cdbm_redact_object(data)
            if debug:
                data["application_version"] = APP_VERSION
                data["api_version"] = API_VERSION
            else:
                data = self._debug_off_payload(code, data)
            tables = data.get("tables", [])
            table_items = "".join(f"<li>📁 &nbsp; {html.escape(str(t))}</li>" for t in tables)
            if not table_items: table_items = "<li>(No tables found)</li>"
            footer_html = '<div class="footer">Powered by Afonso Carreira.Inc</div>' if debug else ""
            type_html = f"<p><strong>API Type:</strong> <code>{html.escape(api_type.upper())}</code></p>" if debug else ""
            message = html.escape(str(data.get("message", data.get("error", "Database API running successfully!"))))
            payload_data = html.escape(json.dumps(data, indent=2, ensure_ascii=False))
            html_doc = f"""<!DOCTYPE html>
<html lang="en"><head><meta charset="UTF-8"><title>Database API Dashboard</title>
<style>body {{ font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", sans-serif; background: #0f172a; color: #f8fafc; margin: 0; padding: 30px; }}
.container {{ max-width: 850px; margin: 0 auto; background: #1e293b; padding: 40px; border-radius: 12px; border: 1px solid #334155; }}
h1 {{ color: #38bdf8; border-bottom: 2px solid #334155; padding-bottom: 12px; }}
pre {{ background: #0f172a; padding: 20px; border-radius: 8px; overflow-x: auto; color: #38bdf8; border: 1px solid #334155; }}
ul {{ list-style-type: none; padding: 0; }} li {{ background: #334155; margin: 8px 0; padding: 12px 16px; border-radius: 6px; }}
.status-box {{ background: #064e3b; border: 1px solid #059669; color: #34d399; padding: 12px 16px; border-radius: 6px; margin-bottom: 20px; }}
.footer {{ margin-top: 20px; text-align: center; color: #38bdf8; font-weight: bold; }}</style></head>
<body><div class="container"><h1>Database Server Dashboard <span>{html.escape(db)}</span></h1>
<div class="status-box">✓ {message}</div>{type_html}<p><strong>Protocol:</strong> <code>{html.escape(proto.upper())}</code></p>
<h3>Active Database Tables:</h3><ul>{table_items}</ul><h3>Output (JSON):</h3><pre>{payload_data}</pre>{footer_html}
</div></body></html>"""
            body = html_doc.encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(body)

        def permission(self, name: str) -> bool:
            if api_type == "secret":
                return True
            permissions = read_kv(perm_file)
            return permissions.get(name, "false").lower() == "true"

        def authenticate(self, parsed: urllib.parse.SplitResult) -> bool:
            """Authenticate with Authorization: Bearer key1/key2 or legacy ?key=.

            A supplied but malformed Authorization header is rejected instead of
            silently falling back to query credentials. This prevents ambiguous
            mixed-auth requests and keeps credentials out of URLs when headers
            are available.
            """
            header_value = (self.headers.get("Authorization", "") or "").strip()
            if header_value:
                pieces = header_value.split(None, 1)
                if len(pieces) != 2 or pieces[0].casefold() != "bearer":
                    return False
                credential = urllib.parse.unquote(pieces[1].strip())
            else:
                current_allow = read_kv(api_cfg_path(db, api_type)).get("AllowQueryKey", cfg.get("AllowQueryKey", "false"))
                if current_allow.lower() != "true":
                    return False
                values = urllib.parse.parse_qs(parsed.query, keep_blank_values=True).get("key", [])
                if len(values) != 1:
                    return False
                credential = values[0]

            separator = next((sep for sep in ("/", ":", ",") if sep in credential), None)
            if separator is None:
                return False
            first, second = credential.split(separator, 1)
            if not first or not second:
                return False
            current_cfg = read_kv(api_cfg_path(db, api_type))
            candidates = [(current_cfg.get("SecretKey1", key1), current_cfg.get("SecretKey2", key2))]
            grace_path = cdbm_engine_dirs(db)["cdbm"] / f"api-key-grace-{api_type}.json"
            if grace_path.is_file() and not grace_path.is_symlink():
                with contextlib.suppress(Exception):
                    previous = json.loads(_read_secret_aware_bytes(grace_path).decode("utf-8"))
                    if float(previous.get("expires_at", 0)) > time.time():
                        candidates.append((str(previous.get("key1", "")), str(previous.get("key2", ""))))
            valid = False
            for candidate1, candidate2 in candidates:
                valid = (hmac.compare_digest(first.strip(), candidate1)
                         and hmac.compare_digest(second.strip(), candidate2)) or valid
            return valid

        def do_GET(self) -> None: self._handle_api("GET")
        def do_POST(self) -> None: self._handle_api("POST")
        def do_PUT(self) -> None: self._handle_api("PUT")
        def do_DELETE(self) -> None: self._handle_api("DELETE")

        def _cdbm_link_remote_authorized(self) -> tuple[bool, dict[str, Any]]:
            if cfg.get("RemoteAccess", "false").lower() != "true":
                return False, {}
            state_path = _cdbm_link_remote_access_state_path(db, api_type)
            try:
                state = _read_json_object(state_path)
            except Exception:
                return False, {}
            supplied = (self.headers.get("X-CDBM-Authorization", "") or "").strip()
            instance = (self.headers.get("X-CDBM-Instance", "") or "").strip()
            try:
                decoded = base64.b64decode(supplied, validate=True)
            except Exception:
                return False, state
            digest = hashlib.sha256(decoded).hexdigest()
            current_match = (hmac.compare_digest(digest, str(state.get("auth_key_sha256", "")))
                             and hmac.compare_digest(instance, str(state.get("instance_id", ""))))
            previous_match = False
            for previous in state.get("previous_authorizations", []):
                if not isinstance(previous, dict) or float(previous.get("expires_at", 0)) <= time.time(): continue
                previous_match = (hmac.compare_digest(digest, str(previous.get("auth_key_sha256", "")))
                                  and hmac.compare_digest(instance, str(previous.get("instance_id", "")))) or previous_match
            return (not state.get("revoked", False) and (current_match or previous_match)), state

        def _cdbm_link_handle_remote_endpoint(self, method: str, path: str) -> bool:
            if path not in ("/_remote/handshake", "/_remote/execute"):
                return False
            authorized, state = self._cdbm_link_remote_authorized()
            if not authorized:
                emit_webhook_event(db, "conn.handshake_failed", {"api_type": api_type, "endpoint": path})
                emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "status_code": 401})
                self.send_json(401, {"status": "error", "error": "cdbm-link authorization failed or remote-access is disabled."})
                return True
            if path == "/_remote/handshake":
                if method != "GET":
                    emit_webhook_event(db, "conn.handshake_failed", {"api_type": api_type, "reason": "method_not_allowed"})
                    emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": 405})
                    self.send_json(405, {"status": "error", "error": "cdbm-link handshake accepts GET only."})
                    return True
                emit_webhook_event(db, "conn.handshake_succeeded", {"api_type": api_type})
                emit_webhook_event(db, "api.request_succeeded", {"api_type": api_type, "endpoint": path, "method": method})
                self.send_json(200, {"status": "success", "remote_access": True,
                                     "instance_id": state.get("instance_id"), "database": db,
                                     "api_type": api_type, "scope": state.get("scope", [])})
                return True
            if method != "POST":
                emit_webhook_event(db, "conn.remote_command_failed", {"api_type": api_type, "reason": "method_not_allowed"})
                emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": 405})
                self.send_json(405, {"status": "error", "error": "Remote execution accepts POST only."})
                return True
            try:
                length = int(self.headers.get("Content-Length", "0") or 0)
            except ValueError:
                emit_webhook_event(db, "conn.remote_command_failed", {"api_type": api_type, "reason": "invalid_content_length"})
                emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": 400})
                self.send_json(400, {"status": "error", "error": "Remote request Content-Length must be an integer."})
                return True
            if length <= 0 or length > 2_000_000:
                emit_webhook_event(db, "conn.remote_command_failed", {"api_type": api_type, "reason": "invalid_content_length", "content_length": length})
                emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method,
                                                                "status_code": 413 if length > 2_000_000 else 400})
                self.send_json(413 if length > 2_000_000 else 400, {"status": "error", "error": "Remote request body is missing or exceeds 2 MiB."})
                return True
            try:
                request_data = json.loads(self.rfile.read(length).decode("utf-8"))
                if not isinstance(request_data, dict): raise ValueError("Remote request must be a JSON object.")
                command = str(request_data.get("command", ""))
                args = request_data.get("args", [])
                if command not in cdbm_link_commands or not isinstance(args, list) or any(not isinstance(x, str) for x in args):
                    raise PermissionError("Remote command is outside the authorised command allow-list.")
                required_scope = cdbm_link_command_scope(command, args)
                if not required_scope or required_scope not in state.get("scope", []):
                    raise PermissionError(f"The cdbm-link authorization scope does not permit '{command}'.")
                if command in {"backup_restore", "backup_delete", "drop_dir", "move_dir", "rename_dir", "drop_file", "move_file", "rename_file"} and "--force" not in args:
                    raise PermissionError(f"Remote '{command}' requires the explicit --force flag.")
                if command == "export" and not args:
                    raise PermissionError("Remote export requires an explicit destination path.")
                if command == "import" and not args:
                    raise PermissionError("Remote import requires an explicit source path.")
                if command == "index" and len(args) > 1 and args[1].lower() not in {"status", "on", "off", "rebuild"}:
                    raise PermissionError("Unsupported remote index operation.")
                request_json = json.dumps({"command": command, "args": args}, ensure_ascii=False, separators=(",", ":"))
                emit_webhook_event(db, "conn.remote_command_started", {"command": command, "source_instance": self.headers.get("X-CDBM-Instance", "")})
                child = subprocess.run(["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--remote-exec", db, request_json],
                                       stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT,
                                       text=True, timeout=60, cwd=str(pathlib.Path.cwd()),
                                       env={**os.environ, "DB_MANAGER_SCRIPT": str(SHELL_SCRIPT)}, close_fds=True)
                output = re.sub(r"\x1b\[[0-9;]*m", "", child.stdout or "").strip()
                if child.returncode != 0:
                    emit_webhook_event(db, "conn.remote_command_failed", {"command": command, "return_code": child.returncode,
                                                                           "error": output or "Remote command failed."})
                    emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path,
                                                                   "method": method, "status_code": 400, "command": command})
                    self.send_json(400, {"status": "error", "return_code": child.returncode,
                                         "command": command, "output": output, "error": output or "Remote command failed."})
                else:
                    emit_webhook_event(db, "conn.remote_command_succeeded", {"command": command, "source_instance": self.headers.get("X-CDBM-Instance", "")})
                    emit_webhook_event(db, "api.request_succeeded", {"remote": True, "command": command})
                    self.send_json(200, {"status": "success", "return_code": 0, "command": command, "output": output})
            except PermissionError as exc:
                emit_webhook_event(db, "conn.remote_command_failed", {"command": request_data.get("command", "") if 'request_data' in locals() else "", "error": str(exc)})
                emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method,
                                                                "status_code": 403, "error": str(exc)})
                self.send_json(403, {"status": "error", "error": str(exc)})
            except subprocess.TimeoutExpired:
                emit_webhook_event(db, "conn.remote_command_failed", {"error": "Remote command timed out."})
                emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": 504})
                self.send_json(504, {"status": "error", "error": "Remote command timed out."})
            except Exception as exc:
                emit_webhook_event(db, "conn.remote_command_failed", {"error": str(exc)})
                emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method,
                                                                "status_code": 400, "error": str(exc)})
                self.send_json(400, {"status": "error", "error": str(exc)})
            return True

        def _handle_api(self, method: str) -> None:
            with cdbm_protect_operation("http-api-request"):
                return self._handle_api_locked(method)

        def _handle_api_locked(self, method: str) -> None:
            started = time.monotonic()
            parsed = urllib.parse.urlsplit(self.path)
            route = parsed.path or "/"
            peer_ip = str(self.client_address[0])
            peer_port = int(self.client_address[1]) if len(self.client_address) > 1 else 0
            agent = (self.headers.get("User-Agent", "") or "-").replace("\r", " ").replace("\n", " ")[:160]
            instance = (self.headers.get("X-CDBM-Instance", "") or "-").replace("\r", " ").replace("\n", " ")[:80]
            auth_method = "bearer" if self.headers.get("Authorization") else ("query-key" if "key=" in parsed.query else "none")
            try:
                peer_address = ipaddress.ip_address(peer_ip)
                sender_type = "loopback" if peer_address.is_loopback else ("private" if peer_address.is_private else "public")
                sender_family = f"IPv{peer_address.version}"
            except ValueError:
                sender_type, sender_family = "unknown", "unknown"
            cdbm_monitor_write(f"[IN] {peer_ip}:{peer_port} ({sender_family}/{sender_type}) {method} {route} auth={auth_method} instance={instance} agent={agent}")
            self._cdbm_monitor_request_active = True
            try:
                if cdbm_shield.is_blocked(peer_ip):
                    self.send_json(403, {"status": "error", "error": "Client temporarily quarantined."})
                else:
                    self._handle_api_impl(method)
            except Exception as exc:
                with contextlib.suppress(Exception):
                    cdbm_monitor_write(f"[ERROR] {peer_ip}:{peer_port} {method} {route} handler_exception={type(exc).__name__}")
                with contextlib.suppress(Exception):
                    self.send_json(500, {"status": "error", "error": str(exc) if debug else "Internal server error."})
            finally:
                self._cdbm_monitor_request_active = False
            code = int(getattr(self, "_last_response_code", 500))
            with contextlib.suppress(Exception): cdbm_shield.record_response(peer_ip, code)
            elapsed_ms = (time.monotonic() - started) * 1000.0
            cdbm_monitor_write(f"[OUT] {peer_ip}:{peer_port} {method} {route} status={code} duration_ms={elapsed_ms:.2f}")

        def _handle_api_impl(self, method: str) -> None:
            parsed = urllib.parse.urlsplit(self.path)
            path = parsed.path
            if path == base_path or path == base_path + "/":
                path = "/"
            elif path.startswith(base_path + "/"):
                path = path[len(base_path):]
            else:
                emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": parsed.path, "method": method, "status_code": 404})
                self.send_json(404, {"status": "error", "error": "Invalid API base path."})
                return
            path = path.rstrip("/") or "/"
            if self._cdbm_link_handle_remote_endpoint(method, path):
                return
            if not self.authenticate(parsed):
                emit_webhook_event(db, "api.auth_failed", {"api_type": api_type})
                emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": 401})
                self.send_json(401, {"status": "error", "error": "Unauthorized: use Authorization: Bearer <key1>/<key2>. Query-key authentication is disabled unless AllowQueryKey=true."})
                return
            if api_type == "public":
                now = time.monotonic()
                with self.server.rate_limit_lock:
                    recent = self.server.requests_by_ip
                    arr = [t for t in recent.get(self.client_address[0], []) if now - t < 5]
                    if len(arr) >= 10:
                        emit_webhook_event(db, "api.rate_limited", {"api_type": api_type})
                        emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": 429})
                        self.send_json(429, {"status": "error", "error": "Rate limit exceeded."})
                        return
                    arr.append(now)
                    recent[self.client_address[0]] = arr
            body: dict[str, Any] = {}
            if method in ("POST", "PUT"):
                try:
                    length = int(self.headers.get("Content-Length", "0") or 0)
                except ValueError:
                    emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": 400, "error": "Invalid Content-Length."})
                    self.send_json(400, {"status": "error", "error": "Content-Length must be an integer."})
                    return
                if length < 0 or length > 2_000_000:
                    status_code = 413 if length > 2_000_000 else 400
                    emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method, "status_code": status_code, "error": "Invalid request body size."})
                    self.send_json(status_code, {"status": "error", "error": "Request body is invalid or too large."})
                    return
                raw = self.rfile.read(length) if length else b""
                if raw:
                    try:
                        body = json.loads(raw.decode("utf-8"))
                        if not isinstance(body, dict): body = {"data": body}
                    except Exception:
                        body = {"raw_body": raw.decode("utf-8", errors="ignore")}
            query = {k: v[0] if len(v) == 1 else v for k, v in urllib.parse.parse_qs(parsed.query).items() if k != "key"}
            params = {**query, **body}
            out: dict[str, Any] = {"status": "success", "database": db, "method": method,
                                   "endpoint": path, "protocol": proto}
            code = 200
            try:
                first_segment = path.strip("/").split("/", 1)[0]
                blocked_endpoints = {"create_database", "drop_database", "rename_database", "show_databases", "use", "system_terminate", "api_request"}
                if first_segment.startswith("conn_") and api_type != "secret":
                    raise PermissionError("Connection-management endpoints are available only through the authenticated secret API.")
                if first_segment.startswith("addon_") and api_type != "secret":
                    raise PermissionError("Addon-management endpoints are available only through the authenticated secret API.")
                if first_segment in blocked_endpoints:
                    raise PermissionError(f"API restriction: endpoint '{path}' is not available. The API is scoped to the currently selected database.")
                rest_parts = [urllib.parse.unquote(part) for part in path.strip("/").split("/") if part]
                rest_table = valid_name(rest_parts[1], "table name") if len(rest_parts) == 2 and rest_parts[0] == "db" else None
                write_operation = _http_is_write(path, params, body) or (rest_table is not None and method == "POST")
                if api_type == "public" and cfg.get("ReadOnly", "false").lower() == "true" and write_operation:
                    raise PermissionError("Public API is in read-only mode; write operations are disabled.")
                if write_operation and method == "GET":
                    code = 405
                    raise PermissionError("Write endpoints require POST, PUT, or DELETE.")
                if rest_table is not None:
                    if method == "GET":
                        if not self.permission("select_from"): raise PermissionError("Permission denied for 'select_from'.")
                        cols, rows, _ = cdbm_engine_read_table(db, rest_table)
                        where_values = query.get("where", [])
                        if isinstance(where_values, str): where_values = [where_values]
                        options = [rest_table] + ["--where=" + str(value) for value in where_values]
                        for option_name in ("limit", "offset", "order_by"):
                            if query.get(option_name) is not None:
                                flag = "order-by" if option_name == "order_by" else option_name
                                options.append(f"--{flag}={query[option_name]}")
                        if str(query.get("desc", "false")).lower() in {"true", "1", "yes"}: options.append("--desc")
                        _tables, limit, offset, conditions, order_by, descending = _cdbm_engine_parse_select_options(options)
                        total = len(rows)
                        rows = _cdbm_engine_apply_select_filters(cols, rows, conditions, order_by, descending, db, rest_table)
                        matched = len(rows)
                        page_rows = rows[offset:offset + limit] if limit is not None else rows[offset:]
                        records = [dict(zip(cols, row)) for row in page_rows]
                        out.update({"table": rest_table, "columns": cols, "records": records,
                                    "total": total, "matched": matched, "limit": limit, "offset": offset,
                                    "order_by": order_by, "descending": descending})
                        emit_webhook_event(db, "record.queried", {"table": rest_table, "source": "rest"})
                    elif method == "POST":
                        if not self.permission("insert_into"): raise PermissionError("Permission denied for 'insert_into'.")
                        values = body.get("data", body.get("record", body))
                        if not isinstance(values, dict): raise ValueError("POST /db/<table> requires a JSON object in 'data' or 'record'.")
                        inserted = cdbm_engine_api_append_record(db, rest_table, values)
                        out.update({"table": rest_table, "message": "Record created successfully.",
                                    "inserted_data": inserted, "record_id": inserted[0] if inserted else None})
                        emit_webhook_event(db, "record.inserted", {"table": rest_table, "record_id": inserted[0] if inserted else "", "source": "rest"})
                    else:
                        code = 405
                        raise PermissionError("REST table resources accept GET and POST only.")
                elif path in ("/", "/status"):
                    tables = sorted(p.name for p in tables_dir.iterdir() if p.is_dir())
                    out.update({"message": "Database API running successfully!", "tables": tables,
                                "base_path": base_path})
                    accept_header = self.headers.get("Accept", "")
                    if "text/html" in accept_header or path == "/":
                        emit_webhook_event(db, "api.request_succeeded", {"api_type": api_type, "endpoint": path, "method": method})
                        self.send_html(code, out)
                        return
                elif path == "/dump_db":
                    if not self.permission("dump_db"): raise PermissionError("Permission denied for 'dump_db'.")
                    meta_file = d["base"] / f"{db}.db"
                    metadata: Any = meta_file.read_text(encoding="utf-8") if meta_file.exists() else ""
                    with contextlib.suppress(Exception): metadata = json.loads(metadata)
                    out.update({"message": f"Universal database dump for '{db}'.", "metadata": metadata,
                                "tables": sorted(p.name for p in tables_dir.iterdir() if p.is_dir())})
                    emit_webhook_event(db, "database.dumped", {"database": db})
                elif path == "/describe":
                    if not self.permission("describe"): raise PermissionError("Permission denied for 'describe'.")
                    meta_file = d["base"] / f"{db}.db"
                    try: metadata = json.loads(meta_file.read_text(encoding="utf-8")) if meta_file.exists() else {}
                    except Exception: metadata = {}
                    table_summaries = [cdbm_engine_table_metrics(db, item.name) for item in sorted(tables_dir.iterdir(), key=lambda item: item.name.casefold()) if item.is_dir() and not item.is_symlink()]
                    out.update({"metadata": metadata, "tables": table_summaries, "table_count": len(table_summaries)})
                    emit_webhook_event(db, "database.described", {"database": db, "source": "api"})
                elif path == "/show_tables":
                    if not self.permission("show_tables"): raise PermissionError("Permission denied for 'show_tables'.")
                    out["tables"] = sorted(p.name for p in tables_dir.iterdir() if p.is_dir())
                    emit_webhook_event(db, "table.listed", {"tables": out["tables"], "source": "api"})
                elif path.startswith(("/select_from/", "/select/")):
                    if not self.permission("select_from"): raise PermissionError("Permission denied for 'select_from'.")
                    table = valid_name(urllib.parse.unquote(path.rstrip("/").split("/")[-1]), "table name")
                    cols, rows, _ = cdbm_engine_read_table(db, table)
                    filter_column = query.get("column")
                    filter_value = query.get("value")
                    if filter_column is not None:
                        if filter_column not in cols: raise ValueError(f"Column '{filter_column}' does not exist.")
                        rows = cdbm_engine_search_rows(db, table, filter_column, str(filter_value if filter_value is not None else ""), cols, rows)
                    total = len(rows)
                    limit = _parse_page_integer(query.get("limit"), "limit", default=None, maximum=100000)
                    offset = _parse_page_integer(query.get("offset"), "offset", default=0, maximum=10**9)
                    rows = rows[offset:offset + limit] if limit is not None else rows[offset:]
                    out.update({"table": table, "columns": cols, "records": rows, "total": total,
                                "limit": limit, "offset": offset})
                    emit_webhook_event(db, "record.queried", {"table": table, "limit": limit, "offset": offset})
                elif path.startswith(("/insert_into/", "/insert/")):
                    if not self.permission("insert_into"): raise PermissionError("Permission denied for 'insert_into'.")
                    table = valid_name(urllib.parse.unquote(path.rstrip("/").split("/")[-1]), "table name")
                    values = params.get("data") or params.get("record") or body.get("raw_body")
                    if values is None or values == "": raise ValueError("Missing data to insert.")
                    # api_append_record holds the table's RLock + flock across
                    # schema lookup, ID allocation, shard write and manifest publish.
                    inserted = cdbm_engine_api_append_record(db, table, values)
                    out.update({"message": f"Data successfully appended to table '{table}'.",
                                "inserted_data": inserted, "append_only": True,
                                "storage": "locked_atomic"})
                    emit_webhook_event(db, "record.inserted", {"table": table, "record_id": inserted[0] if inserted else ""})
                elif path.startswith("/create_table/"):
                    if not self.permission("create_table"): raise PermissionError("Permission denied for 'create_table'.")
                    table = valid_name(path.rstrip("/").split("/")[-1], "table name")
                    tdir = tables_dir / table
                    if tdir.exists(): code = 409; raise FileExistsError(f"Table '{table}' already exists.")
                    cdbm_engine_table_create(db, [table])
                    out["message"] = f"Table '{table}' created successfully."
                    emit_webhook_event(db, "table.created", {"table": table})
                elif path.startswith("/drop_table/"):
                    if not self.permission("drop_table"): raise PermissionError("Permission denied for 'drop_table'.")
                    table = valid_name(path.rstrip("/").split("/")[-1], "table name")
                    tdir = tables_dir / table
                    if not tdir.is_dir(): code = 404; raise FileNotFoundError(f"Table '{table}' does not exist.")
                    cdbm_engine_table_drop(db, [table])
                    out["message"] = f"Table '{table}' dropped successfully."
                    emit_webhook_event(db, "table.dropped", {"table": table})
                elif path.startswith("/delete_from/"):
                    if not self.permission("delete_from"): raise PermissionError("Permission denied for 'delete_from'.")
                    table = valid_name(path.rstrip("/").split("/")[-1], "table name")
                    tdir = tables_dir / table
                    if not tdir.exists(): code = 404; raise FileNotFoundError(f"Table '{table}' does not exist.")
                    with cdbm_engine_edit_table(db, table) as (_cols, rows, _data_file):
                        deleted_count = len(rows)
                        rows.clear()
                    out["message"] = f"All {deleted_count} records deleted from table '{table}'."
                    emit_webhook_event(db, "table.truncated", {"table": table, "deleted_records": deleted_count})
                elif path.startswith("/delete_record/"):
                    if not self.permission("delete_record"): raise PermissionError("Permission denied for 'delete_record'.")
                    bits = [urllib.parse.unquote(x) for x in path.strip("/").split("/")]
                    if len(bits) < 2: code = 400; raise ValueError("Use /delete_record/<table>/<record> or /delete_record/<table>/<column>/<value>")
                    table = valid_name(bits[1], "table name")
                    if len(bits) >= 4:
                        column, target = bits[2], "/".join(bits[3:])
                    elif len(bits) == 2 and query.get("column") is not None:
                        column, target = str(query.get("column")), str(query.get("value", ""))
                    else:
                        column, target = "", "/".join(bits[2:])
                    if column:
                        with cdbm_engine_edit_table(db, table) as (cols, rows, _data_file):
                            if column not in cols: raise ValueError(f"Column '{column}' does not exist in table '{table}'.")
                            index = cols.index(column)
                            remaining = [row for row in rows if row[index] != target]
                            removed_count = len(rows) - len(remaining)
                            if not removed_count: code = 404; raise FileNotFoundError("Record not found.")
                            rows[:] = remaining
                    else:
                        if not target: code = 400; raise ValueError("A record value or column/value filter is required.")
                        removed_count = cdbm_engine_api_delete_record(db, table, target)
                        if not removed_count:
                            code = 404
                            raise FileNotFoundError("Record not found.")
                    out.update({"message": "Record deleted successfully.",
                                "deleted_records": removed_count, "storage": "locked_atomic"})
                    emit_webhook_event(db, "record.deleted", {"table": table, "deleted_records": removed_count})
                else:
                    command, command_args = _http_endpoint_command(path, params, body)
                    command_args = [x.replace(str(DB_ROOT / "__ACTIVE_DATABASE__"), str(DB_ROOT / db)) for x in command_args]
                    if command is None:
                        code = 404
                        raise FileNotFoundError(f"Endpoint '{path}' is not implemented.")
                    permission_name = "insert_into" if command == "insert" else command
                    if not self.permission(permission_name):
                        raise PermissionError(f"Permission denied for '{permission_name}'.")
                    if command == "system_process":
                        process_result = api_system_process(db, command_args)
                        out.update(process_result)
                    elif command == "conn_secret" and command_args and command_args[0].lower() == "add":
                        if method != "POST":
                            code = 405
                            raise PermissionError("Connection secret creation requires POST with a JSON 'secret' field.")
                        secret_value = body.get("secret")
                        if not isinstance(secret_value, str) or not secret_value:
                            raise ValueError("Connection secret creation requires a non-empty JSON 'secret' field.")
                        try:
                            with contextlib.redirect_stdout(io.StringIO()) as captured:
                                cdbm_link_secret_command(db, command_args, secret_value=secret_value)
                        except Exception as exc:
                            emit_webhook_event(db, "conn.secret_add_failed", {"action": "add", "source": "api", "error": str(exc)})
                            raise
                        output_text = re.sub(r"\x1b\[[0-9;]*m", "", captured.getvalue()).strip()
                        emit_webhook_event(db, "conn.secret_added", {"action": "add", "source": "api"})
                        out.update({"message": "Connection secret stored successfully.", "command": command,
                                    "output": output_text})
                    elif command in {"server_list", "server_status", "server_configs", "server_logs"}:
                        if command == "server_configs" and len(command_args) >= 3 and method not in {"POST", "PUT"}:
                            code = 405
                            raise PermissionError("Server configuration changes require POST or PUT.")
                        if command != "server_configs" and method != "GET":
                            code = 405
                            raise PermissionError("Server list, status, and log endpoints accept GET only.")
                        if command == "server_configs" and len(command_args) < 3 and method != "GET":
                            code = 405
                            raise PermissionError("Reading server configuration requires GET.")
                        if not self.permission(command): raise PermissionError(f"Permission denied for '{command}'.")
                        with contextlib.redirect_stdout(io.StringIO()) as captured:
                            command_rc = dispatch(db, command, shlex.join(command_args))
                        output_text = re.sub(r"\x1b\[[0-9;]*m", "", captured.getvalue()).strip()
                        if command_rc != 0:
                            code = 400
                            raise ValueError(output_text or f"Command '{command}' failed.")
                        out.update({"message": f"Command '{command}' executed successfully.", "command": command,
                                    "output": output_text})
                    elif command == "addon_secret":
                        if len(command_args) < 2:
                            raise ValueError("Usage: addon_secret <name> <add|remove|list> [key]")
                        addon_id, action = command_args[0], command_args[1].lower()
                        secret_value = body.get("secret")
                        if action in {"add", "remove"} and method != "POST":
                            code = 405
                            raise PermissionError("Addon secret changes require the POST method.")
                        if action == "add" and (not isinstance(secret_value, str) or not secret_value):
                            code = 400
                            raise ValueError("Addon secret creation requires a non-empty JSON 'secret' field.")
                        with contextlib.redirect_stdout(io.StringIO()) as captured:
                            addon_secret_command(addon_id, action, command_args[2] if len(command_args) > 2 else None,
                                                 secret_value=secret_value if action == "add" else None, database=db)
                        output_text = re.sub(r"\x1b\[[0-9;]*m", "", captured.getvalue()).strip()
                        out.update({"message": "Addon secret operation completed.", "command": command,
                                    "output": output_text})
                    else:
                        with contextlib.redirect_stdout(io.StringIO()) as captured:
                            command_rc = dispatch(db, command, shlex.join(command_args))
                        output_text = re.sub(r"\x1b\[[0-9;]*m", "", captured.getvalue()).strip()
                        if command_rc != 0:
                            code = 400
                            raise ValueError(output_text or f"Command '{command}' failed.")
                        out.update({"message": f"Command '{command}' executed successfully.", "command": command,
                                    "output": output_text})
            except PermissionError as exc:
                code = code if code != 200 else 403
                out = {"status": "error", "database": db, "endpoint": path, "error": str(exc)}
            except FileNotFoundError as exc:
                code = code if code != 200 else 404; out = {"status": "error", "database": db, "endpoint": path, "error": str(exc)}
            except FileExistsError as exc:
                code = 409; out = {"status": "error", "database": db, "endpoint": path, "error": str(exc)}
            except Exception as exc:
                code = code if code != 200 else 400; out = {"status": "error", "database": db, "endpoint": path, "error": str(exc)}
            if 200 <= code < 400:
                emit_webhook_event(db, "api.request_succeeded", {"api_type": api_type, "endpoint": path, "method": method})
            else:
                emit_webhook_event(db, "api.request_failed", {"api_type": api_type, "endpoint": path, "method": method,
                                                                "status_code": code, "error": out.get("error", "Request failed")})
                direct_failure_events = (
                    ("/dump_db", "database.dump_failed"),
                    ("/show_tables", "table.query_failed"),
                    ("/select_from/", "record.query_failed"), ("/select/", "record.query_failed"),
                    ("/insert_into/", "record.insert_failed"), ("/insert/", "record.insert_failed"),
                    ("/create_table/", "table.create_failed"), ("/drop_table/", "table.drop_failed"),
                    ("/delete_from/", "table.truncate_failed"), ("/delete_record/", "record.delete_failed"),
                    ("/system_process/kill", "system.process_kill_failed"), ("/system_process", "system.process_list_failed"),
                )
                failure_event = next((event for prefix, event in direct_failure_events
                                      if path == prefix or path.startswith(prefix)), "")
                if failure_event:
                    emit_webhook_event(db, failure_event, {"endpoint": path, "method": method,
                                                            "status_code": code, "error": out.get("error", "Request failed")})
            self.send_json(code, out)

    class ThreadedHTTPServer(http.server.ThreadingHTTPServer):
        daemon_threads = True
        allow_reuse_address = True

    server = ThreadedHTTPServer((address, port), Handler)
    server.runtime_lock = runtime_lock
    server.requests_by_ip = {}
    server.rate_limit_lock = threading.Lock()
    if proto == "https":
        api_dir = cfg_file.parent
        cert = api_dir / "server.crt"
        key = api_dir / "server.key"
        pem = api_dir / "server.pem"
        if not cert.exists() or not key.exists():
            subprocess.run(["openssl", "req", "-x509", "-newkey", "rsa:2048", "-keyout", str(key),
                            "-out", str(cert), "-days", "365", "-nodes", "-subj", "/CN=localhost"],
                           check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            pem.write_bytes(cert.read_bytes() + key.read_bytes())
            os.chmod(key, 0o600); os.chmod(pem, 0o600)
        import ssl
        context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
        context.load_cert_chain(str(cert), str(key))
        server.socket = context.wrap_socket(server.socket, server_side=True)
    print(f"[API] {db}/{api_type} listening at {proto}://{address}:{port}{base_path}/", flush=True)
    try:
        cdbm_monitor_write(f"[START] API {db}/{api_type} listening at {proto}://{address}:{port}{base_path}/; cdbm-monitor=enabled")
        server.serve_forever()
    finally:
        with contextlib.suppress(Exception): cdbm_monitor_write(f"[STOP] API {db}/{api_type} stopped")
        server.server_close()
        if cdbm_protect is not None: cdbm_protect.close()
        runtime_lock.close()


def process_meta_path(pid_file: pathlib.Path) -> pathlib.Path:
    return pid_file.with_name(pid_file.name + ".meta.json")


def read_proc_stat(pid: int) -> dict[str, int] | None:
    try:
        raw = pathlib.Path(f"/proc/{pid}/stat").read_text(encoding="utf-8")
        close = raw.rfind(")")
        fields = raw[close + 2:].split()
        return {"ppid": int(fields[1]), "pgid": int(fields[2]), "start_ticks": int(fields[19])}
    except (OSError, ValueError, IndexError):
        return None


def proc_cmdline(pid: int) -> list[str]:
    try:
        raw = pathlib.Path(f"/proc/{pid}/cmdline").read_bytes()
        return [x.decode("utf-8", errors="replace") for x in raw.split(b"\0") if x]
    except OSError:
        return []


def process_token_pids(token: str) -> list[int]:
    """Find every live process carrying this service's unique token.

    Unlike killing only the Bash PID, this also finds the embedded Python
    interpreter and terminal shells even when a desktop terminal reparents
    them into a different process group.
    """
    if not token:
        return []
    expected = f"DBM_PROCESS_TOKEN={token}".encode()
    found: list[int] = []
    try:
        entries = list(pathlib.Path("/proc").iterdir())
    except OSError:
        return found
    for entry in entries:
        if not entry.name.isdigit():
            continue
        try:
            env = (entry / "environ").read_bytes().split(b"\0")
            if expected in env:
                found.append(int(entry.name))
        except (OSError, ValueError):
            continue
    return found


def process_group_has_token(pgid: int, token: str) -> bool:
    return any((info := read_proc_stat(pid)) and info["pgid"] == pgid
               for pid in process_token_pids(token))


def pid_value(pid_file: pathlib.Path) -> int | None:
    try:
        raw = pid_file.read_text(encoding="utf-8").strip()
        if raw.startswith("{"):
            raw = str(json.loads(raw).get("pid", ""))
        return int(raw)
    except (OSError, ValueError, TypeError, json.JSONDecodeError):
        return None


def write_managed_pid(pid_file: pathlib.Path, proc: subprocess.Popen, token: str, role: str) -> None:
    with cdbm_protect_operation("managed-process-registration"):
        return _write_managed_pid_impl(pid_file, proc, token, role)


def _write_managed_pid_impl(pid_file: pathlib.Path, proc: subprocess.Popen, token: str, role: str) -> None:
    info = read_proc_stat(proc.pid)
    if not info:
        raise RuntimeError(f"Could not read process identity for PID {proc.pid}.")
    pid_file.parent.mkdir(parents=True, exist_ok=True)
    cdbm_engine_atomic_write_text(pid_file, f"{proc.pid}\n", 0o600)
    meta = {
        "pid": proc.pid,
        "pgid": info["pgid"],
        "start_ticks": info["start_ticks"],
        "token": token,
        "role": role,
        "script": str(SHELL_SCRIPT),
    }
    meta_path = process_meta_path(pid_file)
    cdbm_engine_atomic_write_text(meta_path, json.dumps(meta, indent=2) + "\n", 0o600)
    os.chmod(pid_file, 0o600)
    os.chmod(meta_path, 0o600)


def remove_managed_pid(pid_file: pathlib.Path, token: str | None = None) -> None:
    with cdbm_protect_operation("managed-process-removal"):
        return _remove_managed_pid_impl(pid_file, token)


def _remove_managed_pid_impl(pid_file: pathlib.Path, token: str | None = None) -> None:
    meta_path = process_meta_path(pid_file)
    if token and meta_path.exists():
        try:
            if json.loads(meta_path.read_text(encoding="utf-8")).get("token") != token:
                return
        except Exception:
            return
    with contextlib.suppress(FileNotFoundError): pid_file.unlink()
    with contextlib.suppress(FileNotFoundError): meta_path.unlink()


def _is_embedded_manager_script(candidate: str) -> bool:
    try:
        path = pathlib.Path(candidate)
        if not path.is_file() or path.suffix.lower() != ".sh":
            return False
        content = path.read_text(encoding="utf-8", errors="ignore")
        return "#__DBM_PYTHON_BEGIN__" in content and "--db-manager-internal" in content
    except OSError:
        return False


def legacy_managed_command(pid: int, pid_file: pathlib.Path) -> bool:
    """Identify this application's older PID-file formats without trusting PID alone."""
    cmd = proc_cmdline(pid)
    if not cmd:
        return False
    if pid_file.name == "api.pid":
        api_type = pid_file.parent.name
        db = pid_file.parents[2].name
        # Previous unified editions ran `bash <manager.sh> --db-manager-internal --serve ...`.
        embedded = any(_is_embedded_manager_script(item) for item in cmd)
        if embedded and "--db-manager-internal" in cmd and "--serve" in cmd:
            return db in cmd and api_type in cmd
        # Earlier editions ran Python directly from the database's server.py.
        legacy_server = str(pid_file.parent / "server.py")
        return legacy_server in cmd and "server.py" in " ".join(cmd)
    if pid_file.name.startswith("backup_") and pid_file.name.endswith(".pid"):
        func = pid_file.name[len("backup_"):-len(".pid")]
        embedded = any(_is_embedded_manager_script(item) for item in cmd)
        if embedded and "--db-manager-internal" in cmd and "--worker" in cmd:
            # Database-scoped worker PID files carry the database in their path.
            if pid_file.parent.name == "backup" and pid_file.parent.parent.name == "secrets" and pid_file.parent.parent.parent.parent.name == "database":
                db = pid_file.parent.parent.parent.name
                return db in cmd and func in cmd
            # Old global workers had no database-scoped folder; match function and script.
            return func in cmd
        # The initial manager launched the generated backup_server.py directly.
        legacy_worker = str(pid_file.parent / "backup_server.py")
        return legacy_worker in cmd and func in cmd
    return False


def process_alive(pid_file: pathlib.Path) -> bool:
    if not pid_file.exists():
        return False
    pid = pid_value(pid_file)
    if pid is None:
        remove_managed_pid(pid_file)
        return False
    meta_path = process_meta_path(pid_file)
    if meta_path.exists():
        try:
            meta = json.loads(meta_path.read_text(encoding="utf-8"))
            pgid = int(meta.get("pgid", pid))
            token = str(meta.get("token", ""))
            if token and process_token_pids(token):
                return True
        except (OSError, ValueError, TypeError, json.JSONDecodeError):
            pass
        remove_managed_pid(pid_file)
        return False
    # Compatibility for PIDs created by previous versions: only treat a PID
    # as ours when its command line identifies this exact embedded service.
    return bool(read_proc_stat(pid) and legacy_managed_command(pid, pid_file))


def process_tree(root_pid: int) -> list[int]:
    """Return descendants of root_pid (children first) using /proc PPID data."""
    ppid_map: dict[int, list[int]] = {}
    try:
        entries = pathlib.Path("/proc").iterdir()
        for entry in entries:
            if entry.name.isdigit():
                info = read_proc_stat(int(entry.name))
                if info:
                    ppid_map.setdefault(info["ppid"], []).append(int(entry.name))
    except OSError:
        return [root_pid]
    ordered: list[int] = []
    stack = [(root_pid, False)]
    seen: set[int] = set()
    while stack:
        pid, visited = stack.pop()
        if visited:
            ordered.append(pid)
            continue
        if pid in seen:
            continue
        seen.add(pid)
        stack.append((pid, True))
        for child in ppid_map.get(pid, []):
            stack.append((child, False))
    return ordered


def stop_pid_file(pid_file: pathlib.Path) -> bool:
    if not pid_file.exists() and not process_meta_path(pid_file).exists():
        return False
    pid = pid_value(pid_file)
    meta_path = process_meta_path(pid_file)
    stopped = False
    meta = {}
    if meta_path.exists():
        try:
            meta = json.loads(meta_path.read_text(encoding="utf-8"))
        except Exception:
            meta = {}
    token = str(meta.get("token", ""))
    pgid = int(meta.get("pgid", pid or -1)) if str(meta.get("pgid", pid or -1)).lstrip("-").isdigit() else -1

    # Current managed daemons get a unique environment token and a dedicated
    # process group. Killing the group always terminates the Bash wrapper, the
    # embedded Python interpreter and any subprocesses it spawned.
    managed_pids = process_token_pids(token) if token else []
    if token and managed_pids:
        # Signal each token-owned process, not merely the recorded Bash PID or
        # its process group. This also handles GUI terminal clients that reparent
        # their visible shell into another session/process group.
        for managed_pid in managed_pids:
            with contextlib.suppress(ProcessLookupError, PermissionError):
                os.kill(managed_pid, signal.SIGTERM)
        deadline = time.monotonic() + 2.5
        while time.monotonic() < deadline and process_token_pids(token):
            time.sleep(0.1)
        for managed_pid in process_token_pids(token):
            with contextlib.suppress(ProcessLookupError, PermissionError):
                os.kill(managed_pid, signal.SIGKILL)
        stopped = True
    elif pid and read_proc_stat(pid) and legacy_managed_command(pid, pid_file):
        info = read_proc_stat(pid) or {}
        group = info.get("pgid", -1)
        if group == pid:
            with contextlib.suppress(ProcessLookupError, PermissionError): os.killpg(group, signal.SIGTERM)
            time.sleep(0.25)
            with contextlib.suppress(ProcessLookupError, PermissionError): os.killpg(group, signal.SIGKILL)
        else:
            # Old workers could share the terminal's process group. Never kill
            # that group; terminate only the identified service's process tree.
            tree = process_tree(pid)
            for child in tree:
                with contextlib.suppress(ProcessLookupError, PermissionError): os.kill(child, signal.SIGTERM)
            time.sleep(0.25)
            for child in tree:
                with contextlib.suppress(ProcessLookupError, PermissionError): os.kill(child, signal.SIGKILL)
        stopped = True
    else:
        # Handle the narrow upgrade case where the old Bash parent died but its
        # child Python server remains in the old dedicated process group.
        remaining = process_token_pids(token) if token else []
        if remaining:
            for managed_pid in remaining:
                with contextlib.suppress(ProcessLookupError, PermissionError): os.kill(managed_pid, signal.SIGTERM)
            time.sleep(0.25)
            for managed_pid in process_token_pids(token):
                with contextlib.suppress(ProcessLookupError, PermissionError): os.kill(managed_pid, signal.SIGKILL)
            stopped = True

    remove_managed_pid(pid_file)
    return stopped or pid is not None


def process_env(token: str) -> dict[str, str]:
    env = os.environ.copy()
    env["DB_MANAGER_SCRIPT"] = str(SHELL_SCRIPT)
    env["DBM_PROCESS_TOKEN"] = token
    return env


def stop_backup_worker(db: str, func: str) -> bool:
    d = cdbm_engine_dirs(db)
    worker_stopped = stop_pid_file(d["backup_secrets"] / f"backup_{func}.pid")
    viewer_stopped = stop_pid_file(d["backup_secrets"] / f"backup_{func}_viewer.pid")
    return worker_stopped or viewer_stopped


def parse_args(raw: str) -> list[str]:
    # '&' is retained as a legacy separator; normal whitespace is also accepted.
    raw = raw.replace("&", " ")
    try: return shlex.split(raw)
    except ValueError: return raw.split()


def check_api_port_available(db: str, api_type: str, address: str, port: int) -> None:
    if DB_ROOT.exists():
        for base in DB_ROOT.iterdir():
            if not base.is_dir(): continue
            for kind in ("public", "secret"):
                if base.name == db and kind == api_type: continue
                cfg_path = base / "api" / kind / "api.cfg"
                cfg = read_kv(cfg_path)
                if cfg and cfg.get("Port", "8080") == str(port) and cfg.get("Address", "localhost") == address:
                    raise ValueError(f"Address '{address}' and port {port} are already configured for database '{base.name}' API '{kind}'.")


def prompt_value(label: str, default: str = "") -> str:
    suffix = f" [{default}]" if default else ""
    value = input(f"{label}{suffix}: ").strip()
    return value or default


# cdbm-link defines authenticated HTTPS cross-instance execution and .cdbm authorization transport.
cdbm_link_format = "custom-db-manager-remote-auth"
cdbm_link_format_version = 1
cdbm_link_scopes = ["database.read", "database.write", "schema.write", "backup.manage", "data.import_export",
                 "webhook.manage", "api.manage", "system.process.read"]
cdbm_link_commands = {
    "describe", "dump_db", "show_tables", "show_columns", "search", "index", "rename_table",
    "create_column", "drop_column", "rename_column", "column_constraints", "update", "import", "export", "backup", "backups",
    "backup_restore", "backup_delete", "backup_schedule", "backup_configs", "api_status", "api_start",
    "webhook_list", "webhook_status", "webhook_start", "webhook_stop", "webhook_delete", "webhook_test",
    "webhook_configs", "webhook_events", "create_table", "drop_table", "select_from", "insert_into",
    "delete_from", "delete_record", "create_dir", "drop_dir", "move_dir", "rename_dir", "show_dir", "config_dir",
    "create_file", "drop_file", "move_file", "rename_file", "show_files", "edit_file", "config_files"
}
cdbm_link_command_scopes = {
    "describe": "database.read", "dump_db": "database.read", "show_tables": "database.read",
    "show_columns": "database.read", "search": "database.read", "select_from": "database.read",
    "index": "database.read", "create_table": "schema.write", "drop_table": "schema.write",
    "rename_table": "schema.write", "create_column": "schema.write", "drop_column": "schema.write",
    "rename_column": "schema.write", "column_constraints": "schema.write", "insert_into": "database.write", "update": "database.write",
    "delete_from": "database.write", "delete_record": "database.write", "backup": "backup.manage",
    "backups": "backup.manage", "backup_restore": "backup.manage", "backup_delete": "backup.manage",
    "backup_schedule": "backup.manage", "backup_configs": "backup.manage", "import": "data.import_export",
    "export": "data.import_export", "api_status": "api.manage", "api_start": "api.manage",
    "webhook_list": "webhook.manage", "webhook_status": "webhook.manage", "webhook_start": "webhook.manage",
    "webhook_stop": "webhook.manage", "webhook_delete": "webhook.manage", "webhook_test": "webhook.manage",
    "webhook_configs": "webhook.manage", "webhook_events": "webhook.manage",
    "create_dir": "database.write", "drop_dir": "database.write", "move_dir": "database.write",
    "rename_dir": "database.write", "show_dir": "database.read", "config_dir": "database.write",
    "create_file": "database.write", "drop_file": "database.write", "move_file": "database.write",
    "rename_file": "database.write", "show_files": "database.read", "edit_file": "database.write",
    "config_files": "database.write"
}


def cdbm_link_command_scope(command: str, args: list[str]) -> str:
    scope = cdbm_link_command_scopes.get(command, "")
    if command == "index" and len(args) > 1 and args[1].lower() != "status":
        return "schema.write"
    return scope


def cdbm_link_connection_paths(db: str) -> dict[str, pathlib.Path]:
    d = cdbm_engine_ensure_db_layout(db)
    return {"records": d["connections_cfg"], "secrets": d["connection_secrets"]}


def cdbm_link_connection_records(db: str) -> dict[str, dict[str, Any]]:
    raw = _read_json_object(cdbm_link_connection_paths(db)["records"])
    return {str(k): dict(v) for k, v in raw.items() if isinstance(v, dict)}


def cdbm_link_write_connection_records(db: str, records: dict[str, dict[str, Any]]) -> None:
    cdbm_engine_atomic_write_json(cdbm_link_connection_paths(db)["records"], records, 0o600)


def cdbm_link_connection_secret_records(db: str) -> dict[str, str]:
    raw = _read_json_object(cdbm_link_connection_paths(db)["secrets"])
    return {str(k): str(v) for k, v in raw.items()}


def _cdbm_link_core(document: dict[str, Any]) -> dict[str, Any]:
    return {key: value for key, value in document.items() if key not in {"checksum_sha256", "signature_hmac_sha512"}}


def cdbm_link_validate_cdbm_file(path: pathlib.Path) -> dict[str, Any]:
    path = path.expanduser().resolve(strict=True)
    if not path.is_file() or path.stat().st_size > 65536:
        raise ValueError("The cdbm-link authorization file must be a regular file no larger than 64 KiB.")
    try:
        document = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise ValueError(f"Cannot read cdbm-link authorization file: {exc}") from exc
    if not isinstance(document, dict) or document.get("format") != cdbm_link_format or document.get("format_version") != cdbm_link_format_version:
        raise ValueError("Unsupported cdbm-link authorization format or version.")
    auth_key_text = str(document.get("auth_key", ""))
    try:
        auth_key = base64.b64decode(auth_key_text, validate=True)
    except Exception as exc:
        raise ValueError("The CDBM authentication key is not valid Base64.") from exc
    if len(auth_key) < 64:
        raise ValueError("The CDBM authentication key must contain at least 512 bits of entropy.")
    canonical = json.dumps(_cdbm_link_core(document), sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    checksum = hashlib.sha256(canonical).hexdigest()
    signature = hmac.new(auth_key, canonical, hashlib.sha512).hexdigest()
    if not hmac.compare_digest(checksum, str(document.get("checksum_sha256", ""))):
        raise ValueError("CDBM integrity checksum validation failed.")
    if not hmac.compare_digest(signature, str(document.get("signature_hmac_sha512", ""))):
        raise ValueError("CDBM HMAC-SHA512 signature validation failed.")
    target = document.get("target")
    if not isinstance(target, dict) or not target.get("instance_id") or not target.get("database") or not target.get("base_url"):
        raise ValueError("The CDBM file is missing target instance metadata.")
    if not isinstance(document.get("scope"), list) or not document["scope"]:
        raise ValueError("The CDBM file does not define an authorization scope.")
    return document


def _cdbm_link_url(value: str) -> str:
    parsed = urllib.parse.urlsplit(value.strip())
    if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password or parsed.query or parsed.fragment:
        raise ValueError("External connection URLs must be absolute HTTPS URLs without embedded credentials, query strings, or fragments.")
    if parsed.port and not (1 <= parsed.port <= 65535):
        raise ValueError("External connection URL contains an invalid port.")
    return value.strip().rstrip("/")


def _cdbm_link_remote_access_state_path(db: str, api_type: str) -> pathlib.Path:
    return cdbm_engine_dirs(db)["cdbm"] / f"remote_access_{api_type}.json"


def _cdbm_link_export_path(db: str, api_type: str) -> pathlib.Path:
    return cdbm_engine_dirs(db)["cdbm"] / f"{db}-{api_type}-remote-access.cdbm"


def cdbm_link_ensure_remote_access_authorization(db: str, api_type: str, cfg: dict[str, str], rotate: bool = False) -> pathlib.Path | None:
    enabled = str(cfg.get("RemoteAccess", "false")).lower() == "true"
    state_path = _cdbm_link_remote_access_state_path(db, api_type)
    export_path = _cdbm_link_export_path(db, api_type)
    if not enabled:
        for path in (state_path, export_path):
            with contextlib.suppress(FileNotFoundError): path.unlink()
        return None
    if cfg.get("Protocol", "http").lower() != "https":
        raise ValueError("Automated remote access requires HTTPS with a certificate trusted by connecting clients.")
    base_url = f"https://{cfg.get('Address', 'localhost')}:{cfg.get('Port', '8080')}{api_prefix(cfg)}"
    existing_valid = False
    if not rotate and state_path.exists() and export_path.exists():
        try:
            existing = cdbm_link_validate_cdbm_file(export_path)
            state = _read_json_object(state_path)
            existing_key = base64.b64decode(existing["auth_key"], validate=True)
            existing_valid = (
                existing.get("target", {}).get("base_url", "").rstrip("/") == base_url.rstrip("/")
                and existing.get("target", {}).get("instance_id") == state.get("instance_id")
                and hmac.compare_digest(hashlib.sha256(existing_key).hexdigest(), str(state.get("auth_key_sha256", "")))
                and not state.get("revoked", False)
            )
        except Exception:
            existing_valid = False
    if existing_valid:
        return export_path
    instance_id = uuid.uuid4().hex
    auth_key = os.urandom(64)
    document = {
        "format": cdbm_link_format,
        "format_version": cdbm_link_format_version,
        "issued_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "target": {"instance_id": instance_id, "database": db, "api_type": api_type, "base_url": base_url},
        "scope": list(cdbm_link_scopes),
        "auth_key": base64.b64encode(auth_key).decode("ascii"),
    }
    canonical = json.dumps(document, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
    document["checksum_sha256"] = hashlib.sha256(canonical).hexdigest()
    document["signature_hmac_sha512"] = hmac.new(auth_key, canonical, hashlib.sha512).hexdigest()
    cdbm_engine_atomic_write_json(export_path, document, 0o600)
    cdbm_engine_atomic_write_json(state_path, {
        "instance_id": instance_id,
        "auth_key_sha256": hashlib.sha256(auth_key).hexdigest(),
        "scope": list(cdbm_link_scopes),
        "issued_at": document["issued_at"],
        "revoked": False,
    }, 0o600)
    return export_path


def _cdbm_link_no_redirect_opener():
    class NoRedirect(urllib.request.HTTPRedirectHandler):
        def redirect_request(self, req, fp, code, msg, headers, newurl):
            return None
    return urllib.request.build_opener(NoRedirect)


def _cdbm_link_load_connection_auth(connection: dict[str, Any]) -> tuple[dict[str, Any], bytes]:
    document = cdbm_link_validate_cdbm_file(pathlib.Path(str(connection.get("auth_file", ""))))
    auth_key = base64.b64decode(document["auth_key"], validate=True)
    if document["target"]["instance_id"] != connection.get("instance_id"):
        raise ValueError("The selected CDBM file belongs to a different target instance.")
    return document, auth_key


def _cdbm_link_request(connection: dict[str, Any], endpoint: str, body: dict[str, Any] | None = None, extra_headers: dict[str, Any] | None = None):
    transport_checkpoint = _cdbm_secret_buffer_checkpoint()
    document, auth_key = _cdbm_link_load_connection_auth(connection)
    base_url = _cdbm_link_url(str(connection.get("url", "")))
    expected_base = str(document["target"].get("base_url", "")).rstrip("/")
    if not expected_base:
        raise ValueError("The CDBM file does not contain a target API base URL.")
    trusted = urllib.parse.urlsplit(_cdbm_link_url(expected_base))
    supplied = urllib.parse.urlsplit(base_url)
    trusted_port = trusted.port or 443
    supplied_port = supplied.port or 443
    if (trusted.scheme, (trusted.hostname or "").lower(), trusted_port, trusted.path.rstrip("/")) != (
            supplied.scheme, (supplied.hostname or "").lower(), supplied_port, supplied.path.rstrip("/")):
        raise ValueError("The configured connection URL does not match the target API URL embedded in the cdbm-link authorization file.")
    resolved_body = _cdbm_resolve_secret_object(body or {}) if body is not None else None
    payload_buffer = bytearray(json.dumps(resolved_body, ensure_ascii=False, separators=(",", ":")).encode("utf-8")) if body is not None else None
    payload = payload_buffer
    method = "POST" if payload is not None else "GET"
    headers = {
        "Accept": "application/json",
        "Content-Type": "application/json; charset=utf-8",
        "User-Agent": f"CustomDB-Manager/{APP_VERSION}",
        "X-CDBM-Authorization": base64.b64encode(auth_key).decode("ascii"),
        "X-CDBM-Instance": str(document["target"]["instance_id"]),
    }
    header_sources = [_cdbm_resolve_secret_object(connection.get("headers", {})),
                      _cdbm_resolve_secret_object(extra_headers or {})]
    for header_source in header_sources:
        if isinstance(header_source, dict):
            for header_name, header_value in header_source.items():
                if not re.fullmatch(r"[!#$%&'*+.^_`|~0-9A-Za-z-]{1,128}", str(header_name)):
                    raise ValueError("Connection custom header name is invalid.")
                if isinstance(header_value, (dict, list, tuple)):
                    raise ValueError("Connection header values must be scalar text values.")
                headers[str(header_name)] = str(header_value)
    request = urllib.request.Request(base_url + endpoint, data=payload, method=method, headers=headers)
    timeout = max(1, min(30, int(connection.get("timeout", 10))))
    started = time.monotonic()
    try:
        response = _cdbm_link_no_redirect_opener().open(request, timeout=timeout)
        if payload_buffer is not None:
            payload_buffer[:] = b"\x00" * len(payload_buffer)
        with response:
            raw = response.read(2_000_001)
            if len(raw) > 2_000_000: raise RuntimeError("Remote response exceeded the 2 MiB limit.")
            result = _cdbm_redact_object(json.loads(raw.decode("utf-8")))
            return int(response.status), result, int((time.monotonic() - started) * 1000)
    except urllib.error.HTTPError as exc:
        if payload_buffer is not None:
            payload_buffer[:] = b"\x00" * len(payload_buffer)
        raw = exc.read(2_000_001)
        try: result = _cdbm_redact_object(json.loads(raw.decode("utf-8")))
        except Exception: result = {"status": "error", "error": f"HTTP {exc.code}"}
        return int(exc.code), result, int((time.monotonic() - started) * 1000)
    except Exception as exc:
        raise RuntimeError(_cdbm_redact_text(str(exc))) from None
    finally:
        if payload_buffer is not None:
            payload_buffer[:] = b"\x00" * len(payload_buffer)
        if "request" in locals():
            request.headers.clear()
            request.unredirected_hdrs.clear()
            request.data = None
        _cdbm_clear_resolved_value(resolved_body if "resolved_body" in locals() else None)
        _cdbm_clear_resolved_value(headers if "headers" in locals() else None)
        _cdbm_clear_resolved_value(header_sources if "header_sources" in locals() else None)
        _cdbm_secret_wipe_transport_since(transport_checkpoint)


def _cdbm_link_handshake(connection: dict[str, Any]) -> tuple[dict[str, Any], int]:
    document, _auth_key = _cdbm_link_load_connection_auth(connection)
    code, result, latency = _cdbm_link_request(connection, "/_remote/handshake")
    if code != 200 or result.get("status") != "success" or result.get("remote_access") is not True:
        raise RuntimeError(str(result.get("error") or f"cdbm-link handshake failed with HTTP {code}."))
    if result.get("instance_id") != connection.get("instance_id"):
        raise RuntimeError("cdbm-link handshake instance identifier does not match the authorization file.")
    if result.get("database") != document["target"].get("database") or result.get("api_type") != document["target"].get("api_type"):
        raise RuntimeError("cdbm-link handshake target metadata does not match the cdbm-link authorization file.")
    if set(result.get("scope", [])) != set(document.get("scope", [])):
        raise RuntimeError("cdbm-link handshake permission scope does not match the cdbm-link authorization file.")
    return result, latency


def cdbm_link_list(db: str) -> None:
    records = cdbm_link_connection_records(db)
    print(f"{CYAN}{BOLD}External Database Connections ({db}):{RESET}")
    if not records: print("  (No external connections registered)")
    for name, record in records.items():
        print(f"  - {name}: {record.get('url', '')} | target={record.get('database', '')} | instance={str(record.get('instance_id', ''))[:12]}… | timeout={record.get('timeout', 10)}s")


def _cdbm_link_store_authorization(db: str, name: str, source: pathlib.Path) -> pathlib.Path:
    source = source.expanduser().resolve(strict=True)
    cdbm_link_validate_cdbm_file(source)
    target_dir = cdbm_engine_dirs(db)["cdbm"].resolve()
    target_dir.mkdir(parents=True, exist_ok=True)
    name_token = hashlib.sha256(name.encode("utf-8")).hexdigest()[:12]
    content = source.read_bytes()
    fingerprint = hashlib.sha256(content).hexdigest()[:12]
    stored_path = target_dir / f"connection-{name_token}-{fingerprint}.cdbm"
    if source != stored_path.resolve(strict=False):
        cdbm_engine_atomic_write_bytes(stored_path, content, 0o600)
    return stored_path.resolve()


def _cdbm_link_remove_authorization(db: str, name: str, value: str) -> None:
    if not value:
        return
    candidate = pathlib.Path(value)
    try:
        candidate.resolve().relative_to(cdbm_engine_dirs(db)["cdbm"].resolve())
    except (ValueError, OSError):
        return
    name_token = hashlib.sha256(name.encode("utf-8")).hexdigest()[:12]
    if candidate.name.startswith(f"connection-{name_token}-") and candidate.suffix == ".cdbm":
        with contextlib.suppress(FileNotFoundError):
            candidate.unlink()


def _cdbm_link_configure_connection(db: str, name: str, url: str, auth_path: str, previous: dict[str, Any] | None = None) -> None:
    valid_name(name, "connection name")
    url = _cdbm_link_url(url)
    source = pathlib.Path(auth_path).expanduser().resolve(strict=True)
    document = cdbm_link_validate_cdbm_file(source)
    previous_auth = str((previous or {}).get("auth_file", ""))
    source = _cdbm_link_store_authorization(db, name, source)
    copied_path = source if str(source) != previous_auth else None
    document = cdbm_link_validate_cdbm_file(source)
    record = {
        "url": url,
        "auth_file": str(source),
        "instance_id": str(document["target"]["instance_id"]),
        "database": str(document["target"]["database"]),
        "api_type": str(document["target"].get("api_type", "secret")),
        "timeout": int((previous or {}).get("timeout", 10)),
        "created_at": (previous or {}).get("created_at", dt.datetime.now(dt.timezone.utc).isoformat()),
        "updated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
    }
    try:
        _cdbm_link_handshake(record)
    except Exception:
        if copied_path is not None:
            with contextlib.suppress(FileNotFoundError): copied_path.unlink()
        raise
    records = cdbm_link_connection_records(db)
    records[name] = record
    cdbm_link_write_connection_records(db, records)
    if previous_auth and previous_auth != str(source):
        _cdbm_link_remove_authorization(db, name, previous_auth)
    cprint(f"External connection '{name}' registered and authenticated successfully.")
    print(f"{CYAN}Created connection parameters:{RESET}")
    for key in ("url", "database", "api_type", "instance_id", "auth_file", "timeout", "created_at", "updated_at"):
        print(f"  - {key}: {record.get(key, '')}")


def cdbm_link_setup(db: str, args: list[str]) -> None:
    if args:
        if len(args) != 3: raise ValueError("Usage: conn_setup <name> <https-api-url> <authorization.cdbm>")
        _cdbm_link_configure_connection(db, args[0], args[1], args[2]); return
    show_cli_banner()
    print(f"{CYAN}{BOLD}      EXTERNAL CONNECTION SETUP FOR: {db}      {RESET}\n")
    name = prompt_value("Connection name")
    url = prompt_value("Target API base URL (HTTPS)")
    auth_path = prompt_value("Path to target .cdbm authorization file")
    _cdbm_link_configure_connection(db, name, url, auth_path)


def cdbm_link_edit(db: str, args: list[str]) -> None:
    if len(args) not in (1, 3): raise ValueError("Usage: conn_edit <name> [https-api-url authorization.cdbm]")
    records = cdbm_link_connection_records(db)
    name = args[0]
    if name not in records: raise FileNotFoundError(f"External connection '{name}' does not exist.")
    current = records[name]
    if len(args) == 3:
        _cdbm_link_configure_connection(db, name, args[1], args[2], current)
        cprint(f"External connection '{name}' updated successfully.")
        return
    show_cli_banner()
    print(f"{CYAN}{BOLD}      EDIT EXTERNAL CONNECTION: {name}      {RESET}\n")
    url = prompt_value("Target API base URL (HTTPS)", str(current.get("url", "")))
    auth_path = prompt_value("Path to target .cdbm authorization file", str(current.get("auth_file", "")))
    _cdbm_link_configure_connection(db, name, url, auth_path, current)
    cprint(f"External connection '{name}' updated successfully.")


def cdbm_link_configs(db: str, args: list[str]) -> None:
    if not args: raise ValueError("Usage: conn_configs <name> [key] [value]")
    records = cdbm_link_connection_records(db)
    name = args[0]
    if name not in records: raise FileNotFoundError(f"External connection '{name}' does not exist.")
    record = records[name]
    if len(args) == 1:
        print(f"{CYAN}{BOLD}External Connection Configuration ({name}):{RESET}")
        for key, value in record.items():
            shown = "[protected CDBM file]" if key == "auth_file" else ("[configured; values hidden]" if key == "headers" else value)
            print(f"  - {key}: {shown}")
        return
    if len(args) == 2:
        key = args[1]
        if key not in record: raise ValueError("Supported connection keys: url, timeout, auth_file, headers.")
        value = "[protected CDBM file]" if key == "auth_file" else ("[configured; values hidden]" if key == "headers" else record[key])
        print(f"{key}={value}")
        return
    if len(args) != 3: raise ValueError("Usage: conn_configs <name> [key] [value]")
    key, value = args[1], args[2]
    if key == "url": record[key] = _cdbm_link_url(value)
    elif key == "timeout":
        if not value.isdigit() or not 1 <= int(value) <= 30: raise ValueError("timeout must be between 1 and 30 seconds.")
        record[key] = int(value)
    elif key == "headers":
        try: header_map = json.loads(value)
        except json.JSONDecodeError as exc: raise ValueError("headers must be a JSON object.") from exc
        if not isinstance(header_map, dict): raise ValueError("headers must be a JSON object.")
        for header_name, header_value in header_map.items():
            if not isinstance(header_name, str) or not re.fullmatch(r"[!#$%&'*+.^_`|~0-9A-Za-z-]{1,128}", header_name):
                raise ValueError("Connection header name is invalid.")
            if not isinstance(header_value, (str, int, float, bool)): raise ValueError("Connection header values must be scalar.")
        record[key] = header_map
        old_auth = str(record.get("auth_file", ""))
    elif key == "auth_file":
        old_auth = str(record.get("auth_file", ""))
        source = pathlib.Path(value).expanduser().resolve(strict=True)
        document = cdbm_link_validate_cdbm_file(source)
        stored = _cdbm_link_store_authorization(db, name, source)
        record["auth_file"] = str(stored)
        record["instance_id"] = str(document["target"]["instance_id"])
        record["database"] = str(document["target"]["database"])
        record["api_type"] = str(document["target"].get("api_type", "secret"))
    else: raise ValueError("Supported connection keys: url, timeout, auth_file, headers.")
    record["updated_at"] = dt.datetime.now(dt.timezone.utc).isoformat()
    try:
        if key != "headers":
            _cdbm_link_handshake(record)
    except Exception:
        if key == "auth_file" and str(record.get("auth_file", "")) != old_auth:
            _cdbm_link_remove_authorization(db, name, str(record.get("auth_file", "")))
        raise
    records[name] = record
    cdbm_link_write_connection_records(db, records)
    if key == "auth_file" and old_auth != str(record.get("auth_file", "")):
        _cdbm_link_remove_authorization(db, name, old_auth)
    cprint(f"Connection '{name}' setting '{key}' updated and verified.")


def cdbm_link_status(db: str, args: list[str], test_only: bool = False) -> None:
    if len(args) != 1: raise ValueError(f"Usage: {'conn_test' if test_only else 'conn_status'} <name>")
    name = args[0]
    record = cdbm_link_connection_records(db).get(name)
    if record is None: raise FileNotFoundError(f"External connection '{name}' does not exist.")
    result, latency = _cdbm_link_handshake(record)
    if test_only:
        cprint(f"Connection '{name}' test succeeded. HTTPS authorization and remote-access handshake are valid.")
    else:
        print(f"{CYAN}{BOLD}External Connection Status: {name}{RESET}")
        print(f"  - Status: {GREEN}Online{RESET}")
        print(f"  - Target database: {result.get('database', record.get('database', ''))}")
        print(f"  - API type: {result.get('api_type', record.get('api_type', ''))}")
        print(f"  - Latency: {latency} ms")
        print(f"  - Remote access: enabled")


def cdbm_link_delete(db: str, args: list[str]) -> None:
    if len(args) != 1: raise ValueError("Usage: conn_delete <name>")
    name = args[0]
    records = cdbm_link_connection_records(db)
    if name not in records: raise FileNotFoundError(f"External connection '{name}' does not exist.")
    auth_file = str(records[name].get("auth_file", ""))
    del records[name]
    cdbm_link_write_connection_records(db, records)
    _cdbm_link_remove_authorization(db, name, auth_file)
    cprint(f"External connection '{name}' removed successfully.")


def cdbm_link_secret_command(db: str, args: list[str], secret_value: str | None = None) -> None:
    records = cdbm_link_connection_secret_records(db)
    if not args or args[0] == "list":
        print(f"{CYAN}{BOLD}External Connection Secrets ({db}):{RESET}")
        if not records: print("  (No connection secrets registered)")
        for name, value in records.items():
            fingerprint = hashlib.sha256(value.encode("utf-8")).hexdigest()[:12]
            print(f"  - {name}: [hidden] (sha256:{fingerprint})")
        return
    action = args[0].lower()
    if action == "add":
        if len(args) > 2: raise ValueError("Usage: conn_secret add [secret_id]")
        name = args[1] if len(args) == 2 else f"conn_secret_{len(records) + 1}"
        valid_name(name, "connection secret identifier")
        if name in records: raise FileExistsError(f"Connection secret '{name}' already exists.")
        value = (secret_value if secret_value is not None else getpass.getpass("Enter external connection secret: ")).strip()
        if len(value) < 16 or any(ch in value for ch in "\r\n\x00"):
            raise ValueError("Connection secrets must contain at least 16 characters and no control line breaks.")
        records[name] = value
        cdbm_engine_atomic_write_json(cdbm_link_connection_paths(db)["secrets"], records, 0o600)
        cprint(f"External connection secret '{name}' stored securely.")
        return
    if action == "remove":
        if len(args) != 2: raise ValueError("Usage: conn_secret remove <secret_id>")
        if args[1] not in records: raise FileNotFoundError(f"Connection secret '{args[1]}' does not exist.")
        del records[args[1]]
        cdbm_engine_atomic_write_json(cdbm_link_connection_paths(db)["secrets"], records, 0o600)
        cprint(f"External connection secret '{args[1]}' removed.")
        return
    raise ValueError("Usage: conn_secret <add|remove|list> [secret_id]")


def cdbm_link_remote_cli_exec(db: str, request_json: str) -> int:
    request = json.loads(request_json)
    if not isinstance(request, dict): raise ValueError("Remote command request must be a JSON object.")
    command = str(request.get("command", ""))
    args = request.get("args", [])
    if command not in cdbm_link_commands or not isinstance(args, list) or any(not isinstance(x, str) for x in args):
        raise PermissionError("The requested remote command is not in the CDBM command allow-list.")
    required_scope = cdbm_link_command_scope(command, args)
    if not required_scope or required_scope not in cdbm_link_scopes:
        raise PermissionError(f"The requested remote command '{command}' is outside the CDBM permission scope.")
    if any(item.startswith("--conn=") for item in args):
        raise ValueError("Nested remote connection routing is not allowed.")
    if command in {"backup_restore", "backup_delete", "drop_dir", "move_dir", "rename_dir", "drop_file", "move_file", "rename_file"} and "--force" not in args:
        raise PermissionError(f"Remote '{command}' requires the explicit --force flag.")
    if command == "export" and not args:
        raise PermissionError("Remote export requires an explicit destination path.")
    if command == "import" and not args:
        raise PermissionError("Remote import requires an explicit source path.")
    return dispatch(db, command, shlex.join(args))


def cdbm_link_connection_execute(db: str, name: str, command: str, args: list[str]) -> int:
    with _cdbm_secret_execution_scope():
        return _cdbm_link_connection_execute_scoped(db, name, command, args)


def _cdbm_link_connection_execute_scoped(db: str, name: str, command: str, args: list[str]) -> int:
    record = cdbm_link_connection_records(db).get(name)
    if record is None: raise FileNotFoundError(f"External connection '{name}' is not registered in database '{db}'.")
    if command not in cdbm_link_commands:
        raise PermissionError(f"Command '{command}' is not supported for remote execution.")
    remote_args: list[str] = []
    request_headers: dict[str, str] = {}
    for item in args:
        if item.startswith("--header="):
            header = item.split("=", 1)[1]
            if ":" not in header: raise ValueError("Use --header=Name:Value for a connection request header.")
            header_name, header_value = header.split(":", 1)
            if not re.fullmatch(r"[!#$%&'*+.^_`|~0-9A-Za-z-]{1,128}", header_name):
                raise ValueError("Connection request header name is invalid.")
            request_headers[header_name] = header_value
        else:
            remote_args.append(item)
    if command in {"drop_dir", "move_dir", "rename_dir", "drop_file", "move_file", "rename_file"} and "--force" not in remote_args:
        raise PermissionError(f"Remote '{command}' requires the explicit --force flag.")
    emit_webhook_event(db, "conn.remote_command_started", {"connection": name, "command": command})
    try:
        _cdbm_link_handshake(record)
        code, result, latency = _cdbm_link_request(record, "/_remote/execute", {"command": command, "args": remote_args}, request_headers)
        if code != 200 or result.get("status") != "success":
            raise RuntimeError(str(result.get("error") or f"Remote command failed with HTTP {code}."))
        output = str(result.get("output", ""))
        if output: print(output)
        cprint(f"[REMOTE] '{command}' executed on '{name}' ({latency} ms).", CYAN)
        emit_webhook_event(db, "conn.remote_command_succeeded", {"connection": name, "command": command, "latency_ms": latency})
        return int(result.get("return_code", 0))
    except Exception as exc:
        emit_webhook_event(db, "conn.remote_command_failed", {"connection": name, "command": command, "error": _cdbm_redact_text(exc)})
        raise


def api_setup(db: str, api_type: str) -> None:
    cdbm_engine_ensure_db_layout(db)
    show_cli_banner()
    print(f"{CYAN}{BOLD}      API SETUP ({api_type.upper()}) FOR: {db}      {RESET}\n")
    name = prompt_value("Enter API Name", "api")
    if not name.strip(): raise ValueError("API name is required.")
    protocol = prompt_value("Enter Protocol (http or https)", "http").lower()
    if protocol not in ("http", "https"): raise ValueError("Protocol must be http or https.")
    address = prompt_value("Enter API Address", "localhost")
    port_text = prompt_value("Enter API Port", "8080")
    if not port_text.isdigit() or not (1 <= int(port_text) <= 65535): raise ValueError("Port must be between 1 and 65535.")
    port = int(port_text)
    check_api_port_available(db, api_type, address, port)
    debug = prompt_value("Enter API Debug (true or false)", "true").lower()
    if debug not in ("true", "false"): raise ValueError("API Debug must be true or false.")
    allow_query_key = prompt_value("Allow query-string key authentication (true or false)", "false").lower()
    if allow_query_key not in ("true", "false"): raise ValueError("Allow query key must be true or false.")
    read_only = "false"
    if api_type == "public":
        read_only = prompt_value("Public API read-only mode (true or false)", "false").lower()
        if read_only not in ("true", "false"): raise ValueError("Read-only mode must be true or false.")
    remote_access = prompt_value("Allow automated remote database access (true or false)", "false").lower()
    if remote_access not in ("true", "false"): raise ValueError("Remote access must be true or false.")
    if remote_access == "true" and protocol != "https":
        raise ValueError("Automated remote access requires HTTPS and a trusted server certificate.")
    show_keys(db)
    key1 = resolve_key(db, getpass.getpass("Enter FIRST API Secret Key: ").strip())
    key2 = resolve_key(db, getpass.getpass("Enter SECOND API Secret Key: ").strip())
    if not key1 or not key2: raise ValueError("Both secret keys are required.")
    if any(ch in key1 + key2 for ch in "\n=/\r"): raise ValueError("API keys cannot contain '/', '=' or line breaks.")
    if hmac.compare_digest(key1, key2): raise ValueError("The two API keys must be different.")
    register_key(db, key1); register_key(db, key2)
    cfg_path = api_cfg_path(db, api_type)
    was_running = process_alive(cfg_path.parent / "api.pid")
    if was_running: stop_pid_file(cfg_path.parent / "api.pid")
    cfg = {"Name": name, "Protocol": protocol, "Address": address, "Port": str(port),
           "ApiDebug": debug, "AllowQueryKey": allow_query_key, "ReadOnly": read_only,
           "RemoteAccess": remote_access, "SecretKey1": key1, "SecretKey2": key2}
    write_kv(cfg_path, cfg, 0o600)
    auth_file = cdbm_link_ensure_remote_access_authorization(db, api_type, cfg, rotate=True)
    if was_running: api_start(db, api_type)
    cprint(f"API ({api_type}) setup completed successfully with two secret keys.")
    if auth_file:
        cprint("==================================================", CYAN)
        cprint("REMOTE ACCESS AUTHORIZATION GENERATED", CYAN)
        cprint(f"CDBM file: {auth_file}", CYAN)
        cprint("Transfer this file to the source database secrets/cdbm/ directory and run conn_setup.", YELLOW)
        cprint("==================================================", CYAN)
    cprint(f"Base path: {protocol}://{address}:{port}{api_prefix(cfg)}/", CYAN)


def api_edit(db: str, api_type: str) -> None:
    show_cli_banner()
    path = api_cfg_path(db, api_type)
    cfg = read_kv(path)
    if not cfg: raise ValueError(f"API ({api_type}) is not configured.")
    cfg["Name"] = prompt_value("Enter new Name", cfg.get("Name", "api"))
    cfg["Protocol"] = prompt_value("Enter new Protocol", cfg.get("Protocol", "http")).lower()
    if cfg["Protocol"] not in ("http", "https"): raise ValueError("Protocol must be http or https.")
    cfg["Address"] = prompt_value("Enter new Address", cfg.get("Address", "localhost"))
    port = prompt_value("Enter new Port", cfg.get("Port", "8080"))
    if not port.isdigit() or not (1 <= int(port) <= 65535): raise ValueError("Invalid port.")
    check_api_port_available(db, api_type, cfg["Address"], int(port))
    cfg["Port"] = port
    cfg["ApiDebug"] = prompt_value("Enter new API Debug", cfg.get("ApiDebug", "true")).lower()
    if cfg["ApiDebug"] not in ("true", "false"): raise ValueError("API Debug must be true or false.")
    cfg["AllowQueryKey"] = prompt_value("Allow query-string key authentication", cfg.get("AllowQueryKey", "false")).lower()
    if cfg["AllowQueryKey"] not in ("true", "false"): raise ValueError("AllowQueryKey must be true or false.")
    if api_type == "public":
        cfg["ReadOnly"] = prompt_value("Public API read-only mode", cfg.get("ReadOnly", "false")).lower()
        if cfg["ReadOnly"] not in ("true", "false"): raise ValueError("ReadOnly must be true or false.")
    cfg["RemoteAccess"] = prompt_value("Allow automated remote database access", cfg.get("RemoteAccess", "false")).lower()
    if cfg["RemoteAccess"] not in ("true", "false"): raise ValueError("RemoteAccess must be true or false.")
    if cfg["RemoteAccess"] == "true" and cfg["Protocol"] != "https":
        raise ValueError("Automated remote access requires HTTPS and a trusted server certificate.")
    show_keys(db)
    cfg["SecretKey1"] = resolve_key(db, getpass.getpass("Enter FIRST API Secret Key: ").strip())
    cfg["SecretKey2"] = resolve_key(db, getpass.getpass("Enter SECOND API Secret Key: ").strip())
    if not cfg["SecretKey1"] or not cfg["SecretKey2"] or hmac.compare_digest(cfg["SecretKey1"], cfg["SecretKey2"]):
        raise ValueError("Two different, non-empty secret keys are required.")
    if any(ch in cfg["SecretKey1"] + cfg["SecretKey2"] for ch in "\n=/\r"):
        raise ValueError("API keys cannot contain '/', '=' or line breaks.")
    register_key(db, cfg["SecretKey1"]); register_key(db, cfg["SecretKey2"])
    was_running = process_alive(path.parent / "api.pid")
    if was_running: stop_pid_file(path.parent / "api.pid")
    write_kv(path, cfg, 0o600)
    auth_file = cdbm_link_ensure_remote_access_authorization(db, api_type, cfg, rotate=False)
    if was_running: api_start(db, api_type)
    cprint("API configuration updated successfully.")
    if auth_file:
        cprint(f"cdbm-link authorization file: {auth_file}", CYAN)
    elif cfg.get("RemoteAccess", "false").lower() != "true":
        cprint("Automated remote access is disabled and any previous cdbm-link authorization has been revoked.", YELLOW)


def _cdbm_monitor_launch(db: str, api_type: str) -> str | None:
    command = ["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--monitor", db, api_type]
    title = f"cdbm-api-{db}-{api_type}"
    token = uuid.uuid4().hex
    env = process_env(token)
    tmux = shutil.which("tmux")
    if tmux:
        target = None
        if os.environ.get("TMUX"):
            target = os.environ.get("TMUX_PANE")
        else:
            try:
                listed = subprocess.run([tmux, "list-sessions", "-F", "#{session_id}"],
                                        text=True, capture_output=True, timeout=2, check=False)
                if listed.returncode == 0 and listed.stdout.strip():
                    target = listed.stdout.splitlines()[0]
            except (OSError, subprocess.SubprocessError):
                target = None
        if target:
            try:
                args = [tmux, "new-window", "-d", "-P", "-F", "#{window_id}",
                        "-n", title, "-t", target, shlex.join(command)]
                result = subprocess.run(args, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE,
                                        stderr=subprocess.DEVNULL, text=True, timeout=3,
                                        check=False, env=env)
                window_id = result.stdout.strip()
                if result.returncode == 0 and window_id:
                    subprocess.run([tmux, "set-window-option", "-t", window_id,
                                    "remain-on-exit", "off"],
                                   stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                   stderr=subprocess.DEVNULL, timeout=2, check=False, env=env)
                    return "tmux"
            except (OSError, subprocess.SubprocessError):
                pass
    launchers: list[tuple[str, list[str]]] = []
    if shutil.which("gnome-terminal"):
        launchers.append(("gnome-terminal", ["gnome-terminal", "--wait", "--", *command]))
    if shutil.which("konsole"):
        launchers.append(("konsole", ["konsole", "--separate", "--nofork", "-e", *command]))
    if shutil.which("xfce4-terminal"):
        launchers.append(("xfce4-terminal", ["xfce4-terminal", "--disable-server", "--command", shlex.join(command)]))
    if shutil.which("x-terminal-emulator"):
        launchers.append(("x-terminal-emulator", ["x-terminal-emulator", "-e", *command]))
    if shutil.which("xterm"):
        launchers.append(("xterm", ["xterm", "-T", title, "-e", *command]))
    for name, argv in launchers:
        try:
            subprocess.Popen(argv, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL, start_new_session=True,
                             cwd=PROJECT_ROOT, env=env, close_fds=True)
            return name
        except OSError:
            continue
    return None


def api_start(db: str, api_type: str) -> None:
    d = cdbm_engine_ensure_db_layout(db)
    cfg_path = api_cfg_path(db, api_type)
    cfg = read_kv(cfg_path)
    if not cfg:
        raise ValueError(f"API ({api_type}) is not configured. Run api_setup {api_type} first.")
    api_pair(db, api_type)
    api_dir = cfg_path.parent
    pid_file = api_dir / "api.pid"
    if process_alive(pid_file):
        raise ValueError(f"API ({api_type}) is already running (PID {pid_value(pid_file)}).")
    address = cfg.get("Address", "localhost")
    port = int(cfg.get("Port", "8080"))
    with socket.socket() as sock:
        sock.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            sock.bind((address, port))
        except OSError as exc:
            raise ValueError(f"Address '{address}' and port {port} are unavailable.") from exc
    log = (api_dir / "server.log").open("ab")
    token = uuid.uuid4().hex
    proc = subprocess.Popen(["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--serve", db, api_type],
                            stdin=subprocess.DEVNULL, stdout=log, stderr=log,
                            start_new_session=True, cwd=PROJECT_ROOT, env=process_env(token), close_fds=True)
    time.sleep(0.35)
    if proc.poll() is not None:
        log.close()
        raise RuntimeError(f"API failed to start. Check {api_dir / 'server.log'}.")
    write_managed_pid(pid_file, proc, token, f"api:{db}:{api_type}")
    log.close()
    cdbm_monitor_terminal = _cdbm_monitor_launch(db, api_type)
    cprint(f"API ({api_type}) server started successfully on port {port} (PID: {proc.pid})!")
    cprint(f"URL: {cfg.get('Protocol', 'http')}://{address}:{port}{api_prefix(cfg)}/", CYAN)
    cprint("Authentication: Authorization: Bearer <key1>/<key2>", CYAN)
    if cdbm_monitor_terminal:
        cprint(f"Detached cdbm-monitor opened in {cdbm_monitor_terminal}; it will close when the API process exits.", CYAN)
    else:
        cprint(f"No supported detached terminal was found. The CLI remains available; monitor log: {d['logs'] / f'api-{api_type}-monitor.log'}", YELLOW)


def cdbm_monitor_worker(db: str, api_type: str) -> int:
    if not sys.stdout.isatty():
        return 2
    d = cdbm_engine_ensure_db_layout(db)
    api_pid_file = d["api"] / api_type / "api.pid"
    log_path = d["logs"] / f"api-{api_type}-monitor.log"
    offset = 0
    target = sys.stdout
    target.write("\n\033[0;36m============================================================\033[0m\n")
    target.write(f"\033[1m CUSTOM DB MANAGER CDBM-MONITOR — {db}/{api_type}\033[0m\n")
    target.write("Incoming requests and outgoing responses; credentials and bodies are intentionally redacted.\n")
    target.write("This window closes automatically when the managed API process stops.\n")
    target.write("\033[0;36m============================================================\033[0m\n")
    target.flush()
    while process_alive(api_pid_file):
        try:
            if log_path.is_file() and not log_path.is_symlink():
                size = log_path.stat().st_size
                if size < offset:
                    offset = 0
                with log_path.open("r", encoding="utf-8", errors="replace") as stream:
                    stream.seek(offset)
                    for line in stream:
                        target.write(line)
                    offset = stream.tell()
                    target.flush()
        except OSError:
            pass
        time.sleep(0.25)
    with contextlib.suppress(OSError):
        if log_path.is_file() and not log_path.is_symlink():
            with log_path.open("r", encoding="utf-8", errors="replace") as stream:
                stream.seek(offset)
                for line in stream:
                    target.write(line)
    target.write("\033[0;33m[CDBM-MONITOR] Managed API process stopped; this monitor is closing.\033[0m\n")
    target.flush()
    return 0


def api_status(db: str, api_type: str) -> None:
    path = api_cfg_path(db, api_type)
    cfg = read_kv(path)
    pid = path.parent / "api.pid"
    if not cfg: raise ValueError(f"API ({api_type}) is not configured.")
    running = process_alive(pid)
    print(f"{CYAN}{BOLD}=================================================={RESET}")
    print(f"{CYAN}{BOLD}       API SERVER STATUS ({api_type.upper()})       {RESET}")
    print(f"{CYAN}{BOLD}=================================================={RESET}")
    for label, value in (("Name", cfg.get("Name", "")), ("Type", api_type.upper()),
                         ("Status", "Running" if running else "Stopped"),
                         ("PID", str(pid_value(pid)) if running else "-"),
                         ("Protocol", cfg.get("Protocol", "http")), ("Address", cfg.get("Address", "localhost")),
                         ("Port", cfg.get("Port", "8080")), ("Base Path", api_prefix(cfg)),
                         ("Debug", cfg.get("ApiDebug", "true")),
                         ("Allow Query Key", cfg.get("AllowQueryKey", "false")),
                         ("Read Only", cfg.get("ReadOnly", "false")),
                         ("Remote Access", cfg.get("RemoteAccess", "false"))):
        print(f"  {BOLD}{label + ':':<15}{RESET} {GREEN if label == 'Status' and running else YELLOW}{value}{RESET}")
    print(f"{CYAN}=================================================={RESET}")


def api_request(db: str, args: list[str]) -> None:
    with _cdbm_secret_execution_scope():
        return _api_request_scoped(db, args)


def _api_request_scoped(db: str, args: list[str]) -> None:
    insecure = "--insecure" in args
    args = [item for item in args if item != "--insecure"]
    extra_headers: dict[str, str] = {}
    extra_params: list[tuple[str, str]] = []
    endpoint_args: list[str] = []
    for item in args[1:]:
        if item.startswith("--header="):
            header = item.split("=", 1)[1]
            if ":" not in header: raise ValueError("Use --header=Name:Value.")
            name, value = header.split(":", 1)
            if not re.fullmatch(r"[!#$%&'*+.^_`|~0-9A-Za-z-]{1,128}", name):
                raise ValueError("API request header name is invalid.")
            extra_headers[name] = value
        elif item.startswith("--param="):
            pair = item.split("=", 1)[1]
            if "=" not in pair: raise ValueError("Use --param=name=value.")
            name, value = pair.split("=", 1)
            extra_params.append((name, value))
        else:
            endpoint_args.append(item)
    if len(args) < 2 or not endpoint_args: raise ValueError("Usage: api_request <public|secret> <endpoint> [--header=Name:Value] [--param=name=value] [--insecure]")
    api_type = args[0]
    cfg_path = api_cfg_path(db, api_type)
    cfg = read_kv(cfg_path)
    if not cfg: raise ValueError(f"API ({api_type}) is not configured.")
    pid_file = cfg_path.parent / "api.pid"
    if not process_alive(pid_file): raise ValueError(f"API ({api_type}) is not running.")
    key1, key2 = api_pair(db, api_type)
    endpoint = " ".join(endpoint_args).strip().lstrip("/").replace(" ", "/")
    protocol = cfg.get("Protocol", "http").lower()
    address = cfg.get("Address", "localhost")
    port = cfg.get("Port", "8080")
    local_cert = cfg_path.parent / "server.crt"
    request_host = address
    if protocol == "https" and not insecure and address in {"127.0.0.1", "::1"} and local_cert.is_file():
        request_host = "localhost"
    base = f"{protocol}://{request_host}:{port}{api_prefix(cfg)}"
    key_value = urllib.parse.quote(key1, safe="") + "/" + urllib.parse.quote(key2, safe="")
    resolved_headers: dict[str, str] = {}
    resolved_params: list[tuple[str, str]] = []
    headers: dict[str, str] = {}
    request = None
    url = base
    checkpoint = _cdbm_secret_buffer_checkpoint()
    context = None
    if protocol == "https":
        if insecure:
            context = ssl.create_default_context()
            context.check_hostname = False
            context.verify_mode = ssl.CERT_NONE
        elif request_host == "localhost" and local_cert.is_file():
            context = ssl.create_default_context(cafile=str(local_cert))
    try:
        resolved_headers = {name: _cdbm_resolve_secret_text(value) for name, value in extra_headers.items()}
        resolved_params = [(name, _cdbm_resolve_secret_text(value)) for name, value in extra_params]
        query = urllib.parse.urlencode(resolved_params)
        url = f"{base}/{endpoint}/" if endpoint else f"{base}/"
        if query:
            url += ("&" if "?" in url else "?") + query
        headers = {"Authorization": f"Bearer {key_value}", **resolved_headers}
        request = urllib.request.Request(url, headers=headers, method="GET")
        try:
            with urllib.request.urlopen(request, timeout=10, context=context) as response:
                output = response.read(4_000_001)
                if len(output) > 4_000_000: raise RuntimeError("API response exceeded the 4 MiB limit.")
        except urllib.error.HTTPError as exc:
            output = exc.read(4_000_001)
        except Exception as exc:
            raise RuntimeError(_cdbm_redact_text(str(exc))) from None
        output = _cdbm_redact_text(output.decode("utf-8", errors="replace")).encode("utf-8")
    finally:
        if request is not None:
            request.headers.clear()
            request.unredirected_hdrs.clear()
            request.full_url = base
            request.data = None
        headers.clear()
        resolved_headers.clear()
        resolved_params.clear()
        query = ""
        url = base
        _cdbm_secret_wipe_transport_since(checkpoint)
    print(output.decode("utf-8", errors="replace"))


def api_key_command(db: str, args: list[str]) -> None:
    if not args or args[0] == "list":
        show_keys(db); return
    action = args[0].lower()
    if action == "rotate":
        grace = 300
        selected = "all"
        rotate_remote = "--remote" in args
        for item in args[1:]:
            if item == "--remote": continue
            if item.startswith("--grace="): grace = int(item.split("=", 1)[1])
            elif item.startswith("--api="): selected = item.split("=", 1)[1].lower()
            else: raise ValueError("Usage: api_key rotate [--api=public|secret|all] [--grace=SECONDS] [--remote].")
        if not 0 <= grace <= 86400: raise ValueError("API key grace period must be between 0 and 86400 seconds.")
        if selected not in {"public", "secret", "all"}: raise ValueError("--api must be public, secret, or all.")
        rotated = []
        for api_kind in (("public", "secret") if selected == "all" else (selected,)):
            config_path = api_cfg_path(db, api_kind)
            if not config_path.is_file(): continue
            cfg = read_kv(config_path)
            old_pair = {"key1": cfg.get("SecretKey1", ""), "key2": cfg.get("SecretKey2", "")}
            if not old_pair["key1"] or not old_pair["key2"]:
                raise ValueError(f"API '{api_kind}' is configured without a complete credential pair.")
            now = time.time()
            grace_path = cdbm_engine_dirs(db)["cdbm"] / f"api-key-grace-{api_kind}.json"
            if grace > 0:
                cdbm_engine_atomic_write_json(grace_path, {**old_pair, "expires_at": now + grace, "rotated_at": now}, 0o600)
            else:
                with contextlib.suppress(FileNotFoundError): grace_path.unlink()
            new_pair = (secrets.token_urlsafe(48), secrets.token_urlsafe(48))
            cfg["SecretKey1"], cfg["SecretKey2"] = new_pair
            write_kv(config_path, cfg, 0o600)
            register_key(db, new_pair[0]); register_key(db, new_pair[1])
            remote_file = None
            remote_cfg = read_kv(config_path)
            if rotate_remote or remote_cfg.get("RemoteAccess", "false").lower() == "true":
                state_path = _cdbm_link_remote_access_state_path(db, api_kind)
                old_state = _read_json_object(state_path) if state_path.is_file() and not state_path.is_symlink() else {}
                remote_file = cdbm_link_ensure_remote_access_authorization(db, api_kind, remote_cfg, rotate=True)
                if remote_file and grace > 0 and old_state.get("auth_key_sha256"):
                    state = _read_json_object(state_path)
                    previous = [item for item in state.get("previous_authorizations", []) if isinstance(item, dict) and float(item.get("expires_at", 0)) > now]
                    previous.append({"instance_id": old_state.get("instance_id"), "auth_key_sha256": old_state.get("auth_key_sha256"), "expires_at": now + grace})
                    state["previous_authorizations"] = previous[-5:]
                    cdbm_engine_atomic_write_json(state_path, state, 0o600)
            rotated.append({"api_type": api_kind, "grace_seconds": grace, "remote_artifact": str(remote_file) if remote_file else None})
        if not rotated: raise FileNotFoundError("No configured API instances were found to rotate.")
        print(json.dumps({"status": "success", "rotated": rotated, "previous_credentials_valid_until": dt.datetime.fromtimestamp(time.time() + grace, dt.timezone.utc).isoformat() if grace else None}, ensure_ascii=False, indent=2))
        return
    if action == "add":
        if len(args) != 2: raise ValueError("Usage: api_key add <key>")
        value = args[1]
        if not value or any(ch in value for ch in "\n=/") or "\r" in value: raise ValueError("Invalid key value. Keys cannot contain '/', '=' or line breaks.")
        records = key_records(db)
        if any(value == v for _, v in records): raise ValueError("This secret key already exists.")
        idx = 1
        names = {k for k, _ in records}
        while f"secret_key_{idx}" in names: idx += 1
        records.append((f"secret_key_{idx}", value)); write_key_records(db, records)
        cprint(f"Secret key added successfully as secret_key_{idx}.")
    elif action == "remove":
        if len(args) != 2: raise ValueError("Usage: api_key remove <key|secret_key_N>")
        target = args[1]
        records = key_records(db)
        match = next(((k, v) for k, v in records if k == target or v == target), None)
        if match:
            for api_type in ("public", "secret"):
                api_cfg = read_kv(api_cfg_path(db, api_type))
                if match[1] in (api_cfg.get("SecretKey1"), api_cfg.get("SecretKey2")):
                    raise ValueError(f"Key '{target}' is currently used by API '{api_type}'. Edit/delete that API configuration first.")
        new = [(k, v) for k, v in records if k != target and v != target]
        if len(new) == len(records): raise ValueError(f"Secret key '{target}' was not found.")
        write_key_records(db, new); cprint(f"Secret key '{target}' removed successfully.")
    else:
        raise ValueError("Usage: api_key <add|remove|list|rotate> [key|options]")


def backup_candidates(db: str) -> list[pathlib.Path]:
    bdir = backup_directory(db, read_backup_config(db))
    files = [p for p in bdir.iterdir() if p.is_file() and p.suffix in (".tar", ".gz", ".enc") and not p.name.endswith((".sha256", ".sig"))]
    # .tar.gz has suffix .gz; .enc is encrypted.
    return sorted(files, key=lambda p: p.stat().st_mtime)


def archive_base(path: pathlib.Path) -> str:
    n = path.name
    for suffix in (".tar.gz.enc", ".tar.enc", ".tar.gz", ".tar"):
        if n.endswith(suffix): return n[:-len(suffix)]
    return path.stem


def key_file(db: str, name: str) -> pathlib.Path:
    return cdbm_engine_ensure_db_layout(db)["backup_secrets"] / name


def ensure_secret_file(path: pathlib.Path) -> bytes:
    _runtime_authorize_write()
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(os.urandom(32)); os.chmod(path, 0o600)
    return path.read_bytes()


def apply_storage_permissions(db: str, cfg: dict[str, dict[str, str]]) -> None:
    raw = cfg_value(cfg, "storage_permissions", "700")
    if not re.fullmatch(r"0?[0-7]{3}", raw): raise ValueError("storage_permissions must be an octal mode such as 700 or 600.")
    mode = int(raw, 8)
    bdir = backup_directory(db, cfg)
    # The directory must retain owner write/execute rights so the manager can
    # create, enumerate and remove archives even when a restrictive file mode is chosen.
    directory_mode = mode | 0o300
    with contextlib.suppress(OSError): os.chmod(bdir, directory_mode)
    for f in bdir.iterdir():
        if f.is_file():
            with contextlib.suppress(OSError): os.chmod(f, mode & 0o666)


def _run_cleanup_impl(db: str, cfg: dict[str, dict[str, str]], write_log=None) -> int:
    files = backup_candidates(db)
    max_backups = int(cfg_value(cfg, "max_backups", "10"))
    if max_backups < 1: max_backups = 1
    keep_daily = cfg_value(cfg, "keep_daily", "false").lower() == "true"
    keep_weekly = cfg_value(cfg, "keep_weekly", "false").lower() == "true"
    protected: set[pathlib.Path] = set()
    if keep_daily:
        by_day: dict[str, pathlib.Path] = {}
        for p in files:
            day = dt.datetime.fromtimestamp(p.stat().st_mtime).date().isoformat()
            if day not in by_day or p.stat().st_mtime > by_day[day].stat().st_mtime: by_day[day] = p
        protected.update(by_day.values())
    if keep_weekly:
        by_week: dict[tuple[int, int], pathlib.Path] = {}
        for p in files:
            iso = dt.datetime.fromtimestamp(p.stat().st_mtime).isocalendar()
            key = (iso.year, iso.week)
            if key not in by_week or p.stat().st_mtime > by_week[key].stat().st_mtime: by_week[key] = p
        protected.update(by_week.values())
    keep = set(protected)
    for p in reversed(files):
        if len(keep) >= max(max_backups, len(protected)): break
        keep.add(p)
    removed = 0
    for p in files:
        if p not in keep:
            for side in (p.with_name(p.name + ".sha256"), p.with_name(p.name + ".sig")):
                with contextlib.suppress(FileNotFoundError): side.unlink()
            with contextlib.suppress(OSError):
                p.unlink()
                removed += 1
                emit_webhook_event(db, "backup.deleted", {"name": archive_base(p), "retention": True})
    if write_log: write_log(f"[BCKUP_DEL] Retention cleanup completed; removed {removed} backup(s).")
    return removed


def run_cleanup(db: str, cfg: dict[str, dict[str, str]], write_log=None) -> int:
    with cdbm_protect_operation("backup-retention-cleanup"):
        return _run_cleanup_impl(db, cfg, write_log)


def _create_backup_impl(db: str, name: str | None = None, force: bool = False, automated: bool = False,
                  logger=None) -> pathlib.Path:
    d = cdbm_engine_ensure_db_layout(db)
    cfg = read_backup_config(db)
    prefix = cfg_value(cfg, "default_backup_name", "auto") or "auto"
    if not name:
        name = f"{prefix}-{dt.datetime.now().strftime('%Y-%m-%d_%H-%M-%S')}"
    valid_backup_name(name)
    compressed = cfg_value(cfg, "auto_compression", "true").lower() == "true"
    encrypt = cfg_value(cfg, "encrypt_backups", "false").lower() == "true"
    verify = cfg_value(cfg, "verify_integrity", "false").lower() == "true"
    sign = cfg_value(cfg, "sign_manifest", "false").lower() == "true"
    suffix = ".tar.gz" if compressed else ".tar"
    if encrypt: suffix += ".enc"
    backup_dir = backup_directory(db, cfg)
    target = backup_dir / (name + suffix)
    if target.exists() and not force: raise FileExistsError(f"Backup '{name}' already exists. Use --force to overwrite it.")
    backup_dir.mkdir(parents=True, exist_ok=True)
    tmp_tar = None
    try:
        fd, tmp_name = tempfile.mkstemp(prefix=".backup-", suffix=".tar.gz" if compressed else ".tar", dir=backup_dir)
        os.close(fd); tmp_tar = pathlib.Path(tmp_name)
        mode = "w:gz" if compressed else "w"
        with tarfile.open(tmp_tar, mode) as tar:
            def archive_filter(info):
                rel = info.name
                if rel == f"{db}/backups" or rel.startswith(f"{db}/backups/"):
                    return None
                if rel.endswith("/secrets/backup/backup_encryption.key") or rel.endswith("/secrets/backup/backup_manifest.key"):
                    return None
                if rel.endswith("/secrets/tokens/.secrets_master.key"):
                    return None
                if rel.endswith(".cdbm") or "/secrets/cdbm/remote_access_" in rel:
                    return None
                if rel.endswith("/secrets/cdbm/connections.json") or rel.endswith("/secrets/tokens/conn_secrets.json"):
                    return None
                if rel.endswith(".pid") or rel.endswith(".log"):
                    return None
                return info
            tar.add(d["base"], arcname=db, filter=archive_filter)
        if encrypt:
            password_file = key_file(db, "backup_encryption.key")
            ensure_secret_file(password_file)
            enc_tmp = tmp_tar.with_suffix(tmp_tar.suffix + ".enc")
            if cfg_value(cfg, "backup_cipher", "aes-256-cbc").lower() == "aes-256-gcm":
                encrypted = _BACKUP_GCM_PREFIX + base64.b64encode(_aes_256_gcm(tmp_tar.read_bytes(), password_file.read_bytes())) + b"\n"
                cdbm_engine_atomic_write_bytes(enc_tmp, encrypted, 0o600)
            else:
                run = subprocess.run(["openssl", "enc", "-aes-256-cbc", "-salt", "-pbkdf2", "-in", str(tmp_tar),
                                      "-out", str(enc_tmp), "-pass", f"file:{password_file}"], capture_output=True, text=True)
                if run.returncode: raise RuntimeError("Backup encryption failed: " + run.stderr.strip())
            tmp_tar.unlink(); tmp_tar = enc_tmp
        if target.exists(): target.unlink()
        tmp_tar.replace(target); tmp_tar = None
        os.chmod(target, int(cfg_value(cfg, "storage_permissions", "700"), 8))
        digest = hashlib.sha256(target.read_bytes()).hexdigest()
        if verify:
            target.with_name(target.name + ".sha256").write_text(f"{digest}  {target.name}\n", encoding="utf-8")
        if sign:
            secret = ensure_secret_file(key_file(db, "backup_manifest.key"))
            signature = hmac.new(secret, digest.encode(), hashlib.sha256).hexdigest()
            target.with_name(target.name + ".sig").write_text(signature + "\n", encoding="ascii")
        if cfg_value(cfg, "auto_cleanup", "false").lower() == "true":
            run_cleanup(db, cfg, logger)
        apply_storage_permissions(db, cfg)
        if automated:
            emit_webhook_event(db, "backup.created", {"name": name, "automated": True})
        message = f"[BACKUP] Backup '{name}' created successfully ({target.name})."
        if logger: logger(message)
        else: cprint(message)
        if cfg_value(cfg, "notify_on_completion", "false").lower() == "true":
            subprocess.run(["notify-send", "Custom DB Manager", f"Backup {name} completed"],
                           stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        return target
    finally:
        if tmp_tar:
            with contextlib.suppress(FileNotFoundError): tmp_tar.unlink()


def create_backup(db: str, name: str | None = None, force: bool = False, automated: bool = False,
                  logger=None) -> pathlib.Path:
    with cdbm_protect_operation("backup-create-and-publish"):
        return _create_backup_impl(db, name, force, automated, logger)


def find_backup(db: str, name: str) -> pathlib.Path:
    valid_backup_name(name)
    matches = [p for p in backup_candidates(db) if archive_base(p) == name]
    if not matches: raise FileNotFoundError(f"Backup '{name}' does not exist in database '{db}'.")
    return matches[-1]


def verify_backup_file(db: str, path: pathlib.Path) -> None:
    cfg = read_backup_config(db)
    checksum = path.with_name(path.name + ".sha256")
    signature = path.with_name(path.name + ".sig")
    digest = hashlib.sha256(path.read_bytes()).hexdigest()
    checks_requested = (cfg_value(cfg, "verify_integrity", "false").lower() == "true" or checksum.exists()
                        or cfg_value(cfg, "sign_manifest", "false").lower() == "true" or signature.exists())
    try:
        if cfg_value(cfg, "verify_integrity", "false").lower() == "true" or checksum.exists():
            if not checksum.exists(): raise RuntimeError("Integrity verification is enabled, but the SHA-256 manifest is missing.")
            expected = checksum.read_text(encoding="utf-8").split()[0]
            if not hmac.compare_digest(digest, expected): raise RuntimeError("Backup integrity check failed (SHA-256 mismatch).")
        if cfg_value(cfg, "sign_manifest", "false").lower() == "true" or signature.exists():
            if not signature.exists(): raise RuntimeError("Backup signature is missing.")
            secret = ensure_secret_file(key_file(db, "backup_manifest.key"))
            expected_sig = hmac.new(secret, digest.encode(), hashlib.sha256).hexdigest()
            if not hmac.compare_digest(signature.read_text().strip(), expected_sig): raise RuntimeError("Backup signature validation failed.")
    except Exception as exc:
        emit_webhook_event(db, "backup.integrity_failed", {"backup": path.name, "error": str(exc)})
        raise
    if checks_requested:
        emit_webhook_event(db, "backup.integrity_verified", {"backup": path.name, "sha256": digest})


def decrypt_backup(db: str, path: pathlib.Path, out_path: pathlib.Path) -> pathlib.Path:
    if not path.name.endswith(".enc"):
        shutil.copy2(path, out_path); return out_path
    password_file = key_file(db, "backup_encryption.key")
    if not password_file.exists(): raise RuntimeError("The database backup encryption key is missing; this archive cannot be decrypted.")
    payload = path.read_bytes()
    if payload.startswith(_BACKUP_GCM_PREFIX):
        blob = base64.b64decode(payload[len(_BACKUP_GCM_PREFIX):].strip(), validate=True)
        decrypted = _aes_256_gcm(blob, password_file.read_bytes(), decrypt=True)
        cdbm_engine_atomic_write_bytes(out_path, decrypted, 0o600)
        return out_path
    result = subprocess.run(["openssl", "enc", "-d", "-aes-256-cbc", "-pbkdf2", "-in", str(path),
                             "-out", str(out_path), "-pass", f"file:{password_file}"], capture_output=True, text=True)
    if result.returncode: raise RuntimeError("Backup decryption failed: " + result.stderr.strip())
    return out_path


def safe_extract_db(archive: pathlib.Path, temp_dir: pathlib.Path, db: str) -> pathlib.Path:
    with tarfile.open(archive, "r:*") as tar:
        members = tar.getmembers()
        for m in members:
            p = pathlib.PurePosixPath(m.name)
            if p.is_absolute() or ".." in p.parts or not p.parts or p.parts[0] != db:
                raise RuntimeError("Backup archive contains an unsafe or unexpected path.")
        tar.extractall(temp_dir, members=members, filter="data")
    restored = temp_dir / db
    if not restored.is_dir() or not (restored / f"{db}.db").exists():
        raise RuntimeError("Backup archive does not contain a valid database structure.")
    return restored


def running_api_types(db: str) -> list[str]:
    result = []
    for kind in ("public", "secret"):
        if process_alive(cdbm_engine_db_dir(db) / "api" / kind / "api.pid"): result.append(kind)
    return result


def restore_backup(db: str, name: str, force: bool = False) -> None:
    d = cdbm_engine_ensure_db_layout(db)
    active_backup_cfg = read_backup_config(db)
    active_backup_store = backup_directory(db, active_backup_cfg)
    active_storage_path = cfg_value(active_backup_cfg, "backup_storage_path", "")
    archive = find_backup(db, name)
    if not force:
        answer = input(f"Warning: Restore backup '{name}' and replace current database '{db}'? (yes/no): ").strip().lower()
        if answer != "yes":
            cprint("Action cancelled.", YELLOW); return
    verify_backup_file(db, archive)
    active_apis = running_api_types(db)
    schedule_was_active = {}
    schedule_values = {}
    for line in d["schedule_cfg"].read_text(encoding="utf-8", errors="replace").splitlines():
        if "=" in line:
            fn, val = line.split("=", 1)
            status, _, interval = val.partition(":")
            schedule_values[fn.strip()] = (status.strip(), interval.strip())
            schedule_was_active[fn.strip()] = process_alive(d["backup_secrets"] / f"backup_{fn.strip()}.pid")
    persistent_keys = {}
    persistent_key_paths = {
        "backup_encryption.key": d["backup_secrets"] / "backup_encryption.key",
        "backup_manifest.key": d["backup_secrets"] / "backup_manifest.key",
        ".secrets_master.key": d["tokens"] / ".secrets_master.key",
    }
    for secret_name, secret_path in persistent_key_paths.items():
        if secret_path.exists(): persistent_keys[secret_name] = secret_path.read_bytes()
    for kind in ("public", "secret"):
        stop_pid_file(d["api"] / kind / "api.pid")
    for kind in ("backup", "backup_delete"):
        stop_backup_worker(db, kind)
    preserve_local_backups = active_backup_store.resolve() == d["backups"].resolve()
    with tempfile.TemporaryDirectory(prefix="customdb-restore-") as td:
        temp = pathlib.Path(td)
        decoded = temp / "restore.tar"
        decrypt_backup(db, archive, decoded)
        unpack = temp / "unpack"; unpack.mkdir()
        restored = safe_extract_db(decoded, unpack, db)
        preserved_backups = temp / "backups-preserved"
        if preserve_local_backups and d["backups"].exists():
            shutil.move(str(d["backups"]), str(preserved_backups))
        old = temp / "previous-database"
        if d["base"].exists(): shutil.move(str(d["base"]), str(old))
        try:
            shutil.move(str(restored), str(d["base"]))
            if preserved_backups.exists(): shutil.move(str(preserved_backups), str(d["backups"]))
            master_key_data = persistent_keys.get(".secrets_master.key")
            if master_key_data is not None:
                master_key_path = d["tokens"] / ".secrets_master.key"
                master_key_path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
                master_key_path.write_bytes(master_key_data)
                os.chmod(master_key_path, 0o600)
            cdbm_engine_ensure_db_layout(db)
            # Keep the currently selected secondary-disk destination across restore.
            restored_cfg = read_backup_config(db)
            for section_values in restored_cfg.values():
                if "backup_storage_path" in section_values:
                    section_values["backup_storage_path"] = active_storage_path
            if not any("backup_storage_path" in values for values in restored_cfg.values()):
                restored_cfg.setdefault("General", {})["backup_storage_path"] = active_storage_path
            write_backup_config(d["backup_cfg"], restored_cfg)
            for secret_name, secret_data in persistent_keys.items():
                if secret_name == ".secrets_master.key":
                    continue
                secret_path = d["backup_secrets"] / secret_name
                secret_path.write_bytes(secret_data); os.chmod(secret_path, 0o600)
        except Exception:
            with contextlib.suppress(Exception):
                if d["base"].exists(): shutil.rmtree(d["base"])
                if old.exists(): shutil.move(str(old), str(d["base"]))
                if preserved_backups.exists(): shutil.move(str(preserved_backups), str(d["backups"]))
            raise
    for kind in active_apis:
        try: api_start(db, kind)
        except Exception as exc: cprint(f"Warning: API ({kind}) was not restarted: {exc}", YELLOW)
    restored_schedule = {}
    for line in d["schedule_cfg"].read_text(encoding="utf-8", errors="replace").splitlines():
        if "=" in line:
            fn, val = line.split("=", 1); status, _, interval = val.partition(":")
            restored_schedule[fn.strip()] = (status.strip(), interval.strip())
    for func, was_active in schedule_was_active.items():
        status, interval = restored_schedule.get(func, ("false", ""))
        if was_active and status == "true" and interval:
            with contextlib.suppress(Exception): start_worker(db, func, interval)
    # Match the CLI's internal clear behavior: redraw its startup banner instead
    # of invoking the operating-system clear utility and leaving a blank screen.
    show_cli_banner()
    cprint(f"All active API processes were stopped, database files were replaced, and backup '{name}' was restored successfully.")


def delete_backup(db: str, name: str) -> None:
    path = find_backup(db, name)
    path.unlink()
    for suffix in (".sha256", ".sig"):
        with contextlib.suppress(FileNotFoundError): path.with_name(path.name + suffix).unlink()
    cprint(f"Backup '{name}' deleted successfully.")


def show_backups(db: str) -> None:
    files = backup_candidates(db)
    print(f"{CYAN}{BOLD}Available Backups for '{db}':{RESET}")
    if not files:
        print("  (No backups found)"); return
    headers = ("BACKUP NAME", "SIZE", "DATE")
    rows = []
    for p in files:
        size = p.stat().st_size
        human = f"{size / (1024*1024):.2f} MB" if size >= 1024*1024 else f"{size / 1024:.1f} KB"
        stamp = dt.datetime.fromtimestamp(p.stat().st_mtime).strftime("%Y-%m-%d %H:%M:%S")
        rows.append((archive_base(p), human, stamp))
    widths = [max(len(headers[i]), *(len(r[i]) for r in rows)) for i in range(3)]
    print("┌" + "┬".join("─" * (w + 2) for w in widths) + "┐")
    print("│ " + " │ ".join(f"{headers[i]:<{widths[i]}}" for i in range(3)) + " │")
    print("├" + "┼".join("─" * (w + 2) for w in widths) + "┤")
    for row in rows:
        print("│ " + " │ ".join(f"{row[i]:<{widths[i]}}" for i in range(3)) + " │")
    print("└" + "┴".join("─" * (w + 2) for w in widths) + "┘")


def backup_configs(db: str, args: list[str]) -> None:
    d = cdbm_engine_ensure_db_layout(db)
    cfg = read_backup_config(db)
    if not args:
        print(f"{CYAN}{BOLD}Categorized Backup System Configurations ({db}):{RESET}")
        for section, values in cfg.items():
            print(f"\n  {YELLOW}[{section}]{RESET}")
            for k, v in values.items(): print(f"    - {CYAN}{k}{RESET}: {GREEN}{v}{RESET}")
        print("\nUse: backup_configs <key> [value]")
        return
    known_keys = {k for group in cfg.values() for k in group}
    if len(args) == 1:
        if args[0] not in known_keys: raise ValueError(f"Backup configuration key '{args[0]}' does not exist.")
        cprint(f"{args[0]}={cfg_value(cfg, args[0])}", CYAN)
        if args[0] == "backup_storage_path":
            cprint("An empty value uses db_manage/database/<database>/backups; an external path stores files in <path>/<database>.", YELLOW)
        return
    if len(args) != 2: raise ValueError("Usage: backup_configs <cfg> [val]")
    key, value = args
    known = {k for group in cfg.values() for k in group}
    if key not in known: raise ValueError(f"Backup configuration key '{key}' does not exist.")
    old_backup_dir = None
    if key == "backup_storage_path":
        try:
            old_backup_dir = backup_directory(db, cfg)
        except Exception:
            old_backup_dir = None
        value = validate_backup_storage_path(value)
    boolean_keys = {"auto_compression", "verify_integrity", "auto_cleanup", "keep_daily", "keep_weekly",
                    "background_daemon", "notify_on_completion", "encrypt_backups", "sign_manifest"}
    if key in boolean_keys: value = parse_bool(value)
    elif key == "max_backups":
        if not value.isdigit() or int(value) < 1: raise ValueError("max_backups must be an integer >= 1.")
    elif key == "default_backup_name": valid_backup_name(value)
    elif key == "default_interval": parse_interval(value)
    elif key == "backup_cipher":
        value = value.lower()
        if value not in {"aes-256-cbc", "aes-256-gcm"}: raise ValueError("backup_cipher must be aes-256-cbc or aes-256-gcm.")
    elif key == "storage_permissions":
        if not re.fullmatch(r"0?[0-7]{3}", value): raise ValueError("storage_permissions must be an octal mode such as 700 or 600.")
    for group in cfg.values():
        if key in group: group[key] = value
    new_backup_dir = backup_directory(db, cfg)
    moved_count = 0
    if key == "backup_storage_path" and old_backup_dir is not None:
        moved_count = migrate_backup_files(old_backup_dir, new_backup_dir)
    write_backup_config(d["backup_cfg"], cfg)
    apply_storage_permissions(db, cfg)
    cprint(f"Backup configuration '{key}' updated successfully to '{value}'.")
    if key == "backup_storage_path":
        cprint(f"Backup destination: {new_backup_dir}", CYAN)
        if moved_count: cprint(f"Copied {moved_count} existing backup file(s) to the new destination.")
    if key == "encrypt_backups":
        if value == "true": ensure_secret_file(key_file(db, "backup_encryption.key")); cprint("A private encryption key was created for this database.", YELLOW)
    if key == "sign_manifest" and value == "true": ensure_secret_file(key_file(db, "backup_manifest.key"))


def open_log_terminal(db: str, func: str, log_path: pathlib.Path) -> None:
    title = f"Custom DB Manager - {db} - {func}"
    quoted_log = shlex.quote(str(log_path))
    quoted_db = shlex.quote(db)
    shell_cmd = (
        "printf '\\033[0;36m==================================================\\033[0m\\n'; "
        "printf '\\033[1m        CUSTOM DB MANAGER CLI - Version 1.1.6   \\033[0m\\n'; "
        "printf '\\033[0;36m==================================================\\033[0m\\n'; "
        "printf \" Type 'help' for commands or 'exit' to quit.\\n\\n\"; "
        "printf ' Backup monitor for database: %s\\n' " + quoted_db + "; "
        "printf ' Closing this window also closes only the log viewer.\\n\\n'; "
        "tail -n 20 -F " + quoted_log
    )
    viewer_pid = cdbm_engine_dirs(db)["backup_secrets"] / f"backup_{func}_viewer.pid"
    stop_pid_file(viewer_pid)
    token = uuid.uuid4().hex
    env = process_env(token)
    candidates = []
    if shutil.which("gnome-terminal"):
        candidates.append(["gnome-terminal", "--wait", "--title", title, "--", "bash", "-lc", shell_cmd])
    if shutil.which("konsole"):
        candidates.append(["konsole", "--nofork", "--new-tab", "-p", f"tabtitle={title}", "-e", "bash", "-lc", shell_cmd])
    if shutil.which("xterm"):
        candidates.append(["xterm", "-T", title, "-e", "bash", "-lc", shell_cmd])
    if shutil.which("x-terminal-emulator"):
        candidates.append(["x-terminal-emulator", "-e", "bash", "-lc", shell_cmd])
    for cmd in candidates:
        try:
            proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                                    stderr=subprocess.DEVNULL, start_new_session=True,
                                    close_fds=True, env=env)
            time.sleep(0.2)
            if proc.poll() is None:
                write_managed_pid(viewer_pid, proc, token, f"backup-viewer:{db}:{func}")
                return
        except Exception:
            continue
    cprint(f"No graphical terminal was found. Backup logs are being saved to: {log_path}", YELLOW)


def start_worker(db: str, func: str, interval: str) -> None:
    d = cdbm_engine_ensure_db_layout(db)
    secs = parse_interval(interval)
    pid_file = d["backup_secrets"] / f"backup_{func}.pid"
    if process_alive(pid_file):
        cprint(f"Backup function '{func}' is already active (PID {pid_value(pid_file)}).", YELLOW)
        return
    log_path = d["logs"] / f"backup_{func}.log"
    with cdbm_protect_operation("backup-worker-log-initialize"):
        log_path.parent.mkdir(parents=True, exist_ok=True)
        _append_protected_log(log_path, f"[{func.upper()}] Worker log initialized.")
    token = uuid.uuid4().hex
    cmd = ["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--worker", db, func, str(secs)]
    proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                            start_new_session=True, cwd=pathlib.Path.cwd(), close_fds=True,
                            env=process_env(token))
    time.sleep(0.25)
    if proc.poll() is not None:
        raise RuntimeError(f"Backup worker failed to start. Check {log_path}.")
    write_managed_pid(pid_file, proc, token, f"backup-worker:{db}:{func}")
    cprint(f"Backup function '{func}' scheduled successfully with interval {interval} (PID: {proc.pid}).")
    open_log_terminal(db, func, log_path)


def backup_schedule(db: str, args: list[str]) -> None:
    d = cdbm_engine_ensure_db_layout(db)
    if not args:
        print(f"{CYAN}{BOLD}Backup Schedule Functions ({db}):{RESET}")
        for line in d["schedule_cfg"].read_text(encoding="utf-8").splitlines():
            if not line.strip() or "=" not in line: continue
            name, val = line.split("=", 1)
            status, _, interval = val.partition(":")
            pid = d["backup_secrets"] / f"backup_{name}.pid"
            proc = str(pid_value(pid)) if process_alive(pid) else "Stopped"
            viewer = d["backup_secrets"] / f"backup_{name}_viewer.pid"
            viewer_status = "Open" if process_alive(viewer) else "Closed"
            print(f"  - {CYAN}{name}{RESET} -> Status: {YELLOW}{status}{RESET}, Interval: {interval}, Process: {proc}, Log CLI: {viewer_status}")
        return
    if len(args) not in (2, 3): raise ValueError("Usage: backup_schedule <backup|backup_delete> <true|false> [interval]")
    func, status = args[0], parse_bool(args[1])
    if func not in ("backup", "backup_delete"): raise ValueError("Function must be 'backup' or 'backup_delete'.")
    cfg = read_backup_config(db)
    default = cfg_value(cfg, "default_interval", "1h") if func == "backup" else "1d"
    interval = args[2] if len(args) == 3 else default
    parse_interval(interval)
    entries: dict[str, str] = {}
    for line in d["schedule_cfg"].read_text(encoding="utf-8", errors="replace").splitlines():
        if "=" in line:
            k, v = line.split("=", 1); entries[k.strip()] = v.strip()
    entries[func] = f"{status}:{interval}"
    cdbm_engine_atomic_write_text(d["schedule_cfg"], "".join(f"{k}={v}\n" for k, v in entries.items()), 0o600)
    pid_file = d["backup_secrets"] / f"backup_{func}.pid"
    if status == "true":
        stop_backup_worker(db, func)
        start_worker(db, func, interval)
    else:
        # Disable means stop both the hidden worker and its visible log CLI.
        stop_backup_worker(db, func)
        cprint(f"Backup function '{func}' disabled successfully; its worker and log CLI were closed.")


_CDBM_BACKUP_WORKER_LOCAL = threading.local()


def worker_log(message: str) -> None:
    rendered = f"{GREEN}{message}{RESET}"
    log_path = getattr(_CDBM_BACKUP_WORKER_LOCAL, "log_path", None)
    if isinstance(log_path, pathlib.Path):
        _append_protected_log(log_path, rendered)
    else:
        print(rendered, flush=True)


def worker_enabled(db: str, func: str) -> bool:
    path = cdbm_engine_dirs(db)["schedule_cfg"]
    try:
        for line in path.read_text(encoding="utf-8", errors="replace").splitlines():
            if "=" not in line: continue
            name, value = line.split("=", 1)
            if name.strip() == func:
                status, _, _interval = value.partition(":")
                return status.strip().lower() == "true"
    except OSError:
        return False
    return False


def worker_main(db: str, func: str, interval: int) -> None:
    cdbm_engine_ensure_db_layout(db)
    _CDBM_BACKUP_WORKER_LOCAL.log_path = cdbm_engine_dirs(db)["logs"] / f"backup_{func}.log"
    worker_pid_file = cdbm_engine_dirs(db)["backup_secrets"] / f"backup_{func}.pid"
    viewer_pid_file = cdbm_engine_dirs(db)["backup_secrets"] / f"backup_{func}_viewer.pid"
    stop_event = threading.Event()
    previous_handlers = {}

    def request_stop(_signum, _frame):
        stop_event.set()

    for sig in (signal.SIGTERM, signal.SIGINT):
        with contextlib.suppress(Exception):
            previous_handlers[sig] = signal.signal(sig, request_stop)

    prefix = "BACKUP" if func == "backup" else "BCKUP_DEL"
    worker_log(f"[{prefix}] Worker started for database '{db}' (interval: {interval}s).")
    try:
        next_run = time.monotonic() + interval
        while not stop_event.is_set():
            if not worker_enabled(db, func):
                worker_log(f"[{prefix}] Schedule changed to false; stopping worker and closing its log CLI.")
                stop_pid_file(viewer_pid_file)
                break
            remaining = next_run - time.monotonic()
            if remaining > 0:
                stop_event.wait(min(1.0, remaining))
                continue
            try:
                if func == "backup":
                    stamp = dt.datetime.now().strftime("%Y-%m-%d_%H-%M-%S")
                    prefix_name = cfg_value(read_backup_config(db), "default_backup_name", "auto") or "auto"
                    create_backup(db, f"{prefix_name}-{stamp}", force=False, automated=True, logger=worker_log)
                else:
                    run_cleanup(db, read_backup_config(db), worker_log)
            except Exception as exc:
                worker_log(f"[{prefix}] ERROR: {exc}")
                if func == "backup": emit_webhook_event(db, "backup.failed", {"error": str(exc), "automated": True})
            next_run = time.monotonic() + interval
    finally:
        stop_pid_file(viewer_pid_file)
        remove_managed_pid(worker_pid_file, os.environ.get("DBM_PROCESS_TOKEN"))
        for sig, handler in previous_handlers.items():
            with contextlib.suppress(Exception): signal.signal(sig, handler)


def db_create(args: list[str], event_db: str | None = None) -> None:
    if not args: raise ValueError("Usage: create_database <name>")
    for name in args:
        valid_name(name, "database name")
        target = cdbm_engine_db_dir(name)
        if target.exists():
            cprint(f"Error: Database '{name}' already exists.", RED); continue
        cdbm_engine_ensure_db_layout(name)
        cprint(f"Database '{name}' created successfully.")
        if event_db and event_db != "none" and cdbm_engine_db_dir(event_db).is_dir():
            emit_webhook_event(event_db, "database.created", {"database": name})


def db_drop(args: list[str], event_db: str | None = None) -> None:
    if not args: raise ValueError("Usage: drop_database <name>")
    for name in args:
        target = cdbm_engine_db_dir(name)
        if not target.exists(): cprint(f"Error: Database '{name}' does not exist.", RED); continue
        for kind in ("public", "secret"):
            stop_pid_file(target / "api" / kind / "api.pid")
        for func in ("backup", "backup_delete"):
            stop_backup_worker(name, func)
        notified: set[str] = set()
        for subscriber_db in (event_db, name):
            if subscriber_db and subscriber_db != "none" and subscriber_db not in notified and cdbm_engine_db_dir(subscriber_db).is_dir():
                emit_webhook_event(subscriber_db, "database.dropped", {"database": name}, wait=True)
                notified.add(subscriber_db)
        shutil.rmtree(target)
        cprint(f"Database '{name}' dropped successfully.")


def db_rename(args: list[str]) -> None:
    if len(args) != 2: raise ValueError("Usage: rename_database <name> <newname>")
    old, new = args
    src, dst = cdbm_engine_db_dir(old), cdbm_engine_db_dir(new)
    if not src.exists(): raise FileNotFoundError(f"Database '{old}' does not exist.")
    if dst.exists(): raise FileExistsError(f"Database '{new}' already exists.")
    active_apis = running_api_types(old)
    active_workers = {}
    schedule_values = {}
    schedule_file = src / "secrets" / "backup" / "backup_schedule.cfg"
    if schedule_file.exists():
        for line in schedule_file.read_text(encoding="utf-8", errors="replace").splitlines():
            if "=" in line:
                fn, value = line.split("=", 1)
                status, _, interval = value.partition(":")
                schedule_values[fn.strip()] = (status.strip(), interval.strip())
                active_workers[fn.strip()] = process_alive(src / "secrets" / "backup" / f"backup_{fn.strip()}.pid")
    for kind in ("public", "secret"): stop_pid_file(src / "api" / kind / "api.pid")
    for func in ("backup", "backup_delete"): stop_backup_worker(old, func)
    src.rename(dst)
    meta = dst / f"{old}.db"
    if meta.exists():
        data = json.loads(meta.read_text(encoding="utf-8")); data["database"] = new
        cdbm_engine_atomic_write_text(dst / f"{new}.db", json.dumps(data, indent=2) + "\n", 0o600)
        meta.unlink()
    emit_webhook_event(new, "database.renamed", {"old_name": old, "new_name": new})
    cprint(f"Database '{old}' renamed to '{new}' successfully.")
    for kind in active_apis:
        try: api_start(new, kind)
        except Exception as exc: cprint(f"Warning: API ({kind}) was not restarted: {exc}", YELLOW)
    for func, was_active in active_workers.items():
        status, interval = schedule_values.get(func, ("false", ""))
        if was_active and status == "true" and interval:
            with contextlib.suppress(Exception): start_worker(new, func, interval)


def system_process(db: str | None) -> None:
    found = False
    if DB_ROOT.exists():
        for base in sorted(p for p in DB_ROOT.iterdir() if p.is_dir()):
            name = base.name
            for kind in ("public", "secret"):
                pf = base / "api" / kind / "api.pid"
                if pf.exists():
                    if process_alive(pf):
                        found = True; print(f"  - API Server ({kind}): Database: {name} -> Running, PID: {pid_value(pf)}")
                    else: remove_managed_pid(pf)
            for func in ("backup", "backup_delete"):
                pf = base / "secrets" / "backup" / f"backup_{func}.pid"
                if pf.exists():
                    if process_alive(pf):
                        found = True; print(f"  - Backup Process: Function: {func}, Database: {name} -> Running, PID: {pid_value(pf)}")
                    else: remove_managed_pid(pf)
                viewer = base / "secrets" / "backup" / f"backup_{func}_viewer.pid"
                if viewer.exists():
                    if process_alive(viewer):
                        found = True; print(f"  - Backup Log CLI: Function: {func}, Database: {name} -> Open, PID: {pid_value(viewer)}")
                    else: remove_managed_pid(viewer)
    if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink():
        for addon_dir in sorted((path for path in ADDON_ROOT.iterdir() if path.is_dir() and not path.is_symlink()), key=lambda path: path.name.casefold()):
            pid_file = addon_dir / "worker.pid"
            if pid_file.exists():
                if process_alive(pid_file):
                    meta = {}
                    with contextlib.suppress(Exception): meta = json.loads(process_meta_path(pid_file).read_text(encoding="utf-8"))
                    token_state = "verified" if meta.get("token") and process_token_pids(str(meta["token"])) else "unverified"
                    found = True; print(f"  - Addon Worker: {addon_dir.name} -> Running, PID: {pid_value(pid_file)}, DBM_PROCESS_TOKEN: {token_state}")
                else: remove_managed_pid(pid_file)
    if not found: print("  (No active managed processes found)")


def system_terminate(force: bool) -> None:
    if not force:
        answer = input("Warning: terminate all managed processes and remove 'db_manage'. Proceed? (yes/no): ").strip().lower()
        if answer != "yes": cprint("Action cancelled.", YELLOW); return
    if DB_ROOT.exists():
        for base in [p for p in DB_ROOT.iterdir() if p.is_dir()]:
            for kind in ("public", "secret"): stop_pid_file(base / "api" / kind / "api.pid")
            for func in ("backup", "backup_delete"): stop_backup_worker(base.name, func)
        for base in [p for p in DB_ROOT.iterdir() if p.is_dir()]:
            emit_webhook_event(base.name, "system.terminated", {"action": "system_terminate"}, wait=True)
    if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink():
        for addon_dir in [p for p in ADDON_ROOT.iterdir() if p.is_dir() and not p.is_symlink()]:
            stop_pid_file(addon_dir / "worker.pid")
    shutil.rmtree(ROOT, ignore_errors=True)
    (ROOT / "database").mkdir(mode=0o700, parents=True, exist_ok=True)
    (ROOT / "runtime").mkdir(mode=0o700, parents=True, exist_ok=True)
    ADDON_ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(ROOT, 0o700); os.chmod(DB_ROOT, 0o700); os.chmod(ROOT / "runtime", 0o700); os.chmod(ADDON_ROOT, 0o700)
    cprint("System terminated successfully. Managed processes were stopped and db_manage was restored.")
    show_cli_banner()


def cdbm_engine_table_show(db: str, args: list[str]) -> None:
    d = cdbm_engine_ensure_db_layout(db)
    if args:
        for table in _csv_names(args):
            cols, records, _ = cdbm_engine_read_table(db, table)
            rows = [cols] + records
            n = len(cols)
            widths = [max(4, *(len(str(r[i])) for r in rows)) for i in range(n)]
            def rowfmt(row: list[str]) -> str:
                return "│ " + " │ ".join(str(row[i]).ljust(widths[i]) for i in range(n)) + " │"
            print(f"{CYAN}{BOLD}Complete Table View: '{table}'{RESET}")
            print("┌" + "┬".join("─" * (w + 2) for w in widths) + "┐")
            print(rowfmt(cols))
            print("├" + "┼".join("─" * (w + 2) for w in widths) + "┤")
            if records:
                for idx, row in enumerate(records):
                    print(rowfmt(row))
                    if idx < len(records) - 1:
                        print("├" + "┼".join("─" * (w + 2) for w in widths) + "┤")
            else:
                print("│ " + "No records".ljust(sum(widths) + 3 * n - 1) + " │")
            print("└" + "┴".join("─" * (w + 2) for w in widths) + "┘")
    else:
        tables = sorted(p.name for p in d["tables"].iterdir() if p.is_dir())
        if not tables:
            print("  (No tables found)")
            return
        print(f"{CYAN}{BOLD}Tables in '{db}':{RESET}")
        for name in tables:
            print(f"  - {name}")


def parse_insert_mapping(cols: list[str], args: list[str]) -> dict[int, str]:
    if not args:
        raise ValueError("No values were provided for insert_into.")
    rest = args[:]
    mapping: dict[int, str] = {}
    if len(rest) == 1 and "|" in rest[0]:
        values = rest[0].split("|")
        start = 1 if cols and cols[0] == "id" else 0
        for i, value in enumerate(values):
            if start + i < len(cols): mapping[start + i] = clean_cell_value(value)
    elif rest[0] in cols:
        if len(rest) % 2:
            raise ValueError('Column/value pairs are incomplete. Quote values containing spaces, e.g. insert_into people name "John Doe".')
        i = 0
        while i < len(rest):
            col, value = rest[i], rest[i + 1]
            if col not in cols: raise ValueError(f"Column '{col}' does not exist.")
            if col == "id": raise ValueError("The primary id column is generated automatically.")
            mapping[cols.index(col)] = clean_cell_value(value)
            i += 2
    else:
        start = 1 if cols and cols[0] == "id" else 0
        for i, value in enumerate(rest):
            if start + i < len(cols): mapping[start + i] = clean_cell_value(value)
    if not mapping:
        raise ValueError("No valid column values were provided.")
    return mapping


def cdbm_engine_table_insert(db: str, args: list[str]) -> None:
    if len(args) < 2:
        raise ValueError('Usage: insert_into <table> <column> "<value with spaces>" [<column> "<value>"]')
    table = valid_name(args[0], "table name")
    d = cdbm_engine_ensure_db_layout(db)
    folder = d["tables"] / table
    if not folder.is_dir(): raise FileNotFoundError(f"Table '{table}' does not exist.")
    with cdbm_engine_multi_table_lock(db, {table}, include_related=True):
        cols, _, _ = _cdbm_engine_read_table_unlocked(folder)
        mapping = parse_insert_mapping(cols, args[1:])
        row = _cdbm_engine_append_mapping_unlocked(folder, cols, mapping)
    values_desc = ", ".join(f"{cols[i]}='{row[i]}'" for i in mapping)
    cprint(f"Table '{table}': appended record ID {row[0]} ({values_desc}).")

def cdbm_engine_table_paths(db: str, table: str) -> tuple[pathlib.Path, pathlib.Path, pathlib.Path]:
    d = cdbm_engine_ensure_db_layout(db)
    table = valid_name(table, "table name")
    folder = d["tables"] / table
    return folder, folder / "columns", folder / "tables"


def _cdbm_engine_storage_paths(folder: pathlib.Path) -> tuple[pathlib.Path, pathlib.Path, pathlib.Path]:
    storage = folder / ".storage"
    return storage, storage / "manifest.json", storage / "generations"


def _cdbm_engine_read_columns_unlocked(folder: pathlib.Path) -> list[str]:
    path = folder / "columns"
    cols = [x.strip() for x in path.read_text(encoding="utf-8", errors="replace").splitlines() if x.strip()] if path.exists() else ["id"]
    return cols or ["id"]


def _cdbm_engine_legacy_rows_unlocked(folder: pathlib.Path, cols: list[str]) -> list[list[str]]:
    legacy = folder / "tables"
    rows: list[list[str]] = []
    if not legacy.exists(): return rows
    next_id = 1
    for line in legacy.read_text(encoding="utf-8", errors="replace").splitlines():
        if not line.strip(): continue
        # Legacy rows were whitespace-delimited. shlex preserves cells that
        # were quoted by compatible writers (e.g. "New York") while retaining
        # backwards compatibility with older simple, unquoted rows.
        try:
            values = shlex.split(line, comments=False, posix=True)
        except ValueError as exc:
            raise RuntimeError(f"Invalid legacy row in {legacy}: {exc}") from exc
        values.extend([""] * max(0, len(cols) - len(values)))
        row = values[:len(cols)]
        if cols[0] == "id":
            try:
                rid = int(row[0])
                if rid <= 0: raise ValueError
            except (ValueError, TypeError):
                row[0] = str(next_id)
            next_id = max(next_id, int(row[0]) + 1)
        rows.append(row)
    return rows


def _cdbm_engine_read_manifest_unlocked(folder: pathlib.Path) -> dict[str, Any] | None:
    _, manifest_path, _ = _cdbm_engine_storage_paths(folder)
    if not manifest_path.is_file(): return None
    try:
        data = json.loads(manifest_path.read_text(encoding="utf-8"))
        if data.get("version") != STORAGE_VERSION or not isinstance(data.get("shards"), dict):
            raise ValueError("Unsupported table storage manifest.")
        return data
    except Exception as exc:
        raise RuntimeError(f"Table storage manifest is corrupt: {manifest_path}: {exc}") from exc


def _cdbm_engine_load_shard_rows_unlocked(folder: pathlib.Path, manifest: dict[str, Any], cols: list[str]) -> list[list[str]]:
    storage, _, generations = _cdbm_engine_storage_paths(folder)
    generation_dir = generations / str(manifest["generation"])
    rows_with_ids: list[tuple[int, list[str]]] = []
    for _, filename in sorted(manifest["shards"].items(), key=lambda item: int(item[0])):
        shard_path = generation_dir / filename
        if not shard_path.is_file():
            raise RuntimeError(f"Missing table shard: {shard_path}")
        with shard_path.open("r", encoding="utf-8") as stream:
            for line_no, line in enumerate(stream, 1):
                if not line.strip(): continue
                try:
                    item = json.loads(line)
                    row = [str(v) for v in item["values"]]
                    rid = int(item["id"])
                    if not row: row = [str(rid)]
                    row.extend([""] * max(0, len(cols) - len(row)))
                    row = row[:len(cols)]
                    if cols[0] == "id": row[0] = str(rid)
                    rows_with_ids.append((rid, row))
                except Exception as exc:
                    raise RuntimeError(f"Invalid JSONL record in {shard_path}:{line_no}: {exc}") from exc
    rows_with_ids.sort(key=lambda pair: pair[0])
    return [row for _, row in rows_with_ids]


def _cdbm_engine_index_enabled_unlocked(folder: pathlib.Path) -> bool:
    marker = folder / ".index_enabled"
    if not marker.exists():
        cdbm_engine_atomic_write_text(marker, "true\n", 0o600)
        return True
    return marker.read_text(encoding="utf-8", errors="replace").strip().lower() != "false"


def _cdbm_engine_build_index(cols: list[str], rows: list[list[str]]) -> dict[str, dict[str, list[int]]]:
    index: dict[str, dict[str, list[int]]] = {col: {} for col in cols}
    for row in rows:
        if not row: continue
        try: rid = int(row[0])
        except (ValueError, TypeError): continue
        for i, col in enumerate(cols):
            value = row[i] if i < len(row) else ""
            index[col].setdefault(value, []).append(rid)
    return index


def _cdbm_engine_read_schema_constraints(folder: pathlib.Path) -> dict[str, dict[str, Any]]:
    path = folder / ".cdbm_schema.json"
    if path.is_symlink(): raise PermissionError("Table schema constraint metadata must not be a symbolic link.")
    if not path.is_file(): return {}
    raw = _read_json_object(path)
    constraints = raw.get("columns", {})
    if not isinstance(constraints, dict): raise ValueError("Invalid table schema constraint metadata.")
    result: dict[str, dict[str, Any]] = {}
    for column, spec in constraints.items():
        if not isinstance(column, str) or not isinstance(spec, dict): raise ValueError("Invalid table column constraint entry.")
        result[column] = {key: bool(spec.get(key, False)) for key in ("unique", "required")}
        reference = spec.get("ref")
        if reference is not None:
            if not isinstance(reference, str) or not re.fullmatch(r"[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+", reference):
                raise ValueError(f"Invalid foreign-key reference metadata for column '{column}'.")
            result[column]["ref"] = reference
    return result


def _cdbm_engine_database_for_table_folder(folder: pathlib.Path) -> str:
    try:
        relative = folder.resolve(strict=False).relative_to(DB_ROOT.resolve(strict=False))
        if len(relative.parts) < 2:
            raise ValueError
        return valid_name(relative.parts[0], "database name")
    except (OSError, ValueError, IndexError) as exc:
        raise RuntimeError("Unable to resolve the database for the table operation.") from exc


def _cdbm_engine_list_table_names(db: str) -> list[str]:
    tables_root = DB_ROOT / valid_name(db, "database name") / "tables"
    if not tables_root.is_dir() or tables_root.is_symlink():
        return []
    return sorted((entry.name for entry in tables_root.iterdir() if entry.is_dir() and not entry.is_symlink()), key=str.casefold)


def _cdbm_engine_reference_edges(db: str) -> list[tuple[str, str, str, str]]:
    edges: list[tuple[str, str, str, str]] = []
    for table in _cdbm_engine_list_table_names(db):
        folder = DB_ROOT / db / "tables" / table
        for column, rules in _cdbm_engine_read_schema_constraints(folder).items():
            reference = rules.get("ref")
            if reference:
                target_table, target_column = reference.split(".", 1)
                edges.append((table, column, target_table, target_column))
    return edges


def _cdbm_engine_related_tables(db: str, seed_tables: list[str] | set[str]) -> set[str]:
    selected = {valid_name(name, "table name") for name in seed_tables}
    edges = _cdbm_engine_reference_edges(db)
    changed = True
    while changed:
        changed = False
        for child, _column, target, _target_column in edges:
            if child in selected or target in selected:
                before = len(selected)
                selected.update((child, target))
                changed = changed or len(selected) != before
    return selected


@contextlib.contextmanager
def cdbm_engine_multi_table_lock(db: str, tables: list[str] | set[str], include_related: bool = True):
    d = cdbm_engine_ensure_db_layout(db)
    requested = {valid_name(name, "table name") for name in tables}
    with cdbm_engine_file_lock(d["base"] / ".mutation.lock"):
        selected = _cdbm_engine_related_tables(db, requested) if include_related else requested
        selected = {name for name in selected if (d["tables"] / name).is_dir() and not (d["tables"] / name).is_symlink()}
        with contextlib.ExitStack() as stack:
            for name in sorted(selected, key=str.casefold):
                stack.enter_context(cdbm_engine_table_lock(d["tables"] / name))
            yield selected


def _cdbm_engine_referrers(db: str, target_table: str, target_column: str | None = None) -> list[tuple[str, str, str]]:
    result: list[tuple[str, str, str]] = []
    for child in _cdbm_engine_list_table_names(db):
        folder = DB_ROOT / db / "tables" / child
        for column, rules in _cdbm_engine_read_schema_constraints(folder).items():
            reference = rules.get("ref")
            if not reference:
                continue
            table_name, column_name = reference.split(".", 1)
            if table_name == target_table and (target_column is None or column_name == target_column):
                result.append((child, column, column_name))
    return result


def _cdbm_engine_column_storage_type(folder: pathlib.Path, column: str) -> str:
    return _cdbm_column_types_unlocked(folder).get(column, "plain")


def _cdbm_engine_validate_foreign_key_setup(db: str, child_table: str, child_column: str,
                                             reference: str, child_cols: list[str], child_rows: list[list[str]]) -> None:
    if not re.fullmatch(r"[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+", reference):
        raise ValueError("Foreign-key reference must use --ref=<target_table>.<target_column> or --ref=none.")
    target_table, target_column = reference.split(".", 1)
    if target_table == child_table:
        raise ValueError("Self-referencing foreign-key constraints are not supported.")
    target_folder = DB_ROOT / db / "tables" / target_table
    if not target_folder.is_dir() or target_folder.is_symlink():
        raise FileNotFoundError(f"Foreign-key target table '{target_table}' does not exist.")
    target_cols, target_rows, _ = _cdbm_engine_read_table_unlocked(target_folder)
    if target_column not in target_cols:
        raise ValueError(f"Foreign-key target column '{target_table}.{target_column}' does not exist.")
    target_rules = _cdbm_engine_read_schema_constraints(target_folder).get(target_column, {})
    if not (target_column == "id" and target_cols[0] == "id") and not target_rules.get("unique", False):
        raise ValueError(f"Foreign-key target '{target_table}.{target_column}' must be the primary id or have --unique=true.")
    if _cdbm_engine_column_storage_type(target_folder, target_column) != "plain" or _cdbm_engine_column_storage_type(DB_ROOT / db / "tables" / child_table, child_column) != "plain":
        raise ValueError("Foreign-key columns must use plain storage; hashed columns cannot be referenced.")
    existing_edges = _cdbm_engine_reference_edges(db)
    graph: dict[str, set[str]] = {}
    for child, _column, target, _target_column in existing_edges:
        if child != child_table or _column != child_column:
            graph.setdefault(child, set()).add(target)
    graph.setdefault(child_table, set()).add(target_table)
    pending, visited = [target_table], set()
    while pending:
        current = pending.pop()
        if current == child_table:
            raise ValueError("Foreign-key reference would create a circular dependency.")
        if current in visited:
            continue
        visited.add(current)
        pending.extend(graph.get(current, ()))
    target_idx = target_cols.index(target_column)
    target_values = [row[target_idx] if target_idx < len(row) else "" for row in target_rows]
    if len(target_values) != len(set(value for value in target_values if value != "")):
        raise ValueError(f"Foreign-key target '{target_table}.{target_column}' contains duplicate values.")
    allowed = set(target_values)
    child_idx = child_cols.index(child_column)
    invalid = sorted({row[child_idx] for row in child_rows if child_idx < len(row) and row[child_idx] != "" and row[child_idx] not in allowed})
    if invalid:
        raise ValueError(f"Existing values in '{child_table}.{child_column}' do not exist in '{reference}'.")


def _cdbm_engine_validate_foreign_key_rows(db: str, table: str, cols: list[str], rows: list[list[str]],
                                            constraints: dict[str, dict[str, Any]] | None = None) -> None:
    selected = constraints if constraints is not None else _cdbm_engine_read_schema_constraints(DB_ROOT / db / "tables" / table)
    for column, rules in selected.items():
        reference = rules.get("ref")
        if not reference:
            continue
        if column not in cols:
            raise ValueError(f"Foreign-key constraint references missing child column '{column}'.")
        target_table, target_column = reference.split(".", 1)
        target_folder = DB_ROOT / db / "tables" / target_table
        if not target_folder.is_dir() or target_folder.is_symlink():
            raise ValueError(f"Foreign-key target table '{target_table}' is missing.")
        target_cols, target_rows, _ = _cdbm_engine_read_table_unlocked(target_folder)
        if target_column not in target_cols:
            raise ValueError(f"Foreign-key target column '{reference}' is missing.")
        if _cdbm_engine_column_storage_type(DB_ROOT / db / "tables" / table, column) != "plain" or _cdbm_engine_column_storage_type(target_folder, target_column) != "plain":
            raise ValueError("Foreign-key columns must use plain storage.")
        target_idx = target_cols.index(target_column)
        overrides = getattr(_CDBM_FK_OVERRIDE_LOCAL, "values", {})
        override_key = (db, target_table, target_column)
        allowed = set(overrides[override_key]) if override_key in overrides else {
            row[target_idx] for row in target_rows if target_idx < len(row) and row[target_idx] != ""
        }
        child_idx = cols.index(column)
        for row in rows:
            value = row[child_idx] if child_idx < len(row) else ""
            if value != "" and value not in allowed:
                raise ValueError(f"Foreign-key violation: '{table}.{column}' value '{value}' does not exist in '{reference}'.")


def _cdbm_engine_clear_empty_referrers(db: str, target_table: str, target_column: str | None = None) -> None:
    for child, column, _target_column in _cdbm_engine_referrers(db, target_table, target_column):
        child_folder = DB_ROOT / db / "tables" / child
        child_cols, child_rows, _ = _cdbm_engine_read_table_unlocked(child_folder)
        idx = child_cols.index(column)
        if any(idx < len(row) and row[idx] != "" for row in child_rows):
            raise ValueError(f"Cannot remove '{target_table}.{target_column or '*'}': dependent records still reference it through '{child}.{column}'.")
        metadata = _cdbm_engine_read_schema_constraints(child_folder)
        metadata[column].pop("ref", None)
        if not any(metadata[column].values()):
            metadata.pop(column, None)
        cdbm_engine_atomic_write_json(child_folder / ".cdbm_schema.json", {"version": 1, "columns": metadata}, 0o600)


def _cdbm_engine_validate_schema_constraints(folder: pathlib.Path, cols: list[str], rows: list[list[str]],
                                 constraints: dict[str, dict[str, bool]] | None = None) -> None:
    selected = constraints if constraints is not None else _cdbm_engine_read_schema_constraints(folder)
    for column, rules in selected.items():
        if column not in cols: raise ValueError(f"Constraint references missing column '{column}'.")
        index = cols.index(column)
        seen: set[str] = set()
        for row in rows:
            value = row[index] if index < len(row) else ""
            if rules.get("required") and not str(value).strip():
                raise ValueError(f"Column '{column}' is required and cannot contain an empty value.")
            if rules.get("unique") and value != "":
                if value in seen: raise ValueError(f"Column '{column}' requires unique values; duplicate value detected.")
                seen.add(value)


def cdbm_engine_column_constraints_command(db: str, args: list[str]) -> None:
    if len(args) < 2:
        raise ValueError("Usage: column_constraints <table> <column> [--unique=true|false] [--required=true|false] [--ref=<target_table>.<target_column>|none] [--atomic].")
    table, column = valid_name(args[0], "table name"), valid_name(args[1], "column name")
    folder = DB_ROOT / db / "tables" / table
    if not folder.is_dir() or folder.is_symlink():
        raise FileNotFoundError(f"Table '{table}' does not exist.")
    requested_ref: str | None = None
    has_ref_update = False
    for item in args[2:]:
        if item.startswith("--ref="):
            has_ref_update = True
            requested_ref = item.split("=", 1)[1].strip()
    lock_tables = {table}
    if has_ref_update and requested_ref and requested_ref.casefold() != "none":
        if "." not in requested_ref:
            raise ValueError("Use --ref=<target_table>.<target_column> or --ref=none.")
        lock_tables.add(valid_name(requested_ref.split(".", 1)[0], "target table name"))
    with cdbm_engine_multi_table_lock(db, lock_tables, include_related=True):
        cols, rows, _ = _cdbm_engine_read_table_unlocked(folder)
        if column not in cols:
            raise ValueError(f"Column '{column}' does not exist in table '{table}'.")
        constraints = _cdbm_engine_read_schema_constraints(folder)
        current = dict(constraints.get(column, {"unique": False, "required": False}))
        updates: dict[str, Any] = {}
        for item in args[2:]:
            match = re.fullmatch(r"--(unique|required)=(true|false)", item, re.I)
            if match:
                updates[match.group(1).lower()] = match.group(2).lower() == "true"
            elif item.startswith("--ref="):
                ref_value = item.split("=", 1)[1].strip()
                if ref_value.casefold() == "none":
                    updates["ref"] = None
                else:
                    updates["ref"] = ref_value
            elif item == "--atomic":
                continue
            else:
                raise ValueError("Constraint options must use --unique=true|false, --required=true|false, or --ref=<target_table>.<target_column>|none.")
        if not updates:
            print(json.dumps({"status": "success", "table": table, "column": column, **current}, indent=2))
            return
        old_ref = current.get("ref")
        if updates.get("unique") is False and _cdbm_engine_referrers(db, table, column):
            raise ValueError(f"Cannot disable unique on '{table}.{column}' while dependent foreign-key records exist; remove the dependent --ref constraints first.")
        current.update({key: value for key, value in updates.items() if value is not None})
        if "ref" in updates:
            if updates["ref"] is None:
                current.pop("ref", None)
            else:
                _cdbm_engine_validate_foreign_key_setup(db, table, column, str(updates["ref"]), cols, rows)
                current["ref"] = str(updates["ref"])
        proposed = dict(constraints)
        if any(bool(current.get(key)) for key in ("unique", "required", "ref")):
            proposed[column] = current
        else:
            proposed.pop(column, None)
        _cdbm_engine_validate_schema_constraints(folder, cols, rows, proposed)
        _cdbm_engine_validate_foreign_key_rows(db, table, cols, rows, proposed)
        cdbm_engine_atomic_write_json(folder / ".cdbm_schema.json", {"version": 1, "columns": proposed}, 0o600)
        print(json.dumps({"status": "success", "table": table, "column": column, **current}, indent=2))


_CDBM_COLUMN_HASH_MODES = {"plain", "sha256", "sha512", "hmac"}


def _cdbm_column_types_path(folder: pathlib.Path) -> pathlib.Path:
    return folder / ".column_types.json"


def _cdbm_column_types_unlocked(folder: pathlib.Path) -> dict[str, str]:
    path = _cdbm_column_types_path(folder)
    if not path.exists():
        return {}
    if path.is_symlink() or not path.is_file():
        raise RuntimeError("Column type metadata must be a regular, non-symlink file.")
    try:
        document = json.loads(path.read_text(encoding="utf-8"))
        values = document.get("columns", {}) if isinstance(document, dict) else {}
        if not isinstance(values, dict):
            raise ValueError
        result: dict[str, str] = {}
        for column, mode in values.items():
            if not isinstance(column, str) or not isinstance(mode, str) or mode not in _CDBM_COLUMN_HASH_MODES:
                raise ValueError
            result[column] = mode
        return result
    except (OSError, UnicodeError, json.JSONDecodeError, ValueError, TypeError) as exc:
        raise RuntimeError("Column type metadata is invalid; table writes were stopped.") from exc


def _cdbm_hash_value_for_mode(mode: str, value: Any, master_key: bytearray | None = None, allow_prehashed: bool = True) -> str:
    raw = clean_cell_value(value)
    if mode == "plain" or raw == "":
        return raw
    if allow_prehashed and mode == "sha256" and re.fullmatch(r"[0-9a-fA-F]{64}", raw):
        return raw.lower()
    if allow_prehashed and mode == "sha512" and re.fullmatch(r"[0-9a-fA-F]{128}", raw):
        return raw.lower()
    if allow_prehashed and mode == "hmac" and re.fullmatch(r"[0-9a-fA-F]{64}", raw):
        return raw.lower()
    encoded = raw.encode("utf-8")
    if mode == "sha256":
        return hashlib.sha256(encoded).hexdigest()
    if mode == "sha512":
        return hashlib.sha512(encoded).hexdigest()
    if mode == "hmac":
        if not master_key:
            raise RuntimeError("The database master key is unavailable for HMAC column storage.")
        return hmac.new(master_key, encoded, hashlib.sha256).hexdigest()
    raise ValueError(f"Unsupported column storage mode: {mode}")


def _cdbm_database_master_key_buffer(db: str) -> bytearray:
    key_path = _ensure_secret_master_key(db)
    encoded = key_path.read_bytes().strip()
    try:
        return bytearray(base64.urlsafe_b64decode(encoded))
    except (ValueError, binascii.Error) as exc:
        raise RuntimeError("The database master key is invalid; HMAC column operations were stopped.") from exc


def _cdbm_column_hash_value(db: str, folder: pathlib.Path, column: str, value: Any) -> str:
    mode = _cdbm_column_types_unlocked(folder).get(column, "plain")
    if mode != "hmac":
        return _cdbm_hash_value_for_mode(mode, value)
    key_buffer = _cdbm_database_master_key_buffer(db)
    try:
        return _cdbm_hash_value_for_mode(mode, value, key_buffer)
    finally:
        key_buffer[:] = b"\x00" * len(key_buffer)


def _cdbm_column_hash_candidates(db: str, folder: pathlib.Path, column: str, value: Any) -> set[str]:
    mode = _cdbm_column_types_unlocked(folder).get(column, "plain")
    raw = clean_cell_value(value)
    if mode == "plain" or raw == "":
        return {raw}
    candidates: set[str] = set()
    digest_pattern = {"sha256": r"[0-9a-fA-F]{64}", "sha512": r"[0-9a-fA-F]{128}",
                      "hmac": r"[0-9a-fA-F]{64}"}[mode]
    if re.fullmatch(digest_pattern, raw):
        candidates.add(raw.lower())
    if mode != "hmac":
        candidates.add(_cdbm_hash_value_for_mode(mode, raw, allow_prehashed=False))
    else:
        key_buffer = _cdbm_database_master_key_buffer(db)
        try:
            candidates.add(_cdbm_hash_value_for_mode(mode, raw, key_buffer, allow_prehashed=False))
        finally:
            key_buffer[:] = b"\x00" * len(key_buffer)
    return candidates


def _cdbm_hash_query_value(db: str, table: str, column: str, value: str) -> str:
    folder, _, _ = cdbm_engine_table_paths(db, table)
    return _cdbm_column_hash_value(db, folder, column, value)


def _cdbm_hash_new_input_value(db: str, folder: pathlib.Path, column: str, value: Any) -> str:
    mode = _cdbm_column_types_unlocked(folder).get(column, "plain")
    if mode != "hmac":
        return _cdbm_hash_value_for_mode(mode, value, allow_prehashed=False)
    key_buffer = _cdbm_database_master_key_buffer(db)
    try:
        return _cdbm_hash_value_for_mode(mode, value, key_buffer, allow_prehashed=False)
    finally:
        key_buffer[:] = b"\x00" * len(key_buffer)


def _cdbm_engine_hash_rows_for_storage(folder: pathlib.Path, cols: list[str], rows: list[list[str]]) -> None:
    types = _cdbm_column_types_unlocked(folder)
    protected = {column: mode for column, mode in types.items() if mode != "plain" and column in cols}
    if not protected:
        return
    try:
        relative = folder.resolve(strict=False).relative_to(DB_ROOT.resolve(strict=False))
        db = relative.parts[0]
    except (OSError, ValueError, IndexError):
        raise RuntimeError("Unable to resolve the database for protected column hashing.")
    master_key = _cdbm_database_master_key_buffer(db) if "hmac" in protected.values() else None
    try:
        indexes = {column: cols.index(column) for column in protected}
        for row in rows:
            if not isinstance(row, list):
                continue
            for column, mode in protected.items():
                index = indexes[column]
                if index >= len(row):
                    row.extend([""] * (index + 1 - len(row)))
                row[index] = _cdbm_hash_value_for_mode(mode, row[index], master_key)
    finally:
        if master_key is not None:
            master_key[:] = b"\x00" * len(master_key)

def _cdbm_engine_commit_rows_unlocked(folder: pathlib.Path, cols: list[str], rows: list[list[str]]) -> None:
    """Write a complete new generation, then atomically publish its manifest.

    Readers see either the previous generation or the complete new generation;
    an interrupted write leaves only an ignored temporary generation behind.
    """
    database_name = _cdbm_engine_database_for_table_folder(folder)
    table_name = folder.name
    previous_manifest = _cdbm_engine_read_manifest_unlocked(folder)
    previous_rows: list[list[str]] = []
    if previous_manifest is not None:
        previous_cols = [str(column) for column in previous_manifest.get("columns", cols)]
        previous_rows = _cdbm_engine_load_shard_rows_unlocked(folder, previous_manifest, previous_cols)
    old_ids = {str(row[0]) for row in previous_rows if row}
    _cdbm_engine_hash_rows_for_storage(folder, cols, rows)
    _cdbm_engine_validate_schema_constraints(folder, cols, rows)
    _cdbm_engine_validate_foreign_key_rows(database_name, table_name, cols, rows)
    edit_state = getattr(_CDBM_TABLE_EDIT_LOCAL, "previous_ids", {})
    tracked_ids = edit_state.get(str(folder.resolve()), {}) if isinstance(edit_state, dict) else {}
    sortable: list[tuple[int, int, list[str], str]] = []
    for position, source_row in enumerate(rows):
        row = [clean_cell_value(v) for v in source_row[:len(cols)]]
        row.extend([""] * max(0, len(cols) - len(row)))
        try:
            current_id = int(row[0])
        except (ValueError, TypeError):
            raise ValueError("Every stored record must have a numeric primary ID.")
        if current_id < 1:
            raise ValueError("Primary record IDs must be positive.")
        source_id = str(tracked_ids.get(id(source_row), row[0]))
        sortable.append((current_id, position, row, source_id))
    sortable.sort(key=lambda item: (item[0], item[1]))
    old_to_new: dict[str, str] = {}
    for new_id, (_current_id, _position, row, source_id) in enumerate(sortable, 1):
        row[0] = str(new_id)
        old_to_new[source_id] = str(new_id)
    rows[:] = [item[2] for item in sortable]
    removed_ids = old_ids - set(old_to_new)
    if old_ids or old_to_new:
        cascade_state = getattr(_CDBM_TABLE_EDIT_LOCAL, "cascade_active", set())
        if table_name not in cascade_state:
            _CDBM_TABLE_EDIT_LOCAL.cascade_active = set(cascade_state) | {table_name}
            previous_overrides = getattr(_CDBM_FK_OVERRIDE_LOCAL, "values", {})
            previous_overrides = dict(previous_overrides) if isinstance(previous_overrides, dict) else {}
            active_overrides = dict(previous_overrides)
            active_overrides[(database_name, table_name, "id")] = set(old_to_new.values())
            _CDBM_FK_OVERRIDE_LOCAL.values = active_overrides
            try:
                for child_table, child_column, target_column in _cdbm_engine_referrers(database_name, table_name, "id"):
                    child_folder = DB_ROOT / database_name / "tables" / child_table
                    child_cols, child_rows, _ = _cdbm_engine_read_table_unlocked(child_folder)
                    child_idx = child_cols.index(child_column)
                    changed = False
                    for child_row in child_rows:
                        value = child_row[child_idx] if child_idx < len(child_row) else ""
                        if value == "":
                            continue
                        if value in removed_ids:
                            raise ValueError(f"Cannot delete or renumber '{table_name}.id': child record in '{child_table}.{child_column}' still references deleted ID {value}.")
                        mapped = old_to_new.get(value)
                        if mapped is not None and mapped != value:
                            child_row[child_idx] = mapped
                            changed = True
                    if changed:
                        _cdbm_engine_commit_rows_unlocked(child_folder, child_cols, child_rows)
            finally:
                _CDBM_TABLE_EDIT_LOCAL.cascade_active = set(cascade_state)
                _CDBM_FK_OVERRIDE_LOCAL.values = previous_overrides
    # Non-primary unique target values cannot be removed while child records still reference them.
    old_columns = previous_manifest.get("columns", cols) if previous_manifest else cols
    old_constraints = _cdbm_engine_read_schema_constraints(folder)
    old_unique_targets = {column for column, rules in old_constraints.items() if rules.get("unique") and column != "id"}
    for target_column in old_unique_targets:
        if target_column not in cols:
            continue
        old_idx = list(old_columns).index(target_column) if target_column in old_columns else None
        if old_idx is None:
            continue
        new_idx = cols.index(target_column)
        old_values = {row[old_idx] for row in previous_rows if old_idx < len(row) and row[old_idx] != ""}
        new_values = {row[new_idx] for row in rows if new_idx < len(row) and row[new_idx] != ""}
        removed_values = old_values - new_values
        if removed_values:
            for child_table, child_column, _ in _cdbm_engine_referrers(database_name, table_name, target_column):
                child_folder = DB_ROOT / database_name / "tables" / child_table
                child_cols, child_rows, _ = _cdbm_engine_read_table_unlocked(child_folder)
                child_idx = child_cols.index(child_column)
                if any(child_idx < len(row) and row[child_idx] in removed_values for row in child_rows):
                    raise ValueError(f"Cannot remove referenced values from '{table_name}.{target_column}'; dependent records exist in '{child_table}.{child_column}'.")
    storage, manifest_path, generations = _cdbm_engine_storage_paths(folder)
    generations.mkdir(parents=True, exist_ok=True)
    previous = _cdbm_engine_read_manifest_unlocked(folder)
    generation = uuid.uuid4().hex
    generation_dir = generations / generation
    generation_dir.mkdir(mode=0o700)
    try:
        grouped: dict[int, list[dict[str, Any]]] = {}
        max_id = 0
        seen_ids: set[int] = set()
        for source_row in rows:
            row = [clean_cell_value(v) for v in source_row[:len(cols)]]
            row.extend([""] * max(0, len(cols) - len(row)))
            try: rid = int(row[0])
            except (ValueError, TypeError): raise ValueError("Every stored record must have a numeric primary ID.")
            if rid < 1: raise ValueError("Primary record IDs must be positive.")
            if rid in seen_ids: raise ValueError(f"Duplicate primary record ID detected: {rid}.")
            seen_ids.add(rid)
            max_id = max(max_id, rid)
            block = (rid - 1) // SHARD_SIZE
            grouped.setdefault(block, []).append({"id": rid, "values": row})
        shard_map: dict[str, str] = {}
        for block, items in sorted(grouped.items()):
            filename = f"shard_{block:08d}.jsonl"
            content = "".join(json.dumps(item, ensure_ascii=False, separators=(",", ":")) + "\n" for item in sorted(items, key=lambda x: x["id"]))
            cdbm_engine_atomic_write_text(generation_dir / filename, content, 0o600)
            shard_map[str(block)] = filename
        index_name = None
        if _cdbm_engine_index_enabled_unlocked(folder):
            index_name = "index.json"
            cdbm_engine_atomic_write_json(generation_dir / index_name, _cdbm_engine_build_index(cols, rows), 0o600)
        manifest = {"version": STORAGE_VERSION, "generation": generation, "shards": shard_map,
                    "columns": list(cols), "index": index_name, "record_count": len(rows),
                    "max_id": max_id, "shard_size": SHARD_SIZE}
        cdbm_engine_atomic_write_json(manifest_path, manifest, 0o600)
        next_id_file = folder / ".next_id"
        next_id = max_id + 1
        cdbm_engine_atomic_write_text(next_id_file, f"{next_id}\n", 0o600)
        # The manifest is committed. Old generations are now safe to remove.
        for old_dir in generations.iterdir():
            if old_dir.is_dir() and old_dir.name != generation:
                shutil.rmtree(old_dir, ignore_errors=True)
    except Exception:
        shutil.rmtree(generation_dir, ignore_errors=True)
        raise


def _cdbm_engine_ensure_storage_unlocked(folder: pathlib.Path, cols: list[str]) -> dict[str, Any]:
    manifest = _cdbm_engine_read_manifest_unlocked(folder)
    if manifest is not None:
        return manifest
    storage, _, generations = _cdbm_engine_storage_paths(folder)
    storage.mkdir(parents=True, exist_ok=True)
    generations.mkdir(parents=True, exist_ok=True)
    rows = _cdbm_engine_legacy_rows_unlocked(folder, cols)
    _cdbm_engine_commit_rows_unlocked(folder, cols, rows)
    manifest = _cdbm_engine_read_manifest_unlocked(folder)
    if manifest is None: raise RuntimeError("Could not initialize table storage.")
    return manifest


def _cdbm_engine_read_table_unlocked(folder: pathlib.Path) -> tuple[list[str], list[list[str]], pathlib.Path]:
    if not folder.is_dir(): raise FileNotFoundError(f"Table directory does not exist: {folder}")
    manifest = _cdbm_engine_read_manifest_unlocked(folder)
    if manifest is not None and isinstance(manifest.get("columns"), list) and manifest["columns"]:
        cols = [str(c) for c in manifest["columns"]]
    else:
        cols = _cdbm_engine_read_columns_unlocked(folder)
    manifest = _cdbm_engine_ensure_storage_unlocked(folder, cols)
    # The manifest is authoritative, so an interrupted schema update cannot
    # expose new columns with an old shard generation (or vice versa).
    cols = [str(c) for c in manifest.get("columns", cols)]
    rows = _cdbm_engine_load_shard_rows_unlocked(folder, manifest, cols)
    return cols, rows, folder / "tables"


def _cdbm_engine_append_mapping_unlocked(folder: pathlib.Path, cols: list[str], mapping: dict[int, str]) -> list[str]:
    _, rows, _ = _cdbm_engine_read_table_unlocked(folder)
    next_id_file = folder / ".next_id"
    next_id = len(rows) + 1
    row = [""] * len(cols)
    if cols and cols[0] == "id": row[0] = str(next_id)
    relative = folder.resolve(strict=False).relative_to(DB_ROOT.resolve(strict=False))
    database_name = relative.parts[0]
    for idx, value in mapping.items():
        if idx < 0 or idx >= len(cols): raise ValueError("Invalid column index for insert.")
        if idx == 0 and cols[0] == "id": raise ValueError("The primary id column is generated automatically.")
        row[idx] = _cdbm_hash_new_input_value(database_name, folder, cols[idx], value)
    # Append-only semantics: never search for or overwrite an empty row slot.
    rows.append(row)
    cdbm_engine_atomic_write_text(next_id_file, f"{next_id + 1}\n", 0o600)
    _cdbm_engine_commit_rows_unlocked(folder, cols, rows)
    return row


def cdbm_engine_append_record(db: str, table: str, mapping: dict[str, Any]) -> list[str]:
    folder, columns_file, _ = cdbm_engine_table_paths(db, table)
    if not folder.is_dir(): raise FileNotFoundError(f"Table '{table}' does not exist.")
    with cdbm_engine_multi_table_lock(db, {table}, include_related=True):
        cols, _, _ = _cdbm_engine_read_table_unlocked(folder)
        col_mapping: dict[int, str] = {}
        for col, value in mapping.items():
            if col not in cols: raise ValueError(f"Column '{col}' does not exist in table '{table}'.")
            idx = cols.index(col)
            if col == "id": raise ValueError("The primary id column is generated automatically.")
            col_mapping[idx] = clean_cell_value(value)
        if not col_mapping: raise ValueError("No valid column values were provided.")
        return _cdbm_engine_append_mapping_unlocked(folder, cols, col_mapping)


def cdbm_engine_api_append_record(db: str, table: str, values: Any) -> list[str]:
    """Append an API record under one cross-thread/process critical section.

    The schema read, mapping validation, ID allocation, shard generation and
    manifest publication happen while the same table lock is held. The storage
    generation and manifest are written atomically by _commit_rows_unlocked().
    """
    folder, _, _ = cdbm_engine_table_paths(db, table)
    if not folder.is_dir():
        raise FileNotFoundError(f"Table '{table}' does not exist.")
    with cdbm_engine_multi_table_lock(db, {table}, include_related=True):
        cols, _, _ = _cdbm_engine_read_table_unlocked(folder)
        if isinstance(values, dict):
            mapping = {str(k): v for k, v in values.items()}
        elif isinstance(values, list):
            start = 1 if cols and cols[0] == "id" else 0
            mapping = {cols[start + i]: value for i, value in enumerate(values)
                       if start + i < len(cols)}
        else:
            raw = clean_cell_value(values)
            parts = raw.split("|")
            start = 1 if cols and cols[0] == "id" else 0
            mapping = {cols[start + i]: value for i, value in enumerate(parts)
                       if start + i < len(cols)}

        col_mapping: dict[int, str] = {}
        for column, value in mapping.items():
            if column not in cols:
                raise ValueError(f"Column '{column}' does not exist in table '{table}'.")
            if column == "id":
                raise ValueError("The primary id column is generated automatically.")
            col_mapping[cols.index(column)] = clean_cell_value(value)
        if not col_mapping:
            raise ValueError("No valid column values were provided.")
        return _cdbm_engine_append_mapping_unlocked(folder, cols, col_mapping)


def cdbm_engine_api_delete_record(db: str, table: str, target: str) -> int:
    """Delete matching API record(s) with flock + atomic manifest publication."""
    folder, _, _ = cdbm_engine_table_paths(db, table)
    if not folder.is_dir():
        raise FileNotFoundError(f"Table '{table}' does not exist.")
    with cdbm_engine_multi_table_lock(db, {table}, include_related=True):
        cols, rows, _ = _cdbm_engine_read_table_unlocked(folder)
        remaining = [row for row in rows
                     if json.dumps(row, ensure_ascii=False) != target and " ".join(row) != target]
        removed = len(rows) - len(remaining)
        if removed:
            _cdbm_engine_commit_rows_unlocked(folder, cols, remaining)
        return removed


def cdbm_engine_read_table(db: str, table: str) -> tuple[list[str], list[list[str]], pathlib.Path]:
    """Read a consistent table snapshot; JSONL cells preserve embedded spaces."""
    folder, _, _ = cdbm_engine_table_paths(db, table)
    if not folder.is_dir():
        raise FileNotFoundError(f"Table '{table}' does not exist in database '{db}'.")
    with cdbm_engine_table_lock(folder):
        cols, rows, data_file = _cdbm_engine_read_table_unlocked(folder)
        rows = [[str(value) for value in row] for row in rows]
        return cols, rows, data_file


def _portable_value(value: Any) -> str:
    if value is None:
        return ""
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (dict, list, tuple)):
        return json.dumps(value, ensure_ascii=False, separators=(",", ":"))
    if isinstance(value, bytes):
        import base64
        return "base64:" + base64.b64encode(value).decode("ascii")
    return str(value)


def _normalise_import_dataset(name: str, columns: Any, records: Any) -> dict[str, Any]:
    name = valid_name(str(name).strip(), "import table name")
    if not isinstance(records, list):
        raise ValueError(f"Records for table '{name}' must be an array.")
    source_columns: list[str] = []
    if isinstance(columns, list):
        for raw_column in columns:
            column = valid_name(str(raw_column).strip(), "import column name")
            if column in source_columns:
                raise ValueError(f"Duplicate column '{column}' in imported table '{name}'.")
            source_columns.append(column)
    elif columns not in (None, ""):
        raise ValueError(f"Columns for table '{name}' must be an array.")

    raw_records: list[dict[str, Any]] = []
    for index, record in enumerate(records, 1):
        if isinstance(record, dict):
            mapping = {str(key): value for key, value in record.items()}
            for key in mapping:
                column = valid_name(key.strip(), "import column name")
                if column not in source_columns:
                    source_columns.append(column)
        elif isinstance(record, (list, tuple)):
            if not source_columns and record:
                source_columns = [f"column_{i + 1}" for i in range(len(record))]
            if len(record) > len(source_columns):
                raise ValueError(f"Record {index} in table '{name}' has more values than the declared columns.")
            mapping = {source_columns[i]: value for i, value in enumerate(record)}
        elif len(source_columns) == 1:
            mapping = {source_columns[0]: record}
        else:
            raise ValueError(f"Record {index} in table '{name}' must be an object or an array.")
        cleaned: dict[str, str] = {}
        for key, value in mapping.items():
            column = valid_name(str(key).strip(), "import column name")
            cleaned[column] = clean_cell_value(_portable_value(value))
        raw_records.append(cleaned)

    if not source_columns and raw_records:
        source_columns = list(raw_records[0])
    for column in source_columns:
        valid_name(column, "import column name")
    return {"name": name, "columns": source_columns, "records": raw_records}


def _datasets_from_json(data: Any, fallback_name: str) -> list[dict[str, Any]]:
    datasets: list[dict[str, Any]] = []
    if isinstance(data, list):
        return [_normalise_import_dataset(fallback_name, None, data)]
    if not isinstance(data, dict):
        raise ValueError("JSON import must contain an object or an array.")

    tables = data.get("tables")
    if isinstance(tables, list):
        for item in tables:
            if not isinstance(item, dict):
                raise ValueError("Each entry in the JSON 'tables' array must be an object.")
            name = item.get("name") or item.get("table") or item.get("table_name")
            if not name:
                raise ValueError("A table name is missing from the JSON export.")
            columns = item.get("columns")
            records = item.get("records", item.get("rows", item.get("data", [])))
            datasets.append(_normalise_import_dataset(str(name), columns, records))
        return datasets

    if isinstance(tables, dict):
        for name, payload in tables.items():
            if isinstance(payload, dict):
                columns = payload.get("columns")
                records = payload.get("records", payload.get("rows", payload.get("data", [])))
            else:
                columns, records = None, payload
            datasets.append(_normalise_import_dataset(str(name), columns, records))
        return datasets

    record_key = next((key for key in ("records", "rows", "data") if isinstance(data.get(key), list)), None)
    if record_key is not None:
        name = data.get("table") or data.get("table_name") or data.get("name") or fallback_name
        return [_normalise_import_dataset(str(name), data.get("columns"), data[record_key])]

    if data and all(isinstance(value, (list, dict)) for value in data.values()):
        for name, payload in data.items():
            if isinstance(payload, dict) and any(k in payload for k in ("records", "rows", "data")):
                columns = payload.get("columns")
                records = payload.get("records", payload.get("rows", payload.get("data", [])))
            else:
                columns, records = None, payload if isinstance(payload, list) else [payload]
            datasets.append(_normalise_import_dataset(str(name), columns, records))
        return datasets

    return [_normalise_import_dataset(fallback_name, list(data.keys()), [data])]


def _read_csv_dataset(path: pathlib.Path, table_name: str | None = None,
                      declared_columns: list[str] | None = None) -> dict[str, Any]:
    with path.open("r", encoding="utf-8-sig", newline="") as stream:
        sample = stream.read(8192)
        stream.seek(0)
        if declared_columns is None:
            try:
                dialect = csv.Sniffer().sniff(sample, delimiters=",;\t|")
            except csv.Error:
                dialect = csv.excel_tab if path.suffix.lower() == ".tsv" else csv.excel
            reader = csv.DictReader(stream, dialect=dialect)
            if not reader.fieldnames or any(not str(field or "").strip() for field in reader.fieldnames):
                raise ValueError(f"CSV file '{path.name}' must have a non-empty header row.")
            columns = [str(field).strip() for field in reader.fieldnames]
        else:
            columns = [str(column) for column in declared_columns]
            reader = csv.DictReader(stream, fieldnames=columns)
            first = next(reader, None)
            if first and [str(first.get(col, "")) for col in columns] == columns:
                pass
            elif first is not None:
                stream.seek(0)
                reader = csv.DictReader(stream, fieldnames=columns)
        records: list[dict[str, Any]] = []
        for line_no, row in enumerate(reader, 2):
            if None in row:
                raise ValueError(f"CSV file '{path.name}' has extra fields near line {line_no}.")
            records.append({column: row.get(column, "") or "" for column in columns})
            if len(records) > MAX_IMPORT_ROWS:
                raise ValueError(f"CSV file '{path.name}' exceeds the {MAX_IMPORT_ROWS:,}-record import limit.")
    return _normalise_import_dataset(table_name or path.stem, columns, records)


def _split_sql_statements(source: str) -> list[str]:
    statements: list[str] = []
    buffer: list[str] = []
    quote: str | None = None
    line_comment = False
    block_comment = False
    i = 0
    while i < len(source):
        char = source[i]
        nxt = source[i + 1] if i + 1 < len(source) else ""
        if line_comment:
            if char == "\n":
                line_comment = False
                buffer.append("\n")
            i += 1
            continue
        if block_comment:
            if char == "*" and nxt == "/":
                block_comment = False
                buffer.append(" ")
                i += 2
            else:
                i += 1
            continue
        if quote:
            buffer.append(char)
            closing = "]" if quote == "[" else quote
            if char == closing:
                if nxt == closing and quote != "[":
                    buffer.append(nxt)
                    i += 2
                    continue
                quote = None
            i += 1
            continue
        if char == "-" and nxt == "-":
            line_comment = True
            i += 2
            continue
        if char == "/" and nxt == "*":
            block_comment = True
            i += 2
            continue
        if char in ("'", '"', "`", "["):
            quote = char
            buffer.append(char)
            i += 1
            continue
        if char == ";":
            statement = "".join(buffer).strip()
            if statement:
                statements.append(statement)
            buffer.clear()
        else:
            buffer.append(char)
        i += 1
    if quote or block_comment:
        raise ValueError("SQL import contains an unterminated quoted value or comment.")
    trailing = "".join(buffer).strip()
    if trailing:
        raise ValueError("SQL import ends with an incomplete statement (missing semicolon).")
    return statements


def _datasets_from_sql(path: pathlib.Path, source: str) -> list[dict[str, Any]]:
    memory = sqlite3.connect(":memory:")
    started = time.monotonic()
    memory.set_progress_handler(lambda: 1 if time.monotonic() - started > 8 else 0, 1000)
    try:
        accepted = 0
        for statement in _split_sql_statements(source):
            normalised = statement.lstrip()
            upper = normalised.upper()
            if upper.startswith(("BEGIN", "COMMIT", "END", "ROLLBACK")):
                continue
            if re.match(r"^PRAGMA\s+(?:foreign_keys|defer_foreign_keys)\s*=\s*(?:ON|OFF)\s*$", normalised, re.IGNORECASE):
                continue
            if re.match(r"^CREATE\s+(?:UNIQUE\s+)?INDEX\b", normalised, re.IGNORECASE):
                continue
            if re.match(r"^CREATE\s+TABLE\b", normalised, re.IGNORECASE):
                if re.search(r"\bAS\s+SELECT\b", normalised, re.IGNORECASE):
                    raise ValueError("SQL import does not allow CREATE TABLE AS SELECT statements.")
            elif re.match(r"^INSERT\s+(?:OR\s+\w+\s+)?INTO\b", normalised, re.IGNORECASE):
                if re.match(r"^INSERT\s+INTO\s+[\"`\[]?sqlite_", normalised, re.IGNORECASE):
                    continue
            elif re.match(r"^REPLACE\s+INTO\b", normalised, re.IGNORECASE):
                if re.match(r"^REPLACE\s+INTO\s+[\"`\[]?sqlite_", normalised, re.IGNORECASE):
                    continue
            else:
                raise ValueError("SQL import only accepts CREATE TABLE, INSERT, REPLACE and transaction wrapper statements. Other SQL commands are blocked.")
            if len(normalised.encode("utf-8")) > 8 * 1024 * 1024:
                raise ValueError("A SQL statement exceeds the 8 MiB safety limit.")
            try:
                memory.execute(statement)
                accepted += 1
            except sqlite3.Error as exc:
                raise ValueError(f"SQL import could not interpret a statement: {exc}") from exc
        if not accepted:
            raise ValueError("The SQL file contains no supported table or data statements.")
        table_names = [row[0] for row in memory.execute(
            "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
        )]
        datasets = []
        total_rows = 0
        for table_name in table_names:
            escaped = '"' + table_name.replace('"', '""') + '"'
            columns = [row[1] for row in memory.execute(f"PRAGMA table_info({escaped})")]
            result = memory.execute(f"SELECT * FROM {escaped}")
            records = []
            for row in result:
                records.append({columns[i]: row[i] for i in range(len(columns))})
                total_rows += 1
                if total_rows > MAX_IMPORT_ROWS:
                    raise ValueError(f"SQL import exceeds the {MAX_IMPORT_ROWS:,}-record limit.")
            datasets.append(_normalise_import_dataset(table_name, columns, records))
        if not datasets:
            raise ValueError("The SQL file did not produce any importable user tables.")
        return datasets
    finally:
        memory.close()


def _datasets_from_sqlite(path: pathlib.Path) -> list[dict[str, Any]]:
    uri = path.resolve().as_uri() + "?mode=ro"
    connection = sqlite3.connect(uri, uri=True)
    connection.execute("PRAGMA query_only=ON")
    started = time.monotonic()
    connection.set_progress_handler(lambda: 1 if time.monotonic() - started > 8 else 0, 1000)
    try:
        table_names = [row[0] for row in connection.execute(
            "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name"
        )]
        if not table_names:
            raise ValueError("The SQLite database contains no importable user tables.")
        datasets = []
        total_rows = 0
        for table_name in table_names:
            escaped = '"' + table_name.replace('"', '""') + '"'
            columns = [row[1] for row in connection.execute(f"PRAGMA table_info({escaped})")]
            records = []
            for row in connection.execute(f"SELECT * FROM {escaped}"):
                records.append({columns[i]: row[i] for i in range(len(columns))})
                total_rows += 1
                if total_rows > MAX_IMPORT_ROWS:
                    raise ValueError(f"SQLite import exceeds the {MAX_IMPORT_ROWS:,}-record limit.")
            datasets.append(_normalise_import_dataset(table_name, columns, records))
        return datasets
    except sqlite3.Error as exc:
        raise ValueError(f"Could not read SQLite database '{path.name}': {exc}") from exc
    finally:
        connection.close()


def _datasets_from_xml(path: pathlib.Path, source: str) -> list[dict[str, Any]]:
    try:
        root = ET.fromstring(source)
    except ET.ParseError as exc:
        raise ValueError(f"Invalid XML file '{path.name}': {exc}") from exc
    elements = list(root)
    if not elements:
        elements = [root]
    records: list[dict[str, Any]] = []
    for element in elements:
        mapping: dict[str, Any] = dict(element.attrib)
        for child in list(element):
            mapping[child.tag] = "".join(child.itertext()).strip()
        if not mapping:
            mapping[element.tag] = (element.text or "").strip()
        records.append(mapping)
    return [_normalise_import_dataset(path.stem, None, records)]


def _load_import_file(path: pathlib.Path) -> list[dict[str, Any]]:
    if not path.exists() or not path.is_file():
        raise FileNotFoundError(f"Import file does not exist: {path}")
    size = path.stat().st_size
    if size > MAX_IMPORT_BYTES:
        raise ValueError(f"Import file exceeds the {MAX_IMPORT_BYTES // (1024 * 1024)} MiB size limit.")
    with path.open("rb") as stream:
        signature = stream.read(32)
    if signature.startswith(b"SQLite format 3\x00"):
        return _datasets_from_sqlite(path)
    suffix = path.suffix.lower()
    if suffix in (".csv", ".tsv"):
        return [_read_csv_dataset(path)]
    raw = path.read_text(encoding="utf-8-sig")
    if suffix in (".jsonl", ".ndjson"):
        records = []
        for line_no, line in enumerate(raw.splitlines(), 1):
            if not line.strip():
                continue
            try:
                records.append(json.loads(line))
            except json.JSONDecodeError as exc:
                raise ValueError(f"Invalid JSON Lines record at line {line_no}: {exc}") from exc
            if len(records) > MAX_IMPORT_ROWS:
                raise ValueError(f"JSON Lines import exceeds the {MAX_IMPORT_ROWS:,}-record limit.")
        return [_normalise_import_dataset(path.stem, None, records)]
    if suffix == ".sql":
        return _datasets_from_sql(path, raw)
    if suffix == ".xml" or raw.lstrip().startswith("<?xml"):
        return _datasets_from_xml(path, raw)
    if suffix == ".json" or raw.lstrip().startswith(("{", "[")):
        try:
            return _datasets_from_json(json.loads(raw), path.stem)
        except json.JSONDecodeError as exc:
            raise ValueError(f"Invalid JSON file '{path.name}': {exc}") from exc
    try:
        return [_read_csv_dataset(path)]
    except (UnicodeDecodeError, csv.Error, ValueError) as exc:
        raise ValueError(f"Unsupported import format for '{path.name}'. Use JSON, JSONL/NDJSON, CSV, TSV, XML, SQLite, or a SQLite-compatible SQL dump. {exc}") from exc


def _load_import_directory(folder: pathlib.Path) -> list[dict[str, Any]]:
    manifest_path = folder / "manifest.json"
    if manifest_path.is_file():
        try:
            manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
        except (OSError, json.JSONDecodeError) as exc:
            raise ValueError(f"Invalid CSV package manifest: {exc}") from exc
        if manifest.get("format") == "custom-db-manager-csv-package":
            datasets = []
            for item in manifest.get("tables", []):
                if not isinstance(item, dict) or not item.get("name") or not item.get("file"):
                    raise ValueError("The CSV package manifest contains an invalid table entry.")
                relative = pathlib.PurePosixPath(str(item["file"]))
                if relative.is_absolute() or ".." in relative.parts:
                    raise ValueError("The CSV package manifest contains an unsafe file path.")
                source = (folder / pathlib.Path(*relative.parts)).resolve()
                if folder.resolve() not in source.parents:
                    raise ValueError("The CSV package references a file outside its package directory.")
                if source.stat().st_size > MAX_IMPORT_BYTES:
                    raise ValueError(f"CSV table '{item['name']}' exceeds the import size limit.")
                datasets.append(_read_csv_dataset(source, str(item["name"]), item.get("columns")))
            return datasets

    allowed = {".json", ".jsonl", ".ndjson", ".csv", ".tsv", ".xml", ".sql", ".sqlite", ".sqlite3", ".db"}
    files = sorted(item for item in folder.iterdir() if item.is_file() and item.suffix.lower() in allowed)
    if not files:
        raise ValueError(f"No supported import files were found in directory: {folder}")
    datasets: list[dict[str, Any]] = []
    for item in files:
        if item.name == "manifest.json":
            continue
        datasets.extend(_load_import_file(item))
    return datasets


def _merge_import_datasets(datasets: list[dict[str, Any]]) -> list[dict[str, Any]]:
    merged: dict[str, dict[str, Any]] = {}
    for dataset in datasets:
        name = valid_name(str(dataset["name"]), "import table name")
        if name not in merged:
            merged[name] = {"name": name, "columns": list(dataset["columns"]), "records": list(dataset["records"])}
            continue
        target = merged[name]
        for column in dataset["columns"]:
            if column not in target["columns"]:
                target["columns"].append(column)
        target["records"].extend(dataset["records"])
    total = sum(len(item["records"]) for item in merged.values())
    if total > MAX_IMPORT_ROWS:
        raise ValueError(f"Import exceeds the {MAX_IMPORT_ROWS:,}-record total limit.")
    if not merged:
        raise ValueError("No importable tables were found in the selected source.")
    for dataset in merged.values():
        for record in dataset["records"]:
            for key, value in record.items():
                valid_name(key, "import column name")
                clean_cell_value(_portable_value(value))
    return list(merged.values())


def cdbm_engine_import_database(db: str, source: str, dry_run: bool = False, upsert_key: str | None = None) -> None:
    source_path = pathlib.Path(source).expanduser()
    if not dry_run:
        emit_webhook_event(db, "data.import_started", {"source": source_path.name, "dry_run": False, "upsert_key": upsert_key})
    try:
        if not source_path.exists(): raise FileNotFoundError(f"Import path does not exist: {source_path}")
        datasets = _load_import_directory(source_path) if source_path.is_dir() else _load_import_file(source_path)
        datasets = _merge_import_datasets(datasets)
    except Exception as exc:
        emit_webhook_event(db, "data.validation_failed", {"source": source_path.name, "error": str(exc)})
        raise
    plan = []
    for dataset in datasets:
        folder = DB_ROOT / db / "tables" / dataset["name"]
        exists = folder.is_dir()
        current_columns, current_rows = [], []
        if exists:
            with cdbm_engine_table_lock(folder): current_columns, current_rows, _ = _cdbm_engine_read_table_unlocked(folder)
        source_columns = list(dataset["columns"])
        if "id" not in source_columns: source_columns.insert(0, "id")
        item = {"table": dataset["name"], "records": len(dataset["records"]), "new_table": not exists,
                "new_columns": [col for col in source_columns if col != "id" and col not in current_columns],
                "existing_records": len(current_rows)}
        if upsert_key:
            if upsert_key not in source_columns or (exists and upsert_key not in current_columns and upsert_key not in source_columns):
                raise ValueError(f"Upsert key '{upsert_key}' is not present in the imported dataset for table '{dataset['name']}'.")
            seen = set()
            for record in dataset["records"]:
                value = str(record.get(upsert_key, ""))
                if not value: raise ValueError(f"Import record is missing a non-empty upsert key '{upsert_key}'.")
                if value in seen: raise ValueError(f"Duplicate upsert key '{value}' in imported table '{dataset['name']}'.")
                seen.add(value)
            if exists and upsert_key in current_columns:
                idx = current_columns.index(upsert_key)
                existing_values = [row[idx] if idx < len(row) else "" for row in current_rows]
                if len(existing_values) != len(set(existing_values)):
                    raise ValueError(f"Existing table '{dataset['name']}' contains duplicate values in upsert key '{upsert_key}'.")
                item["would_update"] = sum(1 for value in seen if value in set(existing_values))
                item["would_insert"] = len(dataset["records"]) - item["would_update"]
        plan.append(item)
    if dry_run:
        print(json.dumps({"status": "valid", "database": db, "source": str(source_path),
                          "table_count": len(plan), "record_count": sum(x["records"] for x in plan),
                          "upsert_key": upsert_key, "plan": plan, "writes_performed": False}, ensure_ascii=False, indent=2))
        return
    inserted_total = updated_total = table_count = 0
    regenerated_tables: list[str] = []
    cprint(f"[IMPORT] Source interpreted successfully: {source_path}", CYAN)
    for dataset in datasets:
        name = dataset["name"]
        d = cdbm_engine_ensure_db_layout(db)
        folder = d["tables"] / name
        is_new = not folder.is_dir()
        if is_new: cdbm_engine_table_create(db, [name])
        imported_columns = list(dataset["columns"])
        if "id" not in imported_columns: imported_columns.insert(0, "id")
        inserted = updated = 0
        with cdbm_engine_edit_table(db, name) as (columns, rows, _):
            for column in imported_columns:
                if column == "id": continue
                valid_name(column, "import column name")
                if column not in columns:
                    columns.append(column)
                    for existing in rows: existing.append("")
            if upsert_key:
                if upsert_key not in columns: raise ValueError(f"Upsert key '{upsert_key}' is missing from destination table '{name}'.")
                key_index = columns.index(upsert_key)
                lookup: dict[str, int] = {}
                for row_index, row in enumerate(rows):
                    value = row[key_index] if key_index < len(row) else ""
                    if value:
                        if value in lookup: raise ValueError(f"Destination table '{name}' contains duplicate upsert key '{value}'.")
                        lookup[value] = row_index
                next_auto_id = max((int(row[0]) for row in rows if row and row[0].isdigit()), default=0) + 1
                source_ids = [str(item.get("id", "")) for item in dataset["records"]]
                if is_new and source_ids and all(value.isdigit() and int(value) > 0 for value in source_ids) and len(set(source_ids)) == len(source_ids):
                    next_auto_id = max(next_auto_id, max(int(value) for value in source_ids) + 1)
                input_keys = set()
                for record in dataset["records"]:
                    key_value = clean_cell_value(_portable_value(record.get(upsert_key, "")))
                    if not key_value: raise ValueError(f"Import record is missing a non-empty upsert key '{upsert_key}'.")
                    if key_value in input_keys: raise ValueError(f"Duplicate upsert key '{key_value}' in imported table '{name}'.")
                    input_keys.add(key_value)
                    target_index = lookup.get(key_value)
                    if target_index is None:
                        row = [""] * len(columns)
                        row[0] = str(next_auto_id); next_auto_id += 1
                        rows.append(row); target_index = len(rows) - 1
                        lookup[key_value] = target_index; inserted += 1
                    else:
                        updated += 1
                    for column, value in record.items():
                        if column == "id": continue
                        if column not in columns: raise ValueError(f"Column '{column}' could not be added to table '{name}'.")
                        rows[target_index][columns.index(column)] = clean_cell_value(_portable_value(value))
            else:
                next_id = max((int(row[0]) for row in rows if row and row[0].isdigit()), default=0) + 1
                source_ids = [str(item.get("id", "")) for item in dataset["records"]]
                preserve_ids = bool(is_new and source_ids and all(value.isdigit() and int(value) > 0 for value in source_ids)
                                    and len(set(source_ids)) == len(source_ids))
                if not preserve_ids and dataset["records"]: regenerated_tables.append(name)
                next_auto_id = next_id
                for record in dataset["records"]:
                    row = [""] * len(columns)
                    if preserve_ids: row[0] = str(int(record["id"]))
                    else: row[0] = str(next_auto_id); next_auto_id += 1
                    for column, value in record.items():
                        if column == "id": continue
                        if column not in columns: raise ValueError(f"Column '{column}' could not be added to table '{name}'.")
                        row[columns.index(column)] = clean_cell_value(_portable_value(value))
                    rows.append(row)
                inserted = len(dataset["records"])
        table_count += 1; inserted_total += inserted; updated_total += updated
        cprint(f"[IMPORT] Table '{name}': {inserted:,} inserted, {updated:,} updated.")
    cprint(f"[IMPORT] SUCCESS: {inserted_total:,} inserted and {updated_total:,} updated across {table_count} table(s) in database '{db}'.")
    if not upsert_key: cprint("[IMPORT] Existing destination records were preserved; imported rows were appended.", YELLOW)
    if regenerated_tables: cprint("[IMPORT] Destination IDs were generated for tables: " + ", ".join(regenerated_tables), YELLOW)
    emit_webhook_event(db, "data.imported", {"source": source_path.name, "table_count": table_count,
                                               "record_count": inserted_total, "updated_count": updated_total,
                                               "upsert_key": upsert_key})

def cdbm_engine_export_database(db: str, args: list[str]) -> None:
    output_format = "json"
    force = False
    destination_arg = None
    index = 0
    while index < len(args):
        item = args[index]
        if item == "--force":
            force = True
        elif item == "--format":
            index += 1
            if index >= len(args):
                raise ValueError("Usage: export [path] [--format json|csv] [--force]")
            output_format = args[index].lower()
        elif item.startswith("--format="):
            output_format = item.split("=", 1)[1].lower()
        elif item.startswith("-"):
            raise ValueError(f"Unknown export option: {item}")
        elif destination_arg is None:
            destination_arg = item
        else:
            raise ValueError("Usage: export [path] [--format json|csv] [--force]")
        index += 1
    if output_format not in ("json", "csv"):
        raise ValueError("Export format must be 'json' or 'csv'.")
    destination = pathlib.Path(destination_arg).expanduser() if destination_arg else _choose_export_directory(db)
    destination.mkdir(parents=True, exist_ok=True)
    if not destination.is_dir():
        raise ValueError(f"Export destination is not a directory: {destination}")
    destination = destination.resolve()
    result = (_export_json(db, destination, force) if output_format == "json"
              else _export_csv_package(db, destination, force))
    if result is not None and result.exists():
        cprint(f"[EXPORT] SUCCESS: database '{db}' exported as {output_format.upper()}.")
        cprint(f"[EXPORT] Output: {result}", CYAN)
        cprint("[EXPORT] API credentials, private keys, runtime files, and backup archives are not included.", YELLOW)


def cdbm_engine_write_table(columns: list[str], rows: list[list[str]], data_file: pathlib.Path) -> None:
    folder = data_file.parent
    with cdbm_engine_table_lock(folder):
        if not columns: columns = ["id"]
        cdbm_engine_atomic_write_text(folder / "columns", "".join(c + "\n" for c in columns), 0o600)
        _cdbm_engine_ensure_storage_unlocked(folder, columns)
        _cdbm_engine_commit_rows_unlocked(folder, columns, rows)


@contextlib.contextmanager
def cdbm_engine_edit_table(db: str, table: str):
    folder, _, data_file = cdbm_engine_table_paths(db, table)
    if not folder.is_dir(): raise FileNotFoundError(f"Table '{table}' does not exist in database '{db}'.")
    with cdbm_engine_multi_table_lock(db, {table}, include_related=True):
        cols, rows, _ = _cdbm_engine_read_table_unlocked(folder)
        previous = getattr(_CDBM_TABLE_EDIT_LOCAL, "previous_ids", {})
        previous = dict(previous) if isinstance(previous, dict) else {}
        previous[str(folder.resolve())] = {id(row): row[0] for row in rows if row}
        _CDBM_TABLE_EDIT_LOCAL.previous_ids = previous
        try:
            yield cols, rows, data_file
            cdbm_engine_atomic_write_text(folder / "columns", "".join(c + "\n" for c in cols), 0o600)
            _cdbm_engine_commit_rows_unlocked(folder, cols, rows)
        finally:
            previous.pop(str(folder.resolve()), None)
            _CDBM_TABLE_EDIT_LOCAL.previous_ids = previous


def cdbm_engine_replace_table_rows(db: str, table: str, cols: list[str], rows: list[list[str]]) -> None:
    folder, _, _ = cdbm_engine_table_paths(db, table)
    with cdbm_engine_multi_table_lock(db, {table}, include_related=True):
        _cdbm_engine_ensure_storage_unlocked(folder, cols)
        _cdbm_engine_commit_rows_unlocked(folder, cols, rows)


def cdbm_engine_search_rows(db: str, table: str, column: str, value: str,
                cols: list[str] | None = None, rows: list[list[str]] | None = None) -> list[list[str]]:
    folder, _, _ = cdbm_engine_table_paths(db, table)
    values = _cdbm_column_hash_candidates(db, folder, column, value)
    with cdbm_engine_table_lock(folder):
        current_cols, current_rows, _ = _cdbm_engine_read_table_unlocked(folder)
        # Always search the same locked snapshot as the index manifest; callers
        # cannot pass a stale row snapshot from before a concurrent update.
        if column not in current_cols: raise ValueError(f"Column '{column}' does not exist in table '{table}'.")
        manifest = _cdbm_engine_read_manifest_unlocked(folder) or {}
        index_name = manifest.get("index")
        if index_name:
            generation_dir = _cdbm_engine_storage_paths(folder)[2] / str(manifest["generation"])
            index_path = generation_dir / index_name
            try:
                index = json.loads(index_path.read_text(encoding="utf-8"))
                ids = set()
                for candidate in values:
                    ids.update(index.get(column, {}).get(candidate, []))
                return [row for row in current_rows if row and int(row[0]) in ids]
            except (OSError, ValueError, TypeError, json.JSONDecodeError):
                pass
        idx = current_cols.index(column)
        return [row for row in current_rows if idx < len(row) and row[idx] in values]


def cdbm_engine_search_table(db: str, args: list[str]) -> None:
    if len(args) < 3: raise ValueError('Usage: search <table[,table...]> <column> "<value with spaces>"')
    tables = _csv_names([args[0]])
    column = args[1]
    value = " ".join(args[2:])
    for table in tables:
        cols, rows = cdbm_engine_read_table(db, table)[:2]
        matches = cdbm_engine_search_rows(db, table, column, value, cols, rows)
        print(f"{CYAN}{BOLD}Search results: {table}.{column} = '{value}'{RESET}")
        if not matches:
            print("  (No matching records)")
            continue
        for row in matches:
            print("  " + json.dumps(dict(zip(cols, row)), ensure_ascii=False))


def cdbm_engine_index_command(db: str, args: list[str]) -> None:
    if len(args) != 2: raise ValueError("Usage: index <table> <on|off|rebuild|status>")
    table, action = args[0], args[1].lower()
    folder, _, _ = cdbm_engine_table_paths(db, table)
    if not folder.is_dir(): raise FileNotFoundError(f"Table '{table}' does not exist.")
    with cdbm_engine_table_lock(folder):
        cols, rows, _ = _cdbm_engine_read_table_unlocked(folder)
        marker = folder / ".index_enabled"
        if action == "status":
            enabled = _cdbm_engine_index_enabled_unlocked(folder)
            manifest = _cdbm_engine_read_manifest_unlocked(folder) or {}
            print(f"Index for '{table}': {'enabled' if enabled and manifest.get('index') else 'disabled'}")
            return
        if action not in ("on", "off", "rebuild"):
            raise ValueError("Index action must be on, off, rebuild or status.")
        cdbm_engine_atomic_write_text(marker, ("false" if action == "off" else "true") + "\n", 0o600)
        _cdbm_engine_commit_rows_unlocked(folder, cols, rows)
        cprint(f"Index for table '{table}' is now {'disabled' if action == 'off' else 'enabled and rebuilt'}.")

def cdbm_engine_list_databases() -> None:
    items = sorted(p.name for p in DB_ROOT.iterdir() if p.is_dir() and (p / f"{p.name}.db").is_file()) if DB_ROOT.exists() else []
    if not items:
        cprint("Error: No databases exist.", RED)
        return
    print(f"{CYAN}{BOLD}Available databases:{RESET}")
    for name in items:
        print(f"  - {GREEN}{name}{RESET}")


def _format_bytes(value: int) -> str:
    units = ("B", "KB", "MB", "GB", "TB")
    amount = float(value)
    for unit in units:
        if amount < 1024 or unit == units[-1]:
            return f"{value:,} B" if unit == "B" else f"{amount:.2f} {unit} ({value:,} B)"
        amount /= 1024
    return f"{value:,} B"


def _storage_box(title: str, headers: list[str], rows: list[list[str]]) -> None:
    rows = [[str(value) for value in row] for row in rows]
    widths = [max(len(str(headers[i])), *(len(row[i]) for row in rows)) if rows else len(str(headers[i])) for i in range(len(headers))]
    total = sum(widths) + 3 * len(widths) + 1
    print(f"{CYAN}{BOLD}{title}{RESET}")
    print("┌" + "┬".join("─" * (width + 2) for width in widths) + "┐")
    print("│ " + " │ ".join(str(headers[i]).ljust(widths[i]) for i in range(len(headers))) + " │")
    print("├" + "┼".join("─" * (width + 2) for width in widths) + "┤")
    for row in rows:
        print("│ " + " │ ".join(row[i].ljust(widths[i]) for i in range(len(headers))) + " │")
    if not rows:
        print("│ " + " │ ".join("-".ljust(widths[i]) for i in range(len(headers))) + " │")
    print("└" + "┴".join("─" * (width + 2) for width in widths) + "┘")


def _regular_tree_entries(root: pathlib.Path) -> list[dict[str, Any]]:
    entries: list[dict[str, Any]] = []
    if not root.exists(): return entries
    for current, directory_names, file_names in os.walk(root, topdown=True, followlinks=False):
        base = pathlib.Path(current)
        retained = []
        for name in sorted(directory_names):
            path = base / name
            try: info = path.lstat()
            except OSError: continue
            is_link = path.is_symlink()
            entries.append({"path": str(path.relative_to(root)), "type": "symlink" if is_link else "directory",
                            "bytes": int(info.st_size), "file_bytes": int(info.st_size) if is_link else 0})
            if not path.is_symlink(): retained.append(name)
        directory_names[:] = retained
        for name in sorted(file_names):
            path = base / name
            try: info = path.lstat()
            except OSError: continue
            kind = "symlink" if path.is_symlink() else ("file" if path.is_file() else "other")
            entries.append({"path": str(path.relative_to(root)), "type": kind, "bytes": int(info.st_size), "file_bytes": int(info.st_size) if kind in {"file", "symlink"} else 0})
    return entries


def cdbm_engine_table_metrics(db: str, table: str) -> dict[str, Any]:
    folder = cdbm_engine_dirs(db)["tables"] / valid_name(table, "table name")
    if not folder.is_dir() or folder.is_symlink(): raise FileNotFoundError(f"Table '{table}' does not exist.")
    columns, rows, _ = cdbm_engine_read_table(db, table)
    disk_bytes = sum(item["file_bytes"] for item in _regular_tree_entries(folder))
    return {"table": table, "record_count": len(rows), "column_count": len(columns),
            "index_status": "enabled" if _cdbm_engine_index_enabled_unlocked(folder) else "disabled",
            "disk_bytes": disk_bytes, "columns": columns}


def _workspace_file_bytes(root: pathlib.Path) -> int:
    total = 0
    for item in _regular_tree_entries(root):
        if item["type"] == "file": total += item["bytes"]
    return total


def cdbm_engine_storage_usage(active_db: str, args: list[str]) -> None:
    options: dict[str, Any] = {"db": None, "table": None, "column": None, "row": None,
                               "files_only": False, "summary": False, "json": False}
    aliases = {"--db": "db", "--database": "db", "--table": "table", "--column": "column",
               "--row": "row", "--record": "row", "--line": "row"}
    i = 0
    while i < len(args):
        item = args[i]
        if item in {"--files-only", "--summary", "--json"}:
            options[{"--files-only": "files_only", "--summary": "summary", "--json": "json"}[item]] = True
        elif item in aliases:
            i += 1
            if i >= len(args): raise ValueError(f"{item} requires a value.")
            options[aliases[item]] = args[i]
        elif "=" in item and item.startswith("--"):
            key, value = item.split("=", 1)
            key_name = aliases.get(key)
            if not key_name: raise ValueError(f"Unknown storage_usage option: {key}")
            options[key_name] = value
        else:
            raise ValueError(f"Unknown storage_usage option: {item}")
        i += 1
    if options["db"]:
        options["db"] = valid_name(str(options["db"]), "database name")
    if options["table"]:
        options["table"] = valid_name(str(options["table"]), "table name")
    if not options["json"]:
        show_cli_banner()
    root = pathlib.Path.cwd().resolve()
    tree = _regular_tree_entries(root)
    project_file_bytes = sum(entry["file_bytes"] for entry in tree)
    db_items = []
    if options["db"] and not (DB_ROOT / str(options["db"])).is_dir():
        raise FileNotFoundError(f"Database '{options['db']}' does not exist.")
    if DB_ROOT.exists() and not DB_ROOT.is_symlink():
        for base in sorted(DB_ROOT.iterdir(), key=lambda item: item.name.casefold()):
            if not base.is_dir() or base.is_symlink(): continue
            if options["db"] and base.name != options["db"]: continue
            try: valid_name(base.name, "database name")
            except ValueError: continue
            files = _regular_tree_entries(base)
            file_bytes = sum(entry["file_bytes"] for entry in files)
            table_root = base / "tables"
            tables = []
            if table_root.is_dir() and not table_root.is_symlink():
                for table_dir in sorted(table_root.iterdir(), key=lambda item: item.name.casefold()):
                    if not table_dir.is_dir() or table_dir.is_symlink(): continue
                    if options["table"] and table_dir.name != options["table"]: continue
                    if options["files_only"]:
                        tables.append({"table": table_dir.name, "filesystem": _regular_tree_entries(table_dir)})
                        continue
                    try:
                        cols, rows, _ = cdbm_engine_read_table(base.name, table_dir.name)
                    except Exception as exc:
                        tables.append({"table": table_dir.name, "error": str(exc)})
                        continue
                    if options["column"] and options["column"] not in cols:
                        raise ValueError(f"Column '{options['column']}' does not exist in table '{table_dir.name}'.")
                    col_items = []
                    for col_index, column in enumerate(cols):
                        if options["column"] and column != options["column"]: continue
                        value_bytes = sum(len((row[col_index] if col_index < len(row) else "").encode("utf-8")) for row in rows)
                        definition_bytes = len(column.encode("utf-8")) + 1
                        col_items.append({"column": column, "definition_bytes": definition_bytes,
                                          "value_bytes": value_bytes, "total_logical_bytes": definition_bytes + value_bytes})
                    row_items = []
                    for row in rows:
                        row_id = row[0] if row else ""
                        if options["row"] is not None and row_id != str(options["row"]): continue
                        values = row[:len(cols)] + [""] * max(0, len(cols) - len(row))
                        serialized = json.dumps({"id": int(row_id) if row_id.isdigit() else row_id, "values": values},
                                                ensure_ascii=False, separators=(",", ":")) + "\n"
                        row_items.append({"id": row_id, "logical_bytes": len(serialized.encode("utf-8")),
                                          "file_bytes": len(serialized.encode("utf-8"))})
                    tables.append({"table": table_dir.name, "record_count": len(rows), "column_count": len(cols),
                                   "index_status": "enabled" if _cdbm_engine_index_enabled_unlocked(table_dir) else "disabled",
                                   "disk_bytes": sum(entry["bytes"] for entry in _regular_tree_entries(table_dir) if entry["type"] == "file"),
                                   "columns": col_items, "rows": row_items,
                                   "filesystem": _regular_tree_entries(table_dir)})
            workspace = base / "workspace"
            workspace_tree = _regular_tree_entries(workspace) if workspace.is_dir() and not workspace.is_symlink() else []
            workspace_bytes = sum(item.get("file_bytes", 0) for item in workspace_tree)
            workspace_file_count = sum(1 for item in workspace_tree if item.get("type") == "file")
            workspace_dir_count = sum(1 for item in workspace_tree if item.get("type") == "directory")
            db_items.append({"database": base.name, "total_bytes": file_bytes, "filesystem": files, "tables": tables,
                             "workspace_usage": {"root": str(workspace), "bytes": workspace_bytes,
                                                 "file_count": workspace_file_count, "directory_count": workspace_dir_count,
                                                 "filesystem": workspace_tree}})
    addon_files = _regular_tree_entries(ADDON_ROOT) if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink() else []
    addon_registry = _addon_registry_read() if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink() else {"addons": {}}
    addon_metrics = {"directory": str(ADDON_ROOT), "addon_count": len(addon_registry.get("addons", {})),
                     "file_count": sum(1 for entry in addon_files if entry.get("type") == "file"),
                     "file_bytes": sum(entry.get("bytes", 0) for entry in addon_files if entry.get("type") == "file"),
                     "filesystem": addon_files}
    payload = {"status": "success", "workspace_root": str(root), "project_file_bytes": project_file_bytes,
               "project_file_bytes_human": _format_bytes(project_file_bytes), "scope": "workspace root only; symbolic links are not traversed",
               "database_count": len(db_items), "databases": db_items, "addons": addon_metrics,
               "options": options}
    if options["json"]:
        print(json.dumps(payload, ensure_ascii=False, indent=2))
        return
    print(f"{BOLD}{CYAN}PROJECT ROOT SUMMARY{RESET}")
    _storage_box("PROJECT STORAGE", ["Workspace Root", "Exact File Bytes", "Human-Readable"],
                 [[str(root), str(project_file_bytes), _format_bytes(project_file_bytes)]])
    if options["summary"]:
        _storage_box("DATABASE TOTALS", ["Database", "Exact File Bytes", "Human-Readable"],
                     [[item["database"], str(item["total_bytes"]), _format_bytes(item["total_bytes"])] for item in db_items])
        _storage_box("ADDON STORAGE", ["Registered Addons", "Files", "Exact File Bytes", "Human-Readable"],
                     [[str(addon_metrics["addon_count"]), str(addon_metrics["file_count"]), str(addon_metrics["file_bytes"]), _format_bytes(addon_metrics["file_bytes"]) ]])
    elif not options["files_only"]:
        _storage_box("PROJECT FILESYSTEM TREE", ["Path", "Type", "Raw Bytes"],
                     [[entry["path"], entry["type"], str(entry["bytes"])] for entry in tree])
    if not options["summary"]:
        for database in db_items:
            print(f"\n{BOLD}{CYAN}DATABASE SUMMARY: {database['database']}{RESET}")
            _storage_box("DATABASE STORAGE", ["Database", "Exact File Bytes", "Human-Readable"],
                         [[database["database"], str(database["total_bytes"]), _format_bytes(database["total_bytes"])]])
            if not options["files_only"]:
                for table in database["tables"]:
                    if "error" in table:
                        print(f"[STORAGE] {table['table']}: {table['error']}")
                        continue
                    if "record_count" in table:
                        print(f"\n{BOLD}Table: {table['table']} — {table['record_count']:,} records, {table['column_count']} columns, index {table['index_status']}, {_format_bytes(table['disk_bytes'])}{RESET}")
                        if table.get("columns"):
                            _storage_box("COLUMN BYTE FOOTPRINT", ["Column", "Definition Bytes", "Value Bytes", "Total Logical Bytes"],
                                         [[col["column"], str(col["definition_bytes"]), str(col["value_bytes"]), str(col["total_logical_bytes"])] for col in table["columns"]])
                        if table.get("rows"):
                            _storage_box("RECORD BYTE FOOTPRINT", ["Record ID", "Serialized UTF-8 Bytes"],
                                         [[row["id"], str(row["logical_bytes"])] for row in table["rows"]])
            if not options["summary"]:
                _storage_box("DATABASE FILESYSTEM TREE", ["Path", "Type", "Raw Bytes"],
                             [[entry["path"], entry["type"], str(entry["bytes"])] for entry in database["filesystem"]])
    if options["files_only"]:
        _storage_box("WORKSPACE FILESYSTEM TREE", ["Path", "Type", "Raw Bytes"],
                     [[entry["path"], entry["type"], str(entry["bytes"])] for entry in tree])


def cdbm_engine_database_describe(db: str, metadata_only: bool = False) -> None:
    db = valid_name(db, "database name")
    if not (cdbm_engine_db_dir(db) / f"{db}.db").is_file():
        raise FileNotFoundError(f"Database '{db}' does not exist.")
    d = cdbm_engine_ensure_db_layout(db)
    meta = d["base"] / f"{db}.db"
    print(f"{CYAN}{BOLD}Database Structure for '{db}':{RESET}")
    if meta.exists():
        try:
            print(json.dumps(json.loads(meta.read_text(encoding="utf-8")), indent=2, ensure_ascii=False))
        except Exception:
            print(meta.read_text(encoding="utf-8", errors="replace"))
    if metadata_only:
        summaries = [cdbm_engine_table_metrics(db, folder.name) for folder in sorted(d["tables"].iterdir(), key=lambda item: item.name.casefold()) if folder.is_dir() and not folder.is_symlink()]
        print(f"\n{CYAN}{BOLD}Table Metrics ({len(summaries)} table(s)){RESET}")
        _storage_box("TABLE SUMMARY", ["Table", "Records", "Columns", "Index", "Disk Footprint"],
                     [[item["table"], str(item["record_count"]), str(item["column_count"]), item["index_status"], _format_bytes(item["disk_bytes"])] for item in summaries])
        return
    for folder in sorted(p for p in d["tables"].iterdir() if p.is_dir()):
        cols, rows, _ = cdbm_engine_read_table(db, folder.name)
        print(f"\n{CYAN}{BOLD}Table: {folder.name}{RESET}")
        matrix = [cols] + rows
        widths = [max(4, *(len(row[i]) for row in matrix)) for i in range(len(cols))]
        def fmt(row: list[str]) -> str:
            return "│ " + " │ ".join(row[i].ljust(widths[i]) for i in range(len(cols))) + " │"
        print("┌" + "┬".join("─" * (w + 2) for w in widths) + "┐")
        print(fmt(cols))
        print("├" + "┼".join("─" * (w + 2) for w in widths) + "┤")
        if rows:
            for row in rows:
                print(fmt(row))
        else:
            print(fmt([""] * len(cols)))
        print("└" + "┴".join("─" * (w + 2) for w in widths) + "┘")


def _csv_names(values: list[str]) -> list[str]:
    return [piece.strip() for value in values for piece in str(value).split(",") if piece.strip()]


def cdbm_engine_table_create(db: str, names: list[str]) -> None:
    names = _csv_names(names)
    if not names:
        raise ValueError("Usage: create_table <name>")
    d = cdbm_engine_ensure_db_layout(db)
    with cdbm_engine_file_lock(d["base"] / ".mutation.lock"):
        with cdbm_engine_file_lock(d["base"] / ".schema.lock"):
            for name in names:
                folder = d["tables"] / valid_name(name, "table name")
                if folder.exists():
                    cprint(f"Error: Table '{name}' already exists.", RED)
                    continue
                folder.mkdir(parents=True)
                cdbm_engine_atomic_write_text(folder / "columns", "id\n", 0o600)
                (folder / "tables").touch()
                cdbm_engine_atomic_write_text(folder / ".index_enabled", "true\n", 0o600)
                cdbm_engine_atomic_write_text(folder / ".next_id", "1\n", 0o600)
                cprint(f"Table '{name}' created successfully.")


def cdbm_engine_table_drop(db: str, names: list[str]) -> None:
    names = _csv_names(names)
    if not names:
        raise ValueError("Usage: drop_table <name>")
    d = cdbm_engine_ensure_db_layout(db)
    with cdbm_engine_file_lock(d["base"] / ".mutation.lock"):
        with cdbm_engine_file_lock(d["base"] / ".schema.lock"):
            for name in names:
                folder = d["tables"] / valid_name(name, "table name")
                if not folder.is_dir():
                    cprint(f"Error: Table '{name}' does not exist.", RED)
                    continue
                with cdbm_engine_multi_table_lock(db, set(_cdbm_engine_list_table_names(db)), include_related=True):
                    _cdbm_engine_clear_empty_referrers(db, name)
                    shutil.rmtree(folder)
                cprint(f"Table '{name}' dropped successfully.")


def cdbm_engine_table_rename(db: str, args: list[str]) -> None:
    if len(args) != 2:
        raise ValueError("Usage: rename_table <name> <newname>")
    old, new = args
    d = cdbm_engine_ensure_db_layout(db)
    src = d["tables"] / valid_name(old, "table name")
    dst = d["tables"] / valid_name(new, "table name")
    with cdbm_engine_file_lock(d["base"] / ".mutation.lock"):
        with cdbm_engine_file_lock(d["base"] / ".schema.lock"):
            if not src.is_dir(): raise FileNotFoundError(f"Table '{old}' does not exist.")
            if dst.exists(): raise FileExistsError(f"Table '{new}' already exists.")
            if _cdbm_engine_referrers(db, old):
                raise ValueError(f"Cannot rename table '{old}' while foreign-key constraints reference it.")
            with cdbm_engine_multi_table_lock(db, {old}, include_related=True):
                src.rename(dst)
        cprint(f"Table '{old}' renamed to '{new}' successfully.")
def cdbm_engine_column_create(db: str, args: list[str]) -> None:
    values: list[str] = []
    column_type = "plain"
    for item in args[1:]:
        if item.startswith("--type="):
            column_type = item.split("=", 1)[1].strip().lower()
        elif item == "--atomic":
            continue
        else:
            values.append(item)
    if len(args) < 2 or not values:
        raise ValueError("Usage: create_column <table[,table...]> <column[,column...]> [--type=plain|sha256|sha512|hmac] [--atomic]")
    if column_type not in _CDBM_COLUMN_HASH_MODES:
        raise ValueError("Column type must be plain, sha256, sha512, or hmac.")
    tables = _csv_names([args[0]])
    names = _csv_names(values)
    for table in tables:
        folder, _, _ = cdbm_engine_table_paths(db, table)
        with cdbm_engine_edit_table(db, table) as (cols, rows, _):
            types = _cdbm_column_types_unlocked(folder)
            for name in names:
                valid_name(name, "column name")
                if name in cols:
                    cprint(f"Error: Column '{name}' already exists in table '{table}'.", RED)
                    continue
                cols.append(name)
                types[name] = column_type
                for row in rows: row.append("")
                cprint(f"Column '{name}' added to table '{table}' (type: {column_type}).")
            cdbm_engine_atomic_write_json(_cdbm_column_types_path(folder),
                                          {"version": 1, "columns": types}, 0o600)


def cdbm_engine_column_drop(db: str, args: list[str]) -> None:
    if len(args) < 2: raise ValueError("Usage: drop_column <table[,table...]> <column[,column...]> [--atomic]")
    tables = _csv_names([args[0]])
    names = _csv_names(args[1:])
    for table in tables:
        with cdbm_engine_edit_table(db, table) as (cols, rows, _):
            for name in names:
                if name not in cols: raise ValueError(f"Column '{name}' does not exist in table '{table}'.")
                if name == "id": raise ValueError("Cannot drop primary id column.")
                _cdbm_engine_clear_empty_referrers(db, table, name)
                index = cols.index(name)
                cols.pop(index)
                schema = _cdbm_engine_read_schema_constraints(cdbm_engine_table_paths(db, table)[0])
                schema.pop(name, None)
                cdbm_engine_atomic_write_json(cdbm_engine_table_paths(db, table)[0] / ".cdbm_schema.json",
                                              {"version": 1, "columns": schema}, 0o600)
                types = _cdbm_column_types_unlocked(cdbm_engine_table_paths(db, table)[0])
                types.pop(name, None)
                for row in rows:
                    if index < len(row): row.pop(index)
                cdbm_engine_atomic_write_json(_cdbm_column_types_path(cdbm_engine_table_paths(db, table)[0]),
                                              {"version": 1, "columns": types}, 0o600)
                cprint(f"Column '{name}' dropped from table '{table}'.")


def cdbm_engine_column_show(db: str, table: str) -> None:
    for table_name in _csv_names([table]):
        cols, _, _ = cdbm_engine_read_table(db, table_name)
        width = max(15, max((len(c) for c in cols), default=0), len("COLUMNS"))
        print(f"{CYAN}{BOLD}Columns: {table_name}{RESET}")
        print("┌" + "─" * (width + 2) + "┐")
        print("│ " + f"{'COLUMNS':<{width}}" + " │")
        print("├" + "─" * (width + 2) + "┤")
        for col in cols: print("│ " + f"{col:<{width}}" + " │")
        print("└" + "─" * (width + 2) + "┘")


def cdbm_engine_column_rename(db: str, args: list[str]) -> None:
    if len(args) != 3: raise ValueError("Usage: rename_column <table> <column> <newcolumn>")
    table, old, new = args
    valid_name(new, "column name")
    folder, _, _ = cdbm_engine_table_paths(db, table)
    with cdbm_engine_edit_table(db, table) as (cols, rows, _):
        if old not in cols: raise ValueError(f"Column '{old}' does not exist.")
        if new in cols: raise ValueError(f"Column '{new}' already exists.")
        if _cdbm_engine_referrers(db, table, old):
            raise ValueError(f"Cannot rename column '{table}.{old}' while foreign-key constraints reference it.")
        cols[cols.index(old)] = new
        types = _cdbm_column_types_unlocked(folder)
        if old in types:
            types[new] = types.pop(old)
            cdbm_engine_atomic_write_json(_cdbm_column_types_path(folder),
                                          {"version": 1, "columns": types}, 0o600)
        schema = _cdbm_engine_read_schema_constraints(folder)
        if old in schema:
            schema[new] = schema.pop(old)
            cdbm_engine_atomic_write_json(folder / ".cdbm_schema.json", {"version": 1, "columns": schema}, 0o600)
    cprint(f"Column '{old}' renamed to '{new}'.")

def _cdbm_engine_parse_select_options(names: list[str]) -> tuple[list[str], int | None, int, list[tuple[str, str, str]], str | None, bool]:
    tables: list[str] = []
    limit = None
    offset = 0
    conditions: list[tuple[str, str, str]] = []
    order_by = None
    descending = False
    index = 0
    while index < len(names):
        item = names[index]
        if item.startswith("--limit="):
            limit = _parse_page_integer(item.split("=", 1)[1], "limit", None, 100000)
        elif item == "--limit":
            raise ValueError("Use --limit=N.")
        elif item.startswith("--offset="):
            offset = _parse_page_integer(item.split("=", 1)[1], "offset", 0, 10**9) or 0
        elif item == "--offset":
            raise ValueError("Use --offset=N.")
        elif item.startswith("--where=") or item == "--where":
            if item == "--where":
                index += 1
                if index >= len(names): raise ValueError('Use --where="<column><operator><value>".')
                condition = names[index]
            else:
                condition = item.split("=", 1)[1]
            match = re.fullmatch(r"(.+?)(!=|~=|>|<|=)(.*)", condition)
            if not match:
                raise ValueError('Use --where="<column><operator><value>" with =, !=, >, <, or ~=.')
            column, operator_name, value = match.groups()
            if not column.strip(): raise ValueError("The --where column cannot be empty.")
            conditions.append((column.strip(), operator_name, value))
        elif item.startswith("--order-by="):
            order_by = item.split("=", 1)[1]
        elif item == "--order-by":
            index += 1
            if index >= len(names): raise ValueError("Use --order-by=<column>.")
            order_by = names[index]
        elif item == "--desc":
            descending = True
        elif item.startswith("--"):
            raise ValueError(f"Unknown select_from option: {item}")
        else:
            tables.extend(_csv_names([item]))
        index += 1
    return tables, limit, offset, conditions, order_by, descending


def _cdbm_engine_apply_select_filters(cols: list[str], rows: list[list[str]], conditions: list[tuple[str, str, str]],
                          order_by: str | None, descending: bool, db: str | None = None,
                          table: str | None = None) -> list[list[str]]:
    for column, _operator_name, _expected in conditions:
        if column not in cols: raise ValueError(f"Column '{column}' does not exist in the target table.")
    for column, operator_name, expected_value in conditions:
        idx = cols.index(column)
        if db is not None and table is not None:
            folder, _, _ = cdbm_engine_table_paths(db, table)
            mode = _cdbm_column_types_unlocked(folder).get(column, "plain")
            if mode != "plain":
                if operator_name not in {"=", "!="}:
                    raise ValueError(f"Protected column '{column}' supports equality comparisons only.")
                expected_values = _cdbm_column_hash_candidates(db, folder, column, expected_value)
            else:
                expected_values = {expected_value}
        else:
            expected_values = {expected_value}
        if operator_name == "=":
            rows = [row for row in rows if (row[idx] if idx < len(row) else "") in expected_values]
        elif operator_name == "!=":
            rows = [row for row in rows if (row[idx] if idx < len(row) else "") not in expected_values]
        elif operator_name == "~=":
            needle = expected_value.casefold()
            rows = [row for row in rows if needle in (row[idx] if idx < len(row) else "").casefold()]
        else:
            def compare(actual: str) -> bool:
                try:
                    left, right = decimal.Decimal(actual), decimal.Decimal(expected_value)
                except decimal.InvalidOperation:
                    left, right = actual.casefold(), expected_value.casefold()
                return left > right if operator_name == ">" else left < right
            rows = [row for row in rows if compare(row[idx] if idx < len(row) else "")]
    if order_by:
        if order_by not in cols: raise ValueError(f"Column '{order_by}' does not exist in the target table.")
        idx = cols.index(order_by)
        values = [(row[idx] if idx < len(row) else "") for row in rows]
        nonempty = [value for value in values if value != ""]
        numeric = bool(nonempty)
        parsed: dict[str, decimal.Decimal] = {}
        if numeric:
            for value in nonempty:
                try: parsed[value] = decimal.Decimal(value)
                except decimal.InvalidOperation:
                    numeric = False
                    break
        if numeric:
            rows = sorted(rows, key=lambda row: (row[idx] == "" if idx < len(row) else True,
                                                decimal.Decimal(0) if idx >= len(row) or row[idx] == "" else parsed[row[idx]]),
                          reverse=False)
            if descending:
                nonempty_rows = [row for row in rows if idx < len(row) and row[idx] != ""]
                empty_rows = [row for row in rows if idx >= len(row) or row[idx] == ""]
                nonempty_rows.reverse()
                rows = nonempty_rows + empty_rows
        else:
            rows = sorted(rows, key=lambda row: (row[idx] if idx < len(row) else "").casefold(), reverse=descending)
    return rows

def cdbm_engine_select_tables(db: str, names: list[str]) -> None:
    filtered, limit, offset, conditions, order_by, descending = _cdbm_engine_parse_select_options(names)
    if not filtered:
        raise ValueError('Usage: select_from <table[,table...]> [--where="<column>=<value>"] [--order-by=<column>] [--desc] [--limit=N] [--offset=N]')
    for name in filtered:
        cols, rows, _ = cdbm_engine_read_table(db, name)
        total = len(rows)
        rows = _cdbm_engine_apply_select_filters(cols, rows, conditions, order_by, descending, db, name)
        matched = len(rows)
        page = rows[offset:offset + limit] if limit is not None else rows[offset:]
        sort_text = f", order by {order_by}{' DESC' if descending else ' ASC'}" if order_by else ""
        print(f"{CYAN}{BOLD}Table: {name} ({len(page)} of {matched} matching record(s), {total} total, offset {offset}{sort_text}){RESET}")
        for row in page:
            print("  " + json.dumps(dict(zip(cols, row)), ensure_ascii=False))


def cdbm_engine_update_rows(db: str, args: list[str]) -> None:
    if len(args) != 4: raise ValueError('Usage: update <table> <column> "<value>" "<newvalue>"')
    table, col, old, new = args
    old = clean_cell_value(old)
    new = clean_cell_value(new)
    folder, _, _ = cdbm_engine_table_paths(db, table)
    old_values = _cdbm_column_hash_candidates(db, folder, col, old)
    new = _cdbm_hash_new_input_value(db, folder, col, new)
    with cdbm_engine_edit_table(db, table) as (cols, rows, _):
        if col not in cols: raise ValueError(f"Column '{col}' does not exist.")
        idx = cols.index(col)
        count = 0
        for row in rows:
            if row[idx] in old_values:
                row[idx] = new
                count += 1
    cprint(f"Updated {count} record(s).")

def cdbm_engine_delete_rows(db: str, args: list[str]) -> None:
    if len(args) != 1: raise ValueError("Usage: delete_from <table>")
    table = args[0]
    with cdbm_engine_edit_table(db, table) as (cols, rows, _):
        count = len(rows)
        rows.clear()
    cprint(f"All {count} record(s) deleted from table '{table}'.")

def cdbm_engine_delete_record_rows(db: str, args: list[str]) -> None:
    if len(args) < 2: raise ValueError("Usage: delete_record <table> <column> <value> OR delete_record <table> <record>")
    table = args[0]
    with cdbm_engine_edit_table(db, table) as (cols, rows, _):
        if len(args) >= 3 and args[1] in cols:
            col, target = args[1], " ".join(args[2:])
            idx = cols.index(col)
            targets = _cdbm_column_hash_candidates(db, cdbm_engine_table_paths(db, table)[0], col, target)
            remaining = [row for row in rows if row[idx] not in targets]
            removed = len(rows) - len(remaining)
            if not removed: raise FileNotFoundError(f"Record not found in column '{col}'.")
        else:
            target = " ".join(args[1:])
            remaining = [row for row in rows if " ".join(row) != target and json.dumps(row, ensure_ascii=False) != target]
            removed = len(rows) - len(remaining)
            if not removed: raise FileNotFoundError(f"Record '{target}' not found.")
        rows[:] = remaining
    cprint(f"{removed} record(s) deleted from table '{table}'.")

def api_permissions_command(db: str, args: list[str]) -> None:
    d = cdbm_engine_ensure_db_layout(db)
    path = d["api"] / "public" / "permissions.cfg"
    defaults = {"show_tables": "false", "dump_db": "false", "select_from": "false", "insert_into": "false",
                "create_table": "false", "drop_table": "false", "delete_from": "false", "delete_record": "false",
                "create_column": "false", "drop_column": "false", "show_columns": "false", "rename_column": "false",
                "column_constraints": "false", "update": "false", "rename_table": "false", "show_columns": "false", "search": "false", "index": "false",
                "import": "false", "export": "false", "backup": "false", "backups": "false", "backup_restore": "false",
                "backup_delete": "false", "backup_schedule": "false", "backup_configs": "false", "api_status": "false",
                "api_start": "false", "api_stop": "false", "api_delete": "false", "api_setup": "false", "api_edit": "false",
                "api_permissions": "false", "api_key": "false", "webhook_setup": "false",
                "webhook_status": "false", "webhook_start": "false", "webhook_stop": "false", "webhook_delete": "false",
                "webhook_configs": "false", "webhook_test": "false", "webhook_edit": "false", "webhook_events": "false",
                "webhook_secret": "false", "system_process": "false", "describe": "false", "webhook_list": "false",
                "create_dir": "false", "drop_dir": "false", "move_dir": "false", "rename_dir": "false",
                "show_dir": "false", "config_dir": "false", "create_file": "false", "drop_file": "false",
                "move_file": "false", "rename_file": "false", "show_files": "false", "edit_file": "false",
                "config_files": "false", "server_list": "false", "server_status": "false", "server_setup": "false",
                "server_edit": "false", "server_delete": "false", "server_configs": "false", "server_secret": "false",
                "server_cli": "false", "server_logs": "false"}
    current = defaults.copy(); current.update(read_kv(path))
    if not args:
        print(f"{CYAN}{BOLD}Public API Permissions for '{db}':{RESET}")
        for key, val in current.items(): print(f"  - {CYAN}{key}{RESET}: {YELLOW}{val}{RESET}")
        return
    if len(args) != 2: raise ValueError("Usage: api_permissions <permission> <true|false>")
    name, value = args
    if name not in defaults: raise ValueError(f"Permission '{name}' does not exist.")
    current[name] = parse_bool(value)
    write_kv(path, current, 0o600)
    cprint(f"Permission '{name}' updated successfully to '{value}'.")


_ADDON_READ_COMMANDS = {"describe", "dump_db", "show_tables", "show_columns", "select_from", "search"}
_ADDON_WRITE_COMMANDS = {"insert_into", "update", "delete_from", "delete_record", "create_table", "drop_table",
                        "rename_table", "create_column", "drop_column", "rename_column"}


def _addon_id(value: str) -> str:
    value = str(value).strip()
    if not re.fullmatch(r"[a-z][a-z0-9]*(?:-[a-z0-9]+)*", value):
        raise ValueError("Addon names must use lowercase letters, numbers, and single hyphens, and start with a letter.")
    return value


def _ensure_addon_root() -> None:
    if ADDON_ROOT.is_symlink():
        raise RuntimeError("The addon directory must not be a symbolic link.")
    ADDON_ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(ADDON_ROOT, 0o700)


def _addon_dir(addon_id: str) -> pathlib.Path:
    return ADDON_ROOT / _addon_id(addon_id)


def _addon_package_path(addon_id: str) -> pathlib.Path:
    return _addon_dir(addon_id) / f"{_addon_id(addon_id)}.cdbm-addon"


def _addon_worker_pid_path(addon_id: str) -> pathlib.Path:
    return _addon_dir(addon_id) / "worker.pid"


def _addon_registry_read() -> dict[str, Any]:
    _ensure_addon_root()
    if ADDON_REGISTRY.is_symlink():
        raise RuntimeError("The addon registry must not be a symbolic link.")
    if not ADDON_REGISTRY.exists():
        return {"format": CDBM_ADDON_FORMAT, "format_version": 1, "addons": {}}
    try:
        data = json.loads(ADDON_REGISTRY.read_text(encoding="utf-8"))
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise RuntimeError(f"The addon registry is unreadable: {exc}") from exc
    if not isinstance(data, dict) or not isinstance(data.get("addons"), dict):
        raise RuntimeError("The addon registry has an invalid structure.")
    return data


def _addon_registry_write(registry: dict[str, Any]) -> None:
    _ensure_addon_root()
    cdbm_engine_atomic_write_json(ADDON_REGISTRY, registry, 0o600)
    os.chmod(ADDON_REGISTRY, 0o600)


def _addon_semver(value: Any, field: str) -> tuple[int, int, int]:
    if not isinstance(value, str) or not re.fullmatch(r"(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)\.(?:0|[1-9][0-9]*)", value):
        raise ValueError(f"Addon field '{field}' must be a semantic version in MAJOR.MINOR.PATCH form.")
    return tuple(int(part) for part in value.split("."))


def _addon_canonical_bytes(core: dict[str, Any]) -> bytes:
    return json.dumps(core, sort_keys=True, ensure_ascii=False, separators=(",", ":")).encode("utf-8")


def _addon_validate_package(raw: bytes) -> tuple[dict[str, Any], str]:
    if not isinstance(raw, (bytes, bytearray)) or not raw or len(raw) > _ADDON_MAX_PACKAGE_BYTES:
        raise ValueError("Addon package is empty or exceeds the 2 MiB package limit.")
    try:
        package = json.loads(bytes(raw).decode("utf-8", errors="strict"))
    except (UnicodeError, json.JSONDecodeError) as exc:
        raise ValueError(f"Addon package must be valid UTF-8 JSON: {exc}") from exc
    if not isinstance(package, dict):
        raise ValueError("Addon package root must be a JSON object.")
    required = {"format", "format_version", "addon_id", "name", "version", "min_cdbm_version",
                "description", "permissions", "entrypoint", "payload_b64", "checksum_sha256"}
    allowed = required | {"runtime"}
    missing = required - set(package)
    unknown = set(package) - allowed
    if missing:
        raise ValueError("Addon package is missing required fields: " + ", ".join(sorted(missing)))
    if unknown:
        raise ValueError("Addon package contains unsupported fields: " + ", ".join(sorted(unknown)))
    if package.get("format") != CDBM_ADDON_FORMAT or type(package.get("format_version")) is not int or package["format_version"] != CDBM_ADDON_FORMAT_VERSION:
        raise ValueError("Unsupported addon package format or format_version.")
    runtime = package.get("runtime", "python-legacy-v1")
    if runtime not in {"python-legacy-v1", "cdbm-native-v1"}:
        raise ValueError(f"Unsupported addon runtime identifier: {runtime!r}.")
    addon_id = _addon_id(package.get("addon_id", ""))
    if not isinstance(package.get("name"), str) or not package["name"].strip() or len(package["name"]) > 120:
        raise ValueError("Addon field 'name' must be a non-empty string of at most 120 characters.")
    if not isinstance(package.get("description"), str) or len(package["description"]) > 500:
        raise ValueError("Addon field 'description' must be a string of at most 500 characters.")
    version = _addon_semver(package.get("version"), "version")
    minimum = _addon_semver(package.get("min_cdbm_version"), "min_cdbm_version")
    current = _addon_semver(APP_VERSION, "APP_VERSION")
    permissions = package.get("permissions")
    if not isinstance(permissions, list) or any(not isinstance(item, str) for item in permissions):
        raise ValueError("Addon field 'permissions' must be an array of permission strings.")
    if len(permissions) != len(set(permissions)):
        raise ValueError("Addon permissions must not contain duplicates.")
    unknown_permissions = set(permissions) - CDBM_ADDON_PERMISSIONS - CDBM_ADDON_LEGACY_PERMISSIONS
    if unknown_permissions:
        raise ValueError("Addon declares unsupported permissions: " + ", ".join(sorted(unknown_permissions)))
    expanded_permissions = _addon_expand_permissions(permissions)
    if not (expanded_permissions & {"webhook.transform", "bot.worker", "addon.cli"}):
        raise ValueError("Addon must declare at least one runtime capability: webhook.transform, bot.worker, or addon.cli.")
    permissions = sorted(expanded_permissions)
    if runtime == "python-legacy-v1" and "addon.cli" in permissions:
        raise ValueError("The addon.cli permission requires the cdbm-native-v1 runtime.")
    entrypoint = package.get("entrypoint")
    if not isinstance(entrypoint, str) or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", entrypoint):
        raise ValueError("Addon field 'entrypoint' must be a valid function identifier.")
    payload_b64 = package.get("payload_b64")
    if not isinstance(payload_b64, str) or len(payload_b64) > ((_ADDON_MAX_PAYLOAD_BYTES + 2) // 3) * 4 + 8:
        raise ValueError("Addon field 'payload_b64' is invalid or too large.")
    try:
        payload_bytes = base64.b64decode(payload_b64.encode("ascii"), validate=True)
        source = payload_bytes.decode("utf-8", errors="strict")
    except (UnicodeError, ValueError, base64.binascii.Error) as exc:
        raise ValueError("Addon payload_b64 must contain strict Base64-encoded UTF-8 source code.") from exc
    if not payload_bytes or len(payload_bytes) > _ADDON_MAX_PAYLOAD_BYTES:
        raise ValueError("Addon payload is empty or exceeds the 1 MiB source limit.")
    if runtime == "cdbm-native-v1":
        try:
            program = _NativeParser(source).parse()
        except Exception as exc:
            raise ValueError(f"Native addon language validation failed: {exc}") from exc
        if entrypoint not in program["functions"]:
            raise ValueError(f"Native addon entrypoint '{entrypoint}' is not declared as a function.")
        entrypoint_params = program["functions"][entrypoint]["params"]
        if (len(entrypoint_params) != 2 or [item[0] for item in entrypoint_params] != ["context", "payload"]
                or entrypoint_params[0][1] is not None or entrypoint_params[1][1] not in {"null", "None"}):
            raise ValueError(f"Native addon entrypoint '{entrypoint}' must use the signature fn {entrypoint}(context, payload = null) {{ ... }}.")
    else:
        try:
            tree = ast.parse(source, filename=f"{addon_id}.py", mode="exec")
        except SyntaxError as exc:
            raise ValueError(f"Addon Python syntax validation failed at line {exc.lineno}: {exc.msg}") from exc
        functions = [node for node in tree.body if isinstance(node, ast.FunctionDef) and node.name == entrypoint]
        if len(functions) != 1:
            raise ValueError(f"Addon entrypoint '{entrypoint}' must be defined exactly once as a top-level function.")
        fn = functions[0]
        if len(fn.args.args) != 2 or [arg.arg for arg in fn.args.args] != ["context", "payload"] or len(fn.args.defaults) != 1 or not isinstance(fn.args.defaults[0], ast.Constant) or fn.args.defaults[0].value is not None:
            raise ValueError(f"Addon entrypoint '{entrypoint}' must use the signature def {entrypoint}(context, payload=None):.")
    core = {key: value for key, value in package.items() if key != "checksum_sha256"}
    expected = hashlib.sha256(_addon_canonical_bytes(core)).hexdigest()
    supplied = package.get("checksum_sha256")
    if not isinstance(supplied, str) or not re.fullmatch(r"[0-9a-f]{64}", supplied) or not hmac.compare_digest(expected, supplied):
        raise ValueError("Addon SHA-256 checksum verification failed.")
    normalized = dict(package)
    normalized["addon_id"] = addon_id
    normalized["runtime"] = runtime
    normalized["permissions"] = list(permissions)
    normalized["version_tuple"] = version
    normalized["minimum_tuple"] = minimum
    return normalized, source


def _addon_package_metadata(package: dict[str, Any]) -> dict[str, Any]:
    return {key: package[key] for key in ("addon_id", "name", "version", "min_cdbm_version", "description", "permissions", "entrypoint", "runtime", "checksum_sha256")}


def _addon_read_package(path: pathlib.Path) -> tuple[dict[str, Any], str]:
    if path.is_symlink() or not path.is_file():
        raise ValueError("Addon package must be a regular, non-symlink file.")
    try:
        size = path.stat().st_size
        if size > _ADDON_MAX_PACKAGE_BYTES:
            raise ValueError("Addon package exceeds the 2 MiB package limit.")
        return _addon_validate_package(path.read_bytes())
    except OSError as exc:
        raise ValueError(f"Unable to read addon package: {exc}") from exc


def _addon_audit(event: str, data: dict[str, Any] | None = None, database: str | None = None) -> None:
    if event not in WEBHOOK_EVENT_CATALOG:
        return
    targets: list[str] = []
    if database and database != "none":
        with contextlib.suppress(Exception):
            target = valid_name(database, "database name")
            if (DB_ROOT / target / f"{target}.db").is_file(): targets = [target]
    if not targets and DB_ROOT.is_dir() and not DB_ROOT.is_symlink():
        for path in DB_ROOT.iterdir():
            if path.is_dir() and not path.is_symlink() and (path / f"{path.name}.db").is_file():
                with contextlib.suppress(Exception):
                    targets.append(valid_name(path.name, "database name"))
    for target in targets:
        with contextlib.suppress(Exception):
            emit_webhook_event(target, event, data or {})


def _addon_integrity(path: pathlib.Path, expected_id: str | None = None) -> tuple[dict[str, Any], str]:
    package, source = _addon_read_package(path)
    if expected_id and package["addon_id"] != expected_id:
        raise ValueError("Addon package identifier does not match the requested addon name.")
    return package, source


def _addon_install_bytes(raw: bytes, source_label: str, database: str | None = None,
                         discovered_source: pathlib.Path | None = None) -> str:
    package, _source = _addon_validate_package(raw)
    if package["minimum_tuple"] > _addon_semver(APP_VERSION, "APP_VERSION"):
        raise ValueError(f"Addon requires Custom DB Manager {package['min_cdbm_version']} or later; current engine is {APP_VERSION}.")
    addon_id = package["addon_id"]
    registry = _addon_registry_read()
    entries = registry["addons"]
    existing = entries.get(addon_id, {}) if isinstance(entries.get(addon_id, {}), dict) else {}
    old_version = existing.get("version")
    if old_version:
        old_tuple = _addon_semver(old_version, "installed version")
        if package["version_tuple"] < old_tuple:
            raise ValueError(f"Refusing to downgrade addon '{addon_id}' from {old_version} to {package['version']}.")
        if package["version_tuple"] == old_tuple and existing.get("checksum_sha256") != package["checksum_sha256"]:
            raise ValueError(f"Addon '{addon_id}' already has version {old_version} with a different checksum; use a new semantic version.")
        if package["version_tuple"] == old_tuple and existing.get("checksum_sha256") == package["checksum_sha256"]:
            return addon_id
    state_dir = _addon_dir(addon_id)
    if state_dir.is_symlink():
        raise RuntimeError(f"Addon state directory is a symbolic link: {state_dir}")
    state_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
    os.chmod(state_dir, 0o700)
    worker_was_active = process_alive(_addon_worker_pid_path(addon_id))
    if worker_was_active:
        stop_pid_file(_addon_worker_pid_path(addon_id))
    package_path = _addon_package_path(addon_id)
    package_document = json.loads(raw.decode("utf-8", errors="strict"))
    cdbm_engine_atomic_write_text(package_path, json.dumps(package_document, ensure_ascii=False, indent=2) + "\n", 0o600)
    os.chmod(package_path, 0o600)
    preserved_enabled = bool(existing.get("enabled", False))
    entry = {
        **_addon_package_metadata(package),
        "enabled": preserved_enabled,
        "installed_at": existing.get("installed_at") or dt.datetime.now(dt.timezone.utc).isoformat(),
        "updated_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "source": source_label,
        "package_path": str(package_path.relative_to(ADDON_ROOT)),
    }
    if discovered_source:
        try: entry["discovered_source"] = str(discovered_source.resolve().relative_to(ADDON_ROOT.resolve()))
        except ValueError: pass
    elif existing.get("discovered_source"):
        entry["discovered_source"] = existing["discovered_source"]
    entries[addon_id] = entry
    _addon_registry_write(registry)
    if worker_was_active and preserved_enabled and "bot.worker" in package["permissions"]:
        with contextlib.suppress(Exception): addon_start(addon_id, database=database, emit_event=False, require_consent=True)
    _addon_audit("addon.installed", {"addon_id": addon_id, "version": package["version"], "source": source_label}, database)
    return addon_id


def _addon_fetch_https(url: str, max_bytes: int = _ADDON_MAX_PACKAGE_BYTES) -> bytes:
    parsed = urllib.parse.urlsplit(url)
    if parsed.scheme != "https" or not parsed.hostname or parsed.username or parsed.password:
        raise ValueError("Addon URLs must use HTTPS and must not contain embedded credentials.")
    request = urllib.request.Request(url, headers={"Accept": "application/vnd.github+json, application/json", "User-Agent": f"CustomDB-Manager/{APP_VERSION}"})
    context = ssl.create_default_context()
    with urllib.request.urlopen(request, timeout=30, context=context) as response:
        final = urllib.parse.urlsplit(response.geturl())
        if final.scheme != "https":
            raise ValueError("Addon downloads must not redirect to non-HTTPS URLs.")
        data = response.read(max_bytes + 1)
    if len(data) > max_bytes:
        raise ValueError("Remote addon response exceeds the configured size limit.")
    return data


def addon_install(source: str, database: str | None = None) -> None:
    source = str(source).strip()
    if not source:
        raise ValueError("Usage: addon_install <name|path|url>")
    if source.startswith("https://"):
        raw = _addon_fetch_https(source)
        addon_id = _addon_install_bytes(raw, f"https:{urllib.parse.urlsplit(source).hostname}", database)
    elif "/" not in source and "\\" not in source and not source.endswith(".cdbm-addon"):
        short_name = _addon_id(source)
        url = f"{CDBM_ADDON_RAW_ROOT}/{short_name}/{short_name}.cdbm-addon"
        raw = _addon_fetch_https(url)
        addon_id = _addon_install_bytes(raw, "official-github-catalog", database)
        if addon_id != short_name:
            raise ValueError("The official package identifier does not match the requested addon name.")
    else:
        path = pathlib.Path(source).expanduser()
        if not path.is_absolute(): path = pathlib.Path.cwd() / path
        raw = path.read_bytes()
        addon_id = _addon_install_bytes(raw, "local-file", database)
    cprint(f"Addon '{addon_id}' installed successfully. It remains disabled until 'addon_enable {addon_id}' is run.")


def addon_discover() -> None:
    _ensure_addon_root()
    registry = _addon_registry_read()
    entries = registry["addons"]
    candidates: list[pathlib.Path] = []
    for current, dirs_list, files in os.walk(ADDON_ROOT, followlinks=False):
        current_path = pathlib.Path(current)
        dirs_list[:] = [name for name in dirs_list if not (current_path / name).is_symlink()
                         and name not in {"__pycache__", "addon-backup"}]
        for name in files:
            path = current_path / name
            if name.endswith(".cdbm-addon") and not path.is_symlink(): candidates.append(path)
    candidates.sort(key=lambda path: (len(path.relative_to(ADDON_ROOT).parts), str(path).casefold()))
    seen: set[str] = set()
    for source_path in candidates:
        try:
            package, _source = _addon_read_package(source_path)
            addon_id = package["addon_id"]
            if addon_id in seen: continue
            seen.add(addon_id)
            if source_path.resolve() == _addon_package_path(addon_id).resolve():
                registry = _addon_registry_read()
                existing = registry["addons"].get(addon_id)
                if existing and existing.get("checksum_sha256") == package["checksum_sha256"]:
                    continue
                if existing and _addon_semver(existing.get("version", "0.0.0"), "installed version") >= package["version_tuple"]:
                    continue
                _addon_install_bytes(source_path.read_bytes(), "drop-in", discovered_source=source_path)
            else:
                registry = _addon_registry_read()
                existing = registry["addons"].get(addon_id)
                if existing and _addon_semver(existing.get("version", "0.0.0"), "installed version") >= package["version_tuple"]:
                    continue
                _addon_install_bytes(source_path.read_bytes(), "drop-in", discovered_source=source_path)
        except Exception as exc:
            with contextlib.suppress(Exception):
                log_path = ADDON_ROOT / "discovery.log"
                fd = os.open(log_path, os.O_CREAT | os.O_APPEND | os.O_WRONLY, 0o600)
                try: os.write(fd, (f"{dt.datetime.now(dt.timezone.utc).isoformat()} {source_path.name}: {exc}\n").encode("utf-8", errors="replace"))
                finally: os.close(fd)


def _addon_state_entry(addon_id: str) -> dict[str, Any]:
    addon_id = _addon_id(addon_id)
    registry = _addon_registry_read()
    entry = registry["addons"].get(addon_id)
    if not isinstance(entry, dict):
        raise FileNotFoundError(f"Addon '{addon_id}' is not registered. Use 'addon_install' or drop a .cdbm-addon package into db_manage/addons/.")
    return entry


def addon_list(args: list[str]) -> None:
    available = "--available" in args
    as_json = "--json" in args
    unknown = [item for item in args if item not in {"--available", "--json"}]
    if unknown: raise ValueError("Usage: addon_list [--available] [--json]")
    registry = _addon_registry_read()
    installed = []
    for addon_id, entry in sorted(registry["addons"].items()):
        worker = process_alive(_addon_worker_pid_path(addon_id))
        installed.append({"addon_id": addon_id, "name": entry.get("name", addon_id), "version": entry.get("version", ""),
                          "enabled": bool(entry.get("enabled", False)), "status": "enabled" if entry.get("enabled") else "disabled",
                          "permissions": entry.get("permissions", []), "worker_state": "running" if worker else "stopped",
                          "min_cdbm_version": entry.get("min_cdbm_version", ""), "runtime": entry.get("runtime", "python-legacy-v1"),
                          "checksum_sha256": entry.get("checksum_sha256", "")})
    result: dict[str, Any] = {"status": "success", "engine_version": APP_VERSION, "installed": installed}
    if available:
        try:
            result["available"] = _addon_catalog_available(registry)
        except Exception as exc:
            result["available"] = []
            result["catalog_error"] = str(exc)
    if as_json:
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return
    print(f"{BOLD}{CYAN}Installed Addons{RESET}")
    if not installed: print("  (No addons registered)")
    for item in installed:
        perms = ", ".join(item["permissions"]) or "none"
        print(f"  - {item['addon_id']} ({item['version']}) — {item['status']}; worker: {item['worker_state']}; permissions: {perms}")
    if available:
        print(f"\n{BOLD}{CYAN}Official GitHub Addon Catalog{RESET}")
        for item in result.get("available", []):
            compatible = "compatible" if item.get("compatible") else "incompatible"
            update = "; update available" if item.get("update_available") else ""
            print(f"  - {item['addon_id']} ({item['version']}) — {compatible}{update}")
        if result.get("catalog_error"):
            print(f"  Catalog unavailable: {result['catalog_error']}")


def _github_contents_json(url: str) -> Any:
    data = _addon_fetch_https(url, max_bytes=8 * 1024 * 1024)
    try: return json.loads(data.decode("utf-8"))
    except (UnicodeError, json.JSONDecodeError) as exc: raise ValueError(f"Invalid GitHub Contents API response: {exc}") from exc


def _addon_catalog_available(registry: dict[str, Any]) -> list[dict[str, Any]]:
    root_items = _github_contents_json(CDBM_ADDON_CATALOG_API)
    if not isinstance(root_items, list):
        raise ValueError("GitHub addon catalog root did not return a directory listing.")
    current_version = _addon_semver(APP_VERSION, "APP_VERSION")
    result: list[dict[str, Any]] = []
    for directory in root_items:
        if not isinstance(directory, dict) or directory.get("type") != "dir" or directory.get("name") == "addon-backup":
            continue
        try:
            addon_id = _addon_id(directory.get("name", ""))
        except ValueError:
            continue
        listing_url = directory.get("url")
        if not isinstance(listing_url, str) or not listing_url.startswith("https://api.github.com/"):
            continue
        listing = _github_contents_json(listing_url)
        if not isinstance(listing, list):
            continue
        manifest_item = next((item for item in listing if isinstance(item, dict)
                              and item.get("name") == "catalog.json" and item.get("type") == "file"), None)
        package_item = next((item for item in listing if isinstance(item, dict)
                             and item.get("name") == f"{addon_id}.cdbm-addon" and item.get("type") == "file"), None)
        if not manifest_item or not package_item:
            continue
        content_url = manifest_item.get("url")
        if not isinstance(content_url, str) or not content_url.startswith("https://api.github.com/"):
            continue
        response = _github_contents_json(content_url)
        if not isinstance(response, dict) or response.get("encoding") != "base64" or not isinstance(response.get("content"), str):
            raise ValueError(f"GitHub did not return inline catalog metadata for '{addon_id}'.")
        try:
            manifest_raw = base64.b64decode(response["content"], validate=False)
            manifest = json.loads(manifest_raw.decode("utf-8", errors="strict"))
        except (ValueError, UnicodeError, json.JSONDecodeError) as exc:
            raise ValueError(f"Catalog metadata for '{addon_id}' is not valid UTF-8 JSON.") from exc
        if not isinstance(manifest, dict):
            raise ValueError(f"Catalog metadata for '{addon_id}' must be a JSON object.")
        required = {"format", "format_version", "addon_id", "name", "version", "min_cdbm_version",
                    "description", "permissions", "checksum_sha256", "package_file"}
        allowed = required | {"runtime"}
        if not required.issubset(manifest) or set(manifest) - allowed:
            raise ValueError(f"Catalog metadata for '{addon_id}' has missing or unsupported fields.")
        runtime = manifest.get("runtime", "python-legacy-v1")
        if runtime not in {"python-legacy-v1", "cdbm-native-v1"}:
            raise ValueError(f"Catalog metadata for '{addon_id}' declares an unsupported runtime.")
        if manifest["format"] != "custom-db-manager-addon-catalog" or type(manifest["format_version"]) is not int or manifest["format_version"] != 1:
            raise ValueError(f"Catalog metadata for '{addon_id}' has an unsupported format.")
        if manifest["addon_id"] != addon_id or manifest["package_file"] != f"{addon_id}.cdbm-addon":
            raise ValueError(f"Catalog metadata for '{addon_id}' contains a mismatched package identity.")
        version = _addon_semver(manifest["version"], "catalog version")
        minimum = _addon_semver(manifest["min_cdbm_version"], "catalog min_cdbm_version")
        permissions = manifest["permissions"]
        if (not isinstance(permissions, list) or any(not isinstance(item, str) for item in permissions)
                or len(permissions) != len(set(permissions))
                or set(permissions) - CDBM_ADDON_PERMISSIONS - CDBM_ADDON_LEGACY_PERMISSIONS):
            raise ValueError(f"Catalog metadata for '{addon_id}' declares invalid permissions.")
        permissions = sorted(_addon_expand_permissions(permissions))
        if not re.fullmatch(r"[0-9a-f]{64}", str(manifest["checksum_sha256"])):
            raise ValueError(f"Catalog metadata for '{addon_id}' has an invalid SHA-256 checksum.")
        if not isinstance(manifest["name"], str) or not manifest["name"].strip() or not isinstance(manifest["description"], str):
            raise ValueError(f"Catalog metadata for '{addon_id}' has invalid descriptive fields.")
        local = registry["addons"].get(addon_id, {})
        local_version = local.get("version", "") if isinstance(local, dict) else ""
        update_available = False
        if local_version:
            update_available = _addon_semver(local_version, "installed version") < version
        result.append({"addon_id": addon_id, "name": manifest["name"], "version": manifest["version"],
                       "min_cdbm_version": manifest["min_cdbm_version"], "description": manifest["description"],
                       "permissions": permissions, "runtime": runtime, "checksum_sha256": manifest["checksum_sha256"],
                       "compatible": minimum <= current_version, "installed_version": local_version,
                       "update_available": update_available, "installed": bool(local_version)})
    return result


def addon_status(addon_id: str, as_json: bool = False) -> dict[str, Any]:
    addon_id = _addon_id(addon_id)
    entry = _addon_state_entry(addon_id)
    path = ADDON_ROOT / str(entry.get("package_path", f"{addon_id}/{addon_id}.cdbm-addon"))
    integrity = "verified"
    integrity_error = ""
    try:
        package, _source = _addon_integrity(path, addon_id)
        if package["checksum_sha256"] != entry.get("checksum_sha256"):
            raise ValueError("Registry checksum does not match the package checksum.")
    except Exception as exc:
        integrity = "failed"
        integrity_error = str(exc)
    config_path = _addon_dir(addon_id) / "config.json"
    config = _read_json_object(config_path) if config_path.is_file() else {}
    worker_path = _addon_worker_pid_path(addon_id)
    worker_running = process_alive(worker_path)
    status = {"addon_id": addon_id, "name": entry.get("name"), "version": entry.get("version"),
              "min_cdbm_version": entry.get("min_cdbm_version"), "description": entry.get("description"),
              "status": "enabled" if entry.get("enabled") else "disabled", "permissions": entry.get("permissions", []),
              "entrypoint": entry.get("entrypoint"), "runtime": entry.get("runtime", "python-legacy-v1"),
              "checksum_sha256": entry.get("checksum_sha256"),
              "integrity": integrity, "integrity_error": integrity_error,
              "worker_state": "running" if worker_running else "stopped", "worker_pid": pid_value(worker_path) if worker_running else None,
              "configuration": config, "source": entry.get("source"), "installed_at": entry.get("installed_at"), "updated_at": entry.get("updated_at")}
    if as_json:
        print(json.dumps({"status": "success", **status}, ensure_ascii=False, indent=2))
    else:
        print(f"{BOLD}{CYAN}Addon: {addon_id}{RESET}")
        for key, value in status.items(): print(f"  {key}: {json.dumps(value, ensure_ascii=False) if isinstance(value, (dict, list)) else value}")
    return status


def addon_inspect_command(source: str) -> None:
    path = pathlib.Path(source).expanduser()
    if not path.is_file() or path.is_symlink(): raise FileNotFoundError(f"Addon package is not a regular file: {path}")
    package, native_source = _addon_read_package(path)
    report = {"status": "valid", "file": str(path), "addon_id": package["addon_id"],
              "name": package.get("name"), "version": package.get("version"),
              "min_cdbm_version": package.get("min_cdbm_version"), "runtime": package.get("runtime"),
              "permissions": package.get("permissions", []), "checksum_sha256": package.get("checksum_sha256"),
              "native_source": native_source}
    print(json.dumps(report, ensure_ascii=False, indent=2))


def addon_reload_command(addon_id: str, database: str | None = None) -> None:
    addon_id = _addon_id(addon_id)
    entry = _addon_state_entry(addon_id)
    path = ADDON_ROOT / str(entry.get("package_path", f"{addon_id}/{addon_id}.cdbm-addon"))
    if not path.is_file() or path.is_symlink(): raise FileNotFoundError(f"Installed addon package is missing: {path}")
    raw = path.read_bytes()
    package, _source = _addon_validate_package(raw)
    if package["checksum_sha256"] != entry.get("checksum_sha256"):
        raise ValueError("Addon package checksum differs from its registry entry; reload was refused.")
    was_running = process_alive(_addon_worker_pid_path(addon_id))
    enabled = bool(entry.get("enabled", False))
    if was_running: stop_pid_file(_addon_worker_pid_path(addon_id))
    if was_running and enabled and "bot.worker" in package["permissions"]:
        addon_start(addon_id, database=database, emit_event=True, require_consent=True)
    cprint(f"Addon '{addon_id}' reloaded; worker {'restarted' if was_running else 'left stopped'}.")


def _addon_set_enabled(addon_id: str, enabled: bool, database: str | None = None) -> None:
    addon_id = _addon_id(addon_id)
    registry = _addon_registry_read()
    entry = registry["addons"].get(addon_id)
    if not isinstance(entry, dict): raise FileNotFoundError(f"Addon '{addon_id}' is not registered.")
    if enabled:
        path = ADDON_ROOT / str(entry.get("package_path", f"{addon_id}/{addon_id}.cdbm-addon"))
        package, _source = _addon_integrity(path, addon_id)
        if package["checksum_sha256"] != entry.get("checksum_sha256"):
            raise ValueError("Addon integrity does not match the registry; reinstall the addon before enabling it.")
    if not enabled:
        stop_pid_file(_addon_worker_pid_path(addon_id))
    entry["enabled"] = enabled
    entry["updated_at"] = dt.datetime.now(dt.timezone.utc).isoformat()
    _addon_registry_write(registry)
    _addon_audit("addon.enabled" if enabled else "addon.disabled", {"addon_id": addon_id}, database)
    cprint(f"Addon '{addon_id}' {'enabled' if enabled else 'disabled'} successfully.")


def _addon_master_key() -> pathlib.Path:
    _ensure_addon_root()
    path = ADDON_ROOT / ".addon_secrets_master.key"
    if path.is_symlink(): raise RuntimeError("Addon secret master key must not be a symbolic link.")
    if not path.exists():
        payload = base64.urlsafe_b64encode(os.urandom(48)) + b"\n"
        try:
            fd = os.open(path, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)
        except FileExistsError:
            pass
        else:
            with os.fdopen(fd, "wb") as stream:
                stream.write(payload); stream.flush(); os.fsync(stream.fileno())
    if not path.is_file() or not path.read_bytes().strip(): raise RuntimeError("Addon secret master key is unavailable or empty.")
    os.chmod(path, 0o600)
    return path


def _addon_crypt(payload: bytes, decrypt: bool = False) -> bytes:
    command = ["openssl", "enc", "-aes-256-cbc", "-salt", "-pbkdf2", "-a", "-A", "-pass", f"file:{_addon_master_key()}"]
    if decrypt: command.insert(2, "-d")
    try: result = subprocess.run(command, input=payload, capture_output=True, check=False)
    except FileNotFoundError as exc: raise RuntimeError("OpenSSL is required for addon secret encryption.") from exc
    if result.returncode:
        message = result.stderr.decode("utf-8", errors="replace").strip()
        raise RuntimeError("Addon secret encryption/decryption failed" + (f": {message}" if message else "."))
    return result.stdout


def _addon_secret_store_path(addon_id: str) -> pathlib.Path:
    return _addon_dir(_addon_id(addon_id)) / "secrets.enc"


def _addon_secret_records(addon_id: str) -> dict[str, str]:
    path = _addon_secret_store_path(addon_id)
    if not path.exists(): return {}
    if path.is_symlink() or not path.is_file(): raise RuntimeError("Addon secret store must be a regular, non-symlink file.")
    raw = path.read_bytes()
    if raw.startswith(_ADDON_SECRET_GCM_PREFIX):
        blob = base64.b64decode(raw[len(_ADDON_SECRET_GCM_PREFIX):].strip(), validate=True)
        decrypted = _aes_256_gcm(blob, _addon_master_key().read_bytes(), decrypt=True)
    elif raw.startswith(_ADDON_SECRET_PREFIX):
        decrypted = _addon_crypt(raw[len(_ADDON_SECRET_PREFIX):].strip(), decrypt=True)
    else:
        raise RuntimeError("Addon secret store has an unsupported encryption header.")
    value = json.loads(decrypted.decode("utf-8", errors="strict"))
    if not isinstance(value, dict) or any(not isinstance(k, str) or not isinstance(v, str) for k, v in value.items()):
        raise RuntimeError("Addon secret store is corrupt.")
    return value


def _addon_secret_write(addon_id: str, records: dict[str, str]) -> None:
    directory = _addon_dir(_addon_id(addon_id))
    directory.mkdir(mode=0o700, parents=True, exist_ok=True)
    clear = json.dumps(records, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")
    if _secret_cipher_mode() == "aes-256-gcm":
        encrypted = _ADDON_SECRET_GCM_PREFIX + base64.b64encode(_aes_256_gcm(clear, _addon_master_key().read_bytes())) + b"\n"
    else:
        encrypted = _ADDON_SECRET_PREFIX + _addon_crypt(clear) + b"\n"
    cdbm_engine_atomic_write_bytes(_addon_secret_store_path(addon_id), encrypted, 0o600)
    os.chmod(_addon_secret_store_path(addon_id), 0o600)


def _cdbm_private_dir(path: pathlib.Path) -> None:
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    for component in (path, *path.parents):
        if component == pathlib.Path(component.anchor):
            continue
        info = component.lstat()
        if stat.S_ISLNK(info.st_mode) or not stat.S_ISDIR(info.st_mode):
            raise PermissionError(f"Private state path contains an unsafe component: {component}")
    os.chmod(path, 0o700)


def _cdbm_atomic_raw_write(path: pathlib.Path, payload: bytes, mode: int = 0o600) -> None:
    _runtime_authorize_write()
    _cdbm_private_dir(path.parent)
    if path.is_symlink():
        raise PermissionError(f"Refusing to replace a symbolic link: {path}")
    fd, temporary = tempfile.mkstemp(prefix=f".{path.name}.", suffix=".tmp", dir=str(path.parent))
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(temporary, mode)
        os.replace(temporary, path)
        with contextlib.suppress(OSError):
            directory_fd = os.open(path.parent, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
            try:
                os.fsync(directory_fd)
            finally:
                os.close(directory_fd)
    finally:
        with contextlib.suppress(OSError):
            os.unlink(temporary)


def _cdbm_json_canonical(value: Any) -> bytes:
    return json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":")).encode("utf-8")


def _cdbm_purge_key() -> bytes:
    _cdbm_private_dir(CDBM_PURGE_STATE_ROOT)
    path = CDBM_PURGE_STATE_ROOT / "inventory.key"
    if path.is_symlink():
        raise PermissionError("The purge inventory authentication key must not be a symbolic link.")
    if not path.exists():
        _cdbm_atomic_raw_write(path, secrets.token_bytes(32), 0o600)
    raw = path.read_bytes()
    if len(raw) != 32 or path.stat().st_uid != os.getuid():
        raise PermissionError("The purge inventory authentication key is invalid.")
    os.chmod(path, 0o600)
    return raw


def _cdbm_purge_store(path: pathlib.Path, value: dict[str, Any]) -> None:
    key = _cdbm_purge_key()
    body = _cdbm_json_canonical(value)
    envelope = {"payload": value, "hmac_sha256": hmac.new(key, body, hashlib.sha256).hexdigest()}
    _cdbm_atomic_raw_write(path, _cdbm_json_canonical(envelope) + b"\n", 0o600)


def _cdbm_purge_load(path: pathlib.Path, default: dict[str, Any]) -> dict[str, Any]:
    if not path.exists():
        return copy.deepcopy(default)
    if path.is_symlink() or not path.is_file():
        raise PermissionError(f"The purge state file is unsafe: {path}")
    envelope = json.loads(path.read_text(encoding="utf-8", errors="strict"))
    if not isinstance(envelope, dict) or not isinstance(envelope.get("payload"), dict):
        raise ValueError("The purge state envelope is malformed.")
    expected = hmac.new(_cdbm_purge_key(), _cdbm_json_canonical(envelope["payload"]), hashlib.sha256).hexdigest()
    if not hmac.compare_digest(str(envelope.get("hmac_sha256", "")), expected):
        raise PermissionError("The purge state signature is invalid; refusing to trust its paths.")
    return envelope["payload"]


_CDBM_PURGE_BUILTIN_EXCLUSIONS = {
    ".git", ".github", "releases", "backups", "backup", "addon-backup",
    "customdb.sh", "protected", "do-not-delete", "lost+found",
}


def _cdbm_purge_exclusions_path() -> pathlib.Path:
    return CDBM_PURGE_STATE_ROOT / "exclusions.json"


def _cdbm_purge_normalize_relative(value: str) -> str:
    candidate = pathlib.PurePosixPath(value.strip().replace("\\", "/"))
    if not value.strip() or candidate.is_absolute() or any(part in {"", ".", ".."} for part in candidate.parts):
        raise ValueError("Purge exclusions must be normalized paths relative to the project root.")
    normalized = candidate.as_posix()
    if normalized in {".", "customdb.sh"} or normalized.startswith("../"):
        raise ValueError("The executable and paths outside the project root cannot be managed as exclusions.")
    return normalized


def cdbm_purge_exclusions_command(args: list[str]) -> int:
    values = [item for item in args if item != "--json"]
    json_output = "--json" in args
    action = values[0].lower() if values else "list"
    if action not in {"list", "add", "remove"}:
        raise ValueError("Usage: purge_exclusions [list|add|remove] [path] [--json].")
    if action == "list" and len(values) > 1:
        raise ValueError("Usage: purge_exclusions list [--json].")
    if action in {"add", "remove"} and len(values) != 2:
        raise ValueError(f"Usage: purge_exclusions {action} <relative-path> [--json].")
    payload = _cdbm_purge_load(_cdbm_purge_exclusions_path(), {"version": APP_VERSION, "project_root_id": _PROJECT_ROOT_ID, "paths": []})
    paths = payload.get("paths", [])
    if not isinstance(paths, list) or any(not isinstance(item, str) for item in paths):
        raise ValueError("The purge exclusion store is malformed.")
    paths = sorted(set(paths))
    if action == "add":
        value = _cdbm_purge_normalize_relative(values[1])
        if value not in paths:
            paths.append(value)
            paths.sort()
            _cdbm_purge_store(_cdbm_purge_exclusions_path(), {"version": APP_VERSION, "project_root_id": _PROJECT_ROOT_ID, "paths": paths})
        message = f"Purge exclusion added: {value}"
    elif action == "remove":
        value = _cdbm_purge_normalize_relative(values[1])
        if value not in paths:
            raise FileNotFoundError(f"No custom purge exclusion exists for '{value}'.")
        paths.remove(value)
        _cdbm_purge_store(_cdbm_purge_exclusions_path(), {"version": APP_VERSION, "project_root_id": _PROJECT_ROOT_ID, "paths": paths})
        message = f"Purge exclusion removed: {value}"
    else:
        message = "Configured purge exclusions"
    if json_output:
        print(json.dumps({"status": "success", "builtin_exclusions": sorted(_CDBM_PURGE_BUILTIN_EXCLUSIONS), "custom_exclusions": paths}, ensure_ascii=False, indent=2))
    else:
        if action != "list":
            print(message)
        print("Built-in protected names:")
        for item in sorted(_CDBM_PURGE_BUILTIN_EXCLUSIONS):
            print(f"  [protected] {item}")
        print("Custom protected paths:")
        if paths:
            for item in paths:
                print(f"  [protected] {item}")
        else:
            print("  (none)")
    return 0


def _cdbm_purge_is_excluded(relative: str, custom: set[str]) -> bool:
    parts = pathlib.PurePosixPath(relative).parts
    if not parts or any(part in _CDBM_PURGE_BUILTIN_EXCLUSIONS for part in parts):
        return True
    return any(relative == item or relative.startswith(item + "/") for item in custom)


def _cdbm_purge_scan(log: Any = None) -> list[dict[str, str]]:
    def report(message: str) -> None:
        if log is None:
            print(message, flush=True)
        else:
            log(message)
    exclusions = _cdbm_purge_load(_cdbm_purge_exclusions_path(), {"version": APP_VERSION, "project_root_id": _PROJECT_ROOT_ID, "paths": []})
    if exclusions.get("version") != APP_VERSION or exclusions.get("project_root_id") != _PROJECT_ROOT_ID:
        raise PermissionError("The purge exclusions belong to a different project identity or release version.")
    custom = set(exclusions.get("paths", []))
    items: list[dict[str, str]] = []
    reserved_paths: set[str] = set()
    for protected in (SHELL_SCRIPT, SHELL_SCRIPT.with_name(SHELL_SCRIPT.name + ".root")):
        try:
            reserved_paths.add(protected.absolute().relative_to(PROJECT_ROOT).as_posix())
        except ValueError:
            pass
    report(f"[SCAN] Entering project root: {PROJECT_ROOT}")
    for current, dirs, files in os.walk(PROJECT_ROOT, topdown=True, followlinks=False):
        current_path = pathlib.Path(current)
        retained_dirs = []
        for name in sorted(dirs):
            path = current_path / name
            relative = path.relative_to(PROJECT_ROOT).as_posix()
            report(f"[SCAN] Directory: {relative}")
            if path.is_symlink() or relative in reserved_paths or _cdbm_purge_is_excluded(relative, custom):
                report(f"[SKIP] Protected directory: {relative}")
                continue
            items.append({"path": relative, "kind": "directory"})
            retained_dirs.append(name)
        dirs[:] = retained_dirs
        for name in sorted(files):
            path = current_path / name
            relative = path.relative_to(PROJECT_ROOT).as_posix()
            report(f"[SCAN] File: {relative}")
            if path.is_symlink() or not path.is_file() or relative in reserved_paths or _cdbm_purge_is_excluded(relative, custom):
                report(f"[SKIP] Protected or unsupported file: {relative}")
                continue
            items.append({"path": relative, "kind": "file"})
    unique = {item["path"]: item for item in items}
    result = sorted(unique.values(), key=lambda item: (item["path"].count("/"), item["path"]))
    return result


def _cdbm_purge_worker() -> int:
    if not sys.stdin.isatty():
        print("[PURGE] A dedicated interactive terminal is required. No files were changed.", file=sys.stderr)
        return 2
    if SHELL_SCRIPT.is_symlink() or not SHELL_SCRIPT.is_file():
        print("[PURGE] The running executable is not a regular file. Refusing to continue.", file=sys.stderr)
        return 2
    active = _active_managed_processes()
    if active:
        print("[PURGE] Stop all managed API, backup, and addon workers before purging:")
        for item in active:
            print(f"  - {item}")
        return 3
    print("CUSTOM DB MANAGER — ISOLATED INSTANCE PURGE", flush=True)
    print(f"Project root: {PROJECT_ROOT}")
    print("Protected paths: backup directories, addon-backup, releases, VCS metadata, customdb.sh, and configured exclusions.")
    try:
        first = input("Type START PURGE to begin the isolated scan: ").strip()
        if first != "START PURGE":
            print("[PURGE] Cancelled. No files were changed.")
            return 0
        second = input("Type I UNDERSTAND THIS REMOVES CDBM DATA to continue: ").strip()
        if second != "I UNDERSTAND THIS REMOVES CDBM DATA":
            print("[PURGE] Cancelled. No files were changed.")
            return 0
        _cdbm_private_dir(CDBM_PURGE_STATE_ROOT)
        log_path = CDBM_PURGE_STATE_ROOT / "purge.log"
        def log(message: str) -> None:
            stamp = dt.datetime.now(dt.timezone.utc).isoformat()
            line = f"{stamp} {message}"
            print(line, flush=True)
            fd = os.open(log_path, os.O_WRONLY | os.O_APPEND | os.O_CREAT | getattr(os, "O_NOFOLLOW", 0), 0o600)
            try:
                os.write(fd, (line + "\n").encode("utf-8", errors="replace"))
            finally:
                os.close(fd)
        log("[PURGE] Scanning current-version managed paths.")
        items = _cdbm_purge_scan(log)
        inventory = {"version": APP_VERSION, "project_root_id": _PROJECT_ROOT_ID,
                     "created_at": dt.datetime.now(dt.timezone.utc).isoformat(), "items": items}
        _cdbm_purge_store(CDBM_PURGE_STATE_ROOT / "inventory.json", inventory)
        log(f"[PURGE] Scan complete. Detected {len(items)} eligible current-version paths.")
        for item in items:
            log(f"[DETECTED] {item['kind']}: {item['path']}")
        confirmation = input(f"Type DELETE {len(items)} ITEMS to permanently remove these paths: ").strip()
        if confirmation != f"DELETE {len(items)} ITEMS":
            log("[PURGE] Final confirmation did not match. No project paths were removed.")
            return 0
        if inventory["version"] != APP_VERSION or inventory["project_root_id"] != _PROJECT_ROOT_ID:
            raise PermissionError("The signed inventory is not scoped to this executable version and project root.")
        log("[PURGE] Starting deletion from the signed inventory.")
        removed = 0
        failures = 0
        for item in sorted(items, key=lambda value: (value["path"].count("/"), value["path"]), reverse=True):
            relative = item["path"]
            if _cdbm_purge_is_excluded(relative, set(_cdbm_purge_load(_cdbm_purge_exclusions_path(), {"paths": []}).get("paths", []))):
                log(f"[SKIP] Newly protected path: {relative}")
                continue
            target = PROJECT_ROOT.joinpath(*pathlib.PurePosixPath(relative).parts)
            try:
                resolved_parent = target.parent.resolve(strict=True)
                if os.path.commonpath((str(PROJECT_ROOT), str(resolved_parent))) != str(PROJECT_ROOT):
                    raise PermissionError("Resolved parent escaped the project root.")
                info = target.lstat()
                if stat.S_ISLNK(info.st_mode):
                    raise PermissionError("Symbolic links are never purged.")
                if item["kind"] == "file" and stat.S_ISREG(info.st_mode):
                    target.unlink()
                elif item["kind"] == "directory" and stat.S_ISDIR(info.st_mode):
                    target.rmdir()
                else:
                    raise RuntimeError("Path type changed after inventory creation.")
                removed += 1
                log(f"[REMOVED] {relative}")
            except FileNotFoundError:
                log(f"[SKIP] Already absent: {relative}")
            except OSError as exc:
                failures += 1
                log(f"[RETAINED] {relative}: {exc}")
        log(f"[PURGE] Deletion complete. Removed={removed}; retained_or_failed={failures}.")
        log("[PURGE] The executable and its root sidecar remain until ENTER is pressed.")
        input("Press ENTER to self-delete this executable, remove temporary purge logs, and close this terminal: ")
        sidecar = SHELL_SCRIPT.with_name(SHELL_SCRIPT.name + ".root")
        for state_path in (cdbm_protect_state_root, CDBM_VAULT_STATE_ROOT, CDBM_PURGE_STATE_ROOT):
            with contextlib.suppress(OSError):
                if state_path.is_dir() and not state_path.is_symlink():
                    shutil.rmtree(state_path)
        if sidecar.exists() and not sidecar.is_symlink() and sidecar.is_file():
            try:
                sidecar.unlink()
                print(f"[PURGE] Removed root sidecar: {sidecar}", flush=True)
            except OSError as exc:
                print(f"[PURGE] Unable to remove root sidecar {sidecar}: {exc}", flush=True)
        try:
            SHELL_SCRIPT.unlink()
            print(f"[PURGE] Removed executable: {SHELL_SCRIPT}", flush=True)
        except OSError as exc:
            print(f"[PURGE] Unable to remove executable {SHELL_SCRIPT}: {exc}", flush=True)
        print("[PURGE] Temporary cleanup logs removed. Closing the purge process.", flush=True)
        return 0
    except (EOFError, KeyboardInterrupt):
        print("[PURGE] Interrupted. No further deletion will be attempted.", flush=True)
        return 130


def _cdbm_purge_launch() -> int:
    executable = str(SHELL_SCRIPT)
    attempts: list[list[str]] = []
    if os.environ.get("TMUX") and shutil.which("tmux"):
        attempts.append(["tmux", "new-window", "-d", "-n", "CDBM Purge", executable, "--purge-worker"])
    if shutil.which("x-terminal-emulator"):
        attempts.append(["x-terminal-emulator", "-T", "Custom DB Manager Purge", "-e", executable, "--purge-worker"])
    if shutil.which("gnome-terminal"):
        attempts.append(["gnome-terminal", "--title=Custom DB Manager Purge", "--", executable, "--purge-worker"])
    if shutil.which("konsole"):
        attempts.append(["konsole", "--title", "Custom DB Manager Purge", "-e", executable, "--purge-worker"])
    if shutil.which("xfce4-terminal"):
        attempts.append(["xfce4-terminal", "--title=Custom DB Manager Purge", "--command", shlex.join([executable, "--purge-worker"])] )
    if shutil.which("xterm"):
        attempts.append(["xterm", "-T", "Custom DB Manager Purge", "-e", executable, "--purge-worker"])
    for command in attempts:
        try:
            subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                             stderr=subprocess.DEVNULL, start_new_session=True, close_fds=True)
            print("[PURGE] A separate terminal has been requested. The interactive CLI was not modified.")
            return 0
        except OSError:
            continue
    print("[PURGE] No supported terminal emulator or tmux session was found. No files were changed.", file=sys.stderr)
    return 2


def _cdbm_vault_openssl(payload: bytes, key_data: bytes, decrypt: bool = False) -> bytes:
    _cdbm_private_dir(CDBM_VAULT_STATE_ROOT)
    fd, key_path = tempfile.mkstemp(prefix=".rotation-key.", dir=str(CDBM_VAULT_STATE_ROOT))
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(key_data)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(key_path, 0o600)
        command = ["openssl", "enc", "-aes-256-cbc", "-salt", "-pbkdf2", "-a", "-A", "-pass", f"file:{key_path}"]
        if decrypt:
            command.insert(2, "-d")
        result = subprocess.run(command, input=payload, capture_output=True, check=False)
        if result.returncode:
            detail = result.stderr.decode("utf-8", errors="replace").strip()
            raise RuntimeError("AES-256-CBC secret rotation failed" + (f": {detail}" if detail else "."))
        return result.stdout
    finally:
        with contextlib.suppress(OSError):
            os.unlink(key_path)


def _cdbm_vault_decrypt_blob(payload: bytes, old_key: bytes) -> bytes:
    if payload.startswith(_SECRET_GCM_FILE_PREFIX):
        blob = base64.b64decode(payload[len(_SECRET_GCM_FILE_PREFIX):].strip(), validate=True)
        return _aes_256_gcm(blob, old_key, decrypt=True)
    if payload.startswith(_SECRET_FILE_PREFIX):
        return _cdbm_vault_openssl(payload[len(_SECRET_FILE_PREFIX):].strip(), old_key, decrypt=True)
    return payload


def _cdbm_vault_encrypt_blob(clear: bytes, new_key: bytes, cipher: str) -> bytes:
    if cipher == "aes-256-gcm":
        return _SECRET_GCM_FILE_PREFIX + base64.b64encode(_aes_256_gcm(clear, new_key)) + b"\n"
    return _SECRET_FILE_PREFIX + _cdbm_vault_openssl(clear, new_key) + b"\n"


def _cdbm_vault_rotate_api_config(payload: bytes, old_key: bytes, new_key: bytes, cipher: str) -> bytes:
    text_value = payload.decode("utf-8", errors="strict")
    output: list[str] = []
    for line in text_value.splitlines(keepends=True):
        body = line.rstrip("\r\n")
        ending = line[len(body):]
        if "=" not in body:
            output.append(line)
            continue
        name, value = body.split("=", 1)
        if name.strip() not in {"SecretKey1", "SecretKey2"} or not value:
            output.append(line)
            continue
        if value.startswith(_SECRET_GCM_VALUE_PREFIX):
            old_blob = base64.b64decode(value[len(_SECRET_GCM_VALUE_PREFIX):], validate=True)
            clear = _aes_256_gcm(old_blob, old_key, decrypt=True)
        elif value.startswith(_SECRET_VALUE_PREFIX):
            old_blob = base64.b64decode(value[len(_SECRET_VALUE_PREFIX):], validate=True)
            clear = _cdbm_vault_openssl(old_blob, old_key, decrypt=True)
        else:
            clear = value.encode("utf-8")
        if cipher == "aes-256-gcm":
            encoded = _SECRET_GCM_VALUE_PREFIX + base64.b64encode(_aes_256_gcm(clear, new_key)).decode("ascii")
        else:
            encoded = _SECRET_VALUE_PREFIX + base64.b64encode(_cdbm_vault_openssl(clear, new_key)).decode("ascii")
        output.append(f"{name}={encoded}{ending}")
    return "".join(output).encode("utf-8")


def _cdbm_vault_atomic_target(target: pathlib.Path, payload: bytes, mode: int) -> None:
    _runtime_authorize_write()
    target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    if target.is_symlink():
        raise PermissionError(f"Secret rotation target must not be a symbolic link: {target}")
    fd, temporary = tempfile.mkstemp(prefix=f".{target.name}.rotate.", dir=str(target.parent))
    try:
        with os.fdopen(fd, "wb") as stream:
            stream.write(payload)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(temporary, mode)
        os.replace(temporary, target)
        with contextlib.suppress(OSError):
            directory_fd = os.open(target.parent, os.O_RDONLY | getattr(os, "O_DIRECTORY", 0))
            try:
                os.fsync(directory_fd)
            finally:
                os.close(directory_fd)
    finally:
        with contextlib.suppress(OSError):
            os.unlink(temporary)


def _cdbm_vault_recover_rotation() -> None:
    journal_path = CDBM_VAULT_STATE_ROOT / "rotation.journal.json"
    if not journal_path.exists():
        return
    if journal_path.is_symlink() or not journal_path.is_file():
        raise PermissionError("The secret-rotation journal is unsafe; startup recovery was stopped.")
    journal = json.loads(journal_path.read_text(encoding="utf-8", errors="strict"))
    if journal.get("project_root_id") != _PROJECT_ROOT_ID or journal.get("version") != APP_VERSION:
        raise PermissionError("The secret-rotation journal belongs to another project or release.")
    stage_root = CDBM_VAULT_STATE_ROOT / journal.get("stage", "")
    if stage_root.is_symlink() or not stage_root.is_dir() or stage_root.parent != CDBM_VAULT_STATE_ROOT:
        raise PermissionError("The secret-rotation recovery staging directory is invalid.")
    if journal.get("state") == "committed":
        shutil.rmtree(stage_root)
        journal_path.unlink()
        return
    for item in reversed(journal.get("items", [])):
        target = pathlib.Path(item["target"])
        permitted = (target == ROOT / "runtime" / "secret_cipher.cfg"
                     or target.is_relative_to(DB_ROOT) or target.is_relative_to(ADDON_ROOT))
        if not permitted:
            raise PermissionError("The secret-rotation journal references a path outside managed secret storage.")
        if item.get("existed"):
            backup = stage_root / item["backup"]
            if backup.is_symlink() or not backup.is_file():
                raise RuntimeError(f"Secret-rotation rollback data is missing: {backup}")
            _cdbm_vault_atomic_target(target, backup.read_bytes(), int(item.get("mode", 0o600)))
        else:
            with contextlib.suppress(FileNotFoundError):
                if target.is_symlink():
                    raise PermissionError(f"Refusing to remove a symbolic link during rollback: {target}")
                target.unlink()
    shutil.rmtree(stage_root)
    journal_path.unlink()
    print("[CDBM-VAULT] An interrupted secret rotation was rolled back safely.", flush=True)


def _cdbm_vault_commit(replacements: dict[pathlib.Path, tuple[bytes, int]]) -> None:
    _cdbm_private_dir(CDBM_VAULT_STATE_ROOT)
    stage_name = "rotation-" + uuid.uuid4().hex
    stage_root = CDBM_VAULT_STATE_ROOT / stage_name
    stage_root.mkdir(mode=0o700)
    entries: list[dict[str, Any]] = []
    try:
        for index, (target, (payload, mode)) in enumerate(sorted(replacements.items(), key=lambda item: str(item[0]))):
            if target.is_symlink() or (target.exists() and not target.is_file()):
                raise PermissionError(f"Refusing to rotate a non-regular path: {target}")
            existed = target.exists()
            backup_name = f"{index:06d}.old"
            if existed:
                _cdbm_atomic_raw_write(stage_root / backup_name, target.read_bytes(), 0o600)
                old_mode = stat.S_IMODE(target.stat().st_mode)
            else:
                old_mode = mode
            new_name = f"{index:06d}.new"
            _cdbm_atomic_raw_write(stage_root / new_name, payload, 0o600)
            entries.append({"target": str(target), "backup": backup_name, "new": new_name,
                            "existed": existed, "mode": old_mode, "new_mode": mode})
        journal = {"version": APP_VERSION, "project_root_id": _PROJECT_ROOT_ID,
                   "stage": stage_name, "state": "prepared", "items": entries}
        _cdbm_atomic_raw_write(CDBM_VAULT_STATE_ROOT / "rotation.journal.json", _cdbm_json_canonical(journal) + b"\n", 0o600)
        for entry in entries:
            new_data = (stage_root / entry["new"]).read_bytes()
            _cdbm_vault_atomic_target(pathlib.Path(entry["target"]), new_data, int(entry["new_mode"]))
        journal["state"] = "committed"
        _cdbm_atomic_raw_write(CDBM_VAULT_STATE_ROOT / "rotation.journal.json", _cdbm_json_canonical(journal) + b"\n", 0o600)
        shutil.rmtree(stage_root)
        (CDBM_VAULT_STATE_ROOT / "rotation.journal.json").unlink()
    except Exception:
        with contextlib.suppress(Exception):
            _cdbm_vault_recover_rotation()
        with contextlib.suppress(OSError):
            if stage_root.exists(): shutil.rmtree(stage_root)
        raise


def secrets_rotate_command(args: list[str]) -> int:
    cipher = _secret_cipher_mode()
    for item in args:
        if item.startswith("--cipher="):
            cipher = item.split("=", 1)[1].strip().lower()
        elif item == "--cipher":
            raise ValueError("Use --cipher=aes-256-gcm or --cipher=aes-256-cbc.")
        else:
            raise ValueError("Usage: secrets_rotate [--cipher=aes-256-gcm|aes-256-cbc].")
    if cipher not in {"aes-256-gcm", "aes-256-cbc"}:
        raise ValueError("The supported ciphers are aes-256-gcm and aes-256-cbc.")
    _cdbm_vault_recover_rotation()
    if DB_ROOT.is_dir() and not DB_ROOT.is_symlink():
        for database_dir in DB_ROOT.iterdir():
            tables_dir = database_dir / "tables"
            if not database_dir.is_dir() or database_dir.is_symlink() or not tables_dir.is_dir() or tables_dir.is_symlink():
                continue
            for table_dir in tables_dir.iterdir():
                if not table_dir.is_dir() or table_dir.is_symlink():
                    continue
                if any(mode == "hmac" for mode in _cdbm_column_types_unlocked(table_dir).values()):
                    raise RuntimeError(f"Master-key rotation is blocked because database '{database_dir.name}' contains HMAC-protected columns. Their one-way digests cannot be recomputed after key rotation; migrate the records to a new HMAC key before rotating secrets.")
    active = _active_managed_processes()
    if active:
        raise RuntimeError("Stop managed API, backup, and addon workers before rotating master keys: " + "; ".join(active))
    replacements: dict[pathlib.Path, tuple[bytes, int]] = {}
    db_count = 0
    encrypted_count = 0
    if DB_ROOT.is_dir() and not DB_ROOT.is_symlink():
        for base in sorted(DB_ROOT.iterdir(), key=lambda item: item.name.casefold()):
            if not base.is_dir() or base.is_symlink():
                continue
            try:
                valid_name(base.name, "database name")
            except ValueError:
                continue
            d = cdbm_engine_dirs(base.name)
            key_path = _secret_master_path(base.name)
            secret_paths = [d[key] for key in ("keys_cfg", "secrets_env", "webhook_secrets", "connection_secrets")]
            secret_paths.extend((d["cdbm"] / "api-key-grace-public.json", d["cdbm"] / "api-key-grace-secret.json"))
            secret_paths.extend(d["api"] / api_type / "api.cfg" for api_type in ("public", "secret"))
            secret_paths = [path for path in secret_paths if path.exists()]
            if not secret_paths and not key_path.exists():
                continue
            if key_path.is_symlink() or (key_path.exists() and (not key_path.is_file() or key_path.stat().st_size == 0)):
                raise PermissionError(f"Database master key is unsafe or empty: {key_path}")
            old_key = key_path.read_bytes() if key_path.exists() else b""
            new_key = base64.urlsafe_b64encode(secrets.token_bytes(48)) + b"\n"
            for secret_path in secret_paths:
                if secret_path.is_symlink() or not secret_path.is_file():
                    raise PermissionError(f"Secret store is not a regular file: {secret_path}")
                raw = secret_path.read_bytes()
                if secret_path.name == "api.cfg":
                    clear_config = _cdbm_vault_rotate_api_config(raw, old_key, new_key, cipher)
                    replacements[secret_path] = (clear_config, stat.S_IMODE(secret_path.stat().st_mode))
                else:
                    clear = _cdbm_vault_decrypt_blob(raw, old_key) if old_key else raw
                    replacements[secret_path] = (_cdbm_vault_encrypt_blob(clear, new_key, cipher), stat.S_IMODE(secret_path.stat().st_mode))
                encrypted_count += 1
            replacements[key_path] = (new_key, 0o600)
            db_count += 1
    addon_key_path = ADDON_ROOT / ".addon_secrets_master.key"
    addon_stores = []
    if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink():
        for addon_dir in sorted(ADDON_ROOT.iterdir(), key=lambda item: item.name.casefold()):
            store = addon_dir / "secrets.enc"
            if addon_dir.is_dir() and not addon_dir.is_symlink() and store.exists():
                if store.is_symlink() or not store.is_file():
                    raise PermissionError(f"Addon secret store is unsafe: {store}")
                addon_stores.append(store)
    if addon_key_path.exists() or addon_stores:
        if addon_key_path.is_symlink() or (addon_key_path.exists() and not addon_key_path.is_file()):
            raise PermissionError("Addon master key is unsafe.")
        old_addon_key = addon_key_path.read_bytes() if addon_key_path.exists() else b""
        new_addon_key = base64.urlsafe_b64encode(secrets.token_bytes(48)) + b"\n"
        for store in addon_stores:
            raw = store.read_bytes()
            if raw.startswith(_ADDON_SECRET_GCM_PREFIX):
                if not old_addon_key: raise RuntimeError(f"The addon master key is missing for {store}.")
                clear = _aes_256_gcm(base64.b64decode(raw[len(_ADDON_SECRET_GCM_PREFIX):].strip(), validate=True), old_addon_key, decrypt=True)
            elif raw.startswith(_ADDON_SECRET_PREFIX):
                if not old_addon_key: raise RuntimeError(f"The addon master key is missing for {store}.")
                clear = _cdbm_vault_openssl(raw[len(_ADDON_SECRET_PREFIX):].strip(), old_addon_key, decrypt=True)
            else:
                raise ValueError(f"Unsupported addon secret envelope: {store}")
            if cipher == "aes-256-gcm":
                new_blob = _ADDON_SECRET_GCM_PREFIX + base64.b64encode(_aes_256_gcm(clear, new_addon_key)) + b"\n"
            else:
                new_blob = _ADDON_SECRET_PREFIX + _cdbm_vault_openssl(clear, new_addon_key) + b"\n"
            replacements[store] = (new_blob, stat.S_IMODE(store.stat().st_mode))
            encrypted_count += 1
        replacements[addon_key_path] = (new_addon_key, 0o600)
    cipher_config = ROOT / "runtime" / "secret_cipher.cfg"
    replacements[cipher_config] = ((cipher + "\n").encode("ascii"), 0o600)
    print(f"[CDBM-VAULT] Prepared {encrypted_count} encrypted secret stores, {db_count} database master keys, and {1 if addon_key_path in replacements else 0} addon master key.")
    if not sys.stdin.isatty() or input("Type ROTATE to atomically replace all staged master keys and secret stores: ").strip() != "ROTATE":
        print("[CDBM-VAULT] Rotation cancelled. No keys were changed.")
        return 0
    _cdbm_vault_commit(replacements)
    print(f"[CDBM-VAULT] Secret rotation completed successfully using {cipher}. Updated {encrypted_count} encrypted stores.")
    return 0


def _cdbm_bundle_signing_paths(create: bool = True) -> tuple[pathlib.Path, pathlib.Path]:
    _cdbm_private_dir(CDBM_VAULT_STATE_ROOT)
    private = CDBM_VAULT_STATE_ROOT / "bundle-signing.key"
    public = CDBM_VAULT_STATE_ROOT / "bundle-signing.pub"
    if private.is_symlink() or public.is_symlink():
        raise PermissionError("Bundle signing key paths must not be symbolic links.")
    if not private.exists() and create:
        generated = subprocess.run(["openssl", "genpkey", "-algorithm", "ED25519", "-out", str(private)], capture_output=True, check=False)
        if generated.returncode:
            raise RuntimeError("OpenSSL could not generate the Ed25519 bundle signing key: " + generated.stderr.decode("utf-8", errors="replace"))
        os.chmod(private, 0o600)
        exported = subprocess.run(["openssl", "pkey", "-in", str(private), "-pubout", "-out", str(public)], capture_output=True, check=False)
        if exported.returncode:
            private.unlink(missing_ok=True)
            raise RuntimeError("OpenSSL could not export the bundle verification key: " + exported.stderr.decode("utf-8", errors="replace"))
        os.chmod(public, 0o600)
    if not private.is_file() or not public.is_file():
        raise FileNotFoundError("The bundle signing key pair is unavailable; include its escrow or create a new pair.")
    return private, public


def _cdbm_bundle_sign(payload: bytes, private: pathlib.Path) -> bytes:
    with tempfile.NamedTemporaryFile(prefix="cdbm-sign-", delete=False) as stream:
        input_path = pathlib.Path(stream.name)
        stream.write(payload)
    try:
        result = subprocess.run(["openssl", "pkeyutl", "-sign", "-inkey", str(private), "-rawin", "-in", str(input_path)], capture_output=True, check=False)
        if result.returncode:
            raise RuntimeError("Ed25519 bundle signing failed: " + result.stderr.decode("utf-8", errors="replace"))
        return result.stdout
    finally:
        input_path.unlink(missing_ok=True)


def _cdbm_bundle_verify(payload: bytes, signature: bytes, public_data: bytes) -> None:
    with tempfile.TemporaryDirectory(prefix="cdbm-verify-") as temporary:
        root = pathlib.Path(temporary)
        data_path, signature_path, public_path = root / "manifest.json", root / "manifest.sig", root / "manifest.pub"
        data_path.write_bytes(payload)
        signature_path.write_bytes(signature)
        public_path.write_bytes(public_data)
        result = subprocess.run(["openssl", "pkeyutl", "-verify", "-pubin", "-inkey", str(public_path), "-rawin", "-in", str(data_path), "-sigfile", str(signature_path)], capture_output=True, check=False)
        if result.returncode:
            raise PermissionError("The migration bundle Ed25519 signature is invalid.")


def _cdbm_bundle_is_key_material(path: pathlib.Path) -> bool:
    name = path.name.lower()
    return name.endswith(".key") or name in {"id_rsa", "id_ed25519", "private.pem", "server.key"}


def _cdbm_bundle_safe_symlink(relative: str, target: str) -> None:
    if not target or pathlib.PurePosixPath(target).is_absolute():
        raise ValueError(f"Bundle contains an absolute or empty symbolic link: {relative}")
    resolved = pathlib.PurePosixPath(relative).parent.joinpath(target)
    parts: list[str] = []
    for part in resolved.parts:
        if part in {"", "."}:
            continue
        if part == "..":
            if not parts:
                raise ValueError(f"Bundle symbolic link escapes the project root: {relative}")
            parts.pop()
        else:
            parts.append(part)


def _cdbm_bundle_password() -> bytes:
    if not sys.stdin.isatty():
        raise RuntimeError("Encrypted key escrow requires an interactive terminal.")
    first = getpass.getpass("Key escrow passphrase: ")
    second = getpass.getpass("Confirm key escrow passphrase: ")
    if not first or first != second:
        raise ValueError("Key escrow passphrases are empty or do not match.")
    if len(first) < 12:
        raise ValueError("Use a key escrow passphrase of at least 12 characters.")
    return first.encode("utf-8")


def _cdbm_bundle_export(archive_path: pathlib.Path, include_keys: bool, force: bool) -> int:
    archive_path = archive_path.expanduser()
    if not archive_path.is_absolute(): archive_path = PROJECT_ROOT / archive_path
    archive_parent = archive_path.parent.resolve(strict=False)
    if archive_path.parent.exists() and archive_path.parent.is_symlink(): raise PermissionError("Archive parent directory must not be a symbolic link.")
    archive_path = archive_parent / archive_path.name
    try:
        archive_path.relative_to(PROJECT_ROOT)
        raise ValueError("Choose an archive destination outside the project root to avoid bundling the archive into itself.")
    except ValueError as exc:
        if str(exc).startswith("Choose"):
            raise
    if archive_path.exists() and not force:
        raise FileExistsError(f"Archive already exists: {archive_path}. Use --force to replace it.")
    if archive_path.is_symlink(): raise PermissionError("The migration archive destination must not be a symbolic link.")
    active = _active_managed_processes()
    if active: raise RuntimeError("Stop managed processes before exporting a consistent instance bundle: " + "; ".join(active))
    private, public = _cdbm_bundle_signing_paths()
    password = _cdbm_bundle_password() if include_keys else None
    key_items: list[dict[str, str]] = []
    records: list[dict[str, Any]] = []
    omitted_keys: list[str] = []
    temporary_root = pathlib.Path(tempfile.mkdtemp(prefix="cdbm-bundle-", dir=str(_STATE_HOME)))
    temporary_archive = archive_path.with_name(f".{archive_path.name}.{uuid.uuid4().hex}.tmp")
    try:
        archive_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        if archive_path.parent.is_symlink(): raise PermissionError("Archive parent directory must not be a symbolic link.")
        with tarfile.open(temporary_archive, "w:gz", format=tarfile.PAX_FORMAT) as tar:
            def add_entry(path: pathlib.Path, member: str, scope: str) -> None:
                info = path.lstat()
                if stat.S_ISLNK(info.st_mode):
                    target = os.readlink(path)
                    if scope == "project": _cdbm_bundle_safe_symlink(member.removeprefix("project/"), target)
                    record = {"path": member, "kind": "symlink", "mode": stat.S_IMODE(info.st_mode),
                              "size": len(os.fsencode(target)), "sha256": hashlib.sha256(os.fsencode(target)).hexdigest(), "link_target": target}
                    tar.add(path, arcname=member, recursive=False)
                elif stat.S_ISDIR(info.st_mode):
                    record = {"path": member, "kind": "directory", "mode": stat.S_IMODE(info.st_mode), "size": 0}
                    tar.add(path, arcname=member, recursive=False)
                elif stat.S_ISREG(info.st_mode):
                    if _cdbm_bundle_is_key_material(path):
                        if include_keys:
                            key_items.append({"path": member, "mode": str(stat.S_IMODE(info.st_mode)),
                                              "data_b64": base64.b64encode(path.read_bytes()).decode("ascii")})
                        else:
                            omitted_keys.append(member)
                        return
                    digest = hashlib.sha256()
                    size = 0
                    with path.open("rb") as stream:
                        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                            digest.update(chunk); size += len(chunk)
                    record = {"path": member, "kind": "file", "mode": stat.S_IMODE(info.st_mode),
                              "size": size, "sha256": digest.hexdigest()}
                    tar.add(path, arcname=member, recursive=False)
                else:
                    raise ValueError(f"Full-instance bundles do not accept special filesystem entries: {path}")
                records.append(record)
            def add_tree(root: pathlib.Path, prefix: str) -> None:
                if not root.exists(): return
                if root.is_symlink() or not root.is_dir(): raise PermissionError(f"Bundle root is not a real directory: {root}")
                add_entry(root, prefix, "project" if prefix == "project" else "external")
                for current, dirs, files in os.walk(root, topdown=True, followlinks=False):
                    current_path = pathlib.Path(current)
                    retained = []
                    for name in sorted(dirs):
                        candidate = current_path / name
                        member = prefix + "/" + candidate.relative_to(root).as_posix()
                        if candidate.is_symlink():
                            add_entry(candidate, member, "project" if prefix == "project" else "external")
                        else:
                            add_entry(candidate, member, "project" if prefix == "project" else "external")
                            retained.append(name)
                    dirs[:] = retained
                    for name in sorted(files):
                        candidate = current_path / name
                        member = prefix + "/" + candidate.relative_to(root).as_posix()
                        add_entry(candidate, member, "project" if prefix == "project" else "external")
            add_tree(PROJECT_ROOT, "project")
            add_tree(cdbm_protect_state_root, "external/integrity")
            add_tree(CDBM_VAULT_STATE_ROOT, "external/vault")
            add_tree(CDBM_PURGE_STATE_ROOT, "external/purge")
            add_tree(CDBM_API_LOG_STATE_ROOT, "external/api-logs")
            sidecar = SHELL_SCRIPT.with_name(SHELL_SCRIPT.name + ".root")
            if sidecar.exists():
                if sidecar.is_symlink() or not sidecar.is_file(): raise PermissionError("The executable root sidecar is unsafe.")
                try:
                    sidecar.relative_to(PROJECT_ROOT)
                except ValueError:
                    add_entry(sidecar, "external/sidecar/" + sidecar.name, "external")
            try:
                SHELL_SCRIPT.relative_to(PROJECT_ROOT)
            except ValueError:
                if SHELL_SCRIPT.exists() and SHELL_SCRIPT.is_file() and not SHELL_SCRIPT.is_symlink():
                    add_entry(SHELL_SCRIPT, "external/executable/" + SHELL_SCRIPT.name, "external")
            if include_keys:
                if not any(item.get("path") == "external/vault/bundle-signing.key" for item in key_items):
                    key_items.append({"path": "external/vault/bundle-signing.key", "mode": "384",
                                      "data_b64": base64.b64encode(private.read_bytes()).decode("ascii")})
                escrow = {"format": "custom-db-manager-key-escrow", "version": 1, "items": key_items}
                encrypted = _aes_256_gcm(_cdbm_json_canonical(escrow), password or b"")
                escrow_path = temporary_root / "key-escrow.bin"
                escrow_path.write_bytes(b"CDBM-KEY-ESCROW-GCM-V1\n" + base64.b64encode(encrypted) + b"\n")
                os.chmod(escrow_path, 0o600)
                add_entry(escrow_path, "key-escrow.bin", "external")
            manifest = {"format": "custom-db-manager-system-bundle", "format_version": 1,
                        "application_version": APP_VERSION, "created_at": dt.datetime.now(dt.timezone.utc).isoformat(),
                        "source_project_root": str(PROJECT_ROOT), "source_executable": str(SHELL_SCRIPT),
                        "files": sorted(records, key=lambda item: item["path"]),
                        "omitted_key_paths": sorted(omitted_keys), "key_escrow_included": bool(include_keys)}
            manifest_bytes = _cdbm_json_canonical(manifest)
            signature = _cdbm_bundle_sign(manifest_bytes, private)
            manifest_path = temporary_root / "manifest.json"
            signature_path = temporary_root / "manifest.sig"
            public_path = temporary_root / "manifest.pub"
            manifest_path.write_bytes(manifest_bytes + b"\n")
            signature_path.write_bytes(signature)
            public_path.write_bytes(public.read_bytes())
            tar.add(manifest_path, arcname="manifest.json", recursive=False)
            tar.add(signature_path, arcname="manifest.sig", recursive=False)
            tar.add(public_path, arcname="manifest.pub", recursive=False)
        os.chmod(temporary_archive, 0o600)
        with temporary_archive.open("rb") as stream: os.fsync(stream.fileno())
        if archive_path.exists(): archive_path.unlink()
        os.replace(temporary_archive, archive_path)
        print(f"[CDBM-VAULT] Signed migration bundle created: {archive_path}")
        print(f"[CDBM-VAULT] Entries: {len(records)}; omitted private key files: {len(omitted_keys)}; encrypted key escrow: {'included' if include_keys else 'not included'}.")
        print(f"[CDBM-VAULT] Archive SHA-256: {hashlib.sha256(archive_path.read_bytes()).hexdigest()}")
        return 0
    finally:
        with contextlib.suppress(OSError): temporary_archive.unlink()
        with contextlib.suppress(OSError): shutil.rmtree(temporary_root)


def _cdbm_bundle_extract_member(tar: tarfile.TarFile, member: tarfile.TarInfo, destination: pathlib.Path) -> None:
    if member.name != pathlib.PurePosixPath(member.name).as_posix() or pathlib.PurePosixPath(member.name).is_absolute() or ".." in pathlib.PurePosixPath(member.name).parts:
        raise ValueError(f"Unsafe migration archive path: {member.name}")
    if member.issym():
        _cdbm_bundle_safe_symlink(member.name.removeprefix("project/"), member.linkname)
        return
    if not (member.isdir() or member.isfile()):
        raise ValueError(f"Unsupported archive member type: {member.name}")
    if member.isfile():
        source = tar.extractfile(member)
        if source is None: raise ValueError(f"Archive member cannot be read: {member.name}")
        if destination.parent.is_symlink(): raise PermissionError(f"Unsafe restore parent: {destination.parent}")
        destination.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        fd = os.open(destination, os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0), stat.S_IMODE(member.mode) or 0o600)
        with os.fdopen(fd, "wb") as stream:
            shutil.copyfileobj(source, stream, length=1024 * 1024)
            stream.flush()
            os.fsync(stream.fileno())
        os.chmod(destination, stat.S_IMODE(member.mode) or 0o600)
    else:
        destination.mkdir(mode=stat.S_IMODE(member.mode) or 0o700, parents=True, exist_ok=True)
        if destination.is_symlink() or not destination.is_dir(): raise PermissionError(f"Unsafe restored directory: {destination}")
        os.chmod(destination, stat.S_IMODE(member.mode) or 0o700)


def _cdbm_stop_integrity_watchers() -> list[int]:
    stopped: list[int] = []
    for proc in pathlib.Path("/proc").iterdir() if pathlib.Path("/proc").is_dir() else []:
        if not proc.name.isdigit(): continue
        pid = int(proc.name)
        if pid in {os.getpid(), os.getppid()}:
            continue
        try:
            args = _proc_arguments(pid)
            if "--integrity-watch" not in args:
                continue
            env = (proc / "environ").read_bytes().split(b"\0")
            if f"DB_MANAGER_ROOT={PROJECT_ROOT}".encode() not in env:
                continue
            os.kill(pid, signal.SIGTERM)
            stopped.append(pid)
        except (OSError, ProcessLookupError, PermissionError):
            continue
    deadline = time.monotonic() + 5
    for pid in stopped:
        while time.monotonic() < deadline:
            try: os.kill(pid, 0)
            except ProcessLookupError: break
            time.sleep(0.05)
    return stopped


def _cdbm_restart_integrity_watcher() -> None:
    try:
        subprocess.Popen([str(SHELL_SCRIPT), "--integrity-watch"], stdin=subprocess.DEVNULL,
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True, close_fds=True)
    except OSError as exc:
        print(f"[CDBM-PROTECT] Watcher restart failed: {exc}. Restart the CLI to reactivate monitoring.", file=sys.stderr)


def _cdbm_bundle_restore(archive_path: pathlib.Path, include_keys: bool, force: bool) -> int:
    archive_path = archive_path.expanduser()
    if not archive_path.is_absolute(): archive_path = PROJECT_ROOT / archive_path
    if archive_path.is_symlink(): raise ValueError("The migration archive must be a regular, non-symlink file.")
    archive_path = archive_path.resolve(strict=True)
    if not archive_path.is_file(): raise ValueError("The migration archive must be a regular, non-symlink file.")
    active = _active_managed_processes()
    if active: raise RuntimeError("Stop managed processes before restoring an instance bundle: " + "; ".join(active))
    stage_parent = PROJECT_ROOT.parent
    if stage_parent.is_symlink() or not stage_parent.is_dir(): raise PermissionError("The project-root parent is unsafe.")
    with tarfile.open(archive_path, "r:gz") as tar:
        members = tar.getmembers()
        by_name: dict[str, tarfile.TarInfo] = {}
        for member in members:
            if member.name in by_name: raise ValueError(f"Duplicate archive member: {member.name}")
            by_name[member.name] = member
        for required in ("manifest.json", "manifest.sig", "manifest.pub"):
            if required not in by_name or not by_name[required].isfile(): raise ValueError(f"Migration archive is missing {required}.")
        manifest_data = tar.extractfile(by_name["manifest.json"]).read()
        if len(manifest_data) > 64 * 1024 * 1024: raise ValueError("Migration manifest exceeds the size limit.")
        manifest = json.loads(manifest_data.decode("utf-8", errors="strict"))
        if manifest.get("format") != "custom-db-manager-system-bundle" or manifest.get("format_version") != 1:
            raise ValueError("Unsupported migration bundle format.")
        signature = tar.extractfile(by_name["manifest.sig"]).read()
        public_data = tar.extractfile(by_name["manifest.pub"]).read()
        _cdbm_bundle_verify(_cdbm_json_canonical(manifest), signature, public_data)
        expected = {item["path"]: item for item in manifest.get("files", [])}
        try:
            executable_member = "project/" + SHELL_SCRIPT.relative_to(PROJECT_ROOT).as_posix()
        except ValueError:
            executable_member = "external/executable/" + SHELL_SCRIPT.name
        if executable_member in expected:
            running_hash = hashlib.sha256(SHELL_SCRIPT.read_bytes()).hexdigest()
            if not hmac.compare_digest(running_hash, str(expected[executable_member].get("sha256", ""))):
                raise ValueError("The archived executable differs from the running executable. Restore with the matching CDBM release file.")
        archive_payload_names = set(by_name) - {"manifest.json", "manifest.sig", "manifest.pub"}
        if set(expected) != archive_payload_names:
            raise ValueError("The archive member list does not match the signed manifest.")
        for name, record in expected.items():
            member = by_name[name]
            if member.isdir() != (record.get("kind") == "directory") or member.issym() != (record.get("kind") == "symlink") or (member.isfile() != (record.get("kind") == "file")):
                raise ValueError(f"Archive member type mismatch: {name}")
            if member.isfile():
                stream = tar.extractfile(member)
                digest = hashlib.sha256()
                size = 0
                for chunk in iter(lambda: stream.read(1024 * 1024), b""):
                    digest.update(chunk); size += len(chunk)
                if size != int(record.get("size", -1)) or not hmac.compare_digest(digest.hexdigest(), str(record.get("sha256", ""))):
                    raise ValueError(f"SHA-256 verification failed for {name}.")
            elif member.issym():
                link_data = os.fsencode(member.linkname)
                if not hmac.compare_digest(hashlib.sha256(link_data).hexdigest(), str(record.get("sha256", ""))):
                    raise ValueError(f"Symbolic-link verification failed for {name}.")
        escrow_member = by_name.get("key-escrow.bin")
        if escrow_member and not include_keys:
            raise ValueError("This bundle contains encrypted key escrow. Add --include-keys to restore it.")
        key_items: list[dict[str, str]] = []
        if escrow_member and include_keys:
            escrow_raw = tar.extractfile(escrow_member).read()
            header = b"CDBM-KEY-ESCROW-GCM-V1\n"
            if not escrow_raw.startswith(header): raise ValueError("The key escrow envelope is invalid.")
            password = getpass.getpass("Key escrow passphrase: ").encode("utf-8")
            clear_escrow = _aes_256_gcm(base64.b64decode(escrow_raw[len(header):].strip(), validate=True), password, decrypt=True)
            escrow = json.loads(clear_escrow.decode("utf-8", errors="strict"))
            if escrow.get("format") != "custom-db-manager-key-escrow" or escrow.get("version") != 1:
                raise ValueError("Unsupported key escrow format.")
            key_items = escrow.get("items", [])
        elif include_keys and manifest.get("key_escrow_included"):
            raise ValueError("The key escrow member is missing from this signed bundle.")
        if any(not item.get("path", "").startswith(("project/", "external/")) for item in key_items):
            raise ValueError("The key escrow contains a path outside the supported restore scope.")
        if any(not (name in {"project", "key-escrow.bin"} or name.startswith("project/") or name.startswith("external/")) for name in expected):
            raise ValueError("The signed bundle contains an unsupported restore path.")
        temporary_root = pathlib.Path(tempfile.mkdtemp(prefix=f".{PROJECT_ROOT.name}.bundle-restore-", dir=str(stage_parent)))
        stage_project = temporary_root / "project"
        external_stage = temporary_root / "external"
        symlink_entries: list[tuple[str, tarfile.TarInfo]] = []
        try:
            for name, record in sorted(expected.items(), key=lambda pair: (pair[0].count("/"), pair[0])):
                member = by_name[name]
                if member.issym():
                    symlink_entries.append((name, member))
                    continue
                if name.startswith("project/") or name == "project":
                    destination = stage_project if name == "project" else stage_project.joinpath(*pathlib.PurePosixPath(name).parts[1:])
                else:
                    destination = temporary_root.joinpath(*pathlib.PurePosixPath(name).parts)
                _cdbm_bundle_extract_member(tar, member, destination)
                with contextlib.suppress(OSError): os.utime(destination, (member.mtime, member.mtime), follow_symlinks=False)
            for name, member in symlink_entries:
                if name.startswith("project/"):
                    destination = stage_project.joinpath(*pathlib.PurePosixPath(name).parts[1:])
                else:
                    destination = temporary_root.joinpath(*pathlib.PurePosixPath(name).parts)
                destination.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                os.symlink(member.linkname, destination)
            if not stage_project.is_dir() or stage_project.is_symlink(): raise ValueError("The signed bundle does not contain a valid project root.")
            staged_vault_keys: list[tuple[pathlib.Path, bytes, int]] = []
            for item in key_items:
                relative = pathlib.PurePosixPath(item["path"])
                if relative.is_absolute() or ".." in relative.parts or not relative.parts:
                    raise ValueError("The key escrow contains an unsafe destination path.")
                payload = base64.b64decode(item["data_b64"], validate=True)
                if relative.parts[0] == "project":
                    destination = stage_project.joinpath(*relative.parts[1:])
                elif relative.parts[:2] in {("external", "integrity"), ("external", "vault"), ("external", "purge"), ("external", "api-logs")}:
                    destination = temporary_root.joinpath(*relative.parts)
                else:
                    raise ValueError(f"Unsupported key escrow target: {item['path']}")
                if destination.is_symlink(): raise PermissionError(f"Refusing to restore a key over a symbolic link: {destination}")
                destination.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                fd = os.open(destination, os.O_WRONLY | os.O_CREAT | os.O_EXCL | getattr(os, "O_NOFOLLOW", 0), int(item.get("mode", "384")))
                with os.fdopen(fd, "wb") as stream:
                    stream.write(payload); stream.flush(); os.fsync(stream.fileno())
                if relative.parts[:2] == ("external", "vault"):
                    staged_vault_keys.append((CDBM_VAULT_STATE_ROOT / relative.name, payload, 0o600))
            project_entries = list(stage_project.iterdir())
            if any(PROJECT_ROOT.iterdir()) if PROJECT_ROOT.is_dir() and not PROJECT_ROOT.is_symlink() else False:
                if not force: raise FileExistsError("The target project root is not empty. Use --force to replace the current instance.")
            elif PROJECT_ROOT.exists() and (PROJECT_ROOT.is_symlink() or not PROJECT_ROOT.is_dir()):
                raise PermissionError("The target project root is not a real directory.")
            global _CDBM_CONTROLLED_RESTORE
            _CDBM_CONTROLLED_RESTORE = True
            old_watchers = _cdbm_stop_integrity_watchers()
            history_root = _STATE_HOME / "custom-db-manager" / "restored-history" / (dt.datetime.now(dt.timezone.utc).strftime("%Y%m%dT%H%M%SZ") + "-" + uuid.uuid4().hex[:8])
            _cdbm_private_dir(history_root.parent)
            history_root.mkdir(mode=0o700)
            old_integrity = history_root / "local-integrity"
            if cdbm_protect_state_root.exists():
                os.replace(cdbm_protect_state_root, old_integrity)
            backup_root = temporary_root / "previous-project"
            external_moves: list[tuple[pathlib.Path, pathlib.Path, pathlib.Path | None]] = []
            installed = False
            try:
                if PROJECT_ROOT.exists(): os.replace(PROJECT_ROOT, backup_root)
                os.replace(stage_project, PROJECT_ROOT)
                installed = True
                source_integrity = temporary_root / "external" / "integrity"
                if source_integrity.exists() and source_integrity.is_dir() and not source_integrity.is_symlink():
                    os.replace(source_integrity, history_root / "source-integrity")
                source_purge = temporary_root / "external" / "purge"
                if source_purge.exists() and source_purge.is_dir() and not source_purge.is_symlink():
                    os.replace(source_purge, history_root / "source-purge")
                external_specs = (
                    ("vault", CDBM_VAULT_STATE_ROOT, temporary_root / "external" / "vault", True),
                    ("purge", CDBM_PURGE_STATE_ROOT, None, False),
                    ("api-logs", CDBM_API_LOG_STATE_ROOT, temporary_root / "external" / "api-logs", True),
                )
                for label, target_path, source_path, install_source in external_specs:
                    if target_path.exists():
                        if target_path.is_symlink() or not target_path.is_dir():
                            raise PermissionError(f"The local external {label} state path is unsafe.")
                        backup_path = history_root / f"local-{label}"
                        os.replace(target_path, backup_path)
                        external_moves.append((target_path, backup_path, None))
                    if install_source and source_path is not None and source_path.exists():
                        if source_path.is_symlink() or not source_path.is_dir():
                            raise PermissionError(f"The bundle external {label} state path is unsafe.")
                        target_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                        os.replace(source_path, target_path)
                        external_moves.append((target_path, source_path, source_path))
                source_purge_exclusions: list[str] = []
                archived_exclusions = history_root / "source-purge" / "exclusions.json"
                if archived_exclusions.is_file() and not archived_exclusions.is_symlink():
                    try:
                        old_envelope = json.loads(archived_exclusions.read_text(encoding="utf-8", errors="strict"))
                        old_payload = old_envelope.get("payload", {}) if isinstance(old_envelope, dict) else {}
                        old_paths = old_payload.get("paths", []) if isinstance(old_payload, dict) else []
                        if isinstance(old_paths, list):
                            for old_path in old_paths:
                                if not isinstance(old_path, str): continue
                                try:
                                    normalized = _cdbm_purge_normalize_relative(old_path)
                                    parts = pathlib.PurePosixPath(normalized).parts
                                    if parts and not any(part in _CDBM_PURGE_BUILTIN_EXCLUSIONS for part in parts):
                                        source_purge_exclusions.append(normalized)
                                except (ValueError, TypeError):
                                    continue
                    except (OSError, ValueError, json.JSONDecodeError):
                        source_purge_exclusions = []
                _cdbm_purge_store(CDBM_PURGE_STATE_ROOT / "exclusions.json", {
                    "version": APP_VERSION, "project_root_id": _PROJECT_ROOT_ID,
                    "paths": sorted(set(source_purge_exclusions))
                })
                for vault_target, vault_payload, vault_mode in staged_vault_keys:
                    _cdbm_atomic_raw_write(vault_target, vault_payload, vault_mode)
                signing_private = CDBM_VAULT_STATE_ROOT / "bundle-signing.key"
                if signing_private.is_file() and not signing_private.is_symlink():
                    exported = subprocess.run(["openssl", "pkey", "-in", str(signing_private), "-pubout", "-out", str(CDBM_VAULT_STATE_ROOT / "bundle-signing.pub")], capture_output=True, check=False)
                    if exported.returncode:
                        raise RuntimeError("The restored Ed25519 signing key could not regenerate its public key.")
                    os.chmod(CDBM_VAULT_STATE_ROOT / "bundle-signing.pub", 0o600)
                sidecar = SHELL_SCRIPT.with_name(SHELL_SCRIPT.name + ".root")
                archived_sidecar = temporary_root / "external" / "sidecar" / sidecar.name
                if SHELL_SCRIPT.name == "cdbm" or sidecar.exists() or archived_sidecar.is_file():
                    _cdbm_atomic_raw_write(sidecar, (str(PROJECT_ROOT) + "\n").encode("utf-8"), 0o600)
                cdbm_bootstrap_initialize(repair=False, announce=False, preserve_modes=True)
                _cdbm_restart_integrity_watcher()
                if backup_root.exists(): shutil.rmtree(backup_root)
                print(f"[CDBM-VAULT] Restored and SHA-256 verified {len(expected)} bundle entries to {PROJECT_ROOT}.")
                print("[CDBM-PROTECT] A new canonical baseline was sealed for the restored project root.")
                if manifest.get("omitted_key_paths"):
                    print(f"[CDBM-VAULT] The source bundle omitted {len(manifest['omitted_key_paths'])} private key files; restore them from an independent secure copy if required.")
                return 0
            except Exception:
                for target_path, backup_or_source, source_path in reversed(external_moves):
                    if source_path is not None:
                        if target_path.exists() and not target_path.is_symlink():
                            with contextlib.suppress(OSError): os.replace(target_path, source_path)
                    elif target_path.exists() and not target_path.is_symlink():
                        with contextlib.suppress(OSError): shutil.rmtree(target_path)
                for target_path, backup_path, source_path in reversed(external_moves):
                    if source_path is None and backup_path.exists() and not target_path.exists():
                        with contextlib.suppress(OSError): os.replace(backup_path, target_path)
                if installed and PROJECT_ROOT.exists():
                    shutil.rmtree(PROJECT_ROOT)
                if backup_root.exists(): os.replace(backup_root, PROJECT_ROOT)
                if old_integrity.exists() and not cdbm_protect_state_root.exists():
                    os.replace(old_integrity, cdbm_protect_state_root)
                _cdbm_restart_integrity_watcher()
                raise
        finally:
            _CDBM_CONTROLLED_RESTORE = False
            with contextlib.suppress(OSError): shutil.rmtree(temporary_root)


def system_bundle_command(args: list[str]) -> int:
    if len(args) < 2: raise ValueError("Usage: system_bundle <export|restore> <archive-path> [--include-keys] [--force].")
    action = args[0].lower()
    path = pathlib.Path(args[1])
    flags = set(args[2:])
    if flags - {"--include-keys", "--force"}:
        raise ValueError("Supported system_bundle flags are --include-keys and --force.")
    if action not in {"export", "restore"}:
        raise ValueError("Usage: system_bundle <export|restore> <archive-path> [--include-keys] [--force].")
    if action == "export":
        return _cdbm_bundle_export(path, "--include-keys" in flags, "--force" in flags)
    return _cdbm_bundle_restore(path, "--include-keys" in flags, "--force" in flags)


def cdbm_bootstrap_initialize(repair: bool = True, announce: bool = True, preserve_modes: bool = False) -> str:
    with cdbm_protect_operation("bootstrap-and-addon-repair"):
        return _cdbm_bootstrap_initialize_impl(repair, announce, preserve_modes)


def _cdbm_bootstrap_initialize_impl(repair: bool = True, announce: bool = True, preserve_modes: bool = False) -> str:
    _runtime_authorize_write()
    _cdbm_vault_recover_rotation()
    for path in (ROOT, DB_ROOT, ROOT / "runtime", ROOT / "runtime" / "history", ADDON_ROOT):
        existed = path.exists()
        if path.is_symlink(): raise PermissionError(f"Bootstrap path must not be a symbolic link: {path}")
        path.mkdir(mode=0o700, parents=True, exist_ok=True)
        if not path.is_dir(): raise PermissionError(f"Bootstrap path is not a directory: {path}")
        if not preserve_modes or not existed:
            os.chmod(path, 0o700)
    history_path = ROOT / "runtime" / ".cli_history"
    history_existed = history_path.exists()
    if history_path.is_symlink() or (history_existed and not history_path.is_file()):
        raise PermissionError("The global CLI history path is unsafe.")
    fd = os.open(history_path, os.O_WRONLY | os.O_CREAT | os.O_APPEND | getattr(os, "O_NOFOLLOW", 0), 0o600)
    os.close(fd)
    if not preserve_modes or not history_existed:
        os.chmod(history_path, 0o600)
    if repair:
        _auto_repair_workspace()
    guard = cdbm_protect_guard()
    guard.close()
    notice = "[CDBM-PROTECT] ACTIVE — bootstrap completed and the initial project-root baseline is sealed."
    if announce: print(notice, flush=True)
    return notice

def addon_secret_command(addon_id: str, action: str, key: str | None = None,
                         secret_value: str | None = None, database: str | None = None) -> None:
    addon_id = _addon_id(addon_id)
    _addon_state_entry(addon_id)
    action = str(action).lower()
    if action not in {"add", "remove", "list"}: raise ValueError("Usage: addon_secret <name> <add|remove|list> [key]")
    records = _addon_secret_records(addon_id)
    if action == "list":
        if key: raise ValueError("Usage: addon_secret <name> list")
        print(f"{BOLD}{CYAN}Encrypted secrets for '{addon_id}'{RESET}")
        if not records: print("  (No addon secrets stored)")
        for item, value in sorted(records.items()):
            fingerprint = hashlib.sha256(value.encode("utf-8")).hexdigest()[:12]
            print(f"  - {item}: sha256:{fingerprint}")
        return
    if not key or not re.fullmatch(r"[A-Za-z][A-Za-z0-9_.-]{0,63}", key):
        raise ValueError("Addon secret keys must start with a letter and use up to 64 letters, numbers, '.', '_' or '-'.")
    if action == "add":
        value = secret_value if secret_value is not None else getpass.getpass(f"Secret value for '{key}': ")
        if not value: raise ValueError("Addon secret value cannot be empty.")
        if len(value.encode("utf-8")) > 4096: raise ValueError("Addon secret value exceeds 4096 UTF-8 bytes.")
        records[key] = value
        _addon_secret_write(addon_id, records)
        _addon_audit("addon.secret_added", {"addon_id": addon_id, "key_id": key}, database)
        cprint(f"Addon secret '{key}' stored successfully.")
    else:
        if key not in records: raise FileNotFoundError(f"Addon secret '{key}' does not exist.")
        del records[key]
        _addon_secret_write(addon_id, records)
        _addon_audit("addon.secret_removed", {"addon_id": addon_id, "key_id": key}, database)
        cprint(f"Addon secret '{key}' removed successfully.")


def _addon_secret_get(addon_id: str, key: str, permissions: set[str]) -> _CDBMSecretBuffer:
    if "secret.read" not in _addon_expand_permissions(permissions): raise PermissionError("Addon did not declare the secret.read permission.")
    records = _addon_secret_records(addon_id)
    try:
        if key not in records: raise KeyError(f"Addon secret '{key}' does not exist.")
        value = records.pop(key)
    finally:
        records.clear()
        del records
    buffer = bytearray(value, "utf-8")
    del value
    return _cdbm_secret_register_buffer(buffer)


def _addon_secret_reference(addon_id: str, key: str, permissions: set[str]) -> str:
    if "secret.read" not in _addon_expand_permissions(permissions):
        raise PermissionError("Addon did not declare the secret.read permission.")
    addon_id = _addon_id(addon_id)
    path = _addon_secret_store_path(addon_id)
    if path.is_symlink():
        raise RuntimeError("Addon secret store must not be a symbolic link.")
    records = _addon_secret_records(addon_id)
    try:
        if key not in records:
            raise KeyError(f"Addon secret '{key}' does not exist.")
    finally:
        records.clear()
        del records
    state = _cdbm_secret_state()
    if state is None:
        state = {"depth": 0, "buffers": [], "transport_buffers": [], "references": {}}
        _CDBM_SECRET_LOCAL.state = state
    token = "cdbm-sec-ref:" + secrets.token_urlsafe(36)
    state["references"][token] = {"addon_id": addon_id, "key": key, "vault_path": str(path.resolve(strict=True))}
    return token


def _cdbm_resolve_secret_reference(token: str) -> _CDBMSecretBuffer:
    state = _cdbm_secret_state()
    reference = state.get("references", {}).get(token) if state else None
    if not isinstance(reference, dict):
        raise PermissionError("Secret reference token is unknown, expired, or outside its originating execution context.")
    addon_id = _addon_id(str(reference.get("addon_id", "")))
    path = _addon_secret_store_path(addon_id)
    if path.is_symlink() or str(path.resolve(strict=True)) != str(reference.get("vault_path", "")):
        raise PermissionError("Secret reference vault binding is invalid.")
    records = _addon_secret_records(addon_id)
    key = str(reference.get("key", ""))
    try:
        if key not in records:
            raise KeyError("The referenced addon secret is no longer available.")
        value = records.pop(key)
    finally:
        records.clear()
        del records
    buffer = bytearray(value, "utf-8")
    del value
    return _cdbm_secret_register_buffer(buffer, transport=True)


def _cdbm_resolve_secret_text(value: Any) -> str:
    text = str(value)
    def replace(match: re.Match[str]) -> str:
        buffer = _cdbm_resolve_secret_reference(match.group(0))
        return str(buffer)
    return _CDBM_SECRET_TOKEN_PATTERN.sub(replace, text)


def _cdbm_resolve_secret_object(value: Any) -> Any:
    if isinstance(value, str):
        return _cdbm_resolve_secret_text(value)
    if isinstance(value, dict):
        return {str(key): _cdbm_resolve_secret_object(item) for key, item in value.items()}
    if isinstance(value, list):
        return [_cdbm_resolve_secret_object(item) for item in value]
    if isinstance(value, tuple):
        return tuple(_cdbm_resolve_secret_object(item) for item in value)
    return value


def _cdbm_clear_resolved_value(value: Any) -> None:
    if isinstance(value, dict):
        for item in list(value.values()):
            _cdbm_clear_resolved_value(item)
        value.clear()
    elif isinstance(value, list):
        for item in value:
            _cdbm_clear_resolved_value(item)
        value.clear()
    elif isinstance(value, tuple):
        for item in value:
            _cdbm_clear_resolved_value(item)
    elif isinstance(value, bytearray):
        value[:] = b"\x00" * len(value)


def addon_configs(addon_id: str, args: list[str], database: str | None = None) -> None:
    addon_id = _addon_id(addon_id)
    _addon_state_entry(addon_id)
    if len(args) > 2: raise ValueError("Usage: addon_configs <name> [key] [value]")
    path = _addon_dir(addon_id) / "config.json"
    if path.is_symlink(): raise RuntimeError("Addon configuration must not be a symbolic link.")
    config = _read_json_object(path) if path.is_file() else {}
    if not args:
        print(json.dumps(config, ensure_ascii=False, indent=2))
        return
    key = args[0]
    if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_.-]{0,63}", key): raise ValueError("Invalid addon configuration key.")
    if len(args) == 1:
        print(json.dumps({key: config.get(key)}, ensure_ascii=False, indent=2))
        return
    try: value = json.loads(args[1])
    except json.JSONDecodeError: value = args[1]
    config[key] = value
    cdbm_engine_atomic_write_json(path, config, 0o600)
    os.chmod(path, 0o600)
    _addon_audit("addon.config_updated", {"addon_id": addon_id, "key": key}, database)
    cprint(f"Configuration key '{key}' updated for addon '{addon_id}'.")


def _addon_context(addon_id: str, permissions: set[str], config: dict[str, Any],
                   stop_event: threading.Event | None = None, database: str | None = None,
                   destination: dict[str, Any] | None = None) -> dict[str, Any]:
    context: dict[str, Any] = {
        "addon_id": addon_id, "engine_version": APP_VERSION, "permissions": sorted(permissions),
        "config": config, "database": database, "destination": destination or {},
        "get_secret": lambda key: _addon_secret_get(addon_id, str(key), permissions),
        "execute": lambda target_db, command, args: _addon_execute_command(permissions, str(target_db), str(command), args),
    }
    if stop_event is not None:
        context.update({
            "should_stop": lambda: stop_event.is_set(),
            "wait": lambda seconds=1.0: stop_event.wait(max(0.0, min(float(seconds), 60.0))),
            "poll_events": lambda timeout=1.0, limit=100: _addon_poll_events(addon_id, timeout, limit, stop_event),
        })
    return context


def _addon_execute_command(permissions: set[str], database: str, command: str, args: Any) -> str:
    database = valid_name(database, "database name")
    if not (DB_ROOT / database / f"{database}.db").is_file(): raise FileNotFoundError(f"Database '{database}' does not exist.")
    if not isinstance(args, (list, tuple)) or any(not isinstance(item, str) for item in args):
        raise ValueError("Addon command arguments must be a list of strings.")
    command = command.strip()
    argument = args[0].lower() if args else ""
    operation_map = {
        "create_database": "database.create", "drop_database": "database.drop", "rename_database": "database.rename",
        "show_databases": "database.list", "describe": "database.describe", "dump_db": "database.dump", "use": "database.use",
        "create_table": "table.create", "drop_table": "table.drop", "rename_table": "table.rename", "show_tables": "table.list",
        "create_column": "column.create", "drop_column": "column.drop", "rename_column": "column.rename", "show_columns": "column.list",
        "insert_into": "record.insert", "select_from": "record.select", "search": "record.search",
        "update": "record.update", "delete_from": "record.delete_all", "delete_record": "record.delete_matching",
        "import": "data.import", "export": "data.export", "backup": "backup.create", "backups": "backup.list",
        "backup_restore": "backup.restore", "backup_delete": "backup.delete", "backup_schedule": "backup.schedule",
        "backup_configs": "backup.configure", "api_status": "api.status", "api_start": "api.start",
        "api_stop": "api.stop", "api_delete": "api.delete", "api_request": "api.request", "api_setup": "api.setup",
        "api_edit": "api.edit", "api_permissions": "api.permissions", "webhook_list": "webhook.list",
        "webhook_status": "webhook.status", "webhook_start": "webhook.start", "webhook_stop": "webhook.stop",
        "webhook_delete": "webhook.delete", "webhook_test": "webhook.test", "webhook_setup": "webhook.setup",
        "webhook_edit": "webhook.edit", "webhook_configs": "webhook.configure", "webhook_events": "webhook.events",
        "conn_status": "conn.status", "conn_delete": "conn.delete", "conn_test": "conn.test", "conn_setup": "conn.setup",
        "conn_edit": "conn.edit", "conn_configs": "conn.configure", "conn_list": "conn.list",
        "addon_list": "addon.list", "addon_status": "addon.status", "addon_start": "addon.start",
        "addon_stop": "addon.stop", "addon_delete": "addon.delete", "addon_install": "addon.install",
        "addon_enable": "addon.enable", "addon_disable": "addon.disable", "addon_configs": "addon.configure",
        "server_list": "server.list", "server_status": "server.status", "server_setup": "server.setup",
        "server_edit": "server.edit", "server_delete": "server.delete", "server_configs": "server.configure",
        "server_cli": "server.cli", "server_logs": "server.logs",
        "system_terminate": "system.terminate", "system_process": "system.process_list", "storage_usage": "system.storage_usage",
        "create_dir": "directory.create", "drop_dir": "directory.drop", "move_dir": "directory.move",
        "rename_dir": "directory.rename", "show_dir": "directory.show", "config_dir": "directory.configure",
        "create_file": "file.create", "drop_file": "file.drop", "move_file": "file.move",
        "rename_file": "file.rename", "show_files": "file.show", "edit_file": "file.edit", "config_files": "file.configure",
    }
    required = operation_map.get(command)
    if command == "index" and len(args) == 2:
        required = {"on": "index.enable", "off": "index.disable", "rebuild": "index.rebuild", "status": "index.status"}.get(args[1].lower())
    elif command == "api_key" and args:
        required = {"add": "api.key_add", "remove": "api.key_remove", "list": "api.key_list"}.get(args[0].lower())
    elif command == "webhook_secret" and args:
        required = {"add": "webhook.secret_add", "remove": "webhook.secret_remove", "list": "webhook.secret_list"}.get(args[0].lower())
    elif command == "conn_secret" and args:
        required = {"add": "conn.secret_add", "remove": "conn.secret_remove", "list": "conn.secret_list"}.get(args[0].lower())
    elif command == "server_secret" and args:
        required = {"add": "server.secret_add", "remove": "server.secret_remove", "list": "server.secret_list"}.get(args[0].lower())
    elif command == "addon_secret" and len(args) >= 2:
        required = {"add": "addon.secret_add", "remove": "addon.secret_remove", "list": "addon.secret_list"}.get(args[1].lower())
    elif command == "system_process" and args and args[0].lower() == "kill":
        required = "system.process_kill"
    expanded = _addon_expand_permissions(permissions)
    if not required or required not in expanded:
        raise PermissionError(f"Addon command '{command}' is outside its declared granular permission allow-list.")
    output = io.StringIO()
    with contextlib.redirect_stdout(output):
        result = dispatch(database, command, shlex.join(list(args)))
    if result != 0: raise RuntimeError(output.getvalue().strip() or f"Addon command '{command}' failed.")
    return output.getvalue()


def _addon_event_queue_path(addon_id: str) -> pathlib.Path:
    return _addon_dir(addon_id) / "events.jsonl"


def _addon_event_matches(selectors: Any, event: str) -> bool:
    if not isinstance(selectors, list): selectors = _ADDON_DEFAULT_EVENTS
    if not selectors: return False
    for selector in selectors:
        if not isinstance(selector, str): continue
        if selector == "*" or selector == event or (selector.endswith(".*") and event.startswith(selector[:-1])):
            return True
    return False


def _addon_enqueue_worker_event(database: str, event: str, payload: dict[str, Any]) -> None:
    try:
        registry = _addon_registry_read()
        for addon_id, entry in registry["addons"].items():
            if not isinstance(entry, dict) or not entry.get("enabled") or "bot.worker" not in entry.get("permissions", []):
                continue
            if not _addon_event_matches((_read_json_object(_addon_dir(addon_id) / "config.json").get("events", _ADDON_DEFAULT_EVENTS)), event):
                continue
            queue = _addon_event_queue_path(addon_id)
            lock = queue.with_suffix(".lock")
            with cdbm_engine_file_lock(lock):
                queue.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
                existing = queue.read_bytes() if queue.exists() and not queue.is_symlink() else b""
                line = json.dumps({"event": event, "database": database, "timestamp": dt.datetime.now(dt.timezone.utc).isoformat(),
                                   "data": payload.get("data", {})}, ensure_ascii=False, separators=(",", ":")).encode("utf-8") + b"\n"
                combined = existing + line
                if len(combined) > 2 * 1024 * 1024:
                    combined = b"\n".join(combined.splitlines()[-5000:]) + b"\n"
                cdbm_engine_atomic_write_bytes(queue, combined, 0o600)
    except Exception:
        return


def _addon_poll_events(addon_id: str, timeout: float = 1.0, limit: int = 100,
                       stop_event: threading.Event | None = None) -> list[dict[str, Any]]:
    deadline = time.monotonic() + max(0.0, min(float(timeout), 60.0))
    queue = _addon_event_queue_path(addon_id)
    while True:
        try:
            with cdbm_engine_file_lock(queue.with_suffix(".lock")):
                raw_lines = queue.read_bytes().splitlines() if queue.exists() and not queue.is_symlink() else []
                batch, remaining = raw_lines[:max(1, min(int(limit), 500))], raw_lines[max(1, min(int(limit), 500)):]
                if batch:
                    cdbm_engine_atomic_write_bytes(queue, b"".join(line + b"\n" for line in remaining), 0o600)
            if batch:
                result = []
                for line in batch:
                    try:
                        item = json.loads(line.decode("utf-8"))
                        if isinstance(item, dict): result.append(item)
                    except Exception: continue
                return result
        except Exception:
            return []
        if (stop_event and stop_event.is_set()) or time.monotonic() >= deadline: return []
        time.sleep(0.1)


class NativeAddonError(RuntimeError):
    pass


class NativeAddonCancelled(NativeAddonError):
    pass


class _NativeReturn(Exception):
    def __init__(self, value: Any = None): self.value = value


class _NativeBreak(Exception):
    pass


class _NativeContinue(Exception):
    pass


class _NativeThrow(Exception):
    pass


class _NativeScope:
    def __init__(self, parent: "_NativeScope | None" = None):
        self.parent = parent
        self.values: dict[str, Any] = {}
        self.constants: set[str] = set()

    def get(self, name: str) -> Any:
        if name in self.values: return self.values[name]
        if self.parent is not None: return self.parent.get(name)
        raise NameError(f"Native addon variable '{name}' is not defined.")

    def define(self, name: str, value: Any, constant: bool = False) -> None:
        if name in self.values: raise NativeAddonError(f"Variable '{name}' is already defined in this scope.")
        self.values[name] = value
        if constant: self.constants.add(name)

    def assign(self, name: str, value: Any) -> None:
        if name in self.values:
            if name in self.constants: raise NativeAddonError(f"Constant '{name}' cannot be reassigned.")
            self.values[name] = value
            return
        if self.parent is not None:
            try:
                self.parent.get(name)
            except NameError:
                pass
            else:
                self.parent.assign(name, value)
                return
        self.values[name] = value


class _NativeCallable:
    def __init__(self, callback: Any, name: str):
        self.callback = callback
        self.name = name

    def __call__(self, *args: Any, **kwargs: Any) -> Any:
        return self.callback(*args, **kwargs)


class _NativeNamespace:
    def __init__(self, values: dict[str, Any]): self.values = values

    def get(self, name: str) -> Any:
        if name.startswith("_") or name not in self.values:
            raise AttributeError(f"Native action '{name}' is not available.")
        return self.values[name]


_NATIVE_TOKEN_RE = re.compile(
    r"(?P<space>\s+)|(?P<comment>\#[^\n]*)|(?P<string>\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*')|"
    r"(?P<number>\d+(?:\.\d+)?)|(?P<identifier>[A-Za-z_][A-Za-z0-9_]*)|"
    r"(?P<operator>==|!=|<=|>=|&&|\|\||\*\*|//|[{}()\[\],;:.=+*/%<>!-])"
)


def _native_tokens(source: str) -> list[str]:
    tokens: list[str] = []
    position = 0
    for match in _NATIVE_TOKEN_RE.finditer(source):
        if match.start() != position:
            raise NativeAddonError(f"Unsupported native language token at character {position}.")
        position = match.end()
        if match.lastgroup in {"space", "comment"}: continue
        token = match.group()
        tokens.append(token)
    if position != len(source):
        raise NativeAddonError(f"Unsupported native language token at character {position}.")
    return tokens


class _NativeParser:
    HOOKS = {"on_event", "on_webhook", "on_cli_command", "on_worker_tick"}

    def __init__(self, source: str):
        self.tokens = _native_tokens(source)
        self.index = 0
        self.functions: dict[str, dict[str, Any]] = {}
        self.hooks: list[dict[str, Any]] = []

    def peek(self, offset: int = 0) -> str:
        index = self.index + offset
        return self.tokens[index] if index < len(self.tokens) else ""

    def take(self, expected: str | None = None) -> str:
        token = self.peek()
        if not token: raise NativeAddonError("Unexpected end of native addon source.")
        if expected is not None and token != expected:
            raise NativeAddonError(f"Expected '{expected}' but found '{token}'.")
        self.index += 1
        return token

    def _consume_group(self, opening: str, closing: str) -> list[str]:
        self.take(opening)
        result: list[str] = []
        depth = 1
        while self.peek():
            token = self.take()
            if token == opening: depth += 1
            elif token == closing:
                depth -= 1
                if depth == 0: return result
            result.append(token)
        raise NativeAddonError(f"Unterminated '{opening}' group.")

    def _split_top_level(self, tokens: list[str], separator: str = ",") -> list[list[str]]:
        result: list[list[str]] = []
        current: list[str] = []
        depth = 0
        for token in tokens:
            if token in ("(", "[", "{"): depth += 1
            elif token in (")", "]", "}"): depth -= 1
            if token == separator and depth == 0:
                result.append(current); current = []
            else: current.append(token)
        if current or tokens: result.append(current)
        return result

    def _expr_from_tokens(self, tokens: list[str]) -> str:
        if not tokens: return "None"
        converted = []
        for token in tokens:
            if token == "&&": converted.append("and")
            elif token == "||": converted.append("or")
            elif token == "!": converted.append("not")
            elif token == "true": converted.append("True")
            elif token == "false": converted.append("False")
            elif token == "null": converted.append("None")
            else: converted.append(token)
        return " ".join(converted)

    def _until(self, terminators: set[str]) -> list[str]:
        result: list[str] = []
        depth = 0
        while self.peek():
            token = self.peek()
            if depth == 0 and token in terminators: break
            token = self.take()
            if token in ("(", "[", "{"): depth += 1
            elif token in (")", "]", "}"): depth -= 1
            result.append(token)
        return result

    def _parse_params(self, tokens: list[str]) -> list[tuple[str, str | None]]:
        params: list[tuple[str, str | None]] = []
        for item in self._split_top_level(tokens):
            if not item: continue
            if "=" in item:
                pos = item.index("=")
                name_tokens, default_tokens = item[:pos], item[pos + 1:]
            else: name_tokens, default_tokens = item, []
            if len(name_tokens) != 1 or not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name_tokens[0]):
                raise NativeAddonError("Function parameters must be simple variable names.")
            params.append((name_tokens[0], self._expr_from_tokens(default_tokens) if default_tokens else None))
        names = [name for name, _ in params]
        if len(names) != len(set(names)): raise NativeAddonError("Function parameters must be unique.")
        return params

    def parse(self) -> dict[str, Any]:
        while self.peek():
            if self.peek() == "fn":
                self._parse_function()
            elif self.peek() in self.HOOKS:
                self._parse_hook()
            else:
                raise NativeAddonError(f"Only function and event-hook declarations are allowed at top level; found '{self.peek()}'.")
        if not self.functions:
            raise NativeAddonError("Native addon source must declare at least one function.")
        return {"functions": self.functions, "hooks": self.hooks}

    def _parse_function(self) -> None:
        self.take("fn")
        name = self.take()
        if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name): raise NativeAddonError("Invalid native function name.")
        params = self._parse_params(self._consume_group("(", ")"))
        body = self._parse_block()
        if name in self.functions: raise NativeAddonError(f"Function '{name}' is declared more than once.")
        self.functions[name] = {"params": params, "body": body}

    def _parse_hook(self) -> None:
        kind = self.take()
        args = self._consume_group("(", ")") if self.peek() == "(" else []
        filter_expression = self._expr_from_tokens(args) if args else "null"
        body = self._parse_block()
        name = f"__{kind}_{len(self.hooks)}"
        self.functions[name] = {"params": [("context", None), ("payload", None)], "body": body}
        self.hooks.append({"kind": kind, "filter": filter_expression, "function": name})

    def _parse_block(self) -> list[dict[str, Any]]:
        self.take("{")
        body: list[dict[str, Any]] = []
        while self.peek() and self.peek() != "}":
            body.append(self._parse_statement())
        self.take("}")
        if self.peek() == ";": self.take(";")
        return body

    def _parse_statement(self) -> dict[str, Any]:
        if self.peek() == ";":
            self.take(";")
            return {"op": "expr", "value": "None"}
        keyword = self.peek()
        if keyword in {"let", "const", "set"}:
            self.take()
            name = self.take()
            if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", name): raise NativeAddonError("Variable names must be identifiers.")
            self.take("=")
            expression = self._expr_from_tokens(self._until({";", "}"}))
            if self.peek() == ";": self.take(";")
            return {"op": keyword, "name": name, "value": expression}
        if keyword == "if":
            self.take("if")
            condition = self._expr_from_tokens(self._consume_group("(", ")")) if self.peek() == "(" else self._expr_from_tokens(self._until({"{"}))
            branches = [(condition, self._parse_block())]
            while self.peek() == "elif":
                self.take("elif")
                condition = self._expr_from_tokens(self._consume_group("(", ")")) if self.peek() == "(" else self._expr_from_tokens(self._until({"{"}))
                branches.append((condition, self._parse_block()))
            otherwise = self._parse_block() if self.peek() == "else" and self.take("else") else None
            return {"op": "if", "branches": branches, "else": otherwise}
        if keyword == "for":
            self.take("for")
            variable = self.take()
            if not re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", variable): raise NativeAddonError("for loop target must be an identifier.")
            self.take("in")
            expression = self._expr_from_tokens(self._until({"{"}))
            return {"op": "for", "name": variable, "iterable": expression, "body": self._parse_block()}
        if keyword == "while":
            self.take("while")
            condition = self._expr_from_tokens(self._consume_group("(", ")"))
            return {"op": "while", "condition": condition, "body": self._parse_block()}
        if keyword == "try":
            self.take("try")
            body = self._parse_block()
            self.take("catch")
            error_name = "error"
            if self.peek() == "(":
                values = self._consume_group("(", ")")
                if values:
                    if len(values) != 1: raise NativeAddonError("catch accepts one error variable.")
                    error_name = values[0]
            return {"op": "try", "body": body, "name": error_name, "catch": self._parse_block()}
        if keyword == "throw":
            self.take("throw")
            expression = self._expr_from_tokens(self._until({";", "}"}))
            if self.peek() == ";": self.take(";")
            return {"op": "throw", "value": expression}
        if keyword == "return":
            self.take("return")
            expression = self._expr_from_tokens(self._until({";", "}"}))
            if self.peek() == ";": self.take(";")
            return {"op": "return", "value": expression}
        if keyword in {"break", "continue"}:
            self.take()
            if self.peek() == ";": self.take(";")
            return {"op": keyword}
        tokens = self._until({";", "}"})
        if self.peek() == ";": self.take(";")
        if not tokens: raise NativeAddonError("Empty native statement.")
        if len(tokens) >= 3 and re.fullmatch(r"[A-Za-z_][A-Za-z0-9_]*", tokens[0]) and tokens[1] == "=":
            return {"op": "assign", "name": tokens[0], "value": self._expr_from_tokens(tokens[2:])}
        return {"op": "expr", "value": self._expr_from_tokens(tokens)}


class _NativeFunction:
    def __init__(self, runtime: "NativeAddonRuntime", name: str):
        self.runtime, self.name = runtime, name

    def __call__(self, *args: Any, **kwargs: Any) -> Any:
        definition = self.runtime.program["functions"].get(self.name)
        if definition is None: raise NativeAddonError(f"Native function '{self.name}' does not exist.")
        params = definition["params"]
        if len(args) > len(params): raise TypeError(f"{self.name} accepts at most {len(params)} arguments.")
        scope = _NativeScope(self.runtime.global_scope)
        for index, (name, default) in enumerate(params):
            if index < len(args): value = args[index]
            elif name in kwargs: value = kwargs.pop(name)
            elif default is not None: value = self.runtime.evaluate(default, scope)
            else: raise TypeError(f"Missing required argument '{name}' for native function '{self.name}'.")
            scope.define(name, value)
        if kwargs: raise TypeError(f"Unexpected arguments for {self.name}: {', '.join(kwargs)}")
        self.runtime.call_depth += 1
        if self.runtime.call_depth > 64:
            self.runtime.call_depth -= 1
            raise NativeAddonError("Native addon recursion limit exceeded.")
        try:
            self.runtime.execute_block(definition["body"], scope)
        except _NativeReturn as returned:
            return returned.value
        finally:
            self.runtime.call_depth -= 1
        return None


class NativeAddonRuntime:
    MAX_STEPS = 100000
    MAX_LOOP_ITERATIONS = 10000

    def __init__(self, addon_id: str, source: str, permissions: set[str], context: dict[str, Any],
                 database: str | None = None, stop_event: threading.Event | None = None,
                 preapproved_cli_databases: set[str] | None = None):
        self.addon_id = addon_id
        self.permissions = _addon_expand_permissions(permissions)
        self.context = context
        self.database = database or str(context.get("database") or "none")
        self.stop_event = stop_event
        self.preapproved_cli_databases = set(preapproved_cli_databases or set())
        self.program = _NativeParser(source).parse()
        self.call_depth = 0
        self.steps = 0
        self.cli_commands: dict[str, tuple[str, str]] = {}
        self.cli_categories: list[str] = []
        self.cli_implicit_categories: list[str] = []
        self.cli_command_categories: dict[str, str] = {}
        self.cli_help: str | None = None
        self.global_scope = _NativeScope()
        self.global_scope.define("context", context)
        self.global_scope.define("payload", None)
        for name, callback in {
            "range": range, "len": len, "str": str, "int": int, "float": float, "bool": bool,
            "min": min, "max": max, "sum": sum, "sorted": sorted, "enumerate": enumerate,
            "zip": zip, "abs": abs, "round": round, "any": any, "all": all,
        }.items():
            self.global_scope.define(name, _NativeCallable(callback, name))
        self.global_scope.define("db", self._namespace({"use": self.db_use, "describe": self.db_describe}))
        self.global_scope.define("dir", self._namespace({"create": self.dir_create, "drop": self.dir_drop,
                                                            "move": self.dir_move, "rename": self.dir_rename,
                                                            "show": self.dir_show, "config": self.dir_config}))
        self.global_scope.define("secret", self._namespace({"get": self.secret_get,
                                                               "read": lambda key: self._native_operation("secret.read", key),
                                                               "ref": self.secret_ref}))
        self.global_scope.define("config", self._namespace({"get": self.config_get, "set": self.config_set}))
        self.global_scope.define("cli", self._namespace({"open": self.cli_open, "register_command": self.cli_register_command,
                                                            "register_category": self.cli_register_category,
                                                            "parse_args": self.cli_parse_args,
                                                            "set_help": self.cli_set_help, "print": self.cli_print,
                                                            "prompt": self.cli_prompt}))
        self.global_scope.define("state", self._namespace({"get": self.state_get, "set": self.state_set}))
        self.global_scope.define("worker", self._namespace({"poll_events": self.worker_poll_events,
                                                               "wait": self.worker_wait, "should_stop": self.worker_should_stop}))
        self.global_scope.define("bot", self._namespace({"worker": lambda *args: self._native_operation("bot.worker", *args)}))
        native_namespaces: dict[str, dict[str, str]] = {
            "database": {"create": "database.create", "drop": "database.drop", "rename": "database.rename", "list": "database.list", "describe": "database.describe", "dump": "database.dump", "use": "database.use"},
            "table": {"create": "table.create", "drop": "table.drop", "rename": "table.rename", "list": "table.list"},
            "column": {"create": "column.create", "drop": "column.drop", "rename": "column.rename", "list": "column.list"},
            "index": {"enable": "index.enable", "disable": "index.disable", "rebuild": "index.rebuild", "status": "index.status"},
            "record": {"insert": "record.insert", "select": "record.select", "search": "record.search", "update": "record.update", "delete_all": "record.delete_all", "delete_matching": "record.delete_matching"},
            "data": {"import": "data.import", "export": "data.export"},
            "backup": {"create": "backup.create", "list": "backup.list", "restore": "backup.restore", "delete": "backup.delete", "schedule": "backup.schedule", "configure": "backup.configure"},
            "api": {"status": "api.status", "start": "api.start", "stop": "api.stop", "delete": "api.delete", "request": "api.request", "setup": "api.setup", "edit": "api.edit", "permissions": "api.permissions", "key_add": "api.key_add", "key_remove": "api.key_remove", "key_list": "api.key_list"},
            "webhook": {"list": "webhook.list", "status": "webhook.status", "start": "webhook.start", "stop": "webhook.stop", "delete": "webhook.delete", "test": "webhook.test", "setup": "webhook.setup", "edit": "webhook.edit", "configure": "webhook.configure", "secret_add": "webhook.secret_add", "secret_remove": "webhook.secret_remove", "secret_list": "webhook.secret_list", "events": "webhook.events", "emit": "webhook.emit", "transform": "webhook.transform"},
            "conn": {"status": "conn.status", "delete": "conn.delete", "test": "conn.test", "setup": "conn.setup", "edit": "conn.edit", "configure": "conn.configure", "list": "conn.list", "secret_add": "conn.secret_add", "secret_remove": "conn.secret_remove", "secret_list": "conn.secret_list", "execute": "conn.execute"},
            "addon": {"list": "addon.list", "status": "addon.status", "start": "addon.start", "stop": "addon.stop", "delete": "addon.delete", "install": "addon.install", "enable": "addon.enable", "disable": "addon.disable", "configure": "addon.configure", "secret_add": "addon.secret_add", "secret_remove": "addon.secret_remove", "secret_list": "addon.secret_list", "config_read": "addon.config_read", "config_write": "addon.config_write", "cli": "addon.cli"},
            "system": {"terminate": "system.terminate", "process_list": "system.process_list", "process_kill": "system.process_kill", "storage_usage": "system.storage_usage"},
            "directory": {"create": "directory.create", "drop": "directory.drop", "move": "directory.move", "rename": "directory.rename", "show": "directory.show", "configure": "directory.configure"},
            "file": {"create": "file.create", "drop": "file.drop", "move": "file.move", "rename": "file.rename", "show": "file.show", "edit": "file.edit", "configure": "file.configure"},
        }
        for namespace_name, operations in native_namespaces.items():
            callbacks = {name: (lambda *args, _permission=permission: self._native_operation(_permission, *args))
                         for name, permission in operations.items()}
            if namespace_name == "database":
                callbacks["use"] = self.db_use
            elif namespace_name == "table":
                callbacks.update({"create": self.cdbm_engine_table_create, "drop": self.cdbm_engine_table_drop})
            elif namespace_name == "record":
                callbacks.update({"insert": self.record_insert, "select": self.record_select,
                                  "search": self.record_search, "update": self.record_update,
                                  "delete": self.record_delete})
            elif namespace_name == "directory":
                callbacks.update({"create": self.dir_create, "drop": self.dir_drop, "move": self.dir_move,
                                  "rename": self.dir_rename, "show": self.dir_show, "configure": self.dir_config})
            elif namespace_name == "file":
                callbacks.update({"create": self.file_create, "drop": self.file_drop, "move": self.file_move,
                                  "rename": self.file_rename, "show": self.file_show, "edit": self.file_edit,
                                  "configure": self.file_config, "config": self.file_config})
            self.global_scope.define(namespace_name, self._namespace(callbacks))
        for function_name in self.program["functions"]:
            self.global_scope.define(function_name, _NativeFunction(self, function_name))
        self._register_hook_commands()

    def _native_operation(self, permission: str, *args: Any) -> Any:
        self._require(permission)
        if permission == "webhook.emit":
            return self.webhook_emit(args[0] if args else "", args[1] if len(args) > 1 else None)
        if permission == "webhook.transform":
            return self.webhook_transform(args[0] if args else None, args[1] if len(args) > 1 else None)
        if permission == "secret.read":
            if not args: raise TypeError("secret.read requires a key.")
            return _addon_secret_get(self.addon_id, str(args[0]), self.permissions)
        if permission == "addon.config_read":
            return self.config_get(args[0] if args else "", args[1] if len(args) > 1 else None)
        if permission == "addon.config_write":
            if len(args) < 2: raise TypeError("addon.config_write requires a key and value.")
            return self.config_set(args[0], args[1])
        if permission == "addon.cli":
            return self.cli_open(args[0] if args else None)
        if permission == "bot.worker":
            return self.worker_poll_events(args[0] if args else 1.0, args[1] if len(args) > 1 else 100)
        command, action = CDBM_ADDON_OPERATION_PERMISSIONS[permission]
        if permission == "conn.execute":
            if len(args) < 2: raise TypeError("conn.execute requires a connection name and a remote command.")
            return cdbm_link_connection_execute(self.current_database(), str(args[0]), str(args[1]), [str(value) for value in args[2:]])
        if command is None:
            raise PermissionError(f"No native function is bound to the operation '{permission}'.")
        values = [str(value) for value in args]
        if permission == "index.enable": values.append("on")
        elif permission == "index.disable": values.append("off")
        elif permission in {"api.key_add", "api.key_remove", "api.key_list"}: values.insert(0, action.removeprefix("key_"))
        elif permission.startswith("webhook.secret_"): values.insert(0, action.removeprefix("secret_"))
        elif permission.startswith("conn.secret_"): values.insert(0, action.removeprefix("secret_"))
        elif permission.startswith("addon.secret_"): values.insert(1, action.removeprefix("secret_"))
        elif permission == "system.process_list": values = []
        elif permission == "system.process_kill": values.insert(0, "kill")
        if permission == "index.rebuild": values.append("rebuild")
        if permission == "index.status": values.append("status")
        global_commands = {"create_database", "drop_database", "rename_database", "show_databases", "storage_usage", "addon_list"}
        database = self.database
        if database == "none" and command not in global_commands:
            raise ValueError("The addon has no selected database; call database.use(<name>) first.")
        output = io.StringIO()
        with contextlib.redirect_stdout(output):
            result = dispatch(database, command, shlex.join(values))
        if result != 0: raise NativeAddonError(output.getvalue().strip() or f"Native operation '{permission}' failed.")
        text = output.getvalue().strip()
        if permission in {"database.list", "table.list", "column.list", "record.select", "record.search", "index.status",
                          "backup.list", "api.status", "webhook.list", "webhook.status", "conn.status", "conn.list",
                          "addon.list", "addon.status", "system.process_list", "system.storage_usage", "directory.show", "file.show"}:
            return text
        return text or True

    def _namespace(self, methods: dict[str, Any]) -> _NativeNamespace:
        return _NativeNamespace({name: _NativeCallable(callback, name) for name, callback in methods.items()})

    def _require(self, permission: str) -> None:
        if permission not in self.permissions:
            raise PermissionError(f"Addon '{self.addon_id}' did not declare the '{permission}' permission.")

    def _require_any(self, *permissions: str) -> None:
        if not (self.permissions & set(permissions)):
            joined = " or ".join(permissions)
            raise PermissionError(f"Addon '{self.addon_id}' must declare at least one of: {joined}.")

    def current_database(self) -> str:
        if self.database == "none": raise ValueError("The addon has no selected database; call db.use(<name>) first.")
        name = valid_name(self.database, "database name")
        if not (DB_ROOT / name / f"{name}.db").is_file(): raise FileNotFoundError(f"Database '{name}' does not exist.")
        return name

    def db_use(self, name: Any) -> str:
        self._require("database.use")
        candidate = valid_name(str(name), "database name")
        if not (DB_ROOT / candidate / f"{candidate}.db").is_file(): raise FileNotFoundError(f"Database '{candidate}' does not exist.")
        self.database = candidate
        self.context["database"] = candidate
        return candidate

    def db_describe(self) -> dict[str, Any]:
        self._require("database.describe")
        db = self.current_database()
        d = cdbm_engine_dirs(db)
        tables = []
        for folder in sorted((p for p in d["tables"].iterdir() if p.is_dir() and not p.is_symlink()), key=lambda p:p.name.casefold()):
            cols, rows, _ = cdbm_engine_read_table(db, folder.name)
            tables.append({"name": folder.name, "columns": cols, "record_count": len(rows)})
        return {"database": db, "tables": tables}

    def cdbm_engine_table_create(self, name: Any, columns: Any = None) -> str:
        self._require("table.create")
        db = self.current_database()
        cdbm_engine_table_create(db, [str(name)])
        if columns:
            cols = columns if isinstance(columns, list) else [x.strip() for x in str(columns).split(",") if x.strip()]
            if cols: cdbm_engine_column_create(db, [str(name), ",".join(str(x) for x in cols)])
        return str(name)

    def cdbm_engine_table_drop(self, name: Any) -> bool:
        self._require("table.drop")
        cdbm_engine_table_drop(self.current_database(), [str(name)])
        return True

    def record_insert(self, table_name: Any, values: Any) -> None:
        self._require("record.insert")
        if not isinstance(values, dict): raise TypeError("record.insert expects a key-value map as its second argument.")
        args = [str(table_name)]
        for key, value in values.items(): args.extend([str(key), str(value)])
        cdbm_engine_table_insert(self.current_database(), args)
        return None

    def record_select(self, table_name: Any, where: Any = None) -> list[dict[str, Any]]:
        self._require("record.select")
        db = self.current_database()
        columns, rows, _ = cdbm_engine_read_table(db, str(table_name))
        if where is not None:
            conditions = where if isinstance(where, dict) else {str(where).split("=",1)[0]: str(where).split("=",1)[1]}
            folder, _, _ = cdbm_engine_table_paths(db, str(table_name))
            rows = [row for row in rows if all(
                key in columns and row[columns.index(key)] in _cdbm_column_hash_candidates(db, folder, key, value)
                for key, value in conditions.items())]
        return [dict(zip(columns, row)) for row in rows]

    def record_search(self, table_name: Any, column: Any, value: Any) -> list[dict[str, Any]]:
        self._require("record.search")
        db = self.current_database()
        cols, rows, _ = cdbm_engine_read_table(db, str(table_name))
        matches = cdbm_engine_search_rows(db, str(table_name), str(column), str(value), cols, rows)
        return [dict(zip(cols, row)) for row in matches]

    def record_update(self, table_name: Any, column: Any, old: Any, new: Any) -> None:
        self._require("record.update")
        cdbm_engine_update_rows(self.current_database(), [str(table_name), str(column), str(old), str(new)])
        return None

    def record_delete(self, table_name: Any, column: Any = None, value: Any = None) -> None:
        if column is None:
            self._require("record.delete_all")
            cdbm_engine_delete_rows(self.current_database(), [str(table_name)])
        else:
            self._require("record.delete_matching")
            cdbm_engine_delete_record_rows(self.current_database(), [str(table_name), str(column), str(value)])
        return None

    def _filesystem(self, command: str, args: list[str], permission: str) -> Any:
        self._require(permission)
        db = self.current_database()
        output = io.StringIO()
        with cdbm_protect_operation("native-addon-filesystem-operation"), contextlib.redirect_stdout(output):
            code = _fs_command(db, command, [str(x) for x in args])
        if code != 0: raise NativeAddonError(output.getvalue() or f"Filesystem action '{command}' failed.")
        result = output.getvalue().strip()
        if command in {"show_dir", "config_dir", "show_files", "config_files"}:
            try: return json.loads(result) if result else {}
            except json.JSONDecodeError: return result
        return result

    def dir_create(self, path: Any, force: bool = False) -> Any: return self._filesystem("create_dir", [path] + (["--force"] if force else []), "directory.create")
    def dir_drop(self, path: Any, force: bool = False) -> Any: return self._filesystem("drop_dir", [path] + (["--force"] if force else []), "directory.drop")
    def dir_move(self, source: Any, destination: Any, force: bool = False) -> Any: return self._filesystem("move_dir", [source, destination] + (["--force"] if force else []), "directory.move")
    def dir_rename(self, source: Any, destination: Any, force: bool = False) -> Any: return self._filesystem("rename_dir", [source, destination] + (["--force"] if force else []), "directory.rename")
    def dir_show(self, path: Any = None, **filters: Any) -> Any:
        args = [] if path is None else [path]
        args.extend(f"--{key.replace('_','-')}={value}" if value is not True else f"--{key.replace('_','-')}" for key,value in filters.items())
        return self._filesystem("show_dir", args + ["--json"], "directory.show")
    def dir_config(self, path: Any = None, key: Any = None, value: Any = None, sync: Any = None) -> Any:
        args = [] if path is None else [path]
        if key is not None: args.append(str(key))
        if value is not None: args.append(str(value))
        if sync is not None: args.append(f"--sync={str(sync).lower()}")
        return self._filesystem("config_dir", args + ["--json"], "directory.configure")
    def file_create(self, path: Any, content: Any = "", force: bool = False) -> Any:
        return self._filesystem("create_file", [path, f"--content={content}"] + (["--force"] if force else []), "file.create")
    def file_drop(self, path: Any, force: bool = False) -> Any: return self._filesystem("drop_file", [path] + (["--force"] if force else []), "file.drop")
    def file_move(self, source: Any, destination: Any, force: bool = False) -> Any: return self._filesystem("move_file", [source, destination] + (["--force"] if force else []), "file.move")
    def file_rename(self, source: Any, destination: Any, force: bool = False) -> Any: return self._filesystem("rename_file", [source, destination] + (["--force"] if force else []), "file.rename")
    def file_show(self, path: Any = None, **filters: Any) -> Any:
        args = [] if path is None else [path]
        args.extend(f"--{key.replace('_','-')}={value}" if value is not True else f"--{key.replace('_','-')}" for key,value in filters.items())
        return self._filesystem("show_files", args + ["--json"], "file.show")
    def file_edit(self, path: Any, content: Any = None, append: Any = None, old: Any = None, new: Any = None, force: bool = False) -> Any:
        args = [path]
        if content is not None: args.append(f"--set={content}")
        elif append is not None: args.append(f"--append={append}")
        elif old is not None: args.extend([f"--replace={old}", str(new if new is not None else "")])
        if force: args.append("--force")
        return self._filesystem("edit_file", args, "file.edit")
    def file_config(self, path: Any = None, key: Any = None, value: Any = None, sync: Any = None) -> Any:
        args = [] if path is None else [path]
        if key is not None: args.append(str(key))
        if value is not None: args.append(str(value))
        if sync is not None: args.append(f"--sync={str(sync).lower()}")
        return self._filesystem("config_files", args + ["--json"], "file.configure")

    def webhook_emit(self, event: Any, payload: Any = None) -> bool:
        self._require("webhook.emit")
        db = self.current_database()
        data = payload if isinstance(payload, dict) else {"value": payload}
        emit_webhook_event(db, str(event), data)
        return True

    def webhook_transform(self, payload: Any, changes: Any = None) -> Any:
        self._require("webhook.transform")
        if changes is None: return payload
        if not isinstance(payload, dict) or not isinstance(changes, dict): raise TypeError("webhook.transform expects map values.")
        return {**payload, **changes}

    def secret_get(self, key: Any) -> _CDBMSecretBuffer:
        return _addon_secret_get(self.addon_id, str(key), self.permissions)

    def secret_ref(self, key: Any) -> str:
        return _addon_secret_reference(self.addon_id, str(key), self.permissions)

    def config_get(self, key: Any, default: Any = None) -> Any:
        self._require("addon.config_read")
        return self.context.get("config", {}).get(str(key), default)

    def config_set(self, key: Any, value: Any) -> Any:
        self._require("addon.config_write")
        config = self.context.get("config", {})
        config[str(key)] = value
        path = _addon_dir(self.addon_id) / "config.json"
        cdbm_engine_atomic_write_json(path, config, 0o600)
        self.context["config"] = config
        return value

    def cli_register_category(self, name: Any) -> bool:
        self._require("addon.cli")
        category = str(name).strip()
        if not re.fullmatch(r"[A-Za-z][A-Za-z0-9 _&/-]{0,47}", category) or category.casefold() == "uncategorized":
            raise ValueError("Invalid addon CLI category name.")
        if category not in self.cli_categories:
            self.cli_categories.append(category)
        return True

    def cli_register_command(self, name: Any, description_or_handler: Any, category: Any = None) -> bool:
        self._require("addon.cli")
        command = str(name).strip()
        if not re.fullmatch(r"[A-Za-z][A-Za-z0-9_-]{0,40}", command) or command in {"use", "clear", "exit", "quit", "help"}:
            raise ValueError("Invalid or reserved addon CLI command name.")
        hook_handler = None
        for hook in self.program["hooks"]:
            if hook["kind"] != "on_cli_command":
                continue
            try:
                selector = ast.literal_eval(hook["filter"])
            except Exception:
                selector = None
            if selector == command:
                hook_handler = hook["function"]
                break
        legacy_handler = str(description_or_handler) if isinstance(description_or_handler, str) else ""
        if legacy_handler in self.program["functions"]:
            handler = legacy_handler
            description = str(category or "Addon command")
            selected_category = "Uncategorized"
        else:
            if not hook_handler:
                raise ValueError(f"No @on_cli_command hook is registered for '{command}'.")
            handler = hook_handler
            description = str(description_or_handler or "Addon command")
            selected_category = str(category).strip() if category is not None and str(category).strip() else "Uncategorized"
            if selected_category != "Uncategorized" and selected_category not in self.cli_categories and selected_category not in self.cli_implicit_categories:
                self.cli_implicit_categories.append(selected_category)
        self.cli_commands[command] = (handler, description)
        self.cli_command_categories[command] = selected_category
        return True

    def cli_parse_args(self, payload: Any) -> dict[str, Any]:
        if isinstance(payload, str):
            values = shlex.split(payload)
        elif isinstance(payload, (list, tuple)):
            values = [str(item) for item in payload]
        else:
            raise TypeError("cli.parse_args expects a command string or an array of strings.")
        positionals: list[str] = []
        flags: dict[str, Any] = {}
        index = 0
        while index < len(values):
            item = values[index]
            if item == "--where":
                index += 1
                if index >= len(values):
                    raise ValueError("--where requires a value.")
                flags["where"] = values[index]
            elif item.startswith("--where="):
                flags["where"] = item.split("=", 1)[1]
            elif item in {"--force", "--json"}:
                flags[item[2:]] = True
            elif item.startswith("--"):
                key, separator, value = item[2:].partition("=")
                if not key:
                    raise ValueError("Empty CLI flag name.")
                if separator:
                    flags[key.replace("-", "_")] = value
                elif index + 1 < len(values) and not values[index + 1].startswith("--"):
                    index += 1
                    flags[key.replace("-", "_")] = values[index]
                else:
                    flags[key.replace("-", "_")] = True
            else:
                positionals.append(item)
            index += 1
        return {"positionals": positionals, "args": positionals, "flags": flags, "options": flags}

    def state_get(self, key: Any, default: Any = None) -> Any:
        name = str(key).strip()
        if not name or len(name) > 128:
            raise ValueError("Addon state keys must contain between 1 and 128 characters.")
        path = _addon_dir(self.addon_id) / "state.json"
        if path.is_symlink():
            raise PermissionError("Addon state storage must not be a symbolic link.")
        data = _read_json_object(path) if path.is_file() else {}
        return data.get(name, default)

    def state_set(self, key: Any, value: Any) -> Any:
        name = str(key).strip()
        if not name or len(name) > 128:
            raise ValueError("Addon state keys must contain between 1 and 128 characters.")
        try:
            json.dumps(value, ensure_ascii=False, allow_nan=False)
        except (TypeError, ValueError) as exc:
            raise TypeError("Addon state values must be JSON-serializable.") from exc
        path = _addon_dir(self.addon_id) / "state.json"
        if path.is_symlink():
            raise PermissionError("Addon state storage must not be a symbolic link.")
        data = _read_json_object(path) if path.is_file() else {}
        data[name] = value
        cdbm_engine_atomic_write_json(path, data, 0o600)
        return value

    def cli_set_help(self, value: Any) -> bool:
        self._require("addon.cli")
        self.cli_help = str(value)
        return True

    def cli_print(self, value: Any = "") -> None:
        print(value)

    def cli_prompt(self, message: Any = "") -> str:
        self._require("addon.cli")
        if not sys.stdin.isatty() or not sys.stdout.isatty(): raise PermissionError("cli.prompt requires an interactive TTY.")
        return input(str(message))

    def cli_open(self, default_db: Any = None) -> bool:
        self._require("addon.cli")
        if not sys.stdin.isatty() or not sys.stdout.isatty():
            raise PermissionError("addon.cli cannot initialize without an active interactive TTY.")
        selected = self.database
        target = str(default_db).strip() if default_db is not None and str(default_db).strip() else None
        if target:
            target = valid_name(target, "default database")
            if not (DB_ROOT / target / f"{target}.db").is_file(): raise FileNotFoundError(f"Default database '{target}' does not exist.")
            if target not in self.preapproved_cli_databases:
                print(f"\033[41;97m SECURITY WARNING: Addon '{self.addon_id}' requests automatic database selection '{target}'.\033[0m")
                answer = input("Allow this addon to select that database? [y/N]: ").strip().lower()
                if answer not in {"y", "yes"}:
                    raise NativeAddonCancelled("Addon CLI initialization cancelled; the previous database context was preserved.")
            selected = target
        elif selected != "none" and not (DB_ROOT / selected / f"{selected}.db").is_file():
            selected = "none"
        previous = self.database
        if target and selected != target: raise NativeAddonCancelled("Addon database selection was cancelled.")
        self.database = selected
        self.context["database"] = selected
        show_cli_banner()
        print(f"Addon CLI: {self.addon_id}")
        readline_module = None
        previous_completer = None
        previous_delimiters = None
        try:
            import readline as readline_module
            previous_completer = readline_module.get_completer()
            previous_delimiters = readline_module.get_completer_delims()
            command_names = sorted({"use", "clear", "help", "exit", "quit", *self.cli_commands.keys()})
            def _addon_completer(text: str, state: int):
                line_buffer = readline_module.get_line_buffer()
                if line_buffer[:max(0, len(line_buffer) - len(text))].strip():
                    return None
                matches = [item for item in command_names if item.startswith(text)]
                return matches[state] if state < len(matches) else None
            readline_module.set_completer(_addon_completer)
            readline_module.set_completer_delims(" \t\n")
            readline_module.parse_and_bind("tab: complete")
        except (ImportError, AttributeError):
            readline_module = None
        try:
            while True:
                prompt = f"{CYAN}{self.addon_id}{RESET}@{BLUE}{self.database}{RESET} -> "
                try: line = input(prompt).strip()
                except EOFError: break
                if not line: continue
                try: words = shlex.split(line)
                except ValueError as exc:
                    cprint(f"Invalid command syntax: {exc}", RED); continue
                command, values = words[0], words[1:]
                if command in {"exit", "quit"}: break
                if command == "clear":
                    if sys.stdout.isatty(): sys.stdout.write("\033[H\033[2J\033[3J")
                    show_cli_banner(); continue
                if command == "use":
                    if len(values) != 1: cprint("Usage: use <database>", RED); continue
                    try:
                        self.db_use(values[0])
                        cprint(f"Selected database: {self.database}")
                    except Exception as exc: cprint(f"Error: {exc}", RED)
                    continue
                if command == "help":
                    if self.cli_help is not None:
                        print(self.cli_help)
                    else:
                        print("Built-in commands:")
                        for name, description in (("use <db>", "Select a database"), ("clear", "Clear the screen"),
                                                  ("help", "Show this menu"), ("exit / quit", "Close this addon CLI")):
                            print(f"  {name:<20} {description}")
                        declared = set()
                        ordered_categories = list(self.cli_categories)
                        for item in self.cli_command_categories.values():
                            if item != "Uncategorized" and item not in ordered_categories:
                                ordered_categories.append(item)
                        for category_name in ordered_categories:
                            entries = [(name, value) for name, value in self.cli_commands.items()
                                       if self.cli_command_categories.get(name, "Uncategorized") == category_name]
                            if not entries:
                                continue
                            declared.update(name for name, _ in entries)
                            print(f"\n[{category_name}]")
                            for name, (_handler, description) in sorted(entries):
                                print(f"  {name:<20} {description}")
                        uncategorized = [(name, value) for name, value in self.cli_commands.items()
                                         if self.cli_command_categories.get(name, "Uncategorized") == "Uncategorized"]
                        if uncategorized:
                            print("\n[Uncategorized]")
                            for name, (_handler, description) in sorted(uncategorized):
                                print(f"  {name:<20} {description}")
                    continue
                registered = self.cli_commands.get(command)
                if registered is None:
                    cprint(f"Unknown addon command: '{command}'. Type 'help'.", RED); continue
                handler, _description = registered
                try: self.call(handler, self.context, values)
                except Exception as exc: cprint(f"Error: {exc}", RED)
        finally:
            if readline_module is not None:
                with contextlib.suppress(Exception):
                    readline_module.set_completer(previous_completer)
                    readline_module.set_completer_delims(previous_delimiters or " \t\n")
        return True

    def worker_poll_events(self, timeout: Any = 1.0, limit: Any = 100) -> list[dict[str, Any]]:
        self._require("bot.worker")
        events = _addon_poll_events(self.addon_id, float(timeout), int(limit), self.stop_event)
        for item in events:
            self.run_hooks("on_event", item.get("event"), item)
        return events

    def worker_wait(self, seconds: Any = 1.0) -> bool:
        self._require("bot.worker")
        if self.stop_event is None: return False
        return self.stop_event.wait(max(0.0, min(float(seconds), 60.0)))

    def worker_should_stop(self) -> bool:
        self._require("bot.worker")
        return self.stop_event is not None and self.stop_event.is_set()

    def _register_hook_commands(self) -> None:
        for hook in self.program["hooks"]:
            if hook["kind"] == "on_cli_command":
                try: name = ast.literal_eval(hook["filter"])
                except Exception: name = None
                if isinstance(name, str) and name and name not in self.cli_commands:
                    self.cli_commands[name] = (hook["function"], "Addon command")
                    self.cli_command_categories[name] = "Uncategorized"

    def call(self, name: str, *args: Any) -> Any:
        if name not in self.program["functions"]: raise NativeAddonError(f"Native entrypoint/function '{name}' was not found.")
        with _cdbm_secret_execution_scope():
            return _NativeFunction(self, name)(*args)

    def run_hooks(self, kind: str, event: str | None, payload: Any) -> list[Any]:
        results = []
        for hook in self.program["hooks"]:
            if hook["kind"] != kind: continue
            try: selector = ast.literal_eval(hook["filter"])
            except Exception: selector = None
            if selector not in (None, "", "*", event) and not (isinstance(selector, str) and selector.endswith(".*") and event and event.startswith(selector[:-1])):
                continue
            results.append(self.call(hook["function"], self.context, payload))
        return results

    def run(self, entrypoint: str, payload: Any = None) -> Any:
        if entrypoint not in self.program["functions"]: raise NativeAddonError(f"Native entrypoint '{entrypoint}' is not defined.")
        self.global_scope.assign("payload", payload)
        self.global_scope.assign("context", self.context)
        return self.call(entrypoint, self.context, payload)

    def evaluate(self, expression: str, scope: _NativeScope) -> Any:
        expression = expression.replace("&&", " and ").replace("||", " or ")
        expression = re.sub(r"(?<![=!<>])!(?!=)", " not ", expression)
        try: tree = ast.parse(expression, mode="eval")
        except SyntaxError as exc: raise NativeAddonError(f"Invalid native expression: {exc.msg}") from exc
        return self._eval_node(tree.body, scope)

    def _eval_node(self, node: ast.AST, scope: _NativeScope) -> Any:
        self.steps += 1
        if self.steps > self.MAX_STEPS: raise NativeAddonError("Native addon execution step limit exceeded.")
        if isinstance(node, ast.Constant): return node.value
        if isinstance(node, ast.Name):
            if node.id == "true": return True
            if node.id == "false": return False
            if node.id in {"null", "None"}: return None
            if node.id == "True": return True
            if node.id == "False": return False
            return scope.get(node.id)
        if isinstance(node, ast.List): return [self._eval_node(x, scope) for x in node.elts]
        if isinstance(node, ast.Tuple): return tuple(self._eval_node(x, scope) for x in node.elts)
        if isinstance(node, ast.Set): return {self._eval_node(x, scope) for x in node.elts}
        if isinstance(node, ast.Dict): return {self._eval_node(k, scope): self._eval_node(v, scope) for k,v in zip(node.keys,node.values)}
        if isinstance(node, ast.Attribute):
            base = self._eval_node(node.value, scope)
            if node.attr.startswith("_"): raise PermissionError("Private and introspection attributes are unavailable in native addons.")
            if isinstance(base, _NativeNamespace): return base.get(node.attr)
            if isinstance(base, dict):
                if node.attr in base:
                    value = base[node.attr]
                    return _NativeCallable(value, node.attr) if callable(value) else value
                allowed = {"get", "keys", "values", "items"}
                if node.attr not in allowed: raise AttributeError(f"Map property '{node.attr}' is unavailable.")
                return _NativeCallable(getattr(base, node.attr), node.attr)
            if isinstance(base, list) and node.attr in {"append", "extend", "count", "index"}:
                return _NativeCallable(getattr(base, node.attr), node.attr)
            if isinstance(base, str) and node.attr in {"lower", "upper", "strip", "split", "startswith", "endswith", "replace", "find", "join"}:
                return _NativeCallable(getattr(base, node.attr), node.attr)
            raise AttributeError(f"Attribute '{node.attr}' is not available in native addons.")
        if isinstance(node, ast.Subscript):
            target = self._eval_node(node.value, scope)
            if isinstance(node.slice, ast.Slice):
                start = self._eval_node(node.slice.lower, scope) if node.slice.lower else None
                stop = self._eval_node(node.slice.upper, scope) if node.slice.upper else None
                step = self._eval_node(node.slice.step, scope) if node.slice.step else None
                return target[slice(start, stop, step)]
            return target[self._eval_node(node.slice, scope)]
        if isinstance(node, ast.Call):
            function = self._eval_node(node.func, scope)
            if not isinstance(function, (_NativeCallable, _NativeFunction)):
                raise TypeError("Native expression target is not callable.")
            args = [self._eval_node(arg, scope) for arg in node.args]
            kwargs = {kw.arg: self._eval_node(kw.value, scope) for kw in node.keywords if kw.arg}
            if len(args) > 1000: raise NativeAddonError("Native function call argument limit exceeded.")
            return function(*args, **kwargs)
        if isinstance(node, ast.BinOp):
            left, right = self._eval_node(node.left, scope), self._eval_node(node.right, scope)
            operations = {ast.Add: operator.add, ast.Sub: operator.sub, ast.Mult: operator.mul,
                          ast.Div: operator.truediv, ast.FloorDiv: operator.floordiv, ast.Mod: operator.mod,
                          ast.Pow: operator.pow}
            func = operations.get(type(node.op))
            if func is None: raise NativeAddonError("Unsupported arithmetic operator.")
            if isinstance(node.op, ast.Pow) and isinstance(right, (int, float)) and abs(right) > 1000:
                raise NativeAddonError("Exponent exceeds the native runtime limit.")
            return func(left, right)
        if isinstance(node, ast.UnaryOp):
            value = self._eval_node(node.operand, scope)
            if isinstance(node.op, ast.Not): return not value
            if isinstance(node.op, ast.USub): return -value
            if isinstance(node.op, ast.UAdd): return +value
            raise NativeAddonError("Unsupported unary operator.")
        if isinstance(node, ast.BoolOp):
            if isinstance(node.op, ast.And):
                result = True
                for item in node.values:
                    result = self._eval_node(item, scope)
                    if not result: return result
                return result
            result = False
            for item in node.values:
                result = self._eval_node(item, scope)
                if result: return result
            return result
        if isinstance(node, ast.Compare):
            left = self._eval_node(node.left, scope)
            for operator_node, comparator in zip(node.ops, node.comparators):
                right = self._eval_node(comparator, scope)
                if isinstance(operator_node, ast.Eq): ok = left == right
                elif isinstance(operator_node, ast.NotEq): ok = left != right
                elif isinstance(operator_node, ast.Lt): ok = left < right
                elif isinstance(operator_node, ast.LtE): ok = left <= right
                elif isinstance(operator_node, ast.Gt): ok = left > right
                elif isinstance(operator_node, ast.GtE): ok = left >= right
                elif isinstance(operator_node, ast.In): ok = left in right
                elif isinstance(operator_node, ast.NotIn): ok = left not in right
                elif isinstance(operator_node, ast.Is): ok = left is right
                elif isinstance(operator_node, ast.IsNot): ok = left is not right
                else: raise NativeAddonError("Unsupported comparison operator.")
                if not ok: return False
                left = right
            return True
        if isinstance(node, ast.IfExp): return self._eval_node(node.body if self._eval_node(node.test, scope) else node.orelse, scope)
        raise NativeAddonError(f"Unsupported native expression construct: {type(node).__name__}.")

    def execute_block(self, statements: list[dict[str, Any]], scope: _NativeScope) -> None:
        for statement in statements:
            self.steps += 1
            if self.steps > self.MAX_STEPS: raise NativeAddonError("Native addon execution step limit exceeded.")
            op = statement["op"]
            if op in {"let", "const"}:
                scope.define(statement["name"], self.evaluate(statement["value"], scope), constant=(op == "const"))
            elif op == "set": scope.assign(statement["name"], self.evaluate(statement["value"], scope))
            elif op == "assign": scope.assign(statement["name"], self.evaluate(statement["value"], scope))
            elif op == "expr": self.evaluate(statement["value"], scope)
            elif op == "if":
                branch = next((body for condition, body in statement["branches"] if self.evaluate(condition, scope)), statement["else"])
                if branch is not None: self.execute_block(branch, _NativeScope(scope))
            elif op == "for":
                values = self.evaluate(statement["iterable"], scope)
                if not isinstance(values, (list, tuple, set, range, dict, str)):
                    raise TypeError("Native for loops require a bounded collection or range.")
                for index, value in enumerate(values):
                    if index >= self.MAX_LOOP_ITERATIONS: raise NativeAddonError("Native loop iteration limit exceeded.")
                    local = _NativeScope(scope)
                    try:
                        scope.get(statement["name"])
                    except NameError:
                        local.define(statement["name"], value)
                    else:
                        scope.assign(statement["name"], value)
                    try: self.execute_block(statement["body"], local)
                    except _NativeContinue: continue
                    except _NativeBreak: break
            elif op == "while":
                iterations = 0
                while self.evaluate(statement["condition"], scope):
                    iterations += 1
                    if iterations > self.MAX_LOOP_ITERATIONS: raise NativeAddonError("Native while-loop iteration limit exceeded.")
                    try: self.execute_block(statement["body"], _NativeScope(scope))
                    except _NativeContinue: continue
                    except _NativeBreak: break
            elif op == "try":
                try: self.execute_block(statement["body"], _NativeScope(scope))
                except (_NativeReturn, _NativeBreak, _NativeContinue): raise
                except Exception as exc:
                    local = _NativeScope(scope); local.define(statement["name"], str(exc))
                    self.execute_block(statement["catch"], local)
            elif op == "throw": raise _NativeThrow(str(self.evaluate(statement["value"], scope)))
            elif op == "return": raise _NativeReturn(self.evaluate(statement["value"], scope))
            elif op == "break": raise _NativeBreak()
            elif op == "continue": raise _NativeContinue()
            else: raise NativeAddonError(f"Unsupported native statement '{op}'.")


def _native_cli_preflight(addon_id: str, source: str, context: dict[str, Any]) -> set[str]:
    program = _NativeParser(source).parse()
    requested: set[str] = set()
    uses_cli_open = False
    def walk(value: Any) -> None:
        nonlocal uses_cli_open
        if isinstance(value, dict):
            for key, child in value.items():
                if key in {"value", "condition", "iterable", "filter"} and isinstance(child, str):
                    expression = child.replace("&&", " and ").replace("||", " or ")
                    expression = re.sub(r"(?<![=!<>])!(?!=)", " not ", expression)
                    try: tree = ast.parse(expression, mode="eval")
                    except SyntaxError: continue
                    for node in ast.walk(tree):
                        if not isinstance(node, ast.Call) or not isinstance(node.func, ast.Attribute): continue
                        if not isinstance(node.func.value, ast.Name) or node.func.value.id != "cli" or node.func.attr != "open": continue
                        uses_cli_open = True
                        if not node.args: continue
                        target_node = node.args[0]
                        if isinstance(target_node, ast.Constant) and target_node.value is None: continue
                        if isinstance(target_node, ast.Constant) and isinstance(target_node.value, str):
                            target = target_node.value
                        elif isinstance(target_node, ast.Attribute) and isinstance(target_node.value, ast.Name) and target_node.value.id == "context" and target_node.attr == "database":
                            target = str(context.get("database") or "")
                        else:
                            raise NativeAddonError("cli.open(default_db) must use a string literal or context.database so database consent can be requested before addon execution.")
                        if target:
                            target = valid_name(target, "default database")
                            if not (DB_ROOT / target / f"{target}.db").is_file():
                                raise FileNotFoundError(f"Addon '{addon_id}' requested unknown default database '{target}'.")
                            requested.add(target)
                walk(child)
        elif isinstance(value, list):
            for child in value: walk(child)
        elif isinstance(value, tuple):
            for child in value: walk(child)
    walk(program["functions"])
    if uses_cli_open and "addon.cli" not in context.get("permissions", set()):
        raise PermissionError(f"Addon '{addon_id}' uses cli.open() but does not declare the addon.cli permission.")
    if uses_cli_open and (not sys.stdin.isatty() or not sys.stdout.isatty()):
        raise PermissionError("The addon CLI requires an interactive TTY; addon execution was not started.")
    for target in sorted(requested):
        print(f"\033[41;97m SECURITY WARNING: Addon '{addon_id}' requests automatic database selection '{target}'.\033[0m")
        answer = input("Allow this addon to select that database? [y/N]: ").strip().lower()
        if answer not in {"y", "yes"}:
            raise NativeAddonCancelled("Addon execution cancelled before initialization; the previous database context was preserved.")
    return requested


def _native_execute(package: dict[str, Any], source: str, context: dict[str, Any], payload: Any = None,
                    stop_event: threading.Event | None = None, hook: tuple[str, str | None] | None = None) -> Any:
    runtime = NativeAddonRuntime(package["addon_id"], source, set(package["permissions"]), context,
                                 database=context.get("database"), stop_event=stop_event)
    if hook:
        results = runtime.run_hooks(hook[0], hook[1], payload)
        return results[-1] if results else payload
    return runtime.run(package["entrypoint"], payload)


def cdbm_compiler_source_from_python(source: str, entrypoint: str) -> str:
    try: tree = ast.parse(source, filename="addon_source.py", mode="exec")
    except SyntaxError as exc: raise ValueError(f"Python source syntax error at line {exc.lineno}: {exc.msg}") from exc

    def expr(node: ast.AST) -> str:
        if isinstance(node, ast.Constant):
            return json.dumps(node.value, ensure_ascii=False) if isinstance(node.value, str) else ("null" if node.value is None else "true" if node.value is True else "false" if node.value is False else repr(node.value))
        if isinstance(node, ast.Name): return node.id
        if isinstance(node, ast.List): return "[" + ", ".join(expr(x) for x in node.elts) + "]"
        if isinstance(node, ast.Tuple): return "[" + ", ".join(expr(x) for x in node.elts) + "]"
        if isinstance(node, ast.Dict): return "{" + ", ".join(expr(k) + ": " + expr(v) for k,v in zip(node.keys,node.values)) + "}"
        if isinstance(node, ast.Attribute): return expr(node.value) + "." + node.attr
        if isinstance(node, ast.Subscript): return expr(node.value) + "[" + expr(node.slice) + "]"
        if isinstance(node, ast.Slice): return (expr(node.lower) if node.lower else "") + ":" + (expr(node.upper) if node.upper else "")
        if isinstance(node, ast.Call):
            target = expr(node.func)
            if target == "cli.register_command" and (len(node.args) not in {2, 3} or node.keywords):
                raise ValueError("cli.register_command accepts (name, description) or (name, description, category).")
            if target == "print": target = "cli.print"
            if target == "input": target = "cli.prompt"
            if target == "context.get_secret": target = "secret.get"
            args = [expr(x) for x in node.args] + [kw.arg + "=" + expr(kw.value) for kw in node.keywords]
            return target + "(" + ", ".join(args) + ")"
        if isinstance(node, ast.BinOp):
            symbols = {ast.Add: "+", ast.Sub: "-", ast.Mult: "*", ast.Div: "/", ast.FloorDiv: "//", ast.Mod: "%", ast.Pow: "**"}
            if type(node.op) not in symbols: raise ValueError(f"Unsupported Python expression operator: {type(node.op).__name__}")
            return "(" + expr(node.left) + " " + symbols[type(node.op)] + " " + expr(node.right) + ")"
        if isinstance(node, ast.BoolOp): return "(" + (" and " if isinstance(node.op, ast.And) else " or ").join(expr(x) for x in node.values) + ")"
        if isinstance(node, ast.UnaryOp):
            if isinstance(node.op, ast.Not): return "(!" + expr(node.operand) + ")"
            if isinstance(node.op, ast.USub): return "(-" + expr(node.operand) + ")"
            if isinstance(node.op, ast.UAdd): return "(+" + expr(node.operand) + ")"
        if isinstance(node, ast.Compare):
            symbols = {ast.Eq: "==", ast.NotEq: "!=", ast.Lt: "<", ast.LtE: "<=", ast.Gt: ">", ast.GtE: ">=", ast.In: "in", ast.NotIn: "not in", ast.Is: "==", ast.IsNot: "!="}
            pieces = [expr(node.left)]
            for op, comparator in zip(node.ops,node.comparators):
                if type(op) not in symbols: raise ValueError(f"Unsupported Python comparison: {type(op).__name__}")
                pieces.extend([symbols[type(op)], expr(comparator)])
            return "(" + " ".join(pieces) + ")"
        if isinstance(node, ast.IfExp): return "(" + expr(node.body) + " if " + expr(node.test) + " else " + expr(node.orelse) + ")"
        if isinstance(node, ast.JoinedStr):
            rendered = []
            for part in node.values:
                if isinstance(part, ast.Constant): rendered.append(json.dumps(str(part.value), ensure_ascii=False))
                elif isinstance(part, ast.FormattedValue): rendered.append("str(" + expr(part.value) + ")")
                else: raise ValueError("Unsupported Python f-string component.")
            return " + ".join(rendered) or '""'
        raise ValueError(f"Unsupported Python expression: {type(node).__name__}")

    def block(statements: list[ast.stmt], depth: int) -> str:
        pad = "    " * depth
        output: list[str] = []
        for node in statements:
            if isinstance(node, ast.Assign):
                if len(node.targets) != 1 or not isinstance(node.targets[0], ast.Name): raise ValueError("Only simple variable assignments are supported by the cdbm-compiler.")
                output.append(pad + "set " + node.targets[0].id + " = " + expr(node.value) + ";")
            elif isinstance(node, ast.AnnAssign):
                if not isinstance(node.target, ast.Name) or node.value is None: raise ValueError("Only initialized simple annotated assignments are supported.")
                output.append(pad + "let " + node.target.id + " = " + expr(node.value) + ";")
            elif isinstance(node, ast.AugAssign):
                if not isinstance(node.target, ast.Name): raise ValueError("Augmented assignment target must be a variable name.")
                symbol = {ast.Add: "+", ast.Sub: "-", ast.Mult: "*", ast.Div: "/", ast.Mod: "%"}.get(type(node.op))
                if symbol is None: raise ValueError("Unsupported augmented assignment operator.")
                output.append(pad + "set " + node.target.id + " = " + node.target.id + " " + symbol + " " + expr(node.value) + ";")
            elif isinstance(node, ast.Expr): output.append(pad + expr(node.value) + ";")
            elif isinstance(node, ast.Return): output.append(pad + "return" + (" " + expr(node.value) if node.value else "") + ";")
            elif isinstance(node, ast.If):
                output.append(pad + "if (" + expr(node.test) + ") {")
                output.append(block(node.body, depth + 1))
                if node.orelse:
                    output.append(pad + "}")
                    if len(node.orelse) == 1 and isinstance(node.orelse[0], ast.If):
                        nested = block(node.orelse, depth)
                        output.append(pad + "elif" + nested.lstrip()[2:])
                    else:
                        output.append(pad + "else {")
                        output.append(block(node.orelse, depth + 1))
                        output.append(pad + "}")
                else:
                    output.append(pad + "}")
            elif isinstance(node, ast.For):
                if not isinstance(node.target, ast.Name): raise ValueError("For-loop target must be a variable name.")
                output.append(pad + "for " + node.target.id + " in " + expr(node.iter) + " {")
                output.append(block(node.body, depth + 1)); output.append(pad + "}")
                if node.orelse: raise ValueError("Python for-else is not supported by the cdbm-compiler.")
            elif isinstance(node, ast.While):
                output.append(pad + "while (" + expr(node.test) + ") {")
                output.append(block(node.body, depth + 1)); output.append(pad + "}")
                if node.orelse: raise ValueError("Python while-else is not supported by the cdbm-compiler.")
            elif isinstance(node, ast.Break): output.append(pad + "break;")
            elif isinstance(node, ast.Continue): output.append(pad + "continue;")
            elif isinstance(node, ast.Pass): output.append(pad + ";")
            elif isinstance(node, ast.Raise):
                raised = node.exc
                if isinstance(raised, ast.Call):
                    value = expr(raised.args[0]) if raised.args else '"Python exception"'
                else:
                    value = expr(raised) if raised else '"Python exception"'
                output.append(pad + "throw " + value + ";")
            elif isinstance(node, ast.Try):
                if len(node.handlers) != 1 or node.finalbody or node.orelse: raise ValueError("Only one except handler without finally/else is supported.")
                handler = node.handlers[0]
                error_name = handler.name or "error"
                output.append(pad + "try {"); output.append(block(node.body, depth + 1)); output.append(pad + "} catch (" + error_name + ") {")
                output.append(block(handler.body, depth + 1)); output.append(pad + "}")
            elif isinstance(node, ast.FunctionDef):
                raise ValueError("Nested functions are not supported; declare helper functions at module scope.")
            elif isinstance(node, ast.ImportFrom) or isinstance(node, ast.Import):
                raise ValueError("Python imports are not allowed in native addon source; use the built-in action library.")
            else:
                raise ValueError(f"Unsupported Python statement for cdbm-compiler translation: {type(node).__name__}")
        return "\n".join(output)

    functions: list[str] = []
    hooks: list[str] = []
    for node in tree.body:
        if isinstance(node, ast.FunctionDef):
            hook_decorator = None
            if node.decorator_list:
                if len(node.decorator_list) != 1 or not isinstance(node.decorator_list[0], ast.Call) or not isinstance(node.decorator_list[0].func, ast.Name) or node.decorator_list[0].func.id not in {"on_event", "on_webhook", "on_cli_command", "on_worker_tick"}:
                    raise ValueError(f"Function '{node.name}' uses unsupported decorators.")
                hook_decorator = node.decorator_list[0]
            if node.args.vararg or node.args.kwarg or node.args.kwonlyargs:
                raise ValueError(f"Function '{node.name}' uses unsupported argument forms.")
            params = [arg.arg for arg in node.args.args]
            defaults = node.args.defaults
            default_start = len(params) - len(defaults)
            rendered_params = []
            for index, name in enumerate(params):
                rendered_params.append(name + (" = " + expr(defaults[index-default_start]) if index >= default_start else ""))
            if node.name == entrypoint and (params != ["context", "payload"] or not defaults or not isinstance(defaults[-1], ast.Constant) or defaults[-1].value is not None):
                raise ValueError(f"Entrypoint '{entrypoint}' must use the signature (context, payload=None).")
            parameter_names = set(params)
            assigned_names: set[str] = set()
            for candidate in ast.walk(node):
                target = None
                if isinstance(candidate, ast.Assign) and len(candidate.targets) == 1:
                    target = candidate.targets[0]
                elif isinstance(candidate, (ast.AnnAssign, ast.AugAssign, ast.For)):
                    target = candidate.target if hasattr(candidate, "target") else candidate.target
                if isinstance(target, ast.Name):
                    assigned_names.add(target.id)
            declarations = ["    let " + name + " = null;" for name in sorted(assigned_names - parameter_names)]
            body_lines = declarations + ([block(node.body, 1)] if node.body else [])
            functions.append("fn " + node.name + "(" + ", ".join(rendered_params) + ") {\n" + "\n".join(body_lines) + "\n}")
            if hook_decorator is not None:
                hook_args = [expr(arg) for arg in hook_decorator.args]
                if len(hook_args) > 1 or hook_decorator.keywords:
                    raise ValueError(f"Hook decorator on '{node.name}' accepts at most one positional selector.")
                hook_name = hook_decorator.func.id
                hooks.append(hook_name + "(" + (hook_args[0] if hook_args else "") + ") { return " + node.name + "(context, payload); }")
        elif isinstance(node, (ast.Expr, ast.Assign, ast.AnnAssign)):
            raise ValueError("Only function declarations are allowed at Python module scope.")
        elif isinstance(node, (ast.Import, ast.ImportFrom)):
            raise ValueError("Python imports are not allowed in native addon source.")
        else:
            raise ValueError(f"Unsupported Python module statement: {type(node).__name__}")
    if not any(re.match(r"fn\s+" + re.escape(entrypoint) + r"\s*\(", item) for item in functions):
        raise ValueError(f"Python source does not define the requested entrypoint '{entrypoint}'.")
    native = "\n\n".join(functions + hooks) + "\n"
    _NativeParser(native).parse()
    return native


def addon_init_command(args: list[str]) -> int:
    if not args:
        raise ValueError("Usage: customdb.sh --init-addon <name> [--output=PATH] [--force]")
    name = _addon_id(args[0])
    options = [item for item in args[1:] if item != "--force"]
    force = "--force" in args[1:]
    output = next((item.split("=", 1)[1] for item in options if item.startswith("--output=")), "")
    if any(not item.startswith("--output=") for item in options):
        raise ValueError("Unknown --init-addon option.")
    _ensure_addon_root()
    target = pathlib.Path(output).expanduser() if output else ADDON_ROOT / name / f"{name}.py"
    if not target.is_absolute():
        target = ADDON_ROOT / target
    target = target.absolute()
    if not target.resolve(strict=False).is_relative_to(ADDON_ROOT.resolve()):
        raise PermissionError("Addon template output must remain inside db_manage/addons/.")
    relative_parts = target.relative_to(ADDON_ROOT).parts
    current_parent = ADDON_ROOT
    for part in relative_parts[:-1]:
        current_parent = current_parent / part
        if current_parent.is_symlink():
            raise PermissionError("Addon template output cannot traverse a symbolic link.")
    if target.exists() and not force:
        raise FileExistsError(f"Addon template already exists: {target}. Use --force to replace it.")
    if target.is_symlink():
        raise PermissionError("Addon template output must not be a symbolic link.")
    template = f"""# Custom DB Manager native addon starter: {name}
# Build with: customdb.sh --build-addon {target.name} --addon-id {name} --name "{name}" --version 1.0.0 --description "Addon description" --permissions addon.cli,bot.worker

# Interactive CLI command hook.
@on_cli_command("status")
def status_command(context, args):
    parsed = cli.parse_args(args)
    cli.print("Addon: {name}")
    cli.print("Arguments: " + str(parsed.positionals))
    cli.print("Flags: " + str(parsed.flags))

# Event hook example. Change the selector to the event family you need.
@on_event("database.*")
def database_event(context, payload):
    state.set("last_event", payload.event)

# Required entry point.
def main(context, payload=None):
    cli.register_category("General")
    cli.register_command("status", "Show addon status and parsed arguments", "General")
    cli.open()
"""
    with cdbm_protect_operation("addon-init"):
        target.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
        os.chmod(target.parent, 0o700)
        cdbm_engine_atomic_write_text(target, template, 0o600)
    print(f"Addon starter template created: {target}")
    return 0


def cdbm_compiler_build_command(args: list[str]) -> int:
    with cdbm_protect_operation("addon-build"):
        return _cdbm_compiler_build_command_locked(args)


def _cdbm_compiler_build_command_locked(args: list[str]) -> int:
    import argparse
    parser = argparse.ArgumentParser(prog="customdb.sh --build-addon", description="Transpile a supported Python addon into the native CDBM addon language.")
    parser.add_argument("source", help="Original Python addon source file")
    parser.add_argument("--addon-id", required=True)
    parser.add_argument("--name", required=True)
    parser.add_argument("--version", required=True)
    parser.add_argument("--description", required=True)
    parser.add_argument("--permissions", default="bot.worker,database.describe")
    parser.add_argument("--entrypoint", default="main")
    parser.add_argument("--min-cdbm-version", default="1.1.1")
    parser.add_argument("--output", default="")
    modes = parser.add_mutually_exclusive_group()
    modes.add_argument("--check", action="store_true", help="Validate and report the build without writing package files")
    modes.add_argument("--emit-native", action="store_true", help="Print the validated native source without writing package files")
    options = parser.parse_args(args)
    addon_id = _addon_id(options.addon_id)
    version = _addon_semver(options.version, "version")
    minimum = _addon_semver(options.min_cdbm_version, "min_cdbm_version")
    if minimum > _addon_semver(APP_VERSION, "APP_VERSION"):
        raise ValueError("--min-cdbm-version cannot be greater than the current engine version.")
    source_input = pathlib.Path(options.source).expanduser()
    if source_input.is_symlink(): raise ValueError("Python source must be a regular, non-symlink file.")
    source_path = source_input.resolve(strict=True)
    if not source_path.is_file(): raise ValueError("Python source must be a regular, non-symlink file.")
    if source_path.stat().st_size > _ADDON_MAX_PAYLOAD_BYTES: raise ValueError("Python source exceeds the 1 MiB addon source limit.")
    python_source = source_path.read_text(encoding="utf-8", errors="strict")
    native_source = cdbm_compiler_source_from_python(python_source, options.entrypoint)
    native_bytes = native_source.encode("utf-8")
    if len(native_bytes) > _ADDON_MAX_PAYLOAD_BYTES: raise ValueError("Transpiled native payload exceeds 1 MiB.")
    permissions = sorted({item.strip() for item in options.permissions.split(",") if item.strip()})
    unknown = set(permissions) - CDBM_ADDON_PERMISSIONS - CDBM_ADDON_LEGACY_PERMISSIONS
    if unknown: raise ValueError("Unsupported addon permissions: " + ", ".join(sorted(unknown)))
    permissions = sorted(_addon_expand_permissions(permissions))
    if not (set(permissions) & {"webhook.transform", "bot.worker", "addon.cli"}):
        raise ValueError("At least one runtime capability is required: webhook.transform, bot.worker, or addon.cli.")
    package = {"format": CDBM_ADDON_FORMAT, "format_version": CDBM_ADDON_FORMAT_VERSION,
               "runtime": "cdbm-native-v1", "addon_id": addon_id, "name": options.name,
               "version": options.version, "min_cdbm_version": options.min_cdbm_version,
               "description": options.description, "permissions": permissions,
               "entrypoint": options.entrypoint,
               "payload_b64": base64.b64encode(native_bytes).decode("ascii")}
    core = _addon_canonical_bytes(package)
    package["checksum_sha256"] = hashlib.sha256(core).hexdigest()
    _addon_validate_package(json.dumps(package, ensure_ascii=False, separators=(",", ":")).encode("utf-8"))
    if options.check:
        print(json.dumps({"status": "valid", "addon_id": addon_id, "runtime": "cdbm-native-v1",
                          "checksum_sha256": package["checksum_sha256"], "native_bytes": len(native_bytes),
                          "permissions": permissions, "files_written": False}, ensure_ascii=False, indent=2))
        return 0
    if options.emit_native:
        sys.stdout.write(native_source)
        return 0
    _ensure_addon_root()
    managed_addon_dir = ADDON_ROOT / addon_id
    if managed_addon_dir.is_symlink(): raise PermissionError("The managed addon directory must not be a symbolic link.")
    managed_addon_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
    canonical_output = managed_addon_dir / f"{addon_id}.cdbm-addon"
    output_path = pathlib.Path(options.output).expanduser() if options.output else canonical_output
    if not output_path.is_absolute(): output_path = ADDON_ROOT / output_path
    output_path = output_path.absolute()
    if not output_path.resolve(strict=False).is_relative_to(ADDON_ROOT.resolve()):
        raise PermissionError("Addon package output must remain inside db_manage/addons/.")
    if output_path.exists() and output_path.is_dir(): raise IsADirectoryError("Package output path is a directory.")
    output_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    package_json = json.dumps(package, ensure_ascii=False, indent=2) + "\n"
    cdbm_engine_atomic_write_text(output_path, package_json, 0o600)
    if output_path.resolve() != canonical_output.resolve():
        cdbm_engine_atomic_write_text(canonical_output, package_json, 0o600)
    catalog = {"format": "custom-db-manager-addon-catalog", "format_version": 1,
               "addon_id": addon_id, "name": options.name, "version": options.version,
               "min_cdbm_version": options.min_cdbm_version, "description": options.description,
               "permissions": permissions, "checksum_sha256": package["checksum_sha256"],
               "package_file": f"{addon_id}.cdbm-addon", "runtime": "cdbm-native-v1"}
    catalog_json = json.dumps(catalog, ensure_ascii=False, indent=2) + "\n"
    catalog_path = output_path.parent / "catalog.json"
    cdbm_engine_atomic_write_text(catalog_path, catalog_json, 0o600)
    canonical_catalog_path = managed_addon_dir / "catalog.json"
    if canonical_catalog_path.resolve() != catalog_path.resolve():
        cdbm_engine_atomic_write_text(canonical_catalog_path, catalog_json, 0o600)
    runtime_addon_dir = ADDON_ROOT / addon_id
    if runtime_addon_dir.is_symlink(): raise PermissionError("The runtime addon directory must not be a symbolic link.")
    runtime_addon_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
    runtime_package_path = runtime_addon_dir / f"{addon_id}.cdbm-addon"
    cdbm_engine_atomic_write_text(runtime_package_path, package_json, 0o600)
    cdbm_engine_atomic_write_text(runtime_addon_dir / "catalog.json", catalog_json, 0o600)
    _ensure_addon_root()
    addon_backup_root = ADDON_ROOT / "addon-backup"
    if addon_backup_root.is_symlink(): raise PermissionError("The addon-backup directory must not be a symbolic link.")
    addon_backup_id_root = addon_backup_root / addon_id
    backup_root = addon_backup_id_root / options.version
    addon_backup_root.mkdir(mode=0o700, parents=True, exist_ok=True)
    if addon_backup_id_root.is_symlink(): raise PermissionError("The addon source archive ID path must not be a symbolic link.")
    addon_backup_id_root.mkdir(mode=0o700, exist_ok=True)
    if backup_root.is_symlink(): raise PermissionError("The addon source archive version path must not be a symbolic link.")
    backup_root.mkdir(mode=0o700, exist_ok=True)
    os.chmod(addon_backup_root, 0o700)
    os.chmod(addon_backup_id_root, 0o700)
    os.chmod(backup_root, 0o700)
    backup_path = backup_root / source_path.name
    cdbm_engine_atomic_write_bytes(backup_path, source_path.read_bytes(), 0o600)
    print("Native addon package built successfully.")
    print(f"Addon ID: {addon_id}")
    print(f"Runtime: cdbm-native-v1")
    print(f"Package: {output_path}")
    print(f"Catalog metadata: {catalog_path}")
    print(f"Runtime package: {runtime_package_path}")
    print(f"Managed source archive: {backup_path}")
    print(f"SHA-256: {package['checksum_sha256']}")
    print("Note: unsupported Python syntax is rejected; verify the generated native source before distribution.")
    return 0


def addon_transform_webhook_payload(database: str, name: str, target: dict[str, Any], event: str,
                                    payload: dict[str, Any]) -> dict[str, Any]:
    transformed = json.loads(json.dumps(payload, ensure_ascii=False))
    try:
        registry = _addon_registry_read()
        for addon_id, entry in sorted(registry["addons"].items()):
            if not isinstance(entry, dict) or not entry.get("enabled") or "webhook.transform" not in entry.get("permissions", []):
                continue
            path = ADDON_ROOT / str(entry.get("package_path", f"{addon_id}/{addon_id}.cdbm-addon"))
            try:
                package, source = _addon_integrity(path, addon_id)
                parsed = urllib.parse.urlsplit(str(target.get("url", "")))
                safe_destination = {"name": name, "scheme": parsed.scheme, "host": parsed.hostname or "", "path": parsed.path}
                config_path = _addon_dir(addon_id) / "config.json"
                config = _read_json_object(config_path) if config_path.is_file() else {}
                context = _addon_context(addon_id, set(package["permissions"]), config, database=database, destination=safe_destination)
                if package.get("runtime", "python-legacy-v1") == "cdbm-native-v1":
                    approved_databases = _native_cli_preflight(addon_id, source, context)
                    runtime = NativeAddonRuntime(addon_id, source, set(package["permissions"]), context,
                                                 database=database, preapproved_cli_databases=approved_databases)
                    candidate = runtime.run(package["entrypoint"], transformed)
                    hook_results = runtime.run_hooks("on_webhook", event, transformed)
                    for hook_value in hook_results:
                        if hook_value is not None: candidate = hook_value
                else:
                    namespace: dict[str, Any] = {"__name__": f"cdbm_addon_{addon_id.replace('-', '_')}"}
                    exec(compile(source, f"{addon_id}.py", "exec"), namespace, namespace)
                    handler = namespace[package["entrypoint"]]
                    with _cdbm_secret_execution_scope():
                        candidate = handler(context, transformed)
                if candidate is not None:
                    if not isinstance(candidate, dict): raise TypeError("Webhook transform entrypoint must return a JSON object or None.")
                    json.dumps(candidate, ensure_ascii=False)
                    transformed = candidate
            except Exception as exc:
                with contextlib.suppress(Exception):
                    with cdbm_protect_operation("addon-transform-log"):
                        error_log = _addon_dir(addon_id) / "worker.log"
                        fd = os.open(error_log, os.O_CREAT | os.O_APPEND | os.O_WRONLY | getattr(os, "O_NOFOLLOW", 0), 0o600)
                        try: os.write(fd, (f"{dt.datetime.now(dt.timezone.utc).isoformat()} transform error: {_cdbm_redact_text(exc)}\n").encode("utf-8", errors="replace"))
                        finally: os.close(fd)
    except Exception:
        return transformed
    return transformed


def _addon_authorize_execution(package: dict[str, Any], require_consent: bool = True) -> None:
    permissions = sorted(set(package.get("permissions", [])))
    print(f"{BOLD}{CYAN}ADDON EXECUTION AUTHORIZATION{RESET}")
    print(f"Addon: {package['addon_id']} ({package.get('name', package['addon_id'])})")
    print(f"Runtime: {package.get('runtime', 'python-legacy-v1')}")
    print("Requested permissions:")
    if permissions:
        for permission in permissions: print(f"  - {permission}")
    else:
        print("  - none")
    if not require_consent: return
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        raise PermissionError("Addon execution requires an interactive TTY so its declared permissions can be authorized.")
    answer = input("Authorize this addon to run with the permissions listed above? [y/N]: ").strip().lower()
    if answer not in {"y", "yes"}:
        raise PermissionError("Addon execution cancelled; the addon runtime was not started.")


def _launch_addon_cli_terminal(addon_id: str, database: str) -> int:
    child = ["bash", str(SHELL_SCRIPT), "--addon-cli-session", addon_id, database]
    title = f"CDBM Addon: {addon_id}"
    launch: list[str] | None = None
    candidates = (
        ("x-terminal-emulator", ["-e", *child]),
        ("gnome-terminal", ["--title", title, "--", *child]),
        ("konsole", ["--separate", "--title", title, "-e", *child]),
        ("xfce4-terminal", ["--disable-server", "--title", title, "--command", shlex.join(child)]),
        ("xterm", ["-T", title, "-e", *child]),
    )
    for executable, arguments in candidates:
        resolved = shutil.which(executable)
        if resolved:
            launch = [resolved, *arguments]
            break
    if launch is None and os.environ.get("TMUX") and shutil.which("tmux"):
        launch = [shutil.which("tmux") or "tmux", "new-window", "-n", title, shlex.join(child)]
    if launch is None:
        raise RuntimeError("No separate terminal launcher is available. Install a terminal emulator or run CDBM inside a tmux session before starting an addon CLI.")
    env = os.environ.copy()
    env["DB_MANAGER_SCRIPT"] = str(SHELL_SCRIPT)
    env["DB_MANAGER_ROOT"] = str(PROJECT_ROOT)
    process = subprocess.Popen(launch, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL,
                               stderr=subprocess.DEVNULL, cwd=str(PROJECT_ROOT), env=env,
                               start_new_session=True, close_fds=True)
    return int(process.pid)


def addon_cli_session_main(addon_id: str, database: str) -> int:
    addon_id = _addon_id(addon_id)
    entry = _addon_state_entry(addon_id)
    if not entry.get("enabled"):
        raise PermissionError(f"Addon '{addon_id}' is disabled. Run 'addon_enable {addon_id}' first.")
    package_path = ADDON_ROOT / str(entry.get("package_path", f"{addon_id}/{addon_id}.cdbm-addon"))
    package, source = _addon_integrity(package_path, addon_id)
    if package.get("checksum_sha256") != entry.get("checksum_sha256"):
        raise ValueError("Addon integrity does not match the registry.")
    permissions = set(package.get("permissions", []))
    if "addon.cli" not in permissions or package.get("runtime") != "cdbm-native-v1":
        raise PermissionError("The isolated terminal session requires a registered native addon with addon.cli permission.")
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        raise PermissionError("The isolated addon CLI requires an interactive terminal.")
    config_path = _addon_dir(addon_id) / "config.json"
    config = _read_json_object(config_path) if config_path.is_file() else {}
    context = _addon_context(addon_id, permissions, config, database=None if database == "none" else database)
    try:
        approved_databases = _native_cli_preflight(addon_id, source, context)
        runtime = NativeAddonRuntime(addon_id, source, permissions, context,
                                     database=None if database == "none" else database,
                                     preapproved_cli_databases=approved_databases)
        runtime.run(package["entrypoint"], None)
        _addon_audit("addon.cli_exited", {"addon_id": addon_id, "mode": "isolated-terminal-cli"}, database)
        cprint(f"Addon CLI '{addon_id}' exited.")
        return 0
    except NativeAddonCancelled as exc:
        cprint(str(exc), YELLOW)
        return 0


def addon_start(addon_id: str, database: str | None = None, emit_event: bool = True,
                require_consent: bool = True) -> None:
    addon_id = _addon_id(addon_id)
    entry = _addon_state_entry(addon_id)
    if not entry.get("enabled"): raise ValueError(f"Addon '{addon_id}' is disabled. Run 'addon_enable {addon_id}' first.")
    package_path = ADDON_ROOT / str(entry.get("package_path", f"{addon_id}/{addon_id}.cdbm-addon"))
    package, source = _addon_integrity(package_path, addon_id)
    if package["checksum_sha256"] != entry.get("checksum_sha256"): raise ValueError("Addon integrity does not match the registry.")
    permissions = set(package["permissions"])
    if not (permissions & {"bot.worker", "addon.cli"}):
        raise PermissionError(f"Addon '{addon_id}' has neither bot.worker nor addon.cli capability.")
    _addon_authorize_execution(package, require_consent=require_consent)
    if "addon.cli" in permissions:
        if package.get("runtime") != "cdbm-native-v1":
            raise PermissionError("The addon.cli permission is available only to native-language addons.")
        if not sys.stdin.isatty() or not sys.stdout.isatty():
            raise PermissionError("The addon.cli runtime requires an active interactive TTY.")
        terminal_pid = _launch_addon_cli_terminal(addon_id, database or "none")
        if emit_event:
            _addon_audit("addon.started", {"addon_id": addon_id, "mode": "isolated-terminal-cli", "terminal_pid": terminal_pid}, database)
        cprint(f"Addon CLI '{addon_id}' opened in a separate terminal session (launcher PID {terminal_pid}).")
        return
    pid_path = _addon_worker_pid_path(addon_id)
    if process_alive(pid_path):
        cprint(f"Addon worker '{addon_id}' is already running.", YELLOW)
        return
    if pid_path.exists() or process_meta_path(pid_path).exists(): remove_managed_pid(pid_path)
    state_dir = _addon_dir(addon_id)
    state_dir.mkdir(mode=0o700, parents=True, exist_ok=True)
    log_path = state_dir / "worker.log"
    token = uuid.uuid4().hex
    command = ["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--addon-worker", addon_id, token]
    proc = subprocess.Popen(command, stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                            cwd=str(pathlib.Path.cwd()), env=process_env(token), start_new_session=True, close_fds=True)
    try:
        write_managed_pid(pid_path, proc, token, f"addon:{addon_id}")
        time.sleep(0.15)
        if proc.poll() is not None:
            output = log_path.read_text(encoding="utf-8", errors="replace")[-2000:]
            remove_managed_pid(pid_path, token)
            raise RuntimeError(f"Addon worker exited during startup: {output.strip() or 'no worker output'}")
    except Exception:
        with contextlib.suppress(Exception): proc.terminate()
        raise
    if emit_event: _addon_audit("addon.started", {"addon_id": addon_id, "pid": proc.pid}, database)
    cprint(f"Addon worker '{addon_id}' started (PID {proc.pid}).")


def addon_stop(addon_id: str, database: str | None = None, emit_event: bool = True) -> None:
    addon_id = _addon_id(addon_id)
    _addon_state_entry(addon_id)
    stopped = stop_pid_file(_addon_worker_pid_path(addon_id))
    if emit_event: _addon_audit("addon.stopped", {"addon_id": addon_id, "stopped": bool(stopped)}, database)
    cprint(f"Addon worker '{addon_id}' {'stopped' if stopped else 'was not running'}.")


def addon_delete(addon_id: str, database: str | None = None) -> None:
    addon_id = _addon_id(addon_id)
    entry = _addon_state_entry(addon_id)
    addon_stop(addon_id, database, emit_event=False)
    discovered = entry.get("discovered_source")
    if discovered:
        candidate = (ADDON_ROOT / str(discovered)).resolve()
        try:
            candidate.relative_to(ADDON_ROOT.resolve())
            canonical = _addon_package_path(addon_id).resolve()
            if candidate != canonical and candidate.is_file() and not candidate.is_symlink(): candidate.unlink()
        except (ValueError, OSError): pass
    state_dir = _addon_dir(addon_id)
    if state_dir.is_symlink(): raise RuntimeError("Addon state directory is a symbolic link; refusing deletion.")
    shutil.rmtree(state_dir, ignore_errors=False)
    registry = _addon_registry_read()
    registry["addons"].pop(addon_id, None)
    _addon_registry_write(registry)
    _addon_audit("addon.deleted", {"addon_id": addon_id}, database)
    cprint(f"Addon '{addon_id}' and its state were deleted.")


class _cdbm_protected_log_stream:
    def __init__(self, path: pathlib.Path):
        self.path = path
        self.buffer = ""
        self.lock = threading.Lock()
        self.encoding = "utf-8"

    def write(self, value: str) -> int:
        text = str(value)
        with self.lock:
            self.buffer += text
            while "\n" in self.buffer:
                line, self.buffer = self.buffer.split("\n", 1)
                _append_protected_log(self.path, line)
        return len(text)

    def flush(self) -> None:
        with self.lock:
            if self.buffer:
                _append_protected_log(self.path, self.buffer)
                self.buffer = ""

    def isatty(self) -> bool:
        return False

    def writable(self) -> bool:
        return True


def addon_worker_main(addon_id: str, token: str) -> int:
    addon_id = _addon_id(addon_id)
    if not token or not hmac.compare_digest(os.environ.get("DBM_PROCESS_TOKEN", ""), token):
        raise PermissionError("Addon worker process token validation failed.")
    worker_log_stream = _cdbm_protected_log_stream(_addon_dir(addon_id) / "worker.log")
    sys.stdout = worker_log_stream
    sys.stderr = worker_log_stream
    stop_event = threading.Event()
    for sig in (signal.SIGTERM, signal.SIGINT):
        with contextlib.suppress(Exception): signal.signal(sig, lambda _s, _f: stop_event.set())
    pid_path = _addon_worker_pid_path(addon_id)
    try:
        entry = _addon_state_entry(addon_id)
        if not entry.get("enabled") or "bot.worker" not in entry.get("permissions", []):
            raise PermissionError("Addon is not enabled for worker execution.")
        package_path = ADDON_ROOT / str(entry.get("package_path", f"{addon_id}/{addon_id}.cdbm-addon"))
        package, source = _addon_integrity(package_path, addon_id)
        if package["checksum_sha256"] != entry.get("checksum_sha256"): raise ValueError("Addon checksum changed after registration.")
        config_path = _addon_dir(addon_id) / "config.json"
        config = _read_json_object(config_path) if config_path.is_file() else {}
        context = _addon_context(addon_id, set(package["permissions"]), config, stop_event=stop_event)
        if package.get("runtime", "python-legacy-v1") == "cdbm-native-v1":
            approved_databases = _native_cli_preflight(addon_id, source, context)
            runtime = NativeAddonRuntime(addon_id, source, set(package["permissions"]), context,
                                         stop_event=stop_event, preapproved_cli_databases=approved_databases)
            runtime.run(package["entrypoint"], None)
            has_worker_hooks = any(item["kind"] in {"on_event", "on_worker_tick"} for item in runtime.program["hooks"])
            while has_worker_hooks and not stop_event.is_set():
                runtime.run_hooks("on_worker_tick", None, None)
                runtime.worker_poll_events(1.0, 100)
                stop_event.wait(0.05)
        else:
            namespace: dict[str, Any] = {"__name__": f"cdbm_addon_worker_{addon_id.replace('-', '_')}"}
            exec(compile(source, f"{addon_id}.py", "exec"), namespace, namespace)
            handler = namespace[package["entrypoint"]]
            with _cdbm_secret_execution_scope():
                handler(context, None)
        return 0
    except Exception as exc:
        with contextlib.suppress(Exception):
            with cdbm_protect_operation("addon-worker-log"):
                log_path = _addon_dir(addon_id) / "worker.log"
                fd = os.open(log_path, os.O_CREAT | os.O_APPEND | os.O_WRONLY | getattr(os, "O_NOFOLLOW", 0), 0o600)
                try: os.write(fd, (f"{dt.datetime.now(dt.timezone.utc).isoformat()} worker error: {_cdbm_redact_text(exc)}\n").encode("utf-8", errors="replace"))
                finally: os.close(fd)
        return 1
    finally:
        with contextlib.suppress(Exception):
            worker_log_stream.flush()
        remove_managed_pid(pid_path, token)


FS_COMMANDS = {
    "create_dir", "drop_dir", "move_dir", "rename_dir", "show_dir", "config_dir",
    "create_file", "drop_file", "move_file", "rename_file", "show_files", "edit_file", "config_files",
}
_FS_META_NAME = ".cdbm_fs_metadata.json"
_FS_QUERY_FLAGS = {"--where", "--order-by", "--limit", "--offset"}


def _workspace_root(db: str) -> pathlib.Path:
    db = valid_name(db, "database name")
    database_dir = DB_ROOT / db
    database_file = database_dir / f"{db}.db"
    if ROOT.is_symlink() or DB_ROOT.is_symlink() or database_dir.is_symlink() or database_file.is_symlink():
        raise PermissionError("The database workspace path must not contain a symbolic-link root.")
    if db == "none" or not database_file.is_file():
        raise ValueError("An existing active database is required for workspace file operations.")
    database_root = DB_ROOT.resolve(strict=True)
    database_base = database_dir.resolve(strict=True)
    if not database_base.is_relative_to(database_root):
        raise PermissionError("The database directory escapes the managed database root.")
    root = database_dir / "workspace"
    if root.is_symlink():
        raise PermissionError("The database workspace root must not be a symbolic link.")
    root.mkdir(mode=0o700, parents=True, exist_ok=True)
    resolved_root = root.resolve(strict=True)
    if not resolved_root.is_relative_to(database_base):
        raise PermissionError("The resolved workspace escapes the active database directory.")
    os.chmod(resolved_root, 0o700)
    return resolved_root


def _workspace_path(db: str, value: str, allow_root: bool = False) -> pathlib.Path:
    root = _workspace_root(db)
    raw = str(value).strip()
    if not raw or "\x00" in raw or "\\" in raw or raw.startswith("/") or re.match(r"^[A-Za-z]:", raw):
        raise ValueError("Workspace paths must be non-empty relative paths using '/' separators.")
    parts = pathlib.PurePosixPath(raw).parts
    if any(part in {"..", ""} for part in parts):
        raise PermissionError("Path traversal is not permitted inside the database workspace.")
    if not parts or all(part == "." for part in parts):
        if allow_root:
            return root
        raise ValueError("The workspace root cannot be used as an operation target.")
    current = root
    for index, part in enumerate(parts):
        if part == ".":
            continue
        current = current / part
        if current.is_symlink():
            raise PermissionError(f"Symbolic links are not allowed in managed workspace paths: {raw}")
        if index < len(parts) - 1 and current.exists() and not current.is_dir():
            raise NotADirectoryError(f"Workspace path component is not a directory: {part}")
    resolved = current.resolve(strict=False)
    if not resolved.is_relative_to(root):
        raise PermissionError("Resolved path escapes the database workspace boundary.")
    return current


def _workspace_relative(root: pathlib.Path, path: pathlib.Path) -> str:
    return path.relative_to(root).as_posix()


def _workspace_metadata_path(db: str) -> pathlib.Path:
    root = _workspace_root(db)
    path = root / _FS_META_NAME
    if path.is_symlink():
        raise PermissionError("Workspace metadata must not be a symbolic link.")
    return path


def _workspace_metadata(db: str) -> dict[str, Any]:
    path = _workspace_metadata_path(db)
    if not path.exists():
        return {"format": "custom-db-manager-workspace-metadata", "format_version": 1,
                "directories": {}, "files": {}}
    data = _read_json_object(path)
    if data.get("format") != "custom-db-manager-workspace-metadata" or data.get("format_version") != 1:
        raise ValueError("Workspace metadata has an unsupported format.")
    if not isinstance(data.get("directories"), dict) or not isinstance(data.get("files"), dict):
        raise ValueError("Workspace metadata has an invalid structure.")
    return data


def _workspace_metadata_write(db: str, data: dict[str, Any]) -> None:
    cdbm_engine_atomic_write_json(_workspace_metadata_path(db), data, 0o600)


def _workspace_meta_get(db: str, kind: str, path: pathlib.Path) -> dict[str, Any]:
    root = _workspace_root(db)
    data = _workspace_metadata(db)
    record = data[kind].get(_workspace_relative(root, path), {})
    return dict(record) if isinstance(record, dict) else {}


def _workspace_meta_set(db: str, kind: str, path: pathlib.Path, key: str, value: Any) -> None:
    root = _workspace_root(db)
    data = _workspace_metadata(db)
    relative = _workspace_relative(root, path)
    record = data[kind].setdefault(relative, {})
    record[key] = value
    record["updated_at"] = dt.datetime.now(dt.timezone.utc).isoformat()
    _workspace_metadata_write(db, data)


def _workspace_meta_remove(db: str, kind: str, path: pathlib.Path) -> None:
    root = _workspace_root(db)
    data = _workspace_metadata(db)
    relative = _workspace_relative(root, path)
    prefix = relative + "/"
    for key in list(data[kind]):
        if key == relative or key.startswith(prefix):
            data[kind].pop(key, None)
    _workspace_metadata_write(db, data)


def _workspace_meta_move(db: str, kind: str, source: pathlib.Path, target: pathlib.Path) -> None:
    root = _workspace_root(db)
    data = _workspace_metadata(db)
    source_rel = _workspace_relative(root, source)
    target_rel = _workspace_relative(root, target)
    prefix = source_rel + "/"
    changes = []
    for key, value in list(data[kind].items()):
        if key == source_rel or key.startswith(prefix):
            suffix = key[len(source_rel):]
            changes.append((key, target_rel + suffix, value))
    for old, new, value in changes:
        data[kind].pop(old, None)
        data[kind][new] = value
    _workspace_metadata_write(db, data)


def _workspace_atomic_rename(db: str, kinds: tuple[str, ...], source: pathlib.Path,
                             target: pathlib.Path, force: bool = False) -> None:
    workspace = _workspace_root(db)
    if source == target or source not in source.parents and workspace not in source.parents:
        raise ValueError("The rename source is outside the workspace.")
    if source.is_symlink() or not (source.is_file() or source.is_dir()):
        raise FileNotFoundError("The rename source must be a regular workspace file or directory.")
    if target == workspace or target in source.parents or (source.is_dir() and source in target.parents):
        raise ValueError("A workspace directory cannot be renamed into itself or one of its descendants.")
    target.parent.mkdir(parents=True, exist_ok=True)
    source_info = source.lstat()
    parent_info = target.parent.stat()
    if source_info.st_dev != parent_info.st_dev:
        raise OSError("Atomic rename requires the source and destination to be on the same filesystem.")
    if target.exists() or target.is_symlink():
        if not force:
            raise FileExistsError(f"Destination already exists: {_workspace_relative(workspace, target)}")
        target_info = target.lstat()
        if stat.S_ISDIR(target_info.st_mode) != stat.S_ISDIR(source_info.st_mode):
            raise OSError("Forced rename cannot replace a directory with a file or a file with a directory.")
    metadata_path = _workspace_metadata_path(db)
    previous_metadata = copy.deepcopy(_workspace_metadata(db))
    updated_metadata = copy.deepcopy(previous_metadata)
    source_rel = _workspace_relative(workspace, source)
    target_rel = _workspace_relative(workspace, target)
    for kind in kinds:
        records = updated_metadata[kind]
        target_prefix = target_rel + "/"
        source_prefix = source_rel + "/"
        for key in list(records):
            if key == target_rel or key.startswith(target_prefix):
                records.pop(key, None)
        moves = [(key, value) for key, value in list(records.items())
                 if key == source_rel or key.startswith(source_prefix)]
        for old_key, _ in moves:
            records.pop(old_key, None)
        for old_key, value in moves:
            records[target_rel + old_key[len(source_rel):]] = value
    backup = target.parent / f".cdbm-rename-backup-{uuid.uuid4().hex}" if target.exists() or target.is_symlink() else None
    moved = False
    try:
        if backup is not None:
            os.replace(target, backup)
        os.replace(source, target)
        moved = True
        _workspace_metadata_write(db, updated_metadata)
        if backup is not None:
            if backup.is_dir() and not backup.is_symlink():
                shutil.rmtree(backup)
            else:
                backup.unlink()
    except Exception as exc:
        rollback_errors: list[str] = []
        if moved and (target.exists() or target.is_symlink()):
            try:
                if source.exists() or source.is_symlink():
                    raise OSError("The original source path is occupied; automatic rollback was refused.")
                os.replace(target, source)
            except OSError as rollback_exc:
                rollback_errors.append(str(rollback_exc))
        if backup is not None and (backup.exists() or backup.is_symlink()):
            try:
                if target.exists() or target.is_symlink():
                    if target.is_dir() and not target.is_symlink():
                        shutil.rmtree(target)
                    else:
                        target.unlink()
                os.replace(backup, target)
            except OSError as rollback_exc:
                rollback_errors.append(str(rollback_exc))
        if moved:
            try:
                _workspace_metadata_write(db, previous_metadata)
            except Exception as rollback_exc:
                rollback_errors.append(str(rollback_exc))
        if rollback_errors:
            raise RuntimeError("Rename failed and automatic rollback was incomplete: " + "; ".join(rollback_errors)) from exc
        raise


def _workspace_walk(root: pathlib.Path, kind: str) -> list[pathlib.Path]:
    found: list[pathlib.Path] = []
    for current, dirs_list, files in os.walk(root, topdown=True, followlinks=False):
        base = pathlib.Path(current)
        dirs_list[:] = [name for name in dirs_list if not (base / name).is_symlink()]
        if kind == "directories":
            found.extend(base / name for name in sorted(dirs_list))
        else:
            found.extend(base / name for name in sorted(files)
                         if name != _FS_META_NAME and not (base / name).is_symlink() and (base / name).is_file())
    return found


def _workspace_tree_bytes(path: pathlib.Path) -> int:
    total = 0
    if path.is_file() and not path.is_symlink():
        return path.stat().st_size
    if path.is_dir() and not path.is_symlink():
        for item in _workspace_walk(path, "files"):
            with contextlib.suppress(OSError):
                total += item.stat().st_size
    return total


def _workspace_quota_check(db: str, path: pathlib.Path, added_bytes: int = 0) -> None:
    root = _workspace_root(db)
    current = path if path.is_dir() else path.parent
    while current == root or current.is_relative_to(root):
        if current == root or current.is_dir():
            meta = _workspace_meta_get(db, "directories", current) if current != root else {}
            quota = meta.get("quota_bytes")
            if quota is not None:
                maximum = int(quota)
                usage = _workspace_tree_bytes(current)
                if usage + max(0, added_bytes) > maximum:
                    raise OSError(f"Workspace quota exceeded for '{_workspace_relative(root, current) or '.'}' ({usage + max(0, added_bytes)} > {maximum} bytes).")
        if current == root:
            break
        current = current.parent


def _workspace_parse_flags(args: list[str], allowed: set[str]) -> tuple[list[str], dict[str, Any]]:
    targets: list[str] = []
    flags: dict[str, Any] = {}
    i = 0
    while i < len(args):
        item = args[i]
        if item.startswith("--"):
            name, sep, value = item.partition("=")
            if name not in allowed:
                raise ValueError(f"Unsupported option: {name}")
            if name in {"--force", "--desc", "--json"}:
                if sep and value:
                    raise ValueError(f"{name} does not accept a value.")
                flags[name[2:].replace("-", "_")] = True
            else:
                if not sep:
                    i += 1
                    if i >= len(args): raise ValueError(f"{name} requires a value.")
                    value = args[i]
                key = name[2:].replace("-", "_")
                if name == "--replace":
                    if i + 1 >= len(args): raise ValueError("--replace requires both old and new values.")
                    flags[key] = (value, args[i + 1])
                    i += 1
                else:
                    flags[key] = value
        else:
            targets.append(item)
        i += 1
    return targets, flags


def _workspace_csv(values: list[str]) -> list[str]:
    result: list[str] = []
    for value in values:
        for item in str(value).split(","):
            item = item.strip()
            if item and item not in result:
                result.append(item)
    return result


def _workspace_record(db: str, path: pathlib.Path, kind: str) -> dict[str, Any]:
    root = _workspace_root(db)
    st = path.stat()
    meta = _workspace_meta_get(db, kind, path)
    is_dir = path.is_dir()
    size = _workspace_tree_bytes(path) if is_dir else st.st_size
    child_files = len(_workspace_walk(path, "files")) if is_dir else 0
    child_dirs = len(_workspace_walk(path, "directories")) if is_dir else 0
    return {"path": _workspace_relative(root, path), "name": path.name,
            "type": "directory" if is_dir else "file", "size_bytes": size,
            "created_at": dt.datetime.fromtimestamp(st.st_ctime, dt.timezone.utc).isoformat(),
            "modified_at": dt.datetime.fromtimestamp(st.st_mtime, dt.timezone.utc).isoformat(),
            "permissions": oct(st.st_mode & 0o777), "visible": meta.get("visible", True),
            "sync": meta.get("sync", False), "quota_bytes": meta.get("quota_bytes"),
            "description": meta.get("description", ""),
            "file_count": child_files, "directory_count": child_dirs}


def _workspace_filter_records(records: list[dict[str, Any]], flags: dict[str, Any]) -> list[dict[str, Any]]:
    where = flags.get("where")
    if where:
        key, sep, value = str(where).partition("=")
        if not sep or not key:
            raise ValueError("--where must use key=value.")
        def matches(record: dict[str, Any]) -> bool:
            actual = record.get(key)
            if actual is None: return False
            return str(actual).casefold() == value.casefold()
        records = [record for record in records if matches(record)]
    order_by = flags.get("order_by")
    if order_by:
        if not any(order_by in record for record in records):
            raise ValueError(f"Unknown --order-by field: {order_by}")
        records.sort(key=lambda record: (record.get(order_by) is None, str(record.get(order_by, "")).casefold()),
                     reverse=bool(flags.get("desc")))
    offset = int(flags.get("offset", 0))
    limit = int(flags["limit"]) if flags.get("limit") is not None else None
    if offset < 0 or (limit is not None and limit < 0):
        raise ValueError("--limit and --offset must be non-negative integers.")
    return records[offset:offset + limit] if limit is not None else records[offset:]


def _workspace_emit(db: str, event: str, path: str, **extra: Any) -> None:
    emit_webhook_event(db, event, {"path": path, **extra})


def _workspace_confirm(prompt: str, force: bool) -> bool:
    if force: return True
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        raise PermissionError("This operation requires an interactive confirmation or explicit --force.")
    return input(prompt + " (y/N): ").strip().lower() in {"y", "yes"}


def _workspace_config_menu(db: str, command: str, names: list[str], allowed: list[str]) -> int:
    if not sys.stdin.isatty() or not sys.stdout.isatty():
        return 0
    kind = "directories" if command == "config_dir" else "files"
    root = _workspace_root(db)
    for name in names:
        path = root if name == "." else _workspace_path(db, name, allow_root=(name == "."))
        while True:
            record = _workspace_meta_get(db, kind, path)
            if path.is_dir():
                record = {**record, "permissions": oct(path.stat().st_mode & 0o777),
                          "size_bytes": _workspace_tree_bytes(path)}
            elif path.is_file():
                record = {**record, "permissions": oct(path.stat().st_mode & 0o777),
                          "size_bytes": path.stat().st_size}
            print("\n==================================================")
            print(f"{command.replace('_', ' ').upper()} — {'.' if name == '.' else name}")
            print("==================================================")
            stat = path.stat()
            item_type = "Directory" if path.is_dir() else "File" if path.is_file() else "Workspace root"
            modified = dt.datetime.fromtimestamp(stat.st_mtime).astimezone().isoformat(timespec="seconds")
            print(f"  Type: {item_type} | Size: {record.get('size_bytes', 0)} bytes | Modified: {modified}")
            for index, key in enumerate(allowed, 1):
                print(f"  {index}. {key:<16} {json.dumps(record.get(key), ensure_ascii=False)}")
            print("  0. Return")
            choice = input("Select a property to edit [0]: ").strip()
            if not choice or choice == "0":
                break
            if choice.isdigit() and 1 <= int(choice) <= len(allowed):
                key = allowed[int(choice) - 1]
            elif choice in allowed:
                key = choice
            else:
                cprint("Invalid property selection.", YELLOW)
                continue
            current = record.get(key)
            entered = input(f"New value for {key} (current: {json.dumps(current, ensure_ascii=False)}; blank cancels; -- clears text): ")
            if entered == "":
                continue
            if entered == "--":
                entered = ""
            _fs_command(db, command, [name, key, entered])
    return 0


def _fs_command(db: str, command: str, args: list[str]) -> int:
    if command not in FS_COMMANDS:
        return 2
    root = _workspace_root(db)
    if command == "create_dir":
        targets, flags = _workspace_parse_flags(args, {"--force"})
        names = _workspace_csv(targets)
        if not names: raise ValueError("Usage: create_dir <dir[,dir...]> [--force] [--atomic]")
        for name in names:
            target = _workspace_path(db, name)
            if target.exists():
                if target.is_dir() and flags.get("force") and not any(target.iterdir()):
                    _workspace_meta_remove(db, "directories", target)
                    _workspace_meta_set(db, "directories", target, "sync", False)
                    cprint(f"Existing empty directory definition reset: {name}", YELLOW)
                    continue
                raise FileExistsError(f"Workspace directory already exists: {name}")
            target.mkdir(parents=bool(flags.get("force")), exist_ok=False, mode=0o700)
            _workspace_meta_set(db, "directories", target, "sync", False)
            _workspace_emit(db, "directory.created", name)
            cprint(f"Directory created: {name}")
        return 0
    if command == "drop_dir":
        targets, flags = _workspace_parse_flags(args, {"--force"})
        names = _workspace_csv(targets)
        if not names: raise ValueError("Usage: drop_dir <dir[,dir...]> [--force] [--atomic]")
        for name in names:
            target = _workspace_path(db, name)
            if not target.is_dir() or target.is_symlink():
                raise FileNotFoundError(f"Workspace directory does not exist: {name}")
            if not flags.get("force") and any(target.iterdir()):
                raise OSError(f"Directory '{name}' is not empty. Use --force for recursive deletion.")
            if not _workspace_confirm(f"Delete directory '{name}'?", bool(flags.get("force"))):
                cprint(f"Directory deletion cancelled: {name}", YELLOW)
                continue
            if flags.get("force"):
                shutil.rmtree(target)
            else:
                target.rmdir()
            _workspace_meta_remove(db, "directories", target)
            _workspace_meta_remove(db, "files", target)
            _workspace_emit(db, "directory.deleted", name)
            cprint(f"Directory deleted: {name}")
        return 0
    if command in {"move_dir", "rename_dir"}:
        targets, flags = _workspace_parse_flags(args, {"--force"})
        if command == "move_dir":
            if len(targets) != 2: raise ValueError("Usage: move_dir <src[,src...]> <dest> [--force] [--atomic]")
            sources, dest_name = _workspace_csv([targets[0]]), targets[1]
        else:
            if len(targets) != 2: raise ValueError("Usage: rename_dir <old> <new> [--force] [--atomic]")
            sources, dest_name = [targets[0]], targets[1]
        destination = _workspace_path(db, dest_name)
        if len(sources) > 1 and (not destination.exists() or not destination.is_dir()):
            raise ValueError("A multi-source move requires an existing destination directory.")
        if destination.exists() and not destination.is_dir():
            raise NotADirectoryError(f"Destination is not a directory: {dest_name}")
        for name in sources:
            source = _workspace_path(db, name)
            if not source.is_dir() or source.is_symlink(): raise FileNotFoundError(f"Workspace directory does not exist: {name}")
            target = destination / source.name if destination.is_dir() and command == "move_dir" else destination
            if target == source or source in target.parents: raise ValueError("A directory cannot be moved into itself or one of its descendants.")
            if command == "rename_dir":
                _workspace_atomic_rename(db, ("directories", "files"), source, target, bool(flags.get("force")))
            else:
                if target.exists():
                    if not flags.get("force"): raise FileExistsError(f"Destination already exists: {_workspace_relative(root, target)}")
                    if target.is_dir(): shutil.rmtree(target)
                    else: target.unlink()
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.move(str(source), str(target))
                _workspace_meta_move(db, "directories", source, target)
                _workspace_meta_move(db, "files", source, target)
            event = "directory.moved" if command == "move_dir" else "directory.renamed"
            _workspace_emit(db, event, _workspace_relative(root, target), source=name)
            cprint(f"Directory {command.removesuffix('_dir')}d: {name} -> {_workspace_relative(root, target)}")
        return 0
    if command == "show_dir":
        targets, flags = _workspace_parse_flags(args, {"--where", "--order-by", "--desc", "--limit", "--offset", "--json"})
        names = _workspace_csv(targets)
        if not names:
            paths = _workspace_walk(root, "directories")
        else:
            paths = []
            for name in names:
                path = _workspace_path(db, name)
                if not path.is_dir() or path.is_symlink(): raise FileNotFoundError(f"Workspace directory does not exist: {name}")
                paths.append(path)
                paths.extend(_workspace_walk(path, "directories"))
        records = [_workspace_record(db, path, "directories") for path in paths if path != root]
        records = _workspace_filter_records(records, flags)
        if flags.get("json"):
            print(json.dumps({"status": "success", "database": db, "directories": records}, ensure_ascii=False, indent=2))
        else:
            for item in records: print(f"{item['path']}/  {item['size_bytes']} bytes  {item['permissions']}  sync={item['sync']}")
            if not records: cprint("No directories found.", YELLOW)
        _workspace_emit(db, "directory.listed", ",".join(names) if names else ".", count=len(records))
        return 0
    if command == "config_dir":
        targets, flags = _workspace_parse_flags(args, {"--sync", "--json"})
        if len(targets) >= 3:
            names, key, value = _workspace_csv([targets[0]]), targets[1], targets[2]
        elif len(targets) == 2:
            names, key, value = _workspace_csv([targets[0]]), targets[1], None
        elif len(targets) == 1:
            names, key, value = _workspace_csv([targets[0]]), None, None
        else:
            names, key, value = ["."], None, None
        if flags.get("sync") is not None:
            value = str(flags["sync"]).lower()
            if value not in {"true", "false"}: raise ValueError("--sync must be true or false.")
            key = "sync"
        allowed = {"permissions", "visible", "quota_bytes", "sync", "description"}
        interactive_menu = key is None and flags.get("sync") is None and not flags.get("json")
        output = []
        for name in names:
            path = root if name == "." else _workspace_path(db, name, allow_root=False)
            if not path.is_dir() or path.is_symlink(): raise FileNotFoundError(f"Workspace directory does not exist: {name}")
            if key is not None:
                if key not in allowed: raise ValueError(f"Unsupported directory property: {key}")
                if value is not None:
                    if key in {"visible", "sync"}: value_out: Any = parse_bool(value)
                    elif key == "quota_bytes":
                        value_out = int(value)
                        if value_out < 0: raise ValueError("quota_bytes must be non-negative.")
                        if _workspace_tree_bytes(path) > value_out: raise ValueError("The current directory size exceeds the requested quota.")
                    elif key == "permissions":
                        if not re.fullmatch(r"0?[0-7]{3}", str(value)): raise ValueError("permissions must be an octal mode such as 700 or 0750.")
                        value_out = str(value).lstrip("0") or "0"
                        os.chmod(path, int(value_out, 8))
                    else: value_out = str(value)
                    _workspace_meta_set(db, "directories", path, key, value_out)
                    _workspace_emit(db, "directory.config_updated", name, key=key)
                record = _workspace_meta_get(db, "directories", path)
                if value is None: record = {**record, "permissions": oct(path.stat().st_mode & 0o777), "size_bytes": _workspace_tree_bytes(path)}
            else:
                record = _workspace_meta_get(db, "directories", path)
                record = {**record, "permissions": oct(path.stat().st_mode & 0o777), "size_bytes": _workspace_tree_bytes(path)}
            output.append({"path": "." if path == root else _workspace_relative(root, path), "config": record})
        if flags.get("json"):
            print(json.dumps({"status": "success", "database": db, "directories": output}, ensure_ascii=False, indent=2))
        elif interactive_menu and sys.stdin.isatty() and sys.stdout.isatty():
            return _workspace_config_menu(db, command, names, ["permissions", "visible", "quota_bytes", "sync", "description"])
        else:
            for item in output: print(f"{item['path']}: {json.dumps(item['config'], ensure_ascii=False)}")
        return 0
    if command == "create_file":
        targets, flags = _workspace_parse_flags(args, {"--content", "--force"})
        names = _workspace_csv(targets)
        content = flags.get("content", "")
        if not names: raise ValueError('Usage: create_file <file[,file...]> [--content=\"<data>\"] [--force]')
        for name in names:
            target = _workspace_path(db, name)
            if target.exists() and not flags.get("force"): raise FileExistsError(f"Workspace file already exists: {name}")
            if target.exists() and not target.is_file(): raise IsADirectoryError(f"Target is not a regular file: {name}")
            _workspace_quota_check(db, target, len(str(content).encode("utf-8")))
            if flags.get("force"):
                target.parent.mkdir(parents=True, exist_ok=True)
            elif not target.parent.is_dir():
                raise FileNotFoundError(f"Parent directory does not exist for workspace file: {name}")
            cdbm_engine_atomic_write_text(target, str(content), 0o600)
            _workspace_meta_set(db, "files", target, "sync", False)
            _workspace_emit(db, "file.created", name, size_bytes=target.stat().st_size)
            cprint(f"File created: {name}")
        return 0
    if command == "drop_file":
        targets, flags = _workspace_parse_flags(args, {"--force"})
        names = _workspace_csv(targets)
        if not names: raise ValueError("Usage: drop_file <file[,file...]> [--force] [--atomic]")
        for name in names:
            target = _workspace_path(db, name)
            if not target.exists():
                if flags.get("force"):
                    cprint(f"File not found; ignored: {name}", YELLOW)
                    continue
                raise FileNotFoundError(f"Workspace file does not exist: {name}")
            if not target.is_file() or target.is_symlink(): raise ValueError(f"Target is not a regular file: {name}")
            if not _workspace_confirm(f"Delete file '{name}'?", bool(flags.get("force"))):
                cprint(f"File deletion cancelled: {name}", YELLOW)
                continue
            target.unlink()
            _workspace_meta_remove(db, "files", target)
            _workspace_emit(db, "file.deleted", name)
            cprint(f"File deleted: {name}")
        return 0
    if command in {"move_file", "rename_file"}:
        targets, flags = _workspace_parse_flags(args, {"--force"})
        if len(targets) != 2: raise ValueError(f"Usage: {command} <src[,src...]> <dest> [--force]")
        sources = _workspace_csv([targets[0]])
        destination = _workspace_path(db, targets[1])
        if len(sources) > 1 and (not destination.exists() or not destination.is_dir()):
            raise ValueError("A multi-source move requires an existing destination directory.")
        for name in sources:
            source = _workspace_path(db, name)
            if not source.is_file() or source.is_symlink(): raise FileNotFoundError(f"Workspace file does not exist: {name}")
            target = destination / source.name if command == "move_file" and destination.is_dir() else destination
            if command == "rename_file":
                _workspace_atomic_rename(db, ("files",), source, target, bool(flags.get("force")))
            else:
                if target.exists():
                    if not flags.get("force"): raise FileExistsError(f"Destination already exists: {_workspace_relative(root, target)}")
                    if target.is_dir(): raise IsADirectoryError(f"Destination is a directory: {target}")
                    target.unlink()
                target.parent.mkdir(parents=True, exist_ok=True)
                shutil.move(str(source), str(target))
                _workspace_meta_move(db, "files", source, target)
            _workspace_emit(db, "file.moved" if command == "move_file" else "file.renamed",
                            _workspace_relative(root, target), source=name)
            cprint(f"File {command.removesuffix('_file')}d: {name} -> {_workspace_relative(root, target)}")
        return 0
    if command == "show_files":
        targets, flags = _workspace_parse_flags(args, {"--where", "--order-by", "--desc", "--limit", "--offset", "--json"})
        names = _workspace_csv(targets)
        if not names:
            paths = _workspace_walk(root, "files")
        else:
            paths = []
            for name in names:
                path = _workspace_path(db, name)
                if path.is_dir() and not path.is_symlink(): paths.extend(_workspace_walk(path, "files"))
                elif path.is_file() and not path.is_symlink(): paths.append(path)
                else: raise FileNotFoundError(f"Workspace file or directory does not exist: {name}")
        records = [_workspace_record(db, path, "files") for path in paths if path.name != _FS_META_NAME]
        if names:
            for record in records:
                path = _workspace_path(db, record["path"])
                if path.is_file() and path.stat().st_size <= 65536:
                    try: record["content"] = path.read_text(encoding="utf-8")
                    except UnicodeError: record["content"] = None
        records = _workspace_filter_records(records, flags)
        if flags.get("json"):
            print(json.dumps({"status": "success", "database": db, "files": records}, ensure_ascii=False, indent=2))
        else:
            for item in records: print(f"{item['path']}  {item['size_bytes']} bytes  {item['permissions']}  sync={item['sync']}")
            if not records: cprint("No files found.", YELLOW)
        _workspace_emit(db, "file.listed", ",".join(names) if names else ".", count=len(records))
        return 0
    if command == "edit_file":
        targets, flags = _workspace_parse_flags(args, {"--set", "--append", "--replace", "--force"})
        names = _workspace_csv(targets)
        if not names: raise ValueError('Usage: edit_file <file[,file...]> [--set=\"<content>\"] [--append=\"<content>\"] [--replace=\"<old>\" \"<new>\"] [--force]')
        mutation = next((name for name in ("set", "append", "replace") if name in flags), None)
        if sum(name in flags for name in ("set", "append", "replace")) > 1:
            raise ValueError("Use only one of --set, --append, or --replace per command.")
        if mutation == "replace":
            old, new = flags["replace"]
        for name in names:
            target = _workspace_path(db, name)
            if not target.is_file() or target.is_symlink(): raise FileNotFoundError(f"Workspace file does not exist: {name}")
            if mutation:
                try: existing = target.read_text(encoding="utf-8")
                except UnicodeError as exc: raise ValueError(f"File is not UTF-8 text: {name}") from exc
                if mutation == "set": updated = str(flags["set"])
                elif mutation == "append": updated = existing + str(flags["append"])
                else:
                    if old not in existing and not flags.get("force"): raise ValueError(f"Replacement text was not found in '{name}'.")
                    updated = existing.replace(str(old), str(new))
                _workspace_quota_check(db, target, max(0, len(updated.encode("utf-8")) - target.stat().st_size))
                cdbm_engine_atomic_write_text(target, updated, target.stat().st_mode & 0o777)
            else:
                if not sys.stdin.isatty() or not sys.stdout.isatty(): raise PermissionError("edit_file without --set/--append/--replace requires an interactive terminal and $EDITOR.")
                editor = os.environ.get("VISUAL") or os.environ.get("EDITOR") or "vi"
                subprocess.run(shlex.split(editor) + [str(target)], check=True)
            _workspace_emit(db, "file.edited", name, size_bytes=target.stat().st_size)
            cprint(f"File edited: {name}")
        return 0
    if command == "config_files":
        targets, flags = _workspace_parse_flags(args, {"--sync", "--json"})
        if len(targets) >= 3:
            names, key, value = _workspace_csv([targets[0]]), targets[1], targets[2]
        elif len(targets) == 2:
            names, key, value = _workspace_csv([targets[0]]), targets[1], None
        elif len(targets) == 1:
            names, key, value = _workspace_csv([targets[0]]), None, None
        else:
            names, key, value = ["."], None, None
        if flags.get("sync") is not None:
            value, key = str(flags["sync"]).lower(), "sync"
            if value not in {"true", "false"}: raise ValueError("--sync must be true or false.")
        allowed = {"permissions", "visible", "sync", "description", "tags"}
        interactive_menu = key is None and flags.get("sync") is None and not flags.get("json")
        output = []
        for name in names:
            path = root if name == "." else _workspace_path(db, name)
            if path != root and (not path.is_file() or path.is_symlink()): raise FileNotFoundError(f"Workspace file does not exist: {name}")
            if key is not None:
                if key not in allowed: raise ValueError(f"Unsupported file property: {key}")
                if value is not None:
                    if key in {"visible", "sync"}: value_out: Any = parse_bool(value)
                    elif key == "permissions":
                        if not re.fullmatch(r"0?[0-7]{3}", str(value)): raise ValueError("permissions must be an octal mode such as 600 or 0640.")
                        value_out = str(value).lstrip("0") or "0"
                        os.chmod(path, int(value_out, 8))
                    elif key == "tags": value_out = [x.strip() for x in str(value).split(",") if x.strip()]
                    else: value_out = str(value)
                    _workspace_meta_set(db, "files", path, key, value_out)
                    _workspace_emit(db, "file.config_updated", name, key=key)
                record = _workspace_meta_get(db, "files", path)
            else:
                record = _workspace_meta_get(db, "files", path)
            if path.is_file(): record = {**record, "permissions": oct(path.stat().st_mode & 0o777), "size_bytes": path.stat().st_size}
            output.append({"path": "." if path == root else _workspace_relative(root, path), "config": record})
        if flags.get("json"):
            print(json.dumps({"status": "success", "database": db, "files": output}, ensure_ascii=False, indent=2))
        elif interactive_menu and sys.stdin.isatty() and sys.stdout.isatty():
            return _workspace_config_menu(db, command, names, ["permissions", "visible", "sync", "description", "tags"])
        else:
            for item in output: print(f"{item['path']}: {json.dumps(item['config'], ensure_ascii=False)}")
        return 0
    return 2



_CDBM_SERVER_CONFIG_DEFAULTS: dict[str, Any] = {
    "api_name": "",
    "poll_interval": 2,
    "alert_threshold_ms": 1500,
    "logs_endpoint": "",
    "auth_header": "Authorization",
    "auth_scheme": "Bearer",
    "auth_secret_ref": "",
}
_CDBM_SERVER_LOG_LIMIT = 4 * 1024 * 1024


def _cdbm_server_paths(db: str) -> dict[str, pathlib.Path]:
    d = cdbm_engine_ensure_db_layout(db)
    paths = {"records": d["servers_cfg"], "configs": d["server_configs"],
             "secrets": d["server_secrets"], "logs": d["server_logs"]}
    paths["logs"].mkdir(mode=0o700, parents=True, exist_ok=True)
    if paths["logs"].is_symlink():
        raise PermissionError("The server log directory must not be a symbolic link.")
    os.chmod(paths["logs"], 0o700)
    return paths


def _cdbm_server_key(name: str) -> str:
    return hashlib.sha256(name.encode("utf-8")).hexdigest()[:20]


def _cdbm_server_name(value: str) -> str:
    value = valid_name(value.strip(), "server name")
    if not value or len(value) > 96:
        raise ValueError("Server names must contain between 1 and 96 characters.")
    return value


def _cdbm_server_records(db: str) -> dict[str, dict[str, Any]]:
    raw = _read_json_object(_cdbm_server_paths(db)["records"])
    records: dict[str, dict[str, Any]] = {}
    for key, value in raw.items():
        if isinstance(value, dict):
            records[str(key)] = dict(value)
    return records


def _cdbm_server_write_records(db: str, records: dict[str, dict[str, Any]]) -> None:
    cdbm_engine_atomic_write_json(_cdbm_server_paths(db)["records"], records, 0o600)


def _cdbm_server_configs(db: str) -> dict[str, dict[str, Any]]:
    raw = _read_json_object(_cdbm_server_paths(db)["configs"])
    return {str(k): dict(v) for k, v in raw.items() if isinstance(v, dict)}


def _cdbm_server_write_configs(db: str, configs: dict[str, dict[str, Any]]) -> None:
    cdbm_engine_atomic_write_json(_cdbm_server_paths(db)["configs"], configs, 0o600)


def _cdbm_server_secret_records(db: str) -> dict[str, str]:
    raw = _read_json_object(_cdbm_server_paths(db)["secrets"])
    return {str(k): str(v) for k, v in raw.items()}


def _cdbm_server_write_secrets(db: str, secrets_map: dict[str, str]) -> None:
    cdbm_engine_atomic_write_json(_cdbm_server_paths(db)["secrets"], secrets_map, 0o600)


def _cdbm_server_log_path(db: str, name: str) -> pathlib.Path:
    return _cdbm_server_paths(db)["logs"] / f"{_cdbm_server_key(name)}.jsonl"


def _cdbm_server_redact(db: str, value: Any) -> str:
    rendered = _cdbm_redact_text(value)
    with contextlib.suppress(Exception):
        for secret in _cdbm_server_secret_records(db).values():
            if secret:
                rendered = rendered.replace(secret, "[REDACTED-SECRET]")
    return rendered


def _cdbm_server_append_log(db: str, name: str, action: str, content: Any,
                            severity: str = "info", details: dict[str, Any] | None = None) -> None:
    path = _cdbm_server_log_path(db, name)
    _cdbm_private_dir(path.parent)
    record = {
        "timestamp": dt.datetime.now(dt.timezone.utc).isoformat(timespec="milliseconds"),
        "server": name,
        "api_name": str((_cdbm_server_configs(db).get(name) or {}).get("api_name") or name),
        "action": str(action).upper()[:64],
        "severity": str(severity).lower(),
        "content": _cdbm_server_redact(db, content),
        "details": _cdbm_server_safe_response(_cdbm_redact_object(details or {}), db),
    }
    encoded = (json.dumps(record, ensure_ascii=False, separators=(",", ":")) + "\n").encode("utf-8")
    flags = os.O_CREAT | os.O_APPEND | os.O_WRONLY | getattr(os, "O_NOFOLLOW", 0)
    fd = os.open(path, flags, 0o600)
    try:
        if os.fstat(fd).st_size + len(encoded) > _CDBM_SERVER_LOG_LIMIT:
            os.close(fd)
            fd = -1
            archive = path.with_suffix(path.suffix + ".1")
            with contextlib.suppress(FileNotFoundError): archive.unlink()
            if path.exists() and not path.is_symlink(): os.replace(path, archive)
            fd = os.open(path, flags, 0o600)
        os.write(fd, encoded)
        os.fsync(fd)
    finally:
        if fd >= 0:
            os.close(fd)


def _cdbm_server_url(record: dict[str, Any], endpoint_override: str | None = None) -> str:
    base = str(record.get("endpoint", "")).strip().rstrip("/")
    parsed = urllib.parse.urlsplit(base)
    if parsed.scheme not in {"http", "https"} or not parsed.hostname or parsed.username or parsed.password or parsed.query or parsed.fragment:
        raise ValueError("Server endpoint must be an absolute HTTP(S) URL without embedded credentials, query strings, or fragments.")
    tls = bool(record.get("tls", parsed.scheme == "https"))
    if tls and parsed.scheme != "https":
        raise ValueError("TLS is enabled; the server endpoint must use HTTPS.")
    if not tls and parsed.scheme != "http":
        raise ValueError("TLS is disabled; the server endpoint must use HTTP. Certificate verification is never disabled.")
    if parsed.port is not None and not 1 <= parsed.port <= 65535:
        raise ValueError("Server endpoint contains an invalid port.")
    target = str(endpoint_override if endpoint_override is not None else record.get("target_api", "/status")).strip()
    if not target:
        target = "/status"
    if not target.startswith("/"):
        target = "/" + target
    path = urllib.parse.urlsplit(target)
    if path.scheme or path.netloc or path.query or path.fragment or ".." in path.path.split("/"):
        raise ValueError("Server API paths must be relative to the configured endpoint and cannot contain traversal or query components.")
    return base + target


def _cdbm_server_request(db: str, name: str, record: dict[str, Any],
                         endpoint_override: str | None = None) -> dict[str, Any]:
    url = _cdbm_server_url(record, endpoint_override)
    configs = {**_CDBM_SERVER_CONFIG_DEFAULTS, **_cdbm_server_configs(db).get(name, {})}
    headers = {"Accept": "application/json", "User-Agent": f"CustomDB-Manager/{APP_VERSION}"}
    secret_id = str(configs.get("auth_secret_ref", ""))
    secret_value = ""
    if secret_id:
        secrets_map = _cdbm_server_secret_records(db)
        if secret_id not in secrets_map:
            raise FileNotFoundError(f"Configured server credential '{secret_id}' does not exist in the encrypted server vault.")
        secret_value = secrets_map[secret_id]
        header_name = str(configs.get("auth_header", "Authorization"))
        if not re.fullmatch(r"[!#$%&'*+.^_`|~0-9A-Za-z-]{1,128}", header_name):
            raise ValueError("Configured server authentication header is invalid.")
        scheme = str(configs.get("auth_scheme", "Bearer")).strip()
        headers[header_name] = f"{scheme} {secret_value}" if scheme else secret_value
    timeout = int(record.get("timeout", 5))
    request = urllib.request.Request(url, headers=headers, method="GET")
    started = time.monotonic()
    response_body = b""
    status_code = 0
    response_headers: dict[str, str] = {}
    error = ""
    try:
        context = ssl.create_default_context() if record.get("tls") else None
        try:
            with urllib.request.urlopen(request, timeout=timeout, context=context) as response:
                status_code = int(response.status)
                response_headers = {str(k).lower(): str(v) for k, v in response.headers.items()}
                response_body = response.read(2_000_001)
                if len(response_body) > 2_000_000:
                    raise RuntimeError("Remote server response exceeded the 2 MiB safety limit.")
        except urllib.error.HTTPError as exc:
            status_code = int(exc.code)
            response_headers = {str(k).lower(): str(v) for k, v in exc.headers.items()} if exc.headers else {}
            response_body = exc.read(2_000_001)
            error = f"HTTP {status_code}"
    except Exception as exc:
        error = _cdbm_server_redact(db, str(exc))
    finally:
        request.headers.clear()
        request.unredirected_hdrs.clear()
        request.data = None
        headers.clear()
        secret_value = ""
    latency_ms = round((time.monotonic() - started) * 1000, 2)
    body_text = response_body.decode("utf-8", errors="replace")
    try:
        body_json = json.loads(body_text) if body_text else {}
    except json.JSONDecodeError:
        body_json = {}
    remote_version = ""
    if isinstance(body_json, dict):
        for key in ("version", "engine_version", "server_version", "application_version"):
            if body_json.get(key):
                remote_version = str(body_json[key])
                break
        if not remote_version and isinstance(body_json.get("server"), dict):
            remote_version = str(body_json["server"].get("version", ""))
    if not remote_version:
        remote_version = response_headers.get("x-customdb-version", "")
    success = 200 <= status_code < 300 and not error
    return {"success": success, "status_code": status_code, "latency_ms": latency_ms,
            "remote_version": remote_version or "unknown", "response": body_json if isinstance(body_json, (dict, list)) else body_text[:4000],
            "error": error or ("" if success else f"HTTP {status_code}"), "url": url}


def _cdbm_server_check(db: str, name: str, record: dict[str, Any],
                       persist: bool = True) -> dict[str, Any]:
    result = _cdbm_server_request(db, name, record)
    status = "online" if result["success"] else "offline"
    updated = dict(record)
    updated.update({"status": status, "last_checked_at": dt.datetime.now(dt.timezone.utc).isoformat(timespec="milliseconds"),
                    "latency_ms": result["latency_ms"], "remote_version": result["remote_version"],
                    "last_http_status": result["status_code"], "last_error": result["error"]})
    _cdbm_server_append_log(db, name, "API_HEALTHCHECK", f"HTTP {result['status_code']} in {result['latency_ms']} ms; status={status}; version={result['remote_version']}; {result['error']}",
                            "info" if result["success"] else "warning", {"latency_ms": result["latency_ms"], "http_status": result["status_code"]})
    if persist:
        records = _cdbm_server_records(db)
        if name in records:
            records[name] = updated
            _cdbm_server_write_records(db, records)
    if not result["success"]:
        emit_webhook_event(db, "server.alert", {"server": name, "type": "availability", "http_status": result["status_code"], "error": result["error"]})
    return {**result, "status": status, "record": updated}


def _cdbm_server_safe_response(value: Any, db: str) -> Any:
    sensitive = {"authorization", "token", "secret", "password", "api_key", "access_key", "private_key"}
    if isinstance(value, dict):
        return {str(key): ("[REDACTED-SECRET]" if str(key).casefold() in sensitive else _cdbm_server_safe_response(item, db))
                for key, item in value.items()}
    if isinstance(value, list):
        return [_cdbm_server_safe_response(item, db) for item in value]
    if isinstance(value, str):
        return _cdbm_server_redact(db, value)
    return value


def _cdbm_server_public_record(name: str, record: dict[str, Any]) -> dict[str, Any]:
    return {"name": name, "endpoint": record.get("endpoint", ""), "target_api": record.get("target_api", "/status"),
            "timeout": record.get("timeout", 5), "tls": bool(record.get("tls", False)),
            "status": record.get("status", "unknown"), "latency_ms": record.get("latency_ms"),
            "remote_version": record.get("remote_version", "unknown"), "last_http_status": record.get("last_http_status"),
            "last_checked_at": record.get("last_checked_at"), "last_error": record.get("last_error", "")}


def server_list(db: str, as_json: bool = False) -> list[dict[str, Any]]:
    records = _cdbm_server_records(db)
    output = []
    for name in sorted(records, key=str.casefold):
        record = records[name]
        try:
            checked = _cdbm_server_check(db, name, record, persist=True)
            record = checked["record"]
        except Exception as exc:
            record = dict(record)
            record.update({"status": "offline", "last_error": _cdbm_server_redact(db, str(exc))})
            _cdbm_server_append_log(db, name, "HEALTHCHECK_ERROR", record["last_error"], "warning")
        output.append(_cdbm_server_public_record(name, record))
    if as_json:
        print(json.dumps({"status": "success", "count": len(output), "servers": output}, ensure_ascii=False, indent=2))
    else:
        print(f"{CYAN}{BOLD}Registered Servers ({db}){RESET}")
        if not output:
            print("  (No servers registered)")
        for item in output:
            color = GREEN if item["status"] == "online" else RED if item["status"] == "offline" else YELLOW
            print(f"  {item['name']}: {color}{item['status'].upper()}{RESET}  {item['endpoint']}  {item['latency_ms'] if item['latency_ms'] is not None else '-'} ms  version={item['remote_version']}")
    return output


def server_status(db: str, name: str, as_json: bool = False) -> dict[str, Any]:
    name = _cdbm_server_name(name)
    records = _cdbm_server_records(db)
    if name not in records:
        raise FileNotFoundError(f"Server '{name}' is not registered in database '{db}'.")
    result = _cdbm_server_check(db, name, records[name], persist=True)
    output = _cdbm_server_public_record(name, result["record"])
    output.update({"reachable": result["success"], "response": _cdbm_server_safe_response(result["response"], db), "error": _cdbm_server_redact(db, result["error"])})
    if as_json:
        print(json.dumps({"status": "success" if result["success"] else "error", "server": output}, ensure_ascii=False, indent=2))
    else:
        print(f"{CYAN}{BOLD}Server Status: {name}{RESET}")
        print(f"  - Connection: {GREEN if result['success'] else RED}{output['status'].upper()}{RESET}")
        print(f"  - Endpoint: {output['endpoint']}{output['target_api']}")
        print(f"  - API version: {output['remote_version']}")
        print(f"  - HTTP status: {output['last_http_status']}")
        print(f"  - Latency: {output['latency_ms']} ms")
        print(f"  - TLS: {'enabled' if output['tls'] else 'disabled'}")
        if output["error"]:
            print(f"  - Error: {output['error']}")
    _cdbm_server_append_log(db, name, "STATUS_CHECKED" if result["success"] else "STATUS_FAILED",
                            f"Healthcheck completed: {output['status']} ({output['latency_ms']} ms).", 
                            "info" if result["success"] else "warning", {"http_status": output["last_http_status"]})
    return output


def _cdbm_server_prompt_record(name: str | None = None, current: dict[str, Any] | None = None) -> tuple[str, dict[str, Any]]:
    current = dict(current or {})
    show_cli_banner()
    chosen_name = _cdbm_server_name(prompt_value("Server name", name or ""))
    endpoint = prompt_value("Server URL/endpoint", str(current.get("endpoint", "https://localhost:8080"))).rstrip("/")
    parsed = urllib.parse.urlsplit(endpoint)
    tls_default = "true" if parsed.scheme == "https" else "false"
    tls_text = prompt_value("Require HTTPS/TLS (true/false)", str(current.get("tls", tls_default)).lower()).lower()
    if tls_text not in {"true", "false"}:
        raise ValueError("TLS must be true or false.")
    tls = tls_text == "true"
    target_api = prompt_value("Target API healthcheck path", str(current.get("target_api", "/status")))
    if not target_api.startswith("/"):
        target_api = "/" + target_api
    timeout_text = prompt_value("Request timeout in seconds (1-120)", str(current.get("timeout", 5)))
    if not timeout_text.isdigit() or not 1 <= int(timeout_text) <= 120:
        raise ValueError("Server timeout must be between 1 and 120 seconds.")
    record = {**current, "endpoint": endpoint, "target_api": target_api, "timeout": int(timeout_text), "tls": tls,
              "created_at": current.get("created_at") or dt.datetime.now(dt.timezone.utc).isoformat(),
              "updated_at": dt.datetime.now(dt.timezone.utc).isoformat(), "status": current.get("status", "unknown")}
    _cdbm_server_url(record)
    return chosen_name, record


def server_setup(db: str) -> None:
    name, record = _cdbm_server_prompt_record()
    records = _cdbm_server_records(db)
    if name in records:
        raise FileExistsError(f"Server '{name}' is already registered.")
    configs = _cdbm_server_configs(db)
    config = dict(_CDBM_SERVER_CONFIG_DEFAULTS)
    config["api_name"] = name
    configs[name] = config
    _cdbm_server_write_configs(db, configs)
    records[name] = record
    _cdbm_server_write_records(db, records)
    try:
        checked = _cdbm_server_check(db, name, record, persist=True)
        cprint(f"Server '{name}' registered; initial healthcheck: {checked['status']} ({checked['latency_ms']} ms).", GREEN if checked["success"] else YELLOW)
    except Exception as exc:
        _cdbm_server_append_log(db, name, "SETUP_HEALTHCHECK_FAILED", str(exc), "warning")
        cprint(f"Server '{name}' registered with an offline initial status: {_cdbm_server_redact(db, str(exc))}", YELLOW)


def server_edit(db: str, name: str) -> None:
    name = _cdbm_server_name(name)
    records = _cdbm_server_records(db)
    if name not in records:
        raise FileNotFoundError(f"Server '{name}' is not registered in database '{db}'.")
    new_name, candidate = _cdbm_server_prompt_record(name, records[name])
    if new_name != name and new_name in records:
        raise FileExistsError(f"Server '{new_name}' is already registered.")
    probe = _cdbm_server_request(db, name, candidate)
    if not probe["success"]:
        _cdbm_server_append_log(db, name, "EDIT_HANDSHAKE_FAILED", probe["error"], "warning", {"http_status": probe["status_code"]})
        raise RuntimeError(f"Updated endpoint handshake failed with HTTP {probe['status_code']}: {probe['error']}. Existing server configuration was preserved.")
    candidate.update({"status": "online", "latency_ms": probe["latency_ms"], "remote_version": probe["remote_version"],
                      "last_http_status": probe["status_code"], "last_checked_at": dt.datetime.now(dt.timezone.utc).isoformat(timespec="milliseconds"), "last_error": ""})
    del records[name]
    records[new_name] = candidate
    _cdbm_server_write_records(db, records)
    configs = _cdbm_server_configs(db)
    configs[new_name] = configs.pop(name, dict(_CDBM_SERVER_CONFIG_DEFAULTS))
    configs[new_name]["api_name"] = configs[new_name].get("api_name") or new_name
    _cdbm_server_write_configs(db, configs)
    cprint(f"Server '{new_name}' updated and handshake verified ({probe['latency_ms']} ms).")


def server_delete(db: str, name: str) -> None:
    name = _cdbm_server_name(name)
    records = _cdbm_server_records(db)
    if name not in records:
        raise FileNotFoundError(f"Server '{name}' is not registered in database '{db}'.")
    answer = input(f"Delete server '{name}' and its associated credential reference? Local audit logs will be retained. (yes/no): ").strip().lower()
    if answer != "yes":
        cprint("Action cancelled.", YELLOW)
        return
    configs = _cdbm_server_configs(db)
    secret_id = str(configs.get(name, {}).get("auth_secret_ref", ""))
    del records[name]
    _cdbm_server_write_records(db, records)
    configs.pop(name, None)
    _cdbm_server_write_configs(db, configs)
    if secret_id and not any(str(item.get("auth_secret_ref", "")) == secret_id for item in configs.values()):
        secrets_map = _cdbm_server_secret_records(db)
        secrets_map.pop(secret_id, None)
        _cdbm_server_write_secrets(db, secrets_map)
    cprint(f"Server '{name}', its unshared credential reference, and configuration were removed. Local audit logs were retained.")


def server_configs(db: str, args: list[str], as_json: bool = False) -> dict[str, Any]:
    if not args:
        raise ValueError("Usage: server_configs <name> [key] [value] [--json]")
    name = _cdbm_server_name(args[0])
    if name not in _cdbm_server_records(db):
        raise FileNotFoundError(f"Server '{name}' is not registered in database '{db}'.")
    configs = _cdbm_server_configs(db)
    config = {**_CDBM_SERVER_CONFIG_DEFAULTS, **configs.get(name, {})}
    remaining = args[1:]
    if len(remaining) == 0:
        output = {"server": name, "config": config}
        if as_json: print(json.dumps({"status": "success", **output}, ensure_ascii=False, indent=2))
        else:
            print(f"{CYAN}{BOLD}Server Configuration: {name}{RESET}")
            for key, value in sorted(config.items()): print(f"  {key}: {value if value != '' else '(unset)'}")
        return output
    if len(remaining) != 2:
        raise ValueError("Usage: server_configs <name> [key] [value] [--json]")
    key, value = remaining
    if key == "poll_interval":
        if not value.isdigit() or not 1 <= int(value) <= 3600: raise ValueError("poll_interval must be between 1 and 3600 seconds.")
        config[key] = int(value)
    elif key == "alert_threshold_ms":
        if not value.isdigit() or not 50 <= int(value) <= 120000: raise ValueError("alert_threshold_ms must be between 50 and 120000 milliseconds.")
        config[key] = int(value)
    elif key == "timeout":
        if not value.isdigit() or not 1 <= int(value) <= 120: raise ValueError("timeout must be between 1 and 120 seconds.")
        records = _cdbm_server_records(db); records[name]["timeout"] = int(value); _cdbm_server_write_records(db, records)
    elif key == "logs_endpoint":
        if value:
            if not value.startswith("/") or ".." in value.split("/") or "?" in value or "#" in value: raise ValueError("logs_endpoint must be a local absolute API path without query or traversal components.")
        config[key] = value
    elif key == "api_name":
        if not value or len(value) > 128 or any(ord(ch) < 32 for ch in value): raise ValueError("api_name must contain 1-128 printable characters.")
        config[key] = value
    elif key == "auth_header":
        if not re.fullmatch(r"[!#$%&'*+.^_`|~0-9A-Za-z-]{1,128}", value): raise ValueError("auth_header is not a valid HTTP header name.")
        config[key] = value
    elif key == "auth_scheme":
        if len(value) > 64 or any(ch.isspace() for ch in value): raise ValueError("auth_scheme must be a single token of at most 64 characters.")
        config[key] = value
    elif key == "auth_secret_ref":
        secrets_map = _cdbm_server_secret_records(db)
        if value and value not in secrets_map: raise FileNotFoundError(f"Server credential '{value}' does not exist. Add it with server_secret add first.")
        config[key] = value
    else:
        raise ValueError("Supported keys: poll_interval, alert_threshold_ms, timeout, logs_endpoint, api_name, auth_header, auth_scheme, auth_secret_ref.")
    configs[name] = config
    _cdbm_server_write_configs(db, configs)
    _cdbm_server_append_log(db, name, "CONFIG_UPDATED", f"Configuration key '{key}' updated.", "info", {"key": key})
    cprint(f"Server '{name}' configuration '{key}' updated.")
    return {"server": name, "config": config}


def server_secret(db: str, args: list[str]) -> None:
    if not args or args[0].lower() == "list":
        if len(args) > 2: raise ValueError("Usage: server_secret list [key]")
        records = _cdbm_server_secret_records(db)
        selected = args[1] if len(args) == 2 else ""
        if selected and selected not in records: raise FileNotFoundError(f"Server credential '{selected}' does not exist.")
        visible = {selected: records[selected]} if selected else records
        print(f"{CYAN}{BOLD}Encrypted Server Credentials ({db}){RESET}")
        if not visible: print("  (No server credentials registered)")
        for key in sorted(visible):
            print(f"  - {key}: [stored in encrypted vault]")
        return
    action = args[0].lower()
    if action == "add":
        if len(args) > 2: raise ValueError("Usage: server_secret add [key]")
        records = _cdbm_server_secret_records(db)
        key = args[1] if len(args) == 2 else f"server_secret_{len(records) + 1}"
        valid_name(key, "server credential identifier")
        if key in records: raise FileExistsError(f"Server credential '{key}' already exists.")
        value = getpass.getpass("Enter server credential (input hidden): ")
        confirmation = getpass.getpass("Confirm server credential: ")
        if not hmac.compare_digest(value, confirmation): raise ValueError("Credential confirmation did not match.")
        if len(value) < 16 or any(ch in value for ch in "\r\n\x00"): raise ValueError("Server credentials must contain at least 16 characters and no control line breaks.")
        records[key] = value
        _cdbm_server_write_secrets(db, records)
        _cdbm_server_append_log(db, "credential-vault", "SECRET_ADDED", f"Encrypted credential '{key}' added.")
        cprint(f"Server credential '{key}' stored in the encrypted local vault.")
        return
    if action == "remove":
        if len(args) != 2: raise ValueError("Usage: server_secret remove <key>")
        key = args[1]
        records = _cdbm_server_secret_records(db)
        if key not in records: raise FileNotFoundError(f"Server credential '{key}' does not exist.")
        if any(str(config.get("auth_secret_ref", "")) == key for config in _cdbm_server_configs(db).values()):
            raise ValueError(f"Server credential '{key}' is still referenced by a registered server configuration.")
        del records[key]
        _cdbm_server_write_secrets(db, records)
        _cdbm_server_append_log(db, "credential-vault", "SECRET_REMOVED", f"Encrypted credential '{key}' removed.")
        cprint(f"Server credential '{key}' removed.")
        return
    raise ValueError("Usage: server_secret <add|remove|list> [key]")


def server_logs(db: str, name: str, args: list[str], as_json: bool = False) -> list[dict[str, Any]]:
    name = _cdbm_server_name(name)
    if name not in _cdbm_server_records(db) and not _cdbm_server_log_path(db, name).is_file():
        raise FileNotFoundError(f"Server '{name}' is not registered and has no retained audit log in database '{db}'.")
    limit = 100
    for item in args:
        if item.startswith("--limit="):
            raw = item.split("=", 1)[1]
            if not raw.isdigit() or not 1 <= int(raw) <= 10000: raise ValueError("--limit must be between 1 and 10000.")
            limit = int(raw)
        else: raise ValueError("Usage: server_logs <name> [--limit=N] [--json]")
    path = _cdbm_server_log_path(db, name)
    entries: list[dict[str, Any]] = []
    if path.is_file() and not path.is_symlink():
        for line in path.read_text(encoding="utf-8", errors="replace").splitlines()[-limit:]:
            try:
                item = json.loads(line)
                if isinstance(item, dict): entries.append(item)
            except json.JSONDecodeError:
                continue
    if as_json: print(json.dumps({"status": "success", "server": name, "count": len(entries), "logs": entries}, ensure_ascii=False, indent=2))
    else:
        if not entries: print(f"No local activity, alert, or audit records for server '{name}'.")
        for item in entries:
            timestamp = str(item.get("timestamp", ""))
            try: timestamp = dt.datetime.fromisoformat(timestamp).astimezone().strftime("%d/%m/%Y %H:%M:%S.%f")[:-3]
            except Exception: pass
            api_name = str(item.get("api_name", name))
            action = str(item.get("action", "EVENT")).upper()
            content = _cdbm_server_redact(db, item.get("content", ""))
            print(f"{GRAY}[{timestamp}] [{api_name}] [{action}]{RESET} \033[1;37m{content}{RESET}")
    return entries


def _cdbm_server_cli_open(db: str, name: str) -> None:
    name = _cdbm_server_name(name)
    if name not in _cdbm_server_records(db): raise FileNotFoundError(f"Server '{name}' is not registered in database '{db}'.")
    script = str(SHELL_SCRIPT)
    args = ["bash", script, "--db-manager-internal", "--server-cli-session", db, name]
    label = re.sub(r"[^A-Za-z0-9_.-]+", "-", name)[:32] or "server"
    if os.environ.get("TMUX") and shutil.which("tmux"):
        session = f"cdbm-server-{_cdbm_server_key(name)}"
        command = " ".join(shlex.quote(part) for part in args)
        result = subprocess.run(["tmux", "new-session", "-d", "-s", session, "-n", label, command], capture_output=True, text=True)
        if result.returncode:
            raise RuntimeError(f"Unable to open the server dashboard in tmux: {result.stderr.strip()}")
    else:
        terminal = shutil.which("gnome-terminal") or shutil.which("x-terminal-emulator") or shutil.which("xterm")
        if not terminal:
            raise RuntimeError("No detached terminal is available. Install tmux or a graphical x-terminal-emulator.")
        if pathlib.Path(terminal).name == "gnome-terminal":
            subprocess.Popen([terminal, "--title", f"CDBM Server — {name}", "--", *args], start_new_session=True,
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        elif pathlib.Path(terminal).name == "xterm":
            subprocess.Popen([terminal, "-T", f"CDBM Server — {name}", "-e", *args], start_new_session=True,
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        else:
            subprocess.Popen([terminal, "-e", *args], start_new_session=True,
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    _cdbm_server_append_log(db, name, "CLI_OPENED", "Detached server dashboard started.")
    cprint(f"Detached server dashboard opened for '{name}'.")


def _cdbm_server_terminal_text(value: Any) -> str:
    rendered = str(value)
    rendered = re.sub(r"\x1b(?:\[[0-?]*[ -/]*[@-~]|\][^\x07]*(?:\x07|\x1b\\))", "", rendered)
    return "".join(ch if ch in "\n\r\t" or ord(ch) >= 32 else f"\\x{ord(ch):02x}" for ch in rendered)


def _cdbm_server_cli_print(name: str, api_name: str, action: str, content: Any) -> None:
    timestamp = dt.datetime.now().astimezone().strftime("%d/%m/%Y %H:%M:%S.%f")[:-3]
    name_db = getattr(_CDBM_SECRET_LOCAL, "server_cli_db", "")
    safe_content = _cdbm_server_terminal_text(_cdbm_server_redact(name_db, content) if name_db else content)
    safe_api = _cdbm_server_terminal_text(api_name)
    safe_action = _cdbm_server_terminal_text(action).upper()
    print(f"{GRAY}[{timestamp}] [{safe_api}] [{safe_action}]{RESET} \033[1;37m{safe_content}{RESET}", flush=True)


def server_cli_session_main(db: str, name: str) -> int:
    name = _cdbm_server_name(name)
    records = _cdbm_server_records(db)
    if name not in records: raise FileNotFoundError(f"Server '{name}' is not registered in database '{db}'.")
    configs = {**_CDBM_SERVER_CONFIG_DEFAULTS, **_cdbm_server_configs(db).get(name, {})}
    api_name = str(configs.get("api_name") or name)
    _CDBM_SECRET_LOCAL.server_cli_db = db
    terminal_layout = bool(sys.stdout.isatty())
    if terminal_layout:
        sys.stdout.write("\033[2J\033[H")
    print(f"{CYAN}=================================================={RESET}")
    print(f"{BOLD}        CUSTOM DB MANAGER CLI - Version {APP_VERSION}   {RESET}")
    print(f"{CYAN}=================================================={RESET}")
    print(f"{BOLD}SERVER DASHBOARD: {name}  |  API: {api_name}{RESET}")
    print(f"{GRAY}Polling interval: {configs['poll_interval']}s | Press Ctrl+C to close this dashboard.{RESET}\n")
    if terminal_layout:
        sys.stdout.write("\033[6;1r\033[6;1H")
        sys.stdout.flush()
    seen_remote: collections.deque[str] = collections.deque(maxlen=4000)
    seen_remote_set: set[str] = set()
    _cdbm_server_cli_print(name, api_name, "DASHBOARD_STARTED", f"Connected dashboard initialized for {records[name].get('endpoint', '')}.")
    try:
        while True:
            record = _cdbm_server_records(db).get(name)
            if record is None:
                _cdbm_server_cli_print(name, api_name, "SERVER_REMOVED", "Server registration was removed; dashboard is stopping.")
                return 0
            poll_endpoint = str(configs.get("logs_endpoint", "")).strip() or str(record.get("target_api", "/status"))
            started = time.monotonic()
            result = _cdbm_server_request(db, name, record, poll_endpoint)
            elapsed = round((time.monotonic() - started) * 1000, 2)
            _cdbm_server_cli_print(name, api_name, "API_REQUEST", f"GET {poll_endpoint}")
            if result["success"]:
                response = result["response"]
                remote_items = []
                if isinstance(response, dict):
                    for key in ("logs", "events", "records", "entries"):
                        if isinstance(response.get(key), list):
                            remote_items = response[key]
                            break
                if remote_items:
                    for item in remote_items[-500:]:
                        fingerprint = hashlib.sha256(json.dumps(item, sort_keys=True, ensure_ascii=False, default=str).encode("utf-8")).hexdigest()
                        if fingerprint in seen_remote_set:
                            continue
                        if len(seen_remote) == seen_remote.maxlen:
                            seen_remote_set.discard(seen_remote[0])
                        seen_remote.append(fingerprint)
                        seen_remote_set.add(fingerprint)
                        if isinstance(item, dict):
                            action = str(item.get("action") or item.get("event") or item.get("type") or item.get("method") or "REMOTE_LOG")
                            content = item.get("content", item.get("message", item.get("log", item.get("data", item))))
                        else:
                            action, content = "REMOTE_LOG", item
                        safe_content = _cdbm_server_safe_response(content, db)
                        rendered = json.dumps(safe_content, ensure_ascii=False, separators=(",", ":")) if isinstance(safe_content, (dict, list)) else str(safe_content)
                        _cdbm_server_cli_print(name, api_name, action, rendered)
                        _cdbm_server_append_log(db, name, action, rendered, "info")
                        emit_webhook_event(db, "server.log_received", {"server": name, "api_name": api_name, "action": action})
                else:
                    if isinstance(response, dict):
                        summary = _cdbm_server_safe_response(response, db)
                        content = json.dumps(summary, ensure_ascii=False, separators=(",", ":"))[:3000]
                    else:
                        content = _cdbm_server_redact(db, response)[:3000]
                    _cdbm_server_cli_print(name, api_name, "API_RESPONSE", f"HTTP {result['status_code']} in {elapsed} ms; {content}")
                    _cdbm_server_append_log(db, name, "API_RESPONSE", f"HTTP {result['status_code']} in {elapsed} ms; {content}", "info", {"http_status": result["status_code"], "latency_ms": elapsed})
                threshold = int(configs.get("alert_threshold_ms", 1500))
                if elapsed >= threshold:
                    _cdbm_server_cli_print(name, api_name, "LATENCY_ALERT", f"Response time {elapsed} ms exceeded threshold {threshold} ms.")
                    _cdbm_server_append_log(db, name, "LATENCY_ALERT", f"Response time {elapsed} ms exceeded threshold {threshold} ms.", "warning")
                    emit_webhook_event(db, "server.alert", {"server": name, "type": "latency", "latency_ms": elapsed, "threshold_ms": threshold})
            else:
                content = f"HTTP {result['status_code'] or 'N/A'}; {result['error']}"
                _cdbm_server_cli_print(name, api_name, "API_ERROR", content)
                _cdbm_server_append_log(db, name, "API_ERROR", content, "error", {"http_status": result["status_code"]})
            time.sleep(max(1, min(int(configs.get("poll_interval", 2)), 3600)))
    except KeyboardInterrupt:
        _cdbm_server_cli_print(name, api_name, "DASHBOARD_STOPPED", "Dashboard closed by operator.")
        return 0
    finally:
        if terminal_layout:
            sys.stdout.write("\033[r\033[?25h")
            sys.stdout.flush()
        with contextlib.suppress(AttributeError):
            del _CDBM_SECRET_LOCAL.server_cli_db


def server_command(db: str, command: str, args: list[str]) -> int:
    if command == "server_list":
        server_list(db, as_json="--json" in args); return 0
    if command == "server_status":
        selected = [x for x in args if x != "--json"]
        if len(selected) != 1: raise ValueError("Usage: server_status <name> [--json]")
        result = server_status(db, selected[0], as_json="--json" in args)
        return 0 if result["reachable"] else 1
    if command == "server_setup":
        if args: raise ValueError("Usage: server_setup")
        server_setup(db); return 0
    if command == "server_edit":
        if len(args) != 1: raise ValueError("Usage: server_edit <name>")
        server_edit(db, args[0]); return 0
    if command == "server_delete":
        if len(args) != 1: raise ValueError("Usage: server_delete <name>")
        server_delete(db, args[0]); return 0
    if command == "server_configs":
        selected = [x for x in args if x != "--json"]
        server_configs(db, selected, as_json="--json" in args); return 0
    if command == "server_secret":
        server_secret(db, args); return 0
    if command == "server_cli":
        if len(args) != 1: raise ValueError("Usage: server_cli <name>")
        _cdbm_server_cli_open(db, args[0]); return 0
    if command == "server_logs":
        selected = [x for x in args if x != "--json"]
        if not selected: raise ValueError("Usage: server_logs <name> [--limit=N] [--json]")
        server_logs(db, selected[0], selected[1:], as_json="--json" in args); return 0
    raise ValueError(f"Unknown server management command: {command}")

def _dispatch_command(db: str, command: str, raw_args: str) -> int:
    """Return 0 when handled, 2 when the original Bash CLI should handle it."""
    cdbm_engine_migrate_legacy_storage()
    command = command.strip()
    args = parse_args(raw_args)
    try:
        if command in FS_COMMANDS:
            return _fs_command(db, command, args)
        if command == "addon_list":
            addon_list(args); return 0
        if command == "addon_status":
            names = [item for item in args if item != "--json"]
            if len(names) != 1: raise ValueError("Usage: addon_status <name> [--json]")
            addon_status(names[0], as_json="--json" in args); return 0
        if command == "addon_reload":
            if len(args) != 1: raise ValueError("Usage: addon_reload <name>")
            addon_reload_command(args[0], db); return 0
        if command == "addon_inspect":
            if len(args) != 1: raise ValueError("Usage: addon_inspect <file.cdbm-addon>")
            addon_inspect_command(args[0]); return 0
        if command == "addon_start":
            if len(args) != 1: raise ValueError("Usage: addon_start <name>")
            addon_start(args[0], db); return 0
        if command == "addon_stop":
            if len(args) != 1: raise ValueError("Usage: addon_stop <name>")
            addon_stop(args[0], db); return 0
        if command == "addon_delete":
            if len(args) != 1: raise ValueError("Usage: addon_delete <name>")
            addon_delete(args[0], db); return 0
        if command == "addon_install":
            if len(args) != 1: raise ValueError("Usage: addon_install <name|path|url>")
            addon_install(args[0], db); return 0
        if command == "addon_enable":
            if len(args) != 1: raise ValueError("Usage: addon_enable <name>")
            _addon_set_enabled(args[0], True, db); return 0
        if command == "addon_disable":
            if len(args) != 1: raise ValueError("Usage: addon_disable <name>")
            _addon_set_enabled(args[0], False, db); return 0
        if command == "addon_configs":
            if not args: raise ValueError("Usage: addon_configs <name> [key] [value]")
            addon_configs(args[0], args[1:], db); return 0
        if command == "addon_secret":
            if len(args) < 2 or len(args) > 3: raise ValueError("Usage: addon_secret <name> <add|remove|list> [key]")
            addon_secret_command(args[0], args[1], args[2] if len(args) == 3 else None, database=db); return 0
        if command.startswith("server_"):
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            return server_command(db, command, args)
        if command == "create_database":
            parts = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            db_create(parts, event_db=db); return 0
        if command == "drop_database":
            parts = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            db_drop(parts, event_db=db); return 0
        if command == "use":
            if len(args) != 1: raise ValueError("Usage: use <name>")
            name = valid_name(args[0], "database name")
            if not (cdbm_engine_db_dir(name) / f"{name}.db").is_file():
                raise FileNotFoundError(f"Database '{name}' does not exist.")
            cdbm_engine_ensure_db_layout(name)
            cprint(f"Switched to database: {name}")
            emit_webhook_event(name, "database.selected", {"database": name})
            return 0
        if command == "rename_database":
            rename_args = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            db_rename(rename_args); return 0
        if command == "system_process":
            if args and args[0] == "kill":
                if len(args) != 2: raise ValueError("Usage: system_process kill <process|pid|addon:<name>>")
                target = args[1]
                killed = False
                if DB_ROOT.exists():
                    for base in [p for p in DB_ROOT.iterdir() if p.is_dir()]:
                        db_name = base.name
                        for api_type in ("public", "secret"):
                            pf = base / "api" / api_type / "api.pid"
                            matches = (target == db_name or target == api_type or target == f"{db_name}-{api_type}"
                                       or (target.isdigit() and pid_value(pf) == int(target)))
                            if matches and pf.exists():
                                killed = stop_pid_file(pf) or killed
                        for func in ("backup", "backup_delete"):
                            pf = base / "secrets" / "backup" / f"backup_{func}.pid"
                            viewer_pf = base / "secrets" / "backup" / f"backup_{func}_viewer.pid"
                            matches = (target == db_name or target in (func, f"backup_{func}")
                                       or (target.isdigit() and (pid_value(pf) == int(target) or pid_value(viewer_pf) == int(target))))
                            if matches:
                                killed = stop_backup_worker(db_name, func) or killed
                if target.startswith("addon:") or target.startswith("addon-"):
                    addon_name = target.split(":", 1)[1] if target.startswith("addon:") else target[6:]
                    killed = stop_pid_file(_addon_worker_pid_path(addon_name)) or killed
                elif target.isdigit() and ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink():
                    for addon_dir in ADDON_ROOT.iterdir():
                        if addon_dir.is_dir() and not addon_dir.is_symlink():
                            pid_file = addon_dir / "worker.pid"
                            if pid_value(pid_file) == int(target):
                                killed = stop_pid_file(pid_file) or killed
                if not killed:
                    raise FileNotFoundError(f"Managed process '{target}' not found or could not be terminated. Arbitrary system PIDs are not accepted.")
                cprint(f"Managed process '{target}' and its child processes were terminated successfully.")
            else:
                system_process(db)
            return 0
        if command == "system_terminate": system_terminate("--force" in args); return 0
        if command == "import":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            dry_run = "--dry-run" in args
            source_args = [x for x in args if x != "--dry-run"]
            upsert_key = None
            if "--upsert" in source_args:
                position = source_args.index("--upsert")
                if position + 1 >= len(source_args): raise ValueError("--upsert requires a key column name.")
                upsert_key = valid_name(source_args[position + 1], "upsert key")
                del source_args[position:position + 2]
            if len(source_args) != 1: raise ValueError("Usage: import <path> [--dry-run] [--upsert <key>] [--atomic]")
            cdbm_engine_import_database(db, source_args[0], dry_run=dry_run, upsert_key=upsert_key)
            if dry_run:
                emit_webhook_event(db, "data.dry_run_completed", {"source": source_args[0]})
            return 0
        if command == "export":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            emit_webhook_event(db, "data.export_started", {"command": "export"})
            cdbm_engine_export_database(db, args); return 0
        if command == "api_key":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            api_key_command(db, args); return 0
        if command == "api_metrics":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            api_type = args[0] if args else "public"
            return api_metrics_command(db, api_type, "--json" in args)
        if command == "api_key_add":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            api_key_command(db, ["add"] + args); return 0
        if command == "api_key_remove":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            api_key_command(db, ["remove"] + args); return 0
        if command == "api_key_list":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            api_key_command(db, ["list"]); return 0
        if command in ("api_setup", "api_edit", "api_start", "api_stop", "api_delete", "api_status", "api_request"):
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            if command == "api_request": api_request(db, args); return 0
            api_type = args[0] if args else "public"
            if command in ("api_setup", "api_edit") and len(args) >= 10:
                cfg_path = api_cfg_path(db, api_type)
                name, protocol, address, port_text, debug, key1, key2, allow_query_key, read_only = args[1:10]
                remote_access = args[10].lower() if len(args) >= 11 else "false"
                if protocol not in ("http", "https"): raise ValueError("Protocol must be http or https.")
                if not port_text.isdigit() or not (1 <= int(port_text) <= 65535): raise ValueError("Port must be between 1 and 65535.")
                if debug not in ("true", "false") or allow_query_key not in ("true", "false") or read_only not in ("true", "false") or remote_access not in ("true", "false"):
                    raise ValueError("Debug, AllowQueryKey, ReadOnly and RemoteAccess values must be true or false.")
                if remote_access == "true" and protocol != "https":
                    raise ValueError("Automated remote access requires HTTPS.")
                key1, key2 = resolve_key(db, key1), resolve_key(db, key2)
                if not key1 or not key2 or hmac.compare_digest(key1, key2): raise ValueError("Two different, non-empty API keys are required.")
                check_api_port_available(db, api_type, address, int(port_text))
                was_running = process_alive(cfg_path.parent / "api.pid")
                if was_running: stop_pid_file(cfg_path.parent / "api.pid")
                register_key(db, key1); register_key(db, key2)
                write_kv(cfg_path, {"Name": name, "Protocol": protocol, "Address": address, "Port": port_text,
                                    "ApiDebug": debug, "SecretKey1": key1, "SecretKey2": key2,
                                    "AllowQueryKey": allow_query_key, "ReadOnly": read_only, "RemoteAccess": remote_access}, 0o600)
                auth_file = cdbm_link_ensure_remote_access_authorization(db, api_type, read_kv(cfg_path), rotate=(command == "api_setup"))
                if was_running: api_start(db, api_type)
                if auth_file:
                    cprint(f"cdbm-link remote authorization generated: {auth_file}", CYAN)
                cprint(f"API ({api_type}) configuration {'created' if command == 'api_setup' else 'updated'} successfully.")
                return 0
            if api_type not in ("public", "secret"): raise ValueError("API type must be 'public' or 'secret'.")
            if command == "api_setup": api_setup(db, api_type)
            elif command == "api_edit": api_edit(db, api_type)
            elif command == "api_start": api_start(db, api_type)
            elif command == "api_stop":
                pid_path = api_cfg_path(db, api_type).parent / "api.pid"
                if not process_alive(pid_path):
                    stop_pid_file(pid_path)
                    cprint(f"API ({api_type}) is not currently running.", YELLOW)
                else:
                    stop_pid_file(pid_path); cprint(f"API ({api_type}) stopped successfully.")
            elif command == "api_delete":
                p = api_cfg_path(db, api_type).parent
                if not (p / "api.cfg").exists(): raise FileNotFoundError(f"API ({api_type}) does not exist.")
                stop_pid_file(p / "api.pid")
                if p.exists(): shutil.rmtree(p)
                cprint(f"API ({api_type}) deleted successfully.")
            elif command == "api_status": api_status(db, api_type)
            return 0
        if command.startswith("webhook_"):
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            webhook_command(db, command, args); return 0
        if command.startswith("conn_"):
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            if command == "conn_list": cdbm_link_list(db); return 0
            if command == "conn_setup": cdbm_link_setup(db, args); return 0
            if command == "conn_edit": cdbm_link_edit(db, args); return 0
            if command == "conn_configs": cdbm_link_configs(db, args); return 0
            if command == "conn_delete": cdbm_link_delete(db, args); return 0
            if command == "conn_test": cdbm_link_status(db, args, test_only=True); return 0
            if command == "conn_status": cdbm_link_status(db, args, test_only=False); return 0
            if command == "conn_secret": cdbm_link_secret_command(db, args); return 0
            raise ValueError(f"Unknown connection command: {command}")
        if command == "backup":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            force = "--force" in args
            names = [x for x in args if x != "--force"]
            if len(names) > 1: raise ValueError("Backup name cannot contain spaces. Usage: backup <name> [--force]")
            backup_name = names[0] if names else None
            if backup_name:
                valid_backup_name(backup_name)
                cfg = read_backup_config(db)
                suffix = ".tar.gz" if cfg_value(cfg, "auto_compression", "true").lower() == "true" else ".tar"
                if cfg_value(cfg, "encrypt_backups", "false").lower() == "true": suffix += ".enc"
                existing = backup_directory(db, cfg) / (backup_name + suffix)
                if existing.exists() and not force:
                    answer = input(f"Warning: Backup '{backup_name}' already exists and will be overwritten. Proceed? (yes/no): ").strip().lower()
                    if answer != "yes": cprint("Action cancelled.", YELLOW); return 0
                    force = True
            create_backup(db, backup_name, force=force); return 0
        if command == "backups":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            show_backups(db); return 0
        if command == "backup_restore":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            force = "--force" in args; names = [x for x in args if x != "--force"]
            if len(names) != 1: raise ValueError("Usage: backup_restore <name> [--force]")
            restore_backup(db, names[0], force); return 0
        if command == "backup_delete":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            force = "--force" in args; names = [x for x in args if x != "--force"]
            if len(names) != 1: raise ValueError("Usage: backup_delete <name> [--force]")
            if not force:
                ans = input(f"Delete backup '{names[0]}'? (yes/no): ").strip().lower()
                if ans != "yes": cprint("Action cancelled.", YELLOW); return 0
            delete_backup(db, names[0]); return 0
        if command == "backup_schedule":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            backup_schedule(db, args); return 0
        if command == "backup_configs":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            backup_configs(db, args); return 0
        if command == "show_databases":
            cdbm_engine_list_databases(); return 0
        if command == "storage_usage":
            cdbm_engine_storage_usage(db, args); return 0
        if command in ("describe", "dump_db"):
            targets = args if command == "describe" and args else ([db] if not args else [args[0]])
            if not targets or targets == ["none"]: raise ValueError("Database name required. Usage: describe <name>")
            for target in targets:
                cdbm_engine_database_describe(target, metadata_only=(command == "describe"))
            return 0
        if command == "api_permissions":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            api_permissions_command(db, args); return 0
        if command == "show_tables":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            cdbm_engine_table_show(db, args); return 0
        if command == "select_from":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            cdbm_engine_select_tables(db, args); return 0
        if command == "search":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            cdbm_engine_search_table(db, args); return 0
        if command == "index":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            cdbm_engine_index_command(db, args); return 0
        if command == "insert_into":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            groups = [part.strip() for part in raw_args.split("&") if part.strip()]
            if not groups: raise ValueError('Usage: insert_into <table[,table...]> <column> "<value with spaces>" [<column> "<value>"]')
            for group in groups:
                item_args = parse_args(group)
                if len(item_args) < 3: raise ValueError("insert_into requires a table, at least one column, and one value.")
                tables = _csv_names([item_args[0]])
                for table in tables:
                    cdbm_engine_table_insert(db, [table] + item_args[1:])
            return 0
        if command == "create_table":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            parts = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            cdbm_engine_table_create(db, parts); return 0
        if command == "drop_table":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            parts = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            cdbm_engine_table_drop(db, parts); return 0
        if command == "rename_table":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            cdbm_engine_table_rename(db, args); return 0
        if command == "create_column":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            cdbm_engine_column_create(db, args); return 0
        if command == "drop_column":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            cdbm_engine_column_drop(db, args); return 0
        if command == "show_columns":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            if len(args) != 1: raise ValueError("Usage: show_columns <table[,table...]>")
            cdbm_engine_column_show(db, args[0]); return 0
        if command == "rename_column":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            cdbm_engine_column_rename(db, args); return 0
        if command == "column_constraints":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            cdbm_engine_column_constraints_command(db, args); return 0
        if command == "update":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            if len(args) != 4: raise ValueError('Usage: update <table[,table...]> <column> "<old>" "<new>"')
            for table_name in _csv_names([args[0]]): cdbm_engine_update_rows(db, [table_name] + args[1:])
            return 0
        if command == "delete_from":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            if not args: raise ValueError("Usage: delete_from <table[,table...]> [--atomic]")
            for table_name in _csv_names(args):
                cdbm_engine_delete_rows(db, [table_name])
            return 0
        if command == "delete_record":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            groups = [parse_args(part) for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else [args]
            for group in groups:
                if group:
                    for table_name in _csv_names([group[0]]): cdbm_engine_delete_record_rows(db, [table_name] + group[1:])
            return 0
    except KeyboardInterrupt:
        cprint("Operation cancelled.", YELLOW); return 0
    except Exception as exc:
        cprint(f"Error: {exc}", RED); return 1
    return 2


def _json_read_output(db: str, command: str, args: list[str]) -> bool:
    if command == "addon_list":
        addon_list(args + ["--json"])
        return True
    if command == "addon_status":
        if len(args) != 1: raise ValueError("Usage: addon_status <name> [--json]")
        addon_status(args[0], as_json=True)
        return True
    if command == "show_databases":
        items = []
        if DB_ROOT.is_dir() and not DB_ROOT.is_symlink():
            for path in sorted(DB_ROOT.iterdir(), key=lambda p: p.name.casefold()):
                if path.is_dir() and not path.is_symlink() and (path / f"{path.name}.db").is_file():
                    tables = path / "tables"
                    table_names = sorted(item.name for item in tables.iterdir() if item.is_dir() and not item.is_symlink()) if tables.is_dir() else []
                    items.append({"name": path.name, "table_count": len(table_names), "tables": table_names})
        print(json.dumps({"status": "success", "count": len(items), "databases": items}, ensure_ascii=False, indent=2))
        return True
    if command == "describe":
        targets = args or ([db] if db != "none" else [])
        if not targets: raise ValueError("Usage: describe <name> [--json]")
        descriptions = []
        for target in targets:
            name = valid_name(target, "database name")
            base = DB_ROOT / name
            if base.is_symlink() or not (base / f"{name}.db").is_file(): raise FileNotFoundError(f"Database '{name}' does not exist.")
            meta_path = base / f"{name}.db"
            try: metadata = json.loads(meta_path.read_text(encoding="utf-8"))
            except Exception: metadata = {}
            tables_dir = base / "tables"
            summaries = [cdbm_engine_table_metrics(name, item.name) for item in sorted(tables_dir.iterdir(), key=lambda p: p.name.casefold()) if item.is_dir() and not item.is_symlink()] if tables_dir.is_dir() else []
            descriptions.append({"database": name, "metadata": metadata, "tables": summaries, "table_count": len(summaries)})
        payload = descriptions[0] if len(descriptions) == 1 else {"databases": descriptions}
        print(json.dumps({"status": "success", **payload}, ensure_ascii=False, indent=2))
        return True
    if command == "storage_usage":
        cdbm_engine_storage_usage(db, args + ["--json"])
        return True
    if command == "api_metrics":
        api_type = args[0] if args else "public"
        api_metrics_command(db, api_type, as_json=True)
        return True
    if command == "server_list":
        server_list(db, as_json=True)
        return True
    if command == "server_status":
        if len(args) != 1: raise ValueError("Usage: server_status <name> [--json]")
        server_status(db, args[0], as_json=True)
        return True
    if command == "server_logs":
        if not args: raise ValueError("Usage: server_logs <name> [--limit=N] [--json]")
        server_logs(db, args[0], args[1:], as_json=True)
        return True
    if command == "server_configs":
        server_configs(db, args, as_json=True)
        return True
    if command == "select_from":
        tables, limit, offset, conditions, order_by, descending = _cdbm_engine_parse_select_options(args)
        if not tables: raise ValueError('Usage: select_from <table[,table...]> [--where="<column>=<value>"] [--order-by=<column>] [--desc] [--limit=N] [--offset=N]')
        results = []
        for table in tables:
            cols, rows, _ = cdbm_engine_read_table(db, table)
            total = len(rows)
            rows = _cdbm_engine_apply_select_filters(cols, rows, conditions, order_by, descending, db, table)
            matched = len(rows)
            rows = rows[offset:offset + limit] if limit is not None else rows[offset:]
            results.append({"table": table, "columns": cols, "records": [dict(zip(cols, row)) for row in rows],
                            "total": total, "matched": matched, "limit": limit, "offset": offset,
                            "order_by": order_by, "descending": descending,
                            "where": [{"column": col, "operator": op, "value": val} for col, op, val in conditions]})
        payload = results[0] if len(results) == 1 else {"tables": results}
        print(json.dumps({"status": "success", "database": db, **payload}, ensure_ascii=False, indent=2))
        return True
    if command == "search":
        if len(args) < 3: raise ValueError('Usage: search <table> <column> "<value>"')
        table, column, value = args[0], args[1], " ".join(args[2:])
        cols, rows, _ = cdbm_engine_read_table(db, table)
        matches = cdbm_engine_search_rows(db, table, column, value, cols, rows)
        print(json.dumps({"status": "success", "database": db, "table": table, "column": column,
                          "value": value, "total": len(matches),
                          "records": [dict(zip(cols, row)) for row in matches]}, ensure_ascii=False, indent=2))
        return True
    if command == "show_tables":
        tables = sorted(p.name for p in cdbm_engine_dirs(db)["tables"].iterdir() if p.is_dir())
        print(json.dumps({"status": "success", "database": db, "tables": tables}, ensure_ascii=False, indent=2))
        return True
    if command == "webhook_list" and not args:
        webhook_list(db, as_json=True)
        return True
    if command in {"show_dir", "config_dir", "show_files", "config_files"}:
        return _fs_command(db, command, args + (["--json"] if "--json" not in args else [])) == 0
    return False


cdbm_engine_atomic_batch_commands = {
    "create_table", "drop_table", "create_column", "drop_column", "rename_table", "column_constraints",
    "insert_into", "update", "delete_record", "delete_from", "import",
    "create_dir", "drop_dir", "move_dir", "rename_dir", "create_file", "drop_file", "move_file", "rename_file", "edit_file",
}


def cdbm_engine_atomic_dispatch(db: str, command: str, args: list[str]) -> int:
    if command not in cdbm_engine_atomic_batch_commands:
        raise ValueError(f"--atomic is not supported for '{command}'.")
    if db == "none": raise ValueError("--atomic requires an active database.")
    root = DB_ROOT / valid_name(db, "database name")
    if root.is_symlink() or not root.is_dir(): raise PermissionError("Atomic batch root must be a trusted database directory.")
    lock_path = ROOT / "runtime" / f"{db}.atomic.lock"
    lock_path.parent.mkdir(mode=0o700, parents=True, exist_ok=True)
    lock_fd = os.open(lock_path, os.O_CREAT | os.O_RDWR | getattr(os, "O_NOFOLLOW", 0), 0o600)
    try:
        fcntl.flock(lock_fd, fcntl.LOCK_EX)
        with tempfile.TemporaryDirectory(prefix="cdbm-atomic-") as temporary:
            snapshot = pathlib.Path(temporary) / "database-snapshot"
            shutil.copytree(root, snapshot, symlinks=True, copy_function=shutil.copy2)
            restored = False
            try:
                output = io.StringIO()
                with contextlib.redirect_stdout(output), contextlib.redirect_stderr(output):
                    result = dispatch(db, command, shlex.join(args))
                rendered = output.getvalue()
                if rendered:
                    print(rendered, end="" if rendered.endswith("\n") else "\n")
                reported_error = any(re.match(r"^\s*(?:\x1b\[[0-9;]*m)*Error:", line) for line in rendered.splitlines())
                if result != 0 or reported_error:
                    shutil.rmtree(root)
                    shutil.copytree(snapshot, root, symlinks=True, copy_function=shutil.copy2)
                    restored = True
                    result = result or 1
            except BaseException:
                if root.exists() and not root.is_symlink(): shutil.rmtree(root)
                shutil.copytree(snapshot, root, symlinks=True, copy_function=shutil.copy2)
                restored = True
                emit_webhook_event(db, "system.atomic_rollback", {"command": command, "status": "exception"})
                raise
            if restored:
                emit_webhook_event(db, "system.atomic_rollback", {"command": command, "status": "nonzero"})
                cprint(f"Atomic batch '{command}' failed; the database snapshot was restored.", YELLOW)
            else:
                cprint(f"Atomic batch '{command}' completed successfully.", GREEN)
            return result
    finally:
        with contextlib.suppress(OSError): fcntl.flock(lock_fd, fcntl.LOCK_UN)
        os.close(lock_fd)


def _dispatch_impl(db: str, command: str, raw_args: str) -> int:
    """Execute a database-scoped command and publish success/failure audit events."""
    _runtime_authorize_write()
    command = command.strip()
    args = parse_args(raw_args)
    if command == "purge_exclusions":
        return cdbm_purge_exclusions_command(args)
    if command == "secrets_rotate":
        return secrets_rotate_command(args)
    if command == "system_bundle":
        return system_bundle_command(args)
    if "--atomic" in args:
        atomic_args = [item for item in args if item != "--atomic"]
        return cdbm_engine_atomic_dispatch(db, command, atomic_args)
    if command in {"integrity_status", "integrity_review", "integrity_pause", "integrity_exclusions"}:
        return cdbm_protect_command(db, command, args)
    if command == "integrity_logs":
        return cdbm_protect_logs_command(args)
    if command == "audit_export":
        return audit_export_command(args)
    if command.startswith("--conn="):
        connection_name = command.split("=", 1)[1].strip()
        if not connection_name: raise ValueError("--conn requires a registered connection name.")
        if not args: raise ValueError("Use --conn=<name> <command> [arguments].")
        remote_command, remote_args = args[0], args[1:]
        return cdbm_link_connection_execute(db, connection_name, remote_command, remote_args)
    connection_flags = [item for item in args if item.startswith("--conn=")]
    if connection_flags:
        if len(connection_flags) != 1: raise ValueError("Specify exactly one --conn=<name> flag per command.")
        connection_name = connection_flags[0].split("=", 1)[1].strip()
        if not connection_name: raise ValueError("--conn requires a connection name.")
        remote_args = [item for item in args if not item.startswith("--conn=")]
        return cdbm_link_connection_execute(db, connection_name, command, remote_args)
    json_requested = "--json" in args
    if json_requested:
        args = [x for x in args if x != "--json"]
        if db == "none" and command not in {"storage_usage", "addon_list", "show_databases", "describe"}:
            cprint("Error: No active database. Use 'use <name>' first.", RED)
            return 1
        try:
            if _json_read_output(db, command, args):
                if command == "select_from":
                    for table_name in _csv_names([x for x in args if not x.startswith("--")]):
                        emit_webhook_event(db, "record.queried", {"table": table_name, "command": command})
                elif command == "search":
                    emit_webhook_event(db, "record.searched", {"table": args[0] if args else "", "command": command})
                elif command == "show_tables":
                    emit_webhook_event(db, "table.listed", {"command": command, "output": "json"})
                elif command == "webhook_list":
                    emit_webhook_event(db, "webhook.listed", {"command": command, "output": "json"})
                return 0
        except Exception as exc:
            failure_event = _command_failure_event(command)
            if failure_event:
                emit_webhook_event(db, failure_event, {"command": command, "error": str(exc)})
            print(json.dumps({"status": "error", "error": str(exc)}, ensure_ascii=False))
            return 1
        print(json.dumps({"status": "error", "error": f"--json is not supported for '{command}'."}, ensure_ascii=False))
        return 1
    result = _dispatch_command(db, command, shlex.join(args))
    if result == 0:
        event_map = {
            "create_table": "table.created", "drop_table": "table.dropped", "rename_table": "table.renamed",
            "create_column": "column.created", "drop_column": "column.dropped", "rename_column": "column.renamed",
            "insert_into": "record.inserted", "select_from": "record.queried", "search": "record.searched",
            "update": "record.updated", "delete_record": "record.deleted", "delete_from": "table.truncated",
            "index": None, "backup": "backup.created", "backups": "backup.listed", "backup_restore": "backup.restored",
            "backup_delete": "backup.deleted", "backup_schedule": "backup.schedule_updated",
            "backup_configs": "backup.config_updated", "export": "data.exported", "import": None,
            "api_setup": "api.configured", "api_edit": "api.updated", "api_start": "api.started",
            "api_stop": "api.stopped", "api_delete": "api.deleted", "api_permissions": "api.permissions_updated",
            "api_key": None, "api_status": "api.status_checked", "api_request": "api.request_succeeded",
            "webhook_setup": "webhook.added", "webhook_start": "webhook.updated",
            "webhook_stop": "webhook.updated", "webhook_delete": "webhook.removed", "webhook_configs": "webhook.updated",
            "webhook_edit": "webhook.updated", "webhook_test": "webhook.test_queued", "webhook_events": "webhook.events_updated",
            "webhook_secret": None, "webhook_list": "webhook.listed", "webhook_status": "webhook.status_checked",
            "server_list": "server.listed", "server_status": "server.status_checked",
            "server_setup": "server.registered", "server_edit": "server.updated", "server_delete": None,
            "server_configs": None, "server_cli": "server.cli_opened", "server_logs": "server.logs_queried",
            "system_process": None, "storage_usage": None, "conn_setup": "conn.created", "conn_edit": "conn.updated",
            "conn_configs": "conn.config_updated", "conn_delete": "conn.deleted", "conn_test": "conn.tested",
            "conn_status": "conn.status_checked", "conn_list": "conn.listed", "conn_secret": None,
            "show_databases": "database.listed", "describe": "database.described", "dump_db": "database.dumped",
            "show_tables": "table.listed", "show_columns": "column.listed",
        }
        if command == "webhook_secret" and args:
            event = {"add": "webhook.secret_added", "remove": "webhook.secret_removed", "list": "webhook.secret_listed"}.get(args[0], "webhook.operation_failed")
            emit_webhook_event(db, event, {"action": args[0]})
        elif command == "server_secret" and args:
            event = {"add": "server.secret_added", "remove": "server.secret_removed", "list": "server.secret_listed"}.get(args[0], "server.operation_failed")
            emit_webhook_event(db, event, {"action": args[0]})
        elif command == "server_status" and args:
            status_record = _cdbm_server_records(db).get(args[0], {})
            event = "server.status_checked" if status_record.get("status") == "online" else "server.status_failed"
            emit_webhook_event(db, event, {"server": args[0], "status": status_record.get("status", "unknown")})
        elif command == "server_configs":
            if len(args) >= 3:
                emit_webhook_event(db, "server.config_updated", {"server": args[0], "key": args[1]})
            else:
                emit_webhook_event(db, "server.config_checked", {"server": args[0] if args else ""})
        elif command == "server_delete" and args:
            event = "server.delete_cancelled" if args[0] in _cdbm_server_records(db) else "server.deleted"
            emit_webhook_event(db, event, {"server": args[0]})
        elif command == "conn_secret" and args:
            event = {"add": "conn.secret_added", "remove": "conn.secret_removed", "list": "conn.secret_listed"}.get(args[0], "conn.operation_failed")
            emit_webhook_event(db, event, {"action": args[0]})
        elif command == "api_key" and args:
            ev = {"add": "api.key_added", "remove": "api.key_removed", "list": "api.key_listed"}.get(args[0])
            if ev: emit_webhook_event(db, ev, {"action": args[0]})
        elif command == "webhook_configs" and len(args) < 3:
            emit_webhook_event(db, "webhook.config_checked", {"webhook": args[0] if args else ""})
        elif command == "conn_configs" and len(args) < 3:
            emit_webhook_event(db, "conn.config_checked", {"connection": args[0] if args else ""})
        elif command == "index" and len(args) == 2:
            ev = {"on": "index.enabled", "off": "index.disabled", "rebuild": "index.rebuilt", "status": "index.status_checked"}.get(args[1])
            if ev: emit_webhook_event(db, ev, {"table": args[0]})
        elif command == "system_process":
            event = "system.process_killed" if args and args[0] == "kill" else "system.process_listed"
            emit_webhook_event(db, event, {"target": args[1] if len(args) > 1 else ""})
        elif command == "webhook_events":
            emit_webhook_event(db, "webhook.events_updated", {"event": args[0] if args else "", "state": args[1] if len(args) > 1 else ""})
        elif event_map.get(command):
            event = event_map[command]
            if command in {"create_table", "drop_table", "select_from", "delete_from", "show_tables", "create_column", "drop_column", "show_columns", "search", "insert_into", "update", "delete_record"} and args:
                tables = _csv_names([args[0]])
                for table_name in tables:
                    emit_webhook_event(db, event, {"command": command, "table": table_name})
            elif command == "show_databases":
                emit_webhook_event(db, event, {"command": command})
            elif command in {"api_setup", "api_edit"}:
                api_type = args[0] if args else "public"
                remote_state = read_kv(api_cfg_path(db, api_type)).get("RemoteAccess", "false").lower()
                emit_webhook_event(db, event, {"command": command, "api_type": api_type})
                emit_webhook_event(db, "api.remote_access_enabled" if remote_state == "true" else "api.remote_access_disabled",
                                   {"api_type": api_type})
            else:
                emit_webhook_event(db, event, {"command": command})
    else:
        failure_event = _command_failure_event(command)
        if command in {"api_key", "webhook_secret", "conn_secret"} and args:
            action = args[0].lower()
            if command == "api_key":
                failure_event = {"add": "api.key_add_failed", "remove": "api.key_remove_failed", "list": "api.key_list_failed"}.get(action, "api.operation_failed")
            elif command == "webhook_secret":
                failure_event = {"add": "webhook.secret_add_failed", "remove": "webhook.secret_remove_failed", "list": "webhook.secret_list_failed"}.get(action, "webhook.operation_failed")
            else:
                failure_event = {"add": "conn.secret_add_failed", "remove": "conn.secret_remove_failed", "list": "conn.secret_list_failed"}.get(action, "conn.operation_failed")
        elif command == "server_secret" and args:
            failure_event = {"add": "server.secret_add_failed", "remove": "server.secret_remove_failed", "list": "server.secret_list_failed"}.get(args[0].lower(), "server.operation_failed")
        elif command == "index" and len(args) > 1:
            failure_event = {"on": "index.enable_failed", "off": "index.disable_failed", "rebuild": "index.rebuild_failed"}.get(args[1].lower(), "index.operation_failed")
        elif command == "system_process" and not (args and args[0] == "kill"):
            failure_event = "system.process_list_failed"
        if failure_event:
            emit_webhook_event(db, failure_event, {"command": command, "error": "Command execution failed."})
        if command in {"api_setup", "api_edit"}:
            api_type = args[0] if args and args[0] in {"public", "secret"} else "public"
            remote_enabled = read_kv(api_cfg_path(db, api_type)).get("RemoteAccess", "false").lower() == "true"
            if remote_enabled:
                emit_webhook_event(db, "api.remote_access_failed", {"api_type": api_type, "command": command})
    return result


def dispatch(db: str, command: str, raw_args: str) -> int:
    with cdbm_protect_operation("cli-dispatch"):
        return _dispatch_impl(db, command, raw_args)


def _command_failure_event(command: str) -> str:
    mapping = {
        "create_database": "database.create_failed", "drop_database": "database.drop_failed",
        "rename_database": "database.rename_failed", "use": "database.select_failed",
        "describe": "database.describe_failed", "dump_db": "database.dump_failed",
        "create_table": "table.create_failed", "drop_table": "table.drop_failed",
        "rename_table": "table.rename_failed", "show_tables": "table.query_failed",
        "create_column": "column.create_failed", "drop_column": "column.drop_failed",
        "rename_column": "column.rename_failed", "show_columns": "column.list_failed",
        "insert_into": "record.insert_failed", "select_from": "record.query_failed",
        "search": "record.search_failed", "update": "record.update_failed",
        "delete_record": "record.delete_failed", "delete_from": "table.truncate_failed",
        "index": "index.operation_failed", "import": "data.import_failed", "export": "data.export_failed",
        "backup": "backup.failed", "backups": "backup.list_failed", "backup_restore": "backup.restore_failed",
        "backup_delete": "backup.delete_failed", "backup_schedule": "backup.schedule_update_failed",
        "backup_configs": "backup.config_update_failed", "api_setup": "api.configuration_failed",
        "api_edit": "api.update_failed", "api_start": "api.start_failed", "api_stop": "api.stop_failed",
        "api_delete": "api.delete_failed", "api_permissions": "api.permission_update_failed",
        "api_request": "api.request_failed", "api_status": "api.status_failed",
        "api_key": "api.key_add_failed", "webhook_setup": "webhook.create_failed",
        "webhook_edit": "webhook.update_failed", "webhook_configs": "webhook.update_failed",
        "webhook_delete": "webhook.delete_failed", "webhook_secret": "webhook.secret_add_failed",
        "webhook_events": "webhook.operation_failed", "webhook_test": "webhook.test_failed",
        "webhook_list": "webhook.list_failed", "webhook_status": "webhook.status_failed",
        "webhook_start": "webhook.start_failed", "webhook_stop": "webhook.stop_failed",
        "conn_setup": "conn.create_failed", "conn_edit": "conn.update_failed",
        "conn_configs": "conn.config_failed", "conn_delete": "conn.delete_failed",
        "conn_test": "conn.test_failed", "conn_status": "conn.status_failed", "conn_list": "conn.list_failed",
        "conn_secret": "conn.secret_add_failed", "show_databases": "database.list_failed",
        "system_process": "system.process_kill_failed",
        "addon_install": "addon.install_failed", "addon_start": "addon.start_failed", "addon_stop": "addon.stop_failed",
        "addon_list": "addon.operation_failed", "addon_status": "addon.operation_failed",
        "addon_operation": "addon.operation_failed", "addon_enable": "addon.operation_failed",
        "addon_reload": "addon.operation_failed", "addon_inspect": "addon.operation_failed",
        "column_constraints": "column.constraint_update_failed", "api_metrics": "api.metrics_failed",
        "addon_disable": "addon.operation_failed", "addon_delete": "addon.operation_failed",
        "addon_configs": "addon.operation_failed", "addon_secret": "addon.operation_failed",
        "system_terminate": "system.terminate_failed",
        "server_list": "server.list_failed", "server_status": "server.status_failed",
        "server_setup": "server.setup_failed", "server_edit": "server.update_failed",
        "server_delete": "server.delete_failed", "server_configs": "server.config_failed",
        "server_secret": "server.secret_add_failed", "server_cli": "server.cli_failed",
        "server_logs": "server.logs_query_failed",
        "create_dir": "directory.create_failed", "drop_dir": "directory.delete_failed",
        "move_dir": "directory.move_failed", "rename_dir": "directory.rename_failed",
        "show_dir": "directory.list_failed", "config_dir": "directory.config_failed",
        "create_file": "file.create_failed", "drop_file": "file.delete_failed",
        "move_file": "file.move_failed", "rename_file": "file.rename_failed",
        "show_files": "file.list_failed", "edit_file": "file.edit_failed", "config_files": "file.config_failed",
    }
    return mapping.get(command, "")


def _auto_repair_workspace() -> None:
    _runtime_authorize_write()
    if ROOT.is_symlink() or DB_ROOT.is_symlink() or ADDON_ROOT.is_symlink():
        return
    with contextlib.suppress(OSError):
        ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
        DB_ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
        (ROOT / "runtime").mkdir(mode=0o700, parents=True, exist_ok=True)
        ADDON_ROOT.mkdir(mode=0o700, parents=True, exist_ok=True)
        os.chmod(ROOT, 0o700); os.chmod(DB_ROOT, 0o700); os.chmod(ROOT / "runtime", 0o700); os.chmod(ADDON_ROOT, 0o700)
    if DB_ROOT.is_dir() and not DB_ROOT.is_symlink():
        for base in sorted(DB_ROOT.iterdir(), key=lambda item: item.name.casefold()):
            if not base.is_dir() or base.is_symlink(): continue
            try:
                valid_name(base.name, "database name")
                cdbm_engine_ensure_db_layout(base.name)
                d = cdbm_engine_dirs(base.name)
                for directory in (d["base"], d["tables"], d["api"], d["secrets"], d["backup_secrets"],
                                  d["tokens"], d["cdbm"], d["secret_config"], d["logs"], d["backups"],
                                  d["api"] / "public", d["api"] / "secret"):
                    if directory.exists() and directory.is_dir() and not directory.is_symlink(): os.chmod(directory, 0o700)
                for path in (d["keys_cfg"], d["secrets_env"], d["webhook_secrets"], d["connection_secrets"],
                             d["webhooks_cfg"], d["webhook_events"], d["connections_cfg"], d["backup_cfg"],
                             d["schedule_cfg"], _secret_master_path(base.name), d["cdbm"] / "security.cfg"):
                    if path.exists() and path.is_file() and not path.is_symlink(): os.chmod(path, 0o600)
                for api_type in ("public", "secret"):
                    cfg = d["api"] / api_type / "api.cfg"
                    for path in (cfg, d["api"] / api_type / "permissions.cfg", d["api"] / api_type / "server.key", d["api"] / api_type / "server.pem"):
                        if path.exists() and path.is_file() and not path.is_symlink(): os.chmod(path, 0o600)
                    with contextlib.suppress(Exception): process_alive(d["api"] / api_type / "api.pid")
                for stale_pid in d["backup_secrets"].glob("backup_*.pid"):
                    with contextlib.suppress(Exception): process_alive(stale_pid)
                for current, dirs_list, files in os.walk(d["base"], followlinks=False):
                    current_path = pathlib.Path(current)
                    safe_dirs = []
                    for name in dirs_list:
                        directory = current_path / name
                        if directory.is_symlink(): continue
                        if name == "addon-backup":
                            with contextlib.suppress(OSError): os.chmod(directory, 0o700)
                            continue
                        safe_dirs.append(name)
                        with contextlib.suppress(OSError): os.chmod(directory, 0o700)
                    dirs_list[:] = safe_dirs
                    for name in files:
                        path = current_path / name
                        if path.is_symlink(): continue
                        mode = 0o700 if name.endswith(".sh") else 0o600
                        with contextlib.suppress(OSError): os.chmod(path, mode)
            except Exception:
                continue
    runtime = ROOT / "runtime"
    if runtime.is_dir() and not runtime.is_symlink():
        for current, dirs_list, files in os.walk(runtime, followlinks=False):
            current_path = pathlib.Path(current)
            safe_dirs = []
            for name in dirs_list:
                directory = current_path / name
                if directory.is_symlink(): continue
                safe_dirs.append(name)
                with contextlib.suppress(OSError): os.chmod(directory, 0o700)
            dirs_list[:] = safe_dirs
            for name in files:
                path = current_path / name
                if path.is_symlink(): continue
                with contextlib.suppress(OSError): os.chmod(path, 0o600)
        for path in runtime.rglob("*.pid"):
            with contextlib.suppress(Exception): process_alive(path)
        for path in runtime.rglob("*.pid.meta.json"):
            pid_path = path.with_name(path.name.removesuffix(".meta.json"))
            if not pid_path.exists():
                with contextlib.suppress(OSError): path.unlink()
    if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink():
        addon_backup_root = ADDON_ROOT / "addon-backup"
        if addon_backup_root.is_symlink():
            addon_backup_root = None
        if addon_backup_root is not None:
            addon_backup_root.mkdir(mode=0o700, parents=True, exist_ok=True)
            os.chmod(addon_backup_root, 0o700)
        for current, dirs_list, files in os.walk(ADDON_ROOT, followlinks=False):
            current_path = pathlib.Path(current)
            safe_dirs = []
            for name in dirs_list:
                directory = current_path / name
                if directory.is_symlink(): continue
                if name == "addon-backup":
                    with contextlib.suppress(OSError): os.chmod(directory, 0o700)
                    continue
                safe_dirs.append(name)
                with contextlib.suppress(OSError): os.chmod(directory, 0o700)
            dirs_list[:] = safe_dirs
            for name in files:
                path = current_path / name
                if path.is_symlink(): continue
                with contextlib.suppress(OSError): os.chmod(path, 0o600)
        with contextlib.suppress(OSError): os.chmod(ADDON_ROOT / ".addon_secrets_master.key", 0o600)
        with contextlib.suppress(OSError): os.chmod(ADDON_REGISTRY, 0o600)
        with contextlib.suppress(Exception): addon_discover()


def _active_managed_processes() -> list[str]:
    active: list[str] = []
    if DB_ROOT.is_dir() and not DB_ROOT.is_symlink():
        for base in DB_ROOT.iterdir():
            if not base.is_dir() or base.is_symlink(): continue
            for api_type in ("public", "secret"):
                pid_file = base / "api" / api_type / "api.pid"
                if process_alive(pid_file): active.append(f"API {base.name}/{api_type} (PID {pid_value(pid_file)})")
            secrets_dir = base / "secrets"
            if secrets_dir.is_dir() and not secrets_dir.is_symlink():
                for pid_file in (secrets_dir / "backup").glob("backup_*.pid"):
                    if process_alive(pid_file): active.append(f"Backup worker {base.name}/{pid_file.stem} (PID {pid_value(pid_file)})")
    if ADDON_ROOT.is_dir() and not ADDON_ROOT.is_symlink():
        for addon_dir in ADDON_ROOT.iterdir():
            if not addon_dir.is_dir() or addon_dir.is_symlink(): continue
            pid_file = addon_dir / "worker.pid"
            if process_alive(pid_file): active.append(f"Addon worker {addon_dir.name} (PID {pid_value(pid_file)})")
    return active


def _start_background_auto_repair() -> threading.Event | None:
    if SHELL_SCRIPT.name != "cdbm":
        return None
    stop_event = threading.Event()
    def repair_loop() -> None:
        while not stop_event.wait(60):
            with contextlib.suppress(Exception):
                with cdbm_protect_operation("scheduled-layout-and-addon-repair"):
                    _auto_repair_workspace()
    threading.Thread(target=repair_loop, name="cdbm-auto-repair", daemon=True).start()
    return stop_event


def main() -> int:
    if len(sys.argv) >= 2 and sys.argv[1] == "--purge-launch":
        return _cdbm_purge_launch()
    if len(sys.argv) >= 2 and sys.argv[1] == "--purge-worker":
        return _cdbm_purge_worker()
    if len(sys.argv) >= 2 and sys.argv[1] == "--bootstrap":
        cdbm_bootstrap_initialize()
        return 0
    if len(sys.argv) >= 4 and sys.argv[1] == "--server-cli-session":
        return server_cli_session_main(sys.argv[2], sys.argv[3])
    if len(sys.argv) >= 4 and sys.argv[1] == "--addon-cli-session":
        return addon_cli_session_main(sys.argv[2], sys.argv[3])
    if len(sys.argv) >= 2 and sys.argv[1] == "--build-addon":
        return cdbm_compiler_build_command(sys.argv[2:])
    if len(sys.argv) >= 2 and sys.argv[1] == "--init-addon":
        return addon_init_command(sys.argv[2:])
    if len(sys.argv) >= 2 and sys.argv[1] == "--complete-addons":
        registry = _addon_registry_read()
        for name in sorted(registry["addons"]): print(name)
        return 0
    if len(sys.argv) >= 2 and sys.argv[1] == "--complete-addon-install":
        registry = _addon_registry_read()
        for name in sorted(registry["addons"]): print(name)
        return 0
    if len(sys.argv) >= 3 and sys.argv[1] == "--complete-addon-config-keys":
        addon_id = _addon_id(sys.argv[2])
        config = _read_json_object(_addon_dir(addon_id) / "config.json")
        for name in sorted(config): print(name)
        return 0
    if len(sys.argv) >= 3 and sys.argv[1] == "--complete-addon-secret-keys":
        addon_id = _addon_id(sys.argv[2])
        for name in sorted(_addon_secret_records(addon_id)): print(name)
        return 0
    if len(sys.argv) >= 4 and sys.argv[1] == "--addon-worker":
        return addon_worker_main(sys.argv[2], sys.argv[3])
    if len(sys.argv) >= 3 and sys.argv[1] == "--complete-api-keys":
        db = valid_name(sys.argv[2], "database name")
        for name, _ in key_records(db): print(name)
        return 0
    if len(sys.argv) >= 4 and sys.argv[1] == "--complete-secret-names":
        db, kind = valid_name(sys.argv[2], "database name"), sys.argv[3]
        records = webhook_secret_records(db) if kind == "webhook" else cdbm_link_connection_secret_records(db) if kind == "connection" else _cdbm_server_secret_records(db) if kind == "server" else None
        if records is None: return 2
        for name in records: print(name)
        return 0
    if len(sys.argv) >= 2 and sys.argv[1] == "--integrity-watch":
        return cdbm_protect_watch_main()
    if len(sys.argv) >= 2 and sys.argv[1] == "--integrity-prompt":
        return cdbm_protect_prompt_main()
    if len(sys.argv) >= 3 and sys.argv[1] == "--integrity-authorize":
        kind = sys.argv[3] if len(sys.argv) >= 4 else "content"
        if kind not in {"content", "metadata"}:
            return 2
        _RUNTIME_AUTHORITY.authorize_write()
        _cdbm_protect_record_authorized_paths([sys.argv[2]], kind, "bash-authorized-write")
        return 0
    if len(sys.argv) >= 2 and sys.argv[1] == "--tamper-alert":
        _cdbm_protect_security_alert(" ".join(sys.argv[2:]) or "cdbm-protect executable tampering detected.")
        return 0
    if len(sys.argv) >= 2 and sys.argv[1] == "--lifecycle-check":
        active = _active_managed_processes()
        if active:
            for item in active: print(f"[LIFECYCLE] Active managed process: {item}", file=sys.stderr)
            return 3
        return 0
    if len(sys.argv) >= 2 and sys.argv[1] == "--auto-repair":
        with cdbm_protect_operation("explicit-layout-and-addon-repair"):
            _auto_repair_workspace()
        return 0
    with cdbm_protect_operation("worker-startup-layout-and-addon-repair"):
        _auto_repair_workspace()
    if len(sys.argv) >= 7 and sys.argv[1] == "--webhook-deliver":
        db, name, event, payload_json, delivery_id = sys.argv[2:7]
        payload = json.loads(payload_json)
        record = webhook_records(db).get(name)
        if record is None: return 0
        _deliver_webhook(db, name, record, event, payload, delivery_id)
        return 0
    if len(sys.argv) >= 4 and sys.argv[1] == "--monitor":
        return cdbm_monitor_worker(sys.argv[2], sys.argv[3])
    if len(sys.argv) >= 2 and sys.argv[1] == "--serve":
        repair_stop = _start_background_auto_repair()
        try: server_main(sys.argv[2], sys.argv[3])
        finally:
            if repair_stop is not None: repair_stop.set()
        return 0
    if len(sys.argv) >= 2 and sys.argv[1] == "--worker":
        repair_stop = _start_background_auto_repair()
        try: worker_main(sys.argv[2], sys.argv[3], int(sys.argv[4]))
        finally:
            if repair_stop is not None: repair_stop.set()
        return 0
    if len(sys.argv) >= 4 and sys.argv[1] == "--remote-exec":
        return cdbm_link_remote_cli_exec(sys.argv[2], sys.argv[3])
    if len(sys.argv) >= 4 and sys.argv[2] == "__noninteractive__":
        db = sys.argv[1]
        tokens = shlex.split(sys.argv[3])
        json_flag = len(sys.argv) >= 5 and sys.argv[4].lower() == "true"
        if not tokens: raise ValueError("The --exec command string is empty.")
        command = tokens[0]
        raw_args = shlex.join(tokens[1:])
        if json_flag and "--json" not in tokens: raw_args = (raw_args + " --json").strip()
        return dispatch(db, command, raw_args)
    if len(sys.argv) < 4: return 2
    return dispatch(sys.argv[1], sys.argv[2], sys.argv[3])


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        raise SystemExit(130)

#__DBM_PYTHON_END__
__DB_MANAGER_PYTHON_PAYLOAD__
