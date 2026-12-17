import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// Returns the decompressed page content stream from a generated PDF.
///
/// The `pdf` package writes page content as a Flate-compressed stream, so
/// tests decode it to inspect the actual colours and vector paths that are
/// rendered by PDF viewers instead of only checking source text.
String pdfContentStream(Uint8List bytes) {
  final raw = latin1.decode(bytes, allowInvalid: true);
  final streamPattern = RegExp(r'stream\r?\n');
  for (final match in streamPattern.allMatches(raw)) {
    final dictStart = raw.lastIndexOf('<<', match.start);
    if (dictStart < 0) continue;
    final dictionary = raw.substring(dictStart, match.start);
    if (dictionary.contains('/Subtype/Image')) continue;
    final lengthMatch = RegExp(r'/Length\s+(\d+)').firstMatch(dictionary);
    if (lengthMatch == null) continue;
    final length = int.parse(lengthMatch.group(1)!);
    final start = match.end;
    if (start + length > raw.length) continue;
    final payload = latin1.encode(raw.substring(start, start + length));
    try {
      final decoded = ZLibDecoder().convert(payload);
      final text = latin1.decode(decoded, allowInvalid: true);
      if (text.contains('BT')) return text;
    } catch (_) {
      // Skip non-Flate/auxiliary streams and keep looking for page content.
    }
  }
  throw StateError('No page content stream found in the generated PDF');
}

/// A PDF RGB colour sampled from a content-stream `rg` / `RG` operator.
class PdfRgb {
  const PdfRgb(this.red, this.green, this.blue);

  final double red;
  final double green;
  final double blue;

  static double _channel(int channel) {
    final value = channel / 255;
    return value <= 0.03928
        ? value / 12.92
        : math.pow((value + 0.055) / 1.055, 2.4).toDouble();
  }

  double get luminance =>
      0.2126 * _channel((red * 255).round()) +
      0.7152 * _channel((green * 255).round()) +
      0.0722 * _channel((blue * 255).round());

  double contrastRatio(PdfRgb other) {
    final lighter = math.max(luminance, other.luminance);
    final darker = math.min(luminance, other.luminance);
    return (lighter + 0.05) / (darker + 0.05);
  }
}

/// All fill colours (`rg`) emitted before [index] in a content stream.
List<PdfRgb> pdfFillColorsBefore(String content, int index) {
  final before = content.substring(0, index);
  final pattern = RegExp(r'([0-9.]+)\s+([0-9.]+)\s+([0-9.]+)\s+rg\b');
  return [
    for (final match in pattern.allMatches(before))
      PdfRgb(
        double.parse(match.group(1)!),
        double.parse(match.group(2)!),
        double.parse(match.group(3)!),
      ),
  ];
}
