import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/app_error.dart';
import '../data/treasury_service.dart';
import '../domain/treasury_models.dart';
import '../domain/treasury_summary.dart';
import 'treasury_receipt_page.dart';

/// A privacy-aware, verified giving profile for one church member.
class TreasuryMemberProfilePage extends StatefulWidget {
  const TreasuryMemberProfilePage({
    required this.client,
    required this.member,
    super.key,
  });

  final SupabaseClient client;
  final TreasuryMember member;

  @override
  State<TreasuryMemberProfilePage> createState() =>
      _TreasuryMemberProfilePageState();
}

class _TreasuryMemberProfilePageState extends State<TreasuryMemberProfilePage> {
  late final TreasuryService _service;
  bool _loading = true;
  String? _error;
  List<TreasuryContribution> _contributions = const [];
  TreasuryContributionTotals? _totals;
  int? _totalsYear;
  int _year = DateTime.now().year;
  String _category = 'all';
  String _query = '';

  @override
  void initState() {
    super.initState();
    _service = TreasuryService(client: widget.client);
    unawaited(_load());
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final rows = await _service.getMemberContributionHistory(
        memberDeviceId: widget.member.deviceId,
      );
      if (!mounted) return;
      final summary = TreasurySummary.fromContributions(
        rows,
        year: _year,
        month: DateTime.now().month,
      );
      if (summary.yearlyTotals.isNotEmpty &&
          !summary.yearlyTotals.containsKey(_year)) {
        final years = summary.years;
        if (years.isNotEmpty) _year = years.first;
      }
      setState(() {
        _contributions = rows;
        _totals = null;
        _totalsYear = null;
        _loading = false;
      });
      await _loadTotals(_year);
    } catch (error, stackTrace) {
      logAppError('Load member giving profile', error, stackTrace);
      _fail(friendlyErrorMessage(error));
    }
  }

  /// Loads the live headline totals for [year].
  ///
  /// A failure here does not break the profile: verified history remains the
  /// authoritative fallback, and a missing month is never treated as proof of
  /// non-contribution.
  Future<void> _loadTotals(int year) async {
    try {
      final totals = await _service.getMemberContributionSummary(
        memberDeviceId: widget.member.deviceId,
        year: year,
      );
      if (!mounted || _year != year) return;
      setState(() {
        _totals = totals;
        _totalsYear = year;
      });
    } catch (_) {
      if (!mounted || _year != year) return;
      setState(() {
        _totals = null;
        _totalsYear = year;
      });
    }
  }

  TreasurySummary _summaryFor(int year) {
    final base = TreasurySummary.fromContributions(
      _contributions,
      year: year,
      month: DateTime.now().month,
    );
    final totals = _totalsYear == year ? _totals : null;
    if (totals == null) return base;
    return TreasurySummary(
      year: base.year,
      month: base.month,
      allTimeTotal: totals.allTimeTotal ?? base.allTimeTotal,
      allTimeCount: totals.allTimeCount ?? base.allTimeCount,
      yearTotal: totals.yearTotal ?? base.yearTotal,
      yearCount: totals.yearCount ?? base.yearCount,
      // "This month" stays derived from verified history so a summary for a
      // past year cannot mislabel an unrelated month.
      monthTotal: base.monthTotal,
      monthCount: base.monthCount,
      categoryTotals: base.categoryTotals,
      monthlyTotals: base.monthlyTotals,
      yearlyTotals: base.yearlyTotals,
    );
  }

  void _fail(String message) {
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = message;
    });
  }

  List<int> get _years {
    final years = <int>{
      DateTime.now().year,
      ..._contributions.map((row) => row.contributionDate.year),
    }.toList()..sort((a, b) => b.compareTo(a));
    return years;
  }

  List<TreasuryContribution> get _filtered {
    final query = _query.trim().toLowerCase();
    return _contributions
        .where((row) {
          if (row.contributionDate.year != _year) return false;
          if (_category != 'all' && row.category != _category) return false;
          if (query.isEmpty) return true;
          return '${row.receiptNumber} ${row.categoryLabel} ${row.paymentMethodLabel}'
              .toLowerCase()
              .contains(query);
        })
        .toList(growable: false);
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
      logAppError('Open profile receipt', error, stackTrace);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(friendlyErrorMessage(error))));
    }
  }

  void _selectYear(int value) {
    if (value == _year) return;
    setState(() => _year = value);
    unawaited(_loadTotals(value));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final summary = _summaryFor(_year);
    final filtered = _filtered;
    final filteredTotal = filtered.fold<double>(
      0,
      (sum, row) => sum + row.amount,
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Member giving profile'),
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
          ? _ProfileError(message: _error!, onRetry: _load)
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 32),
                children: [
                  Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 1080),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          _ProfileHeader(member: widget.member),
                          const SizedBox(height: 16),
                          LayoutBuilder(
                            builder: (context, constraints) {
                              final columns = constraints.maxWidth >= 880
                                  ? 3
                                  : constraints.maxWidth >= 520
                                  ? 2
                                  : 1;
                              const gap = 12.0;
                              final width =
                                  (constraints.maxWidth - gap * (columns - 1)) /
                                  columns;
                              final tiles = <Widget>[
                                _ProfileStat(
                                  icon: Icons.account_balance_wallet_outlined,
                                  label: 'All-time verified',
                                  value: _money(summary.allTimeTotal),
                                  caption:
                                      '${summary.allTimeCount} verified '
                                      '${summary.allTimeCount == 1 ? 'entry' : 'entries'}',
                                ),
                                _ProfileStat(
                                  icon: Icons.calendar_today_outlined,
                                  label: 'Verified in $_year',
                                  value: _money(summary.yearTotal),
                                  caption: '${summary.yearCount} entries',
                                ),
                                _ProfileStat(
                                  icon: Icons.event_available_outlined,
                                  label: 'This month',
                                  value: _money(summary.monthTotal),
                                  caption:
                                      '${_monthName(DateTime.now().month)} '
                                      '· ${summary.monthCount} entries',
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
                          const SizedBox(height: 14),
                          _YearSelector(
                            year: _year,
                            years: _years,
                            onChanged: _selectYear,
                          ),
                          const SizedBox(height: 18),
                          Text(
                            'Giving by category · $_year',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 8),
                          _CategoryBars(summary: summary),
                          const SizedBox(height: 18),
                          Text(
                            'Monthly trend · $_year',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(
                                14,
                                16,
                                14,
                                10,
                              ),
                              child: _MonthlyBars(
                                values: summary.monthlyTotals,
                              ),
                            ),
                          ),
                          const SizedBox(height: 18),
                          Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 8,
                            runSpacing: 4,
                            children: [
                              Text(
                                'Verified history',
                                style: theme.textTheme.titleLarge?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                _money(filteredTotal),
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w900,
                                  color: theme.colorScheme.primary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Only verified ledger entries are shown. A month '
                            'without a verified record is not proof that no '
                            'contribution was made.',
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSurfaceVariant,
                              height: 1.4,
                            ),
                          ),
                          const SizedBox(height: 12),
                          _HistoryFilters(
                            query: (value) => setState(() => _query = value),
                            category: _category,
                            onCategory: (value) =>
                                setState(() => _category = value),
                          ),
                          const SizedBox(height: 12),
                          if (filtered.isEmpty)
                            const _ProfileEmpty()
                          else
                            ...filtered.map(
                              (row) => _ContributionRow(
                                contribution: row,
                                onTap: () => _openReceipt(row),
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

class _ProfileHeader extends StatelessWidget {
  const _ProfileHeader({required this.member});

  final TreasuryMember member;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF243B82), Color(0xFF182759)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(22),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 30,
            backgroundColor: Colors.white.withValues(alpha: 0.16),
            child: Text(
              member.initials,
              style: theme.textTheme.titleLarge?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w900,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  member.name,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: Colors.white,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  [
                    'Section ${member.section}',
                    if (member.phone != null) member.phone!,
                  ].join(' · '),
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: Colors.white70,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    _HeaderChip(
                      icon: Icons.verified_outlined,
                      label: 'Verified giving profile',
                    ),
                    if (member.hasLinkedIdentity)
                      const _HeaderChip(
                        icon: Icons.link_rounded,
                        label: 'Linked app account',
                      ),
                    if (member.treasuryRole != null)
                      _HeaderChip(
                        icon: Icons.verified_user_outlined,
                        label:
                            'Treasury · ${member.treasuryRoleLabel}'
                            '${member.treasuryActive ? '' : ' (inactive)'}',
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _HeaderChip extends StatelessWidget {
  const _HeaderChip({required this.icon, required this.label});

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.13),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: const Color(0xFFE7CB86)),
        const SizedBox(width: 5),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    ),
  );
}

class _ProfileStat extends StatelessWidget {
  const _ProfileStat({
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
        padding: const EdgeInsets.all(15),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(icon, size: 18, color: theme.colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 2),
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

class _YearSelector extends StatelessWidget {
  const _YearSelector({
    required this.year,
    required this.years,
    required this.onChanged,
  });

  final int year;
  final List<int> years;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Text(
        'Year',
        style: Theme.of(context).textTheme.bodySmall
            ?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
      const SizedBox(width: 10),
      DropdownButton<int>(
        value: years.contains(year) ? year : years.first,
        underline: const SizedBox.shrink(),
        items: years
            .map(
              (value) => DropdownMenuItem(value: value, child: Text('$value')),
            )
            .toList(),
        onChanged: (value) {
          if (value != null) onChanged(value);
        },
      ),
    ],
  );
}

class _CategoryBars extends StatelessWidget {
  const _CategoryBars({required this.summary});

  final TreasurySummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final rows = [
      for (final entry in treasuryCategories.entries)
        (entry.value, summary.categoryTotal(entry.key)),
    ];
    final max = rows.fold<double>(
      0,
      (value, row) => row.$2 > value ? row.$2 : value,
    );
    if (max <= 0) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'No verified category totals for ${summary.year}.',
            style: theme.textTheme.bodySmall,
          ),
        ),
      );
    }
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final narrow = constraints.maxWidth < 360;
            return Column(
              children: [
                for (var i = 0; i < rows.length; i++) ...[
                  if (i > 0) const SizedBox(height: 10),
                  if (narrow)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                rows[i].$1,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'K ${rows[i].$2.toStringAsFixed(2)}',
                              style: theme.textTheme.labelSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: LinearProgressIndicator(
                            value: rows[i].$2 / max,
                            minHeight: 9,
                            backgroundColor:
                                theme.colorScheme.surfaceContainerHighest,
                          ),
                        ),
                      ],
                    )
                  else
                    Row(
                      children: [
                        SizedBox(
                          width: 120,
                          child: Text(
                            rows[i].$1,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: LinearProgressIndicator(
                              value: rows[i].$2 / max,
                              minHeight: 9,
                              backgroundColor:
                                  theme.colorScheme.surfaceContainerHighest,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        SizedBox(
                          width: 104,
                          child: Text(
                            'K ${rows[i].$2.toStringAsFixed(2)}',
                            textAlign: TextAlign.right,
                            style: theme.textTheme.labelSmall?.copyWith(
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _MonthlyBars extends StatelessWidget {
  const _MonthlyBars({required this.values});

  final List<double> values;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final max = values.fold<double>(
      0,
      (value, item) => item > value ? item : value,
    );
    const labels = ['J', 'F', 'M', 'A', 'M', 'J', 'J', 'A', 'S', 'O', 'N', 'D'];
    return SizedBox(
      height: 150,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < 12; i++)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 3),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    Expanded(
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: FractionallySizedBox(
                          heightFactor: max <= 0 ? 0.02 : values[i] / max,
                          widthFactor: 0.6,
                          child: Container(
                            decoration: BoxDecoration(
                              color: values[i] > 0
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.surfaceContainerHighest,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(5),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      labels[i],
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _HistoryFilters extends StatelessWidget {
  const _HistoryFilters({
    required this.query,
    required this.category,
    required this.onCategory,
  });

  final ValueChanged<String> query;
  final String category;
  final ValueChanged<String> onCategory;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final search = TextField(
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search_rounded),
          labelText: 'Search receipt or payment method',
        ),
        onChanged: query,
      );
      final dropdown = DropdownButtonFormField<String>(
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
      if (constraints.maxWidth < 540) {
        return Column(children: [search, const SizedBox(height: 10), dropdown]);
      }
      return Row(
        children: [
          Expanded(flex: 2, child: search),
          const SizedBox(width: 10),
          Expanded(child: dropdown),
        ],
      );
    },
  );
}

class _ContributionRow extends StatelessWidget {
  const _ContributionRow({required this.contribution, required this.onTap});

  final TreasuryContribution contribution;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        onTap: onTap,
        leading: CircleAvatar(
          child: Icon(
            contribution.category == 'tithe'
                ? Icons.volunteer_activism_outlined
                : Icons.receipt_long_outlined,
          ),
        ),
        title: Text(contribution.categoryLabel),
        subtitle: Text(
          '${_date(contribution.contributionDate)} · '
          '${contribution.receiptNumber} · '
          '${contribution.paymentMethodLabel}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              'K ${contribution.amount.toStringAsFixed(2)}',
              style: theme.textTheme.labelLarge?.copyWith(
                fontWeight: FontWeight.w900,
              ),
            ),
            Text(
              'Verified',
              style: theme.textTheme.labelSmall?.copyWith(
                color: theme.colorScheme.primary,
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
}

class _ProfileEmpty extends StatelessWidget {
  const _ProfileEmpty();

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(22),
      child: Column(
        children: [
          Icon(
            Icons.receipt_long_outlined,
            size: 36,
            color: Theme.of(context).colorScheme.primary,
          ),
          const SizedBox(height: 8),
          Text(
            'No verified contributions for this filter',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleSmall
                ?.copyWith(fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(
            'A month or year without a verified record is not proof that no '
            'contribution was made. Contact the Treasury team if a receipt is '
            'missing.',
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              height: 1.4,
            ),
          ),
        ],
      ),
    ),
  );
}

class _ProfileError extends StatelessWidget {
  const _ProfileError({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(26),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.cloud_off_rounded, size: 40),
          const SizedBox(height: 10),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 14),
          FilledButton.tonal(
            onPressed: onRetry,
            child: const Text('Try again'),
          ),
        ],
      ),
    ),
  );
}
