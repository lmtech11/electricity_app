import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../widgets/date_field.dart';
import '../widgets/month_year_filter.dart';

double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;

/// Rejects a typed date that is not a real `YYYY-MM-DD` value. An empty field is allowed,
/// which the backend treats as "keep the current date" on edit and as "no date" on create.
bool _rejectBadDate(TextEditingController ctl, BuildContext ctx) {
  final text = ctl.text.trim();
  if (text.isEmpty || DateField.isValid(text)) return false;
  ScaffoldMessenger.of(ctx).showSnackBar(
    const SnackBar(content: Text('التاريخ غير صالح، اكتبه بصيغة YYYY-MM-DD'), backgroundColor: Colors.red),
  );
  return true;
}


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
            DateField(
              controller: dateCtrl,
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
              if (_rejectBadDate(dateCtrl, ctx)) return;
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

  void _showEditExpenseDialog(dynamic e) {
    final amountCtrl = TextEditingController(text: _toDouble(e['amount']).toStringAsFixed(2));
    final dateCtrl = TextEditingController(text: (e['date'] as String?) ?? '');
    final notesCtrl = TextEditingController(text: (e['notes'] as String?) ?? '');

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: const Text('تعديل المصروف'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(
              controller: amountCtrl,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'المبلغ', border: OutlineInputBorder(), prefixText: '\$ '),
            ),
            const SizedBox(height: 12),
            DateField(
              controller: dateCtrl,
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
              if (_rejectBadDate(dateCtrl, ctx)) return;
              try {
                await ApiService.updateGeneralExpense(e['id'], {
                  'amount': double.parse(amountCtrl.text),
                  'date': dateCtrl.text,
                  'notes': notesCtrl.text,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              } catch (err) {
                if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('خطأ: $err')));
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
                icon: const Icon(Icons.edit_note, size: 18, color: Color(0xFF0D47A1)),
                tooltip: 'تعديل',
                onPressed: () => _showEditExpenseDialog(e),
              ),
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
  List<dynamic> _maintenance = [];
  Map<String, String> _motorNames = {};
  Map<String, dynamic>? _summary;
  Map<String, dynamic>? _settings;
  bool _loading = true;
  int? _filterMonth;
  int _filterYear = DateTime.now().year;
  int? _selectedGeneratorId;

  String get _arabicZone => _arabicZoneName(widget.zoneName);

  String _motorNameKey(int genId, int motor) => '$genId:$motor';

  String motorLabel(int motor) {
    final name = _motorNames[_motorNameKey(_selectedGeneratorId ?? 0, motor)];
    if (name != null && name.trim().isNotEmpty) return name;
    return 'موتور $motor';
  }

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
          Future.value(<String, dynamic>{'generators': [], 'total_fuel_cost': 0, 'total_oil_cost': 0, 'total_maintenance_cost': 0, 'zone_total': 0}),
        ApiService.getMaintenanceCosts(_arabicZone, month: _filterMonth, year: _filterYear),
        ApiService.getMotorNames(_arabicZone),
      ]);
      final names = <String, String>{};
      for (final row in results[5] as List<dynamic>) {
        names['${row['generator_id']}:${row['motor_number']}'] = (row['name'] as String?) ?? '';
      }
      if (mounted) setState(() {
        _generators = generators;
        _fuelEntries = results[0] as List<dynamic>;
        _oilChanges = results[1] as List<dynamic>;
        _settings = results[2] as Map<String, dynamic>;
        _summary = results[3] as Map<String, dynamic>;
        _maintenance = results[4] as List<dynamic>;
        _motorNames = names;
        if (_selectedGeneratorId == null && generators.isNotEmpty) {
          _selectedGeneratorId = generators[0]['id'];
        }
        _loading = false;
      });
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  List<dynamic> get _filteredMaintenance {
    if (_selectedGeneratorId == null) return [];
    return _maintenance.where((e) => e['generator_id'] == _selectedGeneratorId).toList();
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
              DateField(
                controller: dateCtrl,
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
                if (_rejectBadDate(dateCtrl, ctx)) return;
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
                  ...[1, 2].map<Widget>((m) => Row(mainAxisSize: MainAxisSize.min, children: [
                    Radio<int>(
                      value: m,
                      groupValue: localMotor,
                      onChanged: (v) { if (v != null) setDialogState(() => localMotor = v); },
                    ),
                    Text(_motorNames[_motorNameKey(localGenId, m)] ?? 'موتور $m'),
                    IconButton(
                      icon: const Icon(Icons.edit, size: 16),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                      tooltip: 'تغيير اسم الموتور',
                      onPressed: () => _showMotorRenameDialog(m, generatorId: localGenId),
                    ),
                    const SizedBox(width: 8),
                  ])).toList(),
                ]),
                const SizedBox(height: 12),
                TextField(
                  controller: costCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'التكلفة', border: OutlineInputBorder(), prefixText: '\$ '),
                ),
                const SizedBox(height: 12),
                DateField(
                  controller: dateCtrl,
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
                  if (_rejectBadDate(dateCtrl, ctx)) return;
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

  void _showMaintenanceDialog() {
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
              title: const Text('إضافة صيانة مولد'),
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
                  ...[1, 2].map<Widget>((m) => Row(mainAxisSize: MainAxisSize.min, children: [
                    Radio<int>(
                      value: m,
                      groupValue: localMotor,
                      onChanged: (v) { if (v != null) setDialogState(() => localMotor = v); },
                    ),
                    Text(_motorNames[_motorNameKey(localGenId, m)] ?? 'موتور $m'),
                    IconButton(
                      icon: const Icon(Icons.edit, size: 16),
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(minWidth: 24, minHeight: 24),
                      tooltip: 'تغيير اسم الموتور',
                      onPressed: () => _showMotorRenameDialog(m, generatorId: localGenId),
                    ),
                    const SizedBox(width: 8),
                  ])).toList(),
                ]),
                const SizedBox(height: 12),
                TextField(
                  controller: costCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'التكلفة', border: OutlineInputBorder(), prefixText: '\$ '),
                ),
                const SizedBox(height: 12),
                DateField(
                  controller: dateCtrl,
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
                  if (_rejectBadDate(dateCtrl, ctx)) return;
                  try {
                    await ApiService.addMaintenanceCost(_arabicZone, {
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

  void _showMotorRenameDialog(int motor, {int? generatorId}) {
    final genId = generatorId ?? _selectedGeneratorId;
    if (genId == null) return;
    final textDir = TextDirection.rtl;
    final ctxText = context;
    final ctrl = TextEditingController(text: _motorNames[_motorNameKey(genId, motor)] ?? 'موتور $motor');
    showDialog(
      context: ctxText,
      builder: (ctx) => Directionality(
        textDirection: textDir,
        child: AlertDialog(
          title: Text('تسمية ${motor == 1 ? 'الموتور الأول' : 'الموتور الثاني'}'),
          content: TextField(
            controller: ctrl,
            decoration: const InputDecoration(labelText: 'اسم الموتور', border: OutlineInputBorder()),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () async {
              final name = ctrl.text.trim();
              if (name.isEmpty) return;
              try {
                await ApiService.saveMotorName(genId, motor, name);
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
                _buildMaintenanceSection(),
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
          _summaryRow('إجمالي غيار الزيت', _toDouble(genSummary['oil_cost'])),
          if (_toDouble(genSummary['maintenance_cost']) > 0)
            _summaryRow('إجمالي الصيانة', _toDouble(genSummary['maintenance_cost'])),
          _summaryRow('إجمالي المولد', _toDouble(genSummary['total']), bold: true, color: const Color(0xFF0D47A1)),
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
      if (filtered.isNotEmpty) ...[
        const SizedBox(height: 6),
        _sectionSubtotal('إجمالي المازوت', filtered.fold<double>(0, (s, e) => s + _toDouble(e['total_cost']))),
      ],
    ]);
  }

  Widget _sectionSubtotal(String label, double amount) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF0D47A1).withOpacity(0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF0D47A1).withOpacity(0.3)),
      ),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: Color(0xFF0D47A1))),
        Text('\$${amount.toStringAsFixed(2)}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0D47A1))),
      ]),
    );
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
        const Spacer(),
        Text('انقر الموتور مرتين لإعادة تسميته', style: TextStyle(fontSize: 11, color: Colors.grey[400])),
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
                    GestureDetector(
                      onDoubleTap: () => _showMotorRenameDialog(m),
                      child: Text('${motorLabel(m)}:', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    ),
                    InkWell(
                      onTap: () => _showMotorRenameDialog(m),
                      child: const Padding(
                        padding: EdgeInsets.all(2),
                        child: Icon(Icons.edit, size: 14, color: Colors.grey),
                      ),
                    ),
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
            title: Text('\$${_toDouble(e['cost']).toStringAsFixed(2)} - ${motorLabel(e['motor_number'] ?? 1)}'),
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
      if (filtered.isNotEmpty) ...[
        const SizedBox(height: 6),
        _sectionSubtotal('إجمالي غيار الزيت', filtered.fold<double>(0, (s, e) => s + _toDouble(e['cost']))),
      ],
    ]);
  }

  Map<int, Map<String, dynamic>> _latestMaintenancePerMotor() {
    final result = <int, Map<String, dynamic>>{};
    for (final e in _filteredMaintenance) {
      final motor = e['motor_number'] ?? 1;
      if (!result.containsKey(motor)) {
        result[motor] = e as Map<String, dynamic>;
      }
    }
    return result;
  }

  Widget _buildMaintenanceSection() {
    final filtered = _filteredMaintenance;
    final latestPerMotor = _latestMaintenancePerMotor();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        const Text('صيانة المولدات', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const Spacer(),
        Text('انقر الموتور مرتين لإعادة تسميته', style: TextStyle(fontSize: 11, color: Colors.grey[400])),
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
                    GestureDetector(
                      onDoubleTap: () => _showMotorRenameDialog(m),
                      child: Text('${motorLabel(m)}:', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                    ),
                    InkWell(
                      onTap: () => _showMotorRenameDialog(m),
                      child: const Padding(
                        padding: EdgeInsets.all(2),
                        child: Icon(Icons.edit, size: 14, color: Colors.grey),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text('آخر صيانة ${latestPerMotor[m]!['date'] ?? ''} - \$${_toDouble(latestPerMotor[m]!['cost']).toStringAsFixed(2)}',
                      style: TextStyle(fontSize: 13, color: Colors.grey[700])),
                  ]),
                  const SizedBox(height: 4),
                ],
              ],
            ]),
          ),
        ),
      SizedBox(width: double.infinity, child: ElevatedButton.icon(
        onPressed: _showMaintenanceDialog,
        icon: const Icon(Icons.add),
        label: const Text('إضافة صيانة'),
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
            title: Text('\$${_toDouble(e['cost']).toStringAsFixed(2)} - ${motorLabel(e['motor_number'] ?? 1)}'),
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
                if (confirm == true) { try { await ApiService.deleteMaintenanceCost(e['id']); _load(); } catch (_) {} }
              },
            ),
          ),
        ))),
    ]);
  }

  Widget _buildZoneTotal() {
    final fuel = _filteredFuelEntries.fold<double>(0, (s, e) => s + _toDouble(e['total_cost']));
    final oil = _filteredOilChanges.fold<double>(0, (s, e) => s + _toDouble(e['cost']));
    final maint = _filteredMaintenance.fold<double>(0, (s, e) => s + _toDouble(e['cost']));
    final grand = fuel + oil + maint;
    final gens = (_summary?['generators'] as List<dynamic>?) ?? [];
    final breakdown = gens.map((g) => '${g['name']}: \$${_toDouble(g['total']).toStringAsFixed(2)}').join(' + ');
    return Card(
      color: const Color(0xFF0D47A1).withOpacity(0.05),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          _summaryRow('إجمالي المازوت', fuel),
          _summaryRow('إجمالي غيار الزيت', oil),
          _summaryRow('إجمالي الصيانة', maint),
          const Divider(),
          _summaryRow('الإجمالي الكلي', grand, bold: true, color: const Color(0xFF0D47A1)),
          if (breakdown.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('حسب المولد — $breakdown', style: TextStyle(fontSize: 12, color: Colors.grey[700])),
          ],
        ]),
      ),
    );
  }
}
