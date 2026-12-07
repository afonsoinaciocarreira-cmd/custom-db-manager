"""Process entry point: terminal setup and error handling"""

from __future__ import annotations
from . import dispatch as _dispatch
import sys


try:
    _dbm_tty_in = open("/dev/tty", "r", encoding="utf-8", errors="replace")
    if _dbm_tty_in.isatty():
        sys.stdin = _dbm_tty_in
except OSError:
    pass


# ==========================================================================
# Entry point
# ==========================================================================

if __name__ == "__main__":
    try:
        raise SystemExit(_dispatch.main())
    except KeyboardInterrupt:
        raise SystemExit(130)
