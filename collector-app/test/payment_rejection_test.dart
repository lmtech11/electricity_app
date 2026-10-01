import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// A collector on the street must never be told a payment went through when the server refused it.
///
/// Both cases return null from the sync layer: the op could not be delivered yet and is waiting in
/// the queue, or the server saw it and said no. The collect screen used to treat both as success,
/// which marked the bill paid and printed a receipt for money that was never collected. These
/// assertions pin the two apart, and pin the receipt's own wording at the same time.
void main() {
  final sync = File('lib/services/sync_service.dart').readAsStringSync();
  final collect = File('lib/screens/collect_screen.dart').readAsStringSync();
  final printer = File('lib/services/printer_service.dart').readAsStringSync();

  group('a refusal is told apart from a payment waiting to be sent', () {
    test('the sync layer reports whether the server refused it', () {
      expect(sync, contains('lastOperationRejected'),
          reason: 'nothing distinguishes "queued" from "rejected", so both look identical');
    });

    test('being offline is not a refusal', () {
      // The queue is exactly right when the network is down: the payment is real and will be sent.
      final networkArm = sync.indexOf('on NetworkException');
      final rejectReset = sync.indexOf('_lastOpRejected = false', networkArm);
      expect(networkArm, greaterThan(-1));
      expect(rejectReset, greaterThan(networkArm),
          reason: 'a queued payment must not be reported as refused');
    });

    test('a refusal is a refusal', () {
      final apiArm = sync.indexOf('on ApiException');
      final rejectSet = sync.indexOf('_lastOpRejected = true', apiArm);
      expect(apiArm, greaterThan(-1));
      expect(rejectSet, greaterThan(apiArm),
          reason: 'the server saying no is exactly the case that must be reported');
    });
  });

  group('the collect screen refuses to show an unpaid bill as paid', () {
    test('it checks for a refusal before marking the payment done', () {
      expect(collect, contains('SyncService.instance.lastOperationRejected'));
    });

    test('it leaves the bill unpaid and shows the reason', () {
      // Each of the two payment paths must have its own guard; one alone leaves the other able to
      // show a refused payment as collected.
      final guards = RegExp(r'lastOperationRejected').allMatches(collect).length;
      expect(guards, greaterThanOrEqualTo(2),
          reason: 'only one of the two payment paths checks for a refusal');

      // And each one puts the bill back to unpaid rather than leaving it marked paid.
      final unpaid = RegExp(r'_paid = false;').allMatches(collect).length;
      expect(unpaid, greaterThanOrEqualTo(3),
          reason: 'a rejected payment would still be presented as collected');

      expect(collect.contains('_paymentError = reason'),
          isTrue,
          reason: 'the collector is not told why it failed');
      expect(collect.contains('backgroundColor: Colors.red'),
          isTrue,
          reason: 'a refusal is not flagged anywhere the collector will notice');
    });

    test('a genuinely queued offline payment is still accepted', () {
      // The offline path must keep working, otherwise collectors in dead zones cannot collect.
      expect(collect, contains('_queued = true'));
      expect(collect, contains('سيتم إرساله عند توفر الاتصال'));
    });
  });

  group('the receipt itemises a combined payment', () {
    // The order the office collects in: the whole bill first, then what it was made of, then what
    // was handed over, then what is left. المجموع has to come before the two parts it splits into.
    test('the total comes first, then the invoice and the old debt under it', () {
      final total = printer.indexOf("_amountBlock('المجموع', data.combinedDue, data.exchangeRate)");
      final invoice = printer.indexOf("_amountBlock('فاتورة شهر \${_monthName(data.monthNum)}'");
      final debt = printer.indexOf("_amountBlock('دين سابق', data.debtTotal, data.exchangeRate)");
      expect(total, greaterThan(0), reason: 'the combined receipt has no المجموع line');
      expect(invoice, greaterThan(total), reason: 'فاتورة شهر is not printed under المجموع');
      expect(debt, greaterThan(invoice), reason: 'دين سابق is not printed under فاتورة شهر');
    });

    test('it shows each old debt by its own month when the server itemises them', () {
      expect(printer, contains('debtLines'));
      expect(printer, contains('دين سابق \${_monthName(d.originalMonth)}'));
    });

    test('a remaining amount is shown as new debt', () {
      expect(printer, contains("_amountBlock('دين جديد', data.remaining, data.exchangeRate)"));
    });

    test('an ordinary invoice receipt is not relabelled', () {
      // The combined wording is added alongside the old one, never over it.
      expect(printer, contains("_amountBlock('المجموع', data.amountDue, data.exchangeRate)"));
    });
  });
}