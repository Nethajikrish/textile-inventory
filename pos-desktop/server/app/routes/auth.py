from fastapi import APIRouter, Depends

from ..db import get_db, row, val
from ..security import current_user, hash_password, jwt_encode, verify_password
from ..util import HttpError, ok, text
from . import json_body

router = APIRouter()


@router.post('/login')
def login(body: dict = Depends(json_body), conn=Depends(get_db)):
    email, password = text(body.get('email')), str(body.get('password') or '')
    if not email or not password:
        raise HttpError('Email and password are required')
    u = row(conn, '''SELECT u.id, u.name, u.email, u.password_hash, r.name AS role
                     FROM users u JOIN roles r ON r.id = u.role_id WHERE u.email = ? AND u.is_active = 1''', (email,))
    if not u or not verify_password(password, u['password_hash']):
        raise HttpError('Invalid credentials', 401)
    token = jwt_encode({'id': u['id'], 'name': u['name'], 'role': u['role']})
    return ok({'token': token, 'user': {'id': u['id'], 'name': u['name'], 'email': u['email'], 'role': u['role']}}, 'Login successful')


@router.get('/me')
def me(user=Depends(current_user)):
    return ok(user)


@router.post('/me/password')
def change_password(body: dict = Depends(json_body), user=Depends(current_user), conn=Depends(get_db)):
    current, new = str(body.get('current_password') or ''), str(body.get('new_password') or '')
    if len(new) < 8:
        raise HttpError('New password must be at least 8 characters')
    h = val(conn, 'SELECT password_hash FROM users WHERE id = ?', (user['id'],))
    if not h or not verify_password(current, h):
        raise HttpError('Current password is incorrect')
    conn.execute('UPDATE users SET password_hash = ? WHERE id = ?', (hash_password(new), user['id']))
    return ok(None, 'Password changed')
