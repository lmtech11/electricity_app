import 'package:flutter/material.dart';
import '../services/auth_service.dart';
import '../services/api_service.dart';
import '../services/sync_service.dart';
import '../services/update_check.dart';
import '../models/subscriber.dart';
import '../utils/billing_period.dart';
import '../utils/bidi.dart';
import 'reading_screen.dart';
import 'collect_screen.dart';
import 'collection_view.dart';
import 'annual_subscriptions_view.dart';
import 'unpaid_view.dart';
import 'settings_screen.dart';

class DashboardScreen extends StatefulWidget {
  const DashboardScreen({super.key});

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  List<Subscriber> _subscribers = [];
  bool _loading = true;
  String _userName = '';
  String _userZone = '';
  String _userNeighborhood = '';
  String? _selectedNeighborhood;
  int _readCount = 0;
  int _totalCount = 0;
  int _tabIndex = 0;
  final _collectionKey = GlobalKey<CollectionViewState>();
  final _annualKey = GlobalKey<AnnualSubscriptionsViewState>();
  final _unpaidKey = GlobalKey<UnpaidViewState>();
  final _searchController = TextEditingController();
  String _searchQuery = '';
  bool? _readFilter;
  bool _fromCache = false;
  DateTime? _cachedAt;

  void _onSyncChanged() {
    if (!mounted) return;
    setState(() {});
    // A completed drain means the server state changed: pull a fresh snapshot.
    if (!SyncService.instance.hasPending && !SyncService.instance.isSyncing) {
      _loadData();
    }
  }

  List<String> get _letters {
    final s = <String>{};
    for (final sub in _subscribers) {
      final l = sub.neighborhoodLetter;
      if (l.isNotEmpty) s.add(l);
    }
    return s.toList()..sort();
  }

  List<Subscriber> get _visible {
    final sel = _selectedNeighborhood;
    if (sel == null || sel.isEmpty) return _subscribers;
    return _subscribers.where((s) => s.neighborhoodLetter == sel).toList();
  }

  /// A frozen account (مجمد) is not being read, so it is not part of the reading work at all.
  ///
  /// It used to be listed among the unread, which made it look like reading work outstanding that
  /// could never be finished: a frozen meter is never read, so the card sat in the unread list for
  /// good. They are collected from, not read, and they now have a section of their own.
  List<Subscriber> get _frozen {
    var result = _visible.where((s) => s.isActive == 0).toList();
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return result;
    return result.where((s) {
      return s.name.toLowerCase().contains(q) ||
          s.meterNumber.toLowerCase().contains(q) ||
          s.neighborhood.toLowerCase().contains(q) ||
          (s.zone ?? '').toLowerCase().contains(q);
    }).toList();
  }

  /// The subscribers that are actually up for a reading this month.
  List<Subscriber> get _readable {
    final sel = _selectedNeighborhood;
    final base = (sel == null || sel.isEmpty) ? _subscribers : _subscribers.where((s) => s.neighborhoodLetter == sel);
    return base.where((s) => s.isActive != 0).toList();
  }

  List<Subscriber> get _filtered {
    var result = _readable;
    if (_readFilter != null) {
      result = result.where((s) => _isRead(s) == _readFilter).toList();
    }
    final q = _searchQuery.trim().toLowerCase();
    if (q.isEmpty) return result;
    return result.where((s) {
      return s.name.toLowerCase().contains(q) ||
          s.meterNumber.toLowerCase().contains(q) ||
          s.neighborhood.toLowerCase().contains(q) ||
          (s.zone ?? '').toLowerCase().contains(q);
    }).toList();
  }

  bool _isRead(Subscriber s) {
    if (s.lastReading != null) {
      final bp = BillingPeriod.forReading();
      final r = s.lastReading!;
      return r['month'] == bp.month && r['year'] == bp.year;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    SyncService.instance.addListener(_onSyncChanged);
    _loadData();
    // Tell the collector when a newer app is published, so no phone keeps running an old copy.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) UpdateCheck.promptIfOutdated(context);
    });
  }

  @override
  void dispose() {
    SyncService.instance.removeListener(_onSyncChanged);
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    _userName = (await AuthService.getUserName()) ?? '';
    _userZone = (await AuthService.getUserZone()) ?? '';
    _userNeighborhood = (await AuthService.getUserNeighborhood()) ?? '';
    _annualKey.currentState?.load();
    try {
      // Serves the on-device snapshot when offline and refreshes it when online.
      final res = await ApiService.getZoneSubscribersCached(_userZone);
      if (!mounted) return;
      setState(() {
        _subscribers = res.data.map((e) => Subscriber.fromJson(e)).toList();
        _fromCache = res.fromCache;
        _cachedAt = res.cachedAt;
        if (_selectedNeighborhood != null && !_letters.contains(_selectedNeighborhood)) {
          _selectedNeighborhood = null;
        }
        // The progress bar counts reading work only, so a frozen account is left out: it is never
        // read, and counting it would make the bar permanently short of the end.
        final readable = _readable;
        _totalCount = readable.length;
        _readCount = readable.where(_isRead).length;
        _loading = false;
      });
      if (res.fromCache && res.data.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('لا يوجد اتصال ولا بيانات محفوظة على الجهاز'),
          backgroundColor: Colors.red,
        ));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> _logout() async {
    // Never destroy field data: block sign-out while readings/payments are still unsent.
    final pending = SyncService.instance.pendingCount;
    if (pending > 0) {
      final leave = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('عمليات لم تُرسل'),
          content: Text(
            'يوجد $pending عملية محفوظة على الجهاز ولم تصل إلى الإدارة بعد.\n'
            'سيتم حذفها نهائياً عند تسجيل الخروج.',
            style: const TextStyle(height: 1.5),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('إلغاء'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
              child: const Text('تسجيل الخروج وحذف العمليات'),
            ),
          ],
        ),
      );
      if (leave != true) return;
      // One last attempt so the data is not thrown away while a connection exists.
      await SyncService.instance.syncNow();
    }

    await SyncService.instance.logoutCleanup();
    await AuthService.logout();
    if (!mounted) return;
    Navigator.pushReplacementNamed(context, '/');
  }

  void _onTabChanged(int i) {
    setState(() => _tabIndex = i);
    if (i == 1) {
      _collectionKey.currentState?.load();
    } else if (i == 2) {
      _annualKey.currentState?.load();
    } else if (i == 3) {
      // Loaded on demand rather than with the dashboard: who owes changes all day, and a collector
      // opening the app at the start of a round should not wait on a list they may not need.
      _unpaidKey.currentState?.load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text('مرحباً $_userName'),
          actions: [
            IconButton(
              icon: const Icon(Icons.settings),
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SettingsScreen())),
            ),
            IconButton(icon: const Icon(Icons.logout), onPressed: _logout),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : Column(children: [
                _buildSyncBar(),
                Expanded(
                  child: IndexedStack(
                    index: _tabIndex,
                    children: [
                      _readingsBody(),
                      CollectionView(
                        key: _collectionKey,
                        zone: _userZone,
                        neighborhood: _userNeighborhood,
                        // The حي chips, so a collector can move between neighborhoods the same
                        // way they do in the readings tab.
                        allowedHoods: _letters,
                      ),
                      AnnualSubscriptionsView(key: _annualKey, zone: _userZone, neighborhood: _userNeighborhood),
                      // Who has not paid, with the button that sends the statement. Its own tab
                      // rather than a corner of the collection screen, because chasing someone is a
                      // different job from collecting from them and mixing the two lists hides the
                      // unpaid ones behind whatever month is selected.
                      UnpaidView(
                        key: _unpaidKey,
                        zone: _userZone,
                        neighborhood: _userNeighborhood,
                        allowedHoods: _letters,
                      ),
                    ],
                  ),
                ),
              ]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tabIndex,
          onDestinationSelected: _onTabChanged,
          destinations: const [
            NavigationDestination(icon: Icon(Icons.bolt), label: 'القراءات'),
            NavigationDestination(icon: Icon(Icons.monetization_on), label: 'الجباية'),
            NavigationDestination(icon: Icon(Icons.event_repeat), label: 'السنوية'),
            NavigationDestination(icon: Icon(Icons.mark_email_unread_outlined), label: 'غير مسددين'),
          ],
        ),
      ),
    );
  }

  /// Offline / sync status strip. Always visible so the collector knows whether the data on
  /// screen is live and how many records are still waiting to reach the admin.
  Widget _buildSyncBar() {
    final sync = SyncService.instance;
    final pending = sync.pendingCount;
    final offline = !sync.isOnline;

    if (!offline && pending == 0 && !_fromCache) return const SizedBox.shrink();

    final Color bg;
    final Color fg;
    final IconData icon;
    final String label;

    if (offline) {
      bg = const Color(0xFFE65100).withOpacity(0.12);
      fg = const Color(0xFFE65100);
      icon = Icons.cloud_off;
      final at = _cachedAt ?? sync.lastSyncAt;
      label = pending > 0
          ? 'وضع عدم الاتصال - $pending عملية بانتظار الإرسال${at != null ? ' - آخر تحديث ${_ago(at)}' : ''}'
          : 'وضع عدم الاتصال - عرض بيانات محفوظة${at != null ? ' (${_ago(at)})' : ''}';
    } else if (pending > 0) {
      bg = Colors.orange.withOpacity(0.12);
      fg = Colors.orange.shade800;
      icon = Icons.cloud_upload;
      label = '$pending عملية بانتظار الإرسال';
    } else {
      bg = Colors.blueGrey.withOpacity(0.10);
      fg = Colors.blueGrey.shade700;
      icon = Icons.cloud_done;
      label = 'وضع عدم الاتصال - بيانات محفوظة';
    }

    return Container(
      width: double.infinity,
      color: bg,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: Row(children: [
        Icon(icon, size: 16, color: fg),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            label,
            style: TextStyle(fontSize: 11.5, color: fg, fontWeight: FontWeight.bold),
            overflow: TextOverflow.ellipsis,
          ),
        ),
        if (sync.isSyncing)
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 6),
            child: SizedBox(width: 13, height: 13, child: CircularProgressIndicator(strokeWidth: 2)),
          )
        else
          TextButton.icon(
            onPressed: () async {
              await SyncService.instance.syncNow();
              if (!mounted) return;
              _loadData();
            },
            icon: const Icon(Icons.sync, size: 15),
            label: const Text('إرسال', style: TextStyle(fontSize: 11.5)),
            style: TextButton.styleFrom(
              visualDensity: VisualDensity.compact,
              padding: const EdgeInsets.symmetric(horizontal: 8),
              foregroundColor: fg,
            ),
          ),
      ]),
    );
  }

  static String _ago(DateTime t) {
    final d = DateTime.now().difference(t);
    if (d.inMinutes < 1) return 'الآن';
    if (d.inMinutes < 60) return 'قبل ${d.inMinutes} دقيقة';
    if (d.inHours < 24) return 'قبل ${d.inHours} ساعة';
    return 'قبل ${d.inDays} يوم';
  }

  Widget _readingsBody() {
    final readable = _readable;
    final filtered = _filtered;
    final frozen = _frozen;
    final unread = filtered.where((s) => !_isRead(s)).toList();
    final done = filtered.where(_isRead).toList();
    final nothingToShow = readable.isEmpty && frozen.isEmpty;
    return RefreshIndicator(
      onRefresh: _loadData,
      child: Column(
        children: [
          _buildProgressCard(),
          _buildReadFilterRow(),
          _buildSearchBar(),
          if (_letters.isNotEmpty) _buildFilterRow(),
          Expanded(
            child: nothingToShow
                ? _buildEmpty()
                : filtered.isEmpty && frozen.isEmpty
                    ? _buildSearchEmpty()
                    : ListView(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                        children: [
                          if (unread.isNotEmpty) _sectionHeader('غير مقروء (${unread.length})', Colors.red),
                          ...unread.map((s) => _buildSubscriberCard(s)),
                          if (done.isNotEmpty) _sectionHeader('مقروء (${done.length})', Colors.green),
                          ...done.map((s) => _buildSubscriberCard(s)),
                          // Their own section, so a collector can see at a glance who is not being
                          // read and go straight to collecting from them.
                          if (frozen.isNotEmpty) _sectionHeader('مجمد (${frozen.length})', Colors.orange),
                          ...frozen.map((s) => _buildSubscriberCard(s)),
                        ],
                      ),
          ),
        ],
      ),
    );
  }

  /// Counts for the reading work. A frozen account is excluded: it is never read, so including it
  /// would leave "غير مقروء" permanently higher than the number of readings that can actually be
  /// taken, and the progress bar could never reach the end.
  Widget _buildReadFilterRow() {
    Widget chip(String label, bool? value, int count, Color color) {
      final selected = _readFilter == value;
      return Expanded(child: GestureDetector(
        onTap: () => setState(() => _readFilter = selected ? null : value),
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

    final base = _searchQuery.trim().isEmpty ? _readable : _filtered;
    final read = base.where(_isRead).length;
    final unread = base.length - read;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: Row(children: [
        chip('الكل', null, read + unread, const Color(0xFF0D47A1)),
        chip('غير مقروء', false, unread, Colors.red),
        chip('مقروء', true, read, Colors.green),
      ]),
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
      child: TextField(
        controller: _searchController,
        onChanged: (v) => setState(() => _searchQuery = v),
        decoration: InputDecoration(
          hintText: 'ابحث بالاسم، رقم العداد، أو الحي...',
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
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
          filled: true,
          fillColor: Colors.grey[100],
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 10),
        ),
      ),
    );
  }

  Widget _buildSearchEmpty() {
    return Center(child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [Icon(Icons.search_off, size: 64, color: Colors.grey), SizedBox(height: 16), const Text('لا توجد نتائج مطابقة للبحث', style: TextStyle(color: Colors.grey))],
    ));
  }

  Widget _sectionHeader(String title, Color color) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 10, 4, 4),
      child: Row(children: [
        Container(width: 4, height: 16, color: color),
        const SizedBox(width: 6),
        Text(title, style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold, color: color)),
      ]),
    );
  }

  Widget _buildProgressCard() {
    final progress = _totalCount > 0 ? _readCount / _totalCount : 0.0;
    return Card(
      margin: const EdgeInsets.all(12),
      color: const Color(0xFF0D47A1),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(_userNeighborhood.isNotEmpty
                ? 'الحي المخصص: $_userNeighborhood'
                : '$_userZone', style: const TextStyle(color: Colors.white70, fontSize: 13)),
            const SizedBox(height: 4),
            Text('$_readCount من $_totalCount مشترك تمّت قراءتهم اليوم', style: const TextStyle(color: Colors.white, fontSize: 16)),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(value: progress, minHeight: 8, backgroundColor: Colors.white24, valueColor: const AlwaysStoppedAnimation<Color>(Colors.amber)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFilterRow() {
    return SizedBox(
      height: 40,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        children: [
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: ChoiceChip(
              label: Text('الكل (${_readable.length})'),
              selected: _selectedNeighborhood == null,
              onSelected: (_) => setState(() => _selectedNeighborhood = null),
            ),
          ),
          ..._letters.map((l) => Padding(
            padding: const EdgeInsets.only(left: 4),
            child: ChoiceChip(
              label: Text(l),
              selected: _selectedNeighborhood == l,
              onSelected: (sel) => setState(() => _selectedNeighborhood = sel ? l : null),
            ),
          )),
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    return Center(child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [Icon(Icons.people_outline, size: 64, color: Colors.grey), SizedBox(height: 16), Text(_selectedNeighborhood != null ? 'لا يوجد مشتركين في هذا الحي' : 'لا يوجد مشتركين', style: TextStyle(color: Colors.grey))],
    ));
  }

  Widget _editPhoneDialog(Subscriber sub) {
    final ctrl = TextEditingController(text: sub.phone);
    return AlertDialog(
      title: const Text('رقم هاتف المشترك'),
      content: TextField(
        controller: ctrl,
        keyboardType: TextInputType.phone,
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.left,
        decoration: InputDecoration(
          labelText: 'الهاتف',
          hintText: 'مثال: 03/719130',
          border: const OutlineInputBorder(),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('إلغاء')),
        ElevatedButton(
          onPressed: () async {
            Navigator.pop(context);
            try {
              final res = await SyncService.instance.submitPhoneUpdate(sub.id, ctrl.text);
              if (res != null) await _loadData();
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text(res == null ? 'تم حفظ الرقم محلياً - بانتظار الإرسال' : 'تم حفظ رقم الهاتف'),
                  backgroundColor: res == null ? Colors.orange : Colors.green,
                ));
              }
            } catch (e) {
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text('خطأ: $e'),
                  backgroundColor: Colors.red,
                ));
              }
            }
          },
          child: const Text('حفظ'),
        ),
      ],
    );
  }

  Widget _buildSubscriberCard(Subscriber sub) {
    final readPeriod = BillingPeriod.forReading();
    final collectPeriod = BillingPeriod.forCollection();
    final isFrozen = sub.isActive == 0;
    final hasReading = sub.lastReading != null && sub.lastReading!['month'] == readPeriod.month && sub.lastReading!['year'] == readPeriod.year;
    final chipKind = isFrozen
        ? (Colors.orange, 'مجمد')
        : hasReading
          ? (Colors.green, 'تمّت القراءة ✅')
          : (Colors.red, 'لم يُقرأ بعد 🔴');
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: () async {
          if (isFrozen) {
            await Navigator.push(context, MaterialPageRoute(
              builder: (_) => CollectScreen(subscriber: sub, month: collectPeriod.month, year: collectPeriod.year),
            ));
          } else if (hasReading) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text('تم تسجيل قراءة هذا الشهر مسبقاً. القراءة تُسجّل مرة واحدة شهرياً، وسيُسمح بالتسجيل الشهر القادم'),
              backgroundColor: Colors.orange,
            ));
          } else {
            await Navigator.push(context, MaterialPageRoute(builder: (_) => ReadingScreen(subscriber: sub)));
          }
          _loadData();
        },
        title: Text(sub.name, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text.rich(
          TextSpan(children: [
            TextSpan(text: '${sub.zone ?? ''}'),
            if (sub.neighborhood.isNotEmpty) TextSpan(text: ' | ${sub.neighborhood}'),
            TextSpan(text: sub.ampere),
            if (sub.meterNumber.isNotEmpty) TextSpan(text: ' | عداد ${ltrIsolate(sub.meterNumber)}'),
            if (sub.phone.isNotEmpty) TextSpan(text: ' | هاتف ${ltrIsolate(sub.phone)}'),
          ]),
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.phone, color: Colors.green),
              tooltip: sub.phone.isNotEmpty ? 'تعديل رقم الهاتف' : 'إضافة رقم الهاتف',
              onPressed: () => showDialog(context: context, builder: (_) => _editPhoneDialog(sub)),
            ),
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Chip(
                  label: Text(chipKind.$2, style: const TextStyle(fontSize: 11, color: Colors.white)),
                  backgroundColor: chipKind.$1,
                  padding: EdgeInsets.zero,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                const SizedBox(height: 4),
                Text(
                  isFrozen && sub.debtTotal != null && sub.debtTotal! > 0
                      ? 'دين: \$${sub.debtTotal!.toStringAsFixed(2)}'
                      : '\$${sub.monthlyRate.toStringAsFixed(2)}',
                  style: TextStyle(color: isFrozen ? Colors.red : const Color(0xFF0D47A1), fontWeight: FontWeight.bold),
                ),
              ],
            ),
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Icons.monetization_on, color: Color(0xFF0D47A1)),
              tooltip: 'جباية / تحصيل',
              onPressed: () async {
                await Navigator.push(context, MaterialPageRoute(
                  builder: (_) => CollectScreen(
                    subscriber: sub,
                    month: collectPeriod.month,
                    year: collectPeriod.year,
                  ),
                ));
                _loadData();
              },
            ),
          ],
        ),
      ),
    );
  }
}