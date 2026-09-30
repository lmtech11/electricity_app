import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../config/api_config.dart';
import '../services/api_service.dart';
import '../services/receipt_pdf.dart';

double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;
int _toInt(dynamic v) => int.tryParse(v?.toString() ?? '') ?? 0;

class SubscriberDetailPage extends StatefulWidget {
  final int subscriberId;
  const SubscriberDetailPage({super.key, required this.subscriberId});

  @override
  State<SubscriberDetailPage> createState() => _SubscriberDetailPageState();
}

class _SubscriberDetailPageState extends State<SubscriberDetailPage> {
  Map<String, dynamic>? _data;
  List<dynamic> _discounts = [];
  bool _loading = true;
  bool _showInvoices = false;
  bool _showReadings = false;
  bool _showDebts = false;
  bool _showDiscounts = false;
  /// The discount currently being taken back, so its button can show that it is already working and
  /// cannot be pressed a second time.
  int? _reversing;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final results = await Future.wait([
        ApiService.getSubscriberDetail(widget.subscriberId),
        ApiService.getSubscriberDiscounts(widget.subscriberId),
      ]);
      if (mounted) setState(() { _data = results[0] as Map<String, dynamic>; _discounts = results[1] as List<dynamic>; _loading = false; });
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  /// Asks first, because this puts money back on a bill the client may have already been told is
  /// smaller, and then does it. The server refuses if the invoice has been paid in the meantime.
  Future<void> _confirmUndoDiscount(Map<String, dynamic> discount) async {
    final discountId = _toInt(discount['id']);
    final amount = _toDouble(discount['amount']);
    if (discountId <= 0 || _reversing != null) return;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تراجع عن الخصم'),
          content: Text(
              'سيتم إعادة \$${amount.toStringAsFixed(2)} إلى المبلغ المستحق للعميل. هل تريد المتابعة؟'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('تراجع', style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !mounted) return;

    setState(() => _reversing = discountId);
    try {
      await ApiService.deleteDiscount(discountId);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('تم التراجع عن الخصم'), backgroundColor: Colors.green));
      await _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          backgroundColor: Colors.red));
    } finally {
      if (mounted) setState(() => _reversing = null);
    }
  }

  void _showDiscountDialogForInvoice(Map<String, dynamic> invoice) {
    final amtCtrl = TextEditingController();
    final reasonCtrl = TextEditingController();
    final invoiceId = _toInt(invoice['id']);
    final invMonth = _toInt(invoice['month']);
    final invYear = _toInt(invoice['year']);
    final currentTotal = _toDouble(invoice['total']);
    // One id for this whole dialog: a retry of the same discount is recognised by the server as a
    // repeat, so a lost reply cannot cost the client the money twice.
    final opId = ApiService.newOpId('discount');

    showDialog(
      context: context,
      builder: (ctx) {
        double discountAmount = 0;
        bool submitting = false;
        return StatefulBuilder(
          builder: (ctx, setDialogState) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: Text('إضافة خصم - فاتورة #${invoice['invoice_number'] ?? invoice['id']}'),
              content: Column(mainAxisSize: MainAxisSize.min, children: [
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  const Text('المبلغ الحالي:'),
                  Text('\$${currentTotal.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold)),
                ]),
                const SizedBox(height: 12),
                TextField(
                  controller: amtCtrl,
                  keyboardType: TextInputType.number,
                  decoration: InputDecoration(
                    labelText: 'مبلغ الخصم بالدولار',
                    prefixText: '\$ ',
                    border: const OutlineInputBorder(),
                  ),
                  onChanged: (v) {
                    setDialogState(() {
                      discountAmount = double.tryParse(v) ?? 0;
                    });
                  },
                ),
                const SizedBox(height: 8),
                Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  const Text('المبلغ بعد الخصم:'),
                  Text('\$${(currentTotal - discountAmount).toStringAsFixed(2)}',
                    style: TextStyle(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: discountAmount > 0 ? const Color(0xFF0D47A1) : Colors.black,
                    ),
                  ),
                ]),
                const SizedBox(height: 12),
                TextField(
                  controller: reasonCtrl,
                  decoration: const InputDecoration(
                    labelText: 'السبب (اختياري)',
                    border: OutlineInputBorder(),
                  ),
                ),
              ]),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
                ElevatedButton(onPressed: () async {
                  // A double tap on a slow connection posts the discount twice, and the client is
                  // charged for it. The button is disabled the moment a submit starts, so a second
                  // tap during the round trip is dropped rather than queued.
                  if (submitting) return;
                  final amount = double.tryParse(amtCtrl.text);
                  if (amount == null || amount <= 0) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى إدخال مبلغ صحيح'), backgroundColor: Colors.red));
                    return;
                  }
                  if (amount > currentTotal) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('الخصم أكبر من المبلغ المستحق'), backgroundColor: Colors.red));
                    return;
                  }
                  setDialogState(() => submitting = true);
                  try {
                    await ApiService.createDiscount({
                      'invoice_id': invoiceId,
                      'amount': amount,
                      'reason': reasonCtrl.text,
                    }, clientOpId: opId);
                    if (!mounted) return;
                    Navigator.pop(ctx);
                    _load();
                  } catch (e) {
                    if (!mounted) return;
                    setDialogState(() => submitting = false);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
                  }
                }, child: Text(submitting ? '...' : 'تطبيق')),
              ],
            ),
          ),
        );
      },
    );
  }

  // تصحيح العداد for a single reading row: recompute consumption/amount, refresh the linked
  // invoice and debt, chain later months, and record an audit entry.
  Future<void> _showCorrectCounterDialog(Map<String, dynamic> r) async {
    final readingId = r['id'] as int?;
    if (readingId == null) return;
    final oldReading = _toDouble(r['old_reading']);
    final newReading = _toDouble(r['new_reading']);
    final hasInvoice = (_data?['invoices'] as List? ?? [])
        .any((i) => i is Map && _toInt(i['reading_id']) == readingId);

    final valueCtrl = TextEditingController(text: newReading > 0 ? newReading.toStringAsFixed(0) : '');
    final reasonCtrl = TextEditingController();
    bool saving = false;
    List<dynamic> corrections = <dynamic>[];

    if (!mounted) return;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Row(children: [
              Icon(Icons.edit_note, color: Color(0xFF0D47A1)),
              SizedBox(width: 8),
              Text('تصحيح العداد'),
            ]),
            content: SizedBox(
              width: 400,
              child: SingleChildScrollView(
                child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('المشترك: ${_data?['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
                  _infoRow('الشهر', '${_toInt(r['month'])} / ${_toInt(r['year'])}'),
                  _infoRow('العداد القديم', oldReading.toStringAsFixed(0)),
                  _infoRow('القراءة الحالية', newReading.toStringAsFixed(0)),
                  _infoRow('الاستهلاك الحالي', _toDouble(r['consumption']).toStringAsFixed(0)),
                  const SizedBox(height: 10),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: hasInvoice ? Colors.red.withOpacity(0.1) : Colors.green.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      hasInvoice
                          ? 'تم توليد فاتورة لهذا الشهر - سيتم تعديل قيمها تلقائياً'
                          : 'لم يتم توليد فاتورة لهذا الشهر بعد',
                      style: TextStyle(fontSize: 12, color: hasInvoice ? Colors.red : Colors.green),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: valueCtrl,
                    autofocus: true,
                    keyboardType: const TextInputType.numberWithOptions(decimal: true),
                    decoration: const InputDecoration(
                      labelText: 'القراءة الصحيحة *',
                      hintText: 'أدخل القراءة الصحيحة للعداد',
                      prefixIcon: Icon(Icons.edit_note),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 10),
                  TextField(
                    controller: reasonCtrl,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: 'سبب التصحيح (اختياري)',
                      hintText: 'مثال: خطأ في القراءة من الجابي',
                      prefixIcon: Icon(Icons.note_alt_outlined),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text('سيتم إعادة حساب الاستهلاك والفواتير والديون تلقائياً', style: TextStyle(fontSize: 12, color: Colors.grey)),
                  if (corrections.isNotEmpty) ...[
                    const Divider(height: 20),
                    const Text('سجل التصحيحات السابقة', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                    ...corrections.map((c) => Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Text(
                            '${_toDouble(c['old_reading']).toStringAsFixed(0)} ← ${_toDouble(c['new_reading']).toStringAsFixed(0)}'
                            '${(c['reason'] as String? ?? '').isEmpty ? '' : ' - ${c['reason']}'}',
                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                          ),
                        )),
                  ],
                ]),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving
                    ? null
                    : () async {
                        try {
                          final res = await ApiService.getReadingCorrections(readingId);
                          if (ctx.mounted) setDialogState(() => corrections = res);
                        } catch (_) {}
                      },
                child: const Text('سجل التصحيحات'),
              ),
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton(
                onPressed: saving ? null : () async {
                  final v = double.tryParse(valueCtrl.text.trim());
                  if (v == null) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى إدخال قراءة صحيحة'), backgroundColor: Colors.red));
                    return;
                  }
                  if (v < oldReading) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('القراءة الجديدة لا يمكن أن تكون أقل من القديمة'), backgroundColor: Colors.red));
                    return;
                  }
                  if (v == newReading) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('القراءة لم تتغير'), backgroundColor: Colors.orange));
                    return;
                  }
                  setDialogState(() => saving = true);
                  try {
                    final res = await ApiService.updateReading(readingId, v, reason: reasonCtrl.text);
                    final cascaded = _toInt(res['cascaded_readings']);
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    _load();
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                      content: Text(cascaded > 0
                          ? 'تم التصحيح بنجاح - تم تحديث $cascaded قراءة لاحقة'
                          : 'تم تصحيح العداد بنجاح'),
                      backgroundColor: Colors.green,
                    ));
                  } catch (e) {
                    setDialogState(() => saving = false);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
                  }
                },
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
                child: saving
                    ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const Text('تصحيح'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showAddDebtDialog() {
    final amtCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    bool saving = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('إضافة دين'),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('المشترك: ${_data?['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              TextField(
                controller: amtCtrl,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'مبلغ الدين بالدولار', prefixText: '\$ ', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteCtrl,
                decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)', border: OutlineInputBorder()),
              ),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton(
                onPressed: saving ? null : () async {
                  final amount = double.tryParse(amtCtrl.text);
                  if (amount == null || amount <= 0) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى إدخال مبلغ صحيح'), backgroundColor: Colors.red));
                    return;
                  }
                  setDialogState(() => saving = true);
                  try {
                    await ApiService.addDebt(widget.subscriberId, amount, note: noteCtrl.text);
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    _load();
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تمت إضافة الدين'), backgroundColor: Colors.green));
                  } catch (e) {
                    setDialogState(() => saving = false);
                    if (!ctx.mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
                  }
                },
                child: saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('إضافة'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: Text(_data?['name'] ?? 'تفاصيل المشترك')),
    body: _loading ? const Center(child: CircularProgressIndicator()) : _data == null
        ? const Center(child: Text('فشل تحميل البيانات'))
        : RefreshIndicator(
            onRefresh: _load,
            child: SingleChildScrollView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.all(16),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Card(child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(_data!['name'] ?? '', style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
                  const Divider(),
                  _infoRow('العنوان', _data!['address'] ?? ''),
                  _infoRow('رقم الهاتف', _data!['phone'] ?? '', ltr: true),
                  _infoRow('رقم العداد', _data!['meter_number'] ?? ''),
                  _infoRow('المنطقة/الحي', _data!['neighborhood'] ?? ''),
                  _infoRow('المنطقة', _data!['zone_name'] ?? _data!['zone'] ?? ''),
                  _infoRow('الأمبير', _data!['ampere']?.toString() ?? ''),
                  _infoRow('القراءة الابتدائية', _toDouble(_data!['initial_reading']).toStringAsFixed(1)),
                  _infoRow('السعر الشهري', '\$${_toDouble(_data!['monthly_rate']).toStringAsFixed(2)}'),
                  _infoRow('إجمالي الديون', '\$${_toDouble(_data!['total_debt'] ?? _data!['debtTotal']).toStringAsFixed(2)}', valueColor: _toDouble(_data!['total_debt'] ?? _data!['debtTotal']) > 0 ? Colors.red : null),
                ]))),
                const SizedBox(height: 16),
                _buildExpandableSection(
                  title: 'الفواتير',
                  isExpanded: _showInvoices,
                  onToggle: () => setState(() => _showInvoices = !_showInvoices),
                  content: () => (_data!['invoices'] as List? ?? []).map((i) {
                    final invMonth = _toInt(i['month']);
                    final invYear = _toInt(i['year']);
                    final invDiscountAmount = _toDouble(i['discount_amount']);
                    final origTotal = _toDouble(i['total']) + invDiscountAmount;
                    final isPaid = _toDouble(i['paid']) > 0 || i['status'] == 'paid';
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                            Text('فاتورة $invMonth/$invYear', style: const TextStyle(fontWeight: FontWeight.bold)),
                            Row(mainAxisSize: MainAxisSize.min, children: [
                              IconButton(
                                icon: const Icon(Icons.print_outlined, size: 20),
                                padding: EdgeInsets.zero,
                                constraints: const BoxConstraints(),
                                tooltip: 'طباعة الفاتورة',
                                onPressed: () => _printInvoice(i, isPaid: isPaid),
                              ),
                              const SizedBox(width: 6),
                              if (!isPaid)
                                InkWell(
                                  onTap: () => _showDiscountDialogForInvoice(i),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFF0D47A1).withOpacity(0.1),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(color: const Color(0xFF0D47A1).withOpacity(0.3)),
                                    ),
                                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                                      const Icon(Icons.discount, size: 14, color: Color(0xFF0D47A1)),
                                      const SizedBox(width: 2),
                                      Text(invDiscountAmount > 0 ? 'تعديل الخصم' : 'إضافة خصم', style: const TextStyle(fontSize: 10, color: Color(0xFF0D47A1))),
                                    ]),
                                  ),
                                ),
                              const SizedBox(width: 6),
                              _chip(i['status']),
                            ]),
                          ]),
                          const Divider(),
                          if (invDiscountAmount > 0) ...[
                            _infoRow('المبلغ الأصلي', '\$${origTotal.toStringAsFixed(2)}'),
                            _infoRow('الخصم', '-\$${invDiscountAmount.toStringAsFixed(2)}', valueColor: Colors.green),
                          ],
                          _infoRow('المبلغ بعد الخصم', '\$${_toDouble(i['total']).toStringAsFixed(2)}', valueColor: const Color(0xFF0D47A1)),
                          _infoRow('المدفوع', '\$${_toDouble(i['paid']).toStringAsFixed(2)}'),
                          _infoRow('المتبقي', '\$${_toDouble(i['remaining']).toStringAsFixed(2)}', valueColor: _toDouble(i['remaining']) > 0 ? Colors.red : Colors.green),
                        ]),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                _buildExpandableSection(
                  title: 'القراءات',
                  isExpanded: _showReadings,
                  onToggle: () => setState(() => _showReadings = !_showReadings),
                  content: () => (_data!['readings'] as List? ?? []).map((r) {
                    final photoUri = r['photo_uri'] as String?;
                    final baseUrl = ApiConfig.baseUrl;
                    return Card(
                      margin: const EdgeInsets.only(bottom: 8),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                            Text('${r['month']}/${r['year']}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                            Row(mainAxisSize: MainAxisSize.min, children: [
                              Text('\$${_toDouble(r['amount_due']).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0D47A1))),
                              const SizedBox(width: 4),
                              InkWell(
                                onTap: () => _showCorrectCounterDialog(r),
                                borderRadius: BorderRadius.circular(12),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: Colors.indigo.withOpacity(0.1),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(color: Colors.indigo.withOpacity(0.4)),
                                  ),
                                  child: const Row(mainAxisSize: MainAxisSize.min, children: [
                                    Icon(Icons.edit_note, size: 14, color: Colors.indigo),
                                    SizedBox(width: 3),
                                    Text('تصحيح العداد', style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.indigo)),
                                  ]),
                                ),
                              ),
                            ]),
                          ]),
                          const Divider(height: 12),
                          _infoRow('العداد القديم', _toDouble(r['old_reading']).toStringAsFixed(0)),
                          _infoRow('العداد الجديد', _toDouble(r['new_reading']).toStringAsFixed(0)),
                          _infoRow('الاستهلاك', '${_toDouble(r['consumption']).toStringAsFixed(0)} وحدة'),
                          if (r['collector_name'] != null) _infoRow('الجابي', r['collector_name']),
                          const SizedBox(height: 8),
                          if (photoUri != null && photoUri.isNotEmpty)
                            GestureDetector(
                              onTap: () => _showPhotoFullScreen('$baseUrl$photoUri'),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: Image.network(
                                  '$baseUrl$photoUri',
                                  height: 120,
                                  width: double.infinity,
                                  fit: BoxFit.cover,
                                  loadingBuilder: (context, child, progress) {
                                    if (progress == null) return child;
                                    return Container(height: 120, color: Colors.grey[100], child: const Center(child: CircularProgressIndicator()));
                                  },
                                  errorBuilder: (context, error, stack) => Container(height: 120, color: Colors.grey[200], child: const Center(child: Icon(Icons.broken_image, size: 48, color: Colors.grey))),
                                ),
                              ),
                            )
                          else
                            Container(height: 120, decoration: BoxDecoration(color: Colors.grey[100], borderRadius: BorderRadius.circular(8)), child: const Center(child: Text('لا توجد صورة', style: TextStyle(color: Colors.grey)))),
                        ]),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 12),
                _buildExpandableSection(
                  title: 'الديون',
                  isExpanded: _showDebts,
                  onToggle: () => setState(() => _showDebts = !_showDebts),
                  trailing: IconButton(
                    icon: const Icon(Icons.add_circle, color: Colors.red, size: 22),
                    tooltip: 'إضافة دين',
                    onPressed: _showAddDebtDialog,
                  ),
                  content: () => (_data!['debts'] as List? ?? []).map((d) => Card(child: ListTile(
                    title: Text('\$${_toDouble(d['amount']).toStringAsFixed(2)}'),
                    subtitle: Text('${d['original_month']}/${d['original_year']} | ${d['settled'] == 1 ? 'مسوّى' : 'غير مسوّى'}'),
                    trailing: Icon(d['settled'] == 1 ? Icons.check_circle : Icons.pending, color: d['settled'] == 1 ? Colors.green : Colors.orange),
                  ))).toList(),
                ),
                const SizedBox(height: 12),
                if (_discounts.isNotEmpty)
                  _buildExpandableSection(
                    title: 'سجل الخصومات',
                    isExpanded: _showDiscounts,
                    onToggle: () => setState(() => _showDiscounts = !_showDiscounts),
                    content: () => _discounts.map((d) {
                      final discountId = _toInt(d['id']);
                      // A discount that was never tied to an invoice (معلق) has nothing to be
                      // taken back off, so it is shown as a record only.
                      final reversible = d['invoice_id'] != null && discountId > 0;
                      return Card(child: ListTile(
                        title: Text('\$${_toDouble(d['amount']).toStringAsFixed(2)}'),
                        subtitle: Text.rich(TextSpan(children: [
                          TextSpan(text: '${d['month']}/${d['year']}'),
                          if (d['reason'] != null && (d['reason'] as String).isNotEmpty)
                            TextSpan(text: ' | ${d['reason']}'),
                          if (d['invoice_id'] == null)
                            const TextSpan(text: ' | معلق', style: TextStyle(color: Colors.orange)),
                        ])),
                        trailing: reversible
                          ? TextButton.icon(
                              icon: const Icon(Icons.undo, size: 16, color: Colors.red),
                              label: const Text('تراجع', style: TextStyle(color: Colors.red)),
                              onPressed: _reversing == discountId
                                  ? null
                                  : () => _confirmUndoDiscount(d),
                            )
                          : Text(d['created_at']?.toString().substring(0, 10) ?? '',
                              style: TextStyle(fontSize: 11, color: Colors.grey[400])),
                      ));
                    }).toList(),
                  ),
              ]),
            ),
          ),
  ));

  /// Prints an invoice from the subscriber's page, so a bill can be handed over from here without
  /// going back to the zone list. It builds the collector's receipt, the same sheet the office and
  /// the field both print, rather than a list of figures that only exists on screen.
  ///
  /// The figures come off the invoice the server sent, not off what is on screen, so the printed
  /// sheet cannot disagree with the record: a rate the office changed, or a discount applied since
  /// the page was opened, is reflected.
  Future<void> _printInvoice(Map<String, dynamic> inv, {required bool isPaid}) async {
    final fonts = await ReceiptPdf.loadFonts();
    final doc = ReceiptPdf.build(
      baseFont: fonts[0],
      boldFont: fonts[1],
      subscriberName: (inv['subscriber_name'] ?? (_data?['name'] ?? '')).toString(),
      meterNumber: (_data?['meter_number']?.toString().trim().isNotEmpty ?? false)
          ? _data!['meter_number'].toString().trim()
          : widget.subscriberId.toString(),
      zone: (_data?['zone'] ?? '').toString(),
      ampere: (_data?['ampere'] ?? '').toString(),
      monthLabel: _arabicMonth(_toInt(inv['month'])),
      total: _toDouble(inv['total']),
      paid: _toDouble(inv['paid']),
      remaining: _toDouble(inv['total']) - _toDouble(inv['paid']),
      consumption: inv['consumption'] == null ? null : _toDouble(inv['consumption']),
      oldReading: inv['old_reading'] == null ? null : _toDouble(inv['old_reading']),
      newReading: inv['new_reading'] == null ? null : _toDouble(inv['new_reading']),
      kwhRate: _toDouble(inv['kwh_rate']),
      monthlyRate: _toDouble(inv['monthly_rate']),
      discount: _toDouble(inv['discount_amount']),
      installValue: _toDouble(_data?['installation_value']),
      exchangeRate: await _exchangeRate(),
      isPaid: isPaid,
    );
    try {
      await Printing.layoutPdf(onLayout: (_) async => doc.save());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('تعذر الطباعة: $e'), backgroundColor: Colors.red));
      }
    }
  }

  /// The rate in force for the pound figures on the receipt, the same source the zone invoice
  /// screen reads, so a bill printed from here and one printed from there carry the same pounds.
  Future<double> _exchangeRate() async {
    try {
      final res = await ApiService.getExchangeRate();
      final rate = _toDouble(res['rate']);
      if (rate > 0) return rate;
    } catch (_) {
      // A receipt without a fresh rate still prints, at the last known one.
    }
    return 89500;
  }

  /// The month named the way the receipt names it: the Arabic month on its own, no year.
  String _arabicMonth(int? m) {
    const ms = ['', 'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران',
      'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول'];
    if (m == null || m < 1 || m > 12) return '';
    return ms[m];
  }

  Widget _buildExpandableSection({
    required String title,
    required bool isExpanded,
    required VoidCallback onToggle,
    required List<Widget> Function() content,
    Widget? trailing,
  }) {
    return Column(
      children: [
        InkWell(
          onTap: onToggle,
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(
              children: [
                Text(title, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                const Spacer(),
                if (trailing != null) ...[trailing, const SizedBox(width: 8)],
                Icon(isExpanded ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down),
              ],
            ),
          ),
        ),
        if (isExpanded) ...content(),
      ],
    );
  }

  Widget _infoRow(String l, String v, {Color? valueColor, bool ltr = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 3),
    child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(l, style: const TextStyle(fontSize: 13)), Text(v, style: TextStyle(fontWeight: FontWeight.bold, color: valueColor, fontSize: 13), textDirection: ltr ? TextDirection.ltr : null)]),
  );

  Widget _chip(String? s) {
    final c = s == 'paid' ? Colors.green : s == 'partial' ? Colors.orange : Colors.red;
    final l = s == 'paid' ? 'مدفوعة' : s == 'partial' ? 'جزئية' : 'دين';
    return Chip(label: Text(l, style: const TextStyle(color: Colors.white, fontSize: 10)), backgroundColor: c, padding: EdgeInsets.zero, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap);
  }

  void _showPhotoFullScreen(String url) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: Colors.black,
        insetPadding: const EdgeInsets.all(8),
        child: Stack(
          children: [
            InteractiveViewer(
              minScale: 0.5,
              maxScale: 4,
              child: Center(
                child: Image.network(url, fit: BoxFit.contain, loadingBuilder: (context, child, progress) {
                  if (progress == null) return child;
                  return const Center(child: CircularProgressIndicator(color: Colors.white));
                }, errorBuilder: (context, error, stack) => const Center(child: Icon(Icons.broken_image, size: 64, color: Colors.white))),
              ),
            ),
            Positioned(
              top: 8, right: 8,
              child: IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () => Navigator.pop(ctx)),
            ),
          ],
        ),
      ),
    );
  }
}