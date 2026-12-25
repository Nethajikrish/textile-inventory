import 'package:flutter/material.dart';

import '../core/format.dart';
import '../widgets/common.dart';

const _txnTypes = ['opening', 'purchase', 'sale', 'adjustment', 'return', 'damage'];

/// Tabs: Summary / Ledger / Low stock.  args: {tab, product: id}
class StockScreen extends StatefulWidget {
  const StockScreen({super.key, this.args = const {}});
  final Map<String, dynamic> args;
  @override
  State<StockScreen> createState() => _StockScreenState();
}

class _StockScreenState extends State<StockScreen> {
  late String _tab = widget.args['tab'] ?? 'summary';
  List<Map<String, dynamic>> _products = [];
  int _reload = 0;

  @override
  void initState() {
    super.initState();
    context.api.get('/products', {'all': 1}).then((d) {
      if (mounted) setState(() => _products = List<Map<String, dynamic>>.from(d));
    });
  }

  Future<void> _adjust() async {
    final done = await showFormDialog<bool>(context, title: 'Stock adjustment', width: 640, child: _AdjustForm(products: _products));
    if (done == true && mounted) {
      setState(() => _reload++);
      context.session.refreshLow();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Toggle(value: _tab, options: const {'summary': 'Current stock', 'ledger': 'Stock ledger', 'alerts': 'Low stock'}, onChanged: (v) => setState(() => _tab = v)),
        const Spacer(),
        if (context.session.canWrite) FilledButton.icon(icon: const Icon(Icons.tune), label: const Text('Adjust stock'), onPressed: _adjust),
      ]),
      const SizedBox(height: 16),
      Expanded(
        child: switch (_tab) {
          'ledger' => _Ledger(key: ValueKey('l$_reload'), products: _products, productId: s(widget.args['product'])),
          'alerts' => _Alerts(key: ValueKey('a$_reload')),
          _ => _Summary(key: ValueKey('s$_reload')),
        },
      ),
    ]);
  }
}

class _Summary extends StatefulWidget {
  const _Summary({super.key});
  @override
  State<_Summary> createState() => _SummaryState();
}

class _SummaryState extends State<_Summary> {
  String _group = 'product', _categoryId = '';
  List _rows = [], _categories = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    context.api.get('/categories').then((d) {
      if (mounted) setState(() => _categories = d);
    });
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await context.api.get('/stock/summary', {'group': _group, 'category_id': _categoryId});
      if (mounted) setState(() => _rows = d);
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final value = _rows.fold(0.0, (t, r) => t + n(r['value']));
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
          Toggle(value: _group, options: const {'product': 'By product', 'color': 'By color', 'lot': 'By lot'}, onChanged: (v) {
            _group = v;
            _load();
          }),
          Pick(label: 'Category', value: _categoryId, options: _categories, placeholder: 'All categories', width: 200, onChanged: (v) {
            _categoryId = v;
            _load();
          }),
          Text('Total value at cost: ${money(value)}', style: const TextStyle(fontWeight: FontWeight.w600)),
        ]),
        const SizedBox(height: 12),
        ErrorBanner(_error),
        SimpleTable(
          columns: [_group == 'product' ? 'Product' : (_group == 'color' ? 'Color' : 'Lot'), 'Unit', 'Products', 'Qty', 'Value (cost)', 'Low items'],
          numeric: const {2, 3, 4, 5},
          rows: [
            for (final r in _rows)
              [
                Text(s(r['label'])),
                Text(s(r['unit'])),
                Text('${r['products']}'),
                Text(qty(r['qty'])),
                Text(money(r['value'])),
                Text('${r['low_items']}', style: n(r['low_items']) > 0 ? const TextStyle(color: Colors.red, fontWeight: FontWeight.w600) : null),
              ],
          ],
        ),
      ]),
    );
  }
}

class _Ledger extends StatefulWidget {
  const _Ledger({super.key, required this.products, this.productId = ''});
  final List<Map<String, dynamic>> products;
  final String productId;
  @override
  State<_Ledger> createState() => _LedgerState();
}

class _LedgerState extends State<_Ledger> {
  late String _productId = widget.productId;
  String _type = '', _from = '', _to = '';
  List _items = [];
  int _total = 0, _page = 1;
  String? _error;
  static const _per = 20;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await context.api.get('/stock/ledger', {'page': _page, 'per_page': _per, 'product_id': _productId, 'type': _type, 'from': _from, 'to': _to});
      if (mounted) setState(() {
        _items = d['items'];
        _total = d['total'];
      });
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    }
  }

  void _filter(VoidCallback f) {
    setState(() {
      f();
      _page = 1;
    });
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final product = widget.products.where((p) => s(p['id']) == _productId).firstOrNull;
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
          SizedBox(
            width: 380,
            child: product == null
                ? ProductPicker(products: widget.products, hint: 'Filter by product (search or scan)...', onPicked: (p) => _filter(() => _productId = s(p['id'])))
                : InputChip(label: Text(productLabel(product), overflow: TextOverflow.ellipsis), onDeleted: () => _filter(() => _productId = '')),
          ),
          Pick(
            label: 'Type',
            value: _type,
            width: 160,
            placeholder: 'All types',
            options: [for (final t in _txnTypes) {'id': t, 'name': t}],
            onChanged: (v) => _filter(() => _type = v),
          ),
          DateBox(label: 'From', value: _from, onChanged: (v) => _filter(() => _from = v)),
          DateBox(label: 'To', value: _to, onChanged: (v) => _filter(() => _to = v)),
        ]),
        const SizedBox(height: 12),
        ErrorBanner(_error),
        SimpleTable(
          columns: const ['Date & time', 'Product', 'Type', 'In', 'Out', 'Balance', 'Remarks', 'By'],
          numeric: const {3, 4, 5},
          empty: 'No stock movements found',
          rows: [
            for (final l in _items)
              [
                Text('${fmtDate(l['created_at'])} ${fmtTime(s(l['created_at']).length > 11 ? s(l['created_at']).substring(11) : '')}'),
                Text('${l['sku']} — ${l['name']}${s(l['color']).isEmpty ? '' : ' · ${l['color']}'}'),
                StatusBadge(s(l['txn_type'])),
                Text(n(l['qty_in']) > 0 ? qty(l['qty_in']) : '', style: const TextStyle(color: Colors.green)),
                Text(n(l['qty_out']) > 0 ? qty(l['qty_out']) : '', style: const TextStyle(color: Colors.red)),
                Text('${qty(l['balance'])} ${l['unit']}'),
                Text(s(l['remarks'])),
                Text(s(l['user'])),
              ],
          ],
        ),
        Pager(page: _page, perPage: _per, total: _total, noun: 'entries', onChange: (p) {
          _page = p;
          _load();
        }),
      ]),
    );
  }
}

class _Alerts extends StatefulWidget {
  const _Alerts({super.key});
  @override
  State<_Alerts> createState() => _AlertsState();
}

class _AlertsState extends State<_Alerts> {
  List? _rows;
  @override
  void initState() {
    super.initState();
    context.api.get('/stock/alerts').then((d) {
      if (mounted) setState(() => _rows = d);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_rows == null) return const Center(child: CircularProgressIndicator());
    return SingleChildScrollView(
      child: SimpleTable(
        columns: const ['SKU', 'Product', 'Color', 'Lot', 'In stock', 'Minimum', 'Short by'],
        numeric: const {4, 5, 6},
        empty: 'No products are below their minimum stock',
        rows: [
          for (final p in _rows!)
            [
              Text(s(p['sku'])),
              Text(s(p['name'])),
              Text(s(p['color'])),
              Text(s(p['lot_no'])),
              Text('${qty(p['stock_qty'])} ${p['unit']}', style: const TextStyle(color: Colors.red, fontWeight: FontWeight.w600)),
              Text(qty(p['min_stock'])),
              Text(qty(n(p['min_stock']) - n(p['stock_qty']))),
            ],
        ],
      ),
    );
  }
}

class _AdjustForm extends StatefulWidget {
  const _AdjustForm({required this.products});
  final List<Map<String, dynamic>> products;
  @override
  State<_AdjustForm> createState() => _AdjustFormState();
}

class _AdjustFormState extends State<_AdjustForm> {
  Map<String, dynamic>? _product;
  String _type = 'damage', _direction = 'out';
  final _qty = TextEditingController();
  final _remarks = TextEditingController();
  String? _error;
  bool _saving = false;

  Future<void> _save() async {
    if (_product == null) return setState(() => _error = 'Select a product');
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      final r = await context.api.post('/stock/adjust', {
        'product_id': _product!['id'],
        'type': _type,
        'direction': _direction,
        'qty': n(_qty.text),
        'remarks': _remarks.text,
      });
      if (mounted) {
        toast(context, 'Stock adjusted. New balance: ${qty(r['balance'])} ${s(_product!['unit'])}');
        Navigator.pop(context, true);
      }
    } catch (e) {
      if (mounted) setState(() {
        _error = errText(e);
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ErrorBanner(_error),
      if (_product == null)
        ProductPicker(products: widget.products, hint: 'Product (search or scan)...', onPicked: (p) => setState(() => _product = p))
      else
        InputChip(label: Text('${productLabel(_product!)} — in stock ${qty(_product!['stock_qty'])} ${_product!['unit']}'), onDeleted: () => setState(() => _product = null)),
      const SizedBox(height: 14),
      Toggle(
        value: _type,
        options: const {'damage': 'Damage (out)', 'return': 'Return (in)', 'adjustment': 'Correction'},
        onChanged: (v) => setState(() {
          _type = v;
          if (v == 'damage') _direction = 'out';
          if (v == 'return') _direction = 'in';
        }),
      ),
      if (_type == 'adjustment') ...[
        const SizedBox(height: 10),
        Toggle(value: _direction, options: const {'in': 'Add stock', 'out': 'Remove stock'}, onChanged: (v) => setState(() => _direction = v)),
      ],
      const SizedBox(height: 14),
      NumField(label: 'Quantity *', controller: _qty, width: 160),
      const SizedBox(height: 12),
      field(_type == 'adjustment' ? 'Reason *' : 'Remarks', _remarks, width: 580),
      const SizedBox(height: 16),
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        const SizedBox(width: 8),
        FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving...' : 'Save adjustment')),
      ]),
    ]);
  }
}
