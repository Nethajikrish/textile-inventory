"""One-time copy of every table from the old MySQL (XAMPP) database into the new SQLite database.

Ids are kept, so invoices, ledger entries and links all stay intact. The SQLite database must be
new (no sales yet): the importer refuses to overwrite one that already has bills.
"""
import logging
import shutil
from datetime import date, datetime, time, timedelta
from decimal import Decimal
from pathlib import Path

from app import db

log = logging.getLogger('import')

# Parents before children, so foreign keys hold during the copy.
TABLES = ['roles', 'users', 'categories', 'units', 'brands', 'counters', 'suppliers', 'customers', 'products',
          'purchases', 'purchase_items', 'sales', 'sale_items', 'sale_payments', 'sale_returns', 'sale_return_items',
          'quotations', 'quotation_items', 'stock_ledger', 'settings']
# Tables added by later MySQL migrations; skipped when the MySQL database has not had that migration
# (sale_payments: database/migrations/009_sale_payments.sql).
OPTIONAL = {'sale_payments'}


def _value(v):
    if isinstance(v, Decimal):
        return float(v)
    if isinstance(v, datetime):
        return v.strftime('%Y-%m-%d %H:%M:%S')
    if isinstance(v, date):
        return v.isoformat()
    if isinstance(v, timedelta):  # MySQL TIME columns
        s = int(v.total_seconds())
        return f'{s // 3600:02d}:{s % 3600 // 60:02d}:{s % 60:02d}'
    if isinstance(v, time):
        return v.strftime('%H:%M:%S')
    if isinstance(v, (bytes, bytearray)):
        return v.decode('utf-8', 'replace')
    return v


def import_all(host: str, port: int, user: str, password: str, database: str, uploads: str | None) -> None:
    try:
        import pymysql
    except ImportError:
        raise SystemExit('Install the MySQL driver first:  pip install pymysql')

    db.initialise()
    lite = db.connect()
    if db.val(lite, 'SELECT COUNT(*) FROM sales'):
        raise SystemExit('The new database already has bills; import only into a fresh database.')

    my = pymysql.connect(host=host, port=port, user=user, password=password, database=database, charset='utf8mb4')
    try:
        cur = my.cursor()
        lite_cols = {t: [r['name'] for r in db.rows(lite, f'PRAGMA table_info({t})')] for t in TABLES}
        lite.execute('PRAGMA foreign_keys = OFF')
        with db.tx(lite):
            for t in reversed(TABLES):
                lite.execute(f'DELETE FROM {t}')
            lite.execute('DELETE FROM sqlite_sequence')
            for t in TABLES:
                if t in OPTIONAL and not cur.execute('SHOW TABLES LIKE %s', (t,)):
                    log.info('%-18s not in MySQL (migration not applied), skipped', t)
                    continue
                cur.execute(f'SELECT * FROM `{t}`')
                mcols = [d[0] for d in cur.description]
                cols = [c for c in mcols if c in lite_cols[t]]
                idx = [mcols.index(c) for c in cols]
                data = [[_value(r[i]) for i in idx] for r in cur.fetchall()]
                if data:
                    lite.executemany(f"INSERT INTO {t} ({', '.join(cols)}) VALUES ({', '.join('?' * len(cols))})", data)
                log.info('%-18s %6d rows', t, len(data))
        problems = db.rows(lite, 'PRAGMA foreign_key_check')
        lite.execute('PRAGMA foreign_keys = ON')
        if problems:
            log.warning('%d rows point at missing records (kept as they were in MySQL): %s', len(problems), problems[:5])
    finally:
        my.close()
        lite.close()

    if uploads:
        src = Path(uploads) / 'products'
        dst = Path(db.DB_PATH).parent / 'uploads' / 'products'
        dst.mkdir(parents=True, exist_ok=True)
        n = 0
        for f in src.glob('*.*'):
            shutil.copy2(f, dst / f.name)
            n += 1
        log.info('Copied %d product images', n)
    log.info('Import finished.')
