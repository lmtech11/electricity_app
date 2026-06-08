import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../widgets/month_year_filter.dart';

double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;

class ZoneExpenses extends StatefulWidget {
  final String zoneName;
  const ZoneExpenses({super.key, required this.zoneName});

  @override
  State<ZoneExpenses> createState() => _ZoneExpensesState();
}

class _ZoneExpensesState extends State<ZoneExpenses> {
  List<dynamic> _fuelEntries = [];
  List<dynamic> _oilChanges = [];
  Map<String, dynamic>? _summary;
  Map<String, dynamic>? _settings;
  bool _loading = true;
  int? _filterMonth;
  int _filterYear = DateTime.now().year;

  String get _arabicZone => _arabicZone == 'barouk' ? 'الباروك' : _arabicZone == 'baissour' ? 'بيصور' : _arabicZone;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        ApiService.getFuelEntries(_arabicZone, month: _filterMonth, year: _filterYear),
        ApiService.getOilChanges(_arabicZone, month: _filterMonth, year: _filterYear),
        ApiService.getExpenseSettings(_arabicZone),
        if (_filterMonth != null)
          ApiService.getExpenseSummary(_arabicZone, month: _filterMonth!, year: _filterYear)
        else
          Future.value(<String, dynamic>{'total_fuel_cost': 0, 'total_oil_cost': 0, 'total_expenses': 0}),
      ]);
      if (mounted) setState(() {
        _fuelEntries = results[0] as List<dynamic>;
        _oilChanges = results[1] as List<dynamic>;
        _settings = results[2] as Map<String, dynamic>;
        _summary = results[3] as Map<String, dynamic>;
        _loading = false;
      });
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  void _showFuelDialog() {
    final litersCtrl = TextEditingController();
    final priceCtrl = TextEditingController(text: _toDouble(_settings?['fuel_price_per_liter']).toStringAsFixed(2));
    final dateCtrl = TextEditingController(text: '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}');
    final notesCtrl = TextEditingController();
    double total = 0;

    setState(() {});

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('إضافة مازوت'),
            content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: litersCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'عدد اللترات', border: OutlineInputBorder()),
                onChanged: (_) => setDialogState(() {
                  total = _toDouble(litersCtrl.text) * _toDouble(priceCtrl.text);
                }),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: priceCtrl,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'سعر الليتر', border: OutlineInputBorder(), prefixText: '\$ '),
                onChanged: (_) => setDialogState(() {
                  total = _toDouble(litersCtrl.text) * _toDouble(priceCtrl.text);
                }),
              ),
              const SizedBox(height: 4),
              Text('(مأخوذ تلقائياً من الإعداد، يمكن تعديله)', style: TextStyle(fontSize: 11, color: Colors.grey[500])),
              const SizedBox(height: 12),
              Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                const Text('الإجمالي:', style: TextStyle(fontWeight: FontWeight.bold)),
                Text('\$${total.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0D47A1))),
              ]),
              const SizedBox(height: 12),
              TextField(
                controller: dateCtrl,
                decoration: const InputDecoration(labelText: 'التاريخ (YYYY-MM-DD)', border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: notesCtrl,
                decoration: const InputDecoration(labelText: 'ملاحظات', border: OutlineInputBorder()),
              ),
            ])),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton(onPressed: () async {
                if (litersCtrl.text.isEmpty || priceCtrl.text.isEmpty) return;
                try {
                  await ApiService.addFuelEntry(_arabicZone, {
                    'liters': double.parse(litersCtrl.text),
                    'price_per_liter': double.parse(priceCtrl.text),
                    'date': dateCtrl.text,
                    'notes': notesCtrl.text,
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  _load();
                } catch (e) {
                  if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ: $e')));
                }
              }, child: const Text('حفظ')),
            ],
          ),
        ),
      ),
    );
  }

  void _showOilDialog() {
    final costCtrl = TextEditingController();
    final dateCtrl = TextEditingController(text: '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}');
    final notesCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة تغيير زيت'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: costCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'التكلفة', border: OutlineInputBorder(), prefixText: '\$ '),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: dateCtrl,
              decoration: const InputDecoration(labelText: 'التاريخ (YYYY-MM-DD)', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: notesCtrl,
              decoration: const InputDecoration(labelText: 'ملاحظات', border: OutlineInputBorder()),
            ),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () async {
              if (costCtrl.text.isEmpty) return;
              try {
                await ApiService.addOilChange(_arabicZone, {
                  'cost': double.parse(costCtrl.text),
                  'date': dateCtrl.text,
                  'notes': notesCtrl.text,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              } catch (e) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ: $e')));
              }
            }, child: const Text('حفظ')),
          ],
        ),
      ),
    );
  }

  void _showPriceEditDialog() {
    final ctrl = TextEditingController(text: _toDouble(_settings?['fuel_price_per_liter']).toStringAsFixed(2));
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تعديل سعر الليتر'),
          content: TextField(
            controller: ctrl,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'سعر الليتر', border: OutlineInputBorder(), prefixText: '\$ '),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () async {
              final price = double.tryParse(ctrl.text);
              if (price == null || price < 0) return;
              try {
                await ApiService.updateFuelPrice(_arabicZone, price);
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              } catch (e) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ: $e')));
              }
            }, child: const Text('حفظ')),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: Scaffold(
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _load,
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.all(16),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  MonthYearFilter(
                    initialMonth: _filterMonth, initialYear: _filterYear,
                    onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
                  ),
                  const SizedBox(height: 16),
                  _buildSummaryCard(),
                  const SizedBox(height: 24),
                  _buildFuelSection(),
                  const SizedBox(height: 24),
                  _buildOilSection(),
                ]),
              ),
            ),
    ),
  );

  Widget _buildSummaryCard() {
    if (_summary == null || _summary!.isEmpty) return const SizedBox();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text('ملخص هذا الشهر', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const Divider(),
          _summaryRow('إجمالي المازوت', _toDouble(_summary!['total_fuel_cost'])),
          _summaryRow('إجمالي تغيير الزيت', _toDouble(_summary!['total_oil_cost'])),
          const Divider(),
          _summaryRow('إجمالي المصاريف', _toDouble(_summary!['total_expenses']), bold: true, color: const Color(0xFF0D47A1)),
        ]),
      ),
    );
  }

  Widget _summaryRow(String label, double amount, {bool bold = false, Color? color}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(label, style: TextStyle(fontWeight: bold ? FontWeight.bold : FontWeight.normal, fontSize: 14)),
        Text('\$${amount.toStringAsFixed(2)}', style: TextStyle(fontWeight: FontWeight.bold, color: color, fontSize: 14)),
      ]),
    );
  }

  Widget _buildFuelSection() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Text('المازوت', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const Spacer(),
        Text('سعر الليتر الحالي: \$${_toDouble(_settings?['fuel_price_per_liter']).toStringAsFixed(2)}', style: const TextStyle(fontSize: 13)),
        const SizedBox(width: 4),
        InkWell(
          onTap: _showPriceEditDialog,
          child: const Icon(Icons.edit, size: 18, color: Color(0xFF0D47A1)),
        ),
      ]),
      const SizedBox(height: 8),
      SizedBox(width: double.infinity, child: ElevatedButton.icon(
        onPressed: _showFuelDialog,
        icon: const Icon(Icons.add),
        label: const Text('إضافة مازوت'),
        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
      )),
      const SizedBox(height: 8),
      if (_fuelEntries.isEmpty)
        const Center(child: Padding(padding: EdgeInsets.all(16), child: Text('لا توجد entries', style: TextStyle(color: Colors.grey))))
      else
        ...(_fuelEntries.map((e) => Card(
          margin: const EdgeInsets.only(bottom: 6),
          child: ListTile(
            dense: true,
            title: Text('${e['liters']} لتر × \$${_toDouble(e['price_per_liter']).toStringAsFixed(2)} = \$${_toDouble(e['total_cost']).toStringAsFixed(2)}'),
            subtitle: Text.rich(TextSpan(children: [
              if (e['date'] != null) TextSpan(text: '${e['date']}'),
              if (e['notes'] != null && (e['notes'] as String).isNotEmpty) TextSpan(text: ' | ${e['notes']}'),
            ])),
            trailing: IconButton(
              icon: const Icon(Icons.delete, size: 18, color: Colors.red),
              onPressed: () async {
                final confirm = await showDialog<bool>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
                  title: const Text('حذف'), content: const Text('هل أنت متأكد؟'),
                  actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف'))],
                )));
                if (confirm == true) { try { await ApiService.deleteFuelEntry(e['id']); _load(); } catch (_) {} }
              },
            ),
          ),
        ))),
    ]);
  }

  Widget _buildOilSection() {
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Text('تغيير الزيت', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      ]),
      const SizedBox(height: 8),
      SizedBox(width: double.infinity, child: ElevatedButton.icon(
        onPressed: _showOilDialog,
        icon: const Icon(Icons.add),
        label: const Text('إضافة تغيير زيت'),
        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
      )),
      const SizedBox(height: 8),
      if (_oilChanges.isEmpty)
        const Center(child: Padding(padding: EdgeInsets.all(16), child: Text('لا توجد entries', style: TextStyle(color: Colors.grey))))
      else
        ...(_oilChanges.map((e) => Card(
          margin: const EdgeInsets.only(bottom: 6),
          child: ListTile(
            dense: true,
            title: Text('\$${_toDouble(e['cost']).toStringAsFixed(2)}'),
            subtitle: Text.rich(TextSpan(children: [
              if (e['date'] != null) TextSpan(text: '${e['date']}'),
              if (e['notes'] != null && (e['notes'] as String).isNotEmpty) TextSpan(text: ' | ${e['notes']}'),
            ])),
            trailing: IconButton(
              icon: const Icon(Icons.delete, size: 18, color: Colors.red),
              onPressed: () async {
                final confirm = await showDialog<bool>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
                  title: const Text('حذف'), content: const Text('هل أنت متأكد؟'),
                  actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف'))],
                )));
                if (confirm == true) { try { await ApiService.deleteOilChange(e['id']); _load(); } catch (_) {} }
              },
            ),
          ),
        ))),
    ]);
  }
}
