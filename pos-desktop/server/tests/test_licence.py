"""Unit tests for app/licence.py: key checking and the licence timeline, on fixed dates."""
from datetime import date, timedelta

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey

from app import licence as L

PRIV = Ed25519PrivateKey.generate()
PUB = L._b64(PRIV.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw))
GSTIN = '33ABCDE1234F1Z5'
UNTIL = date(2027, 12, 24)


def make_key(gstin=GSTIN, until=UNTIL, priv=PRIV, **extra):
    payload = {'v': 1, 'gstin': gstin, 'shop': 'Sri Textiles', 'issued': '2026-12-25', 'valid_until': until.isoformat(),
               'max_counters': None, 'key_id': 'K-2026-0001', **extra}
    return L.encode(payload, priv)


def st(today, key=None, first_start=date(2026, 12, 1), last_seen=None, gstin=GSTIN):
    row = {'key': key, 'first_start': first_start.isoformat(), 'last_seen': (last_seen or today).isoformat()}
    return L.state(today, row, gstin, PUB)


# ---- keys ----

def test_genuine_key_decodes():
    p = L.decode(make_key(), PUB)
    assert p['gstin'] == GSTIN and p['valid_until'] == '2027-12-24' and p['key_id'] == 'K-2026-0001'
    # pasted with line breaks / spaces (WhatsApp wraps long text)
    k = make_key()
    assert L.decode(f' {k[:40]}\n{k[40:90]} {k[90:]}\n', PUB)['gstin'] == GSTIN


def test_altered_key_rejected():
    import json
    k = make_key()
    prefix, body, sig = k.split('.')
    payload = json.loads(L._b64d(body))
    payload['valid_until'] = '2099-12-31'  # edit the expiry, keep the old signature
    forged = f"{prefix}.{L._b64(json.dumps(payload, separators=(',', ':'), sort_keys=True).encode())}.{sig}"
    with pytest.raises(L.InvalidKey):
        L.decode(forged, PUB)
    payload['valid_until'], payload['gstin'] = '2027-12-24', '33ABCDF1234F1Z5'  # edit the GSTIN
    with pytest.raises(L.InvalidKey):
        L.decode(f"{prefix}.{L._b64(json.dumps(payload, separators=(',', ':'), sort_keys=True).encode())}.{sig}", PUB)
    flipped = k[:30] + ('A' if k[30] != 'A' else 'B') + k[31:]
    with pytest.raises(L.InvalidKey):
        L.decode(flipped, PUB)


@pytest.mark.parametrize('bad', ['', 'hello', 'TXL1.abc.def', 'TXL2.' + make_key()[5:], make_key(priv=Ed25519PrivateKey.generate())])
def test_garbage_or_foreign_key_rejected(bad):
    with pytest.raises(L.InvalidKey):
        L.decode(bad, PUB)


def test_no_public_key_rejects_everything():
    with pytest.raises(L.InvalidKey):
        L.decode(make_key(), '')


def test_one_year():
    assert L.one_year(date(2026, 12, 25)) == date(2027, 12, 24)
    assert L.one_year(date(2027, 12, 25)) == date(2028, 12, 24)
    assert L.one_year(date(2028, 2, 29)) == date(2029, 2, 28)


# ---- timeline ----

def test_active():
    s = st(UNTIL - timedelta(days=100), make_key())
    assert (s.state, s.days_left, s.licensed, s.key_id) == (L.ACTIVE, 100, True, 'K-2026-0001')
    assert st(UNTIL - timedelta(days=30), make_key()).state == L.ACTIVE


def test_expiring():
    s = st(UNTIL - timedelta(days=20), make_key())
    assert (s.state, s.days_left) == (L.EXPIRING, 20)
    assert 'in 20 days' in s.message
    assert st(UNTIL - timedelta(days=29), make_key()).state == L.EXPIRING  # the last 30 days ...
    assert st(UNTIL, make_key()).state == L.EXPIRING                       # ... up to and including expiry


def test_grace():
    s = st(UNTIL + timedelta(days=5), make_key())
    assert (s.state, s.days_left) == (L.GRACE, 10)
    assert st(UNTIL + timedelta(days=15), make_key()).state == L.GRACE


def test_read_only_after_grace():
    s = st(UNTIL + timedelta(days=16), make_key())
    assert s.state == L.READ_ONLY and s.read_only and 'expired on 24-12-2027' in s.message


def test_trial():
    start = date(2026, 12, 1)
    s = st(start + timedelta(days=3), first_start=start)
    assert (s.state, s.days_left, s.licensed) == (L.TRIAL, 12, False)
    assert st(start + timedelta(days=14), first_start=start).state == L.TRIAL
    ended = st(start + timedelta(days=15), first_start=start)  # day 16
    assert ended.state == L.READ_ONLY and 'trial has ended' in ended.message


def test_key_ends_trial():
    start = date(2026, 12, 1)
    assert st(start + timedelta(days=40), make_key(), first_start=start).state == L.ACTIVE


def test_invalid_stored_key_counts_as_no_key():
    start = date(2026, 12, 1)
    s = st(start + timedelta(days=3), make_key(priv=Ed25519PrivateKey.generate()), first_start=start)
    assert s.state == L.TRIAL and not s.licensed and 'not valid' in s.message


def test_clock_turned_back():
    s = st(date(2027, 12, 1), make_key(), last_seen=date(2028, 1, 10))
    assert s.state == L.READ_ONLY and 'PC date looks wrong' in s.message
    assert st(date(2028, 1, 9), make_key(until=date(2028, 12, 24)), last_seen=date(2028, 1, 10)).state == L.ACTIVE  # one day of slack


def test_clock_corrected():
    assert st(date(2028, 1, 10), make_key(until=date(2028, 12, 24)), last_seen=date(2028, 1, 10)).state == L.ACTIVE


def test_gstin_must_match_settings():
    s = st(UNTIL - timedelta(days=100), make_key(), gstin='33ABCDF1234F1Z5')
    assert s.state == L.READ_ONLY and '33ABCDF1234F1Z5' in s.message
    assert st(UNTIL - timedelta(days=100), make_key(), gstin=GSTIN.lower()).state == L.ACTIVE
