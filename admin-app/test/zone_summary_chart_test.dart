import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:fl_chart/fl_chart.dart';

double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;

const _arabicMonths = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];

Widget buildChart(Map<String, dynamic> report, int? filterMonth) {
  final months = report['months'] as List<dynamic>? ?? [];
  final currentM = filterMonth ?? DateTime.now().month;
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
    final mNum = chartMonths[i]['month'];
    final mName = (mNum is int && mNum >= 1 && mNum <= 12) ? _arabicMonths[mNum] : mNum?.toString() ?? '';
    labels[baseX] = mName.length > 4 ? mName.substring(0, 4) : mName;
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
          Row(children: [
            Container(width: 12, height: 12, decoration: BoxDecoration(color: Colors.green, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 4), const Text('التحصيل', style: TextStyle(fontSize: 12)),
          ]),
          const SizedBox(width: 24),
          Row(children: [
            Container(width: 12, height: 12, decoration: BoxDecoration(color: Colors.red, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 4), const Text('المصاريف', style: TextStyle(fontSize: 12)),
          ]),
        ])),
      ]),
    ),
  );
}

Map<String, dynamic> liveReportForCurrentPeriod() {
  final currentM = DateTime.now().month;
  final startM = currentM - 5;
  final months = <Map<String, dynamic>>[];
  for (int i = 1; i <= 12; i++) {
    months.add({
      'month': i,
      'total_income': (i >= startM && i <= currentM && i == 9) ? 875.58 : 0,
      'total_expenses': (i >= startM && i <= currentM && i == 9) ? 3000 : 0,
      'invoice_income': (i == 9) ? 875.58 : 0,
      'annual_sub_income': 0,
      'net': (i == 9) ? -2124.42 : 0,
    });
  }
  return {'months': months};
}

void main() {
  testWidgets('live-data BarChart (ملخص) renders for every current month', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1400, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    for (int currentMonth = 1; currentMonth <= 12; currentMonth++) {
      await tester.pumpWidget(MaterialApp(
        debugShowCheckedModeBanner: false,
        home: Scaffold(body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(children: [
            buildChart(liveReportForCurrentPeriod(), currentMonth),
          ]),
        )),
      ));
      await tester.pump();
      expect(tester.takeException(), isNull, reason: 'crash for currentMonth=$currentMonth');
    }
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: buildChart(liveReportForCurrentPeriod(), null),
      ),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(find.textContaining('التحصيل vs المصاريف'), findsOneWidget);
  });
}