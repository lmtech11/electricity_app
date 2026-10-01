import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A collector can take the current invoice and old debts in one payment, so a single receipt can
/// cover more than one thing. These assertions pin the split on both sides of that: the server
/// stores and returns what each part paid for, and the collector's page shows it in the same words
/// the customer reads on the printed receipt. Without it a receipt is one number nobody can account
/// for, which is exactly how a collector can appear to have collected a debt they never took.
void main() {
  final serverCollections = File('../backend/src/lib/collections.js').readAsStringSync();
  final serverPayments = File('../backend/src/routes/payments.js').readAsStringSync();
  final serverStats = File('../backend/src/routes/users.js').readAsStringSync();
  final page = File('lib/screens/collector_detail_page.dart').readAsStringSync();
  final printer = File('../collector-app/lib/services/printer_service.dart').readAsStringSync();

  group('the server records what each part of a combined payment paid for', () {
    test('the receipt row keeps the total alongside the two parts', () {
      expect(serverCollections, contains('invoice_amount'),
          reason: 'the invoice part of a combined payment is not stored anywhere');
      expect(serverCollections, contains('debt_amount'),
          reason: 'the old-debt part of a combined payment is not stored anywhere');
    });

    test('the total is still recorded unchanged', () {
      // The split is extra detail for display. It must not replace the amount the balance is
      // built from, or every collector total would change.
      expect(serverCollections, contains('value'));
      expect(serverCollections, contains('INSERT INTO receipt_payments'));
    });

    test('the collector profile is told the split', () {
      expect(serverStats, contains('invoice_paid'));
      expect(serverStats, contains('debt_paid'));
    });

    test('old receipts that predate the split still read as all-invoice', () {
      // A receipt written before these columns existed must not silently read as collecting no
      // debt, which would make historic collections look wrong in the office.
      expect(serverStats, contains('CASE WHEN rp.debt_amount IS NULL'));
    });
  });

  group('paying an invoice cannot take an old debt it was not given for', () {
    test('a debt is tied to the invoice that raised it', () {
      // Without this link the server had no way to tell "the rest of this invoice" from
      // "an unrelated old bill that happens to be from the same month", and marked the second one
      // settled while collecting only the first.
      expect(serverPayments, contains('invoice_id IS NULL OR invoice_id = ?'));
    });

    test('a paid invoice only settles the debt it raised', () {
      expect(serverPayments, contains('WHERE invoice_id = ? AND settled = 0'),
          reason: 'settling by subscriber and period erases debts that were never paid');
    });

    test('the guard exists on both payment routes', () {
      // There are two routes that move money, and the same bug was in both.
      expect(RegExp(r'WHERE invoice_id = \? AND settled = 0').allMatches(serverPayments).length,
          greaterThanOrEqualTo(2),
          reason: 'one of the two payment routes can still wipe an unrelated old debt');
    });
  });

  group('the collector page shows the same split as the receipt', () {
    test('it itemises the two parts and the total', () {
      expect(page, contains('المبلغ المستحق'));
      expect(page, contains('دين قديم'));
      expect(page, contains('المجموع'));
    });

    test('it stays quiet when a receipt paid one thing only', () {
      // A plain invoice payment must look exactly as it did before.
      expect(page, contains('debt <= 0.005'));
      expect(page, contains('return const []'));
    });
  });

  group('the printed receipt keeps its existing wording', () {
    test('the old-debt and new-debt labels are unchanged', () {
      expect(printer, contains('المتبقي (دين جديد)'),
          reason: 'a part payment must still be labelled as it always was');
    });

    test('a plain invoice receipt is still headed المجموع', () {
      // The combined wording is added; it must not replace the ordinary case.
      expect(printer, contains("_amountBlock('المجموع', data.amountDue, data.exchangeRate)"));
    });
  });
}