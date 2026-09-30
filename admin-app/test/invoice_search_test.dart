import 'package:admin_app/utils/invoice_search.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final invoices = <dynamic>[
    <String, dynamic>{
      'id': 1,
      'subscriber_name': 'أحمد المالح',
      'meter_number': '12/3456',
      'invoice_number': '1001',
      'collector_name': 'حسن',
      'subscriber_phone': '03/712233',
      'neighborhood': 'الحارة',
      'zone': 'الباروك',
      'ampere': '50A',
      'total': 60,
    },
    <String, dynamic>{
      'id': 2,
      'subscriber_name': 'فاطمة الزهراء',
      'meter_number': '12/9999',
      'invoice_number': '1002',
      'collector_name': 'خالد',
      'subscriber_phone': '71/555000',
      'neighborhood': 'السياحة',
      'zone': 'بيصور',
      'ampere': '3×100A',
      'total': 120,
    },
  ];

  group('finding an invoice', () {
    test('an empty search shows everything', () {
      expect(InvoiceSearch.filter(invoices, ''), hasLength(2));
      expect(InvoiceSearch.filter(invoices, '   '), hasLength(2));
    });

    test('by the subscriber name', () {
      final found = InvoiceSearch.filter(invoices, 'احمد');
      expect(found, hasLength(1));
      expect(found.first['id'], 1);
    });

    test('by the meter number', () {
      expect(InvoiceSearch.filter(invoices, '9999').single['id'], 2);
    });

    test('by the invoice number on the bill', () {
      expect(InvoiceSearch.filter(invoices, '1002').single['id'], 2);
    });

    test('by the collector who took the reading', () {
      expect(InvoiceSearch.filter(invoices, 'خالد').single['id'], 2);
    });

    test('by a phone number or a neighbourhood', () {
      expect(InvoiceSearch.filter(invoices, '712233').single['id'], 1);
      expect(InvoiceSearch.filter(invoices, 'السياحة').single['id'], 2);
    });

    test('by a part of a name, not the whole thing', () {
      expect(InvoiceSearch.filter(invoices, 'المالح').single['id'], 1);
      expect(InvoiceSearch.filter(invoices, 'زهراء').single['id'], 2);
    });

    test('several words all have to be there', () {
      expect(InvoiceSearch.filter(invoices, 'احمد 12'), hasLength(1));
      expect(InvoiceSearch.filter(invoices, 'احمد 9999'), isEmpty,
          reason: 'Ahmed is not on meter 9999, so nothing answers to both words');
    });

    test('something nobody has returns nothing', () {
      expect(InvoiceSearch.filter(invoices, 'زززز'), isEmpty);
    });
  });

  group('the spelling differences Arabic typing runs into', () {
    test('a name typed without the hamza still finds the one with it', () {
      expect(InvoiceSearch.normalize('أحمد'), InvoiceSearch.normalize('احمد'));
      expect(InvoiceSearch.normalize('أحمد'), 'احمد');
    });

    test('alef maqsura and ya are the same letter to a search', () {
      expect(InvoiceSearch.normalize('مصطفى'), InvoiceSearch.normalize('مصطفي'));
    });

    test('ta marbuta and ha are the same letter to a search', () {
      expect(InvoiceSearch.normalize('فاطمة'), InvoiceSearch.normalize('فاطمه'));
    });

    test('diacritics and tatweel do not change the answer', () {
      expect(InvoiceSearch.normalize('مُحَمَّد'), InvoiceSearch.normalize('محمد'));
      expect(InvoiceSearch.normalize('مـحـمد'), 'محمد');
    });

    test('so a name finds itself whichever way it is typed', () {
      expect(InvoiceSearch.filter(invoices, 'فاطمه').single['id'], 2);
      expect(InvoiceSearch.filter(invoices, 'فاطمة').single['id'], 2);
      expect(InvoiceSearch.filter(invoices, 'فاطمه').single['id'], 2);
    });

    test('latin letters fold their case', () {
      expect(InvoiceSearch.normalize('AbC'), 'abc');
    });

    test('a null or empty value normalizes to nothing rather than throwing', () {
      expect(InvoiceSearch.normalize(null), '');
      expect(InvoiceSearch.normalize(''), '');
    });
  });

  group('knowing when to say there is nothing', () {
    test('the page is only told to show no results when a search is at work', () {
      expect(InvoiceSearch.isEmptyResult(<dynamic>[], ''), isFalse,
          reason: 'no invoices at all is a different message from a search that missed');
      expect(InvoiceSearch.isEmptyResult(<dynamic>[], 'zzz'), isTrue);
    });
  });

  group('what it looks through', () {
    test('a row that is not a map is skipped rather than crashing the list', () {
      expect(InvoiceSearch.searchableFields('not a row'), isEmpty);
      expect(InvoiceSearch.filter(<dynamic>['junk', invoices.first], 'احمد'), hasLength(1));
    });

    test('missing fields read as empty instead of throwing', () {
      expect(InvoiceSearch.filter(<dynamic>[<String, dynamic>{'id': 9}], 'احمد'), isEmpty);
    });
  });
}
