import 'package:admin_app/services/receipt_pdf.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;

/// Guards the phone-number bidi fix in the admin receipt PDF.
///
/// package:pdf reorders text with the `bidi` package, which does not implement the Unicode
/// isolate initiators (U+2066/U+2069). Wrapping digits in those characters therefore does
/// nothing to the visual order and leaves placeholder glyphs in the output. Non-Arabic
/// values must instead be marked LTR with an explicit `pw.TextDirection.ltr`.
void main() {
  final base = pw.Font.courier();
  final bold = pw.Font.helveticaBold();

  pw.Text valueTextOf(pw.Widget row) {
    final padding = row as pw.Padding;
    final inner = padding.child;
    final widgetRow = inner is pw.Row ? inner : (inner as pw.Widget Function())() as pw.Row;
    return widgetRow.children.whereType<pw.Text>().last;
  }

  String textOf(pw.Text t) => (t.text as pw.TextSpan).text ?? '';

  test('a latin value gets an explicit LTR paragraph', () {
    final row = ReceiptPdf.labelValueRow('الهاتف', '03123456', font: base, boldFont: bold, ltr: true);
    final value = valueTextOf(row);
    expect(textOf(value), '03123456');
    expect(value.textDirection, pw.TextDirection.ltr);
    expect(value.textAlign, pw.TextAlign.left);
  });

  test('an arabic value keeps the inherited RTL direction', () {
    final row = ReceiptPdf.labelValueRow('المنطقة', 'الباروك', font: base, boldFont: bold);
    final value = valueTextOf(row);
    expect(value.textDirection, isNull, reason: 'arabic values must fall back to the page direction');
    expect(value.textAlign, isNull);
  });

  test('no isolate characters are emitted, which would become placeholder glyphs', () {
    for (final ltr in [true, false]) {
      final row = ReceiptPdf.labelValueRow('الهاتف', '71/328022 / 03/719130', font: base, boldFont: bold, ltr: ltr);
      final text = textOf(valueTextOf(row));
      expect(text, isNot(contains('\u2066')), reason: 'U+2066 is ignored by package:pdf bidi');
      expect(text, isNot(contains('\u2069')), reason: 'U+2069 is ignored by package:pdf bidi');
    }
  });

  test('build produces a document for both paid and unpaid receipts', () {
    for (final isPaid in [true, false]) {
      final doc = ReceiptPdf.build(
        baseFont: base,
        boldFont: bold,
        subscriberName: 'محمد الأحمد',
        meterNumber: 'ح/56',
        phone: '71/328022 / 03/719130',
        total: 1250.5,
        paid: 1250.5,
        remaining: 0,
        consumption: 20,
        oldReading: 100,
        newReading: 120,
        subscription: 50,
        kwhRate: 0.25,
        periodLabel: 'أيلول 2026',
        invoiceNumber: '17',
        isPaid: isPaid,
      );
      expect(doc, isA<pw.Document>());
    }
  });
}
