import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';

import '../core/format.dart';
import '../widgets/common.dart';
import 'print_screen.dart';
import 'shell.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});
  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  Map<String, dynamic>? _d;
  String? _error;

  @override
  void initState() {
    super.initState();
    context.api.get('/dashboard').then((d) {
      if (mounted) setState(() => _d = Map<String, dynamic>.from(d));
    }).catchError((e) {
      if (mounted) setState(() => _error = errText(e));
    });
  }

  Widget _stat(String label, String value, {Color? color, VoidCallback? onTap}) => SizedBox(
        width: 230,
        child: InkWell(
          onTap: onTap,
          child: Panel(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(label, style: const TextStyle(color: Colors.black54, fontSize: 13)),
              const SizedBox(height: 6),
              Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: color)),
            ]),
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    if (_error != null) return ErrorBanner(_error);
    final d = _d;
    if (d == null) return const Center(child: CircularProgressIndicator());
    final nav = ShellNav.of(context);
    final monthly = (d['monthly'] as List).cast<Map>();
    final maxY = monthly.fold(0.0, (m, r) => [m, n(r['sales']), n(r['purchases'])].reduce((a, b) => a > b ? a : b));

    return SingleChildScrollView(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Wrap(spacing: 16, runSpacing: 16, children: [
          _stat('Products', '${d['products']}', onTap: () => nav.go('products')),
          _stat('Stock value (at cost)', money(d['stock_value'])),
          _stat('Low stock items', '${d['low_stock_count']}', color: n(d['low_stock_count']) > 0 ? Colors.red : null, onTap: () => nav.go('stock', {'tab': 'alerts'})),
          _stat('Sales this month (net of returns)', money(d['month_sales'])),
          _stat('Purchases this month', money(d['month_purchases'])),
        ]),
        const SizedBox(height: 16),
        Panel(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Text('Sales vs purchases, last 6 months', style: TextStyle(fontWeight: FontWeight.w600)),
              const Spacer(),
              _legend(brand, 'Sales'),
              const SizedBox(width: 16),
              _legend(Colors.teal, 'Purchases'),
            ]),
            const SizedBox(height: 16),
            SizedBox(
              height: 240,
              child: BarChart(BarChartData(
                maxY: maxY <= 0 ? 1000 : maxY * 1.15,
                gridData: const FlGridData(drawVerticalLine: false),
                borderData: FlBorderData(show: false),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(getTooltipItem: (g, gi, rod, ri) => BarTooltipItem(money(rod.toY), const TextStyle(color: Colors.white))),
                ),
                titlesData: FlTitlesData(
                  topTitles: const AxisTitles(),
                  rightTitles: const AxisTitles(),
                  leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 64, maxIncluded: false, getTitlesWidget: (v, m) => Text('₹${qty(v.round())}', style: const TextStyle(fontSize: 10)))),
                  bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, getTitlesWidget: (v, m) => Text(s(monthly[v.toInt()]['month']), style: const TextStyle(fontSize: 11)))),
                ),
                barGroups: [
                  for (var i = 0; i < monthly.length; i++)
                    BarChartGroupData(x: i, barsSpace: 4, barRods: [
                      BarChartRodData(toY: n(monthly[i]['sales']), color: brand, width: 16, borderRadius: BorderRadius.circular(2)),
                      BarChartRodData(toY: n(monthly[i]['purchases']), color: Colors.teal, width: 16, borderRadius: BorderRadius.circular(2)),
                    ]),
                ],
              )),
            ),
          ]),
        ),
        const SizedBox(height: 16),
        Wrap(spacing: 16, runSpacing: 16, crossAxisAlignment: WrapCrossAlignment.start, children: [
          _list('Low stock', [
            for (final p in d['low_stock'] as List)
              ListTile(
                dense: true,
                title: Text('${p['name']}${s(p['color']).isEmpty ? '' : ' · ${p['color']}'}'),
                subtitle: Text('${p['sku']}${s(p['lot_no']).isEmpty ? '' : ' · Lot ${p['lot_no']}'}'),
                trailing: Text('${qty(p['stock_qty'])} / ${qty(p['min_stock'])} ${p['unit']}', style: const TextStyle(color: Colors.red)),
              ),
          ]),
          _list('Recent sales', [
            for (final x in d['recent_sales'] as List)
              ListTile(
                dense: true,
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PrintScreen.invoice(idOf(x['id'])!))),
                title: Text('${x['invoice_no']} · ${x['customer']}'),
                subtitle: Text(fmtDate(x['sale_date'])),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [StatusBadge(s(x['status'])), const SizedBox(width: 8), Text(money(x['total_amount']))]),
              ),
          ]),
          _list('Recent purchases', [
            for (final x in d['recent_purchases'] as List)
              ListTile(
                dense: true,
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => PrintScreen.purchase(idOf(x['id'])!))),
                title: Text('${x['purchase_no']} · ${x['supplier']}'),
                subtitle: Text(fmtDate(x['purchase_date'])),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [StatusBadge(s(x['status'])), const SizedBox(width: 8), Text(money(x['total_amount']))]),
              ),
          ]),
        ]),
      ]),
    );
  }

  Widget _legend(Color c, String label) => Row(children: [Container(width: 12, height: 12, color: c), const SizedBox(width: 6), Text(label)]);

  Widget _list(String title, List<Widget> rows) => SizedBox(
        width: 420,
        child: Panel(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Padding(padding: const EdgeInsets.symmetric(horizontal: 16), child: Text(title, style: const TextStyle(fontWeight: FontWeight.w600))),
            if (rows.isEmpty) const Padding(padding: EdgeInsets.all(16), child: Text('Nothing to show', style: TextStyle(color: Colors.black45))),
            ...rows,
          ]),
        ),
      );
}
