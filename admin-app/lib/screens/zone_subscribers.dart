import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:file_picker/file_picker.dart';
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
  final FocusNode _listFocus = FocusNode();
  int? _selectedId;
  final Map<int, GlobalKey> _cardKeys = {};

  String get _arabicZone => widget.zoneName == 'barouk' ? 'الباروك' : widget.zoneName == 'baissour' ? 'بيصور' : widget.zoneName;

  List<dynamic> get _currentList => _currentSubscriberTab == 0 ? _activeFiltered : _inactiveFiltered;

  int get _selectedIndex {
    final list = _currentList;
    if (list.isEmpty) return -1;
    final i = list.indexWhere((s) => s['id'] == _selectedId);
    return i >= 0 ? i : 0;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp) { _moveSelection(-1); return KeyEventResult.handled; }
    if (key == LogicalKeyboardKey.arrowDown) { _moveSelection(1); return KeyEventResult.handled; }
    if (key == LogicalKeyboardKey.enter || key == LogicalKeyboardKey.numpadEnter) { _openSelected(); return KeyEventResult.handled; }
    return KeyEventResult.ignored;
  }

  void _moveSelection(int delta) {
    final list = _currentList;
    if (list.isEmpty) return;
    var idx = _selectedIndex + delta;
    idx = idx.clamp(0, list.length - 1);
    setState(() => _selectedId = list[idx]['id'] as int?);
    _scrollToSelected();
  }

  void _openSelected() {
    final list = _currentList;
    final idx = _selectedIndex;
    if (list.isEmpty || idx < 0 || idx >= list.length) return;
    final s = list[idx];
    if (_toInt(s['is_active']) == 1) {
      context.push('/admin/${widget.zoneName}/subscribers/${s['id']}');
    } else {
      _showSubscriberForm(s);
    }
  }

  void _scrollToSelected() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final list = _currentList;
      final idx = _selectedIndex;
      if (list.isEmpty || idx < 0 || idx >= list.length) return;
      final key = _cardKeys[list[idx]['id'] as int];
      final ctx = key?.currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(ctx as BuildContext, alignment: 0.2, duration: const Duration(milliseconds: 200));
      }
    });
  }

  void _syncCardKeys(List<dynamic> list) {
    final ids = list.map((s) => s['id'] as int).toSet();
    _cardKeys.removeWhere((k, v) => !ids.contains(k));
  }

  // Extract letter + number from a meter code like ت/1, ت\1, or plain 5
  (String, int) _parseMeterCode(dynamic s) {
    final code = (s['meter_number'] as String? ?? '').trim();
    final digits = code.replaceAll(RegExp(r'[^0-9]'), '');
    final num = int.tryParse(digits) ?? 999999;
    if (!code.contains(RegExp(r'[/\\]'))) return ('', num);
    final letter = code.split(RegExp(r'[/\\]')).first.trim();
    return (letter, num);
  }

  List<dynamic> get _filtered {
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

  List<dynamic> get _activeFiltered => _filtered.where((s) => _toInt(s['is_active']) == 1).toList();
  List<dynamic> get _inactiveFiltered => _filtered.where((s) => _toInt(s['is_active']) != 1).toList();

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

  List<String> get _ampereOptions => [..._singlePhase, ..._threePhase];

  String? safeAmpereValue(String? v) => v != null && _ampereOptions.contains(v) ? v : null;

  @override
  void initState() { super.initState(); _load(); }

  @override
  void dispose() { _searchController.dispose(); _listFocus.dispose(); super.dispose(); }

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

  Future<void> _showImportDialog() async {
    String? selectedAmpere;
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
                const Text('اختر ملف Excel وحدد الأمبير للمشتركين الجدد'),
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
                      onPressed: selectedAmpere == null ? null : () async {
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
                            _arabicZone,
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

  String _numberOfMeter(dynamic mn) {
    final m = RegExp(r'^[\u0600-\u06FF]+\s*/\s*(\d+)\s*$').firstMatch((mn as String? ?? '').trim());
    return m == null ? '' : m.group(1)!;
  }

  int _nextNumberForLetter(String letter) {
    final l = letter.trim();
    if (l.isEmpty) return 1;
    var max = 0;
    for (final s in _subscribers) {
      final code = (s['meter_number'] as String? ?? '').trim();
      final m = RegExp(r'^[\u0600-\u06FF]+\s*/\s*(\d+)\s*$').firstMatch(code);
      if (m == null) continue;
      if (code.split(RegExp(r'[/\\]')).first.trim() != l) continue;
      final n = int.tryParse(m.group(1)!) ?? 0;
      if (n > max) max = n;
    }
    return max + 1;
  }

  bool _isNumberTaken(String letter, int num, {int? excludeId}) {
    final l = letter.trim();
    for (final s in _subscribers) {
      if (excludeId != null && s['id'] == excludeId) continue;
      final code = (s['meter_number'] as String? ?? '').trim();
      final m = RegExp(r'^[\u0600-\u06FF]+\s*/\s*(\d+)\s*$').firstMatch(code);
      if (m == null) continue;
      if (code.split(RegExp(r'[/\\]')).first.trim() == l && (int.tryParse(m.group(1)!) ?? -1) == num) return true;
    }
    return false;
  }

  void _showSubscriberForm(Map<String, dynamic>? existing) {
    final nameCtl = TextEditingController(text: existing?['name'] ?? '');
    final addressCtl = TextEditingController(text: existing?['address'] ?? '');
    final neighborhoodCtl = TextEditingController(text: existing != null ? (existing['neighborhood'] as String? ?? '').split(RegExp(r'[/\\]')).first : '');
    final phoneCtl = TextEditingController();
    final initialReadingCtl = TextEditingController();
    String? ampere = existing != null ? ((existing['ampere'] as String?) ?? '${(existing['ampere'] as num?)?.toInt() ?? 0}A') : null;

    final initialLetter = neighborhoodCtl.text.trim();
    final numberCtl = TextEditingController(
      text: existing != null
          ? _numberOfMeter(existing['meter_number'])
          : (initialLetter.isNotEmpty ? _nextNumberForLetter(initialLetter).toString() : ''),
    );
    bool numberEdited = false;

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
              initialValue: safeAmpereValue(ampere),
              decoration: InputDecoration(
                labelText: 'الأمبير *',
                border: const OutlineInputBorder(),
                hintText: ampere != null && safeAmpereValue(ampere) == null ? 'القيمة القديمة ($ampere) غير متاحة، اختر بديلاً' : null,
                hintStyle: const TextStyle(color: Colors.orange, fontSize: 12),
              ),
              items: [
                ..._singlePhase.map((a) => DropdownMenuItem<String?>(value: a, child: Text(a))),
                const DropdownMenuItem<String?>(enabled: false, child: Text('--- ثلاثي ---', style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold))),
                ..._threePhase.map((a) => DropdownMenuItem<String?>(value: a, child: Text(a))),
              ],
              onChanged: (v) => ampere = v,
            ),
            const SizedBox(height: 12),
            TextField(controller: addressCtl, decoration: const InputDecoration(labelText: 'العنوان *', border: OutlineInputBorder())),
            const SizedBox(height: 12),
            TextField(controller: neighborhoodCtl, decoration: const InputDecoration(
              labelText: 'الحي *',
              hintText: 'مثال: ب',
              helperText: 'اكتب الحرف فقط، الرقم يُقترح تلقائياً ويمكنك تغييره',
              border: OutlineInputBorder(),
            ), onChanged: (v) {
              if (existing == null && !numberEdited) {
                numberCtl.text = _nextNumberForLetter(v).toString();
              }
            }),
            const SizedBox(height: 12),
            TextField(controller: numberCtl, decoration: const InputDecoration(
              labelText: 'رقم العداد',
              helperText: 'اتركه للترقيم التلقائي، أو اكتب رقماً شاغراً من التسلسل',
              border: OutlineInputBorder(),
            ), keyboardType: TextInputType.number, onChanged: (_) => numberEdited = true),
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
              final letter = neighborhoodCtl.text.trim();
              int? number;
              final numberText = numberCtl.text.trim();
              if (numberText.isNotEmpty) {
                number = int.tryParse(numberText);
                if (number == null || number < 1) {
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('رقم العداد غير صالح (أرقام فقط)'), backgroundColor: Colors.red));
                  return;
                }
                if (_isNumberTaken(letter, number, excludeId: existing?['id'])) {
                  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('هذا الرقم محجوز مسبقاً في الحي $letter'), backgroundColor: Colors.red));
                  return;
                }
              }
              try {
                final d = <String, dynamic>{
                  'name': nameCtl.text, 'address': addressCtl.text, 'zone': _arabicZone,
                  'ampere': ampere, 'neighborhood': neighborhoodCtl.text,
                };
                if (number != null && letter.isNotEmpty) {
                  d['neighborhood'] = '$letter/$number';
                  d['meter_number'] = '$letter/$number';
                }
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

  double _lastReadingOf(dynamic s) {
    final lr = s['lastReading'];
    if (lr is Map && lr['new_reading'] != null) return _toDouble(lr['new_reading']);
    return _toDouble(s['initial_reading']);
  }

  void _showReadingDialog(dynamic s) {
    final newCtl = TextEditingController();
    final oldReading = _lastReadingOf(s);
    bool saving = false;
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
          textDirection: TextDirection.rtl,
          child: AlertDialog(
            title: const Text('تسجيل قراءة العداد'),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text('المشترك: ${s['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
              if ((s['meter_number'] as String? ?? '').isNotEmpty)
                Text('عداد: ${s['meter_number']}'),
              const SizedBox(height: 12),
              Row(children: [
                const Text('العداد القديم: ', style: TextStyle(fontSize: 14)),
                Text(oldReading.toStringAsFixed(0), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: Color(0xFF0D47A1))),
              ]),
              const SizedBox(height: 16),
              TextField(
                controller: newCtl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'العداد الجديد *',
                  hintText: 'أدخل قراءة العداد الجديدة',
                  prefixIcon: Icon(Icons.bolt),
                  border: OutlineInputBorder(),
                ),
              ),
            ]),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
              ElevatedButton(
                onPressed: saving ? null : () async {
                  final newReading = double.tryParse(newCtl.text.trim());
                  if (newReading == null) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى إدخال قراءة صحيحة'), backgroundColor: Colors.red));
                    return;
                  }
                  if (newReading < oldReading) {
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('القراءة الجديدة لا يمكن أن تكون أقل من القديمة'), backgroundColor: Colors.red));
                    return;
                  }
                  setDialogState(() => saving = true);
                  try {
                    final now = DateTime.now();
                    await ApiService.addReading({
                      'subscriber_id': s['id'],
                      'old_reading': oldReading,
                      'new_reading': newReading,
                      'month': now.month,
                      'year': now.year,
                      'date': '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}',
                    });
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    _load();
                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تسجيل القراءة بنجاح'), backgroundColor: Colors.green));
                  } catch (e) {
                    setDialogState(() => saving = false);
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
                  }
                },
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
                child: saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Text('حفظ'),
              ),
            ],
          ),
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
                      onTap: () { setState(() { _selectedNeighborhood = null; }); Navigator.pop(ctx); _listFocus.requestFocus(); },
                    ),
                    ..._uniqueNeighborhoods.where((n) => n.toLowerCase().contains(search.toLowerCase())).map((n) => ListTile(
                      dense: true,
                      title: Text(n, style: TextStyle(fontWeight: _selectedNeighborhood == n ? FontWeight.bold : null)),
                      selected: _selectedNeighborhood == n,
                      onTap: () { setState(() { _selectedNeighborhood = n; }); Navigator.pop(ctx); _listFocus.requestFocus(); },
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
              onPressed: () { setState(() { _selectedAmpere = null; }); Navigator.pop(ctx); _listFocus.requestFocus(); },
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              child: Text('--- أحادي ---', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.grey[500])),
            ),
            ..._singlePhase.map((a) => SimpleDialogOption(
              child: Text(a, style: TextStyle(fontWeight: _selectedAmpere == a ? FontWeight.bold : null)),
              onPressed: () { setState(() { _selectedAmpere = a; }); Navigator.pop(ctx); _listFocus.requestFocus(); },
            )),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 4),
              child: Text('--- ثلاثي ---', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.grey[500])),
            ),
            ..._threePhase.map((a) => SimpleDialogOption(
              child: Text(a, style: TextStyle(fontWeight: _selectedAmpere == a ? FontWeight.bold : null)),
              onPressed: () { setState(() { _selectedAmpere = a; }); Navigator.pop(ctx); _listFocus.requestFocus(); },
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
                          Row(children: [
                            Expanded(child: ElevatedButton.icon(
                              onPressed: () => _showSubscriberForm(null),
                              icon: const Icon(Icons.add),
                              label: const Text('إضافة مشترك'),
                              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 10)),
                            )),
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              onPressed: _showImportDialog,
                              icon: const Icon(Icons.file_upload, size: 18),
                              label: const Text('Excel'),
                              style: ElevatedButton.styleFrom(backgroundColor: Colors.green, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12)),
                            ),
                          ]),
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
                                ? IconButton(icon: const Icon(Icons.clear), onPressed: () { _searchController.clear(); setState(() => _searchQuery = ''); _listFocus.requestFocus(); })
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
          onTap: () => setState(() { _currentSubscriberTab = 0; _selectedId = null; _listFocus.requestFocus(); }),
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
          onTap: () => setState(() { _currentSubscriberTab = 1; _selectedId = null; _listFocus.requestFocus(); }),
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
    final list = _currentList;
    if (list.isEmpty) {
      return Center(
        child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
          Icon(Icons.people_outline, size: 64, color: Colors.grey),
          const SizedBox(height: 16),
          Text(_currentSubscriberTab == 0 ? 'لا توجد نتائج' : 'لا يوجد مشتركون مجمدون', style: const TextStyle(color: Colors.grey)),
        ]),
      );
    }
    _syncCardKeys(list);
    return Focus(
      focusNode: _listFocus,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        children: list.indexed.map((e) {
          final i = e.$1;
          final s = e.$2;
          final key = _cardKeys.putIfAbsent(s['id'] as int, () => GlobalKey())!;
          final selected = s['id'] == _selectedId;
          return KeyedSubtree(key: key, child: _buildSubscriberCard(s, selected: selected));
        }).toList(),
      ),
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

  Widget _counterMini(String label, String value) => Column(children: [
    Text(label, style: const TextStyle(fontSize: 10, color: Colors.grey)),
    Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Color(0xFF0D47A1))),
  ]);

  Widget _buildSubscriberCard(dynamic s, {required bool selected}) {
    final active = _toInt(s['is_active']) == 1;
    final hasPhoto = s['lastReading'] != null && (s['lastReading']['photo_uri'] as String? ?? '').isNotEmpty;
    return MouseRegion(
      cursor: active ? SystemMouseCursors.click : SystemMouseCursors.basic,
      child: Opacity(
        opacity: active ? 1.0 : 0.6,
        child: Card(
          margin: const EdgeInsets.only(bottom: 12),
          elevation: selected ? 6 : 1,
          color: selected ? const Color(0xFFE3F2FD) : null,
          shape: selected
              ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: Color(0xFF0D47A1), width: 2))
              : null,
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            InkWell(
              onTap: () {
                setState(() => _selectedId = s['id'] as int?);
                if (active) context.push('/admin/${widget.zoneName}/subscribers/${s['id']}');
                else _showSubscriberForm(s);
              },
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
                  Text('${s['zone'] ?? ''} | ${s['ampere'] ?? ''}'),
                  if (s['neighborhood'] != null && (s['neighborhood'] as String).isNotEmpty)
                    Text('الحي: ${s['neighborhood']}'),
                  if ((s['debtTotal'] ?? 0) > 0)
                    Text('الديون: \$${((s['debtTotal'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(color: Colors.red)),
                  if (s['lastReading'] is Map && (s['lastReading']['new_reading'] != null))
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(color: const Color(0xFF0D47A1).withOpacity(0.06), borderRadius: BorderRadius.circular(8)),
                        child: Row(children: [
                          Expanded(child: _counterMini('العداد السابق', _toDouble(s['lastReading']['old_reading']).toStringAsFixed(0))),
                          Expanded(child: _counterMini('العداد الجديد', _toDouble(s['lastReading']['new_reading']).toStringAsFixed(0))),
                          Expanded(child: _counterMini('الاستهلاك', '${_toDouble(s['lastReading']['consumption']).toStringAsFixed(0)} ك')),]),
                      ),
                    ),
                  if (s['lastReading'] == null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text('لا توجد قراءة بعد', style: TextStyle(fontSize: 12, color: Colors.grey[500])),
                    ),
                ]),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                IconButton(
                  icon: const Icon(Icons.bolt, size: 20, color: Color(0xFFF9A825)),
                  onPressed: () => _showReadingDialog(s),
                  tooltip: 'تسجيل قراءة',
                ),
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