import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/features/treasury/domain/treasury_models.dart';

void main() {
  test('the contribution date supplies both tithe month and year', () {
    final period = TithePeriod.fromDate(DateTime(2026, 12, 31));

    expect(period.year, 2026);
    expect(period.month, 12);
    expect(period.isValid, isTrue);
  });

  test('the first day of a month keeps that month', () {
    final period = TithePeriod.fromDate(DateTime(2025, 1, 1));

    expect(period.year, 2025);
    expect(period.month, 1);
  });

  test('a date-only value does not shift to another month', () {
    final picked = DateTime(2026, 3, 15, 23, 59, 59);
    final period = TithePeriod.fromDate(picked);

    expect(period.month, 3);
    expect(period.year, 2026);
    expect(period.isValid, isTrue);
  });

  test('invalid months are rejected', () {
    expect(const TithePeriod(year: 2026, month: 0).isValid, isFalse);
    expect(const TithePeriod(year: 2026, month: 13).isValid, isFalse);
    expect(const TithePeriod(year: 1999, month: 6).isValid, isFalse);
  });
}
