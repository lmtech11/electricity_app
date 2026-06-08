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
  int? _filterMonth;
  int _filterYear = lebanonNow.year;

  @override
  void initState() { super.initState(); _load(); }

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
      Padding(padding: const EdgeInsets.fromLTRB(12, 4, 12, 0), child: MonthYearFilter(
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
      ])),
      Expanded(child: LayoutBuilder(builder: (ctx, c) {
        if (c.maxWidth >= 600) return _buildDesktop();
        return _buildMobile();
      })),
    ])),
  ));

  Widget _buildDesktop() {
    if (_debts.isEmpty) return const Center(child: Text('لا توجد ديون مفتوحة', style: TextStyle(color: Colors.grey)));
    return Card(margin: const EdgeInsets.symmetric(horizontal: 16), child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: DataTable(columns: const [
      DataColumn(label: Text('المشترك')), DataColumn(label: Text('المنطقة')), DataColumn(label: Text('الجابي')),
      DataColumn(label: Text('المبلغ')), DataColumn(label: Text('الشهر الأصلي')), DataColumn(label: Text('مضى عليه')), DataColumn(label: Text('إجمالي متراكم')), DataColumn(label: Text('')),
    ], rows: _debts.map((d) => DataRow(cells: [
      DataCell(Text(d['subscriber_name'] ?? '')), DataCell(Text(d['zone'] ?? '')), DataCell(Text(d['collector_name'] ?? '')),
      DataCell(Text('\$${((d['amount'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.red))),
      DataCell(Text('${d['original_month']}/${d['original_year']}')),
      DataCell(Text('${d['months_passed'] ?? 0} شهر')),
      DataCell(Text('\$${((d['total_accumulated'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold))),
      DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
        ElevatedButton(onPressed: () => _settle(d['id']), child: const Text('تسوية'), style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 8), minimumSize: Size.zero)),
        const SizedBox(width: 4),
        TextButton(onPressed: () => _partialSettle(d['id'], ((d['amount'] as num?) ?? 0).toDouble()), child: const Text('جزئي', style: TextStyle(fontSize: 11)), style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4), minimumSize: Size.zero)),
      ])),
    ])).toList())));
  }

  Widget _buildMobile() {
    if (_debts.isEmpty) return const Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(Icons.check_circle, size: 64, color: Colors.green), SizedBox(height: 16), Text('لا توجد ديون مفتوحة', style: TextStyle(color: Colors.grey))
    ]));
    return ListView.builder(padding: const EdgeInsets.all(12), itemCount: _debts.length, itemBuilder: (ctx, i) {
      final d = _debts[i];
      return Card(child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            Text(d['subscriber_name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
            Text('\$${((d['amount'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold, fontSize: 15)),
          ]),
          const SizedBox(height: 4),
          Text('${d['collector_name'] ?? ''} | ${d['zone'] ?? ''}', style: TextStyle(color: Colors.grey[600], fontSize: 13)),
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
    });
  }
}
