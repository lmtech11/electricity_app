import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import 'money.dart';
import 'office_contacts.dart';

/// One issued invoice as the collection list holds it, reduced to what the customer is sent.
///
/// The figures are the ones the invoice card shows, so the collector and the customer read the same
/// numbers: this month's remainder plus what was owed before (المتبقي on the card), with any
/// discount shown on its own line.
class InvoiceStatement {
  final int subscriberId;
  final String name;
  final String phone;
  final String meterNumber;
  final String ampere;
  final String neighborhood;
  final String zone;
  final String invoiceNumber;
  final int month;
  final int year;
  final double oldReading;
  final double newReading;
  final double consumption;

  /// The bill after any discount (invoices.total).
  final double total;
  final double discount;
  final double paid;

  /// Unsettled debts from before this bill, the "دين سابق" the receipt prints.
  final double oldDebt;

  /// Price per kWh the bill was priced at (سعر الكيلو).
  final double kwhRate;

  /// The bill before any discount, as raised. Kept by the server even after the unpaid part moves to
  /// the debts on the 28th, when [total] is cut down to what was paid.
  final double originalAmount;

  const InvoiceStatement({
    this.kwhRate = 0,
    this.originalAmount = 0,
    required this.subscriberId,
    required this.name,
    required this.phone,
    required this.meterNumber,
    required this.ampere,
    required this.neighborhood,
    required this.zone,
    required this.invoiceNumber,
    required this.month,
    required this.year,
    required this.oldReading,
    required this.newReading,
    required this.consumption,
    required this.total,
    required this.discount,
    required this.paid,
    required this.oldDebt,
  });

  static double _d(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;
  static int _i(dynamic v) => v is num ? v.toInt() : int.tryParse('${v ?? ''}') ?? 0;
  static String _s(dynamic v) => (v ?? '').toString().trim();

  /// From a row of GET /api/invoices.
  factory InvoiceStatement.fromInvoiceRow(Map<String, dynamic> inv) {
    return InvoiceStatement(
      subscriberId: _i(inv['subscriber_id']),
      name: _s(inv['subscriber_name']),
      phone: _s(inv['subscriber_phone']),
      meterNumber: _s(inv['meter_number']),
      ampere: _s(inv['ampere']),
      neighborhood: _s(inv['neighborhood']),
      zone: _s(inv['zone']),
      invoiceNumber: _s(inv['invoice_number']),
      month: _i(inv['month']),
      year: _i(inv['year']),
      oldReading: _d(inv['old_reading']),
      newReading: _d(inv['new_reading']),
      consumption: _d(inv['consumption']),
      total: _d(inv['total']),
      discount: _d(inv['discount_amount']),
      paid: _d(inv['paid']),
      oldDebt: _d(inv['old_debt_total']),
      kwhRate: _d(inv['kwh_rate']),
      originalAmount: _d(inv['original_amount']),
    );
  }

  bool get hasPhone => phone.isNotEmpty;

  /// The electricity used, priced (قيمة الاستهلاك).
  double get energyCharge => round2(consumption * kwhRate);

  /// The monthly subscription actually on this bill (الاشتراك الشهري): the bill as raised, less the
  /// electricity. Worked out from the bill itself rather than the price list, so a frozen
  /// subscriber, who is not charged one, never sees one printed.
  double get subscriptionCharge {
    final raised = originalAmount > 0.005 ? originalAmount : round2(total + discount);
    final s = round2(raised - energyCharge);
    return s > 0.005 ? s : 0;
  }

  /// What is still owed on this month's bill.
  double get invoiceRemaining {
    final r = round2(total - paid);
    return r > 0 ? r : 0;
  }

  /// The figure the collector is asking for: the same المتبقي the invoice card shows.
  double get totalDue => round2(invoiceRemaining + (oldDebt > 0.005 ? oldDebt : 0));

  bool get isSettled => totalDue <= 0.005;

  String get periodLabel => month > 0 && year > 0 ? '${monthName(month)} $year' : '';

  static const _months = [
    'كانون الثاني', 'شباط', 'آذار', 'نيسان', 'أيار', 'حزيران',
    'تموز', 'آب', 'أيلول', 'تشرين الأول', 'تشرين الثاني', 'كانون الأول',
  ];

  static String monthName(int m) => m >= 1 && m <= 12 ? _months[m - 1] : '$m';

  static String _num(double v) => v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(2);

  /// A price per kWh, which can carry more than two decimals (0.375), trimmed of trailing zeros.
  static String _rate(double v) {
    var s = v.toStringAsFixed(4);
    while (s.endsWith('0') && s.split('.').last.length > 2) {
      s = s.substring(0, s.length - 1);
    }
    return s;
  }

  static String _lbp(double usd, double rate) => rate <= 0 ? '' : '${(usd * rate).round()} ل.ل';

  /// The file name in the chat. The subscriber id and period keep two customers, or two months of
  /// the same customer, from replacing each other's file.
  String get fileName {
    final meter = meterNumber.isEmpty ? '$subscriberId' : meterNumber.replaceAll(RegExp(r'[^0-9A-Za-z_-]'), '_');
    return 'invoice_${subscriberId}_${meter}_${year}_$month.pdf';
  }

  /// The text that goes with the file, so the customer knows what it is without opening it.
  String message({double exchangeRate = 0}) {
    final b = StringBuffer(OfficeContacts.invoiceHeading);
    if (periodLabel.isNotEmpty) b.write(' - $periodLabel');
    b.write('\n\nالعميل: $name');
    if (meterNumber.isNotEmpty) b.write('\nرقم العداد: $meterNumber');
    if (invoiceNumber.isNotEmpty) b.write('\nرقم الفاتورة: $invoiceNumber');
    if (consumption > 0) {
      b.write('\nالعداد: ${_num(oldReading)} ← ${_num(newReading)} (الاستهلاك ${_num(consumption)} كيلوواط)');
    }
    b.write('\n');
    if (subscriptionCharge > 0) b.write('\nالاشتراك الشهري: \$${subscriptionCharge.toStringAsFixed(2)}');
    if (kwhRate > 0) {
      b.write('\nسعر الكيلو: \$${_rate(kwhRate)}');
      if (consumption > 0) b.write('\nقيمة الاستهلاك: ${_num(consumption)} × \$${_rate(kwhRate)} = \$${energyCharge.toStringAsFixed(2)}');
    }
    if (discount > 0.005) {
      b.write('\nقيمة الفاتورة: \$${(total + discount).toStringAsFixed(2)}');
      b.write('\nالخصم: \$${discount.toStringAsFixed(2)}');
    }
    b.write('\nفاتورة الشهر: \$${total.toStringAsFixed(2)}');
    if (paid > 0.005) b.write('\nالمدفوع: \$${paid.toStringAsFixed(2)}');
    if (oldDebt > 0.005) b.write('\nدين سابق: \$${oldDebt.toStringAsFixed(2)}');
    final lbp = _lbp(totalDue, exchangeRate);
    if (isSettled) {
      b.write('\n\nالفاتورة مدفوعة بالكامل. شكراً لكم.');
    } else {
      b.write('\n\nالمبلغ المستحق: \$${totalDue.toStringAsFixed(2)}');
      if (lbp.isNotEmpty) b.write(' ($lbp)');
      b.write('\nالرجاء السداد قبل العاشر من الشهر.');
    }
    return b.toString();
  }

  static pw.Font? _font;
  static pw.Font? _boldFont;

  static Future<void> _ensureFonts() async {
    if (_font != null && _boldFont != null) return;
    _font = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Regular.ttf'));
    _boldFont = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Bold.ttf'));
  }

  static pw.Widget _row(String label, String value, {required pw.Font font, pw.Font? bold, double size = 9, PdfColor? color}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(':$label', style: pw.TextStyle(font: font, fontSize: size)),
          pw.Text(value, style: pw.TextStyle(font: bold ?? font, fontSize: size, color: color), textAlign: pw.TextAlign.left),
        ],
      ),
    );
  }

  static pw.Widget _money(String label, double usd, double rate, {required pw.Font font, required pw.Font bold, bool emphasise = false}) {
    final lbp = _lbp(usd, rate);
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        children: [
          pw.Text(':$label', style: pw.TextStyle(font: font, fontSize: emphasise ? 12 : 10)),
          pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.end, children: [
            pw.Text('\$${usd.toStringAsFixed(2)}',
                style: pw.TextStyle(font: bold, fontSize: emphasise ? 16 : 12, color: emphasise ? PdfColors.red : PdfColors.black)),
            if (lbp.isNotEmpty) pw.Text(lbp, style: pw.TextStyle(font: font, fontSize: 7, color: PdfColors.grey700)),
          ]),
        ],
      ),
    );
  }

  /// The invoice as an 80 mm receipt-shaped PDF, the same shape as the office's printed receipt.
  Future<Uint8List> buildPdf({double exchangeRate = 0}) async {
    await _ensureFonts();
    final font = _font!;
    final bold = _boldFont!;
    final phones = OfficeContacts.phonesFor(zone);
    final pdf = pw.Document();
    pdf.addPage(pw.Page(
      pageFormat: PdfPageFormat(80 * PdfPageFormat.mm, 300 * PdfPageFormat.mm, marginAll: 6 * PdfPageFormat.mm),
      build: (ctx) => pw.Directionality(
        textDirection: pw.TextDirection.rtl,
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
          pw.Center(child: pw.Text(OfficeContacts.invoiceHeading, style: pw.TextStyle(font: bold, fontSize: 14))),
          if (periodLabel.isNotEmpty)
            pw.Center(child: pw.Text('شهر $periodLabel', style: pw.TextStyle(font: font, fontSize: 10))),
          pw.Divider(),
          _row('اسم المشترك', name, font: font),
          _row('رقم العداد', meterNumber.isNotEmpty ? meterNumber : '$subscriberId', font: font),
          if (ampere.isNotEmpty) _row('الامبيراج', ampere, font: font),
          if (neighborhood.isNotEmpty) _row('الحي', neighborhood, font: font),
          if (invoiceNumber.isNotEmpty) _row('رقم الفاتورة', invoiceNumber, font: font),
          pw.Divider(),
          if (consumption > 0) ...[
            _row('العداد السابق', _num(oldReading), font: font),
            _row('العداد الحالي', _num(newReading), font: font),
            _row('الاستهلاك', '${_num(consumption)} كيلوواط', font: font, bold: bold),
            pw.Divider(),
          ],
          if (subscriptionCharge > 0) _money('الاشتراك الشهري', subscriptionCharge, exchangeRate, font: font, bold: bold),
          if (kwhRate > 0) _row('سعر الكيلو', '\$${_rate(kwhRate)}', font: font, size: 10),
          if (kwhRate > 0 && consumption > 0) _money('قيمة الاستهلاك', energyCharge, exchangeRate, font: font, bold: bold),
          if (subscriptionCharge > 0 || kwhRate > 0) pw.Divider(),
          if (discount > 0.005) ...[
            _money('قيمة الفاتورة', total + discount, exchangeRate, font: font, bold: bold),
            _row('الخصم', '-\$${discount.toStringAsFixed(2)}', font: font, size: 10),
          ],
          _money('فاتورة الشهر', total, exchangeRate, font: font, bold: bold),
          if (paid > 0.005) _money('المدفوع', paid, exchangeRate, font: font, bold: bold),
          if (oldDebt > 0.005) _money('دين سابق', oldDebt, exchangeRate, font: font, bold: bold),
          pw.Divider(thickness: 1.2),
          if (isSettled)
            pw.Center(child: pw.Text('الفاتورة مدفوعة بالكامل', style: pw.TextStyle(font: bold, fontSize: 13, color: PdfColors.green800)))
          else
            _money('المبلغ المستحق', totalDue, exchangeRate, font: font, bold: bold, emphasise: true),
          pw.Divider(thickness: 1.2),
          pw.SizedBox(height: 4),
          if (!isSettled)
            pw.Text(
              'الرجاء سداد المبلغ المستحق قبل العاشر من كل شهر. عذرا من كل مشترك لا يبادر في تسديد الفاتورة في الوقت المحدد سيتم قطع الاشتراك دون سابق انذار',
              style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey700),
              textAlign: pw.TextAlign.center,
            ),
          if (phones.isNotEmpty) ...[
            pw.SizedBox(height: 4),
            _row('هاتف الصيانة', phones.first, font: font),
            if (phones.length > 1) _row('هاتف الجباية', phones[1], font: font),
          ],
          pw.SizedBox(height: 4),
          pw.Center(child: pw.Text('Powered By LM Tech', style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey500))),
          pw.Center(child: pw.Text('Thank you!', style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey500))),
        ]),
      ),
    ));
    return pdf.save();
  }
}
