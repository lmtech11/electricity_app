import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:meta/meta.dart';

/// Builds the printable receipt (سند) for an invoice.
///
/// The admin can print it as a paid receipt (تم الدفع) or as an unpaid statement
/// (غير مدفوع) without recording a payment, which is what the collector app does in the field.
class ReceiptPdf {
  static String _money(num value) {
    final text = value.toStringAsFixed(2);
    final parts = text.split('.');
    final whole = parts[0];
    final buf = StringBuffer();
    for (var i = 0; i < whole.length; i++) {
      if (i > 0 && (whole.length - i) % 3 == 0) buf.write(',');
      buf.write(whole[i]);
    }
    return '${buf.toString()}.${parts[1]}';
  }

  /// [isPaid] true prints a collected receipt, false prints an unpaid statement.
  /// [subscription] / [kwhRate] are only shown for special invoices that carry their own prices.
  static pw.Document build({
    required pw.Font baseFont,
    required pw.Font boldFont,
    required String subscriberName,
    String? meterNumber,
    String? zone,
    String? phone,
    required num total,
    num paid = 0,
    num remaining = 0,
    num? subscription,
    num? kwhRate,
    num? consumption,
    num? oldReading,
    num? newReading,
    String? periodLabel,
    String? invoiceNumber,
    bool isPaid = true,
    String? note,
  }) {
    final doc = pw.Document();
    final isSpecial = subscription != null || kwhRate != null;

    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a5,
        margin: const pw.EdgeInsets.all(24),
        build: (ctx) => pw.Directionality(
          textDirection: pw.TextDirection.rtl,
          child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
            pw.Text('سند قبض', style: pw.TextStyle(font: boldFont, fontSize: 18), textAlign: pw.TextAlign.center),
            pw.SizedBox(height: 4),
            pw.Text(isPaid ? 'تم الدفع' : 'غير مدفوع', style: pw.TextStyle(font: boldFont, fontSize: 13, color: isPaid ? PdfColors.green800 : PdfColors.red800), textAlign: pw.TextAlign.center),
            pw.SizedBox(height: 10),
            pw.Divider(),
            _row('الاسم', subscriberName, baseFont, boldFont),
            if (zone != null && zone.isNotEmpty) _row('المنطقة', zone, baseFont, boldFont),
            if (meterNumber != null && meterNumber.isNotEmpty) _row('رقم العداد', meterNumber, baseFont, boldFont, ltr: true),
            if (phone != null && phone.isNotEmpty) _row('الهاتف', phone, baseFont, boldFont, ltr: true),
            if (periodLabel != null && periodLabel.isNotEmpty) _row('الفترة', periodLabel, baseFont, boldFont),
            if (invoiceNumber != null && invoiceNumber.isNotEmpty) _row('رقم الفاتورة', invoiceNumber, baseFont, boldFont, ltr: true),
            if (isSpecial) ...[
              pw.SizedBox(height: 6),
              pw.Text(isSpecial ? 'أسعار خاصة (لا تتبع الإعدادات)' : '', style: pw.TextStyle(font: boldFont, fontSize: 10, color: PdfColors.orange800)),
              _row('الاشتراك الشهري', '\$${_money(subscription ?? 0)}', baseFont, boldFont),
              _row('سعر الكيلوواط', '\$${_money(kwhRate ?? 0)}', baseFont, boldFont),
            ],
            if (oldReading != null) _row('القراءة القديمة', oldReading.toStringAsFixed(0), baseFont, boldFont, ltr: true),
            if (newReading != null) _row('القراءة الجديدة', newReading.toStringAsFixed(0), baseFont, boldFont, ltr: true),
            if (consumption != null) _row('المصرف', consumption.toStringAsFixed(0), baseFont, boldFont, ltr: true),
            pw.SizedBox(height: 8),
            pw.Divider(),
            _row('الإجمالي', '\$${_money(total)}', boldFont, boldFont, emphasize: true),
            _row('المدفوع', '\$${_money(isPaid ? total : paid)}', baseFont, boldFont),
            _row('المتبقي', '\$${_money(isPaid ? 0 : remaining)}', baseFont, boldFont, emphasize: true),
            if (note != null && note.isNotEmpty) ...[
              pw.SizedBox(height: 10),
              pw.Text(note, style: pw.TextStyle(font: baseFont, fontSize: 10)),
            ],
            pw.Spacer(),
            pw.Divider(),
            pw.SizedBox(height: 6),
            pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
              pw.Text('توقيع المحصل:', style: pw.TextStyle(font: baseFont, fontSize: 10)),
              pw.Text('توقيع المشترك:', style: pw.TextStyle(font: baseFont, fontSize: 10)),
            ]),
            if (!isPaid) ...[
              pw.SizedBox(height: 10),
              pw.Text('هذا السند إشعار غير مدفوع ولم يتم تسجيل أي دفعة.', style: pw.TextStyle(font: baseFont, fontSize: 9, color: PdfColors.grey700)),
            ],
          ]),
        ),
      ),
    );
    return doc;
  }

  /// A label on the right and a value on the left.
  ///
  /// [ltr] marks values that are not Arabic (phone, meter number, readings) and must keep
  /// their left-to-right shape inside this RTL paragraph. It is done with an explicit
  /// `pw.TextDirection.ltr` rather than Unicode isolate characters, because the `bidi`
  /// package used by package:pdf does not implement the isolate initiators and would leave
  /// stray placeholder glyphs for U+2066/U+2069.
  static pw.Widget _row(String label, String value, pw.Font font, pw.Font boldFont, {bool emphasize = false, bool ltr = false}) {
    return labelValueRow(label, value, font: font, boldFont: boldFont, emphasize: emphasize, ltr: ltr);
  }

  /// Exposed so the LTR behaviour can be asserted in a test without serialising a page.
  @visibleForTesting
  static pw.Widget labelValueRow(
    String label,
    String value, {
    required pw.Font font,
    required pw.Font boldFont,
    bool emphasize = false,
    bool ltr = false,
  }) {
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 2),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text(label, style: pw.TextStyle(font: font, fontSize: 10)),
          pw.SizedBox(width: 8),
          pw.Text(
            value,
            style: pw.TextStyle(font: emphasize ? boldFont : font, fontSize: 10),
            textDirection: ltr ? pw.TextDirection.ltr : null,
            textAlign: ltr ? pw.TextAlign.left : null,
          ),
        ],
      ),
    );
  }

  /// Loads the bundled Arabic fonts used by the receipt.
  static Future<List<pw.Font>> loadFonts() async {
    final base = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Regular.ttf'));
    final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Bold.ttf'));
    return [base, bold];
  }
}
