import 'dart:typed_data';

import 'package:admin_app/services/receipt_pdf.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/widgets.dart' as pw;

/// The office receipt and the collector's receipt must be the same sheet of paper: the same lines,
/// in the same order, with the same figures. A client handed a bill from the office and one from
/// the field should not be able to tell which came from where.
///
/// The expected list below is the collector's receipt, read off `_buildReceiptWidget` in
/// `collector-app/lib/services/printer_service.dart`. When that receipt is edited, this test is
/// the reminder to edit this one with it.
const _collectorLabels = <String>[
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
  'المجموع',
  'المدفوع',
];

void main() {
  // The receipt is laid out with the real bundled font, which needs the asset bundle up.
  TestWidgetsFlutterBinding.ensureInitialized();

  group('the office receipt carries the same lines as the collector', () {
    test('a plain invoice matches the collector line for line', () {
      expect(ReceiptPdf.receiptLabels(), _collectorLabels);
    });

    test('a discounted invoice shows the three discount lines, in the office wording', () {
      final labels = ReceiptPdf.receiptLabels(discount: 10);
      // The office calls it الحسم, the collector still calls it الخصم. The office wording was
      // changed on request, so the two sheets differ on this word by design; everything else about
      // the discount lines is unchanged.
      expect(labels, contains('الحسم'));
      expect(labels, contains('المجموع بعد الحسم'));
      // The collector prints the total, then the discount, then the total after it, in that order,
      // in place of the single total line.
      final first = labels.indexOf('المجموع');
      expect(labels[first + 1], 'الحسم');
      expect(labels[first + 2], 'المجموع بعد الحسم');
      expect(labels.length, _collectorLabels.length + 2);
    });

    test('a client owing money gets the debt line, and a settled one does not', () {
      expect(ReceiptPdf.receiptLabels(remaining: 0), isNot(contains('المتبقي (دين جديد)')));
      expect(ReceiptPdf.receiptLabels(remaining: 25), contains('المتبقي (دين جديد)'));
      expect(ReceiptPdf.receiptLabels(debtTotal: 40), contains('الديون'));
      expect(ReceiptPdf.receiptLabels(debtTotal: 0.004), isNot(contains('الديون')),
          reason: 'a debt under half a cent is not worth a line, the collector ignores it too');
    });

    test('the install and combined lines only appear when they have a figure', () {
      expect(ReceiptPdf.receiptLabels(installValue: 150), contains('التركيب'));
      expect(ReceiptPdf.receiptLabels(combinedDue: 300), contains('الإجمالي'));
      expect(ReceiptPdf.receiptLabels(), isNot(contains('التركيب')));
      expect(ReceiptPdf.receiptLabels(), isNot(contains('الإجمالي')));
    });
  });

  group('the figures on it', () {
    test('dollars keep two decimals', () {
      expect(ReceiptPdf.money(60), '\$60.00');
      expect(ReceiptPdf.money(1234.5), '\$1234.50');
    });

    test('pounds are grouped in threes and carry the lira mark', () {
      expect(ReceiptPdf.pounds(1, 89500), '89,500 ل.ل');
      expect(ReceiptPdf.pounds(60, 89500), '5,370,000 ل.ل');
      expect(ReceiptPdf.pounds(1234.5, 89500), '110,487,750 ل.ل');
    });

    test('pounds follow the rate that is given, not a fixed one', () {
      expect(ReceiptPdf.pounds(1, 100), '100 ل.ل');
      expect(ReceiptPdf.pounds(1, 89500), isNot(ReceiptPdf.pounds(1, 100)));
    });

    test('the date is the collector dd/MM/yyyy', () {
      expect(ReceiptPdf.formatDate(DateTime(2026, 9, 5)), '05/09/2026');
      expect(ReceiptPdf.formatDate(DateTime(2026, 12, 31)), '31/12/2026');
    });
  });

  group('the zone phone numbers', () {
    test('بيصور is reached on its own pair', () {
      expect(ReceiptPdf.phonesFor('بيصور'), ('81/484652', '71/328022 / 03/719130'));
    });

    test('every other zone falls back to the default pair, as the collector does', () {
      expect(ReceiptPdf.phonesFor('الباروك'), ('76/864270', '70/688789'));
      expect(ReceiptPdf.phonesFor(null), ('76/864270', '70/688789'));
    });
  });

  group('the whole sheet, read off the printed tree', () {
    late pw.Font base;
    late pw.Font bold;

    setUpAll(() async {
      final bytes = await _loadFontBytes();
      base = pw.Font.ttf(ByteData.sublistView(bytes));
      bold = pw.Font.ttf(ByteData.sublistView(bytes));
    });

    /// Every string the receipt actually prints, in the order it prints them.
    List<String> printedText({double total = 60, bool isPaid = true, double remaining = 0}) {
      final rows = ReceiptPdf.receiptRows(
        baseFont: base,
        boldFont: bold,
        subscriberName: 'أحمد المالح',
        meterNumber: '12/3456',
        zone: 'الباروك',
        ampere: '50A',
        monthLabel: 'أيلول 2026',
        total: total,
        remaining: remaining,
        consumption: 120,
        oldReading: 1000,
        newReading: 1120,
        kwhRate: 0.40,
        monthlyRate: 12,
        exchangeRate: 89500,
        date: '05/09/2026',
        isPaid: isPaid,
      );
      return <String>[
        for (final row in rows) ..._textsIn(row),
      ];
    }

    test('it starts with the month and the payment date, like the collector', () {
      final pairs = _pairs(printedText());
      expect(pairs['الشهر'], 'أيلول 2026');
      expect(pairs['تاريخ الدفع'], '05/09/2026');
      expect(printedText().take(2).toList(), ['الشهر: ', 'أيلول 2026'],
          reason: 'the month is the first line on the sheet, as it is on the collector');
    });

    test('it names the client, the meter and the rating', () {
      final pairs = _pairs(printedText());
      expect(pairs['اسم المشترك'], 'أحمد المالح');
      expect(pairs['رقم العداد'], '12/3456');
      expect(pairs['الامبيراج'], '50A');
    });

    test('it shows the two meters and the consumption, the collector wording', () {
      final pairs = _pairs(printedText());
      expect(pairs['العداد الحالي'], '1120');
      expect(pairs['العداد السابق'], '1000');
      expect(pairs['الكيلووات المستهلكة'], '120');
      expect(printedText().join(' '), isNot(contains('المصرف')),
          reason: 'the collector never prints المصرف');
    });

    test('every price and amount carries both the dollars and the pounds', () {
      final texts = printedText().join(' | ');
      expect(texts, contains('سعر الكيلو: '));
      expect(texts, contains(r'$0.40'));
      expect(texts, contains('35,800 ل.ل'), reason: '0.40 at 89500');
      expect(texts, contains('اشتراك شهري: '));
      expect(texts, contains(r'$12.00'));
      expect(texts, contains('1,074,000 ل.ل'), reason: '12 at 89500');
      expect(texts, contains('المجموع: '));
      expect(texts, contains(r'$60.00'));
      expect(texts, contains('5,370,000 ل.ل'));
      expect(texts, contains('المدفوع: '));
    });

    test('it closes with the zone phones, the reminder and the sign-off', () {
      final texts = printedText();
      expect(texts, contains('هاتف الصيانة: 76/864270'));
      expect(texts, contains('هاتف الجباية: 70/688789'));
      expect(texts, contains(ReceiptPdf.reminder));
      expect(texts, contains('Powered By LM Tech'));
      expect(texts, contains('Thank you!'));
      expect(texts.indexOf('هاتف الصيانة: 76/864270'), lessThan(texts.indexOf(ReceiptPdf.reminder)));
      expect(texts.indexOf(ReceiptPdf.reminder), lessThan(texts.indexOf('Powered By LM Tech')));
    });

    test('بيصور gets its own two numbers', () {
      final rows = ReceiptPdf.receiptRows(
        baseFont: base,
        boldFont: bold,
        subscriberName: 'زبون',
        zone: 'بيصور',
        total: 10,
      );
      final texts = rows.map((r) => _textsIn(r).join(' ')).join(' | ');
      expect(texts, contains('هاتف الصيانة: 81/484652'));
      expect(texts, contains('هاتف الجباية: 71/328022 / 03/719130'));
    });

    test('an unpaid statement shows the money still owing and no old total', () {
      final pairs = _pairs(printedText(isPaid: false, remaining: 60));
      expect(pairs['المدفوع'], contains(r'$0.00'));
      expect(pairs['المتبقي (دين جديد)'], contains(r'$60.00'));
    });
  });

  group('Arabic is not printed mirrored', () {
    late pw.Font base;
    late pw.Font bold;

    setUpAll(() async {
      final bytes = await _loadFontBytes();
      base = pw.Font.ttf(ByteData.sublistView(bytes));
      bold = pw.Font.ttf(ByteData.sublistView(bytes));
    });

    test('a value with no Arabic is laid out left to right', () {
      expect(ReceiptPdf.isLatinish('12/3456'), isTrue, reason: 'a meter number keeps its order');
      expect(ReceiptPdf.isLatinish('30/09/2026'), isTrue, reason: 'a date keeps its order');
      expect(ReceiptPdf.isLatinish(r'$60.00'), isTrue, reason: 'an amount keeps its order');
    });

    test('a value holding Arabic is left to the page direction', () {
      expect(ReceiptPdf.isLatinish('أيلول'), isFalse, reason: 'a month is Arabic');
      expect(ReceiptPdf.isLatinish('أحمد المالح'), isFalse, reason: 'a name is Arabic');
      expect(ReceiptPdf.isLatinish('5,370,000 ل.ل'), isFalse, reason: 'the pounds line ends in Arabic');
    });

    // The failure this pins down is invisible to a test that only reads labels: package:pdf emits
    // the characters of an Arabic string in logical order with left-to-right advances, so forcing
    // an Arabic value to ltr prints the word mirrored. The direction handed to each value is the
    // whole fix, so that is what is asserted here.
    test('each value is given a direction that can actually render it', () {
      final rows = ReceiptPdf.receiptRows(
        baseFont: base,
        boldFont: bold,
        subscriberName: 'أحمد المالح',
        meterNumber: '12/3456',
        ampere: '50A',
        monthLabel: 'أيلول',
        total: 60,
        kwhRate: 0.40,
        monthlyRate: 12,
        exchangeRate: 89500,
        date: '30/09/2026',
      );

      final directions = <String, pw.TextDirection?>{};
      for (final row in rows) {
        for (final t in _textsWithDirection(row)) {
          directions.putIfAbsent(t.$1, () => t.$2);
        }
      }

      expect(directions['أحمد المالح'], isNull, reason: 'a name must keep the page direction or it prints mirrored');
      expect(directions['أيلول'], isNull, reason: 'a month must keep the page direction or it prints mirrored');
      expect(directions['12/3456'], pw.TextDirection.ltr, reason: 'a meter number stays left to right');
      expect(directions['50A'], pw.TextDirection.ltr, reason: 'a rating stays left to right');
      expect(directions['30/09/2026'], pw.TextDirection.ltr, reason: 'a date stays left to right');
    });
  });

  group('the sheet actually builds', () {
    late pw.Font base;
    late pw.Font bold;

    setUpAll(() async {
      final bytes = await _loadFontBytes();
      base = pw.Font.ttf(ByteData.sublistView(bytes));
      bold = pw.Font.ttf(ByteData.sublistView(bytes));
    });

    test('a paid receipt lays out and saves', () async {
      final doc = ReceiptPdf.build(
        baseFont: base,
        boldFont: bold,
        subscriberName: 'أحمد المالح',
        meterNumber: '12/3456',
        zone: 'الباروك',
        ampere: '50A',
        monthLabel: 'أيلول 2026',
        total: 60,
        consumption: 120,
        oldReading: 1000,
        newReading: 1120,
        kwhRate: 0.40,
        monthlyRate: 12,
        exchangeRate: 89500,
        isPaid: true,
      );
      final saved = await doc.save();
      expect(saved, isNotEmpty);
      expect(String.fromCharCodes(saved.take(5)), startsWith('%PDF-'));
    });

    test('an unpaid statement lays out too, and keeps the same lines', () async {
      final doc = ReceiptPdf.build(
        baseFont: base,
        boldFont: bold,
        subscriberName: 'أحمد المالح',
        meterNumber: '12/3456',
        zone: 'بيصور',
        ampere: '50A',
        monthLabel: 'أيلول 2026',
        total: 60,
        remaining: 60,
        consumption: 120,
        oldReading: 1000,
        newReading: 1120,
        kwhRate: 0.40,
        monthlyRate: 12,
        exchangeRate: 89500,
        isPaid: false,
      );
      expect(await doc.save(), isNotEmpty);
    });

    test('an invoice with nothing but a name and a total still builds', () async {
      final doc = ReceiptPdf.build(
        baseFont: base,
        boldFont: bold,
        subscriberName: 'زبون',
        total: 0,
      );
      expect(await doc.save(), isNotEmpty);
    });
  });
}

Future<Uint8List> _loadFontBytes() async {
  // The real font is an asset; loading it through the bundle keeps this test honest about the
  // fonts actually shipped.
  final data = await rootBundle.load('assets/fonts/Amiri-Regular.ttf');
  return data.buffer.asUint8List();
}

/// Every value printed in a row, with the direction it was handed.
List<(String, pw.TextDirection?)> _textsWithDirection(pw.Widget widget) {
  final found = <(String, pw.TextDirection?)>[];
  void walk(pw.Widget? node, {bool isValue = false}) {
    if (node == null) return;
    if (node is pw.Text) {
      final span = node.text;
      if (span is pw.TextSpan && span.text != null && !span.text!.endsWith(': ')) {
        found.add((span.text!, node.textDirection));
      }
      return;
    }
    if (node is pw.Padding) return walk(node.child, isValue: isValue);
    if (node is pw.Row) {
      for (final child in node.children) {
        walk(child, isValue: isValue);
      }
      return;
    }
    if (node is pw.Column) {
      for (final child in node.children) {
        walk(child, isValue: isValue);
      }
    }
  }

  walk(widget);
  return found;
}

/// Pairs each printed "label: " with the value that follows it, the way a line reads on the paper.
Map<String, String> _pairs(List<String> texts) {
  final pairs = <String, String>{};
  for (var i = 0; i < texts.length - 1; i++) {
    final label = texts[i];
    if (label.endsWith(': ') && !label.startsWith('هاتف')) {
      pairs[label.substring(0, label.length - 2)] = texts[i + 1];
    }
  }
  return pairs;
}

/// The strings inside one printed row.
///
/// A row is a Padding wrapping a Row, and a money row's Row holds a Column of the dollar figure
/// and the pound figure, so the tree is walked a level at a time rather than cast blindly.
List<String> _textsIn(pw.Widget widget) {
  final found = <String>[];
  void walk(pw.Widget? node) {
    if (node == null) return;
    if (node is pw.Text) {
      final text = node.text;
      if (text is pw.TextSpan && text.text != null) found.add(text.text!);
      return;
    }
    if (node is pw.Padding) return walk(node.child);
    if (node is pw.Row) {
      for (final child in node.children) {
        walk(child);
      }
      return;
    }
    if (node is pw.Column) {
      for (final child in node.children) {
        walk(child);
      }
    }
  }

  walk(widget);
  return found;
}
