import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../core/app_error.dart';
import '../../../theme/app_theme.dart';
import '../domain/treasury_models.dart';

/// A branded, verified contribution receipt for one Treasury ledger entry.
///
/// The screen renders the official receipt as a composed document rather than
/// a field list. PDF export uses the same composition so what the member sees
/// and what they share are the same document.
class TreasuryReceiptPage extends StatefulWidget {
  const TreasuryReceiptPage({required this.receipt, super.key});

  final TreasuryReceipt receipt;

  @override
  State<TreasuryReceiptPage> createState() => _TreasuryReceiptPageState();
}

class _TreasuryReceiptPageState extends State<TreasuryReceiptPage> {
  bool _busy = false;
  String _busyLabel = '';

  TreasuryReceipt get _receipt => widget.receipt;

  String get _filename {
    final safe = _receipt.receiptNumber.replaceAll(
      RegExp(r'[^A-Za-z0-9-]+'),
      '-',
    );
    return 'RCZ-Kanyama-Receipt-$safe.pdf';
  }

  Future<void> _run(String label, Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _busyLabel = label;
    });
    try {
      await action();
    } catch (error, stackTrace) {
      logAppError('Receipt action', error, stackTrace);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              friendlyErrorMessage(
                error,
                fallback:
                    'The receipt PDF could not be prepared. Please try again.',
              ),
            ),
          ),
        );
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = '';
        });
      }
    }
  }

  Future<void> _share() => _run('Preparing PDF…', () async {
    final bytes = await _buildPdf();
    await Printing.sharePdf(
      bytes: bytes,
      filename: _filename,
      subject: 'RCZ Kanyama contribution receipt ${_receipt.receiptNumber}',
    );
  });

  Future<void> _printOrSave() => _run('Preparing PDF…', () async {
    await Printing.layoutPdf(
      onLayout: (_) => _buildPdf(),
      name: _filename,
      format: PdfPageFormat.a4,
    );
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Contribution receipt'),
        actions: [
          IconButton(
            tooltip: 'Share receipt PDF',
            onPressed: _busy ? null : _share,
            icon: const Icon(Icons.ios_share_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 620),
                  child: _ReceiptDocument(receipt: _receipt),
                ),
              ),
            ),
          ),
          _ReceiptActions(
            busy: _busy,
            busyLabel: _busyLabel,
            onShare: _share,
            onPrintOrSave: _printOrSave,
            bottomInset: MediaQuery.paddingOf(context).bottom,
            background: theme.colorScheme.surface,
            borderColor: theme.colorScheme.outlineVariant,
          ),
        ],
      ),
    );
  }

  Future<Uint8List> _buildPdf() => buildTreasuryReceiptPdf(_receipt);
}

/// Builds the printable A4 PDF for a verified contribution receipt.
///
/// Kept as a top-level function so share and print/save use the exact same
/// document and the output can be verified without opening the share sheet.
Future<Uint8List> buildTreasuryReceiptPdf(TreasuryReceipt receipt) async {
  final whiteLogo = pw.MemoryImage(
    (await rootBundle.load('assets/logo_white.png')).buffer.asUint8List(),
  );
  final colourLogo = pw.MemoryImage(
    (await rootBundle.load('assets/logo_color.png')).buffer.asUint8List(),
  );

  const navy = PdfColor.fromInt(0xFF182759);
  const navyDeep = PdfColor.fromInt(0xFF0D1638);
  const navyMid = PdfColor.fromInt(0xFF243B82);
  const goldLight = PdfColor.fromInt(0xFFE7CB86);
  const ink = PdfColor.fromInt(0xFF101828);
  const muted = PdfColor.fromInt(0xFF5A6478);
  const line = PdfColor.fromInt(0xFFE2E6EF);
  const paper = PdfColors.white;

  // The pdf package does not apply PdfColor's alpha channel to vector fills,
  // strokes or text. Pre-composite the translucent masthead overlays against
  // the navy gradient so they keep their intended look in the exported PDF
  // (and never turn into solid white boxes behind white logos or labels).
  final headerBadgeFill = _pdfOpaqueBlend(PdfColors.white, .12, navyMid);
  final headerBadgeBorder = _pdfOpaqueBlend(PdfColors.white, .16, navyMid);
  final headerDivider = _pdfOpaqueBlend(PdfColors.white, .16, navy);
  final receiptNumberLabel = _pdfOpaqueBlend(PdfColors.white, .60, navy);
  final verifiedBadgeFill = _pdfOpaqueBlend(PdfColors.white, .12, navyDeep);

  final document = pw.Document();
  document.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.all(34),
      build: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          // Official masthead.
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.fromLTRB(24, 22, 24, 20),
            decoration: pw.BoxDecoration(
              gradient: const pw.LinearGradient(
                colors: [navyMid, navyDeep],
                begin: pw.Alignment.topLeft,
                end: pw.Alignment.bottomRight,
              ),
              borderRadius: pw.BorderRadius.circular(16),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Container(
                      width: 46,
                      height: 46,
                      padding: const pw.EdgeInsets.all(6),
                      alignment: pw.Alignment.center,
                      decoration: pw.BoxDecoration(
                        color: headerBadgeFill,
                        shape: pw.BoxShape.circle,
                        border: pw.Border.all(
                          color: headerBadgeBorder,
                          width: 0.8,
                        ),
                      ),
                      child: pw.Image(
                        whiteLogo,
                        width: 34,
                        height: 34,
                        fit: pw.BoxFit.contain,
                      ),
                    ),
                    pw.SizedBox(width: 15),
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'Reformed Church in Zambia',
                            style: pw.TextStyle(
                              color: paper,
                              fontSize: 19,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.SizedBox(height: 3),
                          pw.Text(
                            'Kanyama Congregation',
                            style: pw.TextStyle(
                              color: goldLight,
                              fontSize: 10,
                              fontStyle: pw.FontStyle.italic,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                pw.SizedBox(height: 18),
                pw.Container(height: 1, color: headerDivider),
                pw.SizedBox(height: 14),
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'OFFICIAL CONTRIBUTION RECEIPT',
                            style: pw.TextStyle(
                              color: goldLight,
                              fontSize: 8.5,
                              letterSpacing: 1.7,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.SizedBox(height: 6),
                          pw.Text(
                            'RECEIPT NO.',
                            style: pw.TextStyle(
                              color: receiptNumberLabel,
                              fontSize: 7.5,
                              letterSpacing: 1.1,
                            ),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            receipt.receiptNumber,
                            style: pw.TextStyle(
                              color: paper,
                              fontSize: 16,
                              fontWeight: pw.FontWeight.bold,
                              letterSpacing: .3,
                            ),
                          ),
                        ],
                      ),
                    ),
                    pw.SizedBox(width: 8),
                    pw.Container(
                      width: 66,
                      padding: const pw.EdgeInsets.symmetric(vertical: 6),
                      alignment: pw.Alignment.center,
                      decoration: pw.BoxDecoration(
                        color: verifiedBadgeFill,
                        borderRadius: pw.BorderRadius.circular(6),
                        border: pw.Border.all(color: goldLight, width: 0.9),
                      ),
                      child: pw.Text(
                        'VERIFIED',
                        style: pw.TextStyle(
                          color: goldLight,
                          fontSize: 7.5,
                          letterSpacing: 1,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 18),

          // Amount focal point.
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 22,
              vertical: 19,
            ),
            decoration: pw.BoxDecoration(
              color: const PdfColor.fromInt(0xFFF9F3E4),
              borderRadius: pw.BorderRadius.circular(16),
              border: pw.Border.all(color: const PdfColor.fromInt(0xFFE3CA94)),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Text(
                  'AMOUNT RECEIVED',
                  style: pw.TextStyle(
                    color: muted,
                    fontSize: 8,
                    letterSpacing: 1.6,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 7),
                pw.Text(
                  'K ${_money(receipt.amount)}',
                  style: pw.TextStyle(
                    color: navy,
                    fontSize: 32,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
                pw.SizedBox(height: 5),
                pw.Text(
                  '${treasuryCategories[receipt.category]} - '
                  '${treasuryPaymentMethods[receipt.paymentMethod]}',
                  style: const pw.TextStyle(color: muted, fontSize: 9.5),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 20),

          _pdfSectionLabel('CONTRIBUTOR'),
          pw.SizedBox(height: 8),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 12,
            ),
            decoration: pw.BoxDecoration(
              color: const PdfColor.fromInt(0xFFF5F7FB),
              borderRadius: pw.BorderRadius.circular(12),
              border: pw.Border.all(color: line),
            ),
            child: pw.Row(
              children: [
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        receipt.memberName.toUpperCase(),
                        style: pw.TextStyle(
                          color: ink,
                          fontSize: 12,
                          fontWeight: pw.FontWeight.bold,
                          letterSpacing: .3,
                        ),
                      ),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        'Member - Section ${receipt.section}',
                        style: const pw.TextStyle(color: muted, fontSize: 9),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 18),

          _pdfSectionLabel('CONTRIBUTION DETAILS'),
          pw.SizedBox(height: 8),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: _pdfDetail(
                  'Category',
                  treasuryCategories[receipt.category]!,
                ),
              ),
              pw.SizedBox(width: 10),
              pw.Expanded(
                child: _pdfDetail(
                  'Payment method',
                  treasuryPaymentMethods[receipt.paymentMethod]!,
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 10),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: _pdfDetail(
                  'Contribution date',
                  _date(receipt.contributionDate),
                ),
              ),
              pw.SizedBox(width: 10),
              pw.Expanded(
                child: _pdfDetail(
                  'Date received',
                  _dateTime(receipt.receivedAt),
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 18),

          _pdfSectionLabel('RECORDING & VERIFICATION'),
          pw.SizedBox(height: 8),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Expanded(
                child: _pdfDetail('Verified at', _dateTime(receipt.verifiedAt)),
              ),
              pw.SizedBox(width: 10),
              pw.Expanded(
                child: _pdfDetail('Reference', receipt.receiptNumber),
              ),
            ],
          ),
          pw.SizedBox(height: 12),
          pw.Container(
            width: double.infinity,
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 14,
              vertical: 11,
            ),
            decoration: pw.BoxDecoration(
              color: const PdfColor.fromInt(0xFFEEF4F1),
              borderRadius: pw.BorderRadius.circular(12),
              border: pw.Border.all(color: const PdfColor.fromInt(0xFFCADDD4)),
            ),
            child: pw.Text(
              'Recorded in the RCZ Kanyama Treasury ledger. This receipt '
              'reflects a finalised and verified contribution.',
              style: const pw.TextStyle(
                color: PdfColor.fromInt(0xFF3F6B5B),
                fontSize: 8.5,
              ),
            ),
          ),
          pw.Spacer(),

          // Branded footer.
          pw.Container(height: 1, color: line),
          pw.SizedBox(height: 12),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.SizedBox(
                width: 28,
                height: 28,
                child: pw.Image(colourLogo, fit: pw.BoxFit.contain),
              ),
              pw.SizedBox(width: 10),
              pw.Expanded(
                child: pw.Column(
                  crossAxisAlignment: pw.CrossAxisAlignment.start,
                  children: [
                    pw.Text(
                      'RCZ Kanyama Congregation',
                      style: pw.TextStyle(
                        color: navy,
                        fontSize: 9.5,
                        fontWeight: pw.FontWeight.bold,
                      ),
                    ),
                    pw.SizedBox(height: 2),
                    pw.Text(
                      'Thank you for your faithful giving and support of '
                      "God's work.",
                      style: const pw.TextStyle(color: muted, fontSize: 8),
                    ),
                  ],
                ),
              ),
              pw.Text(
                receipt.receiptNumber,
                style: pw.TextStyle(
                  color: muted,
                  fontSize: 7.5,
                  letterSpacing: .6,
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'This is a system-generated receipt. Please keep it for your '
            'records.',
            style: const pw.TextStyle(
              color: PdfColor.fromInt(0xFF8A93A6),
              fontSize: 7,
            ),
          ),
        ],
      ),
    ),
  );
  return Uint8List.fromList(await document.save());
}

/// Pre-composites a translucent colour over an opaque PDF background because
/// the `pdf` package ignores alpha when emitting vector fill/stroke colours.
PdfColor _pdfOpaqueBlend(
  PdfColor foreground,
  double opacity,
  PdfColor background,
) => PdfColor(
  foreground.red * opacity + background.red * (1 - opacity),
  foreground.green * opacity + background.green * (1 - opacity),
  foreground.blue * opacity + background.blue * (1 - opacity),
);

pw.Widget _pdfSectionLabel(String label) => pw.Text(
  label,
  style: pw.TextStyle(
    color: const PdfColor.fromInt(0xFF5A6478),
    fontSize: 7.5,
    letterSpacing: 1.4,
    fontWeight: pw.FontWeight.bold,
  ),
);

pw.Widget _pdfDetail(String label, String value) => pw.Container(
  width: double.infinity,
  padding: const pw.EdgeInsets.symmetric(horizontal: 12, vertical: 9),
  decoration: pw.BoxDecoration(
    color: const PdfColor.fromInt(0xFFF5F7FB),
    borderRadius: pw.BorderRadius.circular(12),
    border: pw.Border.all(color: const PdfColor.fromInt(0xFFE4E9F2)),
  ),
  child: pw.Column(
    crossAxisAlignment: pw.CrossAxisAlignment.start,
    children: [
      pw.Text(
        label.toUpperCase(),
        style: pw.TextStyle(
          color: const PdfColor.fromInt(0xFF7A8499),
          fontSize: 7,
          letterSpacing: .9,
          fontWeight: pw.FontWeight.bold,
        ),
      ),
      pw.SizedBox(height: 4),
      pw.Text(
        value,
        style: pw.TextStyle(
          color: const PdfColor.fromInt(0xFF101828),
          fontSize: 10,
          fontWeight: pw.FontWeight.bold,
        ),
      ),
    ],
  ),
);

class _ReceiptDocument extends StatelessWidget {
  const _ReceiptDocument({required this.receipt});

  final TreasuryReceipt receipt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final verifiedColour = isDark ? const Color(0xFF7FD1B0) : AppColors.sage;

    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(26),
        border: Border.all(color: scheme.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? .28 : .06),
            blurRadius: 28,
            offset: const Offset(0, 14),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _ReceiptHeader(receipt: receipt),
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _AmountPanel(receipt: receipt, isDark: isDark),
                const SizedBox(height: 22),
                const _SectionLabel('CONTRIBUTOR'),
                const SizedBox(height: 9),
                _ContributorPanel(receipt: receipt),
                const SizedBox(height: 22),
                const _SectionLabel('CONTRIBUTION DETAILS'),
                const SizedBox(height: 9),
                _DetailGrid(
                  items: [
                    _DetailItem(
                      icon: Icons.category_outlined,
                      label: 'Category',
                      value: treasuryCategories[receipt.category]!,
                    ),
                    _DetailItem(
                      icon: Icons.payments_outlined,
                      label: 'Payment method',
                      value: treasuryPaymentMethods[receipt.paymentMethod]!,
                    ),
                    _DetailItem(
                      icon: Icons.event_outlined,
                      label: 'Contribution date',
                      value: _date(receipt.contributionDate),
                    ),
                    _DetailItem(
                      icon: Icons.schedule_rounded,
                      label: 'Date received',
                      value: _dateTime(receipt.receivedAt),
                    ),
                  ],
                ),
                const SizedBox(height: 22),
                const _SectionLabel('RECORDING & VERIFICATION'),
                const SizedBox(height: 9),
                _DetailGrid(
                  items: [
                    _DetailItem(
                      icon: Icons.verified_outlined,
                      label: 'Verified at',
                      value: _dateTime(receipt.verifiedAt),
                    ),
                    _DetailItem(
                      icon: Icons.tag_rounded,
                      label: 'Reference',
                      value: receipt.receiptNumber,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: verifiedColour.withValues(alpha: isDark ? .12 : .09),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: verifiedColour.withValues(alpha: .28),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.verified_rounded,
                        size: 20,
                        color: verifiedColour,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Verified contribution',
                              style: theme.textTheme.labelLarge?.copyWith(
                                fontWeight: FontWeight.w800,
                                color: verifiedColour,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Recorded in the RCZ Kanyama Treasury ledger. '
                              'This receipt reflects a finalised and verified '
                              'contribution.',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: scheme.onSurfaceVariant,
                                height: 1.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          _ReceiptFooter(receipt: receipt, isDark: isDark),
        ],
      ),
    );
  }
}

class _ReceiptHeader extends StatelessWidget {
  const _ReceiptHeader({required this.receipt});

  final TreasuryReceipt receipt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [AppColors.navyMid, AppColors.navyDeep],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 46,
                height: 46,
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .12),
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: Colors.white.withValues(alpha: .16),
                  ),
                ),
                child: Image.asset(
                  'assets/logo_white.png',
                  height: 32,
                  width: 32,
                  fit: BoxFit.contain,
                  filterQuality: FilterQuality.high,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Reformed Church in Zambia',
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        letterSpacing: -.2,
                        height: 1.16,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      'Kanyama Congregation',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: AppColors.goldLight,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          Container(height: 1, color: Colors.white.withValues(alpha: .16)),
          const SizedBox(height: 14),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'OFFICIAL CONTRIBUTION RECEIPT',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: AppColors.goldLight,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.6,
                        fontSize: 9,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'RECEIPT NO.',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: Colors.white.withValues(alpha: .58),
                        letterSpacing: 1.1,
                        fontSize: 9,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      receipt.receiptNumber,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: Colors.white,
                        fontWeight: FontWeight.w900,
                        letterSpacing: .2,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: AppColors.goldLight.withValues(alpha: .5),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.verified_rounded,
                      size: 13,
                      color: AppColors.goldLight,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'VERIFIED',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: AppColors.goldLight,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1,
                        fontSize: 8.5,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AmountPanel extends StatelessWidget {
  const _AmountPanel({required this.receipt, required this.isDark});

  final TreasuryReceipt receipt;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            AppColors.gold.withValues(alpha: isDark ? .22 : .16),
            AppColors.gold.withValues(alpha: isDark ? .06 : .04),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: AppColors.gold.withValues(alpha: isDark ? .38 : .32),
        ),
      ),
      child: Column(
        children: [
          Text(
            'AMOUNT RECEIVED',
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.6,
            ),
          ),
          const SizedBox(height: 7),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              'K ${_money(receipt.amount)}',
              style: theme.textTheme.displaySmall?.copyWith(
                fontWeight: FontWeight.w900,
                letterSpacing: -1,
                color: isDark ? Colors.white : AppColors.navy,
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '${treasuryCategories[receipt.category]} · '
            '${treasuryPaymentMethods[receipt.paymentMethod]}',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.label);

  final String label;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Flexible(
          child: Text(
            label,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.2,
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Container(
            height: 1,
            color: theme.colorScheme.outlineVariant.withValues(alpha: .7),
          ),
        ),
      ],
    );
  }
}

class _ContributorPanel extends StatelessWidget {
  const _ContributorPanel({required this.receipt});

  final TreasuryReceipt receipt;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(15),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: .42),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: 24,
            backgroundColor: AppColors.navy.withValues(alpha: .12),
            child: Text(
              _initials(receipt.memberName),
              style: theme.textTheme.titleMedium?.copyWith(
                color: scheme.brightness == Brightness.dark
                    ? Colors.white
                    : AppColors.navy,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(width: 13),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  receipt.memberName,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Member · Section ${receipt.section}',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailItem {
  const _DetailItem({
    required this.icon,
    required this.label,
    required this.value,
  });

  final IconData icon;
  final String label;
  final String value;
}

class _DetailGrid extends StatelessWidget {
  const _DetailGrid({required this.items});

  final List<_DetailItem> items;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final columns = constraints.maxWidth >= 440 ? 2 : 1;
        const gap = 12.0;
        final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final item in items)
              SizedBox(
                width: width,
                child: _DetailTile(item: item),
              ),
          ],
        );
      },
    );
  }
}

class _DetailTile extends StatelessWidget {
  const _DetailTile({required this.item});

  final _DetailItem item;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: .34),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: .8)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(item.icon, size: 14, color: scheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  item.label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                    fontWeight: FontWeight.w700,
                    letterSpacing: .4,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            item.value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w700,
              height: 1.25,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReceiptFooter extends StatelessWidget {
  const _ReceiptFooter({required this.receipt, required this.isDark});

  final TreasuryReceipt receipt;
  final bool isDark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(top: BorderSide(color: scheme.outlineVariant)),
      ),
      child: Column(
        children: [
          Row(
            children: [
              Image.asset(
                isDark ? 'assets/logo_white.png' : 'assets/logo_color.png',
                height: 28,
                width: 28,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.high,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'RCZ Kanyama Congregation',
                      style: theme.textTheme.labelLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 1),
                    Text(
                      "Thank you for your faithful giving and support of "
                      "God's work.",
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            'This is a system-generated receipt. Please keep it for your '
            'records.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodySmall?.copyWith(
              color: scheme.onSurfaceVariant.withValues(alpha: .85),
              fontSize: 10.5,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            receipt.receiptNumber,
            style: theme.textTheme.labelSmall?.copyWith(
              color: scheme.onSurfaceVariant.withValues(alpha: .7),
              letterSpacing: .9,
            ),
          ),
        ],
      ),
    );
  }
}

class _ReceiptActions extends StatelessWidget {
  const _ReceiptActions({
    required this.busy,
    required this.busyLabel,
    required this.onShare,
    required this.onPrintOrSave,
    required this.bottomInset,
    required this.background,
    required this.borderColor,
  });

  final bool busy;
  final String busyLabel;
  final Future<void> Function() onShare;
  final Future<void> Function() onPrintOrSave;
  final double bottomInset;
  final Color background;
  final Color borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: background,
        border: Border(top: BorderSide(color: borderColor)),
      ),
      padding: EdgeInsets.fromLTRB(16, 12, 16, 12 + bottomInset),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final share = FilledButton.icon(
            onPressed: busy ? null : onShare,
            icon: busy
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.ios_share_rounded),
            label: Text(busy ? busyLabel : 'Share PDF'),
          );
          final print = OutlinedButton.icon(
            onPressed: busy ? null : onPrintOrSave,
            icon: const Icon(Icons.print_outlined),
            label: const Text('Print / save PDF'),
          );
          if (constraints.maxWidth < 400) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [share, const SizedBox(height: 8), print],
            );
          }
          return Row(
            children: [
              Expanded(child: print),
              const SizedBox(width: 10),
              Expanded(child: share),
            ],
          );
        },
      ),
    );
  }
}

String _date(DateTime value) =>
    '${_two(value.day)} ${_monthName(value.month)} ${value.year}';

String _dateTime(String raw) {
  final value = DateTime.tryParse(raw)?.toLocal();
  if (value == null) return raw;
  return '${_date(value)} · ${_two(value.hour)}:${_two(value.minute)}';
}

String _two(int value) => value.toString().padLeft(2, '0');

String _monthName(int month) => const [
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
][month - 1];

String _money(double value) {
  final fixed = value.toStringAsFixed(2);
  final parts = fixed.split('.');
  final digits = parts.first;
  final buffer = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) buffer.write(',');
    buffer.write(digits[index]);
  }
  return '${buffer.toString()}.${parts.last}';
}

String _initials(String name) {
  final parts = name
      .split(RegExp(r'\s+'))
      .where((part) => part.trim().isNotEmpty)
      .toList(growable: false);
  if (parts.isEmpty) return '?';
  final first = parts.first.substring(0, 1).toUpperCase();
  if (parts.length == 1) return first;
  return '$first${parts.last.substring(0, 1).toUpperCase()}';
}
