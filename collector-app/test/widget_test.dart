import 'package:collector_app/utils/billing_period.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('reading window', () {
    test('offers 25 to 30 in a long month', () {
      expect(BillingPeriod(9, 2026).readingDays, [25, 26, 27, 28, 29, 30]);
    });

    test('clamps February to the real month length', () {
      // 2026 is not a leap year.
      expect(BillingPeriod(2, 2026).readingDays, [25, 26, 27, 28]);
    });

    test('offers day 29 in a leap February', () {
      expect(BillingPeriod(2, 2028).readingDays, [25, 26, 27, 28, 29]);
    });

    test('never offers a day the month does not have', () {
      // April has 30 days, so the window is 25-30 and stops there.
      expect(BillingPeriod(4, 2026).readingDays, [25, 26, 27, 28, 29, 30]);
      // The longest possible month still caps at 30, never 31.
      expect(BillingPeriod(1, 2026).readingDays.last, 30);
    });
  });

  group('clampReadingDay', () {
    test('keeps a day inside the window', () {
      final period = BillingPeriod(9, 2026);
      expect(period.clampReadingDay(25), 25);
      expect(period.clampReadingDay(30), 30);
      expect(period.clampReadingDay(27), 27);
    });

    test('pulls an early day up to 25', () {
      expect(BillingPeriod(9, 2026).clampReadingDay(1), 25);
      expect(BillingPeriod(9, 2026).clampReadingDay(24), 25);
    });

    test('pulls a late day down to the last allowed one', () {
      expect(BillingPeriod(9, 2026).clampReadingDay(31), 30);
      // February 2026 ends on the 28th, so 30 and 31 both clamp to 28.
      expect(BillingPeriod(2, 2026).clampReadingDay(30), 28);
      expect(BillingPeriod(2, 2026).clampReadingDay(31), 28);
    });
  });

  group('period selection', () {
    test('a reading on day 25 or later belongs to the current month', () {
      expect(BillingPeriod.forReading(DateTime(2026, 9, 25)).month, 9);
      expect(BillingPeriod.forReading(DateTime(2026, 9, 30)).month, 9);
    });

    test('a reading on day 1 to 24 is a catch-up for the previous month', () {
      expect(BillingPeriod.forReading(DateTime(2026, 10, 1)).month, 9);
      expect(BillingPeriod.forReading(DateTime(2026, 1, 24)).month, 12);
      // Crosses the year boundary correctly.
      expect(BillingPeriod.forReading(DateTime(2026, 1, 24)).year, 2025);
    });

    test('collection switches on the 30th, not the 25th', () {
      expect(BillingPeriod.forCollection(DateTime(2026, 9, 30)).month, 9);
      expect(BillingPeriod.forCollection(DateTime(2026, 9, 29)).month, 8);
    });
  });
}
