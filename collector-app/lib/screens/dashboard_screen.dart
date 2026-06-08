import 'package:flutter/material.dart';
import '../services/auth_service.dart';
import '../services/api_service.dart';
import '../models/subscriber.dart';
import 'reading_screen.dart';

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
  int _readCount = 0;
  int _totalCount = 0;

  @override
  void initState() {
    super.initState();
    _loadData();
  }

  Future<void> _loadData() async {
    _userName = (await AuthService.getUserName()) ?? '';
    _userZone = (await AuthService.getUserZone()) ?? '';
    try {
      final data = await ApiService.getZoneSubscribers(_userZone);
      if (!mounted) return;
      final now = DateTime.now();
      setState(() {
        _subscribers = data.map((e) => Subscriber.fromJson(e)).toList();
        _totalCount = _subscribers.length;
        _readCount = _subscribers.where((s) {
          if (s.lastReading != null) {
            final r = s.lastReading!;
            return r['month'] == now.month && r['year'] == now.year;
          }
          return false;
        }).length;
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

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text('مرحباً $_userName'),
          actions: [IconButton(icon: const Icon(Icons.logout), onPressed: _logout)],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _loadData,
                child: Column(
                  children: [
                    _buildProgressCard(),
                    Expanded(child: _subscribers.isEmpty ? _buildEmpty() : _buildList()),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _buildProgressCard() {
    final progress = _totalCount > 0 ? _readCount / _totalCount : 0.0;
    return Card(
      margin: const EdgeInsets.all(12),
      color: const Color(0xFF1B5E20),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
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

  Widget _buildEmpty() {
    return const Center(child: Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [Icon(Icons.people_outline, size: 64, color: Colors.grey), SizedBox(height: 16), Text('لا يوجد مشتركين', style: TextStyle(color: Colors.grey))],
    ));
  }

  Widget _buildList() {
    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      itemCount: _subscribers.length,
      itemBuilder: (ctx, i) {
        final sub = _subscribers[i];
        final now = DateTime.now();
        final hasReading = sub.lastReading != null && sub.lastReading!['month'] == now.month && sub.lastReading!['year'] == now.year;
        return Card(
          child: ListTile(
            onTap: () async {
              await Navigator.push(context, MaterialPageRoute(builder: (_) => ReadingScreen(subscriber: sub)));
              _loadData();
            },
            title: Text(sub.name, style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text('${sub.zone ?? ''} | ${sub.ampere} أمبير'),
            trailing: Column(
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
                Text('\$${sub.monthlyRate.toStringAsFixed(2)}', style: const TextStyle(color: Color(0xFF1B5E20), fontWeight: FontWeight.bold)),
              ],
            ),
          ),
        );
      },
    );
  }
}
