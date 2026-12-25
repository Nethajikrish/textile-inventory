import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'format.dart';

/// App-wide state: which server, who is signed in, the company details and the low-stock count.
class Session extends ChangeNotifier {
  Session(this.prefs) : api = Api(prefs.getString('serverUrl') ?? '') {
    api.token = prefs.getString('token');
    final u = prefs.getString('user');
    if (u != null && api.token != null) user = jsonDecode(u) as Map<String, dynamic>;
    api.onUnauthorized = () => logout();
  }

  final SharedPreferences prefs;
  final Api api;
  Map<String, dynamic>? user;
  Map<String, dynamic> company = {'company_name': 'Textile Inventory'};
  int lowCount = 0;

  bool get hasServer => api.baseUrl.isNotEmpty;
  bool get loggedIn => user != null;
  String get role => s(user?['role']);
  bool get canWrite => role == 'Admin' || role == 'Manager';
  bool get isAdmin => role == 'Admin';
  String get companyName => s(company['company_name']).isEmpty ? 'Textile Inventory' : s(company['company_name']);

  /// Normalises "192.168.1.10" / "192.168.1.10:8765" / "http://..." into a base URL.
  static String normalise(String input) {
    var v = input.trim().replaceAll(RegExp(r'/+$'), '');
    if (v.isEmpty) return v;
    if (!v.startsWith('http://') && !v.startsWith('https://')) v = 'http://$v';
    final uri = Uri.parse(v);
    return uri.hasPort ? '${uri.scheme}://${uri.host}:${uri.port}' : '${uri.scheme}://${uri.host}:8765';
  }

  Future<void> setServer(String url) async {
    api.baseUrl = url;
    await prefs.setString('serverUrl', url);
    await logout();
  }

  Future<void> login(String email, String password) async {
    final data = await api.post('/login', {'email': email, 'password': password});
    api.token = data['token'];
    user = Map<String, dynamic>.from(data['user']);
    await prefs.setString('token', api.token!);
    await prefs.setString('user', jsonEncode(user));
    await loadCompany();
    await refreshLow();
    notifyListeners();
  }

  Future<void> logout() async {
    api.token = null;
    user = null;
    await prefs.remove('token');
    await prefs.remove('user');
    notifyListeners();
  }

  Future<void> loadCompany() async {
    try {
      company = Map<String, dynamic>.from(await api.get('/settings'));
      notifyListeners();
    } catch (_) {}
  }

  void setCompany(Map<String, dynamic> c) {
    company = c;
    notifyListeners();
  }

  /// Products at or below their minimum stock, for the badge on Stock.
  Future<void> refreshLow() async {
    if (!loggedIn) return;
    try {
      final list = await api.get('/stock/alerts') as List;
      if (list.length != lowCount) {
        lowCount = list.length;
        notifyListeners();
      }
    } catch (_) {}
  }

  // Per-PC preferences
  String get counterId => prefs.getString('counterId') ?? '';
  set counterId(String v) => prefs.setString('counterId', v);
  String get billFormat => prefs.getString('billFormat') ?? 'receipt';
  set billFormat(String v) => prefs.setString('billFormat', v);
  String pref(String k, String fallback) => prefs.getString(k) ?? fallback;
  void setPref(String k, String v) => prefs.setString(k, v);
}
