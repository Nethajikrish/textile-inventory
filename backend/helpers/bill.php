<?php
require_once __DIR__ . '/../config/database.php';
require_once __DIR__ . '/response.php';

// The whole-bill discount from a sale or quotation form: [type, value].
function validated_bill_discount(array $in): array
{
    $type = ($in['discount_type'] ?? 'percent') === 'amount' ? 'amount' : 'percent';
    $value = round((float)($in['discount_value'] ?? 0), 2);
    if ($value < 0) fail('Discount cannot be negative', 422);
    if ($type === 'percent' && $value > 100) fail('Discount % must be between 0 and 100', 422);
    return [$type, $value];
}

// MRP and GST rate come from the product master, not the client.
function with_product_master(array $items): array
{
    $ids = array_values(array_unique(array_column($items, 'product_id')));
    $s = db()->prepare('SELECT id, mrp, gst_percent FROM products WHERE id IN (' . implode(',', array_fill(0, count($ids), '?')) . ')');
    $s->execute($ids);
    $master = [];
    foreach ($s->fetchAll() as $p) $master[(int)$p['id']] = $p;
    foreach ($items as &$it) {
        $p = $master[$it['product_id']] ?? null;
        if (!$p) fail('Unknown product', 422);
        $it['gst_percent'] = (float)$p['gst_percent'];
        $it['mrp'] = max((float)$p['mrp'], $it['rate']);
    }
    unset($it);
    return $items;
}

// Sales bill maths (frontend/src/utils/bill.js mirrors this for the live preview).
// Prices include GST: the bill discount is shared across lines by value, then GST is backed out
// of each line at its product's rate and split equally into CGST and SGST. The total is rounded to the rupee.
// $lines: [['amount' => qty × rate incl. GST, after the line's own discount, 'gst_percent' => 5, ...], ...]
function compute_bill(array $lines, string $discountType, float $discountValue): array
{
    $subtotal = round(array_sum(array_column($lines, 'amount')), 2);
    $discount = $discountType === 'percent' ? round($subtotal * $discountValue / 100, 2) : round($discountValue, 2);
    if ($discount > $subtotal) throw new HttpError('Discount cannot exceed the subtotal');
    $net = round($subtotal - $discount, 2);

    $left = $discount;
    $taxable = 0.0;
    $gst = 0.0;
    $last = count($lines) - 1;
    foreach ($lines as $i => &$l) {
        // Last line takes whatever paise are left so the shares add up exactly.
        $share = $i === $last ? $left : ($subtotal > 0 ? round($discount * $l['amount'] / $subtotal, 2) : 0.0);
        $left = round($left - $share, 2);
        $lineNet = round($l['amount'] - $share, 2);
        $l['taxable_amount'] = round($lineNet * 100 / (100 + $l['gst_percent']), 2);
        $l['gst_amount'] = round($lineNet - $l['taxable_amount'], 2);
        $taxable += $l['taxable_amount'];
        $gst += $l['gst_amount'];
    }
    unset($l);

    $cgst = round($gst / 2, 2);
    $total = round($net);
    return [
        'lines'     => $lines,
        'subtotal'  => $subtotal,
        'discount'  => $discount,
        'taxable'   => round($taxable, 2),
        'gst'       => round($gst, 2),
        'cgst'      => $cgst,
        'sgst'      => round($gst - $cgst, 2),
        'round_off' => round($total - $net, 2),
        'total'     => $total,
    ];
}

// How a bill was paid. A bill may be split across modes (cash + UPI ...); exchange credit is not a payment.
const PAYMENT_MODES = ['cash', 'upi', 'card', 'bank'];

// Checks the shape of payments: [{mode, amount, reference?}]. The total is checked against the bill in check_payments_total().
function validated_payments($payments): array
{
    if (!is_array($payments)) fail('Enter how the bill was paid', 422);
    $out = [];
    foreach ($payments as $p) {
        $mode = is_array($p) ? ($p['mode'] ?? '') : '';
        if (!in_array($mode, PAYMENT_MODES, true)) fail('Choose a valid payment mode (Cash, UPI, Card or Bank transfer)', 422);
        $amount = round((float)($p['amount'] ?? 0), 2);
        if ($amount <= 0) fail('Each payment amount must be more than zero', 422);
        $ref = trim((string)($p['reference'] ?? ''));
        if (mb_strlen($ref) > 60) fail('Payment reference is too long (60 characters at most)', 422);
        $out[] = ['mode' => $mode, 'amount' => $amount, 'reference' => $ref === '' ? null : $ref];
    }
    return $out;
}

// The payments must add up exactly to what the customer owes: bill total less any exchange credit.
function check_payments_total(array $payments, float $due): void
{
    $due = round(max(0.0, $due), 2);
    $paid = round(array_sum(array_column($payments, 'amount')), 2);
    if ($due == 0.0 && $payments) throw new HttpError('Nothing is left to pay on this bill; remove the payments');
    if ($paid < $due - 0.005) throw new HttpError('Payments are short by ' . number_format($due - $paid, 2) . '; ' . number_format($due, 2) . ' is due');
    if ($paid > $due + 0.005) throw new HttpError('Payments are ' . number_format($paid - $due, 2) . ' more than the ' . number_format($due, 2) . ' due');
}
