import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/api.dart';
import '../core/format.dart';
import '../core/session.dart';

/// Makes the [Session] available to every screen.
class SessionScope extends InheritedNotifier<Session> {
  const SessionScope({super.key, required Session session, required super.child}) : super(notifier: session);

  static Session of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<SessionScope>()!.notifier!;
  static Session read(BuildContext context) => context.getInheritedWidgetOfExactType<SessionScope>()!.notifier!;
}

extension SessionContext on BuildContext {
  Session get session => SessionScope.read(this);
  Api get api => SessionScope.read(this).api;
}

const brand = Color(0xFF4F46E5); // indigo-600

void toast(BuildContext context, String message, {bool error = false}) {
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(message),
      backgroundColor: error ? Colors.red.shade700 : Colors.green.shade700,
      behavior: SnackBarBehavior.floating,
      width: 520,
    ));
}

String errText(Object e) => e is ApiException ? e.message : 'Something went wrong: $e';

Future<bool> confirm(BuildContext context, String message, {String ok = 'Yes', bool danger = false}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      content: Text(message),
      actions: [
        TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('No')),
        FilledButton(
          style: danger ? FilledButton.styleFrom(backgroundColor: Colors.red.shade700) : null,
          onPressed: () => Navigator.pop(c, true),
          child: Text(ok),
        ),
      ],
    ),
  );
  return r ?? false;
}

class ErrorBanner extends StatelessWidget {
  const ErrorBanner(this.message, {super.key});
  final String? message;
  @override
  Widget build(BuildContext context) {
    if (message == null || message!.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(6)),
      child: Text(message!, style: TextStyle(color: Colors.red.shade800)),
    );
  }
}

class InfoBanner extends StatelessWidget {
  const InfoBanner(this.message, {super.key, this.color});
  final String message;
  final Color? color;
  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(color: (color ?? brand).withValues(alpha: 0.08), borderRadius: BorderRadius.circular(6)),
        child: Text(message, style: TextStyle(color: color ?? const Color(0xFF3730A3))),
      );
}

class StatusBadge extends StatelessWidget {
  const StatusBadge(this.status, {super.key});
  final String status;
  @override
  Widget build(BuildContext context) {
    final c = switch (status) {
      'completed' || 'received' || 'converted' => Colors.green,
      'cancelled' => Colors.red,
      'ordered' || 'open' => Colors.amber,
      'refund' => Colors.orange,
      _ => Colors.blueGrey,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(color: c.withValues(alpha: 0.15), borderRadius: BorderRadius.circular(10)),
      child: Text(status, style: TextStyle(fontSize: 12, color: Color.lerp(c, Colors.black, 0.45))),
    );
  }
}

/// White rounded panel.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = const EdgeInsets.all(16)});
  final Widget child;
  final EdgeInsets padding;
  @override
  Widget build(BuildContext context) => Card(
        margin: EdgeInsets.zero,
        elevation: 0.5,
        color: Colors.white,
        child: Padding(padding: padding, child: child),
      );
}

/// Search box that waits for typing to pause.
class SearchBox extends StatefulWidget {
  const SearchBox({super.key, required this.onChanged, this.hint = 'Search...', this.width = 300});
  final ValueChanged<String> onChanged;
  final String hint;
  final double width;
  @override
  State<SearchBox> createState() => _SearchBoxState();
}

class _SearchBoxState extends State<SearchBox> {
  Timer? _t;
  @override
  void dispose() {
    _t?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
        width: widget.width,
        child: TextField(
          decoration: InputDecoration(hintText: widget.hint, prefixIcon: const Icon(Icons.search, size: 20), isDense: true),
          onChanged: (v) {
            _t?.cancel();
            _t = Timer(const Duration(milliseconds: 300), () => widget.onChanged(v.trim()));
          },
        ),
      );
}

/// yyyy-MM-dd text with a calendar button. Empty means "no date".
class DateBox extends StatelessWidget {
  const DateBox({super.key, required this.label, required this.value, required this.onChanged, this.width = 170});
  final String label;
  final String value;
  final ValueChanged<String> onChanged;
  final double width;

  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        child: InkWell(
          onTap: () async {
            final d = await showDatePicker(
              context: context,
              initialDate: DateTime.tryParse(value) ?? DateTime.now(),
              firstDate: DateTime(2015),
              lastDate: DateTime(2100),
            );
            if (d != null) onChanged(iso(d));
          },
          child: InputDecorator(
            decoration: InputDecoration(
              labelText: label,
              isDense: true,
              suffixIcon: value.isEmpty
                  ? const Icon(Icons.calendar_today, size: 16)
                  : IconButton(icon: const Icon(Icons.clear, size: 16), onPressed: () => onChanged('')),
            ),
            child: Text(value.isEmpty ? '' : fmtDate(value)),
          ),
        ),
      );
}

/// Dropdown over [{id, name}] rows; '' = the placeholder.
class Pick extends StatelessWidget {
  const Pick({
    super.key,
    required this.label,
    required this.value,
    required this.options,
    required this.onChanged,
    this.placeholder,
    this.labelOf,
    this.width = 220,
    this.idKey = 'id',
  });
  final String label;
  final String value;
  final List options;
  final ValueChanged<String> onChanged;
  final String? placeholder;
  final String Function(Map)? labelOf;
  final double width;
  final String idKey;

  @override
  Widget build(BuildContext context) {
    final items = <DropdownMenuItem<String>>[
      if (placeholder != null) DropdownMenuItem(value: '', child: Text(placeholder!, style: const TextStyle(color: Colors.black54))),
      for (final o in options)
        DropdownMenuItem(value: s(o[idKey]), child: Text(labelOf != null ? labelOf!(o) : s(o['name']), overflow: TextOverflow.ellipsis)),
    ];
    final known = items.any((i) => i.value == value);
    return SizedBox(
      width: width,
      child: DropdownButtonFormField<String>(
        initialValue: known ? value : (placeholder != null ? '' : null),
        key: ValueKey('$label|$value|${options.length}'),
        isExpanded: true,
        decoration: InputDecoration(labelText: label, isDense: true),
        items: items,
        onChanged: (v) => onChanged(v ?? ''),
      ),
    );
  }
}

/// "Showing 1–10 of 57" with previous / next.
class Pager extends StatelessWidget {
  const Pager({super.key, required this.page, required this.perPage, required this.total, required this.onChange, this.noun = 'records'});
  final int page, perPage, total;
  final ValueChanged<int> onChange;
  final String noun;
  @override
  Widget build(BuildContext context) {
    final pages = (total / perPage).ceil().clamp(1, 1 << 30);
    final from = total == 0 ? 0 : (page - 1) * perPage + 1;
    final to = (page * perPage).clamp(0, total);
    return Row(children: [
      Text('Showing $from–$to of $total $noun', style: const TextStyle(color: Colors.black54, fontSize: 13)),
      const Spacer(),
      IconButton(onPressed: page > 1 ? () => onChange(page - 1) : null, icon: const Icon(Icons.chevron_left)),
      Text('Page $page of $pages'),
      IconButton(onPressed: page < pages ? () => onChange(page + 1) : null, icon: const Icon(Icons.chevron_right)),
    ]);
  }
}

/// Plain table on a panel: header row + rows, scrolls sideways when narrow.
class SimpleTable extends StatelessWidget {
  const SimpleTable({super.key, required this.columns, required this.rows, this.empty = 'No records found', this.numeric = const {}});
  final List<String> columns;
  final List<List<Widget>> rows;
  final String empty;
  final Set<int> numeric;

  @override
  Widget build(BuildContext context) {
    return Panel(
      padding: EdgeInsets.zero,
      child: LayoutBuilder(
        builder: (context, c) => SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(minWidth: c.maxWidth),
            child: DataTable(
              headingRowHeight: 40,
              dataRowMinHeight: 40,
              dataRowMaxHeight: double.infinity,
              headingTextStyle: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.black54),
              columns: [for (var i = 0; i < columns.length; i++) DataColumn(label: Text(columns[i].toUpperCase()), numeric: numeric.contains(i))],
              rows: rows.isEmpty
                  ? [DataRow(cells: [DataCell(Text(empty, style: const TextStyle(color: Colors.black45))), for (var i = 1; i < columns.length; i++) const DataCell(SizedBox())])]
                  : [for (final r in rows) DataRow(cells: [for (final w in r) DataCell(Padding(padding: const EdgeInsets.symmetric(vertical: 6), child: w))])],
            ),
          ),
        ),
      ),
    );
  }
}

/// Link-style text button used in table rows.
class RowAction extends StatelessWidget {
  const RowAction(this.label, this.onTap, {super.key, this.color});
  final String label;
  final VoidCallback? onTap;
  final Color? color;
  @override
  Widget build(BuildContext context) => TextButton(
        style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6), minimumSize: const Size(0, 30), foregroundColor: color),
        onPressed: onTap,
        child: Text(label),
      );
}

/// Label / value row in a totals block.
class TotalLine extends StatelessWidget {
  const TotalLine(this.label, this.value, {super.key, this.bold = false, this.small = false, this.color});
  final String label, value;
  final bool bold, small;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final st = TextStyle(fontWeight: bold ? FontWeight.w700 : null, fontSize: bold ? 16 : (small ? 12 : 14), color: color ?? (small ? Colors.black54 : null));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [Expanded(child: Text(label, style: st)), Text(value, style: st)]),
    );
  }
}

/// Segmented two/three-way switch, e.g. % / ₹ or Refund / Exchange.
class Toggle extends StatelessWidget {
  const Toggle({super.key, required this.value, required this.options, required this.onChanged});
  final String value;
  final Map<String, String> options;
  final ValueChanged<String> onChanged;
  @override
  Widget build(BuildContext context) => SegmentedButton<String>(
        showSelectedIcon: false,
        style: const ButtonStyle(visualDensity: VisualDensity.compact),
        segments: [for (final e in options.entries) ButtonSegment(value: e.key, label: Text(e.value))],
        selected: {value},
        onSelectionChanged: (v) => onChanged(v.first),
      );
}

/// Number text field.
class NumField extends StatelessWidget {
  const NumField({super.key, this.label, required this.controller, this.width, this.onChanged, this.onSubmitted, this.focusNode, this.hint, this.autofocus = false});
  final String? label;
  final TextEditingController controller;
  final double? width;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final FocusNode? focusNode;
  final String? hint;
  final bool autofocus;
  @override
  Widget build(BuildContext context) => SizedBox(
        width: width,
        child: TextField(
          controller: controller,
          focusNode: focusNode,
          autofocus: autofocus,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.]'))],
          decoration: InputDecoration(labelText: label, hintText: hint, isDense: true),
          onChanged: onChanged,
          onSubmitted: onSubmitted,
        ),
      );
}

/// Searchable product box. Typing filters by SKU, name, brand, colour, lot or barcode;
/// a barcode scanner types the code and presses Enter, which picks the exact match at once.
class ProductPicker extends StatefulWidget {
  const ProductPicker({super.key, required this.products, required this.onPicked, this.focusNode, this.hint = 'Scan barcode or search product...', this.onNoMatch});
  final List<Map<String, dynamic>> products;
  final ValueChanged<Map<String, dynamic>> onPicked;
  final FocusNode? focusNode;
  final String hint;
  final ValueChanged<String>? onNoMatch;

  @override
  State<ProductPicker> createState() => _ProductPickerState();
}

class _ProductPickerState extends State<ProductPicker> {
  final _ctrl = TextEditingController();
  late final FocusNode _focus = widget.focusNode ?? FocusNode();

  @override
  void dispose() {
    _ctrl.dispose();
    if (widget.focusNode == null) _focus.dispose();
    super.dispose();
  }

  Iterable<Map<String, dynamic>> _matches(String q) {
    final t = q.trim().toLowerCase();
    if (t.isEmpty) return const [];
    final words = t.split(RegExp(r'\s+'));
    return widget.products.where((p) {
      final label = productLabel(p).toLowerCase();
      return words.every(label.contains);
    }).take(30);
  }

  Map<String, dynamic>? _exact(String q) {
    final t = q.trim().toLowerCase();
    for (final p in widget.products) {
      if (s(p['barcode']).toLowerCase() == t || s(p['sku']).toLowerCase() == t) return p;
    }
    return null;
  }

  void _pick(Map<String, dynamic> p) {
    widget.onPicked(p);
    _ctrl.clear();
  }

  @override
  Widget build(BuildContext context) {
    return RawAutocomplete<Map<String, dynamic>>(
      textEditingController: _ctrl,
      focusNode: _focus,
      optionsBuilder: (v) => _matches(v.text),
      displayStringForOption: (p) => productLabel(p),
      onSelected: _pick,
      fieldViewBuilder: (context, ctrl, focus, onSubmit) => TextField(
        controller: ctrl,
        focusNode: focus,
        decoration: InputDecoration(hintText: widget.hint, isDense: true, prefixIcon: const Icon(Icons.qr_code_scanner, size: 18)),
        onSubmitted: (v) {
          if (v.trim().isEmpty) return;
          final exact = _exact(v);
          if (exact != null) {
            _pick(exact);
          } else {
            final m = _matches(v).toList();
            if (m.length == 1) {
              _pick(m.first);
            } else if (m.isEmpty) {
              widget.onNoMatch?.call(v.trim());
            } else {
              onSubmit();
            }
          }
          focus.requestFocus();
        },
      ),
      optionsViewBuilder: (context, onSelected, options) => Align(
        alignment: Alignment.topLeft,
        child: Material(
          elevation: 4,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 320, maxWidth: 640),
            child: ListView(
              padding: EdgeInsets.zero,
              shrinkWrap: true,
              children: [
                for (final p in options)
                  ListTile(
                    dense: true,
                    title: Text(productLabel(p), maxLines: 2, overflow: TextOverflow.ellipsis),
                    trailing: Text('${qty(p['stock_qty'])} ${s(p['unit'])}  ${money(p['selling_price'])}'),
                    onTap: () => onSelected(p),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Opens a full-height dialog for forms.
Future<T?> showFormDialog<T>(BuildContext context, {required String title, required Widget child, double width = 720}) {
  return showDialog<T>(
    context: context,
    barrierDismissible: false,
    builder: (c) => Dialog(
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width, maxHeight: MediaQuery.of(c).size.height * 0.92),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 12, 8, 0),
            child: Row(children: [
              Expanded(child: Text(title, style: Theme.of(c).textTheme.titleMedium)),
              IconButton(onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close)),
            ]),
          ),
          Flexible(child: SingleChildScrollView(padding: const EdgeInsets.fromLTRB(20, 4, 20, 20), child: child)),
        ]),
      ),
    ),
  );
}

/// Field with a fixed width, for wrapped form layouts.
Widget field(String label, TextEditingController c, {double width = 220, String? hint, int maxLines = 1, bool obscure = false, TextInputType? keyboard}) =>
    SizedBox(
      width: width,
      child: TextField(
        controller: c,
        obscureText: obscure,
        maxLines: maxLines,
        keyboardType: keyboard,
        decoration: InputDecoration(labelText: label, hintText: hint, isDense: true),
      ),
    );
