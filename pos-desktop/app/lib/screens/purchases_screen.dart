import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/bill.dart';
import '../core/format.dart';
import '../widgets/common.dart';
import '../widgets/items_editor.dart';
import 'print_screen.dart';

/// Purchase orders: created as "ordered"; receiving the goods adds the stock.
class PurchasesScreen extends StatefulWidget {
  const PurchasesScreen({super.key});
  @override
  State<PurchasesScreen> createState() => _PurchasesScreenState();
}

class _PurchasesScreenState extends State<PurchasesScreen> {
  List _items = [];
  int _total = 0, _page = 1;
  String _search = '', _status = '', _from = '', _to = '';
  String? _error;
  static const _per = 15;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await context.api.get('/purchases', {'page': _page, 'per_page': _per, 'search': _search, 'status': _status, 'from': _from, 'to': _to});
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

  Future<void> _act(Map p, String action, String question) async {
    if (!await confirm(context, question, danger: action == 'cancel')) return;
    if (!mounted) return;
    try {
      await context.api.post('/purchases/${p['id']}/$action');
      if (mounted) toast(context, action == 'receive' ? 'Goods received; stock updated' : 'Purchase order cancelled');
      _load();
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    }
  }

  Future<void> _new() async {
    final saved = await showFormDialog<bool>(context, title: 'New purchase', width: 1000, child: const PurchaseForm());
    if (saved == true) _load();
  }

  @override
  Widget build(BuildContext context) {
    final canWrite = context.session.canWrite;
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
          SearchBox(hint: 'Search PO no. or supplier...', onChanged: (v) => _filter(() => _search = v)),
          Pick(
            label: 'Status',
            value: _status,
            width: 170,
            placeholder: 'All statuses',
            options: const [{'id': 'ordered', 'name': 'Ordered'}, {'id': 'received', 'name': 'Received'}, {'id': 'cancelled', 'name': 'Cancelled'}],
            onChanged: (v) => _filter(() => _status = v),
          ),
          DateBox(label: 'From', value: _from, onChanged: (v) => _filter(() => _from = v)),
          DateBox(label: 'To', value: _to, onChanged: (v) => _filter(() => _to = v)),
          if (canWrite) FilledButton.icon(icon: const Icon(Icons.add), label: const Text('New purchase'), onPressed: _new),
        ]),
        const SizedBox(height: 12),
        ErrorBanner(_error),
        SimpleTable(
          columns: const ['PO no.', 'Date', 'Supplier', 'Status', 'Amount', ''],
          numeric: const {4},
          empty: 'No purchases found',
          rows: [
            for (final p in _items)
              [
                Text(s(p['purchase_no']), style: const TextStyle(fontFamily: 'monospace')),
                Text(fmtDate(p['purchase_date'])),
                Text(s(p['supplier'])),
                StatusBadge(s(p['status'])),
                Text(money(p['total_amount'])),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  RowAction('View / Print', () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PrintScreen.purchase(idOf(p['id'])!)))),
                  if (canWrite && p['status'] == 'ordered') ...[
                    RowAction('Receive', () => _act(p, 'receive', 'Mark ${p['purchase_no']} as received? The stock goes up now.'), color: Colors.green.shade700),
                    RowAction('Cancel', () => _act(p, 'cancel', 'Cancel purchase order ${p['purchase_no']}?'), color: Colors.red),
                  ],
                ]),
              ],
          ],
        ),
        Pager(page: _page, perPage: _per, total: _total, noun: 'purchases', onChange: (p) {
          _page = p;
          _load();
        }),
      ]),
    );
  }
}

class PurchaseForm extends StatefulWidget {
  const PurchaseForm({super.key});
  @override
  State<PurchaseForm> createState() => _PurchaseFormState();
}

class _PurchaseFormState extends State<PurchaseForm> {
  List _suppliers = [];
  List<Map<String, dynamic>> _products = [];
  final _lines = <Line>[];
  String _supplierId = '', _date = today();
  final _notes = TextEditingController();
  bool _receive = true;
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final api = context.api;
    Future.wait([api.get('/suppliers', {'all': 1}), api.get('/products', {'all': 1})]).then((r) {
      if (mounted) setState(() {
        _suppliers = r[0];
        _products = List<Map<String, dynamic>>.from(r[1]);
      });
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      await context.api.post('/purchases', {
        'supplier_id': _supplierId,
        'purchase_date': _date,
        'notes': _notes.text,
        'receive': _receive,
        'items': [for (final l in _lines) l.toJson()],
      });
      if (mounted) {
        toast(context, _receive ? 'Purchase saved and stock updated' : 'Purchase order created');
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
    final total = _lines.fold(0.0, (t, l) => t + l.amount);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save},
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ErrorBanner(_error),
        Wrap(spacing: 12, runSpacing: 12, children: [
          Pick(label: 'Supplier', value: _supplierId, options: _suppliers, placeholder: 'No supplier (direct purchase)', width: 320, onChanged: (v) => setState(() => _supplierId = v)),
          DateBox(label: 'Purchase date *', value: _date, onChanged: (v) => setState(() => _date = v.isEmpty ? today() : v)),
        ]),
        const SizedBox(height: 14),
        ItemsEditor(products: _products, lines: _lines, onChanged: () => setState(() {}), priceField: 'purchase_price'),
        const SizedBox(height: 10),
        Align(alignment: Alignment.centerRight, child: Text('Total ${money(total)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600))),
        const SizedBox(height: 10),
        field('Notes', _notes, width: 600),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          controlAffinity: ListTileControlAffinity.leading,
          value: _receive,
          onChanged: (v) => setState(() => _receive = v ?? false),
          title: const Text('Goods received now (stock goes up at once)'),
          subtitle: const Text('Untick to save as an order and receive it later.'),
        ),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving...' : 'Save purchase')),
        ]),
      ]),
    );
  }
}
