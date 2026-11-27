import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../services/api_service.dart';
import '../services/summary_pdf.dart';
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
        ApiService.getAnnualReport(_arabicZone, _filterYear, month: _filterMonth),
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

  Map<String, dynamic>? get _monthDetail {
    if (_report == null) return null;
    return _report!['month_detail'] as Map<String, dynamic>?;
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
              Row(children: [
                Expanded(
                  child: MonthYearFilter(initialMonth: _filterMonth, initialYear: _filterYear,
                    onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); }),
                ),
                const SizedBox(width: 8),
                if (_filterMonth != null)
                  IconButton(
                    onPressed: _exportPdf,
                    icon: const Icon(Icons.picture_as_pdf, color: Colors.red),
                    tooltip: 'طباعة الملخص',
                  ),
              ]),
              const SizedBox(height: 16),
              _buildSummaryCard(),
              if (_filterMonth != null) ...[
                const SizedBox(height: 16),
                _buildMonthDetail(),
              ],
              const SizedBox(height: 24),
            ]),
          ),
        );

  Future<void> _exportPdf() async {
    final arabicFont = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Regular.ttf'));
    final arabicBold = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Bold.ttf'));
    final pdf = buildZoneSummaryPdf(
      baseFont: arabicFont,
      boldFont: arabicBold,
      zoneName: _arabicZone,
      year: _filterYear,
      monthLabel: _filterMonth != null ? _arabicMonths[_filterMonth!] : null,
      currentMonth: _currentMonth,
      monthDetail: _monthDetail,
      openDebts: _openDebts,
    );
    await Printing.layoutPdf(onLayout: (format) => pdf.save());
  }

  Widget _sectionLabel(String text) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(text, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold)),
    );
  }

  Widget _plainRow(String label, String value, {bool bold = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(label, style: TextStyle(fontSize: 13, color: Colors.grey[800])),
        Text(value, style: TextStyle(fontSize: 13, fontWeight: bold ? FontWeight.bold : FontWeight.w600, color: color)),
      ]),
    );
  }

  Widget _buildMonthDetail() {
    final detail = _monthDetail;
    if (detail == null) return const SizedBox();
    final gen = (detail['general_by_category'] as List<dynamic>? ?? []);
    final fuel = (detail['fuel_by_generator'] as List<dynamic>? ?? []);
    final oil = (detail['oil_by_motor'] as List<dynamic>? ?? []);
    final maint = (detail['maintenance_by_motor'] as List<dynamic>? ?? []);
    final entries = (detail['manual_entries'] as List<dynamic>? ?? []);
    final cm = _currentMonth;

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('تفاصيل الشهر', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const Divider(),
          if (cm != null) ...[
            _plainRow('💵 تحصيل الفواتير:', '\$${_toDouble(cm['invoice_income']).toStringAsFixed(2)}', color: Colors.green),
            _plainRow('📅 اشتراكات سنوية:', '\$${_toDouble(cm['annual_sub_income']).toStringAsFixed(2)}', color: Colors.green),
            _plainRow('💸 تسوية ديون:', '\$${_toDouble(cm['debt_settlement_income']).toStringAsFixed(2)}', color: Colors.green),
            _plainRow('📝 دخل يدوي:', '\$${_toDouble(cm['manual_income']).toStringAsFixed(2)}', color: Colors.green),
            _plainRow('⛽ مازوت:', '\$${_toDouble(cm['fuel_expense']).toStringAsFixed(2)}', color: Colors.red),
            _plainRow('🛢️ زيت:', '\$${_toDouble(cm['oil_expense']).toStringAsFixed(2)}', color: Colors.red),
            _plainRow('🔧 صيانة:', '\$${_toDouble(cm['maintenance_expense']).toStringAsFixed(2)}', color: Colors.red),
            _plainRow('🏢 مصاريف عامة:', '\$${_toDouble(cm['general_expense']).toStringAsFixed(2)}', color: Colors.red),
            _plainRow('📝 مصروف يدوي:', '\$${_toDouble(cm['manual_expense']).toStringAsFixed(2)}', color: Colors.red),
            const Divider(),
          ],
          if (gen.isNotEmpty) ...[
            _sectionLabel('مصاريف عامة حسب الفئة'),
            ...gen.map((g) => _plainRow(g['category']?.toString() ?? '', '\$${_toDouble(g['total']).toStringAsFixed(2)}', color: Colors.red)),
            const Divider(),
          ],
          if (fuel.isNotEmpty) ...[
            _sectionLabel('مازوت حسب المولد'),
            ...fuel.map((f) => _plainRow(f['generator_name']?.toString() ?? '', '\$${_toDouble(f['total']).toStringAsFixed(2)}', color: Colors.red)),
            const Divider(),
          ],
          if (oil.isNotEmpty) ...[
            _sectionLabel('زيت حسب الموتور'),
            ...oil.map((o) => _plainRow('${o['generator_name']} - موتور ${o['motor_number']}', '\$${_toDouble(o['total']).toStringAsFixed(2)}', color: Colors.red)),
            const Divider(),
          ],
          if (maint.isNotEmpty) ...[
            _sectionLabel('صيانة حسب الموتور'),
            ...maint.map((x) => _plainRow('${x['generator_name']} - موتور ${x['motor_number']}', '\$${_toDouble(x['total']).toStringAsFixed(2)}', color: Colors.red)),
            const Divider(),
          ],
          if (entries.isNotEmpty) ...[
            _sectionLabel('قيود يدوية'),
            ...entries.map((e) => _plainRow(
              '${e['kind'] == 'income' ? 'دخل' : 'مصروف'}${e['notes'] != null ? ' - ${e['notes']}' : ''}',
              '\$${_toDouble(e['amount']).toStringAsFixed(2)}',
              color: e['kind'] == 'income' ? Colors.green : Colors.red,
            )),
          ],
          if (gen.isEmpty && fuel.isEmpty && oil.isEmpty && maint.isEmpty && entries.isEmpty)
            const Padding(padding: EdgeInsets.symmetric(vertical: 8),
              child: Text('لا توجد تفاصيل إضافية لهذا الشهر', style: TextStyle(color: Colors.grey))),
        ]),
      ),
    );
  }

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
          _row('💰 إجمالي التحصيل:', '\$${(_toDouble(cm?['invoice_income']) + _toDouble(cm?['debt_settlement_income'])).toStringAsFixed(2)}'),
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

}
