import 'dart:convert';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../core/bill.dart';
import '../core/format.dart';
import '../widgets/common.dart';

class _Col {
  const _Col(this.key, this.label, [this.type = '']);
  final String key, label, type; // type: money | qty | date | badge
  bool get numeric => type == 'money' || type == 'qty';
}

class _Report {
  const _Report(this.label, this.endpoint, this.filters, this.columns, this.totals, {this.transform});
  final String label, endpoint;
  final List<String> filters;
  final List<_Col> columns;
  final List<String> totals;
  final List Function(dynamic data)? transform; // turns the API answer into table rows
}

/// Money received per mode on completed bills. A split bill counts under each of its modes, so bills aren't totalled.
List _paymentRows(dynamic d) => [
      for (final m in d['modes']) {'mode': modeName(m['mode']), 'bills': m['bills'], 'amount': m['amount']},
      if (n(d['not_recorded']['bills']) > 0) {'mode': 'Not recorded (older bills)', ...Map<String, dynamic>.from(d['not_recorded'])},
    ];

const _reports = {
  'stock': _Report('Stock', '/reports/stock', ['category', 'low'], [
    _Col('sku', 'SKU'), _Col('name', 'Product'), _Col('category', 'Category'), _Col('color', 'Color'), _Col('lot_no', 'Lot'), _Col('unit', 'Unit'),
    _Col('stock_qty', 'Stock', 'qty'), _Col('min_stock', 'Min', 'qty'), _Col('purchase_price', 'Cost', 'money'), _Col('stock_value', 'Value', 'money'),
  ], ['stock_value']),
  'purchases': _Report('Purchases', '/reports/purchases', ['dates', 'supplier', 'status'], [
    _Col('purchase_no', 'PO no.'), _Col('purchase_date', 'Date', 'date'), _Col('supplier', 'Supplier'), _Col('gstin', 'GSTIN'),
    _Col('status', 'Status', 'badge'), _Col('items', 'Items', 'qty'), _Col('total_amount', 'Amount', 'money'),
  ], ['total_amount']),
  'sales': _Report('Sales', '/reports/sales', ['dates', 'customer'], [
    _Col('invoice_no', 'Invoice no.'), _Col('sale_date', 'Date', 'date'), _Col('customer', 'Customer'), _Col('gstin', 'GSTIN'),
    _Col('item_discount', 'Item discount', 'money'), _Col('subtotal', 'Subtotal', 'money'), _Col('discount_amount', 'Bill discount', 'money'),
    _Col('taxable_value', 'Taxable value', 'money'), _Col('cgst_amount', 'CGST', 'money'), _Col('sgst_amount', 'SGST', 'money'),
    _Col('round_off', 'Round off', 'money'), _Col('total_amount', 'Net amount', 'money'), _Col('returned_amount', 'Returned', 'money'),
  ], ['item_discount', 'subtotal', 'discount_amount', 'taxable_value', 'cgst_amount', 'sgst_amount', 'round_off', 'total_amount', 'returned_amount']),
  'payments': _Report('Payments', '/reports/payments', ['dates'], [
    _Col('mode', 'Payment mode'), _Col('bills', 'Bills', 'qty'), _Col('amount', 'Amount', 'money'),
  ], ['amount'], transform: _paymentRows),
  'returns': _Report('Returns', '/reports/returns', ['dates', 'customer'], [
    _Col('return_no', 'Return no.'), _Col('return_date', 'Date', 'date'), _Col('invoice_no', 'Against bill'), _Col('customer', 'Customer'),
    _Col('gstin', 'GSTIN'), _Col('type', 'Type', 'badge'), _Col('qty', 'Qty', 'qty'), _Col('taxable_value', 'Taxable value', 'money'),
    _Col('cgst_amount', 'CGST', 'money'), _Col('sgst_amount', 'SGST', 'money'), _Col('amount', 'Amount', 'money'),
  ], ['taxable_value', 'cgst_amount', 'sgst_amount', 'amount']),
  'supplierWise': _Report('Supplier-wise', '/reports/supplier-wise', ['dates'], [
    _Col('supplier', 'Supplier'), _Col('gstin', 'GSTIN'), _Col('purchases', 'Purchases', 'qty'), _Col('total_qty', 'Total qty', 'qty'),
    _Col('total_amount', 'Amount', 'money'),
  ], ['purchases', 'total_amount']),
};

class ReportsScreen extends StatefulWidget {
  const ReportsScreen({super.key});
  @override
  State<ReportsScreen> createState() => _ReportsScreenState();
}

class _ReportsScreenState extends State<ReportsScreen> {
  String _key = 'stock';
  String _from = monthStart(), _to = today(), _categoryId = '', _supplierId = '', _customerId = '', _status = '';
  bool _low = false;
  List _categories = [], _suppliers = [], _customers = [];
  List? _rows;
  String? _error;
  int _request = 0;

  _Report get _r => _reports[_key]!;

  @override
  void initState() {
    super.initState();
    final api = context.api;
    Future.wait([api.get('/categories'), api.get('/suppliers', {'all': 1}), api.get('/customers', {'all': 1})]).then((r) {
      if (mounted) setState(() {
        _categories = r[0];
        _suppliers = r[1];
        _customers = r[2];
      });
    });
    _load();
  }

  Future<void> _load() async {
    final f = _r.filters;
    final req = ++_request; // ignore a slow answer for an earlier report or filter
    setState(() {
      _rows = null;
      _error = null;
    });
    try {
      final d = await context.api.get(_r.endpoint, {
        if (f.contains('dates')) ...{'from': _from, 'to': _to},
        if (f.contains('category')) 'category_id': _categoryId,
        if (f.contains('low')) 'low': _low ? 1 : '',
        if (f.contains('supplier')) 'supplier_id': _supplierId,
        if (f.contains('customer')) 'customer_id': _customerId,
        if (f.contains('status')) 'status': _status,
      });
      if (mounted && req == _request) setState(() => _rows = _r.transform?.call(d) ?? d);
    } catch (e) {
      if (mounted && req == _request) setState(() => _error = errText(e));
    }
  }

  void _set(VoidCallback f) {
    f();
    _load();
  }

  String _show(_Col c, dynamic v) => switch (c.type) { 'money' => money(v), 'qty' => qty(v), 'date' => fmtDate(v), _ => s(v) };

  Future<void> _export() async {
    final rows = _rows ?? [];
    final suffix = _r.filters.contains('dates') ? '_${_from}_to_$_to' : '_${today()}';
    final name = '${_r.label.toLowerCase().replaceAll(RegExp(r'\W+'), '-')}-report$suffix.csv';
    final csv = toCsv(_r.columns.map((c) => c.label).toList(), [for (final r in rows) [for (final c in _r.columns) r[c.key]]]);
    final bytes = Uint8List.fromList(utf8.encode(csv));
    // Writes the file itself; returns where it went, or null if cancelled.
    final saved = await FilePicker.saveFile(dialogTitle: 'Save report', fileName: name, bytes: bytes, mimeType: 'text/csv');
    if (saved == null || !mounted) return;
    toast(context, 'Saved ${saved.scheme == 'file' ? saved.toFilePath() : name}');
  }

  @override
  Widget build(BuildContext context) {
    final f = _r.filters;
    final rows = _rows;
    final totals = {for (final k in _r.totals) k: (rows ?? []).fold(0.0, (t, r) => t + n(r[k]))};
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Toggle(value: _key, options: {for (final e in _reports.entries) e.key: e.value.label}, onChanged: (v) => _set(() => _key = v)),
        const SizedBox(height: 14),
        Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
          if (f.contains('dates')) ...[
            DateBox(label: 'From', value: _from, onChanged: (v) => _set(() => _from = v)),
            DateBox(label: 'To', value: _to, onChanged: (v) => _set(() => _to = v)),
          ],
          if (f.contains('category')) Pick(label: 'Category', value: _categoryId, options: _categories, placeholder: 'All categories', width: 200, onChanged: (v) => _set(() => _categoryId = v)),
          if (f.contains('supplier')) Pick(label: 'Supplier', value: _supplierId, options: _suppliers, placeholder: 'All suppliers', width: 220, onChanged: (v) => _set(() => _supplierId = v)),
          if (f.contains('customer')) Pick(label: 'Customer', value: _customerId, options: _customers, placeholder: 'All customers', width: 220, onChanged: (v) => _set(() => _customerId = v)),
          if (f.contains('status'))
            Pick(
              label: 'Status',
              value: _status,
              width: 190,
              placeholder: 'Ordered + received',
              options: const [{'id': 'ordered', 'name': 'Ordered'}, {'id': 'received', 'name': 'Received'}, {'id': 'cancelled', 'name': 'Cancelled'}],
              onChanged: (v) => _set(() => _status = v),
            ),
          if (f.contains('low')) FilterChip(label: const Text('Low stock only'), selected: _low, onSelected: (v) => _set(() => _low = v)),
          OutlinedButton.icon(onPressed: rows == null || rows.isEmpty ? null : _export, icon: const Icon(Icons.download), label: const Text('Export CSV (Excel)')),
        ]),
        const SizedBox(height: 12),
        ErrorBanner(_error),
        if (rows == null && _error == null) const LinearProgressIndicator(),
        if (rows != null)
          SimpleTable(
            columns: [for (final c in _r.columns) c.label],
            numeric: {for (var i = 0; i < _r.columns.length; i++) if (_r.columns[i].numeric) i},
            empty: 'No records for these filters',
            rows: [
              for (final r in rows) [for (final c in _r.columns) c.type == 'badge' ? StatusBadge(s(r[c.key])) : Text(_show(c, r[c.key]))],
              if (rows.isNotEmpty)
                [
                  for (var i = 0; i < _r.columns.length; i++)
                    Text(
                      i == 0 ? 'Total (${rows.length})' : (totals.containsKey(_r.columns[i].key) ? _show(_r.columns[i], totals[_r.columns[i].key]) : ''),
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                ],
            ],
          ),
      ]),
    );
  }
}
