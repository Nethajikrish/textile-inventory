"""Sales bill maths (port of helpers/bill.php; the Flutter app mirrors it for the live preview).

Prices include GST: the bill discount is shared across lines by value, then GST is backed out of
each line at its product's rate and split equally into CGST and SGST. The total is rounded to the rupee."""
from .db import rows
from .util import HttpError, num, rnd


def validated_bill_discount(body: dict) -> tuple[str, float]:
    dtype = 'amount' if body.get('discount_type') == 'amount' else 'percent'
    value = rnd(num(body.get('discount_value')), 2)
    if value < 0:
        raise HttpError('Discount cannot be negative')
    if dtype == 'percent' and value > 100:
        raise HttpError('Discount % must be between 0 and 100')
    return dtype, value


def with_product_master(conn, items: list[dict]) -> list[dict]:
    """MRP and GST rate come from the product master, not the client."""
    ids = sorted({it['product_id'] for it in items})
    found = {p['id']: p for p in rows(conn, f"SELECT id, mrp, gst_percent FROM products WHERE id IN ({','.join('?' * len(ids))})", ids)}
    for it in items:
        p = found.get(it['product_id'])
        if not p:
            raise HttpError('Unknown product')
        it['gst_percent'] = float(p['gst_percent'])
        it['mrp'] = max(float(p['mrp']), it['rate'])
    return items


def compute_bill(lines: list[dict], discount_type: str, discount_value: float) -> dict:
    subtotal = rnd(sum(l['amount'] for l in lines), 2)
    discount = rnd(subtotal * discount_value / 100, 2) if discount_type == 'percent' else rnd(discount_value, 2)
    if discount > subtotal:
        raise HttpError('Discount cannot exceed the subtotal')
    net = rnd(subtotal - discount, 2)

    left = discount
    taxable = gst = 0.0
    last = len(lines) - 1
    for i, l in enumerate(lines):
        # The last line takes whatever paise are left so the shares add up exactly.
        share = left if i == last else (rnd(discount * l['amount'] / subtotal, 2) if subtotal > 0 else 0.0)
        left = rnd(left - share, 2)
        line_net = rnd(l['amount'] - share, 2)
        l['taxable_amount'] = rnd(line_net * 100 / (100 + l['gst_percent']), 2)
        l['gst_amount'] = rnd(line_net - l['taxable_amount'], 2)
        taxable += l['taxable_amount']
        gst += l['gst_amount']

    cgst = rnd(gst / 2, 2)
    total = rnd(net, 0)
    return {
        'lines': lines, 'subtotal': subtotal, 'discount': discount, 'taxable': rnd(taxable, 2),
        'gst': rnd(gst, 2), 'cgst': cgst, 'sgst': rnd(gst - cgst, 2),
        'round_off': rnd(total - net, 2), 'total': total,
    }
