import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/app_error.dart';
import '../data/treasury_service.dart';
import '../domain/treasury_models.dart';
import '../domain/treasury_summary.dart';
import 'treasury_member_profile_page.dart';
import 'treasury_receipt_page.dart';

class TreasuryDashboardPage extends StatefulWidget {
  const TreasuryDashboardPage({
    required this.client,
    this.signOutOnLeave = true,
    super.key,
  });

  final SupabaseClient client;

  /// When the workspace is opened with the main member session, closing it must
  /// return to the member app without destroying that session.
  final bool signOutOnLeave;

  @override
  State<TreasuryDashboardPage> createState() => _TreasuryDashboardPageState();
}

class _TreasuryDashboardPageState extends State<TreasuryDashboardPage> {
  late final TreasuryService _service;
  bool _loading = true;
  bool _actionBusy = false;
  String? _error;
  TreasuryOfficer? _officer;
  List<TreasuryMember> _members = const [];
  List<TreasuryContribution> _contributions = const [];
  List<TreasuryOfficer> _officers = const [];
  int _destination = 0;

  String _memberQuery = '';
  String _recordQuery = '';
  String _recordCategory = 'all';
  int _recordYear = 0;
  int _reportYear = DateTime.now().year;
  String _personnelQuery = '';

  bool get _isTreasurer => _officer?.role == 'treasurer';
  SupabaseClient get _client => widget.client;

  List<_Destination> get _destinations => [
    const _Destination(
      'Overview',
      Icons.dashboard_outlined,
      Icons.dashboard_rounded,
    ),
    const _Destination(
      'Members',
      Icons.groups_2_outlined,
      Icons.groups_2_rounded,
    ),
    const _Destination(
      'Records',
      Icons.receipt_long_outlined,
      Icons.receipt_long_rounded,
    ),
    const _Destination(
      'Reports',
      Icons.insights_outlined,
      Icons.insights_rounded,
    ),
    if (_isTreasurer)
      const _Destination(
        'Personnel',
        Icons.manage_accounts_outlined,
        Icons.manage_accounts_rounded,
      ),
  ];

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
      final officer = await _service.currentOfficer();
      if (officer == null) {
        throw const AppMessageException(
          'This account does not have active Treasury permissions.',
        );
      }
      final results = await Future.wait([
        _service.listMembers(),
        _service.listContributions(),
        if (officer.role == 'treasurer') _service.listOfficers(),
      ]);
      if (!mounted) return;
      final officers = officer.role == 'treasurer'
          ? results[2] as List<TreasuryOfficer>
          : const <TreasuryOfficer>[];
      final summaries = TreasurySummary.fromContributions(
        results[1] as List<TreasuryContribution>,
        year: _reportYear,
        month: DateTime.now().month,
      );
      final availableYears = <int>{
        DateTime.now().year,
        ...summaries.years,
      }.toList()..sort((a, b) => b.compareTo(a));
      setState(() {
        _officer = officer;
        _members = results[0] as List<TreasuryMember>;
        _contributions = results[1] as List<TreasuryContribution>;
        _officers = officers;
        if (!availableYears.contains(_reportYear)) {
          _reportYear = availableYears.first;
        }
        _destination = _destination.clamp(
          0,
          (officer.role == 'treasurer' ? 5 : 4) - 1,
        );
        _loading = false;
      });
    } catch (error, stackTrace) {
      logAppError('Load Treasury workspace', error, stackTrace);
      _setLoadError(friendlyErrorMessage(error));
    }
  }

  void _setLoadError(String message) {
    if (!mounted) return;
    setState(() {
      _loading = false;
      _error = message;
    });
  }

  Future<void> _leaveWorkspace() async {
    if (_actionBusy) return;
    try {
      if (widget.signOutOnLeave) {
        await _client.auth.signOut();
      }
      if (mounted) Navigator.of(context).pop();
    } catch (error, stackTrace) {
      logAppError('Leave Treasury workspace', error, stackTrace);
      if (!mounted) return;
      _showMessage(friendlyErrorMessage(error), isError: true);
    }
  }

  void _showMessage(String message, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError ? Theme.of(context).colorScheme.error : null,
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
      logAppError('Open Treasury receipt', error, stackTrace);
      _showMessage(friendlyErrorMessage(error), isError: true);
    }
  }

  Future<void> _openMemberProfile(TreasuryMember member) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            TreasuryMemberProfilePage(client: _client, member: member),
      ),
    );
  }

  Future<void> _recordContribution(TreasuryMember member) async {
    if (_actionBusy) return;
    final result = await showDialog<_ContributionDraft>(
      context: context,
      builder: (_) => _ContributionDialog(memberName: member.name),
    );
    if (result == null || !mounted) return;
    setState(() => _actionBusy = true);
    try {
      final recorded = await _service.recordManualContribution(
        memberDeviceId: member.deviceId,
        category: result.category,
        amount: result.amount,
        paymentMethod: result.paymentMethod,
        contributionDate: result.date,
        titheYear: result.category == 'tithe' ? result.titheYear : null,
        titheMonth: result.category == 'tithe' ? result.titheMonth : null,
      );
      if (!mounted) return;
      _showMessage(
        'Verified contribution recorded for ${member.name}: '
        '${recorded.receiptNumber}',
      );
      await _load();
    } catch (error, stackTrace) {
      logAppError('Record contribution', error, stackTrace);
      _showMessage(friendlyErrorMessage(error), isError: true);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  TreasuryMember? _memberFor(String deviceId) {
    for (final member in _members) {
      if (member.deviceId == deviceId) return member;
    }
    return null;
  }

  List<int> get _contributionYears {
    final years = <int>{
      DateTime.now().year,
      ..._contributions.map((row) => row.contributionDate.year),
    }.toList()..sort((a, b) => b.compareTo(a));
    return years;
  }

  List<TreasuryContribution> get _filteredContributions {
    final query = _recordQuery.trim().toLowerCase();
    return _contributions
        .where((row) {
          if (_recordCategory != 'all' && row.category != _recordCategory) {
            return false;
          }
          if (_recordYear != 0 && row.contributionDate.year != _recordYear) {
            return false;
          }
          if (query.isEmpty) return true;
          final member = _memberFor(row.memberDeviceId);
          final haystack =
              '${member?.name ?? ''} ${row.receiptNumber} '
                      '${row.categoryLabel} ${member?.section ?? ''}'
                  .toLowerCase();
          return haystack.contains(query);
        })
        .toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final officer = _officer;
    final destinations = _destinations;
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final theme = Theme.of(context);
    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_leaveWorkspace());
      },
      child: Scaffold(
        appBar: AppBar(
          automaticallyImplyLeading: false,
          title: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('RCZ Kanyama'),
              Text(
                officer == null
                    ? 'Treasury workspace'
                    : '${officer.roleLabel} workspace',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          actions: [
            IconButton(
              tooltip: 'Refresh',
              onPressed: _loading ? null : _load,
              icon: const Icon(Icons.refresh_rounded),
            ),
            IconButton(
              tooltip: widget.signOutOnLeave
                  ? 'Sign out of Treasury'
                  : 'Close Treasury workspace',
              onPressed: _leaveWorkspace,
              icon: Icon(
                widget.signOutOnLeave
                    ? Icons.logout_rounded
                    : Icons.close_rounded,
              ),
            ),
          ],
          bottom: _loading
              ? const PreferredSize(
                  preferredSize: Size.fromHeight(2),
                  child: LinearProgressIndicator(minHeight: 2),
                )
              : null,
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
            ? _ErrorBody(
                message: _error!,
                onRetry: _load,
                onLeave: _leaveWorkspace,
              )
            : wide
            ? Row(
                children: [
                  NavigationRail(
                    selectedIndex: _destination,
                    onDestinationSelected: (index) =>
                        setState(() => _destination = index),
                    labelType: NavigationRailLabelType.all,
                    destinations: [
                      for (final destination in destinations)
                        NavigationRailDestination(
                          icon: Icon(destination.icon),
                          selectedIcon: Icon(destination.selectedIcon),
                          label: Text(destination.label),
                        ),
                    ],
                  ),
                  VerticalDivider(
                    width: 1,
                    color: theme.colorScheme.outlineVariant,
                  ),
                  Expanded(child: _buildDestination()),
                ],
              )
            : _buildDestination(),
        bottomNavigationBar: wide || _loading || _error != null
            ? null
            : NavigationBar(
                selectedIndex: _destination,
                onDestinationSelected: (index) =>
                    setState(() => _destination = index),
                destinations: [
                  for (final destination in destinations)
                    NavigationDestination(
                      icon: Icon(destination.icon),
                      selectedIcon: Icon(destination.selectedIcon),
                      label: destination.label,
                    ),
                ],
              ),
      ),
    );
  }

  Widget _buildDestination() {
    switch (_destination) {
      case 0:
        return _buildOverview();
      case 1:
        return _buildMembers();
      case 2:
        return _buildRecords();
      case 3:
        return _buildReports();
      case 4:
        return _isTreasurer ? _buildPersonnel() : _buildOverview();
      default:
        return _buildOverview();
    }
  }

  Widget _paddedPage(List<Widget> children, {double maxWidth = 1180}) =>
      RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 18, 18, 32),
          children: [
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: maxWidth),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: children,
                ),
              ),
            ),
          ],
        ),
      );

  Widget _buildOverview() {
    final officer = _officer!;
    final now = DateTime.now();
    final summary = TreasurySummary.fromContributions(
      _contributions,
      year: now.year,
      month: now.month,
    );
    return _paddedPage([
      _WelcomeCard(
        officer: officer,
        onOpenMembers: () => setState(() => _destination = 1),
        onOpenRecords: () => setState(() => _destination = 2),
      ),
      const SizedBox(height: 18),
      _SectionHeader(
        title: 'Verified position',
        subtitle:
            'Only contributions already received and verified in the Treasury '
            'ledger are included.',
      ),
      const SizedBox(height: 12),
      LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= 960
              ? 4
              : constraints.maxWidth >= 560
              ? 2
              : 1;
          const gap = 12.0;
          final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
          final tiles = <Widget>[
            _StatTile(
              icon: Icons.account_balance_wallet_outlined,
              label: 'Verified total',
              value: _money(summary.allTimeTotal),
              caption: '${summary.allTimeCount} ledger entries',
            ),
            _StatTile(
              icon: Icons.calendar_today_outlined,
              label: 'This year',
              value: _money(summary.yearTotal),
              caption: '${summary.yearCount} entries in ${now.year}',
            ),
            _StatTile(
              icon: Icons.event_available_outlined,
              label: 'This month',
              value: _money(summary.monthTotal),
              caption:
                  '${summary.monthCount} entries in ${_monthName(now.month)}',
            ),
            _StatTile(
              icon: Icons.groups_2_outlined,
              label: 'Members served',
              value: '${_members.length}',
              caption: _isTreasurer
                  ? 'Across all sections'
                  : 'Section ${officer.section ?? '—'}',
            ),
          ];
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final tile in tiles) SizedBox(width: width, child: tile),
            ],
          );
        },
      ),
      const SizedBox(height: 18),
      _SectionHeader(
        title: 'Giving by category · ${now.year}',
        subtitle: 'Verified category totals for the current year.',
      ),
      const SizedBox(height: 12),
      _CategoryBreakdown(summary: summary),
      const SizedBox(height: 18),
      _SectionHeader(
        title: 'Recent verified contributions',
        subtitle: 'Open any entry to view its official receipt.',
        trailing: TextButton(
          onPressed: () => setState(() => _destination = 2),
          child: const Text('View all'),
        ),
      ),
      const SizedBox(height: 10),
      if (_contributions.isEmpty)
        const _EmptyState(
          icon: Icons.receipt_long_outlined,
          title: 'No verified contributions yet',
          message: 'Verified entries recorded by the Treasury team will appear here.',
        )
      else
        ..._contributions.take(5).map(_contributionCard),
    ]);
  }

  Widget _buildMembers() {
    final query = _memberQuery.trim().toLowerCase();
    final filtered = _members
        .where((member) {
          if (query.isEmpty) return true;
          return member.name.toLowerCase().contains(query) ||
              member.section.toLowerCase().contains(query) ||
              (member.phone?.toLowerCase().contains(query) ?? false);
        })
        .toList(growable: false);

    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 32),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SectionHeader(
                    title: 'Member directory',
                    subtitle: _isTreasurer
                        ? 'Search the congregation by name, phone number or '
                              'section, then open a verified giving profile.'
                        : 'Members in your assigned section. Search by name, '
                              'phone number or section.',
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search_rounded),
                      labelText: 'Search name, phone or section',
                    ),
                    onChanged: (value) => setState(() => _memberQuery = value),
                  ),
                  const SizedBox(height: 12),
                  if (filtered.isEmpty)
                    const _EmptyState(
                      icon: Icons.person_search_outlined,
                      title: 'No members matched',
                      message: 'Try a different name, phone number or section.',
                    )
                  else
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final twoColumns = constraints.maxWidth >= 900;
                        final width = twoColumns
                            ? (constraints.maxWidth - 12) / 2
                            : constraints.maxWidth;
                        return Wrap(
                          spacing: 12,
                          runSpacing: 12,
                          children: [
                            for (final member in filtered)
                              SizedBox(
                                width: width,
                                child: _MemberCard(
                                  member: member,
                                  onTap: () => _openMemberProfile(member),
                                  onRecord: () => _recordContribution(member),
                                ),
                              ),
                          ],
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRecords() {
    final filtered = _filteredContributions;
    final total = filtered.fold<double>(0, (sum, row) => sum + row.amount);
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(18, 18, 18, 32),
        children: [
          Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1180),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SectionHeader(
                    title: 'Contribution records',
                    subtitle:
                        'Every entry below is verified and immutable. Use the '
                        'filters to work through the ledger.',
                  ),
                  const SizedBox(height: 12),
                  _recordFilters(),
                  const SizedBox(height: 12),
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Row(
                        children: [
                          Icon(
                            Icons.verified_outlined,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              '${filtered.length} matching '
                              '${filtered.length == 1 ? 'entry' : 'entries'}',
                              style: Theme.of(context).textTheme.bodyMedium,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              _money(total),
                              textAlign: TextAlign.end,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w900),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (filtered.isEmpty)
                    const _EmptyState(
                      icon: Icons.filter_alt_off_outlined,
                      title: 'No entries matched',
                      message:
                          'Adjust the search, category or year to see verified '
                          'records.',
                    )
                  else
                    ...filtered.map(_contributionCard),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _recordFilters() => LayoutBuilder(
    builder: (context, constraints) {
      final search = TextField(
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search_rounded),
          labelText: 'Search member, receipt or section',
        ),
        onChanged: (value) => setState(() => _recordQuery = value),
      );
      final category = DropdownButtonFormField<String>(
        initialValue: _recordCategory,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Category'),
        items: [
          const DropdownMenuItem(value: 'all', child: Text('All categories')),
          ...treasuryCategories.entries.map(
            (entry) =>
                DropdownMenuItem(value: entry.key, child: Text(entry.value)),
          ),
        ],
        onChanged: (value) => setState(() => _recordCategory = value ?? 'all'),
      );
      final year = DropdownButtonFormField<int>(
        initialValue: _recordYear,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Year'),
        items: [
          const DropdownMenuItem(value: 0, child: Text('All years')),
          ..._contributionYears.map(
            (value) => DropdownMenuItem(value: value, child: Text('$value')),
          ),
        ],
        onChanged: (value) => setState(() => _recordYear = value ?? 0),
      );
      if (constraints.maxWidth < 640) {
        return Column(
          children: [
            search,
            const SizedBox(height: 10),
            Row(
              children: [
                Expanded(child: category),
                const SizedBox(width: 10),
                Expanded(child: year),
              ],
            ),
          ],
        );
      }
      return Row(
        children: [
          Expanded(flex: 2, child: search),
          const SizedBox(width: 10),
          Expanded(child: category),
          const SizedBox(width: 10),
          Expanded(child: year),
        ],
      );
    },
  );

  Widget _buildReports() {
    final summary = TreasurySummary.fromContributions(
      _contributions,
      year: _reportYear,
      month: DateTime.now().month,
    );
    final years = _contributionYears;
    final average = summary.yearCount == 0
        ? 0.0
        : summary.yearTotal / summary.yearCount;
    final activeMonths = summary.monthlyTotals
        .where((value) => value > 0)
        .length;
    final memberTotals = <String, double>{};
    for (final row in _contributions) {
      if (row.contributionDate.year != _reportYear) continue;
      memberTotals[row.memberDeviceId] =
          (memberTotals[row.memberDeviceId] ?? 0) + row.amount;
    }
    final topMembers = memberTotals.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));

    final reportHeader = const _SectionHeader(
      title: 'Treasury reports',
      subtitle:
          'Verified giving summaries derived directly from the '
          'immutable ledger.',
    );
    final reportYearField = DropdownButtonFormField<int>(
      initialValue: years.contains(_reportYear) ? _reportYear : years.first,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Report year'),
      items: years
          .map((value) => DropdownMenuItem(value: value, child: Text('$value')))
          .toList(),
      onChanged: (value) => setState(() => _reportYear = value ?? _reportYear),
    );

    return _paddedPage([
      LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 420) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                reportHeader,
                const SizedBox(height: 10),
                reportYearField,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: reportHeader),
              const SizedBox(width: 12),
              SizedBox(width: 132, child: reportYearField),
            ],
          );
        },
      ),
      const SizedBox(height: 12),
      LayoutBuilder(
        builder: (context, constraints) {
          final columns = constraints.maxWidth >= 900
              ? 4
              : constraints.maxWidth >= 560
              ? 2
              : 1;
          const gap = 12.0;
          final width = (constraints.maxWidth - gap * (columns - 1)) / columns;
          final tiles = <Widget>[
            _StatTile(
              icon: Icons.account_balance_wallet_outlined,
              label: 'Verified total',
              value: _money(summary.yearTotal),
              caption: '${summary.yearCount} entries in $_reportYear',
            ),
            _StatTile(
              icon: Icons.receipt_long_outlined,
              label: 'Average entry',
              value: _money(average),
              caption: 'Per verified contribution',
            ),
            _StatTile(
              icon: Icons.event_available_outlined,
              label: 'Active months',
              value: '$activeMonths / 12',
              caption: 'Months with a verified entry',
            ),
            _StatTile(
              icon: Icons.groups_2_outlined,
              label: 'Contributing members',
              value: '${memberTotals.length}',
              caption: 'With verified giving in $_reportYear',
            ),
          ];
          return Wrap(
            spacing: gap,
            runSpacing: gap,
            children: [
              for (final tile in tiles) SizedBox(width: width, child: tile),
            ],
          );
        },
      ),
      const SizedBox(height: 18),
      _SectionHeader(
        title: 'Category breakdown · $_reportYear',
        subtitle: 'Verified totals by contribution category.',
      ),
      const SizedBox(height: 12),
      _CategoryBreakdown(summary: summary),
      const SizedBox(height: 18),
      _SectionHeader(
        title: 'Monthly trend · $_reportYear',
        subtitle: 'Verified totals for each month of the year.',
      ),
      const SizedBox(height: 12),
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 12),
          child: _MonthlyTrend(values: summary.monthlyTotals),
        ),
      ),
      const SizedBox(height: 18),
      _SectionHeader(
        title: 'Members with verified giving',
        subtitle:
            'Highest verified totals for $_reportYear in your permitted '
            'sections.',
      ),
      const SizedBox(height: 12),
      if (topMembers.isEmpty)
        const _EmptyState(
          icon: Icons.insights_outlined,
          title: 'No verified giving for this year',
          message:
              'Choose another year or record verified contributions first.',
        )
      else
        Card(
          child: Column(
            children: [
              for (final entry in topMembers.take(8))
                _TopMemberRow(
                  name: _memberFor(entry.key)?.name ?? 'Member',
                  section: _memberFor(entry.key)?.section,
                  amount: entry.value,
                ),
            ],
          ),
        ),
    ]);
  }

  Widget _buildPersonnel() {
    if (!_isTreasurer) return _buildOverview();
    final query = _personnelQuery.trim().toLowerCase();
    final filtered = _officers
        .where((officer) {
          if (query.isEmpty) return true;
          return officer.displayName.toLowerCase().contains(query) ||
              officer.roleLabel.toLowerCase().contains(query) ||
              (officer.section?.toLowerCase().contains(query) ?? false);
        })
        .toList(growable: false);
    final activeCount = _officers.where((officer) => officer.isActive).length;

    final header = _SectionHeader(
      title: 'Treasury personnel',
      subtitle:
          '$activeCount active '
          '${activeCount == 1 ? 'officer' : 'officers'}. Access is '
          'assigned only to members with a verified linked app '
          'account.',
    );
    final assignButton = FilledButton.icon(
      onPressed: _actionBusy ? null : _assignOfficer,
      icon: const Icon(Icons.person_add_alt_1_rounded),
      label: const Text('Assign'),
    );

    return _paddedPage([
      LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 480) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [header, const SizedBox(height: 10), assignButton],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: header),
              const SizedBox(width: 12),
              assignButton,
            ],
          );
        },
      ),
      const SizedBox(height: 12),
      const _InfoBanner(
        icon: Icons.link_rounded,
        title: 'Linked member accounts',
        message:
            'Treasury access is connected to the member’s verified app '
            'identity. Members without a linked account cannot be assigned '
            'until their membership is verified and linked by the Secretariat.',
      ),
      const SizedBox(height: 12),
      TextField(
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.search_rounded),
          labelText: 'Search officer, role or section',
        ),
        onChanged: (value) => setState(() => _personnelQuery = value),
      ),
      const SizedBox(height: 12),
      if (filtered.isEmpty)
        const _EmptyState(
          icon: Icons.manage_accounts_outlined,
          title: 'No personnel matched',
          message: 'Try a different officer name, role or section.',
        )
      else
        ...filtered.map(
          (officer) => _OfficerCard(
            officer: officer,
            isSelf: officer.userId == _officer!.userId,
            busy: _actionBusy,
            onDeactivate: officer.role == 'treasurer' || !officer.isActive
                ? null
                : () => _deactivateOfficer(officer),
          ),
        ),
    ]);
  }

  Future<void> _assignOfficer() async {
    if (!_isTreasurer || _actionBusy) return;
    final assignment = await showDialog<_OfficerAssignment>(
      context: context,
      builder: (_) => _AssignOfficerDialog(members: _members),
    );
    if (assignment == null || !mounted) return;
    TreasuryMember? selected;
    for (final member in _members) {
      if (member.deviceId == assignment.memberDeviceId) {
        selected = member;
        break;
      }
    }
    if (selected?.hasActiveTreasuryRole == true) {
      _showMessage(
        '${assignment.displayName} already has active Treasury access as '
        '${selected!.treasuryRoleLabel}. Deactivate the existing assignment '
        'before assigning a different role.',
        isError: true,
      );
      return;
    }
    final warning = selected?.treasuryRole == null
        ? null
        : 'This member has an inactive Treasury assignment. Assigning now '
              'will reactivate access with the selected role.';
    final sectionNote = assignment.role == 'atumiki' && selected != null
        ? ' for section ${selected.section}'
        : '';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Confirm Treasury assignment'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Assign ${assignment.displayName} as '
              '${treasuryRoles[assignment.role]}$sectionNote?',
            ),
            if (warning != null) ...[
              const SizedBox(height: 10),
              Text(
                warning,
                style: TextStyle(
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Assign access'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _runAction(
      () => _service.assignMemberOfficer(
        memberDeviceId: assignment.memberDeviceId,
        role: assignment.role,
      ),
      'Treasury access assigned to ${assignment.displayName}.',
    );
  }

  Future<void> _deactivateOfficer(TreasuryOfficer officer) async {
    if (_actionBusy) return;
    final reason = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        final controller = TextEditingController();
        return AlertDialog(
          title: const Text('Deactivate Treasury access'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Remove Treasury access for ${officer.displayName} '
                '(${officer.roleLabel})? Verified financial history is kept '
                'intact.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: controller,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Reason (required)',
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                foregroundColor: Theme.of(context).colorScheme.onError,
              ),
              onPressed: () {
                final reason = controller.text.trim();
                if (reason.isEmpty) return;
                Navigator.pop(dialogContext, reason);
              },
              child: const Text('Deactivate'),
            ),
          ],
        );
      },
    );
    if (reason == null || reason.isEmpty || !mounted) return;
    await _runAction(
      () => _service.deactivateOfficer(userId: officer.userId, reason: reason),
      'Treasury access deactivated for ${officer.displayName}.',
    );
  }

  Future<void> _runAction(
    Future<void> Function() action,
    String success,
  ) async {
    setState(() => _actionBusy = true);
    try {
      await action();
      if (!mounted) return;
      _showMessage(success);
      await _load();
    } catch (error, stackTrace) {
      logAppError('Treasury action', error, stackTrace);
      _showMessage(friendlyErrorMessage(error), isError: true);
    } finally {
      if (mounted) setState(() => _actionBusy = false);
    }
  }

  Widget _contributionCard(TreasuryContribution contribution) {
    final member = _memberFor(contribution.memberDeviceId);
    return Card(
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
        title: Text(
          member?.name ?? contribution.categoryLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        subtitle: Text(
          '${contribution.categoryLabel} · '
          '${_date(contribution.contributionDate)} · '
          '${contribution.receiptNumber}'
          '${member == null ? '' : ' · Section ${member.section}'}',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        trailing: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Text(
              _money(contribution.amount),
              style: Theme.of(context).textTheme.labelLarge
                  ?.copyWith(fontWeight: FontWeight.w900),
            ),
            Text(
              'Verified',
              style: Theme.of(context).textTheme.labelSmall
                  ?.copyWith(color: Theme.of(context).colorScheme.primary),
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

class _Destination {
  const _Destination(this.label, this.icon, this.selectedIcon);

  final String label;
  final IconData icon;
  final IconData selectedIcon;
}

class _WelcomeCard extends StatelessWidget {
  const _WelcomeCard({
    required this.officer,
    required this.onOpenMembers,
    required this.onOpenRecords,
  });

  final TreasuryOfficer officer;
  final VoidCallback onOpenMembers;
  final VoidCallback onOpenRecords;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF243B82), Color(0xFF182759)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(
                  Icons.account_balance_outlined,
                  color: Color(0xFFE7CB86),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'RCZ KANYAMA TREASURY',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: const Color(0xFFE7CB86),
                        letterSpacing: 1.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    Text(
                      officer.roleLabel,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'Welcome, ${officer.displayName}',
            style: theme.textTheme.headlineSmall?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w900,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            officer.section == null
                ? 'You are serving the whole congregation with verified, '
                      'secure giving records.'
                : 'You are serving members in section ${officer.section} with '
                      'verified, secure giving records.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: Colors.white70,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 16),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white,
                  foregroundColor: const Color(0xFF182759),
                ),
                onPressed: onOpenMembers,
                icon: const Icon(Icons.groups_2_outlined),
                label: const Text('Member directory'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Colors.white38),
                ),
                onPressed: onOpenRecords,
                icon: const Icon(Icons.receipt_long_outlined),
                label: const Text('Verified records'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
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
        padding: const EdgeInsets.all(16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(9),
              decoration: BoxDecoration(
                color: theme.colorScheme.primaryContainer,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Icon(
                icon,
                size: 20,
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: theme.textTheme.bodySmall),
                  const SizedBox(height: 3),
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
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.subtitle,
    this.trailing,
  });

  final String title;
  final String subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.titleLarge?.copyWith(
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
            ],
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!],
      ],
    );
  }
}

class _CategoryBreakdown extends StatelessWidget {
  const _CategoryBreakdown({required this.summary});

  final TreasurySummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final amounts = [
      for (final entry in treasuryCategories.entries)
        (entry.key, entry.value, summary.categoryTotal(entry.key)),
    ];
    final max = amounts.fold<double>(
      0,
      (value, item) => item.$3 > value ? item.$3 : value,
    );
    if (max <= 0) {
      return const _EmptyState(
        icon: Icons.bar_chart_rounded,
        title: 'No verified category totals',
        message: 'Verified contributions will build this breakdown.',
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
                for (var i = 0; i < amounts.length; i++) ...[
                  if (i > 0) const SizedBox(height: 12),
                  if (narrow)
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                amounts[i].$2,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text(
                              'K ${amounts[i].$3.toStringAsFixed(2)}',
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
                            value: amounts[i].$3 / max,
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
                          width: 122,
                          child: Text(
                            amounts[i].$2,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall,
                          ),
                        ),
                        Expanded(
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: LinearProgressIndicator(
                              value: amounts[i].$3 / max,
                              minHeight: 9,
                              backgroundColor:
                                  theme.colorScheme.surfaceContainerHighest,
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 105,
                          child: Text(
                            'K ${amounts[i].$3.toStringAsFixed(2)}',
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

class _MonthlyTrend extends StatelessWidget {
  const _MonthlyTrend({required this.values});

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
      height: 170,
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
                          widthFactor: 0.62,
                          child: Container(
                            decoration: BoxDecoration(
                              color: values[i] > 0
                                  ? theme.colorScheme.primary
                                  : theme.colorScheme.surfaceContainerHighest,
                              borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(6),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 5),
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

class _TopMemberRow extends StatelessWidget {
  const _TopMemberRow({required this.name, required this.amount, this.section});

  final String name;
  final double amount;
  final String? section;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListTile(
      dense: true,
      leading: CircleAvatar(
        radius: 16,
        child: Text(
          name.trim().isEmpty ? '?' : name.trim()[0].toUpperCase(),
          style: theme.textTheme.labelMedium?.copyWith(color: Colors.white),
        ),
      ),
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: section == null ? null : Text('Section $section'),
      trailing: Text(
        'K ${amount.toStringAsFixed(2)}',
        style: theme.textTheme.labelLarge?.copyWith(
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }
}

class _MemberCard extends StatelessWidget {
  const _MemberCard({
    required this.member,
    required this.onTap,
    required this.onRecord,
  });

  final TreasuryMember member;
  final VoidCallback onTap;
  final VoidCallback onRecord;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 6, 12),
          child: Row(
            children: [
              CircleAvatar(
                child: Text(
                  member.initials,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      member.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      [
                        'Section ${member.section}',
                        if (member.phone != null) member.phone!,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    if (member.hasLinkedIdentity) ...[
                      const SizedBox(height: 4),
                      Text(
                        'Verified app account linked',
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: theme.colorScheme.primary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Record verified contribution',
                onPressed: onRecord,
                icon: const Icon(Icons.add_card_rounded),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _OfficerCard extends StatelessWidget {
  const _OfficerCard({
    required this.officer,
    required this.isSelf,
    required this.busy,
    this.onDeactivate,
  });

  final TreasuryOfficer officer;
  final bool isSelf;
  final bool busy;
  final VoidCallback? onDeactivate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = officer.isActive
        ? theme.colorScheme.primary
        : theme.colorScheme.outline;
    return Card(
      child: ListTile(
        leading: CircleAvatar(
          child: Icon(
            officer.role == 'treasurer'
                ? Icons.workspace_premium_outlined
                : officer.isActive
                ? Icons.verified_user_outlined
                : Icons.person_off_outlined,
            color: color,
          ),
        ),
        title: Row(
          children: [
            Flexible(
              child: Text(
                officer.displayName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (isSelf) ...[
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: theme.colorScheme.secondaryContainer,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  'You',
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
              ),
            ],
          ],
        ),
        subtitle: Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${officer.roleLabel}'
                '${officer.section == null ? '' : ' · Section ${officer.section}'}'
                '${officer.isActive ? '' : ' · Inactive'}',
              ),
              const SizedBox(height: 2),
              Text(
                officer.isActive
                    ? 'Appointed ${_date(officer.appointedAt)}'
                    : 'Deactivated ${_date(officer.deactivatedAt)}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        isThreeLine: true,
        trailing: onDeactivate == null
            ? null
            : IconButton(
                tooltip: 'Deactivate officer',
                onPressed: busy ? null : onDeactivate,
                icon: const Icon(Icons.person_remove_alt_1_outlined),
              ),
      ),
    );
  }

  String _date(DateTime? value) {
    if (value == null) return 'date unavailable';
    return '${value.day.toString().padLeft(2, '0')}/'
        '${value.month.toString().padLeft(2, '0')}/${value.year}';
  }
}

class _InfoBanner extends StatelessWidget {
  const _InfoBanner({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: theme.colorScheme.secondaryContainer,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, color: theme.colorScheme.onSecondaryContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: theme.textTheme.titleSmall?.copyWith(
                    fontWeight: FontWeight.w800,
                    color: theme.colorScheme.onSecondaryContainer,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  message,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSecondaryContainer,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          children: [
            Icon(icon, size: 40, color: theme.colorScheme.primary),
            const SizedBox(height: 10),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorBody extends StatelessWidget {
  const _ErrorBody({
    required this.message,
    required this.onRetry,
    required this.onLeave,
  });

  final String message;
  final Future<void> Function() onRetry;
  final Future<void> Function() onLeave;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      padding: const EdgeInsets.all(28),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.lock_outline_rounded, size: 42),
          const SizedBox(height: 12),
          Text(message, textAlign: TextAlign.center),
          const SizedBox(height: 16),
          FilledButton.tonal(onPressed: onRetry, child: const Text('Retry')),
          TextButton(
            onPressed: onLeave,
            child: const Text('Close Treasury workspace'),
          ),
        ],
      ),
    ),
  );
}

class _ContributionDraft {
  const _ContributionDraft({
    required this.category,
    required this.amount,
    required this.paymentMethod,
    required this.date,
    this.titheYear,
    this.titheMonth,
  });

  final String category;
  final double amount;
  final String paymentMethod;
  final DateTime date;
  final int? titheYear;
  final int? titheMonth;
}

class _ContributionDialog extends StatefulWidget {
  const _ContributionDialog({required this.memberName});

  final String memberName;

  @override
  State<_ContributionDialog> createState() => _ContributionDialogState();
}

class _ContributionDialogState extends State<_ContributionDialog> {
  final _formKey = GlobalKey<FormState>();
  final _amountController = TextEditingController();
  String _category = 'tithe';
  String _paymentMethod = 'cash';
  DateTime _date = DateTime.now();
  bool _submitted = false;

  @override
  void dispose() {
    _amountController.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    if (_submitted) return;
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime(2000),
      lastDate: DateTime.now(),
      helpText: 'Select contribution date',
      confirmText: 'Use this date',
    );
    if (picked == null || !mounted) return;
    setState(() {
      _date = DateTime(picked.year, picked.month, picked.day);
    });
  }

  void _submit() {
    if (_submitted) return;
    if (!_formKey.currentState!.validate()) return;
    final amount = double.tryParse(_amountController.text.trim());
    if (amount == null || !amount.isFinite || amount <= 0) return;
    final tithePeriod = _category == 'tithe'
        ? TithePeriod.fromDate(_date)
        : null;
    setState(() => _submitted = true);
    Navigator.pop(
      context,
      _ContributionDraft(
        category: _category,
        amount: amount,
        paymentMethod: _paymentMethod,
        date: _date,
        titheYear: tithePeriod?.year,
        titheMonth: tithePeriod?.month,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isTithe = _category == 'tithe';
    return AlertDialog(
      title: Text('Record contribution · ${widget.memberName}'),
      content: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              DropdownButtonFormField<String>(
                initialValue: _category,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Category'),
                items: treasuryCategories.entries
                    .map(
                      (entry) => DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                    )
                    .toList(),
                onChanged: _submitted
                    ? null
                    : (value) => setState(() => _category = value ?? _category),
              ),
              TextFormField(
                controller: _amountController,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Amount (K)',
                  prefixText: 'K ',
                ),
                validator: (value) {
                  final amount = double.tryParse((value ?? '').trim());
                  if (amount == null || !amount.isFinite || amount <= 0) {
                    return 'Enter an amount greater than zero.';
                  }
                  return null;
                },
              ),
              DropdownButtonFormField<String>(
                initialValue: _paymentMethod,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Payment method'),
                items: treasuryPaymentMethods.entries
                    .map(
                      (entry) => DropdownMenuItem(
                        value: entry.key,
                        child: Text(entry.value),
                      ),
                    )
                    .toList(),
                onChanged: _submitted
                    ? null
                    : (value) => setState(
                        () => _paymentMethod = value ?? _paymentMethod,
                      ),
              ),
              const SizedBox(height: 8),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(isTithe ? 'Tithe date' : 'Contribution date'),
                subtitle: Text(
                  _formatLongDate(_date),
                  style: Theme.of(context).textTheme.titleSmall,
                ),
                trailing: const Icon(Icons.calendar_today_outlined),
                onTap: _pickDate,
              ),
              if (isTithe)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'The selected date sets both the contribution date and the '
                    'tithe month (${_monthName(_date.month)} ${_date.year}).',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              const Text(
                'Only record funds already received and verified. This action '
                'creates an immutable ledger entry and receipt.',
                style: TextStyle(fontSize: 12),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _submitted ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _submitted ? null : _submit,
          child: const Text('Record'),
        ),
      ],
    );
  }

  String _formatLongDate(DateTime value) {
    final day = value.day.toString().padLeft(2, '0');
    return '$day ${_monthName(value.month)} ${value.year}';
  }

  String _monthName(int value) => const [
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
  ][value - 1];
}

class _OfficerAssignment {
  const _OfficerAssignment({
    required this.memberDeviceId,
    required this.displayName,
    required this.role,
  });

  final String memberDeviceId;
  final String displayName;
  final String role;
}

class _AssignOfficerDialog extends StatefulWidget {
  const _AssignOfficerDialog({required this.members});

  final List<TreasuryMember> members;

  @override
  State<_AssignOfficerDialog> createState() => _AssignOfficerDialogState();
}

class _AssignOfficerDialogState extends State<_AssignOfficerDialog> {
  final _search = TextEditingController();
  TreasuryMember? _member;
  String _role = 'atumiki';
  String? _errorMessage;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  List<TreasuryMember> get _filteredMembers {
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return widget.members;
    return widget.members
        .where(
          (member) =>
              member.name.toLowerCase().contains(query) ||
              (member.phone?.toLowerCase().contains(query) ?? false) ||
              member.section.toLowerCase().contains(query),
        )
        .toList(growable: false);
  }

  String _statusFor(TreasuryMember member) {
    if (member.hasActiveTreasuryRole) {
      return 'Active as ${member.treasuryRoleLabel}';
    }
    if (!member.canAssign) return 'Assignment not available';
    if (member.treasuryRole != null) {
      return 'Inactive ${member.treasuryRoleLabel} assignment';
    }
    return 'Available for assignment';
  }

  void _selectMember(TreasuryMember member) {
    if (!member.canAssign) {
      setState(() {
        _errorMessage = member.hasActiveTreasuryRole
            ? '${member.name} already has active Treasury access as '
                  '${member.treasuryRoleLabel}. Deactivate that assignment '
                  'before assigning a different role.'
            : '${member.name} cannot be assigned Treasury access yet. Their '
                  'member record may not be linked to a verified app account, '
                  'or another access restriction applies. Ask the Secretariat '
                  'to confirm the member record before trying again.';
      });
      return;
    }
    setState(() {
      _member = member;
      _errorMessage = null;
    });
  }

  void _submit() {
    final member = _member;
    if (member == null || !member.canAssign) {
      setState(() => _errorMessage = 'Choose an available member to continue.');
      return;
    }
    Navigator.pop(
      context,
      _OfficerAssignment(
        memberDeviceId: member.deviceId,
        displayName: member.name,
        role: _role,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final member = _member;
    final selectedStatus = member == null ? null : _statusFor(member);
    return AlertDialog(
      title: const Text('Assign Treasury access'),
      content: SizedBox(
        width: 560,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Choose an existing church member. Treasury resolves the '
                'member’s linked app account internally, so no identifier is '
                'requested or displayed.',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _search,
                enabled: member == null,
                decoration: const InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded),
                  labelText: 'Search member by name, phone or section',
                ),
                onChanged: (_) => setState(() {}),
              ),
              const SizedBox(height: 10),
              if (member == null)
                Container(
                  constraints: const BoxConstraints(maxHeight: 290),
                  decoration: BoxDecoration(
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: _filteredMembers.isEmpty
                      ? const Padding(
                          padding: EdgeInsets.all(18),
                          child: Text('No members matched this search.'),
                        )
                      : ListView.builder(
                          shrinkWrap: true,
                          itemCount: _filteredMembers.length,
                          itemBuilder: (context, index) {
                            final candidate = _filteredMembers[index];
                            final available = candidate.canAssign;
                            return ListTile(
                              onTap: () => _selectMember(candidate),
                              leading: CircleAvatar(
                                child: Text(candidate.initials),
                              ),
                              title: Text(
                                candidate.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                [
                                  'Section ${candidate.section}',
                                  if (candidate.phone != null) candidate.phone!,
                                  _statusFor(candidate),
                                ].join(' · '),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: candidate.hasActiveTreasuryRole
                                  ? const Icon(Icons.verified_user_outlined)
                                  : available
                                  ? const Icon(Icons.chevron_right_rounded)
                                  : const Icon(Icons.lock_outline_rounded),
                            );
                          },
                        ),
                )
              else
                Card(
                  margin: EdgeInsets.zero,
                  child: Padding(
                    padding: const EdgeInsets.all(14),
                    child: Row(
                      children: [
                        CircleAvatar(child: Text(member.initials)),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                member.name,
                                style: theme.textTheme.titleSmall?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                [
                                  'Section ${member.section}',
                                  ?member.phone,
                                  ?selectedStatus,
                                ].join(' · '),
                                style: theme.textTheme.bodySmall?.copyWith(
                                  color: theme.colorScheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () => setState(() {
                            _member = null;
                            _errorMessage = null;
                          }),
                          child: const Text('Change'),
                        ),
                      ],
                    ),
                  ),
                ),
              if (member != null) ...[
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  initialValue: _role,
                  isExpanded: true,
                  decoration: const InputDecoration(labelText: 'Role'),
                  items: treasuryRoles.entries
                      .where((entry) => entry.key != 'treasurer')
                      .map(
                        (entry) => DropdownMenuItem(
                          value: entry.key,
                          child: Text(entry.value),
                        ),
                      )
                      .toList(),
                  onChanged: (value) => setState(() => _role = value ?? _role),
                ),
                if (_role == 'atumiki') ...[
                  const SizedBox(height: 10),
                  _InfoBanner(
                    icon: Icons.location_on_outlined,
                    title: 'Atumiki section',
                    message:
                        'Atumiki access follows this member’s section '
                        '(${member.section}). The assignment is applied by '
                        'Treasury internally.',
                  ),
                ],
                if (member.treasuryRole != null &&
                    !member.hasActiveTreasuryRole) ...[
                  const SizedBox(height: 10),
                  _InfoBanner(
                    icon: Icons.restart_alt_rounded,
                    title: 'Inactive assignment found',
                    message:
                        'Assigning now will reactivate Treasury access for '
                        '${member.name} with the selected role.',
                  ),
                ],
              ],
              if (_errorMessage != null) ...[
                const SizedBox(height: 10),
                Text(
                  _errorMessage!,
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: member == null || !member.canAssign ? null : _submit,
          child: const Text('Continue'),
        ),
      ],
    );
  }
}
