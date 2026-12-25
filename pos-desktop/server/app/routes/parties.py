"""Suppliers and customers share one shape, so one module serves both tables."""
import sqlite3

from fastapi import APIRouter, Depends, Request

from ..db import get_db, insert, row, rows, val
from ..security import CAN_WRITE, allow, current_user
from ..util import GSTIN_RE, PHONE_RE, HttpError, ok, paging, text, valid_email
from . import json_body

router = APIRouter()
TABLES = ('suppliers', 'customers')


def _check(table: str):
    if table not in TABLES:
        raise HttpError('Route not found', 404)


def _may_write(table: str, method: str, user: dict):
    # Staff may add/edit customers while invoicing; everything else needs Admin/Manager.
    allow(user, ('Admin', 'Manager', 'Staff') if table == 'customers' and method != 'DELETE' else CAN_WRITE)


def _validated(body: dict) -> dict:
    d = {f: (text(body.get(f)) or None) for f in ('name', 'phone', 'email', 'gstin', 'address')}
    if d['gstin']:
        d['gstin'] = d['gstin'].upper()
    errors = {}
    if not d['name']:
        errors['name'] = 'Name is required'
    if d['email'] and not valid_email(d['email']):
        errors['email'] = 'Invalid email'
    if d['gstin'] and not GSTIN_RE.match(d['gstin']):
        errors['gstin'] = 'Invalid GSTIN (15 characters, e.g. 33ABCDE1234F1Z5)'
    if d['phone'] and not PHONE_RE.match(d['phone']):
        errors['phone'] = 'Invalid phone number'
    if errors:
        raise HttpError('. '.join(errors.values()), 422, errors)
    return d


def _register(table: str) -> None:
    def index(request: Request, _=Depends(current_user), conn=Depends(get_db)):
        q = request.query_params
        if q.get('all'):
            return ok(rows(conn, f'SELECT id, name, phone, gstin FROM {table} ORDER BY name'))
        page, per, offset = paging(q)
        where, params = '1 = 1', []
        if search := text(q.get('search')):
            where = '(name LIKE ? OR phone LIKE ? OR email LIKE ? OR gstin LIKE ?)'
            params = [f'%{search}%'] * 4
        total = val(conn, f'SELECT COUNT(*) FROM {table} WHERE {where}', params)
        items = rows(conn, f'SELECT * FROM {table} WHERE {where} ORDER BY name LIMIT {per} OFFSET {offset}', params)
        return ok({'items': items, 'total': total, 'page': page, 'per_page': per})

    def show(pid: int, _=Depends(current_user), conn=Depends(get_db)):
        r = row(conn, f'SELECT * FROM {table} WHERE id = ?', (pid,))
        if not r:
            raise HttpError('Not found', 404)
        return ok(r)

    def store(body: dict = Depends(json_body), user=Depends(current_user), conn=Depends(get_db)):
        _may_write(table, 'POST', user)
        d = _validated(body)
        new_id = insert(conn, f'INSERT INTO {table} (name, phone, email, gstin, address) VALUES (?, ?, ?, ?, ?)', list(d.values()))
        return ok({'id': new_id}, 'Created')

    def update(pid: int, body: dict = Depends(json_body), user=Depends(current_user), conn=Depends(get_db)):
        _may_write(table, 'PUT', user)
        d = _validated(body)
        conn.execute(f'UPDATE {table} SET name = ?, phone = ?, email = ?, gstin = ?, address = ? WHERE id = ?', (*d.values(), pid))
        return ok(None, 'Updated')

    def destroy(pid: int, user=Depends(current_user), conn=Depends(get_db)):
        _may_write(table, 'DELETE', user)
        try:
            conn.execute(f'DELETE FROM {table} WHERE id = ?', (pid,))
        except sqlite3.IntegrityError:
            raise HttpError('Has purchases or sales on record and cannot be deleted', 409)
        return ok(None, 'Deleted')

    router.add_api_route(f'/{table}', index, methods=['GET'])
    router.add_api_route(f'/{table}/{{pid}}', show, methods=['GET'])
    router.add_api_route(f'/{table}', store, methods=['POST'], status_code=201)
    router.add_api_route(f'/{table}/{{pid}}', update, methods=['PUT'])
    router.add_api_route(f'/{table}/{{pid}}', destroy, methods=['DELETE'])


for _t in TABLES:
    _register(_t)
