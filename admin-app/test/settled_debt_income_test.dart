import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Cash taken against an old debt is money the office actually received, but it is deliberately
/// kept out of "إجمالي المحصّل", which answers "how much of this month's billing was paid" — the
/// debt belongs to an earlier period, and folding it in made a month that collected nothing read as
/// if it had collected every old debt settled that month. The server reports the two apart in
/// `settledDebtIncome`, and these assertions pin that no screen quietly merges them and that none
/// leaves the figure off the dashboard entirely.
void main() {
  final dashboard = File('lib/screens/dashboard_screen.dart').readAsStringSync();
  final zoneDashboard = File('lib/screens/zone_dashboard_home.dart').readAsStringSync();
  final serverDashboard = File('../backend/src/routes/dashboard.js').readAsStringSync();
  final serverZones = File('../backend/src/routes/zones.js').readAsStringSync();

  group('debt income is reported, but never mixed into the collection total', () {
    test('the server returns it as its own field', () {
      expect(serverDashboard, contains('settledDebtIncome'));
      expect(serverZones, contains('settledDebtIncome'));
    });

    test('it is computed from what was actually settled, in the month it was settled', () {
          // settled_at rather than the debt's original month, otherwise settling an old bill would
          // retroactively raise a collection figure for a period that has already closed. The month
          // is a [start, end) window over settled_at, which keeps month boundaries correct for the
          // server timezone where strftime (UTC) would not.
          expect(serverDashboard, contains('FROM debt_settlements'));
          expect(serverDashboard, contains('settled_at >= ? AND settled_at < ?'));
          expect(serverDashboard, isNot(contains("strftime('%m', settled_at)")),
              reason: 'month selection must follow the window over settled_at, not a UTC strftime');
        });

    for (final (name, source) in [
      ('office dashboard', dashboard),
      ('zone dashboard', zoneDashboard),
    ]) {
      group(name, () {
        test('the figure is shown', () {
          expect(source, contains('settledDebtIncome'),
              reason: 'money collected in cash against an old bill is invisible on the dashboard');
          expect(source, contains('تحصيل ديون سابقة'),
              reason: 'no Arabic label for the new figure');
        });

        test('it is only added to the row once there is something to show', () {
          expect(source, contains('_settledDebtIncome > 0'),
              reason: 'a permanent empty card pushes the real figures around for nothing');
        });

        test('it is not folded into the collection figure', () {
          final a = "_stats!['monthCollected'] + _settledDebtIncome";
          final b = "_settledDebtIncome + ((_stats!['monthCollected']";
          expect(source.contains(a) || source.contains(b), isFalse,
              reason: 'the collection total now double counts against earlier months');
        });
      });
    }
  });
}