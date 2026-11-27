import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;
String _money(dynamic v) => '\$${_toDouble(v).toStringAsFixed(2)}';

/// Builds the printable zone summary.
///
/// Deliberately split out of the widget so it can be regression-tested without a Flutter
/// binding: a month with many expense categories does not fit on one A4 sheet, and a single
/// `pw.Page` silently drops whatever runs past the bottom margin (this is why
/// "مصاريف عامة حسب الفئة" used to never appear in the printed report).
pw.Document buildZoneSummaryPdf({
  required pw.Font baseFont,
  required pw.Font boldFont,
  required String zoneName,
  required int year,
  String? monthLabel,
  required Map<String, dynamic>? currentMonth,
  required Map<String, dynamic>? monthDetail,
  required double openDebts,
}) {
  final pdf = pw.Document();
  pdf.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    textDirection: pw.TextDirection.rtl,
    theme: pw.ThemeData.withFont(base: baseFont, bold: boldFont),
    footer: (context) => pw.Container(
        alignment: pw.AlignmentDirectional.centerEnd,
        margin: const pw.EdgeInsets.only(top: 6),
        child: pw.Text('صفحة ${context.pageNumber} من ${context.pagesCount}',
            style: const pw.TextStyle(fontSize: 10, color: PdfColors.grey600))),
    build: (ctx) => <pw.Widget>[
      pw.Header(level: 0, child: pw.Center(child: pw.Text('ادارة المولدات - $zoneName'))),
      pw.Center(
          child: pw.Text(monthLabel != null ? 'ملخص $monthLabel $year' : 'ملخص $year',
              style: const pw.TextStyle(fontSize: 16))),
      pw.SizedBox(height: 12),
      pw.Divider(),
      pw.SizedBox(height: 8),
      // No emoji here: the Amiri font bundled for Arabic has no emoji glyphs, so they render
      // as blank boxes on paper ("Unable to find a font to draw ..."). Plain labels print.
      _pdfRow('إجمالي التحصيل:', currentMonth != null ? _money(_toDouble(currentMonth['invoice_income']) + _toDouble(currentMonth['debt_settlement_income'])) : '-'),
      _pdfRow('إجمالي المصاريف:', currentMonth != null ? _money(currentMonth['total_expenses']) : '-'),
      _pdfRow('اشتراكات سنوية:', currentMonth != null ? _money(currentMonth['annual_sub_income']) : '-'),
      _pdfRow('الديون المفتوحة:', _money(openDebts)),
      pw.SizedBox(height: 4),
      pw.Divider(),
      pw.SizedBox(height: 4),
      _pdfRow('صافي الربح:', currentMonth != null ? _money(currentMonth['net']) : '-'),
      pw.SizedBox(height: 12),
      ...expenseSections(monthDetail),
    ],
  ));
  return pdf;
}

/// The expense tables, in print order. Kept public so a test can assert every section is
/// actually produced (the original bug was a section silently disappearing from the printout).
List<pw.Widget> expenseSections(Map<String, dynamic>? detail) {
  final sections = <pw.Widget>[];
  if (detail == null) return sections;

  final gen = (detail['general_by_category'] as List<dynamic>?) ?? [];
  if (gen.isNotEmpty) {
    sections.addAll(_pdfSection('مصاريف عامة حسب الفئة', ['الفئة', 'المبلغ'],
        gen.map((g) => [g['category'] ?? '', _money(g['total'])]).toList(),
        sumOf: gen.map((g) => _toDouble(g['total'])).toList()));
  }
  final fuel = (detail['fuel_by_generator'] as List<dynamic>?) ?? [];
  if (fuel.isNotEmpty) {
    sections.addAll(_pdfSection('مازوت حسب المولد', ['المولد', 'المبلغ'],
        fuel.map((f) => [f['generator_name'] ?? '', _money(f['total'])]).toList(),
        sumOf: fuel.map((f) => _toDouble(f['total'])).toList()));
  }
  final oil = (detail['oil_by_motor'] as List<dynamic>?) ?? [];
  if (oil.isNotEmpty) {
    sections.addAll(_pdfSection('زيت حسب الموتور', ['المولد', 'الموتور', 'المبلغ'],
        oil.map((o) => [o['generator_name'] ?? '', '${o['motor_number'] ?? ''}', _money(o['total'])]).toList(),
        sumOf: oil.map((o) => _toDouble(o['total'])).toList()));
  }
  final maint = (detail['maintenance_by_motor'] as List<dynamic>?) ?? [];
  if (maint.isNotEmpty) {
    sections.addAll(_pdfSection('صيانة حسب الموتور', ['المولد', 'الموتور', 'المبلغ'],
        maint.map((x) => [x['generator_name'] ?? '', '${x['motor_number'] ?? ''}', _money(x['total'])]).toList(),
        sumOf: maint.map((x) => _toDouble(x['total'])).toList()));
  }
  final entries = (detail['manual_entries'] as List<dynamic>?) ?? [];
  if (entries.isNotEmpty) {
    final expenses = entries.where((e) => e['kind'] != 'income').map((e) => _toDouble(e['amount'])).toList();
    final income = entries.where((e) => e['kind'] == 'income').map((e) => _toDouble(e['amount'])).toList();
    sections.addAll(_pdfSection('قيود يدوية', ['النوع', 'المبلغ', 'البيان', 'التاريخ'],
        entries
            .map((e) => [
                  e['kind'] == 'income' ? 'دخل' : 'مصروف',
                  _money(e['amount']),
                  e['notes'] ?? '',
                  e['entry_date'] ?? '',
                ])
            .toList(),
        // net, so the printed figure matches what the month actually carried
        sumOf: [expenses.fold(0.0, (a, b) => a - b) + income.fold(0.0, (a, b) => a + b)],
        sumLabel: 'الصافي'));
  }
  return sections;
}

/// A titled table with a "المجموع" footer row, so each expense section is self-consistent when
/// the printed page is read on its own.
List<pw.Widget> _pdfSection(
  String title,
  List<String> headers,
  List<List<dynamic>> rows, {
  List<double>? sumOf,
  String sumLabel = 'المجموع',
}) {
  final data = rows.map((r) => r.map((c) => c?.toString() ?? '').toList()).toList();
  if (sumOf != null) {
    final total = sumOf.fold(0.0, (a, b) => a + b);
    final label = List<String>.filled(headers.length, '');
    label[0] = sumLabel;
    label[headers.length - 1] = _money(total);
    data.add(label);
  }
  return <pw.Widget>[
    pw.Header(level: 1, child: pw.Text(title)),
    pw.TableHelper.fromTextArray(
      headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
      headerDecoration: const pw.BoxDecoration(color: PdfColors.grey300),
      cellStyle: const pw.TextStyle(fontSize: 10),
      headers: headers,
      data: data,
    ),
    pw.SizedBox(height: 12),
  ];
}

pw.Widget _pdfRow(String label, String value) {
  return pw.Padding(
    padding: const pw.EdgeInsets.symmetric(vertical: 3),
    child: pw.Row(
      mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
      children: [
        pw.Text(label, style: pw.TextStyle(fontSize: 12, fontWeight: pw.FontWeight.bold)),
        pw.Text(value, style: const pw.TextStyle(fontSize: 12)),
      ],
    ),
  );
}
