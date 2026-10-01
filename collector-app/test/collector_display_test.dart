import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// The collector app has to show what the office is owed to the last cent.
///
/// The amounts are worked out in the database as exact decimals, then rounded to whole dollars on the
/// way to the screen. That is the worst place to lose a fraction: a collector reads $91 next to a
/// bill for $91.50, collects $91, and the customer is told they still owe $0.50 they never heard of.
/// Readings and consumption are whole numbers and stay that way, so only money is checked here.
void main() {
  final collection = File('lib/screens/collection_view.dart').readAsStringSync();
  final annual = File('lib/screens/annual_subscriptions_view.dart').readAsStringSync();

  /// Money rendered with a fixed number of decimals, as opposed to being rounded to a whole unit.
  final moneyPattern = RegExp(r'toStringAsFixed\((\d+)\)');

  group('collector money is exact', () {
    for (final (name, source) in [('collection view', collection), ('annual subscriptions', annual)]) {
      group(name, () {
        test('amounts are shown to two decimals, not rounded to whole dollars', () {
          final roundedToWhole = source
              .split('\n')
              .where((l) => l.contains(r'toStringAsFixed(0)') && !l.contains('Reading') && !l.contains('reading'))
              .toList();
          expect(roundedToWhole, isEmpty,
              reason: 'money is still rounded to whole dollars:\n${roundedToWhole.join('\n')}');
        });

        test('the amounts on screen do go through a fixed two-decimal format', () {
          final fixed = moneyPattern.allMatches(source).map((m) => m.group(1)).toSet();
          expect(fixed, contains('2'),
              reason: 'no money on this screen is formatted to the cent');
        });
      });
    }

    test('the debt total on the frozen section keeps its cents', () {
      expect(collection, isNot(contains('totalDebt.toInt()')),
          reason: 'the total owed is rounded to a whole number on the summary card');
    });

    test('the summary card can hold a fractional amount', () {
      expect(collection, contains('Widget _summaryCard(String title, Color color, num count)'),
          reason: 'the summary card still takes an int, so a total with cents cannot be shown');
    });
  });

  group('frozen accounts have their own section', () {
    final dashboard = File('lib/screens/dashboard_screen.dart').readAsStringSync();

    test('the readings list has a مجمد section', () {
      expect(dashboard, contains("_sectionHeader('مجمد ("),
          reason: 'frozen accounts are still mixed in with the accounts waiting to be read');
    });

    test('a frozen account is not listed as unread reading work', () {
      expect(dashboard, contains('get _readable'),
          reason: 'frozen accounts are still counted as reading work that can never be finished');
      expect(dashboard, contains('get _frozen'),
          reason: 'there is no separate list of frozen accounts');
    });

    test('the reading progress counts only accounts that can be read', () {
      expect(dashboard, contains('_totalCount = readable.length;'),
          reason: 'the progress bar still counts frozen accounts, so it could never reach the end');
      expect(dashboard, isNot(contains('_totalCount = visible.length;')),
          reason: 'the progress bar is counting every account, frozen included');
    });

    test('the collection screen has a dedicated مجمد tab', () {
      expect(collection, contains("('مجمد', 'frozen')"),
          reason: 'there is no tab of its own for frozen accounts');
      expect(collection, contains("('الديون', 'debtors')"),
          reason: 'the debtors tab went missing');
    });

    test('the two tabs ask the server for the same set deliberately', () {
      expect(collection, contains('debtors: (_inDebtorsTab || _inFrozenTab) ? true : null'),
          reason: 'the frozen tab would show something different from the debtors tab');
      expect(collection, contains('frozen: _inFrozenTab ? true : null'));
    });

    test('the server accepts the frozen request', () {
      final route = File('../backend/src/routes/invoices.js').readAsStringSync();
      expect(route, contains("req.query.frozen === 'true'"),
          reason: 'the server does not understand the frozen request the app sends');
    });
  });
}