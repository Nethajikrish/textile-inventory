import re
import secrets
import sqlite3
from pathlib import Path

from fastapi import APIRouter, Depends, File, Request, UploadFile

from ..config import CONFIG
from ..db import get_db, insert, row, rows, tx, val
from ..security import current_user, writer
from ..stock import stock_move
from ..util import HttpError, num, ok, paging, rnd, text, to_int
from . import json_body

router = APIRouter()

SORTABLE = ('name', 'sku', 'stock_qty', 'selling_price', 'created_at')
IMAGE_MAX_BYTES = 2 * 1024 * 1024
UPLOADS = Path(CONFIG['data_dir']) / 'uploads'
(UPLOADS / 'products').mkdir(parents=True, exist_ok=True)


@router.get('/products')
def index(request: Request, _=Depends(current_user), conn=Depends(get_db)):
    q = request.query_params
    # ?all=1 returns a light list for the purchase/sale item pickers
    if q.get('all'):
        return ok(rows(conn, '''SELECT p.id, p.sku, p.barcode, p.name, p.brand, p.model, p.color, p.size, p.fabric_type, p.lot_no, p.stock_qty,
                                       p.purchase_price, p.mrp, p.selling_price, p.gst_percent, u.short_name AS unit
                                FROM products p JOIN units u ON u.id = p.unit_id WHERE p.is_active = 1 ORDER BY p.name'''))
    page, per, offset = paging(q)
    sort = q.get('sort') if q.get('sort') in SORTABLE else 'created_at'
    direction = 'ASC' if (q.get('dir') or '').upper() == 'ASC' else 'DESC'
    where, params = 'p.is_active = 1', []
    if search := text(q.get('search')):
        where += ' AND (p.name LIKE ? OR p.sku LIKE ? OR p.barcode LIKE ? OR p.brand LIKE ? OR p.model LIKE ? OR p.color LIKE ? OR p.lot_no LIKE ?)'
        params = [f'%{search}%'] * 7
    if q.get('category_id'):
        where += ' AND p.category_id = ?'
        params.append(to_int(q.get('category_id')))
    if q.get('low'):
        where += ' AND p.stock_qty <= p.min_stock'
    total = val(conn, f'SELECT COUNT(*) FROM products p WHERE {where}', params)
    items = rows(conn, f'''SELECT p.*, c.name AS category, u.short_name AS unit FROM products p
                           LEFT JOIN categories c ON c.id = p.category_id JOIN units u ON u.id = p.unit_id
                           WHERE {where} ORDER BY p.{sort} {direction}, p.id {direction} LIMIT {per} OFFSET {offset}''', params)
    return ok({'items': items, 'total': total, 'page': page, 'per_page': per})


@router.get('/products/{pid}')
def show(pid: int, _=Depends(current_user), conn=Depends(get_db)):
    r = row(conn, 'SELECT * FROM products WHERE id = ? AND is_active = 1', (pid,))
    if not r:
        raise HttpError('Product not found', 404)
    return ok(r)


COLUMNS = ['sku', 'barcode', 'name', 'brand', 'model', 'category_id', 'unit_id', 'fabric_type', 'color', 'size', 'gsm', 'width_inch',
           'lot_no', 'purchase_price', 'mrp', 'discount_type', 'discount_value', 'selling_price', 'gst_percent', 'min_stock']


@router.post('/products', status_code=201)
def store(body: dict = Depends(json_body), user=Depends(writer), conn=Depends(get_db)):
    d = _validated(body)
    opening = rnd(num(body.get('opening_stock')), 3)
    if opening < 0:
        raise HttpError('Opening stock cannot be negative')
    try:
        with tx(conn):
            pid = insert(conn, f"INSERT INTO products ({', '.join(COLUMNS)}) VALUES ({', '.join('?' * len(COLUMNS))})", [d[c] for c in COLUMNS])
            if not d['barcode']:
                _assign_barcode(conn, pid)
            # Opening stock goes through the ledger like any other movement.
            if opening > 0:
                stock_move(conn, pid, 'opening', None, opening, 0, 'Opening stock', user['id'])
    except sqlite3.IntegrityError as e:
        _duplicate(e)
    return ok({'id': pid}, 'Product created')


@router.put('/products/{pid}')
def update(pid: int, body: dict = Depends(json_body), _=Depends(writer), conn=Depends(get_db)):
    d = _validated(body)
    try:
        with tx(conn):
            conn.execute(f"UPDATE products SET {', '.join(f'{c} = ?' for c in COLUMNS)} WHERE id = ?", [*(d[c] for c in COLUMNS), pid])
            if not d['barcode']:
                _assign_barcode(conn, pid)
    except sqlite3.IntegrityError as e:
        _duplicate(e)
    return ok(None, 'Product updated')


@router.delete('/products/{pid}')
def destroy(pid: int, _=Depends(writer), conn=Depends(get_db)):
    # Soft delete keeps purchase/sale history intact.
    conn.execute('UPDATE products SET is_active = 0 WHERE id = ?', (pid,))
    return ok(None, 'Product deleted')


def _image_ext(head: bytes) -> str | None:
    if head.startswith(b'\xff\xd8\xff'):
        return 'jpg'
    if head.startswith(b'\x89PNG\r\n\x1a\n'):
        return 'png'
    if head[:4] == b'RIFF' and head[8:12] == b'WEBP':
        return 'webp'
    return None


@router.post('/products/{pid}/image')
async def upload_image(pid: int, image: UploadFile | None = File(None), _=Depends(writer), conn=Depends(get_db)):
    if image is None:
        raise HttpError('Choose an image to upload')
    data = await image.read(IMAGE_MAX_BYTES + 1)
    if not data:
        raise HttpError('Choose an image to upload')
    if len(data) > IMAGE_MAX_BYTES:
        raise HttpError('Image must be 2 MB or smaller')
    ext = _image_ext(data[:16])
    if not ext:
        raise HttpError('Only JPG, PNG or WebP images are allowed')
    old = _current_image(conn, pid)
    name = f'uploads/products/{pid}_{secrets.token_hex(6)}.{ext}'
    (UPLOADS.parent / name).write_bytes(data)
    conn.execute('UPDATE products SET image = ? WHERE id = ?', (name, pid))
    _delete_file(old)
    return ok({'image': name}, 'Image uploaded')


@router.delete('/products/{pid}/image')
def delete_image(pid: int, _=Depends(writer), conn=Depends(get_db)):
    _delete_file(_current_image(conn, pid))
    conn.execute('UPDATE products SET image = NULL WHERE id = ?', (pid,))
    return ok(None, 'Image removed')


def _current_image(conn, pid: int):
    r = row(conn, 'SELECT image FROM products WHERE id = ? AND is_active = 1', (pid,))
    if not r:
        raise HttpError('Product not found', 404)
    return r['image']


def _delete_file(path) -> None:
    # Only ever delete files inside uploads/products.
    if path and re.fullmatch(r'uploads/products/[\w.]+', path):
        (UPLOADS.parent / path).unlink(missing_ok=True)


def _assign_barcode(conn, pid: int) -> None:
    """Blank barcode -> prefix (Company Settings) + id, e.g. J0884; skips codes already taken."""
    prefix = val(conn, "SELECT svalue FROM settings WHERE skey = 'barcode_prefix'") or ''
    n = 0
    while True:
        code = f'{prefix}{pid:04d}' + (f'-{n}' if n else '')
        if not val(conn, 'SELECT 1 FROM products WHERE barcode = ? AND id <> ?', (code, pid)):
            break
        n += 1
    conn.execute('UPDATE products SET barcode = ? WHERE id = ?', (code, pid))


def _duplicate(e: sqlite3.IntegrityError):
    msg = str(e)
    if 'UNIQUE' not in msg:
        raise HttpError('Unknown category or unit', 422)
    raise HttpError('Barcode already used by another product' if 'barcode' in msg else 'SKU already exists', 409)


def _validated(body: dict) -> dict:
    errors = {}
    for f in ('sku', 'name', 'unit_id'):
        if not text(body.get(f)) or text(body.get(f)) == '0':
            errors[f] = f'{f} is required'
    barcode = text(body.get('barcode'))
    # Code 128 covers printable ASCII; keep it scanner-friendly.
    if barcode and not re.fullmatch(r'[A-Za-z0-9\-./]{1,50}', barcode):
        errors['barcode'] = 'Barcode may use letters, digits, - . / only'
    # Selling price = MRP - discount; it includes GST.
    mrp = rnd(num(body.get('mrp')), 2)
    dtype = 'amount' if body.get('discount_type') == 'amount' else 'percent'
    dvalue = rnd(num(body.get('discount_value')), 2)
    discount = rnd(mrp * dvalue / 100, 2) if dtype == 'percent' else dvalue
    gst = rnd(num(body.get('gst_percent')), 2)
    if mrp < 0:
        errors['mrp'] = 'MRP cannot be negative'
    if dvalue < 0 or (dtype == 'percent' and dvalue > 100):
        errors['discount_value'] = 'Discount % must be between 0 and 100'
    elif discount > mrp:
        errors['discount_value'] = 'Discount cannot be more than the MRP'
    if gst < 0 or gst > 28:
        errors['gst_percent'] = 'GST % must be between 0 and 28'
    if errors:
        raise HttpError('. '.join(errors.values()), 422, errors)

    def opt(k):
        return text(body.get(k)) or None

    return {
        'sku': text(body.get('sku')), 'barcode': barcode or None, 'name': text(body.get('name')),
        'brand': opt('brand'), 'model': opt('model'),
        'category_id': to_int(body.get('category_id')) or None, 'unit_id': to_int(body.get('unit_id')),
        'fabric_type': opt('fabric_type'), 'color': opt('color'), 'size': opt('size'),
        'gsm': to_int(body.get('gsm')) if text(body.get('gsm')) else None,
        'width_inch': num(body.get('width_inch')) if text(body.get('width_inch')) else None,
        'lot_no': opt('lot_no'), 'purchase_price': num(body.get('purchase_price')), 'mrp': mrp,
        'discount_type': dtype, 'discount_value': dvalue, 'selling_price': rnd(mrp - discount, 2),
        'gst_percent': gst, 'min_stock': num(body.get('min_stock')),
    }
