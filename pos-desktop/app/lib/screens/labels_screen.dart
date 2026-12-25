import 'package:flutter/material.dart';
import 'package:printing/printing.dart';

import '../core/format.dart';
import '../print/documents.dart';
import '../widgets/common.dart';

/// Barcode stickers: pick products and how many of each, choose the sticker size, print.
class LabelsScreen extends StatefulWidget {
  const LabelsScreen({super.key, this.initial = const {}});
  final Map<int, int> initial; // product id -> copies
  @override
  State<LabelsScreen> createState() => _LabelsScreenState();
}

class _LabelsScreenState extends State<LabelsScreen> {
  List<Map<String, dynamic>> _products = [];
  late final Map<int, int> _rows = {...widget.initial};
  late String _size = context.session.pref('stickerSize', 'roll102x2');
  late final _pitch = TextEditingController(text: context.session.pref('stickerRowPitch', '25'));
  late final _shift = TextEditingController(text: context.session.pref('stickerShift', '0'));
  late final _down = TextEditingController(text: context.session.pref('stickerShiftDown', '0'));
  int _version = 0;

  @override
  void initState() {
    super.initState();
    context.api.get('/products', {'all': 1}).then((d) {
      if (mounted) setState(() => _products = List<Map<String, dynamic>>.from(d));
    });
  }

  Map<int, Map<String, dynamic>> get _byId => {for (final p in _products) idOf(p['id'])!: p};

  List<Map> get _stickers {
    final byId = _byId;
    return [for (final e in _rows.entries) if (byId[e.key] != null) ...List.filled(e.value, byId[e.key]!)];
  }

  void _savePrefs() {
    final ss = context.session;
    ss.setPref('stickerSize', _size);
    ss.setPref('stickerRowPitch', _pitch.text);
    ss.setPref('stickerShift', _shift.text);
    ss.setPref('stickerShiftDown', _down.text);
    setState(() => _version++);
  }

  @override
  Widget build(BuildContext context) {
    final byId = _byId;
    final across = (stickerSizes[_size]?.across ?? 1) > 1;
    final stickers = _stickers;
    return Scaffold(
      appBar: AppBar(title: Text('Barcode stickers (${stickers.length})')),
      body: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        SizedBox(
          width: 520,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Pick(
                label: 'Sticker size',
                value: _size,
                width: 480,
                options: [for (final e in stickerSizes.entries) {'id': e.key, 'name': e.value.name}],
                onChanged: (v) {
                  _size = v;
                  _savePrefs();
                },
              ),
              if (across) ...[
                const SizedBox(height: 12),
                Wrap(spacing: 10, children: [
                  NumField(label: 'Row height incl. gap (mm)', controller: _pitch, width: 150, onSubmitted: (_) => _savePrefs()),
                  SizedBox(width: 150, child: TextField(controller: _shift, decoration: const InputDecoration(labelText: 'Move right (mm, - = left)', isDense: true), onSubmitted: (_) => _savePrefs())),
                  SizedBox(width: 150, child: TextField(controller: _down, decoration: const InputDecoration(labelText: 'Move down (mm, - = up)', isDense: true), onSubmitted: (_) => _savePrefs())),
                ]),
                TextButton(onPressed: _savePrefs, child: const Text('Apply')),
                const InfoBanner('In the print dialog set Margins to None and Scale to 100%. Print one row first; if the stickers sit off their labels, '
                    'measure how far and enter it in Move right / Move down. If they creep along the roll, measure from the top of one label to the next '
                    'and enter it as Row height.', color: Color(0xFF92400E)),
              ],
              if (_size == 'roll80')
                const InfoBanner('Load an 80 mm thermal sticker roll. In the printer preferences set the cutter to cut after each page.', color: Color(0xFF92400E)),
              const SizedBox(height: 12),
              ProductPicker(products: _products, hint: 'Add product (search or scan)...', onPicked: (p) => setState(() => _rows.putIfAbsent(idOf(p['id'])!, () => 1))),
              const SizedBox(height: 12),
              if (_rows.isEmpty) const Text('Add products above to print their barcode stickers.', style: TextStyle(color: Colors.black54)),
              for (final e in _rows.entries)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(byId[e.key] == null ? 'Product #${e.key}' : productLabel(byId[e.key]!)),
                  trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(icon: const Icon(Icons.remove), onPressed: e.value > 1 ? () => setState(() => _rows[e.key] = e.value - 1) : null),
                    Text('${e.value}'),
                    IconButton(icon: const Icon(Icons.add), onPressed: () => setState(() => _rows[e.key] = e.value + 1)),
                    IconButton(icon: const Icon(Icons.close), onPressed: () => setState(() => _rows.remove(e.key))),
                  ]),
                ),
            ]),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(
          child: stickers.isEmpty
              ? const Center(child: Text('Preview appears here', style: TextStyle(color: Colors.black45)))
              : PdfPreview(
                  key: ValueKey('$_version-${_rows.entries.map((e) => '${e.key}:${e.value}').join(',')}'),
                  build: (_) => labelsPdf(stickers, _size, rowPitch: n(_pitch.text) < 15 ? 25 : n(_pitch.text), shiftRight: n(_shift.text), shiftDown: n(_down.text)),
                  canChangeOrientation: false,
                  canChangePageFormat: false,
                  canDebug: false,
                  pdfFileName: 'stickers.pdf',
                ),
        ),
      ]),
    );
  }
}
