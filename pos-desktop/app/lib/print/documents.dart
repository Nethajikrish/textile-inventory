import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../core/bill.dart';
import '../core/format.dart';

/// Noto Sans has the ₹ sign; the PDF built-in fonts do not.
Future<pw.ThemeData> _theme() async {
  final regular = pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSans-Regular.ttf'));
  final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/NotoSans-Bold.ttf'));
  return pw.ThemeData.withFont(base: regular, bold: bold);
}

const _grey = PdfColors.grey700;
pw.TextStyle _small([double size = 8]) => pw.TextStyle(fontSize: size, color: _grey);

pw.Widget _line(String label, String value, {bool bold = false, double size = 9}) => pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1),
      child: pw.Row(children: [
        pw.Expanded(child: pw.Text(label, style: pw.TextStyle(fontSize: bold ? size + 2 : size, fontWeight: bold ? pw.FontWeight.bold : null))),
        pw.Text(value, style: pw.TextStyle(fontSize: bold ? size + 2 : size, fontWeight: bold ? pw.FontWeight.bold : null)),
      ]),
    );

pw.Widget _companyBlock(Map company) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
      pw.Text(s(company['company_name']), style: pw.TextStyle(fontSize: 16, fontWeight: pw.FontWeight.bold)),
      for (final l in addressLines(company)) pw.Text(l, style: _small(9)),
      if (s(company['phone']).isNotEmpty) pw.Text('Phone: ${company['phone']}', style: _small(9)),
      if (s(company['email']).isNotEmpty) pw.Text('Email: ${company['email']}', style: _small(9)),
      if (s(company['gstin']).isNotEmpty) pw.Text('GSTIN: ${company['gstin']}', style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
    ]);

pw.Widget _partyBlock(String title, dynamic name, dynamic address, dynamic phone, dynamic gstin) => pw.Padding(
      padding: const pw.EdgeInsets.only(top: 10),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(title.toUpperCase(), style: _small(8)),
        pw.Text(s(name), style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
        if (s(address).isNotEmpty) pw.Text(s(address), style: _small(9)),
        if (s(phone).isNotEmpty) pw.Text('Phone: ${s(phone)}', style: _small(9)),
        if (s(gstin).isNotEmpty) pw.Text('GSTIN: ${s(gstin)}', style: _small(9)),
      ]),
    );

pw.Widget _stamp(String text) => pw.Center(
      child: pw.Transform.rotate(
        angle: 0.4,
        child: pw.Opacity(
          opacity: 0.25,
          child: pw.Container(
            padding: const pw.EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            decoration: pw.BoxDecoration(border: pw.Border.all(color: PdfColors.red, width: 4)),
            child: pw.Text(text.toUpperCase(), style: pw.TextStyle(fontSize: 48, color: PdfColors.red, fontWeight: pw.FontWeight.bold)),
          ),
        ),
      ),
    );

pw.Widget _gstTable(List<GstRow> rows, {bool small = false}) {
  final fs = small ? 7.5 : 8.0;
  pw.Widget c(String t, {bool right = false, bool bold = false}) => pw.Padding(
        padding: const pw.EdgeInsets.symmetric(horizontal: 3, vertical: 1.5),
        child: pw.Text(t, textAlign: right ? pw.TextAlign.right : pw.TextAlign.left, style: pw.TextStyle(fontSize: fs, fontWeight: bold ? pw.FontWeight.bold : null)),
      );
  final tt = rows.fold<List<double>>([0, 0, 0], (t, r) => [t[0] + r.taxable, t[1] + r.cgst, t[2] + r.sgst]);
  return pw.Table(
    border: const pw.TableBorder(horizontalInside: pw.BorderSide(width: 0.3, color: PdfColors.grey400)),
    children: [
      pw.TableRow(children: [c('GST', bold: true), c('Taxable', right: true, bold: true), c('CGST', right: true, bold: true), c('SGST', right: true, bold: true)]),
      for (final r in rows)
        pw.TableRow(children: [
          c('${pct(r.rate)}%'),
          c(money(r.taxable), right: true),
          c('${money(r.cgst)} (${pct(r.rate / 2)}%)', right: true),
          c('${money(r.sgst)} (${pct(r.rate / 2)}%)', right: true),
        ]),
      if (rows.length > 1) pw.TableRow(children: [c('Total', bold: true), c(money(tt[0]), right: true, bold: true), c(money(tt[1]), right: true, bold: true), c(money(tt[2]), right: true, bold: true)]),
    ],
  );
}

String _signed(double v) => '${v > 0 ? '+' : '-'} ${money(v.abs())}';
String _lineDisc(Map it) => it['discount_type'] == 'percent' ? '${pct(it['discount_value'])}%' : money(it['discount_amount']);

/// Figures shared by the A4 and receipt layouts.
class _Fig {
  _Fig(Map sale) {
    final items = sale['items'] as List;
    inclusive = n(sale['gst_inclusive']) == 1;
    mrpTotal = items.fold(0.0, (t, it) => t + n(it['qty']) * n(it['mrp']));
    discount = n(sale['discount_amount']);
    productDiscount = (mrpTotal - n(sale['subtotal'])).clamp(0, double.infinity).toDouble();
    gstRows = inclusive
        ? gstSummary(items)
        : [GstRow(n(sale['tax_percent']), n(sale['taxable_amount']), n(sale['cgst_amount']), n(sale['sgst_amount']))];
    final byUnit = <String, double>{};
    for (final it in items) {
      byUnit[s(it['unit'])] = (byUnit[s(it['unit'])] ?? 0) + n(it['qty']);
    }
    totalQty = byUnit.entries.map((e) => '${qty(e.value)} ${e.key}').join(', ');
    discountLabel = 'Discount${sale['discount_type'] == 'percent' && discount > 0 ? ' (${pct(sale['discount_value'])}%)' : ''}';
    roundOff = n(sale['round_off']);
    saved = inclusive ? productDiscount + discount : 0;
    lineDiscounts = items.any((it) => n(it['discount_amount']) > 0);
    credit = n(sale['exchange_credit']);
    balance = n(sale['total_amount']) - credit;
  }
  late bool inclusive, lineDiscounts;
  late double mrpTotal, discount, productDiscount, roundOff, saved, credit, balance;
  late List<GstRow> gstRows;
  late String totalQty, discountLabel;
}

List<String> _returnPolicy(Map sale) => [
      'No Refund / No Return',
      'Only Exchange within ${sale['return_days']} days of the bill date (until ${fmtDate(sale['return_until'])})',
    ];

/// Sales bill: 'a4' (A4 / PDF) or 'receipt' (80 mm thermal roll).
Future<Uint8List> invoicePdf(Map sale, Map company, {required String format, bool duplicate = false}) async {
  final doc = pw.Document(theme: await _theme(), title: 'Bill ${sale['invoice_no']}');
  final f = _Fig(sale);
  final items = (sale['items'] as List).cast<Map>();
  final returns = (sale['returns'] as List? ?? []).cast<Map>();
  final cancelled = sale['status'] == 'cancelled';

  if (format == 'receipt') {
    pw.Widget hr() => pw.Padding(padding: const pw.EdgeInsets.symmetric(vertical: 3), child: pw.Divider(height: 1, thickness: 0.6, borderStyle: pw.BorderStyle.dashed));
    pw.Widget r(String a, String b, {bool bold = false}) => _line(a, b, bold: bold, size: 8.5);
    doc.addPage(pw.Page(
      pageFormat: const PdfPageFormat(80 * PdfPageFormat.mm, double.infinity, marginTop: 2 * PdfPageFormat.mm, marginBottom: 6 * PdfPageFormat.mm, marginLeft: 4 * PdfPageFormat.mm, marginRight: 4 * PdfPageFormat.mm),
      build: (_) => pw.DefaultTextStyle(
        style: const pw.TextStyle(fontSize: 8.5),
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
          pw.Text(s(company['company_name']).toUpperCase(), textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
          for (final l in addressLines(company)) pw.Text(l, textAlign: pw.TextAlign.center),
          if (s(company['phone']).isNotEmpty) pw.Text('Ph: ${company['phone']}', textAlign: pw.TextAlign.center),
          if (s(company['gstin']).isNotEmpty) pw.Text('GSTIN: ${company['gstin']}', textAlign: pw.TextAlign.center),
          pw.SizedBox(height: 3),
          pw.Text(cancelled ? '*** CANCELLED ***' : 'TAX INVOICE', textAlign: pw.TextAlign.center, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          if (duplicate) pw.Text('*** DUPLICATE COPY ***', textAlign: pw.TextAlign.center, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          hr(),
          pw.Text('Bill No: ${sale['invoice_no']}', style: pw.TextStyle(fontSize: 10, fontWeight: pw.FontWeight.bold)),
          r('Date: ${fmtDate(sale['sale_date'])}', fmtTime(sale['sale_time'])),
          if (s(sale['counter']).isNotEmpty) pw.Text('Counter: ${sale['counter']}'),
          pw.Text('Customer: ${sale['customer']}'),
          if (s(sale['customer_phone']).isNotEmpty) pw.Text('Ph: ${sale['customer_phone']}'),
          if (s(sale['customer_gstin']).isNotEmpty) pw.Text('GSTIN: ${sale['customer_gstin']}'),
          hr(),
          r('Item', 'Amount', bold: false),
          hr(),
          for (final it in items)
            pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 3),
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
                pw.Text('${it['name']}${s(it['size']).isEmpty ? '' : ' (${it['size']})'}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
                if (n(it['mrp']) > n(it['rate'])) pw.Text('MRP ${money(it['mrp'])} · Disc ${money(n(it['mrp']) - n(it['rate']))}', style: const pw.TextStyle(fontSize: 7.5)),
                r('${qty(it['qty'])} ${it['unit']} × ${money(it['rate'])}', money(n(it['amount']) + n(it['discount_amount']))),
                if (n(it['discount_amount']) > 0) r('Item disc (${_lineDisc(it)})', '- ${money(it['discount_amount'])}'),
              ]),
            ),
          hr(),
          r('Total Qty', f.totalQty),
          r('Subtotal', money(sale['subtotal'])),
          if (f.discount > 0) r(f.discountLabel, '- ${money(f.discount)}'),
          if (!f.inclusive) ...[r('CGST', '+ ${money(sale['cgst_amount'])}'), r('SGST', '+ ${money(sale['sgst_amount'])}')],
          if (f.roundOff != 0) r('Round off', _signed(f.roundOff)),
          hr(),
          r('NET AMOUNT', money(sale['total_amount']), bold: true),
          if (f.credit > 0) ...[
            r('Exchange credit (${s(sale['exchange_return_no'])})', '- ${money(f.credit)}'),
            r(f.balance < 0 ? 'REFUNDED' : 'BALANCE PAID', money(f.balance.abs()), bold: true),
          ],
          if (f.balance > 0) ...[
            pw.SizedBox(height: 2),
            pw.Text('Paid by', style: pw.TextStyle(fontSize: 8.5, fontWeight: pw.FontWeight.bold)),
            for (final (label, amount) in paymentLines(sale)) r(label, amount),
          ],
          hr(),
          _gstTable(f.gstRows, small: true),
          if (f.inclusive) pw.Text('Prices inclusive of GST', style: const pw.TextStyle(fontSize: 7.5)),
          if (f.saved > 0.5) pw.Padding(padding: const pw.EdgeInsets.only(top: 3), child: pw.Text('You saved ${money(f.saved)}', textAlign: pw.TextAlign.center, style: pw.TextStyle(fontWeight: pw.FontWeight.bold))),
          pw.SizedBox(height: 3),
          pw.Text(rupeesInWords(sale['total_amount']), style: const pw.TextStyle(fontSize: 7.5)),
          if (s(sale['notes']).isNotEmpty) pw.Text('Note: ${sale['notes']}', style: const pw.TextStyle(fontSize: 7.5)),
          for (final rt in returns) r('${rt['type'] == 'refund' ? 'Refunded' : 'Exchanged'} ${fmtDate(rt['return_date'])} ${rt['return_no']}', money(rt['amount'])),
          if (!cancelled) ...[
            pw.SizedBox(height: 5),
            for (final l in _returnPolicy(sale)) pw.Text(l, textAlign: pw.TextAlign.center, style: pw.TextStyle(fontSize: 7.5, fontWeight: pw.FontWeight.bold)),
          ],
          pw.SizedBox(height: 5),
          pw.Text('Thank you! Visit again.', textAlign: pw.TextAlign.center),
        ]),
      ),
    ));
    return doc.save();
  }

  // A4
  final head = pw.TextStyle(fontSize: 8, color: _grey, fontWeight: pw.FontWeight.bold);
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4.copyWith(marginLeft: 36, marginRight: 36, marginTop: 36, marginBottom: 36),
    pageTheme: null,
    build: (_) => [
      pw.Stack(children: [
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            _companyBlock(company),
            pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
              pw.Text('TAX INVOICE', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: PdfColors.grey800)),
              if (duplicate)
                pw.Container(
                  margin: const pw.EdgeInsets.only(top: 2),
                  padding: const pw.EdgeInsets.symmetric(horizontal: 4),
                  decoration: pw.BoxDecoration(border: pw.Border.all()),
                  child: pw.Text('DUPLICATE COPY', style: pw.TextStyle(fontSize: 8, fontWeight: pw.FontWeight.bold)),
                ),
              pw.SizedBox(height: 4),
              pw.Text('Bill No: ${sale['invoice_no']}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              pw.Text('Date: ${fmtDate(sale['sale_date'])} ${fmtTime(sale['sale_time'])}'),
              if (s(sale['counter']).isNotEmpty) pw.Text('Counter: ${sale['counter']}'),
            ]),
          ]),
          pw.Divider(),
          _partyBlock('Bill to', sale['customer'], sale['customer_address'], sale['customer_phone'], sale['customer_gstin']),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headerStyle: head,
            cellStyle: const pw.TextStyle(fontSize: 9),
            headerDecoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(width: 1))),
            border: const pw.TableBorder(horizontalInside: pw.BorderSide(width: 0.3, color: PdfColors.grey400)),
            columnWidths: {0: const pw.FixedColumnWidth(18), 1: const pw.FlexColumnWidth(3)},
            cellAlignments: {for (var i = 2; i < (f.lineDiscounts ? 7 : 6); i++) i: pw.Alignment.topRight},
            headers: ['#', 'DESCRIPTION', 'QTY', 'MRP', 'PRICE', if (f.lineDiscounts) 'DISC', 'AMOUNT'],
            data: [
              for (var i = 0; i < items.length; i++)
                [
                  '${i + 1}',
                  '${items[i]['name']}\n${[s(items[i]['sku']), s(items[i]['brand']), s(items[i]['model']), s(items[i]['color']), if (s(items[i]['size']).isNotEmpty) 'Size ${items[i]['size']}', 'GST ${pct(items[i]['gst_percent'])}%'].where((e) => e.isNotEmpty).join(' · ')}',
                  '${qty(items[i]['qty'])} ${items[i]['unit']}',
                  money(items[i]['mrp']),
                  money(items[i]['rate']),
                  if (f.lineDiscounts) n(items[i]['discount_amount']) > 0 ? _lineDisc(items[i]) : '',
                  money(items[i]['amount']),
                ],
            ],
          ),
          pw.Container(
            decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(width: 1), bottom: pw.BorderSide(width: 1))),
            padding: const pw.EdgeInsets.symmetric(vertical: 3),
            child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.end, children: [pw.Text('Total Qty   ${f.totalQty}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold))]),
          ),
          pw.SizedBox(height: 10),
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Expanded(
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                _gstTable(f.gstRows),
                if (f.inclusive) pw.Text('Prices are inclusive of GST.', style: _small()),
                pw.SizedBox(height: 6),
                pw.Text('AMOUNT IN WORDS', style: _small(7)),
                pw.Text(rupeesInWords(sale['total_amount']), style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                if (s(sale['notes']).isNotEmpty) pw.Padding(padding: const pw.EdgeInsets.only(top: 4), child: pw.Text('Notes: ${sale['notes']}', style: _small(9))),
              ]),
            ),
            pw.SizedBox(width: 24),
            pw.SizedBox(
              width: 200,
              child: pw.Column(children: [
                if (f.productDiscount > 0.004) ...[_line('Total MRP', money(f.mrpTotal)), _line('Product discount', '- ${money(f.productDiscount)}')],
                _line('Subtotal', money(sale['subtotal'])),
                if (f.discount > 0) _line(f.discountLabel, '- ${money(f.discount)}'),
                if (!f.inclusive) ...[_line('CGST', '+ ${money(sale['cgst_amount'])}'), _line('SGST', '+ ${money(sale['sgst_amount'])}')],
                if (f.roundOff != 0) _line('Round off', _signed(f.roundOff)),
                _line('Net amount', money(sale['total_amount']), bold: true),
                if (f.credit > 0) ...[
                  _line('Exchange credit (${s(sale['exchange_return_no'])})', '- ${money(f.credit)}'),
                  _line(f.balance < 0 ? 'Refunded to customer' : 'Balance paid', money(f.balance.abs()), bold: true),
                ],
                if (f.balance > 0) ...[
                  pw.Divider(height: 8, thickness: 0.5),
                  pw.Align(alignment: pw.Alignment.centerLeft, child: pw.Text('PAID BY', style: _small(7))),
                  for (final (label, amount) in paymentLines(sale)) _line(label, amount),
                ],
                if (f.saved > 0.5)
                  pw.Align(alignment: pw.Alignment.centerRight, child: pw.Text('You saved ${money(f.saved)}', style: pw.TextStyle(color: PdfColors.green800, fontWeight: pw.FontWeight.bold))),
                for (final rt in returns) _line('${rt['type'] == 'refund' ? 'Refunded' : 'Exchanged'} ${fmtDate(rt['return_date'])} (${rt['return_no']})', money(rt['amount'])),
              ]),
            ),
          ]),
          if (!cancelled) ...[pw.SizedBox(height: 14), for (final l in _returnPolicy(sale)) pw.Text(l, style: _small())],
          pw.SizedBox(height: 40),
          pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            pw.Text('Thank you for your business.', style: _small()),
            pw.Container(
              padding: const pw.EdgeInsets.only(top: 2),
              decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(width: 0.5))),
              child: pw.Text('Authorised signatory, ${company['company_name']}', style: _small()),
            ),
          ]),
        ]),
        if (cancelled) pw.Positioned.fill(child: _stamp('Cancelled')),
      ]),
    ],
  ));
  return doc.save();
}

/// Purchase order on A4.
Future<Uint8List> purchasePdf(Map p, Map company) async {
  final doc = pw.Document(theme: await _theme(), title: 'Purchase ${p['purchase_no']}');
  final items = (p['items'] as List).cast<Map>();
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4.copyWith(marginLeft: 36, marginRight: 36, marginTop: 36, marginBottom: 36),
    build: (_) => [
      pw.Stack(children: [
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            _companyBlock(company),
            pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
              pw.Text('PURCHASE ORDER', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: PdfColors.grey800)),
              pw.Text('PO No: ${p['purchase_no']}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              pw.Text('Date: ${fmtDate(p['purchase_date'])}'),
              pw.Text('Status: ${s(p['status']).toUpperCase()}'),
              if (s(p['received_at']).isNotEmpty) pw.Text('Received: ${fmtDate(p['received_at'])}'),
            ]),
          ]),
          pw.Divider(),
          _partyBlock('Supplier', p['supplier'], p['supplier_address'], p['supplier_phone'], p['supplier_gstin']),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontSize: 8, color: _grey, fontWeight: pw.FontWeight.bold),
            cellStyle: const pw.TextStyle(fontSize: 9),
            border: const pw.TableBorder(horizontalInside: pw.BorderSide(width: 0.3, color: PdfColors.grey400)),
            headerDecoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(width: 1))),
            cellAlignments: {3: pw.Alignment.topRight, 4: pw.Alignment.topRight, 5: pw.Alignment.topRight},
            columnWidths: {0: const pw.FixedColumnWidth(18), 1: const pw.FixedColumnWidth(80), 2: const pw.FlexColumnWidth(3)},
            headers: ['#', 'SKU', 'PRODUCT', 'QTY', 'RATE', 'AMOUNT'],
            data: [
              for (var i = 0; i < items.length; i++)
                [
                  '${i + 1}',
                  s(items[i]['sku']),
                  [s(items[i]['name']), s(items[i]['color']), s(items[i]['lot_no'])].where((e) => e.isNotEmpty).join(' · '),
                  '${qty(items[i]['qty'])} ${items[i]['unit']}',
                  money(items[i]['rate']),
                  money(items[i]['amount']),
                ],
            ],
          ),
          pw.SizedBox(height: 8),
          pw.Align(alignment: pw.Alignment.centerRight, child: pw.SizedBox(width: 200, child: _line('Total', money(p['total_amount']), bold: true))),
          if (s(p['notes']).isNotEmpty) pw.Text('Notes: ${p['notes']}', style: _small(9)),
          pw.SizedBox(height: 40),
          pw.Align(
            alignment: pw.Alignment.centerRight,
            child: pw.Container(
              decoration: const pw.BoxDecoration(border: pw.Border(top: pw.BorderSide(width: 0.5))),
              child: pw.Text('Authorised signatory, ${company['company_name']}', style: _small()),
            ),
          ),
        ]),
        if (p['status'] == 'cancelled') pw.Positioned.fill(child: _stamp('Cancelled')),
      ]),
    ],
  ));
  return doc.save();
}

/// Supplier or customer quotation on A4.
Future<Uint8List> quotationPdf(Map q, Map company) async {
  final doc = pw.Document(theme: await _theme(), title: 'Quotation ${q['quote_no']}');
  final items = (q['items'] as List).cast<Map>();
  final customer = q['type'] == 'customer';
  final lineDiscounts = items.any((it) => n(it['discount_amount']) > 0);
  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4.copyWith(marginLeft: 36, marginRight: 36, marginTop: 36, marginBottom: 36),
    build: (_) => [
      pw.Stack(children: [
        pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
            _companyBlock(company),
            pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
              pw.Text(customer ? 'QUOTATION' : 'SUPPLIER QUOTATION', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold, color: PdfColors.grey800)),
              pw.Text('No: ${q['quote_no']}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              pw.Text('Date: ${fmtDate(q['quote_date'])}'),
              if (s(q['valid_until']).isNotEmpty) pw.Text('Valid until: ${fmtDate(q['valid_until'])}'),
            ]),
          ]),
          pw.Divider(),
          _partyBlock(customer ? 'To' : 'From supplier', q['party'], q['party_address'], q['party_phone'], q['party_gstin']),
          pw.SizedBox(height: 10),
          pw.TableHelper.fromTextArray(
            headerStyle: pw.TextStyle(fontSize: 8, color: _grey, fontWeight: pw.FontWeight.bold),
            cellStyle: const pw.TextStyle(fontSize: 9),
            border: const pw.TableBorder(horizontalInside: pw.BorderSide(width: 0.3, color: PdfColors.grey400)),
            headerDecoration: const pw.BoxDecoration(border: pw.Border(bottom: pw.BorderSide(width: 1))),
            columnWidths: {0: const pw.FixedColumnWidth(18), 1: const pw.FlexColumnWidth(3)},
            cellAlignments: {for (var i = 2; i < 7; i++) i: pw.Alignment.topRight},
            headers: ['#', 'DESCRIPTION', 'QTY', if (customer) 'MRP', customer ? 'PRICE' : 'RATE', if (customer && lineDiscounts) 'DISC', 'AMOUNT'],
            data: [
              for (var i = 0; i < items.length; i++)
                [
                  '${i + 1}',
                  '${items[i]['name']}\n${[s(items[i]['sku']), s(items[i]['brand']), s(items[i]['color']), if (s(items[i]['size']).isNotEmpty) 'Size ${items[i]['size']}', if (customer) 'GST ${pct(items[i]['gst_percent'])}%'].where((e) => e.isNotEmpty).join(' · ')}',
                  '${qty(items[i]['qty'])} ${items[i]['unit']}',
                  if (customer) money(items[i]['mrp']),
                  money(items[i]['rate']),
                  if (customer && lineDiscounts) n(items[i]['discount_amount']) > 0 ? _lineDisc(items[i]) : '',
                  money(items[i]['amount']),
                ],
            ],
          ),
          pw.SizedBox(height: 10),
          pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.Expanded(
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                if (customer) ...[_gstTable(gstSummary(items)), pw.Text('Prices are inclusive of GST.', style: _small())],
                pw.SizedBox(height: 6),
                pw.Text(rupeesInWords(q['total_amount']), style: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold)),
                if (s(q['notes']).isNotEmpty) pw.Text('Notes: ${q['notes']}', style: _small(9)),
                pw.SizedBox(height: 6),
                pw.Text('This is a quotation, not a tax invoice.', style: _small()),
              ]),
            ),
            pw.SizedBox(width: 24),
            pw.SizedBox(
              width: 200,
              child: pw.Column(children: [
                _line('Subtotal', money(q['subtotal'])),
                if (n(q['discount_amount']) > 0)
                  _line('Discount${q['discount_type'] == 'percent' ? ' (${pct(q['discount_value'])}%)' : ''}', '- ${money(q['discount_amount'])}'),
                if (n(q['round_off']) != 0) _line('Round off', _signed(n(q['round_off']))),
                _line('Total', money(q['total_amount']), bold: true),
              ]),
            ),
          ]),
        ]),
        if (q['status'] == 'cancelled') pw.Positioned.fill(child: _stamp('Cancelled')),
      ]),
    ],
  ));
  return doc.save();
}

/// Sticker layouts. Thermal sizes print one sticker (or one row) per page; A4 lays them out in a grid.
class StickerSize {
  const StickerSize(this.name, this.w, this.h, this.font, this.bar, this.pad, {this.across = 1, this.gutter = 0, this.pageW, this.offset = 0, this.sheet = false});
  final String name;
  final double w, h, font, bar, pad, gutter, offset;
  final int across;
  final double? pageW;
  final bool sheet;
}

const stickerSizes = {
  'roll102x2': StickerSize('2 stickers across, 50 mm each (Bar Code Printer R220)', 50, 22, 6, 6, 1.5, across: 2, pageW: 102, offset: 7.5),
  'roll80x2': StickerSize('80 mm roll – 2 stickers across (RTP-81)', 34, 22, 6, 5.5, 1, across: 2, gutter: 4, pageW: 80, offset: 4),
  'roll80': StickerSize('80 mm roll – thermal receipt printer (RTP-81)', 80, 50, 13, 11, 4),
  '50x25': StickerSize('Sticker 50 × 25 mm', 50, 25, 7.5, 5.5, 1.5),
  '75x50': StickerSize('Sticker 75 × 50 mm', 75, 50, 12.5, 11, 3),
  'a4': StickerSize('A4 sheet (3 × 7, 63.5 × 38 mm)', 63.5, 38, 9.5, 8, 2.5, sheet: true),
};

/// BRAND / MODEL / SIZE / PRICE in bold, then the Code 128 barcode and its code.
Future<Uint8List> labelsPdf(List<Map> stickers, String sizeKey, {double rowPitch = 25, double shiftRight = 0, double shiftDown = 0}) async {
  final doc = pw.Document(theme: await _theme(), title: 'Barcode stickers');
  const mm = PdfPageFormat.mm;
  final sz = stickerSizes[sizeKey] ?? stickerSizes['50x25']!;
  final h = sz.across > 1 ? rowPitch - 3 : sz.h;

  pw.Widget sticker(Map p) {
    final code = s(p['barcode']).isNotEmpty ? s(p['barcode']) : s(p['sku']);
    final key = pw.TextStyle(fontSize: sz.font * 0.8, fontWeight: pw.FontWeight.bold);
    final val = pw.TextStyle(fontSize: sz.font, fontWeight: pw.FontWeight.bold);
    pw.TableRow row(String k, String v, [pw.TextStyle? style]) => pw.TableRow(children: [
          pw.Text(k, style: key),
          pw.Text(' : ', style: key),
          pw.Text(v.toUpperCase(), style: style ?? val, maxLines: 1, overflow: pw.TextOverflow.clip),
        ]);
    return pw.Container(
      width: sz.w * mm,
      height: h * mm,
      padding: pw.EdgeInsets.all(sz.pad * mm),
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        // The text shrinks to whatever room the barcode leaves, so nothing is ever cut off.
        pw.Expanded(
          child: pw.FittedBox(
            fit: pw.BoxFit.scaleDown,
            alignment: pw.Alignment.topLeft,
            child: pw.SizedBox(
              width: (sz.w - 2 * sz.pad) * mm,
              child: pw.Table(columnWidths: const {0: pw.IntrinsicColumnWidth(), 1: pw.IntrinsicColumnWidth(), 2: pw.FlexColumnWidth()}, children: [
                row('BRAND', s(p['brand'])),
                row('MODEL', s(p['model']).isNotEmpty ? s(p['model']) : s(p['name'])),
                row('SIZE', s(p['size'])),
                row('PRICE', money(p['selling_price']), pw.TextStyle(fontSize: sz.font * 1.3, fontWeight: pw.FontWeight.bold)),
              ]),
            ),
          ),
        ),
        pw.SizedBox(height: 0.5 * mm),
        pw.BarcodeWidget(barcode: pw.Barcode.code128(), data: code, drawText: false, height: sz.bar * mm, width: (sz.w - 2 * sz.pad) * mm * (sz.across > 1 ? 1 : 0.85)),
        pw.Text(code, style: pw.TextStyle(fontSize: sz.font * 0.8, fontWeight: pw.FontWeight.bold, letterSpacing: 1)),
      ]),
    );
  }

  if (sz.sheet) {
    doc.addPage(pw.MultiPage(
      pageFormat: PdfPageFormat.a4.copyWith(marginTop: 10 * mm, marginBottom: 10 * mm, marginLeft: 6 * mm, marginRight: 6 * mm),
      build: (_) => [pw.Wrap(spacing: 2 * mm, runSpacing: 2 * mm, children: stickers.map(sticker).toList())],
    ));
  } else if (sz.across > 1) {
    for (var i = 0; i < stickers.length; i += sz.across) {
      final row = stickers.sublist(i, (i + sz.across).clamp(0, stickers.length));
      doc.addPage(pw.Page(
        pageFormat: PdfPageFormat(sz.pageW! * mm, rowPitch * mm, marginAll: 0),
        build: (_) => pw.Padding(
          padding: pw.EdgeInsets.only(left: (sz.offset + shiftRight) * mm, top: (2 + shiftDown) * mm),
          child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            for (var k = 0; k < sz.across; k++) ...[
              if (k > 0) pw.SizedBox(width: sz.gutter * mm),
              k < row.length ? sticker(row[k]) : pw.SizedBox(width: sz.w * mm),
            ],
          ]),
        ),
      ));
    }
  } else {
    for (final p in stickers) {
      doc.addPage(pw.Page(pageFormat: PdfPageFormat(sz.w * mm, sz.h * mm, marginAll: 0), build: (_) => sticker(p)));
    }
  }
  if (stickers.isEmpty) doc.addPage(pw.Page(build: (_) => pw.Text('No stickers')));
  return doc.save();
}
