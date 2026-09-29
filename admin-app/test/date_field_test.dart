import 'package:admin_app/widgets/date_field.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('accepts a well formed date', () {
    expect(DateField.isValid('2026-09-28'), isTrue);
    expect(DateField.isValid('2026-01-01'), isTrue);
    expect(DateField.isValid('2026-12-31'), isTrue);
  });

  test('rejects a reversed or short date', () {
    expect(DateField.isValid('28-09-2026'), isFalse);
    expect(DateField.isValid('2026-9-28'), isFalse);
    expect(DateField.isValid('2026/09/28'), isFalse);
    expect(DateField.isValid(''), isFalse);
    expect(DateField.isValid(null), isFalse);
  });

  test('rejects a day the month does not have', () {
    expect(DateField.isValid('2026-09-31'), isFalse);
    expect(DateField.isValid('2026-04-31'), isFalse);
    expect(DateField.isValid('2026-06-31'), isFalse);
  });

  test('follows the real February length', () {
    // 2026 is not a leap year, 2028 is.
    expect(DateField.isValid('2026-02-28'), isTrue);
    expect(DateField.isValid('2026-02-29'), isFalse);
    expect(DateField.isValid('2028-02-29'), isTrue);
  });

  test('rejects an impossible month instead of rolling into the next year', () {
    expect(DateField.isValid('2026-13-01'), isFalse);
    expect(DateField.isValid('2026-00-10'), isFalse);
    expect(DateField.isValid('2026-01-00'), isFalse);
  });

  testWidgets('the field flags a bad date and clears once it is fixed', (tester) async {
    final ctl = TextEditingController(text: '2026-09-31');
    await tester.pumpWidget(MaterialApp(home: Scaffold(body: DateField(controller: ctl))));
    await tester.pumpAndSettle();
    expect(find.textContaining('تاريخ غير صالح'), findsOneWidget);

    ctl.text = '2026-02-30';
    await tester.pumpAndSettle();
    expect(find.textContaining('تاريخ غير صالح'), findsOneWidget);

    ctl.text = '2026-02-28';
    await tester.pumpAndSettle();
    expect(find.textContaining('تاريخ غير صالح'), findsNothing);

    ctl.text = '';
    await tester.pumpAndSettle();
    expect(find.textContaining('تاريخ غير صالح'), findsNothing);
  });
}
