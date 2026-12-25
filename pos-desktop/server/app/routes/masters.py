"""Categories, units, brands, billing counters, and the dashboard summary."""
import sqlite3
from datetime import date

from fastapi import APIRouter, Depends

from ..db import get_db, insert, rows, val
from ..security import current_user, writer
from ..util import HttpError, ok, text
from . import json_body

router = APIRouter()

# table -> columns (all required)
TABLES = {
    'categories': ['name'],
    'units': ['name', 'short_name'],
    'brands': ['name'],
    'counters': ['name'],
}


def _table(name: str) -> list[str]:
    if name not in TABLES:
        raise HttpError('Route not found', 404)
    return TABLES[name]


def _validated(table: str, body: dict) -> dict:
    d = {c: text(body.get(c)) for c in _table(table)}
    errors = {c: f'{c} is required' for c, v in d.items() if not v}
    if errors:
        raise HttpError('Validation failed', 422, errors)
    return d


def _brand_name(conn, bid: int) -> str:
    return val(conn, 'SELECT name FROM brands WHERE id = ?', (bid,)) or ''


@router.get('/dashboard')
def dashboard(_=Depends(current_user), conn=Depends(get_db)):
    one = lambda sql, p=(): val(conn, sql, p) or 0  # noqa: E731
    # Monthly purchases (received) vs sales (completed, net of returns) for the last 6 months.
    t = date.today()
    months = {}
    for i in range(5, -1, -1):
        y, m = t.year, t.month - i
        while m <= 0:
            y, m = y - 1, m + 12
        d = date(y, m, 1)
        months[d.strftime('%Y-%m')] = {'month': d.strftime('%b %Y'), 'sales': 0.0, 'purchases': 0.0}
    since = next(iter(months)) + '-01'
    for r in rows(conn, "SELECT strftime('%Y-%m', sale_date) m, SUM(total_amount) t FROM sales WHERE status = 'completed' AND sale_date >= ? GROUP BY m", (since,)):
        if r['m'] in months:
            months[r['m']]['sales'] = float(r['t'])
    for r in rows(conn, "SELECT strftime('%Y-%m', return_date) m, SUM(amount) t FROM sale_returns WHERE return_date >= ? GROUP BY m", (since,)):
        if r['m'] in months:
            months[r['m']]['sales'] -= float(r['t'])
    for r in rows(conn, "SELECT strftime('%Y-%m', purchase_date) m, SUM(total_amount) t FROM purchases WHERE status = 'received' AND purchase_date >= ? GROUP BY m", (since,)):
        if r['m'] in months:
            months[r['m']]['purchases'] = float(r['t'])

    month_start = t.strftime('%Y-%m-01')
    return ok({
        'products': one('SELECT COUNT(*) FROM products WHERE is_active = 1'),
        'stock_value': float(one('SELECT COALESCE(SUM(stock_qty * purchase_price), 0) FROM products WHERE is_active = 1')),
        'low_stock_count': one('SELECT COUNT(*) FROM products WHERE is_active = 1 AND stock_qty <= min_stock'),
        'month_sales': float(one("SELECT COALESCE(SUM(total_amount), 0) FROM sales WHERE status = 'completed' AND sale_date >= ?", (month_start,)))
                       - float(one('SELECT COALESCE(SUM(amount), 0) FROM sale_returns WHERE return_date >= ?', (month_start,))),
        'month_purchases': float(one("SELECT COALESCE(SUM(total_amount), 0) FROM purchases WHERE status = 'received' AND purchase_date >= ?", (month_start,))),
        'low_stock': rows(conn, '''SELECT p.id, p.sku, p.name, p.color, p.lot_no, p.stock_qty, p.min_stock, u.short_name AS unit
                                   FROM products p JOIN units u ON u.id = p.unit_id
                                   WHERE p.is_active = 1 AND p.stock_qty <= p.min_stock ORDER BY p.stock_qty ASC LIMIT 10'''),
        'recent_purchases': rows(conn, """SELECT p.id, p.purchase_no, p.purchase_date, p.total_amount, p.status, COALESCE(s.name, 'No supplier') AS supplier
                                          FROM purchases p LEFT JOIN suppliers s ON s.id = p.supplier_id ORDER BY p.id DESC LIMIT 5"""),
        'recent_sales': rows(conn, """SELECT s.id, s.invoice_no, s.sale_date, s.total_amount, s.status, COALESCE(c.name, 'Walk-in customer') AS customer
                                      FROM sales s LEFT JOIN customers c ON c.id = s.customer_id ORDER BY s.id DESC LIMIT 5"""),
        'monthly': list(months.values()),
    })


def _register(table: str) -> None:
    cols = TABLES[table]

    def index(_=Depends(current_user), conn=Depends(get_db)):
        return ok(rows(conn, f"SELECT id, {', '.join(cols)} FROM {table} ORDER BY name"))

    def store(body: dict = Depends(json_body), _=Depends(writer), conn=Depends(get_db)):
        d = _validated(table, body)
        try:
            new_id = insert(conn, f"INSERT INTO {table} ({', '.join(d)}) VALUES ({', '.join('?' * len(d))})", list(d.values()))
        except sqlite3.IntegrityError:
            raise HttpError('A record with this name already exists', 409)
        return ok({'id': new_id}, 'Created')

    def update(rid: int, body: dict = Depends(json_body), _=Depends(writer), conn=Depends(get_db)):
        d = _validated(table, body)
        old_brand = _brand_name(conn, rid) if table == 'brands' else None
        try:
            conn.execute(f"UPDATE {table} SET {', '.join(f'{c} = ?' for c in d)} WHERE id = ?", (*d.values(), rid))
        except sqlite3.IntegrityError:
            raise HttpError('A record with this name already exists', 409)
        # Products hold the brand by name, so a renamed brand is renamed on them too.
        if old_brand:
            conn.execute('UPDATE products SET brand = ? WHERE brand = ?', (d['name'], old_brand))
        return ok(None, 'Updated')

    def destroy(rid: int, _=Depends(writer), conn=Depends(get_db)):
        col = {'categories': 'category_id', 'units': 'unit_id'}.get(table)
        if col and val(conn, f'SELECT COUNT(*) FROM products WHERE {col} = ? AND is_active = 1', (rid,)):
            raise HttpError('In use by products; reassign them first', 409)
        if table == 'brands' and val(conn, 'SELECT COUNT(*) FROM products WHERE brand = ? AND is_active = 1', (_brand_name(conn, rid),)):
            raise HttpError('In use by products; reassign them first', 409)
        try:
            conn.execute(f'DELETE FROM {table} WHERE id = ?', (rid,))
        except sqlite3.IntegrityError:
            raise HttpError('In use by older records and cannot be deleted', 409)
        return ok(None, 'Deleted')

    router.add_api_route(f'/{table}', index, methods=['GET'])
    router.add_api_route(f'/{table}', store, methods=['POST'], status_code=201)
    router.add_api_route(f'/{table}/{{rid}}', update, methods=['PUT'])
    router.add_api_route(f'/{table}/{{rid}}', destroy, methods=['DELETE'])


for _t in TABLES:
    _register(_t)
