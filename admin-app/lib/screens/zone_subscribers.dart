import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:file_picker/file_picker.dart';
import '../services/api_service.dart';
import '../utils/billing_period.dart';
import '../utils/bidi.dart';
import '../widgets/month_year_filter.dart';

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
  int? _filterMonth;
  int _filterYear = DateTime.now().year;
  // "كل الشهور" is month 0. A freeze taken with no month picked belongs to the period being
  // collected right now, which is exactly what the server falls back to when given no month.
  int? get _scopeMonth => (_filterMonth != null && _filterMonth! > 0) ? _filterMonth : null;
  Map<String, dynamic>? _totals;
  final FocusNode _listFocus = FocusNode();
  int? _selectedId;
  final Map<int, GlobalKey> _cardKeys = {};
  bool _bulking = false;
  bool _bulkSelection = false;
  final Set<int> _bulkSelectedIds = {};
  bool? _readFilter;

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

  bool _isReadForPeriod(dynamic s) {
    final lr = s['lastReading'];
    if (lr is! Map) return false;
    final bp = BillingPeriod.forReading();
    return _toInt(lr['month']) == bp.month && _toInt(lr['year']) == bp.year;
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
      if (_readFilter != null && _isReadForPeriod(s) != _readFilter) return false;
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
      final subscribers = await ApiService.getSubscribers(
        zone: _arabicZone, month: _scopeMonth, year: _filterYear);
      Map<String, dynamic>? totals;
      try {
        totals = await ApiService.getSubscribersTotals(zone: _arabicZone, month: _scopeMonth, year: _filterYear);
      } catch (_) {}
      if (mounted) setState(() { _subscribers = subscribers; _totals = totals; _loading = false; });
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
                const SizedBox(height: 4),
                const Text('إذا كان عمود الأمبير موجود في الملف سيتم قراءته تلقائياً لكل مشترك', style: TextStyle(fontSize: 11, color: Colors.grey)),
                const SizedBox(height: 16),
                DropdownButtonFormField<String>(
                  decoration: const InputDecoration(
                    labelText: 'الأمبير',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: [
                    const DropdownMenuItem(
                      value: '',
                      child: Text(' تلقائي (من عمود الأمبير في الملف)'),
                    ),
                    const DropdownMenuItem(enabled: false, child: Text('--- أحادي الطور ---', style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold))),
                    ..._singlePhase.map((a) => DropdownMenuItem(value: a, child: Text(a))),
                    const DropdownMenuItem(enabled: false, child: Text('--- ثلاثي الطور ---', style: TextStyle(color: Colors.grey, fontWeight: FontWeight.bold))),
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
                      onPressed: () async {
                        final result = await FilePicker.platform.pickFiles(
                          type: FileType.custom,
                          allowedExtensions: ['xlsx', 'xls'],
                        );
                        if (result == null || result.files.single.path == null) return;
                        setDialogState(() => importing = true);
                        try {
                          final resp = await ApiService.importSubscribersFromExcel(
                            result.files.single.path!,
                            (selectedAmpere ?? '').isEmpty ? '' : selectedAmpere!,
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
    final neighborhoodCtl = TextEditingController(text: existing != null ? (existing['neighborhood'] as String? ?? '').split(RegExp(r'[/\\]')).first : '');
    final phoneCtl = TextEditingController(text: existing?['phone'] ?? '');
    final initialReadingCtl = TextEditingController(
      text: existing != null && _toDouble(existing['initial_reading']) > 0 ? _toDouble(existing['initial_reading']).toStringAsFixed(0) : '',
    );
    final installationCtl = TextEditingController(
      text: existing != null && _toDouble(existing['installation_value']) > 0 ? _toDouble(existing['installation_value']).toStringAsFixed(2) : '',
    );
    bool installationPaid = existing == null ? true : (_toInt(existing['installation_paid']) == 1);
    String? ampere = existing != null ? ((existing['ampere'] as String?) ?? '${(existing['ampere'] as num?)?.toInt() ?? 0}A') : null;

    final initialLetter = neighborhoodCtl.text.trim();
    final numberCtl = TextEditingController(
      text: existing != null
          ? _numberOfMeter(existing['meter_number'])
          : (initialLetter.isNotEmpty ? _nextNumberForLetter(initialLetter).toString() : ''),
    );
    bool numberEdited = false;

    // "العداد الحالي" = the counter value right now. When the collector has already taken a
    // reading, changing it must go through the correction endpoint so consumption, amount,
    // invoice and debt are all recomputed; initial_reading alone is only a starting value.
    final hasReading = existing?['lastReading'] is Map && (existing?['lastReading'] as Map)['id'] != null;
    final lastReadingId = hasReading ? (existing!['lastReading'] as Map)['id'] as int : null;
    final currentCounterCtl = TextEditingController(
      text: existing != null
          ? (_lastReadingOf(existing) > 0 ? _lastReadingOf(existing).toStringAsFixed(0) : '')
          : '',
    );
    final correctionReasonCtl = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => Directionality(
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
            TextField(
              controller: phoneCtl,
              decoration: const InputDecoration(labelText: 'رقم الهاتف', border: OutlineInputBorder()),
              keyboardType: TextInputType.phone,
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.left,
            ),
            const SizedBox(height: 12),
            if (existing == null) TextField(
              controller: initialReadingCtl,
              decoration: const InputDecoration(labelText: 'العداد القديم *', border: OutlineInputBorder(), hintText: 'أدخل رقم العداد الحالي'),
              keyboardType: TextInputType.number,
            ) else ...[
              TextField(
                controller: currentCounterCtl,
                decoration: InputDecoration(
                  labelText: 'العداد الحالي',
                  border: const OutlineInputBorder(),
                  helperText: hasReading
                      ? 'يعدّل آخر قراءة مسجلة ويعيد احتساب الاستهلاك والمبلغ والفاتورة'
                      : 'لا توجد قراءة مسجلة، سيُحفظ كعداد ابتدائي',
                ),
                keyboardType: TextInputType.number,
                textDirection: TextDirection.ltr,
                textAlign: TextAlign.left,
              ),
              if (hasReading) ...[
                const SizedBox(height: 12),
                TextField(
                  controller: correctionReasonCtl,
                  decoration: const InputDecoration(labelText: 'سبب التعديل', border: OutlineInputBorder()),
                ),
              ],
            ],
            const SizedBox(height: 12),
            const Divider(),
            Text('قيمة التركيب', style: const TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            TextField(
              controller: installationCtl,
              decoration: const InputDecoration(labelText: 'قيمة التركيب (\$)', border: OutlineInputBorder(), hintText: '0 = لا يوجد تركيب'),
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
            ),
            const SizedBox(height: 8),
            CheckboxListTile(
              value: installationPaid,
              onChanged: (v) => setDialogState(() => installationPaid = v ?? true),
              title: const Text('مدفوعة / مدفوعة مسبقاً', style: TextStyle(fontSize: 14)),
              controlAffinity: ListTileControlAffinity.leading,
              contentPadding: EdgeInsets.zero,
              dense: true,
            ),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
            ElevatedButton(onPressed: () async {
              if (nameCtl.text.isEmpty || ampere == null || neighborhoodCtl.text.isEmpty || (existing == null && initialReadingCtl.text.trim().isEmpty)) {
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
                  'name': nameCtl.text,
                  'address': existing != null ? (existing['address'] ?? '') : '',
                  'zone': _arabicZone,
                  'ampere': ampere,
                  'neighborhood': neighborhoodCtl.text,
                  'installation_value': double.tryParse(installationCtl.text.trim().replaceAll(',', '')) ?? 0,
                  'installation_paid': installationPaid,
                };
                if (number != null && letter.isNotEmpty) {
                  d['neighborhood'] = '$letter/$number';
                  d['meter_number'] = '$letter/$number';
                }
                if (existing != null) {
                  d['monthly_rate'] = _toDouble(existing['monthly_rate']);
                  d['is_active'] = _toInt(existing['is_active']);
                  d['phone'] = phoneCtl.text.trim();
                  if (initialReadingCtl.text.trim().isNotEmpty) {
                    d['initial_reading'] = double.tryParse(initialReadingCtl.text.trim()) ?? _toDouble(existing['initial_reading']);
                  } else {
                    d['initial_reading'] = _toDouble(existing['initial_reading']);
                  }
                  await ApiService.updateSubscriber(existing['id'], d);

                  // العداد الحالي: with a reading recorded, the change must go through the
                  // correction endpoint so consumption/amount/invoice/debt are recomputed.
                  if (currentCounterCtl.text.trim().isNotEmpty) {
                    final newCounter = double.tryParse(currentCounterCtl.text.trim());
                    if (newCounter != null) {
                      if (hasReading) {
                        final previous = _lastReadingOf(existing);
                        if ((newCounter - previous).abs() > 0.0001) {
                          final reason = correctionReasonCtl.text.trim().isEmpty
                              ? 'تعديل العداد الحالي من صفحة المشتركين'
                              : correctionReasonCtl.text.trim();
                          await ApiService.updateReading(lastReadingId!, newCounter, reason: reason);
                        }
                      } else {
                        d['initial_reading'] = newCounter;
                        await ApiService.updateSubscriber(existing['id'], {'initial_reading': newCounter});
                      }
                    }
                  }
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
    final period = BillingPeriod.forReading();
    int selectedMonth = period.month;
    int selectedYear = period.year;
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
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: DropdownButtonFormField<int>(
                  initialValue: selectedMonth,
                  decoration: const InputDecoration(labelText: 'الشهر', border: OutlineInputBorder(), isDense: true),
                  items: List.generate(12, (i) => DropdownMenuItem(value: i + 1, child: Text(BillingPeriod.arabicMonths[i + 1]))),
                  onChanged: (v) => setDialogState(() => selectedMonth = v ?? selectedMonth),
                )),
                const SizedBox(width: 12),
                Expanded(child: DropdownButtonFormField<int>(
                  initialValue: selectedYear,
                  decoration: const InputDecoration(labelText: 'السنة', border: OutlineInputBorder(), isDense: true),
                  items: List.generate(5, (i) => DropdownMenuItem(value: selectedYear - 2 + i, child: Text('${selectedYear - 2 + i}'))),
                  onChanged: (v) => setDialogState(() => selectedYear = v ?? selectedYear),
                )),
              ]),
              const SizedBox(height: 8),
              Text('إذا كان هناك قراءة مسجلة لهذا المشترك في ذات الشهر فسيتم استبدالها', style: TextStyle(fontSize: 11, color: Colors.grey[600])),
              const SizedBox(height: 12),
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
                      'month': selectedMonth,
                      'year': selectedYear,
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

  // تصحيح العداد - correct a counter a collector entered wrongly, before invoices are generated.
  // Any month can be selected; the server recomputes consumption/amount, refreshes the invoice
  // and debt, and chains the correction forward into later months.
  Future<void> _showEditCounterDialog(dynamic s) async {
    final lastReading = s['lastReading'];
    final hasReading = lastReading is Map && lastReading['id'] != null;
    final readingId = hasReading ? lastReading['id'] as int : null;
    final currentNew = hasReading ? _toDouble(lastReading['new_reading']) : _toDouble(s['initial_reading']);
    final currentOld = hasReading ? _toDouble(lastReading['old_reading']) : _toDouble(s['initial_reading']);

    List<dynamic> history = <dynamic>[];
    final Set<int> invoicedReadingIds = <int>{};
    int? selectedReadingId = readingId;
    double selectedOld = currentOld;
    double selectedNew = currentNew;
    int? selectedMonth;
    int? selectedYear;
    int? selectedInvoiceId;

    final newCtl = TextEditingController(text: currentNew > 0 ? currentNew.toStringAsFixed(0) : '');
    // "العداد الحالي قبل القراءة" is editable too: a collector can capture a wrong starting
    // counter, and the server chains the fix backward into the previous month.
    final oldCtl = TextEditingController(text: currentOld > 0 ? currentOld.toStringAsFixed(0) : '');
    final reasonCtl = TextEditingController();
    bool saving = false;

    if (readingId != null) {
      try {
        final detail = await ApiService.getSubscriberDetail(s['id'] as int);
        history = (detail['readings'] as List?) ?? <dynamic>[];
        for (final inv in (detail['invoices'] as List?) ?? <dynamic>[]) {
          final rid = inv['reading_id'];
          if (rid is num) invoicedReadingIds.add(rid.toInt());
        }
        // readings arrive newest-first; default the dialog to the most recent month
        if (history.isNotEmpty) {
          final newest = history.first as Map;
          final nid = newest['id'] as int;
          if (selectedReadingId != nid) {
            selectedReadingId = nid;
            selectedOld = _toDouble(newest['old_reading']);
            selectedNew = _toDouble(newest['new_reading']);
            selectedMonth = _toInt(newest['month']);
            selectedYear = _toInt(newest['year']);
            selectedInvoiceId = invoicedReadingIds.contains(nid) ? nid : null;
            newCtl.text = selectedNew > 0 ? selectedNew.toStringAsFixed(0) : '';
            oldCtl.text = selectedOld > 0 ? selectedOld.toStringAsFixed(0) : '';
          }
        }
      } catch (_) {}
    }

    if (!mounted) return;
    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          // Resolve the selected reading row into the fields the dialog displays.
          final rows = history;
          final hasInvoice = selectedInvoiceId != null;

          return Directionality(
            textDirection: TextDirection.rtl,
            child: AlertDialog(
              title: const Row(children: [
                Icon(Icons.edit_note, color: Color(0xFF0D47A1)),
                SizedBox(width: 8),
                Text('تصحيح العداد'),
              ]),
              content: SizedBox(
                width: 420,
                child: SingleChildScrollView(
                  child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('المشترك: ${s['name'] ?? ''}', style: const TextStyle(fontWeight: FontWeight.bold)),
                    if ((s['meter_number'] as String? ?? '').isNotEmpty)
                      Text('عداد: ${s['meter_number']}'),
                    const SizedBox(height: 12),

                    if (!hasReading)
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: Colors.orange.withOpacity(0.1), borderRadius: BorderRadius.circular(8)),
                        child: const Text('لا توجد قراءة مسجلة. يمكنك تعديل العداد الابتدائي فقط.', style: TextStyle(fontSize: 12, color: Colors.orange)),
                      ),

                    if (rows.isNotEmpty) ...[
                      const Text('اختر شهر القراءة:', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                      const SizedBox(height: 6),
                      Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: Colors.grey.shade400),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: DropdownButton<int>(
                          isExpanded: true,
                          value: selectedReadingId,
                          underline: const SizedBox.shrink(),
                          items: rows.map((r) {
                            final rid = r['id'] as int;
                            final m = _toInt(r['month']);
                            final y = _toInt(r['year']);
                            return DropdownMenuItem(
                              value: rid,
                              child: Text('شهر $m / $y  —  ${_toDouble(r['new_reading']).toStringAsFixed(0)}', overflow: TextOverflow.ellipsis),
                            );
                          }).toList(),
                          onChanged: (v) {
                            if (v == null) return;
                            final r = rows.firstWhere((e) => e['id'] == v);
                            setDialogState(() {
                              selectedReadingId = v;
                              selectedOld = _toDouble(r['old_reading']);
                              selectedNew = _toDouble(r['new_reading']);
                              selectedMonth = _toInt(r['month']);
                              selectedYear = _toInt(r['year']);
                              selectedInvoiceId = invoicedReadingIds.contains(v) ? v : null;
                              newCtl.text = selectedNew > 0 ? selectedNew.toStringAsFixed(0) : '';
                              oldCtl.text = selectedOld > 0 ? selectedOld.toStringAsFixed(0) : '';
                            });
                          },
                        ),
                      ),
                      const SizedBox(height: 10),
                    ],

                    _infoLine('القراءة الحالية المسجلة', selectedNew.toStringAsFixed(0)),
                    if (selectedMonth != null)
                      _infoLine('الشهر', '$selectedMonth / $selectedYear'),

                    const SizedBox(height: 8),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: hasInvoice ? Colors.red.withOpacity(0.1) : Colors.green.withOpacity(0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Text(
                        hasInvoice
                            ? 'تم توليد فاتورة لهذا الشهر - سيتم تعديل قيمها تلقائياً'
                            : 'لم يتم توليد فاتورة لهذا الشهر بعد',
                        style: TextStyle(fontSize: 12, color: hasInvoice ? Colors.red : Colors.green),
                      ),
                    ),

                    const SizedBox(height: 12),
                    if (selectedReadingId != null) ...[
                      TextField(
                        controller: oldCtl,
                        onChanged: (_) => setDialogState(() {}),
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        decoration: InputDecoration(
                          labelText: 'العداد الحالي قبل القراءة',
                          hintText: 'المسجل حالياً: ${selectedOld.toStringAsFixed(0)}',
                          prefixIcon: const Icon(Icons.history),
                          border: const OutlineInputBorder(),
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'تعديل هذا الرقم سيؤثر على قراءة الشهر السابق أيضاً ليصلح تسلسل العداد',
                        style: TextStyle(fontSize: 11, color: Colors.orange),
                      ),
                      const SizedBox(height: 10),
                    ],
                    TextField(
                      controller: newCtl,
                      onChanged: (_) => setDialogState(() {}),
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'القراءة الصحيحة *',
                        hintText: 'أدخل القراءة الصحيحة للعداد',
                        prefixIcon: Icon(Icons.edit_note),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    if (selectedReadingId != null) ...[
                      const SizedBox(height: 6),
                      Builder(builder: (_) {
                        final o = double.tryParse(oldCtl.text.trim());
                        final n = double.tryParse(newCtl.text.trim());
                        if (o == null || n == null) return const SizedBox.shrink();
                        if (n < o) {
                          return const Text('القراءة الحالية لا يمكن أن تكون أقل من العداد الحالي قبل القراءة',
                              style: TextStyle(fontSize: 11, color: Colors.red));
                        }
                        return Text('الاستهلاك الجديد: ${(n - o).toStringAsFixed(0)}',
                            style: const TextStyle(fontSize: 11, color: Colors.blue));
                      }),
                      const SizedBox(height: 6),
                    ],
                    TextField(
                      controller: reasonCtl,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'سبب التصحيح (اختياري)',
                        hintText: 'مثال: خطأ في القراءة من الجابي',
                        prefixIcon: Icon(Icons.note_alt_outlined),
                        border: OutlineInputBorder(),
                      ),
                    ),
                    const SizedBox(height: 8),
                    const Text('سيتم إعادة حساب الاستهلاك والفواتير والديون تلقائياً', style: TextStyle(fontSize: 12, color: Colors.grey)),
                  ]),
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إلغاء')),
                ElevatedButton(
                  onPressed: saving ? null : () async {
                    final newReading = double.tryParse(newCtl.text.trim());
                    if (newReading == null) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('يرجى إدخال قراءة صحيحة'), backgroundColor: Colors.red));
                      return;
                    }
                    // The pre-reading counter is optional in the payload, but when the admin typed
                    // one it must be a valid, non-negative starting point.
                    double? oldReading;
                    final oldText = oldCtl.text.trim();
                    if (oldText.isNotEmpty) {
                      oldReading = double.tryParse(oldText);
                      if (oldReading == null || oldReading < 0) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('العداد الحالي قبل القراءة غير صالح'), backgroundColor: Colors.red));
                        return;
                      }
                    }
                    if (oldReading != null && newReading < oldReading) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('القراءة الحالية لا يمكن أن تكون أقل من العداد الحالي قبل القراءة'), backgroundColor: Colors.red));
                      return;
                    }
                    final oldChanged = oldReading != null && oldReading != selectedOld;
                    if (newReading == selectedNew && !oldChanged) {
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('لم يتم تغيير أي قيمة'), backgroundColor: Colors.orange));
                      return;
                    }
                    setDialogState(() => saving = true);
                    try {
                      if (selectedReadingId != null) {
                        final res = await ApiService.updateReading(
                          selectedReadingId!,
                          newReading,
                          oldReading: oldReading,
                          reason: reasonCtl.text,
                        );
                        final cascaded = _toInt(res['cascaded_readings']);
                        final fixedPrev = res['previous_reading'] != null;
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        _load();
                        final parts = <String>[];
                        if (fixedPrev) parts.add('تم تعديل قراءة الشهر السابق');
                        if (cascaded > 0) parts.add('تم تحديث $cascaded قراءة لاحقة');
                        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                          content: Text(parts.isEmpty
                              ? 'تم تصحيح العداد بنجاح'
                              : 'تم التصحيح بنجاح - ${parts.join(' - ')}'),
                          backgroundColor: Colors.green,
                        ));
                      } else {
                        final d = <String, dynamic>{
                          'name': s['name'], 'address': s['address'] ?? '', 'zone': s['zone'],
                          'ampere': s['ampere'], 'neighborhood': s['neighborhood'] ?? '',
                          'meter_number': s['meter_number'] ?? '', 'phone': s['phone'] ?? '',
                          'monthly_rate': _toDouble(s['monthly_rate']), 'is_active': _toInt(s['is_active']),
                          'initial_reading': newReading,
                        };
                        await ApiService.updateSubscriber(s['id'], d);
                        if (!ctx.mounted) return;
                        Navigator.pop(ctx);
                        _load();
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تعديل العداد الابتدائي بنجاح'), backgroundColor: Colors.green));
                      }
                    } catch (e) {
                      setDialogState(() => saving = false);
                      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
                    }
                  },
                  style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF0D47A1), foregroundColor: Colors.white),
                  child: saving
                      ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Text('تصحيح'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  Widget _infoLine(String label, String value) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(label, style: const TextStyle(fontSize: 13)),
          Text(value, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14, color: Color(0xFF0D47A1))),
        ]),
      );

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
                            const SizedBox(width: 8),
                            ElevatedButton.icon(
                              onPressed: () => setState(() {
                                _bulkSelection = !_bulkSelection;
                                if (!_bulkSelection) _bulkSelectedIds.clear();
                              }),
                              icon: Icon(_bulkSelection ? Icons.checklist : Icons.checklist_rtl, size: 18),
                              label: Text(_bulkSelection ? 'إنهاء التحديد' : 'تحديد الكل'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _bulkSelection ? const Color(0xFFE65100) : Colors.blueGrey,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
                              ),
                            ),
                          ]),
                        if (_bulkSelection) ...[
                          const SizedBox(height: 10),
                          _buildBulkBar(),
                        ],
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
                        SizedBox(width: double.infinity, child: MonthYearFilter(
                          initialMonth: _filterMonth, initialYear: _filterYear,
                          onChanged: (m, y) { _filterMonth = m; _filterYear = y; _load(); },
                        )),
                        const SizedBox(height: 10),
                        _buildTotalsCards(),
                        const SizedBox(height: 10),
                        if (_currentSubscriberTab == 1) ...[
                          _buildInactiveDebtTotal(),
                          const SizedBox(height: 10),
                        ],
                        _buildReadFilterRow(),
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

  Widget _buildReadFilterRow() {
    final bp = BillingPeriod.forReading();
    final read = _activeFiltered.where(_isReadForPeriod).length;
    final unread = _activeFiltered.where((s) => !_isReadForPeriod(s)).length;
    Widget chip(String label, bool? value, int count, Color color) {
      final selected = _readFilter == value;
      return Expanded(child: GestureDetector(
        onTap: () => setState(() {
          _readFilter = selected ? null : value;
          _selectedId = null;
        }),
        child: Container(
          margin: const EdgeInsets.symmetric(horizontal: 2),
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: selected ? color.withOpacity(0.18) : Colors.grey[100],
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: selected ? color : Colors.grey[300]!),
          ),
          child: Text('$label ($count)', textAlign: TextAlign.center, style: TextStyle(
            fontSize: 11, fontWeight: FontWeight.bold,
            color: selected ? color : Colors.grey[600],
          )),
        ),
      ));
    }
    return Column(children: [
      SizedBox(width: double.infinity, child: Text(
        'حالة قراءة العداد - ${bp.label}',
        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.grey[700]),
        textAlign: TextAlign.center,
      )),
      const SizedBox(height: 6),
      Row(children: [
        chip('الكل', null, read + unread, const Color(0xFF0D47A1)),
        chip('غير مقروء', false, unread, Colors.red),
        chip('مقروء', true, read, Colors.green),
      ]),
    ]);
  }

  Widget _buildTotalsCards() {
    final totals = _totals;
    return Row(children: [
      Expanded(child: _totalCard(
        icon: Icons.bolt,
        color: const Color(0xFF0D47A1),
        label: 'مجموع الكيلوات المستهلكة',
        value: totals != null ? '${_toDouble(totals['total_consumption']).toStringAsFixed(1)} ك' : '--',
      )),
      const SizedBox(width: 10),
      Expanded(child: _totalCard(
        icon: Icons.payments,
        color: Colors.green.shade800,
        label: 'مجموع الاشتراك الشهري',
        value: totals != null ? '\$${_toDouble(totals['total_monthly_rate']).toStringAsFixed(2)}' : '--',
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

  Widget _buildInactiveDebtTotal() {
    final total = _inactiveFiltered.fold<double>(0, (sum, s) => sum + (_toDouble(s['debtTotal'])));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: Colors.red.withOpacity(0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.red.withOpacity(0.3)),
      ),
      child: Row(children: [
        const Icon(Icons.warning_amber, color: Colors.red, size: 18),
        const SizedBox(width: 8),
        Expanded(child: Text(
          'إجمالي ديون المجمدين في هذا الفلتر: \$${total.toStringAsFixed(2)}',
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.red),
        )),
      ]),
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
      // ListView.builder, not ListView(children: ...): a zone can hold 1,200+ subscribers and
      // ListView(children:) builds every card up front, which is what made scrolling stutter.
      child: ListView.builder(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        itemCount: list.length,
        itemBuilder: (context, i) {
          final s = list[i];
          final key = _cardKeys.putIfAbsent(s['id'] as int, () => GlobalKey())!;
          final selected = s['id'] == _selectedId;
          return KeyedSubtree(key: key, child: _buildSubscriberCard(s, selected: selected));
        },
      ),
    );
  }

  void _toggleBulkOne(int id) {
    setState(() {
      if (_bulkSelectedIds.contains(id)) _bulkSelectedIds.remove(id); else _bulkSelectedIds.add(id);
    });
  }

  void _toggleBulkAll() {
    final ids = _currentList.map((s) => s['id'] as int).toSet();
    setState(() {
      final allSelected = ids.isNotEmpty && ids.every(_bulkSelectedIds.contains);
      if (allSelected) _bulkSelectedIds.removeAll(ids); else _bulkSelectedIds.addAll(ids);
    });
  }

  Future<void> _bulkSetStatus(bool active) async {
    if (_bulkSelectedIds.isEmpty) return;
    final count = _bulkSelectedIds.length;
    setState(() => _bulking = true);
    try {
      await ApiService.bulkUpdateSubscribers(
          _bulkSelectedIds.toList(), active, month: _scopeMonth, year: _filterYear);
      if (!mounted) return;
      setState(() { _bulkSelection = false; _bulkSelectedIds.clear(); _bulking = false; });
      _load();
      final scope = _scopeMonth != null ? ' عن ${arabicMonths[_scopeMonth! - 1]}' : '';
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text('تم ${active ? 'تفعيل' : 'تجميد'} $count مشترك$scope بنجاح'), backgroundColor: Colors.green,
      ));
    } catch (e) {
      if (!mounted) return;
      setState(() => _bulking = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
    }
  }

  Widget _buildBulkBar() {
    final ids = _currentList.map((s) => s['id'] as int).toSet();
    final allSelected = ids.isNotEmpty && ids.every(_bulkSelectedIds.contains);
    final count = _bulkSelectedIds.length;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(color: const Color(0xFFE65100).withOpacity(0.08), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFE65100).withOpacity(0.3))),
      child: Row(children: [
        Checkbox(value: allSelected, onChanged: (_) => _toggleBulkAll()),
        Text('تحديد الكل (${_currentList.length})', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
        const Spacer(),
        Chip(label: Text('محدد: $count', style: const TextStyle(fontWeight: FontWeight.bold))),
        const SizedBox(width: 4),
        ElevatedButton(
          onPressed: _bulking || count == 0 ? null : () => _bulkSetStatus(false),
          style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 12), visualDensity: VisualDensity.compact),
          child: _bulking ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Text('تجميد'),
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

  Future<void> _resetCounter(dynamic s) async {
    final id = (s['id'] as num).toInt();
    final confirm = await showDialog<bool>(context: context, builder: (ctx) => Directionality(textDirection: TextDirection.rtl, child: AlertDialog(
      title: const Text('تصفير العداد'),
      content: Text('سيتم تصفير العداد الحالي للمشترك ${s['name']} إلى صفر ليبدأ الاحتساب من جديد. المبالغ المفوترة سابقاً تبقى كما هي.'),
      actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')), ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('تصفير'))],
    )));
    if (confirm != true) return;
    try {
      await ApiService.resetSubscriberCounter(id);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('تم تصفير العداد'), backgroundColor: Colors.green));
      _load();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: Colors.red));
    }
  }

  Widget _buildSubscriberCard(dynamic s, {required bool selected}) {
    final active = _toInt(s['is_active']) == 1;
    final lr = s['lastReading'] is Map ? s['lastReading'] as Map : null;
    final bp = BillingPeriod.forReading();
    // The card rolls over on the 25th: when the most recent reading belongs to a previous month,
    // that month's ending counter is shown as this month's "العداد السابق" and the new counter is
    // shown as waiting, instead of continuing to display the old month's old/new pair.
    final lastIsCurrent = lr != null &&
        _toInt(lr['month']) == bp.month &&
        _toInt(lr['year']) == bp.year;
    // The camera icon reflects THIS month's photo, so on a new reading month it stays grey until
    // the collector photographs this month's meter.
    final hasPhoto = lastIsCurrent && (lr?['photo_uri'] as String? ?? '').isNotEmpty;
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
                  if ((s['phone'] as String? ?? '').isNotEmpty)
                    Text(labelledLtr('هاتف', s['phone'] as String?), style: const TextStyle(fontSize: 13)),
                  if (_toDouble(s['installation_value']) > 0 && _toInt(s['installation_paid']) != 1)
                    Text('تركيب غير مدفوع: \$${_toDouble(s['installation_value']).toStringAsFixed(2)}', style: const TextStyle(color: Colors.orange, fontWeight: FontWeight.bold)),
                  if ((s['debtTotal'] ?? 0) > 0)
                    Text('الديون: \$${((s['debtTotal'] as num?) ?? 0).toStringAsFixed(2)}', style: const TextStyle(color: Colors.red)),
                  if (lr != null && lr['new_reading'] != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(color: const Color(0xFF0D47A1).withOpacity(0.06), borderRadius: BorderRadius.circular(8)),
                        child: lastIsCurrent
                            ? Row(children: [
                                Expanded(child: _counterMini('العداد السابق', _toDouble(lr['old_reading']).toStringAsFixed(0))),
                                Expanded(child: _counterMini('العداد الجديد', _toDouble(lr['new_reading']).toStringAsFixed(0))),
                                Expanded(child: _counterMini('الاستهلاك', '${_toDouble(lr['consumption']).toStringAsFixed(0)} ك')),
                              ])
                            : Row(children: [
                                Expanded(child: _counterMini('العداد السابق', _toDouble(lr['new_reading']).toStringAsFixed(0))),
                                Expanded(child: _counterMini('العداد الجديد', 'بانتظار القراءة')),
                                Expanded(child: _counterMini('الاستهلاك', '—')),
                              ]),
                      ),
                    ),
                  if (lr == null)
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
                IconButton(
                  icon: const Icon(Icons.edit_note, size: 20, color: Colors.indigo),
                  onPressed: () => _showEditCounterDialog(s),
                  tooltip: 'تصحيح العداد',
                ),
                IconButton(
                  icon: const Icon(Icons.border_color, size: 20, color: Color(0xFF00897B)),
                  onPressed: () => _resetCounter(s),
                  tooltip: 'تصفير العداد',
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