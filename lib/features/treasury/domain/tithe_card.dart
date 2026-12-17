import 'treasury_models.dart';

const titheCardMonthNames = <String>[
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
];

/// One month of the member-facing tithing card.
///
/// A month is ticked only when recorded tithes total more than zero; missing
/// months stay at zero and are never filled with estimated amounts.
class TitheCardMonth {
  const TitheCardMonth({
    required this.month,
    required this.total,
    required this.contributionCount,
  });

  /// Calendar month number, 1 (January) to 12 (December).
  final int month;
  final double total;
  final int contributionCount;

  bool get hasTithe => total > 0;

  String get monthName => titheCardMonthNames[month - 1];
}

/// Twelve-month tithe record for one member and one calendar year.
class TitheCardYear {
  const TitheCardYear({required this.year, required this.months});

  /// Aggregates verified tithe contributions for [year].
  ///
  /// Only `category = 'tithe'` rows are included. `tithe_year` and
  /// `tithe_month` are used when both are present and valid; otherwise the
  /// month and year fall back to `contribution_date`. Multiple tithes in the
  /// same month are added together.
  factory TitheCardYear.fromContributions(
    Iterable<TreasuryContribution> contributions, {
    required int year,
  }) {
    final totals = List<double>.filled(12, 0);
    final counts = List<int>.filled(12, 0);
    for (final row in contributions) {
      if (row.category != 'tithe') continue;
      final period = periodFor(row);
      if (period == null || period.year != year) continue;
      final index = period.month - 1;
      totals[index] = totals[index] + row.amount;
      counts[index] = counts[index] + 1;
    }
    return TitheCardYear(
      year: year,
      months: List<TitheCardMonth>.unmodifiable(
        List<TitheCardMonth>.generate(
          12,
          (index) => TitheCardMonth(
            month: index + 1,
            total: totals[index],
            contributionCount: counts[index],
          ),
        ),
      ),
    );
  }

  /// The effective tithe period for a contribution.
  static TithePeriod? periodFor(TreasuryContribution row) {
    final year = row.titheYear;
    final month = row.titheMonth;
    if (year != null && month != null) {
      final explicit = TithePeriod(year: year, month: month);
      if (explicit.isValid) return explicit;
    }
    final fallback = TithePeriod.fromDate(row.contributionDate);
    return fallback.isValid ? fallback : null;
  }

  /// Years that have at least one tithe record, plus [currentYear].
  static List<int> yearsFrom(
    Iterable<TreasuryContribution> contributions, {
    required int currentYear,
    Iterable<int> extraYears = const [],
  }) {
    final years = <int>{currentYear, ...extraYears};
    for (final row in contributions) {
      if (row.category != 'tithe') continue;
      final period = periodFor(row);
      if (period != null) years.add(period.year);
    }
    return years.toList(growable: false)..sort((a, b) => b.compareTo(a));
  }

  final int year;

  /// January through December, always exactly twelve entries.
  final List<TitheCardMonth> months;

  double get annualTotal =>
      months.fold<double>(0, (sum, month) => sum + month.total);

  int get contributionCount =>
      months.fold<int>(0, (sum, month) => sum + month.contributionCount);

  TitheCardMonth month(int monthNumber) => months[monthNumber - 1];
}

/// Formats an amount with two decimals and thousands separators.
String formatTitheAmount(double value) {
  final fixed = value.toStringAsFixed(2);
  final parts = fixed.split('.');
  final negative = parts.first.startsWith('-');
  final digits = negative ? parts.first.substring(1) : parts.first;
  final buffer = StringBuffer();
  for (var index = 0; index < digits.length; index++) {
    if (index > 0 && (digits.length - index) % 3 == 0) buffer.write(',');
    buffer.write(digits[index]);
  }
  return '${negative ? '-' : ''}${buffer.toString()}.${parts.last}';
}

/// Formats an amount as Zambian Kwacha, for example `ZMW 250.00`.
String formatTitheCurrency(double value) => 'ZMW ${formatTitheAmount(value)}';
