import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:admin_app/widgets/settlement_history.dart';

/// The تسوية log and its تراجع.
///
/// This is the one screen where the admin deletes money on purpose, so what matters is that a
/// single tap never moves anything: the confirm dialog has to come first, the id that goes back
/// to the server has to be the row the admin was looking at, and the list has to be re-read
/// afterwards so the balance behind the dialog is not left showing a figure that no longer holds.
void main() {
  Future<void> openLog(
    WidgetTester tester, {
    required List<dynamic> rows,
    required List<int> undone,
    void Function()? onChanged,
  }) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
        body: Center(child: ElevatedButton(
          onPressed: () => SettlementHistory.show(
            context,
            collectorId: 7,
            collectorName: 'وسام محمود',
            onChanged: onChanged,
            load: (_) async => rows,
            undo: (_, id) async { undone.add(id); rows.removeWhere((r) => r['id'] == id); },
          ),
          child: const Text('open'),
        )),
      )),
    ));

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('every تسوية is listed with the amount and when it was taken', (tester) async {
    await openLog(tester, rows: [
      {'id': 8, 'amount': 2000, 'received_at': '2026-10-05 14:03:00', 'note': 'مكرر'},
      {'id': 7, 'amount': 2000, 'received_at': '2026-10-05 14:02:00', 'note': ''},
    ], undone: []);

    expect(find.text('تسويات وسام محمود'), findsOneWidget);
    expect(find.text('\$2000.00'), findsNWidgets(2), reason: 'both rows are visible');
    expect(find.text('مكرر'), findsOneWidget, reason: 'the note tells the two apart');
    expect(find.text('2026-10-05 14:02:00'), findsOneWidget);
    expect(find.text('تراجع'), findsNWidgets(2), reason: 'every row can be reversed');
  });

  testWidgets('a single tap on تراجع changes nothing — it asks first', (tester) async {
    final undone = <int>[];
    await openLog(tester, rows: [
      {'id': 8, 'amount': 2000, 'received_at': '2026-10-05 14:03:00', 'note': ''},
    ], undone: undone);

    await tester.tap(find.widgetWithText(TextButton, 'تراجع').first);
    await tester.pumpAndSettle();

    expect(undone, isEmpty, reason: 'nothing is sent before the admin confirms');
    expect(find.text('تراجع عن التسوية'), findsOneWidget, reason: 'a confirmation is shown');
    expect(
      find.text('سيتم استرجاع \$2000.00 إلى رصيد وسام محمود.\n\nهل أنت متأكد؟'),
      findsOneWidget,
      reason: 'and it names the collector and the amount, not just "are you sure"',
    );

    await tester.tap(find.widgetWithText(TextButton, 'إلغاء').last);
    await tester.pumpAndSettle();
    expect(undone, isEmpty, reason: 'cancelling sends nothing either');
    expect(find.text('تراجع عن التسوية'), findsNothing);
    expect(find.text('\$2000.00'), findsOneWidget, reason: 'the row is still there');
  });

  testWidgets('confirming reverses exactly that row and re-reads the list', (tester) async {
    final undone = <int>[];
    var changed = 0;
    await openLog(tester, rows: [
      {'id': 8, 'amount': 2000, 'received_at': '2026-10-05 14:03:00', 'note': ''},
      {'id': 7, 'amount': 400, 'received_at': '2026-10-04 09:15:00', 'note': ''},
    ], undone: undone, onChanged: () => changed++);

    await tester.tap(find.widgetWithText(TextButton, 'تراجع').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'تراجع'));
    await tester.pumpAndSettle();

    expect(undone, [8], reason: 'the id of the row that was on screen, and only that one');
    expect(changed, 1, reason: 'the caller is told to reload the balance behind the dialog');
    expect(find.text('\$2000.00'), findsNothing, reason: 'the reversed row is gone');
    expect(find.text('\$400.00'), findsOneWidget, reason: 'the other one is untouched');
    expect(
      find.text('تم استرجاع \$2000.00 إلى رصيد وسام محمود'),
      findsOneWidget,
      reason: 'the admin is told the money went back, rather than having to notice the number move',
    );
  });

  testWidgets('an empty log says so instead of showing a blank dialog', (tester) async {
    await openLog(tester, rows: [], undone: []);

    expect(find.text('لا توجد تسويات'), findsOneWidget);
    expect(find.text('تراجع'), findsNothing);
  });

  testWidgets('a failed reversal keeps the row and shows why', (tester) async {
    tester.view.physicalSize = const Size(800, 1200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (context) => Scaffold(
        body: Center(child: ElevatedButton(
          onPressed: () => SettlementHistory.show(
            context,
            collectorId: 7,
            collectorName: 'وسام محمود',
            load: (_) async => [
              {'id': 8, 'amount': 2000, 'received_at': '2026-10-05 14:03:00', 'note': ''},
            ],
            undo: (_, __) async => throw Exception('الاتصال بالخادم مقطوع'),
          ),
          child: const Text('open'),
        )),
      )),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.widgetWithText(TextButton, 'تراجع').first);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(ElevatedButton, 'تراجع'));
    await tester.pumpAndSettle();

    expect(find.text('الاتصال بالخادم مقطوع'), findsOneWidget);
    expect(find.text('\$2000.00'), findsOneWidget, reason: 'the entry is not quietly dropped');
    expect(find.text('تراجع'), findsOneWidget, reason: 'and the admin can try again');
  });
}
