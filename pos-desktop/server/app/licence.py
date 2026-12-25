"""AMC licence: Ed25519-signed activation keys and the licence state timeline.

A key is  TXL1.<base64url(payload JSON)>.<base64url(signature)>  signed with the vendor's private key
(pos-desktop/vendor-tools/licence_tool.py). This server holds only the public key, so it can check keys but
never create them. The key is re-verified every time the state is worked out; nothing trusts a stored flag.

This module has no imports from the rest of the app at load time, so the vendor tool can use it to decode keys.
"""
import base64
import json
import time
from dataclasses import asdict, dataclass
from datetime import date, timedelta

PREFIX = 'TXL1'
# The vendor's Ed25519 public key (raw 32 bytes, base64). Printed by `licence_tool.py init`; paste it here before
# building for customers. While it is empty no key can be verified, so every installation stays on trial.
PUBLIC_KEY = ''

TRIAL_DAYS = 15     # days of full use on a new installation without a key
WARN_DAYS = 30      # the last days before expiry in which everyone sees a renewal banner
GRACE_DAYS = 15     # days after expiry in which billing still works
CLOCK_SLACK = 1     # days the PC clock may run behind the latest date seen before it counts as turned back
CACHE_SECONDS = 60

TRIAL, ACTIVE, EXPIRING, GRACE, READ_ONLY = 'trial', 'active', 'expiring', 'grace', 'read_only'


class InvalidKey(ValueError):
    pass


def _b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b'=').decode()


def _b64d(s: str) -> bytes:
    return base64.urlsafe_b64decode(s + '=' * (-len(s) % 4))


def encode(payload: dict, private_key) -> str:
    """Vendor side: sign the payload with an Ed25519PrivateKey."""
    body = json.dumps(payload, separators=(',', ':'), sort_keys=True).encode()
    return f'{PREFIX}.{_b64(body)}.{_b64(private_key.sign(body))}'


def decode(key: str, public_key: str | None = None) -> dict:
    """Checks the signature and returns the payload. Raises InvalidKey for anything that isn't a genuine key."""
    from cryptography.exceptions import InvalidSignature
    from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PublicKey

    pub = PUBLIC_KEY if public_key is None else public_key
    parts = ''.join(str(key or '').split()).split('.')  # tolerate line breaks and spaces from WhatsApp/email
    if len(parts) != 3 or parts[0] != PREFIX:
        raise InvalidKey('not a key')
    if not pub:
        raise InvalidKey('this server build has no licence public key')
    try:
        body, sig = _b64d(parts[1]), _b64d(parts[2])
        Ed25519PublicKey.from_public_bytes(_b64d(pub)).verify(sig, body)
        payload = json.loads(body)
        payload['valid_until'] = date.fromisoformat(payload['valid_until']).isoformat()
        payload['gstin'] = str(payload['gstin']).upper()
    except (InvalidSignature, ValueError, KeyError, TypeError) as e:
        raise InvalidKey('bad signature or contents') from e
    if payload.get('v') != 1:
        raise InvalidKey('unsupported key version')
    return payload


def one_year(start: date) -> date:
    """Last day of a one-year term starting on `start` (2026-12-25 -> 2027-12-24)."""
    try:
        end = start.replace(year=start.year + 1)
    except ValueError:  # 29 February
        end = start.replace(year=start.year + 1, day=28) + timedelta(days=1)
    return end - timedelta(days=1)


def dmy(d: date) -> str:
    return d.strftime('%d-%m-%Y')


@dataclass
class LicenceState:
    state: str
    days_left: int | None
    message: str
    valid_until: str | None = None
    gstin: str | None = None
    shop: str | None = None
    key_id: str | None = None
    licensed: bool = False  # a genuine key is installed (locks the GSTIN)

    @property
    def read_only(self) -> bool:
        return self.state == READ_ONLY

    def as_dict(self) -> dict:
        return asdict(self)


PAUSED = 'Billing and changes are paused; records can still be viewed and printed.'


def state(today: date, row: dict, gstin: str = '', public_key: str | None = None) -> LicenceState:
    """Pure function: the licence state on `today` for a licence row {key, first_start, last_seen} and the shop's
    GSTIN from Company Settings."""
    payload = None
    if row.get('key'):
        try:
            payload = decode(row['key'], public_key)
        except InvalidKey:
            payload = None
    info = {}
    if payload:
        info = {'valid_until': payload['valid_until'], 'gstin': payload['gstin'], 'shop': payload.get('shop'),
                'key_id': payload.get('key_id'), 'licensed': True}

    last_seen = date.fromisoformat(row['last_seen']) if row.get('last_seen') else today
    if today < last_seen - timedelta(days=CLOCK_SLACK):
        return LicenceState(READ_ONLY, None, f'The PC date looks wrong: it is earlier than {dmy(last_seen)}, a date this '
                            f'server has already seen. Correct the date and time on the main computer. {PAUSED}', **info)

    if payload is None:
        first = date.fromisoformat(row['first_start']) if row.get('first_start') else today
        left = (first + timedelta(days=TRIAL_DAYS) - today).days
        bad = 'The installed activation key is not valid. ' if row.get('key') else ''
        if left > 0:
            return LicenceState(TRIAL, left, f'{bad}Trial version: {left} day{"s" if left != 1 else ""} left. '
                                'Enter an activation key in Settings.')
        return LicenceState(READ_ONLY, 0, f'{bad}The trial has ended. {PAUSED} Contact your vendor for an activation key.')

    if gstin and gstin.upper() != payload['gstin']:
        return LicenceState(READ_ONLY, None, f'The licence is for GSTIN {payload["gstin"]}, but Company Settings has '
                            f'{gstin.upper()}. {PAUSED} Contact your vendor.', **info)

    until = date.fromisoformat(payload['valid_until'])
    left = (until - today).days
    if left >= WARN_DAYS:
        return LicenceState(ACTIVE, left, f'AMC valid until {dmy(until)}.', **info)
    if left >= 0:
        when = 'today' if left == 0 else f'in {left} day{"s" if left != 1 else ""}'
        return LicenceState(EXPIRING, left, f'AMC expires {when} ({dmy(until)}). Contact your vendor to renew.', **info)
    billing = GRACE_DAYS + left  # left is negative: days since expiry
    if billing >= 0:
        stop = 'after today' if billing == 0 else f'in {billing} day{"s" if billing != 1 else ""}'
        return LicenceState(GRACE, billing, f'AMC expired on {dmy(until)}. Billing stops {stop}. '
                            'Contact your vendor to renew.', **info)
    return LicenceState(READ_ONLY, 0, f'AMC expired on {dmy(until)}. {PAUSED} Contact your vendor to renew.', **info)


# ---- server side: load from the database, remember the latest date seen, cache briefly ----

_cache: tuple[float, date, LicenceState] | None = None


def clear_cache() -> None:
    global _cache
    _cache = None


def load_row(conn) -> dict:
    from .db import row
    return row(conn, 'SELECT key, first_start, last_seen FROM licence WHERE id = 1') or {}


def current(conn=None, today: date | None = None) -> LicenceState:
    """The licence state now. Updates last_seen when the date has moved forward. Cached for CACHE_SECONDS."""
    global _cache
    today = today or date.today()
    if _cache and _cache[0] > time.monotonic() and _cache[1] == today:
        return _cache[2]
    from . import db
    own = conn is None
    conn = conn or db.connect()
    try:
        r = load_row(conn)
        if not r:  # should not happen after migration 3; behave as a brand-new installation
            conn.execute('INSERT OR IGNORE INTO licence (id, first_start, last_seen) VALUES (1, ?, ?)', (today.isoformat(),) * 2)
            r = load_row(conn)
        if r.get('last_seen') and today.isoformat() > r['last_seen']:
            conn.execute('UPDATE licence SET last_seen = ? WHERE id = 1', (today.isoformat(),))
        gstin = db.val(conn, "SELECT svalue FROM settings WHERE skey = 'gstin'") or ''
        s = state(today, r, gstin)
    finally:
        if own:
            conn.close()
    _cache = (time.monotonic() + CACHE_SECONDS, today, s)
    return s
