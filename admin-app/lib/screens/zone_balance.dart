import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../widgets/month_year_filter.dart';

double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;
String _arabicZoneName(String slug) => slug == 'barouk' ? 'الباروك' : 'بيصور';
const _arabicMonths = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];

class ZoneBalance extends StatefulWidget {
  final String zoneName;
  const ZoneBalance({super.key, required this.zoneName});
  @override
  State<ZoneBalance> createState() => _ZoneBalanceState();
}

class _ZoneBalanceState extends State<ZoneBalance> {
  Map<String, dynamic>? _report;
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
      _report = await ApiService.getAnnualReport(_arabicZone, _filterYear);
      if (mounted) setState(() => _loading = false);
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  Map<String, dynamic>? get _monthData {
    if (_report == null || _filterMonth == null) return null;
    for (final m in (_report!['months'] as List<dynamic>? ?? [])) {
      if (m['month'] == _filterMonth) return m as Map<String, dynamic>;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      body: _loading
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
                  _buildBalanceCard(),
                ]),
              ),
            ),
    ),
  );

  Widget _buildBalanceCard() {
    final md = _monthData;
    if (md == null) return const SizedBox();
    final invoiceIncome = _toDouble(md['invoice_income']);
    final annualIncome = _toDouble(md['annual_sub_income']);
    final totalIncome = _toDouble(md['total_income']);
    final genExpenses = _toDouble(md['fuel_expense']) + _toDouble(md['oil_expense']);
    final generalExpenses = _toDouble(md['general_expense']);
    final totalExpenses = _toDouble(md['total_expenses']);
    final net = _toDouble(md['net']);
    final monthLabel = _filterMonth != null ? _arabicMonths[_filterMonth!] : '';

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('الخلاصة - $monthLabel $_filterYear', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const Divider(),
          const Text('الدخل:', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.green)),
          const SizedBox(height: 4),
          _row('تحصيل الفواتير:', '\$${invoiceIncome.toStringAsFixed(2)}'),
          _row('اشتراكات سنوية:', '\$${annualIncome.toStringAsFixed(2)}'),
          const Divider(),
          _row('إجمالي الدخل:', '\$${totalIncome.toStringAsFixed(2)}', bold: true, color: Colors.green),
          const SizedBox(height: 12),
          const Text('المصاريف:', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.red)),
          const SizedBox(height: 4),
          _row('مصاريف المولدات:', '\$${genExpenses.toStringAsFixed(2)}'),
          _row('مصاريف عامة:', '\$${generalExpenses.toStringAsFixed(2)}'),
          const Divider(),
          _row('إجمالي المصاريف:', '\$${totalExpenses.toStringAsFixed(2)}', bold: true, color: Colors.red),
          const Divider(),
          _row('الصافي:', '\$${net.toStringAsFixed(2)}', bold: true, color: net >= 0 ? Colors.green : Colors.red),
          if (net >= 0)
            const Text('(أخضر - ربح)', style: TextStyle(fontSize: 12, color: Colors.green))
          else
            const Text('(أحمر - خسارة)', style: TextStyle(fontSize: 12, color: Colors.red)),
        ]),
      ),
    );
  }

  Widget _row(String label, String value, {bool bold = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(label, style: TextStyle(fontWeight: bold ? FontWeight.bold : FontWeight.normal, fontSize: 14)),
        Text(value, style: TextStyle(fontWeight: FontWeight.bold, color: color, fontSize: 14)),
      ]),
    );
  }
}
