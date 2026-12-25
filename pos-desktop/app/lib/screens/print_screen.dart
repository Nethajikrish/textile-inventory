import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../core/format.dart';
import '../print/documents.dart';
import '../widgets/common.dart';

/// Print preview for a sales bill, purchase order or quotation, with Print and Save as PDF.
class PrintScreen extends StatefulWidget {
  const PrintScreen._(this.kind, this.id, {this.duplicate = false});
  factory PrintScreen.invoice(int id, {bool duplicate = false}) => PrintScreen._('invoice', id, duplicate: duplicate);
  factory PrintScreen.purchase(int id) => PrintScreen._('purchase', id);
  factory PrintScreen.quotation(int id) => PrintScreen._('quotation', id);

  final String kind;
  final int id;
  final bool duplicate;

  @override
  State<PrintScreen> createState() => _PrintScreenState();
}

class _PrintScreenState extends State<PrintScreen> {
  Map<String, dynamic>? _doc;
  String? _error;
  late bool _duplicate = widget.duplicate;
  late String _format = context.session.billFormat;

  String get _path => switch (widget.kind) { 'invoice' => '/sales', 'purchase' => '/purchases', _ => '/quotations' };

  @override
  void initState() {
    super.initState();
    context.api.get('$_path/${widget.id}').then((d) {
      if (mounted) setState(() => _doc = Map<String, dynamic>.from(d));
    }).catchError((e) {
      if (mounted) setState(() => _error = errText(e));
    });
  }

  String get _title => switch (widget.kind) {
        'invoice' => 'Bill ${s(_doc?['invoice_no'])}${_duplicate ? ' (Duplicate)' : ''}',
        'purchase' => 'Purchase ${s(_doc?['purchase_no'])}',
        _ => 'Quotation ${s(_doc?['quote_no'])}',
      };

  Future<Uint8List> _build() {
    final company = context.session.company;
    return switch (widget.kind) {
      'invoice' => invoicePdf(_doc!, company, format: _format, duplicate: _duplicate),
      'purchase' => purchasePdf(_doc!, company),
      _ => quotationPdf(_doc!, company),
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(_doc == null ? 'Loading...' : _title),
        actions: [
          if (widget.kind == 'invoice' && _doc != null) ...[
            Toggle(value: _duplicate ? 'dup' : 'orig', options: const {'orig': 'Original', 'dup': 'Duplicate'}, onChanged: (v) => setState(() => _duplicate = v == 'dup')),
            const SizedBox(width: 12),
            Toggle(
              value: _format,
              options: const {'receipt': '80 mm receipt', 'a4': 'A4 / PDF'},
              onChanged: (v) => setState(() {
                _format = v;
                context.session.billFormat = v;
              }),
            ),
            const SizedBox(width: 16),
          ],
        ],
      ),
      body: _error != null
          ? Center(child: ErrorBanner(_error))
          : _doc == null
              ? const Center(child: CircularProgressIndicator())
              : PdfPreview(
                  key: ValueKey('$_format$_duplicate'),
                  build: (_) => _build(),
                  canChangeOrientation: false,
                  canChangePageFormat: false,
                  canDebug: false,
                  pdfFileName: '${_title.replaceAll(RegExp(r'[^\w-]+'), '_')}.pdf',
                  maxPageWidth: _format == 'receipt' && widget.kind == 'invoice' ? 420 : 820,
                ),
    );
  }
}
