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
            Container(
              width: 130,
              color: const Color(0xFF0D47A1),
              child: Column(
                children: [
                  const SizedBox(height: 20),
                  const Text(
'ادارة المولدات',
                    style: TextStyle(color: Colors.white, fontSize: 11),
                    textAlign: TextAlign.center,
                  ),
                  const SizedBox(height: 20),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Column(
                        children: [
                          const Padding(
                            padding: EdgeInsets.all(8),
                            child: Column(children: [Icon(Icons.electrical_services, size: 36, color: Colors.white), Text('ادارة المولدات', style: TextStyle(color: Colors.white, fontSize: 11))]),
                          ),
                          const Divider(color: Colors.white30, thickness: 1),
                          ..._navItems.asMap().entries.map((entry) {
                            final index = entry.key;
                            final e = entry.value;
                            final isSelected = index == _currentIndex;
                            return Padding(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              child: InkWell(
                                onTap: () {
                                  print('Nav tapped: ${e.label}');
                                  setState(() => _currentIndex = index);
                                },
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(e.icon, color: isSelected ? Colors.white : Colors.white70),
                                    const SizedBox(height: 4),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 4),
                                      child: Text(
                                        e.label,
                                        style: TextStyle(fontSize: 11, color: isSelected ? Colors.white : Colors.white70),
                                        textAlign: TextAlign.center,
                                        softWrap: true,
                                        maxLines: 2,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          }).toList(),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: IconButton(
                      icon: const Icon(Icons.arrow_back, color: Colors.white70),
                      onPressed: () => Navigator.pop(context),
                      tooltip: 'رجوع للمناطق',
                    ),
                  ),
                ],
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
