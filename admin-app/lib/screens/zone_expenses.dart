import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../widgets/month_year_filter.dart';

double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;

String _arabicZoneName(String slug) => slug == 'barouk' ? 'الباروك' : 'بيصور';

class ZoneExpenses extends StatefulWidget {
  final String zoneName;
  const ZoneExpenses({super.key, required this.zoneName});

  @override
  State<ZoneExpenses> createState() => _ZoneExpensesState();
}

class _ZoneExpensesState extends State<ZoneExpenses> {
  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.rtl,
    child: DefaultTabController(
      length: 2,
      child: Scaffold(
        body: Column(
          children: [
            Material(
              color: Colors.transparent,
              child: TabBar(
                labelColor: const Color(0xFF0D47A1),
                unselectedLabelColor: Colors.grey,
                indicatorColor: const Color(0xFF0D47A1),
                tabs: const [
                  Tab(text: 'المصاريف العامة'),
                  Tab(text: 'مصاريف المولدات'),
                ],
              ),
            ),
            Expanded(
              child: TabBarView(
                children: [
                  _GeneralExpensesTab(zoneName: widget.zoneName),
                  _GeneratorExpensesTab(zoneName: widget.zoneName),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

// ──────────────────────────────────────────────────────────────
// General Expenses Tab
// ──────────────────────────────────────────────────────────────

class _GeneralExpensesTab extends StatefulWidget {
  final String zoneName;
  const _GeneralExpensesTab({required this.zoneName});

  @override
  State<_GeneralExpensesTab> createState() => _GeneralExpensesTabState();
}

class _GeneralExpensesTabState extends State<_GeneralExpensesTab> {
  List<dynamic> _categories = [];
  List<dynamic> _expenses = [];
  bool _loading = true;
  int? _filterMonth;
  int _filterYear = DateTime.now().year;

  String get _arabicZone => _arabicZoneName(widget.zoneName);

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final results = await Future.wait([
        ApiService.getGeneralExpenseCategories(_arabicZone),
        ApiService.getGeneralExpenses(_arabicZone, month: _filterMonth, year: _filterYear),
      ]);
      if (mounted) setState(() {
        _categories = results[0] as List<dynamic>;
        _expenses = results[1] as List<dynamic>;
        _loading = false;
      });
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  List<dynamic> _expensesForCategory(int catId) {
    return _expenses.where((e) => e['category_id'] == catId).toList();
  }

  double _totalForCategory(int catId) {
    double total = 0;
    for (final e in _expensesForCategory(catId)) {
      total += _toDouble(e['amount']);
    }
    return total;
  }

  double get _grandTotal {
    double total = 0;
    for (final e in _expenses) {
      total += _toDouble(e['amount']);
    }
    return total;
  }

  void _showAddCategoryDialog() {
    final nameCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('إضافة فئة جديدة'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: nameCtrl,
              decoration: const InputDecoration(
                labelText: 'اسم الفئة',
                border: OutlineInputBorder(),
                hintText: 'مثال: رواتب، صيانة، إيجار',
              ),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () async {
              if (nameCtrl.text.trim().isEmpty) return;
              try {
                await ApiService.addGeneralExpenseCategory(_arabicZone, nameCtrl.text.trim());
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              } catch (e) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ: $e')));
              }
            }, child: const Text('إضافة')),
          ],
        ),
      ),
    );
  }

  void _showAddExpenseDialog(int categoryId, String categoryName) {
    final amountCtrl = TextEditingController();
    final dateCtrl = TextEditingController(text: '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}');
    final notesCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text('إضافة مصروف - $categoryName'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: amountCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'المبلغ', border: OutlineInputBorder(), prefixText: '\$ '),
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
              if (amountCtrl.text.isEmpty) return;
              try {
                await ApiService.addGeneralExpense(_arabicZone, {
                  'category_id': categoryId,
                  'amount': double.parse(amountCtrl.text),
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

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _load,
    child: _loading
        ? const Center(child: CircularProgressIndicator())
        : SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              MonthYearFilter(
                initialMonth: _filterMonth, initialYear: _filterYear,
                onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
              ),
              const SizedBox(height: 12),
              Card(
                color: const Color(0xFF0D47A1).withOpacity(0.05),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Text('إجمالي المصاريف العامة هذا الشهر: \$${_grandTotal.toStringAsFixed(2)}',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0D47A1))),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(width: double.infinity, child: ElevatedButton.icon(
                onPressed: _showAddCategoryDialog,
                icon: const Icon(Icons.add),
                label: const Text('إضافة فئة'),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
              )),
              const SizedBox(height: 12),
              if (_categories.isEmpty)
                const Center(child: Padding(padding: EdgeInsets.all(32), child: Text('لا توجد فئات بعد. أضف فئة جديدة.', style: TextStyle(color: Colors.grey))))
              else
                SingleChildScrollView(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    ...(_categories.map((cat) => _buildCategoryCard(cat))),
                  ]),
                ),
            ]),
          ),
  );

  Widget _buildCategoryCard(dynamic cat) {
    final catId = cat['id'];
    final catName = cat['name'] ?? '';
    final catExpenses = _expensesForCategory(catId);
    final total = _totalForCategory(catId);

    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
          child: Row(children: [
            Expanded(child: Text(catName, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold))),
            Text('\$${total.toStringAsFixed(2)}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: Color(0xFF0D47A1))),
            const SizedBox(width: 4),
            IconButton(
              icon: const Icon(Icons.delete, size: 18, color: Colors.red),
              onPressed: () async {
                final confirm = await showDialog<bool>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
                  title: const Text('حذف فئة'), content: const Text('سيتم حذف الفئة وجميع مصاريفها. هل أنت متأكد؟'),
                  actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف'))],
                )));
                if (confirm == true) { try { await ApiService.deleteGeneralExpenseCategory(catId); _load(); } catch (_) {} }
              },
            ),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: SizedBox(width: double.infinity, child: TextButton.icon(
            onPressed: () => _showAddExpenseDialog(catId, catName),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('إضافة مصروف', style: TextStyle(fontSize: 13)),
          )),
        ),
        if (catExpenses.isEmpty)
          const Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, 8),
            child: Text('لا توجد مصاريف مسجلة', style: TextStyle(color: Colors.grey, fontSize: 12)),
          )
        else
          ...(catExpenses.map((e) => Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Row(children: [
              Expanded(child: Text(
                '${e['date'] ?? ''}${e['notes'] != null && (e['notes'] as String).isNotEmpty ? ' - ${e['notes']}' : ''}',
                style: TextStyle(fontSize: 12, color: Colors.grey[700]),
              )),
              Text('\$${_toDouble(e['amount']).toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              IconButton(
                icon: const Icon(Icons.delete, size: 16, color: Colors.red),
                onPressed: () async {
                  final confirm = await showDialog<bool>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
                    title: const Text('حذف'), content: const Text('هل أنت متأكد؟'),
                    actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف'))],
                  )));
                  if (confirm == true) { try { await ApiService.deleteGeneralExpense(e['id']); _load(); } catch (_) {} }
                },
              ),
            ]),
          ))),
      ]),
    );
  }
}

// ──────────────────────────────────────────────────────────────
// Generator Expenses Tab (existing implementation)
// ──────────────────────────────────────────────────────────────

class _GeneratorExpensesTab extends StatefulWidget {
  final String zoneName;
  const _GeneratorExpensesTab({required this.zoneName});

  @override
  State<_GeneratorExpensesTab> createState() => _GeneratorExpensesTabState();
}

class _GeneratorExpensesTabState extends State<_GeneratorExpensesTab> {
  List<dynamic> _generators = [];
  List<dynamic> _fuelEntries = [];
  List<dynamic> _oilChanges = [];
  Map<String, dynamic>? _summary;
  Map<String, dynamic>? _settings;
  bool _loading = true;
  int? _filterMonth;
  int _filterYear = DateTime.now().year;
  int? _selectedGeneratorId;

  String get _arabicZone => _arabicZoneName(widget.zoneName);

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final generators = await ApiService.getGenerators(_arabicZone);
      final results = await Future.wait([
        ApiService.getFuelEntries(_arabicZone, month: _filterMonth, year: _filterYear),
        ApiService.getOilChanges(_arabicZone, month: _filterMonth, year: _filterYear),
        ApiService.getExpenseSettings(_arabicZone),
        if (_filterMonth != null)
          ApiService.getExpenseSummary(_arabicZone, month: _filterMonth!, year: _filterYear)
        else
          Future.value(<String, dynamic>{'generators': [], 'total_fuel_cost': 0, 'total_oil_cost': 0, 'zone_total': 0}),
      ]);
      if (mounted) setState(() {
        _generators = generators;
        _fuelEntries = results[0] as List<dynamic>;
        _oilChanges = results[1] as List<dynamic>;
        _settings = results[2] as Map<String, dynamic>;
        _summary = results[3] as Map<String, dynamic>;
        if (_selectedGeneratorId == null && generators.isNotEmpty) {
          _selectedGeneratorId = generators[0]['id'];
        }
        _loading = false;
      });
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  List<dynamic> get _filteredFuelEntries {
    if (_selectedGeneratorId == null) return [];
    return _fuelEntries.where((e) => e['generator_id'] == _selectedGeneratorId).toList();
  }

  List<dynamic> get _filteredOilChanges {
    if (_selectedGeneratorId == null) return [];
    return _oilChanges.where((e) => e['generator_id'] == _selectedGeneratorId).toList();
  }

  Map<String, dynamic>? get _selectedGeneratorSummary {
    if (_summary == null || _selectedGeneratorId == null) return null;
    final gens = _summary!['generators'] as List<dynamic>? ?? [];
    for (final g in gens) {
      if (g['id'] == _selectedGeneratorId) return g as Map<String, dynamic>;
    }
    return null;
  }

  void _showFuelDialog() {
    if (_selectedGeneratorId == null) return;
    final litersCtrl = TextEditingController();
    final priceCtrl = TextEditingController(text: _toDouble(_settings?['fuel_price_per_liter']).toStringAsFixed(2));
    final dateCtrl = TextEditingController(text: '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}');
    final notesCtrl = TextEditingController();
    double total = 0;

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
                Text('\$${total.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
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
                    'generator_id': _selectedGeneratorId,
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
    if (_selectedGeneratorId == null) return;
    final costCtrl = TextEditingController();
    final dateCtrl = TextEditingController(text: '${DateTime.now().year}-${DateTime.now().month.toString().padLeft(2, '0')}-${DateTime.now().day.toString().padLeft(2, '0')}');
    final notesCtrl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) {
        int localGenId = _selectedGeneratorId!;
        int localMotor = 1;
        return StatefulBuilder(
          builder: (ctx, setDialogState) => Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Text('إضافة غيار زيت'),
              content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                DropdownButtonFormField<int>(
                  value: localGenId,
                  decoration: const InputDecoration(labelText: 'الموقع', border: OutlineInputBorder()),
                  items: _generators.map((g) => DropdownMenuItem<int>(
                    value: g['id'],
                    child: Text(g['name'] ?? ''),
                  )).toList(),
                  onChanged: (v) { if (v != null) setDialogState(() => localGenId = v); },
                ),
                const SizedBox(height: 12),
                const Text('الموتور:', style: TextStyle(fontSize: 14)),
                Row(children: [
                  Radio<int>(
                    value: 1,
                    groupValue: localMotor,
                    onChanged: (v) { if (v != null) setDialogState(() => localMotor = v); },
                  ),
                  const Text('موتور 1'),
                  const SizedBox(width: 24),
                  Radio<int>(
                    value: 2,
                    groupValue: localMotor,
                    onChanged: (v) { if (v != null) setDialogState(() => localMotor = v); },
                  ),
                  const Text('موتور 2'),
                ]),
                const SizedBox(height: 12),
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
                      'generator_id': localGenId,
                      'motor_number': localMotor,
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
      },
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

  String? _generatorName(int? id) {
    if (id == null) return null;
    for (final g in _generators) {
      if (g['id'] == id) return g['name'];
    }
    return null;
  }

  @override
  Widget build(BuildContext context) => RefreshIndicator(
    onRefresh: _load,
    child: _loading
        ? const Center(child: CircularProgressIndicator())
        : SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              MonthYearFilter(
                initialMonth: _filterMonth, initialYear: _filterYear,
                onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
              ),
              const SizedBox(height: 16),
              _buildGeneratorChips(),
              const SizedBox(height: 16),
              if (_selectedGeneratorId != null) ...[
                _buildFuelSummaryCard(),
                const SizedBox(height: 24),
                _buildFuelSection(),
                const SizedBox(height: 24),
                _buildOilSection(),
                const SizedBox(height: 24),
                _buildZoneTotal(),
              ],
            ]),
          ),
  );

  Widget _buildGeneratorChips() {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: _generators.map((g) => ChoiceChip(
        label: Text(g['name'] ?? ''),
        selected: _selectedGeneratorId == g['id'],
        onSelected: (sel) {
          if (sel) setState(() => _selectedGeneratorId = g['id']);
        },
        selectedColor: const Color(0xFF0D47A1),
        labelStyle: TextStyle(
          color: _selectedGeneratorId == g['id'] ? Colors.white : Colors.black,
        ),
      )).toList(),
    );
  }

  Widget _buildFuelSummaryCard() {
    if (_summary == null || _summary!.isEmpty) return const SizedBox();
    final genSummary = _selectedGeneratorSummary;
    if (genSummary == null) return const SizedBox();
    final selectedGenName = _generatorName(_selectedGeneratorId) ?? '';
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(selectedGenName, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const Divider(),
          _summaryRow('إجمالي المازوت', _toDouble(genSummary['fuel_cost'])),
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
    final filtered = _filteredFuelEntries;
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
      if (filtered.isEmpty)
        const Center(child: Padding(padding: EdgeInsets.all(16), child: Text('لا توجد entries', style: TextStyle(color: Colors.grey))))
      else
        ...(filtered.map((e) => Card(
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

  Map<int, Map<String, dynamic>> _latestOilPerMotor() {
    final result = <int, Map<String, dynamic>>{};
    for (final e in _filteredOilChanges) {
      final motor = e['motor_number'] ?? 1;
      if (!result.containsKey(motor)) {
        result[motor] = e as Map<String, dynamic>;
      }
    }
    return result;
  }

  Widget _buildOilSection() {
    final filtered = _filteredOilChanges;
    final latestPerMotor = _latestOilPerMotor();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Text('غيار الزيت', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
      ]),
      const SizedBox(height: 8),
      if (latestPerMotor.isNotEmpty)
        Card(
          margin: const EdgeInsets.only(bottom: 8),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (int m = 1; m <= 2; m++) ...[
                if (latestPerMotor.containsKey(m)) ...[
                  Row(children: [
                    Text('موتور $m:', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    const SizedBox(width: 8),
                    Text('آخر غيار ${latestPerMotor[m]!['date'] ?? ''} - \$${_toDouble(latestPerMotor[m]!['cost']).toStringAsFixed(2)}',
                      style: TextStyle(fontSize: 13, color: Colors.grey[700])),
                  ]),
                  const SizedBox(height: 4),
                ],
              ],
            ]),
          ),
        ),
      SizedBox(width: double.infinity, child: ElevatedButton.icon(
        onPressed: _showOilDialog,
        icon: const Icon(Icons.add),
        label: const Text('إضافة غيار زيت'),
        style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
      )),
      const SizedBox(height: 8),
      if (filtered.isEmpty)
        const Center(child: Padding(padding: EdgeInsets.all(16), child: Text('لا توجد entries', style: TextStyle(color: Colors.grey))))
      else
        ...(filtered.map((e) => Card(
          margin: const EdgeInsets.only(bottom: 6),
          child: ListTile(
            dense: true,
            title: Text('\$${_toDouble(e['cost']).toStringAsFixed(2)} - موتور ${e['motor_number'] ?? 1}'),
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

  Widget _buildZoneTotal() {
    if (_summary == null || _summary!.isEmpty) return const SizedBox();
    final zoneTotal = _toDouble(_summary!['zone_total']);
    final gens = (_summary!['generators'] as List<dynamic>?) ?? [];
    final breakdown = gens.map((g) => '${g['name']}: \$${_toDouble(g['total']).toStringAsFixed(2)}').join(' + ');
    return Card(
      color: const Color(0xFF0D47A1).withOpacity(0.05),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('إجمالي مصاريف ${_arabicZone} هذا الشهر: \$${zoneTotal.toStringAsFixed(2)}',
            style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: const Color(0xFF0D47A1))),
          if (breakdown.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('($breakdown)', style: TextStyle(fontSize: 12, color: Colors.grey[700])),
          ],
        ]),
      ),
    );
  }
}
