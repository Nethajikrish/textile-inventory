// The live bill preview must match the server's maths (server/app/bill.py and tests/test_api.py).
import 'package:flutter_test/flutter_test.dart';
import 'package:textile_pos/core/bill.dart';
import 'package:textile_pos/core/format.dart';

void main() {
  test('line discount and amount', () {
    final l = Line(productId: 1, qty: '3', rate: '105', discountValue: '10');
    expect(l.gross, 315);
    expect(l.discount, 31.5);
    expect(l.amount, 283.5);
    expect(Line(qty: '2', rate: '50', discountType: 'amount', discountValue: '15').amount, 85);
  });

  test('bill with mixed GST and an amount discount matches the server', () {
    // Same bill as test_sale_bill_maths_return_and_cancel on the server: 283.5 @5% + 1120 @12%, less ₹25.50.
    final b = computeBill([(283.5, 5), (1120, 12)], 'amount', 25.5);
    expect(b.subtotal, 1403.5);
    expect(b.discount, 25.5);
    expect(b.total, 1378);
    expect(b.roundOff, 0);
    expect((b.taxable + b.cgst + b.sgst * 1).toStringAsFixed(2), '1378.00');
  });

  test('rounds to the rupee half up', () {
    final b = computeBill([(100.5, 5)], 'percent', 0);
    expect(b.total, 101);
    expect(b.roundOff, 0.5);
  });

  test('selling price and words', () {
    expect(sellingPrice('200', 'percent', '10'), 180);
    expect(rupeesInWords(125050.5), 'Rupees One Lakh Twenty Five Thousand Fifty and Fifty Paise Only');
    expect(money(1234567.5), '₹12,34,567.50');
  });
}
