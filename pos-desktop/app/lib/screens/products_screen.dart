import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../core/bill.dart';
import '../core/format.dart';
import '../widgets/common.dart';
import 'labels_screen.dart';
import 'shell.dart';

const _gstRates = [0, 5, 12, 18, 28];
const _fabricTypes = ['Cotton', 'Silk', 'Polyester', 'Linen', 'Wool', 'Rayon', 'Viscose', 'Nylon', 'Denim', 'Blended'];

class ProductsScreen extends StatefulWidget {
  const ProductsScreen({super.key});
  @override
  State<ProductsScreen> createState() => _ProductsScreenState();
}

class _ProductsScreenState extends State<ProductsScreen> {
  List _items = [];
  int _total = 0, _page = 1;
  String _search = '', _categoryId = '';
  bool _lowOnly = false;
  List _categories = [], _units = [], _brands = [];
  final _picked = <int, Map>{}; // for printing stickers
  String? _error;
  static const _per = 15;

  @override
  void initState() {
    super.initState();
    _load();
    final api = context.api;
    Future.wait([api.get('/categories'), api.get('/units'), api.get('/brands')]).then((r) {
      if (mounted) setState(() {
        _categories = r[0];
        _units = r[1];
        _brands = r[2];
      });
    });
  }

  Future<void> _load() async {
    try {
      final d = await context.api.get('/products', {'page': _page, 'per_page': _per, 'search': _search, 'category_id': _categoryId, 'low': _lowOnly ? 1 : ''});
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

  Future<void> _edit([Map? p]) async {
    final saved = await showFormDialog<bool>(context, title: p == null ? 'New product' : 'Edit product', width: 820,
        child: _ProductForm(product: p, categories: _categories, units: _units, brands: _brands));
    if (saved == true) _load();
  }

  Future<void> _delete(Map p) async {
    if (!await confirm(context, 'Delete ${p['name']}? Its purchase and sales history is kept.', danger: true)) return;
    if (!mounted) return;
    await context.api.delete('/products/${p['id']}');
    _load();
  }

  void _stickers(List<Map> products) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => LabelsScreen(initial: {for (final p in products) idOf(p['id'])!: 2})));

  @override
  Widget build(BuildContext context) {
    final canWrite = context.session.canWrite;
    final api = context.api;
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
          SearchBox(hint: 'Search name, SKU, barcode, brand, color...', width: 320, onChanged: (v) => _filter(() => _search = v)),
          Pick(label: 'Category', value: _categoryId, options: _categories, placeholder: 'All categories', width: 190, onChanged: (v) => _filter(() => _categoryId = v)),
          FilterChip(label: const Text('Low stock only'), selected: _lowOnly, onSelected: (v) => _filter(() => _lowOnly = v)),
          const SizedBox(width: 24),
          OutlinedButton.icon(
            icon: const Icon(Icons.qr_code_2),
            label: Text('Print stickers${_picked.isEmpty ? '' : ' (${_picked.length})'}'),
            onPressed: () => _stickers(_picked.values.toList()),
          ),
          if (canWrite) FilledButton.icon(icon: const Icon(Icons.add), label: const Text('Add product'), onPressed: () => _edit()),
        ]),
        const SizedBox(height: 12),
        ErrorBanner(_error),
        SimpleTable(
          columns: const ['', '', 'SKU / Barcode', 'Name', 'Type', 'Color / Size', 'Lot', 'Stock', 'Price', ''],
          empty: 'No products found',
          rows: [
            for (final p in _items)
              [
                Checkbox(
                  value: _picked.containsKey(idOf(p['id'])),
                  onChanged: (v) => setState(() => v == true ? _picked[idOf(p['id'])!] = p : _picked.remove(idOf(p['id']))),
                ),
                s(p['image']).isEmpty
                    ? Container(width: 40, height: 40, color: Colors.grey.shade200)
                    : Image.network(api.assetUrl(s(p['image'])), width: 40, height: 40, fit: BoxFit.cover, errorBuilder: (_, _, _) => const SizedBox(width: 40)),
                Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(s(p['sku']), style: const TextStyle(fontFamily: 'monospace')),
                  if (s(p['barcode']).isNotEmpty) Text(s(p['barcode']), style: const TextStyle(fontSize: 11, color: Colors.black54)),
                ]),
                Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(s(p['name'])),
                  if (s(p['brand']).isNotEmpty) Text(s(p['brand']), style: const TextStyle(fontSize: 11, color: Colors.black54)),
                ]),
                Text(s(p['fabric_type'])),
                Text([s(p['color']), s(p['size'])].where((e) => e.isNotEmpty).join(' / ')),
                Text(s(p['lot_no'])),
                Text('${qty(p['stock_qty'])} ${p['unit']}',
                    style: n(p['stock_qty']) <= n(p['min_stock']) ? const TextStyle(color: Colors.red, fontWeight: FontWeight.w600) : null),
                Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  if (n(p['mrp']) > n(p['selling_price']))
                    Text(money(p['mrp']), style: const TextStyle(fontSize: 11, color: Colors.black45, decoration: TextDecoration.lineThrough)),
                  Text(money(p['selling_price'])),
                  Text('GST ${pct(p['gst_percent'])}%', style: const TextStyle(fontSize: 11, color: Colors.black54)),
                ]),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  RowAction('Sticker', () => _stickers([p]), color: Colors.black54),
                  RowAction('Ledger', () => ShellNav.of(context).go('stock', {'tab': 'ledger', 'product': idOf(p['id'])}), color: Colors.black54),
                  if (canWrite) RowAction('Edit', () => _edit(p)),
                  if (canWrite) RowAction('Delete', () => _delete(p), color: Colors.red),
                ]),
              ],
          ],
        ),
        Pager(page: _page, perPage: _per, total: _total, noun: 'products', onChange: (p) {
          _page = p;
          _load();
        }),
      ]),
    );
  }
}

class _ProductForm extends StatefulWidget {
  const _ProductForm({this.product, required this.categories, required this.units, required this.brands});
  final Map? product;
  final List categories, units, brands;
  @override
  State<_ProductForm> createState() => _ProductFormState();
}

class _ProductFormState extends State<_ProductForm> {
  late final Map p = widget.product ?? {};
  late final _c = {
    for (final k in ['sku', 'barcode', 'name', 'model', 'fabric_type', 'color', 'size', 'gsm', 'width_inch', 'lot_no', 'purchase_price', 'mrp', 'discount_value', 'min_stock', 'opening_stock'])
      k: TextEditingController(text: _initial(k)),
  };
  late String _brand = s(p['brand']);
  late String _categoryId = s(p['category_id']);
  late String _unitId = s(p['unit_id']).isNotEmpty ? s(p['unit_id']) : _pieceUnit();
  late String _gst = p.isEmpty ? '5' : pct(p['gst_percent']);
  late String _discountType = s(p['discount_type']).isEmpty ? 'percent' : s(p['discount_type']);
  late String _image = s(p['image']);
  Uint8List? _newImage;
  String _newImageName = '';
  String? _error;
  bool _saving = false;

  String _initial(String k) {
    final v = p[k];
    if (v == null) return '';
    if (v is num) return v == 0 && k != 'mrp' && k != 'purchase_price' ? '' : (v == v.roundToDouble() ? v.toInt().toString() : v.toString());
    return v.toString();
  }

  /// New products start as Piece; the Unit can still be changed.
  String _pieceUnit() {
    for (final u in widget.units) {
      if (RegExp(r'^(piece|pieces|pc|pcs)$', caseSensitive: false).hasMatch(s(u['name'])) || RegExp(r'^(pc|pcs)$', caseSensitive: false).hasMatch(s(u['short_name']))) {
        return s(u['id']);
      }
    }
    return '';
  }

  Future<void> _pickImage() async {
    final f = await FilePicker.pickFile(type: FileType.custom, allowedExtensions: ['jpg', 'jpeg', 'png', 'webp']);
    if (f == null) return;
    final bytes = await f.readAsBytes();
    setState(() {
      _newImage = bytes;
      _newImageName = f.name;
    });
  }

  Future<void> _removeImage() async {
    await context.api.delete('/products/${p['id']}/image');
    setState(() => _image = '');
  }

  Future<void> _save() async {
    setState(() {
      _error = null;
      _saving = true;
    });
    final api = context.api;
    try {
      final body = {
        for (final e in _c.entries) e.key: e.value.text.trim(),
        'brand': _brand,
        'category_id': _categoryId,
        'unit_id': _unitId,
        'gst_percent': _gst,
        'discount_type': _discountType,
      };
      var id = idOf(p['id']);
      if (id != null) {
        await api.put('/products/$id', body);
      } else {
        id = idOf((await api.post('/products', body))['id']);
      }
      if (_newImage != null) await api.upload('/products/$id/image', 'image', _newImage!, _newImageName);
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
    final editing = p.isNotEmpty;
    final price = sellingPrice(_c['mrp']!.text, _discountType, _c['discount_value']!.text);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ErrorBanner(_error),
      Wrap(spacing: 12, runSpacing: 14, children: [
        field('SKU *', _c['sku']!),
        field('Name *', _c['name']!),
        field('Barcode', _c['barcode']!, hint: 'Auto-generated if blank'),
        Pick(label: 'Brand', value: _brand, options: [for (final b in widget.brands) {'id': b['name'], 'name': b['name']}], placeholder: 'No brand', onChanged: (v) => setState(() => _brand = v)),
        field('Model', _c['model']!),
        Pick(label: 'Category', value: _categoryId, options: widget.categories, placeholder: '—', onChanged: (v) => setState(() => _categoryId = v)),
        Pick(label: 'Unit *', value: _unitId, options: widget.units, placeholder: 'Select', onChanged: (v) => setState(() => _unitId = v)),
        SizedBox(
          width: 220,
          child: Autocomplete<String>(
            initialValue: TextEditingValue(text: _c['fabric_type']!.text),
            optionsBuilder: (v) => _fabricTypes.where((t) => t.toLowerCase().contains(v.text.toLowerCase())),
            onSelected: (v) => _c['fabric_type']!.text = v,
            fieldViewBuilder: (ctx, ctrl, focus, _) => TextField(
              controller: ctrl,
              focusNode: focus,
              decoration: const InputDecoration(labelText: 'Fabric type', isDense: true),
              onChanged: (v) => _c['fabric_type']!.text = v,
            ),
          ),
        ),
        field('Color', _c['color']!),
        field('Size', _c['size']!, hint: 'e.g. M, 32, Free'),
        field('GSM', _c['gsm']!, keyboard: TextInputType.number),
        field('Width (inch)', _c['width_inch']!, keyboard: TextInputType.number),
        field('Lot / design no.', _c['lot_no']!),
        field('Purchase price', _c['purchase_price']!, keyboard: TextInputType.number),
        SizedBox(width: 220, child: TextField(controller: _c['mrp'], decoration: const InputDecoration(labelText: 'MRP / actual price (₹)', isDense: true), onChanged: (_) => setState(() {}))),
        SizedBox(
          width: 220,
          child: Row(children: [
            DropdownButton<String>(
              value: _discountType,
              items: const [DropdownMenuItem(value: 'percent', child: Text('%')), DropdownMenuItem(value: 'amount', child: Text('₹'))],
              onChanged: (v) => setState(() => _discountType = v!),
            ),
            const SizedBox(width: 8),
            Expanded(child: TextField(controller: _c['discount_value'], decoration: const InputDecoration(labelText: 'Discount', isDense: true, hintText: '0'), onChanged: (_) => setState(() {}))),
          ]),
        ),
        SizedBox(
          width: 220,
          child: InputDecorator(
            decoration: const InputDecoration(labelText: 'Selling price (incl. GST)', isDense: true, filled: true, fillColor: Color(0xFFF8FAFC)),
            child: Text(money(price), style: const TextStyle(fontWeight: FontWeight.w600)),
          ),
        ),
        Pick(label: 'GST % *', value: _gst, options: [for (final r in _gstRates) {'id': '$r', 'name': '$r%'}], onChanged: (v) => setState(() => _gst = v)),
        field('Min stock (alert level)', _c['min_stock']!, keyboard: TextInputType.number),
        if (!editing) field('Opening stock', _c['opening_stock']!, keyboard: TextInputType.number),
      ]),
      if (editing)
        Padding(
          padding: const EdgeInsets.only(top: 10),
          child: Text('Current stock: ${qty(p['stock_qty'])} ${s(p['unit'])}. Change stock through purchases, sales or Stock → Adjust.',
              style: const TextStyle(fontSize: 12, color: Colors.black54)),
        ),
      const SizedBox(height: 14),
      Row(children: [
        if (_newImage != null)
          Image.memory(_newImage!, width: 64, height: 64, fit: BoxFit.cover)
        else if (_image.isNotEmpty)
          Image.network(context.api.assetUrl(_image), width: 64, height: 64, fit: BoxFit.cover),
        const SizedBox(width: 12),
        OutlinedButton.icon(onPressed: _pickImage, icon: const Icon(Icons.image_outlined), label: const Text('Choose image (JPG, PNG or WebP, max 2 MB)')),
        if (_image.isNotEmpty && _newImage == null) TextButton(onPressed: _removeImage, child: const Text('Remove image', style: TextStyle(color: Colors.red))),
      ]),
      const SizedBox(height: 18),
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        const SizedBox(width: 8),
        FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving...' : 'Save')),
      ]),
    ]);
  }
}
