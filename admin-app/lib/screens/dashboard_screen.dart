import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:fl_chart/fl_chart.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';
import '../widgets/month_year_filter.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  Map<String, dynamic>? _stats;
  bool _loading = true;
  int? _filterMonth;
  int _filterYear = lebanonNow.year;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final stats = await ApiService.getDashboardStats(month: _filterMonth, year: _filterYear);
      if (mounted) setState(() { _stats = stats; _loading = false; });
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('الرئيسية'), actions: [IconButton(icon: const Icon(Icons.logout), onPressed: () async { await AuthService.logout(); if (mounted) context.go('/login'); })]),
      body: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 0), child: MonthYearFilter(
          initialMonth: _filterMonth, initialYear: _filterYear,
          onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
        )),
        Expanded(child: _loading ? const Center(child: CircularProgressIndicator())
          : _stats == null ? const Center(child: Text('فشل تحميل البيانات'))
            : LayoutBuilder(builder: (ctx, constraints) {
                final isDesktop = constraints.maxWidth >= 600;
                return RefreshIndicator(
                  onRefresh: _load,
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      if (_filterMonth != null) _buildComparisonCard(),
                      if (isDesktop) _buildDesktopStats() else _buildMobileStats(),
                      const SizedBox(height: 24),
                      const Text('المحصّل هذا الشهر مقسّم بالباروك و بيصور', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 12),
                      SizedBox(height: 220, child: _buildChart()),
                      const SizedBox(height: 24),
                      const Text('آخر 10 فواتير', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 12),
                      if (isDesktop) _buildInvoicesTable() else _buildInvoicesList(),
                    ]),
                  ),
                );
              })),
      ]),
      ),
    );
  }

  String _monthYearLabel() {
    if (_filterMonth == null) return '';
    return '${arabicMonths[_filterMonth! - 1]} $_filterYear';
  }

  Widget _buildComparisonCard() {
    final current = (_stats!['monthCollected'] as num?)?.toDouble() ?? 0;
    final last = (_stats!['lastMonthCollected'] as num?)?.toDouble() ?? 0;
    final diff = current - last;
    final isUp = diff >= 0;
    return Card(
      color: isUp ? Colors.green.shade50 : Colors.red.shade50,
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(children: [
          Icon(isUp ? Icons.trending_up : Icons.trending_down, color: isUp ? Colors.green : Colors.red, size: 32),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(_monthYearLabel(), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 4),
            Text('\$${current.toStringAsFixed(2)}', style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: isUp ? Colors.green : Colors.red)),
          ])),
          Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
            Text('الشهر الماضي', style: TextStyle(color: Colors.grey[600], fontSize: 12)),
            Text('\$${last.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            const SizedBox(height: 4),
            Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(isUp ? Icons.arrow_upward : Icons.arrow_downward, size: 16, color: isUp ? Colors.green : Colors.red),
              Text('${diff.abs().toStringAsFixed(2)}', style: TextStyle(color: isUp ? Colors.green : Colors.red, fontWeight: FontWeight.bold)),
            ]),
          ]),
        ]),
      ),
    );
  }

  /// Money taken against old debts this month. The server keeps it out of "إجمالي المحصّل" on
  /// purpose — that figure answers "how much of this month's billing was paid" — but it was also
  /// returned by nothing on screen, so cash collected in cash against an old bill was invisible
  /// here. Shown as its own figure, and only once it is non-zero so the row keeps its shape.
  double get _settledDebtIncome => ((_stats!['settledDebtIncome'] ?? 0) as num).toDouble();

  Widget _buildDesktopStats() {
    final label = _monthYearLabel();
    final colLabel = label.isEmpty ? 'إجمالي المحصّل هذا الشهر' : 'إجمالي المحصّل ($label)';
    return Row(children: [
      Expanded(child: _statCard(colLabel, '\$${((_stats!['monthCollected'] ?? 0) as num).toStringAsFixed(2)}', Icons.monetization_on, Colors.green)),
      const SizedBox(width: 12),
      Expanded(child: _statCard('إجمالي الديون المفتوحة', '\$${((_stats!['openDebt'] ?? 0) as num).toStringAsFixed(2)}', Icons.warning, Colors.red)),
      const SizedBox(width: 12),
      Expanded(child: _statCard('عدد المشتركين النشطين', '${_stats!['activeSubscribers'] ?? 0}', Icons.people, Colors.blue)),
      const SizedBox(width: 12),
      Expanded(child: _statCard('عدد الجباة', '${_stats!['collectorCount'] ?? 0}', Icons.person, Colors.orange)),
      if (_settledDebtIncome > 0) ...[
        const SizedBox(width: 12),
        Expanded(child: _statCard('تحصيل ديون سابقة', '\$${_settledDebtIncome.toStringAsFixed(2)}', Icons.savings, Colors.teal)),
      ],
    ]);
  }

  Widget _buildMobileStats() {
    final label = _monthYearLabel();
    final colLabel = label.isEmpty ? 'إجمالي المحصّل' : 'المحصّل ($label)';
    final w = (MediaQuery.of(context).size.width - 44) / 2;
    return Wrap(spacing: 12, runSpacing: 12, children: [
      SizedBox(width: w, child: _statCard(colLabel, '\$${((_stats!['monthCollected'] ?? 0) as num).toStringAsFixed(2)}', Icons.monetization_on, Colors.green)),
      SizedBox(width: w, child: _statCard('الديون المفتوحة', '\$${((_stats!['openDebt'] ?? 0) as num).toStringAsFixed(2)}', Icons.warning, Colors.red)),
      SizedBox(width: w, child: _statCard('المشتركين النشطين', '${_stats!['activeSubscribers'] ?? 0}', Icons.people, Colors.blue)),
      SizedBox(width: w, child: _statCard('الجباة', '${_stats!['collectorCount'] ?? 0}', Icons.person, Colors.orange)),
      if (_settledDebtIncome > 0) SizedBox(width: w, child: _statCard('تحصيل ديون سابقة', '\$${_settledDebtIncome.toStringAsFixed(2)}', Icons.savings, Colors.teal)),
    ]);
  }

  Widget _statCard(String label, String value, IconData icon, Color color) {
    return Card(child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [Icon(icon, color: color, size: 20), const SizedBox(width: 8), Text(label, style: const TextStyle(fontSize: 12, color: Colors.grey))]),
        const SizedBox(height: 8),
        Text(value, style: TextStyle(fontSize: 22, fontWeight: FontWeight.bold, color: color)),
      ]),
    ));
  }

  Widget _buildChart() {
    final zoneStats = (_stats!['zoneStats'] as List<dynamic>?) ?? [];
    if (zoneStats.isEmpty) return const Center(child: Text('لا توجد بيانات'));

    final colors = [const Color(0xFF0D47A1), const Color(0xFF1565C0)];
    final labels = <String>[];
    final values = <double>[];
    for (final z in zoneStats) {
      labels.add(z['zone'] ?? '');
      values.add(((z['collected'] as num?) ?? 0).toDouble());
    }
    if (values.isEmpty) return const Center(child: Text('لا توجد بيانات'));

    final maxY = values.reduce((a, b) => a > b ? a : b) * 1.2;

    return Card(child: Padding(
      padding: const EdgeInsets.all(16),
      child: BarChart(BarChartData(
        alignment: BarChartAlignment.spaceAround,
        maxY: maxY,
        barGroups: values.asMap().entries.map((e) => BarChartGroupData(x: e.key, barRods: [
          BarChartRodData(toY: e.value, color: colors[e.key % colors.length], width: 48, borderRadius: const BorderRadius.vertical(top: Radius.circular(4)))
        ])).toList(),
        titlesData: FlTitlesData(show: true,
          bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, getTitlesWidget: (v, m) { final i = v.toInt(); return i < labels.length ? Padding(padding: const EdgeInsets.only(top: 8), child: Text(labels[i], style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold))) : const Text(''); })),
          leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 40)),
          topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
        ),
        borderData: FlBorderData(show: false),
      )),
    ));
  }

  Widget _buildInvoicesTable() {
    final invoices = (_stats!['recentInvoices'] as List<dynamic>?) ?? [];
    return Card(child: SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(columns: const [
        DataColumn(label: Text('المشترك')), DataColumn(label: Text('الجابي')), DataColumn(label: Text('المنطقة')),
        DataColumn(label: Text('الإجمالي')), DataColumn(label: Text('المدفوع')), DataColumn(label: Text('الحالة')),
      ], rows: invoices.map((i) => DataRow(cells: [
        DataCell(Text(i['subscriber_name'] ?? '')), DataCell(Text(i['collector_name'] ?? '')), DataCell(Text(i['subscriber_zone'] ?? '')),
        DataCell(Text('\$${((i['total'] as num?) ?? 0).toStringAsFixed(2)}')), DataCell(Text('\$${((i['paid'] as num?) ?? 0).toStringAsFixed(2)}')),
        DataCell(_chip(i['status'])),
      ])).toList()),
    ));
  }

  Widget _buildInvoicesList() {
    final invoices = (_stats!['recentInvoices'] as List<dynamic>?) ?? [];
    if (invoices.isEmpty) return const Center(child: Text('لا توجد فواتير'));
    return Column(children: invoices.map((i) => Card(child: ListTile(
      title: Text(i['subscriber_name'] ?? ''), subtitle: Text('الجابي: ${i['collector_name'] ?? ''} | ${i['subscriber_zone'] ?? ''}'),
      trailing: Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.end, children: [
        Text('\$${((i['total'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold)), _chip(i['status']),
      ]),
    ))).toList());
  }

  Widget _chip(String? s) {
    final c = s == 'paid' ? Colors.green : s == 'partial' ? Colors.orange : Colors.red;
    final l = s == 'paid' ? 'مدفوعة' : s == 'partial' ? 'جزئية' : 'دين';
    return Chip(label: Text(l, style: const TextStyle(color: Colors.white, fontSize: 10)), backgroundColor: c, padding: EdgeInsets.zero, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap);
  }
}
