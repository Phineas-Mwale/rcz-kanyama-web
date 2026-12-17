import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/features/treasury/domain/tithe_card.dart';
import 'package:rcz_kanyama/features/treasury/domain/treasury_models.dart';
import 'package:rcz_kanyama/features/treasury/presentation/tithing_card_page.dart';
import 'package:rcz_kanyama/theme/app_theme.dart';

import 'pdf_test_helpers.dart';

TreasuryContribution _tithe({
  required String id,
  required double amount,
  required DateTime date,
  String category = 'tithe',
  int? titheYear,
  int? titheMonth,
  String member = 'member-device-1',
}) => TreasuryContribution(
  id: id,
  memberDeviceId: member,
  category: category,
  amount: amount,
  contributionDate: date,
  paymentMethod: 'cash',
  receiptNumber: 'RCZ-$id',
  verifiedAt: '2026-01-01T00:00:00Z',
  titheYear: titheYear,
  titheMonth: titheMonth,
);

final _rows = <TreasuryContribution>[
  // Explicit tithe period wins over the ledger date.
  _tithe(
    id: '1',
    amount: 100,
    date: DateTime(2025, 12, 30),
    titheYear: 2026,
    titheMonth: 1,
  ),
  // Same month again: multiple tithes are summed.
  _tithe(id: '2', amount: 50.5, date: DateTime(2026, 1, 20)),
  // Explicit February even though the contribution date is in March.
  _tithe(
    id: '3',
    amount: 75.25,
    date: DateTime(2026, 3, 2),
    titheYear: 2026,
    titheMonth: 2,
  ),
  // Other categories never appear on the tithing card.
  _tithe(
    id: '4',
    amount: 200,
    date: DateTime(2026, 3, 3),
    category: 'offering',
  ),
  _tithe(
    id: '5',
    amount: 99,
    date: DateTime(2026, 3, 4),
    category: 'thanksgiving',
  ),
  // A previous year's tithe is excluded from the 2026 card.
  _tithe(
    id: '6',
    amount: 40,
    date: DateTime(2026, 4, 1),
    titheYear: 2025,
    titheMonth: 5,
  ),
  // Only one explicit field falls back to the contribution date.
  _tithe(id: '7', amount: 10, date: DateTime(2026, 12, 31), titheYear: 2026),
  // A different member's rows are not this card's concern once filtered, but
  // the model itself aggregates every row it is given.
];

void main() {
  test(
    'tithe card aggregates monthly tithes and excludes other categories',
    () {
      final card = TitheCardYear.fromContributions(_rows, year: 2026);

      expect(card.year, 2026);
      expect(card.months, hasLength(12));
      expect(
        card.months.map((month) => month.monthName).toList(),
        titheCardMonthNames,
      );
      expect(titheCardMonthNames, [
        'January',
        'February',
        'March',
        'April',
        'May',
        'June',
        'July',
        'August',
        'September',
        'October',
        'November',
        'December',
      ]);

      final january = card.month(1);
      expect(january.total, closeTo(150.5, 0.0001));
      expect(january.contributionCount, 2);
      expect(january.hasTithe, isTrue);

      final february = card.month(2);
      expect(february.total, closeTo(75.25, 0.0001));
      expect(february.contributionCount, 1);
      expect(february.hasTithe, isTrue);

      // March held only offering, thanksgiving and a previous-year tithe.
      final march = card.month(3);
      expect(march.total, 0);
      expect(march.contributionCount, 0);
      expect(march.hasTithe, isFalse);

      final december = card.month(12);
      expect(december.total, 10);
      expect(december.hasTithe, isTrue);

      for (final month in [4, 5, 6, 7, 8, 9, 10, 11]) {
        expect(card.month(month).total, 0, reason: 'month $month');
        expect(card.month(month).hasTithe, isFalse);
      }

      expect(card.annualTotal, closeTo(235.75, 0.0001));
      expect(card.contributionCount, 4);
    },
  );

  test('tithe card uses tithe_year and tithe_month only when valid', () {
    final partial = _tithe(
      id: '8',
      amount: 20,
      date: DateTime(2026, 6, 15),
      titheMonth: 9,
    );
    final invalid = _tithe(
      id: '9',
      amount: 30,
      date: DateTime(2026, 7, 15),
      titheYear: 2026,
      titheMonth: 13,
    );
    final explicit = _tithe(
      id: '10',
      amount: 40,
      date: DateTime(2020, 1, 1),
      titheYear: 2026,
      titheMonth: 8,
    );

    expect(TitheCardYear.periodFor(partial)!.month, 6);
    expect(TitheCardYear.periodFor(partial)!.year, 2026);
    expect(TitheCardYear.periodFor(invalid)!.month, 7);
    expect(TitheCardYear.periodFor(explicit)!.month, 8);
    expect(TitheCardYear.periodFor(explicit)!.year, 2026);

    final card = TitheCardYear.fromContributions([
      partial,
      invalid,
      explicit,
    ], year: 2026);
    expect(card.month(6).total, 20);
    expect(card.month(7).total, 30);
    expect(card.month(8).total, 40);
    expect(card.annualTotal, 90);
  });

  test('empty contributions still produce a blank twelve-month card', () {
    final card = TitheCardYear.fromContributions(const [], year: 2026);
    expect(card.months, hasLength(12));
    expect(card.months.every((month) => month.total == 0), isTrue);
    expect(card.months.every((month) => !month.hasTithe), isTrue);
    expect(card.annualTotal, 0);
    expect(card.contributionCount, 0);
  });

  test('year selection includes the current year and years with tithes', () {
    final years = TitheCardYear.yearsFrom(
      _rows,
      currentYear: 2026,
      extraYears: const [2022, 2026],
    );
    expect(years, [2026, 2025, 2022]);
    // Offerings and thanksgivings do not create tithe years.
    final offeringOnly = TitheCardYear.yearsFrom([
      _tithe(
        id: '11',
        amount: 50,
        date: DateTime(2019, 1, 1),
        category: 'offering',
      ),
    ], currentYear: 2026);
    expect(offeringOnly, [2026]);
  });

  test('tithe amounts are formatted in Zambian Kwacha', () {
    expect(formatTitheAmount(0), '0.00');
    expect(formatTitheAmount(1250.5), '1,250.50');
    expect(formatTitheAmount(1000000), '1,000,000.00');
    expect(formatTitheCurrency(1250.5), 'ZMW 1,250.50');
    expect(formatTitheCurrency(0), 'ZMW 0.00');
  });

  testWidgets('tithing card preview selects and switches years', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: TithingCardPage(
          memberName: 'Grace Phiri',
          section: 'B2',
          contributions: _rows,
          initialYear: 2025,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tithing Card'), findsWidgets);
    expect(find.text('Grace Phiri'), findsOneWidget);
    expect(find.text('B2'), findsOneWidget);
    // 2025 only has the explicit May tithe of 40.
    expect(find.text('ZMW 40.00'), findsWidgets);
    expect(find.text('1 tithe record in 2025'), findsOneWidget);

    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2026').last);
    await tester.pumpAndSettle();

    expect(find.text('ZMW 150.50'), findsOneWidget);
    expect(find.text('ZMW 75.25'), findsOneWidget);
    expect(find.text('ZMW 235.75'), findsOneWidget);
    expect(find.text('4 tithe records in 2026'), findsOneWidget);
    expect(find.text('Share PDF'), findsOneWidget);
    expect(find.text('Print / save PDF'), findsOneWidget);
    expect(
      find.textContaining("RCZ - Kanyama | Kuunika M'mdima"),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty year preview shows only zero months', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: TithingCardPage(
          memberName: 'Grace Phiri',
          section: 'B2',
          contributions: const [],
          initialYear: 2026,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('ZMW 0.00'), findsWidgets);
    expect(find.text('0 tithe records in 2026'), findsOneWidget);
    for (final month in titheCardMonthNames) {
      expect(find.text(month), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  test('tithing card PDF builder produces a branded A4 PDF', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final card = TitheCardYear.fromContributions(_rows, year: 2026);

    final bytes = await buildTithingCardPdf(
      memberName: 'Grace Phiri',
      section: 'B2',
      card: card,
    );
    final pdf = latin1.decode(bytes, allowInvalid: true);

    expect(bytes.length, greaterThan(4000));
    expect(pdf.startsWith('%PDF-'), isTrue);
    expect(pdf.trimRight(), endsWith('%%EOF'));
    expect(
      RegExp(r'/MediaBox\[0 0 595\.\d+ 841\.\d+\]').hasMatch(pdf),
      isTrue,
      reason: 'tithing card keeps A4 portrait page sizing',
    );
    // Both real logo assets are embedded with alpha masks.
    expect(pdf, contains('/Width 256'));
    expect(pdf, contains('/Width 447'));
    expect('/SMask'.allMatches(pdf).length, greaterThanOrEqualTo(2));

    final content = pdfContentStream(bytes);
    const white = PdfRgb(1, 1, 1);

    // The white logo and year must stay readable on dark masthead badges.
    final logoDraw = RegExp(r'/[A-Za-z0-9]+ Do').firstMatch(content);
    expect(logoDraw, isNotNull);
    final logoBackground = pdfFillColorsBefore(content, logoDraw!.start).last;
    expect(
      logoBackground.contrastRatio(white),
      greaterThanOrEqualTo(4.5),
      reason: 'white logo must contrast with its masthead background',
    );

    final yearIndex = content.indexOf('(2026)');
    expect(yearIndex, greaterThan(0));
    final yearColors = pdfFillColorsBefore(content, yearIndex);
    expect(yearColors.length, greaterThanOrEqualTo(3));
    final yearBackground = yearColors[yearColors.length - 3];
    final yearText = yearColors.last;
    expect(
      yearBackground.contrastRatio(yearText),
      greaterThanOrEqualTo(4.5),
      reason: 'year label needs legible foreground/background contrast',
    );

    // The vector tick starts at the top-down checkmark path but PDF y grows
    // upward, so the middle point must dip below the start and the final
    // stroke must rise to the upper right.
    final mark = RegExp(
      r'([0-9.]+)\s+([0-9.]+)\s+m\s+'
      r'([0-9.]+)\s+([0-9.]+)\s+l\s+'
      r'([0-9.]+)\s+([0-9.]+)\s+l',
    ).firstMatch(content);
    expect(mark, isNotNull, reason: 'tithing card draws a vector tick');
    final x1 = double.parse(mark!.group(1)!);
    final y1 = double.parse(mark.group(2)!);
    final x2 = double.parse(mark.group(3)!);
    final y2 = double.parse(mark.group(4)!);
    final x3 = double.parse(mark.group(5)!);
    final y3 = double.parse(mark.group(6)!);
    expect(x1, lessThan(x2));
    expect(x2, lessThan(x3));
    expect(
      y2,
      lessThan(y1),
      reason: 'the tick valley must go down in PDF coordinates',
    );
    expect(y3, greaterThan(y2));
    expect(y3, greaterThan(y1));
  });

  test('tithing card presentation meets the print and branding brief', () {
    final source = File(
      'lib/features/treasury/presentation/tithing_card_page.dart',
    ).readAsStringSync();

    // Real church logo assets, not placeholders.
    expect(source.contains("rootBundle.load('assets/logo_white.png')"), isTrue);
    expect(source.contains("rootBundle.load('assets/logo_color.png')"), isTrue);
    expect(source.contains("assets/logo_white.png"), isTrue);
    // Required title, member details, currency, footer and disclaimer.
    expect(source.contains("'Tithing Card'"), isTrue);
    expect(source.contains("'MEMBER'"), isTrue);
    expect(source.contains("'SECTION'"), isTrue);
    expect(source.contains("'ANNUAL TITHE TOTAL'"), isTrue);
    expect(source.contains("RCZ - Kanyama | Kuunika M'mdima"), isTrue);
    expect(source.contains('Not an official Treasury certificate'), isTrue);
    // Navy #182A5C and gold design tokens.
    expect(source.contains('PdfColor.fromInt(0xFF182A5C)'), isTrue);
    expect(source.contains('PdfColor.fromInt(0xFFC19A3F)'), isTrue);
    // Vector ticks/dashes rather than emoji or Unicode tick glyphs, with the
    // preview's top-down checkmark coordinates mapped onto PDF's bottom-up y.
    expect(source.contains('pw.CustomPaint('), isTrue);
    expect(source.contains('strokePath()'), isTrue);
    expect(source.contains('fromTop('), isTrue);
    // Transparent PDF colours must be pre-composited; the pdf package renders
    // non-opaque PdfColor values as solid colour instead of blending them.
    expect(source.contains('_pdfOpaqueBlend('), isTrue);
    expect(source.contains('PdfColor.fromInt(0x1FFFFFFF)'), isFalse);
    expect(source.contains('PdfColor.fromInt(0x40E7CB86)'), isFalse);
    expect(source.contains('PdfColor.fromInt(0x33FFFFFF)'), isFalse);
    expect(source.contains('PdfColor.fromInt(0xBFFFFFFF)'), isFalse);
    // A4 single page and share/print actions building the same document.
    expect(source.contains('pageFormat: PdfPageFormat.a4'), isTrue);
    expect(source.contains('format: PdfPageFormat.a4'), isTrue);
    expect(source.contains('document.addPage('), isTrue);
    expect(source.contains('Printing.sharePdf'), isTrue);
    expect(source.contains('Printing.layoutPdf'), isTrue);
    expect(source.contains('Future<Uint8List> buildTithingCardPdf'), isTrue);
    // Twelve months come from the domain model, never hard-coded rows.
    expect(
      source.contains(
        'for (var index = 0; index < card.months.length; index++)',
      ),
      isTrue,
    );
    expect(source.contains("formatTitheCurrency(month.total)"), isTrue);
    expect(source.contains('formatTitheCurrency(card.annualTotal)'), isTrue);
  });

  test('member Treasury page offers the tithing card export', () {
    final memberPage = File(
      'lib/features/treasury/presentation/treasury_member_page.dart',
    ).readAsStringSync();
    expect(memberPage.contains("'Export Tithing Card'"), isTrue);
    expect(memberPage.contains('TithingCardPage('), isTrue);
    expect(memberPage.contains("preferences.getString('member_name')"), isTrue);
    expect(
      memberPage.contains("preferences.getString('member_section')"),
      isTrue,
    );
  });
}
