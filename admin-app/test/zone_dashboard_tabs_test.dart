import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The الخلاصة tab was removed from the zone dashboard: the office does not
/// use it. This pins that it stays gone.
///
/// The tabs are an index-keyed pair of parallel lists, `_navItems` and
/// `_screens`, so a removal that edits only one of them leaves the dashboard
/// showing the wrong screen for the tab that was tapped. That is easy to miss
/// by hand and shows up as a blank or wrong page, so the two lists are checked
/// against each other here as well.
void main() {
  final dashboard = File('lib/screens/zone_dashboard_screen.dart').readAsStringSync();

  group('zone dashboard tabs', () {
    test('الخلاصة is not offered', () {
      expect(dashboard, isNot(contains('الخلاصة')),
          reason: 'the الخلاصة tab is back; the office does not use it');
    });

    test('the tab list and the screen list still line up', () {
      final navBlock = dashboard.substring(
        dashboard.indexOf('_navItems = ['),
        dashboard.indexOf('];', dashboard.indexOf('_navItems = [')),
      );
      final navLabels = RegExp(r"_NavItem\('([^']*)'").allMatches(navBlock).map((m) => m.group(1)).toList();

      final screensBlock = dashboard.substring(
        dashboard.indexOf('_screens = ['),
        dashboard.indexOf('];', dashboard.indexOf('_screens = [')),
      );
      final screens = RegExp(r'\b(Zone[A-Za-z]+)\(zoneName').allMatches(screensBlock).map((m) => m.group(1)).toList();

      expect(navLabels, isNotEmpty, reason: 'no tabs were found; the test is not looking at the real list');
      expect(screens.length, navLabels.length,
          reason: '${screens.join(', ')} for ${navLabels.length} tabs: a tab was added or removed '
              'on only one side, so tapping a tab would show the wrong screen');
    });

    test('the tabs the office does use are still there', () {
      for (final label in ['الرئيسية', 'الجباة', 'المشتركون', 'الفواتير', 'الديون', 'ملخص']) {
        expect(dashboard, contains("_NavItem('$label'"),
            reason: '$label went missing from the zone dashboard');
      }
    });
  });
}