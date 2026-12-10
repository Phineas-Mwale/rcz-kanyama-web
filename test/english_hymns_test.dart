import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('corrected English hymnal contains hymns 1 through 384', () async {
    final raw = await rootBundle.loadString(
      'assets/english_hymns_384_corrected.json',
    );
    final decoded = jsonDecode(raw);
    final hymns = decoded is List<dynamic>
        ? decoded
        : (decoded as Map<String, dynamic>)['hymns'] as List<dynamic>;
    final numbers =
        hymns
            .map((hymn) => (hymn as Map<String, dynamic>)['number'] as int)
            .toList()
          ..sort();

    expect(numbers, List<int>.generate(384, (index) => index + 1));

    final first = hymns.first as Map<String, dynamic>;
    expect(first['title'], isA<String>());
    expect(first['lyrics'], isA<String>());
    expect((first['lyrics'] as String).trim(), isNotEmpty);
  });
}
