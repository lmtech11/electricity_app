import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../widgets/month_year_filter.dart';

class ZoneDebts extends StatefulWidget {
  final String zoneName;
  const ZoneDebts({super.key, required this.zoneName});

  @override
  State<ZoneDebts> createState() => _ZoneDebtsState();
}

class _ZoneDebtsState extends State<ZoneDebts> {
  Map<String, dynamic>? _debtsData;
  bool _loading = true;
  String? _error;
  int? _filterMonth;
  int _filterYear = lebanonNow.year;
  String? _filterNeighborhood;
  final _searchController = TextEditingController();
  String _searchQuery = '';

  String get _arabicZone => widget.zoneName == 'barouk' ? 'الباروك' : widget.zoneName == 'baissour' ? 'بيصور' : widget.zoneName;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
      _debtsData = null;
    });
    try {
      final debts = await ApiService.getDebts(zone: _arabicZone, month: _filterMonth, year: _filterYear);
      if (mounted) {
        setState(() {
          _debtsData = debts;
          _loading = false;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
          _debtsData = null;
        });
      }
    }
  }

  List<dynamic> get _allDebts => (_debtsData?['debts'] as List<dynamic>?) ?? [];

  List<String> get _neighborhoods {
    final set = <String>{};
    for (final d in _allDebts) {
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

  List<dynamic> get _activeDebts => _allDebts.where((d) => !_isFrozen(d) && _matchesNeighborhood(d) && _matchesSearch(d)).toList();
  List<dynamic> get _frozenDebts => _allDebts.where((d) => _isFrozen(d) && _matchesNeighborhood(d) && _matchesSearch(d)).toList();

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

  Future<void> _editAmount(dynamic d) async {
    final id = (d['id'] as num).toInt();
    final current = ((d['amount'] as num?) ?? 0).toDouble();
    final amountCtl = TextEditingController(text: current.toStringAsFixed(2));
    final result = await showDialog<double>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
      title: const Text('تعديل مبلغ الدين'),
      content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('يتم تعديل المبلغ فقط، من دون إنشاء أي سجل أو قيد جديد.'),
        const SizedBox(height: 12),
        TextField(
          controller: amountCtl, keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'المبلغ', border: OutlineInputBorder(), prefixText: '\$ '),
        ),
      ]),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
        ElevatedButton(onPressed: () {
          final amt = double.tryParse(amountCtl.text);
          if (amt == null || amt < 0) {
            ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(content: Text('مبلغ غير صالح'), backgroundColor: Colors.red));
            return;
          }
          Navigator.pop(ctx, amt);
        }, child: const Text('حفظ')),
      ],
    )));
    if (result == null) return;
    try {
      await ApiService.updateDebt(id, result);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تعديل المبلغ'), backgroundColor: Colors.green));
      _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
    }
  }

  Widget _sectionHeader(String title, Color color) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 4, 4, 8),
      child: Row(children: [
        Container(width: 4, height: 16, color: color),
        const SizedBox(width: 6),
        Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(
                      Icons.error_outline,
                      size: 48,
                      color: Colors.red,
                    ),
                    const SizedBox(height: 16),
                    Text('خطأ: $_error', textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    ElevatedButton(
                      onPressed: _load,
                      child: const Text('إعادة محاولة'),
                    ),
                  ],
                ),
              )
            : _debtsData == null
            ? const Center(child: Text('فشل تحميل البيانات'))
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    MonthYearFilter(
                      initialMonth: _filterMonth, initialYear: _filterYear,
                      onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
                    ),
                    const SizedBox(height: 8),
                    Wrap(spacing: 8, runSpacing: 8, children: [
                      SizedBox(
                        width: 160,
                        child: DropdownButtonFormField<String?>(
                          initialValue: _filterNeighborhood,
                          decoration: const InputDecoration(labelText: 'الحي', border: OutlineInputBorder(), isDense: true),
                          items: [
                            const DropdownMenuItem<String?>(value: null, child: Text('الكل')),
                            ..._neighborhoods.map((n) => DropdownMenuItem<String?>(value: n, child: Text(n))),
                          ],
                          onChanged: (v) => setState(() => _filterNeighborhood = v),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 8),
                    TextField(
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
                    ),
                    const SizedBox(height: 16),
                    Card(
                      color: Colors.red.withOpacity(0.1),
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'إجمالي الديون المفتوحة',
                              style: TextStyle(
                                fontSize: 14,
                                color: Colors.grey,
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              '\$${((_debtsData!['total'] as num?) ?? 0).toStringAsFixed(2)}',
                              style: const TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.bold,
                                color: Colors.red,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    if (_frozenDebts.isNotEmpty) ...[
                      _sectionHeader('مجمّدون (${_frozenDebts.length})', Colors.orange),
                      ..._frozenDebts.map((d) => _buildDebtCard(d, frozen: true)).toList(),
                      const SizedBox(height: 8),
                    ],
                    _sectionHeader('نشطون (${_activeDebts.length})', Colors.blue),
                    if (_activeDebts.isEmpty)
                      const Padding(padding: EdgeInsets.only(top: 16), child: Center(child: Text('لا توجد ديون مفتوحة', style: TextStyle(color: Colors.grey))))
                    else
                      ..._activeDebts.map((d) => _buildDebtCard(d)).toList(),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildDebtCard(dynamic d, {bool frozen = false}) {
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      color: frozen ? Colors.orange[50] : null,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Row(children: [
                  if (frozen) ...[
                    const Icon(Icons.ac_unit, size: 16, color: Colors.orange),
                    const SizedBox(width: 4),
                  ],
                  Text(
                    d['subscriber_name'] ?? '',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                  ),
                ]),
                Text(
                  '\$${((d['amount'] as num?) ?? 0).toStringAsFixed(2)}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.red,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text('الجابي: ${d['collector_name'] ?? 'بدون'}${_baseNeighborhood(d).isNotEmpty ? ' | الحي: ${_baseNeighborhood(d)}' : ''}'),
            Text('الشهر الأصلي: ${d['originalMonth'] ?? 'N/A'}'),
            Text('كم شهر مضى: ${d['monthsPassed'] ?? 0} شهر'),
            const SizedBox(height: 12),
            Row(
              children: [
                ElevatedButton(
                  onPressed: () => _settle((d['id'] as num).toInt()),
                  style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
                  child: const Text('تسوية'),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => _partialSettle((d['id'] as num).toInt(), ((d['amount'] as num?) ?? 0).toDouble()),
                  child: const Text('تسوية جزئية'),
                ),
                if ((d['invoice_id'] ?? null) == null) ...[
                  const SizedBox(width: 8),
                  TextButton.icon(
                    onPressed: () => _editAmount(d),
                    icon: const Icon(Icons.edit, size: 18),
                    label: const Text('تعديل المبلغ'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }
}