// Live bill preview. Mirrors server/app/bill.py (the server's numbers are the ones saved).
// Prices include GST: the bill discount is shared across lines by value, GST is backed out of each
// line at its product's rate and split equally into CGST + SGST; the total is rounded to the rupee.
import 'format.dart';

/// Half away from zero, like the server.
double r2(double v) => (v.abs() * 100 + 1e-9).round() / 100 * v.sign;

/// One editable line of a bill, quotation or purchase.
class Line {
  Line({this.productId, this.qty = '1', this.rate = '', this.discountType = 'percent', this.discountValue = ''});
  int? productId;
  String qty;
  String rate;
  String discountType;
  String discountValue;

  double get gross => r2(n(qty) * n(rate));
  double get discount => r2(discountType == 'amount' ? n(discountValue) : gross * n(discountValue) / 100);
  double get amount => r2(gross - discount);

  Map<String, dynamic> toJson() => {
        'product_id': productId,
        'qty': n(qty),
        'rate': n(rate),
        'discount_type': discountType,
        'discount_value': n(discountValue),
      };

  /// A saved quotation line.
  static Line fromSaved(Map it) => Line(
        productId: idOf(it['product_id']),
        qty: qty0(it['qty']),
        rate: qty0(it['rate']),
        discountType: s(it['discount_type']).isEmpty ? 'percent' : s(it['discount_type']),
        discountValue: n(it['discount_value']) == 0 ? '' : qty0(it['discount_value']),
      );

  static String qty0(dynamic v) {
    final d = n(v);
    return d == d.roundToDouble() ? d.toInt().toString() : d.toString();
  }
}

class Bill {
  Bill(this.subtotal, this.discount, this.net, this.taxable, this.gst, this.cgst, this.sgst, this.roundOff, this.total);
  final double subtotal, discount, net, taxable, gst, cgst, sgst, roundOff, total;
}

/// lines: (amount, gst %)
Bill computeBill(List<(double, double)> lines, String discountType, double discountValue) {
  final subtotal = r2(lines.fold(0.0, (t, l) => t + l.$1));
  final discount = r2(discountType == 'percent' ? subtotal * discountValue / 100 : discountValue);
  final net = r2(subtotal - discount);
  var left = discount;
  var taxable = 0.0;
  var gst = 0.0;
  for (var i = 0; i < lines.length; i++) {
    final (amount, rate) = lines[i];
    final share = i == lines.length - 1 ? left : (subtotal > 0 ? r2(discount * amount / subtotal) : 0.0);
    left = r2(left - share);
    final lineNet = r2(amount - share);
    final t = r2(lineNet * 100 / (100 + rate));
    taxable += t;
    gst += r2(lineNet - t);
  }
  gst = r2(gst);
  final cgst = r2(gst / 2);
  final total = (net.abs() + 0.5 + 1e-9).floorToDouble() * net.sign; // to the rupee, half away from zero
  return Bill(subtotal, discount, net, r2(taxable), gst, cgst, r2(gst - cgst), r2(total - net), total);
}

/// Selling price of a product: MRP - discount (GST inclusive).
double sellingPrice(dynamic mrp, String discountType, dynamic discountValue) {
  final m = n(mrp);
  final v = n(discountValue);
  return r2(m - (discountType == 'percent' ? m * v / 100 : v));
}

class GstRow {
  GstRow(this.rate, this.taxable, this.cgst, this.sgst);
  final double rate, taxable, cgst, sgst;
}

/// GST summary by rate from saved sale/quotation items.
List<GstRow> gstSummary(List items) {
  final byRate = <double, List<double>>{};
  for (final it in items) {
    final row = byRate.putIfAbsent(n(it['gst_percent']), () => [0, 0]);
    row[0] += n(it['taxable_amount']);
    row[1] += n(it['gst_amount']);
  }
  final rates = byRate.keys.toList()..sort();
  return [
    for (final r in rates)
      () {
        final cgst = r2(byRate[r]![1] / 2);
        return GstRow(r, r2(byRate[r]![0]), cgst, r2(byRate[r]![1] - cgst));
      }(),
  ];
}

/// How a bill is paid. Must match the server's list (server/app/bill.py PAYMENT_MODES).
const paymentModes = {'cash': 'Cash', 'upi': 'UPI', 'card': 'Card', 'bank': 'Bank transfer'};
String modeName(dynamic id) => paymentModes[s(id)] ?? s(id);

/// "Paid by" lines for a saved bill, as (label, amount). Bills saved before payment methods existed have none.
List<(String, String)> paymentLines(Map sale) {
  final list = (sale['payments'] as List? ?? []).cast<Map>();
  if (list.isEmpty) return [('Payment not recorded', '')];
  return [for (final p in list) ('${modeName(p['mode'])}${s(p['reference']).isEmpty ? '' : ' (${p['reference']})'}', money(p['amount']))];
}
