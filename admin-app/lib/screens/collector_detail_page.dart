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
      if (mounted) setState(() { _stats = stats; _subscribers = (stats['subscribers'] as List<dynamic>?) ?? []; _loading = false; });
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
        ]),
      )),
      const SizedBox(height: 12),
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
