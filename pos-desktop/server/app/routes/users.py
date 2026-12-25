"""Users, roles and company settings."""
import re
import sqlite3

from fastapi import APIRouter, Depends

from .. import licence
from ..db import get_db, insert, rows, val
from ..security import admin, hash_password
from ..util import GSTIN_RE, PHONE_RE, HttpError, ok, text, to_int, valid_email
from . import json_body

router = APIRouter()

SETTINGS = ['company_name', 'building_no', 'street', 'city', 'district', 'state', 'pincode', 'phone', 'email', 'gstin', 'barcode_prefix']


def all_settings(conn) -> dict:
    stored = {r['skey']: r['svalue'] for r in rows(conn, 'SELECT skey, svalue FROM settings')}
    out = {f: stored.get(f) or '' for f in SETTINGS}
    if not out['company_name']:
        out['company_name'] = 'Textile Inventory'
    return out


@router.get('/settings')
def show_settings(conn=Depends(get_db)):  # public: the login screen shows the company name
    return ok(all_settings(conn))


@router.put('/settings')
def update_settings(body: dict = Depends(json_body), _=Depends(admin), conn=Depends(get_db)):
    d = {f: text(body.get(f)) for f in SETTINGS}
    d['gstin'] = d['gstin'].upper()
    d['barcode_prefix'] = d['barcode_prefix'].upper()
    errors = {}
    if not d['company_name']:
        errors['company_name'] = 'Company name is required'
    if d['pincode'] and not re.fullmatch(r'[0-9]{6}', d['pincode']):
        errors['pincode'] = 'PIN code must be 6 digits'
    if d['phone'] and not PHONE_RE.match(d['phone']):
        errors['phone'] = 'Invalid phone number'
    if d['email'] and not valid_email(d['email']):
        errors['email'] = 'Invalid email'
    if d['gstin'] and not GSTIN_RE.match(d['gstin']):
        errors['gstin'] = 'Invalid GSTIN (15 characters, e.g. 33ABCDE1234F1Z5)'
    if not re.fullmatch(r'[A-Z0-9]{0,6}', d['barcode_prefix']):
        errors['barcode_prefix'] = 'Barcode prefix: up to 6 letters/digits'
    if errors:
        raise HttpError('. '.join(errors.values()), 422, errors)
    stored_gstin = (val(conn, "SELECT svalue FROM settings WHERE skey = 'gstin'") or '').upper()
    if d['gstin'] != stored_gstin and licence.current(conn).licensed:
        msg = ('The GSTIN is locked while an activation key is installed. To change it, ask your vendor for a key for the new '
               'GSTIN and enter both under Settings, Licence.')
        raise HttpError(msg, 422, {'gstin': msg})
    conn.executemany('INSERT INTO settings (skey, svalue) VALUES (?, ?) ON CONFLICT(skey) DO UPDATE SET svalue = excluded.svalue', list(d.items()))
    return ok(all_settings(conn), 'Company details saved')


@router.get('/roles')
def roles(_=Depends(admin), conn=Depends(get_db)):
    return ok(rows(conn, 'SELECT id, name FROM roles ORDER BY id'))


@router.get('/users')
def list_users(_=Depends(admin), conn=Depends(get_db)):
    return ok(rows(conn, '''SELECT u.id, u.name, u.email, u.role_id, r.name AS role, u.is_active, u.created_at
                            FROM users u JOIN roles r ON r.id = u.role_id ORDER BY u.name'''))


def _validated(body: dict, is_new: bool) -> dict:
    d = {
        'name': text(body.get('name')),
        'email': text(body.get('email')),
        'role_id': to_int(body.get('role_id')),
        'is_active': 1 if ('is_active' not in body or body.get('is_active')) else 0,
        'password': str(body.get('password') or ''),
    }
    errors = {}
    if not d['name']:
        errors['name'] = 'Name is required'
    if not valid_email(d['email']):
        errors['email'] = 'Valid email is required'
    if d['role_id'] <= 0:
        errors['role_id'] = 'Role is required'
    if (is_new or d['password']) and len(d['password']) < 8:
        errors['password'] = 'Password must be at least 8 characters'
    if errors:
        raise HttpError('. '.join(errors.values()), 422, errors)
    return d


@router.post('/users', status_code=201)
def create_user(body: dict = Depends(json_body), _=Depends(admin), conn=Depends(get_db)):
    d = _validated(body, True)
    try:
        uid = insert(conn, 'INSERT INTO users (name, email, role_id, is_active, password_hash) VALUES (?, ?, ?, ?, ?)',
                     (d['name'], d['email'], d['role_id'], d['is_active'], hash_password(d['password'])))
    except sqlite3.IntegrityError:
        raise HttpError('Email already in use, or invalid role', 409)
    return ok({'id': uid}, 'User created')


@router.put('/users/{uid}')
def update_user(uid: int, body: dict = Depends(json_body), me=Depends(admin), conn=Depends(get_db)):
    d = _validated(body, False)
    admin_role = val(conn, "SELECT id FROM roles WHERE name = 'Admin'")
    if uid == me['id'] and (not d['is_active'] or d['role_id'] != admin_role):
        raise HttpError('You cannot deactivate yourself or remove your own Admin role')
    sql = 'UPDATE users SET name = ?, email = ?, role_id = ?, is_active = ?'
    params = [d['name'], d['email'], d['role_id'], d['is_active']]
    if d['password']:
        sql += ', password_hash = ?'
        params.append(hash_password(d['password']))
    try:
        conn.execute(sql + ' WHERE id = ?', (*params, uid))
    except sqlite3.IntegrityError:
        raise HttpError('Email already in use, or invalid role', 409)
    return ok(None, 'User updated')
