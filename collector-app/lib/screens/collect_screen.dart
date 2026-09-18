import 'dart:math';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/subscriber.dart';
import '../services/api_service.dart';
import '../services/printer_service.dart';
import 'settings_screen.dart';

String _formatLBP(double usdAmount, double exchangeRate) {
  final lbp = (usdAmount * exchangeRate).round();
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

class CollectScreen extends StatefulWidget {
  final Subscriber subscriber;
  final int month;
  final int year;
  const CollectScreen({
    super.key,
    required this.subscriber,
    required this.month,
    required this.year,
  });

  @override
  State<CollectScreen> createState() => _CollectScreenState();
}

class _CollectScreenState extends State<CollectScreen> {
  final _paidController = TextEditingController();
  double _remaining = 0;
  double _total = 0;
  bool _saving = false;
  bool _paid = false;
  String? _paymentError;
  bool _isPrinting = false;
  bool _printed = false;
  String? _printedAt;
  bool _loadingInvoice = true;
  double _exchangeRate = 89500;
  bool _invoiceExists = false;
  Map<String, dynamic>? _invoice;

  @override
  void initState() {
    super.initState();
    _fetchInvoice();
    _fetchExchangeRate();
  }

  Future<void> _fetchExchangeRate() async {
    try {
      final rate = await ApiService.getExchangeRate();
      if (mounted) setState(() => _exchangeRate = rate);
    } catch (_) {}
  }

  Future<void> _fetchInvoice() async {
    try {
      final result = await ApiService.getInvoiceForSubscriber(
        widget.subscriber.id, widget.month, widget.year,
      );
      if (!mounted) return;
      if (result['exists'] == true) {
        _invoice = result['invoice'] as Map<String, dynamic>;
        setState(() {
          _invoiceExists = true;
          _total = (_invoice!['total'] as num).toDouble();
          _remaining = _total - ((_invoice!['paid'] as num?)?.toDouble() ?? 0);
          _printed = (_invoice!['printed'] as num?)?.toInt() == 1;
          _printedAt = _invoice!['printed_at'] as String?;
          _loadingInvoice = false;
        });
      } else {
        setState(() {
          _invoiceExists = false;
          _loadingInvoice = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingInvoice = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e.toString().replaceFirst('Exception: ', '')),
        backgroundColor: Colors.red,
      ));
    }
  }

  void _calculate() {
    final paid = double.tryParse(_paidController.text) ?? 0;
    final existingPaid = (_invoice?['paid'] as num?)?.toDouble() ?? 0;
    final realRemaining = (_total - existingPaid - paid);
    setState(() {
      _remaining = realRemaining.clamp(0, _total);
      if (paid > (_total - existingPaid)) {
        _paymentError = 'المبلغ المدفوع أكبر من المبلغ المستحق';
      } else {
        _paymentError = null;
      }
    });
  }

  Future<void> _confirm() async {
    final amount = double.tryParse(_paidController.text);
    final existingPaid = (_invoice?['paid'] as num?)?.toDouble() ?? 0;
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى إدخال مبلغ صحيح'), backgroundColor: Colors.red));
      return;
    }
    if (amount > (_total - existingPaid)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('المبلغ المدفوع لا يمكن أن يكون أكبر من المبلغ المستحق'), backgroundColor: Colors.red));
      return;
    }
    setState(() => _saving = true);
    try {
      final updated = await ApiService.recordPayment(_invoice!['id'], widget.subscriber.id, amount);
      if (!mounted) return;
      _invoice = updated;
      setState(() {
        _paid = true;
        _remaining = max(0, (_invoice!['total'] as num).toDouble() - (_invoice!['paid'] as num).toDouble());
      });
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تسجيل الدفع بنجاح'), backgroundColor: Colors.green));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _zoneTitle() {
    final zone = _invoice?['zone'] as String? ?? widget.subscriber.zone ?? '';
    return 'مولدات $zone';
  }

  String _formatDate(DateTime dt) {
    return '${dt.day.toString().padLeft(2, '0')}/${dt.month.toString().padLeft(2, '0')}/${dt.year}';
  }

  String _invoiceNumber() {
    final invNo = _invoice?['invoice_number'];
    if (invNo != null) return invNo.toString();
    return _invoice?['id'].toString() ?? '';
  }

  String _kwhRateStr() {
    final rate = (_invoice?['kwh_rate'] ?? 0).toDouble();
    if (rate <= 0) return '';
    return '\$${rate.toStringAsFixed(2)}';
  }

  String _monthlyRateStr() {
    final rate = (_invoice?['monthly_rate'] ?? 0).toDouble();
    if (rate <= 0) return '';
    return '\$${rate.toStringAsFixed(2)}';
  }

  double _amountDue() => (_invoice?['amount_due'] as num?)?.toDouble() ?? _total;
  double _discount() => (_invoice?['discount'] as num?)?.toDouble() ?? 0;
  double _previousDebt() => (_invoice?['previous_debt'] as num?)?.toDouble() ?? 0;
  double _finalTotal() => _amountDue() - _discount() + _previousDebt();

  String _lbp(double usd) => _formatLBP(usd, _exchangeRate);

  Iterable<String> _totalLinesText() sync* {
    final ft = _finalTotal();
    yield '${_lbp(ft)} (المجموع)';
    yield '\t\$${ft.toStringAsFixed(2)}';
    yield '---';
    yield 'المجموع المستحق: \$${_amountDue().toStringAsFixed(2)}';
    final disc = _discount();
    if (disc > 0) yield 'الخصم: -\$${disc.toStringAsFixed(2)}';
    final prev = _previousDebt();
    if (prev > 0) yield 'دين سابق: \$${prev.toStringAsFixed(2)}';
    final rem = _remaining;
    if (rem > 0) yield 'المتبقي (دين جديد): \$${rem.toStringAsFixed(2)}';
    yield 'الإجمالي النهائي: \$${ft.toStringAsFixed(2)}';
  }

  List<pw.Widget> _totalLinesPdf() {
    final lines = <pw.Widget>[];
    final ft = _finalTotal();
    lines.add(pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(_lbp(ft), style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.Text(':المجموع'),
        ],
      ),
    ));
    lines.add(pw.Padding(
      padding: const pw.EdgeInsets.only(bottom: 4),
      child: pw.Text('\$${ft.toStringAsFixed(2)}', textAlign: pw.TextAlign.left, style: pw.TextStyle(fontSize: 9)),
    ));
    void add(String label, String value, {bool bold = false}) {
      lines.add(pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(value, style: pw.TextStyle(fontWeight: bold ? pw.FontWeight.bold : pw.FontWeight.normal)),
            pw.Text(':$label'),
          ],
        ),
      ));
    }
    add('المجموع المستحق', '\$${_amountDue().toStringAsFixed(2)}');
    final disc = _discount();
    if (disc > 0) add('الخصم', '-\$${disc.toStringAsFixed(2)}');
    final prev = _previousDebt();
    if (prev > 0) add('دين سابق', '\$${prev.toStringAsFixed(2)}');
    final rem = _remaining;
    if (rem > 0) add('المتبقي (دين جديد)', '\$${rem.toStringAsFixed(2)}');
    add('الإجمالي النهائي', '\$${_finalTotal().toStringAsFixed(2)}', bold: true);
    return lines;
  }

  String get _waText {
    final zone = _invoice?['zone'] as String? ?? widget.subscriber.zone ?? '';
    final now = DateTime.now();
    final date = _formatDate(now);
    final name = widget.subscriber.name;
    final subId = widget.subscriber.meterNumber.isNotEmpty ? widget.subscriber.meterNumber : widget.subscriber.id.toString();
    final ampere = widget.subscriber.ampere;
    final kwhRate = _kwhRateStr();
    final monthlyRate = _monthlyRateStr();
    final newReading = (_invoice?['new_reading'] ?? 0).toStringAsFixed(0);
    final oldReading = (_invoice?['old_reading'] ?? 0).toStringAsFixed(0);
    final consumption = (_invoice?['consumption'] ?? 0).toStringAsFixed(0);
    final invMonth = (_invoice?['month'] as num?)?.toInt() ?? now.month;
    const monthNames = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];
    final monthName = invMonth >= 1 && invMonth <= 12 ? monthNames[invMonth] : '';

    final buf = StringBuffer();
    buf.writeln('=' * 28);
    buf.writeln('الشهر: $monthName');
    buf.writeln('تاريخ الدفع: $date');
    buf.writeln('-' * 28);
    buf.writeln('اسم المشترك: $name');
    buf.writeln('رقم العداد: $subId');
    buf.writeln('الامبيراج: $ampere');
    buf.writeln('-' * 28);
    if (kwhRate.isNotEmpty) buf.writeln('سعر الكيلو: ${_lbp((_invoice?['kwh_rate'] ?? 0).toDouble())}');
    if (monthlyRate.isNotEmpty) buf.writeln('رسم الاشتراك: ${_lbp((_invoice?['monthly_rate'] ?? 0).toDouble())}');
    if (kwhRate.isNotEmpty || monthlyRate.isNotEmpty) buf.writeln('-' * 28);
    buf.writeln('العداد الحالي: $newReading');
    buf.writeln('العداد السابق: $oldReading');
    buf.writeln('الكيلوات المستهلكة: $consumption');
    buf.writeln('=' * 28);
    for (final line in _totalLinesText()) {
      buf.writeln(line);
    }
    buf.writeln('=' * 28);
    buf.writeln('هاتف الصيانة: 76/864270');
    buf.writeln('هاتف الجباية: 70/688789');
    buf.writeln('الرجاء دفع الفاتورة قبل العاشر من كل شهر. عذرا من كل مشترك لا يبادر في تسديد الفاتورة في الوقت المحدد سيتم قطع الاشتراك دون سابق انذار');
    buf.writeln('Powered By LM Tech');
    buf.write('Thank you!');
    return buf.toString();
  }

  Future<void> _shareWhatsApp() async {
    final uri = Uri.parse('https://wa.me/?text=${Uri.encodeComponent(_waText)}');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    } else {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لا يمكن فتح واتساب'), backgroundColor: Colors.red));
    }
  }

  Future<bool> _generatePdf() async {
    try {
      final now = DateTime.now();
      final date = _formatDate(now);
      final name = widget.subscriber.name;
      final subId = widget.subscriber.meterNumber.isNotEmpty ? widget.subscriber.meterNumber : widget.subscriber.id.toString();
      final ampere = widget.subscriber.ampere;
      final kwhRate = _kwhRateStr();
      final monthlyRate = _monthlyRateStr();
      final newReading = (_invoice?['new_reading'] ?? 0).toStringAsFixed(0);
      final oldReading = (_invoice?['old_reading'] ?? 0).toStringAsFixed(0);
      final consumption = (_invoice?['consumption'] ?? 0).toStringAsFixed(0);
      final invMonth = (_invoice?['month'] as num?)?.toInt() ?? now.month;
      const monthNames = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];
      final monthName = invMonth >= 1 && invMonth <= 12 ? monthNames[invMonth] : '';

      final pdf = pw.Document();
      pdf.addPage(pw.Page(
        pageFormat: PdfPageFormat(80 * PdfPageFormat.mm, 300 * PdfPageFormat.mm, marginAll: 6 * PdfPageFormat.mm),
        build: (ctx) => pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.SizedBox(height: 4),
            pw.Divider(),
            _labelValue('الشهر', monthName),
            _labelValue('تاريخ الدفع', date),
            pw.Divider(),
            _labelValue('اسم المشترك', name),
            _labelValue('رقم العداد', subId),
            _labelValue('الامبيراج', ampere),
            pw.Divider(),
            if (kwhRate.isNotEmpty) _labelValue('سعر الكيلو', '${_lbp((_invoice?['kwh_rate'] ?? 0).toDouble())}'),
            if (monthlyRate.isNotEmpty) _labelValue('رسم الاشتراك', '${_lbp((_invoice?['monthly_rate'] ?? 0).toDouble())}'),
            if (kwhRate.isNotEmpty || monthlyRate.isNotEmpty) pw.Divider(),
            _labelValue('العداد الحالي', newReading),
            _labelValue('العداد السابق', oldReading),
            _labelValue('الكيلوات المستهلكة', consumption),
            pw.Divider(),
            ..._totalLinesPdf(),
            pw.Divider(),
            pw.SizedBox(height: 4),
            _infoLine('هاتف الصيانة: 76/864270'),
            _infoLine('هاتف الجباية: 70/688789'),
            pw.SizedBox(height: 4),
            pw.Text(
              'الرجاء دفع الفاتورة قبل العاشر من كل شهر. عذرا من كل مشترك لا يبادر في تسديد الفاتورة في الوقت المحدد سيتم قطع الاشتراك دون سابق انذار',
              style: pw.TextStyle(fontSize: 8, color: PdfColors.grey700),
              textAlign: pw.TextAlign.center,
            ),
            pw.SizedBox(height: 4),
            pw.Center(child: pw.Text('Powered By LM Tech', style: pw.TextStyle(fontSize: 8, color: PdfColors.grey500))),
            pw.Center(child: pw.Text('Thank you!', style: pw.TextStyle(fontSize: 8, color: PdfColors.grey500))),
          ],
        ),
      ));
      await Printing.layoutPdf(onLayout: (format) => pdf.save());
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _printReceipt() async {
    if (_printed) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('طباعة مسبقة'),
            content: Text('تم طباعة هذه الفاتورة مسبقاً في ${_printedAt ?? 'تاريخ غير معروف'}. هل تريد إعادة الطباعة؟'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
              ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('إعادة الطباعة')),
            ],
          ),
        ),
      );
      if (confirmed != true) return;
    }

    final printer = PrinterService.instance;
    await printer.checkConnected();

    if (printer.isConnected) {
      setState(() => _isPrinting = true);
      try {
        final ok = await printer.printReceipt(_invoice!, widget.subscriber, exchangeRate: _exchangeRate);
        if (!ok && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('فشلت الطباعة عبر البلوتوث'), backgroundColor: Colors.red),
          );
          return;
        }
      } on Exception catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red),
          );
        }
        return;
      } finally {
        if (mounted) setState(() => _isPrinting = false);
      }
    } else {
      final goToSettings = await showDialog<bool>(
        context: context,
        builder: (ctx) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('الطابعة غير متصلة'),
            content: const Text('الطابعة غير متصلة، يرجى الاتصال من صفحة الإعدادات أولاً'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('طباعة PDF')),
              ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('الذهاب للإعدادات')),
            ],
          ),
        ),
      );
      if (goToSettings == true) {
        if (!mounted) return;
        await Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen()));
        return;
      }
      final ok = await _generatePdf();
      if (!ok || !mounted) return;
    }

    if (!_printed) {
      setState(() {
        _printed = true;
        _printedAt = DateTime.now().toIso8601String();
      });
      ApiService.markPrinted(_invoice!['id']);
    }
  }

  pw.Widget _labelValue(String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(value, style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
          pw.Text(':$label'),
        ],
      ),
    );
  }

  pw.Widget _infoLine(String text) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1),
      child: pw.Text(text, style: pw.TextStyle(fontSize: 9), textAlign: pw.TextAlign.center),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('تحصيل الدفع'),
          actions: [
            IconButton(
              icon: const Icon(Icons.settings),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
            ),
          ],
        ),
        body: _loadingInvoice
          ? const Center(child: CircularProgressIndicator())
          : !_invoiceExists
            ? Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.receipt_long, size: 64, color: Colors.grey),
                      const SizedBox(height: 16),
                      const Text(
                        'لم يتم إنشاء فاتورة لهذا المشترك بعد',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        'يرجى الانتظار حتى تقوم الإدارة بتوليد الفواتير',
                        style: TextStyle(fontSize: 14, color: Colors.grey),
                        textAlign: TextAlign.center,
                      ),
                      const SizedBox(height: 24),
                      ElevatedButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('العودة'),
                      ),
                    ],
                  ),
                ),
              )
            : RefreshIndicator(
                onRefresh: _fetchInvoice,
                child: SingleChildScrollView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Card(
                        color: const Color(0xFFE3F2FD),
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(widget.subscriber.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                              const SizedBox(height: 8),
                              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                                const Text('رقم الفاتورة:', style: TextStyle(fontSize: 14)),
                                Text('#${_invoiceNumber()}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                              ]),
                              if (_discount() > 0) ...[
                                const SizedBox(height: 4),
                                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                                  const Text('المبلغ الأصلي:', style: TextStyle(fontSize: 14)),
                                  Text('\$${(_total + _discount()).toStringAsFixed(2)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                                ]),
                                const SizedBox(height: 4),
                                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                                  const Text('الخصم:', style: TextStyle(fontSize: 14, color: Colors.red)),
                                  Text('-\$${_discount().toStringAsFixed(2)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.red)),
                                ]),
                                const SizedBox(height: 4),
                                const Divider(height: 1),
                                const SizedBox(height: 4),
                              ],
                              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                                const Text('المبلغ المستحق:', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                                  Text(_lbp(_total), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF0D47A1))),
                                  Text('\$${_total.toStringAsFixed(2)}', style: TextStyle(fontSize: 12, color: Colors.grey[700])),
                                ]),
                              ]),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: _paidController,
                        decoration: const InputDecoration(labelText: 'المبلغ المدفوع', prefixIcon: Icon(Icons.monetization_on), border: OutlineInputBorder()),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        onChanged: (_) => _calculate(),
                        textDirection: TextDirection.rtl,
                      ),
                      if (_paymentError != null) Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(_paymentError!, style: const TextStyle(color: Colors.red, fontSize: 13)),
                      ),
                      const SizedBox(height: 12),
                      Card(
                        color: _remaining > 0 ? Colors.red[50] : Colors.green[50],
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Row(
                            children: [
                              Icon(_remaining > 0 ? Icons.warning : Icons.check_circle, color: _remaining > 0 ? Colors.red : Colors.green),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _remaining > 0
                                    ? Text('سيُسجَّل مبلغ \$${_remaining.toStringAsFixed(2)} كدين على المشترك', style: const TextStyle(color: Colors.red))
                                    : const Text('الفاتورة مدفوعة بالكامل ✅', style: TextStyle(color: Colors.green)),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      if (!_paid) ...[
                        SizedBox(
                          width: double.infinity, height: 48,
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
                            onPressed: (_saving || _paymentError != null) ? null : _confirm,
                            child: _saving ? const CircularProgressIndicator(color: Colors.white) : const Text('تأكيد التحصيل', style: TextStyle(fontSize: 16)),
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      SizedBox(
                        width: double.infinity, height: 48,
                        child: _printed && !_isPrinting
                            ? OutlinedButton.icon(
                                onPressed: _printReceipt,
                                icon: const Icon(Icons.check_circle, color: Colors.grey),
                                label: const Text('تمت الطباعة', style: TextStyle(fontSize: 16, color: Colors.grey)),
                                style: OutlinedButton.styleFrom(backgroundColor: Colors.grey[100], side: const BorderSide(color: Colors.grey)),
                              )
                            : OutlinedButton.icon(
                                onPressed: _isPrinting ? null : _printReceipt,
                                icon: _isPrinting
                                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                                    : const Icon(Icons.print),
                                label: Text(_isPrinting ? 'جاري الطباعة...' : 'طباعة الفاتورة', style: const TextStyle(fontSize: 16)),
                              ),
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity, height: 48,
                        child: OutlinedButton.icon(
                          onPressed: _shareWhatsApp,
                          icon: const Icon(Icons.share),
                          label: const Text('مشاركة عبر واتساب', style: TextStyle(fontSize: 16)),
                        ),
                      ),
                      if (_paid)
                        Padding(
                          padding: const EdgeInsets.only(top: 16),
                          child: Center(
                            child: Column(
                              children: [
                                const Icon(Icons.check_circle, color: Colors.green, size: 64),
                                const SizedBox(height: 8),
                                const Text('تم الدفع بنجاح', style: TextStyle(fontSize: 20, color: Colors.green)),
                                const SizedBox(height: 16),
                                ElevatedButton(onPressed: () => Navigator.popUntil(context, (route) => route.isFirst), child: const Text('العودة للرئيسية')),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}
