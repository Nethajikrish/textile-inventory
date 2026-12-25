"""Stock movements, document numbers and line validation (port of helpers/stock.php)."""
from datetime import date

from .db import insert, row, val
from .util import HttpError, num, rnd, to_int


def stock_move(conn, product_id: int, txn_type: str, ref_id, qty_in: float, qty_out: float, remarks, user_id) -> float:
    """The only place stock_qty changes. Must run inside tx(). Returns the new balance."""
    p = row(conn, 'SELECT name, stock_qty FROM products WHERE id = ?', (product_id,))
    if not p:
        raise HttpError(f'Product #{product_id} not found')
    balance = rnd(p['stock_qty'] + qty_in - qty_out, 3)
    if balance < 0:
        raise HttpError(f"Insufficient stock for {p['name']} (available: {fmt_qty(p['stock_qty'])})")
    conn.execute('UPDATE products SET stock_qty = ? WHERE id = ?', (balance, product_id))
    insert(conn, '''INSERT INTO stock_ledger (product_id, txn_type, ref_id, qty_in, qty_out, balance, remarks, created_by)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)''',
           (product_id, txn_type, ref_id, qty_in, qty_out, balance, remarks, user_id))
    return balance


def fmt_qty(q) -> str:
    """Like PHP's (float) in a string: 5.0 -> '5', 2.5 -> '2.5'."""
    f = float(q)
    return str(int(f)) if f.is_integer() else repr(rnd(f, 3))


def next_doc_no(conn, table: str, column: str, prefix: str) -> str:
    """Next number like PO-2026-0001 / INV-2026-0001 (restarts each year)."""
    base = f'{prefix}-{date.today().year}-'
    last = val(conn, f'SELECT MAX({column}) FROM {table} WHERE {column} LIKE ?', (base + '%',))
    n = to_int(last[len(base):]) + 1 if last else 1
    return f'{base}{n:04d}'


def validated_items(items, line_discount: bool = False) -> list[dict]:
    """[{product_id, qty, rate[, discount_type, discount_value]}] -> rows with amount (after the line discount)."""
    if not isinstance(items, list) or not items:
        raise HttpError('Add at least one item')
    out = []
    for i, it in enumerate(items):
        line = i + 1
        it = it if isinstance(it, dict) else {}
        pid = to_int(it.get('product_id'))
        qty = rnd(num(it.get('qty')), 3)
        rate = rnd(num(it.get('rate')), 2)
        if pid <= 0:
            raise HttpError(f'Line {line}: select a product')
        if qty <= 0:
            raise HttpError(f'Line {line}: quantity must be greater than 0')
        if rate < 0:
            raise HttpError(f'Line {line}: rate cannot be negative')
        r = {'product_id': pid, 'qty': qty, 'rate': rate, 'amount': rnd(qty * rate, 2)}
        if line_discount:
            dtype = 'amount' if it.get('discount_type') == 'amount' else 'percent'
            value = rnd(num(it.get('discount_value')), 2)
            if value < 0:
                raise HttpError(f'Line {line}: discount cannot be negative')
            if dtype == 'percent' and value > 100:
                raise HttpError(f'Line {line}: discount % must be between 0 and 100')
            discount = rnd(r['amount'] * value / 100, 2) if dtype == 'percent' else value
            if discount > r['amount']:
                raise HttpError(f'Line {line}: discount cannot exceed the line amount')
            r.update(discount_type=dtype, discount_value=value, discount_amount=discount)
            r['amount'] = rnd(r['amount'] - discount, 2)
        out.append(r)
    return out
