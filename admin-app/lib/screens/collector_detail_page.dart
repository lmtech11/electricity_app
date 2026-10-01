import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../services/api_service.dart';
import '../widgets/month_year_filter.dart';

class CollectorDetailPage extends StatefulWidget {
  final int collectorId;
  final String collectorName;
  final String zone;
  final int? month;
  final int? year;

  const CollectorDetailPage({
    super.key,
    required this.collectorId,
    required this.collectorName,
    required this.zone,
    this.month,
    this.year,
  });

  @override
  State<CollectorDetailPage> createState() => _CollectorDetailPageState();
}

class _CollectorDetailPageState extends State<CollectorDetailPage> {
  List<dynamic> _subscribers = [];
  List<dynamic> _receipts = [];
  Map<String, dynamic>? _stats;
  bool _loading = true;
  int? _filterMonth;
  int _filterYear = DateTime.now().year;

  @override
  void initState() {
    super.initState();
    _filterMonth = widget.month;
    _filterYear = widget.year ?? DateTime.now().year;
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final stats = await ApiService.getCollectorStats(widget.collectorId, month: _filterMonth, year: _filterYear);
      if (mounted) setState(() { _stats = stats; _subscribers = (stats['subscribers'] as List<dynamic>?) ?? []; _receipts = (stats['receipts'] as List<dynamic>?) ?? []; _loading = false; });
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(textDirection: TextDirection.rtl, child: Scaffold(
      appBar: AppBar(title: Text(widget.collectorName.isEmpty ? 'تفاصيل الجابي' : widget.collectorName)),
      body: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 0), child: MonthYearFilter(
          initialMonth: _filterMonth, initialYear: _filterYear,
          onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
        )),
        Expanded(child: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(onRefresh: _load, child: _buildContent())),
      ]),
    ));
  }

  /// The invoice / old-debt / total lines for one receipt, worded as on the customer's receipt.
  /// Empty for a receipt that paid one thing only, so nothing extra is shown then.
  List<String> _receiptBreakdown(Map<String, dynamic> r) {
    double n(String k) => ((r[k] as num?) ?? 0).toDouble();
    final invoice = n('invoice_paid');
    final debt = n('debt_paid');
    final total = n('amount');
    // Only worth itemising when the money covered more than the invoice.
    if (debt <= 0.005 || invoice + debt <= 0.005) return const [];
    return [
      'المبلغ المستحق (فاتورة): \$${invoice.toStringAsFixed(2)}',
      'دين قديم: \$${debt.toStringAsFixed(2)}',
      'المجموع: \$${total.toStringAsFixed(2)}',
    ];
  }

  Widget _buildContent() {
    final stats = _stats;
    return ListView(padding: const EdgeInsets.all(16), children: [
      if (stats != null) Card(child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(widget.collectorName, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold)),
          const Divider(),
          _infoRow('المنطقة', widget.zone),
          _infoRow('عدد المشتركين في المنطقة', '${stats['subscriberCount'] ?? 0}'),
          _infoRow('القراءات هذا الشهر', '${stats['readingCount'] ?? 0}'),
          _infoRow('إجمالي الفواتير', '\$${((stats['monthTotal'] as num?) ?? 0).toStringAsFixed(2)}'),
          _infoRow('المحصّل', '\$${((stats['monthCollected'] as num?) ?? 0).toStringAsFixed(2)}', valueColor: Colors.green),
          _infoRow('المتبقي', '\$${((stats['monthRemaining'] as num?) ?? 0).toStringAsFixed(2)}', valueColor: Colors.red),
          _infoRow('إجمالي الديون', '\$${((stats['debtTotal'] as num?) ?? 0).toStringAsFixed(2)}', valueColor: Colors.red),
          const Divider(),
          _infoRow('الرصيد الافتتاحي', '\$${((stats['openingBalance'] as num?) ?? 0).toStringAsFixed(2)}'),
          _infoRow('الإجمالي المحصّل (كل الوقت)', '\$${((stats['collectedTotal'] as num?) ?? 0).toStringAsFixed(2)}', valueColor: Colors.green),
          _infoRow('المستلم منه', '\$${((stats['receivedTotal'] as num?) ?? 0).toStringAsFixed(2)}', valueColor: Colors.green),
          _infoRow('الرصيد الحالي', '\$${((stats['balance'] as num?) ?? 0).toStringAsFixed(2)}',
              valueColor: ((stats['balance'] as num?) ?? 0) > 0 ? Colors.red : Colors.green),
          const SizedBox(height: 8),
          Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            TextButton.icon(
              onPressed: () => _showOpeningBalanceDialog(),
              icon: const Icon(Icons.tune, size: 16),
              label: const Text('الرصيد الافتتاحي'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
            ),
            TextButton.icon(
              onPressed: () => _showReceiveDialog(settle: false),
              icon: const Icon(Icons.payments, size: 16),
              label: const Text('استلام مبلغ'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
            ),
            TextButton.icon(
              onPressed: ((stats['balance'] as num?) ?? 0) > 0 ? () => _showReceiveDialog(settle: true) : null,
              icon: const Icon(Icons.done_all, size: 16),
              label: const Text('تسوية'),
              style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
            ),
          ]),
        ]),
      )),
      const SizedBox(height: 12),
      Text('السندات التي أغلقها هذا الحساب (${_receipts.length})', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      const SizedBox(height: 4),
      Text('المحصل هو من أغلق السند، حتى لو أخذ القراءة غيره.', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
      const SizedBox(height: 8),
      if (_receipts.isEmpty)
        const Center(child: Padding(padding: EdgeInsets.symmetric(vertical: 12), child: Text('لا توجد سندات مغلقة', style: TextStyle(color: Colors.grey))))
      else
        ..._receipts.map((r) => Card(margin: const EdgeInsets.symmetric(vertical: 3), child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text('${r['subscriber_name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14))),
              Text('\$${((r['amount'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.green)),
            ]),
            const SizedBox(height: 4),
            Row(children: [
              if ((r['meter_number'] ?? '') != '') Text('العداد: ${r['meter_number']}', style: const TextStyle(fontSize: 12, color: Colors.black54)),
              const Spacer(),
              Text(r['paid_at']?.toString() ?? '', style: const TextStyle(fontSize: 11, color: Colors.black38)),
            ]),
            if ((r['note'] ?? '') != '') Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Text(r['note'].toString(), style: const TextStyle(fontSize: 11, color: Colors.black54, fontStyle: FontStyle.italic)),
            ),
            // The same split the customer sees on the printed receipt, so the office can tell
            // what each collection covered without opening the invoice.
            if (_receiptBreakdown(r).isNotEmpty) Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: _receiptBreakdown(r).map((l) => Text(l, style: const TextStyle(fontSize: 11, color: Colors.black54))).toList(),
              ),
            ),
          ],
        )))),
      const SizedBox(height: 16),
      Text('المشتركون الذين جبى منهم هذا الشهر (${_subscribers.length})', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
      const SizedBox(height: 8),
      if (_subscribers.isEmpty)
        const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('لا يوجد مشتركون لهذا الشهر')))
      else
        ..._subscribers.map((s) => Card(margin: const EdgeInsets.symmetric(vertical: 3), child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              _statusIcon(s['status'] as String?),
              const SizedBox(width: 6),
              Expanded(child: Text(s['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14))),
              Text('\$${((s['amount_paid'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Colors.green)),
            ]),
            const SizedBox(height: 4),
            Row(children: [
              Text('المستحق: \$${((s['amount_due'] as num?) ?? 0).toStringAsFixed(2)}', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
              const SizedBox(width: 16),
              Expanded(child: Text(
                s['reading_date']?.toString() ?? '',
                textAlign: TextAlign.end,
                style: TextStyle(fontSize: 11, color: Colors.grey[400]),
              )),
            ]),
          ],
        )))),
    ]);
  }

  void _showOpeningBalanceDialog() {
    final ctl = TextEditingController(text: ((_stats?['openingBalance'] as num?) ?? 0).toStringAsFixed(2));
    bool saving = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('الرصيد الافتتاحي'),
            content: Column(mainAxisSize: MainAxisSize.min, children: [
              Text('الجابي: ${widget.collectorName}', style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 12),
              TextField(
                controller: ctl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(labelText: 'المبلغ بالدولار', prefixText: '\$ ', border: OutlineInputBorder()),
              ),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton(
                onPressed: saving ? null : () async {
                  final amount = double.tryParse(ctl.text);
                  if (amount == null || amount < 0) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('المبلغ غير صالح'), backgroundColor: Colors.red));
                    return;
                  }
                  setDialogState(() => saving = true);
                  try {
                    await ApiService.setCollectorOpeningBalance(widget.collectorId, amount);
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    _load();
                  } catch (e) {
                    setDialogState(() => saving = false);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
                  }
                },
                child: saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Text('حفظ'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showReceiveDialog({required bool settle}) {
    final balance = ((_stats?['balance'] as num?) ?? 0).toDouble();
    final ctl = TextEditingController();
    final noteCtl = TextEditingController();
    bool saving = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(settle ? 'تسوية الرصيد' : 'استلام مبلغ من الجابي'),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('الجابي: ${widget.collectorName}', style: const TextStyle(fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              Row(children: [
                const Text('الرصيد الحالي:', style: TextStyle(fontSize: 14)),
                const SizedBox(width: 8),
                Text('\$${balance.toStringAsFixed(2)}', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Colors.red)),
              ]),
              const SizedBox(height: 16),
              TextField(
                controller: ctl,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: 'المبلغ المستلم',
                  hintText: settle ? balance.toStringAsFixed(2) : null,
                  prefixText: '\$ ',
                  border: const OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteCtl,
                decoration: const InputDecoration(labelText: 'ملاحظة (اختياري)', border: OutlineInputBorder()),
              ),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton(
                onPressed: saving ? null : () async {
                  double amount;
                  if (settle && ctl.text.trim().isEmpty) {
                    amount = balance;
                  } else {
                    amount = double.tryParse(ctl.text) ?? (settle ? balance : double.nan);
                  }
                  if (amount.isNaN || amount <= 0) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('المبلغ غير صالح'), backgroundColor: Colors.red));
                    return;
                  }
                  setDialogState(() => saving = true);
                  try {
                    await ApiService.receiveFromCollector(widget.collectorId, amount, note: noteCtl.text);
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    _load();
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('تم تسجيل الاستلام: \$${amount.toStringAsFixed(2)}'), backgroundColor: Colors.green));
                  } catch (e) {
                    setDialogState(() => saving = false);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
                  }
                },
                child: saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : Text(settle ? 'تسوية' : 'استلام'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _infoRow(String l, String v, {Color? valueColor}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(l), Text(v, style: TextStyle(fontWeight: FontWeight.bold, color: valueColor))]),
  );

  Widget _statusIcon(String? status) {
    switch (status) {
      case 'paid': return const Icon(Icons.check_circle, size: 16, color: Colors.green);
      case 'partial': return const Icon(Icons.adjust, size: 16, color: Colors.orange);
      case 'debt': return const Icon(Icons.cancel, size: 16, color: Colors.red);
      default: return const Icon(Icons.help_outline, size: 16, color: Colors.grey);
    }
  }
}
