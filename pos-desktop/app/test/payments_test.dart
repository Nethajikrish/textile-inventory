import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:textile_pos/core/bill.dart';
import 'package:textile_pos/widgets/payments.dart';

void main() {
  group('Payments', () {
    test('first Cash row follows the amount due until edited', () {
      final p = Payments()..sync(1250);
      expect(p.rows.single.amount.text, '1250.00');
      expect(p.error, isNull);
      expect(p.toJson(), [{'mode': 'cash', 'amount': 1250.0}]);
      p.sync(1300); // another item scanned
      expect(p.rows.single.amount.text, '1300.00');
      p.edited();
      p.rows.single.amount.text = '500';
      p.sync(1400);
      expect(p.rows.single.amount.text, '500'); // the cashier's figure is kept
      expect(p.error, 'Payments are short by ₹900.00');
    });

    test('split payment: added row takes the remaining amount', () {
      final p = Payments()..sync(5200);
      p.edited();
      p.rows.first.amount.text = '2000';
      final upi = p.add();
      expect(upi.mode, 'upi');
      expect(upi.amount.text, '3200.00');
      upi.reference.text = ' 4521 ';
      expect(p.error, isNull);
      expect(p.toJson(), [
        {'mode': 'cash', 'amount': 2000.0},
        {'mode': 'upi', 'amount': 3200.0, 'reference': '4521'},
      ]);
      expect(p.add().mode, 'card'); // UPI already used
    });

    test('excess and zero amounts are errors', () {
      final p = Payments()..sync(200);
      p.edited();
      p.rows.first.amount.text = '250';
      expect(p.error, 'Payments are ₹50.00 more than the amount due');
      p.rows.first.amount.text = '200';
      p.add().amount.text = '0';
      expect(p.error, isNull); // an empty extra row is ignored
      p.rows.last.reference.text = 'x';
      expect(p.error, 'Each payment amount must be more than zero');
    });

    test('nothing due sends no payments', () {
      final p = Payments()..sync(-50); // credit larger than the bill
      expect(p.due, 0);
      expect(p.error, isNull);
      expect(p.toJson(), isEmpty);
    });
  });

  testWidgets('editor shows change to give and removes rows', (tester) async {
    final p = Payments()..sync(800);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: StatefulBuilder(
          builder: (context, setState) => PaymentsEditor(
            payments: p,
            hasCredit: false,
            onChanged: () => setState(() {}),
            onAdd: () => setState(p.add),
          ),
        ),
      ),
    ));
    expect(find.text('Remaining ₹0.00'), findsOneWidget);
    await tester.enterText(find.byWidgetPredicate((w) => w is TextField && w.controller == p.received), '1000');
    await tester.pump();
    expect(find.text('Change to give ₹200.00'), findsOneWidget);

    await tester.tap(find.text('+ Add payment  (Alt+P)'));
    await tester.pump();
    expect(p.rows.length, 2);
    await tester.tap(find.byTooltip('Remove payment').last);
    await tester.pump();
    expect(p.rows.length, 1);
    expect(find.byTooltip('Remove payment'), findsNothing);
  });

  testWidgets('empty bill without credit asks for items', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(body: PaymentsEditor(payments: Payments()..sync(0), hasCredit: false, onChanged: () {}, onAdd: () {})),
    ));
    expect(find.text('Add items to the bill.'), findsOneWidget);
  });

  test('old bills show Payment not recorded on print', () {
    expect(paymentLines({'payments': []}), [('Payment not recorded', '')]);
    expect(paymentLines({}), [('Payment not recorded', '')]);
    expect(paymentLines({'payments': [{'mode': 'upi', 'amount': 740, 'reference': '987654'}, {'mode': 'cash', 'amount': 500, 'reference': null}]}),
        [('UPI (987654)', '₹740.00'), ('Cash', '₹500.00')]);
  });
}
