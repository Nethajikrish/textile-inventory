import 'package:flutter/material.dart';

import '../core/format.dart';
import '../widgets/common.dart';

/// Suppliers or customers (same shape).
class PartiesScreen extends StatefulWidget {
  const PartiesScreen({super.key, required this.table});
  final String table;
  @override
  State<PartiesScreen> createState() => _PartiesScreenState();
}

class _PartiesScreenState extends State<PartiesScreen> {
  List _items = [];
  int _total = 0, _page = 1;
  String _search = '';
  String? _error;
  static const _per = 15;

  String get _noun => widget.table == 'customers' ? 'customer' : 'supplier';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await context.api.get('/${widget.table}', {'page': _page, 'per_page': _per, 'search': _search});
      if (mounted) setState(() {
        _items = d['items'];
        _total = d['total'];
      });
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    }
  }

  Future<void> _edit([Map? p]) async {
    final c = {for (final k in ['name', 'phone', 'email', 'gstin', 'address']) k: TextEditingController(text: s(p?[k]))};
    final saved = await showFormDialog<bool>(
      context,
      title: p == null ? 'New $_noun' : 'Edit $_noun',
      width: 560,
      child: _PartyForm(controllers: c, onSave: () async {
        final body = {for (final e in c.entries) e.key: e.value.text.trim()};
        try {
          if (p == null) {
            await context.api.post('/${widget.table}', body);
          } else {
            await context.api.put('/${widget.table}/${p['id']}', body);
          }
          return null;
        } catch (e) {
          return errText(e);
        }
      }),
    );
    if (saved == true) _load();
  }

  Future<void> _delete(Map p) async {
    if (!await confirm(context, 'Delete ${p['name']}?', danger: true)) return;
    if (!mounted) return;
    try {
      await context.api.delete('/${widget.table}/${p['id']}');
      _load();
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final ss = context.session;
    final canEdit = widget.table == 'customers' || ss.canWrite;
    final canDelete = ss.canWrite;
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          SearchBox(hint: 'Search name, phone, email, GSTIN...', onChanged: (v) {
            _search = v;
            _page = 1;
            _load();
          }),
          const Spacer(),
          if (canEdit) FilledButton.icon(icon: const Icon(Icons.add), label: Text('Add $_noun'), onPressed: () => _edit()),
        ]),
        const SizedBox(height: 12),
        ErrorBanner(_error),
        SimpleTable(
          columns: const ['Name', 'Phone', 'Email', 'GSTIN', 'Address', ''],
          empty: 'No ${widget.table} found',
          rows: [
            for (final p in _items)
              [
                Text(s(p['name']), style: const TextStyle(fontWeight: FontWeight.w500)),
                Text(s(p['phone'])),
                Text(s(p['email'])),
                Text(s(p['gstin']), style: const TextStyle(fontFamily: 'monospace')),
                ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: Text(s(p['address']))),
                Row(mainAxisSize: MainAxisSize.min, children: [
                  if (canEdit) RowAction('Edit', () => _edit(p)),
                  if (canDelete) RowAction('Delete', () => _delete(p), color: Colors.red),
                ]),
              ],
          ],
        ),
        Pager(page: _page, perPage: _per, total: _total, noun: widget.table, onChange: (p) {
          _page = p;
          _load();
        }),
      ]),
    );
  }
}

class _PartyForm extends StatefulWidget {
  const _PartyForm({required this.controllers, required this.onSave});
  final Map<String, TextEditingController> controllers;

  /// Returns an error message, or null when saved.
  final Future<String?> Function() onSave;
  @override
  State<_PartyForm> createState() => _PartyFormState();
}

class _PartyFormState extends State<_PartyForm> {
  String? _error;
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final c = widget.controllers;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      ErrorBanner(_error),
      Wrap(spacing: 12, runSpacing: 14, children: [
        field('Name *', c['name']!, width: 500),
        field('Phone', c['phone']!, width: 244),
        field('Email', c['email']!, width: 244),
        field('GSTIN', c['gstin']!, width: 244, hint: 'e.g. 33ABCDE1234F1Z5'),
        field('Address', c['address']!, width: 500, maxLines: 3),
      ]),
      const SizedBox(height: 16),
      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        const SizedBox(width: 8),
        FilledButton(
          onPressed: _saving
              ? null
              : () async {
                  setState(() => _saving = true);
                  final err = await widget.onSave();
                  if (!context.mounted) return;
                  if (err == null) return Navigator.pop(context, true);
                  setState(() {
                    _error = err;
                    _saving = false;
                  });
                },
          child: Text(_saving ? 'Saving...' : 'Save'),
        ),
      ]),
    ]);
  }
}
