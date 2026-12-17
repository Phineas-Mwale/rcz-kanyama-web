import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/features/members/domain/zambian_phone.dart';

void main() {
  group('normalizeZambianPhone', () {
    test('accepts local numbers', () {
      expect(normalizeZambianPhone('0971234567'), '0971234567');
    });

    test('accepts +260, 260 and 9-digit subscriber formats', () {
      expect(normalizeZambianPhone('+260971234567'), '0971234567');
      expect(normalizeZambianPhone('260971234567'), '0971234567');
      expect(normalizeZambianPhone('971234567'), '0971234567');
    });

    test('ignores spaces, dashes and parentheses', () {
      expect(normalizeZambianPhone('+260 971 234 567'), '0971234567');
      expect(normalizeZambianPhone('097-123-4567'), '0971234567');
      expect(normalizeZambianPhone('(097) 123 4567'), '0971234567');
    });

    test('rejects invalid or unexpected input', () {
      for (final input in <String>[
        '',
        '   ',
        '12345',
        '09712345678',
        '097123456a',
        '+44 20 7946 0958',
      ]) {
        expect(
          () => normalizeZambianPhone(input),
          throwsA(isA<FormatException>()),
          reason: input,
        );
      }
    });
  });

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
