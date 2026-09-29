import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../widgets/month_year_filter.dart';

class DebtsScreen extends StatefulWidget {
  const DebtsScreen({super.key});

  @override
  State<DebtsScreen> createState() => _DebtsScreenState();
}

class _DebtsScreenState extends State<DebtsScreen> {
  List<dynamic> _debts = [];
  bool _loading = true;
  double _totalDebt = 0;
  String? _filterZone;
  String? _filterNeighborhood;
  int? _filterMonth;
  int _filterYear = lebanonNow.year;
  final _searchController = TextEditingController();
  String _searchQuery = '';

  @override
  void initState() { super.initState(); _load(); }

  @override
  void dispose() { _searchController.dispose(); super.dispose(); }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final data = await ApiService.getDebts(zone: _filterZone, month: _filterMonth, year: _filterYear);
      if (mounted) setState(() {
        _debts = (data['debts'] as List<dynamic>?) ?? [];
        _totalDebt = ((data['total'] as num?) ?? 0).toDouble();
        _loading = false;
      });
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  List<String> get _neighborhoods {
    final set = <String>{};
    for (final d in _debts) {
      final n = d['neighborhood'] as String? ?? '';
      if (n.isNotEmpty) {
        final base = n.split(RegExp(r'[/\\]')).first.trim();
        if (base.isNotEmpty) set.add(base);
      }
    }
    final list = set.toList();
    list.sort();
    return list;
  }

  String _baseNeighborhood(dynamic d) =>
    ((d['neighborhood'] as String? ?? '').split(RegExp(r'[/\\]')).first).trim();

  bool _matchesNeighborhood(dynamic d) {
    if (_filterNeighborhood == null || _filterNeighborhood!.isEmpty) return true;
    return _baseNeighborhood(d) == _filterNeighborhood;
  }

  bool _matchesSearch(dynamic d) {
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return true;
    final name = ((d['subscriber_name'] as String? ?? '') + ' ' + (d['neighborhood'] as String? ?? '')).toLowerCase();
    return name.contains(q);
  }

  bool _isFrozen(dynamic d) => (d['is_active'] as num?)?.toInt() == 0;

  List<dynamic> get _activeDebts => _debts.where((d) => !_isFrozen(d) && _matchesNeighborhood(d) && _matchesSearch(d)).toList();
  List<dynamic> get _frozenDebts => _debts.where((d) => _isFrozen(d) && _matchesNeighborhood(d) && _matchesSearch(d)).toList();

  Future<void> _settle(int id) async {
    final confirm = await showDialog<bool>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
      title: const Text('تسوية الدين'),
      content: const Text('هل أنت متأكد من تسوية هذا الدين بالكامل؟'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تسوية'))],
    )));
    if (confirm != true) return;
    try { await ApiService.settleDebt(id); if (!mounted) return; ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تسوية الدين'), backgroundColor: Colors.green)); _load(); }
    catch (e) { if (!mounted) return; ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red)); }
  }

  Future<void> _partialSettle(int id, double currentAmount) async {
    final amountCtl = TextEditingController();
    final result = await showDialog<double>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
      title: const Text('تسوية جزئية'),
      content: TextField(
        controller: amountCtl, keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: 'المبلغ (الحد الأقصى: \$${currentAmount.toStringAsFixed(2)})', border: const OutlineInputBorder()),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        ElevatedButton(onPressed: () {
          final amt = double.tryParse(amountCtl.text);
          if (amt == null || amt <= 0 || amt > currentAmount) {
            ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('مبلغ غير صالح'), backgroundColor: Colors.red));
            return;
          }
          Navigator.pop(ctx, amt);
        }, child: const Text('تسوية')),
      ],
    )));
    if (result == null) return;
    try { await ApiService.partialSettleDebt(id, result); if (!mounted) return; ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تمت التسوية الجزئية'), backgroundColor: Colors.green)); _load(); }
    catch (e) { if (!mounted) return; ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red)); }
  }

  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('الديون')),
    body: _loading ? const Center(child: CircularProgressIndicator()) : RefreshIndicator(onRefresh: _load, child: Column(children: [
      Card(margin: const EdgeInsets.all(12), color: Colors.red[50], child: Padding(padding: const EdgeInsets.all(16), child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        const Text('إجمالي الديون غير المسوّاة:', style: TextStyle(fontSize: 16)),
        Text('\$${_totalDebt.toStringAsFixed(2)}', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: Colors.red)),
      ]))),
      Padding(padding: const EdgeInsets.fromLTRB(12, 4, 12, 4), child: MonthYearFilter(
        initialMonth: _filterMonth, initialYear: _filterYear,
        onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
      )),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 12), child: Wrap(spacing: 8, runSpacing: 8, children: [
        SizedBox(width: 120, child: DropdownButtonFormField<String?>(initialValue: _filterZone, decoration: const InputDecoration(labelText: 'المنطقة', border: OutlineInputBorder(), isDense: true),
          items: const [
            DropdownMenuItem<String?>(value: null, child: Text('الكل')),
            DropdownMenuItem<String?>(value: 'الباروك', child: Text('الباروك')),
            DropdownMenuItem<String?>(value: 'بيصور', child: Text('بيصور')),
          ], onChanged: (v) { _filterZone = v; _load(); })),
        SizedBox(width: 140, child: DropdownButtonFormField<String?>(initialValue: _filterNeighborhood, decoration: const InputDecoration(labelText: 'الحي', border: OutlineInputBorder(), isDense: true),
          items: [
            const DropdownMenuItem<String?>(value: null, child: Text('الكل')),
            ..._neighborhoods.map((n) => DropdownMenuItem<String?>(value: n, child: Text(n))),
          ], onChanged: (v) => setState(() => _filterNeighborhood = v))),
      ])),
      Padding(padding: const EdgeInsets.fromLTRB(12, 8, 12, 0), child: TextField(
        controller: _searchController,
        onChanged: (v) => setState(() => _searchQuery = v),
        decoration: InputDecoration(
          hintText: 'ابحث بالاسم أو الحي...',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _searchQuery.isNotEmpty
              ? IconButton(icon: const Icon(Icons.clear), onPressed: () { _searchController.clear(); setState(() => _searchQuery = ''); })
              : null,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          filled: true, fillColor: Colors.grey[100], isDense: true,
        ),
      )),
      Expanded(child: LayoutBuilder(builder: (ctx, c) {
        if (c.maxWidth >= 600) return _buildDesktop();
        return _buildMobile();
      })),
    ])),
  ));

  Widget _buildDesktop() {
    if (_activeDebts.isEmpty && _frozenDebts.isEmpty) return const Center(child: Text('لا توجد ديون مفتوحة', style: TextStyle(color: Colors.grey)));
    return ListView(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8), children: [
      if (_frozenDebts.isNotEmpty) ...[
        _sectionHeader('مجمّدون (${_frozenDebts.length})', Colors.orange),
        Card(margin: const EdgeInsets.only(bottom: 16), color: Colors.orange[50], child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: _buildTable(_frozenDebts))),
      ],
      _sectionHeader('نشطون (${_activeDebts.length})', Colors.blue),
      if (_activeDebts.isEmpty)
        const Padding(padding: EdgeInsets.only(top: 32), child: Center(child: Text('لا توجد ديون مفتوحة', style: TextStyle(color: Colors.grey))))
      else
        Card(child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: _buildTable(_activeDebts))),
    ]);
  }

  Widget _buildTable(List<dynamic> list) {
    return DataTable(columns: const [
      DataColumn(label: Text('المشترك')), DataColumn(label: Text('المنطقة')), DataColumn(label: Text('الحي')), DataColumn(label: Text('الجابي')),
      DataColumn(label: Text('المبلغ')), DataColumn(label: Text('الشهر الأصلي')), DataColumn(label: Text('مضى عليه')), DataColumn(label: Text('إجمالي متراكم')), DataColumn(label: Text('')),
    ], rows: list.map((d) => DataRow(cells: [
      DataCell(Text(d['subscriber_name'] ?? '')), DataCell(Text(d['zone'] ?? '')), DataCell(Text(_baseNeighborhood(d))), DataCell(Text(d['collector_name'] ?? '')),
      DataCell(Text('\$${((d['amount'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.red))),
      DataCell(Text('${d['original_month']}/${d['original_year']}')),
      DataCell(Text('${d['months_passed'] ?? 0} شهر')),
      DataCell(Text('\$${((d['total_accumulated'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold))),
      DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
        ElevatedButton(onPressed: () => _settle(d['id']), child: const Text('تسوية'), style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: Size.zero)),
        const SizedBox(width: 4),
        TextButton(onPressed: () => _partialSettle(d['id'], ((d['amount'] as num?) ?? 0).toDouble()), child: const Text('جزئي', style: TextStyle(fontSize: 11)), style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4), minimumSize: Size.zero)),
      ])),
    ])).toList());
  }

  Widget _sectionHeader(String title, Color color) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 6),
      child: Row(children: [
        Container(width: 4, height: 16, color: color),
        const SizedBox(width: 6),
        Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
      ]),
    );
  }

  Widget _buildMobile() {
    if (_activeDebts.isEmpty && _frozenDebts.isEmpty) return const Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(Icons.check_circle, size: 64, color: Colors.green), SizedBox(height: 16), Text('لا توجد ديون مفتوحة', style: TextStyle(color: Colors.grey))
    ]));
    final items = <Widget>[];
    if (_frozenDebts.isNotEmpty) {
      items.add(_sectionHeader('مجمّدون (${_frozenDebts.length})', Colors.orange));
      for (final d in _frozenDebts) items.add(_buildDebtCard(d, frozen: true));
    }
    items.add(_sectionHeader('نشطون (${_activeDebts.length})', Colors.blue));
    if (_activeDebts.isEmpty) {
      items.add(const Padding(padding: EdgeInsets.only(top: 24), child: Center(child: Text('لا توجد ديون مفتوحة', style: TextStyle(color: Colors.grey)))));
    } else {
      for (final d in _activeDebts) items.add(_buildDebtCard(d));
    }
    return ListView(padding: const EdgeInsets.all(12), children: items);
  }

  Widget _buildDebtCard(dynamic d, {bool frozen = false}) {
    return Card(margin: const EdgeInsets.only(bottom: 8), color: frozen ? Colors.orange[50] : null, child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Row(children: [
            if (frozen) ...[
              const Icon(Icons.ac_unit, size: 16, color: Colors.orange),
              const SizedBox(width: 4),
            ],
            Text(d['subscriber_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
          ]),
          Text('\$${((d['amount'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold, fontSize: 15)),
        ]),
        const SizedBox(height: 4),
        Text('${d['collector_name'] ?? ''} | ${d['zone'] ?? ''}${_baseNeighborhood(d).isNotEmpty ? ' | ${_baseNeighborhood(d)}' : ''}', style: TextStyle(color: Colors.grey[600], fontSize: 13)),
        const SizedBox(height: 4),
        Row(children: [
          Text('الأصلي: ${d['original_month']}/${d['original_year']}', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
          const SizedBox(width: 12),
          Text('مضى: ${d['months_passed'] ?? 0} شهر', style: TextStyle(fontSize: 12, color: Colors.grey[600])),
          const SizedBox(width: 12),
          Text('المتراكم: \$${((d['total_accumulated'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold)),
        ]),
        const SizedBox(height: 8),
        Row(mainAxisAlignment: MainAxisAlignment.end, children: [
          ElevatedButton(onPressed: () => _settle(d['id']), child: const Text('تسوية'), style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 12))),
          const SizedBox(width: 8),
          TextButton(onPressed: () => _partialSettle(d['id'], ((d['amount'] as num?) ?? 0).toDouble()), child: const Text('تسوية جزئية', style: TextStyle(fontSize: 12))),
        ]),
      ]),
    ));
  }
}