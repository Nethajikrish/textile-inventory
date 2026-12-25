"""Vendor-only tool: creates the licence key pair and issues AMC activation keys. NEVER ship this folder.

  python licence_tool.py init
  python licence_tool.py issue --gstin 33ABCDE1234F1Z5 --shop "Sri Textiles"             (new shop: one year from today)
  python licence_tool.py issue --gstin 33ABCDE1234F1Z5 --shop "Sri Textiles" --from 2027-12-24
                                                         (renewal: one year after the current expiry date)
  python licence_tool.py issue --gstin 33NEWGS1234F1Z5 --shop "Sri Textiles" --until 2027-12-24
                                                         (GSTIN change: same expiry date, new GSTIN)
  python licence_tool.py verify <key>

Uses the same key format code as the server (pos-desktop/server/app/licence.py).
Needs:  pip install cryptography
"""
import argparse
import csv
import re
import sys
from datetime import date, timedelta
from pathlib import Path

HERE = Path(__file__).resolve().parent
SERVER = HERE.parent / 'server'
sys.path.insert(0, str(SERVER))
from app import licence  # noqa: E402

from cryptography.hazmat.primitives import serialization  # noqa: E402
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey  # noqa: E402

GSTIN_RE = re.compile(r'^[0-9]{2}[A-Z]{5}[0-9]{4}[A-Z][1-9A-Z]Z[0-9A-Z]$')
LOG_FIELDS = ['key_id', 'gstin', 'shop', 'issued', 'valid_until', 'key']
# Folders that get packaged and shipped to shops. The private key must never sit inside them.
SHIPPED = [HERE.parent / 'server', HERE.parent / 'app', HERE.parent / 'client-installer', HERE.parent / 'packages']


def fail(msg: str) -> None:
    print(f'Error: {msg}', file=sys.stderr)
    sys.exit(1)


def check_location(path: Path) -> None:
    p = path.resolve()
    for d in SHIPPED:
        if p.is_relative_to(d.resolve()):
            fail(f'{p} is inside {d}, which is packaged for customers. Keep the private key outside it.')


def public_b64(priv: Ed25519PrivateKey) -> str:
    raw = priv.public_key().public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)
    return licence._b64(raw)


def load_private(path: Path) -> Ed25519PrivateKey:
    check_location(path)
    if not path.exists():
        fail(f'{path} not found. Run "init" once, or pass --key with the path of your backed-up private.pem.')
    key = serialization.load_pem_private_key(path.read_bytes(), password=None)
    if not isinstance(key, Ed25519PrivateKey):
        fail(f'{path} is not an Ed25519 private key')
    return key


def cmd_init(a) -> None:
    path = Path(a.key)
    check_location(path)
    if path.exists():
        fail(f'{path} already exists. Delete it only if you are sure: keys issued with it could no longer be renewed.')
    priv = Ed25519PrivateKey.generate()
    path.write_bytes(priv.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                                        serialization.NoEncryption()))
    print(f'Private key written to {path.resolve()}')
    print()
    print('Paste this line into pos-desktop/server/app/licence.py, replacing the PUBLIC_KEY line, then rebuild:')
    print(f"PUBLIC_KEY = '{public_b64(priv)}'")
    print()
    print('BACK UP private.pem NOW: keep two offline copies (for example a pen drive and a password manager).')
    print('If it is lost, no customer can be renewed without shipping a new server build to every shop.')
    print('Never put it in a shared, cloud-synced or project folder, and never send it to anyone.')


def parse_day(s: str, name: str) -> date:
    try:
        return date.fromisoformat(s)
    except ValueError:
        fail(f'{name} must be a date like 2027-12-24')


def next_key_id(log: Path, today: date) -> str:
    n = 0
    if log.exists():
        with log.open(newline='', encoding='utf-8') as f:
            n = sum(1 for r in csv.DictReader(f) if r.get('key_id', '').startswith(f'K-{today.year}-'))
    return f'K-{today.year}-{n + 1:04d}'


def cmd_issue(a) -> None:
    priv = load_private(Path(a.key))
    gstin = a.gstin.strip().upper()
    if not GSTIN_RE.match(gstin):
        fail(f'{gstin} is not a valid GSTIN (15 characters, e.g. 33ABCDE1234F1Z5)')
    shop = a.shop.strip()
    if not shop:
        fail('--shop is required')
    today = date.today()
    if a.until:
        until = parse_day(a.until, '--until')
    elif a.from_:
        until = licence.one_year(parse_day(a.from_, '--from') + timedelta(days=1))
    else:
        until = licence.one_year(today)
    if until < today:
        fail(f'the key would already have expired ({until})')
    log = Path(a.log)
    payload = {'v': 1, 'gstin': gstin, 'shop': shop, 'issued': today.isoformat(), 'valid_until': until.isoformat(),
               'max_counters': None, 'key_id': next_key_id(log, today)}
    key = licence.encode(payload, priv)
    licence.decode(key, public_b64(priv))  # self-check
    new = not log.exists()
    with log.open('a', newline='', encoding='utf-8') as f:
        w = csv.DictWriter(f, LOG_FIELDS)
        if new:
            w.writeheader()
        w.writerow({**{k: payload[k] for k in LOG_FIELDS if k in payload}, 'key': key})
    print(f'{payload["key_id"]}  {shop}  GSTIN {gstin}  valid until {licence.dmy(until)}')
    print()
    print(key)
    if licence.PUBLIC_KEY and licence.PUBLIC_KEY != public_b64(priv):
        print('\nWARNING: this private key does not match PUBLIC_KEY in server/app/licence.py; the server will reject it.')


def cmd_verify(a) -> None:
    priv = load_private(Path(a.key))
    try:
        p = licence.decode(a.licence_key, public_b64(priv))
    except licence.InvalidKey as e:
        fail(f'not a valid key ({e})')
    for k in ('key_id', 'shop', 'gstin', 'issued', 'valid_until', 'max_counters'):
        print(f'{k:13} {p.get(k)}')


def main() -> None:
    ap = argparse.ArgumentParser(description='Issue AMC activation keys for the Textile Inventory desktop version.')
    ap.add_argument('--key', default=str(HERE / 'private.pem'), help='private key file (default: private.pem here)')
    ap.add_argument('--log', default=str(HERE / 'issued_keys.csv'), help='log of issued keys (default: issued_keys.csv here)')
    sub = ap.add_subparsers(dest='cmd', required=True)
    sub.add_parser('init', help='create the key pair (once)')
    i = sub.add_parser('issue', help='issue a key')
    i.add_argument('--gstin', required=True)
    i.add_argument('--shop', required=True)
    g = i.add_mutually_exclusive_group()
    g.add_argument('--from', dest='from_', metavar='DATE', help='renewal: the current expiry date; the new year starts the day after')
    g.add_argument('--until', metavar='DATE', help='exact expiry date (GSTIN change: keep the current one)')
    v = sub.add_parser('verify', help='check a key')
    v.add_argument('licence_key')
    a = ap.parse_args()
    {'init': cmd_init, 'issue': cmd_issue, 'verify': cmd_verify}[a.cmd](a)


if __name__ == '__main__':
    main()
