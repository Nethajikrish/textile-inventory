import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/bill.dart';
import '../core/format.dart';
import '../widgets/common.dart';
import '../widgets/items_editor.dart';
import 'print_screen.dart';
import 'sales_screen.dart';

/// Customer quotations (become a bill) and supplier quotations (become a purchase order). Never change stock.
class QuotationsScreen extends StatefulWidget {
  const QuotationsScreen({super.key});
  @override
  State<QuotationsScreen> createState() => _QuotationsScreenState();
}

class _QuotationsScreenState extends State<QuotationsScreen> {
  String _type = 'customer';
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
      final d = await context.api.get('/quotations', {'type': _type, 'page': _page, 'per_page': _per, 'search': _search, 'status': _status, 'from': _from, 'to': _to});
      if (mounted) setState(() {
        _items = d['items'];
        _total = d['total'];
        _error = null;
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

  Future<void> _edit([Map? q]) async {
    final saved = await showFormDialog<bool>(context,
        title: q == null ? (_type == 'customer' ? 'New customer quotation' : 'New supplier quotation') : 'Edit ${q['quote_no']}',
        width: 1050,
        child: QuotationForm(type: _type, id: idOf(q?['id'])));
    if (saved == true) _load();
  }

  Future<void> _cancel(Map q) async {
    if (!await confirm(context, 'Cancel quotation ${q['quote_no']}?', danger: true)) return;
    if (!mounted) return;
    try {
      await context.api.post('/quotations/${q['id']}/cancel');
      _load();
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    }
  }

  Future<void> _convert(Map q) async {
    if (!await confirm(context, 'Make a purchase order from ${q['quote_no']} at the quoted rates? Stock goes up when the goods are received.')) return;
    if (!mounted) return;
    try {
      final r = await context.api.post('/quotations/${q['id']}/convert');
      if (mounted) toast(context, 'Purchase order ${r['purchase_no']} created');
      _load();
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final canSupplier = context.session.canWrite;
    final mayWrite = _type == 'customer' || canSupplier;
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Toggle(
          value: _type,
          options: {'customer': 'Customer quotations', if (canSupplier) 'supplier': 'Supplier quotations'},
          onChanged: (v) => _filter(() => _type = v),
        ),
        const SizedBox(height: 14),
        Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
          SearchBox(hint: 'Search quotation no. or party...', onChanged: (v) => _filter(() => _search = v)),
          Pick(
            label: 'Status',
            value: _status,
            width: 170,
            placeholder: 'All statuses',
            options: const [{'id': 'open', 'name': 'Open'}, {'id': 'converted', 'name': 'Converted'}, {'id': 'cancelled', 'name': 'Cancelled'}],
            onChanged: (v) => _filter(() => _status = v),
          ),
          DateBox(label: 'From', value: _from, onChanged: (v) => _filter(() => _from = v)),
          DateBox(label: 'To', value: _to, onChanged: (v) => _filter(() => _to = v)),
          if (mayWrite) FilledButton.icon(icon: const Icon(Icons.add), label: const Text('New quotation'), onPressed: () => _edit()),
        ]),
        const SizedBox(height: 12),
        ErrorBanner(_error),
        SimpleTable(
          columns: [_type == 'customer' ? 'Quotation no.' : 'Ref no.', 'Date', 'Valid until', _type == 'customer' ? 'Customer' : 'Supplier', 'Status', 'Amount', ''],
          numeric: const {5},
          empty: 'No quotations found',
          rows: [
            for (final q in _items)
              [
                Text(s(q['quote_no']), style: const TextStyle(fontFamily: 'monospace')),
                Text(fmtDate(q['quote_date'])),
                Text(fmtDate(q['valid_until'])),
                Text(s(q['party'])),
                Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  StatusBadge(s(q['status'])),
                  if (s(q['converted_no']).isNotEmpty) Text('→ ${q['converted_no']}', style: const TextStyle(fontSize: 11, color: Colors.black54)),
                ]),
                Text(money(q['total_amount'])),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  RowAction('View / Print', () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PrintScreen.quotation(idOf(q['id'])!)))),
                  if (mayWrite && q['status'] == 'open') ...[
                    RowAction('Edit', () => _edit(q)),
                    if (_type == 'customer')
                      RowAction('Make bill', () => openBillFromQuote(context, idOf(q['id'])!), color: Colors.green.shade700)
                    else
                      RowAction('Make PO', () => _convert(q), color: Colors.green.shade700),
                    RowAction('Cancel', () => _cancel(q), color: Colors.red),
                  ],
                ]),
              ],
          ],
        ),
        Pager(page: _page, perPage: _per, total: _total, noun: 'quotations', onChange: (p) {
          _page = p;
          _load();
        }),
      ]),
    );
  }
}

class QuotationForm extends StatefulWidget {
  const QuotationForm({super.key, required this.type, this.id});
  final String type;
  final int? id;
  @override
  State<QuotationForm> createState() => _QuotationFormState();
}

class _QuotationFormState extends State<QuotationForm> {
  bool get _customer => widget.type == 'customer';
  List _parties = [];
  List<Map<String, dynamic>> _products = [];
  final _lines = <Line>[];
  String _partyId = '', _date = today(), _validUntil = '';
  String _discountType = 'percent';
  final _discount = TextEditingController();
  final _notes = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final api = context.api;
    try {
      final r = await Future.wait([api.get(_customer ? '/customers' : '/suppliers', {'all': 1}), api.get('/products', {'all': 1})]);
      Map? q;
      if (widget.id != null) q = await api.get('/quotations/${widget.id}');
      if (!mounted) return;
      setState(() {
        _parties = r[0];
        _products = List<Map<String, dynamic>>.from(r[1]);
        if (q != null) {
          _partyId = s(_customer ? q['customer_id'] : q['supplier_id']);
          _date = s(q['quote_date']);
          _validUntil = s(q['valid_until']);
          _discountType = s(q['discount_type']).isEmpty ? 'percent' : s(q['discount_type']);
          _discount.text = n(q['discount_value']) == 0 ? '' : Line.qty0(q['discount_value']);
          _notes.text = s(q['notes']);
          _lines.addAll((q['items'] as List).cast<Map>().map(Line.fromSaved));
        }
      });
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    }
  }

  Bill get _bill {
    final byId = {for (final p in _products) idOf(p['id']): p};
    return computeBill([for (final l in _lines) if (byId[l.productId] != null) (l.amount, n(byId[l.productId]!['gst_percent']))], _discountType, n(_discount.text));
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() {
      _error = null;
      _saving = true;
    });
    final body = {
      'type': widget.type,
      _customer ? 'customer_id' : 'supplier_id': _partyId,
      'quote_date': _date,
      'valid_until': _validUntil,
      'discount_type': _discountType,
      'discount_value': n(_discount.text),
      'notes': _notes.text,
      'items': [for (final l in _lines) l.toJson()],
    };
    try {
      if (widget.id == null) {
        await context.api.post('/quotations', body);
      } else {
        await context.api.put('/quotations/${widget.id}', body);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() {
        _error = errText(e);
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = _bill;
    final supplierTotal = _lines.fold(0.0, (t, l) => t + l.amount);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save},
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        ErrorBanner(_error),
        if (!_customer) const InfoBanner('Enter the supplier\'s quoted rates. "Make PO" turns it into a purchase order at these rates.'),
        Wrap(spacing: 12, runSpacing: 12, children: [
          Pick(
            label: _customer ? 'Customer' : 'Supplier *',
            value: _partyId,
            options: _parties,
            width: 320,
            placeholder: _customer ? 'Walk-in customer (no customer)' : 'Select supplier',
            onChanged: (v) => setState(() => _partyId = v),
          ),
          DateBox(label: 'Quotation date *', value: _date, onChanged: (v) => setState(() => _date = v.isEmpty ? today() : v)),
          DateBox(label: 'Valid until', value: _validUntil, onChanged: (v) => setState(() => _validUntil = v)),
        ]),
        const SizedBox(height: 14),
        ItemsEditor(
          products: _products,
          lines: _lines,
          onChanged: () => setState(() {}),
          priceField: _customer ? 'selling_price' : 'purchase_price',
          showPricing: _customer,
        ),
        const SizedBox(height: 12),
        if (_customer)
          Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
            Toggle(value: _discountType, options: const {'percent': '% Percentage', 'amount': '₹ Amount'}, onChanged: (v) => setState(() => _discountType = v)),
            NumField(label: 'Discount', controller: _discount, width: 160, hint: '0', onChanged: (_) => setState(() {})),
          ]),
        const SizedBox(height: 10),
        field('Notes', _notes, width: 600),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            width: 320,
            child: _customer
                ? Column(children: [
                    TotalLine('Subtotal (incl. GST)', money(b.subtotal)),
                    if (b.discount > 0) TotalLine('Discount', '- ${money(b.discount)}'),
                    TotalLine('Taxable value', money(b.taxable), small: true),
                    TotalLine('CGST + SGST', money(b.gst), small: true),
                    if (b.roundOff != 0) TotalLine('Round off', money(b.roundOff)),
                    TotalLine('Total', money(b.total), bold: true),
                  ])
                : TotalLine('Total', money(supplierTotal), bold: true),
          ),
        ),
        const SizedBox(height: 16),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving...' : 'Save quotation')),
        ]),
      ]),
    );
  }
}
