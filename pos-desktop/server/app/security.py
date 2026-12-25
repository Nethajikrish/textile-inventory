"""HS256 JWT (no external library, like the PHP app), bcrypt passwords and the auth dependency."""
import base64
import hashlib
import hmac
import json
import time

import bcrypt
from fastapi import Depends, Request

from .config import CONFIG
from .db import get_db, val
from .util import HttpError

CAN_WRITE = ('Admin', 'Manager')


def _b64(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b'=').decode()


def _b64d(s: str) -> bytes:
    return base64.urlsafe_b64decode(s + '=' * (-len(s) % 4))


def _sign(msg: str) -> str:
    return _b64(hmac.new(CONFIG['jwt_secret'].encode(), msg.encode(), hashlib.sha256).digest())


def jwt_encode(payload: dict) -> str:
    now = int(time.time())
    payload = {**payload, 'iat': now, 'exp': now + CONFIG['jwt_ttl']}
    h = _b64(json.dumps({'alg': 'HS256', 'typ': 'JWT'}, separators=(',', ':')).encode())
    p = _b64(json.dumps(payload, separators=(',', ':')).encode())
    return f'{h}.{p}.{_sign(f"{h}.{p}")}'


def jwt_decode(token: str) -> dict | None:
    parts = token.split('.')
    if len(parts) != 3:
        return None
    h, p, s = parts
    if not hmac.compare_digest(_sign(f'{h}.{p}'), s):
        return None
    try:
        payload = json.loads(_b64d(p))
    except ValueError:
        return None
    if not isinstance(payload, dict) or payload.get('exp', 0) < time.time():
        return None
    return payload


def hash_password(pw: str) -> str:
    return bcrypt.hashpw(pw.encode(), bcrypt.gensalt(10)).decode()


def verify_password(pw: str, hashed: str) -> bool:
    # PHP writes $2y$ hashes; bcrypt treats $2y$ and $2b$ the same.
    try:
        return bcrypt.checkpw(pw.encode(), hashed.replace('$2y$', '$2b$', 1).encode())
    except ValueError:
        return False


def current_user(request: Request, conn=Depends(get_db)) -> dict:
    header = request.headers.get('authorization', '')
    if not header.lower().startswith('bearer '):
        raise HttpError('Unauthorized', 401)
    user = jwt_decode(header[7:].strip())
    if not user:
        raise HttpError('Invalid or expired token', 401)
    # Re-check the account so deactivation and role changes apply immediately.
    role = val(conn, 'SELECT r.name FROM users u JOIN roles r ON r.id = u.role_id WHERE u.id = ? AND u.is_active = 1', (user.get('id'),))
    if not role:
        raise HttpError('Account is disabled', 401)
    user['role'] = role
    return user


def allow(user: dict, roles) -> None:
    if user['role'] not in roles:
        raise HttpError('Forbidden', 403)


def writer(user: dict = Depends(current_user)) -> dict:
    allow(user, CAN_WRITE)
    return user


def admin(user: dict = Depends(current_user)) -> dict:
    allow(user, ('Admin',))
    return user
