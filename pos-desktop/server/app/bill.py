"""Sales bill maths (port of helpers/bill.php; the Flutter app mirrors it for the live preview).

Prices include GST: the bill discount is shared across lines by value, then GST is backed out of
each line at its product's rate and split equally into CGST and SGST. The total is rounded to the rupee."""
from .db import rows
from .util import HttpError, num, rnd, text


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


# How a bill was paid. A bill may be split across modes (cash + UPI ...); exchange credit is not a payment.
PAYMENT_MODES = ('cash', 'upi', 'card', 'bank')


def validated_payments(payments) -> list[dict]:
    """Checks the shape of payments: [{mode, amount, reference?}]. The total is checked by check_payments_total()."""
    if not isinstance(payments, list):
        raise HttpError('Enter how the bill was paid')
    out = []
    for p in payments:
        p = p if isinstance(p, dict) else {}
        if p.get('mode') not in PAYMENT_MODES:
            raise HttpError('Choose a valid payment mode (Cash, UPI, Card or Bank transfer)')
        amount = rnd(num(p.get('amount')), 2)
        if amount <= 0:
            raise HttpError('Each payment amount must be more than zero')
        ref = text(p.get('reference'))
        if len(ref) > 60:
            raise HttpError('Payment reference is too long (60 characters at most)')
        out.append({'mode': p['mode'], 'amount': amount, 'reference': ref or None})
    return out


def check_payments_total(payments: list[dict], due: float) -> None:
    """The payments must add up exactly to what the customer owes: bill total less any exchange credit."""
    due = rnd(max(0.0, due), 2)
    paid = rnd(sum(p['amount'] for p in payments), 2)
    if due == 0 and payments:
        raise HttpError('Nothing is left to pay on this bill; remove the payments')
    if paid < due - 0.005:
        raise HttpError(f'Payments are short by {due - paid:,.2f}; {due:,.2f} is due')
    if paid > due + 0.005:
        raise HttpError(f'Payments are {paid - due:,.2f} more than the {due:,.2f} due')
