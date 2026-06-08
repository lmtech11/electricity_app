import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../services/auth_service.dart';
import 'zone_dashboard_home.dart';
import 'zone_collectors.dart';
import 'zone_subscribers.dart';
import 'zone_invoices.dart';
import 'zone_debts.dart';
import 'zone_settings.dart';
import 'zone_expenses.dart';

class ZoneDashboardScreen extends StatefulWidget {
  final String zoneName;

  const ZoneDashboardScreen({super.key, required this.zoneName});

  @override
  State<ZoneDashboardScreen> createState() => _ZoneDashboardScreenState();
}

class _ZoneDashboardScreenState extends State<ZoneDashboardScreen> {
  int _currentIndex = 0;

  static const _navItems = [
    _NavItem('الرئيسية', Icons.dashboard),
    _NavItem('الجباة', Icons.person),
    _NavItem('المشتركون', Icons.people),
    _NavItem('الفواتير', Icons.receipt),
    _NavItem('الديون', Icons.warning),
    _NavItem('المصاريف', Icons.build),
    _NavItem('الإعدادات', Icons.settings),
  ];

  late final List<Widget> _screens;

  @override
  void initState() {
    super.initState();
    _screens = [
      ZoneDashboardHome(zoneName: widget.zoneName),
      ZoneCollectors(zoneName: widget.zoneName),
      ZoneSubscribers(zoneName: widget.zoneName),
      ZoneInvoices(zoneName: widget.zoneName),
      ZoneDebts(zoneName: widget.zoneName),
      ZoneExpenses(zoneName: widget.zoneName),
      ZoneSettings(zoneName: widget.zoneName),
    ];
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (ctx, constraints) {
        final isDesktop = constraints.maxWidth >= 600;
        if (isDesktop) return _buildDesktop();
        return _buildMobile();
      },
    );
  }

  Widget _buildDesktop() {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        body: Row(
          children: [
            Theme(
              data: ThemeData(
                navigationRailTheme: NavigationRailThemeData(
                  backgroundColor: const Color(0xFF0D47A1),
                  indicatorColor: Colors.white24,
                ),
              ),
              child: NavigationRail(
                selectedIndex: _currentIndex,
                onDestinationSelected: (i) => setState(() => _currentIndex = i),
                labelType: NavigationRailLabelType.all,
                leading: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Column(
                    children: [
                      const Icon(
                        Icons.electrical_services,
                        size: 36,
                        color: Colors.white,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        widget.zoneName,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                  ),
                ),
                destinations: _navItems
                    .map(
                      (e) => NavigationRailDestination(
                        icon: Icon(e.icon, color: Colors.white70),
                        selectedIcon: Icon(e.icon, color: Colors.white),
                        label: Text(
                          e.label,
                          style: TextStyle(
                            fontSize: 12,
                            color: _currentIndex == _navItems.indexOf(e)
                                ? Colors.white
                                : Colors.white70,
                          ),
                        ),
                      ),
                    )
                    .toList(),
                trailing: Padding(
                  padding: const EdgeInsets.all(8),
                  child: IconButton(
                    icon: const Icon(Icons.arrow_back, color: Colors.white70),
                    onPressed: () => context.pop(),
                    tooltip: 'رجوع للمناطق',
                  ),
                ),
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(child: _screens[_currentIndex]),
          ],
        ),
      ),
    );
  }

  Widget _buildMobile() {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: Text('${widget.zoneName} - ${_navItems[_currentIndex].label}'),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () => context.pop(),
          ),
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
        body: _screens[_currentIndex],
        bottomNavigationBar: BottomNavigationBar(
          currentIndex: _currentIndex,
          onTap: (i) => setState(() => _currentIndex = i),
          type: BottomNavigationBarType.fixed,
          items: _navItems
              .map(
                (e) =>
                    BottomNavigationBarItem(icon: Icon(e.icon), label: e.label),
              )
              .toList(),
        ),
      ),
    );
  }
}

class _NavItem {
  final String label;
  final IconData icon;
  const _NavItem(this.label, this.icon);
}
