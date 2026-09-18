import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:http/http.dart' as http;
import '../services/auth_service.dart';
import '../services/api_service.dart';
import '../config/api_config.dart';

class ZoneSelectionScreen extends StatefulWidget {
  const ZoneSelectionScreen({super.key});

  @override
  State<ZoneSelectionScreen> createState() => _ZoneSelectionScreenState();
}

class _ZoneSelectionScreenState extends State<ZoneSelectionScreen> {
  List<dynamic> _zones = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      GoRouter.of(context).routeInformationProvider.addListener(_onRouteChanged);
    });
    _loadZones();
  }

  @override
  void dispose() {
    try {
      final router = GoRouter.of(context);
      router.routeInformationProvider.removeListener(_onRouteChanged);
    } catch (_) {}
    super.dispose();
  }

  void _onRouteChanged() {
    _loadZones();
  }

  Future<void> _loadZones() async {
    setState(() => _loading = true);
    try {
      // Debug - direct HTTP call
      try {
        final token = await AuthService.getToken();
        final headers = <String, String>{'Authorization': 'Bearer $token'};
        final uri = Uri.parse('${ApiConfig.baseUrl}/api/zones/summary');
        final response = await http.get(uri, headers: headers);
        print('Zones URL: $uri');
        print('Status code: ${response.statusCode}');
        print('Zones response: ${response.body}');
      } catch (e) {
        print('Debug request error: $e');
      }

      final data = await ApiService.getZonesSummary();
      print('Parsed zones data: $data');
      if (mounted) {
        setState(() {
          _zones = (data['zones'] as List<dynamic>?) ?? [];
          _loading = false;
        });
      }
    } catch (e) {
      print('Zone loading error: $e');
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('ادارة المولدات - الإدارة'),
          actions: [
            IconButton(
              icon: const Icon(Icons.logout),
              onPressed: () async {
                await AuthService.logout();
                if (mounted) context.go('/login');
              },
            ),
          ],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : RefreshIndicator(
                onRefresh: _loadZones,
                child: SingleChildScrollView(
                  physics: AlwaysScrollableScrollPhysics(),
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      const SizedBox(height: 24),
                      const Text(
                        'اختر المنطقة',
                        style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(height: 48),
                      Center(
                        child: LayoutBuilder(
                          builder: (ctx, constraints) {
                            final isMobile = constraints.maxWidth < 600;
                            final cardWidth = isMobile ? double.infinity : 280.0;
                            return Wrap(
                              spacing: 24,
                              runSpacing: 24,
                              alignment: WrapAlignment.center,
                              children: _zones.map((z) => SizedBox(
                                width: cardWidth,
                                child: _buildZoneCard(
                                  context,
                                  z['name'] ?? '',
                                  z['collectors_count'] ?? 0,
                                  z['active_subscribers_count'] ?? 0,
                                  Icons.location_city,
                                ),
                              )).toList(),
                            );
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

  Widget _buildZoneCard(
    BuildContext context,
    String zoneName,
    int collectorsCount,
    int subscribersCount,
    IconData icon,
  ) {
    return Card(
      elevation: 4,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        onTap: () {
          final zoneParam = zoneName == 'الباروك' ? 'barouk' : 'baissour';
          context.push('/admin/$zoneParam');
        },
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 48, color: const Color(0xFF0D47A1)),
              const SizedBox(height: 16),
              Text(
                zoneName,
                style: const TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 16),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.person, size: 16, color: Colors.grey[600]),
                  const SizedBox(width: 4),
                  Text(
                    '$collectorsCount جباة',
                    style: TextStyle(fontSize: 14, color: Colors.grey[600]),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.people, size: 16, color: Colors.grey[600]),
                  const SizedBox(width: 4),
                  Text(
                    '$subscribersCount مشترك',
                    style: TextStyle(fontSize: 14, color: Colors.grey[600]),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: const Color(0xFF0D47A1).withOpacity(0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Text(
                  'اضغط للدخول',
                  style: TextStyle(color: Color(0xFF0D47A1), fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
