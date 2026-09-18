import 'package:flutter/material.dart';
import 'package:fl_chart/fl_chart.dart';
import '../services/api_service.dart';
import '../widgets/month_year_filter.dart';

double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;
String _arabicZoneName(String slug) => slug == 'barouk' ? 'الباروك' : 'بيصور';

const _arabicMonths = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];

class ZoneSummary extends StatefulWidget {
  final String zoneName;
  const ZoneSummary({super.key, required this.zoneName});
  @override
  State<ZoneSummary> createState() => _ZoneSummaryState();
}

class _ZoneSummaryState extends State<ZoneSummary> {
  Map<String, dynamic>? _report;
  Map<String, dynamic>? _debts;
  bool _loading = true;
  int? _filterMonth;
  int _filterYear = DateTime.now().year;

  String get _arabicZone => _arabicZoneName(widget.zoneName);

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        ApiService.getAnnualReport(_arabicZone, _filterYear),
        ApiService.getDebts(zone: _arabicZone),
      ]);
      if (mounted) setState(() {
        _report = results[0] as Map<String, dynamic>;
        _debts = results[1] as Map<String, dynamic>;
        _loading = false;
      });
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  Map<String, dynamic>? get _currentMonth {
    if (_report == null || _filterMonth == null) return null;
    for (final m in (_report!['months'] as List<dynamic>? ?? [])) {
      if (m['month'] == _filterMonth) return m as Map<String, dynamic>;
    }
    return null;
  }

  double get _openDebts {
    if (_debts == null) return 0;
    double total = 0;
    for (final d in (_debts!['debts'] as List<dynamic>? ?? [])) {
      total += _toDouble(d['amount']);
    }
    return total;
  }

  @override
  Widget build(BuildContext context) => _loading
      ? const Center(child: CircularProgressIndicator())
      : RefreshIndicator(
          onRefresh: _load,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              MonthYearFilter(initialMonth: _filterMonth, initialYear: _filterYear,
                onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); }),
              const SizedBox(height: 16),
              _buildSummaryCard(),
              const SizedBox(height: 24),
              _buildChart(),
            ]),
          ),
        );

  Widget _buildSummaryCard() {
    final cm = _currentMonth;
    final net = _toDouble(cm?['net']);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_filterMonth != null ? 'ملخص ${_arabicMonths[_filterMonth!]} $_filterYear' : 'ملخص $_filterYear',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const Divider(),
          _row('💰 إجمالي التحصيل:', '\$${_toDouble(cm?['invoice_income']).toStringAsFixed(2)}'),
          _row('💸 إجمالي المصاريف:', '\$${_toDouble(cm?['total_expenses']).toStringAsFixed(2)}'),
          _row('📅 اشتراكات سنوية:', '\$${_toDouble(cm?['annual_sub_income']).toStringAsFixed(2)}'),
          _row('⚠️ الديون المفتوحة:', '\$${_openDebts.toStringAsFixed(2)}'),
          const Divider(),
          _row('✅ صافي الربح:', '\$${net.toStringAsFixed(2)}', bold: true, color: net >= 0 ? Colors.green : Colors.red),
        ]),
      ),
    );
  }

  Widget _row(String label, String value, {bool bold = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(children: [
        Expanded(
          child: Text(label, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: bold ? FontWeight.bold : FontWeight.normal, fontSize: 14)),
        ),
        const SizedBox(width: 8),
        Flexible(
          fit: FlexFit.loose,
          child: Text(value, overflow: TextOverflow.ellipsis,
            style: TextStyle(fontWeight: FontWeight.bold, color: color, fontSize: 14))),
      ]),
    );
  }

  Widget _buildChart() {
    if (_report == null) return const SizedBox();
    final months = _report!['months'] as List<dynamic>? ?? [];
    final currentM = _filterMonth ?? DateTime.now().month;
    final startM = currentM - 5;
    final chartMonths = <Map<String, dynamic>>[];
    for (int i = startM; i <= currentM; i++) {
      final idx = i < 1 ? 1 : i;
      for (final m in months) {
        if (m['month'] == idx) { chartMonths.add(m as Map<String, dynamic>); break; }
      }
    }
    if (chartMonths.isEmpty) return const SizedBox();

    bool allZeros = true;
    final barGroups = <BarChartGroupData>[];
    final labels = <int, String>{};
    for (int i = 0; i < chartMonths.length; i++) {
      final inc = _toDouble(chartMonths[i]['total_income']);
      final exp = _toDouble(chartMonths[i]['total_expenses']);
      if (inc > 0 || exp > 0) allZeros = false;
      final baseX = i * 2;
      barGroups.add(BarChartGroupData(x: baseX, barRods: [
        BarChartRodData(toY: inc.clamp(0, double.infinity),
          color: Colors.green, width: 8, borderRadius: const BorderRadius.vertical(top: Radius.circular(3))),
      ]));
      barGroups.add(BarChartGroupData(x: baseX + 1, barRods: [
        BarChartRodData(toY: exp.clamp(0, double.infinity),
          color: Colors.red, width: 8, borderRadius: const BorderRadius.vertical(top: Radius.circular(3))),
      ]));
      labels[baseX] = _arabicMonths[chartMonths[i]['month']].substring(0, 4);
    }

    if (allZeros) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('التحصيل vs المصاريف - آخر 6 أشهر', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
            const SizedBox(height: 16),
            SizedBox(
              height: 200,
              child: Center(child: Text('لا توجد بيانات لهذا الشهر', style: TextStyle(color: Colors.grey[600]))),
            ),
          ]),
        ),
      );
    }

    double maxY = chartMonths.fold<double>(0, (max, m) {
      final v = _toDouble(m['total_income']);
      return v > max ? v : max;
    }) * 1.3;
    if (maxY <= 0) maxY = 10;

    double calculateInterval(double maxValue) {
      if (maxValue <= 0) return 1;
      return maxValue / 5;
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('التحصيل vs المصاريف - آخر 6 أشهر', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 16),
          SizedBox(
            height: 200,
            child: BarChart(BarChartData(
              alignment: BarChartAlignment.spaceAround,
              maxY: maxY,
              barGroups: barGroups,
              titlesData: FlTitlesData(
                bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true,
                  getTitlesWidget: (v, _) {
                    final label = labels[v.toInt()];
                    return label != null ? Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(label, style: const TextStyle(fontSize: 10)),
                    ) : const SizedBox();
                  },
                )),
                leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 40,
                  getTitlesWidget: (v, _) => Text('\$${v.toInt()}', style: const TextStyle(fontSize: 9)),
                )),
                topTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                rightTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
              ),
              borderData: FlBorderData(show: false),
              gridData: FlGridData(show: true, drawVerticalLine: false, horizontalInterval: calculateInterval(maxY)),
              barTouchData: BarTouchData(enabled: false),
              groupsSpace: 8,
            )),
          ),
          const SizedBox(height: 8),
          FittedBox(child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            _legend(Colors.green, 'التحصيل'), const SizedBox(width: 24), _legend(Colors.red, 'المصاريف'),
          ])),
        ]),
      ),
    );
  }

  Widget _legend(Color color, String label) => Row(children: [
    Container(width: 12, height: 12, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(2))),
    const SizedBox(width: 4), Text(label, style: const TextStyle(fontSize: 12)),
  ]);
}
