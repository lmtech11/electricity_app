import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../services/api_service.dart';

double _toDouble(dynamic v) => double.tryParse(v?.toString() ?? '') ?? 0.0;
int _toInt(dynamic v) => int.tryParse(v?.toString() ?? '') ?? 0;

class ZoneSubscribers extends StatefulWidget {
  final String zoneName;
  const ZoneSubscribers({super.key, required this.zoneName});

  @override
  State<ZoneSubscribers> createState() => _ZoneSubscribersState();
}

class _ZoneSubscribersState extends State<ZoneSubscribers> {
  List<dynamic> _subscribers = [];
  bool _loading = true;
  String? _error;
  String? _selectedNeighborhood;
  String? _selectedAmpere;
  String _searchQuery = '';
  final _searchController = TextEditingController();
  int _currentSubscriberTab = 0;

  String get _arabicZone => widget.zoneName == 'barouk' ? 'الباروك' : widget.zoneName == 'baissour' ? 'بيصور' : widget.zoneName;

  List<dynamic> get _filtered {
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

  List<dynamic> get _activeFiltered => _filtered.where((s) => _toInt(s['is_active']) == 1).toList();
  List<dynamic> get _inactiveFiltered => _filtered.where((s) => _toInt(s['is_active']) != 1).toList();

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

  @override
  void didChangeDependencies() { super.didChangeDependencies(); _load(); }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() { _loading = true; _error = null; _subscribers = []; });
    try {
      final subscribers = await ApiService.getSubscribers(zone: _arabicZone);
      if (mounted) setState(() { _subscribers = subscribers; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _loading = false; _error = e.toString(); });
    }
  }

  void _showSubscriberForm(Map<String, dynamic>? existing) {
    final nameCtl = TextEditingController(text: existing?['name'] ?? '');
    final addressCtl = TextEditingController(text: existing?['address'] ?? '');
    final neighborhoodCtl = TextEditingController(text: existing != null ? (existing['neighborhood'] as String? ?? '').split('\\').first : '');
    final phoneCtl = TextEditingController();
    final initialReadingCtl = TextEditingController();
    String? ampere = existing != null ? '${(existing['ampere'] as num?)?.toInt() ?? 0}A' : null;

    showDialog(
      context: context,
      builder: (ctx) => Directionality(
        textDirection: TextDirection.rtl,
        child: AlertDialog(
          title: Text(existing != null ? 'تعديل مشترك' : 'إضافة مشترك'),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: nameCtl, decoration: const InputDecoration(labelText: 'الاسم *', border: OutlineInputBorder())),
            const SizedBox(height: 12),
            DropdownButtonFormField<String?>(
              initialValue: ampere,
              decoration: const InputDecoration(labelText: 'الأمبير *', border: OutlineInputBorder()),
              items: _amperes.map((a) => DropdownMenuItem<String?>(value: a, child: Text(a))).toList(),
              onChanged: (v) => ampere = v,
            ),
            const SizedBox(height: 12),
            TextField(controller: addressCtl, decoration: const InputDecoration(labelText: 'العنوان *', border: OutlineInputBorder())),
            const SizedBox(height: 12),
            TextField(controller: neighborhoodCtl, decoration: const InputDecoration(
              labelText: 'الحي *',
              hintText: 'مثال: س (سيتم إضافة الرقم تلقائياً)',
              border: OutlineInputBorder(),
            )),
            const SizedBox(height: 12),
            TextField(controller: phoneCtl, decoration: const InputDecoration(labelText: 'رقم الهاتف', border: OutlineInputBorder()), keyboardType: TextInputType.phone),
            const SizedBox(height: 12),
            if (existing == null) TextField(
              controller: initialReadingCtl,
              decoration: const InputDecoration(labelText: 'العداد القديم *', border: OutlineInputBorder(), hintText: 'أدخل رقم العداد الحالي'),
              keyboardType: TextInputType.number,
            ),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () async {
              if (nameCtl.text.isEmpty || ampere == null || addressCtl.text.isEmpty || neighborhoodCtl.text.isEmpty || (existing == null && initialReadingCtl.text.trim().isEmpty)) {
                ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('جميع الحقول المطلوبة يجب أن تمتلئ'), backgroundColor: Colors.red));
                return;
              }
              try {
                final ampereNum = double.tryParse((ampere ?? '').replaceAll('A', '')) ?? 0;
                final d = <String, dynamic>{
                  'name': nameCtl.text, 'address': addressCtl.text, 'zone': _arabicZone,
                  'ampere': ampereNum, 'neighborhood': neighborhoodCtl.text,
                };
                if (existing != null) {
                  d['monthly_rate'] = _toDouble(existing['monthly_rate']);
                  d['is_active'] = _toInt(existing['is_active']);
                  d['initial_reading'] = _toDouble(existing['initial_reading']);
                  await ApiService.updateSubscriber(existing['id'], d);
                } else {
                  d['initial_reading'] = double.tryParse(initialReadingCtl.text.trim()) ?? 0;
                  final result = await ApiService.createSubscriber(d);
                  if (!mounted) return;
                  Navigator.pop(ctx);
                  _load();
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(result['message'] ?? 'تمت الإضافة'), backgroundColor: Colors.green));
                  return;
                }
                if (!mounted) return;
                Navigator.pop(ctx);
                _load();
              } catch (e) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
              }
            }, child: Text(existing != null ? 'تحديث' : 'إضافة')),
          ],
        ),
      ),
    );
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
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: 'ابحث...', prefixIcon: Icon(Icons.search),
                    border: OutlineInputBorder(), isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                  onChanged: (v) => setDialogState(() => search = v),
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 250,
                  child: ListView(children: [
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
                  ]),
                ),
              ]),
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
                    const Icon(Icons.error_outline, size: 48, color: Colors.red),
                    const SizedBox(height: 16),
                    Text('خطأ: $_error', textAlign: TextAlign.center),
                    const SizedBox(height: 16),
                    ElevatedButton(onPressed: _load, child: const Text('إعادة محاولة')),
                  ],
                ),
              )
            : RefreshIndicator(
                onRefresh: _load,
                child: Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(children: [
                        if (_currentSubscriberTab == 0)
                          SizedBox(width: double.infinity, child: ElevatedButton.icon(
                            onPressed: () => _showSubscriberForm(null),
                            icon: const Icon(Icons.add),
                            label: const Text('إضافة مشترك'),
                            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
                          )),
                        if (_currentSubscriberTab == 0) const SizedBox(height: 10),
                        Row(children: [
                          Expanded(child: _buildDropdown(
                            label: 'الحي', value: _selectedNeighborhood, onTap: _showNeighborhoodPicker,
                          )),
                          const SizedBox(width: 12),
                          Expanded(child: _buildDropdown(
                            label: 'الأمبير', value: _selectedAmpere, onTap: _showAmperePicker,
                          )),
                        ]),
                        const SizedBox(height: 10),
                        TextField(
                          controller: _searchController,
                          decoration: InputDecoration(
                            hintText: 'ابحث بالاسم...',
                            prefixIcon: const Icon(Icons.search),
                            suffixIcon: _searchQuery.isNotEmpty
                                ? IconButton(icon: const Icon(Icons.clear), onPressed: () { _searchController.clear(); setState(() => _searchQuery = ''); })
                                : null,
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                            isDense: true, contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          ),
                          onChanged: (v) => setState(() => _searchQuery = v),
                        ),
                        const SizedBox(height: 10),
                        _buildTabBar(),
                      ]),
                    ),
                    Expanded(child: _buildTabContent()),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildTabBar() {
    final activeCount = _activeFiltered.length;
    final inactiveCount = _inactiveFiltered.length;
    return Container(
      decoration: BoxDecoration(
        color: Colors.grey[200],
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(children: [
        Expanded(child: GestureDetector(
          onTap: () => setState(() => _currentSubscriberTab = 0),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: _currentSubscriberTab == 0 ? const Color(0xFF0D47A1) : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text('نشط ($activeCount)', textAlign: TextAlign.center, style: TextStyle(
              color: _currentSubscriberTab == 0 ? Colors.white : Colors.grey[700],
              fontWeight: FontWeight.bold,
              fontSize: 14,
            )),
          ),
        )),
        Expanded(child: GestureDetector(
          onTap: () => setState(() => _currentSubscriberTab = 1),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: _currentSubscriberTab == 1 ? Colors.red.shade700 : Colors.transparent,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text('مجمد ($inactiveCount)', textAlign: TextAlign.center, style: TextStyle(
              color: _currentSubscriberTab == 1 ? Colors.white : Colors.grey[700],
              fontWeight: FontWeight.bold,
              fontSize: 14,
            )),
          ),
        )),
      ]),
    );
  }

  Widget _buildTabContent() {
    final list = _currentSubscriberTab == 0 ? _activeFiltered : _inactiveFiltered;
    if (list.isEmpty) {
      return Center(
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.people_outline, size: 64, color: Colors.grey),
          const SizedBox(height: 16),
          Text(_currentSubscriberTab == 0 ? 'لا توجد نتائج' : 'لا يوجد مشتركون مجمدون', style: const TextStyle(color: Colors.grey)),
        ]),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      children: list.map((s) => _buildSubscriberCard(s)).toList(),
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
            decoration: BoxDecoration(border: Border.all(color: Colors.grey.shade400), borderRadius: BorderRadius.circular(8)),
            child: Row(children: [
              Expanded(child: Text(value ?? 'الكل', style: TextStyle(color: value == null ? Colors.grey : null))),
              const Icon(Icons.arrow_drop_down, size: 20),
            ]),
          ),
        ),
      ],
    );
  }

  Widget _buildSubscriberCard(dynamic s) {
    final active = _toInt(s['is_active']) == 1;
    final hasPhoto = s['lastReading'] != null && (s['lastReading']['photo_uri'] as String? ?? '').isNotEmpty;
    return MouseRegion(
      cursor: active ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: Opacity(
        opacity: active ? 1.0 : 0.6,
        child: Card(
          margin: const EdgeInsets.only(bottom: 12),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            InkWell(
              onTap: active ? () => context.push('/admin/${widget.zoneName}/subscribers/${s['id']}') : null,
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Expanded(child: Row(children: [
                      Text(s['name'] ?? '', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15, color: active ? null : Colors.grey)),
                      if (!active) ...[const SizedBox(width: 6), Container(padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2), decoration: BoxDecoration(color: Colors.red, borderRadius: BorderRadius.circular(4)), child: const Text('مجمد 🔴', style: TextStyle(color: Colors.white, fontSize: 10)))],
                    ])),
                    Icon(Icons.camera_alt, size: 16, color: hasPhoto ? Colors.green : Colors.grey[300]),
                  ]),
                  const SizedBox(height: 6),
                  Text('${s['zone'] ?? ''} | ${(s['ampere'] as num?)?.toInt() ?? 0}A'),
                  if (s['neighborhood'] != null && (s['neighborhood'] as String).isNotEmpty)
                    Text('الحي: ${s['neighborhood']}'),
                  if ((s['debtTotal'] ?? 0) > 0)
                    Text('الديون: \$${((s['debtTotal'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(color: Colors.red)),
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                if (active) IconButton(
                  icon: const Icon(Icons.edit, size: 20, color: Color(0xFF0D47A1)),
                  onPressed: () => _showSubscriberForm(s),
                  tooltip: 'تعديل',
                ),
                IconButton(
                  icon: Icon(active ? Icons.block : Icons.check_circle, size: 20, color: active ? Colors.orange : Colors.green),
                  onPressed: () async {
                    final confirm = await showDialog<bool>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
                      title: Text(active ? 'تعطيل مشترك' : 'تفعيل مشترك'),
                      content: Text('${active ? 'هل تريد تعطيل اشتراك' : 'هل تريد إعادة تفعيل اشتراك'} ${s['name']}؟'),
                      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: Text(active ? 'تعطيل' : 'تفعيل'))],
                    )));
                    if (confirm == true) {
                      try {
                        if (active) { await ApiService.deactivateSubscriber(s['id']); }
                        else { await ApiService.activateSubscriber(s['id']); }
                        _load();
                      } catch (e) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red)); }
                    }
                  },
                  tooltip: active ? 'تعطيل' : 'تفعيل',
                ),
                IconButton(
                  icon: const Icon(Icons.delete, size: 20, color: Colors.red),
                  onPressed: () async {
                    final confirm = await showDialog<bool>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
                      title: const Text('حذف مشترك'),
                      content: Text('هل أنت متأكد من حذف المشترك ${s['name']}؟'),
                      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف'))],
                    )));
                    if (confirm == true) {
                      try { await ApiService.deleteSubscriber(s['id']); _load(); }
                      catch (e) { ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red)); }
                    }
                  },
                  tooltip: 'حذف',
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }
}