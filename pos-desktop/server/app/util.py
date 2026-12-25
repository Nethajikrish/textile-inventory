"""Shared helpers: PHP-compatible rounding, API errors, paging and date filters."""
import re
from datetime import date, datetime
from decimal import Decimal, ROUND_HALF_UP


class HttpError(Exception):
    """Client error; turned into {success: false, message} with this status."""

    def __init__(self, message: str, status: int = 422, errors=None):
        super().__init__(message)
        self.message = message
        self.status = status
        self.errors = errors


def rnd(x, digits: int = 2) -> float:
    """Round half away from zero, like PHP's round() (Python's round() is banker's rounding)."""
    q = Decimal(1).scaleb(-digits)
    return float(Decimal(repr(float(x or 0))).quantize(q, rounding=ROUND_HALF_UP))


def num(v, default: float = 0.0) -> float:
    """(float) cast that tolerates '', None and numeric strings."""
    try:
        return float(v)
    except (TypeError, ValueError):
        return default


def to_int(v) -> int:
    try:
        return int(float(v))
    except (TypeError, ValueError):
        return 0


def text(v) -> str:
    return '' if v is None else str(v).strip()


def ok(data=None, message: str = 'OK'):
    return {'success': True, 'message': message, 'data': data}


def paging(q) -> tuple[int, int, int]:
    page = max(1, to_int(q.get('page', 1)) or 1)
    per = min(100, max(1, to_int(q.get('per_page', 10)) or 10))
    return page, per, (page - 1) * per


def valid_date(s) -> bool:
    if not isinstance(s, str) or not re.fullmatch(r'\d{4}-\d{2}-\d{2}', s):
        return False
    try:
        datetime.strptime(s, '%Y-%m-%d')
        return True
    except ValueError:
        return False


def date_range(q) -> tuple[str | None, str | None]:
    f, t = q.get('from', ''), q.get('to', '')
    return (f if valid_date(f) else None, t if valid_date(t) else None)


def today() -> str:
    return date.today().isoformat()


def now_time() -> str:
    return datetime.now().strftime('%H:%M:%S')


def now_dt() -> str:
    return datetime.now().strftime('%Y-%m-%d %H:%M:%S')


EMAIL_RE = re.compile(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
GSTIN_RE = re.compile(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$')
PHONE_RE = re.compile(r'^[0-9+\-\s]{6,20}$')


def valid_email(s: str) -> bool:
    return bool(EMAIL_RE.match(s or ''))
