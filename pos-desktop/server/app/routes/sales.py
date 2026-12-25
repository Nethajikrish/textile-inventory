"""Sales invoices: saving one removes the stock; cancelling or returning puts it back."""
import re
import sqlite3
from datetime import date, datetime, timedelta

from fastapi import APIRouter, Depends, Request

from ..bill import check_payments_total, compute_bill, validated_bill_discount, validated_payments, with_product_master
from ..db import get_db, insert, row, rows, tx, val
from ..security import current_user, writer
from ..stock import fmt_qty, next_doc_no, stock_move, validated_items
from ..util import HttpError, date_range, now_time, num, ok, paging, rnd, text, to_int, today, valid_date
from . import json_body

router = APIRouter()

RETURN_DAYS = 7  # goods can be returned for a refund or exchange up to this many days after the bill date


def return_until(sale_date: str) -> str:
    return (date.fromisoformat(sale_date) + timedelta(days=RETURN_DAYS)).isoformat()


def returnable(sale: dict) -> bool:
    return sale['status'] == 'completed' and today() <= return_until(sale['sale_date'])


@router.get('/sales/next-number')
def next_number(_=Depends(current_user), conn=Depends(get_db)):
    """The number the next invoice will get (shown on the New Invoice screen; assigned on save)."""
    return ok({'invoice_no': next_doc_no(conn, 'sales', 'invoice_no', 'INV')})


@router.get('/sales')
def index(request: Request, _=Depends(current_user), conn=Depends(get_db)):
    q = request.query_params
    page, per, offset = paging(q)
    f, t = date_range(q)
    where, params = '1 = 1', []
    if search := text(q.get('search')):
        where += " AND (s.invoice_no LIKE ? OR COALESCE(c.name, 'Walk-in customer') LIKE ?)"
        params += [f'%{search}%'] * 2
    if q.get('status') in ('completed', 'cancelled'):
        where += ' AND s.status = ?'
        params.append(q.get('status'))
    if f:
        where += ' AND s.sale_date >= ?'
        params.append(f)
    if t:
        where += ' AND s.sale_date <= ?'
        params.append(t)
    frm = f'FROM sales s LEFT JOIN customers c ON c.id = s.customer_id LEFT JOIN counters k ON k.id = s.counter_id WHERE {where}'
    total = val(conn, f'SELECT COUNT(*) {frm}', params)
    items = rows(conn, f"""SELECT s.id, s.invoice_no, s.sale_date, s.sale_time, s.total_amount, s.status,
                                  COALESCE(c.name, 'Walk-in customer') AS customer, k.name AS counter,
                                  (SELECT COALESCE(SUM(r.amount), 0) FROM sale_returns r WHERE r.sale_id = s.id) AS returned_amount
                           {frm} ORDER BY s.sale_date DESC, s.id DESC LIMIT {per} OFFSET {offset}""", params)
    for r in items:
        r['returnable'] = returnable(r)
    return ok({'items': items, 'total': total, 'page': page, 'per_page': per})


@router.get('/sales/{sid}')
def show(sid: int, _=Depends(current_user), conn=Depends(get_db)):
    sale = row(conn, """SELECT s.*, COALESCE(c.name, 'Walk-in customer') AS customer, c.phone AS customer_phone, c.email AS customer_email,
                               c.gstin AS customer_gstin, c.address AS customer_address, u.name AS created_by_name, k.name AS counter,
                               (SELECT r.return_no FROM sale_returns r WHERE r.exchange_sale_id = s.id LIMIT 1) AS exchange_return_no
                        FROM sales s LEFT JOIN customers c ON c.id = s.customer_id LEFT JOIN counters k ON k.id = s.counter_id
                        LEFT JOIN users u ON u.id = s.created_by WHERE s.id = ?""", (sid,))
    if not sale:
        raise HttpError('Invoice not found', 404)
    sale['items'] = rows(conn, '''SELECT i.*, p.sku, p.name, p.brand, p.model, p.color, p.size, p.lot_no, u.short_name AS unit,
                                         (SELECT COALESCE(SUM(ri.qty), 0) FROM sale_return_items ri WHERE ri.sale_item_id = i.id) AS returned_qty
                                  FROM sale_items i JOIN products p ON p.id = i.product_id JOIN units u ON u.id = p.unit_id
                                  WHERE i.sale_id = ? ORDER BY i.id''', (sid,))
    sale['returns'] = rows(conn, 'SELECT id, return_no, return_date, type, amount FROM sale_returns WHERE sale_id = ? ORDER BY id', (sid,))
    # Empty for bills saved before payment methods existed ("Payment not recorded").
    sale['payments'] = rows(conn, 'SELECT mode, amount, reference FROM sale_payments WHERE sale_id = ? ORDER BY id', (sid,))
    sale['return_days'] = RETURN_DAYS
    sale['return_until'] = return_until(sale['sale_date'])
    sale['returnable'] = returnable(sale)
    return ok(sale)


@router.post('/sales', status_code=201)
def store(body: dict = Depends(json_body), user=Depends(current_user), conn=Depends(get_db)):  # any role can invoice
    customer_id = to_int(body.get('customer_id')) or None  # empty = walk-in customer
    counter_id = to_int(body.get('counter_id')) or None
    sale_date = body.get('sale_date') or ''
    sale_time = text(body.get('sale_time')) or now_time()
    if not valid_date(sale_date):
        raise HttpError('Enter a valid bill date')
    if not re.fullmatch(r'([01]\d|2[0-3]):[0-5]\d(:[0-5]\d)?', sale_time):
        raise HttpError('Enter a valid bill time')
    dtype, dvalue = validated_bill_discount(body)
    exchange_id = to_int(body.get('exchange_return_id')) or None
    quotation_id = to_int(body.get('quotation_id')) or None
    payments = validated_payments(body.get('payments'))
    items = with_product_master(conn, validated_items(body.get('items'), True))
    bill = compute_bill(items, dtype, dvalue)

    try:
        with tx(conn):
            # Each quotation can become one bill only.
            if quotation_id and not val(conn, "SELECT id FROM quotations WHERE id = ? AND type = 'customer' AND status = 'open'", (quotation_id,)):
                raise HttpError('This quotation is no longer open')
            # Each exchange credit can be used on one bill only.
            credit = 0.0
            if exchange_id:
                c = val(conn, "SELECT amount FROM sale_returns WHERE id = ? AND type = 'exchange' AND exchange_sale_id IS NULL", (exchange_id,))
                if c is None:
                    raise HttpError('This exchange credit is not available')
                credit = float(c)
            check_payments_total(payments, bill['total'] - credit)

            no = next_doc_no(conn, 'sales', 'invoice_no', 'INV')
            sid = insert(conn, '''INSERT INTO sales (invoice_no, customer_id, counter_id, sale_date, sale_time, subtotal, discount_type,
                                    discount_value, discount_amount, gst_inclusive, taxable_amount, tax_percent, tax_amount,
                                    cgst_amount, sgst_amount, round_off, total_amount, exchange_credit, notes, created_by)
                                  VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, 1, ?, 0, ?, ?, ?, ?, ?, ?, ?, ?)''',
                         (no, customer_id, counter_id, sale_date, sale_time, bill['subtotal'], dtype, dvalue, bill['discount'],
                          bill['taxable'], bill['gst'], bill['cgst'], bill['sgst'], bill['round_off'], bill['total'], credit,
                          text(body.get('notes')) or None, user['id']))
            if exchange_id:
                conn.execute('UPDATE sale_returns SET exchange_sale_id = ? WHERE id = ?', (sid, exchange_id))
            if quotation_id:
                conn.execute("UPDATE quotations SET status = 'converted', converted_id = ? WHERE id = ?", (sid, quotation_id))
            for it in bill['lines']:
                insert(conn, '''INSERT INTO sale_items (sale_id, product_id, qty, mrp, rate, discount_type, discount_value, discount_amount,
                                  amount, gst_percent, taxable_amount, gst_amount) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
                       (sid, it['product_id'], it['qty'], it['mrp'], it['rate'], it['discount_type'], it['discount_value'],
                        it['discount_amount'], it['amount'], it['gst_percent'], it['taxable_amount'], it['gst_amount']))
                stock_move(conn, it['product_id'], 'sale', sid, 0, it['qty'], f'Invoice {no}', user['id'])
            for p in payments:
                insert(conn, 'INSERT INTO sale_payments (sale_id, mode, amount, reference) VALUES (?, ?, ?, ?)',
                       (sid, p['mode'], p['amount'], p['reference']))
    except sqlite3.IntegrityError:
        raise HttpError('Unknown customer, counter or product')
    return ok({'id': sid, 'invoice_no': no}, f'Bill {no} saved')


@router.post('/sales/{sid}/cancel')
def cancel(sid: int, user=Depends(writer), conn=Depends(get_db)):
    with tx(conn):
        sale = row(conn, 'SELECT invoice_no, status FROM sales WHERE id = ?', (sid,))
        if not sale:
            raise HttpError('Invoice not found', 404)
        if sale['status'] != 'completed':
            raise HttpError('Invoice is already cancelled')
        # Returned pieces are already back in stock; cancelling would add them twice.
        if val(conn, 'SELECT COUNT(*) FROM sale_returns WHERE sale_id = ?', (sid,)):
            raise HttpError('This invoice has returns and cannot be cancelled')
        # An exchange credit used on this bill can be used again.
        conn.execute('UPDATE sale_returns SET exchange_sale_id = NULL WHERE exchange_sale_id = ?', (sid,))
        for it in rows(conn, 'SELECT product_id, qty FROM sale_items WHERE sale_id = ?', (sid,)):
            stock_move(conn, it['product_id'], 'return', sid, float(it['qty']), 0, f"Invoice {sale['invoice_no']} cancelled", user['id'])
        conn.execute("UPDATE sales SET status = 'cancelled' WHERE id = ?", (sid,))
    return ok(None, 'Invoice cancelled; stock restored')


@router.post('/sales/{sid}/returns', status_code=201)
def create_return(sid: int, body: dict = Depends(json_body), user=Depends(writer), conn=Depends(get_db)):
    """{type: refund|exchange, items: [{sale_item_id, qty}], notes}. Stock comes back at once.
    The value is what was actually charged for those pieces, after all discounts."""
    rtype = body.get('type') or ''
    if rtype not in ('refund', 'exchange'):
        raise HttpError('Choose refund or exchange')
    wanted = {}
    for it in body.get('items') if isinstance(body.get('items'), list) else []:
        it = it if isinstance(it, dict) else {}
        q = rnd(num(it.get('qty')), 3)
        if q < 0:
            raise HttpError('Return quantity cannot be negative')
        if q > 0:
            wanted[to_int(it.get('sale_item_id'))] = q
    if not wanted:
        raise HttpError('Enter the quantity being returned')

    with tx(conn):
        sale = row(conn, 'SELECT invoice_no, sale_date, status, total_amount FROM sales WHERE id = ?', (sid,))
        if not sale:
            raise HttpError('Invoice not found', 404)
        if sale['status'] != 'completed':
            raise HttpError('This invoice is cancelled')
        if not returnable(sale):
            last = datetime.strptime(return_until(sale['sale_date']), '%Y-%m-%d').strftime('%d/%m/%Y')
            raise HttpError(f'Return period is over: returns are accepted for {RETURN_DAYS} days from the bill date (last date {last})')

        lines = {l['id']: l for l in rows(conn, '''SELECT i.id, i.product_id, i.qty, i.taxable_amount, i.gst_amount, p.name,
                                                          (SELECT COALESCE(SUM(ri.qty), 0) FROM sale_return_items ri WHERE ri.sale_item_id = i.id) AS returned_qty
                                                   FROM sale_items i JOIN products p ON p.id = i.product_id WHERE i.sale_id = ?''', (sid,))}
        out, value = [], 0.0
        for item_id, q in wanted.items():
            l = lines.get(item_id)
            if not l:
                raise HttpError('That item is not on this invoice')
            left = rnd(float(l['qty']) - float(l['returned_qty']), 3)
            if q > left:
                raise HttpError(f"{l['name']}: only {fmt_qty(left)} can still be returned")
            share = q / float(l['qty'])
            line_value = rnd((float(l['taxable_amount']) + float(l['gst_amount'])) * share, 2)
            taxable = rnd(float(l['taxable_amount']) * share, 2)
            out.append((item_id, l['product_id'], q, taxable, rnd(line_value - taxable, 2)))
            value += line_value

        # Rounded to the rupee like the bill, and never more than is left of what the bill charged.
        already = float(val(conn, 'SELECT COALESCE(SUM(amount), 0) FROM sale_returns WHERE sale_id = ?', (sid,)))
        amount = min(rnd(value, 0), max(0.0, float(sale['total_amount']) - already))

        no = next_doc_no(conn, 'sale_returns', 'return_no', 'RET')
        rid = insert(conn, 'INSERT INTO sale_returns (return_no, sale_id, return_date, type, amount, notes, created_by) VALUES (?, ?, ?, ?, ?, ?, ?)',
                     (no, sid, today(), rtype, amount, text(body.get('notes')) or None, user['id']))
        for r in out:
            insert(conn, 'INSERT INTO sale_return_items (return_id, sale_item_id, product_id, qty, taxable_amount, gst_amount) VALUES (?, ?, ?, ?, ?, ?)',
                   (rid, *r))
            stock_move(conn, r[1], 'return', rid, r[2], 0, f"Return {no} against {sale['invoice_no']}", user['id'])
    return ok({'id': rid, 'return_no': no, 'type': rtype, 'amount': amount}, f'Return {no} saved')


@router.get('/returns')
def returns(request: Request, _=Depends(current_user), conn=Depends(get_db)):
    q = request.query_params
    page, per, offset = paging(q)
    where, params = '1 = 1', []
    if search := text(q.get('search')):
        where += " AND (r.return_no LIKE ? OR s.invoice_no LIKE ? OR COALESCE(c.name, 'Walk-in customer') LIKE ?)"
        params = [f'%{search}%'] * 3
    frm = f'FROM sale_returns r JOIN sales s ON s.id = r.sale_id LEFT JOIN customers c ON c.id = s.customer_id WHERE {where}'
    total = val(conn, f'SELECT COUNT(*) {frm}', params)
    items = rows(conn, f"""SELECT r.id, r.return_no, r.return_date, r.type, r.amount, r.exchange_sale_id, r.sale_id, s.invoice_no,
                                  COALESCE(c.name, 'Walk-in customer') AS customer,
                                  (SELECT x.invoice_no FROM sales x WHERE x.id = r.exchange_sale_id) AS exchange_invoice_no,
                                  (SELECT SUM(ri.qty) FROM sale_return_items ri WHERE ri.return_id = r.id) AS qty
                           {frm} ORDER BY r.id DESC LIMIT {per} OFFSET {offset}""", params)
    return ok({'items': items, 'total': total, 'page': page, 'per_page': per})


@router.get('/returns/{rid}')
def show_return(rid: int, _=Depends(current_user), conn=Depends(get_db)):
    """An exchange credit, for the New Invoice screen."""
    r = row(conn, '''SELECT r.id, r.return_no, r.type, r.amount, r.exchange_sale_id, s.customer_id, s.invoice_no
                     FROM sale_returns r JOIN sales s ON s.id = r.sale_id WHERE r.id = ?''', (rid,))
    if not r:
        raise HttpError('Return not found', 404)
    return ok(r)
