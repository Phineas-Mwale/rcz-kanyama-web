import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/features/members/domain/zambian_phone.dart';

void main() {
  group('zambianPhoneToE164', () {
    test('converts a local number to E.164', () {
      expect(zambianPhoneToE164('0971234567'), '+260971234567');
    });

    test('accepts a country-code number', () {
      expect(zambianPhoneToE164('+260971234567'), '+260971234567');
    });

    test('rejects invalid numbers', () {
      expect(
        () => zambianPhoneToE164('12345'),
        throwsA(isA<FormatException>()),
      );
    });
  });
}
