import 'package:flutter/material.dart';
import '../services/auth_service.dart';
import '../services/api_service.dart';
import '../models/subscriber.dart';
import 'reading_screen.dart';
import 'collect_screen.dart';
import 'collection_view.dart';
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

  bool _isRead(Subscriber s) {
    if (s.lastReading != null) {
      final now = DateTime.now();
      final r = s.lastReading!;
      return r['month'] == now.month && r['year'] == now.year;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    _userName = (await AuthService.getUserName()) ?? '';
    _userZone = (await AuthService.getUserZone()) ?? '';
    _userNeighborhood = (await AuthService.getUserNeighborhood()) ?? '';
    try {
      final data = await ApiService.getZoneSubscribers(_userZone);
      if (!mounted) return;
      setState(() {
        _subscribers = data.map((e) => Subscriber.fromJson(e)).toList();
        if (_selectedNeighborhood != null && !_letters.contains(_selectedNeighborhood)) {
          _selectedNeighborhood = null;
        }
        final visible = _visible;
        _totalCount = visible.length;
        _readCount = visible.where(_isRead).length;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _loading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))));
    }
  }

  Future<void> _logout() async {
    await AuthService.logout();
    if (!mounted) return;
    Navigator.pushReplacementNamed(context, '/');
  }

  void _onTabChanged(int i) {
    setState(() => _tabIndex = i);
    if (i == 1) {
      _collectionKey.currentState?.load();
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
            : IndexedStack(
                index: _tabIndex,
                children: [
                  _readingsBody(),
                  CollectionView(key: _collectionKey, zone: _userZone, neighborhood: _userNeighborhood),
                ],
              ),
        bottomNavigationBar: NavigationBar(
          selectedIndex: _tabIndex,
          onDestinationSelected: _onTabChanged,
          destinations: const [
            NavigationDestination(icon: Icon(Icons.bolt), label: 'القراءات'),
            NavigationDestination(icon: Icon(Icons.monetization_on), label: 'الجباية'),
          ],
        ),
      ),
    );
  }

  Widget _readingsBody() {
    final visible = _visible;
    final unread = visible.where((s) => !_isRead(s)).toList();
    final done = visible.where(_isRead).toList();
    return RefreshIndicator(
      onRefresh: _loadData,
      child: Column(
        children: [
          _buildProgressCard(),
          if (_letters.isNotEmpty) _buildFilterRow(),
          Expanded(
            child: visible.isEmpty
                ? _buildEmpty()
                : ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                    children: [
                      if (unread.isNotEmpty) _sectionHeader('غير مقروء (${unread.length})', Colors.red),
                      ...unread.map((s) => _buildSubscriberCard(s)),
                      if (done.isNotEmpty) _sectionHeader('مقروء (${done.length})', Colors.green),
                      ...done.map((s) => _buildSubscriberCard(s)),
                    ],
                  ),
          ),
        ],
      ),
    );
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
              label: Text('الكل (${_subscribers.length})'),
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

  Widget _buildSubscriberCard(Subscriber sub) {
    final now = DateTime.now();
    final hasReading = sub.lastReading != null && sub.lastReading!['month'] == now.month && sub.lastReading!['year'] == now.year;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: () async {
          await Navigator.push(context, MaterialPageRoute(builder: (_) => ReadingScreen(subscriber: sub)));
          _loadData();
        },
        title: Text(sub.name, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Text('${sub.zone ?? ''}${sub.neighborhood.isNotEmpty ? ' | ${sub.neighborhood}' : ''}${sub.ampere}${sub.meterNumber.isNotEmpty ? ' | عداد ${sub.meterNumber}' : ''}'),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Chip(
                  label: Text(hasReading ? 'تمّت القراءة ✅' : 'لم يُقرأ بعد 🔴', style: const TextStyle(fontSize: 11, color: Colors.white)),
                  backgroundColor: hasReading ? Colors.green : Colors.red,
                  padding: EdgeInsets.zero,
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                const SizedBox(height: 4),
                Text('\$${sub.monthlyRate.toStringAsFixed(2)}', style: const TextStyle(color: Color(0xFF0D47A1), fontWeight: FontWeight.bold)),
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
                    month: now.month,
                    year: now.year,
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