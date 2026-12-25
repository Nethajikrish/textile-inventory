"""AMC licence status and activation-key install."""
from datetime import date

from fastapi import APIRouter, Depends

from .. import licence
from ..db import get_db, tx, val
from ..security import admin, current_user
from ..util import GSTIN_RE, HttpError, ok, text
from . import json_body

router = APIRouter()


@router.get('/licence')
def show(_=Depends(current_user)):
    return ok(licence.current().as_dict())


@router.post('/licence')
def install(body: dict = Depends(json_body), _=Depends(admin), conn=Depends(get_db)):
    """Installs a key. With `gstin`, also changes the shop's GSTIN (the only way to change it once licensed);
    the key must be issued for that GSTIN."""
    key = ''.join(text(body.get('key')).split())
    if not key:
        raise HttpError('Paste the activation key', 422, {'key': 'Required'})
    try:
        p = licence.decode(key)
    except licence.InvalidKey:
        raise HttpError('This activation key is not valid. Check that the whole key was pasted, starting with TXL1.', 422, {'key': 'Invalid'})

    stored = (val(conn, "SELECT svalue FROM settings WHERE skey = 'gstin'") or '').upper()
    new = text(body.get('gstin')).upper()
    if new and not GSTIN_RE.match(new):
        raise HttpError('Invalid GSTIN (15 characters, e.g. 33ABCDE1234F1Z5)', 422, {'gstin': 'Invalid'})
    target = new or stored
    if not target:
        raise HttpError('Enter the shop GSTIN in Company Settings first, then activate.', 422, {'gstin': 'Required'})
    if p['gstin'] != target:
        where = 'you entered' if new else 'Company Settings has'
        raise HttpError(f'This key is for GSTIN {p["gstin"]}, but {where} {target}. Ask your vendor for a key for {target}.', 422,
                        {'key': 'Wrong GSTIN'})

    current = licence.load_row(conn)
    if current.get('key'):
        try:
            old_until = licence.decode(current['key'])['valid_until']
        except licence.InvalidKey:
            old_until = None
        if old_until and p['valid_until'] < old_until:
            raise HttpError(f'This key expires on {licence.dmy(date.fromisoformat(p["valid_until"]))}, earlier than the current '
                            f'licence ({licence.dmy(date.fromisoformat(old_until))}). It was not installed.', 422, {'key': 'Older key'})

    with tx(conn):
        conn.execute('UPDATE licence SET key = ? WHERE id = 1', (key,))
        if target != stored:
            conn.execute("INSERT INTO settings (skey, svalue) VALUES ('gstin', ?) ON CONFLICT(skey) DO UPDATE SET svalue = excluded.svalue", (target,))
    licence.clear_cache()
    s = licence.current(conn)
    return ok(s.as_dict(), f'Activation key installed. {s.message}')
