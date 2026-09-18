import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../services/api_service.dart';

double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;
String _arabicZoneName(String slug) => slug == 'barouk' ? 'الباروك' : 'بيصور';

const _arabicMonths = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];

class ZoneAnnualRecord extends StatefulWidget {
  final String zoneName;
  const ZoneAnnualRecord({super.key, required this.zoneName});
  @override
  State<ZoneAnnualRecord> createState() => _ZoneAnnualRecordState();
}

class _ZoneAnnualRecordState extends State<ZoneAnnualRecord> {
  Map<String, dynamic>? _report;
  bool _loading = true;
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

  Future<void> _exportPdf() async {
    if (_report == null) return;
    final months = _report!['months'] as List<dynamic>? ?? [];
    final totals = _report!['totals'] as Map<String, dynamic>? ?? {};

    // Load an Arabic-capable font so Arabic text renders (default Helvetica has no Arabic glyphs).
    final arabicFont = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Regular.ttf'));
    final arabicBold = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Bold.ttf'));

    final pdf = pw.Document();
    pdf.addPage(pw.MultiPage(
      theme: pw.ThemeData.withFont(base: arabicFont, bold: arabicBold),
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(32),
      build: (ctx) => [
        pw.Directionality(
          textDirection: pw.TextDirection.rtl,
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
            pw.Header(level: 0, child: pw.Center(child: pw.Text('ادارة المولدات'))),
            pw.Header(level: 1, child: pw.Center(child: pw.Text('السجل السنوي - $_arabicZone'))),
            pw.Header(level: 2, child: pw.Center(child: pw.Text('سنة $_filterYear'))),
            pw.SizedBox(height: 20),
            pw.TableHelper.fromTextArray(
              headerAlignment: pw.Alignment.center,
              cellAlignment: pw.Alignment.center,
              headerStyle: pw.TextStyle(fontWeight: pw.FontWeight.bold),
              headers: ['الشهر', 'الدخل', 'المصاريف', 'الصافي'],
              data: months.map((m) => [
                _arabicMonths[m['month']],
                '\$${_toDouble(m['total_income']).toStringAsFixed(2)}',
                '\$${_toDouble(m['total_expenses']).toStringAsFixed(2)}',
                '\$${_toDouble(m['net']).toStringAsFixed(2)}',
              ]).toList(),
            ),
            pw.SizedBox(height: 10),
            pw.Divider(),
            pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
              pw.Text('الإجمالي', style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 14)),
              pw.Text('\$${_toDouble(totals['total_income']).toStringAsFixed(2)}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              pw.Text('\$${_toDouble(totals['total_expenses']).toStringAsFixed(2)}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              pw.Text('\$${_toDouble(totals['net_profit']).toStringAsFixed(2)}', style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
            ]),
            pw.SizedBox(height: 20),
            pw.Divider(thickness: 2),
            pw.SizedBox(height: 10),
            pw.Center(child: pw.Text(
              'صافي الربح السنوي: \$${_toDouble(totals['net_profit']).toStringAsFixed(2)}',
              style: pw.TextStyle(fontWeight: pw.FontWeight.bold, fontSize: 16),
            )),
          ]),
        ),
      ],
    ));

    final bytes = await pdf.save();
    await Printing.sharePdf(bytes: Uint8List.fromList(bytes), filename: 'تقرير_${_arabicZone}_$_filterYear.pdf');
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
                  Row(children: [
                    SizedBox(
                      width: 120,
                      child: TextField(
                        decoration: const InputDecoration(labelText: 'السنة', border: OutlineInputBorder(), isDense: true, contentPadding: EdgeInsets.symmetric(horizontal: 8, vertical: 8)),
                        keyboardType: TextInputType.number,
                        controller: TextEditingController(text: _filterYear.toString()),
                        onSubmitted: (v) { _filterYear = int.tryParse(v) ?? _filterYear; _load(); },
                      ),
                    ),
                    const Spacer(),
                    ElevatedButton.icon(
                      onPressed: _exportPdf,
                      icon: const Icon(Icons.picture_as_pdf, size: 18),
                      label: const Text('تصدير PDF'),
                      style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
                    ),
                  ]),
                  const SizedBox(height: 16),
                  _buildTable(),
                ]),
              ),
            ),
    ),
  );

  Widget _buildTable() {
    if (_report == null) return const SizedBox();
    final months = _report!['months'] as List<dynamic>? ?? [];
    final totals = _report!['totals'] as Map<String, dynamic>? ?? {};

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('السجل السنوي - $_arabicZone', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          Text('سنة $_filterYear', style: TextStyle(fontSize: 14, color: Colors.grey[700])),
          const SizedBox(height: 12),
          const Divider(),
          // Header
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(color: const Color(0xFF0D47A1).withOpacity(0.1), borderRadius: BorderRadius.circular(4)),
            child: const Row(children: [
              Expanded(child: Center(child: Text('الشهر', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)))),
              Expanded(child: Center(child: Text('الدخل', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)))),
              Expanded(child: Center(child: Text('المصاريف', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)))),
              Expanded(child: Center(child: Text('الصافي', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)))),
            ]),
          ),
          // Rows
          ...months.map((m) => Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Colors.grey[300]!))),
            child: Row(children: [
              Expanded(child: Center(child: Text(_arabicMonths[m['month']], style: const TextStyle(fontSize: 13)))),
              Expanded(child: Center(child: Text('\$${_toDouble(m['total_income']).toStringAsFixed(2)}', style: const TextStyle(fontSize: 13, color: Colors.green)))),
              Expanded(child: Center(child: Text('\$${_toDouble(m['total_expenses']).toStringAsFixed(2)}', style: const TextStyle(fontSize: 13, color: Colors.red)))),
              Expanded(child: Center(child: Text('\$${_toDouble(m['net']).toStringAsFixed(2)}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: _toDouble(m['net']) >= 0 ? Colors.green : Colors.red)))),
            ]),
          )),
          const Divider(thickness: 2),
          // Totals
          Container(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              const Expanded(child: Center(child: Text('الإجمالي', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)))),
              Expanded(child: Center(child: Text('\$${_toDouble(totals['total_income']).toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.green)))),
              Expanded(child: Center(child: Text('\$${_toDouble(totals['total_expenses']).toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.red)))),
              Expanded(child: Center(child: Text('\$${_toDouble(totals['net_profit']).toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: _toDouble(totals['net_profit']) >= 0 ? Colors.green : Colors.red)))),
            ]),
          ),
          const SizedBox(height: 8),
          Center(child: Text('صافي الربح السنوي: \$${_toDouble(totals['net_profit']).toStringAsFixed(2)}',
            style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
        ]),
      ),
    );
  }
}
