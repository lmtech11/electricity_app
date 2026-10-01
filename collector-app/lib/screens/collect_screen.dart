import 'dart:math';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../models/subscriber.dart';
import '../services/api_service.dart';
import '../services/printer_service.dart';
import '../services/sync_service.dart';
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
  List<dynamic> _debts = [];
  bool _loadingDebts = false;
  bool _debtPaid = false;
  double _totalDebt = 0;
  double _paidDebt = 0;
  double _installValue = 0;
  bool _installPaid = false;
  bool _usedCombined = false;
  bool _queued = false;
  double _combinedDueAtPayment = 0;
  double _debtAtPayment = 0;
  double _installAtPayment = 0;
  double _paidAtPayment = 0;
  double _remainingAtPayment = 0;

  // Which old debts each receipt covered, so the printout can itemise "دين قديم" by month.
  List<({double amount, int originalMonth})> _debtLinesAtPayment = const [];

  double get _invoiceRemaining => _invoiceExists ? (_total - _paidAmount()).clamp(0, _total).toDouble() : 0;
  double get _installDue => (!_installPaid && _installValue > 0) ? _installValue : 0;
  bool get _hasExtraDue => _invoiceExists && (_totalDebt > 0 || _installDue > 0);
  double get _combinedDue => _invoiceRemaining + _totalDebt + _installDue;
  bool get _showCombinedBreakdown => _usedCombined ? (_debtAtPayment > 0 || _installAtPayment > 0) : _hasExtraDue;
  double get _debtForReceipt => _usedCombined ? _debtAtPayment : _totalDebt;
  double get _installForReceipt => _usedCombined ? _installAtPayment : _installDue;
  double get _combinedForReceipt => _usedCombined ? _combinedDueAtPayment : _combinedDue;
  double get _remainingForReceipt => _usedCombined ? _remainingAtPayment : _remaining;

  @override
  void initState() {
    super.initState();
    _fetchInvoice();
    _fetchExchangeRate();
    _loadInstall();
  }

  @override
  void dispose() {
    _paidController.dispose();
    _paidController.dispose();
    super.dispose();
  }

  Future<void> _fetchExchangeRate() async {
    try {
      final rate = await ApiService.getExchangeRate();
      if (mounted) setState(() => _exchangeRate = rate);
    } catch (_) {}
  }

  Future<void> _fetchInvoice() async {
    if (widget.subscriber.isActive == 0 && widget.subscriber.debtTotal != null && widget.subscriber.debtTotal! > 0) {
      setState(() {
        _invoiceExists = false;
        _loadingInvoice = false;
      });
      _loadDebts();
      return;
    }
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
      _loadDebts();
      _loadInstall();
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingInvoice = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e.toString().replaceFirst('Exception: ', '')),
        backgroundColor: Colors.red,
      ));
    }
  }

  Future<void> _loadInstall() async {
    try {
      final detail = await ApiService.getSubscriberDetail(widget.subscriber.id);
      if (!mounted) return;
      final inv = detail['invoice'] as Map<String, dynamic>?;
      setState(() {
        _installValue = ((inv?['installation_value'] ?? detail['installation_value']) as num?)?.toDouble() ?? 0;
        _installPaid = ((inv?['installation_paid'] ?? detail['installation_paid']) as num?)?.toInt() == 1;
      });
    } catch (_) {}
  }

  Future<void> _loadDebts() async {
    setState(() => _loadingDebts = true);
    try {
      final data = await ApiService.getSubscriberDebts(widget.subscriber.id);
      final debts = (data['debts'] as List<dynamic>?) ?? [];
      if (!mounted) return;
      setState(() {
        _debts = debts;
        _totalDebt = debts.fold<double>(0, (sum, d) => sum + ((d['amount'] ?? 0).toDouble()));
        _paidDebt = ((data['paid'] as num?)?.toDouble() ?? 0);
        _loadingDebts = false;
      });
      if (_hasExtraDue) {
        _paidController.text = _combinedDue.toStringAsFixed(2);
        _calculate();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loadingDebts = false);
    }
  }

  /// Settles [amount] against the outstanding debt.
  ///
  /// The caller decides the amount: تسوية passes the whole remaining total, تسوية جزئية passes
  /// whatever the customer paid. Keeping the amount out of a shared text box is what stops the two
  /// buttons disagreeing about how much is actually being collected.
  Future<void> _payDebt(double amount) async {
    if (amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أدخل مبلغاً صحيحاً'), backgroundColor: Colors.red));
      return;
    }
    setState(() => _saving = true);
    try {
      final result = await SyncService.instance.submitDebtSettlement(widget.subscriber.id, amount);
      if (!mounted) return;
      if (result == null) {
        // Queued offline: apply the settlement locally so the screen stays consistent.
        setState(() {
          _totalDebt = max(0, _totalDebt - amount);
          _paidDebt = amount;
          _debts = [];
          _debtPaid = _totalDebt <= 0.005;
          _queued = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('تم تسجيل التسوية محلياً - سيتم إرسالها عند توفر الاتصال'),
          backgroundColor: Colors.orange,
        ));
        return;
      }
      if (amount >= _totalDebt - 0.005) {
        setState(() {
          _saving = false;
          _debtPaid = true;
          _debts = [];
          _totalDebt = 0;
        });
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تسوية الدين بالكامل'), backgroundColor: Colors.green));
      } else {
        await _loadDebts();
        if (!mounted) return;
        setState(() => _saving = false);
        final remaining = (result['remaining'] as num?)?.toDouble() ?? (_totalDebt);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('تم دفع \$${amount.toStringAsFixed(2)} - المتبقي: \$${remaining.toStringAsFixed(2)}'),
          backgroundColor: Colors.orange,
        ));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
    }
  }

  /// Pays the debt off in full. This is the button the collector wants on almost every visit.
  Future<void> _settleFull() => _payDebt(_totalDebt);

  /// Asks for what the customer actually handed over and records a partial payment.
  ///
  /// The remainder stays open on the account, so the collector keeps seeing what is still owed, and
  /// the paid part is booked to their balance exactly like a full settlement.
  Future<void> _settlePartial() async {
    final total = _totalDebt;
    final controller = TextEditingController(text: (total / 2).toStringAsFixed(2));
    final entered = await showDialog<double>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('تسوية جزئية'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('المبلغ المتبقي: \$${total.toStringAsFixed(2)}',
                style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.red)),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'المبلغ المدفوع (دولار)',
                prefixIcon: Icon(Icons.payments, color: Colors.red),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
          FilledButton(onPressed: () {
            final v = double.tryParse(controller.text.trim().replaceAll(',', ''));
            Navigator.pop(ctx, v);
          }, child: const Text('تسوية')),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || entered == null) return;
    if (entered <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('أدخل مبلغاً صحيحاً'), backgroundColor: Colors.red));
      return;
    }
    // Anything at or above the total is a full settlement. Offering it as "partial" would let the
    // two buttons record the same thing twice with different wording.
    if (entered >= total - 0.005) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('المبلغ يساوي المتبقي، استخدم تسوية'), backgroundColor: Colors.orange));
      return;
    }
    await _payDebt(entered);
  }

  void _calculate() {
    final paid = double.tryParse(_paidController.text) ?? 0;
    final existingPaid = (_invoice?['paid'] as num?)?.toDouble() ?? 0;
    final dueNow = _hasExtraDue ? _combinedDue : (_total - existingPaid);
    final realRemaining = dueNow - paid;
    setState(() {
      _remaining = realRemaining.clamp(0, _total + _totalDebt + _installDue);
      _paymentError = dueNow < 0.005
          ? 'الفاتورة مدفوعة بالكامل'
          : (paid > dueNow + 0.005 ? 'المبلغ المدفوع أكبر من المبلغ المستحق' : null);
    });
  }

  Future<void> _confirm() async {
    final amount = double.tryParse(_paidController.text);
    final existingPaid = (_invoice?['paid'] as num?)?.toDouble() ?? 0;
    final dueNow = _hasExtraDue ? _combinedDue : (_total - existingPaid);
    if (amount == null || amount <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى إدخال مبلغ صحيح'), backgroundColor: Colors.red));
      return;
    }
    if (amount > dueNow + 0.005) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('المبلغ المدفوع لا يمكن أن يكون أكبر من المبلغ المستحق'), backgroundColor: Colors.red));
      return;
    }
    setState(() {
      _saving = true;
      _paymentError = null;
    });
    try {
      if (_hasExtraDue) {
        final debtDue = _totalDebt;
        final installDueLoc = _installDue;
        final dueAtPayment = _combinedDue;
        final result = await SyncService.instance.submitCollectPayment(widget.subscriber.id, _invoice!['id'], amount);
        if (!mounted) return;
        if (result == null && SyncService.instance.lastOperationRejected) {
          // The server refused it, so no money changed hands. Showing this as paid would produce a
          // receipt for a payment that was never recorded.
          final reason = SyncService.instance.lastError ?? 'تعذر تسجيل الدفع على الخادم';
          setState(() {
            _saving = false;
            _paid = false;
            _queued = false;
            _paymentError = reason;
          });
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(reason),
            backgroundColor: Colors.red,
          ));
          return;
        }
        if (result == null) {
          // Queued offline: reflect the payment locally so the collector can move on.
          final invoicePart = min(amount, _invoiceRemaining);
          final toDebt = amount - invoicePart;
          setState(() {
            _usedCombined = true;
            _debtAtPayment = debtDue;
            _installAtPayment = installDueLoc;
            _combinedDueAtPayment = dueAtPayment;
            _remainingAtPayment = max(0, dueAtPayment - amount);
            _paidAtPayment = amount;
            _totalDebt = max(0, _totalDebt - toDebt);
            _installPaid = _installDue <= 0.005 || amount >= invoicePart + _installDue;
            _remaining = _remainingAtPayment;
            _paid = true;
            _queued = true;
            _paymentError = null;
          });
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تم تسجيل الدفع محلياً - سيتم إرساله عند توفر الاتصال'),
            backgroundColor: Colors.orange,
          ));
          return;
        }
        final invoice = result['invoice'] as Map<String, dynamic>?;
        final debtRemaining = (result['debt_remaining'] as num?)?.toDouble() ?? 0;
        // The server itemises the old debts it cleared, so the receipt can show each month.
        final debtLines = ((result['breakdown'] as Map<String, dynamic>?)?['debt_lines']
                as List<dynamic>?)
            ?.map((e) {
              final m = e as Map<String, dynamic>;
              return (
                amount: (m['amount'] as num).toDouble(),
                originalMonth: (m['original_month'] as num).toInt(),
              );
            })
            .toList() ??
            const <({double amount, int originalMonth})>[];
        setState(() {
          _usedCombined = true;
          _debtAtPayment = debtDue;
          _installAtPayment = installDueLoc;
          _combinedDueAtPayment = dueAtPayment;
          _remainingAtPayment = (result['remaining_total'] as num?)?.toDouble() ?? 0;
          _paidAtPayment = (result['total_paid'] as num?)?.toDouble() ?? amount;
          _debtLinesAtPayment = debtLines;
          if (invoice != null) {
            _invoice = invoice;
            _total = (invoice['total'] as num).toDouble();
          }
          _totalDebt = debtRemaining;
          _installPaid = (result['install_paid'] as num?)?.toInt() == 1;
          _remaining = _remainingAtPayment;
          _paid = true;
          _paymentError = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم تسجيل الدفع: فاتورة + ديون ${_remainingAtPayment > 0.005 ? '- المتبقي سيُسجَّل كدين' : ''}'), backgroundColor: Colors.green),
        );
      } else {
        final result = await SyncService.instance.submitPayment(_invoice!['id'], widget.subscriber.id, amount);
        if (!mounted) return;
        if (result == null && SyncService.instance.lastOperationRejected) {
          // Refused by the server: nothing was collected, so do not present it as paid.
          final reason = SyncService.instance.lastError ?? 'تعذر تسجيل الدفع على الخادم';
          setState(() {
            _paid = false;
            _queued = false;
            _paymentError = reason;
          });
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text(reason),
            backgroundColor: Colors.red,
          ));
          return;
        }
        if (result == null) {
          setState(() {
            _paid = true;
            _remaining = max(0, _remaining - amount);
            _queued = true;
          });
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text('تم تسجيل الدفع محلياً - سيتم إرساله عند توفر الاتصال'),
            backgroundColor: Colors.orange,
          ));
          return;
        }
        setState(() {
          _paid = true;
          _remaining = max(0, (_invoice!['total'] as num).toDouble() - (_invoice!['paid'] as num).toDouble());
        });
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تسجيل الدفع بنجاح'), backgroundColor: Colors.green));
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  String _monthNameAr(int? m) {
    const names = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران', 'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];
    return (m != null && m >= 1 && m <= 12) ? names[m] : '';
  }

  Widget _buildNoInvoiceOrDebtView() {
    if (_loadingDebts) return const Center(child: CircularProgressIndicator());
    if (_totalDebt <= 0) {
      return Center(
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
      );
    }
    return RefreshIndicator(
      onRefresh: _loadDebts,
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Card(
              color: const Color(0xFFFFEBEE),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      const Icon(Icons.warning, color: Colors.red),
                      const SizedBox(width: 8),
                      const Text('ديون مستحقة', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.red)),
                    ]),
                    const SizedBox(height: 8),
                    Text(widget.subscriber.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 4),
                    if (widget.subscriber.meterNumber.isNotEmpty)
                      Text('عداد: ${widget.subscriber.meterNumber}', style: TextStyle(fontSize: 13, color: Colors.grey[700])),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text('إجمالي الدين:', style: TextStyle(fontSize: 14)),
                        Text(_lbp(_totalDebt), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.red)),
                      ],
                    ),
                    Text('\$${_totalDebt.toStringAsFixed(2)}', style: TextStyle(fontSize: 12, color: Colors.grey[700])),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'هذا المشترك مجمّد وعليه ديون. يبقى ظاهراً في قائمتك وفي شاشة الديون لدى الإدارة حتى يدفع ديونه كاملة.',
              style: TextStyle(fontSize: 12, color: Colors.grey, height: 1.5),
            ),
            const SizedBox(height: 12),
            ..._debts.map((d) => Card(
              margin: const EdgeInsets.only(bottom: 8),
              child: ListTile(
                leading: const Icon(Icons.receipt, color: Colors.red),
                title: Text('دين - ${_monthNameAr((d['original_month'] as num?)?.toInt())} ${d['original_year']}'),
                subtitle: Text('يتقادم منذ: ${(d['original_month'] as num?)?.toInt()}/${d['original_year']}'),
                trailing: Text(
                  '\$${((d['amount'] ?? 0) as num).toDouble().toStringAsFixed(2)}',
                  style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.red),
                ),
              ),
            )),
            const SizedBox(height: 16),
            if (_debtPaid)
              Card(
                color: const Color(0xFFE8F5E9),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(children: [
                    const Icon(Icons.check_circle, color: Colors.green, size: 48),
                    const SizedBox(height: 8),
                    const Text('تم تسوية جميع الديون', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.green)),
                  ]),
                ),
              )
            else ...[
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        onPressed: _isPrinting ? null : _printDebtReceipt,
                        icon: _isPrinting
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2))
                            : const Icon(Icons.print, size: 18),
                        label: const Text('طباعة سند الدين'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        onPressed: _debtWaShare,
                        icon: const Icon(Icons.share, size: 18),
                        label: const Text('واتساب'),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: ElevatedButton.icon(
                        onPressed: _saving || _debtPaid ? null : _settleFull,
                        icon: _saving
                            ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                            : const Icon(Icons.check, size: 18),
                        label: const Text('تسوية'),
                        style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: SizedBox(
                      height: 48,
                      child: OutlinedButton.icon(
                        onPressed: _saving || _debtPaid ? null : _settlePartial,
                        icon: const Icon(Icons.pie_chart_outline, size: 18),
                        label: const Text('تسوية جزئية'),
                        style: OutlinedButton.styleFrom(foregroundColor: Colors.green[700]),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _printDebtReceipt() async {
    setState(() => _isPrinting = true);
    try {
      await PrinterService.instance.printDebtReceipt(
        subscriber: widget.subscriber,
        exchangeRate: _exchangeRate,
        totalDebt: _totalDebt,
        paidDebt: _paidDebt,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم إرسال سند الدين إلى الطابعة'), backgroundColor: Colors.green));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _isPrinting = false);
    }
  }

  Future<void> _debtWaShare() async {
    try {
      final bytes = await _buildReceiptPdf(debtOnly: true, paid: _debtPaid || _totalDebt <= 0);
      await Printing.sharePdf(bytes: bytes, filename: 'debt_receipt_${widget.subscriber.id}.pdf');
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر إنشاء أو مشاركة ملف PDF: ${e.toString().replaceFirst('Exception: ', '')}'), backgroundColor: Colors.red),
      );
    }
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

  double _amountDue() => (_invoice?['total'] as num?)?.toDouble() ?? (_invoice?['amount_due'] as num?)?.toDouble() ?? _total;
  double _discount() => (_invoice?['discount'] as num?)?.toDouble() ?? 0;
  double _paidAmount() => (_invoice?['paid'] as num?)?.toDouble() ?? 0;

  String _lbp(double usd) => _formatLBP(usd, _exchangeRate);

  Widget _summaryRow(String label, double amount, {bool bold = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(label, style: TextStyle(fontSize: bold ? 15 : 14, fontWeight: bold ? FontWeight.bold : FontWeight.normal)),
        Text('\$${amount.toStringAsFixed(2)}', style: TextStyle(fontSize: bold ? 16 : 14, fontWeight: FontWeight.bold, color: color)),
      ]),
    );
  }

  List<pw.Widget> _totalLinesPdf(pw.Font font, pw.Font boldFont) {
    final lines = <pw.Widget>[];
    final due = _amountDue();
    void addTotal(String label, double usd) {
      lines.add(pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(':$label', style: pw.TextStyle(font: font)),
            pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.end,
              children: [
                pw.Text('\$${usd.toStringAsFixed(2)}', style: pw.TextStyle(font: boldFont, fontSize: 14)),
                pw.Text(_lbp(usd), style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey700)),
              ],
            ),
          ],
        ),
      ));
    }
    void add(String label, String value, {bool bold = false}) {
      lines.add(pw.Padding(
        padding: const pw.EdgeInsets.symmetric(vertical: 1.5),
        child: pw.Row(
          mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
          children: [
            pw.Text(':$label', style: pw.TextStyle(font: font)),
            pw.Text(value, style: pw.TextStyle(font: bold ? boldFont : font)),
          ],
        ),
      ));
    }
    final disc = _discount();
    if (disc > 0) {
      addTotal('المجموع', due + disc);
      add('الخصم', '-\$${disc.toStringAsFixed(2)}');
      addTotal('المجموع بعد الخصم', due);
    } else {
      addTotal('المجموع', due);
    }
    if (_showCombinedBreakdown) {
      if (_invoiceExists && _invoiceRemaining > 0.005 && !_usedCombined) addTotal('متبقي الفاتورة', _invoiceRemaining);
      if (_debtForReceipt > 0.005) addTotal('الديون', _debtForReceipt);
      if (_installForReceipt > 0.005) addTotal('التركيب', _installForReceipt);
      addTotal('الإجمالي', _combinedForReceipt);
    }
    final paid = _usedCombined ? _paidAtPayment : _paidAmount();
    add('المدفوع', '\$${paid.toStringAsFixed(2)}');
    final rem = _remainingForReceipt;
    if (rem > 0) add('المتبقي (دين جديد)', '\$${rem.toStringAsFixed(2)}');
    return lines;
  }

  List<pw.Widget> _debtLinesPdf(pw.Font font, pw.Font boldFont) {
    final total = _totalDebt + _paidDebt;
    return [
      _labelValue('إجمالي الديون', '\$${total.toStringAsFixed(2)}  (${_lbp(total)})', font: font, boldFont: boldFont),
      _labelValue('المدفوع', '\$${_paidDebt.toStringAsFixed(2)}  (${_lbp(_paidDebt)})', font: font, boldFont: boldFont),
      _labelValue('المتبقي', '\$${_totalDebt.toStringAsFixed(2)}  (${_lbp(_totalDebt)})', font: font, boldFont: boldFont),
    ];
  }

  pw.Font? _pdfFont;
  pw.Font? _pdfBoldFont;

  Future<void> _ensurePdfFonts() async {
    if (_pdfFont != null && _pdfBoldFont != null) return;
    _pdfFont = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Regular.ttf'));
    _pdfBoldFont = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Bold.ttf'));
  }

  Future<Uint8List> _buildReceiptPdf({required bool debtOnly, required bool paid}) async {
    await _ensurePdfFonts();
    final font = _pdfFont!;
    final boldFont = _pdfBoldFont!;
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
      build: (ctx) => pw.Directionality(
        textDirection: pw.TextDirection.rtl,
        child: pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          pw.SizedBox(height: 4),
          pw.Divider(),
          if (debtOnly)
            pw.Center(child: pw.Text('سند دين', style: pw.TextStyle(font: boldFont, fontSize: 16, color: PdfColors.red))),
          _labelValue('الشهر', monthName, font: font, boldFont: boldFont),
          _labelValue('تاريخ الدفع', date, font: font, boldFont: boldFont),
          _labelValue('الحالة', paid ? 'مدفوعة' : 'غير مدفوعة', font: font, boldFont: boldFont),
          pw.Divider(),
          _labelValue('اسم المشترك', name, font: font, boldFont: boldFont),
          _labelValue('رقم العداد', subId, font: font, boldFont: boldFont),
          _labelValue('الامبيراج', ampere, font: font, boldFont: boldFont),
          pw.Divider(),
          if (!debtOnly) ...[
            if (kwhRate.isNotEmpty) _labelValue('سعر الكيلو', '$kwhRate (${_lbp((_invoice?['kwh_rate'] ?? 0).toDouble())})', font: font, boldFont: boldFont),
            if (monthlyRate.isNotEmpty) _labelValue('اشتراك شهري', '$monthlyRate (${_lbp((_invoice?['monthly_rate'] ?? 0).toDouble())})', font: font, boldFont: boldFont),
            pw.Divider(),
            _labelValue('العداد الحالي', newReading, font: font, boldFont: boldFont),
            _labelValue('العداد السابق', oldReading, font: font, boldFont: boldFont),
            _labelValue('الكيلوات المستهلكة', consumption, font: font, boldFont: boldFont),
            pw.Divider(),
            ..._totalLinesPdf(font, boldFont),
          ] else ...[
            ..._debtLinesPdf(font, boldFont),
          ],
          pw.Divider(),
          pw.SizedBox(height: 4),
          _infoLine('هاتف الصيانة: ${_receiptPhones().$1}', font: font, ltr: true),
          _infoLine('هاتف الجباية: ${_receiptPhones().$2}', font: font, ltr: true),
          pw.SizedBox(height: 4),
          pw.Text(
            'الرجاء دفع الفاتورة قبل العاشر من كل شهر. عذرا من كل مشترك لا يبادر في تسديد الفاتورة في الوقت المحدد سيتم قطع الاشتراك دون سابق انذار',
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

  String _receiptZone() => (_invoice?['zone'] as String? ?? widget.subscriber.zone ?? '').toString();

  (String, String) _receiptPhones() {
    if (_receiptZone() == 'بيصور') return ('81/484652', '71/328022 / 03/719130');
    return ('76/864270', '70/688789');
  }

  Future<void> _shareWhatsApp() async {
    try {
      final debtOnly = !_invoiceExists && _totalDebt > 0;
      final paid = debtOnly ? _debtPaid : _paid || _remaining <= 0.005;
      final bytes = await _buildReceiptPdf(debtOnly: debtOnly, paid: paid);
      final filename = debtOnly ? 'debt_receipt_${widget.subscriber.id}.pdf' : 'receipt_${widget.subscriber.id}.pdf';
      await Printing.sharePdf(bytes: bytes, filename: filename);
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر إنشاء أو مشاركة ملف PDF: ${e.toString().replaceFirst('Exception: ', '')}'), backgroundColor: Colors.red),
      );
    }
  }

  Future<bool> _generatePdf() async {
    try {
      final bytes = await _buildReceiptPdf(debtOnly: false, paid: _paid || _remaining <= 0.005);
      await Printing.layoutPdf(onLayout: (format) => bytes);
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

    var toPrint = _invoice!;
    try {
      final detail = await ApiService.getInvoice(_invoice!['id']);
      if (mounted && detail.isNotEmpty) toPrint = detail;
    } catch (_) {}

    if (printer.isConnected) {
      setState(() => _isPrinting = true);
      try {
        final ok = _usedCombined
            ? await printer.printCombinedReceipt(
                invoice: toPrint,
                subscriber: widget.subscriber,
                exchangeRate: _exchangeRate,
                debtTotal: _debtForReceipt,
                installValue: _installForReceipt,
                combinedDue: _combinedForReceipt,
                paidAmount: _paidAtPayment,
                remainingTotal: _remainingForReceipt,
                debtLines: _debtLinesAtPayment,
              )
            : await printer.printReceipt(toPrint, widget.subscriber, exchangeRate: _exchangeRate);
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

  /// [ltr] is for lines that are mostly digits, such as the office phone numbers.
  ///
  /// The paragraph itself stays LTR for those lines instead of relying on Unicode isolate
  /// characters, because the `bidi` package behind package:pdf ignores U+2066/U+2069 and
  /// would leave stray placeholder glyphs where they appear.
  pw.Widget _infoLine(String text, {required pw.Font font, bool ltr = false}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 1),
      child: pw.Text(
        text,
        style: pw.TextStyle(font: font, fontSize: 9),
        textAlign: pw.TextAlign.center,
        textDirection: ltr ? pw.TextDirection.ltr : null,
      ),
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
            ? _buildNoInvoiceOrDebtView()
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
                      if (_hasExtraDue) ...[
                        const SizedBox(height: 16),
                        Card(
                          color: const Color(0xFFFFF3E0),
                          child: Padding(
                            padding: const EdgeInsets.all(16),
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              const Row(children: [
                                Icon(Icons.summarize, color: Color(0xFFE65100)),
                                SizedBox(width: 8),
                                Text('مستحقات إضافية تُحصَّل مع الفاتورة', style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFFE65100))),
                              ]),
                              const SizedBox(height: 8),
                              if (_invoiceRemaining > 0.005) _summaryRow('متبقي من الفاتورة', _invoiceRemaining),
                              if (_totalDebt > 0.005) ...[
                                _summaryRow('الديون المستحقة', _totalDebt),
                                if (_debts.isNotEmpty)
                                  Padding(
                                    padding: const EdgeInsets.only(bottom: 4),
                                    child: Text(
                                      _debts.map((d) => _monthNameAr((d['original_month'] as num?)?.toInt())).where((m) => m.isNotEmpty).join(' + '),
                                      style: TextStyle(fontSize: 11, color: Colors.grey[700]),
                                    ),
                                  ),
                              ],
                              if (_installDue > 0.005) _summaryRow('قيمة التركيب (غير مدفوعة)', _installDue),
                              const Divider(height: 16),
                              _summaryRow('الإجمالي المطلوب', _combinedDue, bold: true, color: const Color(0xFFE65100)),
                            ]),
                          ),
                        ),
                      ],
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
                                Icon(
                                  _queued ? Icons.cloud_upload : Icons.check_circle,
                                  color: _queued ? Colors.orange : Colors.green,
                                  size: 64,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  _queued ? 'تم التسجيل محلياً' : 'تم الدفع بنجاح',
                                  style: TextStyle(
                                    fontSize: 20,
                                    color: _queued ? Colors.orange : Colors.green,
                                  ),
                                ),
                                if (_queued)
                                  const Padding(
                                    padding: EdgeInsets.only(top: 6),
                                    child: Text(
                                      'لم يصل بعد إلى الإدارة - سيُرسل تلقائياً عند توفر الاتصال',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: Colors.orange, fontSize: 12),
                                    ),
                                  ),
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
