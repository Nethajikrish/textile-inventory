"""Server settings, kept in <data dir>/config.json and created with safe defaults on first run."""
import json
import os
import secrets
from pathlib import Path

DEFAULTS = {
    'host': '0.0.0.0',          # listen on the shop network so the counter PCs can connect
    'port': 8765,
    'backup_dir': '',           # empty = <data dir>/backups
    'backup_time': '21:00',     # daily backup time; a missed one runs at the next start
    'keep_daily': 30,           # newest backups always kept ...
    'keep_months': 12,          # ... plus the first backup of each of these months
}


def data_dir() -> Path:
    d = os.environ.get('TEXTILE_POS_DATA') or os.path.join(os.environ.get('PROGRAMDATA', str(Path.home())), 'TextileInventoryPOS')
    p = Path(d)
    p.mkdir(parents=True, exist_ok=True)
    return p


def load() -> dict:
    path = data_dir() / 'config.json'
    cfg = {}
    if path.exists():
        cfg = json.loads(path.read_text(encoding='utf-8'))
    changed = False
    for k, v in DEFAULTS.items():
        if k not in cfg:
            cfg[k] = v
            changed = True
    if not cfg.get('jwt_secret'):
        cfg['jwt_secret'] = secrets.token_urlsafe(48)
        changed = True
    if changed:
        path.write_text(json.dumps(cfg, indent=2), encoding='utf-8')
    cfg['jwt_ttl'] = 60 * 60 * 8  # 8 hours, as before
    cfg['data_dir'] = str(data_dir())
    if not cfg['backup_dir']:
        cfg['backup_dir'] = str(data_dir() / 'backups')
    return cfg


CONFIG = load()
