"""SQLite access. One connection per request; writes run in BEGIN IMMEDIATE transactions,
which serialise them across all counters (this replaces MySQL's SELECT ... FOR UPDATE)."""
import logging
import sqlite3
from contextlib import contextmanager
from pathlib import Path

from .config import CONFIG

DB_PATH = Path(CONFIG['data_dir']) / 'textile_inventory.db'
SCHEMA = Path(__file__).with_name('schema.sql')
log = logging.getLogger('db')

# Default login: admin@textile.local / Admin@123 (same bcrypt hash as the PHP app; change it after first login)
ADMIN_HASH = '$2y$10$m9zYW3tf56wrJmpJjoo4TuTgYYe/ZaZF4LQs6nr.Rh2Yg6SvY7tlW'


def _dict_row(cur, row):
    return {d[0]: row[i] for i, d in enumerate(cur.description)}


def connect(path: Path | None = None) -> sqlite3.Connection:
    conn = sqlite3.connect(str(path or DB_PATH), timeout=30, isolation_level=None, check_same_thread=False)
    conn.row_factory = _dict_row
    conn.execute('PRAGMA foreign_keys = ON')
    conn.execute('PRAGMA busy_timeout = 30000')
    return conn


def get_db():
    """FastAPI dependency."""
    conn = connect()
    try:
        yield conn
    finally:
        conn.close()


@contextmanager
def tx(conn: sqlite3.Connection):
    """Runs the block in a write transaction; rolls back on any exception and re-raises it."""
    conn.execute('BEGIN IMMEDIATE')
    try:
        yield conn
        conn.execute('COMMIT')
    except BaseException:
        conn.execute('ROLLBACK')
        raise


def rows(conn, sql: str, params=()) -> list[dict]:
    return conn.execute(sql, params).fetchall()


def row(conn, sql: str, params=()) -> dict | None:
    return conn.execute(sql, params).fetchone()


def val(conn, sql: str, params=()):
    r = conn.execute(sql, params).fetchone()
    return None if r is None else next(iter(r.values()))


def insert(conn, sql: str, params=()) -> int:
    return conn.execute(sql, params).lastrowid


# Upgrades for databases created by an older version. schema.sql always holds the latest full schema (for a new
# database) and its schema_version row must equal the highest key here. Each entry runs in one transaction together
# with the version bump, so an upgrade is either fully applied or not at all. Never edit a shipped entry: add one.
MIGRATIONS: dict[int, list[str]] = {
    # 2: payment methods on sales invoices (split payments allowed)
    2: [
        """CREATE TABLE IF NOT EXISTS sale_payments (
             id INTEGER PRIMARY KEY AUTOINCREMENT,
             sale_id INTEGER NOT NULL REFERENCES sales(id) ON DELETE CASCADE,
             mode TEXT NOT NULL CHECK (mode IN ('cash','upi','card','bank')),
             amount REAL NOT NULL CHECK (amount > 0),
             reference TEXT,
             created_at TEXT DEFAULT (datetime('now','localtime'))
           )""",
        'CREATE INDEX IF NOT EXISTS idx_payment_sale ON sale_payments(sale_id)',
    ],
    # 3: AMC licence; an upgraded database starts its 15-day trial on the upgrade day
    3: [
        """CREATE TABLE IF NOT EXISTS licence (
             id INTEGER PRIMARY KEY CHECK (id = 1),
             key TEXT,
             first_start TEXT NOT NULL,
             last_seen TEXT NOT NULL
           )""",
        "INSERT OR IGNORE INTO licence (id, first_start, last_seen) VALUES (1, date('now','localtime'), date('now','localtime'))",
    ],
}
LATEST_VERSION = max(MIGRATIONS)


def schema_version(conn) -> int:
    return val(conn, 'SELECT MAX(version) FROM schema_version') or 1


def migrate(conn, path: Path | None = None) -> list[int]:
    """Brings an existing database up to LATEST_VERSION. Returns the versions applied.
    The live database is backed up first; if that backup fails, nothing is changed."""
    pending = [v for v in sorted(MIGRATIONS) if v > schema_version(conn)]
    if not pending:
        return []
    if (path or DB_PATH) == DB_PATH:
        from . import backup  # backup imports this module
        backup.make_backup()
    for v in pending:
        with tx(conn):
            for stmt in MIGRATIONS[v]:
                conn.execute(stmt)
            conn.execute('UPDATE schema_version SET version = ?', (v,))
        log.info('Database upgraded to version %s', v)
    return pending


def initialise(path: Path | None = None) -> bool:
    """Creates the database with seed data if it does not exist yet, or upgrades an older one.
    Returns True when it was created."""
    path = path or DB_PATH
    conn = connect(path)
    try:
        conn.execute('PRAGMA journal_mode = WAL')  # readers never block the billing counters
        if val(conn, "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'products'"):
            migrate(conn, path)
            return False
        conn.executescript(SCHEMA.read_text(encoding='utf-8'))
        with tx(conn):
            conn.executemany('INSERT INTO settings (skey, svalue) VALUES (?, ?)', [
                ('company_name', 'Textile Inventory'), ('building_no', ''), ('street', ''), ('city', ''),
                ('district', ''), ('state', 'Tamil Nadu'), ('pincode', ''), ('phone', ''), ('email', ''),
                ('gstin', ''), ('barcode_prefix', 'J'),
            ])
            conn.executemany('INSERT INTO roles (name) VALUES (?)', [('Admin',), ('Manager',), ('Staff',)])
            conn.execute('INSERT INTO users (name, email, password_hash, role_id) VALUES (?, ?, ?, 1)',
                         ('Administrator', 'admin@textile.local', ADMIN_HASH))
            conn.executemany('INSERT INTO categories (name) VALUES (?)',
                             [(n,) for n in ('Cotton', 'Silk', 'Polyester', 'Linen', 'Wool', 'Blended')])
            conn.executemany('INSERT INTO units (name, short_name) VALUES (?, ?)',
                             [('Meter', 'm'), ('Kilogram', 'kg'), ('Roll', 'roll'), ('Piece', 'pc')])
            conn.execute("INSERT INTO counters (name) VALUES ('Counter 1')")
        return True
    finally:
        conn.close()
