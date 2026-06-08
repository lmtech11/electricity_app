import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../services/api_service.dart';
import '../widgets/month_year_filter.dart';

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
              Text('\$${monthCollected.toStringAsFixed(0)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.green)),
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
                  Text('\$${((s['amount_paid'] as num?) ?? 0).toStringAsFixed(0)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                ]),
              )),
            if (remaining > 0)
              Padding(padding: const EdgeInsets.only(top: 2), child: Text('و$remaining آخرين...', style: TextStyle(color: Colors.grey[500], fontSize: 12, fontStyle: FontStyle.italic))),
          ]),
        ),
      ),
    );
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


