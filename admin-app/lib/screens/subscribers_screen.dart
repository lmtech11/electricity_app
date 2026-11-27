import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:file_picker/file_picker.dart';
import '../services/api_service.dart';
import '../utils/bidi.dart';
import '../widgets/month_year_filter.dart';

class SubscribersScreen extends StatefulWidget {
  const SubscribersScreen({super.key});

  @override
  State<SubscribersScreen> createState() => _SubscribersScreenState();
}

class _SubscribersScreenState extends State<SubscribersScreen> {
  List<dynamic> _subscribers = [];
  bool _loading = true;
  String? _selectedNeighborhood;
  String? _selectedAmpere;
  String _searchQuery = '';
  final _searchController = TextEditingController();
bool _selectionMode = false;
final Set<int> _selectedIds = {};
// DataTable cannot virtualize, so every row it holds is laid out. A zone-wide table can be
// 1,200+ rows, which locks the UI thread; render a page per ampere group and let the user
// expand a group on demand.
static const int _groupRowCap = 100;
final Set<String> _expandedGroups = {};
  bool _bulking = false;
  int? _filterMonth;
  int _filterYear = DateTime.now().year;
  // "كل الشهور" is month 0. A freeze taken with no month picked belongs to the period being
  // collected right now, which is exactly what the server falls back to when given no month.
  int? get _scopeMonth => (_filterMonth != null && _filterMonth! > 0) ? _filterMonth : null;
  Map<String, dynamic>? _totals;

  // Extract letter + number from a meter code like ت/1, ت\1, or plain 5
  (String, int) _parseMeterCode(dynamic s) {
    final code = (s['meter_number'] as String? ?? '').trim();
    final digits = code.replaceAll(RegExp(r'[^0-9]'), '');
    final num = int.tryParse(digits) ?? 999999;
    if (!code.contains(RegExp(r'[/\\]'))) return ('', num);
    final letter = code.split(RegExp(r'[/\\]')).first.trim();
    return (letter, num);
  }

  List<dynamic> get _filteredSubscribers {
    final result = _subscribers.where((s) {
      if (_selectedNeighborhood != null) {
        final letter = (s['neighborhood'] as String? ?? '').split(RegExp(r'[/\\]')).first.trim();
        if (letter != _selectedNeighborhood!) return false;
      }
      if (_selectedAmpere != null) {
        final a = (s['ampere'] as String?) ?? '';
        if (a != _selectedAmpere) return false;
      }
      if (_searchQuery.isNotEmpty) {
        final name = (s['name'] as String? ?? '').toLowerCase();
        if (!name.contains(_searchQuery.toLowerCase())) return false;
      }
      return true;
    }).toList();
    result.sort((a, b) {
      final (aLetter, aNum) = _parseMeterCode(a);
      final (bLetter, bNum) = _parseMeterCode(b);
      final letterCmp = aLetter.compareTo(bLetter);
      if (letterCmp != 0) return letterCmp;
      return aNum.compareTo(bNum);
    });
    return result;
  }

  List<String> get _uniqueNeighborhoods {
    final set = <String>{};
    for (final s in _subscribers) {
      final n = s['neighborhood'] as String?;
      if (n != null && n.isNotEmpty) {
        final base = n.split(RegExp(r'[/\\]')).first.trim();
        if (base.isNotEmpty) set.add(base);
      }
    }
    final list = set.toList();
    list.sort();
    return list;
  }

  static const _singlePhase = ['6A','10A','16A','20A','25A','32A','35A','40A','50A'];
  static const _threePhase = ['3×10A','3×16A','3×20A','3×32A','3×40A','3×50A','3×60A','3×80A','3×100A'];

  @override
  void initState() { super.initState(); _load(); }

  @override
  void dispose() { _searchController.dispose(); super.dispose(); }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final subs = await ApiService.getSubscribers(month: _scopeMonth, year: _filterYear);
      Map<String, dynamic>? totals;
      try {
        totals = await ApiService.getSubscribersTotals(month: _scopeMonth, year: _filterYear);
      } catch (_) {}
      if (mounted) setState(() { _subscribers = subs; _totals = totals; _loading = false; });
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  void _showDetail(dynamic subscriber) {
    final zone = subscriber['zone'] as String? ?? '';
    context.push('/admin/$zone/subscribers/${subscriber['id']}');
  }

  void _toggleSelectionMode() {
    setState(() {
      _selectionMode = !_selectionMode;
      _selectedIds.clear();
    });
  }

  void _toggleOne(int id) {
    setState(() {
      if (_selectedIds.contains(id)) {
        _selectedIds.remove(id);
      } else {
        _selectedIds.add(id);
      }
    });
  }

  void _selectAllFiltered() {
    setState(() {
      final ids = _filteredSubscribers.map((s) => s['id'] as int).toSet();
      final allSelected = ids.isNotEmpty && ids.every(_selectedIds.contains);
      if (allSelected) {
        _selectedIds.removeAll(ids);
      } else {
        _selectedIds.addAll(ids);
      }
    });
  }

  Future<void> _bulkSetStatus(bool isActive) async {
    if (_selectedIds.isEmpty) return;
    if (_bulking) return;
    final count = _selectedIds.length;
    final scope = _scopeMonth != null ? ' عن ${arabicMonths[_scopeMonth! - 1]}' : '';
    final action = isActive ? 'تفعيل' : 'تجميد (تعطيل)';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(action),
          content: Text('هل تريد ${isActive ? 'إعادة تفعيل' : 'تجميد'} $count مشترك$scope؟'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text(isActive ? 'تفعيل الكل' : 'تجميد الكل'),
            ),
          ],
        ),
      ),
    );
    if (confirm != true) return;
    setState(() => _bulking = true);
    try {
      await ApiService.bulkUpdateSubscribers(
          _selectedIds.toList(), isActive, month: _scopeMonth, year: _filterYear);
      if (!mounted) return;
      setState(() {
        _selectedIds.clear();
        _selectionMode = false;
        _bulking = false;
      });
      _load();
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('تم ${isActive ? 'تفعيل' : 'تجميد'} $count مشترك$scope بنجاح'),
        backgroundColor: Colors.green,
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _bulking = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(e.toString().replaceFirst('Exception: ', '')),
        backgroundColor: Colors.red,
      ));
    }
  }

  Widget _photoIcon(dynamic s) {
    final hasPhoto = s['lastReading'] != null && (s['lastReading']['photo_uri'] as String? ?? '').isNotEmpty;
    return Icon(Icons.camera_alt, size: 18, color: hasPhoto ? Colors.green : Colors.grey[300]);
  }

  void _showNeighborhoodPicker() {
    String search = '';
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('الحي'),
            content: SizedBox(
              width: 300,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    autofocus: true,
                    decoration: const InputDecoration(
                      hintText: 'ابحث...',
                      prefixIcon: Icon(Icons.search),
                      border: OutlineInputBorder(),
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                    onChanged: (v) => setDialogState(() => search = v),
                  ),
                  const SizedBox(height: 8),
                  SizedBox(
                    height: 250,
                    child: ListView(
                      children: [
                        ListTile(
                          dense: true,
                          title: Text('الكل', style: TextStyle(fontWeight: _selectedNeighborhood == null ? FontWeight.bold : null)),
                          selected: _selectedNeighborhood == null,
                          onTap: () { setState(() { _selectedNeighborhood = null; }); Navigator.pop(ctx); },
                        ),
                        ..._uniqueNeighborhoods.where((n) => n.toLowerCase().contains(search.toLowerCase())).map((n) => ListTile(
                          dense: true,
                          title: Text(n, style: TextStyle(fontWeight: _selectedNeighborhood == n ? FontWeight.bold : null)),
                          selected: _selectedNeighborhood == n,
                          onTap: () { setState(() { _selectedNeighborhood = n; }); Navigator.pop(ctx); },
                        )),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _showAmperePicker() {
    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: SimpleDialog(
          title: const Text('الأمبير'),
          children: [
            SimpleDialogOption(
              child: Text('الكل', style: TextStyle(fontWeight: _selectedAmpere == null ? FontWeight.bold : null)),
              onPressed: () { setState(() { _selectedAmpere = null; }); Navigator.pop(ctx); },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              child: Text('--- أحادي ---', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.grey[500])),
            ),
            ..._singlePhase.map((a) => SimpleDialogOption(
              child: Text(a, style: TextStyle(fontWeight: _selectedAmpere == a ? FontWeight.bold : null)),
              onPressed: () { setState(() { _selectedAmpere = a; }); Navigator.pop(ctx); },
            )),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              child: Text('--- ثلاثي ---', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.grey[500])),
            ),
            ..._threePhase.map((a) => SimpleDialogOption(
              child: Text(a, style: TextStyle(fontWeight: _selectedAmpere == a ? FontWeight.bold : null)),
              onPressed: () { setState(() { _selectedAmpere = a; }); Navigator.pop(ctx); },
            )),
          ],
        ),
      ),
    );
  }

  Map<String, List<dynamic>> _groupByAmpere(List<dynamic> subs) {
    final groups = <String, List<dynamic>>{};
    for (final s in subs) {
      final a = (s['ampere'] as String?) ?? '';
      groups.putIfAbsent(a, () => []).add(s);
    }
    final order = [..._singlePhase, ..._threePhase];
    final sorted = <String, List<dynamic>>{};
    for (final k in order) { if (groups.containsKey(k)) sorted[k] = groups[k]!; }
    for (final k in groups.keys) { if (!sorted.containsKey(k)) sorted[k] = groups[k]!; }
    return sorted;
  }

  Future<void> _showImportDialog() async {
    String? selectedAmpere;
    String? selectedZone;
    final zones = _subscribers.map((s) => (s['zone'] as String? ?? '').trim()).where((z) => z.isNotEmpty).toSet().toList()..sort();
    bool importing = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('استيراد من Excel'),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('اختر ملف Excel وحدد الأمبير والمنطقة للمشتركين الجدد'),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  decoration: const InputDecoration(
                    labelText: 'المنطقة',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: zones.map((z) => DropdownMenuItem(value: z, child: Text(z))).toList(),
                  onChanged: (v) => setDialogState(() => selectedZone = v),
                ),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  decoration: const InputDecoration(
                    labelText: 'الأمبير',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    ..._singlePhase.map((a) => DropdownMenuItem(value: a, child: Text(a))),
                    ..._threePhase.map((a) => DropdownMenuItem(value: a, child: Text(a))),
                  ],
                  onChanged: (v) => setDialogState(() => selectedAmpere = v),
                ),
                const SizedBox(height: 16),
                if (importing)
                  const Column(children: [CircularProgressIndicator(), SizedBox(height: 8), Text('جاري الاستيراد...')]),
                if (!importing)
                  SizedBox(
                    width: double.infinity,
                    child: ElevatedButton.icon(
                      icon: const Icon(Icons.file_upload),
                      label: const Text('اختيار ملف Excel'),
                      style: ElevatedButton.styleFrom(padding: const EdgeInsets.symmetric(vertical: 12)),
                      onPressed: (selectedAmpere == null || selectedZone == null) ? null : () async {
                        final result = await FilePicker.platform.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: ['xlsx', 'xls'],
                        );
                        if (result == null || result.files.single.path == null) return;
                        setDialogState(() => importing = true);
                        try {
                          final resp = await ApiService.importSubscribersFromExcel(
                            result.files.single.path!,
                            selectedAmpere!,
                            selectedZone!,
                          );
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          _load();
                          final msg = resp['message'] ?? 'تم الاستيراد';
                          final errs = resp['errors'] as List? ?? [];
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text(errs.isNotEmpty ? '$msg\n${errs.join('\n')}' : msg),
                            backgroundColor: errs.isEmpty ? Colors.green : Colors.orange,
                          ));
                        } catch (e) {
                          setDialogState(() => importing = false);
                          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                            content: Text('خطأ: $e'),
                            backgroundColor: Colors.red,
                          ));
                        }
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(
      title: const Text('المشتركون'),
      actions: [
        IconButton(
          icon: Icon(_selectionMode ? Icons.close : Icons.checklist),
          tooltip: _selectionMode ? 'إنهاء التحديد' : 'تحديد متعدد / تجميد جماعي',
          color: _selectionMode ? Colors.orange : null,
          onPressed: _toggleSelectionMode,
        ),
        IconButton(
          icon: const Icon(Icons.file_upload),
          tooltip: 'استيراد من Excel',
          onPressed: _showImportDialog,
        ),
      ],
    ),
    body: Column(children: [
      Expanded(child: Column(children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Column(children: [
            Row(children: [
              Expanded(child: _buildDropdown(
                label: 'الحي',
                value: _selectedNeighborhood,
                onTap: _showNeighborhoodPicker,
              )),
              const SizedBox(width: 12),
              Expanded(child: _buildDropdown(
                label: 'الأمبير',
                value: _selectedAmpere,
                onTap: _showAmperePicker,
              )),
            ]),
            const SizedBox(height: 10),
            TextField(
              controller: _searchController,
              decoration: InputDecoration(
                hintText: 'ابحث بالاسم...',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: const Icon(Icons.clear),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              ),
              onChanged: (v) => setState(() => _searchQuery = v),
            ),
            const SizedBox(height: 10),
            SizedBox(width: double.infinity, child: MonthYearFilter(
              initialMonth: _filterMonth, initialYear: _filterYear,
              onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
            )),
            const SizedBox(height: 10),
            _buildTotalsCards(),
          ]),
        ),
        Expanded(child: _loading ? const Center(child: CircularProgressIndicator()) : RefreshIndicator(
          onRefresh: _load,
          child: LayoutBuilder(builder: (ctx, c) {
            if (c.maxWidth >= 600) return _buildDesktop();
            return _buildMobile();
          }),
        )),
      ])),
      if (_selectionMode) _buildSelectionBar(),
    ]),
  ));

  Widget _buildTotalsCards() {
    final totals = _totals;
    return Row(children: [
      Expanded(child: _totalCard(
        icon: Icons.bolt,
        color: const Color(0xFF0D47A1),
        label: 'مجموع الكيلوات المستهلكة',
        value: totals != null ? '${(double.tryParse(totals['total_consumption']?.toString() ?? '') ?? 0).toStringAsFixed(1)} ك' : '--',
      )),
      const SizedBox(width: 10),
      Expanded(child: _totalCard(
        icon: Icons.payments,
        color: Colors.green.shade800,
        label: 'مجموع الاشتراك الشهري',
        value: totals != null ? '\$${(double.tryParse(totals['total_monthly_rate']?.toString() ?? '') ?? 0).toStringAsFixed(2)}' : '--',
      )),
    ]);
  }

  Widget _totalCard({required IconData icon, required Color color, required String label, required String value}) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: color.withOpacity(0.3)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(icon, color: color, size: 18),
          const SizedBox(width: 6),
          Expanded(child: Text(label, style: TextStyle(fontSize: 11, color: Colors.grey[700]))),
        ]),
        const SizedBox(height: 6),
        Text(value, style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: color)),
      ]),
    );
  }

  Widget _buildSelectionBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: Colors.white, boxShadow: const [
        BoxShadow(color: Color(0x22000000), blurRadius: 6),
      ]),
      child: _bulking
          ? const Center(child: Padding(padding: EdgeInsets.all(8), child: CircularProgressIndicator()))
          : Row(children: [
              Text('محدد: ${_selectedIds.length}', style: const TextStyle(fontWeight: FontWeight.bold)),
              const Spacer(),
              TextButton.icon(
                onPressed: _selectAllFiltered,
                icon: const Icon(Icons.select_all, size: 18),
                label: const Text('تحديد الكل'),
              ),
              const SizedBox(width: 4),
              ElevatedButton.icon(
                onPressed: _selectedIds.isEmpty ? null : () => _bulkSetStatus(false),
                icon: const Icon(Icons.block, size: 18),
                label: const Text('تجميد'),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
              ),
              const SizedBox(width: 8),
              ElevatedButton.icon(
                onPressed: _selectedIds.isEmpty ? null : () => _bulkSetStatus(true),
                icon: const Icon(Icons.check_circle, size: 18),
                label: const Text('تفعيل'),
                style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white),
              ),
            ]),
    );
  }

  Widget _buildDropdown({required String label, required String? value, required VoidCallback onTap}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Text(label, style: const TextStyle(fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        InkWell(
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minWidth: double.infinity),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            decoration: BoxDecoration(
              border: Border.all(color: Colors.grey.shade400),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Row(children: [
              Expanded(child: Text(
                value ?? 'الكل',
                style: TextStyle(color: value == null ? Colors.grey : null),
              )),
              const Icon(Icons.arrow_drop_down, size: 20),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildDesktop() {
    final filtered = _filteredSubscribers;
    if (filtered.isEmpty) return const Center(child: Text('لا توجد نتائج', style: TextStyle(color: Colors.grey)));
    final grouped = _groupByAmpere(filtered);
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: grouped.entries.map((e) {
        final expanded = _expandedGroups.contains(e.key);
        final rows = expanded ? e.value : e.value.take(_groupRowCap).toList();
        final hidden = e.value.length - rows.length;
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('أمبير ${e.key} - \$${((e.value.first['monthly_rate'] as num?) ?? 0).toStringAsFixed(2)}/شهر (${e.value.length})', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0D47A1))),
          ),
          MouseRegion(cursor: SystemMouseCursors.click, child:          Card(child:          DataTable(columns: [
            if (_selectionMode) const DataColumn(label: Text('')),
            const DataColumn(label: Text('الاسم')), DataColumn(label: Text('المنطقة')), DataColumn(label: Text('المنطقة/الحي')),
            const DataColumn(label: Text('الأمبير')), DataColumn(label: Text('الهاتف')),
            const DataColumn(label: Text('الحالة')), DataColumn(label: Text('الصورة')), DataColumn(label: Text('الديون')), DataColumn(label: Text('')),
          ], rows: rows.map((s) => DataRow(
            selected: _selectedIds.contains(s['id']),
            onSelectChanged: _selectionMode
                ? (_) => _toggleOne(s['id'])
                : (_) => _showDetail(s),
            cells: [
              if (_selectionMode)
                DataCell(Checkbox(
                  value: _selectedIds.contains(s['id']),
                  onChanged: (_) => _toggleOne(s['id']),
                )),
              DataCell(Text(s['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0D47A1)))),
              DataCell(Text(s['zone'] ?? '')),
              DataCell(Text(s['neighborhood'] ?? '')),
              DataCell(Text((s['ampere'] as String?) ?? '')),
              DataCell(Text((s['phone'] as String?) ?? '', textDirection: TextDirection.ltr)),
              DataCell(Chip(label: Text(s['is_active'] == 1 ? 'نشط' : 'غير نشط', style: const TextStyle(color: Colors.white, fontSize: 10)), backgroundColor: s['is_active'] == 1 ? Colors.green : Colors.grey, padding: EdgeInsets.zero, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap)),
              DataCell(_photoIcon(s)),
              DataCell(Text('\$${((s['debtTotal'] as num?) ?? 0).toStringAsFixed(2)}', style: TextStyle(color: (s['debtTotal'] ?? 0) > 0 ? Colors.red : null))),
              DataCell(TextButton(onPressed: () => _showDetail(s), child: const Text('تفاصيل'))),
            ],
          )).toList()))),
          if (hidden > 0 || expanded)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                icon: Icon(expanded ? Icons.unfold_less : Icons.unfold_more, size: 18),
                label: Text(expanded ? 'عرض أقل' : 'عرض الباقي ($hidden)'),
                onPressed: () => setState(() {
                  if (expanded) {
                    _expandedGroups.remove(e.key);
                  } else {
                    _expandedGroups.add(e.key);
                  }
                }),
              ),
            ),
          const SizedBox(height: 16),
        ]);
      }).toList()),
    );
  }

  Widget _buildMobile() {
    final filtered = _filteredSubscribers;
    if (filtered.isEmpty) return const Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
      Icon(Icons.people_outline, size: 64, color: Colors.grey), SizedBox(height: 16), Text('لا توجد نتائج', style: TextStyle(color: Colors.grey))
    ]));
    final grouped = _groupByAmpere(filtered);
    return ListView(padding: const EdgeInsets.all(12), children: grouped.entries.map((e) {
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text('أمبير ${e.key} - \$${((e.value.first['monthly_rate'] as num?) ?? 0).toStringAsFixed(2)}/شهر', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0D47A1))),
        ),
        ...e.value.map((s) => MouseRegion(cursor: SystemMouseCursors.click, child: Card(
          color: _selectedIds.contains(s['id']) ? const Color(0xFFE3F2FD) : null,
          child: ListTile(
          onTap: _selectionMode ? () => _toggleOne(s['id']) : () => _showDetail(s),
          leading: _selectionMode
              ? Checkbox(value: _selectedIds.contains(s['id']), onChanged: (_) => _toggleOne(s['id']))
              : null,
          title: Text(s['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text.rich(TextSpan(children: [
            TextSpan(text: '${s['zone'] ?? ''}'),
            if (s['neighborhood'] != null && (s['neighborhood'] as String).isNotEmpty)
              TextSpan(text: ' | ${s['neighborhood']}'),
            TextSpan(text: ' | ${(s['ampere'] as String?) ?? ''}'),
            if ((s['phone'] as String? ?? '').isNotEmpty)
              WidgetSpan(alignment: PlaceholderAlignment.middle, child: Padding(padding: const EdgeInsets.only(left: 4), child: Text(labelledLtr('هاتف', s['phone'] as String?), textDirection: TextDirection.ltr))),
          ])),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if ((s['debtTotal'] ?? 0) > 0)
              Text('\$${((s['debtTotal'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold)),
            const SizedBox(width: 6),
            _photoIcon(s),
            const SizedBox(width: 6),
            Chip(label: Text(s['is_active'] == 1 ? 'نشط' : 'غير نشط', style: const TextStyle(color: Colors.white, fontSize: 9)),
              backgroundColor: s['is_active'] == 1 ? Colors.green : Colors.grey, padding: EdgeInsets.zero, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap),
          ]),
        )))),
      ]);
    }).toList());
  }
}
