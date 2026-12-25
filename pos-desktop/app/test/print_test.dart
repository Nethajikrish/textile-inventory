// Builds sample bills and stickers; set PRINT_TEST_OUT to a folder to keep the PDFs for a visual check.
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:textile_pos/print/documents.dart';

final company = {
  'company_name': 'Sri Textiles', 'building_no': '1 133', 'street': 'Main road', 'city': 'Panayapuram', 'district': 'Viluppuram',
  'state': 'Tamil Nadu', 'pincode': '605601', 'phone': '9876543210', 'email': '', 'gstin': '33ABCDE1234F1Z5',
};

final sale = {
  'invoice_no': 'INV-2026-0047', 'sale_date': '2026-11-07', 'sale_time': '18:42:00', 'counter': 'Counter 1', 'customer': 'Royal Garments',
  'customer_phone': '9123456780', 'customer_gstin': '33PQRSX5678L1Z2', 'customer_address': 'Tiruppur', 'status': 'completed', 'gst_inclusive': 1,
  'subtotal': 1403.5, 'discount_type': 'amount', 'discount_value': 25.5, 'discount_amount': 25.5, 'taxable_amount': 1257.12,
  'cgst_amount': 60.44, 'sgst_amount': 60.44, 'round_off': 0, 'total_amount': 1378, 'exchange_credit': 0, 'notes': '',
  'return_days': 7, 'return_until': '2026-11-14', 'returns': [],
  'items': [
    {'id': 1, 'name': 'Cotton Poplin Shirt', 'sku': 'COT-1', 'brand': 'Raymond', 'size': 'L', 'unit': 'pc', 'qty': 3, 'mrp': 120, 'rate': 105,
      'discount_type': 'percent', 'discount_value': 10, 'discount_amount': 31.5, 'amount': 283.5, 'gst_percent': 5, 'taxable_amount': 264.88, 'gst_amount': 13.24},
    {'id': 2, 'name': 'Banarasi Silk Saree', 'sku': 'SLK-1', 'unit': 'pc', 'qty': 1, 'mrp': 1120, 'rate': 1120,
      'discount_type': 'percent', 'discount_value': 0, 'discount_amount': 0, 'amount': 1120, 'gst_percent': 12, 'taxable_amount': 992.24, 'gst_amount': 119.07},
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final out = Platform.environment['PRINT_TEST_OUT'];

  Future<void> check(String name, Future<List<int>> pdf) async {
    final bytes = await pdf;
    expect(bytes.length, greaterThan(1000));
    if (out != null) File('$out/$name.pdf').writeAsBytesSync(bytes);
  }

  test('A4 invoice', () => check('invoice_a4', invoicePdf(sale, company, format: 'a4')));
  test('receipt', () => check('invoice_receipt', invoicePdf(sale, company, format: 'receipt', duplicate: true)));
  test('stickers', () => check('stickers', labelsPdf([
        {'brand': 'Raymond', 'model': 'Slim', 'size': 'L', 'selling_price': 1499, 'mrp': 1999, 'barcode': 'J0012', 'name': 'Shirt'},
        {'brand': '', 'name': 'Cotton Poplin', 'size': '', 'selling_price': 110, 'mrp': 110, 'barcode': 'J0013'},
      ], '50x25')));
}
