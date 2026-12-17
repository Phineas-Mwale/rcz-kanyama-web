import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Treasury screens contain no double-encoded UTF-8 text', () {
    // These are the UTF-8 bytes for ·, —, ’, •, “, and the stray leading
    // Latin-1 byte, misinterpreted as Windows-1252 and re-encoded as UTF-8.
    const mojibake = <String>{'Â·', 'â€”', 'â€™', 'â€¢', 'â€œ', 'â€', 'Ã'};

    final files = Directory('lib/features/treasury')
        .listSync(recursive: true)
        .whereType<File>()
        .where((file) => file.path.endsWith('.dart'));

    for (final file in files) {
      final text = file.readAsStringSync();
      for (final sequence in mojibake) {
        expect(
          text.contains(sequence),
          isFalse,
          reason: '${file.path} still contains the mojibake sequence $sequence',
        );
      }
    }
  });
}
