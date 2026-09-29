import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../services/api_service.dart';

double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;
int _toInt(dynamic v) => int.tryParse(v?.toString() ?? '') ?? 0;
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
  List<dynamic> _entries = [];

  String get _arabicZone => _arabicZoneName(widget.zoneName);

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        ApiService.getAnnualReport(_arabicZone, _filterYear),
        ApiService.getAnnualEntries(_arabicZone, year: _filterYear),
      ]);
      if (mounted) setState(() {
        _report = results[0] as Map<String, dynamic>;
        _entries = results[1] as List<dynamic>;
        _loading = false;
      });
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  List<dynamic> _entriesForMonth(int month) {
    return _entries.where((e) => _toInt(e['month']) == month).toList();
  }

  void _showAddEntryDialog(int month, {String initialKind = 'income'}) {
    String kind = initialKind;
    final amountCtrl = TextEditingController();
    final notesCtrl = TextEditingController();
    final dateCtrl = TextEditingController(text: '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}');

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialogState) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('قيد يدوي - ${_arabicMonths[month]} $_filterYear'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            DropdownButtonFormField<String>(
              initialValue: kind,
              decoration: const InputDecoration(labelText: 'النوع', border: OutlineInputBorder()),
              items: const [
                DropdownMenuItem(value: 'income', child: Text('دخل ✅')),
                DropdownMenuItem(value: 'expense', child: Text('مصروف ❌')),
              ],
              onChanged: (v) => setDialogState(() => kind = v ?? kind),
            ),
            const SizedBox(height: 10),
            TextField(controller: amountCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'المبلغ', border: OutlineInputBorder(), prefixText: '\$ ')),
            const SizedBox(height: 10),
            TextField(controller: dateCtrl, decoration: const InputDecoration(labelText: 'التاريخ (YYYY-MM-DD)', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: notesCtrl, decoration: const InputDecoration(labelText: 'بيان', border: OutlineInputBorder())),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () async {
              if (amountCtrl.text.isEmpty) return;
              try {
                await ApiService.addAnnualEntry(_arabicZone, {
                  'kind': kind,
                  'amount': double.parse(amountCtrl.text),
                  'month': month,
                  'year': _filterYear,
                  'notes': notesCtrl.text.trim(),
                  'entry_date': dateCtrl.text.trim(),
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              } catch (e) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ: $e')));
              }
            }, child: const Text('حفظ')),
          ],
        ),
      )),
    );
  }

  void _showMonthEntries(int month) {
    final entries = _entriesForMonth(month);
    final income = entries.where((e) => e['kind'] == 'income').fold<double>(0, (s, e) => s + _toDouble(e['amount']));
    final expense = entries.where((e) => e['kind'] == 'expense').fold<double>(0, (s, e) => s + _toDouble(e['amount']));

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialogState) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('قيد يدوي - ${_arabicMonths[month]} $_filterYear'),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                Text('الدخل: \$${income.toStringAsFixed(2)}', style: TextStyle(color: Colors.green.shade700, fontWeight: FontWeight.bold)),
                Text('المصاريف: \$${expense.toStringAsFixed(2)}', style: TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
              ]),
              const Divider(height: 20),
              if (entries.isEmpty)
                const Center(child: Padding(padding: EdgeInsets.all(16), child: Text('لا توجد قيود لهذا الشهر', style: TextStyle(color: Colors.grey))))
              else
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: entries.map((e) => ListTile(
                      dense: true,
                      leading: Icon(e['kind'] == 'income' ? Icons.add_circle : Icons.remove_circle,
                        color: e['kind'] == 'income' ? Colors.green : Colors.red),
                      title: Text('\$${_toDouble(e['amount']).toStringAsFixed(2)}  ${e['notes'] ?? ''}'),
                      subtitle: Text(e['entry_date'] ?? ''),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete, size: 18, color: Colors.red),
                        onPressed: () async {
                          await ApiService.deleteAnnualEntry(e['id']);
                          if (ctx.mounted) { Navigator.pop(ctx); _load(); }
                        },
                      ),
                    )).toList(),
                  ),
                ),
              const Divider(height: 20),
              Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                OutlinedButton.icon(onPressed: () { Navigator.pop(ctx); _showAddEntryDialog(month, initialKind: 'income'); },
                  icon: const Icon(Icons.add, size: 18), label: const Text('إضافة دخل')),
                OutlinedButton.icon(onPressed: () { Navigator.pop(ctx); _showAddEntryDialog(month, initialKind: 'expense'); },
                  icon: const Icon(Icons.remove, size: 18), label: const Text('إضافة مصروف')),
              ]),
            ]),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
        ),
      )),
    );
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
          ...months.map((m) {
            final manualIncome = _toDouble(m['manual_income']);
            final manualExpense = _toDouble(m['manual_expense']);
            return InkWell(
              onTap: () => _showMonthEntries(m['month']),
              child: Column(children: [
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: Colors.grey[300]!))),
                  child: Row(children: [
                    Expanded(child: Center(child: Text(_arabicMonths[m['month']], style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)))),
                    Expanded(child: Center(child: Text('\$${_toDouble(m['total_income']).toStringAsFixed(2)}', style: const TextStyle(fontSize: 13, color: Colors.green)))),
                    Expanded(child: Center(child: Text('\$${_toDouble(m['total_expenses']).toStringAsFixed(2)}', style: const TextStyle(fontSize: 13, color: Colors.red)))),
                    Expanded(child: Center(child: Text('\$${_toDouble(m['net']).toStringAsFixed(2)}', style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: _toDouble(m['net']) >= 0 ? Colors.green : Colors.red)))),
                  ]),
                ),
                if (manualIncome > 0 || manualExpense > 0)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 0, 8, 4),
                    child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                      if (manualIncome > 0) Text('دخل يدوي: \$${manualIncome.toStringAsFixed(2)}', style: TextStyle(fontSize: 11, color: Colors.green[700])),
                      if (manualIncome > 0 && manualExpense > 0) const SizedBox(width: 12),
                      if (manualExpense > 0) Text('مصروف يدوي: \$${manualExpense.toStringAsFixed(2)}', style: TextStyle(fontSize: 11, color: Colors.red[700])),
                      const SizedBox(width: 8),
                      const Icon(Icons.edit_note, size: 14, color: Color(0xFF0D47A1)),
                    ]),
                  ),
              ]),
            );
          }),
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
