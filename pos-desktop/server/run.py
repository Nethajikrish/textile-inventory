"""Textile Inventory POS server.

  python run.py                      start the server (creates the database on first run)
  python run.py --backup             write a backup now and exit
  python run.py --restore FILE.zip   replace the data with a backup (stop the server first)
  python run.py --import-mysql       copy all data from the old XAMPP MySQL database (one time)
"""
import argparse
import logging
import socket
import sys
from logging.handlers import RotatingFileHandler
from pathlib import Path

from app.config import CONFIG


def setup_logging() -> None:
    fmt = logging.Formatter('%(asctime)s %(levelname)s %(name)s: %(message)s')
    file = RotatingFileHandler(Path(CONFIG['data_dir']) / 'server.log', maxBytes=2_000_000, backupCount=5, encoding='utf-8')
    file.setFormatter(fmt)
    console = logging.StreamHandler()
    console.setFormatter(fmt)
    logging.basicConfig(level=logging.INFO, handlers=[file, console])


def lan_addresses() -> list[str]:
    try:
        return sorted({a[4][0] for a in socket.getaddrinfo(socket.gethostname(), None, socket.AF_INET) if not a[4][0].startswith('127.')})
    except OSError:
        return []


def main() -> int:
    p = argparse.ArgumentParser(description='Textile Inventory POS server')
    p.add_argument('--backup', action='store_true', help='write a backup now and exit')
    p.add_argument('--restore', metavar='FILE', help='replace the data with this backup (.zip or .db); stop the server first')
    p.add_argument('--import-mysql', action='store_true', help='copy all data from the XAMPP MySQL database')
    p.add_argument('--mysql-host', default='127.0.0.1')
    p.add_argument('--mysql-port', type=int, default=3306)
    p.add_argument('--mysql-user', default='root')
    p.add_argument('--mysql-password', default='')
    p.add_argument('--mysql-db', default='textile_inventory')
    p.add_argument('--uploads', help='old backend/uploads folder, to copy product images')
    args = p.parse_args()
    setup_logging()

    from app import backup, db

    if args.restore:
        backup.restore(Path(args.restore))
        print('Restored. Start the server again.')
        return 0
    if args.import_mysql:
        from tools.import_mysql import import_all
        import_all(args.mysql_host, args.mysql_port, args.mysql_user, args.mysql_password, args.mysql_db, args.uploads)
        return 0

    if db.initialise():
        logging.info('Created a new database at %s (login admin@textile.local / Admin@123)', db.DB_PATH)
    if args.backup:
        print(backup.make_backup())
        return 0

    import uvicorn
    from app.main import app

    backup.start_scheduler()
    port = CONFIG['port']
    logging.info('Data folder: %s', CONFIG['data_dir'])
    logging.info('Counters connect to: %s', ', '.join(f'{ip}:{port}' for ip in lan_addresses()) or f'<this PC IP>:{port}')
    uvicorn.run(app, host=CONFIG['host'], port=port, log_level='warning', workers=1)
    return 0


if __name__ == '__main__':
    sys.exit(main())
