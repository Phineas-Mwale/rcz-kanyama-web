import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/app_error.dart';
import '../data/treasury_service.dart';
import '../domain/treasury_models.dart';
import '../domain/treasury_summary.dart';
import 'tithing_card_page.dart';
import 'treasury_receipt_page.dart';

class TreasuryMemberPage extends StatefulWidget {
  const TreasuryMemberPage({super.key});

  @override
  State<TreasuryMemberPage> createState() => _TreasuryMemberPageState();
}

class _TreasuryMemberPageState extends State<TreasuryMemberPage> {
  final _service = TreasuryService();
  bool _loading = true;
  String? _error;
  List<TreasuryContribution> _contributions = const [];
  List<TreasuryTitheMonth> _titheMonths = const [];
  String _memberName = 'Church Member';
  String _memberSection = '';
  int _year = DateTime.now().year;
  String _category = 'all';

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final preferences = await SharedPreferences.getInstance();
      final deviceId = preferences.getString('device_id');
      if (deviceId == null || deviceId.isEmpty) {
        throw const AppMessageException(
          'This device has no linked member profile yet. Register or recover '
          'your member profile before viewing Treasury records.',
        );
      }
      final savedName = preferences.getString('member_name')?.trim() ?? '';
      final savedSection =
          preferences.getString('member_section')?.trim() ?? '';
      final results = await Future.wait([
        _service.listContributions(memberDeviceId: deviceId),
        _service.getTitheCard(memberDeviceId: deviceId, year: _year),
      ]);
      if (!mounted) return;
      setState(() {
        _memberName = savedName.isEmpty ? 'Church Member' : savedName;
        _memberSection = savedSection;
        _contributions = results[0] as List<TreasuryContribution>;
        _titheMonths = results[1] as List<TreasuryTitheMonth>;
        _loading = false;
      });
    } catch (error, stackTrace) {
      logAppError('Load My Treasury', error, stackTrace);
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = friendlyErrorMessage(error);
      });
    }
  }

  Future<void> _changeYear(int offset) async {
    final nextYear = _year + offset;
    if (nextYear < 2000 || nextYear > DateTime.now().year) return;
    setState(() => _year = nextYear);
    await _load();
  }

  Future<void> _openTithingCard() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => TithingCardPage(
          memberName: _memberName,
          section: _memberSection.isEmpty ? '—' : _memberSection,
          contributions: _contributions,
          initialYear: _year,
        ),
      ),
    );
  }

  Future<void> _openReceipt(TreasuryContribution contribution) async {
    try {
      final receipt = await _service.getReceipt(contribution.id);
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => TreasuryReceiptPage(receipt: receipt),
        ),
      );
    } catch (error, stackTrace) {
      logAppError('Open verified receipt', error, stackTrace);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyErrorMessage(error))));
    }
  }

  List<int> get _years {
    final years = <int>{
      DateTime.now().year,
      _year,
      ..._contributions.map((row) => row.contributionDate.year),
    }.toList()..sort((a, b) => b.compareTo(a));
    return years;
  }

  List<TreasuryContribution> get _filteredContributions {
    final selected = _contributions
        .where(
          (row) =>
              row.contributionDate.year == _year &&
              (_category == 'all' || row.category == _category),
        )
        .toList(growable: false);
    selected.sort((a, b) => b.contributionDate.compareTo(a.contributionDate));
    return selected;
  }

  TreasuryTitheMonth? _month(int month) {
    for (final entry in _titheMonths) {
      if (entry.month == month) return entry;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = TreasurySummary.fromContributions(
      _contributions,
      year: _year,
      month: DateTime.now().month,
    );
    final featuredMonth = _year == DateTime.now().year
        ? DateTime.now().month
        : 12;
    final featured = _month(featuredMonth);
    final filtered = _filteredContributions;
    return Scaffold(
      appBar: AppBar(
        title: const Text('My Treasury'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? _LoadError(message: _error!, onRetry: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 10, 18, 32),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 900),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _TitheCard(
                            year: _year,
                            featuredMonth: featuredMonth,
                            featured: featured,
                            months: _titheMonths,
                            onPrevious: _year <= 2000
                                ? null
                                : () => _changeYear(-1),
                            onNext: _year >= DateTime.now().year
                                ? null
                                : () => _changeYear(1),
                          ),
                          const SizedBox(height: 10),
                          FilledButton.tonalIcon(
                            onPressed: _openTithingCard,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(48),
                            ),
                            icon: const Icon(Icons.picture_as_pdf_outlined),
                            label: const Text('Export Tithing Card'),
                          ),
                          const SizedBox(height: 14),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final columns = constraints.maxWidth >= 720
                                  ? 3
                                  : constraints.maxWidth >= 480
                                  ? 2
                                  : 1;
                              const gap = 10.0;
                              final width =
                                  (constraints.maxWidth - gap * (columns - 1)) /
                                  columns;
                              final tiles = <Widget>[
                                _MiniStat(
                                  icon: Icons.account_balance_wallet_outlined,
                                  label: 'All-time verified',
                                  value: _money(summary.allTimeTotal),
                                  caption: '${summary.allTimeCount} entries',
                                ),
                                _MiniStat(
                                  icon: Icons.calendar_today_outlined,
                                  label: 'Verified in $_year',
                                  value: _money(summary.yearTotal),
                                  caption: '${summary.yearCount} entries',
                                ),
                                _MiniStat(
                                  icon: Icons.event_available_outlined,
                                  label: 'This month',
                                  value: _money(summary.monthTotal),
                                  caption: _monthName(DateTime.now().month),
                                ),
                              ];
                              return Wrap(
                                spacing: gap,
                                runSpacing: gap,
                                children: [
                                  for (final tile in tiles)
                                    SizedBox(width: width, child: tile),
                                ],
                              );
                            },
                          ),
                          const SizedBox(height: 18),
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              Text(
                                'Contribution history',
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                _money(
                                  filtered.fold<double>(
                                    0,
                                    (sum, row) => sum + row.amount,
                                  ),
                                ),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  color: theme.colorScheme.primary,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Only contributions verified by the Treasury team '
                            'are shown. A month without a verified record is '
                            'not proof that no contribution was made.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 10),
                          _HistoryControls(
                            year: _year,
                            years: _years,
                            category: _category,
                            onYear: (value) async {
                              setState(() => _year = value);
                              await _load();
                            },
                            onCategory: (value) =>
                                setState(() => _category = value),
                          ),
                          const SizedBox(height: 12),
                          if (filtered.isEmpty)
                            Card(
                              child: Padding(
                                padding: const EdgeInsets.all(20),
                                child: Column(
                                  children: [
                                    Icon(
                                      Icons.receipt_long_outlined,
                                      size: 36,
                                      color: theme.colorScheme.primary,
                                    ),
                                    const SizedBox(height: 8),
                                    Text(
                                      'No verified contributions for this filter',
                                      textAlign: TextAlign.center,
                                      style: theme.textTheme.titleSmall
                                          ?.copyWith(
                                            fontWeight: FontWeight.w800,
                                          ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'If you believe a contribution is '
                                      'missing, please visit the Treasury '
                                      'office with the receipt or reference '
                                      'number.',
                                      textAlign: TextAlign.center,
                                      style: theme.textTheme.bodySmall
                                          ?.copyWith(
                                            color: theme
                                                .colorScheme
                                                .onSurfaceVariant,
                                            height: 1.4,
                                          ),
                                    ),
                                  ],
                                ),
                              ),
                            )
                          else
                            ...filtered.map(
                              (contribution) => Card(
                                clipBehavior: Clip.antiAlias,
                                child: ListTile(
                                  onTap: () => _openReceipt(contribution),
                                  leading: CircleAvatar(
                                    child: Icon(
                                      contribution.category == 'tithe'
                                          ? Icons.volunteer_activism_outlined
                                          : Icons.receipt_long_outlined,
                                    ),
                                  ),
                                  title: Text(contribution.categoryLabel),
                                  subtitle: Text(
                                    '${_date(contribution.contributionDate)}'
                                    '  •  ${contribution.receiptNumber}',
                                  ),
                                  trailing: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        _money(contribution.amount),
                                        style: theme.textTheme.titleSmall
                                            ?.copyWith(
                                              fontWeight: FontWeight.w800,
                                            ),
                                      ),
                                      Text(
                                        'Verified',
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              color: theme.colorScheme.primary,
                                            ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }

  String _date(DateTime value) =>
      '${value.day.toString().padLeft(2, '0')}/'
      '${value.month.toString().padLeft(2, '0')}/${value.year}';

  String _money(double amount) => 'K ${amount.toStringAsFixed(2)}';

  String _monthName(int month) => const [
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
  ][month - 1];
}

class _TitheCard extends StatelessWidget {
  const _TitheCard({
    required this.year,
    required this.featuredMonth,
    required this.featured,
    required this.months,
    required this.onPrevious,
    required this.onNext,
  });

  final int year;
  final int featuredMonth;
  final TreasuryTitheMonth? featured;
  final List<TreasuryTitheMonth> months;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isVerified = featured?.isVerified == true;
    return Container(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 16),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF243B82), Color(0xFF182759)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.calendar_month_rounded,
                color: Color(0xFFE7CB86),
                size: 20,
              ),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'Tithe card',
                  style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                  ),
                ),
              ),
              IconButton(
                tooltip: 'Previous year',
                onPressed: onPrevious,
                color: Colors.white,
                icon: const Icon(Icons.chevron_left_rounded),
              ),
              Text(
                '$year',
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
              IconButton(
                tooltip: 'Next year',
                onPressed: onNext,
                color: Colors.white,
                icon: const Icon(Icons.chevron_right_rounded),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _monthName(featuredMonth),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: Colors.white70,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'K ${(featured?.total ?? 0).toStringAsFixed(2)}',
                    style: theme.textTheme.headlineSmall?.copyWith(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: isVerified
                      ? const Color(0xFFE7CB86).withValues(alpha: 0.18)
                      : Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isVerified
                          ? Icons.verified_rounded
                          : Icons.radio_button_unchecked,
                      size: 14,
                      color: isVerified
                          ? const Color(0xFFE7CB86)
                          : Colors.white70,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      isVerified ? 'Verified' : 'No verified record',
                      style: TextStyle(
                        color: isVerified
                            ? const Color(0xFFE7CB86)
                            : Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (var month = 1; month <= 12; month++)
                _TitheMonthPill(
                  month: month,
                  entry: _find(month),
                  isFeatured: month == featuredMonth,
                ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            'A month without a verified entry is not proof of '
            'non-contribution. Ask the Treasury team if a payment is missing.',
            style: theme.textTheme.bodySmall?.copyWith(
              color: Colors.white70,
              height: 1.35,
            ),
          ),
        ],
      ),
    );
  }

  TreasuryTitheMonth? _find(int month) {
    for (final entry in months) {
      if (entry.month == month) return entry;
    }
    return null;
  }

  String _monthName(int month) => const [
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
  ][month - 1];
}

class _TitheMonthPill extends StatelessWidget {
  const _TitheMonthPill({
    required this.month,
    required this.entry,
    required this.isFeatured,
  });

  final int month;
  final TreasuryTitheMonth? entry;
  final bool isFeatured;

  @override
  Widget build(BuildContext context) {
    final verified = entry?.isVerified == true;
    return Container(
      width: 52,
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: isFeatured
            ? Colors.white.withValues(alpha: 0.2)
            : Colors.white.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(10),
        border: isFeatured
            ? Border.all(color: const Color(0xFFE7CB86), width: 1.2)
            : null,
      ),
      child: Column(
        children: [
          Text(
            _label(month),
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 3),
          Icon(
            verified ? Icons.check_circle_rounded : Icons.circle_outlined,
            size: 12,
            color: verified ? const Color(0xFFE7CB86) : Colors.white38,
          ),
        ],
      ),
    );
  }

  String _label(int month) => const [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ][month - 1];
}

class _MiniStat extends StatelessWidget {
  const _MiniStat({
    required this.icon,
    required this.label,
    required this.value,
    required this.caption,
  });

  final IconData icon;
  final String label;
  final String value;
  final String caption;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon, size: 18, color: theme.colorScheme.primary),
            const SizedBox(height: 7),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 2),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
            Text(
              caption,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HistoryControls extends StatelessWidget {
  const _HistoryControls({
    required this.year,
    required this.years,
    required this.category,
    required this.onYear,
    required this.onCategory,
  });

  final int year;
  final List<int> years;
  final String category;
  final ValueChanged<int> onYear;
  final ValueChanged<String> onCategory;

  @override
  Widget build(BuildContext context) {
    final yearField = DropdownButtonFormField<int>(
      initialValue: years.contains(year) ? year : years.first,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Year'),
      items: years
          .map(
            (value) => DropdownMenuItem(
              value: value,
              child: Text(
                '$value',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          )
          .toList(),
      onChanged: (value) {
        if (value != null) onYear(value);
      },
    );
    final categoryField = DropdownButtonFormField<String>(
      initialValue: category,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Category'),
      items: [
        const DropdownMenuItem(
          value: 'all',
          child: Text(
            'All categories',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ...treasuryCategories.entries.map(
          (entry) => DropdownMenuItem(
            value: entry.key,
            child: Text(
              entry.value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
      ],
      onChanged: (value) => onCategory(value ?? 'all'),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 420) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [yearField, const SizedBox(height: 10), categoryField],
          );
        }
        return Row(
          children: [
            Expanded(child: yearField),
            const SizedBox(width: 10),
            Expanded(child: categoryField),
          ],
        );
      },
    );
  }
}

class _LoadError extends StatelessWidget {
  const _LoadError({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.info_outline_rounded, size: 38),
          const SizedBox(height: 10),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton.tonal(
            onPressed: onRetry,
            child: const Text('Try again'),
          ),
        ],
      ),
    ),
  );
}
