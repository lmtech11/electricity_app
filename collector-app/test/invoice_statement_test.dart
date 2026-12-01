import 'package:collector_app/utils/invoice_statement.dart';
import 'package:collector_app/utils/office_contacts.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _row({
  double total = 40,
  double paid = 0,
  double discount = 0,
  double oldDebt = 0,
  String phone = '03 123 456',
  double? kwhRate,
  double? originalAmount,
}) => {
      if (kwhRate != null) 'kwh_rate': kwhRate,
      if (originalAmount != null) 'original_amount': originalAmount,
      'id': 77,
      'subscriber_id': 12,
      'subscriber_name': 'محمد علي',
      'subscriber_phone': phone,
      'meter_number': 'ب/15',
      'ampere': '10A',
      'neighborhood': 'ب',
      'zone': 'الباروك',
      'invoice_number': 'INV-2026-11-12',
      'month': 11,
      'year': 2026,
      'old_reading': 1200,
      'new_reading': 1350,
      'consumption': 150,
      'total': total,
      'paid': paid,
      'discount_amount': discount,
      'old_debt_total': oldDebt,
    };

void main() {
  test('the amount due is the card\'s المتبقي: this month\'s remainder plus old debt', () {
    final s = InvoiceStatement.fromInvoiceRow(_row(total: 40, paid: 15, oldDebt: 22.5));
    expect(s.invoiceRemaining, 25);
    expect(s.totalDue, 47.5);
    expect(s.isSettled, isFalse);
  });

  test('an overpaid bill never shows a negative remainder', () {
    final s = InvoiceStatement.fromInvoiceRow(_row(total: 40, paid: 41));
    expect(s.invoiceRemaining, 0);
    expect(s.isSettled, isTrue);
  });

  test('floating-point residue does not leave a cent owing', () {
    final s = InvoiceStatement.fromInvoiceRow(_row(total: 0.1 + 0.2, paid: 0.3));
    expect(s.totalDue, 0);
    expect(s.isSettled, isTrue);
  });

  test('the message carries the heading, month, readings and the amount due', () {
    final s = InvoiceStatement.fromInvoiceRow(_row(total: 40, oldDebt: 10));
    final m = s.message(exchangeRate: 89500);
    expect(m, startsWith('${OfficeContacts.invoiceHeading} - تشرين الثاني 2026'));
    expect(m, contains('العميل: محمد علي'));
    expect(m, contains('رقم الفاتورة: INV-2026-11-12'));
    expect(m, contains('1200 ← 1350'));
    expect(m, contains('دين سابق: \$10.00'));
    expect(m, contains('المبلغ المستحق: \$50.00 (4475000 ل.ل)'));
  });

  test('a discount is shown as the original value and the discount', () {
    final m = InvoiceStatement.fromInvoiceRow(_row(total: 35, discount: 5)).message();
    expect(m, contains('قيمة الفاتورة: \$40.00'));
    expect(m, contains('الخصم: \$5.00'));
    expect(m, contains('فاتورة الشهر: \$35.00'));
  });

  test('a paid invoice says so instead of asking for money', () {
    final m = InvoiceStatement.fromInvoiceRow(_row(total: 40, paid: 40)).message();
    expect(m, contains('الفاتورة مدفوعة بالكامل'));
    expect(m, isNot(contains('المبلغ المستحق')));
  });

  test('no phone means no send', () {
    expect(InvoiceStatement.fromInvoiceRow(_row(phone: '  ')).hasPhone, isFalse);
  });

  test('the file name is safe and unique per customer and month', () {
    final s = InvoiceStatement.fromInvoiceRow(_row());
    // Arabic letters and the slash in "ب/15" are not safe in a shared file name, so they become _.
    expect(s.fileName, 'invoice_12___15_2026_11.pdf');
  });

  test('the invoice shows the monthly subscription, the price per kWh and the energy charge', () {
    // 150 kWh at $0.20 = $30 of electricity, plus a $10 subscription = $40.
    final s = InvoiceStatement.fromInvoiceRow(_row(total: 40, kwhRate: 0.2, originalAmount: 40));
    expect(s.energyCharge, 30);
    expect(s.subscriptionCharge, 10);
    final m = s.message();
    expect(m, contains('الاشتراك الشهري: \$10.00'));
    expect(m, contains('سعر الكيلو: \$0.20'));
    expect(m, contains('قيمة الاستهلاك: 150 × \$0.20 = \$30.00'));
  });

  test('a price per kWh with more decimals is shown in full', () {
    final m = InvoiceStatement.fromInvoiceRow(_row(total: 66.25, kwhRate: 0.375, originalAmount: 66.25)).message();
    expect(m, contains('سعر الكيلو: \$0.375'));
  });

  test('a frozen subscriber\'s bill (electricity only) shows no subscription', () {
    final s = InvoiceStatement.fromInvoiceRow(_row(total: 30, kwhRate: 0.2, originalAmount: 30));
    expect(s.subscriptionCharge, 0);
    expect(s.message(), isNot(contains('الاشتراك الشهري')));
  });

  test('a bill cut down by the carry-over still shows its real subscription', () {
    // Raised at $40, $15 paid, the rest moved to the debts on the 28th: total is now 15.
    final s = InvoiceStatement.fromInvoiceRow(_row(total: 15, paid: 15, kwhRate: 0.2, originalAmount: 40));
    expect(s.subscriptionCharge, 10);
  });

  test('the subscription is the bill before its discount, less the electricity', () {
    final s = InvoiceStatement.fromInvoiceRow(_row(total: 35, discount: 5, kwhRate: 0.2, originalAmount: 40));
    expect(s.subscriptionCharge, 10);
  });

  // The numbers on the invoice and the unpaid notice must match the printed receipt. بيصور had been
  // checked against 'طرابلس', a zone that does not exist, so it was given الباروك's numbers.
  test('بيصور and الباروك each get their own office numbers', () {
    expect(OfficeContacts.phonesFor('بيصور'), ['81/484652', '71/328022 / 03/719130']);
    expect(OfficeContacts.phonesFor('الباروك'), ['76/864270', '70/688789']);
  });
}
