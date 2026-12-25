import 'package:flutter/material.dart';

import '../core/bill.dart';
import '../core/format.dart';
import 'common.dart';

class PaymentRow {
  PaymentRow(this.mode, [String amount = '']) : amount = TextEditingController(text: amount);
  String mode;
  final TextEditingController amount;
  final reference = TextEditingController();
  final focus = FocusNode();

  void dispose() {
    amount.dispose();
    reference.dispose();
    focus.dispose();
  }
}

/// Payment rows for the New Invoice screen, owned by the form's State. The first row is Cash and follows the amount
/// due until the cashier edits it, so an all-cash bill needs no typing. [add] (Alt+P) adds a row pre-filled with
/// what is still to pay. Call [sync] with the amount due before each build.
class Payments {
  final rows = <PaymentRow>[PaymentRow('cash')];
  final received = TextEditingController();
  bool _follow = true; // first row tracks the amount due
  double _due = 0;

  double get due => _due;

  void sync(double due) {
    _due = r2(due < 0 ? 0 : due);
    if (_follow) {
      final t = _due == 0 ? '' : _due.toStringAsFixed(2);
      if (rows.first.amount.text != t) rows.first.amount.text = t;
    }
  }

  void edited() => _follow = false;

  double get paid => r2(rows.fold(0.0, (t, p) => t + n(p.amount.text)));
  double get remaining => r2(_due - paid);
  double get cash => r2(rows.where((p) => p.mode == 'cash').fold(0.0, (t, p) => t + n(p.amount.text)));

  /// Adds a row and returns it, so its amount box can take focus.
  PaymentRow add() {
    _follow = false;
    final left = remaining;
    final row = PaymentRow(rows.any((p) => p.mode == 'upi') ? 'card' : 'upi', left > 0 ? left.toStringAsFixed(2) : '');
    rows.add(row);
    return row;
  }

  void remove(PaymentRow row) {
    _follow = false;
    if (rows.length == 1) {
      row.amount.clear();
      row.reference.clear();
      return;
    }
    rows.remove(row);
    row.dispose();
  }

  Iterable<PaymentRow> get _filled => rows.where((p) => n(p.amount.text) != 0 || p.reference.text.trim().isNotEmpty);

  /// Why the bill can't be saved yet, or null.
  String? get error {
    if (_due == 0) return null;
    if (_filled.any((p) => n(p.amount.text) <= 0)) return 'Each payment amount must be more than zero';
    final left = remaining;
    if (left > 0.005) return 'Payments are short by ${money(left)}';
    if (left < -0.005) return 'Payments are ${money(-left)} more than the amount due';
    return null;
  }

  List<Map<String, dynamic>> toJson() => _due == 0
      ? []
      : [
          for (final p in _filled)
            {'mode': p.mode, 'amount': r2(n(p.amount.text)), if (p.reference.text.trim().isNotEmpty) 'reference': p.reference.text.trim()},
        ];

  void dispose() {
    for (final p in rows) {
      p.dispose();
    }
    received.dispose();
  }
}

/// The payment box under the bill totals.
class PaymentsEditor extends StatelessWidget {
  const PaymentsEditor({super.key, required this.payments, required this.hasCredit, required this.onChanged, required this.onAdd});
  final Payments payments;
  final bool hasCredit; // an exchange credit is used, so a zero amount due means it covers the bill
  final VoidCallback onChanged;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final p = payments;
    final left = p.remaining;
    final change = r2(n(p.received.text) - p.cash);
    return Container(
      width: 560,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: Colors.black12), borderRadius: BorderRadius.circular(6)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Expanded(child: Text('Payment', style: TextStyle(fontWeight: FontWeight.w600))),
          const Text('Amount due  '),
          Text(money(p.due), style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        const SizedBox(height: 8),
        if (p.due == 0)
          Text(hasCredit ? 'Nothing to pay: the exchange credit covers this bill.' : 'Add items to the bill.', style: const TextStyle(color: Colors.black54))
        else ...[
          for (final r in p.rows)
            Padding(
              key: ObjectKey(r), // keeps each dropdown with its own row when one is removed
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(children: [
                SizedBox(
                  width: 150,
                  child: DropdownButtonFormField<String>(
                    initialValue: r.mode,
                    isDense: true,
                    decoration: const InputDecoration(isDense: true),
                    items: [for (final e in paymentModes.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                    onChanged: (v) {
                      p.edited();
                      r.mode = v ?? 'cash';
                      if (r.mode == 'cash') r.reference.clear();
                      onChanged();
                    },
                  ),
                ),
                const SizedBox(width: 8),
                NumField(controller: r.amount, focusNode: r.focus, width: 120, hint: 'Amount', onChanged: (_) {
                  p.edited();
                  onChanged();
                }),
                const SizedBox(width: 8),
                if (r.mode != 'cash')
                  SizedBox(
                    width: 190,
                    child: TextField(
                      controller: r.reference,
                      maxLength: 60,
                      decoration: InputDecoration(
                        isDense: true,
                        counterText: '',
                        hintText: r.mode == 'upi' ? 'UPI txn id (optional)' : r.mode == 'card' ? 'Card last 4 (optional)' : 'Reference (optional)',
                      ),
                      onChanged: (_) => p.edited(),
                    ),
                  ),
                if (p.rows.length > 1)
                  IconButton(
                    tooltip: 'Remove payment',
                    icon: const Icon(Icons.close, size: 18),
                    onPressed: () {
                      p.remove(r);
                      onChanged();
                    },
                  ),
              ]),
            ),
          TextButton(onPressed: onAdd, child: const Text('+ Add payment  (Alt+P)')),
          const Divider(),
          Row(children: [
            Expanded(child: Text('Paid ${money(p.paid)}')),
            Text(
              left < -0.005 ? 'Excess ${money(-left)}' : 'Remaining ${money(left < 0 ? 0 : left)}',
              style: TextStyle(fontWeight: FontWeight.w600, color: left.abs() > 0.005 ? Colors.red : Colors.green.shade700),
            ),
          ]),
          if (p.cash > 0) ...[
            const SizedBox(height: 6),
            Row(children: [
              const Text('Cash received  '),
              NumField(controller: p.received, width: 110, onChanged: (_) => onChanged()),
              const Spacer(),
              if (n(p.received.text) > 0)
                Text(
                  change < 0 ? 'Short ${money(-change)}' : 'Change to give ${money(change)}',
                  style: TextStyle(fontWeight: FontWeight.w700, color: change < 0 ? Colors.red : null),
                ),
            ]),
          ],
        ],
      ]),
    );
  }
}
