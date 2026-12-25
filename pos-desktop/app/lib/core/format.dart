import 'package:intl/intl.dart';

/// Numbers arrive as int, double or numeric strings; this reads any of them.
double n(dynamic v) {
  if (v == null) return 0;
  if (v is num) return v.toDouble();
  return double.tryParse(v.toString().trim()) ?? 0;
}

int? idOf(dynamic v) {
  if (v == null) return null;
  if (v is int) return v;
  return int.tryParse(v.toString());
}

String s(dynamic v) => v == null ? '' : v.toString();

final _money = NumberFormat.currency(locale: 'en_IN', symbol: '₹', decimalDigits: 2);
final _qty = NumberFormat('#,##,##0.###', 'en_IN');

String money(dynamic v) => _money.format(n(v));
String qty(dynamic v) => _qty.format(n(v));

/// "2026-05-01" -> "01/05/2026"
String fmtDate(dynamic d) {
  final str = s(d);
  if (str.length < 10) return str;
  final dt = DateTime.tryParse(str.substring(0, 10));
  return dt == null ? str : DateFormat('dd/MM/yyyy').format(dt);
}

/// "14:05:00" -> "2:05 PM"
String fmtTime(dynamic t) {
  final p = s(t).split(':');
  if (p.length < 2) return '';
  final h = int.tryParse(p[0]) ?? 0;
  final m = int.tryParse(p[1]) ?? 0;
  return '${h % 12 == 0 ? 12 : h % 12}:${m.toString().padLeft(2, '0')} ${h < 12 ? 'AM' : 'PM'}';
}

String iso(DateTime d) => DateFormat('yyyy-MM-dd').format(d);
String today() => iso(DateTime.now());
String monthStart() {
  final d = DateTime.now();
  return iso(DateTime(d.year, d.month, 1));
}

String nowTime() => DateFormat('HH:mm').format(DateTime.now());

/// Also used for search, so typing or scanning a barcode finds the product.
String productLabel(Map p) {
  final details = [p['brand'], p['model'], p['color'], p['size'], p['lot_no']].where((x) => s(x).isNotEmpty).join(' / ');
  return ['${s(p['sku'])} — ${s(p['name'])}', details, s(p['barcode'])].where((x) => x.isNotEmpty).join('  ·  ');
}

/// Shown wherever a percentage is printed: 5.0 -> "5", 2.5 -> "2.5".
String pct(dynamic v) => qty(v);

/// 125050.5 -> "Rupees One Lakh Twenty Five Thousand Fifty and Fifty Paise Only" (Indian numbering)
String rupeesInWords(dynamic amount) {
  const ones = ['', 'One', 'Two', 'Three', 'Four', 'Five', 'Six', 'Seven', 'Eight', 'Nine', 'Ten', 'Eleven', 'Twelve',
    'Thirteen', 'Fourteen', 'Fifteen', 'Sixteen', 'Seventeen', 'Eighteen', 'Nineteen'];
  const tens = ['', '', 'Twenty', 'Thirty', 'Forty', 'Fifty', 'Sixty', 'Seventy', 'Eighty', 'Ninety'];
  String two(int x) => x < 20 ? ones[x] : '${tens[x ~/ 10]} ${ones[x % 10]}'.trim();
  String three(int x) => [if (x >= 100) '${ones[x ~/ 100]} Hundred', two(x % 100)].where((e) => e.isNotEmpty).join(' ');
  String words(int x) {
    if (x == 0) return 'Zero';
    final parts = <String>[];
    final crore = x ~/ 10000000;
    if (crore > 0) parts.add('${words(crore)} Crore');
    x %= 10000000;
    final lakh = x ~/ 100000;
    if (lakh > 0) parts.add('${two(lakh)} Lakh');
    x %= 100000;
    final thousand = x ~/ 1000;
    if (thousand > 0) parts.add('${two(thousand)} Thousand');
    x %= 1000;
    if (x > 0) parts.add(three(x));
    return parts.join(' ');
  }

  final total = (n(amount) * 100).round();
  final rupees = total ~/ 100;
  final paise = total % 100;
  return 'Rupees ${words(rupees)}${paise > 0 ? ' and ${two(paise)} Paise' : ''} Only';
}

/// Company address as printable lines.
List<String> addressLines(Map c) => [
      [if (s(c['building_no']).isNotEmpty) 'No. ${c['building_no']}', s(c['street'])].where((e) => e.isNotEmpty).join(', '),
      [s(c['city']), if (s(c['district']).isNotEmpty) '${c['district']} District'].where((e) => e.isNotEmpty).join(', '),
      [s(c['state']), s(c['pincode'])].where((e) => e.isNotEmpty).join(' - '),
    ].where((e) => e.isNotEmpty).toList();

/// CSV with a BOM so Excel opens ₹ and accents correctly.
String toCsv(List<String> headers, List<List<dynamic>> rows) {
  String cell(dynamic v) {
    final str = s(v);
    return RegExp(r'[",\n]').hasMatch(str) ? '"${str.replaceAll('"', '""')}"' : str;
  }

  return '﻿${[headers.map(cell).join(','), ...rows.map((r) => r.map(cell).join(','))].join('\r\n')}';
}
