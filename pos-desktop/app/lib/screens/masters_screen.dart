import 'package:flutter/material.dart';

import '../core/format.dart';
import '../widgets/common.dart';

/// Categories, units, brands and billing counters.
class MastersScreen extends StatelessWidget {
  const MastersScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const SingleChildScrollView(
      child: Wrap(spacing: 16, runSpacing: 16, children: [
        _MasterList(table: 'categories', title: 'Categories'),
        _MasterList(table: 'units', title: 'Units', shortName: true),
        _MasterList(table: 'brands', title: 'Brands'),
        _MasterList(table: 'counters', title: 'Billing counters'),
      ]),
    );
  }
}

class _MasterList extends StatefulWidget {
  const _MasterList({required this.table, required this.title, this.shortName = false});
  final String table, title;
  final bool shortName;
  @override
  State<_MasterList> createState() => _MasterListState();
}

class _MasterListState extends State<_MasterList> {
  List _rows = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final d = await context.api.get('/${widget.table}');
      if (mounted) setState(() {
        _rows = d;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    }
  }

  Future<void> _edit([Map? row]) async {
    final name = TextEditingController(text: s(row?['name']));
    final short = TextEditingController(text: s(row?['short_name']));
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setD) => AlertDialog(
          title: Text('${row == null ? 'Add' : 'Edit'} ${widget.title.toLowerCase()}'),
          content: SizedBox(
            width: 340,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ErrorBanner(error),
              TextField(controller: name, autofocus: true, decoration: const InputDecoration(labelText: 'Name *')),
              if (widget.shortName) ...[const SizedBox(height: 10), TextField(controller: short, decoration: const InputDecoration(labelText: 'Short name * (e.g. m, kg, pc)'))],
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                final body = {'name': name.text.trim(), if (widget.shortName) 'short_name': short.text.trim()};
                try {
                  if (row == null) {
                    await context.api.post('/${widget.table}', body);
                  } else {
                    await context.api.put('/${widget.table}/${row['id']}', body);
                  }
                  if (c.mounted) Navigator.pop(c, true);
                } catch (e) {
                  setD(() => error = errText(e));
                }
              },
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) _load();
  }

  Future<void> _delete(Map row) async {
    if (!await confirm(context, 'Delete ${row['name']}?', danger: true)) return;
    if (!mounted) return;
    try {
      await context.api.delete('/${widget.table}/${row['id']}');
      _load();
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final canWrite = context.session.canWrite;
    return SizedBox(
      width: 380,
      child: Panel(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Row(children: [
            Text(widget.title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
            const Spacer(),
            if (canWrite) TextButton.icon(icon: const Icon(Icons.add, size: 18), label: const Text('Add'), onPressed: () => _edit()),
          ]),
          ErrorBanner(_error),
          for (final r in _rows)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(s(r['name'])),
              subtitle: widget.shortName ? Text(s(r['short_name'])) : null,
              trailing: canWrite
                  ? Row(mainAxisSize: MainAxisSize.min, children: [
                      IconButton(icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _edit(r)),
                      IconButton(icon: const Icon(Icons.delete_outline, size: 18, color: Colors.red), onPressed: () => _delete(r)),
                    ])
                  : null,
            ),
          if (_rows.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('None yet', style: TextStyle(color: Colors.black45))),
        ]),
      ),
    );
  }
}
