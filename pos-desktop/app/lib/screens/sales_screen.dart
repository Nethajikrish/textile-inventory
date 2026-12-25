import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/bill.dart';
import '../core/format.dart';
import '../widgets/common.dart';
import '../widgets/items_editor.dart';
import '../widgets/payments.dart';
import 'print_screen.dart';
import 'shell.dart';

/// Tabs: New Invoice / Sales List / Returns.  args: {tab, exchange: return id, quote: quotation id}
class SalesScreen extends StatefulWidget {
  const SalesScreen({super.key, this.args = const {}});
  final Map<String, dynamic> args;
  @override
  State<SalesScreen> createState() => _SalesScreenState();
}

class _SalesScreenState extends State<SalesScreen> {
  late String _tab = widget.args['tab'] ?? 'new';
  int _newKey = 0;
  Map<String, dynamic> _newArgs = const {};

  void _openNew([Map<String, dynamic> args = const {}]) => setState(() {
        _tab = 'new';
        _newArgs = args;
        _newKey++;
      });

  @override
  void initState() {
    super.initState();
    _newArgs = widget.args;
  }

  @override
  Widget build(BuildContext context) {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Toggle(
        value: _tab,
        options: const {'new': 'New Invoice', 'list': 'Sales List', 'returns': 'Returns'},
        onChanged: (t) => t == 'new' ? _openNew() : setState(() => _tab = t),
      ),
      const SizedBox(height: 16),
      Expanded(
        child: switch (_tab) {
          'list' => SalesList(onExchange: (rid) => _openNew({'exchange': rid})),
          'returns' => ReturnsList(onUseCredit: (rid) => _openNew({'exchange': rid})),
          _ => NewInvoice(key: ValueKey(_newKey), args: _newArgs, onSaved: () => _openNew(), onCancel: () => setState(() => _tab = 'list')),
        },
      ),
    ]);
  }
}

// ---------------------------------------------------------------------------------------------------
class NewInvoice extends StatefulWidget {
  const NewInvoice({super.key, required this.args, required this.onSaved, required this.onCancel});
  final Map<String, dynamic> args;
  final VoidCallback onSaved, onCancel;
  @override
  State<NewInvoice> createState() => _NewInvoiceState();
}

class _NewInvoiceState extends State<NewInvoice> {
  List<Map<String, dynamic>> _customers = [], _products = [], _counters = [];
  final _lines = <Line>[];
  String _billNo = '';
  String _customerId = '';
  String _counterId = '';
  String _date = today();
  final _time = TextEditingController(text: nowTime());
  String _discountType = 'percent';
  final _discount = TextEditingController();
  final _notes = TextEditingController();
  Map<String, dynamic>? _credit; // exchange return used on this bill
  Map<String, dynamic>? _quote; // customer quotation this bill is made from
  String? _error;
  bool _saving = false;
  final _picker = FocusNode();
  final _pay = Payments();

  @override
  void initState() {
    super.initState();
    _load();
  }

  // Every change to the bill (items, discount, exchange credit) re-syncs the amount the payments must add up to,
  // outside build so the pre-filled Cash amount never changes a text box mid-frame.
  @override
  void setState(VoidCallback fn) {
    super.setState(() {
      fn();
      _pay.sync(_bill.total - n(_credit?['amount']));
    });
  }

  @override
  void dispose() {
    _picker.dispose();
    _pay.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final api = context.api;
    try {
      final r = await Future.wait([
        api.get('/customers', {'all': 1}),
        api.get('/products', {'all': 1}),
        api.get('/counters'),
        api.get('/sales/next-number'),
      ]);
      if (!mounted) return;
      final saved = context.session.counterId;
      setState(() {
        _customers = List<Map<String, dynamic>>.from(r[0]);
        _products = List<Map<String, dynamic>>.from(r[1]);
        _counters = List<Map<String, dynamic>>.from(r[2]);
        _billNo = s(r[3]['invoice_no']);
        // Keep the counter this computer used last; otherwise the first one.
        _counterId = _counters.any((c) => s(c['id']) == saved) ? saved : (_counters.isEmpty ? '' : s(_counters.first['id']));
      });
      if (widget.args['exchange'] != null) await _loadCredit(widget.args['exchange']);
      if (widget.args['quote'] != null) await _loadQuote(widget.args['quote']);
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    }
    _picker.requestFocus();
  }

  Future<void> _loadCredit(dynamic id) async {
    final ret = Map<String, dynamic>.from(await context.api.get('/returns/$id'));
    setState(() {
      if (ret['type'] != 'exchange' || ret['exchange_sale_id'] != null) {
        _error = 'Exchange credit ${ret['return_no']} is not available';
      } else {
        _credit = ret;
        _customerId = s(ret['customer_id']);
      }
    });
  }

  Future<void> _loadQuote(dynamic id) async {
    final q = Map<String, dynamic>.from(await context.api.get('/quotations/$id'));
    setState(() {
      if (q['type'] != 'customer' || q['status'] != 'open') {
        _error = 'Quotation ${q['quote_no']} is no longer open';
        return;
      }
      final items = List<Map>.from(q['items']);
      final gone = items.where((it) => n(it['is_active']) == 0).map((it) => s(it['name'])).toList();
      if (gone.isNotEmpty) _error = 'Left out, no longer in Products: ${gone.join(', ')}';
      _quote = q;
      _customerId = s(q['customer_id']);
      _discountType = s(q['discount_type']);
      _discount.text = n(q['discount_value']) == 0 ? '' : Line.qty0(q['discount_value']);
      _notes.text = s(q['notes']);
      _lines.addAll(items.where((it) => n(it['is_active']) != 0).map(Line.fromSaved));
    });
  }

  Map<int, Map<String, dynamic>> get _byId => {for (final p in _products) idOf(p['id'])!: p};

  Bill get _bill {
    final byId = _byId;
    return computeBill([for (final l in _lines) if (byId[l.productId] != null) (l.amount, n(byId[l.productId]!['gst_percent']))], _discountType, n(_discount.text));
  }

  String? _discountError(Bill b) {
    final v = n(_discount.text);
    if (_discountType == 'percent' && v > 100) return 'Discount % must be between 0 and 100';
    if (b.discount > b.subtotal) return 'Discount cannot exceed the subtotal';
    if (_lines.any((l) => l.discount > l.gross)) return 'An item discount cannot exceed the line amount';
    return null;
  }

  Future<void> _save() async {
    if (_saving) return;
    final b = _bill;
    final err = _discountError(b) ?? (_lines.isEmpty ? 'Add at least one item' : null) ?? _pay.error;
    if (err != null) return setState(() => _error = err);
    setState(() {
      _error = null;
      _saving = true;
    });
    context.session.counterId = _counterId;
    try {
      final res = await context.api.post('/sales', {
        'customer_id': _customerId,
        'counter_id': _counterId,
        'sale_date': _date,
        'sale_time': _time.text,
        'discount_type': _discountType,
        'discount_value': n(_discount.text),
        'notes': _notes.text,
        'items': [for (final l in _lines) l.toJson()],
        'exchange_return_id': _credit?['id'],
        'quotation_id': _quote?['id'],
        'payments': _pay.toJson(),
      });
      if (!mounted) return;
      await Navigator.of(context).push(MaterialPageRoute(builder: (_) => PrintScreen.invoice(idOf(res['id'])!)));
      widget.onSaved(); // fresh bill for the next customer
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = errText(e);
          _saving = false;
        });
      }
    }
  }

  Future<void> _quickCustomer() async {
    final name = TextEditingController();
    final phone = TextEditingController();
    final created = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (c) {
        String? error;
        return StatefulBuilder(
          builder: (c, setD) {
            Future<void> save() async {
              if (name.text.trim().isEmpty) return setD(() => error = 'Name is required');
              try {
                final r = await context.api.post('/customers', {'name': name.text.trim(), 'phone': phone.text.trim()});
                if (c.mounted) Navigator.pop(c, {'id': r['id'], 'name': name.text.trim(), 'phone': phone.text.trim()});
              } catch (e) {
                setD(() => error = errText(e));
              }
            }

            return AlertDialog(
              title: const Text('New customer'),
              content: SizedBox(
                width: 380,
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  ErrorBanner(error),
                  TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Name *'), onSubmitted: (_) => save()),
                  const SizedBox(height: 10),
                  TextField(controller: phone, decoration: const InputDecoration(labelText: 'Phone'), onSubmitted: (_) => save()),
                  const SizedBox(height: 8),
                  const Text('Email, GSTIN and address can be added later under Customers.', style: TextStyle(fontSize: 12, color: Colors.black54)),
                ]),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
                FilledButton(onPressed: save, child: const Text('Add & select')),
              ],
            );
          },
        );
      },
    );
    if (created != null) {
      setState(() {
        _customers = [..._customers, created]..sort((a, b) => s(a['name']).toLowerCase().compareTo(s(b['name']).toLowerCase()));
        _customerId = s(created['id']);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = _bill;
    final byId = _byId;
    final creditAmount = n(_credit?['amount']);
    final balance = b.total - creditAmount;
    final mrpTotal = _lines.fold(0.0, (t, l) => t + n(l.qty) * [n(byId[l.productId]?['mrp']), n(l.rate)].reduce((a, c) => a > c ? a : c));
    final saved = mrpTotal - b.total;
    final discErr = _discountError(b);
    final isPercent = _discountType == 'percent';

    void addPayment() {
      if (_pay.due == 0) return;
      final row = _pay.add();
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        row.focus.requestFocus();
        row.amount.selection = TextSelection(baseOffset: 0, extentOffset: row.amount.text.length);
      });
    }

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true): _save,
        const SingleActivator(LogicalKeyboardKey.enter, control: true): _save,
        const SingleActivator(LogicalKeyboardKey.keyP, alt: true): addPayment,
      },
      child: Focus(
        autofocus: true,
        child: SingleChildScrollView(
          child: Panel(
            padding: const EdgeInsets.all(20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                const Text('Bill No. ', style: TextStyle(color: Colors.black54)),
                Text(_billNo.isEmpty ? '…' : _billNo, style: const TextStyle(fontFamily: 'monospace', fontSize: 18, fontWeight: FontWeight.w600)),
                const Text('  (auto-generated; confirmed when saved)', style: TextStyle(fontSize: 12, color: Colors.black45)),
              ]),
              const SizedBox(height: 12),
              ErrorBanner(_error),
              if (_credit != null)
                InfoBanner('Exchange: ${money(creditAmount)} credit from ${_credit!['return_no']} (bill ${_credit!['invoice_no']}) is taken off this bill.'),
              if (_quote != null)
                InfoBanner('From quotation ${_quote!['quote_no']}, at the quoted prices. Saving this bill closes the quotation and takes the items out of stock.'),
              Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Pick(
                    label: 'Customer',
                    value: _customerId,
                    options: _customers,
                    width: 340,
                    placeholder: 'Walk-in customer (no customer)',
                    labelOf: (c) => s(c['phone']).isEmpty ? s(c['name']) : '${c['name']} · ${c['phone']}',
                    onChanged: (v) => setState(() => _customerId = v),
                  ),
                  TextButton(onPressed: _quickCustomer, child: const Text('+ New customer')),
                ]),
                Pick(label: 'Counter', value: _counterId, options: _counters, placeholder: 'No counter', width: 170, onChanged: (v) => setState(() => _counterId = v)),
                DateBox(label: 'Bill date *', value: _date, onChanged: (v) => setState(() => _date = v.isEmpty ? today() : v)),
                field('Bill time * (HH:MM)', _time, width: 140),
              ]),
              const SizedBox(height: 16),
              ItemsEditor(
                products: _products,
                lines: _lines,
                onChanged: () => setState(() {}),
                priceField: 'selling_price',
                checkStock: true,
                showPricing: true,
                pickerFocus: _picker,
              ),
              const SizedBox(height: 16),
              Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
                Toggle(value: _discountType, options: const {'percent': '% Percentage', 'amount': '₹ Amount'}, onChanged: (v) => setState(() => _discountType = v)),
                NumField(label: isPercent ? 'Bill discount %' : 'Bill discount (₹)', controller: _discount, width: 170, hint: '0', onChanged: (_) => setState(() {})),
                if (discErr != null) Text(discErr, style: const TextStyle(color: Colors.red)),
              ]),
              const SizedBox(height: 12),
              field('Notes', _notes, width: 600),
              const SizedBox(height: 16),
              Align(
                alignment: Alignment.centerRight,
                child: SizedBox(
                  width: 340,
                  child: Column(children: [
                    const Divider(),
                    TotalLine('Subtotal (incl. GST)', money(b.subtotal)),
                    if (b.discount > 0) TotalLine('Discount${isPercent ? ' (${pct(_discount.text)}%)' : ''}', '- ${money(b.discount)}'),
                    TotalLine('Taxable value', money(b.taxable), small: true),
                    TotalLine('CGST', money(b.cgst), small: true),
                    TotalLine('SGST', money(b.sgst), small: true),
                    if (b.roundOff != 0) TotalLine('Round off', '${b.roundOff > 0 ? '+' : '-'} ${money(b.roundOff.abs())}'),
                    TotalLine('Net amount', money(b.total), bold: true),
                    if (_credit != null) ...[
                      TotalLine('Exchange credit', '- ${money(creditAmount)}'),
                      TotalLine(balance < 0 ? 'Refund to customer' : 'Balance to pay', money(balance.abs()), bold: true),
                    ],
                    if (saved > 0.5)
                      Align(alignment: Alignment.centerRight, child: Text('Customer saves ${money(saved)} on MRP', style: TextStyle(color: Colors.green.shade700, fontSize: 12))),
                  ]),
                ),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerRight,
                child: PaymentsEditor(payments: _pay, hasCredit: _credit != null, onChanged: () => setState(() {}), onAdd: addPayment),
              ),
              const SizedBox(height: 16),
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                OutlinedButton(onPressed: widget.onCancel, child: const Text('Cancel')),
                const SizedBox(width: 8),
                FilledButton.icon(
                  onPressed: _saving ? null : _save,
                  icon: const Icon(Icons.save_outlined),
                  label: Text(_saving ? 'Saving...' : 'Save bill  (Ctrl+S)'),
                ),
              ]),
            ]),
          ),
        ),
      ),
    );
  }
}

// ---------------------------------------------------------------------------------------------------
class SalesList extends StatefulWidget {
  const SalesList({super.key, required this.onExchange});
  final ValueChanged<int> onExchange;
  @override
  State<SalesList> createState() => _SalesListState();
}

class _SalesListState extends State<SalesList> {
  List _items = [];
  int _total = 0, _page = 1;
  String _search = '', _status = '', _from = '', _to = '';
  String? _error, _notice;
  static const _per = 15;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await context.api.get('/sales', {'page': _page, 'per_page': _per, 'search': _search, 'status': _status, 'from': _from, 'to': _to});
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

  Future<void> _cancel(Map s0) async {
    if (!await confirm(context, 'Cancel invoice ${s0['invoice_no']}? The stock will be added back.', danger: true)) return;
    if (!mounted) return;
    try {
      await context.api.post('/sales/${s0['id']}/cancel');
      _load();
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    }
  }

  Future<void> _return(Map s0) async {
    final r = await showReturnDialog(context, idOf(s0['id'])!);
    if (r == null || !mounted) return;
    if (r['type'] == 'exchange') return widget.onExchange(idOf(r['id'])!);
    setState(() => _notice = 'Return ${r['return_no']} saved. Refund ${money(r['amount'])} to the customer. Stock added back.');
    _load();
  }

  @override
  Widget build(BuildContext context) {
    final canCancel = context.session.canWrite;
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
          SearchBox(hint: 'Search bill no. or customer...', onChanged: (v) => _filter(() => _search = v)),
          Pick(label: 'Status', value: _status, options: const [{'id': 'completed', 'name': 'Completed'}, {'id': 'cancelled', 'name': 'Cancelled'}], placeholder: 'All statuses', width: 170, onChanged: (v) => _filter(() => _status = v)),
          DateBox(label: 'From', value: _from, onChanged: (v) => _filter(() => _from = v)),
          DateBox(label: 'To', value: _to, onChanged: (v) => _filter(() => _to = v)),
        ]),
        const SizedBox(height: 12),
        ErrorBanner(_error),
        if (_notice != null) InfoBanner(_notice!, color: Colors.green.shade800),
        SimpleTable(
          columns: const ['Bill no.', 'Date & time', 'Counter', 'Customer', 'Status', 'Amount', ''],
          numeric: const {5},
          empty: 'No invoices found',
          rows: [
            for (final x in _items)
              [
                Text(s(x['invoice_no']), style: const TextStyle(fontFamily: 'monospace')),
                Text('${fmtDate(x['sale_date'])} ${fmtTime(x['sale_time'])}'),
                Text(s(x['counter'])),
                Text(s(x['customer'])),
                StatusBadge(s(x['status'])),
                Column(crossAxisAlignment: CrossAxisAlignment.end, mainAxisSize: MainAxisSize.min, children: [
                  Text(money(x['total_amount'])),
                  if (n(x['returned_amount']) > 0) Text('Returned ${money(x['returned_amount'])}', style: const TextStyle(fontSize: 11, color: Colors.red)),
                ]),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  RowAction('View / Print', () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PrintScreen.invoice(idOf(x['id'])!)))),
                  RowAction('Duplicate bill', () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PrintScreen.invoice(idOf(x['id'])!, duplicate: true))), color: Colors.black54),
                  if (canCancel && x['returnable'] == true) RowAction('Return', () => _return(x), color: Colors.amber.shade800),
                  if (canCancel && x['status'] == 'completed') RowAction('Cancel', () => _cancel(x), color: Colors.red),
                ]),
              ],
          ],
        ),
        Pager(page: _page, perPage: _per, total: _total, noun: 'invoices', onChange: (p) {
          setState(() => _page = p);
          _load();
        }),
      ]),
    );
  }
}

/// Take goods back against a bill, for a refund or as credit towards an exchange. Returns the saved return.
Future<Map<String, dynamic>?> showReturnDialog(BuildContext context, int saleId) {
  return showFormDialog<Map<String, dynamic>>(context, title: 'Return', width: 760, child: _ReturnForm(saleId: saleId));
}

class _ReturnForm extends StatefulWidget {
  const _ReturnForm({required this.saleId});
  final int saleId;
  @override
  State<_ReturnForm> createState() => _ReturnFormState();
}

class _ReturnFormState extends State<_ReturnForm> {
  Map<String, dynamic>? _sale;
  final _qty = <int, TextEditingController>{};
  String _type = 'refund';
  final _notes = TextEditingController();
  String? _error;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    context.api.get('/sales/${widget.saleId}').then((d) {
      if (mounted) setState(() => _sale = Map<String, dynamic>.from(d));
    }).catchError((e) {
      if (mounted) setState(() => _error = errText(e));
    });
  }

  double get _value => [
        for (final it in (_sale?['items'] as List? ?? []))
          n(_qty[idOf(it['id'])]?.text) / n(it['qty']) * (n(it['taxable_amount']) + n(it['gst_amount'])),
      ].fold(0.0, (a, b) => a + b);

  Future<void> _save() async {
    setState(() {
      _error = null;
      _saving = true;
    });
    try {
      final items = [for (final e in _qty.entries) if (n(e.value.text) > 0) {'sale_item_id': e.key, 'qty': n(e.value.text)}];
      final r = await context.api.post('/sales/${widget.saleId}/returns', {'type': _type, 'items': items, 'notes': _notes.text});
      if (mounted) Navigator.pop(context, Map<String, dynamic>.from(r));
    } catch (e) {
      if (mounted) setState(() {
        _error = errText(e);
        _saving = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final sale = _sale;
    if (sale == null) return Padding(padding: const EdgeInsets.all(20), child: _error == null ? const LinearProgressIndicator() : ErrorBanner(_error));
    final value = _value;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('Against ${sale['invoice_no']}. Bill date ${fmtDate(sale['sale_date'])}. Returns accepted until ${fmtDate(sale['return_until'])} (${sale['return_days']} days).',
          style: const TextStyle(color: Colors.black54)),
      const SizedBox(height: 10),
      ErrorBanner(_error),
      Table(
        columnWidths: const {0: FlexColumnWidth(), 1: FixedColumnWidth(110), 2: FixedColumnWidth(110), 3: FixedColumnWidth(120)},
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          const TableRow(children: [Text('PRODUCT'), Text('SOLD', textAlign: TextAlign.right), Text('CAN RETURN', textAlign: TextAlign.right), Padding(padding: EdgeInsets.only(left: 12), child: Text('RETURN QTY'))]),
          for (final it in sale['items'] as List)
            () {
              final left = n(it['qty']) - n(it['returned_qty']);
              final c = _qty.putIfAbsent(idOf(it['id'])!, TextEditingController.new);
              return TableRow(children: [
                Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: Text('${it['name']}${s(it['size']).isEmpty ? '' : ' (${it['size']})'}')),
                Text('${qty(it['qty'])} ${it['unit']}', textAlign: TextAlign.right),
                Text(qty(left), textAlign: TextAlign.right),
                Padding(
                  padding: const EdgeInsets.only(left: 12, top: 4, bottom: 4),
                  child: left <= 0 ? const Text('—') : NumField(controller: c, onChanged: (_) => setState(() {})),
                ),
              ]);
            }(),
        ],
      ),
      const SizedBox(height: 14),
      Row(children: [
        Toggle(value: _type, options: const {'refund': 'Refund', 'exchange': 'Exchange'}, onChanged: (v) => setState(() => _type = v)),
        const Spacer(),
        Text('${_type == 'refund' ? 'Refund' : 'Exchange credit'}: about ${money(value.roundToDouble())}', style: const TextStyle(fontWeight: FontWeight.w600)),
      ]),
      if (_type == 'exchange') const Padding(padding: EdgeInsets.only(top: 6), child: Text('A new bill opens next, with this credit taken off the amount to pay.', style: TextStyle(fontSize: 12, color: Colors.black54))),
      const SizedBox(height: 12),
      field('Notes', _notes, width: 700),
      const SizedBox(height: 16),
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        const SizedBox(width: 8),
        FilledButton(onPressed: _saving || value <= 0 ? null : _save, child: Text(_saving ? 'Saving...' : 'Save return')),
      ]),
    ]);
  }
}

// ---------------------------------------------------------------------------------------------------
class ReturnsList extends StatefulWidget {
  const ReturnsList({super.key, required this.onUseCredit});
  final ValueChanged<int> onUseCredit;
  @override
  State<ReturnsList> createState() => _ReturnsListState();
}

class _ReturnsListState extends State<ReturnsList> {
  List _items = [];
  int _total = 0, _page = 1;
  String _search = '';
  String? _error;
  static const _per = 15;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await context.api.get('/returns', {'page': _page, 'per_page': _per, 'search': _search});
      if (mounted) setState(() {
        _items = d['items'];
        _total = d['total'];
      });
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    }
  }

  void _open(dynamic saleId) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PrintScreen.invoice(idOf(saleId)!)));

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SearchBox(width: 360, hint: 'Search return no., bill no. or customer...', onChanged: (v) {
          _search = v;
          _page = 1;
          _load();
        }),
        const SizedBox(height: 12),
        ErrorBanner(_error),
        SimpleTable(
          columns: const ['Return no.', 'Date', 'Against bill', 'Customer', 'Type', 'Qty', 'Amount', ''],
          numeric: const {5, 6},
          empty: 'No returns found',
          rows: [
            for (final r in _items)
              [
                Text(s(r['return_no']), style: const TextStyle(fontFamily: 'monospace')),
                Text(fmtDate(r['return_date'])),
                RowAction(s(r['invoice_no']), () => _open(r['sale_id'])),
                Text(s(r['customer'])),
                StatusBadge(s(r['type'])),
                Text(qty(r['qty'])),
                Text(money(r['amount'])),
                if (r['type'] == 'exchange')
                  r['exchange_sale_id'] != null
                      ? RowAction('Used on ${r['exchange_invoice_no']}', () => _open(r['exchange_sale_id']), color: Colors.black54)
                      : RowAction('Use on new bill', () => widget.onUseCredit(idOf(r['id'])!))
                else
                  const SizedBox(),
              ],
          ],
        ),
        Pager(page: _page, perPage: _per, total: _total, noun: 'returns', onChange: (p) {
          _page = p;
          _load();
        }),
      ]),
    );
  }
}

/// Used by Quotations -> "Make bill".
void openBillFromQuote(BuildContext context, int quoteId) => ShellNav.of(context).go('sales', {'tab': 'new', 'quote': quoteId});
