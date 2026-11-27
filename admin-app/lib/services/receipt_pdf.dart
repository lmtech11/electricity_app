import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:meta/meta.dart';

/// Builds the printable receipt (سند) for an invoice.
///
/// This is deliberately a copy of the receipt the collector app prints, row for row and in the same
/// order: الشهر, تاريخ الدفع, the subscriber's three details, the two prices with their pound
/// amounts, the two meters and the consumption, then the money, then the zone's two phone numbers
/// and the reminder. The office and the field must hand the client the same paper, so anything the
/// collector's receipt shows is shown here and nothing extra is invented. The collector's version
/// is built in `collector-app/lib/services/printer_service.dart` and the two are held together by
/// `test/receipt_parity_test.dart`, which asserts the same label list in the same order.
class ReceiptPdf {
  /// The reminder the collector's receipt closes with.
  static const String reminder =
      'الرجاء دفع الفاتورة قبل العاشر من كل شهر. عذرا من كل مشترك لا يبادر في تسديد الفاتورة في الوقت المحدد سيتم قطع الاشتراك دون سابق انذار';

  /// The two phone numbers a zone is reached on, as the collector's receipt prints them.
  static (String, String) phonesFor(String? zone) {
    if (zone == 'بيصور') return ('81/484652', '71/328022 / 03/719130');
    return ('76/864270', '70/688789');
  }

  /// Today's date as dd/MM/yyyy, the collector's format.
  static String formatDate([DateTime? when]) {
    final now = when ?? DateTime.now();
    return '${now.day.toString().padLeft(2, '0')}/${now.month.toString().padLeft(2, '0')}/${now.year}';
  }

  /// Thousands-separated dollars, the collector's two decimal places.
  static String money(num value) => '\$${value.toStringAsFixed(2)}';

  /// The same figure in Lebanese pounds, the way the collector's rate and amount lines show it
  /// under the dollars.
  static String pounds(num usd, num exchangeRate) {
    final lbp = (usd * exchangeRate).round();
    final s = lbp.toString();
    final buf = StringBuffer();
    var count = 0;
    for (var i = s.length - 1; i >= 0; i--) {
      if (count > 0 && count % 3 == 0) buf.write(',');
      buf.write(s[i]);
      count++;
    }
    return '${buf.toString().split('').reversed.join('')} ل.ل';
  }

  /// The receipt's labels, in the order they are printed.
  ///
  /// Exposed so a test can hold this against the collector's receipt without having to read text
  /// back out of a rendered page. The optional lines are only included when the invoice actually
  /// has that figure, which is the collector's rule too.
  @visibleForTesting
  static List<String> receiptLabels({
    double discount = 0,
    double debtTotal = 0,
    double installValue = 0,
    double combinedDue = 0,
    double remaining = 0,
  }) {
    return <String>[
      'الشهر',
      'تاريخ الدفع',
      'اسم المشترك',
      'رقم العداد',
      'الامبيراج',
      'سعر الكيلو',
      'اشتراك شهري',
      'العداد الحالي',
      'العداد السابق',
      'الكيلوات المستهلكة',
      // The office says الحسم on the bill; the collector's sheet still says الخصم. The wording was
      // changed on request, so this receipt no longer matches the field one word for word.
      if (discount > 0) ...['المجموع', 'الحسم', 'المجموع بعد الحسم'] else 'المجموع',
      if (debtTotal > 0.005) 'الديون',
      if (installValue > 0.005) 'التركيب',
      if (combinedDue > 0.005) 'الإجمالي',
      'المدفوع',
      if (remaining > 0.01) 'المتبقي (دين جديد)',
    ];
  }

  /// Builds the receipt.
  ///
  /// [isPaid] false prints the same sheet as an unpaid statement: the paid line is 0 and the
  /// remaining line carries the whole amount, so no field is left blank and no line is added.
  static pw.Document build({
    required pw.Font baseFont,
    required pw.Font boldFont,
    required String subscriberName,
    String? meterNumber,
    String? zone,
    String? ampere,
    String? monthLabel,
    required num total,
    num paid = 0,
    num remaining = 0,
    num? consumption,
    num? oldReading,
    num? newReading,
    num kwhRate = 0,
    num monthlyRate = 0,
    num discount = 0,
    num debtTotal = 0,
    num installValue = 0,
    num combinedDue = 0,
    num exchangeRate = 89500,
    String? date,
    bool isPaid = true,
  }) {
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        // A narrow strip like a till roll, so the sheet is the same shape as the collector's.
        pageFormat: const PdfPageFormat(220, 560, marginAll: 12),
        build: (ctx) => pw.Directionality(
          textDirection: pw.TextDirection.rtl,
          child: pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.stretch,
            children: receiptRows(
              baseFont: baseFont,
              boldFont: boldFont,
              subscriberName: subscriberName,
              meterNumber: meterNumber,
              zone: zone,
              ampere: ampere,
              monthLabel: monthLabel,
              total: total,
              paid: paid,
              remaining: remaining,
              consumption: consumption,
              oldReading: oldReading,
              newReading: newReading,
              kwhRate: kwhRate,
              monthlyRate: monthlyRate,
              discount: discount,
              debtTotal: debtTotal,
              installValue: installValue,
              combinedDue: combinedDue,
              exchangeRate: exchangeRate,
              date: date,
              isPaid: isPaid,
            ),
          ),
        ),
      ),
    );
    return doc;
  }

  /// The receipt's rows, in the collector's order.
  ///
  /// Split out from [build] so a test can read the text off the tree and check the whole sheet
  /// without having to pull words back out of a rendered page.
  @visibleForTesting
  static List<pw.Widget> receiptRows({
    required pw.Font baseFont,
    required pw.Font boldFont,
    required String subscriberName,
    String? meterNumber,
    String? zone,
    String? ampere,
    String? monthLabel,
    required num total,
    num paid = 0,
    num remaining = 0,
    num? consumption,
    num? oldReading,
    num? newReading,
    num kwhRate = 0,
    num monthlyRate = 0,
    num discount = 0,
    num debtTotal = 0,
    num installValue = 0,
    num combinedDue = 0,
    num exchangeRate = 89500,
    String? date,
    bool isPaid = true,
  }) {
    // A settled sheet carries the money actually paid: the invoice's own figure once anything has
    // been booked against it (a close prints the amount just collected, not the whole bill), and
    // the total as the settled fallback for a receipt handed over before a payment was recorded.
    final paidAmount = isPaid ? (paid > 0 ? paid : total) : 0;
    final remainingAmount = isPaid
        ? (total - paidAmount > 0.005 ? total - paidAmount : 0)
        : (remaining > 0 ? remaining : total - paid);
    final phones = phonesFor(zone);

    // Every value on the receipt is a name, a number or a figure, so each keeps its own direction
    // rather than being reordered into the Arabic line. A name or a month falls back to the page
    // direction, which is what keeps Arabic from printing mirrored.
    pw.Widget line(String label, String value) =>
        labelValueRow(label, value, font: baseFont, boldFont: boldFont);

    // A price: the dollars, with the pounds the collector prints underneath.
    pw.Widget rateLine(String label, num usd) => _stackedRow(
          label,
          baseFont,
          boldFont,
          money(usd),
          pounds(usd, exchangeRate),
          usdFont: false,
        );

    // A money figure: the dollars larger, with the pounds underneath, as the collector prints it.
    pw.Widget amountBlock(String label, num usd) => _stackedRow(
          label,
          baseFont,
          boldFont,
          money(usd),
          pounds(usd, exchangeRate),
          usdFont: true,
        );

    return <pw.Widget>[
      _divider(thickness: 2),
      line('الشهر', monthLabel ?? ''),
      line('تاريخ الدفع', date ?? formatDate()),
      _divider(),
      line('اسم المشترك', subscriberName),
      line('رقم العداد', meterNumber ?? ''),
      line('الامبيراج', ampere ?? ''),
      _divider(thickness: 2),
      rateLine('سعر الكيلو', kwhRate),
      rateLine('اشتراك شهري', monthlyRate),
      _divider(),
      // A bill with no reading on it still prints 0 here, the way the collector's does, so no line
      // is ever left blank on the sheet.
      line('العداد الحالي', (newReading ?? 0).toStringAsFixed(0)),
      line('العداد السابق', (oldReading ?? 0).toStringAsFixed(0)),
      line('الكيلووات المستهلكة', (consumption ?? 0).toStringAsFixed(0)),
      _divider(thickness: 2),
      if (discount > 0) ...[
        amountBlock('المجموع', total + discount),
        line('الحسم', '-${money(discount)}'),
        amountBlock('المجموع بعد الحسم', total),
      ] else
        amountBlock('المجموع', total),
      if (debtTotal > 0.005) amountBlock('الديون', debtTotal),
      if (installValue > 0.005) amountBlock('التركيب', installValue),
      if (combinedDue > 0.005) amountBlock('الإجمالي', combinedDue),
      amountBlock('المدفوع', paidAmount),
      if (remainingAmount > 0.01) amountBlock('المتبقي (دين جديد)', remainingAmount),
      _divider(thickness: 2),
      pw.SizedBox(height: 6),
      pw.Text('هاتف الصيانة: ${phones.$1}', textAlign: pw.TextAlign.center, style: pw.TextStyle(font: baseFont, fontSize: 9)),
      pw.Text('هاتف الجباية: ${phones.$2}', textAlign: pw.TextAlign.center, style: pw.TextStyle(font: baseFont, fontSize: 9)),
      pw.SizedBox(height: 4),
      pw.Text(reminder, textAlign: pw.TextAlign.center, style: pw.TextStyle(font: baseFont, fontSize: 8, lineSpacing: 2)),
      pw.SizedBox(height: 4),
      pw.Text('Powered By LM Tech', textAlign: pw.TextAlign.center, style: pw.TextStyle(font: baseFont, fontSize: 7)),
      pw.Text('Thank you!', textAlign: pw.TextAlign.center, style: pw.TextStyle(font: baseFont, fontSize: 7)),
    ];
  }


  /// Whether a value can be laid out left-to-right.
  ///
  /// package:pdf does not reorder an Arabic string inside a left-to-right paragraph: it emits the
  /// characters in logical order with left-to-right advances, which mirrors the word. A name or a
  /// month printed that way reads backwards. So a value is forced left-to-right only when it holds
  /// no Arabic, where forcing it is both correct and needed to keep a meter number or a date in
  /// its natural order.
  static bool isLatinish(String value) {
    return !RegExp('[\u0600-\u06FF\u0750-\u077F\u08A0-\u08FF\uFB50-\uFDFF\uFE70-\uFEFF]')
        .hasMatch(value);
  }

  /// A label on the right and a value on the left, the collector's `line`.
  ///
  /// [ltr] marks values that are not Arabic (phone, meter number, readings) and must keep their own
  /// direction inside this RTL sheet. It is done with an explicit `pw.TextDirection.ltr` rather than
  /// Unicode isolate characters, because the `bidi` package used by package:pdf does not implement
  /// the isolate initiators and would leave stray placeholder glyphs for U+2066/U+2069. It defaults
  /// to off so an Arabic value falls back to the page direction instead of being mirrored.
  static pw.Widget labelValueRow(
    String label,
    String value, {
    required pw.Font font,
    required pw.Font boldFont,
    bool? ltr,
  }) {
    final leftToRight = ltr ?? isLatinish(value);
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 3),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text('$label: ', style: pw.TextStyle(font: boldFont, fontSize: 10)),
          pw.SizedBox(width: 8),
          pw.Text(
            value,
            style: pw.TextStyle(font: font, fontSize: 10),
            textDirection: leftToRight ? pw.TextDirection.ltr : null,
            textAlign: leftToRight ? pw.TextAlign.left : null,
          ),
        ],
      ),
    );
  }


  /// A label with a figure over its pound equivalent, the collector's `_amountBlock`/`_rateLine`.
  static pw.Widget _stackedRow(
    String label,
    pw.Font font,
    pw.Font boldFont,
    String usd,
    String lbp, {
    required bool usdFont,
  }) {
    // The pounds line ends in the Arabic "ل.ل", so it is measured the same way as any other value
    // and keeps the page direction when it holds Arabic.
    final poundsLtr = isLatinish(lbp);
    return pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 3),
      child: pw.Row(
        mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Text('$label: ', style: pw.TextStyle(font: boldFont, fontSize: 10)),
          pw.SizedBox(width: 8),
          pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.end,
            children: [
              pw.Text(usd,
                  style: pw.TextStyle(font: usdFont ? boldFont : font, fontSize: usdFont ? 14 : 10),
                  textDirection: isLatinish(usd) ? pw.TextDirection.ltr : null),
              pw.Text(lbp,
                  style: pw.TextStyle(font: boldFont, fontSize: 9),
                  textDirection: poundsLtr ? pw.TextDirection.ltr : null),
            ],
          ),
        ],
      ),
    );
  }

  /// A rule between the blocks, the collector's `Divider(thickness: n)`.
  static pw.Widget _divider({double thickness = 1}) => pw.Container(
        height: thickness,
        margin: const pw.EdgeInsets.symmetric(vertical: 3),
        color: PdfColors.black,
      );

  /// Loads the bundled Arabic fonts used by the receipt.
  static Future<List<pw.Font>> loadFonts() async {
    final base = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Regular.ttf'));
    final bold = pw.Font.ttf(await rootBundle.load('assets/fonts/Amiri-Bold.ttf'));
    return [base, bold];
  }
}
