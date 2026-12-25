"""Stock summary, ledger, adjustments, alerts and reports."""
from fastapi import APIRouter, Depends, Request

from ..db import get_db, rows, tx, val
from ..security import current_user, writer
from ..stock import stock_move
from ..util import HttpError, date_range, num, ok, paging, rnd, text, to_int
from . import json_body

router = APIRouter()

# Grouping key -> SQL expression. Grouped together with the unit, since metres and kg don't add up.
GROUPS = {
    'product': 'p.name',
    'color': "COALESCE(NULLIF(p.color, ''), '(no color)')",
    'lot': "COALESCE(NULLIF(p.lot_no, ''), '(no lot)')",
}
TXN_TYPES = ('opening', 'purchase', 'sale', 'adjustment', 'return', 'damage')


@router.get('/stock/summary')
def summary(request: Request, _=Depends(current_user), conn=Depends(get_db)):
    q = request.query_params
    expr = GROUPS.get(q.get('group') or '', GROUPS['product'])
    where, params = 'p.is_active = 1', []
    if q.get('category_id'):
        where += ' AND p.category_id = ?'
        params.append(to_int(q.get('category_id')))
    return ok(rows(conn, f'''SELECT {expr} AS label, u.short_name AS unit, COUNT(*) AS products,
                                    SUM(p.stock_qty) AS qty, SUM(p.stock_qty * p.purchase_price) AS value,
                                    SUM(p.stock_qty <= p.min_stock) AS low_items
                             FROM products p JOIN units u ON u.id = p.unit_id
                             WHERE {where} GROUP BY label, u.short_name ORDER BY label COLLATE NOCASE''', params))


@router.get('/stock/ledger')
def ledger(request: Request, _=Depends(current_user), conn=Depends(get_db)):
    q = request.query_params
    page, per, offset = paging(q)
    f, t = date_range(q)
    where, params = '1 = 1', []
    if q.get('product_id'):
        where += ' AND l.product_id = ?'
        params.append(to_int(q.get('product_id')))
    if q.get('type') in TXN_TYPES:
        where += ' AND l.txn_type = ?'
        params.append(q.get('type'))
    if f:
        where += ' AND l.created_at >= ?'
        params.append(f'{f} 00:00:00')
    if t:
        where += ' AND l.created_at <= ?'
        params.append(f'{t} 23:59:59')
    total = val(conn, f'SELECT COUNT(*) FROM stock_ledger l WHERE {where}', params)
    items = rows(conn, f'''SELECT l.*, p.sku, p.name, p.color, p.lot_no, un.short_name AS unit, u.name AS user
                           FROM stock_ledger l JOIN products p ON p.id = l.product_id JOIN units un ON un.id = p.unit_id
                           LEFT JOIN users u ON u.id = l.created_by
                           WHERE {where} ORDER BY l.id DESC LIMIT {per} OFFSET {offset}''', params)
    return ok({'items': items, 'total': total, 'page': page, 'per_page': per})


@router.post('/stock/adjust')
def adjust(body: dict = Depends(json_body), user=Depends(writer), conn=Depends(get_db)):
    """{product_id, type: damage|return|adjustment, direction: in|out, qty, remarks}"""
    product_id = to_int(body.get('product_id'))
    ttype = body.get('type') or ''
    qty = rnd(num(body.get('qty')), 3)
    remarks = text(body.get('remarks'))
    # Damage always reduces stock, a return always adds it; a manual adjustment can go either way.
    direction = {'damage': 'out', 'return': 'in'}.get(ttype, body.get('direction') or '')
    if product_id <= 0:
        raise HttpError('Select a product')
    if ttype not in ('damage', 'return', 'adjustment'):
        raise HttpError('Invalid adjustment type')
    if direction not in ('in', 'out'):
        raise HttpError('Choose whether to add or remove stock')
    if qty <= 0:
        raise HttpError('Quantity must be greater than 0')
    if ttype == 'adjustment' and not remarks:
        raise HttpError('Give a reason for the adjustment')
    with tx(conn):
        balance = stock_move(conn, product_id, ttype, None, qty if direction == 'in' else 0, qty if direction == 'out' else 0,
                             remarks[:255] or None, user['id'])
    return ok({'balance': balance}, 'Stock adjusted')


@router.get('/stock/alerts')
def alerts(_=Depends(current_user), conn=Depends(get_db)):
    return ok(rows(conn, '''SELECT p.id, p.sku, p.name, p.color, p.lot_no, p.stock_qty, p.min_stock, u.short_name AS unit
                            FROM products p JOIN units u ON u.id = p.unit_id
                            WHERE p.is_active = 1 AND p.stock_qty <= p.min_stock ORDER BY (p.stock_qty - p.min_stock) ASC'''))


# ---- Reports (Admin, Manager) -------------------------------------------------------------------

def _date_where(q, col: str) -> tuple[str, list]:
    f, t = date_range(q)
    where, params = '1 = 1', []
    if f:
        where += f' AND {col} >= ?'
        params.append(f)
    if t:
        where += f' AND {col} <= ?'
        params.append(t)
    return where, params


@router.get('/reports/stock')
def report_stock(request: Request, _=Depends(writer), conn=Depends(get_db)):
    q = request.query_params
    where, params = 'p.is_active = 1', []
    if q.get('category_id'):
        where += ' AND p.category_id = ?'
        params.append(to_int(q.get('category_id')))
    if q.get('low'):
        where += ' AND p.stock_qty <= p.min_stock'
    return ok(rows(conn, f'''SELECT p.sku, p.name, c.name AS category, p.fabric_type, p.color, p.lot_no, u.short_name AS unit,
                                    p.stock_qty, p.min_stock, p.purchase_price, p.selling_price,
                                    ROUND(p.stock_qty * p.purchase_price, 2) AS stock_value
                             FROM products p JOIN units u ON u.id = p.unit_id LEFT JOIN categories c ON c.id = p.category_id
                             WHERE {where} ORDER BY p.name''', params))


@router.get('/reports/purchases')
def report_purchases(request: Request, _=Depends(writer), conn=Depends(get_db)):
    q = request.query_params
    where, params = _date_where(q, 'p.purchase_date')
    if q.get('supplier_id'):
        where += ' AND p.supplier_id = ?'
        params.append(to_int(q.get('supplier_id')))
    if q.get('status') in ('ordered', 'received', 'cancelled'):
        where += ' AND p.status = ?'
        params.append(q.get('status'))
    else:
        where += " AND p.status <> 'cancelled'"
    return ok(rows(conn, f"""SELECT p.purchase_no, p.purchase_date, COALESCE(s.name, 'No supplier') AS supplier, s.gstin, p.status,
                                    (SELECT COUNT(*) FROM purchase_items i WHERE i.purchase_id = p.id) AS items, p.total_amount
                             FROM purchases p LEFT JOIN suppliers s ON s.id = p.supplier_id
                             WHERE {where} ORDER BY p.purchase_date, p.id""", params))


@router.get('/reports/sales')
def report_sales(request: Request, _=Depends(writer), conn=Depends(get_db)):
    q = request.query_params
    where, params = _date_where(q, 's.sale_date')
    where += " AND s.status = 'completed'"
    if q.get('customer_id'):
        where += ' AND s.customer_id = ?'
        params.append(to_int(q.get('customer_id')))
    return ok(rows(conn, f"""SELECT s.invoice_no, s.sale_date, COALESCE(c.name, 'Walk-in customer') AS customer, c.gstin,
                                    (SELECT COALESCE(SUM(i.discount_amount), 0) FROM sale_items i WHERE i.sale_id = s.id) AS item_discount,
                                    s.subtotal, s.discount_amount, s.taxable_amount AS taxable_value,
                                    s.cgst_amount, s.sgst_amount, s.round_off, s.total_amount,
                                    (SELECT COALESCE(SUM(r.amount), 0) FROM sale_returns r WHERE r.sale_id = s.id) AS returned_amount
                             FROM sales s LEFT JOIN customers c ON c.id = s.customer_id
                             WHERE {where} ORDER BY s.sale_date, s.id""", params))


@router.get('/reports/payments')
def report_payments(request: Request, _=Depends(writer), conn=Depends(get_db)):
    """Money received per payment mode (completed invoices only). Bills saved before payment methods existed
    are totalled separately as "not recorded"."""
    where, params = _date_where(request.query_params, 's.sale_date')
    where += " AND s.status = 'completed'"
    modes = rows(conn, f"""SELECT p.mode, COUNT(DISTINCT s.id) AS bills, ROUND(SUM(p.amount), 2) AS amount
                           FROM sale_payments p JOIN sales s ON s.id = p.sale_id
                           WHERE {where} GROUP BY p.mode
                           ORDER BY CASE p.mode WHEN 'cash' THEN 1 WHEN 'upi' THEN 2 WHEN 'card' THEN 3 ELSE 4 END""", params)
    not_recorded = rows(conn, f"""SELECT COUNT(*) AS bills, ROUND(COALESCE(SUM(MAX(s.total_amount - s.exchange_credit, 0)), 0), 2) AS amount
                                  FROM sales s
                                  WHERE {where} AND NOT EXISTS (SELECT 1 FROM sale_payments p WHERE p.sale_id = s.id)
                                    AND s.total_amount - s.exchange_credit > 0""", params)[0]
    return ok({'modes': modes, 'not_recorded': not_recorded})


@router.get('/reports/returns')
def report_returns(request: Request, _=Depends(writer), conn=Depends(get_db)):
    q = request.query_params
    where, params = _date_where(q, 'r.return_date')
    if q.get('customer_id'):
        where += ' AND s.customer_id = ?'
        params.append(to_int(q.get('customer_id')))
    data = rows(conn, f"""SELECT r.return_no, r.return_date, s.invoice_no, COALESCE(c.name, 'Walk-in customer') AS customer, c.gstin, r.type,
                                 SUM(ri.qty) AS qty, SUM(ri.taxable_amount) AS taxable_value, SUM(ri.gst_amount) AS gst, r.amount
                          FROM sale_returns r JOIN sale_return_items ri ON ri.return_id = r.id
                          JOIN sales s ON s.id = r.sale_id LEFT JOIN customers c ON c.id = s.customer_id
                          WHERE {where} GROUP BY r.id ORDER BY r.return_date, r.id""", params)
    for d in data:
        gst = float(d.pop('gst') or 0)
        cgst = rnd(gst / 2, 2)
        d['taxable_value'] = rnd(d['taxable_value'], 2)
        d['cgst_amount'], d['sgst_amount'] = cgst, rnd(gst - cgst, 2)
        d['amount'] = d.pop('amount')  # keep amount as the last column, like the PHP report
    return ok(data)


@router.get('/reports/supplier-wise')
def report_supplier_wise(request: Request, _=Depends(writer), conn=Depends(get_db)):
    where, params = _date_where(request.query_params, 'p.purchase_date')
    return ok(rows(conn, f"""SELECT COALESCE(s.name, 'No supplier') AS supplier, s.gstin, COUNT(DISTINCT p.id) AS purchases,
                                    SUM(i.qty) AS total_qty, SUM(i.amount) AS total_amount
                             FROM purchases p LEFT JOIN suppliers s ON s.id = p.supplier_id
                             JOIN purchase_items i ON i.purchase_id = p.id
                             WHERE {where} AND p.status = 'received'
                             GROUP BY s.id ORDER BY total_amount DESC""", params))
