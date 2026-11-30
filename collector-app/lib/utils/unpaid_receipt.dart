import 'dart:typed_data';

import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

import '../models/unpaid_customer.dart';
import '../utils/money.dart';
import 'office_contacts.dart';

/// Builds the statement a customer is sent when they have not paid, as a PDF.
///
/// This is deliberately not the paid receipt. A paid receipt says what was taken and prints
/// المتبقي (دين جديد); a statement says what is still owed, and it has to say it the way the screen
/// says it, or the collector and the customer end up arguing about two different numbers.
///
/// The layout follows the office receipt: an 80mm thermal roll, RTL rows with the Arabic label on
/// the right and the figure on the left, both dollars and pounds on every money line. Reusing the
/// same shape means the customer recognises it as the same document they get at the meter.
class UnpaidReceipt {
  const UnpaidReceipt._();

  static pw.Font? _font;
  static pw.Font? _boldFont;

  static Future<void> _ensureFonts() async {
    if (_font != null && _boldFont != null) return;
    _font = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Regular.ttf'));
    _boldFont = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Bold.ttf'));
  }

  /// The pounds figure, the way the office prints it. Kept out of [round2] on purpose: this is a
  /// display figure in a much larger unit, so it is a whole pound and not cents.
  static String _lbp(double usd, double rate) {
    if (rate <= 0) return '';
    return '${(usd * rate).round()} ل.ل';
  }

  static pw.Widget _row(String label, String value, {required pw.Font font, pw.Font? bold, double size = 10, PdfColor? color}) {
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

  /// A money line with the dollars large and the pounds small underneath, matching every other
  /// total line on the office receipt.
  static pw.Widget _moneyRow(String label, double usd, double rate, {required pw.Font font, required pw.Font boldFont, bool emphasise = false}) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.center,
        children: [
          pw.Text(':$label', style: pw.TextStyle(font: font, fontSize: emphasise ? 12 : 10)),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(
                '\$${usd.toStringAsFixed(2)}',
                style: pw.TextStyle(
                  font: boldFont,
                  fontSize: emphasise ? 16 : 12,
                  color: emphasise ? PdfColors.red : PdfColors.black,
                ),
              ),
              if (_lbp(usd, rate).isNotEmpty)
                pw.Text(_lbp(usd, rate), style: pw.TextStyle(font: font, fontSize: 7, color: PdfColors.grey700)),
            ],
          ),
        ],
      ),
    );
  }

  /// The PDF bytes for [customer], ready to attach to a message.
  ///
  /// [exchangeRate] is the office rate for the day; pass 0 to print dollars only.
  /// [officePhones] are the two numbers printed at the foot of the receipt, the same pair the paid
  /// receipt carries, so a customer can call whoever sent it.
  static Future<Uint8List> build(
    UnpaidCustomer customer, {
    double exchangeRate = 0,
    List<String> officePhones = const [],
  }) async {
    await _ensureFonts();
    final font = _font!;
    final boldFont = _boldFont!;
    final now = DateTime.now();
    String two(int n) => n.toString().padLeft(2, '0');
    final date = '${two(now.day)}/${two(now.month)}/${now.year}';

    final money = <pw.Widget>[];
    if (customer.invoiceRemaining > 0.005) {
      money.add(_moneyRow(
        'متبقي الفاتورة',
        customer.invoiceRemaining,
        exchangeRate,
        font: font,
        boldFont: boldFont,
      ));
      final period = customer.invoicePeriodLabel;
      if (period.isNotEmpty) {
        money.add(_row('شهر الفاتورة', period, font: font, size: 9));
      }
      if (customer.invoiceNumber.isNotEmpty) {
        money.add(_row('رقم الفاتورة', customer.invoiceNumber, font: font, size: 9));
      }
    }
    if (customer.oldDebt > 0.005) {
      money.add(_moneyRow('دين سابق', customer.oldDebt, exchangeRate, font: font, boldFont: boldFont));
      // Only useful when there is more than one period behind, otherwise it is noise on a receipt.
      if (customer.oldDebtCount > 1) {
        money.add(_row('عدد الديون السابقة', '${customer.oldDebtCount}', font: font, size: 9));
      }
    }
    if (customer.installDue > 0.005) {
      money.add(_moneyRow('التركيب', customer.installDue, exchangeRate, font: font, boldFont: boldFont));
    }

    final pdf = pw.Document();
    pdf.addPage(pw.Page(
      pageFormat: PdfPageFormat(80 * PdfPageFormat.mm, 300 * PdfPageFormat.mm, marginAll: 6 * PdfPageFormat.mm),
      build: (ctx) => pw.Directionality(
        textDirection: pw.TextDirection.rtl,
        child: pw.Column(
          crossAxisAlignment: pw.CrossAxisAlignment.stretch,
          children: [
            pw.SizedBox(height: 2),
            pw.Divider(),
            // The whole point of the document: it is a bill that has not been settled, and saying so
            // in red at the top is what stops it being filed away as another receipt.
            pw.Center(
              child: pw.Text(
                'إشعار فاتورة غير مدفوعة',
                style: pw.TextStyle(font: boldFont, fontSize: 15, color: PdfColors.red),
              ),
            ),
            pw.SizedBox(height: 2),
            _row('تاريخ الاستخراج', date, font: font, size: 9),
            _row('الحالة', 'غير مدفوعة', font: font, bold: boldFont, size: 9, color: PdfColors.red),
            pw.Divider(),
            _row('اسم المشترك', customer.name, font: font, size: 9),
            _row('رقم العداد', customer.meterNumber.isNotEmpty ? customer.meterNumber : '${customer.subscriberId}', font: font, size: 9),
            _row('الامبيراج', customer.ampere, font: font, size: 9),
            if (customer.neighborhood.isNotEmpty)
              _row('الحي', customer.neighborhood, font: font, size: 9),
            pw.Divider(),
            ...money,
            pw.Divider(thickness: 1.2),
            // The total is the figure the collector is asking for, so it is the largest thing on the
            // page and it is the sum of the lines above it rather than a figure from elsewhere.
            _moneyRow('المبلغ المستحق', customer.totalDue, exchangeRate, font: font, boldFont: boldFont, emphasise: true),
            pw.Divider(thickness: 1.2),
            pw.SizedBox(height: 2),
            // The bill, the arrears and the installation value spelled out again, so the customer can
            // see the total is the sum of real parts and not a figure invented at the office.
            pw.Text(
              customer.breakdownLabel,
              style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey800),
              textAlign: pw.TextAlign.center,
            ),
            pw.SizedBox(height: 4),
            pw.Text(
              'الرجاء سداد المبلغ المستحق قبل العاشر من كل شهر. عذرا من كل مشترك لا يبادر في تسديد الفاتورة في الوقت المحدد سيتم قطع الاشتراك دون سابق انذار',
              style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey700),
              textAlign: pw.TextAlign.center,
            ),
            if (officePhones.isNotEmpty) ...[
              pw.SizedBox(height: 4),
              _row('هاتف الصيانة', officePhones.first, font: font, size: 9),
              if (officePhones.length > 1) _row('هاتف الجباية', officePhones[1], font: font, size: 9),
            ],
            pw.SizedBox(height: 4),
            pw.Center(child: pw.Text('Powered By LM Tech', style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey500))),
            pw.Center(child: pw.Text('Thank you!', style: pw.TextStyle(font: font, fontSize: 8, color: PdfColors.grey500))),
          ],
        ),
      ),
    ));
    return pdf.save();
  }

  /// The file name a statement is saved under. The subscriber id keeps two customers with the same
  /// name, or a shared meter, from overwriting each other's file in the WhatsApp chat.
  static String fileNameFor(UnpaidCustomer c) {
    final meter = c.meterNumber.trim().isEmpty ? c.subscriberId : c.meterNumber.trim();
    return 'unpaid_invoice_${c.subscriberId}_$meter.pdf';
  }

  /// The message that goes with the file.
  ///
  /// The customer asked for this to arrive under the name 'فاتورة اشتراك الكهرباء', so that is the
  /// heading on the message. The rest tells them what is owed and in which month, because a message
  /// that only says 'your bill' gets answered with 'which bill?'.
  static String messageFor(UnpaidCustomer c, {double exchangeRate = 0}) {
    final buffer = StringBuffer(OfficeContacts.invoiceHeading);
    buffer.write('\n\nالعميل: ${c.name}');
    if (c.meterNumber.trim().isNotEmpty) buffer.write('\nرقم العداد: ${c.meterNumber.trim()}');

    final parts = <String>[];
    if (c.invoiceRemaining > 0.005) {
      final period = c.invoicePeriodLabel;
      parts.add('فاتورة ${period.isEmpty ? '' : '$period '}\$${c.invoiceRemaining.toStringAsFixed(2)}'.trim());
    }
    if (c.oldDebt > 0.005) parts.add('دين سابق \$${c.oldDebt.toStringAsFixed(2)}');
    if (c.installDue > 0.005) parts.add('التركيب \$${c.installDue.toStringAsFixed(2)}');
    if (parts.isNotEmpty) buffer.write('\n\n${parts.join('\n')}');

    final lbp = _lbp(c.totalDue, exchangeRate);
    buffer.write('\n\nالمبلغ المستحق: \$${c.totalDue.toStringAsFixed(2)}');
    if (lbp.isNotEmpty) buffer.write(' ($lbp)');
    buffer.write('\nالرجاء السداد قبل العاشر من كل شهر، مرفقاً به كشف الفاتورة.');
    return buffer.toString();
  }

  /// Rounds the message total the same way the PDF does, so the two never disagree.
  static double messageTotal(UnpaidCustomer c) => round2(c.totalDue);
}
