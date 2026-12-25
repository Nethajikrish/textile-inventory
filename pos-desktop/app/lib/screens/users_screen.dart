import 'package:flutter/material.dart';

import '../core/format.dart';
import '../widgets/common.dart';

/// User management (Admin only).
class UsersScreen extends StatefulWidget {
  const UsersScreen({super.key});
  @override
  State<UsersScreen> createState() => _UsersScreenState();
}

class _UsersScreenState extends State<UsersScreen> {
  List _users = [], _roles = [];
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([context.api.get('/users'), context.api.get('/roles')]);
      if (mounted) setState(() {
        _users = r[0];
        _roles = r[1];
      });
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    }
  }

  Future<void> _edit([Map? u]) async {
    final name = TextEditingController(text: s(u?['name']));
    final email = TextEditingController(text: s(u?['email']));
    final password = TextEditingController();
    var roleId = s(u?['role_id']);
    var active = u == null || n(u['is_active']) == 1;
    String? error;
    final saved = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, setD) => AlertDialog(
          title: Text(u == null ? 'New user' : 'Edit user'),
          content: SizedBox(
            width: 400,
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ErrorBanner(error),
              field('Name *', name, width: 400),
              const SizedBox(height: 10),
              field('Email (login) *', email, width: 400),
              const SizedBox(height: 10),
              Pick(label: 'Role *', value: roleId, options: _roles, placeholder: 'Select role', width: 400, onChanged: (v) => setD(() => roleId = v)),
              const SizedBox(height: 10),
              field(u == null ? 'Password * (min 8 characters)' : 'New password (leave blank to keep)', password, width: 400, obscure: true),
              CheckboxListTile(contentPadding: EdgeInsets.zero, value: active, onChanged: (v) => setD(() => active = v ?? true), title: const Text('Active (can sign in)')),
              const Text('Admin: everything. Manager: everything except users and company settings. Staff: billing, customer quotations and customers.',
                  style: TextStyle(fontSize: 12, color: Colors.black54)),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
            FilledButton(
              onPressed: () async {
                final body = {'name': name.text.trim(), 'email': email.text.trim(), 'role_id': roleId, 'is_active': active, 'password': password.text};
                try {
                  if (u == null) {
                    await context.api.post('/users', body);
                  } else {
                    await context.api.put('/users/${u['id']}', body);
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

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Align(alignment: Alignment.centerRight, child: FilledButton.icon(icon: const Icon(Icons.person_add_alt), label: const Text('Add user'), onPressed: () => _edit())),
        const SizedBox(height: 12),
        ErrorBanner(_error),
        SimpleTable(
          columns: const ['Name', 'Email', 'Role', 'Status', 'Created', ''],
          rows: [
            for (final u in _users)
              [
                Text(s(u['name'])),
                Text(s(u['email'])),
                Text(s(u['role'])),
                StatusBadge(n(u['is_active']) == 1 ? 'active' : 'disabled'),
                Text(fmtDate(u['created_at'])),
                RowAction('Edit', () => _edit(u)),
              ],
          ],
        ),
      ]),
    );
  }
}
