import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rcz_kanyama/features/treasury/domain/treasury_models.dart';
import 'package:rcz_kanyama/features/treasury/presentation/treasury_receipt_page.dart';
import 'package:rcz_kanyama/theme/app_theme.dart';

import 'pdf_test_helpers.dart';

final _receipt = TreasuryReceipt(
  receiptNumber: 'RCZ-2026-000123',
  memberName: 'Grace Phiri',
  section: 'B2',
  category: 'tithe',
  amount: 1250.5,
  currency: 'ZMW',
  contributionDate: DateTime(2026, 2, 8),
  receivedAt: '2026-02-08T10:15:00Z',
  paymentMethod: 'bank_transfer',
  verifiedAt: '2026-02-08T10:20:00Z',
);

Widget _app({required bool dark}) => MaterialApp(
  theme: dark ? AppTheme.dark() : AppTheme.light(),
  home: TreasuryReceiptPage(receipt: _receipt),
);

void main() {
  testWidgets('receipt is a branded document in both themes', (tester) async {
    for (final dark in [false, true]) {
      await tester.pumpWidget(_app(dark: dark));
      await tester.pumpAndSettle();

      expect(find.text('Reformed Church in Zambia'), findsOneWidget);
      expect(find.text('Kanyama Congregation'), findsOneWidget);
      expect(find.text('RCZ Kanyama'), findsNothing);
      expect(find.text('OFFICIAL CONTRIBUTION RECEIPT'), findsOneWidget);
      expect(find.text('RCZ-2026-000123'), findsWidgets);
      expect(find.text('Grace Phiri'), findsOneWidget);
      expect(find.text('VERIFIED'), findsOneWidget);
      expect(find.text('K 1,250.50'), findsOneWidget);
      expect(find.text('ZMW'), findsNothing);
      expect(find.text('1,250.50'), findsNothing);
      expect(find.text('Tithe'), findsWidgets);
      expect(find.text('Bank transfer'), findsWidgets);
      expect(find.text('Verified contribution'), findsOneWidget);
      expect(find.text('Share PDF'), findsOneWidget);
      expect(find.text('Print / save PDF'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('receipt remains overflow-free on a small phone', (tester) async {
    tester.view.physicalSize = const Size(320, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_app(dark: false));
    await tester.pumpAndSettle();

    expect(find.text('Share PDF'), findsOneWidget);
    expect(find.text('Print / save PDF'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('receipt PDF builder produces a branded A4 PDF', () async {
    TestWidgetsFlutterBinding.ensureInitialized();

    final bytes = await buildTreasuryReceiptPdf(_receipt);
    final pdf = latin1.decode(bytes, allowInvalid: true);

    expect(bytes.length, greaterThan(4000));
    expect(pdf.startsWith('%PDF-'), isTrue);
    expect(pdf.trimRight(), endsWith('%%EOF'));
    expect(
      RegExp(r'/MediaBox\[0 0 595\.\d+ 841\.\d+\]').hasMatch(pdf),
      isTrue,
      reason: 'receipt keeps A4 portrait page sizing',
    );
    // Both real logo assets are embedded with alpha masks.
    expect(pdf, contains('/Width 256'));
    expect(pdf, contains('/Width 447'));
    expect('/SMask'.allMatches(pdf).length, greaterThanOrEqualTo(2));

    final content = pdfContentStream(bytes);

    // The white masthead logo must sit on a dark contrasting badge, never on
    // the solid white box produced when PDF alpha colours are ignored.
    final logoDraw = RegExp(r'/[A-Za-z0-9]+ Do').firstMatch(content);
    expect(logoDraw, isNotNull);
    final logoBackground = pdfFillColorsBefore(content, logoDraw!.start).last;
    expect(
      logoBackground.contrastRatio(const PdfRgb(1, 1, 1)),
      greaterThanOrEqualTo(4.5),
      reason: 'white logo must contrast with its masthead background',
    );

    // VERIFIED text and badge fill must remain readable in print.
    final verifiedIndex = content.indexOf('(VERIFIED)');
    expect(verifiedIndex, greaterThan(0));
    final verifiedColors = pdfFillColorsBefore(content, verifiedIndex);
    final verifiedBackground = verifiedColors[verifiedColors.length - 2];
    final verifiedText = verifiedColors.last;
    expect(
      verifiedBackground.contrastRatio(verifiedText),
      greaterThanOrEqualTo(4.5),
      reason: 'VERIFIED needs legible foreground/background contrast',
    );
  });

  test('receipt presentation uses the official header and Kwacha display', () {
    final source = File(
      'lib/features/treasury/presentation/treasury_receipt_page.dart',
    ).readAsStringSync();

    expect(source.contains("'Reformed Church in Zambia'"), isTrue);
    expect(source.contains("'Kanyama Congregation'"), isTrue);
    expect(source.contains("'Reformed Church in Zambia'"), isTrue);
    expect(source.contains("'K \${_money(receipt.amount)}'"), isTrue);
    expect(source.contains('ZMW'), isFalse);
    // Real church logo variants are used for the navy header and white footer.
    expect(source.contains("rootBundle.load('assets/logo_white.png')"), isTrue);
    expect(source.contains("rootBundle.load('assets/logo_color.png')"), isTrue);
    expect(source.contains('logo_white.png'), isTrue);
    expect(source.contains('logo_color.png'), isTrue);
    // Transparent PDF colours must be pre-composited; the pdf package renders
    // non-opaque PdfColor values as solid colour instead of blending them.
    expect(source.contains('_pdfOpaqueBlend('), isTrue);
    expect(source.contains('PdfColor.fromInt(0x1FFFFFFF)'), isFalse);
    expect(source.contains('PdfColor.fromInt(0x2EFFFFFF)'), isFalse);
    expect(source.contains('PdfColor.fromInt(0x99FFFFFF)'), isFalse);
    // PDF logo and footer logo are contained rather than stretched.
    expect(source.contains('fit: pw.BoxFit.contain'), isTrue);
    expect(source.contains('pw.BoxFit.contain'), isTrue);
    // Share and print both build the same PDF document.
    expect(source.contains('Printing.sharePdf'), isTrue);
    expect(source.contains('Printing.layoutPdf'), isTrue);
    expect(source.contains('format: PdfPageFormat.a4'), isTrue);
    expect(source.contains('pageFormat: PdfPageFormat.a4'), isTrue);
    expect(
      source.contains('Future<Uint8List> buildTreasuryReceiptPdf'),
      isTrue,
    );
    expect(source.contains('_buildPdf()'), isTrue);
  });

  test('Treasury presentation screens avoid raw ZMW labels', () {
    for (final name in [
      'treasury_dashboard_page.dart',
      'treasury_member_page.dart',
      'treasury_member_profile_page.dart',
      'treasury_receipt_page.dart',
    ]) {
      final source = File('lib/features/treasury/presentation/$name')
          .readAsStringSync();
      expect(source.contains('ZMW'), isFalse, reason: name);
    }
  });
}
