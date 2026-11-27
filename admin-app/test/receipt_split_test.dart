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
  final serverInvoices = File('../backend/src/routes/invoices.js').readAsStringSync();
  final invoicesScreen = File('lib/screens/invoices_screen.dart').readAsStringSync();
  final zoneInvoicesScreen = File('lib/screens/zone_invoices.dart').readAsStringSync();
  final adminApi = File('lib/services/api_service.dart').readAsStringSync();
  final collectorCard = File('../collector-app/lib/screens/collection_view.dart').readAsStringSync();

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
      expect(serverPayments, contains('invoice_id = ? AND settled = 0'));
    });

    test('an unrelated old debt is never adopted by its month alone', () {
      // This clause used to match any open debt of the same period and then overwrite its amount
      // with this bill's remainder, which destroyed money the customer still owed: paying 20 of a
      // 50 bill turned an unrelated 80 debt into 30. A debt is now adopted only when it is already
      // linked to this very invoice.
      expect(serverPayments, isNot(contains('invoice_id IS NULL OR invoice_id = ?')),
          reason: 'payment is still matching debts by period, which overwrites unrelated old debts');

      expect(serverPayments, contains('AND invoice_id = ? AND settled = 0'),
          reason: 'the remainder must be tracked against the bill that raised it');
    });

    test('a leftover row is adopted only when it holds exactly what the bill owed', () {
      // The one safe case for adopting an old unlinked row: a bill written before debt rows carried
      // their invoice leaves its remainder behind holding precisely that figure. Anything else in the
      // same period belongs to somebody else's account and must be left alone.
      expect(serverPayments, contains('round(amount, 2) = round(?, 2)'),
          reason: 'adoption must be limited to a row of the exact amount the bill owed');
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

  group('the printed receipt follows the office collection order', () {
    test('a remaining amount is labelled دين جديد', () {
      expect(printer, contains("_amountBlock('دين جديد', data.remaining, data.exchangeRate)"),
          reason: 'what is left after a combined payment is new debt and must read as such');
    });

    test('a plain invoice receipt is still headed المجموع', () {
      // The combined wording is added; it must not replace the ordinary case.
      expect(printer, contains("_amountBlock('المجموع', data.amountDue, data.exchangeRate)"));
    });

    test('the total is printed before the two parts it splits into', () {
      final total = printer.indexOf("_amountBlock('المجموع', data.combinedDue, data.exchangeRate)");
      final invoice = printer.indexOf("_amountBlock('فاتورة شهر \${_monthName(data.monthNum)}'");
      final debt = printer.indexOf("_amountBlock('دين سابق', data.debtTotal, data.exchangeRate)");
      expect(total, greaterThan(0));
      expect(invoice, greaterThan(total));
      expect(debt, greaterThan(invoice));
    });
  });

  group('the admin invoice card shows what was already owed', () {
    test('it carries the old debt figure and labels it دين سابق', () {
      expect(serverInvoices, contains('old_debt_total'),
          reason: 'the invoice list does not tell the card what the customer already owed');
      expect(invoicesScreen, contains('دين سابق'));
    });

    test('the figure leaves out the bill own remainder', () {
      // Otherwise a part-paid bill shows its remaining twice: once as المتبقي, once as old debt.
      expect(serverInvoices, contains('invoice_id IS NULL'));
    });

    test('المتبقي on the card is the bill remainder plus the old debt', () {
      // A client with 6 left on the month and 260 of arrears owes 266, not 6.
      expect(invoicesScreen, contains('(total - paid) + oldDebt'),
          reason: 'the admin card still shows the invoice remainder alone');
      expect(zoneInvoicesScreen, contains('invoiceRemaining + oldDebt'),
          reason: 'the zone card still shows the invoice remainder alone');
      expect(collectorCard, contains('(total - paid) + oldDebt'),
          reason: 'the collector card still chases the invoice without the arrears');
    });

    test('closing an invoice only takes the bill, not the old debt on the same card', () {
      // The card adds the arrears for display, but إغلاق settles this bill; passing the combined
      // figure to the close dialog would record the old debt as paid.
      expect(zoneInvoicesScreen, contains('remaining: invoiceRemaining'),
          reason: 'the close dialog was handed the combined card total');
    });
  });

  group('the فواتير filter follows who collected, not who read the meter', () {
    test('the page filters on receipts', () {
      expect(adminApi, contains('collected_by'),
          reason: 'the admin app never asks the server to filter on the collector receipts');
      expect(serverInvoices, contains('rp.collector_id = ?'),
          reason: 'the server has no collected_by filter');
      // collector_id remains the reader filter; the two must stay separate.
      expect(serverInvoices, contains('r.collector_id = ?'));
    });

    test('the page shows the collected count for the selected collector', () {
      expect(serverInvoices, contains('summary.collected'));
      expect(invoicesScreen, contains("_summaryCard('جباها"),
          reason: 'the admin page does not show how much this collector took');
    });

    test('the card names the collector and the reader apart', () {
      expect(serverInvoices, contains('collected_by_name'));
      expect(invoicesScreen, contains("_infoRow('قارئ العداد'"),
          reason: 'a card where one read and another collected shows only one name');
    });
  });
}