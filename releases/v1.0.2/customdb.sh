#!/usr/bin/env bash
# ============================================================================
# CUSTOM DB MANAGER CLI - Version 1.0.2 (single-file unified edition)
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

CURRENT_DB="none"
HOST=$(hostname 2>/dev/null || echo "localhost")
SCRIPT_FILE=$(readlink -f -- "${BASH_SOURCE[0]}" 2>/dev/null || printf '%s' "${BASH_SOURCE[0]}")

# Python code is embedded below this Bash program and extracted directly from
# this same file. The delivered application is therefore one self-contained
# .sh file; API and backup child processes relaunch this file as well.
_dbm_python() {
    DB_MANAGER_SCRIPT="$SCRIPT_FILE" python3 - "$@" < <(
        sed -n '/^#__DBM_PYTHON_BEGIN__$/,/^#__DBM_PYTHON_END__$/p' "$SCRIPT_FILE" | sed '1d;$d'
    )
}

# Internal entry point used by API servers and independent backup workers.
if [ "${1:-}" = "--db-manager-internal" ]; then
    shift
    _dbm_python "$@"
    exit $?
fi

if ! command -v python3 >/dev/null 2>&1; then
    printf '%b\n' "${RED}Error: Python 3 is required to run Custom DB Manager.${NC}" >&2
    exit 1
fi

if [ "${1:-}" = "--db" ]; then
    if [ "$#" -ne 4 ] || [ "${3:-}" != "--exec" ]; then
        printf '%b\n' "${RED}Usage: $0 --db <database> --exec \"command [arguments]\"${NC}" >&2
        exit 2
    fi
    _dbm_python "$2" --exec "$4"
    exit $?
fi

mkdir -p db_manage/database db_manage/runtime
set -o history
HISTSIZE=100000
HISTFILESIZE=100000
shopt -s histappend 2>/dev/null || true

# Internal clear command: never leave a blank terminal; redraw the startup banner.
clear() {
    if [ -t 1 ]; then printf '\033[H\033[2J\033[3J'; fi
    printf '%b' "${CYAN}==================================================${NC}\n"
    printf '%b' "${BOLD}        CUSTOM DB MANAGER CLI - Version 1.0.2   ${NC}\n"
    printf '%b' "${CYAN}==================================================${NC}\n"
    printf '%b' " Type '${YELLOW}help${NC}' for commands or '${RED}exit${NC}' to quit.\n\n"
}

show_banner() { clear; }

show_help() {
    printf '%b' "\n${CYAN}==================================================${NC}\n"
    printf '%b' "${BOLD}            DATABASE COMMANDS (HELP)              ${NC}\n"
    printf '%b' "${CYAN}==================================================${NC}\n\n"
    printf '%b' " ${YELLOW}[ 🌐 API INTERACTION ]${NC}\n"
    printf '%b' "   ${CYAN}api_status <public|secret>${NC}        ${GRAY}- Check API server status${NC}\n"
    printf '%b' "   ${CYAN}api_start <public|secret>${NC}         ${GRAY}- Start API server${NC}\n"
    printf '%b' "   ${CYAN}api_stop <public|secret> [--force]${NC} ${GRAY}- Stop API server${NC}\n"
    printf '%b' "   ${CYAN}api_delete <public|secret>${NC}        ${GRAY}- Delete API files${NC}\n"
    printf '%b' "   ${CYAN}api_request <public|secret> <endpoint>${NC} ${GRAY}- Call the configured API using Bearer authentication${NC}\n"
    printf '%b' "   ${CYAN}api_setup <public|secret>${NC}         ${GRAY}- Setup API configuration${NC}\n"
    printf '%b' "   ${CYAN}api_edit <public|secret>${NC}          ${GRAY}- Edit API configuration${NC}\n"
    printf '%b' "   ${CYAN}api_permissions <perm> <true|false>${NC} ${GRAY}- Manage public API permissions${NC}\n"
    printf '%b' "   ${CYAN}api_key <add|remove|list> <key>${NC}   ${GRAY}- Manage database API keys${NC}\n"
    printf '%b' "   ${GRAY}       allow_query_key=false by default; public API supports read_only=true${NC}\n\n"
    printf '%b' " ${YELLOW}[ 📂 DATABASE MANAGEMENT ]${NC}\n"
    printf '%b' "   ${CYAN}create_database <name>${NC}            ${GRAY}- Create a new database${NC}\n"
    printf '%b' "   ${CYAN}drop_database <name>${NC}              ${GRAY}- Delete a database${NC}\n"
    printf '%b' "   ${CYAN}rename_database <name> <newname>${NC}  ${GRAY}- Rename a database${NC}\n"
    printf '%b' "   ${CYAN}use <name>${NC}                        ${GRAY}- Select active database${NC}\n"
    printf '%b' "   ${CYAN}show_databases${NC}                    ${GRAY}- List all databases${NC}\n"
    printf '%b' "   ${CYAN}describe <name>${NC}                   ${GRAY}- Show database metadata${NC}\n"
    printf '%b' "   ${CYAN}dump_db${NC}                           ${GRAY}- Show full database dump${NC}\n\n"
    printf '%b' " ${YELLOW}[ 🗄 TABLE MANAGEMENT ]${NC}\n"
    printf '%b' "   ${CYAN}create_table <name>${NC}               ${GRAY}- Create a new table${NC}\n"
    printf '%b' "   ${CYAN}drop_table <name>${NC}                 ${GRAY}- Delete a table${NC}\n"
    printf '%b' "   ${CYAN}rename_table <name> <newname>${NC}     ${GRAY}- Rename a table${NC}\n"
    printf '%b' "   ${CYAN}show_tables <table>${NC}               ${GRAY}- List tables or show a table${NC}\n"
    printf '%b' "   ${CYAN}create_column <table> <column>${NC}    ${GRAY}- Add a column${NC}\n"
    printf '%b' "   ${CYAN}drop_column <table> <column>${NC}      ${GRAY}- Delete a column${NC}\n"
    printf '%b' "   ${CYAN}show_columns <table>${NC}              ${GRAY}- List columns${NC}\n"
    printf '%b' "   ${CYAN}rename_column <table> <old> <new>${NC} ${GRAY}- Rename a column${NC}\n\n"
    printf '%b' " ${YELLOW}[ ⚡ DATA OPERATIONS ]${NC}\n"
    printf '%b' "   ${CYAN}insert_into <table> <column> \"<value with spaces>\"${NC} ${GRAY}- Append data (never overwrites existing rows)${NC}\n"
    printf '%b' "   ${CYAN}select_from <table>${NC}               ${GRAY}- Query data from a table${NC}\n"
    printf '%b' "   ${CYAN}search <table> <column> \"<value>\"${NC} ${GRAY}- Search records using the optional index${NC}\n"
    printf '%b' "   ${CYAN}index <table> <on|off|rebuild|status>${NC} ${GRAY}- Manage the table index${NC}\n"
    printf '%b' "   ${CYAN}update <table> <column> <old> <new>${NC} ${GRAY}- Update records${NC}\n"
    printf '%b' "   ${CYAN}delete_from <table>${NC}               ${GRAY}- Delete all records${NC}\n"
    printf '%b' "   ${CYAN}delete_record <table> <column> <val>${NC} ${GRAY}- Delete a record${NC}\n\n"
    printf '%b' " ${YELLOW}[ 📦 BACKUP MANAGEMENT ]${NC}\n"
    printf '%b' "   ${CYAN}backup <name> [--force]${NC}           ${GRAY}- Create a database-only backup${NC}\n"
    printf '%b' "   ${CYAN}backups${NC}                           ${GRAY}- List backups${NC}\n"
    printf '%b' "   ${CYAN}backup_restore <name> [--force]${NC}   ${GRAY}- Restore a backup${NC}\n"
    printf '%b' "   ${CYAN}backup_delete <name> [--force]${NC}    ${GRAY}- Delete a backup${NC}\n"
    printf '%b' "   ${CYAN}backup_schedule <func> <true|false> <interval>${NC} ${GRAY}- Schedule backup functions${NC}\n"
    printf '%b' "   ${CYAN}backup_configs <key> <value>${NC}      ${GRAY}- Show/configure backup features, including backup_storage_path${NC}\n\n"
    printf '%b' " ${YELLOW}[ 🔔 WEBHOOK MANAGEMENT ]${NC}\n"
    printf '%b' "   ${CYAN}webhook list [--json]${NC}             ${GRAY}- List registered webhooks${NC}\n"
    printf '%b' "   ${CYAN}webhook add <name> <url> [events] [--retries=N] [--secret=NAME]${NC} ${GRAY}- Register an endpoint${NC}\n"
    printf '%b' "   ${CYAN}webhook remove <name>${NC}             ${GRAY}- Remove a webhook${NC}\n"
    printf '%b' "   ${CYAN}webhook_edit <name> [--url=URL] [--events=LIST] [--status=active|inactive] [--secret=NAME] [--retries=N]${NC} ${GRAY}- Update a webhook${NC}\n"
    printf '%b' "   ${CYAN}webhook_status <name> [--json]${NC}    ${GRAY}- Show settings and recent deliveries${NC}\n"
    printf '%b' "   ${CYAN}webhook_test <name>${NC}               ${GRAY}- Send a signed webhook.ping test${NC}\n"
    printf '%b' "   ${CYAN}webhook_secret list|add|remove${NC}    ${GRAY}- Manage HMAC-SHA256 signing secrets${NC}\n"
    printf '%b' "   ${CYAN}webhook config [key] [value]${NC}      ${GRAY}- Show or update webhook delivery settings${NC}\n\n"
    printf '%b' " ${YELLOW}[ 🛠 SYSTEM ]${NC}\n"
    printf '%b' "   ${CYAN}system_terminate [--force]${NC}        ${GRAY}- Stop processes and reset db_manage${NC}\n"
    printf '%b' "   ${CYAN}system_process${NC}                    ${GRAY}- List managed processes${NC}\n"
    printf '%b' "   ${CYAN}system_process <kill> <database|public|secret|backup|backup_delete|pid>${NC} ${GRAY}- Terminate a managed process${NC}\n"
    printf '%b' "   ${CYAN}import <path> [--dry-run]${NC}         ${GRAY}- Validate an import before writing, or import it${NC}\n"
    printf '%b' "   ${CYAN}export [path] [--format json|csv]${NC} ${GRAY}- Export the active database to a portable format${NC}\n"
    printf '%b' "   ${CYAN}select_from <table> [--limit=N] [--offset=N] [--json]${NC} ${GRAY}- Query with optional pagination${NC}\n"
    printf '%b' "   ${CYAN}search <table> <column> <value> [--json]${NC} ${GRAY}- Search records; --json returns machine-readable output${NC}\n"
    printf '%b' "   ${CYAN}show_tables [table] [--json]${NC}      ${GRAY}- List tables or inspect a table as JSON${NC}\n"
    printf '%b' "   ${CYAN}./customdb.sh --db <name> --exec \"command ...\"${NC} ${GRAY}- Execute one command without the interactive prompt${NC}\n"
    printf '%b' "   ${CYAN}clear${NC}                             ${GRAY}- Clear screen${NC}\n"
    printf '%b' "   ${CYAN}help${NC}                              ${GRAY}- Show this help menu${NC}\n"
    printf '%b' "   ${CYAN}exit / quit${NC}                       ${GRAY}- Exit application${NC}\n\n"
    printf '%b' "${CYAN}==================================================${NC}\n\n"
}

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
    local hf stored_entry="$1"
    if [[ "$stored_entry" =~ ^(webhook_secret|api_key)[[:space:]]+(add|remove)[[:space:]]+ ]]; then
        local history_command history_action
        read -r history_command history_action _ <<< "$stored_entry"
        stored_entry="$history_command $history_action [REDACTED]"
    fi
    hf=$(history_file_for_db)
    mkdir -p "$(dirname "$hf")"
    local last_entry
    last_entry=$(HISTTIMEFORMAT= history 1 2>/dev/null | sed -E 's/^[[:space:]]*[0-9]+[[:space:]]*//')
    [ "$last_entry" = "$stored_entry" ] || history -s "$stored_entry"
    printf '%s\n' "$stored_entry" >> "$hf"
    chmod 600 "$hf" 2>/dev/null || true
}

trim_text() {
    local v="$1"
    v="${v#"${v%%[![:space:]]*}"}"
    v="${v%"${v##*[![:space:]]}"}"
    printf '%s' "$v"
}

show_banner
load_database_history

_customdb_tab_complete() {
    local line="$READLINE_LINE" point="$READLINE_POINT" before cmd token table prefix_start prefix rest matches joined
    local trailing=0
    before="${line:0:point}"
    [[ "$before" == *' ' ]] && trailing=1
    local -a words candidates matches_array
    read -r -a words <<< "$before"
    cmd="${words[0]:-}"
    token="${words[-1]:-}"
    [ "$trailing" -eq 1 ] && token=""
    candidates=()

    if [ "${#words[@]}" -eq 0 ] || { [ "${#words[@]}" -eq 1 ] && [ "$trailing" -eq 0 ]; }; then
        candidates=(help clear exit quit create_database drop_database rename_database use show_databases describe create_table drop_table rename_table show_tables create_column drop_column show_columns rename_column insert_into select_from search index update delete_from delete_record backup backups backup_restore backup_delete backup_schedule backup_configs api_status api_start api_stop api_delete api_request api_setup api_edit api_permissions api_key import export webhook webhook_edit webhook_status webhook_test webhook_secret system_process system_terminate)
    elif [ "$cmd" = "webhook" ] && [ "${#words[@]}" -le 2 ]; then
        candidates=(list add remove config)
    elif [ "$cmd" = "webhook_secret" ] && [ "${#words[@]}" -le 2 ]; then
        candidates=(list add remove)
    elif [ "$cmd" = "use" ] || [ "$cmd" = "drop_database" ] || [ "$cmd" = "describe" ] || [ "$cmd" = "rename_database" ]; then
        mapfile -t candidates < <(for f in db_manage/database/*/*.db; do [ -f "$f" ] && basename "$(dirname "$f")"; done | sort -u)
    else
        local active="db_manage/database/${CURRENT_DB}/tables"
        case "$cmd" in
            show_tables|select_from|search|index|insert_into|update|delete_from|delete_record|create_column|drop_column|show_columns|rename_column|rename_table)
                if [ "${#words[@]}" -eq 1 ] || { [ "${#words[@]}" -eq 2 ] && [ "$trailing" -eq 0 ]; }; then
                    mapfile -t candidates < <([ -d "$active" ] && find "$active" -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort)
                else
                    table="${words[1]:-}"
                    local colfile="$active/$table/columns"
                    case "$cmd" in
                        search|insert_into|update|create_column|drop_column|show_columns|rename_column)
                            [ -f "$colfile" ] && mapfile -t candidates < "$colfile"
                            ;;
                    esac
                fi
                ;;
        esac
    fi

    if [ "${#candidates[@]}" -gt 0 ]; then
        mapfile -t matches_array < <(compgen -W "${candidates[*]}" -- "$token")
        if [ "${#matches_array[@]}" -eq 1 ]; then
            joined="${matches_array[0]} "
        elif [ "${#matches_array[@]}" -gt 1 ]; then
            joined="${matches_array[0]}"
            local candidate
            for candidate in "${matches_array[@]:1}"; do
                while [[ "$candidate" != "${joined:0:${#joined}}" && -n "$joined" ]]; do
                    joined="${joined%?}"
                done
            done
        else
            return
        fi
        prefix_start=$((point - ${#token}))
        prefix="${line:0:prefix_start}"
        rest="${line:point}"
        READLINE_LINE="${prefix}${joined}${rest}"
        READLINE_POINT=$((${#prefix}+${#joined}))
    fi
}

bind -x '"\t": _customdb_tab_complete' 2>/dev/null || true

while true; do
    line=""
    if ! IFS= read -e -r -p "$(printf '%b' "${CYAN}${HOST}${NC}@${BLUE}${CURRENT_DB}${NC} -> ")" line; then
        printf '%b\n' "${GREEN}Exiting. Goodbye!${NC}"
        exit 0
    fi
    line=$(trim_text "$line")
    [ -z "$line" ] && continue
    save_database_history "$line"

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
            exit|quit)
                printf '%b\n' "${GREEN}Exiting. Goodbye!${NC}"
                exit 0
                ;;
            help)
                show_help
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
                    if [ $? -eq 0 ]; then
                        CURRENT_DB="$use_name"
                        _dbm_python --emit-event "$use_name" database.selected
                        load_database_history
                    fi
                fi
                ;;
            system_terminate)
                if [ "$CURRENT_DB" != "none" ]; then _dbm_python --emit-event "$CURRENT_DB" system.terminated sync; fi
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
import csv
import io
import datetime as dt
import fcntl
import getpass
import hashlib
import html
import hmac
import http.server
import json
import os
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

ROOT = pathlib.Path.cwd() / "db_manage"
DB_ROOT = ROOT / "database"
RESET = "\033[0m"
RED = "\033[0;31m"
GREEN = "\033[0;32m"
YELLOW = "\033[1;33m"
CYAN = "\033[0;36m"
BOLD = "\033[1m"

# Cross-thread and cross-process synchronization. Each table has its own lock,
# while the lock file is held with flock() so API workers and the CLI coordinate.
_TABLE_LOCKS: dict[str, threading.RLock] = {}
_TABLE_LOCKS_GUARD = threading.Lock()
SHARD_SIZE = 1000
STORAGE_VERSION = 2
INTERCHANGE_FORMAT = "custom-db-manager-interchange"
INTERCHANGE_VERSION = 1
MAX_IMPORT_BYTES = 256 * 1024 * 1024
MAX_IMPORT_ROWS = 1_000_000


def atomic_write_bytes(path: pathlib.Path, payload: bytes, mode: int | None = None) -> None:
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


def atomic_write_text(path: pathlib.Path, value: str, mode: int | None = None) -> None:
    atomic_write_bytes(path, value.encode("utf-8"), mode)


def atomic_write_json(path: pathlib.Path, value: Any, mode: int | None = None) -> None:
    atomic_write_text(path, json.dumps(value, ensure_ascii=False, separators=(",", ":")) + "\n", mode)


@contextlib.contextmanager
def file_lock(lock_path: pathlib.Path, create_parent: bool = True):
    key = str(lock_path.resolve())
    with _TABLE_LOCKS_GUARD:
        thread_lock = _TABLE_LOCKS.setdefault(key, threading.RLock())
    with thread_lock:
        if create_parent:
            lock_path.parent.mkdir(parents=True, exist_ok=True)
        elif not lock_path.parent.is_dir():
            raise FileNotFoundError(f"Lock parent directory no longer exists: {lock_path.parent}")
        fd = os.open(lock_path, os.O_CREAT | os.O_RDWR, 0o600)
        try:
            fcntl.flock(fd, fcntl.LOCK_EX)
            yield
        finally:
            with contextlib.suppress(OSError):
                fcntl.flock(fd, fcntl.LOCK_UN)
            os.close(fd)


def table_lock(folder: pathlib.Path):
    if not folder.is_dir():
        raise FileNotFoundError(f"Table directory does not exist: {folder}")
    return file_lock(folder / ".table.lock", create_parent=False)


def clean_cell_value(value: Any) -> str:
    value = str(value)
    if "\x00" in value:
        raise ValueError("Column values cannot contain NUL characters.")
    return value


def cprint(text: str, color: str = GREEN) -> None:
    print(f"{color}{text}{RESET}")


def show_cli_banner() -> None:
    print(f"{CYAN}=================================================={RESET}")
    print(f"{BOLD}        CUSTOM DB MANAGER CLI - Version 1.0.2   {RESET}")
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


def db_dir(db: str) -> pathlib.Path:
    valid_name(db, "database name")
    return DB_ROOT / db


def dirs(db: str) -> dict[str, pathlib.Path]:
    base = db_dir(db)
    return {
        "base": base,
        "tables": base / "tables",
        "api": base / "api",
        "secrets": base / "secrets",
        "backups": base / "backups",
        "history": base / ".cli_history",
        "backup_cfg": base / "secrets" / "backup_configs.cfg",
        "schedule_cfg": base / "secrets" / "backup_schedule.cfg",
        "keys_cfg": base / "secrets" / "database.cfg",
        "secrets_env": base / "secrets" / "secrets.env",
        "webhook_cfg": base / "secrets" / "webhook_configs.cfg",
        "webhooks": base / "secrets" / "webhooks.json",
        "webhook_secrets": base / "secrets" / "webhook_secrets.json",
        "webhook_log": base / "secrets" / "webhooks.log",
        "webhook_queue": base / "secrets" / "webhook_queue",
    }


def migrate_legacy_storage() -> None:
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
            target.mkdir(parents=True, exist_ok=True)
            for filename in ("secrets.env", "database.cfg", "backup_configs.cfg", "backup_schedule.cfg"):
                source = legacy_secrets / filename
                dest = target / filename
                if source.is_file() and (not dest.exists() or dest.stat().st_size == 0):
                    shutil.copy2(source, dest)
                    os.chmod(dest, 0o600)
            schedule = target / "backup_schedule.cfg"
            if schedule.exists():
                # Do not silently start legacy global jobs against a different database.
                lines = []
                for line in schedule.read_text(encoding="utf-8", errors="replace").splitlines():
                    if "=" in line:
                        name, value = line.split("=", 1)
                        _, sep, interval = value.partition(":")
                        lines.append(f"{name}=false:{interval if sep and interval else '1h'}")
                if lines: atomic_write_text(schedule, "\n".join(lines) + "\n", 0o600)
        archived_name = "pending-global-secrets" if not databases else "legacy-global-secrets"
        archived = runtime / archived_name
        if archived.exists(): archived = runtime / f"{archived_name}-{int(time.time())}"
        with contextlib.suppress(OSError): legacy_secrets.rename(archived)
    if legacy_backups.exists():
        archived = runtime / "legacy-global-backups"
        if archived.exists(): archived = runtime / f"legacy-global-backups-{int(time.time())}"
        with contextlib.suppress(OSError): legacy_backups.rename(archived)
    atomic_write_text(marker, "migrated\n", 0o600)


def write_api_server_stub(db: str, api_type: str, api_dir: pathlib.Path) -> None:
    path = api_dir / "server.py"
    content = (
        "#!/usr/bin/env bash\n"
        "# DB_MANAGER_EXT_SERVER_STUB\n"
        f"exec bash {shlex.quote(str(SHELL_SCRIPT))} --db-manager-internal --serve {shlex.quote(db)} {shlex.quote(api_type)}\n"
    )
    atomic_write_text(path, content, 0o700)


def write_backup_server_stub(db: str, secrets_dir: pathlib.Path) -> None:
    path = secrets_dir / "backup_server.py"
    content = (
        "#!/usr/bin/env bash\n"
        "# DB_MANAGER_EXT_BACKUP_STUB\n"
        f"exec bash {shlex.quote(str(SHELL_SCRIPT))} --db-manager-internal --worker {shlex.quote(db)} \"$1\" \"${{2:-300}}\"\n"
    )
    atomic_write_text(path, content, 0o700)


def ensure_db_layout(db: str) -> dict[str, pathlib.Path]:
    migrate_legacy_storage()
    d = dirs(db)
    for key in ("tables", "api", "secrets", "backups"):
        d[key].mkdir(parents=True, exist_ok=True)
    pending = ROOT / "runtime" / "pending-global-secrets"
    if pending.is_dir():
        for filename in ("secrets.env", "database.cfg", "backup_configs.cfg", "backup_schedule.cfg"):
            src, dst = pending / filename, d["secrets"] / filename
            if src.is_file() and (not dst.exists() or dst.stat().st_size == 0):
                shutil.copy2(src, dst); os.chmod(dst, 0o600)
        schedule = d["secrets"] / "backup_schedule.cfg"
        if schedule.exists():
            safe_lines = []
            for line in schedule.read_text(encoding="utf-8", errors="replace").splitlines():
                if "=" in line:
                    fn, value = line.split("=", 1); _, sep, interval = value.partition(":")
                    safe_lines.append(f"{fn}=false:{interval if sep and interval else '1h'}")
            if safe_lines: atomic_write_text(schedule, "\n".join(safe_lines) + "\n", 0o600)
        archived = ROOT / "runtime" / "legacy-global-secrets"
        if archived.exists(): archived = ROOT / "runtime" / f"legacy-global-secrets-{int(time.time())}"
        with contextlib.suppress(OSError): pending.rename(archived)
    write_backup_server_stub(db, d["secrets"])
    for api_type in ("public", "secret"):
        api_dir = d["api"] / api_type
        api_dir.mkdir(parents=True, exist_ok=True)
        write_api_server_stub(db, api_type, api_dir)
        if api_type == "public":
            perm = api_dir / "permissions.cfg"
            defaults = default_api_permissions()
            existing = read_kv(perm)
            merged = {**defaults, **existing}
            if merged != existing:
                write_kv(perm, merged, 0o600)
    if not (d["base"] / f"{db}.db").exists():
        atomic_write_text(d["base"] / f"{db}.db",
                          json.dumps({"database": db, "tables": {}}, indent=2) + "\n", 0o600)
    if not d["backup_cfg"].exists() or d["backup_cfg"].stat().st_size == 0:
        write_backup_config(d["backup_cfg"], default_backup_config())
    if not d["schedule_cfg"].exists() or d["schedule_cfg"].stat().st_size == 0:
        atomic_write_text(d["schedule_cfg"], "backup=false:1h\nbackup_delete=false:1d\n", 0o600)
    if not d["keys_cfg"].exists():
        d["keys_cfg"].touch(mode=0o600)
    if not d["secrets_env"].exists():
        d["secrets_env"].touch(mode=0o600)
    if not d["webhook_cfg"].exists() or d["webhook_cfg"].stat().st_size == 0:
        write_webhook_config(d["webhook_cfg"], default_webhook_config())
    if not d["webhooks"].exists():
        atomic_write_json(d["webhooks"], {"webhooks": []}, 0o600)
    if not d["webhook_secrets"].exists():
        atomic_write_json(d["webhook_secrets"], {"secrets": []}, 0o600)
    d["webhook_queue"].mkdir(parents=True, exist_ok=True)
    with contextlib.suppress(OSError):
        os.chmod(d["secrets"], 0o700)
        os.chmod(d["keys_cfg"], 0o600)
        os.chmod(d["secrets_env"], 0o600)
        os.chmod(d["webhook_cfg"], 0o600)
        os.chmod(d["webhooks"], 0o600)
        os.chmod(d["webhook_secrets"], 0o600)
        os.chmod(d["webhook_queue"], 0o700)
    return d


def default_backup_config() -> dict[str, dict[str, str]]:
    return {
        "General": {"default_backup_name": "auto", "auto_compression": "true", "verify_integrity": "false", "backup_storage_path": ""},
        "Retention": {"max_backups": "10", "auto_cleanup": "false", "keep_daily": "false", "keep_weekly": "false"},
        "Schedule": {"default_interval": "1h", "background_daemon": "true", "notify_on_completion": "false"},
        "Security": {"encrypt_backups": "false", "storage_permissions": "700", "sign_manifest": "false"},
    }


def write_backup_config(path: pathlib.Path, cfg: dict[str, dict[str, str]]) -> None:
    lines = []
    for section, values in cfg.items():
        lines.append(f"[{section}]")
        lines.extend(f"{k}={v}" for k, v in values.items())
    path.parent.mkdir(parents=True, exist_ok=True)
    atomic_write_text(path, "\n".join(lines) + "\n", 0o600)


def read_backup_config(db: str) -> dict[str, dict[str, str]]:
    d = ensure_db_layout(db)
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
    d = dirs(db)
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
    d = ensure_db_layout(db)
    result = []
    for line in d["keys_cfg"].read_text(encoding="utf-8", errors="replace").splitlines():
        if "=" in line:
            k, v = line.split("=", 1)
            if k.strip().startswith("secret_key_") and v.strip():
                result.append((k.strip(), v.strip()))
    return result


def write_key_records(db: str, records: list[tuple[str, str]]) -> None:
    d = ensure_db_layout(db)
    tmp = d["keys_cfg"].with_suffix(".tmp")
    atomic_write_text(d["keys_cfg"], "".join(f"{k}={v}\n" for k, v in records), 0o600)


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
        print(f"  - {CYAN}{name}{RESET}: {value}")


def api_cfg_path(db: str, api_type: str) -> pathlib.Path:
    if api_type not in ("public", "secret"):
        raise ValueError("API type must be 'public' or 'secret'.")
    return ensure_db_layout(db)["api"] / api_type / "api.cfg"


def read_kv(path: pathlib.Path) -> dict[str, str]:
    data: dict[str, str] = {}
    if path.exists():
        for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
            if "=" in raw:
                k, v = raw.split("=", 1)
                data[k.strip()] = v.strip()
    return data


def write_kv(path: pathlib.Path, data: dict[str, str], mode: int = 0o600) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    atomic_write_text(path, "".join(f"{k}={v}\n" for k, v in data.items()), mode)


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


def server_main(db: str, api_type: str) -> None:
    d = ensure_db_layout(db)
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
    server_started = time.monotonic()
    tables_dir = d["tables"]
    perm_file = d["api"] / "public" / "permissions.cfg"

    class Handler(http.server.BaseHTTPRequestHandler):
        server_version = "CustomDB/1.0.2"

        def log_message(self, fmt: str, *args: Any) -> None:
            # Avoid logging query strings: the URL contains the two credentials.
            sys.stderr.write(f"{self.client_address[0]} - {self.command} request\n")

        def send_json(self, code: int, data: dict[str, Any]) -> None:
            if debug:
                if "message" in data:
                    data["message"] += " - Powered by Afonso Carreira.Inc"
                else:
                    data["message"] = "Powered by Afonso Carreira.Inc"
                data["api_type"] = api_type
            payload = json.dumps(data, indent=2, ensure_ascii=False).encode("utf-8")
            self.send_response(code)
            self.send_header("Content-Type", "application/json; charset=utf-8")
            self.send_header("Content-Length", str(len(payload)))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(payload)

        def send_html(self, code: int, data: dict[str, Any]) -> None:
            tables = data.get("tables", [])
            table_items = "".join(f"<li>📁 &nbsp; {html.escape(str(t))}</li>" for t in tables)
            if not table_items: table_items = "<li>(No tables found)</li>"
            footer_html = '<div class="footer">Powered by Afonso Carreira.Inc</div>' if debug else ""
            type_html = f"<p><strong>API Type:</strong> <code>{html.escape(api_type.upper())}</code></p>" if debug else ""
            message = html.escape(str(data.get("message", "Database API running successfully!")))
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
                if cfg.get("AllowQueryKey", "false").lower() != "true":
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
            return (hmac.compare_digest(first.strip(), key1)
                    and hmac.compare_digest(second.strip(), key2))

        def do_GET(self) -> None: self._handle_api("GET")
        def do_POST(self) -> None: self._handle_api("POST")
        def do_PUT(self) -> None: self._handle_api("PUT")
        def do_PATCH(self) -> None: self._handle_api("PATCH")
        def do_DELETE(self) -> None: self._handle_api("DELETE")

        def _handle_api(self, method: str) -> None:
            parsed = urllib.parse.urlsplit(self.path)
            path = parsed.path
            if path == base_path or path == base_path + "/":
                path = "/"
            elif path.startswith(base_path + "/"):
                path = path[len(base_path):]
            else:
                self.send_json(404, {"status": "error", "error": "Invalid API base path."})
                return
            path = path.rstrip("/") or "/"

            if path == "/health" and method == "GET":
                payload = json.dumps({
                    "status": "ok",
                    "uptime_seconds": round(max(0.0, time.monotonic() - server_started), 3),
                    "version": "1.0.2",
                }, separators=(",", ":")).encode("utf-8")
                self.send_response(200)
                self.send_header("Content-Type", "application/json; charset=utf-8")
                self.send_header("Content-Length", str(len(payload)))
                self.send_header("Cache-Control", "no-store")
                self.end_headers()
                self.wfile.write(payload)
                return

            if not self.authenticate(parsed):
                emit_webhook_event(db, "api.auth_failed", data={"client_ip": self.client_address[0], "api_type": api_type})
                self.send_json(401, {"status": "error", "error": "Unauthorized: use Authorization: Bearer <key1>/<key2>. Query authentication is disabled unless allow_query_key=true."})
                return

            if api_type == "public":
                now = time.monotonic()
                with self.server.rate_limit_lock:
                    recent = self.server.requests_by_ip
                    arr = [t for t in recent.get(self.client_address[0], []) if now - t < 5]
                    if len(arr) >= 10:
                        emit_webhook_event(db, "api.rate_limited", data={"client_ip": self.client_address[0]})
                        self.send_json(429, {"status": "error", "error": "Rate limit exceeded."})
                        return
                    arr.append(now)
                    recent[self.client_address[0]] = arr

            body: dict[str, Any] = {}
            if method in ("POST", "PUT", "PATCH", "DELETE"):
                try:
                    length = int(self.headers.get("Content-Length", "0") or 0)
                except ValueError:
                    length = -1
                if length < 0:
                    self.send_json(400, {"status": "error", "error": "Invalid Content-Length."})
                    return
                if length > 2_000_000:
                    self.send_json(413, {"status": "error", "error": "Request body too large."})
                    return
                raw = self.rfile.read(length) if length else b""
                if raw:
                    try:
                        parsed_body = json.loads(raw.decode("utf-8"))
                        body = parsed_body if isinstance(parsed_body, dict) else {"data": parsed_body}
                    except (UnicodeDecodeError, json.JSONDecodeError):
                        self.send_json(400, {"status": "error", "error": "Request body must be valid UTF-8 JSON."})
                        return
            query_values = urllib.parse.parse_qs(parsed.query, keep_blank_values=True)
            query = {k: v[0] if len(v) == 1 else v for k, v in query_values.items() if k != "key"}
            params = {**query, **body}
            code, result = api_execute(db, api_type, path, method, params)
            result.setdefault("database", db)
            result.setdefault("method", method)
            result.setdefault("endpoint", path)
            result.setdefault("protocol", proto)
            self.send_json(code, result)

    class ThreadedHTTPServer(http.server.ThreadingHTTPServer):
        daemon_threads = True
        allow_reuse_address = True

    server = ThreadedHTTPServer((address, port), Handler)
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
    server.serve_forever()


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
    info = read_proc_stat(proc.pid)
    if not info:
        raise RuntimeError(f"Could not read process identity for PID {proc.pid}.")
    pid_file.parent.mkdir(parents=True, exist_ok=True)
    atomic_write_text(pid_file, f"{proc.pid}\n", 0o600)
    meta = {
        "pid": proc.pid,
        "pgid": info["pgid"],
        "start_ticks": info["start_ticks"],
        "token": token,
        "role": role,
        "script": str(SHELL_SCRIPT),
    }
    meta_path = process_meta_path(pid_file)
    atomic_write_text(meta_path, json.dumps(meta, indent=2) + "\n", 0o600)
    os.chmod(pid_file, 0o600)
    os.chmod(meta_path, 0o600)


def remove_managed_pid(pid_file: pathlib.Path, token: str | None = None) -> None:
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
            if pid_file.parent.parent.name == "secrets" and pid_file.parent.parent.parent.name == "database":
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
    d = dirs(db)
    worker_stopped = stop_pid_file(d["secrets"] / f"backup_{func}.pid")
    viewer_stopped = stop_pid_file(d["secrets"] / f"backup_{func}_viewer.pid")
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


def api_setup(db: str, api_type: str) -> None:
    ensure_db_layout(db)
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
    allow_query_key = prompt_value("Allow query-string key authentication (true or false)", "false").lower()
    if allow_query_key not in ("true", "false"):
        raise ValueError("allow_query_key must be true or false.")
    read_only = "false"
    if api_type == "public":
        read_only = prompt_value("Enable public API read-only mode (true or false)", "false").lower()
        if read_only not in ("true", "false"):
            raise ValueError("read_only must be true or false.")
    cfg = {"Name": name, "Protocol": protocol, "Address": address, "Port": str(port),
           "ApiDebug": debug, "AllowQueryKey": allow_query_key, "ReadOnly": read_only,
           "SecretKey1": key1, "SecretKey2": key2}
    write_kv(cfg_path, cfg, 0o600)
    if was_running: api_start(db, api_type)
    cprint(f"API ({api_type}) setup completed successfully with two secret keys.")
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
    cfg["AllowQueryKey"] = prompt_value("Allow query-string key authentication (true or false)", cfg.get("AllowQueryKey", "false")).lower()
    if cfg["AllowQueryKey"] not in ("true", "false"): raise ValueError("allow_query_key must be true or false.")
    if api_type == "public":
        cfg["ReadOnly"] = prompt_value("Enable public API read-only mode (true or false)", cfg.get("ReadOnly", "false")).lower()
        if cfg["ReadOnly"] not in ("true", "false"): raise ValueError("read_only must be true or false.")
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
    if was_running: api_start(db, api_type)
    cprint("API configuration updated successfully.")


def api_start(db: str, api_type: str) -> None:
    d = ensure_db_layout(db)
    cfg_path = api_cfg_path(db, api_type)
    cfg = read_kv(cfg_path)
    if not cfg: raise ValueError(f"API ({api_type}) is not configured. Run api_setup {api_type} first.")
    api_pair(db, api_type)
    api_dir = cfg_path.parent
    pid_file = api_dir / "api.pid"
    if process_alive(pid_file): raise ValueError(f"API ({api_type}) is already running (PID {pid_value(pid_file)}).")
    address = cfg.get("Address", "localhost")
    port = int(cfg.get("Port", "8080"))
    with socket.socket() as s:
        s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try: s.bind((address, port))
        except OSError as exc: raise ValueError(f"Address '{address}' and port {port} are unavailable: {exc}")
    log = (api_dir / "server.log").open("ab")
    token = uuid.uuid4().hex
    proc = subprocess.Popen(["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--serve", db, api_type],
                            stdin=subprocess.DEVNULL, stdout=log, stderr=log,
                            start_new_session=True, cwd=pathlib.Path.cwd(), env=process_env(token), close_fds=True)
    time.sleep(0.35)
    if proc.poll() is not None:
        log.close()
        raise RuntimeError(f"API failed to start. Check {api_dir / 'server.log'}.")
    write_managed_pid(pid_file, proc, token, f"api:{db}:{api_type}")
    log.close()
    cprint(f"API ({api_type}) server started successfully on port {port} (PID: {proc.pid})!")
    cprint(f"URL: {cfg.get('Protocol', 'http')}://{address}:{port}{api_prefix(cfg)}/", CYAN)
    cprint("Authenticate with: Authorization: Bearer <key1>/<key2>", CYAN)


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
                         ("Debug", cfg.get("ApiDebug", "true"))):
        print(f"  {BOLD}{label + ':':<15}{RESET} {GREEN if label == 'Status' and running else YELLOW}{value}{RESET}")
    print(f"{CYAN}=================================================={RESET}")


def api_request(db: str, args: list[str]) -> None:
    if len(args) < 2: raise ValueError("Usage: api_request <public|secret> <endpoint>")
    api_type = args[0]
    cfg = read_kv(api_cfg_path(db, api_type))
    if not cfg: raise ValueError(f"API ({api_type}) is not configured.")
    pid_file = api_cfg_path(db, api_type).parent / "api.pid"
    if not process_alive(pid_file): raise ValueError(f"API ({api_type}) is not running.")
    key1, key2 = api_pair(db, api_type)
    endpoint = " ".join(args[1:]).strip().lstrip("/")
    endpoint_path, separator, query_string = endpoint.partition("?")
    endpoint_path = "/".join(part for part in endpoint_path.replace(" ", "/").split("/") if part)
    base = f"{cfg.get('Protocol', 'http')}://{cfg.get('Address', 'localhost')}:{cfg.get('Port', '8080')}{api_prefix(cfg)}"
    key_value = urllib.parse.quote(key1, safe="") + "/" + urllib.parse.quote(key2, safe="")
    url = f"{base}/{endpoint_path}" if endpoint_path else f"{base}/"
    if separator:
        url += "?" + query_string
    elif endpoint_path:
        url += "/"
    request = urllib.request.Request(url, headers={"Authorization": f"Bearer {key_value}"}, method="GET")
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            print(response.read().decode("utf-8", errors="replace"))
    except urllib.error.HTTPError as exc:
        body = exc.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"API request returned HTTP {exc.code}: {body}") from exc
    except (urllib.error.URLError, TimeoutError, OSError) as exc:
        raise RuntimeError(f"API request failed: {exc}") from exc


def api_key_command(db: str, args: list[str]) -> None:
    if not args or args[0] == "list":
        show_keys(db); return
    action = args[0].lower()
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
        raise ValueError("Usage: api_key <add|remove|list> <key>")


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
    return ensure_db_layout(db)["secrets"] / name


def ensure_secret_file(path: pathlib.Path) -> bytes:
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


def run_cleanup(db: str, cfg: dict[str, dict[str, str]], write_log=None) -> int:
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
                emit_webhook_event(db, "backup.deleted", data={"name": archive_base(p), "automatic_retention": True})
    if write_log: write_log(f"[BCKUP_DEL] Retention cleanup completed; removed {removed} backup(s).")
    return removed


def create_backup(db: str, name: str | None = None, force: bool = False, automated: bool = False,
                  logger=None) -> pathlib.Path:
    d = ensure_db_layout(db)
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
                if rel.endswith("/secrets/backup_encryption.key") or rel.endswith("/secrets/backup_manifest.key"):
                    return None
                if rel.endswith(".pid") or rel.endswith(".log"):
                    return None
                return info
            tar.add(d["base"], arcname=db, filter=archive_filter)
        if encrypt:
            password_file = key_file(db, "backup_encryption.key")
            ensure_secret_file(password_file)
            enc_tmp = tmp_tar.with_suffix(tmp_tar.suffix + ".enc")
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


_create_backup_core = create_backup

def create_backup(db: str, name: str | None = None, force: bool = False, automated: bool = False,
                  logger=None) -> pathlib.Path:
    try:
        result = _create_backup_core(db, name=name, force=force, automated=automated, logger=logger)
    except Exception as exc:
        emit_webhook_event(db, "backup.failed", data={"name": name or "", "error": str(exc)})
        raise
    emit_webhook_event(db, "backup.created", data={"name": archive_base(result), "path": str(result)})
    return result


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
    if cfg_value(cfg, "verify_integrity", "false").lower() == "true" or checksum.exists():
        if not checksum.exists(): raise RuntimeError("Integrity verification is enabled, but the SHA-256 manifest is missing.")
        expected = checksum.read_text(encoding="utf-8").split()[0]
        if not hmac.compare_digest(digest, expected): raise RuntimeError("Backup integrity check failed (SHA-256 mismatch).")
    if cfg_value(cfg, "sign_manifest", "false").lower() == "true" or signature.exists():
        if not signature.exists(): raise RuntimeError("Backup signature is missing.")
        secret = ensure_secret_file(key_file(db, "backup_manifest.key"))
        expected_sig = hmac.new(secret, digest.encode(), hashlib.sha256).hexdigest()
        if not hmac.compare_digest(signature.read_text().strip(), expected_sig): raise RuntimeError("Backup signature validation failed.")


def decrypt_backup(db: str, path: pathlib.Path, out_path: pathlib.Path) -> pathlib.Path:
    if not path.name.endswith(".enc"):
        shutil.copy2(path, out_path); return out_path
    password_file = key_file(db, "backup_encryption.key")
    if not password_file.exists(): raise RuntimeError("The database backup encryption key is missing; this archive cannot be decrypted.")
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
        if process_alive(db_dir(db) / "api" / kind / "api.pid"): result.append(kind)
    return result


def restore_backup(db: str, name: str, force: bool = False) -> None:
    d = ensure_db_layout(db)
    active_backup_cfg = read_backup_config(db)
    active_backup_store = backup_directory(db, active_backup_cfg)
    active_storage_path = cfg_value(active_backup_cfg, "backup_storage_path", "")
    archive = find_backup(db, name)
    if not force:
        answer = input(f"Warning: Restore backup '{name}' and replace current database '{db}'? (yes/no): ").strip().lower()
        if answer != "yes":
            cprint("Action cancelled.", YELLOW); return False
    verify_backup_file(db, archive)
    active_apis = running_api_types(db)
    schedule_was_active = {}
    schedule_values = {}
    for line in d["schedule_cfg"].read_text(encoding="utf-8", errors="replace").splitlines():
        if "=" in line:
            fn, val = line.split("=", 1)
            status, _, interval = val.partition(":")
            schedule_values[fn.strip()] = (status.strip(), interval.strip())
            schedule_was_active[fn.strip()] = process_alive(d["secrets"] / f"backup_{fn.strip()}.pid")
    persistent_keys = {}
    for secret_name in ("backup_encryption.key", "backup_manifest.key"):
        secret_path = d["secrets"] / secret_name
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
            ensure_db_layout(db)
            # Keep the currently selected secondary-disk destination across restore.
            restored_cfg = read_backup_config(db)
            for section_values in restored_cfg.values():
                if "backup_storage_path" in section_values:
                    section_values["backup_storage_path"] = active_storage_path
            if not any("backup_storage_path" in values for values in restored_cfg.values()):
                restored_cfg.setdefault("General", {})["backup_storage_path"] = active_storage_path
            write_backup_config(d["backup_cfg"], restored_cfg)
            for secret_name, secret_data in persistent_keys.items():
                secret_path = d["secrets"] / secret_name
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
    return True


_restore_backup_core = restore_backup

def restore_backup(db: str, name: str, force: bool = False) -> None:
    try:
        restored = _restore_backup_core(db, name, force)
    except Exception as exc:
        emit_webhook_event(db, "backup.restore_failed", data={"name": name, "error": str(exc)})
        raise
    if restored is not False:
        emit_webhook_event(db, "backup.restored", data={"name": name})


def delete_backup(db: str, name: str) -> None:
    path = find_backup(db, name)
    path.unlink()
    for suffix in (".sha256", ".sig"):
        with contextlib.suppress(FileNotFoundError): path.with_name(path.name + suffix).unlink()
    cprint(f"Backup '{name}' deleted successfully.")


_delete_backup_core = delete_backup

def delete_backup(db: str, name: str) -> None:
    _delete_backup_core(db, name)
    emit_webhook_event(db, "backup.deleted", data={"name": name})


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
    d = ensure_db_layout(db)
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
        "printf '\\033[1m        CUSTOM DB MANAGER CLI - Version 1.0.2   \\033[0m\\n'; "
        "printf '\\033[0;36m==================================================\\033[0m\\n'; "
        "printf \" Type 'help' for commands or 'exit' to quit.\\n\\n\"; "
        "printf ' Backup monitor for database: %s\\n' " + quoted_db + "; "
        "printf ' Closing this window also closes only the log viewer.\\n\\n'; "
        "tail -n 20 -F " + quoted_log
    )
    viewer_pid = dirs(db)["secrets"] / f"backup_{func}_viewer.pid"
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
    d = ensure_db_layout(db)
    secs = parse_interval(interval)
    pid_file = d["secrets"] / f"backup_{func}.pid"
    if process_alive(pid_file):
        cprint(f"Backup function '{func}' is already active (PID {pid_value(pid_file)}).", YELLOW)
        return
    log_path = d["secrets"] / f"backup_{func}.log"
    log_path.parent.mkdir(parents=True, exist_ok=True)
    log_handle = log_path.open("ab", buffering=0)
    token = uuid.uuid4().hex
    cmd = ["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--worker", db, func, str(secs)]
    # Always use a dedicated session/process group. This makes termination
    # deterministic even when background_daemon is false in older configs.
    proc = subprocess.Popen(cmd, stdin=subprocess.DEVNULL, stdout=log_handle, stderr=log_handle,
                            start_new_session=True, cwd=pathlib.Path.cwd(), close_fds=True,
                            env=process_env(token))
    log_handle.close()
    time.sleep(0.25)
    if proc.poll() is not None:
        raise RuntimeError(f"Backup worker failed to start. Check {log_path}.")
    write_managed_pid(pid_file, proc, token, f"backup-worker:{db}:{func}")
    cprint(f"Backup function '{func}' scheduled successfully with interval {interval} (PID: {proc.pid}).")
    open_log_terminal(db, func, log_path)


def backup_schedule(db: str, args: list[str]) -> None:
    d = ensure_db_layout(db)
    if not args:
        print(f"{CYAN}{BOLD}Backup Schedule Functions ({db}):{RESET}")
        for line in d["schedule_cfg"].read_text(encoding="utf-8").splitlines():
            if not line.strip() or "=" not in line: continue
            name, val = line.split("=", 1)
            status, _, interval = val.partition(":")
            pid = d["secrets"] / f"backup_{name}.pid"
            proc = str(pid_value(pid)) if process_alive(pid) else "Stopped"
            viewer = d["secrets"] / f"backup_{name}_viewer.pid"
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
    atomic_write_text(d["schedule_cfg"], "".join(f"{k}={v}\n" for k, v in entries.items()), 0o600)
    pid_file = d["secrets"] / f"backup_{func}.pid"
    if status == "true":
        stop_backup_worker(db, func)
        start_worker(db, func, interval)
    else:
        # Disable means stop both the hidden worker and its visible log CLI.
        stop_backup_worker(db, func)
        cprint(f"Backup function '{func}' disabled successfully; its worker and log CLI were closed.")


def worker_log(message: str) -> None:
    print(f"{GREEN}{message}{RESET}", flush=True)


def worker_enabled(db: str, func: str) -> bool:
    path = dirs(db)["secrets"] / "backup_schedule.cfg"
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
    ensure_db_layout(db)
    worker_pid_file = dirs(db)["secrets"] / f"backup_{func}.pid"
    viewer_pid_file = dirs(db)["secrets"] / f"backup_{func}_viewer.pid"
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
            next_run = time.monotonic() + interval
    finally:
        stop_pid_file(viewer_pid_file)
        remove_managed_pid(worker_pid_file, os.environ.get("DBM_PROCESS_TOKEN"))
        for sig, handler in previous_handlers.items():
            with contextlib.suppress(Exception): signal.signal(sig, handler)


def db_create(args: list[str]) -> None:
    if not args: raise ValueError("Usage: create_database <name>")
    for name in args:
        valid_name(name, "database name")
        target = db_dir(name)
        if target.exists():
            cprint(f"Error: Database '{name}' already exists.", RED); continue
        ensure_db_layout(name)
        cprint(f"Database '{name}' created successfully.")


def db_drop(args: list[str]) -> None:
    if not args: raise ValueError("Usage: drop_database <name>")
    for name in args:
        target = db_dir(name)
        if not target.exists(): cprint(f"Error: Database '{name}' does not exist.", RED); continue
        for kind in ("public", "secret"):
            stop_pid_file(target / "api" / kind / "api.pid")
        for func in ("backup", "backup_delete"):
            stop_backup_worker(name, func)
        emit_webhook_event(name, "database.dropped", data={"database": name}, synchronous=True)
        shutil.rmtree(target)
        cprint(f"Database '{name}' dropped successfully.")


def db_rename(args: list[str]) -> None:
    if len(args) != 2: raise ValueError("Usage: rename_database <name> <newname>")
    old, new = args
    src, dst = db_dir(old), db_dir(new)
    if not src.exists(): raise FileNotFoundError(f"Database '{old}' does not exist.")
    if dst.exists(): raise FileExistsError(f"Database '{new}' already exists.")
    active_apis = running_api_types(old)
    active_workers = {}
    schedule_values = {}
    schedule_file = src / "secrets" / "backup_schedule.cfg"
    if schedule_file.exists():
        for line in schedule_file.read_text(encoding="utf-8", errors="replace").splitlines():
            if "=" in line:
                fn, value = line.split("=", 1)
                status, _, interval = value.partition(":")
                schedule_values[fn.strip()] = (status.strip(), interval.strip())
                active_workers[fn.strip()] = process_alive(src / "secrets" / f"backup_{fn.strip()}.pid")
    for kind in ("public", "secret"): stop_pid_file(src / "api" / kind / "api.pid")
    for func in ("backup", "backup_delete"): stop_backup_worker(old, func)
    src.rename(dst)
    meta = dst / f"{old}.db"
    if meta.exists():
        data = json.loads(meta.read_text(encoding="utf-8")); data["database"] = new
        atomic_write_text(dst / f"{new}.db", json.dumps(data, indent=2) + "\n", 0o600)
        meta.unlink()
    emit_webhook_event(new, "database.renamed", data={"old_name": old, "new_name": new}, synchronous=True)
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
                pf = base / "secrets" / f"backup_{func}.pid"
                if pf.exists():
                    if process_alive(pf):
                        found = True; print(f"  - Backup Process: Function: {func}, Database: {name} -> Running, PID: {pid_value(pf)}")
                    else: remove_managed_pid(pf)
                viewer = base / "secrets" / f"backup_{func}_viewer.pid"
                if viewer.exists():
                    if process_alive(viewer):
                        found = True; print(f"  - Backup Log CLI: Function: {func}, Database: {name} -> Open, PID: {pid_value(viewer)}")
                    else: remove_managed_pid(viewer)
    if not found: print("  (No active managed processes found)")


def system_terminate(force: bool) -> None:
    if not force:
        answer = input("Warning: terminate all managed processes and remove 'db_manage'. Proceed? (yes/no): ").strip().lower()
        if answer != "yes": cprint("Action cancelled.", YELLOW); return
    if DB_ROOT.exists():
        for base in [p for p in DB_ROOT.iterdir() if p.is_dir()]:
            for kind in ("public", "secret"): stop_pid_file(base / "api" / kind / "api.pid")
            for func in ("backup", "backup_delete"): stop_backup_worker(base.name, func)
    shutil.rmtree(ROOT, ignore_errors=True)
    (ROOT / "database").mkdir(parents=True, exist_ok=True)
    (ROOT / "runtime").mkdir(parents=True, exist_ok=True)
    cprint("System terminated successfully. Managed processes were stopped and db_manage was restored.")
    show_cli_banner()


def table_show(db: str, args: list[str], json_output: bool = False) -> None:
    d = ensure_db_layout(db)
    if args:
        table = valid_name(args[0], "table name")
        cols, records, _ = read_table(db, table)
        if json_output:
            print(json.dumps({"table": table, "columns": cols,
                              "records": [dict(zip(cols, row)) for row in records],
                              "total": len(records)}, ensure_ascii=False))
            return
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
            print(rowfmt([""] * n))
        print("└" + "┴".join("─" * (w + 2) for w in widths) + "┘")
        return
    tables = sorted(p.name for p in d["tables"].iterdir() if p.is_dir())
    if json_output:
        print(json.dumps({"database": db, "tables": tables}, ensure_ascii=False))
        return
    if not tables:
        cprint(f"Error: No tables exist in database '{db}'.", RED); return
    width = max(15, len("TABLES"), *(len(x) for x in tables))
    print(f"{CYAN}{BOLD}Tables in database '{db}':{RESET}")
    print("┌" + "─" * (width + 2) + "┐")
    print("│ " + f"{'TABLES':<{width}}" + " │")
    print("├" + "─" * (width + 2) + "┤")
    for name in tables: print("│ " + f"{name:<{width}}" + " │")
    print("└" + "─" * (width + 2) + "┘")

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


def table_insert(db: str, args: list[str]) -> None:
    if len(args) < 2:
        raise ValueError('Usage: insert_into <table> <column> "<value with spaces>" [<column> "<value>"]')
    table = valid_name(args[0], "table name")
    d = ensure_db_layout(db)
    folder = d["tables"] / table
    if not folder.is_dir(): raise FileNotFoundError(f"Table '{table}' does not exist.")
    with table_lock(folder):
        cols, _, _ = _read_table_unlocked(folder)
        mapping = parse_insert_mapping(cols, args[1:])
        row = _append_mapping_unlocked(folder, cols, mapping)
    values_desc = ", ".join(f"{cols[i]}='{row[i]}'" for i in mapping)
    cprint(f"Table '{table}': appended record ID {row[0]} ({values_desc}).")

def table_paths(db: str, table: str) -> tuple[pathlib.Path, pathlib.Path, pathlib.Path]:
    d = ensure_db_layout(db)
    table = valid_name(table, "table name")
    folder = d["tables"] / table
    return folder, folder / "columns", folder / "tables"


def _storage_paths(folder: pathlib.Path) -> tuple[pathlib.Path, pathlib.Path, pathlib.Path]:
    storage = folder / ".storage"
    return storage, storage / "manifest.json", storage / "generations"


def _read_columns_unlocked(folder: pathlib.Path) -> list[str]:
    path = folder / "columns"
    cols = [x.strip() for x in path.read_text(encoding="utf-8", errors="replace").splitlines() if x.strip()] if path.exists() else ["id"]
    return cols or ["id"]


def _legacy_rows_unlocked(folder: pathlib.Path, cols: list[str]) -> list[list[str]]:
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


def _read_manifest_unlocked(folder: pathlib.Path) -> dict[str, Any] | None:
    _, manifest_path, _ = _storage_paths(folder)
    if not manifest_path.is_file(): return None
    try:
        data = json.loads(manifest_path.read_text(encoding="utf-8"))
        if data.get("version") != STORAGE_VERSION or not isinstance(data.get("shards"), dict):
            raise ValueError("Unsupported table storage manifest.")
        return data
    except Exception as exc:
        raise RuntimeError(f"Table storage manifest is corrupt: {manifest_path}: {exc}") from exc


def _load_shard_rows_unlocked(folder: pathlib.Path, manifest: dict[str, Any], cols: list[str]) -> list[list[str]]:
    storage, _, generations = _storage_paths(folder)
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


def _index_enabled_unlocked(folder: pathlib.Path) -> bool:
    marker = folder / ".index_enabled"
    if not marker.exists():
        atomic_write_text(marker, "true\n", 0o600)
        return True
    return marker.read_text(encoding="utf-8", errors="replace").strip().lower() != "false"


def _build_index(cols: list[str], rows: list[list[str]]) -> dict[str, dict[str, list[int]]]:
    index: dict[str, dict[str, list[int]]] = {col: {} for col in cols}
    for row in rows:
        if not row: continue
        try: rid = int(row[0])
        except (ValueError, TypeError): continue
        for i, col in enumerate(cols):
            value = row[i] if i < len(row) else ""
            index[col].setdefault(value, []).append(rid)
    return index


def _commit_rows_unlocked(folder: pathlib.Path, cols: list[str], rows: list[list[str]]) -> None:
    """Write a complete new generation, then atomically publish its manifest.

    Readers see either the previous generation or the complete new generation;
    an interrupted write leaves only an ignored temporary generation behind.
    """
    storage, manifest_path, generations = _storage_paths(folder)
    generations.mkdir(parents=True, exist_ok=True)
    previous = _read_manifest_unlocked(folder)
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
            atomic_write_text(generation_dir / filename, content, 0o600)
            shard_map[str(block)] = filename
        index_name = None
        if _index_enabled_unlocked(folder):
            index_name = "index.json"
            atomic_write_json(generation_dir / index_name, _build_index(cols, rows), 0o600)
        manifest = {"version": STORAGE_VERSION, "generation": generation, "shards": shard_map,
                    "columns": list(cols), "index": index_name, "record_count": len(rows),
                    "max_id": max_id, "shard_size": SHARD_SIZE}
        atomic_write_json(manifest_path, manifest, 0o600)
        next_id_file = folder / ".next_id"
        try: next_id = int(next_id_file.read_text().strip())
        except (OSError, ValueError): next_id = max_id + 1
        atomic_write_text(next_id_file, f"{max(next_id, max_id + 1)}\n", 0o600)
        # The manifest is committed. Old generations are now safe to remove.
        for old_dir in generations.iterdir():
            if old_dir.is_dir() and old_dir.name != generation:
                shutil.rmtree(old_dir, ignore_errors=True)
    except Exception:
        shutil.rmtree(generation_dir, ignore_errors=True)
        raise


def _ensure_storage_unlocked(folder: pathlib.Path, cols: list[str]) -> dict[str, Any]:
    manifest = _read_manifest_unlocked(folder)
    if manifest is not None:
        return manifest
    storage, _, generations = _storage_paths(folder)
    storage.mkdir(parents=True, exist_ok=True)
    generations.mkdir(parents=True, exist_ok=True)
    rows = _legacy_rows_unlocked(folder, cols)
    _commit_rows_unlocked(folder, cols, rows)
    manifest = _read_manifest_unlocked(folder)
    if manifest is None: raise RuntimeError("Could not initialize table storage.")
    return manifest


def _read_table_unlocked(folder: pathlib.Path) -> tuple[list[str], list[list[str]], pathlib.Path]:
    if not folder.is_dir(): raise FileNotFoundError(f"Table directory does not exist: {folder}")
    manifest = _read_manifest_unlocked(folder)
    if manifest is not None and isinstance(manifest.get("columns"), list) and manifest["columns"]:
        cols = [str(c) for c in manifest["columns"]]
    else:
        cols = _read_columns_unlocked(folder)
    manifest = _ensure_storage_unlocked(folder, cols)
    # The manifest is authoritative, so an interrupted schema update cannot
    # expose new columns with an old shard generation (or vice versa).
    cols = [str(c) for c in manifest.get("columns", cols)]
    rows = _load_shard_rows_unlocked(folder, manifest, cols)
    return cols, rows, folder / "tables"


def _append_mapping_unlocked(folder: pathlib.Path, cols: list[str], mapping: dict[int, str]) -> list[str]:
    _, rows, _ = _read_table_unlocked(folder)
    next_id_file = folder / ".next_id"
    try: next_id = int(next_id_file.read_text(encoding="utf-8").strip())
    except (OSError, ValueError): next_id = max((int(r[0]) for r in rows if r and r[0].isdigit()), default=0) + 1
    next_id = max(next_id, max((int(r[0]) for r in rows if r and r[0].isdigit()), default=0) + 1)
    row = [""] * len(cols)
    if cols and cols[0] == "id": row[0] = str(next_id)
    for idx, value in mapping.items():
        if idx < 0 or idx >= len(cols): raise ValueError("Invalid column index for insert.")
        if idx == 0 and cols[0] == "id": raise ValueError("The primary id column is generated automatically.")
        row[idx] = clean_cell_value(value)
    # Append-only semantics: never search for or overwrite an empty row slot.
    rows.append(row)
    atomic_write_text(next_id_file, f"{next_id + 1}\n", 0o600)
    _commit_rows_unlocked(folder, cols, rows)
    return row


def append_record(db: str, table: str, mapping: dict[str, Any]) -> list[str]:
    folder, columns_file, _ = table_paths(db, table)
    if not folder.is_dir(): raise FileNotFoundError(f"Table '{table}' does not exist.")
    with table_lock(folder):
        cols, _, _ = _read_table_unlocked(folder)
        col_mapping: dict[int, str] = {}
        for col, value in mapping.items():
            if col not in cols: raise ValueError(f"Column '{col}' does not exist in table '{table}'.")
            idx = cols.index(col)
            if col == "id": raise ValueError("The primary id column is generated automatically.")
            col_mapping[idx] = clean_cell_value(value)
        if not col_mapping: raise ValueError("No valid column values were provided.")
        return _append_mapping_unlocked(folder, cols, col_mapping)


def api_append_record(db: str, table: str, values: Any) -> list[str]:
    """Append an API record under one cross-thread/process critical section.

    The schema read, mapping validation, ID allocation, shard generation and
    manifest publication happen while the same table lock is held. The storage
    generation and manifest are written atomically by _commit_rows_unlocked().
    """
    folder, _, _ = table_paths(db, table)
    if not folder.is_dir():
        raise FileNotFoundError(f"Table '{table}' does not exist.")
    with table_lock(folder):
        cols, _, _ = _read_table_unlocked(folder)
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
        return _append_mapping_unlocked(folder, cols, col_mapping)


def api_delete_record(db: str, table: str, target: str) -> int:
    """Delete matching API record(s) with flock + atomic manifest publication."""
    folder, _, _ = table_paths(db, table)
    if not folder.is_dir():
        raise FileNotFoundError(f"Table '{table}' does not exist.")
    with table_lock(folder):
        cols, rows, _ = _read_table_unlocked(folder)
        remaining = [row for row in rows
                     if json.dumps(row, ensure_ascii=False) != target and " ".join(row) != target]
        removed = len(rows) - len(remaining)
        if removed:
            _commit_rows_unlocked(folder, cols, remaining)
        return removed


def read_table(db: str, table: str) -> tuple[list[str], list[list[str]], pathlib.Path]:
    """Read a consistent table snapshot; JSONL cells preserve embedded spaces."""
    folder, _, _ = table_paths(db, table)
    if not folder.is_dir():
        raise FileNotFoundError(f"Table '{table}' does not exist in database '{db}'.")
    with table_lock(folder):
        cols, rows, data_file = _read_table_unlocked(folder)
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


def import_database(db: str, source: str, dry_run: bool = False) -> None:
    source_path = pathlib.Path(source).expanduser()
    if not source_path.exists():
        raise FileNotFoundError(f"Import path does not exist: {source_path}")
    if source_path.is_dir():
        datasets = _load_import_directory(source_path)
    else:
        datasets = _load_import_file(source_path)
    datasets = _merge_import_datasets(datasets)
    plan = []
    total_rows = 0
    for dataset in datasets:
        table_name = valid_name(dataset["name"], "import table name")
        table_dir = dirs(db)["tables"] / table_name
        is_new = not table_dir.is_dir()
        if is_new:
            existing_columns = ["id"]
        else:
            existing_columns, _, _ = read_table(db, table_name)
        incoming_columns = list(dataset["columns"])
        if "id" not in incoming_columns:
            incoming_columns.insert(0, "id")
        for column in incoming_columns:
            valid_name(column, "import column name")
        new_columns = [column for column in incoming_columns if column not in existing_columns]
        for record in dataset["records"]:
            for key, value in record.items():
                valid_name(key, "import column name")
                clean_cell_value(_portable_value(value))
        count = len(dataset["records"])
        total_rows += count
        plan.append({"table": table_name, "new_table": is_new, "new_columns": new_columns,
                     "existing_columns": existing_columns, "row_count": count})
    if dry_run:
        result = {"status": "valid", "dry_run": True, "database": db,
                  "source": str(source_path), "table_count": len(plan),
                  "row_count": total_rows,
                  "tables": [{"table": item["table"], "new_table": item["new_table"],
                              "new_columns": item["new_columns"], "row_count": item["row_count"]}
                             for item in plan]}
        print(json.dumps(result, ensure_ascii=False, indent=2))
        return
    table_count = 0
    record_count = 0
    regenerated_tables: list[str] = []
    cprint(f"[IMPORT] Source interpreted successfully: {source_path}", CYAN)
    for dataset in datasets:
        name = dataset["name"]
        d = ensure_db_layout(db)
        folder = d["tables"] / name
        is_new = not folder.is_dir()
        if is_new:
            table_create(db, [name])
        imported_columns = list(dataset["columns"])
        if "id" not in imported_columns:
            imported_columns.insert(0, "id")
        with edit_table(db, name) as (columns, rows, _):
            for column in imported_columns:
                if column == "id":
                    continue
                valid_name(column, "import column name")
                if column not in columns:
                    columns.append(column)
                    for existing in rows:
                        existing.append("")

            next_id = max((int(row[0]) for row in rows if row and row[0].isdigit()), default=0) + 1
            source_ids = [str(item.get("id", "")) for item in dataset["records"]]
            preserve_ids = bool(is_new and source_ids and all(value.isdigit() and int(value) > 0 for value in source_ids)
                                and len(set(source_ids)) == len(source_ids))
            if not preserve_ids and dataset["records"]:
                regenerated_tables.append(name)
            next_auto_id = next_id
            for record in dataset["records"]:
                row = [""] * len(columns)
                if preserve_ids:
                    row[0] = str(int(record["id"]))
                else:
                    row[0] = str(next_auto_id)
                    next_auto_id += 1
                for column, value in record.items():
                    if column == "id":
                        continue
                    if column not in columns:
                        raise ValueError(f"Column '{column}' could not be added to table '{name}'.")
                    row[columns.index(column)] = clean_cell_value(_portable_value(value))
                rows.append(row)
            inserted = len(dataset["records"])
        table_count += 1
        record_count += inserted
        cprint(f"[IMPORT] Table '{name}': {inserted:,} record(s) inserted successfully.")
    cprint(f"[IMPORT] SUCCESS: {record_count:,} record(s) imported into {table_count} table(s) in database '{db}'.")
    cprint("[IMPORT] Existing destination records were preserved; imported rows were appended.", YELLOW)
    if regenerated_tables:
        cprint("[IMPORT] Destination IDs were generated for tables: " + ", ".join(regenerated_tables), YELLOW)


def _choose_export_directory(db: str) -> pathlib.Path:
    local = dirs(db)["base"] / "exports"
    shared = ROOT / "exports"
    print(f"{CYAN}Choose an export destination:{RESET}")
    print(f"  1. Database folder: {local}")
    print(f"  2. Shared exports folder: {shared}")
    print("  3. Custom directory")
    choice = prompt_value("Destination (1/2/3)", "1")
    if choice == "1":
        target = local
    elif choice == "2":
        target = shared
    elif choice == "3":
        custom = prompt_value("Enter destination directory")
        if not custom:
            raise ValueError("A custom export directory is required.")
        target = pathlib.Path(custom).expanduser()
    else:
        raise ValueError("Choose 1, 2, or 3 for the export destination.")
    target.mkdir(parents=True, exist_ok=True)
    if not target.is_dir():
        raise ValueError(f"Export destination is not a directory: {target}")
    return target.resolve()


def _database_export_payload(db: str) -> dict[str, Any]:
    d = ensure_db_layout(db)
    tables = []
    for folder in sorted((p for p in d["tables"].iterdir() if p.is_dir()), key=lambda p: p.name.casefold()):
        columns, rows, _ = read_table(db, folder.name)
        records = [{column: (row[index] if index < len(row) else "")
                    for index, column in enumerate(columns)} for row in rows]
        tables.append({"name": folder.name, "columns": columns, "records": records})
    return {
        "format": INTERCHANGE_FORMAT,
        "format_version": INTERCHANGE_VERSION,
        "exporter": "Custom DB Manager",
        "exporter_version": "1.0.2",
        "database": db,
        "exported_at": dt.datetime.now(dt.timezone.utc).isoformat(),
        "encoding": "UTF-8",
        "value_type": "string",
        "tables": tables,
    }


def _export_json(db: str, destination: pathlib.Path, force: bool) -> pathlib.Path | None:
    target = destination / f"{db}.json"
    if target.exists() and not force:
        answer = input(f"Export file '{target}' already exists. Replace it? (yes/no): ").strip().lower()
        if answer != "yes":
            cprint("Export cancelled.", YELLOW)
            return target
    atomic_write_json(target, _database_export_payload(db), 0o600)
    return target


def _export_csv_package(db: str, destination: pathlib.Path, force: bool) -> pathlib.Path | None:
    target = destination / db
    if target.exists() and not force:
        answer = input(f"CSV export folder '{target}' already exists. Replace it? (yes/no): ").strip().lower()
        if answer != "yes":
            cprint("Export cancelled.", YELLOW)
            return None
    if target.exists() and not target.is_dir():
        raise ValueError(f"CSV export target exists and is not a directory: {target}")
    stage = pathlib.Path(tempfile.mkdtemp(prefix=f".{db}.export-", dir=str(destination)))
    previous = None
    try:
        table_dir = stage / "tables"
        table_dir.mkdir(mode=0o700)
        entries = []
        d = ensure_db_layout(db)
        table_folders = sorted((p for p in d["tables"].iterdir() if p.is_dir()), key=lambda p: p.name.casefold())
        for index, folder in enumerate(table_folders, 1):
            columns, rows, _ = read_table(db, folder.name)
            filename = f"table_{index:04d}.csv"
            csv_path = table_dir / filename
            with csv_path.open("w", encoding="utf-8", newline="") as stream:
                writer = csv.writer(stream, dialect="excel", lineterminator="\n")
                writer.writerow(columns)
                for row in rows:
                    writer.writerow([row[i] if i < len(row) else "" for i in range(len(columns))])
            os.chmod(csv_path, 0o600)
            entries.append({"name": folder.name, "file": f"tables/{filename}", "columns": columns,
                            "record_count": len(rows)})
        manifest = {"format": "custom-db-manager-csv-package", "format_version": INTERCHANGE_VERSION,
                    "database": db, "exporter": "Custom DB Manager", "exporter_version": "1.0.2",
                    "encoding": "UTF-8", "tables": entries}
        atomic_write_json(stage / "manifest.json", manifest, 0o600)
        if target.exists():
            previous = destination / f".{db}.previous-{uuid.uuid4().hex}"
            target.rename(previous)
        try:
            stage.rename(target)
        except Exception:
            if previous and previous.exists():
                previous.rename(target)
                previous = None
            raise
        if previous and previous.exists():
            shutil.rmtree(previous)
        return target
    finally:
        if stage.exists():
            shutil.rmtree(stage, ignore_errors=True)


def export_database(db: str, args: list[str]) -> None:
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


def write_table(columns: list[str], rows: list[list[str]], data_file: pathlib.Path) -> None:
    folder = data_file.parent
    with table_lock(folder):
        if not columns: columns = ["id"]
        atomic_write_text(folder / "columns", "".join(c + "\n" for c in columns), 0o600)
        _ensure_storage_unlocked(folder, columns)
        _commit_rows_unlocked(folder, columns, rows)


@contextlib.contextmanager
def edit_table(db: str, table: str):
    folder, _, data_file = table_paths(db, table)
    if not folder.is_dir(): raise FileNotFoundError(f"Table '{table}' does not exist in database '{db}'.")
    with table_lock(folder):
        cols, rows, _ = _read_table_unlocked(folder)
        yield cols, rows, data_file
        atomic_write_text(folder / "columns", "".join(c + "\n" for c in cols), 0o600)
        _commit_rows_unlocked(folder, cols, rows)


def replace_table_rows(db: str, table: str, cols: list[str], rows: list[list[str]]) -> None:
    folder, _, _ = table_paths(db, table)
    with table_lock(folder):
        _ensure_storage_unlocked(folder, cols)
        _commit_rows_unlocked(folder, cols, rows)


def search_rows(db: str, table: str, column: str, value: str,
                cols: list[str] | None = None, rows: list[list[str]] | None = None) -> list[list[str]]:
    folder, _, _ = table_paths(db, table)
    with table_lock(folder):
        current_cols, current_rows, _ = _read_table_unlocked(folder)
        # Always search the same locked snapshot as the index manifest; callers
        # cannot pass a stale row snapshot from before a concurrent update.
        if column not in current_cols: raise ValueError(f"Column '{column}' does not exist in table '{table}'.")
        manifest = _read_manifest_unlocked(folder) or {}
        index_name = manifest.get("index")
        if index_name:
            generation_dir = _storage_paths(folder)[2] / str(manifest["generation"])
            index_path = generation_dir / index_name
            try:
                index = json.loads(index_path.read_text(encoding="utf-8"))
                ids = set(index.get(column, {}).get(value, []))
                return [row for row in current_rows if row and int(row[0]) in ids]
            except (OSError, ValueError, TypeError, json.JSONDecodeError):
                pass
        idx = current_cols.index(column)
        return [row for row in current_rows if idx < len(row) and row[idx] == value]


def search_table(db: str, args: list[str]) -> None:
    json_output = "--json" in args
    args = [item for item in args if item != "--json"]
    if len(args) < 3: raise ValueError('Usage: search <table> <column> "<value with spaces>" [--json]')
    table, column = args[0], args[1]
    value = " ".join(args[2:])
    cols, rows = read_table(db, table)[:2]
    matches = search_rows(db, table, column, value, cols, rows)
    records = [dict(zip(cols, row)) for row in matches]
    if json_output:
        print(json.dumps({"table": table, "column": column, "value": value,
                          "total": len(records), "records": records}, ensure_ascii=False))
        return
    print(f"{CYAN}{BOLD}Search results: {table}.{column} = '{value}'{RESET}")
    if not matches:
        print("  (No matching records)")
        return
    for row in records:
        print("  " + json.dumps(row, ensure_ascii=False))


def index_command(db: str, args: list[str]) -> None:
    if len(args) != 2: raise ValueError("Usage: index <table> <on|off|rebuild|status>")
    table, action = args[0], args[1].lower()
    folder, _, _ = table_paths(db, table)
    if not folder.is_dir(): raise FileNotFoundError(f"Table '{table}' does not exist.")
    with table_lock(folder):
        cols, rows, _ = _read_table_unlocked(folder)
        marker = folder / ".index_enabled"
        if action == "status":
            enabled = _index_enabled_unlocked(folder)
            manifest = _read_manifest_unlocked(folder) or {}
            print(f"Index for '{table}': {'enabled' if enabled and manifest.get('index') else 'disabled'}")
            return
        if action not in ("on", "off", "rebuild"):
            raise ValueError("Index action must be on, off, rebuild or status.")
        atomic_write_text(marker, ("false" if action == "off" else "true") + "\n", 0o600)
        _commit_rows_unlocked(folder, cols, rows)
        cprint(f"Index for table '{table}' is now {'disabled' if action == 'off' else 'enabled and rebuilt'}.")

def list_databases() -> None:
    items = sorted(p.name for p in DB_ROOT.iterdir() if p.is_dir() and (p / f"{p.name}.db").is_file()) if DB_ROOT.exists() else []
    if not items:
        cprint("Error: No databases exist.", RED)
        return
    print(f"{CYAN}{BOLD}Available databases:{RESET}")
    for name in items:
        print(f"  - {GREEN}{name}{RESET}")


def database_describe(db: str, metadata_only: bool = False) -> None:
    db = valid_name(db, "database name")
    if not (db_dir(db) / f"{db}.db").is_file():
        raise FileNotFoundError(f"Database '{db}' does not exist.")
    d = ensure_db_layout(db)
    meta = d["base"] / f"{db}.db"
    print(f"{CYAN}{BOLD}Database Structure for '{db}':{RESET}")
    if meta.exists():
        try:
            print(json.dumps(json.loads(meta.read_text(encoding="utf-8")), indent=2, ensure_ascii=False))
        except Exception:
            print(meta.read_text(encoding="utf-8", errors="replace"))
    if metadata_only:
        return
    for folder in sorted(p for p in d["tables"].iterdir() if p.is_dir()):
        cols, rows, _ = read_table(db, folder.name)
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


def table_create(db: str, names: list[str]) -> None:
    if not names:
        raise ValueError("Usage: create_table <name>")
    d = ensure_db_layout(db)
    with file_lock(d["base"] / ".schema.lock"):
        for name in names:
            folder = d["tables"] / valid_name(name, "table name")
            if folder.exists():
                cprint(f"Error: Table '{name}' already exists.", RED)
                continue
            folder.mkdir(parents=True)
            atomic_write_text(folder / "columns", "id\n", 0o600)
            (folder / "tables").touch()
            atomic_write_text(folder / ".index_enabled", "true\n", 0o600)
            atomic_write_text(folder / ".next_id", "1\n", 0o600)
            cprint(f"Table '{name}' created successfully.")


def table_drop(db: str, names: list[str]) -> None:
    if not names:
        raise ValueError("Usage: drop_table <name>")
    d = ensure_db_layout(db)
    with file_lock(d["base"] / ".schema.lock"):
        for name in names:
            folder = d["tables"] / valid_name(name, "table name")
            if not folder.is_dir():
                cprint(f"Error: Table '{name}' does not exist.", RED)
                continue
            with table_lock(folder):
                shutil.rmtree(folder)
            cprint(f"Table '{name}' dropped successfully.")


def table_rename(db: str, args: list[str]) -> None:
    if len(args) != 2:
        raise ValueError("Usage: rename_table <name> <newname>")
    old, new = args
    d = ensure_db_layout(db)
    src = d["tables"] / valid_name(old, "table name")
    dst = d["tables"] / valid_name(new, "table name")
    with file_lock(d["base"] / ".schema.lock"):
        if not src.is_dir(): raise FileNotFoundError(f"Table '{old}' does not exist.")
        if dst.exists(): raise FileExistsError(f"Table '{new}' already exists.")
        with table_lock(src):
            src.rename(dst)
    cprint(f"Table '{old}' renamed to '{new}' successfully.")
def column_create(db: str, args: list[str]) -> None:
    if len(args) < 2: raise ValueError("Usage: create_column <table> <column> [column ...]")
    table, names = args[0], args[1:]
    with edit_table(db, table) as (cols, rows, _):
        for name in names:
            valid_name(name, "column name")
            if name in cols:
                cprint(f"Error: Column '{name}' already exists in table '{table}'.", RED)
                continue
            cols.append(name)
            for row in rows: row.append("")
            cprint(f"Column '{name}' added to table '{table}'.")

def column_drop(db: str, args: list[str]) -> None:
    if len(args) != 2: raise ValueError("Usage: drop_column <table> <column>")
    table, name = args
    with edit_table(db, table) as (cols, rows, _):
        if name not in cols: raise ValueError(f"Column '{name}' does not exist in table '{table}'.")
        if name == "id": raise ValueError("Cannot drop primary id column.")
        index = cols.index(name)
        cols.pop(index)
        for row in rows:
            if index < len(row): row.pop(index)
    cprint(f"Column '{name}' dropped from table '{table}'.")

def column_show(db: str, table: str) -> None:
    cols, _, _ = read_table(db, table)
    width = max(15, max((len(c) for c in cols), default=0), len("COLUMNS"))
    print("┌" + "─" * (width + 2) + "┐")
    print("│ " + f"{'COLUMNS':<{width}}" + " │")
    print("├" + "─" * (width + 2) + "┤")
    for col in cols: print("│ " + f"{col:<{width}}" + " │")
    print("└" + "─" * (width + 2) + "┘")


def column_rename(db: str, args: list[str]) -> None:
    if len(args) != 3: raise ValueError("Usage: rename_column <table> <column> <newcolumn>")
    table, old, new = args
    valid_name(new, "column name")
    with edit_table(db, table) as (cols, rows, _):
        if old not in cols: raise ValueError(f"Column '{old}' does not exist.")
        if new in cols: raise ValueError(f"Column '{new}' already exists.")
        cols[cols.index(old)] = new
    cprint(f"Column '{old}' renamed to '{new}'.")

def select_tables(db: str, names: list[str]) -> None:
    json_output = "--json" in names
    raw = [item for item in names if item != "--json"]
    limit = None
    offset = 0
    tables = []
    for item in raw:
        if item.startswith("--limit="):
            value = item.split("=", 1)[1]
            if not value.isdigit(): raise ValueError("--limit must be a non-negative integer.")
            limit = int(value)
        elif item == "--limit":
            raise ValueError("Use --limit=N.")
        elif item.startswith("--offset="):
            value = item.split("=", 1)[1]
            if not value.isdigit(): raise ValueError("--offset must be a non-negative integer.")
            offset = int(value)
        elif item == "--offset":
            raise ValueError("Use --offset=N.")
        else:
            tables.append(item)
    if not tables: raise ValueError("Usage: select_from <table> [--limit=N] [--offset=N] [--json]")
    if limit is not None and limit > 1000000:
        raise ValueError("--limit cannot exceed 1000000.")
    results = []
    for raw_name in tables:
        name = valid_name(raw_name, "table name")
        cols, rows, _ = read_table(db, name)
        total = len(rows)
        page = rows[offset: offset + limit if limit is not None else None]
        results.append({"table": name, "columns": cols, "total": total,
                        "limit": limit, "offset": offset,
                        "records": [dict(zip(cols, row)) for row in page]})
        if not json_output:
            _print_records_table(name, cols, page)
    if json_output:
        print(json.dumps(results[0] if len(results) == 1 else results, ensure_ascii=False))


def _print_records_table(table: str, cols: list[str], records: list[list[str]]) -> None:
    matrix = [cols] + records
    widths = [max(4, *(len(str(row[i])) for row in matrix)) for i in range(len(cols))]
    def rowfmt(row: list[str]) -> str:
        padded = row + [""] * (len(cols) - len(row))
        return "│ " + " │ ".join(str(padded[i]).ljust(widths[i]) for i in range(len(cols))) + " │"
    print(f"{CYAN}{BOLD}Table: '{table}' ({len(records)} displayed record(s)){RESET}")
    print("┌" + "┬".join("─" * (w + 2) for w in widths) + "┐")
    print(rowfmt(cols))
    print("├" + "┼".join("─" * (w + 2) for w in widths) + "┤")
    if records:
        for idx, row in enumerate(records):
            print(rowfmt(row))
            if idx < len(records) - 1:
                print("├" + "┼".join("─" * (w + 2) for w in widths) + "┤")
    else:
        print(rowfmt([""] * len(cols)))
    print("└" + "┴".join("─" * (w + 2) for w in widths) + "┘")


def update_rows(db: str, args: list[str]) -> None:
    if len(args) != 4: raise ValueError('Usage: update <table> <column> "<value>" "<newvalue>"')
    table, col, old, new = args
    old = clean_cell_value(old)
    new = clean_cell_value(new)
    with edit_table(db, table) as (cols, rows, _):
        if col not in cols: raise ValueError(f"Column '{col}' does not exist.")
        idx = cols.index(col)
        count = 0
        for row in rows:
            if row[idx] == old:
                row[idx] = new
                count += 1
    cprint(f"Updated {count} record(s).")

def delete_rows(db: str, args: list[str]) -> None:
    if len(args) != 1: raise ValueError("Usage: delete_from <table>")
    table = args[0]
    with edit_table(db, table) as (cols, rows, _):
        count = len(rows)
        rows.clear()
    cprint(f"All {count} record(s) deleted from table '{table}'.")

def delete_record_rows(db: str, args: list[str]) -> None:
    if len(args) < 2: raise ValueError("Usage: delete_record <table> <column> <value> OR delete_record <table> <record>")
    table = args[0]
    with edit_table(db, table) as (cols, rows, _):
        if len(args) >= 3 and args[1] in cols:
            col, target = args[1], " ".join(args[2:])
            idx = cols.index(col)
            remaining = [row for row in rows if row[idx] != target]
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
    d = ensure_db_layout(db)
    path = d["api"] / "public" / "permissions.cfg"
    defaults = default_api_permissions()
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


def default_api_permissions() -> dict[str, str]:
    names = (
        "describe", "dump_db", "show_tables", "select_from", "search", "show_columns", "index",
        "insert_into", "update", "delete_from", "delete_record", "create_table", "drop_table",
        "rename_table", "create_column", "drop_column", "rename_column", "import", "export",
        "backup", "backups", "backup_restore", "backup_delete", "backup_schedule", "backup_configs",
        "api_status", "api_setup", "api_edit", "api_start", "api_stop", "api_delete", "api_permissions",
        "api_key", "webhook_list", "webhook_add", "webhook_edit", "webhook_remove", "webhook_status",
        "webhook_test", "webhook_secret", "webhook_config", "system_process"
    )
    return {name: "false" for name in names}


def default_webhook_config() -> dict[str, dict[str, str]]:
    return {"Delivery": {"default_retries": "1", "timeout_seconds": "5", "max_log_entries": "500"}}


def write_webhook_config(path: pathlib.Path, cfg: dict[str, dict[str, str]]) -> None:
    write_backup_config(path, cfg)


def read_webhook_config(db: str) -> dict[str, dict[str, str]]:
    path = dirs(db)["webhook_cfg"]
    cfg = default_webhook_config()
    section = None
    if path.exists():
        for raw in path.read_text(encoding="utf-8", errors="replace").splitlines():
            line = raw.strip()
            if not line or line.startswith("#"):
                continue
            if line.startswith("[") and line.endswith("]"):
                section = line[1:-1]
                cfg.setdefault(section, {})
            elif "=" in line and section:
                key, value = line.split("=", 1)
                cfg.setdefault(section, {})[key.strip()] = value.strip()
    return cfg


def webhook_config(db: str, args: list[str], json_output: bool = False) -> dict[str, Any] | None:
    d = ensure_db_layout(db)
    cfg = read_webhook_config(db)
    flat = {key: value for group in cfg.values() for key, value in group.items()}
    if not args:
        if json_output:
            print(json.dumps(cfg, ensure_ascii=False))
        else:
            print(f"{CYAN}{BOLD}Webhook delivery configuration ({db}){RESET}")
            for section, values in cfg.items():
                print(f"[{section}]")
                for key, value in values.items():
                    print(f"  {key}={value}")
        return cfg
    key = args[0]
    if key not in ("default_retries", "timeout_seconds", "max_log_entries"):
        raise ValueError("Unknown webhook configuration key. Supported: default_retries, timeout_seconds, max_log_entries.")
    if len(args) == 1:
        result = {key: flat.get(key, "")}
        if json_output: print(json.dumps(result))
        else: print(f"{key}={result[key]}")
        return result
    if len(args) != 2:
        raise ValueError("Usage: webhook config [default_retries|timeout_seconds|max_log_entries] [value]")
    value = args[1]
    if key == "default_retries":
        if not value.isdigit() or not 1 <= int(value) <= 3:
            raise ValueError("default_retries must be an integer from 1 to 3.")
    elif key == "timeout_seconds":
        if not value.isdigit() or not 1 <= int(value) <= 60:
            raise ValueError("timeout_seconds must be an integer from 1 to 60.")
    elif key == "max_log_entries":
        if not value.isdigit() or not 10 <= int(value) <= 10000:
            raise ValueError("max_log_entries must be an integer from 10 to 10000.")
    cfg.setdefault("Delivery", {})[key] = value
    write_webhook_config(d["webhook_cfg"], cfg)
    cprint(f"Webhook configuration '{key}' updated to '{value}'.")
    return cfg


def _webhook_files(db: str) -> tuple[pathlib.Path, pathlib.Path]:
    d = ensure_db_layout(db)
    return d["webhooks"], d["webhook_secrets"]


def read_webhooks(db: str) -> list[dict[str, Any]]:
    path, _ = _webhook_files(db)
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        data = {"webhooks": []}
    items = data.get("webhooks", []) if isinstance(data, dict) else []
    return [item for item in items if isinstance(item, dict) and item.get("name")]


def write_webhooks(db: str, items: list[dict[str, Any]]) -> None:
    path, _ = _webhook_files(db)
    atomic_write_json(path, {"webhooks": items}, 0o600)


def read_webhook_secrets(db: str) -> list[dict[str, str]]:
    _, path = _webhook_files(db)
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError):
        data = {"secrets": []}
    items = data.get("secrets", []) if isinstance(data, dict) else []
    return [item for item in items if isinstance(item, dict) and item.get("name") and item.get("value")]


def write_webhook_secrets(db: str, items: list[dict[str, str]]) -> None:
    _, path = _webhook_files(db)
    atomic_write_json(path, {"secrets": items}, 0o600)


def _webhook_name(value: str) -> str:
    if not re.fullmatch(r"[A-Za-z0-9][A-Za-z0-9_.-]{0,63}", value or ""):
        raise ValueError("Webhook names must start with a letter or number and contain only letters, numbers, '.', '_' or '-'.")
    return value


def _webhook_url(value: str) -> str:
    parsed = urllib.parse.urlsplit(value)
    if parsed.scheme not in ("http", "https") or not parsed.hostname or parsed.username or parsed.password:
        raise ValueError("Webhook URL must be an absolute HTTP or HTTPS URL without embedded credentials.")
    if any(ord(ch) < 32 for ch in value):
        raise ValueError("Webhook URL cannot contain control characters.")
    return value


def _parse_webhook_events(value: str | list[str] | None) -> list[str]:
    if value is None or value == "":
        return ["*"]
    values = value if isinstance(value, list) else re.split(r"[,;]", value)
    events = []
    for raw in values:
        item = str(raw).strip()
        if not item:
            continue
        event_name, sep, table_name = item.partition(":")
        if event_name != "*" and not re.fullmatch(r"[a-z][a-z0-9_]*\.(?:[a-z][a-z0-9_]*|\*)", event_name):
            raise ValueError(f"Invalid webhook event filter: {item}")
        if sep:
            if not table_name or table_name == "*":
                raise ValueError("A table filter must name a specific table.")
            valid_name(table_name, "webhook table filter")
        if item not in events:
            events.append(item)
    if not events:
        raise ValueError("At least one webhook event filter is required.")
    return events


def webhook_add(db: str, name: str, url: str, events: str | list[str] | None = None,
                retries: int | None = None, secret_ref: str = "") -> dict[str, Any]:
    name = _webhook_name(name)
    url = _webhook_url(url)
    filters = _parse_webhook_events(events)
    items = read_webhooks(db)
    if any(item.get("name") == name for item in items):
        raise FileExistsError(f"Webhook '{name}' already exists.")
    cfg = read_webhook_config(db)
    default_retries = int(cfg_value(cfg, "default_retries", "1"))
    retries = default_retries if retries is None else retries
    if not 1 <= int(retries) <= 3:
        raise ValueError("Webhook retries must be between 1 and 3.")
    if secret_ref:
        if not any(item["name"] == secret_ref for item in read_webhook_secrets(db)):
            raise ValueError(f"Webhook signing secret '{secret_ref}' does not exist.")
    item = {"name": name, "url": url, "events": filters, "active": True,
            "secret_ref": secret_ref, "retries": int(retries),
            "created_at": dt.datetime.now(dt.timezone.utc).isoformat()}
    items.append(item)
    write_webhooks(db, items)
    cprint(f"Webhook '{name}' registered successfully.")
    return item


def webhook_list(db: str, json_output: bool = False) -> list[dict[str, Any]]:
    items = read_webhooks(db)
    safe = [{"name": item["name"], "url": item.get("url", ""),
             "events": item.get("events", []), "active": bool(item.get("active", True)),
             "secret_ref": item.get("secret_ref", ""), "retries": int(item.get("retries", 1))}
            for item in items]
    if json_output:
        print(json.dumps(safe, ensure_ascii=False))
    else:
        print(f"{CYAN}{BOLD}Webhooks registered in '{db}'{RESET}")
        if not safe:
            print("  (No webhooks registered)")
        for item in safe:
            print(f"  - {item['name']} | {'active' if item['active'] else 'inactive'} | {item['url']}")
            print(f"    events: {', '.join(item['events'])} | retries: {item['retries']} | secret: {item['secret_ref'] or 'none'}")
    return safe


def webhook_remove(db: str, name: str) -> None:
    items = read_webhooks(db)
    kept = [item for item in items if item.get("name") != name]
    if len(kept) == len(items):
        raise FileNotFoundError(f"Webhook '{name}' does not exist.")
    write_webhooks(db, kept)
    cprint(f"Webhook '{name}' removed successfully.")


def webhook_edit(db: str, args: list[str]) -> dict[str, Any]:
    if not args:
        raise ValueError("Usage: webhook_edit <name> [--url=URL] [--events=EVENTS] [--status=active|inactive] [--secret=NAME|none] [--retries=N]")
    name = args[0]
    items = read_webhooks(db)
    item = next((entry for entry in items if entry.get("name") == name), None)
    if item is None:
        raise FileNotFoundError(f"Webhook '{name}' does not exist.")
    updates: dict[str, str] = {}
    index = 1
    while index < len(args):
        token = args[index]
        if token.startswith("--") and "=" in token:
            key, value = token[2:].split("=", 1)
        elif token.startswith("--") and index + 1 < len(args):
            key, value = token[2:], args[index + 1]
            index += 1
        else:
            raise ValueError(f"Invalid webhook_edit option: {token}")
        if key not in ("url", "events", "status", "secret", "retries"):
            raise ValueError(f"Unknown webhook_edit option: --{key}")
        updates[key] = value
        index += 1
    if not updates:
        updates = {
            "url": prompt_value("Webhook URL", item.get("url", "")),
            "events": prompt_value("Events (comma-separated)", ",".join(item.get("events", ["*"]))),
            "status": prompt_value("Status (active/inactive)", "active" if item.get("active", True) else "inactive"),
            "secret": prompt_value("Signing secret name (or none)", item.get("secret_ref", "none") or "none"),
            "retries": prompt_value("Retries (1-3)", str(item.get("retries", 1))),
        }
    if "url" in updates:
        item["url"] = _webhook_url(updates["url"])
    if "events" in updates:
        item["events"] = _parse_webhook_events(updates["events"])
    if "status" in updates:
        status = updates["status"].lower()
        if status not in ("active", "inactive", "true", "false"):
            raise ValueError("Webhook status must be active or inactive.")
        item["active"] = status in ("active", "true")
    if "secret" in updates:
        secret_ref = "" if updates["secret"].lower() in ("none", "off", "false", "") else updates["secret"]
        if secret_ref and not any(entry["name"] == secret_ref for entry in read_webhook_secrets(db)):
            raise ValueError(f"Webhook signing secret '{secret_ref}' does not exist.")
        item["secret_ref"] = secret_ref
    if "retries" in updates:
        if not updates["retries"].isdigit() or not 1 <= int(updates["retries"]) <= 3:
            raise ValueError("Webhook retries must be between 1 and 3.")
        item["retries"] = int(updates["retries"])
    item["updated_at"] = dt.datetime.now(dt.timezone.utc).isoformat()
    write_webhooks(db, items)
    cprint(f"Webhook '{name}' updated successfully.")
    return item


def webhook_status(db: str, name: str, json_output: bool = False) -> dict[str, Any]:
    items = read_webhooks(db)
    item = next((entry for entry in items if entry.get("name") == name), None)
    if item is None:
        raise FileNotFoundError(f"Webhook '{name}' does not exist.")
    d = ensure_db_layout(db)
    history = []
    if d["webhook_log"].exists():
        for line in d["webhook_log"].read_text(encoding="utf-8", errors="replace").splitlines()[-100:]:
            with contextlib.suppress(json.JSONDecodeError):
                record = json.loads(line)
                if record.get("webhook") == name:
                    history.append(record)
    result = {"name": name, "url": item.get("url", ""), "events": item.get("events", []),
              "active": bool(item.get("active", True)), "secret_ref": item.get("secret_ref", ""),
              "retries": int(item.get("retries", 1)), "recent_deliveries": history[-20:]}
    if json_output:
        print(json.dumps(result, ensure_ascii=False))
    else:
        print(json.dumps(result, ensure_ascii=False, indent=2))
    return result


def webhook_secret_command(db: str, args: list[str], json_output: bool = False) -> list[dict[str, Any]] | None:
    if not args or args[0] == "list":
        secrets = read_webhook_secrets(db)
        items = read_webhooks(db)
        result = [{"name": secret["name"],
                   "used_by": [item["name"] for item in items if item.get("secret_ref") == secret["name"]]}
                  for secret in secrets]
        if json_output:
            print(json.dumps(result, ensure_ascii=False))
        else:
            print(f"{CYAN}{BOLD}Webhook HMAC secrets ({db}){RESET}")
            if not result: print("  (No signing secrets registered)")
            for item in result: print(f"  - {item['name']} | used by: {', '.join(item['used_by']) or 'none'}")
        return result
    action = args[0].lower()
    if action == "add":
        if len(args) != 2:
            raise ValueError("Usage: webhook_secret add <secret>")
        value = args[1]
        if len(value.encode("utf-8")) < 16 or any(ch in value for ch in "\r\n\x00"):
            raise ValueError("HMAC secrets must contain at least 16 UTF-8 bytes and no line breaks or NUL characters.")
        secrets = read_webhook_secrets(db)
        if any(secret["value"] == value for secret in secrets):
            raise ValueError("This HMAC secret is already registered.")
        names = {secret["name"] for secret in secrets}
        index = 1
        while f"webhook_secret_{index}" in names: index += 1
        name = f"webhook_secret_{index}"
        secrets.append({"name": name, "value": value, "created_at": dt.datetime.now(dt.timezone.utc).isoformat()})
        write_webhook_secrets(db, secrets)
        cprint(f"HMAC signing secret registered as '{name}'. Store the original value securely; it is not displayed again.")
        return None
    if action == "remove":
        if len(args) != 2:
            raise ValueError("Usage: webhook_secret remove <secret|webhook_secret_N>")
        target = args[1]
        secrets = read_webhook_secrets(db)
        match = next((secret for secret in secrets if secret["name"] == target or secret["value"] == target), None)
        if match is None:
            raise FileNotFoundError(f"Webhook secret '{target}' does not exist.")
        if any(item.get("secret_ref") == match["name"] for item in read_webhooks(db)):
            raise ValueError(f"Webhook secret '{match['name']}' is in use. Edit affected webhooks before removing it.")
        write_webhook_secrets(db, [secret for secret in secrets if secret["name"] != match["name"]])
        cprint(f"Webhook signing secret '{match['name']}' removed successfully.")
        return None
    raise ValueError("Usage: webhook_secret <list|add|remove> [secret]")


def webhook_event_matches(filters: list[str], event: str, table: str | None) -> bool:
    for item in filters:
        event_filter, _, table_filter = item.partition(":")
        if table_filter and table_filter != table:
            continue
        if event_filter == "*" or event_filter == event:
            return True
        if event_filter.endswith(".*") and event.startswith(event_filter[:-1]):
            return True
    return False


def _append_webhook_log(db: str, record: dict[str, Any]) -> None:
    path = dirs(db)["webhook_log"]
    path.parent.mkdir(parents=True, exist_ok=True)
    line = json.dumps(record, ensure_ascii=False, separators=(",", ":")) + "\n"
    with file_lock(path.with_suffix(".lock")):
        fd = os.open(path, os.O_CREAT | os.O_APPEND | os.O_WRONLY, 0o600)
        try:
            os.write(fd, line.encode("utf-8"))
        finally:
            os.close(fd)
        os.chmod(path, 0o600)
        config = read_webhook_config(db)
        maximum = int(cfg_value(config, "max_log_entries", "500"))
        try:
            lines = path.read_text(encoding="utf-8", errors="replace").splitlines()
            if len(lines) > maximum:
                atomic_write_text(path, "\n".join(lines[-maximum:]) + "\n", 0o600)
        except OSError:
            pass


def deliver_webhook_event(db: str, payload: dict[str, Any], only_webhook: str | None = None) -> list[dict[str, Any]]:
    items = read_webhooks(db)
    secrets = {item["name"]: item["value"] for item in read_webhook_secrets(db)}
    config = read_webhook_config(db)
    timeout = int(cfg_value(config, "timeout_seconds", "5"))
    default_retries = int(cfg_value(config, "default_retries", "1"))
    results = []
    table = payload.get("table")
    event = str(payload.get("event", ""))
    for item in items:
        if only_webhook and item.get("name") != only_webhook:
            continue
        if not item.get("active", True) and only_webhook is None:
            continue
        if not only_webhook and not webhook_event_matches(item.get("events", ["*"]), event, table):
            continue
        body = json.dumps(payload, ensure_ascii=False, separators=(",", ":")).encode("utf-8")
        secret_value = secrets.get(item.get("secret_ref", ""), "")
        signature = hmac.new(secret_value.encode("utf-8"), body, hashlib.sha256).hexdigest() if secret_value else ""
        headers = {"Content-Type": "application/json", "User-Agent": "CustomDB-Manager/1.0.2",
                   "X-CustomDB-Event": event, "X-CustomDB-Delivery": str(payload.get("delivery_id", ""))}
        if signature:
            headers["X-CustomDB-Signature"] = "sha256=" + signature
        retries = int(item.get("retries", default_retries))
        result = {"webhook": item["name"], "event": event, "status_code": None,
                  "latency_ms": None, "error": None, "attempts": 0}
        for attempt in range(1, retries + 2):
            started = time.monotonic()
            status_code = None
            error = None
            retryable = False
            try:
                request = urllib.request.Request(item["url"], data=body, headers=headers, method="POST")
                with urllib.request.urlopen(request, timeout=timeout) as response:
                    status_code = int(response.status)
                    response.read(1024 * 1024)
                retryable = status_code >= 500
            except urllib.error.HTTPError as exc:
                status_code = int(exc.code)
                error = f"HTTP {exc.code}: {str(exc.reason)[:200]}"
                retryable = 500 <= exc.code <= 599
            except (urllib.error.URLError, TimeoutError, socket.timeout, OSError) as exc:
                error = f"{type(exc).__name__}: {str(exc)[:200]}"
                retryable = True
            latency = round((time.monotonic() - started) * 1000, 3)
            log_record = {"timestamp": dt.datetime.now(dt.timezone.utc).isoformat(),
                          "webhook": item["name"], "event": event, "table": table,
                          "status_code": status_code, "latency_ms": latency,
                          "error": error, "attempt": attempt}
            _append_webhook_log(db, log_record)
            result.update({"status_code": status_code, "latency_ms": latency,
                           "error": error, "attempts": attempt})
            if error is None and status_code is not None and status_code < 500:
                break
            if not retryable or attempt > retries:
                break
            time.sleep(min(0.75, 0.2 * attempt))
        results.append(result)
    return results


def emit_webhook_event(db: str, event: str, table: str | None = None,
                       data: dict[str, Any] | None = None,
                       only_webhook: str | None = None,
                       synchronous: bool = False) -> list[dict[str, Any]] | None:
    if not db or db == "none":
        return []
    try:
        items = read_webhooks(db)
        if not any((item.get("active", True) or only_webhook is not None) and
                   (only_webhook is None or item.get("name") == only_webhook) and
                   (only_webhook is not None or webhook_event_matches(item.get("events", ["*"]), event, table))
                   for item in items):
            return []
        payload = {"event": event, "database": db,
                   "timestamp": dt.datetime.now(dt.timezone.utc).isoformat(),
                   "delivery_id": uuid.uuid4().hex, "table": table, "data": data or {}}
        if synchronous:
            return deliver_webhook_event(db, payload, only_webhook=only_webhook)
        queue = dirs(db)["webhook_queue"]
        event_id = uuid.uuid4().hex
        atomic_write_json(queue / f"{event_id}.json", {"payload": payload, "only_webhook": only_webhook}, 0o600)
        env = process_env(uuid.uuid4().hex)
        try:
            subprocess.Popen(["bash", str(SHELL_SCRIPT), "--db-manager-internal", "--webhook-deliver", db, event_id],
                             stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                             start_new_session=True, cwd=pathlib.Path.cwd(), env=env, close_fds=True)
        except OSError:
            with contextlib.suppress(FileNotFoundError):
                (queue / f"{event_id}.json").unlink()
            raise
    except Exception as exc:
        sys.stderr.write(f"[WEBHOOK] Could not queue {event}: {exc}\\n")


def webhook_delivery_worker(db: str, event_id: str) -> None:
    queue_file = dirs(db)["webhook_queue"] / f"{event_id}.json"
    try:
        record = json.loads(queue_file.read_text(encoding="utf-8"))
        deliver_webhook_event(db, record.get("payload", {}), record.get("only_webhook"))
    finally:
        with contextlib.suppress(FileNotFoundError):
            queue_file.unlink()


def webhook_command(db: str, args: list[str]) -> None:
    if not args:
        raise ValueError("Usage: webhook <list|add|remove> ... or webhook config [key] [value]")
    action = args[0].lower()
    if action == "config":
        webhook_config(db, args[1:])
        return
    if action == "list":
        webhook_list(db, json_output="--json" in args[1:])
        return
    if action == "add":
        if len(args) < 3:
            raise ValueError("Usage: webhook add <name> <url> [events] [--retries=N] [--secret=NAME]")
        name, url = args[1], args[2]
        events = None
        retries = None
        secret_ref = ""
        for token in args[3:]:
            if token.startswith("--retries="):
                value = token.split("=", 1)[1]
                if not value.isdigit(): raise ValueError("--retries must be an integer from 1 to 3.")
                retries = int(value)
            elif token.startswith("--secret="):
                secret_ref = token.split("=", 1)[1]
            elif token.startswith("--events="):
                events = token.split("=", 1)[1]
            elif events is None:
                events = token
            else:
                raise ValueError(f"Unknown webhook add option: {token}")
        webhook_add(db, name, url, events, retries, secret_ref)
        return
    if action == "remove":
        if len(args) != 2: raise ValueError("Usage: webhook remove <name>")
        webhook_remove(db, args[1])
        return
    raise ValueError("Usage: webhook <list|add|remove> ... or webhook config [key] [value]")


def _webhook_event_for_command(db: str, command: str, args: list[str], result: int,
                               failure: bool = False) -> None:
    table = args[0] if args else None
    event = None
    payload: dict[str, Any] = {"command": command}
    if command == "create_database": event = "database.created"
    elif command == "dump_db": event = "database.dumped"
    elif command == "create_table": event = "table.created"
    elif command == "drop_table": event = "table.dropped"
    elif command == "rename_table": event = "table.renamed"
    elif command == "delete_from": event = "table.truncated"
    elif command == "create_column": event = "column.created"
    elif command == "drop_column": event = "column.dropped"
    elif command == "rename_column": event = "column.renamed"
    elif command == "index" and len(args) >= 2:
        event = {"on": "index.enabled", "off": "index.disabled", "rebuild": "index.rebuilt"}.get(args[1].lower())
    elif command == "insert_into": event = "record.inserted"
    elif command == "select_from": event = "record.queried"
    elif command == "search": event = "record.searched"
    elif command == "update": event = "record.updated"
    elif command == "delete_record": event = "record.deleted"
    elif command == "import":
        event = "data.import_failed" if failure else (None if "--dry-run" in args else "data.imported")
    elif command == "export": event = "data.export_failed" if failure else "data.exported"
    elif command in ("backup", "backup_restore", "backup_delete"):
        event = None
    elif command == "backup_schedule": event = "backup.schedule_updated"
    elif command == "backup_configs": event = "backup.config_updated"
    elif command == "api_setup": event = "api.configured"
    elif command == "api_edit": event = "api.updated"
    elif command == "api_start": event = "api.started"
    elif command == "api_stop": event = "api.stopped"
    elif command == "api_delete": event = "api.deleted"
    elif command == "api_permissions": event = "api.permissions_updated"
    elif command == "api_key":
        if args and args[0] == "add": event = "api.key_added"
        elif args and args[0] == "remove": event = "api.key_removed"
    elif command == "webhook":
        if args and args[0] == "add": event = "webhook.added"
        elif args and args[0] == "remove": event = "webhook.removed"
    elif command == "webhook_edit": event = "webhook.updated"
    elif command == "webhook_test": event = None
    elif command == "webhook_secret":
        if args and args[0] == "add": event = "webhook.secret_added"
        elif args and args[0] == "remove": event = "webhook.secret_removed"
    elif command == "system_process" and args and args[0] == "kill": event = "system.process_killed"
    if event:
        if table and command in ("create_table", "drop_table", "delete_from", "create_column", "drop_column",
                                 "rename_column", "index", "insert_into", "select_from", "search", "update", "delete_record"):
            payload["table"] = table
        if command in ("rename_table", "rename_column") and len(args) > 1:
            payload["new_name"] = args[-1]
        if command in ("backup", "backup_restore", "backup_delete") and args:
            payload["name"] = next((value for value in args if not value.startswith("--")), "")
        if command == "create_database":
            payload["databases"] = args
        table_events = {"create_table", "drop_table", "delete_from", "create_column", "drop_column",
                        "rename_column", "index", "insert_into", "select_from", "search", "update", "delete_record"}
        event_table = table if command in table_events else None
        if command in ("create_table", "drop_table"):
            event_table = args[0] if args else None
        emit_webhook_event(db, event, table=event_table, data=payload)


def dispatch(db: str, command: str, raw_args: str) -> int:
    command = command.strip()
    args = parse_args(raw_args)
    if command in ("webhook", "webhook_edit", "webhook_status", "webhook_test", "webhook_secret"):
        try:
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            if command == "webhook":
                webhook_command(db, args)
            elif command == "webhook_edit":
                webhook_edit(db, args)
            elif command == "webhook_status":
                if len(args) not in (1, 2): raise ValueError("Usage: webhook_status <name> [--json]")
                webhook_status(db, args[0], json_output="--json" in args[1:])
            elif command == "webhook_test":
                if len(args) != 1: raise ValueError("Usage: webhook_test <name>")
                if not any(item.get("name") == args[0] for item in read_webhooks(db)):
                    raise FileNotFoundError(f"Webhook '{args[0]}' does not exist.")
                deliveries = emit_webhook_event(db, "webhook.ping", data={"test": True}, only_webhook=args[0], synchronous=True) or []
                delivery = next((item for item in deliveries if item.get("webhook") == args[0]), None)
                if not delivery or delivery.get("error") or not (200 <= int(delivery.get("status_code") or 0) < 300):
                    raise RuntimeError(f"Webhook test failed: {delivery or 'no delivery result'}")
                cprint(f"Webhook '{args[0]}' test succeeded (HTTP {delivery['status_code']}, {delivery['latency_ms']} ms).")
            elif command == "webhook_secret":
                webhook_secret_command(db, args, json_output="--json" in args)
            _webhook_event_for_command(db, command, args, 0)
            return 0
        except Exception as exc:
            cprint(f"Error: {exc}", RED)
            return 1
    if command == "import" and db != "none":
        emit_webhook_event(db, "data.import_started", data={"source": args[0] if args else ""})
    result = _dispatch_existing(db, command, raw_args)
    if result == 0:
        _webhook_event_for_command(db, command, args, result)
    elif result != 2:
        if command in ("import", "export", "backup", "backup_restore"):
            _webhook_event_for_command(db, command, args, result, failure=True)
    return result


def _api_records(db: str, table: str, limit: int | None, offset: int) -> dict[str, Any]:
    columns, rows, _ = read_table(db, table)
    total = len(rows)
    selected = rows[offset:offset + limit if limit is not None else None]
    return {"table": table, "columns": columns, "total": total, "limit": limit,
            "offset": offset, "records": [dict(zip(columns, row)) for row in selected]}


def _api_export(db: str, params: dict[str, Any]) -> dict[str, Any]:
    fmt = str(params.get("format", "json")).lower()
    if fmt not in ("json", "csv"):
        raise ValueError("format must be json or csv.")
    destination = pathlib.Path(str(params.get("path") or (dirs(db)["base"] / "exports"))).expanduser()
    destination.mkdir(parents=True, exist_ok=True)
    if not destination.is_dir():
        raise ValueError("Export destination must be a directory.")
    destination = destination.resolve()
    force = str(params.get("force", "false")).lower() in ("true", "1", "yes")
    result = _export_json(db, destination, force) if fmt == "json" else _export_csv_package(db, destination, force)
    if result is None:
        raise RuntimeError("Export was cancelled.")
    emit_webhook_event(db, "data.exported", data={"format": fmt, "path": str(result)})
    return {"status": "success", "format": fmt, "path": str(result)}


def api_execute(db: str, api_type: str, path: str, method: str,
                params: dict[str, Any]) -> tuple[int, dict[str, Any]]:
    segments = [urllib.parse.unquote(part) for part in path.strip("/").split("/") if part]
    route = segments[0] if segments else "status"
    args: list[str] = []
    command = route
    write = (method in ("POST", "PUT", "PATCH", "DELETE") or route == "export"
             or (route == "index" and method == "GET" and str(params.get("action", "status")) != "status"))
    out: dict[str, Any] = {"status": "success"}
    table = segments[1] if len(segments) > 1 else str(params.get("table", ""))

    if route in ("", "status") and method == "GET":
        out.update({"message": "Database API running successfully!",
                    "tables": sorted(p.name for p in dirs(db)["tables"].iterdir() if p.is_dir()),
                    "base_path": api_prefix(read_kv(api_cfg_path(db, api_type)))})
        return 200, out
    if route in ("create_database", "drop_database", "rename_database", "show_databases", "use", "system_terminate"):
        return 403, {"status": "error", "error": f"API endpoint '{path}' is prohibited. API requests are restricted to the configured database '{db}'."}

    command_map = {
        "select": "select_from", "insert": "insert_into", "webhooks": "webhook_list",
        "webhook_secrets": "webhook_secret", "webhook": "webhook_list",
        "api_setup": "api_setup", "api_edit": "api_edit",
    }
    command = command_map.get(route, route)
    if route in ("api_setup", "api_edit"):
        route = "api_config"
    permission_alias = command
    if route == "webhooks" and method == "GET": permission_alias = "webhook_list"
    if route == "webhooks" and method == "POST": permission_alias = "webhook_add"
    if route == "webhook_secrets": permission_alias = "webhook_secret"
    if route == "webhook_config": permission_alias = "webhook_config"
    if route == "webhook_test": permission_alias = "webhook_test"
    if route == "api_config": permission_alias = "api_setup" if method == "POST" else "api_edit"
    if route == "webhooks" and len(segments) > 1:
        permission_alias = "webhook_status" if method == "GET" else ("webhook_edit" if method in ("PUT", "PATCH") else "webhook_remove")
    if route in ("command", "commands") and method == "POST":
        permission_alias = str(params.get("command", ""))
        if permission_alias == "webhook":
            action = params.get("args", [])
            action = str(action[0]) if isinstance(action, list) and action else "list"
            permission_alias = {"list": "webhook_list", "add": "webhook_add",
                                "remove": "webhook_remove", "config": "webhook_config"}.get(action, "webhook_list")

    readonly = api_type == "public" and read_kv(api_cfg_path(db, "public")).get("ReadOnly", "false").lower() == "true"
    if api_type == "public":
        permissions = read_kv(dirs(db)["api"] / "public" / "permissions.cfg")
        if permissions.get(permission_alias, "false").lower() != "true":
            return 403, {"status": "error", "error": f"Permission denied for '{permission_alias}'."}
    if readonly and write:
        return 403, {"status": "error", "error": "Public API is in read-only mode; write requests are disabled."}

    try:
        if route == "describe" and method == "GET":
            meta_path = dirs(db)["base"] / f"{db}.db"
            metadata = json.loads(meta_path.read_text(encoding="utf-8")) if meta_path.exists() else {}
            out["database_info"] = metadata
            out["tables"] = [{"name": folder.name, "columns": read_table(db, folder.name)[0],
                              "records": len(read_table(db, folder.name)[1])}
                             for folder in sorted(dirs(db)["tables"].iterdir()) if folder.is_dir()]
        elif route == "dump_db" and method == "GET":
            meta_path = dirs(db)["base"] / f"{db}.db"
            metadata = json.loads(meta_path.read_text(encoding="utf-8")) if meta_path.exists() else {}
            out.update({"metadata": metadata,
                        "tables": sorted(p.name for p in dirs(db)["tables"].iterdir() if p.is_dir())})
            emit_webhook_event(db, "database.dumped", data={"source": "api"})
        elif route == "show_tables" and method == "GET":
            if table:
                out.update(_api_records(db, table, None, 0))
            else:
                out["tables"] = sorted(p.name for p in dirs(db)["tables"].iterdir() if p.is_dir())
        elif route in ("select_from", "select") and method == "GET":
            if not table: raise ValueError("A table path parameter is required.")
            limit_raw = params.get("limit")
            offset_raw = params.get("offset", 0)
            limit = None if limit_raw in (None, "") else int(limit_raw)
            offset = int(offset_raw)
            if offset < 0 or (limit is not None and limit < 0): raise ValueError("limit and offset must be non-negative integers.")
            if limit is not None and limit > 10000: raise ValueError("limit cannot exceed 10000.")
            out.update(_api_records(db, table, limit, offset))
            emit_webhook_event(db, "record.queried", table=table, data={"limit": limit, "offset": offset})
        elif route == "search" and method == "GET":
            if not table: raise ValueError("A table path parameter is required.")
            column = str(params.get("column", ""))
            value = str(params.get("value", ""))
            columns, rows, _ = read_table(db, table)
            matches = search_rows(db, table, column, value, columns, rows)
            out.update({"table": table, "column": column, "value": value,
                        "total": len(matches), "records": [dict(zip(columns, row)) for row in matches]})
            emit_webhook_event(db, "record.searched", table=table, data={"column": column, "value": value})
        elif route in ("insert_into", "insert") and method == "POST":
            if not table: raise ValueError("A table path parameter is required.")
            values = params.get("data", params.get("record", params.get("values")))
            if values is None:
                values = {key: value for key, value in params.items() if key not in ("table", "key")}
            inserted = api_append_record(db, table, values)
            out.update({"table": table, "inserted_record": dict(zip(read_table(db, table)[0], inserted)), "append_only": True})
            emit_webhook_event(db, "record.inserted", table=table, data={"record": out["inserted_record"]})
        elif route == "update" and method in ("PUT", "PATCH"):
            if not table: raise ValueError("A table path parameter is required.")
            column = str(params.get("column", "")); old = str(params.get("old", params.get("value", "")))
            new = str(params.get("new", params.get("new_value", "")))
            if not column: raise ValueError("column is required.")
            with edit_table(db, table) as (columns, rows, _):
                if column not in columns: raise ValueError(f"Column '{column}' does not exist.")
                idx = columns.index(column); count = 0
                for row in rows:
                    if row[idx] == old:
                        row[idx] = clean_cell_value(new); count += 1
            out.update({"table": table, "updated_records": count})
            emit_webhook_event(db, "record.updated", table=table, data={"column": column, "updated_records": count})
        elif route == "delete_from" and method == "DELETE":
            if not table: raise ValueError("A table path parameter is required.")
            with edit_table(db, table) as (_columns, rows, _):
                count = len(rows); rows.clear()
            out.update({"table": table, "deleted_records": count})
            emit_webhook_event(db, "table.truncated", table=table, data={"deleted_records": count})
        elif route == "delete_record" and method == "DELETE":
            if not table: raise ValueError("A table path parameter is required.")
            target = str(params.get("target", params.get("value", "")))
            column = str(params.get("column", ""))
            if column:
                with edit_table(db, table) as (columns, rows, _):
                    if column not in columns: raise ValueError(f"Column '{column}' does not exist.")
                    idx = columns.index(column); remaining = [row for row in rows if row[idx] != target]
                    count = len(rows) - len(remaining); rows[:] = remaining
            else:
                count = api_delete_record(db, table, target)
            if not count: raise FileNotFoundError("Record not found.")
            out.update({"table": table, "deleted_records": count})
            emit_webhook_event(db, "record.deleted", table=table, data={"deleted_records": count})
        elif route == "create_table" and method == "POST":
            name = table or str(params.get("name", ""))
            table_create(db, [name]); out["table"] = name
            emit_webhook_event(db, "table.created", table=name, data={"table": name})
        elif route == "drop_table" and method == "DELETE":
            name = table or str(params.get("name", ""))
            table_drop(db, [name]); out["table"] = name
            emit_webhook_event(db, "table.dropped", table=name, data={"table": name})
        elif route == "rename_table" and method in ("PUT", "PATCH"):
            old = table or str(params.get("name", "")); new = str(params.get("new_name", params.get("new", "")))
            table_rename(db, [old, new]); out.update({"old_name": old, "new_name": new})
            emit_webhook_event(db, "table.renamed", table=old, data={"new_name": new})
        elif route == "create_column" and method == "POST":
            if not table: raise ValueError("A table path parameter is required.")
            names = params.get("columns", params.get("column", params.get("name", [])))
            if isinstance(names, str): names = [names]
            column_create(db, [table] + [str(item) for item in names])
            out.update({"table": table, "columns_added": names})
            for name in names: emit_webhook_event(db, "column.created", table=table, data={"column": name})
        elif route == "drop_column" and method == "DELETE":
            if not table: raise ValueError("A table path parameter is required.")
            column = str(params.get("column", params.get("name", "")))
            column_drop(db, [table, column]); out.update({"table": table, "column": column})
            emit_webhook_event(db, "column.dropped", table=table, data={"column": column})
        elif route == "show_columns" and method == "GET":
            if not table: raise ValueError("A table path parameter is required.")
            columns = read_table(db, table)[0]
            out.update({"table": table, "columns": columns})
        elif route == "rename_column" and method in ("PUT", "PATCH"):
            if not table: raise ValueError("A table path parameter is required.")
            old = str(params.get("old", params.get("column", ""))); new = str(params.get("new", params.get("new_column", "")))
            column_rename(db, [table, old, new]); out.update({"table": table, "old_name": old, "new_name": new})
            emit_webhook_event(db, "column.renamed", table=table, data={"old_name": old, "new_name": new})
        elif route == "index" and method in ("GET", "PUT", "POST"):
            if not table: raise ValueError("A table path parameter is required.")
            action = str(params.get("action", "status" if method == "GET" else "on"))
            if method == "GET" and action != "status":
                raise ValueError("GET /index only supports action=status. Use PUT or POST to change the index.")
            index_command(db, [table, action])
            out.update({"table": table, "action": action})
            if action in ("on", "off", "rebuild"):
                event = {"on": "index.enabled", "off": "index.disabled", "rebuild": "index.rebuilt"}[action]
                emit_webhook_event(db, event, table=table, data={"action": action})
        elif route == "import" and method == "POST":
            source = str(params.get("path", params.get("source", "")))
            if not source: raise ValueError("path is required and must identify a file or directory on the API host.")
            dry_run = str(params.get("dry_run", "false")).lower() in ("true", "1", "yes")
            buffer = io.StringIO()
            emit_webhook_event(db, "data.import_started", data={"source": source})
            with contextlib.redirect_stdout(buffer):
                import_database(db, source, dry_run=dry_run)
            output = buffer.getvalue().strip()
            out["result"] = json.loads(output) if dry_run and output else output
            if not dry_run: emit_webhook_event(db, "data.imported", data={"source": source})
        elif route == "export" and method in ("GET", "POST"):
            out.update(_api_export(db, params))
        elif route == "backup" and method == "POST":
            name = str(params.get("name", "")) or None
            create_backup(db, name, force=str(params.get("force", "false")).lower() in ("true", "1", "yes"))
            out["message"] = "Backup created successfully."
        elif route == "backups" and method == "GET":
            out["backups"] = [{"name": archive_base(item), "path": str(item), "size_bytes": item.stat().st_size}
                              for item in backup_candidates(db)]
        elif route == "backup_restore" and method == "POST":
            name = segments[1] if len(segments) > 1 else str(params.get("name", ""))
            if not name: raise ValueError("Backup name is required.")
            restore_backup(db, name, force=True); out["message"] = "Backup restored successfully."
        elif route == "backup_delete" and method == "DELETE":
            name = segments[1] if len(segments) > 1 else str(params.get("name", ""))
            if not name: raise ValueError("Backup name is required.")
            delete_backup(db, name); out["message"] = "Backup deleted successfully."
        elif route == "backup_configs" and method in ("GET", "PUT", "POST"):
            args = [] if method == "GET" else [str(params.get("key", "")), str(params.get("value", ""))]
            if args and not args[0]: raise ValueError("key and value are required.")
            buffer = io.StringIO()
            with contextlib.redirect_stdout(buffer): backup_configs(db, args)
            out["output"] = buffer.getvalue().strip()
            if args: emit_webhook_event(db, "backup.config_updated", data={"key": args[0], "value": args[1]})
        elif route == "backup_schedule" and method in ("GET", "PUT", "POST"):
            if method == "GET":
                out["schedule"] = read_kv(dirs(db)["secrets"] / "backup_schedule.cfg")
            else:
                args = [str(params.get("func", "")), str(params.get("enabled", "")), str(params.get("interval", ""))]
                if not args[0] or not args[1] or not args[2]: raise ValueError("func, enabled and interval are required.")
                backup_schedule(db, args); out["message"] = "Backup schedule updated."
                emit_webhook_event(db, "backup.schedule_updated", data={"func": args[0], "enabled": args[1], "interval": args[2]})
        elif route == "api_permissions" and method in ("GET", "PUT", "POST"):
            args = [] if method == "GET" else [str(params.get("permission", "")), str(params.get("value", ""))]
            if args and not args[0]: raise ValueError("permission and value are required.")
            buffer = io.StringIO()
            with contextlib.redirect_stdout(buffer): api_permissions_command(db, args)
            out["permissions"] = read_kv(dirs(db)["api"] / "public" / "permissions.cfg")
            if buffer.getvalue().strip(): out["message"] = buffer.getvalue().strip()
            if method != "GET": emit_webhook_event(db, "api.permissions_updated", data={"permission": params.get("permission"), "value": params.get("value")})
        elif route == "api_key" and method in ("GET", "POST", "DELETE"):
            if method == "GET":
                out["keys"] = [{"name": name, "value": "[redacted]"} for name, _ in key_records(db)]
            elif method == "POST":
                api_key_command(db, ["add", str(params.get("key", ""))]); out["message"] = "API key added."
                emit_webhook_event(db, "api.key_added")
            else:
                api_key_command(db, ["remove", str(params.get("key", params.get("name", "")))]); out["message"] = "API key removed."
                emit_webhook_event(db, "api.key_removed")
        elif route == "api_status" and method == "GET":
            target = segments[1] if len(segments) > 1 else api_type
            if target not in ("public", "secret"): raise ValueError("API type must be public or secret.")
            cfg = read_kv(api_cfg_path(db, target)); pid_file = api_cfg_path(db, target).parent / "api.pid"
            out["api"] = {"type": target, "configured": bool(cfg), "running": process_alive(pid_file),
                          "address": cfg.get("Address", "localhost"), "port": cfg.get("Port", "8080"),
                          "protocol": cfg.get("Protocol", "http"),
                          "allow_query_key": cfg.get("AllowQueryKey", "false").lower() == "true",
                          "read_only": cfg.get("ReadOnly", "false").lower() == "true"}
        elif route == "api_start" and method == "POST":
            target = segments[1] if len(segments) > 1 else str(params.get("type", "public"))
            if target not in ("public", "secret"): raise ValueError("API type must be public or secret.")
            api_start(db, target); out["message"] = f"API {target} started."
            emit_webhook_event(db, "api.started", data={"api_type": target})
        elif route == "api_stop" and method == "POST":
            target = segments[1] if len(segments) > 1 else str(params.get("type", "public"))
            if target == api_type: raise ValueError("An API server cannot stop its own active process through that same listener. Use the CLI or the other API type.")
            if target not in ("public", "secret"): raise ValueError("API type must be public or secret.")
            pid_file = api_cfg_path(db, target).parent / "api.pid"
            stop_pid_file(pid_file); out["message"] = f"API {target} stopped."
            emit_webhook_event(db, "api.stopped", data={"api_type": target})
        elif route == "api_delete" and method == "DELETE":
            target = segments[1] if len(segments) > 1 else str(params.get("type", "public"))
            if target == api_type: raise ValueError("An API server cannot delete its own active configuration through that same listener.")
            if target not in ("public", "secret"): raise ValueError("API type must be public or secret.")
            target_dir = api_cfg_path(db, target).parent
            stop_pid_file(target_dir / "api.pid")
            if target_dir.exists(): shutil.rmtree(target_dir)
            out["message"] = f"API {target} deleted."
            emit_webhook_event(db, "api.deleted", data={"api_type": target})
        elif route == "api_config" and method in ("POST", "PUT"):
            target = segments[1] if len(segments) > 1 else str(params.get("type", "public"))
            if target not in ("public", "secret"): raise ValueError("API type must be public or secret.")
            path_cfg = api_cfg_path(db, target)
            old = read_kv(path_cfg)
            config = dict(old)
            api_param_aliases = {
                "Name": ("name", "Name"),
                "Protocol": ("protocol", "Protocol"),
                "Address": ("address", "Address"),
                "Port": ("port", "Port"),
                "ApiDebug": ("apiDebug", "api_debug", "ApiDebug"),
                "AllowQueryKey": ("allowQueryKey", "allow_query_key", "AllowQueryKey"),
                "ReadOnly": ("readOnly", "read_only", "ReadOnly"),
            }
            for key, aliases in api_param_aliases.items():
                for param in aliases:
                    if param in params:
                        config[key] = str(params[param])
                        break
            config.setdefault("Name", "api"); config.setdefault("Protocol", "http")
            config.setdefault("Address", "localhost"); config.setdefault("Port", "8080")
            config.setdefault("ApiDebug", "true"); config.setdefault("AllowQueryKey", "false"); config.setdefault("ReadOnly", "false")
            if config["Protocol"] not in ("http", "https"): raise ValueError("Protocol must be http or https.")
            if not config["Port"].isdigit() or not 1 <= int(config["Port"]) <= 65535: raise ValueError("Invalid API port.")
            if config["AllowQueryKey"].lower() not in ("true", "false") or config["ReadOnly"].lower() not in ("true", "false"):
                raise ValueError("AllowQueryKey and ReadOnly must be true or false.")
            key1 = str(params.get("key1", config.get("SecretKey1", "")))
            key2 = str(params.get("key2", config.get("SecretKey2", "")))
            if not key1 or not key2 or hmac.compare_digest(key1, key2): raise ValueError("Two different API keys are required.")
            if any(ch in key1 + key2 for ch in "\n=/\r"): raise ValueError("Invalid API keys.")
            config["SecretKey1"] = key1; config["SecretKey2"] = key2
            register_key(db, key1); register_key(db, key2)
            was_running = process_alive(path_cfg.parent / "api.pid")
            if was_running and target == api_type: raise ValueError("Configure this active listener from the CLI to avoid dropping the current response.")
            if was_running: stop_pid_file(path_cfg.parent / "api.pid")
            check_api_port_available(db, target, config["Address"], int(config["Port"]))
            write_kv(path_cfg, config, 0o600)
            if was_running: api_start(db, target)
            out["message"] = f"API {target} configuration saved."
            emit_webhook_event(db, "api.configured" if not old else "api.updated", data={"api_type": target})
        elif route == "webhooks" and len(segments) == 1 and method == "GET":
            out["webhooks"] = webhook_list(db, json_output=False)
        elif route == "webhooks" and len(segments) == 1 and method == "POST":
            item = webhook_add(db, str(params.get("name", "")), str(params.get("url", "")),
                               params.get("events", "*"), int(params["retries"]) if "retries" in params else None,
                               str(params.get("secret_ref", "")))
            out["webhook"] = {key: value for key, value in item.items() if key != "secret_ref" or value}
            emit_webhook_event(db, "webhook.added", data={"name": item["name"]})
        elif route == "webhooks" and len(segments) > 1 and method == "GET":
            with contextlib.redirect_stdout(io.StringIO()):
                out["webhook"] = webhook_status(db, segments[1], json_output=False)
        elif route == "webhooks" and len(segments) > 1 and method in ("PUT", "PATCH"):
            args = [segments[1]] + [f"--{key}={value}" for key, value in {
                "url": params.get("url"), "events": params.get("events"), "status": params.get("status"),
                "secret": params.get("secret_ref", params.get("secret")), "retries": params.get("retries")}.items() if value is not None]
            out["webhook"] = webhook_edit(db, args)
            emit_webhook_event(db, "webhook.updated", data={"name": segments[1]})
        elif route == "webhooks" and len(segments) > 1 and method == "DELETE":
            webhook_remove(db, segments[1]); out["message"] = "Webhook removed."
            emit_webhook_event(db, "webhook.removed", data={"name": segments[1]})
        elif route == "webhook_test" and method == "POST":
            name = segments[1] if len(segments) > 1 else str(params.get("name", ""))
            if not name: raise ValueError("Webhook name is required.")
            if not any(item.get("name") == name for item in read_webhooks(db)):
                raise FileNotFoundError(f"Webhook '{name}' does not exist.")
            deliveries = emit_webhook_event(db, "webhook.ping", data={"test": True}, only_webhook=name, synchronous=True) or []
            delivery = next((item for item in deliveries if item.get("webhook") == name), None)
            if not delivery or delivery.get("error") or not (200 <= int(delivery.get("status_code") or 0) < 300):
                raise RuntimeError(f"Webhook test failed: {delivery or 'no delivery result'}")
            out["delivery"] = delivery
            out["message"] = "Test event delivered successfully."
        elif route == "webhook_secrets" and method == "GET":
            with contextlib.redirect_stdout(io.StringIO()):
                out["secrets"] = webhook_secret_command(db, ["list"], json_output=False)
        elif route == "webhook_secrets" and method == "POST":
            webhook_secret_command(db, ["add", str(params.get("secret", ""))]); out["message"] = "Webhook secret added."
            emit_webhook_event(db, "webhook.secret_added")
        elif route == "webhook_secrets" and len(segments) > 1 and method == "DELETE":
            webhook_secret_command(db, ["remove", segments[1]]); out["message"] = "Webhook secret removed."
            emit_webhook_event(db, "webhook.secret_removed", data={"name": segments[1]})
        elif route == "webhook_config" and method == "GET":
            out["config"] = read_webhook_config(db)
        elif route == "webhook_config" and method in ("PUT", "POST"):
            key = str(params.get("key", "")); value = str(params.get("value", ""))
            if not key: raise ValueError("key and value are required.")
            webhook_config(db, [key, value]); out["message"] = "Webhook configuration updated."
        elif route == "system_process" and method == "GET":
            records = []
            for kind in ("public", "secret"):
                pid_file = dirs(db)["api"] / kind / "api.pid"
                if process_alive(pid_file): records.append({"type": "api", "api_type": kind, "pid": pid_value(pid_file)})
            for func in ("backup", "backup_delete"):
                pid_file = dirs(db)["secrets"] / f"backup_{func}.pid"
                if process_alive(pid_file): records.append({"type": "backup_worker", "name": func, "pid": pid_value(pid_file)})
            out["processes"] = records
        elif route == "system_process" and len(segments) >= 3 and segments[1] == "kill" and method == "POST":
            target = segments[2]
            if target in ("public", "secret"):
                if target == api_type:
                    raise ValueError("An API listener cannot terminate itself. Use the CLI or the other API listener.")
                stopped = stop_pid_file(dirs(db)["api"] / target / "api.pid")
            elif target in ("backup", "backup_delete"):
                stopped = stop_backup_worker(db, target)
            else:
                raise ValueError("Only public, secret, backup and backup_delete processes from this database can be stopped through the API.")
            if not stopped:
                raise FileNotFoundError(f"Managed process '{target}' was not running.")
            out["message"] = f"Managed process '{target}' stopped for database '{db}'."
            emit_webhook_event(db, "system.process_killed", data={"process": target})
        elif route in ("command", "commands") and method == "POST":
            requested = str(params.get("command", ""))
            requested_args = params.get("args", [])
            if not isinstance(requested_args, list): raise ValueError("args must be a JSON array of strings.")
            blocked = {"create_database", "drop_database", "rename_database", "show_databases", "use", "system_terminate"}
            allowed = {"describe", "dump_db", "show_tables", "show_columns", "select_from", "search", "insert_into",
                       "update", "delete_from", "delete_record", "create_table", "drop_table", "rename_table",
                       "create_column", "drop_column", "rename_column", "index", "import", "export", "backup",
                       "backups", "backup_restore", "backup_delete", "backup_schedule", "backup_configs",
                       "api_status", "api_permissions", "api_key", "webhook", "webhook_edit", "webhook_status",
                       "webhook_test", "webhook_secret", "webhook_config"}
            if requested in blocked or requested not in allowed:
                raise PermissionError(f"Command '{requested}' is not exposed through the active-database API.")
            if requested in ("describe", "dump_db"):
                if len(requested_args) > 1 or (requested_args and str(requested_args[0]) != db):
                    raise PermissionError(f"Command '{requested}' is restricted to the configured database '{db}'.")
                requested_args = []
            if requested in ("backup_delete", "backup_restore") and "--force" not in requested_args:
                requested_args = list(requested_args) + ["--force"]
            buffer = io.StringIO()
            raw = shlex.join([str(item) for item in requested_args])
            with contextlib.redirect_stdout(buffer):
                rc = dispatch(db, requested, raw)
            if rc != 0:
                raise RuntimeError(buffer.getvalue().strip() or f"Command '{requested}' failed with exit status {rc}.")
            out["output"] = buffer.getvalue().strip()
        else:
            return 404, {"status": "error", "error": f"Unsupported endpoint or method: {method} {path}."}
        return 200, out
    except PermissionError as exc:
        return 403, {"status": "error", "error": str(exc)}
    except FileNotFoundError as exc:
        if route == "import": emit_webhook_event(db, "data.import_failed", data={"error": str(exc)})
        elif route == "export": emit_webhook_event(db, "data.export_failed", data={"error": str(exc)})
        return 404, {"status": "error", "error": str(exc)}
    except FileExistsError as exc:
        return 409, {"status": "error", "error": str(exc)}
    except (ValueError, TypeError, KeyError) as exc:
        if route == "import": emit_webhook_event(db, "data.import_failed", data={"error": str(exc)})
        elif route == "export": emit_webhook_event(db, "data.export_failed", data={"error": str(exc)})
        return 400, {"status": "error", "error": str(exc)}
    except Exception as exc:
        if route == "import": emit_webhook_event(db, "data.import_failed", data={"error": str(exc)})
        elif route == "export": emit_webhook_event(db, "data.export_failed", data={"error": str(exc)})
        return 500, {"status": "error", "error": str(exc)}


def _dispatch_existing(db: str, command: str, raw_args: str) -> int:
    """Return 0 when handled, 2 when the original Bash CLI should handle it."""
    migrate_legacy_storage()
    command = command.strip()
    args = shlex.split(raw_args) if command == "api_request" else parse_args(raw_args)
    try:
        if command == "create_database":
            parts = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            db_create(parts); return 0
        if command == "drop_database":
            parts = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            db_drop(parts); return 0
        if command == "use":
            if len(args) != 1: raise ValueError("Usage: use <name>")
            name = valid_name(args[0], "database name")
            if not (db_dir(name) / f"{name}.db").is_file():
                raise FileNotFoundError(f"Database '{name}' does not exist.")
            ensure_db_layout(name)
            cprint(f"Switched to database: {name}")
            return 0
        if command == "rename_database":
            rename_args = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            db_rename(rename_args); return 0
        if command == "system_process":
            if args and args[0] == "kill":
                if len(args) != 2: raise ValueError("Usage: system_process kill <process|pid>")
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
                            pf = base / "secrets" / f"backup_{func}.pid"
                            viewer_pf = base / "secrets" / f"backup_{func}_viewer.pid"
                            matches = (target == db_name or target in (func, f"backup_{func}")
                                       or (target.isdigit() and (pid_value(pf) == int(target) or pid_value(viewer_pf) == int(target))))
                            if matches:
                                killed = stop_backup_worker(db_name, func) or killed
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
            import_args = [item for item in args if item != "--dry-run"]
            if len(import_args) != 1: raise ValueError("Usage: import <path> [--dry-run]")
            import_database(db, import_args[0], dry_run=dry_run); return 0
        if command == "export":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            export_database(db, args); return 0
        if command == "api_key":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            api_key_command(db, args); return 0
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
            list_databases(); return 0
        if command in ("describe", "dump_db"):
            targets = args if command == "describe" and args else ([db] if not args else [args[0]])
            if not targets or targets == ["none"]: raise ValueError("Database name required. Usage: describe <name>")
            for target in targets:
                database_describe(target, metadata_only=(command == "describe"))
            return 0
        if command == "api_permissions":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            api_permissions_command(db, args); return 0
        if command == "show_tables":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            json_output = "--json" in args
            table_args = [item for item in args if item != "--json"]
            table_show(db, table_args, json_output=json_output); return 0
        if command == "select_from":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            select_tables(db, args); return 0
        if command == "search":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            search_table(db, args); return 0
        if command == "index":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            index_command(db, args); return 0
        if command == "insert_into":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            groups = [part.strip() for part in raw_args.split("&") if part.strip()]
            if not groups: raise ValueError('Usage: insert_into <table> <column> "<value with spaces>" [<column> "<value>"]')
            for group in groups:
                table_insert(db, parse_args(group))
            return 0
        if command == "create_table":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            parts = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            table_create(db, parts); return 0
        if command == "drop_table":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            parts = [parse_args(part)[0] for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else args
            table_drop(db, parts); return 0
        if command == "rename_table":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            table_rename(db, args); return 0
        if command == "create_column":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            column_create(db, args); return 0
        if command == "drop_column":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            column_drop(db, args); return 0
        if command == "show_columns":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            if len(args) != 1: raise ValueError("Usage: show_columns <table>")
            column_show(db, args[0]); return 0
        if command == "rename_column":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            column_rename(db, args); return 0
        if command == "update":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            update_rows(db, args); return 0
        if command == "delete_from":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            if not args: raise ValueError("Usage: delete_from <table>")
            for table_name in args:
                delete_rows(db, [table_name])
            return 0
        if command == "delete_record":
            if db == "none": raise ValueError("No active database. Use 'use <name>' first.")
            groups = [parse_args(part) for part in raw_args.split("&") if parse_args(part)] if "&" in raw_args else [args]
            for group in groups:
                delete_record_rows(db, group)
            return 0
    except KeyboardInterrupt:
        cprint("Operation cancelled.", YELLOW); return 130
    except Exception as exc:
        cprint(f"Error: {exc}", RED); return 1
    return 2


def main() -> int:
    if len(sys.argv) >= 2 and sys.argv[1] == "--serve":
        server_main(sys.argv[2], sys.argv[3]); return 0
    if len(sys.argv) >= 2 and sys.argv[1] == "--worker":
        worker_main(sys.argv[2], sys.argv[3], int(sys.argv[4])); return 0
    if len(sys.argv) >= 2 and sys.argv[1] == "--webhook-deliver":
        webhook_delivery_worker(sys.argv[2], sys.argv[3]); return 0
    if len(sys.argv) >= 4 and sys.argv[1] == "--emit-event":
        emit_webhook_event(sys.argv[2], sys.argv[3], data={"database": sys.argv[2]},
                           synchronous=(len(sys.argv) > 4 and sys.argv[4] == "sync"))
        return 0
    if len(sys.argv) >= 4 and sys.argv[2] == "--exec":
        db = valid_name(sys.argv[1], "database name")
        if not (db_dir(db) / f"{db}.db").is_file():
            cprint(f"Error: Database '{db}' does not exist.", RED)
            return 1
        raw_command = sys.argv[3]
        try:
            tokens = shlex.split(raw_command)
        except ValueError as exc:
            cprint(f"Error: {exc}", RED); return 1
        if not tokens:
            cprint("Error: --exec requires a command.", RED); return 2
        blocked = {"create_database", "drop_database", "rename_database", "show_databases", "use", "system_terminate"}
        if tokens[0] in blocked:
            cprint(f"Error: '{tokens[0]}' is not available in --db execution mode.", RED)
            return 1
        return dispatch(db, tokens[0], shlex.join(tokens[1:]))
    if len(sys.argv) < 4: return 2
    return dispatch(sys.argv[1], sys.argv[2], sys.argv[3])


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except KeyboardInterrupt:
        raise SystemExit(130)

#__DBM_PYTHON_END__
__DB_MANAGER_PYTHON_PAYLOAD__
