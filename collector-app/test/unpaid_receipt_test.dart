// Sending a statement through WhatsApp is the reason this screen exists, and the two ways of doing
// it differ in what actually reaches the customer:
//
//   - the share sheet hands the file to whatever app the collector picks, and the message text is
//     not part of it, so the customer gets a bare PDF with no indication what it is or what is owed;
//   - the WhatsApp intent puts the file and the text in the same message, so the customer sees
//     'فاتورة اشتراك المهرباء' with the statement attached.
//
// These pin the text, and pin the phone number handling, which is where the two go wrong.
import 'package:flutter_test/flutter_test.dart';
import 'package:collector_app/models/unpaid_customer.dart';
import 'package:collector_app/utils/money.dart';
import 'package:collector_app/utils/unpaid_receipt.dart';

UnpaidCustomer customer({
  int id = 7,
  String name = 'السيد علي عرابي',
  String phone = '03 123 456',
  String meter = '12345',
  double invoiceRemaining = 14.5,
  double oldDebt = 0,
  double installDue = 0,
  int? invoiceMonth = 9,
  int? invoiceYear = 2026,
  String invoiceNumber = '1011',
  int oldDebtCount = 1,
}) {
  return UnpaidCustomer.fromJson({
    'subscriber_id': id,
    'subscriber_name': name,
    'phone': phone,
    'meter_number': meter,
    'ampere': '10A',
    'neighborhood': 'الicho',
    'address': '',
    'zone': 'الباروك',
    'is_active': 1,
    'invoice': invoiceRemaining > 0
        ? {
            'id': 2191,
            'invoice_number': invoiceNumber,
            'month': invoiceMonth,
            'year': invoiceYear,
            'total': invoiceRemaining,
            'paid': 0,
            'remaining': invoiceRemaining,
            'status': 'debt',
          }
        : null,
    'old_debt_total': oldDebt,
    'old_debt_count': oldDebtCount,
    'install_due': installDue,
    'total_due': round2(invoiceRemaining + oldDebt + installDue),
  });
}

void main() {
  group('the message that goes with the file', () {
    test('it is headed with the name the office asked for', () {
      // The customer asked for the statement to arrive under 'فاتورة اشتراك المهرباء'. Without this
      // exact heading the message is an anonymous file drop.
      final msg = UnpaidReceipt.messageFor(customer());
      expect(msg.startsWith('فاتورة اشتراك المهرباء'), isTrue,
          reason: 'the message must open with فاتورة اشتراك المهرباء, got: ${msg.split("\n").first}');
    });

    test('it names the customer and their meter', () {
      final msg = UnpaidReceipt.messageFor(customer(name: 'السيد علي عرابي', meter: '99887'));
      expect(msg, contains('السيد علي عرابي'));
      expect(msg, contains('99887'));
    });

    test('it states the total that is owed', () {
      final msg = UnpaidReceipt.messageFor(customer(invoiceRemaining: 14.5));
      expect(msg, contains('14.50'));
    });

    test('the bill and the arrears are itemised, not blended into one figure', () {
      // This is the same distinction the whole fix was about: 50 on the bill and 30 behind is 80 owed,
      // and the customer is entitled to see which is which.
      final msg = UnpaidReceipt.messageFor(customer(invoiceRemaining: 50, oldDebt: 30));
      expect(msg, contains('فاتورة'));
      expect(msg, contains('دين سابق'));
      expect(msg, contains('50.00'));
      expect(msg, contains('30.00'));
      expect(msg, contains('80.00'));
    });

    test('the month of the bill is in the message', () {
      final msg = UnpaidReceipt.messageFor(customer(invoiceRemaining: 40, invoiceMonth: 9, invoiceYear: 2026));
      expect(msg, contains('أيلول 2026'));
    });

    test('a customer owing only arrears is not shown a bill of zero', () {
      final msg = UnpaidReceipt.messageFor(customer(invoiceRemaining: 0, oldDebt: 25));
      expect(msg, contains('دين سابق'));
      expect(msg, isNot(contains('فاتورة \$0.00')));
      expect(msg, contains('25.00'));
    });

    test('the pounds figure is added when the office rate is known', () {
      final msg = UnpaidReceipt.messageFor(customer(invoiceRemaining: 10), exchangeRate: 89500);
      expect(msg, contains('ل.ل'));
    });

    test('no pounds figure is printed when the rate is unknown', () {
      // A rate of zero would otherwise print '0 ل.ل' beside the dollars, which reads as the bill
      // being free.
      final msg = UnpaidReceipt.messageFor(customer(invoiceRemaining: 10), exchangeRate: 0);
      expect(msg, isNot(contains('ل.ل')));
    });

    test('the payment deadline is stated', () {
      final msg = UnpaidReceipt.messageFor(customer());
      expect(msg, contains('العاشر'));
    });
  });

  group('the file name', () {
    test('it carries the subscriber and the meter', () {
      // Two customers can share a meter, and both may have a statement, so the id is in the name.
      final name = UnpaidReceipt.fileNameFor(customer(id: 5076, meter: '4382'));
      expect(name, contains('5076'));
      expect(name, contains('4382'));
      expect(name, endsWith('.pdf'));
    });

    test('it falls back to the id when there is no meter number', () {
      final name = UnpaidReceipt.fileNameFor(customer(id: 42, meter: '   '));
      expect(name, contains('42'));
      expect(name, isNot(contains('_ _')));
    });
  });

  group('what the list says about sending', () {
    test('a customer with no number on file cannot be sent a receipt', () {
      expect(customer(phone: '').canSend, isFalse);
      expect(customer(phone: '   ').canSend, isFalse);
    });

    test('a phone number with spaces and dashes is still sendable', () {
      expect(customer(phone: '03-123-456').canSend, isTrue);
      expect(customer(phone: '+961 3 123 456').canSend, isTrue);
    });

    test('a number too short to be a phone number is refused', () {
      // Better to disable the button than to open WhatsApp with something that cannot work.
      expect(customer(phone: '123').canSend, isFalse);
    });

    test('a customer owing only arrears is marked as such', () {
      expect(customer(invoiceRemaining: 0, oldDebt: 25).debtOnly, isTrue);
      expect(customer(invoiceRemaining: 14.5, oldDebt: 25).debtOnly, isFalse);
    });

    test('the bill period is spelled out in Arabic', () {
      expect(customer(invoiceMonth: 1, invoiceYear: 2026).invoicePeriodLabel, 'كانون الثاني 2026');
      expect(customer(invoiceMonth: 10, invoiceYear: 2026).invoicePeriodLabel, 'تشرين الأول 2026');
    });

    test('no bill means no period rather than a wrong one', () {
      expect(customer(invoiceRemaining: 0, oldDebt: 25).invoicePeriodLabel, '');
    });

    test('the breakdown reads out the parts in the order they are collected', () {
      expect(
        customer(invoiceRemaining: 50, oldDebt: 30, installDue: 20).breakdownLabel,
        'فاتورة 50.00 + دين سابق 30.00 + توصيل 20.00',
      );
    });

    test('a customer who owes nothing says so', () {
      expect(customer(invoiceRemaining: 0, oldDebt: 0).breakdownLabel, 'لا يوجد مستحق');
    });
  });

  group('the money on the statement', () {
    test('the total is rounded to the cent, not left with a float tail', () {
      // The figure the customer is asked for is the figure the collector says out loud. 23.85 stored
      // as 23.849999999999998 once printed as such on a receipt.
      final c = customer();
      expect(UnpaidReceipt.messageTotal(c), closeTo(14.5, 0.0001));
      expect(c.totalDue.toString(), isNot(contains('999999')));
    });
  });
}
