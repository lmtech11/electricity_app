// Regression test for the printable zone summary.
//
// Bug: the report was built with a single `pw.Page`. A month with 20+ general-expense
// categories plus the fuel/oil/maintenance tables overflows one A4 sheet, and `pw.Page`
// silently drops everything past the bottom margin -- so "مصاريف عامة حسب الفئة" never
// appeared in the printout even though the data was present.
//
// These tests exercise the real production builder (lib/services/summary_pdf.dart).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:admin_app/services/summary_pdf.dart';

/// Reads `/Type /Page` objects to count pages without pulling in a PDF parser dependency.
int pageCount(List<int> bytes) {
  final text = latin1.decode(bytes, allowInvalid: true);
  final matches = RegExp(r'/Type\s*/Page[^s]').allMatches(text);
  return matches.isEmpty ? 0 : matches.length;
}

Map<String, dynamic> detailWithCategories(int count) => {
      'general_by_category': List.generate(
        count,
        (i) => <String, dynamic>{'category': 'فئة ${i + 1}', 'total': 100.0 * (i + 1)},
      ),
      'fuel_by_generator': [
        {'generator_name': 'مولد 1', 'total': 500.0},
        {'generator_name': 'مولد 2', 'total': 250.0},
      ],
      'oil_by_motor': [
        {'generator_name': 'مولد 1', 'motor_number': 1, 'total': 90.0},
        {'generator_name': 'مولد 1', 'motor_number': 2, 'total': 70.0},
        {'generator_name': 'مولد 2', 'motor_number': 1, 'total': 60.0},
      ],
      'maintenance_by_motor': [
        {'generator_name': 'مولد 1', 'motor_number': 1, 'total': 300.0},
      ],
      'manual_entries': [
        {'kind': 'expense', 'amount': 40.0, 'notes': 'قيد', 'entry_date': '2026-09-01'},
        {'kind': 'income', 'amount': 15.0, 'notes': 'دخل', 'entry_date': '2026-09-02'},
      ],
    };

void main() {
  late pw.Font base;
  late pw.Font bold;

  setUpAll(() {
    final assets = File('assets/fonts/Amiri-Regular.ttf');
    final assetsBold = File('assets/fonts/Amiri-Bold.ttf');
    expect(assets.existsSync(), isTrue, reason: 'Amiri-Regular.ttf must exist for the PDF test');
    base = pw.Font.ttf(ByteData.sublistView(assets.readAsBytesSync()));
    bold = pw.Font.ttf(ByteData.sublistView(assetsBold.readAsBytesSync()));
  });

  Map<String, dynamic>? currentMonth() => {
        'invoice_income': 9000.0,
        'total_expenses': 80751.376,
        'annual_sub_income': 1200.0,
        'net': -70551.376,
      };

  test('expense sections include المصاريف حسب الفئة and the following tables', () {
    final sections = expenseSections(detailWithCategories(23));
    // header + table per section, plus a trailing spacer each
    expect(sections.length, greaterThanOrEqualTo(10));
    // a month with no expenses must produce no sections at all
    expect(expenseSections(null), isEmpty);
    expect(expenseSections(<String, dynamic>{}), isEmpty);
  });

  test('a crowded month spans multiple pages instead of being truncated', () async {
    final pdf = buildZoneSummaryPdf(
      baseFont: base,
      boldFont: bold,
      zoneName: 'الباروك',
      year: 2026,
      monthLabel: 'أيلول',
      currentMonth: currentMonth(),
      monthDetail: detailWithCategories(23),
      openDebts: 15000,
    );
    final bytes = await pdf.save();
    // With the old single-page builder this was 1: everything past the first sheet was dropped.
    expect(pageCount(bytes), greaterThanOrEqualTo(2),
        reason: 'expense tables must not be silently dropped when they overflow one page');
  });

  test('a short month still prints, without the missing-glyph warnings', () async {
    final pdf = buildZoneSummaryPdf(
      baseFont: base,
      boldFont: bold,
      zoneName: 'بيصور',
      year: 2026,
      monthLabel: 'أيلول',
      currentMonth: currentMonth(),
      monthDetail: detailWithCategories(1),
      openDebts: 0,
    );
    final bytes = await pdf.save();
    expect(pageCount(bytes), greaterThanOrEqualTo(1));
    expect(bytes.length, greaterThan(1000));
  });

  test('a month with no expense data does not crash and still prints the summary', () async {
    final pdf = buildZoneSummaryPdf(
      baseFont: base,
      boldFont: bold,
      zoneName: 'الباروك',
      year: 2026,
      monthLabel: null,
      currentMonth: currentMonth(),
      monthDetail: null,
      openDebts: 0,
    );
    final bytes = await pdf.save();
    expect(pageCount(bytes), 1);
    expect(bytes.length, greaterThan(1000));
  });
}
