import 'treasury_models.dart';

/// Aggregated verified giving for a member or a whole Treasury workspace.
///
/// Every [TreasuryContribution] in the ledger is already verified and
/// immutable, so these totals never include unverified or provisional money.
class TreasurySummary {
  const TreasurySummary({
    required this.year,
    required this.month,
    required this.allTimeTotal,
    required this.allTimeCount,
    required this.yearTotal,
    required this.yearCount,
    required this.monthTotal,
    required this.monthCount,
    required this.categoryTotals,
    required this.monthlyTotals,
    required this.yearlyTotals,
  });

  factory TreasurySummary.fromContributions(
    Iterable<TreasuryContribution> contributions, {
    required int year,
    required int month,
  }) {
    final rows = contributions.toList(growable: false);
    final yearRows = rows
        .where((row) => row.contributionDate.year == year)
        .toList(growable: false);
    final monthRows = yearRows
        .where((row) => row.contributionDate.month == month)
        .toList(growable: false);

    final categoryTotals = <String, double>{
      for (final category in treasuryCategories.keys) category: 0,
    };
    for (final row in yearRows) {
      categoryTotals[row.category] =
          (categoryTotals[row.category] ?? 0) + row.amount;
    }

    final monthlyTotals = List<double>.filled(12, 0);
    for (final row in yearRows) {
      final bucket = row.contributionDate.month - 1;
      monthlyTotals[bucket] = monthlyTotals[bucket] + row.amount;
    }

    final yearlyTotals = <int, double>{};
    for (final row in rows) {
      final bucket = row.contributionDate.year;
      yearlyTotals[bucket] = (yearlyTotals[bucket] ?? 0) + row.amount;
    }

    return TreasurySummary(
      year: year,
      month: month,
      allTimeTotal: _sum(rows),
      allTimeCount: rows.length,
      yearTotal: _sum(yearRows),
      yearCount: yearRows.length,
      monthTotal: _sum(monthRows),
      monthCount: monthRows.length,
      categoryTotals: Map<String, double>.unmodifiable(categoryTotals),
      monthlyTotals: List<double>.unmodifiable(monthlyTotals),
      yearlyTotals: Map<int, double>.unmodifiable(yearlyTotals),
    );
  }

  factory TreasurySummary.empty({required int year, required int month}) =>
      TreasurySummary.fromContributions(const [], year: year, month: month);

  final int year;
  final int month;

  final double allTimeTotal;
  final int allTimeCount;
  final double yearTotal;
  final int yearCount;
  final double monthTotal;
  final int monthCount;

  /// Verified category totals for [year].
  final Map<String, double> categoryTotals;

  /// Verified totals for each month of [year], January first.
  final List<double> monthlyTotals;

  /// Verified totals for every year represented in the ledger.
  final Map<int, double> yearlyTotals;

  double categoryTotal(String category) => categoryTotals[category] ?? 0;

  double monthTotalFor(int monthNumber) {
    if (monthNumber < 1 || monthNumber > 12) return 0;
    return monthlyTotals[monthNumber - 1];
  }

  /// Years represented in the ledger, newest first.
  List<int> get years {
    final values = yearlyTotals.keys.toList(growable: false);
    return [...values]..sort((a, b) => b.compareTo(a));
  }

  static double _sum(Iterable<TreasuryContribution> rows) =>
      rows.fold<double>(0, (sum, row) => sum + row.amount);
}
