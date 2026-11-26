import 'package:collector_app/utils/money.dart';
import 'package:flutter_test/flutter_test.dart';

/// What the collector saw: a 23.85 bill plus 20 of arrears is shown as 43.85, but 23.85 is stored as
/// 23.849999999999998, so the unrounded sum is 43.849999999999998. Typing back the 43.85 on screen
/// was then refused as more than the amount due. These pin the two sides of that fix.
void main() {
  group('rounding to the cent', () {
    test('pulls a stored float back to the figure on screen', () {
      expect(round2(23.849999999999998), 23.85);
    });

    test('sums the parts the way the server does', () {
      expect(round2(round2(23.849999999999998) + round2(20)), 43.85);
    });

    test('leaves a whole number alone', () {
      expect(round2(20), 20);
    });

    test('rounds the float tail off an amount that grew one', () {
      // This is the row a partly paid bill leaves behind.
      expect(round2(0.05000000000000071), 0.05);
    });

    test('does not push a value down a cent when it is a hair under a half', () {
      // Without the nudge this lands on 23.84 and the collector is short by a cent every time.
      expect(round2(23.845), 23.85);
    });

    test('survives nonsense without throwing', () {
      expect(round2(double.nan), 0);
      expect(round2(double.infinity), 0);
    });
  });

  group('telling a real overpayment from the same figure', () {
    test('the figure on screen is not an overpayment', () {
      expect(moneyExceeds(43.85, round2(23.849999999999998 + 20)), isFalse);
    });

    test('one cent more than the total still is', () {
      expect(moneyExceeds(43.86, round2(23.85 + 20)), isTrue);
    });

    test('paying less is never an overpayment', () {
      expect(moneyExceeds(10, 43.85), isFalse);
    });
  });
}
