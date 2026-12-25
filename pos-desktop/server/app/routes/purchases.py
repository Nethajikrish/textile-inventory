"""Purchase orders: created as "ordered"; receiving the goods adds the stock."""
import sqlite3

from fastapi import APIRouter, Depends, Request

from ..db import get_db, insert, row, rows, tx, val
from ..security import current_user, writer
from ..stock import next_doc_no, stock_move, validated_items
from ..util import HttpError, date_range, now_dt, ok, paging, rnd, text, to_int, valid_date
from . import json_body

router = APIRouter()


@router.get('/purchases')
def index(request: Request, _=Depends(current_user), conn=Depends(get_db)):
    q = request.query_params
    page, per, offset = paging(q)
    f, t = date_range(q)
    where, params = '1 = 1', []
    if search := text(q.get('search')):
        where += " AND (p.purchase_no LIKE ? OR COALESCE(s.name, 'No supplier') LIKE ?)"
        params += [f'%{search}%'] * 2
    if q.get('status') in ('ordered', 'received', 'cancelled'):
        where += ' AND p.status = ?'
        params.append(q.get('status'))
    if f:
        where += ' AND p.purchase_date >= ?'
        params.append(f)
    if t:
        where += ' AND p.purchase_date <= ?'
        params.append(t)
    frm = f'FROM purchases p LEFT JOIN suppliers s ON s.id = p.supplier_id WHERE {where}'
    total = val(conn, f'SELECT COUNT(*) {frm}', params)
    items = rows(conn, f"""SELECT p.id, p.purchase_no, p.purchase_date, p.total_amount, p.status, COALESCE(s.name, 'No supplier') AS supplier
                           {frm} ORDER BY p.purchase_date DESC, p.id DESC LIMIT {per} OFFSET {offset}""", params)
    return ok({'items': items, 'total': total, 'page': page, 'per_page': per})


@router.get('/purchases/{pid}')
def show(pid: int, _=Depends(current_user), conn=Depends(get_db)):
    p = row(conn, """SELECT p.*, COALESCE(s.name, 'No supplier') AS supplier, s.phone AS supplier_phone, s.email AS supplier_email,
                            s.gstin AS supplier_gstin, s.address AS supplier_address, u.name AS created_by_name
                     FROM purchases p LEFT JOIN suppliers s ON s.id = p.supplier_id
                     LEFT JOIN users u ON u.id = p.created_by WHERE p.id = ?""", (pid,))
    if not p:
        raise HttpError('Purchase not found', 404)
    p['items'] = rows(conn, '''SELECT i.*, pr.sku, pr.name, pr.color, pr.lot_no, u.short_name AS unit
                               FROM purchase_items i JOIN products pr ON pr.id = i.product_id JOIN units u ON u.id = pr.unit_id
                               WHERE i.purchase_id = ? ORDER BY i.id''', (pid,))
    return ok(p)


@router.post('/purchases', status_code=201)
def store(body: dict = Depends(json_body), user=Depends(writer), conn=Depends(get_db)):
    supplier_id = to_int(body.get('supplier_id')) or None  # empty = no supplier
    d = body.get('purchase_date') or ''
    if not valid_date(d):
        raise HttpError('Enter a valid purchase date')
    items = validated_items(body.get('items'))
    receive_now = bool(body.get('receive'))
    try:
        with tx(conn):
            result = insert_purchase(conn, text(body.get('notes')), supplier_id, d, items, receive_now, user)
    except sqlite3.IntegrityError:
        raise HttpError('Unknown supplier or product')
    return ok(result, 'Purchase saved and stock updated' if receive_now else 'Purchase order created')


def insert_purchase(conn, notes: str, supplier_id, purchase_date: str, items: list[dict], receive_now: bool, user: dict) -> dict:
    """Must run inside tx()."""
    no = next_doc_no(conn, 'purchases', 'purchase_no', 'PO')
    total = rnd(sum(it['amount'] for it in items), 2)
    pid = insert(conn, 'INSERT INTO purchases (purchase_no, supplier_id, purchase_date, total_amount, notes, created_by) VALUES (?, ?, ?, ?, ?, ?)',
                 (no, supplier_id, purchase_date, total, notes or None, user['id']))
    conn.executemany('INSERT INTO purchase_items (purchase_id, product_id, qty, rate, amount) VALUES (?, ?, ?, ?, ?)',
                     [(pid, it['product_id'], it['qty'], it['rate'], it['amount']) for it in items])
    if receive_now:
        _do_receive(conn, pid, user)
    return {'id': pid, 'purchase_no': no}


@router.post('/purchases/{pid}/receive')
def receive(pid: int, user=Depends(writer), conn=Depends(get_db)):
    with tx(conn):
        _do_receive(conn, pid, user)
    return ok(None, 'Goods received; stock updated')


@router.post('/purchases/{pid}/cancel')
def cancel(pid: int, _=Depends(writer), conn=Depends(get_db)):
    with tx(conn):
        if _status(conn, pid) != 'ordered':
            raise HttpError('Only orders that are not yet received can be cancelled')
        conn.execute("UPDATE purchases SET status = 'cancelled' WHERE id = ?", (pid,))
    return ok(None, 'Purchase order cancelled')


def _do_receive(conn, pid: int, user: dict) -> None:
    if _status(conn, pid) != 'ordered':
        raise HttpError('This order is not open for receiving')
    for it in rows(conn, 'SELECT p.purchase_no, i.product_id, i.qty FROM purchase_items i JOIN purchases p ON p.id = i.purchase_id WHERE i.purchase_id = ?', (pid,)):
        stock_move(conn, it['product_id'], 'purchase', pid, float(it['qty']), 0, f"Received {it['purchase_no']}", user['id'])
    conn.execute("UPDATE purchases SET status = 'received', received_at = ? WHERE id = ?", (now_dt(), pid))


def _status(conn, pid: int) -> str:
    s = val(conn, 'SELECT status FROM purchases WHERE id = ?', (pid,))
    if s is None:
        raise HttpError('Purchase not found', 404)
    return s
