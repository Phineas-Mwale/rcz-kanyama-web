import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../treasury/domain/treasury_models.dart';
import 'widgets/admin_widgets.dart';

class AdminTreasuryFinancePage extends StatefulWidget {
  const AdminTreasuryFinancePage({super.key});

  @override
  State<AdminTreasuryFinancePage> createState() =>
      _AdminTreasuryFinancePageState();
}

class _AdminTreasuryFinancePageState extends State<AdminTreasuryFinancePage> {
  static const _pageSize = 50;

  final _searchController = TextEditingController();
  String? _category;
  DateTimeRange? _dateRange;
  int _page = 0;
  int _totalCount = 0;
  bool _loadingSummary = true;
  bool _loadingRows = true;
  String? _summaryError;
  String? _rowsError;
  Map<String, dynamic>? _summary;
  List<Map<String, dynamic>> _contributions = const [];

  SupabaseClient get _client => Supabase.instance.client;

  @override
  void initState() {
    super.initState();
    unawaited(_loadSummary());
    unawaited(_loadContributions());
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadSummary() async {
    setState(() {
      _loadingSummary = true;
      _summaryError = null;
    });
    try {
      final response = await _client.rpc('admin_treasury_financial_summary');
      final rows = _maps(response, 'Treasury finance summary');
      if (rows.length != 1) {
        throw const FormatException(
          'The finance summary did not return exactly one row.',
        );
      }
      if (!mounted) return;
      setState(() {
        _summary = rows.single;
        _loadingSummary = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _summaryError = _friendly(error);
        _loadingSummary = false;
      });
    }
  }

  Future<void> _loadContributions() async {
    setState(() {
      _loadingRows = true;
      _rowsError = null;
    });
    try {
      final response = await _client.rpc(
        'admin_list_treasury_contributions',
        params: {
          'p_category': _category,
          'p_from': _dateOnly(_dateRange?.start),
          'p_to': _dateOnly(_dateRange?.end),
          'p_search': _searchController.text.trim().isEmpty
              ? null
              : _searchController.text.trim(),
          'p_limit': _pageSize,
          'p_offset': _page * _pageSize,
        },
      );
      final rows = _maps(response, 'Treasury contributions');
      if (!mounted) return;
      setState(() {
        _contributions = rows;
        if (rows.isNotEmpty) {
          _totalCount = _integer(rows.first['total_count']) ?? 0;
        }
        _loadingRows = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _rowsError = _friendly(error);
        _loadingRows = false;
      });
    }
  }

  Future<void> _chooseDateRange() async {
    final now = DateTime.now();
    final range = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(now.year, now.month, now.day),
      initialDateRange: _dateRange,
    );
    if (range == null || !mounted) return;
    setState(() {
      _dateRange = range;
      _page = 0;
      _totalCount = 0;
    });
    await _loadContributions();
  }

  Future<void> _applyFilters() async {
    setState(() {
      _page = 0;
      _totalCount = 0;
    });
    await _loadContributions();
  }

  Future<void> _clearFilters() async {
    _searchController.clear();
    setState(() {
      _category = null;
      _dateRange = null;
      _page = 0;
      _totalCount = 0;
    });
    await _loadContributions();
  }

  Future<void> _changePage(int offset) async {
    final next = _page + offset;
    if (next < 0 || next * _pageSize >= _totalCount) return;
    setState(() => _page = next);
    await _loadContributions();
  }

  String _friendly(Object error) {
    if (error is PostgrestException && error.message.trim().isNotEmpty) {
      if (error.code == '42501') {
        return 'This account is not authorised to view Treasury finance.';
      }
      return error.message.trim();
    }
    if (error is FormatException) return error.message;
    return 'Could not load Treasury finance. Check your connection and retry.';
  }

  String _money(dynamic value) =>
      'ZMW ${(_number(value) ?? 0).toStringAsFixed(2)}';

  String _date(dynamic value) {
    final parsed = DateTime.tryParse(value?.toString() ?? '');
    if (parsed == null) return 'Date unavailable';
    return '${parsed.day.toString().padLeft(2, '0')}/'
        '${parsed.month.toString().padLeft(2, '0')}/${parsed.year}';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final pageCount = (_totalCount / _pageSize).ceil();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Treasury finance'),
        actions: [
          IconButton(
            tooltip: 'Refresh finance data',
            onPressed: _loadingSummary || _loadingRows
                ? null
                : () {
                    unawaited(_loadSummary());
                    unawaited(_loadContributions());
                  },
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 28),
        children: [
          const AdminSectionHeader(
            title: 'Verified contribution records',
            description: 'Read-only totals and receipt history from the Treasury ledger.',
          ),
          const SizedBox(height: 18),
          if (_summaryError != null)
            AdminPanel(
              child: _ErrorNotice(
                message: _summaryError!,
                onRetry: _loadSummary,
              ),
            )
          else if (_loadingSummary)
            const LinearProgressIndicator()
          else if (_summary != null)
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= 820 ? 4 : 2;
                final gap = 10.0;
                final width =
                    (constraints.maxWidth - gap * (columns - 1)) / columns;
                final metrics = [
                  AdminMetric(
                    label: 'Verified entries',
                    value: '${_integer(_summary!['contribution_count']) ?? 0}',
                    caption: 'Immutable ledger records',
                  ),
                  AdminMetric(
                    label: 'All-time received',
                    value: _money(_summary!['total_amount']),
                    caption: 'Recorded contributions',
                  ),
                  AdminMetric(
                    label: 'This month',
                    value: _money(_summary!['current_month_amount']),
                    caption: 'Africa/Lusaka calendar',
                  ),
                  AdminMetric(
                    label: 'This year',
                    value: _money(_summary!['current_year_amount']),
                    caption: 'Africa/Lusaka calendar',
                  ),
                ];
                return Wrap(
                  spacing: gap,
                  runSpacing: gap,
                  children: [
                    for (final metric in metrics)
                      SizedBox(width: width, child: metric),
                  ],
                );
              },
            ),
          const SizedBox(height: 18),
          AdminPanel(
            title: 'Filter transactions',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 240,
                      child: DropdownButtonFormField<String>(
                        initialValue: _category ?? 'all',
                        decoration: const InputDecoration(
                          labelText: 'Contribution category',
                        ),
                        items: [
                          const DropdownMenuItem(
                            value: 'all',
                            child: Text('All categories'),
                          ),
                          ...treasuryCategories.entries.map(
                            (entry) => DropdownMenuItem(
                              value: entry.key,
                              child: Text(entry.value),
                            ),
                          ),
                        ],
                        onChanged: _loadingRows
                            ? null
                            : (value) => setState(
                                () => _category = value == 'all' ? null : value,
                              ),
                      ),
                    ),
                    OutlinedButton.icon(
                      onPressed: _loadingRows ? null : _chooseDateRange,
                      icon: const Icon(Icons.date_range_rounded),
                      label: Text(
                        _dateRange == null
                            ? 'Choose dates'
                            : '${_date(_dateRange!.start)} – '
                                  '${_date(_dateRange!.end)}',
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _searchController,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _applyFilters(),
                  decoration: const InputDecoration(
                    labelText: 'Search member or receipt number',
                    prefixIcon: Icon(Icons.search_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  children: [
                    FilledButton.icon(
                      onPressed: _loadingRows ? null : _applyFilters,
                      icon: const Icon(Icons.filter_alt_rounded),
                      label: const Text('Apply filters'),
                    ),
                    TextButton(
                      onPressed: _loadingRows ? null : _clearFilters,
                      child: const Text('Clear'),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          AdminPanel(
            title: 'Transactions',
            trailing: Text(
              '$_totalCount',
              style: Theme.of(context).textTheme.labelLarge,
            ),
            padding: EdgeInsets.zero,
            child: _loadingRows
                ? const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                : _rowsError != null
                ? _ErrorNotice(
                    message: _rowsError!,
                    onRetry: _loadContributions,
                  )
                : _contributions.isEmpty
                ? const AdminEmpty(
                    icon: Icons.receipt_long_outlined,
                    message: 'No verified transactions match these filters.',
                  )
                : Column(
                    children: [
                      for (final row in _contributions)
                        _ContributionRow(
                          row: row,
                          money: _money(row['amount']),
                          date: _date(row['contribution_date']),
                        ),
                      Divider(height: 1, color: colors.outlineVariant),
                      Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 6,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              pageCount == 0
                                  ? 'No records'
                                  : 'Page ${_page + 1} of $pageCount',
                            ),
                            Row(
                              children: [
                                IconButton(
                                  tooltip: 'Previous page',
                                  onPressed: _page == 0 || _loadingRows
                                      ? null
                                      : () => _changePage(-1),
                                  icon: const Icon(Icons.chevron_left_rounded),
                                ),
                                IconButton(
                                  tooltip: 'Next page',
                                  onPressed:
                                      _loadingRows ||
                                          (_page + 1) * _pageSize >= _totalCount
                                      ? null
                                      : () => _changePage(1),
                                  icon: const Icon(Icons.chevron_right_rounded),
                                ),
                              ],
                            ),
                          ],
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

class _ContributionRow extends StatelessWidget {
  const _ContributionRow({
    required this.row,
    required this.money,
    required this.date,
  });

  final Map<String, dynamic> row;
  final String money;
  final String date;

  @override
  Widget build(BuildContext context) {
    final category =
        treasuryCategories[row['category']?.toString()] ??
        row['category']?.toString() ??
        'Contribution';
    final method =
        treasuryPaymentMethods[row['payment_method']?.toString()] ??
        row['payment_method']?.toString() ??
        'Payment method unavailable';
    return ListTile(
      leading: const CircleAvatar(child: Icon(Icons.receipt_long_outlined)),
      title: Text(
        row['member_name']?.toString() ?? 'Member',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        '$category · Section ${row['member_section'] ?? '—'} · $date\n'
        '$method · ${row['receipt_number'] ?? 'Receipt unavailable'}',
      ),
      isThreeLine: true,
      trailing: Text(
        money,
        style: Theme.of(context).textTheme.labelLarge
            ?.copyWith(fontWeight: FontWeight.w800),
      ),
    );
  }
}

class _ErrorNotice extends StatelessWidget {
  const _ErrorNotice({required this.message, required this.onRetry});

  final String message;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      Expanded(child: Text(message)),
      TextButton(onPressed: onRetry, child: const Text('Retry')),
    ],
  );
}

List<Map<String, dynamic>> _maps(dynamic value, String label) {
  if (value is! List) {
    throw FormatException('$label response was not a list.');
  }
  final rows = <Map<String, dynamic>>[];
  for (final item in value) {
    if (item is! Map) {
      throw FormatException('$label response contained an invalid row.');
    }
    rows.add(Map<String, dynamic>.from(item));
  }
  return rows;
}

num? _number(dynamic value) {
  if (value is num) return value;
  return num.tryParse(value?.toString() ?? '');
}

int? _integer(dynamic value) => _number(value)?.toInt();

String? _dateOnly(DateTime? value) {
  if (value == null) return null;
  return '${value.year.toString().padLeft(4, '0')}-'
      '${value.month.toString().padLeft(2, '0')}-'
      '${value.day.toString().padLeft(2, '0')}';
}
