import 'package:supabase_flutter/supabase_flutter.dart';

import '../domain/treasury_models.dart';

class TreasuryService {
  TreasuryService({SupabaseClient? client})
    : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  Future<TreasuryOfficer?> currentOfficer() async {
    final user = _client.auth.currentUser;
    if (user == null) return null;
    final row = await _client
        .from('treasury_accounts')
        .select(
          'user_id,role,section,display_name,is_active,'
          'appointed_at,deactivated_at',
        )
        .eq('user_id', user.id)
        .maybeSingle();
    if (row == null) return null;
    final officer = TreasuryOfficer.fromMap(row);
    if (!officer.isActive) return null;
    return officer;
  }

  /// Returns the members this officer may serve, including each member's
  /// existing Treasury assignment state.
  ///
  /// `treasury_list_members_for_treasury()` is the live contract. It resolves
  /// linked Auth identities internally, so no identifier is ever requested from
  /// or shown to the Treasurer.
  Future<List<TreasuryMember>> listMembers() async {
    final response = await _client.rpc('treasury_list_members_for_treasury');
    return _maps(
      response,
      'Treasury member directory',
    ).map(TreasuryMember.fromMap).toList(growable: false);
  }

  /// Verified contribution history for one member.
  ///
  /// The live RPC may return `contribution_id` instead of `id` and may omit
  /// `member_device_id`; both are normalised to the ledger model.
  ///
  /// If the RPC is unavailable, denied, or returns rows the app cannot parse,
  /// the member profile falls back to the verified ledger table, which the
  /// same officer is already allowed to read under the Treasury RLS policy.
  /// This keeps members with zero contributions (and members whose history RPC
  /// shape has drifted) loading instead of showing a generic error.
  Future<List<TreasuryContribution>> getMemberContributionHistory({
    required String memberDeviceId,
    DateTime? from,
    DateTime? to,
    String? category,
    int pageSize = 500,
  }) async {
    try {
      return await _historyFromRpc(
        memberDeviceId: memberDeviceId,
        from: from,
        to: to,
        category: category,
        pageSize: pageSize,
      );
    } on PostgrestException {
      return _historyFromLedger(
        memberDeviceId: memberDeviceId,
        from: from,
        to: to,
        category: category,
      );
    } on FormatException {
      return _historyFromLedger(
        memberDeviceId: memberDeviceId,
        from: from,
        to: to,
        category: category,
      );
    } on Exception {
      // Network and auth failures also fall through to the ledger read. If the
      // ledger cannot be read either, its error reaches the profile page with
      // the normal friendly message.
      return _historyFromLedger(
        memberDeviceId: memberDeviceId,
        from: from,
        to: to,
        category: category,
      );
    }
  }

  Future<List<TreasuryContribution>> _historyFromRpc({
    required String memberDeviceId,
    required DateTime? from,
    required DateTime? to,
    required String? category,
    required int pageSize,
  }) async {
    final contributions = <TreasuryContribution>[];
    var offset = 0;
    while (true) {
      final response = await _client.rpc(
        'treasury_get_member_contribution_history',
        params: {
          'p_member_device_id': memberDeviceId,
          'p_from': from == null ? null : _dateOnly(from),
          'p_to': to == null ? null : _dateOnly(to),
          'p_category': category,
          'p_limit': pageSize,
          'p_offset': offset,
        },
      );
      final page = _maps(response, 'Member contribution history');
      contributions.addAll(
        page.map((row) => _historyContribution(row, memberDeviceId)),
      );
      if (page.length < pageSize) return contributions;
      offset += pageSize;
    }
  }

  Future<List<TreasuryContribution>> _historyFromLedger({
    required String memberDeviceId,
    required DateTime? from,
    required DateTime? to,
    required String? category,
  }) async {
    final rows = await listContributions(memberDeviceId: memberDeviceId);
    return rows
        .where((row) {
          if (!_withinRange(row.contributionDate, from, to)) return false;
          if (category != null &&
              category.isNotEmpty &&
              row.category != category) {
            return false;
          }
          return true;
        })
        .toList(growable: false);
  }

  /// Headline verified totals for one member and year.
  ///
  /// Returns null when the live response does not expose a recognised
  /// aggregate shape; callers fall back to verified history rather than
  /// displaying invented figures.
  Future<TreasuryContributionTotals?> getMemberContributionSummary({
    required String memberDeviceId,
    required int year,
  }) async {
    final response = await _client.rpc(
      'treasury_get_member_contribution_summary',
      params: {'p_member_device_id': memberDeviceId, 'p_year': year},
    );
    return TreasuryContributionTotals.tryParse(response);
  }

  Future<List<TreasuryContribution>> listContributions({
    String? memberDeviceId,
  }) async {
    const pageSize = 500;
    final contributions = <TreasuryContribution>[];
    var offset = 0;
    while (true) {
      var query = _client.from('treasury_contributions').select();
      if (memberDeviceId != null) {
        query = query.eq('member_device_id', memberDeviceId);
      }
      final rows = await query
          .order('contribution_date', ascending: false)
          .order('created_at', ascending: false)
          .range(offset, offset + pageSize - 1);
      final page = _maps(rows, 'Treasury contribution history');
      contributions.addAll(page.map(TreasuryContribution.fromMap));
      if (page.length < pageSize) return contributions;
      offset += pageSize;
    }
  }

  Future<List<TreasuryOfficer>> listOfficers() async {
    final rows = await _client
        .from('treasury_accounts')
        .select(
          'user_id,role,section,display_name,is_active,'
          'appointed_at,deactivated_at',
        )
        .order('display_name');
    return _maps(
      rows,
      'Treasury officer list',
    ).map(TreasuryOfficer.fromMap).toList(growable: false);
  }

  Future<List<TreasuryTitheMonth>> getTitheCard({
    required String memberDeviceId,
    required int year,
  }) async {
    final response = await _client.rpc(
      'treasury_get_tithe_card',
      params: {'p_member_device_id': memberDeviceId, 'p_year': year},
    );
    final months = _maps(response, 'Tithing card');
    final parsed = months.map(TreasuryTitheMonth.fromMap).toList();
    parsed.sort((a, b) => a.month.compareTo(b.month));
    if (parsed.length != 12) {
      throw const FormatException('The tithing card did not return 12 months.');
    }
    return parsed;
  }

  Future<TreasuryReceipt> getReceipt(String contributionId) async {
    final response = await _client.rpc(
      'treasury_get_receipt',
      params: {'p_contribution_id': contributionId},
    );
    final rows = _maps(response, 'Contribution receipt');
    if (rows.length != 1) {
      throw const FormatException('The receipt response was incomplete.');
    }
    return TreasuryReceipt.fromMap(rows.single);
  }

  Future<TreasuryRecordedContribution> recordManualContribution({
    required String memberDeviceId,
    required String category,
    required double amount,
    required String paymentMethod,
    required DateTime contributionDate,
    int? titheYear,
    int? titheMonth,
  }) async {
    final response = await _client.rpc(
      'treasury_record_manual_contribution',
      params: {
        'p_member_device_id': memberDeviceId,
        'p_category': category,
        'p_amount': amount,
        'p_payment_method': paymentMethod,
        'p_contribution_date': _dateOnly(contributionDate),
        'p_tithe_year': titheYear,
        'p_tithe_month': titheMonth,
      },
    );
    final rows = _maps(response, 'Recorded contribution');
    if (rows.length != 1) {
      throw const FormatException(
        'The Treasury service did not return a receipt for this contribution.',
      );
    }
    return TreasuryRecordedContribution.fromMap(rows.single);
  }

  /// Assigns an existing church member through the live, audited RPC.
  ///
  /// The RPC resolves the member's linked Auth identity and section internally,
  /// so this method never accepts or sends a raw user identifier.
  Future<void> assignMemberOfficer({
    required String memberDeviceId,
    required String role,
  }) async {
    await _client.rpc(
      'treasury_assign_member_officer',
      params: {'p_member_device_id': memberDeviceId, 'p_role': role},
    );
  }

  Future<void> deactivateOfficer({
    required String userId,
    required String reason,
  }) async {
    await _client.rpc(
      'treasury_deactivate_officer',
      params: {'p_user_id': userId, 'p_reason': reason},
    );
  }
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

/// Normalises a live history row to the verified ledger model.
TreasuryContribution _historyContribution(
  Map<String, dynamic> row,
  String memberDeviceId,
) {
  final normalised = Map<String, dynamic>.from(row);
  normalised.putIfAbsent('member_device_id', () => memberDeviceId);
  if (!normalised.containsKey('id')) {
    final id = normalised['contribution_id'];
    if (id != null) normalised['id'] = id;
  }
  return TreasuryContribution.fromMap(normalised);
}

String _dateOnly(DateTime value) {
  final local = DateTime(value.year, value.month, value.day);
  return '${local.year.toString().padLeft(4, '0')}-'
      '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')}';
}

bool _withinRange(DateTime value, DateTime? from, DateTime? to) {
  final day = DateTime(value.year, value.month, value.day);
  if (from != null) {
    final start = DateTime(from.year, from.month, from.day);
    if (day.isBefore(start)) return false;
  }
  if (to != null) {
    final end = DateTime(to.year, to.month, to.day);
    if (day.isAfter(end)) return false;
  }
  return true;
}
