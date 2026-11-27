import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../services/api_service.dart';
import '../widgets/month_year_filter.dart';
import '../widgets/settlement_history.dart';

class CollectorsScreen extends StatefulWidget {
  const CollectorsScreen({super.key});

  @override
  State<CollectorsScreen> createState() => _CollectorsScreenState();
}

class _CollectorsScreenState extends State<CollectorsScreen> {
  List<dynamic> _allCollectors = [];
  bool _loading = true;
  int? _filterMonth;
  int _filterYear = DateTime.now().year;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    try {
      final raw = await ApiService.getCollectors();
      final enriched = await Future.wait(raw.map((c) async {
        try { final s = await ApiService.getCollectorStats(c['id'], month: _filterMonth, year: _filterYear); return {...c, ...s}; } catch (_) { return c; }
      }));
      if (mounted) setState(() { _allCollectors = enriched; _loading = false; });
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  List<dynamic> _getByZone(String zone) =>
      _allCollectors.where((c) => (c['zone'] ?? '').toString() == zone || (c['collector_zone'] ?? '').toString() == zone).toList();

  void _showDetail(Map<String, dynamic> c) {
    final zone = (c['zone'] ?? c['collector_zone'] ?? '').toString();
    final zoneParam = zone == 'الباروك' ? 'barouk' : 'baissour';
    context.push('/admin/$zoneParam/collectors/${c['id']}?name=${Uri.encodeComponent(c['name'] ?? '')}&zone=${Uri.encodeComponent(zone)}&month=${_filterMonth ?? ''}&year=$_filterYear');
  }

  Widget _buildZoneSection(String title, List<dynamic> collectors, Color color) {
    if (collectors.isEmpty) return const SizedBox.shrink();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Row(children: [
          Icon(Icons.location_on, color: color, size: 20),
          const SizedBox(width: 6),
          Text(title, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color)),
          const SizedBox(width: 8),
          Text('(${collectors.length})', style: TextStyle(color: Colors.grey[600])),
        ]),
      ),
      ...collectors.map((c) => _buildCollectorCard(c, color)),
    ]);
  }

  Widget _buildCollectorCard(Map<String, dynamic> c, Color color) {
    final monthCollected = (c['monthCollected'] as num?) ?? (c['collected'] as num?) ?? 0;
    final subs = (c['subscribers'] as List<dynamic>?) ?? [];
    final displaySubs = subs.take(5).toList();
    final remaining = subs.length - 5;
    final openingBalance = (c['openingBalance'] as num?) ?? (c['opening_balance'] as num?) ?? 0;
    final balance = (c['balance'] as num?) ?? 0;
    return GestureDetector(
      onTap: () => _showDetail(c),
      child: Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              CircleAvatar(backgroundColor: color.withAlpha(30), child: Icon(Icons.person, color: color)),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(c['name'] ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                Text(c['zone'] ?? c['collector_zone'] ?? '', style: TextStyle(color: Colors.grey[600], fontSize: 13)),
              ])),
              Text('\$${monthCollected.toStringAsFixed(2)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.green)),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              const Text('الرصيد:', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold)),
              const SizedBox(width: 8),
              Text('\$${balance.toStringAsFixed(2)}',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: balance > 0 ? Colors.red : Colors.green)),
              const Spacer(),
              if (openingBalance > 0)
                Text('افتتاحي: \$${openingBalance.toStringAsFixed(2)}', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
            ]),
            Row(mainAxisAlignment: MainAxisAlignment.end, children: [
              TextButton.icon(
                onPressed: () => _showOpeningBalanceDialog(c),
                icon: const Icon(Icons.tune, size: 16),
                label: const Text('الرصيد الافتتاحي'),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
              ),
              TextButton.icon(
                onPressed: () => _showReceiveDialog(c, settle: false),
                icon: const Icon(Icons.payments, size: 16),
                label: const Text('استلام مبلغ'),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
              ),
              TextButton.icon(
                onPressed: balance > 0 ? () => _showReceiveDialog(c, settle: true) : null,
                icon: const Icon(Icons.done_all, size: 16),
                label: const Text('تسوية'),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
              ),
              TextButton.icon(
                onPressed: () => SettlementHistory.show(
                  context,
                  collectorId: c['id'] as int,
                  collectorName: (c['name'] ?? '').toString(),
                  onChanged: _load,
                ),
                icon: const Icon(Icons.history, size: 16),
                label: const Text('التسويات'),
                style: TextButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 8)),
              ),
            ]),
            const Divider(height: 16),
            Text('جبى من هذا الشهر:', style: TextStyle(fontSize: 13, color: Colors.grey[700])),
            const SizedBox(height: 4),
            if (displaySubs.isEmpty)
              Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text('لا يوجد', style: TextStyle(color: Colors.grey[400], fontSize: 12)))
            else
              ...displaySubs.map((s) => Padding(
                padding: const EdgeInsets.symmetric(vertical: 1),
                child: Row(children: [
                  _statusIcon(s['status'] as String?),
                  const SizedBox(width: 4),
                  Expanded(child: Text(s['name'] ?? '', style: const TextStyle(fontSize: 13))),
                  Text('\$${((s['amount_paid'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                ]),
              )),
            if (remaining > 0)
              Padding(padding: const EdgeInsets.only(top: 2), child: Text('و$remaining آخرين...', style: TextStyle(color: Colors.grey[500], fontSize: 12, fontStyle: FontStyle.italic))),
          ]),
        ),
      ),
    );
  }

  void _showOpeningBalanceDialog(Map<String, dynamic> c) {
    final ctl = TextEditingController(text: ((c['openingBalance'] as num?) ?? (c['opening_balance'] as num?) ?? 0).toStringAsFixed(2));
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
              Text('الجابي: ${c['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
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
                    await ApiService.setCollectorOpeningBalance(c['id'] as int, amount);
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

  void _showReceiveDialog(Map<String, dynamic> c, {required bool settle}) {
    final balance = (c['balance'] as num?) ?? 0;
    final ctl = TextEditingController(text: settle ? '' : '');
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
              Text('الجابي: ${c['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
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
                  labelText: settle ? 'المبلغ المستلم' : 'المبلغ المستلم',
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
                    amount = balance.toDouble();
                  } else {
                    amount = double.tryParse(ctl.text) ?? (settle ? balance.toDouble() : double.nan);
                  }
                  if (amount.isNaN || amount <= 0) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('المبلغ غير صالح'), backgroundColor: Colors.red));
                    return;
                  }
                  setDialogState(() => saving = true);
                  try {
                    final settlementId = await ApiService.receiveFromCollector(c['id'] as int, amount, note: noteCtl.text);
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    _load();
                    _showSettleSnack(amount, settlementId, c, settle);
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

  /// Confirms a تسوية and, for a few seconds, leaves a تراجع wired straight to the row that was
  /// just written. The mistake this is built for is the double tap: two identical rows a second
  /// apart, found while the receipt is still in front of the admin.
  void _showSettleSnack(double amount, int? settlementId, Map<String, dynamic> c, bool settle) {
    final name = (c['name'] ?? '').toString();
    final headline = settle
        ? 'تمت تسوية \$${amount.toStringAsFixed(2)} لـ $name'
        : 'تم تسجيل الاستلام: \$${amount.toStringAsFixed(2)}';
    if (settlementId == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(headline), backgroundColor: Colors.green));
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      duration: const Duration(seconds: 6),
      content: Text(headline),
      backgroundColor: Colors.green,
      action: SnackBarAction(
        label: 'تراجع',
        textColor: Colors.white,
        onPressed: () async {
          try {
            await ApiService.undoCollectorSettlement(c['id'] as int, settlementId);
            _load();
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text('تم استرجاع \$${amount.toStringAsFixed(2)} إلى رصيد $name'),
              backgroundColor: Colors.orange.shade800,
            ));
          } catch (e) {
            if (!mounted) return;
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text(e.toString().replaceFirst('Exception: ', '')),
              backgroundColor: Colors.red,
            ));
          }
        },
      ),
    ));
  }

  Widget _statusIcon(String? status) {
    switch (status) {
      case 'paid': return const Icon(Icons.check_circle, size: 16, color: Colors.green);
      case 'partial': return const Icon(Icons.adjust, size: 16, color: Colors.orange);
      case 'debt': return const Icon(Icons.cancel, size: 16, color: Colors.red);
      default: return const Icon(Icons.help_outline, size: 16, color: Colors.grey);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(textDirection: TextDirection.rtl, child: Scaffold(
      appBar: AppBar(title: const Text('الجباة')),
      body: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 0), child: MonthYearFilter(
          initialMonth: _filterMonth, initialYear: _filterYear,
          onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
        )),
        Expanded(child: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: LayoutBuilder(builder: (ctx, c) {
                if (c.maxWidth >= 600) return _buildDesktop();
                return _buildMobile();
              }),
            )),
      ]),
    ));
  }

  Widget _buildDesktop() {
    final barouk = _getByZone('الباروك');
    final bisour = _getByZone('بيصور');
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        _buildZoneSection('الباروك', barouk, Colors.blue.shade700),
        const SizedBox(height: 16),
        _buildZoneSection('بيصور', bisour, Colors.teal.shade700),
      ]),
    );
  }

  Widget _buildMobile() {
    final barouk = _getByZone('الباروك');
    final bisour = _getByZone('بيصور');
    if (_allCollectors.isEmpty) {
      return const Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(Icons.person_off, size: 64, color: Colors.grey), SizedBox(height: 16), Text('لا يوجد جباة', style: TextStyle(color: Colors.grey))
      ]));
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(8),
      child: Column(children: [
        _buildZoneSection('الباروك', barouk, Colors.blue.shade700),
        _buildZoneSection('بيصور', bisour, Colors.teal.shade700),
      ]),
    );
  }
}


