import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../models/subscriber.dart';
import '../services/api_service.dart';
import '../services/auth_service.dart';

class CollectScreen extends StatefulWidget {
  final Map<String, dynamic> invoice;
  final Subscriber subscriber;
  const CollectScreen({super.key, required this.invoice, required this.subscriber});

  @override
  State<CollectScreen> createState() => _CollectScreenState();
}

class _CollectScreenState extends State<CollectScreen> {
  final _paidController = TextEditingController();
  double _remaining = 0;
  bool _saving = false;
  bool _paid = false;

  @override
  void initState() {
    super.initState();
    _remaining = (widget.invoice['total'] as num).toDouble();
  }

  void _calculate() {
    final total = (widget.invoice['total'] as num).toDouble();
    final paid = double.tryParse(_paidController.text) ?? 0;
    setState(() => _remaining = (total - paid).clamp(0, total));
  }

  Future<void> _confirm() async {
    final amount = double.tryParse(_paidController.text);
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى إدخال مبلغ صحيح'), backgroundColor: Colors.red));
      return;
    }
    setState(() => _saving = true);
    try {
      await ApiService.recordPayment(widget.invoice['id'], widget.subscriber.id, amount);
      if (!mounted) return;
      setState(() => _paid = true);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تسجيل الدفع بنجاح'), backgroundColor: Colors.green));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _printReceipt() async {
    final total = (widget.invoice['total'] as num).toDouble();
    final paid = double.tryParse(_paidController.text) ?? 0;
    final remaining = (total - paid).clamp(0, total);
    final collectorName = await AuthService.getUserName() ?? '';
    final now = DateTime.now();
    final dateStr = '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';

    final pdf = pw.Document();
    pdf.addPage(pw.Page(
      pageFormat: PdfPageFormat(80 * PdfPageFormat.mm, 200 * PdfPageFormat.mm, marginAll: 8 * PdfPageFormat.mm),
      build: (ctx) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
        pw.Text('مولدات النور', style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
        pw.Divider(),
        pw.Align(child: pw.Text('المشترك: ${widget.subscriber.name}'), alignment: pw.Alignment.centerRight),
        pw.Align(child: pw.Text('المنطقة: ${widget.subscriber.zone ?? ''}'), alignment: pw.Alignment.centerRight),
        pw.Align(child: pw.Text('التاريخ: $dateStr'), alignment: pw.Alignment.centerRight),
        pw.Divider(),
        _r(ctx, 'العداد القديم', (widget.invoice['old_reading'] ?? 0).toStringAsFixed(0)),
        _r(ctx, 'العداد الجديد', (widget.invoice['new_reading'] ?? 0).toStringAsFixed(0)),
        _r(ctx, 'الاستهلاك', '${(widget.invoice['consumption'] ?? 0).toStringAsFixed(0)} وحدة'),
        _r(ctx, 'السعر / وحدة', '\$${widget.subscriber.monthlyRate.toStringAsFixed(2)}'),
        pw.Divider(),
        _r(ctx, 'المبلغ المستحق', '\$${total.toStringAsFixed(2)}'),
        _r(ctx, 'المبلغ المدفوع', '\$${paid.toStringAsFixed(2)}'),
        _r(ctx, 'المتبقي', '\$${remaining.toStringAsFixed(2)}'),
        pw.Divider(),
        pw.Align(child: pw.Text('الجابي: $collectorName'), alignment: pw.Alignment.centerRight),
        pw.SizedBox(height: 8),
        pw.Divider(),
        pw.Text('شكراً لاشتراككم', style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.bold)),
      ]),
    ));
    await Printing.layoutPdf(onLayout: (format) => pdf.save());
  }

  pw.Widget _r(pw.Context ctx, String label, String value) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [pw.Text(label), pw.Text(value, style: pw.TextStyle(fontWeight: pw.FontWeight.bold))]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final total = (widget.invoice['total'] as num).toDouble();
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(title: const Text('تحصيل الدفع')),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Card(
                color: const Color(0xFFE8F5E9),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.subscriber.name, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                      const SizedBox(height: 8),
                      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                        const Text('المبلغ الإجمالي:', style: TextStyle(fontSize: 16)),
                        Text('\$${total.toStringAsFixed(2)}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: Color(0xFF1B5E20))),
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
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1B5E20), foregroundColor: Colors.white),
                    onPressed: _saving ? null : _confirm,
                    child: _saving ? const CircularProgressIndicator(color: Colors.white) : const Text('تأكيد التحصيل', style: TextStyle(fontSize: 16)),
                  ),
                ),
                const SizedBox(height: 12),
              ],
              SizedBox(
                width: double.infinity, height: 48,
                child: OutlinedButton.icon(onPressed: _printReceipt, icon: const Icon(Icons.print), label: const Text('طباعة الفاتورة', style: TextStyle(fontSize: 16))),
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
    );
  }
}
