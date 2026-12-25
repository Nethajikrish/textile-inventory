"""Daily database backup: online SQLite copy -> integrity check -> zip -> tidy old backups.
Same rules as scripts/backup-database.ps1: one backup per day at backup_time (a missed one runs at the
next start), the newest keep_daily kept plus the first of each of the last keep_months months."""
import logging
import re
import sqlite3
import tempfile
import threading
import time
import zipfile
from datetime import date, datetime, timedelta
from pathlib import Path

from .config import CONFIG
from .db import DB_PATH

log = logging.getLogger('backup')
NAME_RE = re.compile(r'^textile_inventory_(\d{4}-\d{2}-\d{2}_\d{4})\.zip$')
_lock = threading.Lock()


def backup_dir() -> Path:
    d = Path(CONFIG['backup_dir'])
    d.mkdir(parents=True, exist_ok=True)
    return d


def list_backups() -> list[tuple[datetime, Path]]:
    out = []
    for f in backup_dir().iterdir():
        m = NAME_RE.match(f.name)
        if m:
            out.append((datetime.strptime(m.group(1), '%Y-%m-%d_%H%M'), f))
    return sorted(out, reverse=True)


def _last_slot(now: datetime) -> datetime:
    hh, mm = (int(x) for x in CONFIG['backup_time'].split(':'))
    slot = now.replace(hour=hh, minute=mm, second=0, microsecond=0)
    return slot if now >= slot else slot - timedelta(days=1)


def make_backup() -> Path:
    """Writes one backup now and returns its path. Raises on any failure; never leaves a half-written zip."""
    with _lock:
        d = backup_dir()
        stamp = datetime.now().strftime('%Y-%m-%d_%H%M')
        final = d / f'textile_inventory_{stamp}.zip'
        with tempfile.TemporaryDirectory() as tmp:
            copy = Path(tmp) / 'textile_inventory.db'
            src = sqlite3.connect(str(DB_PATH), timeout=30)
            dst = sqlite3.connect(str(copy))
            try:
                src.backup(dst)  # consistent snapshot; billing can carry on meanwhile
                result = dst.execute('PRAGMA integrity_check').fetchone()[0]
                if result != 'ok':
                    raise RuntimeError(f'Integrity check failed: {result}')
            finally:
                dst.close()
                src.close()
            pending = d / f'pending_{stamp}.zip'
            with zipfile.ZipFile(pending, 'w', zipfile.ZIP_DEFLATED) as z:
                z.write(copy, 'textile_inventory.db')
            with zipfile.ZipFile(pending) as z:
                if z.testzip() is not None:
                    raise RuntimeError('The zip does not match the database copy')
            pending.replace(final)
        _remove_old()
        log.info('Backup OK: %s (%.1f KB)', final.name, final.stat().st_size / 1024)
        return final


def _remove_old() -> None:
    all_ = list_backups()
    keep = {f for _, f in all_[:CONFIG['keep_daily']]}
    t = date.today().replace(day=1)
    y, m = t.year, t.month - (CONFIG['keep_months'] - 1)
    while m <= 0:
        y, m = y - 1, m + 12
    oldest = datetime(y, m, 1)
    first_of_month = {}
    for when, f in sorted(all_):
        if when >= oldest:
            first_of_month.setdefault(when.strftime('%Y-%m'), f)
    keep |= set(first_of_month.values())
    for _, f in all_:
        if f not in keep:
            f.unlink(missing_ok=True)
            log.info('Removed old backup %s', f.name)


def restore(zip_or_db: Path) -> None:
    """Replaces the live database with a backup. Run only while the server is stopped."""
    src = Path(zip_or_db)
    with tempfile.TemporaryDirectory() as tmp:
        if src.suffix.lower() == '.zip':
            with zipfile.ZipFile(src) as z:
                names = [n for n in z.namelist() if n.endswith('.db')]
                if not names:
                    raise RuntimeError('No .db file inside this backup')
                z.extract(names[0], tmp)
                src = Path(tmp) / names[0]
        check = sqlite3.connect(str(src))
        try:
            if check.execute('PRAGMA integrity_check').fetchone()[0] != 'ok':
                raise RuntimeError('This backup is damaged')
            if not check.execute("SELECT 1 FROM sqlite_master WHERE name = 'products'").fetchone():
                raise RuntimeError('This is not a Textile Inventory database')
        finally:
            check.close()
        if DB_PATH.exists():
            make_backup()  # safety copy of the current data first
        live = sqlite3.connect(str(DB_PATH))
        source = sqlite3.connect(str(src))
        try:
            source.backup(live)
        finally:
            source.close()
            live.close()


def start_scheduler() -> None:
    def loop():
        failed_at = 0.0
        while True:
            try:
                now = datetime.now()
                slot = _last_slot(now)
                done = any(when >= slot.replace(second=0) for when, _ in list_backups()[:1])
                if not done and time.time() - failed_at > 3600:
                    make_backup()
            except Exception:
                failed_at = time.time()
                log.exception('Backup FAILED (retrying in an hour)')
            time.sleep(300)

    threading.Thread(target=loop, name='backup', daemon=True).start()
