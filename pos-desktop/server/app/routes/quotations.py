"""Quotations from suppliers (become purchase orders) and to customers (become sales bills).
They never change stock. Customer quotations are worked out like a bill, so the bill matches the quote."""
import sqlite3

from fastapi import APIRouter, Depends, Request

from ..bill import compute_bill, validated_bill_discount, with_product_master
from ..db import get_db, insert, row, rows, tx, val
from ..security import CAN_WRITE, current_user
from ..stock import next_doc_no, validated_items
from ..util import HttpError, date_range, ok, paging, rnd, text, to_int, today, valid_date
from . import json_body
from .purchases import insert_purchase

router = APIRouter()
PREFIX = {'supplier': 'SQ', 'customer': 'QT'}
CONVERTED_NO = """CASE q.type WHEN 'supplier' THEN (SELECT p.purchase_no FROM purchases p WHERE p.id = q.converted_id)
                  ELSE (SELECT x.invoice_no FROM sales x WHERE x.id = q.converted_id) END AS converted_no"""


def _allow(qtype: str, user: dict):
    # Same rules as what the quotation leads to: purchases need Admin/Manager, any role can invoice.
    if qtype == 'supplier' and user['role'] not in CAN_WRITE:
        raise HttpError('Forbidden', 403)


@router.get('/quotations')
def index(request: Request, _=Depends(current_user), conn=Depends(get_db)):
    q = request.query_params
    page, per, offset = paging(q)
    f, t = date_range(q)
    qtype = 'supplier' if q.get('type') == 'supplier' else 'customer'
    where, params = 'q.type = ?', [qtype]
    if search := text(q.get('search')):
        where += " AND (q.quote_no LIKE ? OR COALESCE(sp.name, c.name, 'Walk-in customer') LIKE ?)"
        params += [f'%{search}%'] * 2
    if q.get('status') in ('open', 'converted', 'cancelled'):
        where += ' AND q.status = ?'
        params.append(q.get('status'))
    if f:
        where += ' AND q.quote_date >= ?'
        params.append(f)
    if t:
        where += ' AND q.quote_date <= ?'
        params.append(t)
    frm = f'FROM quotations q LEFT JOIN suppliers sp ON sp.id = q.supplier_id LEFT JOIN customers c ON c.id = q.customer_id WHERE {where}'
    total = val(conn, f'SELECT COUNT(*) {frm}', params)
    items = rows(conn, f"""SELECT q.id, q.quote_no, q.type, q.quote_date, q.valid_until, q.total_amount, q.status, q.converted_id,
                                  COALESCE(sp.name, c.name, 'Walk-in customer') AS party, {CONVERTED_NO}
                           {frm} ORDER BY q.quote_date DESC, q.id DESC LIMIT {per} OFFSET {offset}""", params)
    return ok({'items': items, 'total': total, 'page': page, 'per_page': per})


@router.get('/quotations/{qid}')
def show(qid: int, _=Depends(current_user), conn=Depends(get_db)):
    quote = row(conn, f"""SELECT q.*, COALESCE(sp.name, c.name, 'Walk-in customer') AS party,
                                 COALESCE(sp.phone, c.phone) AS party_phone, COALESCE(sp.gstin, c.gstin) AS party_gstin,
                                 COALESCE(sp.address, c.address) AS party_address, u.name AS created_by_name, {CONVERTED_NO}
                          FROM quotations q LEFT JOIN suppliers sp ON sp.id = q.supplier_id LEFT JOIN customers c ON c.id = q.customer_id
                          LEFT JOIN users u ON u.id = q.created_by WHERE q.id = ?""", (qid,))
    if not quote:
        raise HttpError('Quotation not found', 404)
    quote['items'] = rows(conn, '''SELECT i.*, p.sku, p.name, p.brand, p.color, p.size, p.lot_no, p.is_active, u.short_name AS unit
                                   FROM quotation_items i JOIN products p ON p.id = i.product_id JOIN units u ON u.id = p.unit_id
                                   WHERE i.quotation_id = ? ORDER BY i.id''', (qid,))
    return ok(quote)


@router.post('/quotations', status_code=201)
def store(body: dict = Depends(json_body), user=Depends(current_user), conn=Depends(get_db)):
    qtype = 'supplier' if body.get('type') == 'supplier' else 'customer'
    _allow(qtype, user)
    d = _validated(conn, qtype, body)
    try:
        with tx(conn):
            no = next_doc_no(conn, 'quotations', 'quote_no', PREFIX[qtype])
            qid = insert(conn, '''INSERT INTO quotations (quote_no, type, supplier_id, customer_id, quote_date, valid_until, subtotal, discount_type,
                                    discount_value, discount_amount, taxable_amount, cgst_amount, sgst_amount, round_off, total_amount, notes, created_by)
                                  VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
                         (no, qtype, *_fields(d), text(body.get('notes')) or None, user['id']))
            _insert_lines(conn, qid, d['lines'])
    except sqlite3.IntegrityError:
        raise HttpError('Unknown supplier, customer or product')
    return ok({'id': qid, 'quote_no': no}, f'Quotation {no} saved')


@router.put('/quotations/{qid}')
def update(qid: int, body: dict = Depends(json_body), user=Depends(current_user), conn=Depends(get_db)):
    d = _validated(conn, _type_of(conn, qid, user), body)
    try:
        with tx(conn):
            _lock_open(conn, qid)
            conn.execute('''UPDATE quotations SET supplier_id = ?, customer_id = ?, quote_date = ?, valid_until = ?, subtotal = ?, discount_type = ?,
                              discount_value = ?, discount_amount = ?, taxable_amount = ?, cgst_amount = ?, sgst_amount = ?, round_off = ?,
                              total_amount = ?, notes = ? WHERE id = ?''', (*_fields(d), text(body.get('notes')) or None, qid))
            conn.execute('DELETE FROM quotation_items WHERE quotation_id = ?', (qid,))
            _insert_lines(conn, qid, d['lines'])
    except sqlite3.IntegrityError:
        raise HttpError('Unknown supplier, customer or product')
    return ok(None, 'Quotation updated')


@router.post('/quotations/{qid}/cancel')
def cancel(qid: int, user=Depends(current_user), conn=Depends(get_db)):
    _type_of(conn, qid, user)
    with tx(conn):
        _lock_open(conn, qid)
        conn.execute("UPDATE quotations SET status = 'cancelled' WHERE id = ?", (qid,))
    return ok(None, 'Quotation cancelled')


@router.post('/quotations/{qid}/convert', status_code=201)
def convert(qid: int, user=Depends(current_user), conn=Depends(get_db)):
    """Supplier quotation -> purchase order at the quoted rates. Stock goes up only when the goods are received.
    A customer quotation becomes a bill through the New Invoice screen (POST /sales with quotation_id)."""
    if _type_of(conn, qid, user) != 'supplier':
        raise HttpError('Customer quotations become a bill on the New Invoice screen')
    with tx(conn):
        q = _lock_open(conn, qid)
        items = []
        for it in rows(conn, '''SELECT i.product_id, i.qty, i.rate, i.amount, p.name, p.is_active
                                FROM quotation_items i JOIN products p ON p.id = i.product_id WHERE i.quotation_id = ?''', (qid,)):
            if not it['is_active']:
                raise HttpError(f"{it['name']} has been deleted; edit the quotation first")
            items.append({'product_id': it['product_id'], 'qty': float(it['qty']), 'rate': float(it['rate']), 'amount': float(it['amount'])})
        notes = f"From quotation {q['quote_no']}. {q['notes'] or ''}".strip()
        po = insert_purchase(conn, notes, q['supplier_id'], today(), items, False, user)
        conn.execute("UPDATE quotations SET status = 'converted', converted_id = ? WHERE id = ?", (po['id'], qid))
    return ok(po, f"Purchase order {po['purchase_no']} created")


def _type_of(conn, qid: int, user: dict) -> str:
    t = val(conn, 'SELECT type FROM quotations WHERE id = ?', (qid,))
    if t is None:
        raise HttpError('Quotation not found', 404)
    _allow(t, user)
    return t


def _lock_open(conn, qid: int) -> dict:
    """Must run inside tx() (the transaction holds the write lock)."""
    q = row(conn, 'SELECT quote_no, supplier_id, status, notes FROM quotations WHERE id = ?', (qid,))
    if not q:
        raise HttpError('Quotation not found', 404)
    if q['status'] != 'open':
        raise HttpError('This quotation is no longer open')
    return q


def _fields(d: dict) -> tuple:
    return (d['supplier_id'], d['customer_id'], d['date'], d['valid_until'], d['subtotal'], d['discount_type'], d['discount_value'],
            d['discount'], d['taxable'], d['cgst'], d['sgst'], d['round_off'], d['total'])


def _insert_lines(conn, qid: int, lines: list[dict]) -> None:
    conn.executemany('''INSERT INTO quotation_items (quotation_id, product_id, qty, mrp, rate, discount_type, discount_value, discount_amount,
                          amount, gst_percent, taxable_amount, gst_amount) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
                     [(qid, it['product_id'], it['qty'], it.get('mrp', 0), it['rate'], it.get('discount_type', 'percent'), it.get('discount_value', 0),
                       it.get('discount_amount', 0), it['amount'], it.get('gst_percent', 0), it.get('taxable_amount', 0), it.get('gst_amount', 0))
                      for it in lines])


def _validated(conn, qtype: str, body: dict) -> dict:
    d = body.get('quote_date') or ''
    if not valid_date(d):
        raise HttpError('Enter a valid quotation date')
    valid_until = text(body.get('valid_until')) or None
    if valid_until and (not valid_date(valid_until) or valid_until < d):
        raise HttpError('Valid until must be on or after the quotation date')
    common = {'date': d, 'valid_until': valid_until}

    if qtype == 'supplier':
        supplier_id = to_int(body.get('supplier_id')) or None
        if not supplier_id:
            raise HttpError('Select the supplier')
        lines = validated_items(body.get('items'))
        total = rnd(sum(l['amount'] for l in lines), 2)
        return {**common, 'supplier_id': supplier_id, 'customer_id': None, 'lines': lines, 'subtotal': total, 'discount_type': 'percent',
                'discount_value': 0, 'discount': 0, 'taxable': 0, 'cgst': 0, 'sgst': 0, 'round_off': 0, 'total': total}

    dtype, dvalue = validated_bill_discount(body)
    bill = compute_bill(with_product_master(conn, validated_items(body.get('items'), True)), dtype, dvalue)
    return {**common, **bill, 'supplier_id': None, 'customer_id': to_int(body.get('customer_id')) or None,
            'discount_type': dtype, 'discount_value': dvalue}
