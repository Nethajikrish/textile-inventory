import 'package:flutter/material.dart';

import '../widgets/common.dart';
import 'dashboard_screen.dart';
import 'masters_screen.dart';
import 'parties_screen.dart';
import 'products_screen.dart';
import 'purchases_screen.dart';
import 'quotations_screen.dart';
import 'reports_screen.dart';
import 'sales_screen.dart';
import 'settings_screen.dart';
import 'stock_screen.dart';
import 'users_screen.dart';

class _Link {
  const _Link(this.key, this.label, this.icon, {this.roles});
  final String key, label;
  final IconData icon;
  final List<String>? roles;
}

const _manage = ['Admin', 'Manager'];
const _links = [
  _Link('dashboard', 'Dashboard', Icons.dashboard_outlined),
  _Link('sales', 'Sales', Icons.point_of_sale),
  _Link('quotations', 'Quotations', Icons.request_quote_outlined),
  _Link('products', 'Products', Icons.inventory_2_outlined),
  _Link('stock', 'Stock', Icons.warehouse_outlined),
  _Link('purchases', 'Purchases', Icons.local_shipping_outlined),
  _Link('suppliers', 'Suppliers', Icons.factory_outlined),
  _Link('customers', 'Customers', Icons.people_outline),
  _Link('masters', 'Masters', Icons.category_outlined),
  _Link('reports', 'Reports', Icons.bar_chart, roles: _manage),
  _Link('users', 'Users', Icons.manage_accounts_outlined, roles: ['Admin']),
  _Link('settings', 'Company Settings', Icons.settings_outlined, roles: ['Admin']),
];

/// Lets any screen switch the main page, e.g. Quotations -> "Make bill" opens Sales with the quotation.
class ShellNav extends InheritedWidget {
  const ShellNav({super.key, required this.go, required super.child});
  final void Function(String page, [Map<String, dynamic> args]) go;
  static ShellNav of(BuildContext context) => context.dependOnInheritedWidgetOfExactType<ShellNav>()!;
  @override
  bool updateShouldNotify(ShellNav old) => false;
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  String _page = 'sales';
  Map<String, dynamic> _args = const {};
  int _visit = 0; // forces a fresh page when re-opened with new args

  void _go(String page, [Map<String, dynamic> args = const {}]) {
    setState(() {
      _page = page;
      _args = args;
      _visit++;
    });
    context.session.refreshLow();
  }

  Widget _body() {
    final key = ValueKey('$_page-$_visit');
    return switch (_page) {
      'dashboard' => DashboardScreen(key: key),
      'sales' => SalesScreen(key: key, args: _args),
      'quotations' => QuotationsScreen(key: key),
      'products' => ProductsScreen(key: key),
      'stock' => StockScreen(key: key, args: _args),
      'purchases' => PurchasesScreen(key: key),
      'suppliers' => PartiesScreen(key: key, table: 'suppliers'),
      'customers' => PartiesScreen(key: key, table: 'customers'),
      'masters' => MastersScreen(key: key),
      'reports' => ReportsScreen(key: key),
      'users' => UsersScreen(key: key),
      'settings' => SettingsScreen(key: key),
      _ => const SizedBox(),
    };
  }

  @override
  Widget build(BuildContext context) {
    final session = SessionScope.of(context);
    final links = _links.where((l) => l.roles == null || l.roles!.contains(session.role)).toList();
    final title = _links.firstWhere((l) => l.key == _page, orElse: () => _links.first).label;

    return ShellNav(
      go: _go,
      child: Scaffold(
        body: Row(children: [
          Container(
            width: 220,
            color: const Color(0xFF0F172A),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 20, 16, 16),
                child: Text(session.companyName, style: const TextStyle(color: Colors.white, fontSize: 17, fontWeight: FontWeight.w600)),
              ),
              Expanded(
                child: ListView(padding: const EdgeInsets.symmetric(horizontal: 8), children: [
                  for (final l in links)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 2),
                      child: Material(
                        color: l.key == _page ? brand : Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: () => _go(l.key),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                            child: Row(children: [
                              Icon(l.icon, size: 18, color: Colors.white70),
                              const SizedBox(width: 10),
                              Expanded(child: Text(l.label, style: const TextStyle(color: Colors.white, fontSize: 14))),
                              if (l.key == 'stock' && session.lowCount > 0)
                                Tooltip(
                                  message: 'Products at or below minimum stock',
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                                    decoration: BoxDecoration(color: Colors.red, borderRadius: BorderRadius.circular(10)),
                                    child: Text('${session.lowCount}', style: const TextStyle(color: Colors.white, fontSize: 12)),
                                  ),
                                ),
                            ]),
                          ),
                        ),
                      ),
                    ),
                ]),
              ),
            ]),
          ),
          Expanded(
            child: Column(children: [
              Container(
                color: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                child: Row(children: [
                  Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                  const Spacer(),
                  Text('${session.user?['name']} · ${session.role}', style: const TextStyle(color: Colors.black54)),
                  const SizedBox(width: 12),
                  TextButton(onPressed: () => showChangePassword(context), child: const Text('Change password')),
                  TextButton(onPressed: () => session.logout(), child: const Text('Logout')),
                ]),
              ),
              Expanded(child: Padding(padding: const EdgeInsets.all(20), child: _body())),
            ]),
          ),
        ]),
      ),
    );
  }
}

Future<void> showChangePassword(BuildContext context) {
  final current = TextEditingController();
  final next = TextEditingController();
  final again = TextEditingController();
  String? error;
  return showDialog(
    context: context,
    builder: (c) => StatefulBuilder(
      builder: (c, setState) => AlertDialog(
        title: const Text('Change password'),
        content: SizedBox(
          width: 360,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            ErrorBanner(error),
            field('Current password', current, width: 360, obscure: true),
            const SizedBox(height: 10),
            field('New password (min 8 characters)', next, width: 360, obscure: true),
            const SizedBox(height: 10),
            field('Repeat new password', again, width: 360, obscure: true),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              if (next.text != again.text) return setState(() => error = 'The new passwords do not match');
              try {
                await context.api.post('/me/password', {'current_password': current.text, 'new_password': next.text});
                if (c.mounted) Navigator.pop(c);
                if (context.mounted) toast(context, 'Password changed');
              } catch (e) {
                setState(() => error = errText(e));
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    ),
  );
}
