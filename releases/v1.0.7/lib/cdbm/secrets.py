"""Secret storage and encryption"""

from __future__ import annotations
import base64
import os
import pathlib
import subprocess
from . import core as _core
from .constants import DB_ROOT, _SECRET_FILE_NAMES, _SECRET_FILE_PREFIX, _SECRET_VALUE_PREFIX


# ==========================================================================
# Secret storage and encryption
# ==========================================================================

def _database_for_secret_path(path: pathlib.Path) -> str | None:
    try:
        relative = path.absolute().relative_to(DB_ROOT.absolute())
        return relative.parts[0] if len(relative.parts) >= 2 else None
    except (ValueError, OSError):
        return None


def _secret_master_path(db: str) -> pathlib.Path:
    return _core.dirs(db)["secrets"] / ".secrets_master.key"


def _ensure_secret_master_key(db: str) -> pathlib.Path:
    key_path = _secret_master_path(db)
    key_path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    if key_path.is_symlink():
        raise RuntimeError(f"The local secrets master key must not be a symbolic link: {key_path}")
    if not key_path.exists():
        d = _core.dirs(db)
        encrypted_state = False
        for candidate in (d["keys_cfg"], d["secrets_env"], d["webhook_secrets"], d["connection_secrets"]):
            if candidate.is_file() and candidate.read_bytes().startswith(_SECRET_FILE_PREFIX):
                encrypted_state = True
                break
        if not encrypted_state:
            for api_type in ("public", "secret"):
                cfg = d["api"] / api_type / "api.cfg"
                if cfg.is_file() and _SECRET_VALUE_PREFIX.encode("ascii") in cfg.read_bytes():
                    encrypted_state = True
                    break
        if encrypted_state:
            raise RuntimeError(
                f"The master key for database '{db}' is missing. Encrypted secrets were left untouched; "
                "restore the original secrets/.secrets_master.key from a secure external copy."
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
    if not _is_whole_encrypted_secret(path) or payload.startswith(_SECRET_FILE_PREFIX):
        return payload
    db = _database_for_secret_path(path)
    assert db is not None
    encrypted = _openssl_secret(payload, db)
    return _SECRET_FILE_PREFIX + encrypted + b"\n"


def _decrypt_secret_file_bytes(path: pathlib.Path, payload: bytes, migrate: bool = True) -> bytes:
    if not _is_whole_encrypted_secret(path):
        return payload
    db = _database_for_secret_path(path)
    assert db is not None
    if payload.startswith(_SECRET_FILE_PREFIX):
        return _openssl_secret(payload[len(_SECRET_FILE_PREFIX):].strip(), db, decrypt=True)
    if migrate:
        _core.atomic_write_bytes(path, payload, 0o600)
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
        if key.strip() in {"SecretKey1", "SecretKey2"} and value and not value.startswith(_SECRET_VALUE_PREFIX):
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
        if key.strip() in {"SecretKey1", "SecretKey2"} and value.startswith(_SECRET_VALUE_PREFIX):
            cipher = base64.b64decode(value[len(_SECRET_VALUE_PREFIX):], validate=True)
            value = _openssl_secret(cipher, db, decrypt=True).decode("utf-8")
        elif key.strip() in {"SecretKey1", "SecretKey2"} and value:
            changed = True
        result.append(f"{key}={value}")
    if changed and migrate:
        _core.atomic_write_bytes(path, payload, 0o600)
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


def key_file(db: str, name: str) -> pathlib.Path:
    return _core.ensure_db_layout(db)["secrets"] / name


def ensure_secret_file(path: pathlib.Path) -> bytes:
    if not path.exists():
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(os.urandom(32)); os.chmod(path, 0o600)
    return path.read_bytes()
