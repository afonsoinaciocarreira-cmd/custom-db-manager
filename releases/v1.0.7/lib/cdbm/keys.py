"""API keys"""

from __future__ import annotations
import hashlib
from . import api as _api
from . import core as _core
from .constants import BOLD, CYAN, RESET


# ==========================================================================
# API keys
# ==========================================================================

def key_records(db: str) -> list[tuple[str, str]]:
    d = _core.ensure_db_layout(db)
    result = []
    for line in _api.read_kv(d["keys_cfg"]).items():
        k, v = line
        if k.startswith("secret_key_") and v:
            result.append((k, v))
    return result


def write_key_records(db: str, records: list[tuple[str, str]]) -> None:
    d = _core.ensure_db_layout(db)
    _api.write_kv(d["keys_cfg"], {k: v for k, v in records}, 0o600)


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
