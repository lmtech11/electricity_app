import 'money.dart';

/// How one payment is shared out, in the order the server takes it: the old debts first (oldest
/// first), then this month's bill, then the installation value.
///
/// The collect screen shows what is left after the payment from these figures. It used to show a
/// single "will be recorded as debt" figure, so a customer who paid exactly their old (carried)
/// bill saw this month's whole bill announced as a new debt, when it is simply this month's bill,
/// still to be collected.
class PaymentSplit {
  final double debtPaid;
  final double invoicePaid;
  final double installPaid;

  /// Old debts still open after the payment.
  final double debtLeft;

  /// This month's bill still to collect. It is not a debt: it only becomes one on the 28th of the
  /// following month, if it is still unpaid then.
  final double invoiceLeft;

  /// Installation value still unpaid.
  final double installLeft;

  const PaymentSplit._({
    required this.debtPaid,
    required this.invoicePaid,
    required this.installPaid,
    required this.debtLeft,
    required this.invoiceLeft,
    required this.installLeft,
  });

  factory PaymentSplit.of({
    required double paid,
    double debtDue = 0,
    double invoiceDue = 0,
    double installDue = 0,
  }) {
    double take(double available, double due) => due <= 0 ? 0 : (available < due ? available : due);
    var left = paid < 0 ? 0.0 : round2(paid);
    final debt = round2(take(left, debtDue));
    left = round2(left - debt);
    final invoice = round2(take(left, invoiceDue));
    left = round2(left - invoice);
    final install = round2(take(left, installDue));
    double rest(double due, double got) {
      final r = round2(due - got);
      return r > 0.005 ? r : 0;
    }
    return PaymentSplit._(
      debtPaid: debt,
      invoicePaid: invoice,
      installPaid: install,
      debtLeft: rest(debtDue, debt),
      invoiceLeft: rest(invoiceDue, invoice),
      installLeft: rest(installDue, install),
    );
  }

  double get totalLeft => round2(debtLeft + invoiceLeft + installLeft);
  bool get settled => totalLeft <= 0.005;
}
