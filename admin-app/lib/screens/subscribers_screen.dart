import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:file_picker/file_picker.dart';
import '../services/api_service.dart';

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
      final subs = await ApiService.getSubscribers();
      if (mounted) setState(() { _subscribers = subs; _loading = false; });
    } catch (e) { if (mounted) setState(() => _loading = false); }
  }

  void _showDetail(dynamic subscriber) {
    final zone = subscriber['zone'] as String? ?? '';
    context.push('/admin/$zone/subscribers/${subscriber['id']}');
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
          icon: const Icon(Icons.file_upload),
          tooltip: 'استيراد من Excel',
          onPressed: _showImportDialog,
        ),
      ],
    ),
    body: Column(children: [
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
        ]),
      ),
      Expanded(child: _loading ? const Center(child: CircularProgressIndicator()) : RefreshIndicator(
        onRefresh: _load,
        child: LayoutBuilder(builder: (ctx, c) {
          if (c.maxWidth >= 600) return _buildDesktop();
          return _buildMobile();
        }),
      )),
    ]),
  ));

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
        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text('أمبير ${e.key} - \$${((e.value.first['monthly_rate'] as num?) ?? 0).toStringAsFixed(2)}/شهر', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF0D47A1))),
          ),
          MouseRegion(cursor: SystemMouseCursors.click, child: Card(child:           DataTable(columns: const [
            DataColumn(label: Text('الاسم')), DataColumn(label: Text('المنطقة')), DataColumn(label: Text('المنطقة/الحي')),
            DataColumn(label: Text('الأمبير')),
            DataColumn(label: Text('الحالة')), DataColumn(label: Text('الصورة')), DataColumn(label: Text('الديون')), DataColumn(label: Text('')),
          ], rows: e.value.map((s) => DataRow(
            onSelectChanged: (_) => _showDetail(s),
            cells: [
              DataCell(Text(s['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold, color: Color(0xFF0D47A1)))),
              DataCell(Text(s['zone'] ?? '')),
              DataCell(Text(s['neighborhood'] ?? '')),
              DataCell(Text((s['ampere'] as String?) ?? '')),
              DataCell(Chip(label: Text(s['is_active'] == 1 ? 'نشط' : 'غير نشط', style: const TextStyle(color: Colors.white, fontSize: 10)), backgroundColor: s['is_active'] == 1 ? Colors.green : Colors.grey, padding: EdgeInsets.zero, materialTapTargetSize: MaterialTapTargetSize.shrinkWrap)),
              DataCell(_photoIcon(s)),
              DataCell(Text('\$${((s['debtTotal'] as num?) ?? 0).toStringAsFixed(2)}', style: TextStyle(color: (s['debtTotal'] ?? 0) > 0 ? Colors.red : null))),
              DataCell(TextButton(onPressed: () => _showDetail(s), child: const Text('تفاصيل'))),
            ],
          )).toList()))),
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
        ...e.value.map((s) => MouseRegion(cursor: SystemMouseCursors.click, child: Card(child: ListTile(
          onTap: () => _showDetail(s),
          title: Text(s['name'] ?? '', style: const TextStyle(fontWeight: FontWeight.bold)),
          subtitle: Text.rich(TextSpan(children: [
            TextSpan(text: '${s['zone'] ?? ''}'),
            if (s['neighborhood'] != null && (s['neighborhood'] as String).isNotEmpty)
              TextSpan(text: ' | ${s['neighborhood']}'),
            TextSpan(text: ' | ${(s['ampere'] as String?) ?? ''}'),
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
