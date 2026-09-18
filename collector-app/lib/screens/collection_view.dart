import 'package:flutter/material.dart';
import '../models/subscriber.dart';
import '../services/api_service.dart';
import 'collect_screen.dart';

class CollectionView extends StatefulWidget {
  final String zone;
  final String neighborhood;
  const CollectionView({super.key, required this.zone, required this.neighborhood});

  @override
  State<CollectionView> createState() => CollectionViewState();
}

class CollectionViewState extends State<CollectionView> {
  List<dynamic> _invoices = [];
  Map<String, dynamic>? _summary;
  bool _loading = true;
  String? _error;
  String? _statusFilter;
  int _month = DateTime.now().month;
  int _year = DateTime.now().year;

  @override
  void initState() { super.initState(); load(); }

  Future<void> load() async {
    if (!mounted) return;
    setState(() { _loading = true; _error = null; _invoices = []; _summary = null; });
    try {
      final data = await ApiService.getInvoices(
        zone: widget.zone,
        month: _month,
        year: _year,
        neighborhood: widget.neighborhood.isNotEmpty ? widget.neighborhood : null,
        status: _statusFilter,
      );
      if (!mounted) return;
      setState(() {
        _summary = data['summary'] as Map<String, dynamic>?;
        _invoices = (data['invoices'] as List<dynamic>?) ?? [];
        _loading = false;
        _error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = e.toString().replaceFirst('Exception: ', ''); _invoices = []; });
    }
  }

  void _openCollect(dynamic inv) {
    final sub = Subscriber(
      id: (inv['subscriber_id'] as num).toInt(),
      name: (inv['subscriber_name'] ?? '').toString(),
      zone: (inv['zone'] ?? widget.zone).toString(),
      ampere: (inv['ampere'] as String? ?? '0A'),
      meterNumber: (inv['meter_number'] ?? '').toString(),
      monthlyRate: (inv['total'] as num?)?.toDouble() ?? 0,
    );
    Navigator.push(context, MaterialPageRoute(
      builder: (_) => CollectScreen(
        subscriber: sub,
        month: (inv['month'] as num?)?.toInt() ?? _month,
        year: (inv['year'] as num?)?.toInt() ?? _year,
      ),
    )).then((_) => load());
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
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          child: _buildSummaryRow(),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: _buildStatusTabs(),
        ),
        Expanded(child: _invoices.isEmpty
            ? const Center(child: Text('لا توجد فواتير لهذا الشهر في حيّك', style: TextStyle(color: Colors.grey)))
            : ListView.builder(
                padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
                itemCount: _invoices.length,
                itemBuilder: (ctx, i) => _buildInvoiceCard(_invoices[i]),
              )),
      ]),
    );
  }

  Widget _buildSummaryRow() {
    int cnt(dynamic s, String k) => ((s as Map<String, dynamic>?)?[k] as num?)?.toInt() ?? 0;
    return Row(children: [
      Expanded(child: _summaryCard('مدفوعة', Colors.green, cnt(_summary?['paid'], 'count'))),
      const SizedBox(width: 6),
      Expanded(child: _summaryCard('جزئية', Colors.orange, cnt(_summary?['partial'], 'count'))),
      const SizedBox(width: 6),
      Expanded(child: _summaryCard('غير مدفوعة', Colors.red, cnt(_summary?['unpaid'], 'count'))),
    ]);
  }

  Widget _summaryCard(String title, Color color, int count) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(8), border: Border.all(color: color.withOpacity(0.4))),
      child: Column(children: [
        Text(title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: color)),
        const SizedBox(height: 2),
        Text('$count', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color)),
      ]),
    );
  }

  Widget _buildStatusTabs() {
    final tabs = [
      ('الكل', null),
      ('مدفوعة', 'paid'),
      ('جزئية', 'partial'),
      ('غير مدفوعة', 'debt'),
    ];
    return Row(children: tabs.map((t) {
      final selected = _statusFilter == t.$2;
      return Expanded(child: GestureDetector(
        onTap: () { setState(() => _statusFilter = t.$2); load(); },
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: selected ? const Color(0xFF0D47A1) : Colors.grey[100],
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: selected ? const Color(0xFF0D47A1) : Colors.grey[300]!),
          ),
          child: Text(t.$1, textAlign: TextAlign.center, style: TextStyle(
            fontSize: 12, fontWeight: FontWeight.bold, color: selected ? Colors.white : Colors.grey[600],
          )),
        ),
      ));
    }).toList());
  }

  Widget _buildInvoiceCard(dynamic inv) {
    final status = (inv['status'] ?? '').toString();
    final total = (inv['total'] as num?)?.toDouble() ?? 0;
    final paid = (inv['paid'] as num?)?.toDouble() ?? 0;
    final remaining = total - paid;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Expanded(child: Text(inv['subscriber_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15))),
            _statusBadge(status),
          ]),
          const SizedBox(height: 2),
          if ((inv['meter_number'] ?? '').toString().isNotEmpty)
            Text('عداد: ${inv['meter_number']}', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
          const Divider(height: 12),
          Row(children: [
            Expanded(child: _amountCol('الإجمالي', total, Colors.black)),
            Expanded(child: _amountCol('المدفوع', paid, Colors.green)),
            Expanded(child: _amountCol('المتبقي', remaining, remaining > 0 ? Colors.red : Colors.grey)),
          ]),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () => _openCollect(inv),
              icon: const Icon(Icons.monetization_on, size: 18),
              label: Text(remaining > 0 ? 'جباية / دفع' : 'عرض السند'),
              style: ElevatedButton.styleFrom(
                backgroundColor: remaining > 0 ? const Color(0xFF0D47A1) : Colors.green,
                foregroundColor: Colors.white,
              ),
            ),
          ),
        ]),
      ),
    );
  }

  Widget _amountCol(String label, double amount, Color color) {
    return Column(children: [
      Text(label, style: TextStyle(fontSize: 10, color: Colors.grey[600])),
      Text('\$${amount.toStringAsFixed(0)}', style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
    ]);
  }

  Widget _statusBadge(String status) {
    final map = <String, List<dynamic>>{
      'paid': ['مدفوعة', Colors.green],
      'partial': ['جزئية', Colors.orange],
      'debt': ['غير مدفوعة', Colors.red],
    };
    final entry = map[status] ?? [status, Colors.grey];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: (entry[1] as Color).withOpacity(0.15), borderRadius: BorderRadius.circular(12)),
      child: Text(entry[0] as String, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: entry[1] as Color)),
    );
  }
}