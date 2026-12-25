import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

/// An error message from the server ({success: false, message}) or the network.
class ApiException implements Exception {
  ApiException(this.message, [this.status = 0]);
  final String message;
  final int status;
  @override
  String toString() => message;
}

/// REST client for the Python server. Every response is {success, message, data}.
class Api {
  Api(this.baseUrl);

  /// e.g. http://192.168.1.10:8765
  String baseUrl;
  String? token;

  /// Called on 401 (expired token or disabled account) for anything but /login.
  void Function()? onUnauthorized;

  /// Called on 402: the AMC has lapsed and the server refused a change (read-only).
  void Function()? onReadOnly;

  Uri _uri(String path, [Map<String, dynamic>? query]) {
    final q = <String, String>{};
    query?.forEach((k, v) {
      if (v != null && v.toString().isNotEmpty) q[k] = v.toString();
    });
    return Uri.parse('$baseUrl/api$path').replace(queryParameters: q.isEmpty ? null : q);
  }

  Map<String, String> get _headers => {
        'Content-Type': 'application/json',
        if (token != null) 'Authorization': 'Bearer $token',
      };

  String assetUrl(String path) => '$baseUrl/$path';

  Future<dynamic> get(String path, [Map<String, dynamic>? query]) =>
      _send(path, () => http.get(_uri(path, query), headers: _headers));

  Future<dynamic> post(String path, [Object? body]) =>
      _send(path, () => http.post(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> put(String path, [Object? body]) =>
      _send(path, () => http.put(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));

  Future<dynamic> delete(String path) => _send(path, () => http.delete(_uri(path), headers: _headers));

  /// Full response body (for messages like "Bill INV-2026-0001 saved").
  Future<Map<String, dynamic>> postFull(String path, [Object? body]) async {
    final r = await _raw(path, () => http.post(_uri(path), headers: _headers, body: jsonEncode(body ?? {})));
    return r;
  }

  Future<dynamic> upload(String path, String field, Uint8List bytes, String filename) {
    return _send(path, () async {
      final req = http.MultipartRequest('POST', _uri(path));
      if (token != null) req.headers['Authorization'] = 'Bearer $token';
      req.files.add(http.MultipartFile.fromBytes(field, bytes, filename: filename));
      return http.Response.fromStream(await req.send());
    });
  }

  Future<dynamic> _send(String path, Future<http.Response> Function() call) async => (await _raw(path, call))['data'];

  Future<Map<String, dynamic>> _raw(String path, Future<http.Response> Function() call) async {
    http.Response res;
    try {
      res = await call().timeout(const Duration(seconds: 30));
    } on TimeoutException {
      throw ApiException('The server did not answer in time. Check that the main computer is on.');
    } catch (_) {
      throw ApiException('Cannot reach the server at $baseUrl. Check the network and that the server is running.');
    }
    Map<String, dynamic> body;
    try {
      body = jsonDecode(utf8.decode(res.bodyBytes)) as Map<String, dynamic>;
    } catch (_) {
      throw ApiException('Unexpected reply from the server (HTTP ${res.statusCode})', res.statusCode);
    }
    if (res.statusCode >= 400 || body['success'] != true) {
      if (res.statusCode == 401 && path != '/login') onUnauthorized?.call();
      if (res.statusCode == 402) onReadOnly?.call();
      throw ApiException((body['message'] ?? 'Something went wrong').toString(), res.statusCode);
    }
    return body;
  }

  /// Checks that [url] is a Textile Inventory POS server.
  static Future<bool> ping(String url) async {
    try {
      final r = await http.get(Uri.parse('$url/api/ping')).timeout(const Duration(seconds: 4));
      final body = jsonDecode(r.body);
      return body is Map && body['data']?['app'] == 'textile-inventory-pos';
    } catch (_) {
      return false;
    }
  }
}
