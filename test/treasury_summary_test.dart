import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/features/treasury/domain/treasury_models.dart';
import 'package:rcz_kanyama/features/treasury/domain/treasury_summary.dart';

TreasuryContribution _contribution({
  required String id,
  required String category,
  required double amount,
  required DateTime date,
  String member = 'member-1',
}) => TreasuryContribution(
  id: id,
  memberDeviceId: member,
  category: category,
  amount: amount,
  contributionDate: date,
  paymentMethod: 'cash',
  receiptNumber: 'RCZ-$id',
  verifiedAt: '2026-01-01T00:00:00Z',
);

void main() {
  final rows = [
    _contribution(
      id: '1',
      category: 'tithe',
      amount: 100,
      date: DateTime(2026, 1, 10),
    ),
    _contribution(
      id: '2',
      category: 'tithe',
      amount: 50,
      date: DateTime(2026, 1, 20),
    ),
    _contribution(
      id: '3',
      category: 'offering',
      amount: 25,
      date: DateTime(2026, 3, 2),
    ),
    _contribution(
      id: '4',
      category: 'thanksgiving',
      amount: 300,
      date: DateTime(2025, 12, 31),
    ),
  ];

  test('summary separates all-time, year and month verified totals', () {
    final summary = TreasurySummary.fromContributions(
      rows,
      year: 2026,
      month: 1,
    );

    expect(summary.allTimeTotal, 475);
    expect(summary.allTimeCount, 4);
    expect(summary.yearTotal, 175);
    expect(summary.yearCount, 3);
    expect(summary.monthTotal, 150);
    expect(summary.monthCount, 2);
  });

  test('summary builds category, monthly and yearly buckets', () {
    final summary = TreasurySummary.fromContributions(
      rows,
      year: 2026,
      month: 1,
    );

    expect(summary.categoryTotal('tithe'), 150);
    expect(summary.categoryTotal('offering'), 25);
    expect(summary.categoryTotal('thanksgiving'), 0);
    expect(summary.monthlyTotals.length, 12);
    expect(summary.monthTotalFor(1), 150);
    expect(summary.monthTotalFor(3), 25);
    expect(summary.monthTotalFor(2), 0);
    expect(summary.yearlyTotals[2026], 175);
    expect(summary.yearlyTotals[2025], 300);
    expect(summary.years, [2026, 2025]);
  });

  test('empty summary stays at zero rather than inventing records', () {
    final summary = TreasurySummary.empty(year: 2026, month: 2);

    expect(summary.allTimeTotal, 0);
    expect(summary.yearTotal, 0);
    expect(summary.monthTotal, 0);
    expect(summary.monthlyTotals.every((value) => value == 0), isTrue);
    expect(summary.categoryTotals.values.every((value) => value == 0), isTrue);
  });
}
