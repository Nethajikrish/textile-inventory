import 'package:flutter/material.dart';

import '../core/format.dart';
import '../widgets/common.dart';
import 'connect_screen.dart';

/// Company details (printed on bills), barcode prefix, backups and this PC's server address. Admin only.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

const _fields = {
  'company_name': 'Business name *',
  'building_no': 'Building no.',
  'street': 'Street',
  'city': 'City / town',
  'district': 'District',
  'state': 'State',
  'pincode': 'PIN code',
  'phone': 'Phone',
  'email': 'Email',
  'gstin': 'GSTIN',
  'barcode_prefix': 'Barcode prefix (e.g. J → J0001)',
};

class _SettingsScreenState extends State<SettingsScreen> {
  final _c = {for (final k in _fields.keys) k: TextEditingController()};
  String? _error;
  bool _saving = false;
  List _backups = [];
  bool _backingUp = false;

  @override
  void initState() {
    super.initState();
    context.api.get('/settings').then((d) {
      if (mounted) setState(() => _c.forEach((k, c) => c.text = s(d[k])));
    });
    _loadBackups();
  }

  Future<void> _loadBackups() async {
    try {
      final d = await context.api.get('/backups');
      if (mounted) setState(() => _backups = d);
    } catch (_) {}
  }

  Future<void> _save() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final d = await context.api.put('/settings', {for (final e in _c.entries) e.key: e.value.text});
      if (!mounted) return;
      context.session.setCompany(Map<String, dynamic>.from(d));
      toast(context, 'Company details saved');
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _backupNow() async {
    setState(() => _backingUp = true);
    try {
      final r = await context.api.post('/backups');
      if (mounted) toast(context, 'Backup saved: ${r['file']} in ${r['folder']}');
      _loadBackups();
    } catch (e) {
      if (mounted) toast(context, errText(e), error: true);
    } finally {
      if (mounted) setState(() => _backingUp = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = context.api;
    return SingleChildScrollView(
      child: Wrap(spacing: 16, runSpacing: 16, crossAxisAlignment: WrapCrossAlignment.start, children: [
        SizedBox(
          width: 620,
          child: Panel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text('Company details', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
              const Text('Shown on the login screen and printed on bills, quotations and purchase orders.', style: TextStyle(color: Colors.black54, fontSize: 12)),
              const SizedBox(height: 12),
              ErrorBanner(_error),
              Wrap(spacing: 12, runSpacing: 14, children: [
                for (final e in _fields.entries) field(e.value, _c[e.key]!, width: e.key == 'company_name' || e.key == 'street' ? 576 : 282),
              ]),
              const SizedBox(height: 16),
              FilledButton(onPressed: _saving ? null : _save, child: Text(_saving ? 'Saving...' : 'Save')),
            ]),
          ),
        ),
        SizedBox(
          width: 460,
          child: Column(children: [
            Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Text('Backups', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                  const Spacer(),
                  FilledButton.tonal(onPressed: _backingUp ? null : _backupNow, child: Text(_backingUp ? 'Backing up...' : 'Back up now')),
                ]),
                const Text('The server backs up every day (and at the next start if a day was missed). It keeps the last 30, plus the first of each month for a year.',
                    style: TextStyle(color: Colors.black54, fontSize: 12)),
                const SizedBox(height: 8),
                for (final b in _backups.take(8))
                  ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text(s(b['file'])), subtitle: Text(s(b['when'])), trailing: Text('${(n(b['size']) / 1024).toStringAsFixed(0)} KB')),
                if (_backups.isEmpty) const Text('No backups yet', style: TextStyle(color: Colors.black45)),
              ]),
            ),
            const SizedBox(height: 16),
            Panel(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('This computer', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                const SizedBox(height: 6),
                Text('Connected to: ${api.baseUrl}'),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ConnectScreen(canCancel: true))),
                  child: const Text('Change server'),
                ),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }
}
