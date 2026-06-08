import 'package:flutter/material.dart';
import 'dashboard_screen.dart';
import 'collectors_screen.dart';
import 'subscribers_screen.dart';
import 'invoices_screen.dart';
import 'debts_screen.dart';
import 'settings_screen.dart';

class AdminShell extends StatefulWidget {
  const AdminShell({super.key});

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  int _currentIndex = 0;

  static const _navItems = [
    _NavItem('الرئيسية', Icons.dashboard),
    _NavItem('الجباة', Icons.person),
    _NavItem('المشتركون', Icons.people),
    _NavItem('الفواتير', Icons.receipt),
    _NavItem('الديون', Icons.warning),
    _NavItem('الإعدادات', Icons.settings),
  ];

  final _screens = const [
    DashboardScreen(), CollectorsScreen(), SubscribersScreen(),
    InvoicesScreen(), DebtsScreen(), SettingsScreen(),
  ];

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
              leading: const Padding(
                padding: EdgeInsets.all(8),
                child: Column(children: [Icon(Icons.electrical_services, size: 36, color: Colors.white), Text('مولدات النور', style: TextStyle(color: Colors.white, fontSize: 11))]),
              ),
              destinations: _navItems.map((e) => NavigationRailDestination(icon: Icon(e.icon, color: Colors.white70), selectedIcon: Icon(e.icon, color: Colors.white), label: Text(e.label, style: TextStyle(fontSize: 12, color: _currentIndex == _navItems.indexOf(e) ? Colors.white : Colors.white70)))).toList(),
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
        body: _screens[_currentIndex],
        bottomNavigationBar: BottomNavigationBar(
          currentIndex: _currentIndex,
          onTap: (i) => setState(() => _currentIndex = i),
          type: BottomNavigationBarType.fixed,
          selectedItemColor: const Color(0xFF0D47A1),
          items: _navItems.map((e) => BottomNavigationBarItem(icon: Icon(e.icon), label: e.label)).toList(),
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
