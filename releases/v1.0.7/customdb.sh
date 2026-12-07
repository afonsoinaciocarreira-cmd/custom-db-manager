#!/usr/bin/env bash
# ============================================================================
# CUSTOM DB MANAGER CLI - Version 1.0.7
# Bash CLI (this file) + Python service package in lib/cdbm/.
# ============================================================================

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
CYAN='\033[0;36m'
GRAY='\033[0;90m'
BOLD='\033[1m'
NC='\033[0m'
readonly APP_VERSION="1.0.7"

CURRENT_DB="none"
HOST=$(hostname 2>/dev/null || echo "localhost")
SCRIPT_FILE=$(readlink -f -- "${BASH_SOURCE[0]}" 2>/dev/null || printf '%s' "${BASH_SOURCE[0]}")
SCRIPT_DIR=$(cd -- "$(dirname -- "$SCRIPT_FILE")" 2>/dev/null && pwd -P)
# The Python package (lib/cdbm) sits beside this script in a checkout, or in
# <prefix>/share/custom-db-manager/lib when installed to <prefix>/bin.
if [ -d "$SCRIPT_DIR/lib/cdbm" ]; then
    CDBM_LIB_DIR="$SCRIPT_DIR/lib"
else
    CDBM_LIB_DIR="$(dirname -- "$SCRIPT_DIR")/share/custom-db-manager/lib"
fi

# ==========================================================================
# Project root resolution
# ==========================================================================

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

# ==========================================================================
# Python bridge
# ==========================================================================

# Python code lives in the cdbm package. API and backup child processes relaunch
# this script, which in turn starts the package again.
_dbm_python() {
    DB_MANAGER_SCRIPT="$SCRIPT_FILE" PYTHONPATH="$CDBM_LIB_DIR" python3 -m cdbm "$@" < /dev/null
}

# ==========================================================================
# Terminal output
# ==========================================================================

clear() {
    if [ -t 1 ]; then printf '\033[H\033[2J\033[3J'; fi
    printf '%b' "${CYAN}==================================================${NC}\n"
    printf '%b' "${BOLD}        CUSTOM DB MANAGER CLI - Version ${APP_VERSION}   ${NC}\n"
    printf '%b' "${CYAN}==================================================${NC}\n"
    printf '%b' " Type '${YELLOW}help${NC}' for commands or '${RED}exit${NC}' to quit.\n\n"
}

show_banner() { clear; }

# ==========================================================================
# Lifecycle: install, update, repair and uninstall
# ==========================================================================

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
    [ -f "$1" ] || return 1
    bash -n -- "$1"
}

_cdbm_validate_lib() {
    local lib="$1"
    [ -f "$lib/cdbm/__main__.py" ] && [ -f "$lib/cdbm/constants.py" ] || return 1
    python3 - "$lib/cdbm" <<'PYVALIDATE'
import ast, pathlib, re, sys
package = pathlib.Path(sys.argv[1])
for path in sorted(package.glob("*.py")):
    ast.parse(path.read_text(encoding="utf-8"), filename=str(path))
if "APP_VERSION = " not in (package / "constants.py").read_text(encoding="utf-8"):
    raise SystemExit("APP_VERSION could not be read from cdbm/constants.py.")
PYVALIDATE
}

_cdbm_app_version() {
    sed -n 's/^APP_VERSION *= *"\([^"]*\)".*/\1/p' "$1/cdbm/constants.py" 2>/dev/null | head -n1
}

# Installed package location for a given binary path: <prefix>/bin/cdbm -> <prefix>/share/...
_cdbm_lib_target() {
    printf '%s' "$(dirname -- "$(dirname -- "$1")")/share/custom-db-manager/lib"
}

_cdbm_install_lib() {
    local source="$1" dest="$2" stage
    _cdbm_validate_lib "$source" || return 1
    mkdir -p -- "$(dirname -- "$dest")" || return 1
    stage=$(mktemp -d "${dest}.stage.XXXXXX") || return 1
    chmod 0755 "$stage" && mkdir -p -- "$stage/cdbm" && cp -- "$source"/cdbm/*.py "$stage/cdbm/" \
        || { rm -rf -- "$stage"; return 1; }
    _cdbm_validate_lib "$stage" || { rm -rf -- "$stage"; return 1; }
    rm -rf -- "$dest" && mv -- "$stage" "$dest"
}

_cdbm_fetch() {
    local url="$1" dest="$2"
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --connect-timeout 10 --max-time 180 "$url" -o "$dest"
    else
        python3 - "$url" "$dest" <<'PYDOWNLOAD'
import sys, urllib.request
with urllib.request.urlopen(sys.argv[1], timeout=180) as r, open(sys.argv[2], "wb") as f: f.write(r.read())
PYDOWNLOAD
    fi
}

# Lists the .py files of the package in a published release.
_cdbm_remote_lib_files() {
    python3 - "$1" <<'PYLIST'
import json, sys, urllib.request
api = "https://api.github.com/repos/afonsoinaciocarreira-cmd/custom-db-manager/contents/releases/" + sys.argv[1] + "/lib/cdbm"
request = urllib.request.Request(api, headers={"Accept": "application/vnd.github+json", "User-Agent": "Custom-DB-Manager"})
with urllib.request.urlopen(request, timeout=20) as response:
    items = json.load(response)
for item in items:
    if item.get("type") == "file" and item.get("name", "").endswith(".py"):
        print(item["name"])
PYLIST
}

_cdbm_discard() {
    rm -rf -- "$@"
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
    local tag latest current target base tmp stage name names remote_version lib_target
    _cdbm_log UPDATE 'Querying the latest published GitHub release.'
    tag=$(_cdbm_latest_release) || { _cdbm_log UPDATE 'Unable to query the latest GitHub release.'; return 1; }
    [[ "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ ]] || { _cdbm_log UPDATE "Invalid latest release tag: $tag"; return 1; }
    current=$(_cdbm_app_version "$CDBM_LIB_DIR")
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
    base="https://raw.githubusercontent.com/afonsoinaciocarreira-cmd/custom-db-manager/refs/heads/main/releases/${tag}"
    mkdir -p "$(dirname -- "$target")" || return 1
    tmp=$(mktemp "${target}.update.XXXXXX") || return 1
    stage=$(mktemp -d "${target}.lib.XXXXXX") || { _cdbm_discard "$tmp"; return 1; }
    chmod 0755 "$stage" && mkdir -p -- "$stage/cdbm" || { _cdbm_discard "$tmp" "$stage"; return 1; }
    _cdbm_log UPDATE "Downloading release $tag from GitHub."
    _cdbm_fetch "$base/customdb.sh" "$tmp" || { _cdbm_discard "$tmp" "$stage"; _cdbm_log UPDATE 'Download failed.'; return 1; }
    names=$(_cdbm_remote_lib_files "$tag") || { _cdbm_discard "$tmp" "$stage"; _cdbm_log UPDATE 'Unable to list the release Python package.'; return 1; }
    while IFS= read -r name; do
        [[ "$name" =~ ^[A-Za-z0-9_]+\.py$ ]] || { _cdbm_discard "$tmp" "$stage"; _cdbm_log UPDATE "Unexpected package file name: $name"; return 1; }
        _cdbm_fetch "$base/lib/cdbm/$name" "$stage/cdbm/$name" || { _cdbm_discard "$tmp" "$stage"; _cdbm_log UPDATE "Download failed for $name."; return 1; }
    done <<< "$names"
    _cdbm_log UPDATE 'Validating Bash syntax and the Python package.'
    if ! _cdbm_validate_file "$tmp" || ! _cdbm_validate_lib "$stage"; then
        _cdbm_discard "$tmp" "$stage"; _cdbm_log UPDATE 'Downloaded release failed validation.'; return 1
    fi
    remote_version=$(_cdbm_app_version "$stage")
    [ "$remote_version" = "$latest" ] || { _cdbm_discard "$tmp" "$stage"; _cdbm_log UPDATE "Tag/version mismatch: $tag contains $remote_version."; return 1; }
    lib_target=$(_cdbm_lib_target "$target")
    _cdbm_log UPDATE 'Replacing the Python package and the installed binary.'
    rm -rf -- "$lib_target" && mv -- "$stage" "$lib_target" || { _cdbm_discard "$tmp" "$stage"; return 1; }
    chmod 0755 "$tmp" && mv -f -- "$tmp" "$target" && chmod 0755 "$target" || { _cdbm_discard "$tmp"; return 1; }
    _cdbm_validate_file "$target" && _cdbm_validate_lib "$lib_target" || { _cdbm_log UPDATE 'Post-install integrity verification failed.'; return 1; }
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
            _cdbm_install_lib "$CDBM_LIB_DIR" "$(_cdbm_lib_target "$target")" || { _cdbm_log INSTALL 'Installation of the Python package failed.'; return 1; }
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
            _cdbm_validate_file "$SCRIPT_FILE" && _cdbm_validate_lib "$CDBM_LIB_DIR" || { _cdbm_log REPAIR 'The running source file or Python package is invalid; no replacement was made.'; return 1; }
            _cdbm_log REPAIR 'Restoring the executable atomically and enforcing mode 0755.'
            _cdbm_install_lib "$CDBM_LIB_DIR" "$(_cdbm_lib_target "$target")" || return 1
            _cdbm_copy_binary "$SCRIPT_FILE" "$target" || return 1
            if [ ! -e "$(_cdbm_project_root_file "$target")" ]; then
                _cdbm_store_project_root "$target" "$CDBM_PROJECT_ROOT" || { _cdbm_log REPAIR 'Unable to persist the canonical project root.'; return 1; }
            fi
            _cdbm_log REPAIR 'Re-verifying and updating supported shell PATH configuration.'
            _cdbm_path_add "$(dirname -- "$target")" || return 1
            _cdbm_validate_file "$target" && _cdbm_validate_lib "$(_cdbm_lib_target "$target")" || { _cdbm_log REPAIR 'Post-repair executable integrity verification failed.'; return 1; }
            _cdbm_log REPAIR 'Binary, permissions, and PATH configuration repaired.'
            _dbm_python --auto-repair || { _cdbm_log REPAIR 'Database workspace repair reported an error.'; return 1; }
            _cdbm_log REPAIR 'Workspace structure and managed runtime permissions verified.'
            ;;
        --uninstall)
            _cdbm_log UNINSTALL "Removing the cdbm binary at $target."
            if [ -e "$target" ]; then rm -f -- "$target" || return 1; else _cdbm_log UNINSTALL 'No installed cdbm binary was found.'; fi
            rm -f -- "$(_cdbm_project_root_file "$target")" || return 1
            rm -rf -- "$(_cdbm_lib_target "$target")" || return 1
            _cdbm_path_remove || return 1
            _cdbm_log UNINSTALL 'Managed PATH block removed where present; db_manage data was preserved.'
            ;;
    esac
    return 0
}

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

case "${1:-}" in
    --install|--update|--repair|--uninstall)
        [ "$#" -eq 1 ] || { printf '%b\n' "${RED}Error: lifecycle flags must be used alone.${NC}" >&2; exit 2; }
        _cdbm_lifecycle "$1"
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

# ==========================================================================
# Help
# ==========================================================================

show_help() {
    local page="${1:-1}"
    if [[ "$page" == "2" ]]; then
        printf '%b' "\n${CYAN}==================================================${NC}\n"
        printf '%b' "${BOLD}       DIRECTORY & FILE COMMANDS (HELP)           ${NC}\n"
        printf '%b' "${CYAN}==================================================${NC}\n\n"
        printf '%b' " ${YELLOW}[ 📁 DIRECTORY ]${NC}\n"
        printf '%b' "   ${CYAN}create_dir <dir[,dir...]> [--force]${NC}       ${GRAY}- Create one or more workspace directories${NC}\n"
        printf '%b' "   ${CYAN}drop_dir <dir[,dir...]> [--force]${NC}         ${GRAY}- Delete directories; --force is recursive${NC}\n"
        printf '%b' "   ${CYAN}move_dir <src[,src...]> <dest> [--force]${NC} ${GRAY}- Move one or more directories${NC}\n"
        printf '%b' "   ${CYAN}rename_dir <old> <new> [--force]${NC}         ${GRAY}- Rename a workspace directory${NC}\n"
        printf '%b' "   ${CYAN}show_dir [dir[,dir...]] [--where=key=value] [--order-by=field] [--desc] [--limit=N] [--offset=N] [--json]${NC} ${GRAY}- List directories and metadata${NC}\n"
        printf '%b' "   ${CYAN}config_dir [dir[,dir...]] [key] [value] [--sync=<true|false>] [--json]${NC} ${GRAY}- Inspect or configure directory properties${NC}\n\n"
        printf '%b' " ${YELLOW}[ 📄 FILES ]${NC}\n"
        printf '%b' "   ${CYAN}create_file <file[,file...]> [--content=\"<data>\"] [--force]${NC} ${GRAY}- Create files with optional initial content${NC}\n"
        printf '%b' "   ${CYAN}drop_file <file[,file...]> [--force]${NC}        ${GRAY}- Delete files${NC}\n"
        printf '%b' "   ${CYAN}move_file <src[,src...]> <dest> [--force]${NC} ${GRAY}- Move one or more files${NC}\n"
        printf '%b' "   ${CYAN}rename_file <old> <new> [--force]${NC}         ${GRAY}- Rename a workspace file${NC}\n"
        printf '%b' "   ${CYAN}show_files [file[,file...]] [--where=key=value] [--order-by=field] [--desc] [--limit=N] [--offset=N] [--json]${NC} ${GRAY}- List files, contents, and metadata${NC}\n"
        printf '%b' "   ${CYAN}edit_file <file[,file...]> [--set=\"<content>\"] [--append=\"<content>\"] [--replace=\"<old>\" \"<new>\"] [--force]${NC} ${GRAY}- Edit files or apply content mutations${NC}\n"
        printf '%b' "   ${CYAN}config_files [file[,file...]] [key] [value] [--sync=<true|false>] [--json]${NC} ${GRAY}- Inspect or configure file metadata${NC}\n\n"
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
    printf '%b' "   ${CYAN}api_request <public|secret> <cmd> [--insecure]${NC}   ${GRAY}- Run CLI command through the API${NC}\n"
    printf '%b' "   ${CYAN}api_setup <public|secret>${NC}           ${GRAY}- Configure API and remote-access policy${NC}\n"
    printf '%b' "   ${CYAN}api_edit <public|secret>${NC}            ${GRAY}- Edit API and remote-access policy${NC}\n"
    printf '%b' "   ${CYAN}api_permissions <perm> <true|false>${NC} ${GRAY}- Manage public API permissions${NC}\n"
    printf '%b' "   ${CYAN}api_key <add|remove|list> [key]${NC}     ${GRAY}- Manage database API keys${NC}\n\n"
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
    printf '%b' "   ${CYAN}addon_status <name>${NC}               ${GRAY}- Show addon metadata, integrity, configuration, and worker status${NC}\n"
    printf '%b' "   ${CYAN}addon_start <name>${NC}                ${GRAY}- Start a managed addon worker${NC}\n"
    printf '%b' "   ${CYAN}addon_stop <name>${NC}                 ${GRAY}- Stop a managed addon worker${NC}\n"
    printf '%b' "   ${CYAN}addon_delete <name>${NC}               ${GRAY}- Delete an addon package, state, and secrets${NC}\n"
    printf '%b' "   ${CYAN}addon_install <name|path|url>${NC}     ${GRAY}- Install or update an official or custom addon${NC}\n"
    printf '%b' "   ${CYAN}addon_enable <name>${NC}               ${GRAY}- Enable a registered addon${NC}\n"
    printf '%b' "   ${CYAN}addon_disable <name>${NC}              ${GRAY}- Disable an addon and stop its worker${NC}\n"
    printf '%b' "   ${CYAN}addon_configs <name> [key] [value]${NC} ${GRAY}- Inspect or update addon configuration${NC}\n"
    printf '%b' "   ${CYAN}addon_secret <name> <add|remove|list> [key]${NC} ${GRAY}- Manage encrypted addon credentials${NC}\n\n"
    printf '%b' " ${YELLOW}[ 📂 DATABASE MANAGEMENT ]${NC}\n"
    printf '%b' "   ${CYAN}create_database <name>${NC}              ${GRAY}- Create a new database${NC}\n"
    printf '%b' "   ${CYAN}drop_database <name>${NC}                ${GRAY}- Delete a database${NC}\n"
    printf '%b' "   ${CYAN}rename_database <name> <newname>${NC}    ${GRAY}- Rename a database${NC}\n"
    printf '%b' "   ${CYAN}show_databases${NC}                      ${GRAY}- List all databases${NC}\n"
    printf '%b' "   ${CYAN}describe <name>${NC}                     ${GRAY}- Show database metadata and table metrics${NC}\n"
    printf '%b' "   ${CYAN}dump_db${NC}                             ${GRAY}- Show full database dump${NC}\n"
    printf '%b' "   ${CYAN}use <name>${NC}                          ${GRAY}- Select active database${NC}\n\n"
    printf '%b' " ${YELLOW}[ 🗄 TABLE MANAGEMENT ]${NC}\n"
    printf '%b' "   ${CYAN}create_table <name[,name...]>${NC}      ${GRAY}- Create one or more tables${NC}\n"
    printf '%b' "   ${CYAN}drop_table <name[,name...]>${NC}        ${GRAY}- Delete one or more tables${NC}\n"
    printf '%b' "   ${CYAN}rename_table <name> <newname>${NC}       ${GRAY}- Rename a table${NC}\n"
    printf '%b' "   ${CYAN}show_tables [table[,table...]]${NC}      ${GRAY}- List tables or show table data${NC}\n"
    printf '%b' "   ${CYAN}create_column <table[,table...]> <column[,column...]>${NC} ${GRAY}- Add columns to multiple tables${NC}\n"
    printf '%b' "   ${CYAN}drop_column <table[,table...]> <column[,column...]>${NC}   ${GRAY}- Remove columns from multiple tables${NC}\n"
    printf '%b' "   ${CYAN}rename_column <table> <old> <new>${NC}   ${GRAY}- Rename a column${NC}\n"
    printf '%b' "   ${CYAN}show_columns <table[,table...]>${NC}     ${GRAY}- List columns for one or more tables${NC}\n\n"
    printf '%b' " ${YELLOW}[ ⚡ DATA OPERATIONS ]${NC}\n"
    printf '%b' "   ${CYAN}insert_into <table[,table...]> <column> \"<value>\" [<column> \"<value>\"]${NC} ${GRAY}- Append data${NC}\n"
    printf '%b' "   ${CYAN}select_from <table[,table...]> [--where=column=value] [--order-by=column] [--desc] [--limit=N] [--offset=N]${NC} ${GRAY}- Query one or more tables${NC}\n"
    printf '%b' "   ${CYAN}search <table[,table...]> <column> \"<value>\"${NC} ${GRAY}- Search records${NC}\n"
    printf '%b' "   ${CYAN}index <table> <on|off|rebuild|status>${NC} ${GRAY}- Manage the table index${NC}\n"
    printf '%b' "   ${CYAN}update <table[,table...]> <column> <old> <new>${NC} ${GRAY}- Update records${NC}\n"
    printf '%b' "   ${CYAN}delete_from <table[,table...]>${NC}       ${GRAY}- Delete all records${NC}\n"
    printf '%b' "   ${CYAN}delete_record <table[,table...]> <column> <val>${NC} ${GRAY}- Delete matching records${NC}\n\n"
    printf '%b' " ${YELLOW}[ 📦 BACKUP MANAGEMENT ]${NC}\n"
    printf '%b' "   ${CYAN}backup <name> [--force]${NC}             ${GRAY}- Create a database backup${NC}\n"
    printf '%b' "   ${CYAN}backups${NC}                             ${GRAY}- List backups${NC}\n"
    printf '%b' "   ${CYAN}backup_restore <name> [--force]${NC}     ${GRAY}- Restore a backup${NC}\n"
    printf '%b' "   ${CYAN}backup_delete <name> [--force]${NC}      ${GRAY}- Delete a backup${NC}\n"
    printf '%b' "   ${CYAN}backup_schedule <func> <true|false> <interval>${NC} ${GRAY}- Schedule backup functions${NC}\n"
    printf '%b' "   ${CYAN}backup_configs <key> <value>${NC}        ${GRAY}- Show or configure backup features${NC}\n\n"
    printf '%b' " ${YELLOW}[ 🛠 SYSTEM ]${NC}\n"
    printf '%b' "   ${CYAN}system_terminate [--force]${NC}          ${GRAY}- Stop processes and reset db_manage${NC}\n"
    printf '%b' "   ${CYAN}system_process [kill <managed-process>]${NC} ${GRAY}- List or terminate managed processes${NC}\n"
    printf '%b' "   ${CYAN}storage_usage [--db=<name>] [--table=<name>] [--column=<name>] [--row=<id>] [--files-only|--summary|--json]${NC} ${GRAY}- Inspect exact project and database storage usage${NC}\n"
    printf '%b' "   ${CYAN}import <path> [--dry-run]${NC}           ${GRAY}- Import supported data files${NC}\n"
    printf '%b' "   ${CYAN}export [path] [--format json|csv]${NC}   ${GRAY}- Export the active database${NC}\n"
    printf '%b' "   ${CYAN}clear${NC}                               ${GRAY}- Clear screen${NC}\n"
    printf '%b' "   ${CYAN}help${NC}                                ${GRAY}- Show this help menu${NC}\n"
    printf '%b' "   ${CYAN}exit / quit${NC}                         ${GRAY}- Exit application${NC}\n\n"
    printf '%b' "${CYAN}==================================================${NC}\n\n"
}


# ==========================================================================
# Command history
# ==========================================================================

history_file_for_db() {
    if [ "$CURRENT_DB" = "none" ]; then
        printf '%s' "db_manage/runtime/.cli_history"
    else
        printf '%s' "db_manage/database/$CURRENT_DB/.cli_history"
    fi
}

load_database_history() {
    local hf
    hf=$(history_file_for_db)
    mkdir -p "$(dirname "$hf")"
    history -c
    [ -f "$hf" ] && history -r "$hf"
    HISTFILE="/dev/null"
}

save_database_history() {
    local hf last_entry
    hf=$(history_file_for_db)
    mkdir -p "$(dirname "$hf")"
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
            help|clear|exit|quit|use|create_database|drop_database|rename_database|show_databases|describe|dump_db|create_table|drop_table|rename_table|show_tables|create_column|drop_column|rename_column|show_columns|insert_into|select_from|search|index|update|delete_from|delete_record|backup|backups|backup_restore|backup_delete|backup_schedule|backup_configs|api_status|api_start|api_stop|api_delete|api_request|api_setup|api_edit|api_permissions|api_key|webhook_list|webhook_status|webhook_start|webhook_stop|webhook_delete|webhook_test|webhook_setup|webhook_edit|webhook_configs|webhook_secret|webhook_events|conn_status|conn_delete|conn_test|conn_setup|conn_edit|conn_configs|conn_list|conn_secret|addon_list|addon_status|addon_start|addon_stop|addon_delete|addon_install|addon_enable|addon_disable|addon_configs|addon_secret|import|export|system_terminate|system_process|storage_usage|create_dir|drop_dir|move_dir|rename_dir|show_dir|config_dir|create_file|drop_file|move_file|rename_file|show_files|edit_file|config_files)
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

# ==========================================================================
# Tab completion
# ==========================================================================

_dbm_readline_complete() {
    local left="${READLINE_LINE:0:READLINE_POINT}" right="${READLINE_LINE:READLINE_POINT}" current="" command_name="" candidates="" prefix="" common="" candidate="" db_path="" conn_flag="false" trailing_space="false" word_count=0 new_left=""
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
            *) python3 -c 'import json,pathlib,sys; p=pathlib.Path(sys.argv[1]); d=json.loads(p.read_text()) if p.exists() else {}; print("\n".join(d.keys()))' "$1" 2>/dev/null ;;
        esac
    }
    _dbm_complete_events() {
        python3 -c 'import ast,pathlib,sys; t=ast.parse(pathlib.Path(sys.argv[1]).read_text(encoding="utf-8")); n=next(x for x in t.body if isinstance(x,ast.Assign) and any(isinstance(y,ast.Name) and y.id=="WEBHOOK_EVENT_CATALOG" for y in x.targets)); print("\n".join(sorted(x.value for x in ast.walk(n.value) if isinstance(x,ast.Constant) and isinstance(x.value,str))))' "$CDBM_LIB_DIR/cdbm/constants.py" 2>/dev/null
    }
    if [[ "$current" == --conn=* ]]; then
        candidates="$(_dbm_complete_json_names "$db_path/secrets/connections.json")"
        prefix="${current#--conn=}"
        conn_flag="true"
    elif [[ "$command_name" == --conn=* ]]; then
        if [ "${#words[@]}" -le 1 ] || { [ "${#words[@]}" -eq 2 ] && [ "$trailing_space" != "true" ]; }; then
            candidates="describe dump_db show_tables show_columns search index rename_table storage_usage create_column drop_column rename_column update import export backup backups backup_restore backup_delete backup_schedule backup_configs api_status api_start webhook_list webhook_status webhook_start webhook_stop webhook_delete webhook_test webhook_configs webhook_events create_table drop_table select_from insert_into delete_from delete_record create_dir drop_dir move_dir rename_dir show_dir config_dir create_file drop_file move_file rename_file show_files edit_file config_files"
        else
            command_name="${words[1]}"
            words=("${words[@]:1}")
            word_count=${#words[@]}
            [ "$trailing_space" = "true" ] && ((word_count++))
        fi
    fi
    if [ "$conn_flag" != "true" ] && [ -z "$candidates" ]; then
        if [ "$word_count" -le 1 ] && [ "$trailing_space" != "true" ]; then
            candidates="help clear exit quit use create_database drop_database rename_database show_databases describe dump_db create_table drop_table rename_table show_tables create_column drop_column show_columns rename_column insert_into select_from search index update delete_from delete_record backup backups backup_restore backup_delete backup_schedule backup_configs api_status api_start api_stop api_delete api_request api_setup api_edit api_permissions api_key import export system_terminate system_process storage_usage webhook_list webhook_status webhook_start webhook_stop webhook_delete webhook_test webhook_setup webhook_edit webhook_configs webhook_secret webhook_events conn_status conn_delete conn_test conn_setup conn_edit conn_configs conn_list conn_secret addon_list addon_status addon_start addon_stop addon_delete addon_install addon_enable addon_disable addon_configs addon_secret create_dir drop_dir move_dir rename_dir show_dir config_dir create_file drop_file move_file rename_file show_files edit_file config_files"
        else
            case "$command_name" in
                use|describe|drop_database|rename_database)
                    [ "$word_count" -eq 2 ] && candidates="$(find db_manage/database -mindepth 1 -maxdepth 1 -type d -printf '%f\n' 2>/dev/null)" ;;
                create_table)
                    candidates="" ;;
                drop_table|show_tables|select_from|delete_from|rename_table)
                    [ "$word_count" -eq 2 ] && candidates="$(_dbm_complete_tables)" ;;
                create_column|drop_column)
                    if [ "$word_count" -eq 2 ]; then candidates="$(_dbm_complete_tables)"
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
                    if [ "$word_count" -eq 2 ]; then candidates="$(_dbm_complete_json_names "$db_path/secrets/webhooks.json")"
                    elif [ "$word_count" -eq 3 ] && [[ "$command_name" == webhook_configs ]]; then candidates="url events active secret retries timeout"
                    elif [ "$word_count" -eq 4 ] && [[ "$command_name" == webhook_configs ]]; then
                        case "${words[2]}" in
                            active) candidates="true false" ;;
                            secret) candidates="$(_dbm_complete_json_names "$db_path/secrets/webhook_secrets.json")" ;;
                            events) candidates="* database.* table.* column.* index.* record.* data.* backup.* api.* webhook.* conn.* addon.* system.* $(_dbm_complete_events)" ;;
                            retries) candidates="0 1 2 3" ;;
                            timeout) candidates="1 5 10 15 30" ;;
                        esac
                    fi ;;
                webhook_secret)
                    if [ "$word_count" -eq 2 ]; then candidates="add remove list"
                    elif [ "$word_count" -eq 3 ] && [[ "${words[1]}" == remove ]]; then candidates="$(_dbm_complete_json_names "$db_path/secrets/webhook_secrets.json")"; fi ;;
                webhook_events)
                    if [ "$word_count" -eq 2 ]; then candidates="* database.* table.* column.* index.* record.* data.* backup.* api.* webhook.* conn.* addon.* system.* $(_dbm_complete_events)"
                    elif [ "$word_count" -eq 3 ]; then candidates="true false"; fi ;;
                conn_status|conn_delete|conn_test|conn_edit|conn_configs)
                    if [ "$word_count" -eq 2 ]; then candidates="$(_dbm_complete_json_names "$db_path/secrets/connections.json")"
                    elif [ "$word_count" -eq 3 ] && [[ "$command_name" == conn_configs ]]; then candidates="url timeout auth_file"; fi ;;
                conn_secret)
                    if [ "$word_count" -eq 2 ]; then candidates="add remove list"
                    elif [ "$word_count" -eq 3 ] && [[ "${words[1]}" == remove ]]; then candidates="$(_dbm_complete_json_names "$db_path/secrets/conn_secrets.json")"; fi ;;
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
        if [ "${#matches[@]}" -eq 1 ]; then
            if [ "$conn_flag" = "true" ]; then
                new_left="${left%"$current"}--conn=${matches[0]} "
            else
                new_left="${left%"$prefix"}${matches[0]} "
            fi
            READLINE_LINE="$new_left$right"
            READLINE_POINT=${#new_left}
        elif [ "${#matches[@]}" -gt 1 ]; then
            common="${matches[0]}"
            for candidate in "${matches[@]:1}"; do
                while [ -n "$common" ] && [ "${candidate:0:${#common}}" != "$common" ]; do common="${common%?}"; done
            done
            if [ -n "$common" ] && [ "$common" != "$prefix" ]; then
                if [ "$conn_flag" = "true" ]; then
                    new_left="${left%"$current"}--conn=$common"
                else
                    new_left="${left%"$prefix"}$common"
                fi
                READLINE_LINE="$new_left$right"
                READLINE_POINT=${#new_left}
            else
                printf '\n%s\n' "${matches[@]}" >&2
                READLINE_LINE="$left$right"
                READLINE_POINT=${#left}
            fi
        fi
    fi
}
# ==========================================================================
# Interactive shell: startup and command loop
# ==========================================================================

bind 'set enable-bracketed-paste on' 2>/dev/null || true
bind 'set enable-meta-key on' 2>/dev/null || true
bind -x '"\C-i": _dbm_readline_complete' 2>/dev/null || true

_dbm_python --auto-repair >/dev/null 2>&1 || true
show_banner
load_database_history

_DBM_REPAIR_PID=""
if [ "$(basename -- "$SCRIPT_FILE")" = "cdbm" ]; then
    ( while :; do sleep 60; _dbm_python --auto-repair >/dev/null 2>&1 || true; done ) &
    _DBM_REPAIR_PID=$!
    trap 'if [ -n "$_DBM_REPAIR_PID" ]; then kill "$_DBM_REPAIR_PID" 2>/dev/null || true; fi' EXIT
fi

while true; do
    line=""
    printf -v _dbm_prompt '%b' "\001${CYAN}\002${HOST}\001${NC}\002@\001${BLUE}\002${CURRENT_DB}\001${NC}\002 -> "
    if ! IFS= read -e -r -p "$_dbm_prompt" line; then
        printf '%b\n' "${GREEN}Exiting. Goodbye!${NC}"
        exit 0
    fi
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
