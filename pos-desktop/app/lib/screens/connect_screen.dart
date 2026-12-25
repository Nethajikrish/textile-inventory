import 'package:flutter/material.dart';

import '../core/api.dart';
import '../core/session.dart';
import '../widgets/common.dart';

/// First run (or "Change server"): where is the main computer that runs the server?
class ConnectScreen extends StatefulWidget {
  const ConnectScreen({super.key, this.canCancel = false});
  final bool canCancel;
  @override
  State<ConnectScreen> createState() => _ConnectScreenState();
}

class _ConnectScreenState extends State<ConnectScreen> {
  late final _addr = TextEditingController(text: context.session.api.baseUrl.isEmpty ? 'localhost:8765' : context.session.api.baseUrl);
  String? _error;
  bool _busy = false;

  Future<void> _connect() async {
    final url = Session.normalise(_addr.text);
    if (url.isEmpty) return setState(() => _error = 'Enter the server address');
    setState(() {
      _busy = true;
      _error = null;
    });
    final ok = await Api.ping(url);
    if (!mounted) return;
    if (!ok) {
      setState(() {
        _busy = false;
        _error = 'No Textile Inventory server found at $url.\n'
            'Check the address, that the server is running on the main computer, and that Windows Firewall allows it.';
      });
      return;
    }
    await context.session.setServer(url);
    if (mounted && widget.canCancel) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SizedBox(
          width: 460,
          child: Panel(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              const Icon(Icons.storefront, size: 44, color: brand),
              const SizedBox(height: 8),
              Text('Connect to the server', textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 6),
              const Text(
                'On the main computer use localhost:8765. On a billing counter enter the main computer\'s address, e.g. 192.168.1.10:8765 '
                '(shown in the server window).',
                textAlign: TextAlign.center,
                style: TextStyle(color: Colors.black54),
              ),
              const SizedBox(height: 18),
              ErrorBanner(_error),
              TextField(
                controller: _addr,
                autofocus: true,
                decoration: const InputDecoration(labelText: 'Server address'),
                onSubmitted: (_) => _connect(),
              ),
              const SizedBox(height: 16),
              FilledButton(onPressed: _busy ? null : _connect, child: Text(_busy ? 'Connecting...' : 'Connect')),
              if (widget.canCancel) TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
            ]),
          ),
        ),
      ),
    );
  }
}
