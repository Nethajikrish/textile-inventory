import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/bill.dart';
import '../core/format.dart';
import 'common.dart';

/// Line items for sales, quotations and purchases.
///
/// Scan or search in the box at the top: the product is added with qty 1 (or its qty goes up by 1 if it is
/// already on the bill) and the cursor goes straight back to the box for the next scan.
/// [priceField]: product field used for the rate ("selling_price" or "purchase_price").
/// [checkStock]: warn when qty is more than what is in stock (sales).
/// [showPricing]: MRP, GST and a discount per line (sales and customer quotations; prices include GST).
class ItemsEditor extends StatefulWidget {
  const ItemsEditor({
    super.key,
    required this.products,
    required this.lines,
    required this.onChanged,
    required this.priceField,
    this.checkStock = false,
    this.showPricing = false,
    this.pickerFocus,
  });

  final List<Map<String, dynamic>> products;
  final List<Line> lines;
  final VoidCallback onChanged;
  final String priceField;
  final bool checkStock, showPricing;
  final FocusNode? pickerFocus;

  @override
  State<ItemsEditor> createState() => _ItemsEditorState();
}

class _Ctrls {
  _Ctrls(Line l)
      : qty = TextEditingController(text: l.qty),
        rate = TextEditingController(text: l.rate),
        disc = TextEditingController(text: l.discountValue);
  final TextEditingController qty, rate, disc;
  final qtyFocus = FocusNode();
  void dispose() {
    qty.dispose();
    rate.dispose();
    disc.dispose();
    qtyFocus.dispose();
  }
}

class _ItemsEditorState extends State<ItemsEditor> {
  final _ctrls = <Line, _Ctrls>{};
  late final FocusNode _picker = widget.pickerFocus ?? FocusNode();
  String _unknown = '';

  Map<int, Map<String, dynamic>> get _byId => {for (final p in widget.products) idOf(p['id'])!: p};

  @override
  void dispose() {
    for (final c in _ctrls.values) {
      c.dispose();
    }
    if (widget.pickerFocus == null) _picker.dispose();
    super.dispose();
  }

  _Ctrls _c(Line l) => _ctrls.putIfAbsent(l, () => _Ctrls(l));

  void _add(Map<String, dynamic> p) {
    final id = idOf(p['id']);
    final existing = widget.lines.where((l) => l.productId == id).firstOrNull;
    setState(() => _unknown = '');
    if (existing != null) {
      existing.qty = Line.qty0(n(existing.qty) + 1);
      _c(existing).qty.text = existing.qty;
    } else {
      widget.lines.add(Line(productId: id, rate: Line.qty0(p[widget.priceField])));
    }
    widget.onChanged();
    _picker.requestFocus();
  }

  void _remove(Line l) {
    widget.lines.remove(l);
    _ctrls.remove(l)?.dispose();
    widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    final byId = _byId;
    final head = TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.black54);
    return CallbackShortcuts(
      bindings: {const SingleActivator(LogicalKeyboardKey.keyN, alt: true): () => _picker.requestFocus()},
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        ProductPicker(products: widget.products, onPicked: _add, focusNode: _picker, onNoMatch: (c) => setState(() => _unknown = c)),
        if (_unknown.isNotEmpty) Padding(padding: const EdgeInsets.only(top: 4), child: Text('No product found for "$_unknown"', style: const TextStyle(color: Colors.red))),
        const SizedBox(height: 10),
        Row(children: [
          Expanded(child: Text('PRODUCT', style: head)),
          SizedBox(width: 90, child: Text('QTY', style: head)),
          SizedBox(width: 110, child: Text(widget.showPricing ? 'PRICE (INCL. GST)' : 'RATE', style: head)),
          if (widget.showPricing) SizedBox(width: 150, child: Text('DISCOUNT', style: head)),
          SizedBox(width: 120, child: Text('AMOUNT', style: head, textAlign: TextAlign.right)),
          const SizedBox(width: 40),
        ]),
        const Divider(),
        if (widget.lines.isEmpty)
          const Padding(padding: EdgeInsets.all(12), child: Text('Scan a barcode or search above to add items.', style: TextStyle(color: Colors.black45))),
        for (final l in widget.lines) _row(l, byId[l.productId]),
        const SizedBox(height: 6),
        if (widget.showPricing)
          const Text('Scan: adds the product (qty 1, or +1 if already on the bill) · Enter in a field: back to scanning · Alt+N: scan box · Ctrl+S: save',
              style: TextStyle(fontSize: 12, color: Colors.black45)),
      ]),
    );
  }

  Widget _row(Line l, Map<String, dynamic>? p) {
    final c = _c(l);
    final short = widget.checkStock && p != null && n(l.qty) > n(p['stock_qty']);
    void back(String _) => _picker.requestFocus();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(
          child: Padding(
            padding: const EdgeInsets.only(right: 8, top: 4),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(p == null ? 'Product #${l.productId} (not available)' : productLabel(p), style: const TextStyle(fontWeight: FontWeight.w500)),
              if (p != null)
                Text(
                  [
                    if (widget.showPricing) ...[
                      'MRP ${money(p['mrp'])}',
                      if (n(p['mrp']) > n(p['selling_price'])) 'Disc ${money(n(p['mrp']) - n(p['selling_price']))}',
                      'GST ${pct(p['gst_percent'])}%',
                    ],
                    'In stock: ${qty(p['stock_qty'])} ${s(p['unit'])}${short ? ' — not enough stock' : ''}',
                  ].join(' · '),
                  style: TextStyle(fontSize: 12, color: short ? Colors.red : Colors.black54),
                ),
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: NumField(controller: c.qty, width: 82, focusNode: c.qtyFocus, onChanged: (v) => setState(() { l.qty = v; widget.onChanged(); }), onSubmitted: back),
        ),
        Padding(
          padding: const EdgeInsets.only(right: 8),
          child: NumField(controller: c.rate, width: 102, onChanged: (v) => setState(() { l.rate = v; widget.onChanged(); }), onSubmitted: back),
        ),
        if (widget.showPricing)
          SizedBox(
            width: 150,
            child: Row(children: [
              Expanded(child: NumField(controller: c.disc, hint: '0', onChanged: (v) => setState(() { l.discountValue = v; widget.onChanged(); }), onSubmitted: back)),
              const SizedBox(width: 4),
              DropdownButton<String>(
                value: l.discountType,
                items: const [DropdownMenuItem(value: 'percent', child: Text('%')), DropdownMenuItem(value: 'amount', child: Text('₹'))],
                onChanged: (v) => setState(() { l.discountType = v!; widget.onChanged(); }),
              ),
              const SizedBox(width: 8),
            ]),
          ),
        SizedBox(width: 120, child: Padding(padding: const EdgeInsets.only(top: 10), child: Text(money(l.amount), textAlign: TextAlign.right))),
        SizedBox(width: 40, child: IconButton(tooltip: 'Remove line', icon: const Icon(Icons.close, size: 18), onPressed: () => _remove(l))),
      ]),
    );
  }
}
