import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../services/api_service.dart';
import '../services/printer_service.dart';
import '../services/sync_service.dart';

double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;
int _toInt(dynamic v) => int.tryParse(v?.toString() ?? '') ?? 0;

class AnnualSubscriptionsView extends StatefulWidget {
  final String zone;
  final String neighborhood;
  const AnnualSubscriptionsView({super.key, required this.zone, required this.neighborhood});

  @override
  State<AnnualSubscriptionsView> createState() => AnnualSubscriptionsViewState();
}

class AnnualSubscriptionsViewState extends State<AnnualSubscriptionsView> {
  List<dynamic> _subscribers = [];
  bool _loading = true;
  String? _error;
  int _year = DateTime.now().year;
  double _exchangeRate = 89500;
  bool _exchangeRateLoaded = false;
  final _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() { super.initState(); load(); }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  List<dynamic> get _filtered {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return _subscribers;
    return _subscribers.where((s) {
      final name = (s['name'] ?? '').toString().toLowerCase();
      final neighborhood = (s['neighborhood'] ?? '').toString().toLowerCase();
      final ampere = (s['ampere'] ?? '').toString().toLowerCase();
      return name.contains(q) || neighborhood.contains(q) || ampere.contains(q);
    }).toList();
  }

  double _yearTotal(dynamic s) {
    final monthly = _toDouble(s['monthly_rate']);
    if (monthly > 0) return monthly * 12;
    return _toDouble(s['yearly_amount']);
  }

  double _yearPaid(dynamic s) => _toDouble(s['year_paid']);

  bool _isPaidThisYear(dynamic s) {
    return _toInt(s['last_payment_year']) == _year && _yearPaid(s) >= _yearTotal(s) - 0.005;
  }

  Future<void> load() async {
    if (!mounted) return;
    setState(() { _loading = true; _error = null; _subscribers = []; });
    try {
      final data = await ApiService.getAnnualSubscribers(
        widget.zone,
        neighborhood: widget.neighborhood.isNotEmpty ? widget.neighborhood : null,
      );
      if (!mounted) return;
      setState(() {
        _subscribers = data;
        _loading = false;
      });
      _loadExchangeRate();
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = e.toString().replaceFirst('Exception: ', ''); });
    }
  }

  Future<void> _loadExchangeRate() async {
    if (_exchangeRateLoaded) return;
    try {
      final rate = await ApiService.getExchangeRate();
      if (mounted) setState(() { _exchangeRate = rate; _exchangeRateLoaded = true; });
    } catch (_) {}
  }

  String _formatLBP(double usd) {
    final lbp = (usd * _exchangeRate).round();
    final s = lbp.toString();
    final buf = StringBuffer();
    int count = 0;
    for (int i = s.length - 1; i >= 0; i--) {
      if (count > 0 && count % 3 == 0) buf.write(',');
      buf.write(s[i]);
      count++;
    }
    return '${buf.toString().split('').reversed.join('')} ل.ل';
  }

  String _formatDate(DateTime dt) => '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';

  String _todayIso() => '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}';

  Future<void> _collect(dynamic sub) async {
    final total = _yearTotal(sub);
    final paid = _yearPaid(sub);
    final remaining = (total - paid).clamp(0, total);
    final amountCtrl = TextEditingController(text: remaining.toStringAsFixed(2));
    final dateCtrl = TextEditingController(text: _todayIso());
    final notesCtrl = TextEditingController();
    bool saving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDialogState) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('تسجيل دفعة سنوية - ${sub['name']}'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('السنة: $_year', style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 4),
            Text('المبلغ السنوي: \$${total.toStringAsFixed(2)}  (${_formatLBP(total)})', style: const TextStyle(fontSize: 13, color: Color(0xFF555555))),
            Text('المدفوع هذا العام: \$${paid.toStringAsFixed(2)}', style: const TextStyle(fontSize: 13, color: Colors.green)),
            Text('المتبقي: \$${remaining.toStringAsFixed(2)}', style: const TextStyle(fontSize: 13, color: Colors.red)),
            const Divider(height: 20),
            TextField(controller: amountCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'المبلغ المدفوع', prefixIcon: Icon(Icons.payments), border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: dateCtrl, decoration: const InputDecoration(labelText: 'تاريخ الدفع (YYYY-MM-DD)', border: OutlineInputBorder())),
            const SizedBox(height: 10),
            TextField(controller: notesCtrl, decoration: const InputDecoration(labelText: 'ملاحظات', border: OutlineInputBorder())),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
              onPressed: saving ? null : () async {
                final amount = double.tryParse(amountCtrl.text.trim());
                if (amount == null || amount <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أدخل مبلغاً صحيحاً'), backgroundColor: Colors.red));
                  return;
                }
                setDialogState(() => saving = true);
                try {
                  final res = await SyncService.instance.submitAnnualPayment(sub['id'] as int, {
                    'amount_paid': amount,
                    'payment_date': dateCtrl.text.trim(),
                    'year': _year,
                    'notes': notesCtrl.text.trim(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (res == null) {
                    // Queued offline: record locally so the collector keeps moving.
                    await load();
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                      content: Text('تم تسجيل الدفعة محلياً - سيتم إرسالها عند توفر الاتصال'),
                      backgroundColor: Colors.orange,
                    ));
                    return;
                  }
                  await load();
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تسجيل الدفعة بنجاح'), backgroundColor: Colors.green));
                  _printOrShare(sub);
                } catch (e) {
                  if (ctx.mounted) setDialogState(() => saving = false);
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
                }
              },
              icon: saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.check, size: 18),
              label: const Text('تسجيل الدفعة'),
            ),
          ],
        ),
      )),
    );
  }

  Future<void> _showHistory(dynamic sub) async {
    List<dynamic>? history;
    try {
      history = await ApiService.getAnnualSubscriberHistory(sub['id']);
    } catch (_) {}
    if (!mounted || history == null) return;
    final hist = history;
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('سجل الدفعات - ${sub['name']}'),
          content: SizedBox(
            width: double.maxFinite,
            child: hist.isEmpty
                ? const Text('لا توجد دفعات مسجلة')
                : ListView(shrinkWrap: true, children: hist.map((p) => ListTile(
                    dense: true,
                    title: Text('السنة ${p['year']} - \$${_toDouble(p['amount_paid']).toStringAsFixed(2)}'),
                    subtitle: Text('${p['payment_date'] ?? ''}${p['notes'] != null ? ' | ${p['notes']}' : ''}'),
                    trailing: p['collector_id'] != null ? const Text('👤', style: TextStyle(fontSize: 11)) : null,
                  )).toList()),
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق'))],
        ),
      ),
    );
  }

  Future<void> _printOrShare(dynamic sub) async {
    if (!mounted) return;
    final paid = await _totalYearPaid(sub);
    if (!mounted) return;
    final remaining = (_yearTotal(sub) - paid).clamp(0, _yearTotal(sub)).toDouble();
    final meter = (sub['meter_number'] ?? '').toString().isNotEmpty
        ? (sub['meter_number'] ?? '').toString()
        : '${sub['id']}';
    final action = await showDialog<String>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: SimpleDialog(
          title: Text('سند الاشتراك السنوي - ${sub['name']}'),
          children: [
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'print'), child: const Row(children: [Icon(Icons.print), SizedBox(width: 12), Text('طباعة عبر البلوتوث')])),
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx, 'share'), child: const Row(children: [Icon(Icons.share), SizedBox(width: 12), Text('مشاركة PDF')])),
            SimpleDialogOption(onPressed: () => Navigator.pop(ctx), child: const Row(children: [Icon(Icons.close), SizedBox(width: 12), Text('إلغاء')])),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'print') {
      try {
        await PrinterService.instance.printAnnualReceipt(
          zone: widget.zone,
          subscriberName: (sub['name'] ?? '').toString(),
          meterNumber: meter,
          ampere: (sub['ampere'] ?? '').toString(),
          neighborhood: (sub['neighborhood'] ?? '').toString(),
          startDate: (sub['start_date'] ?? '').toString(),
          monthlyRate: _toDouble(sub['monthly_rate']),
          yearlyAmount: _yearTotal(sub),
          paid: paid,
          remaining: remaining,
          year: _year,
          exchangeRate: _exchangeRate,
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إرسال السند إلى الطابعة'), backgroundColor: Colors.green));
        }
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
      }
    } else if (action == 'share') {
      try {
        final bytes = await _buildAnnualPdf(sub, paid: paid, remaining: remaining);
        await Printing.sharePdf(bytes: bytes, filename: 'annual_receipt_${sub['id']}.pdf');
      } catch (e) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تعذر إنشاء أو مشاركة ملف PDF: ${e.toString().replaceFirst('Exception: ', '')}'), backgroundColor: Colors.red));
      }
    }
  }

  Future<double> _totalYearPaid(dynamic sub) async {
    try {
      final history = await ApiService.getAnnualSubscriberHistory(sub['id']);
      final total = history.fold<double>(0, (sum, p) => sum + (_toInt(p['year']) == _year ? _toDouble(p['amount_paid']) : 0));
      return total;
    } catch (_) {
      return _yearPaid(sub);
    }
  }

  pw.Font? _pdfFont;
  pw.Font? _pdfBoldFont;

  Future<void> _ensurePdfFonts() async {
    if (_pdfFont != null && _pdfBoldFont != null) return;
    _pdfFont = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Regular.ttf'));
    _pdfBoldFont = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Bold.ttf'));
  }

  pw.Widget _labelValue(String label, String value, {required pw.Font font, required pw.Font boldFont}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(':$label', style: pw.TextStyle(font: font)),
          pw.Text(value, style: pw.TextStyle(font: boldFont)),
        ],
      ),
    );
  }

  pw.Widget _amountRow(String label, double usd, {required pw.Font font, required pw.Font boldFont}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(':$label', style: pw.TextStyle(font: font)),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text('\$${usd.toStringAsFixed(2)}', style: pw.TextStyle(font: boldFont, fontSize: 14)),
              pw.Text(_formatLBP(usd), style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey700)),
            ],
          ),
        ],
      ),
    );
  }

  Future<Uint8List> _buildAnnualPdf(dynamic sub, {required double paid, required double remaining}) async {
    await _ensurePdfFonts();
    final font = _pdfFont!;
    final boldFont = _pdfBoldFont!;
    final meter = (sub['meter_number'] ?? '').toString().isNotEmpty ? (sub['meter_number'] ?? '').toString() : '${sub['id']}';
    final total = _yearTotal(sub);
    final monthly = _toDouble(sub['monthly_rate']);

    final pdf = pw.Document();
    pdf.addPage(pw.Page(
      pageFormat: PdfPageFormat(80 * PdfPageFormat.mm, 300 * PdfPageFormat.mm, marginAll: 6 * PdfPageFormat.mm),
      build: (ctx) => pw.Directionality(
        textDirection: pw.TextDirection.rtl,
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.SizedBox(height: 4),
            pw.Divider(),
            pw.Center(child: pw.Text('اشتراك سنوي', style: pw.TextStyle(font: boldFont, fontSize: 16))),
            _labelValue('السنة', '$_year', font: font, boldFont: boldFont),
            _labelValue('تاريخ الدفع', _formatDate(DateTime.now()), font: font, boldFont: boldFont),
            pw.Divider(),
            _labelValue('اسم المشترك', (sub['name'] ?? '').toString(), font: font, boldFont: boldFont),
            _labelValue('رقم العداد', meter, font: font, boldFont: boldFont),
            _labelValue('الامبيراج', (sub['ampere'] ?? '').toString(), font: font, boldFont: boldFont),
            if ((sub['neighborhood'] ?? '').toString().isNotEmpty) _labelValue('الحي', (sub['neighborhood'] ?? '').toString(), font: font, boldFont: boldFont),
            if ((sub['start_date'] ?? '').toString().isNotEmpty) _labelValue('بداية الاشتراك', (sub['start_date'] ?? '').toString(), font: font, boldFont: boldFont),
            pw.Divider(),
            if (monthly > 0) _amountRow('الرسم الشهري', monthly, font: font, boldFont: boldFont),
            _amountRow('المبلغ السنوي', total, font: font, boldFont: boldFont),
            _amountRow('المدفوع', paid, font: font, boldFont: boldFont),
            _amountRow('المتبقي', remaining, font: font, boldFont: boldFont),
            pw.Divider(),
            pw.SizedBox(height: 4),
            pw.Text(
              'عذرا من كل مشترك لا يبادر في تسديد الاشتراك السنوي في الوقت المحدد سيتم قطع الاشتراك دون سابق انذار',
              style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey700),
              textAlign: pw.TextAlign.center,
            ),
            pw.SizedBox(height: 4),
            pw.Center(child: pw.Text('Powered By LM Tech', style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey500))),
            pw.Center(child: pw.Text('Thank you!', style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey500))),
          ],
        ),
      ),
    ));
    return pdf.save();
  }

  Widget _summaryRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(label, style: const TextStyle(fontSize: 14)),
        Text(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
      ]),
    );
  }

  Widget _badge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: color.withOpacity(0.15), borderRadius: BorderRadius.circular(12)),
      child: Text(text, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: color)),
    );
  }

  Widget _buildSummary() {
    double paidTotal = 0;
    double unpaidTotal = 0;
    for (final s in _subscribers) {
      final paid = _yearPaid(s);
      paidTotal += paid;
      unpaidTotal += (_yearTotal(s) - paid).clamp(0, _yearTotal(s));
    }
    return Card(
      color: const Color(0xFF0D47A1).withOpacity(0.05),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('الاشتراكات السنوية', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const Divider(),
          _summaryRow('عدد المشتركين:', _subscribers.length.toString()),
          _summaryRow('المدفوع ($_year):', '\$${paidTotal.toStringAsFixed(2)}  (${_formatLBP(paidTotal)})'),
          _summaryRow('غير المدفوع:', '\$${unpaidTotal.toStringAsFixed(2)}  (${_formatLBP(unpaidTotal)})'),
        ]),
      ),
    );
  }

  Widget _buildSubscriberCard(dynamic sub) {
    final total = _yearTotal(sub);
    final paid = _yearPaid(sub);
    final remaining = (total - paid).clamp(0, total).toDouble();
    final neighborhood = (sub['neighborhood'] ?? '').toString();
    final ampere = (sub['ampere'] ?? '').toString();
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(sub['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
            _isPaidThisYear(sub)
                ? _badge('مدفوع $_year', Colors.green)
                : (paid > 0 ? _badge('جزئي', Colors.orange) : _badge('غير مدفوع', Colors.red)),
          ]),
          const SizedBox(height: 2),
          Text('${ampere.isNotEmpty ? 'أمبير: $ampere  ' : ''}${neighborhood.isNotEmpty ? 'حي: $neighborhood' : ''}', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
          const Divider(height: 12),
          Row(children: [
            Expanded(child: _amountCol('المبلغ السنوي', total, Colors.black)),
            Expanded(child: _amountCol('المدفوع', paid, Colors.green)),
            Expanded(child: _amountCol('المتبقي', remaining, remaining > 0 ? Colors.red : Colors.grey)),
          ]),
          const SizedBox(height: 8),
          _buildCounterRow(sub),
          const SizedBox(height: 8),
          Row(children: [
            Expanded(
              child: SizedBox(
                height: 44,
                child: ElevatedButton.icon(
                  onPressed: () => _collect(sub),
                  icon: const Icon(Icons.monetization_on, size: 18),
                  label: Text(remaining > 0 ? 'تسجيل دفعة' : 'سند السنوي'),
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
                ),
              ),
            ),
            const SizedBox(width: 8),
            SizedBox(height: 44, child: IconButton.outlined(icon: const Icon(Icons.print), tooltip: 'طباعة / مشاركة السند', onPressed: () => _printOrShare(sub))),
            const SizedBox(width: 8),
            SizedBox(height: 44, child: IconButton.outlined(icon: const Icon(Icons.history), tooltip: 'سجل الدفعات', onPressed: () => _showHistory(sub))),
          ]),
        ]),
      ),
    );
  }

  Widget _buildCounterRow(dynamic sub) {
    final canRead = sub['canRead'] == true;
    final nextAt = (sub['nextReadAt'] ?? '').toString();
    final last = sub['lastCounter'];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: (canRead ? Colors.green : Colors.orange).withOpacity(0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: (canRead ? Colors.green : Colors.orange).withOpacity(0.4)),
      ),
      child: Row(children: [
        Icon(canRead ? Icons.speed : Icons.schedule, size: 18, color: canRead ? Colors.green : Colors.orange),
        const SizedBox(width: 6),
        Expanded(child: Text(
          canRead
              ? (last != null ? 'العدّاد: $last — متاح لتسجيل قراءة جديدة' : 'متاح لتسجيل قراءة العدّاد')
              : 'العدّاد: ${last != null ? "$last" : "--"} — تُتاح القراءة بعد $nextAt',
          style: TextStyle(fontSize: 12, color: canRead ? Colors.green.shade800 : Colors.orange.shade900),
        )),
        const SizedBox(width: 6),
        ElevatedButton.icon(
          onPressed: canRead ? () => _showReadingDialog(sub) : null,
          icon: const Icon(Icons.edit_note, size: 16),
          label: const Text('قراءة'),
          style: ElevatedButton.styleFrom(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            textStyle: const TextStyle(fontSize: 12),
            backgroundColor: canRead ? Colors.green : Colors.grey[300],
            foregroundColor: canRead ? Colors.white : Colors.grey[600],
          ),
        ),
      ]),
    );
  }

  void _showReadingDialog(dynamic sub) {
    final ctrl = TextEditingController();
    final last = sub['lastCounter'];
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('قراءة العدّاد'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('${sub['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
              if (last != null) Text('القراءة السابقة: $last', style: const TextStyle(fontSize: 12, color: Colors.grey)),
              const SizedBox(height: 12),
              TextField(
                controller: ctrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'القراءة الجديدة', border: OutlineInputBorder()),
              ),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton(
                onPressed: () async {
                  final v = double.tryParse(ctrl.text.trim());
                  if (v == null || v < 0) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أدخل رقماً صحيحاً'), backgroundColor: Colors.red));
                    return;
                  }
                  try {
                    final res = await SyncService.instance.submitAnnualRead(sub['id'] as int, {'counter': v});
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    load();
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(res == null ? 'تم حفظ القراءة محلياً - $v (بانتظار الإرسال)' : 'تم حفظ القراءة: $v'),
                      backgroundColor: res == null ? Colors.orange : Colors.green,
                    ));
                  } catch (e) {
                    if (!ctx.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
                  }
                },
                child: const Text('حفظ'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _amountCol(String label, double amount, Color color) {
    return Column(children: [
      Text(label, style: TextStyle(fontSize: 10, color: Colors.grey[600])),
      Text('\$${amount.toStringAsFixed(0)}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
    ]);
  }

  Widget _buildSearchBar() {
    return TextField(
      controller: _searchController,
      onChanged: (v) => setState(() => _searchQuery = v),
      decoration: InputDecoration(
        hintText: 'ابحث بالاسم أو الحي أو الأمبير...',
        prefixIcon: const Icon(Icons.search),
        suffixIcon: _searchQuery.isNotEmpty
            ? IconButton(
                icon: const Icon(Icons.clear),
                onPressed: () {
                  _searchController.clear();
                  setState(() => _searchQuery = '');
                },
              )
            : null,
        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
        filled: true,
        fillColor: Colors.grey[100],
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(vertical: 10),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator());
    if (_error != null) {
      return Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        const Icon(Icons.error_outline, size: 48, color: Colors.red),
        const SizedBox(height: 16),
        Text('خطأ: $_error', textAlign: TextAlign.center),
        const SizedBox(height: 16),
        ElevatedButton(onPressed: load, child: const Text('إعادة محاولة')),
      ]));
    }
    return RefreshIndicator(
      onRefresh: load,
      child: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(12, 12, 12, 4), child: _buildSummary()),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: _buildSearchBar()),
        Expanded(
          child: _filtered.isEmpty
              ? Center(
                  child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                    const Icon(Icons.event_repeat, size: 64, color: Colors.grey),
                    const SizedBox(height: 16),
                    Text(_subscribers.isEmpty ? 'لا توجد اشتراكات سنوية في حيّك' : 'لا توجد نتائج مطابقة للبحث', style: const TextStyle(color: Colors.grey)),
                    const SizedBox(height: 8),
                    if (_subscribers.isEmpty)
                      const Text('تظهر الاشتراكات السنوية المضافة من الإدارة', style: TextStyle(fontSize: 12, color: Colors.grey)),
                  ]),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                  itemCount: _filtered.length,
                  itemBuilder: (ctx, i) => _buildSubscriberCard(_filtered[i]),
                ),
        ),
      ]),
    );
  }
}