"""Shared imports and module-level constants (no runtime side effects beyond import)."""

from __future__ import annotations

import contextlib

import ast

import ssl

import csv

import base64

import decimal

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

# Bash passes its absolute path through DB_MANAGER_SCRIPT so API/backup workers
# can relaunch the Bash driver, which then starts this package again.
SHELL_SCRIPT = pathlib.Path(os.environ.get("DB_MANAGER_SCRIPT", os.path.abspath(sys.argv[0]))).resolve()

PROJECT_ROOT = pathlib.Path(os.environ.get("DB_MANAGER_ROOT", pathlib.Path.cwd())).expanduser().resolve()

ROOT = PROJECT_ROOT / "db_manage"

DB_ROOT = ROOT / "database"

RESET = "\033[0m"

RED = "\033[0;31m"

GREEN = "\033[0;32m"

BLUE = "\033[0;34m"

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

APP_VERSION = "1.0.7"

CDBM_ADDON_FORMAT = "custom-db-manager-addon"

CDBM_ADDON_FORMAT_VERSION = 1

CDBM_ADDON_CATALOG_API = "https://api.github.com/repos/afonsoinaciocarreira-cmd/custom-db-manager/contents/addons"

CDBM_ADDON_RAW_ROOT = "https://raw.githubusercontent.com/afonsoinaciocarreira-cmd/custom-db-manager/refs/heads/main/addons"

CDBM_ADDON_PERMISSIONS = frozenset({"webhook.transform", "bot.worker", "database.read", "database.write",
                                      "secrets.read", "addon.cli", "filesystem.read", "filesystem.write",
                                      "webhook.emit", "config.read", "config.write"})

ADDON_ROOT = ROOT / "addons"

ADDON_REGISTRY = ADDON_ROOT / "registry.json"

_ADDON_SECRET_PREFIX = b"CDBM-ENC-V1\n"

_ADDON_MAX_PACKAGE_BYTES = 2 * 1024 * 1024

_ADDON_MAX_PAYLOAD_BYTES = 1024 * 1024

_ADDON_DEFAULT_EVENTS = ["database.*", "table.*", "column.*", "index.*", "record.*", "data.*", "backup.*", "api.*", "webhook.*", "conn.*", "system.*"]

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

_SECRET_FILE_NAMES = {"database.cfg", "secrets.env", "webhook_secrets.json", "conn_secrets.json"}

_SECRET_FILE_PREFIX = b"CDBM-ENC-V1\n"

_SECRET_VALUE_PREFIX = "CDBM-ENC-V1:"

CDBM_FORMAT = "custom-db-manager-remote-auth"

CDBM_FORMAT_VERSION = 1

REMOTE_SCOPES = ["database.read", "database.write", "schema.write", "backup.manage", "data.import_export",
                 "webhook.manage", "api.manage", "system.process.read"]

REMOTE_COMMANDS = {
    "describe", "dump_db", "show_tables", "show_columns", "search", "index", "rename_table",
    "create_column", "drop_column", "rename_column", "update", "import", "export", "backup", "backups",
    "backup_restore", "backup_delete", "backup_schedule", "backup_configs", "api_status", "api_start",
    "webhook_list", "webhook_status", "webhook_start", "webhook_stop", "webhook_delete", "webhook_test",
    "webhook_configs", "webhook_events", "create_table", "drop_table", "select_from", "insert_into",
    "delete_from", "delete_record", "create_dir", "drop_dir", "move_dir", "rename_dir", "show_dir", "config_dir",
    "create_file", "drop_file", "move_file", "rename_file", "show_files", "edit_file", "config_files"
}

REMOTE_COMMAND_SCOPES = {
    "describe": "database.read", "dump_db": "database.read", "show_tables": "database.read",
    "show_columns": "database.read", "search": "database.read", "select_from": "database.read",
    "index": "database.read", "create_table": "schema.write", "drop_table": "schema.write",
    "rename_table": "schema.write", "create_column": "schema.write", "drop_column": "schema.write",
    "rename_column": "schema.write", "insert_into": "database.write", "update": "database.write",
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

_ADDON_READ_COMMANDS = {"describe", "dump_db", "show_tables", "show_columns", "select_from", "search"}

_ADDON_WRITE_COMMANDS = {"insert_into", "update", "delete_from", "delete_record", "create_table", "drop_table",
                        "rename_table", "create_column", "drop_column", "rename_column"}

_NATIVE_TOKEN_RE = re.compile(
    r"(?P<space>\s+)|(?P<comment>\#[^\n]*)|(?P<string>\"(?:\\.|[^\"\\])*\"|'(?:\\.|[^'\\])*')|"
    r"(?P<number>\d+(?:\.\d+)?)|(?P<identifier>[A-Za-z_][A-Za-z0-9_]*)|"
    r"(?P<operator>==|!=|<=|>=|&&|\|\||\*\*|//|[{}()\[\],;:.=+*/%<>!-])"
)

FS_COMMANDS = {
    "create_dir", "drop_dir", "move_dir", "rename_dir", "show_dir", "config_dir",
    "create_file", "drop_file", "move_file", "rename_file", "show_files", "edit_file", "config_files",
}

_FS_META_NAME = ".cdbm_fs_metadata.json"

_FS_QUERY_FLAGS = {"--where", "--order-by", "--limit", "--offset"}
