import 'package:admin_app/utils/special_invoice_counters.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('the reading the collector already took for the period', () {
    final readings = <dynamic>[
      {'id': 3, 'month': 9, 'year': 2026, 'old_reading': 1000, 'new_reading': 1120},
      {'id': 2, 'month': 8, 'year': 2026, 'old_reading': 900, 'new_reading': 1000},
      {'id': 1, 'month': 7, 'year': 2026, 'old_reading': 800, 'new_reading': 900},
    ];

    test('is found for the exact month and year', () {
      final found = SpecialInvoiceCounters.readingForPeriod(readings, 9, 2026);
      expect(found, isNotNull);
      expect(found!['old_reading'], 1000);
      expect(found['new_reading'], 1120);
    });

    test('is not taken from a neighbouring month', () {
      expect(SpecialInvoiceCounters.readingForPeriod(readings, 10, 2026), isNull);
      expect(SpecialInvoiceCounters.readingForPeriod(readings, 9, 2025), isNull);
    });

    test('is null when the subscriber has never been read', () {
      expect(SpecialInvoiceCounters.readingForPeriod(<dynamic>[], 9, 2026), isNull);
    });

    test('reads the month as a string too, since json may hand either back', () {
      final asStrings = <dynamic>[
        {'month': '9', 'year': '2026', 'old_reading': 5, 'new_reading': 7},
      ];
      final found = SpecialInvoiceCounters.readingForPeriod(asStrings, 9, 2026);
      expect(found, isNotNull);
      expect(found!['new_reading'], 7);
    });
  });

  group('where the meter stood before the period', () {
    test('is the newest reading, which is the one the form opens with', () {
      final readings = <dynamic>[
        {'month': 8, 'year': 2026, 'old_reading': 900, 'new_reading': 1000},
        {'month': 7, 'year': 2026, 'old_reading': 800, 'new_reading': 900},
      ];
      expect(SpecialInvoiceCounters.counterBefore(<String, dynamic>{}, readings), 1000);
    });

    test('falls back to the subscriber page lastReading when the list is empty', () {
      final subscriber = <String, dynamic>{
        'lastReading': {'new_reading': 1000},
        'initial_reading': 500,
      };
      expect(SpecialInvoiceCounters.counterBefore(subscriber, <dynamic>[]), 1000);
    });

    test('falls back to the initial reading for a subscriber never read', () {
      final subscriber = <String, dynamic>{'lastReading': null, 'initial_reading': 500};
      expect(SpecialInvoiceCounters.counterBefore(subscriber, <dynamic>[]), 500);
    });

    test('is zero when there is nothing at all to go on', () {
      expect(SpecialInvoiceCounters.counterBefore(<String, dynamic>{}, <dynamic>[]), 0);
      expect(SpecialInvoiceCounters.counterBefore(null, <dynamic>[]), 0);
    });
  });

  group('how a counter is typed into the box', () {
    test('drops the decimal tail on a whole number', () {
      expect(SpecialInvoiceCounters.counterText(1000), '1000');
      expect(SpecialInvoiceCounters.counterText(1000.0), '1000');
      expect(SpecialInvoiceCounters.counterText('1000'), '1000');
    });

    test('keeps a fraction, because a meter really can read one', () {
      expect(SpecialInvoiceCounters.counterText(1000.5), '1000.5');
    });

    test('shows zero for nothing, rather than an empty box', () {
      expect(SpecialInvoiceCounters.counterText(null), '0');
      expect(SpecialInvoiceCounters.counterText(''), '0');
    });
  });

  group('the whole fill, as the dialog applies it', () {
    test('a reading already taken for the month fills both boxes', () {
      final readings = <dynamic>[
        {'month': 9, 'year': 2026, 'old_reading': 1000, 'new_reading': 1120},
      ];
      final period = SpecialInvoiceCounters.readingForPeriod(readings, 9, 2026);
      expect(period, isNotNull);
      expect(SpecialInvoiceCounters.counterText(period!['old_reading']), '1000');
      expect(SpecialInvoiceCounters.counterText(period['new_reading']), '1120');
    });

    test('no reading for the month means an old counter and a blank new one', () {
      final subscriber = <String, dynamic>{
        'lastReading': {'new_reading': 1000},
        'initial_reading': 500,
      };
      final readings = <dynamic>[
        {'month': 8, 'year': 2026, 'old_reading': 900, 'new_reading': 1000},
      ];
      expect(SpecialInvoiceCounters.readingForPeriod(readings, 9, 2026), isNull);
      final oldBox = SpecialInvoiceCounters.counterText(
        SpecialInvoiceCounters.counterBefore(subscriber, readings),
      );
      expect(oldBox, '1000');
      expect(oldBox.isNotEmpty, isTrue);
    });
  });
}
