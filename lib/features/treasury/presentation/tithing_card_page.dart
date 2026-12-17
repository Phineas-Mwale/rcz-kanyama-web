import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';

import '../../../core/app_error.dart';
import '../../../theme/app_theme.dart';
import '../domain/tithe_card.dart';
import '../domain/treasury_models.dart';

/// Member-facing tithing card with year selection and printable PDF export.
class TithingCardPage extends StatefulWidget {
  const TithingCardPage({
    required this.memberName,
    required this.section,
    required this.contributions,
    this.initialYear,
    super.key,
  });

  final String memberName;
  final String section;
  final List<TreasuryContribution> contributions;
  final int? initialYear;

  @override
  State<TithingCardPage> createState() => _TithingCardPageState();
}

class _TithingCardPageState extends State<TithingCardPage> {
  late int _year = widget.initialYear ?? DateTime.now().year;
  bool _busy = false;
  String _busyLabel = '';

  TitheCardYear get _card =>
      TitheCardYear.fromContributions(widget.contributions, year: _year);

  List<int> get _years => TitheCardYear.yearsFrom(
    widget.contributions,
    currentYear: DateTime.now().year,
    extraYears: [_year, if (widget.initialYear != null) widget.initialYear!],
  );

  String get _filename {
    final safe = widget.memberName
        .trim()
        .replaceAll(RegExp(r'[^A-Za-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-+|-+$'), '');
    final name = safe.isEmpty ? 'Member' : safe;
    return 'RCZ-Kanyama-Tithing-Card-$name-$_year.pdf';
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
      logAppError('Tithing card action', error, stackTrace);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..clearSnackBars()
        ..showSnackBar(
          SnackBar(
            content: Text(
              friendlyErrorMessage(
                error,
                fallback:
                    'The tithing card PDF could not be prepared. Please try '
                    'again.',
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

  Future<Uint8List> _buildPdf() => buildTithingCardPdf(
    memberName: widget.memberName,
    section: widget.section,
    card: _card,
  );

  Future<void> _share() => _run('Preparing PDF…', () async {
    final bytes = await _buildPdf();
    await Printing.sharePdf(
      bytes: bytes,
      filename: _filename,
      subject: 'RCZ Kanyama Tithing Card $_year',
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
    final colors = theme.colorScheme;
    final card = _card;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Tithing Card'),
        actions: [
          IconButton(
            tooltip: 'Share tithing card PDF',
            onPressed: _busy ? null : _share,
            icon: const Icon(Icons.ios_share_rounded),
          ),
        ],
      ),
      body: Column(
        children: [
          Expanded(
            child: RefreshIndicator(
              onRefresh: () async {},
              child: SingleChildScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 24),
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 640),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Container(
                          padding: const EdgeInsets.fromLTRB(14, 4, 8, 4),
                          decoration: BoxDecoration(
                            color: colors.surface,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: colors.outlineVariant),
                          ),
                          child: Row(
                            children: [
                              Icon(
                                Icons.calendar_month_outlined,
                                color: colors.primary,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Year to export',
                                  style: theme.textTheme.titleSmall?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              DropdownButtonHideUnderline(
                                child: DropdownButton<int>(
                                  value: _year,
                                  borderRadius: BorderRadius.circular(12),
                                  items: _years
                                      .map(
                                        (value) => DropdownMenuItem(
                                          value: value,
                                          child: Text('$value'),
                                        ),
                                      )
                                      .toList(growable: false),
                                  onChanged: _busy
                                      ? null
                                      : (value) {
                                          if (value != null) {
                                            setState(() => _year = value);
                                          }
                                        },
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 14),
                        _TithingCardPreview(
                          memberName: widget.memberName,
                          section: widget.section,
                          card: card,
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'This card includes tithe contributions only. '
                          'Offerings, thanksgiving and other categories are '
                          'not included.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onSurfaceVariant,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
          _TithingCardActions(
            busy: _busy,
            busyLabel: _busyLabel,
            onShare: _share,
            onPrintOrSave: _printOrSave,
            bottomInset: MediaQuery.paddingOf(context).bottom,
            background: colors.surface,
            borderColor: colors.outlineVariant,
          ),
        ],
      ),
    );
  }
}

/// Builds the printable A4 tithing card PDF.
///
/// Kept as a top-level function so share and print/save produce the exact same
/// document and the output can be verified without opening a share sheet.
Future<Uint8List> buildTithingCardPdf({
  required String memberName,
  required String section,
  required TitheCardYear card,
}) async {
  final whiteLogo = pw.MemoryImage(
    (await rootBundle.load('assets/logo_white.png')).buffer.asUint8List(),
  );
  final colourLogo = pw.MemoryImage(
    (await rootBundle.load('assets/logo_color.png')).buffer.asUint8List(),
  );

  const navy = PdfColor.fromInt(0xFF182A5C);
  const navyDeep = PdfColor.fromInt(0xFF101C3F);
  const gold = PdfColor.fromInt(0xFFC19A3F);
  const goldLight = PdfColor.fromInt(0xFFE7CB86);
  const cream = PdfColor.fromInt(0xFFFBF8F0);
  const creamBorder = PdfColor.fromInt(0xFFE3CA94);
  const ink = PdfColor.fromInt(0xFF15203A);
  const muted = PdfColor.fromInt(0xFF5A6478);
  const line = PdfColor.fromInt(0xFFDCE2EE);
  const rowAlt = PdfColor.fromInt(0xFFF5F7FB);
  const paper = PdfColors.white;

  // The pdf package ignores PdfColor alpha for vector painting, so composite
  // the masthead's translucent overlays against the navy gradient up front.
  // Otherwise they export as solid white, hiding the white logo and year.
  final headerBadgeFill = _pdfOpaqueBlend(PdfColors.white, .10, navy);
  final headerBadgeBorder = _pdfOpaqueBlend(goldLight, .55, navy);
  final headerDivider = _pdfOpaqueBlend(PdfColors.white, .20, navy);
  final headerSubtitle = _pdfOpaqueBlend(PdfColors.white, .75, navy);
  final yearBadgeFill = _pdfOpaqueBlend(PdfColors.white, .10, navyDeep);

  final displayName = memberName.trim().isEmpty
      ? 'Church Member'
      : memberName.trim();
  final displaySection = section.trim().isEmpty ? '—' : section.trim();

  final document = pw.Document();
  document.addPage(
    pw.Page(
      pageFormat: PdfPageFormat.a4,
      margin: const pw.EdgeInsets.fromLTRB(32, 28, 32, 26),
      build: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.stretch,
        children: [
          // Branded masthead with the church's real logo asset.
          pw.Container(
            padding: const pw.EdgeInsets.fromLTRB(22, 17, 22, 17),
            decoration: pw.BoxDecoration(
              gradient: const pw.LinearGradient(
                colors: [navy, navyDeep],
                begin: pw.Alignment.topLeft,
                end: pw.Alignment.bottomRight,
              ),
              borderRadius: pw.BorderRadius.circular(16),
            ),
            child: pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.center,
                  children: [
                    pw.Container(
                      width: 44,
                      height: 44,
                      padding: const pw.EdgeInsets.all(6),
                      alignment: pw.Alignment.center,
                      decoration: pw.BoxDecoration(
                        color: headerBadgeFill,
                        borderRadius: pw.BorderRadius.circular(13),
                        border: pw.Border.all(
                          color: headerBadgeBorder,
                          width: .8,
                        ),
                      ),
                      child: pw.Image(
                        whiteLogo,
                        width: 32,
                        height: 32,
                        fit: pw.BoxFit.contain,
                      ),
                    ),
                    pw.SizedBox(width: 14),
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'Reformed Church in Zambia',
                            style: pw.TextStyle(
                              color: paper,
                              fontSize: 17,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            'Kanyama Congregation  ·  RCZ Kanyama',
                            style: const pw.TextStyle(
                              color: goldLight,
                              fontSize: 9,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                pw.SizedBox(height: 11),
                pw.Container(height: .8, color: headerDivider),
                pw.SizedBox(height: 10),
                pw.Row(
                  crossAxisAlignment: pw.CrossAxisAlignment.end,
                  children: [
                    pw.Expanded(
                      child: pw.Column(
                        crossAxisAlignment: pw.CrossAxisAlignment.start,
                        children: [
                          pw.Text(
                            'TITHING CARD',
                            style: pw.TextStyle(
                              color: goldLight,
                              fontSize: 7.8,
                              letterSpacing: 1.8,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.SizedBox(height: 3),
                          pw.Text(
                            'Tithing Card',
                            style: pw.TextStyle(
                              color: paper,
                              fontSize: 24,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            'Personal annual record of tithe contributions',
                            style: pw.TextStyle(
                              color: headerSubtitle,
                              fontSize: 8.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    pw.SizedBox(width: 10),
                    pw.Container(
                      padding: const pw.EdgeInsets.symmetric(
                        horizontal: 13,
                        vertical: 7,
                      ),
                      alignment: pw.Alignment.center,
                      decoration: pw.BoxDecoration(
                        color: yearBadgeFill,
                        borderRadius: pw.BorderRadius.circular(10),
                        border: pw.Border.all(color: goldLight, width: .8),
                      ),
                      child: pw.Column(
                        children: [
                          pw.Text(
                            'CALENDAR YEAR',
                            style: pw.TextStyle(
                              color: goldLight,
                              fontSize: 6,
                              letterSpacing: 1,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                          pw.SizedBox(height: 2),
                          pw.Text(
                            '${card.year}',
                            style: pw.TextStyle(
                              color: paper,
                              fontSize: 15,
                              fontWeight: pw.FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),

          // Member information.
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 12,
            ),
            decoration: pw.BoxDecoration(
              color: cream,
              borderRadius: pw.BorderRadius.circular(13),
              border: pw.Border.all(color: creamBorder, width: .8),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Expanded(
                  flex: 5,
                  child: _pdfInfoCell('MEMBER', displayName),
                ),
                pw.Container(width: .8, height: 28, color: creamBorder),
                pw.SizedBox(width: 12),
                pw.Expanded(
                  flex: 2,
                  child: _pdfInfoCell(
                    'SECTION',
                    displaySection,
                    centered: true,
                  ),
                ),
                pw.Container(width: .8, height: 28, color: creamBorder),
                pw.SizedBox(width: 12),
                pw.Expanded(
                  flex: 2,
                  child: _pdfInfoCell('YEAR', '${card.year}', centered: true),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 14),

          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.Expanded(
                child: pw.Text(
                  'TWELVE-MONTH TITHE RECORD',
                  style: pw.TextStyle(
                    color: muted,
                    fontSize: 7.4,
                    letterSpacing: 1.4,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ),
              pw.Text(
                'Amounts in ZMW',
                style: pw.TextStyle(
                  color: muted,
                  fontSize: 7.2,
                  fontWeight: pw.FontWeight.bold,
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 7),

          // Twelve-month table.
          pw.Container(
            decoration: pw.BoxDecoration(
              color: paper,
              borderRadius: pw.BorderRadius.circular(12),
              border: pw.Border.all(color: line, width: .8),
            ),
            child: pw.ClipRRect(
              horizontalRadius: 11,
              verticalRadius: 11,
              child: pw.Column(
                children: [
                  pw.Container(
                    color: navy,
                    padding: const pw.EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    child: pw.Row(
                      children: [
                        pw.Expanded(flex: 5, child: _pdfTableHeading('MONTH')),
                        pw.Expanded(
                          flex: 3,
                          child: pw.Center(
                            child: _pdfTableHeading('TITHE RECORDED'),
                          ),
                        ),
                        pw.Expanded(
                          flex: 4,
                          child: pw.Align(
                            alignment: pw.Alignment.centerRight,
                            child: _pdfTableHeading('AMOUNT (ZMW)'),
                          ),
                        ),
                      ],
                    ),
                  ),
                  for (var index = 0; index < card.months.length; index++)
                    _pdfTitheRow(
                      month: card.months[index],
                      index: index,
                      navy: navy,
                      gold: gold,
                      ink: ink,
                      muted: muted,
                      line: line,
                      rowAlt: rowAlt,
                      paper: paper,
                    ),
                ],
              ),
            ),
          ),
          pw.SizedBox(height: 13),

          // Annual total.
          pw.Container(
            padding: const pw.EdgeInsets.symmetric(
              horizontal: 18,
              vertical: 13,
            ),
            decoration: pw.BoxDecoration(
              gradient: const pw.LinearGradient(
                colors: [cream, PdfColor.fromInt(0xFFF5EBD4)],
                begin: pw.Alignment.topLeft,
                end: pw.Alignment.bottomRight,
              ),
              borderRadius: pw.BorderRadius.circular(14),
              border: pw.Border.all(color: creamBorder, width: .9),
            ),
            child: pw.Row(
              crossAxisAlignment: pw.CrossAxisAlignment.center,
              children: [
                pw.Container(
                  width: 34,
                  height: 34,
                  alignment: pw.Alignment.center,
                  decoration: pw.BoxDecoration(
                    color: navy,
                    shape: pw.BoxShape.circle,
                  ),
                  child: pw.Image(
                    whiteLogo,
                    width: 20,
                    height: 20,
                    fit: pw.BoxFit.contain,
                  ),
                ),
                pw.SizedBox(width: 12),
                pw.Expanded(
                  child: pw.Column(
                    crossAxisAlignment: pw.CrossAxisAlignment.start,
                    children: [
                      pw.Text(
                        'ANNUAL TITHE TOTAL',
                        style: pw.TextStyle(
                          color: gold,
                          fontSize: 7.6,
                          letterSpacing: 1.4,
                          fontWeight: pw.FontWeight.bold,
                        ),
                      ),
                      pw.SizedBox(height: 3),
                      pw.Text(
                        '${card.contributionCount} tithe '
                        '${card.contributionCount == 1 ? 'record' : 'records'} '
                        'in ${card.year}',
                        style: const pw.TextStyle(color: muted, fontSize: 8.5),
                      ),
                    ],
                  ),
                ),
                pw.SizedBox(width: 10),
                pw.Text(
                  formatTitheCurrency(card.annualTotal),
                  style: pw.TextStyle(
                    color: navy,
                    fontSize: 22,
                    fontWeight: pw.FontWeight.bold,
                  ),
                ),
              ],
            ),
          ),
          pw.SizedBox(height: 8),
          pw.Text(
            'Months without a recorded tithe are shown as ZMW 0.00. This record '
            'includes verified tithe contributions only and excludes offerings, '
            'thanksgiving and other categories.',
            style: const pw.TextStyle(
              color: muted,
              fontSize: 7.4,
              height: 1.35,
            ),
          ),
          pw.Spacer(),

          // Discreet branded footer.
          pw.Container(height: .8, color: line),
          pw.SizedBox(height: 10),
          pw.Row(
            crossAxisAlignment: pw.CrossAxisAlignment.center,
            children: [
              pw.SizedBox(
                width: 24,
                height: 24,
                child: pw.Image(colourLogo, fit: pw.BoxFit.contain),
              ),
              pw.SizedBox(width: 9),
              pw.Expanded(
                child: pw.Text(
                  "RCZ - Kanyama | Kuunika M'mdima",
                  style: pw.TextStyle(
                    color: navy,
                    fontSize: 9,
                    fontWeight: pw.FontWeight.bold,
                    letterSpacing: .3,
                  ),
                ),
              ),
              pw.Text(
                '${card.year}',
                style: pw.TextStyle(
                  color: muted,
                  fontSize: 7.5,
                  letterSpacing: .8,
                ),
              ),
            ],
          ),
          pw.SizedBox(height: 5),
          pw.Text(
            'Personal tithing record generated from verified contributions. '
            'Not an official Treasury certificate.',
            style: const pw.TextStyle(
              color: PdfColor.fromInt(0xFF8A93A6),
              fontSize: 6.8,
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

pw.Widget _pdfInfoCell(String label, String value, {bool centered = false}) =>
    pw.Column(
      crossAxisAlignment: centered
          ? pw.CrossAxisAlignment.center
          : pw.CrossAxisAlignment.start,
      children: [
        pw.Text(
          label,
          style: pw.TextStyle(
            color: const PdfColor.fromInt(0xFF8A6A2A),
            fontSize: 6.6,
            letterSpacing: 1.1,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
        pw.SizedBox(height: 3),
        pw.Text(
          value,
          textAlign: centered ? pw.TextAlign.center : pw.TextAlign.left,
          style: pw.TextStyle(
            color: const PdfColor.fromInt(0xFF15203A),
            fontSize: 11,
            fontWeight: pw.FontWeight.bold,
          ),
        ),
      ],
    );

pw.Widget _pdfTableHeading(String label) => pw.Text(
  label,
  style: pw.TextStyle(
    color: PdfColors.white,
    fontSize: 6.8,
    letterSpacing: 1,
    fontWeight: pw.FontWeight.bold,
  ),
);

pw.Widget _pdfTitheRow({
  required TitheCardMonth month,
  required int index,
  required PdfColor navy,
  required PdfColor gold,
  required PdfColor ink,
  required PdfColor muted,
  required PdfColor line,
  required PdfColor rowAlt,
  required PdfColor paper,
}) => pw.Container(
  padding: const pw.EdgeInsets.symmetric(horizontal: 14, vertical: 6),
  decoration: pw.BoxDecoration(
    color: index.isEven ? paper : rowAlt,
    border: pw.Border(
      bottom: pw.BorderSide(color: line, width: index == 11 ? 0 : .6),
    ),
  ),
  child: pw.Row(
    children: [
      pw.Expanded(
        flex: 5,
        child: pw.Text(
          month.monthName,
          style: pw.TextStyle(
            color: ink,
            fontSize: 9.3,
            fontWeight: month.hasTithe
                ? pw.FontWeight.bold
                : pw.FontWeight.normal,
          ),
        ),
      ),
      pw.Expanded(
        flex: 3,
        child: pw.Center(
          child: _pdfTitheMark(
            hasTithe: month.hasTithe,
            navy: navy,
            gold: gold,
          ),
        ),
      ),
      pw.Expanded(
        flex: 4,
        child: pw.Align(
          alignment: pw.Alignment.centerRight,
          child: pw.Text(
            formatTitheCurrency(month.total),
            style: pw.TextStyle(
              color: month.hasTithe ? navy : muted,
              fontSize: 9.2,
              fontWeight: month.hasTithe
                  ? pw.FontWeight.bold
                  : pw.FontWeight.normal,
            ),
          ),
        ),
      ),
    ],
  ),
);

/// Draws checkmarks and dashes as vector graphics so standard PDF fonts never
/// need a Unicode tick glyph.
pw.Widget _pdfTitheMark({
  required bool hasTithe,
  required PdfColor navy,
  required PdfColor gold,
}) {
  if (!hasTithe) {
    return pw.Container(
      width: 16,
      height: 16,
      alignment: pw.Alignment.center,
      child: pw.Container(
        width: 8,
        height: 1.2,
        color: const PdfColor.fromInt(0xFFB5BECE),
      ),
    );
  }
  return pw.Container(
    width: 17,
    height: 17,
    decoration: pw.BoxDecoration(
      color: const PdfColor.fromInt(0xFFFBF4E2),
      shape: pw.BoxShape.circle,
      border: pw.Border.all(color: gold, width: .7),
    ),
    child: pw.CustomPaint(
      size: const PdfPoint(17, 17),
      painter: (PdfGraphics canvas, PdfPoint size) {
        // PDF canvases use a bottom-left origin (y grows upward), while the
        // preview coordinates below are measured from the top. Flip y so the
        // exported tick has the same orientation as the in-app checkmark.
        double fromTop(double fraction) => size.y * (1 - fraction);
        canvas
          ..moveTo(size.x * .25, fromTop(.52))
          ..lineTo(size.x * .43, fromTop(.70))
          ..lineTo(size.x * .77, fromTop(.30))
          ..setStrokeColor(navy)
          ..setLineWidth(1.8)
          ..setLineCap(PdfLineCap.round)
          ..setLineJoin(PdfLineJoin.round)
          ..strokePath();
      },
    ),
  );
}

class _TithingCardPreview extends StatelessWidget {
  const _TithingCardPreview({
    required this.memberName,
    required this.section,
    required this.card,
  });

  final String memberName;
  final String section;
  final TitheCardYear card;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final displayName = memberName.trim().isEmpty
        ? 'Church Member'
        : memberName.trim();
    final displaySection = section.trim().isEmpty ? '—' : section.trim();
    final accent = isDark ? AppColors.goldLight : AppColors.navy;
    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: colors.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: colors.outlineVariant),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? .28 : .07),
            blurRadius: 26,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [AppColors.navyMid, AppColors.navyDeep],
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 40,
                      height: 40,
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .10),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppColors.goldLight.withValues(alpha: .55),
                        ),
                      ),
                      child: Image.asset(
                        'assets/logo_white.png',
                        errorBuilder: (_, _, _) => const Icon(
                          Icons.church_rounded,
                          color: AppColors.goldLight,
                          size: 22,
                        ),
                      ),
                    ),
                    const SizedBox(width: 11),
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Reformed Church in Zambia',
                            style: TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w800,
                              fontSize: 14,
                            ),
                          ),
                          SizedBox(height: 2),
                          Text(
                            'Kanyama Congregation · RCZ Kanyama',
                            style: TextStyle(
                              color: AppColors.goldLight,
                              fontSize: 10,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'TITHING CARD',
                            style: TextStyle(
                              color: AppColors.goldLight,
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.6,
                            ),
                          ),
                          SizedBox(height: 3),
                          Text(
                            'Tithing Card',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: .10),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: AppColors.goldLight),
                      ),
                      child: Text(
                        '${card.year}',
                        style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 15,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  padding: const EdgeInsets.all(13),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.gold.withValues(alpha: .10)
                        : const Color(0xFFFBF8F0),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppColors.gold.withValues(alpha: .45),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        flex: 5,
                        child: _InfoCell(label: 'MEMBER', value: displayName),
                      ),
                      Expanded(
                        flex: 2,
                        child: _InfoCell(
                          label: 'SECTION',
                          value: displaySection,
                          centered: true,
                        ),
                      ),
                      Expanded(
                        flex: 2,
                        child: _InfoCell(
                          label: 'YEAR',
                          value: '${card.year}',
                          centered: true,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      flex: 5,
                      child: Text(
                        'MONTH',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 3,
                      child: Text(
                        'TITHE',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 4,
                      child: Text(
                        'AMOUNT (ZMW)',
                        textAlign: TextAlign.right,
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          letterSpacing: .6,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Container(
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: colors.outlineVariant),
                  ),
                  child: Column(
                    children: [
                      for (var index = 0; index < card.months.length; index++)
                        _PreviewRow(
                          month: card.months[index],
                          alternating: index.isOdd
                              ? (isDark
                                    ? colors.surfaceContainerHigh.withValues(
                                        alpha: .45,
                                      )
                                    : const Color(0xFFF6F8FC))
                              : colors.surface,
                          line: colors.outlineVariant,
                          ink: colors.onSurface,
                          muted: colors.onSurfaceVariant,
                          accent: accent,
                          gold: isDark ? AppColors.goldLight : AppColors.gold,
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 13),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.gold.withValues(alpha: .10)
                        : const Color(0xFFFBF4E2),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: AppColors.gold.withValues(alpha: .50),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'ANNUAL TITHE TOTAL',
                              style: theme.textTheme.labelSmall?.copyWith(
                                color: isDark
                                    ? AppColors.goldLight
                                    : const Color(0xFF8A6A2A),
                                fontWeight: FontWeight.w900,
                                letterSpacing: 1.2,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${card.contributionCount} tithe '
                              '${card.contributionCount == 1 ? 'record' : 'records'} '
                              'in ${card.year}',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Flexible(
                        child: FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: Alignment.centerRight,
                          child: Text(
                            formatTitheCurrency(card.annualTotal),
                            style: theme.textTheme.titleLarge?.copyWith(
                              color: accent,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Months without a recorded tithe are shown as ZMW 0.00. '
                  "RCZ - Kanyama | Kuunika M'mdima",
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: colors.onSurfaceVariant,
                    height: 1.4,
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

class _InfoCell extends StatelessWidget {
  const _InfoCell({
    required this.label,
    required this.value,
    this.centered = false,
  });

  final String label;
  final String value;
  final bool centered;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    return Column(
      crossAxisAlignment: centered
          ? CrossAxisAlignment.center
          : CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            color: colors.onSurfaceVariant,
            fontWeight: FontWeight.w800,
            fontSize: 9,
            letterSpacing: 1,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          textAlign: centered ? TextAlign.center : TextAlign.left,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    );
  }
}

class _PreviewRow extends StatelessWidget {
  const _PreviewRow({
    required this.month,
    required this.alternating,
    required this.line,
    required this.ink,
    required this.muted,
    required this.accent,
    required this.gold,
  });

  final TitheCardMonth month;
  final Color alternating;
  final Color line;
  final Color ink;
  final Color muted;
  final Color accent;
  final Color gold;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: alternating,
        border: Border(
          bottom: BorderSide(
            color: month.month == 12 ? Colors.transparent : line,
            width: .6,
          ),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            flex: 5,
            child: Text(
              month.monthName,
              style: theme.textTheme.bodySmall?.copyWith(
                color: ink,
                fontWeight: month.hasTithe ? FontWeight.w800 : FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Center(
              child: month.hasTithe
                  ? Container(
                      width: 19,
                      height: 19,
                      decoration: BoxDecoration(
                        color: gold.withValues(alpha: .18),
                        shape: BoxShape.circle,
                        border: Border.all(color: gold, width: .8),
                      ),
                      child: Icon(Icons.check_rounded, size: 13, color: accent),
                    )
                  : Icon(Icons.remove_rounded, size: 16, color: muted),
            ),
          ),
          Expanded(
            flex: 4,
            child: Text(
              formatTitheCurrency(month.total),
              textAlign: TextAlign.right,
              style: theme.textTheme.bodySmall?.copyWith(
                color: month.hasTithe ? accent : muted,
                fontWeight: month.hasTithe ? FontWeight.w800 : FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TithingCardActions extends StatelessWidget {
  const _TithingCardActions({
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
