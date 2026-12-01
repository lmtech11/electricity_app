import 'package:collector_app/utils/payment_split.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('the real case: paying exactly the carried October bill leaves November on its bill, not as debt', () {
    // السيد ماهر السوقي on 1 December: October (carried) 145.30 + November 136.36, paid 145.30.
    final s = PaymentSplit.of(paid: 145.30, debtDue: 145.30, invoiceDue: 136.36);
    expect(s.debtPaid, 145.30);
    expect(s.debtLeft, 0);
    expect(s.invoiceLeft, 136.36);
    expect(s.settled, isFalse);
  });

  test('paying everything settles everything', () {
    final s = PaymentSplit.of(paid: 281.66, debtDue: 145.30, invoiceDue: 136.36);
    expect(s.settled, isTrue);
    expect(s.invoicePaid, 136.36);
  });

  test('old debts are taken first, then the bill, then the installation', () {
    final s = PaymentSplit.of(paid: 50, debtDue: 30, invoiceDue: 40, installDue: 100);
    expect(s.debtPaid, 30);
    expect(s.invoicePaid, 20);
    expect(s.installPaid, 0);
    expect(s.debtLeft, 0);
    expect(s.invoiceLeft, 20);
    expect(s.installLeft, 100);
  });

  test('a partial payment that does not cover the old debt leaves the whole bill open', () {
    final s = PaymentSplit.of(paid: 10, debtDue: 25, invoiceDue: 26.28);
    expect(s.debtLeft, 15);
    expect(s.invoiceLeft, 26.28);
  });

  test('a bill with no old debt: paying the full bill leaves nothing', () {
    final s = PaymentSplit.of(paid: 20.76, invoiceDue: 20.76);
    expect(s.settled, isTrue);
  });

  test('cents never leave a phantom remainder', () {
    final s = PaymentSplit.of(paid: 0.1 + 0.2, invoiceDue: 0.3);
    expect(s.settled, isTrue);
  });

  test('nothing entered: everything is still owed', () {
    final s = PaymentSplit.of(paid: 0, debtDue: 5, invoiceDue: 6);
    expect(s.debtLeft, 5);
    expect(s.invoiceLeft, 6);
  });
}
