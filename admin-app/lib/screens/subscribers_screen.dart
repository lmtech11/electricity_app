import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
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

  List<dynamic> get _filteredSubscribers {
    return _subscribers.where((s) {
      if (_selectedNeighborhood != null && !(s['neighborhood'] as String? ?? '').startsWith(_selectedNeighborhood!)) return false;
      if (_selectedAmpere != null) {
        final a = '${(s['ampere'] as num?)?.toInt() ?? 0}A';
        if (a != _selectedAmpere) return false;
      }
      if (_searchQuery.isNotEmpty) {
        final name = (s['name'] as String? ?? '').toLowerCase();
        if (!name.contains(_searchQuery.toLowerCase())) return false;
      }
      return true;
    }).toList();
  }

  List<String> get _uniqueNeighborhoods {
    final set = <String>{};
    for (final s in _subscribers) {
      final n = s['neighborhood'] as String?;
      if (n != null && n.isNotEmpty) {
        final base = n.split('\\').first.trim();
        if (base.isNotEmpty) set.add(base);
      }
    }
    final list = set.toList();
    list.sort();
    return list;
  }

  static const _amperes = ['1A', '2A', '3A', '5A', '10A'];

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
            ..._amperes.map((a) => SimpleDialogOption(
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
      final a = '${(s['ampere'] as num?)?.toInt() ?? 0}A';
      groups.putIfAbsent(a, () => []).add(s);
    }
    final order = ['1A', '2A', '3A', '5A', '10A'];
    final sorted = <String, List<dynamic>>{};
    for (final k in order) { if (groups.containsKey(k)) sorted[k] = groups[k]!; }
    for (final k in groups.keys) { if (!sorted.containsKey(k)) sorted[k] = groups[k]!; }
    return sorted;
  }

  @override
  Widget build(BuildContext context) => Directionality(textDirection: TextDirection.rtl, child: Scaffold(
    appBar: AppBar(title: const Text('المشتركون')),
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
              DataCell(Text('${(s['ampere'] as num?)?.toInt() ?? 0}A')),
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
            TextSpan(text: ' | ${(s['ampere'] as num?)?.toInt() ?? 0}A'),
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
