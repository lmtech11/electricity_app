import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../services/api_service.dart';
import '../widgets/month_year_filter.dart';

class ZoneCollectors extends StatefulWidget {
  final String zoneName;
  const ZoneCollectors({super.key, required this.zoneName});

  @override
  State<ZoneCollectors> createState() => _ZoneCollectorsState();
}

class _ZoneCollectorsState extends State<ZoneCollectors> {
  List<dynamic> _collectors = [];
  bool _loading = true;
  String? _error;
  int? _filterMonth;
  int _filterYear = DateTime.now().year;

  String get _arabicZone => widget.zoneName == 'barouk' ? 'الباروك' : widget.zoneName == 'baissour' ? 'بيصور' : widget.zoneName;

  @override
  void initState() { super.initState(); _load(); }

  @override
  void didChangeDependencies() { super.didChangeDependencies(); _load(); }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() { _loading = true; _error = null; _collectors = []; });
    try {
      final raw = await ApiService.getCollectors(zone: _arabicZone);
      final enriched = (await Future.wait(raw.map((c) async {
        try {
          final s = await ApiService.getCollectorStats(c['id'], month: _filterMonth, year: _filterYear);
          return <String, dynamic>{...c as Map<String, dynamic>, ...s as Map<String, dynamic>};
        } catch (_) { return c as Map<String, dynamic>; }
      }))).cast<Map<String, dynamic>>();
      if (mounted) { setState(() { _collectors = enriched; _loading = false; _error = null; }); }
    } catch (e) { if (mounted) { setState(() { _loading = false; _error = e.toString(); _collectors = []; }); } }
  }

  void _showCollectorForm(dynamic existing) async {
    existing = existing is Map<String, dynamic> ? existing : (existing is Map ? Map<String, dynamic>.from(existing as Map) : null);
    final nameCtl = TextEditingController(text: existing?['name'] ?? '');
    final phoneCtl = TextEditingController(text: existing?['phone'] ?? '');
    final passCtl = TextEditingController();

    List<String> hoods = [];
    try { hoods = await ApiService.getNeighborhoods(_arabicZone); } catch (_) {}

    final selectedHoods = <String>{
      ...((existing?['neighborhood'] ?? '').toString().split(',').map((h) => h.trim()).where((h) => h.isNotEmpty)),
    };

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: Text(existing != null ? 'تعديل جابي' : 'إضافة جابي'),
            content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: nameCtl, decoration: const InputDecoration(labelText: 'الاسم *', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(controller: phoneCtl, decoration: const InputDecoration(labelText: 'رقم الهاتف *', border: OutlineInputBorder()), keyboardType: TextInputType.phone),
              const SizedBox(height: 12),
              TextField(controller: passCtl, decoration: InputDecoration(labelText: existing != null ? 'كلمة المرور (اترك فارغاً)' : 'كلمة المرور *', border: const OutlineInputBorder()), obscureText: true),
              const SizedBox(height: 12),
              if (hoods.isEmpty)
                const Text('لا توجد أحياء مسجلة في هذه المنطقة بعد', style: TextStyle(color: Colors.grey, fontSize: 12))
              else ...[
                Align(alignment: Alignment.centerRight, child: Text('الأحياء المخصصة (تستطيع اختيار أكثر من واحد):', style: TextStyle(fontSize: 12, color: Colors.grey[700]))),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: hoods.map((h) => FilterChip(
                    label: Text(h, style: const TextStyle(fontSize: 13)),
                    selected: selectedHoods.contains(h),
                    onSelected: (sel) => setDialogState(() {
                      if (sel) { selectedHoods.add(h); } else { selectedHoods.remove(h); }
                    }),
                  )).toList(),
                ),
              ],
              if (selectedHoods.isEmpty && hoods.isNotEmpty)
                const Padding(padding: EdgeInsets.only(top: 6), child: Text('بدون تحديد: سيرى الجابي كل أحياء المنطقة', style: TextStyle(color: Colors.orange, fontSize: 11))),
            ])),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton(onPressed: () async {
                if (nameCtl.text.isEmpty || phoneCtl.text.isEmpty || (existing == null && passCtl.text.isEmpty)) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('جميع الحقول المطلوبة يجب أن تمتلئ'), backgroundColor: Colors.red));
                  return;
                }
                final hn = selectedHoods.join(',');
                try {
                  final d = <String, dynamic>{'name': nameCtl.text, 'phone': phoneCtl.text, 'role': 'collector', 'zone': _arabicZone, 'neighborhood': hn};
                  if (passCtl.text.isNotEmpty) d['password'] = passCtl.text;
                  if (existing != null) { await ApiService.updateUser(existing['id'], d); }
                  else { d['password'] = passCtl.text; await ApiService.createUser(d); }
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
            : Column(children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
                  child: Column(children: [
                    SizedBox(width: double.infinity, child: ElevatedButton.icon(
                      onPressed: () => _showCollectorForm(null),
                      icon: const Icon(Icons.add),
                      label: const Text('إضافة جابي'),
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
                    )),
                    const SizedBox(height: 8),
                    MonthYearFilter(
                      initialMonth: _filterMonth, initialYear: _filterYear,
                      onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
                    ),
                  ]),
                ),
                Expanded(child: _collectors.isEmpty
                    ? const Center(child: Text('لا توجد جباة'))
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView.builder(
                          padding: const EdgeInsets.all(12),
                          itemCount: _collectors.length,
                          itemBuilder: (ctx, i) => _buildCollectorCard(_collectors[i]),
                        ),
                      )),
              ]),
      ),
    );
  }

  void _showDetail(dynamic c) {
    final zone = (c['zone'] ?? c['collector_zone'] ?? '').toString();
    final zoneParam = zone == 'الباروك' ? 'barouk' : 'baissour';
    context.push('/admin/$zoneParam/collectors/${c['id']}?name=${Uri.encodeComponent(c['name'] ?? '')}&zone=${Uri.encodeComponent(zone)}&month=${_filterMonth ?? ''}&year=$_filterYear');
  }

  Widget _buildCollectorCard(dynamic c) {
    final monthCollected = (c['monthCollected'] as num?) ?? (c['collected'] as num?) ?? 0;
    final subs = (c['subscribers'] as List<dynamic>?) ?? [];
    final displaySubs = subs.take(5).toList();
    final remaining = subs.length - 5;
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          onTap: () => _showDetail(c),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                CircleAvatar(backgroundColor: Colors.blue.shade100, child: Icon(Icons.person, color: Colors.blue.shade700)),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(c['name'] ?? '', style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                  Text([c['zone'] ?? c['collector_zone'] ?? '', if ((c['neighborhood'] ?? '').toString().isNotEmpty) 'حي ${c['neighborhood']}'].join(' | '), style: TextStyle(color: Colors.grey[600], fontSize: 13)),
                ])),
                Text('\$${monthCollected.toStringAsFixed(0)}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.green)),
              ]),
              if (displaySubs.isNotEmpty) ...[
                const SizedBox(height: 12),
                Text('جبى من هذا الشهر:', style: TextStyle(fontSize: 13, color: Colors.grey[700])),
                const SizedBox(height: 4),
                ...displaySubs.map((s) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 1),
                  child: Row(children: [
                    _statusIcon(s['status'] as String?),
                    const SizedBox(width: 4),
                    Expanded(child: Text(s['name'] ?? '', style: const TextStyle(fontSize: 13))),
                    Text('\$${((s['amount_paid'] as num?) ?? 0).toStringAsFixed(0)}', style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  ]),
                )),
                if (remaining > 0)
                  Padding(padding: const EdgeInsets.only(top: 2), child: Text('و$remaining آخرين...', style: TextStyle(color: Colors.grey[500], fontSize: 12, fontStyle: FontStyle.italic))),
              ],
            ]),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
          child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
            IconButton(
              icon: const Icon(Icons.edit, size: 20, color: Color(0xFF0D47A1)),
              onPressed: () => _showCollectorForm(c),
              tooltip: 'تعديل',
            ),
            IconButton(
              icon: const Icon(Icons.delete, size: 20, color: Colors.red),
              onPressed: () async {
                final confirm = await showDialog<bool>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
                  title: const Text('حذف جابي'),
                  content: Text('هل أنت متأكد من حذف ${c['name']}؟'),
                  actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('حذف'))],
                )));
                if (confirm == true) {
                  try { await ApiService.deleteUser(c['id']); _load(); }
                  catch (e) {
                    final msg = e.toString().replaceFirst('Exception: ', '');
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), backgroundColor: Colors.red));
                  }
                }
              },
              tooltip: 'حذف',
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _statusIcon(String? status) {
    switch (status) {
      case 'paid': return const Icon(Icons.check_circle, size: 16, color: Colors.green);
      case 'partial': return const Icon(Icons.adjust, size: 16, color: Colors.orange);
      case 'debt': return const Icon(Icons.cancel, size: 16, color: Colors.red);
      default: return const Icon(Icons.help_outline, size: 16, color: Colors.grey);
    }
  }
}