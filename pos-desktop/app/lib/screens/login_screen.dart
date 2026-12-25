import 'package:flutter/material.dart';

import '../core/format.dart';
import '../widgets/common.dart';
import 'connect_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});
  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _email = TextEditingController();
  final _password = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    context.session.loadCompany();
  }

  Future<void> _login() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await context.session.login(_email.text.trim(), _password.text);
    } catch (e) {
      if (mounted) setState(() => _error = errText(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final address = addressLines(session.company);
    return Scaffold(
      body: Center(
        child: SizedBox(
          width: 400,
          child: Panel(
            padding: const EdgeInsets.all(28),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(session.companyName, textAlign: TextAlign.center, style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w600)),
              for (final l in address) Text(l, textAlign: TextAlign.center, style: const TextStyle(color: Colors.black54, fontSize: 12)),
              const SizedBox(height: 20),
              ErrorBanner(_error),
              TextField(controller: _email, autofocus: true, decoration: const InputDecoration(labelText: 'Email')),
              const SizedBox(height: 12),
              TextField(
                controller: _password,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Password'),
                onSubmitted: (_) => _login(),
              ),
              const SizedBox(height: 18),
              FilledButton(onPressed: _busy ? null : _login, child: Text(_busy ? 'Signing in...' : 'Sign in')),
              const SizedBox(height: 8),
              TextButton.icon(
                icon: const Icon(Icons.dns_outlined, size: 16),
                label: Text('Server: ${session.api.baseUrl}  (change)', style: const TextStyle(fontSize: 12)),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const ConnectScreen(canCancel: true))),
              ),
            ]),
          ),
        ),
      ),
    );
  }
}
