const treasurySections = <String>[
  'A1',
  'A2',
  'A3',
  'B1',
  'B2',
  'B3',
  'C1',
  'C2',
  'D1',
  'D2',
  'D3',
  'E1',
  'E2',
  'F1',
  'F2',
  'F3',
];

const treasuryRoles = <String, String>{
  'treasurer': 'Treasurer',
  'vice_treasurer': 'Vice Treasurer',
  'atumiki': 'Atumiki',
};

const treasuryCategories = <String, String>{
  'tithe': 'Tithe',
  'offering': 'Offering',
  'thanksgiving': 'Thanksgiving',
  'special_contribution': 'Special Contribution',
  'other': 'Other',
};

const treasuryPaymentMethods = <String, String>{
  'cash': 'Cash',
  'bank_transfer': 'Bank transfer',
  'other': 'Other',
};

class TreasuryOfficer {
  const TreasuryOfficer({
    required this.userId,
    required this.role,
    required this.displayName,
    required this.isActive,
    this.section,
    this.appointedAt,
    this.deactivatedAt,
  });

  factory TreasuryOfficer.fromMap(Map<String, dynamic> row) {
    final userId = row['user_id']?.toString();
    final role = row['role']?.toString();
    final name = row['display_name']?.toString().trim();
    final section = row['section']?.toString();
    if (userId == null ||
        role == null ||
        !treasuryRoles.containsKey(role) ||
        name == null ||
        name.isEmpty) {
      throw const FormatException('Treasury officer details are incomplete.');
    }
    if (role == 'atumiki' && !treasurySections.contains(section)) {
      throw const FormatException('The Atumiki section is invalid.');
    }
    if (role != 'atumiki' && section != null) {
      throw const FormatException(
        'Only Atumiki accounts may have a section assignment.',
      );
    }
    return TreasuryOfficer(
      userId: userId,
      role: role,
      section: section,
      displayName: name,
      isActive: row['is_active'] == true,
      appointedAt: DateTime.tryParse(row['appointed_at']?.toString() ?? ''),
      deactivatedAt: DateTime.tryParse(row['deactivated_at']?.toString() ?? ''),
    );
  }

  /// Supabase Auth identifier. This is an internal implementation detail and
  /// must never be rendered as a normal interface field.
  final String userId;
  final String role;
  final String displayName;
  final bool isActive;
  final String? section;
  final DateTime? appointedAt;
  final DateTime? deactivatedAt;

  String get roleLabel => treasuryRoles[role]!;
}

class TreasuryMember {
  const TreasuryMember({
    required this.deviceId,
    required this.name,
    required this.section,
    this.phone,
    this.linkedAuthUserId,
    this.hasLinkedIdentity = false,
    this.treasuryRole,
    this.treasuryActive = false,
    this.canAssign = false,
  });

  factory TreasuryMember.fromMap(Map<String, dynamic> row) {
    // `treasury_list_members_for_treasury()` returns member_device_id, while
    // older section lookups use device_id. Both are internal and never shown.
    final deviceId =
        row['member_device_id']?.toString() ?? row['device_id']?.toString();
    final name = row['member_name']?.toString().trim();
    final section = row['section']?.toString();
    if (deviceId == null || name == null || name.isEmpty) {
      throw const FormatException('Treasury member details are incomplete.');
    }
    if (!treasurySections.contains(section)) {
      throw const FormatException('The member has an invalid section.');
    }
    final linkedUserId =
        row['linked_user_id']?.toString() ??
        row['auth_user_id']?.toString() ??
        row['user_id']?.toString();
    final hasLinkedIdentity =
        (linkedUserId != null && linkedUserId.trim().isNotEmpty) ||
        row['has_linked_account'] == true;
    final rawRole = row['treasury_role']?.toString().trim();
    final phone = row['phone']?.toString().trim();
    return TreasuryMember(
      deviceId: deviceId,
      name: name,
      section: section!,
      phone: phone == null || phone.isEmpty ? null : phone,
      linkedAuthUserId: linkedUserId == null || linkedUserId.isEmpty
          ? null
          : linkedUserId,
      hasLinkedIdentity: hasLinkedIdentity,
      treasuryRole: rawRole == null || rawRole.isEmpty ? null : rawRole,
      treasuryActive: row['treasury_active'] == true,
      canAssign: row['can_assign'] == true,
    );
  }

  /// Internal member record identifier. Never display this value.
  final String deviceId;
  final String name;
  final String section;
  final String? phone;

  /// Internal Supabase Auth identifier linked through
  /// `public.members.auth_user_id`. Never display this value.
  final String? linkedAuthUserId;

  /// Whether the church member record is confirmed to be linked to a
  /// Supabase Auth identity. Older lookups may not expose this fact.
  final bool hasLinkedIdentity;

  /// Existing Treasury role key, when the member already serves in Treasury.
  final String? treasuryRole;

  /// Whether the existing Treasury assignment is active.
  final bool treasuryActive;

  /// Server-authoritative flag from `treasury_list_members_for_treasury()`.
  final bool canAssign;

  String? get treasuryRoleLabel =>
      treasuryRole == null ? null : treasuryRoles[treasuryRole] ?? treasuryRole;

  bool get hasActiveTreasuryRole => treasuryActive && treasuryRole != null;

  String get initials {
    final parts = name
        .split(RegExp(r'\s+'))
        .where((part) => part.trim().isNotEmpty)
        .toList(growable: false);
    if (parts.isEmpty) return '?';
    final first = parts.first.substring(0, 1).toUpperCase();
    if (parts.length == 1) return first;
    final last = parts.last.substring(0, 1).toUpperCase();
    return '$first$last';
  }
}

class TreasuryContribution {
  const TreasuryContribution({
    required this.id,
    required this.memberDeviceId,
    required this.category,
    required this.amount,
    required this.contributionDate,
    required this.paymentMethod,
    required this.receiptNumber,
    required this.verifiedAt,
    this.titheYear,
    this.titheMonth,
  });

  factory TreasuryContribution.fromMap(Map<String, dynamic> row) {
    final id = row['id']?.toString();
    final memberDeviceId = row['member_device_id']?.toString();
    final category = row['category']?.toString();
    final amount = _number(row['amount']);
    final date = DateTime.tryParse(row['contribution_date']?.toString() ?? '');
    final paymentMethod = row['payment_method']?.toString();
    final receiptNumber = row['receipt_number']?.toString();
    final verifiedAt = row['verified_at']?.toString();
    if (id == null ||
        memberDeviceId == null ||
        !treasuryCategories.containsKey(category) ||
        amount == null ||
        date == null ||
        !treasuryPaymentMethods.containsKey(paymentMethod) ||
        receiptNumber == null ||
        verifiedAt == null) {
      throw const FormatException('Contribution details are incomplete.');
    }
    return TreasuryContribution(
      id: id,
      memberDeviceId: memberDeviceId,
      category: category!,
      amount: amount,
      contributionDate: date,
      paymentMethod: paymentMethod!,
      receiptNumber: receiptNumber,
      verifiedAt: verifiedAt,
      titheYear: _integer(row['tithe_year']),
      titheMonth: _integer(row['tithe_month']),
    );
  }

  final String id;
  final String memberDeviceId;
  final String category;
  final double amount;
  final DateTime contributionDate;
  final String paymentMethod;
  final String receiptNumber;
  final String verifiedAt;
  final int? titheYear;
  final int? titheMonth;

  String get categoryLabel => treasuryCategories[category]!;
  String get paymentMethodLabel => treasuryPaymentMethods[paymentMethod]!;
}

/// Headline verified totals returned by
/// `treasury_get_member_contribution_summary()`.
///
/// The live function's result shape is not mirrored in this repository, so the
/// parser accepts the aggregate column names used by the Treasury contract and
/// returns null when none are present. The profile then derives the same
/// totals from verified ledger history instead of guessing.
class TreasuryContributionTotals {
  const TreasuryContributionTotals({
    this.allTimeTotal,
    this.allTimeCount,
    this.yearTotal,
    this.yearCount,
    this.monthTotal,
    this.monthCount,
  });

  static TreasuryContributionTotals? tryParse(dynamic response) {
    final rows = <Map<String, dynamic>>[];
    if (response is List) {
      for (final item in response) {
        if (item is Map) rows.add(Map<String, dynamic>.from(item));
      }
    } else if (response is Map) {
      rows.add(Map<String, dynamic>.from(response));
    }
    if (rows.isEmpty) return null;

    if (rows.length == 1) {
      final totals = _fromRow(rows.single, allowGenericTotal: true);
      if (totals != null) return totals;
    }
    for (final row in rows) {
      final totals = _fromRow(row, allowGenericTotal: false);
      if (totals != null) return totals;
    }
    return null;
  }

  static TreasuryContributionTotals? _fromRow(
    Map<String, dynamic> row, {
    required bool allowGenericTotal,
  }) {
    final genericTotalKeys = allowGenericTotal
        ? const ['total_amount', 'total']
        : const <String>[];
    final allTimeTotal = _number(
      _pick(row, [
        'all_time_total',
        'lifetime_total',
        'total_all_time',
        ...genericTotalKeys,
      ]),
    );
    final allTimeCount = _integer(
      _pick(row, [
        'all_time_count',
        'lifetime_count',
        'total_all_time_count',
        'total_count',
        'contribution_count',
      ]),
    );
    final yearTotal = _number(
      _pick(row, [
        'year_total',
        'yearly_total',
        'annual_total',
        'total_for_year',
        'ytd_total',
      ]),
    );
    final yearCount = _integer(
      _pick(row, [
        'year_count',
        'yearly_count',
        'annual_count',
        'total_for_year_count',
        'ytd_count',
      ]),
    );
    final monthTotal = _number(
      _pick(row, [
        'month_total',
        'monthly_total',
        'current_month_total',
        'total_for_month',
      ]),
    );
    final monthCount = _integer(
      _pick(row, [
        'month_count',
        'monthly_count',
        'current_month_count',
        'total_for_month_count',
      ]),
    );
    if (allTimeTotal == null &&
        yearTotal == null &&
        monthTotal == null &&
        allTimeCount == null &&
        yearCount == null &&
        monthCount == null) {
      return null;
    }
    return TreasuryContributionTotals(
      allTimeTotal: allTimeTotal,
      allTimeCount: allTimeCount,
      yearTotal: yearTotal,
      yearCount: yearCount,
      monthTotal: monthTotal,
      monthCount: monthCount,
    );
  }

  final double? allTimeTotal;
  final int? allTimeCount;
  final double? yearTotal;
  final int? yearCount;
  final double? monthTotal;
  final int? monthCount;
}

dynamic _pick(Map<String, dynamic> row, List<String> keys) {
  for (final key in keys) {
    final value = row[key];
    if (value != null) return value;
  }
  return null;
}

/// The tithe month a contribution belongs to.
///
/// Tithes are credited to the month in which the funds were received, so the
/// single contribution date selected by the officer is the source of truth for
/// both the ledger date and the Tithing Card month.
class TithePeriod {
  const TithePeriod({required this.year, required this.month});

  factory TithePeriod.fromDate(DateTime date) =>
      TithePeriod(year: date.year, month: date.month);

  final int year;
  final int month;

  bool get isValid => year >= 2000 && month >= 1 && month <= 12;
}

class TreasuryTitheMonth {
  const TreasuryTitheMonth({
    required this.month,
    required this.isVerified,
    required this.contributionCount,
    required this.total,
  });

  factory TreasuryTitheMonth.fromMap(Map<String, dynamic> row) {
    final month = _integer(row['month_number']);
    final count = _integer(row['verified_contribution_count']);
    final total = _number(row['verified_total']);
    if (month == null ||
        month < 1 ||
        month > 12 ||
        count == null ||
        total == null) {
      throw const FormatException('Tithing card data is invalid.');
    }
    return TreasuryTitheMonth(
      month: month,
      isVerified: row['is_verified'] == true,
      contributionCount: count,
      total: total,
    );
  }

  final int month;
  final bool isVerified;
  final int contributionCount;
  final double total;
}

class TreasuryReceipt {
  const TreasuryReceipt({
    required this.receiptNumber,
    required this.memberName,
    required this.section,
    required this.category,
    required this.amount,
    required this.currency,
    required this.contributionDate,
    required this.receivedAt,
    required this.paymentMethod,
    required this.verifiedAt,
  });

  factory TreasuryReceipt.fromMap(Map<String, dynamic> row) {
    final receiptNumber = row['receipt_number']?.toString();
    final memberName = row['member_name']?.toString();
    final section = row['member_section']?.toString();
    final category = row['category']?.toString();
    final amount = _number(row['amount']);
    final currency = row['currency']?.toString();
    final contributionDate = DateTime.tryParse(
      row['contribution_date']?.toString() ?? '',
    );
    final receivedAt = row['received_at']?.toString();
    final paymentMethod = row['payment_method']?.toString();
    final verifiedAt = row['verified_at']?.toString();
    if (receiptNumber == null ||
        memberName == null ||
        !treasurySections.contains(section) ||
        !treasuryCategories.containsKey(category) ||
        amount == null ||
        currency != 'ZMW' ||
        contributionDate == null ||
        receivedAt == null ||
        !treasuryPaymentMethods.containsKey(paymentMethod) ||
        verifiedAt == null) {
      throw const FormatException('Verified receipt details are incomplete.');
    }
    return TreasuryReceipt(
      receiptNumber: receiptNumber,
      memberName: memberName,
      section: section!,
      category: category!,
      amount: amount,
      currency: currency!,
      contributionDate: contributionDate,
      receivedAt: receivedAt,
      paymentMethod: paymentMethod!,
      verifiedAt: verifiedAt,
    );
  }

  final String receiptNumber;
  final String memberName;
  final String section;
  final String category;
  final double amount;
  final String currency;
  final DateTime contributionDate;
  final String receivedAt;
  final String paymentMethod;
  final String verifiedAt;
}

class TreasuryRecordedContribution {
  const TreasuryRecordedContribution({
    required this.contributionId,
    required this.receiptNumber,
    required this.verifiedAt,
  });

  factory TreasuryRecordedContribution.fromMap(Map<String, dynamic> row) {
    final id = row['contribution_id']?.toString();
    final receiptNumber = row['receipt_number']?.toString();
    final verifiedAt = row['verified_at']?.toString();
    if (id == null || receiptNumber == null || verifiedAt == null) {
      throw const FormatException('The contribution receipt was not returned.');
    }
    return TreasuryRecordedContribution(
      contributionId: id,
      receiptNumber: receiptNumber,
      verifiedAt: verifiedAt,
    );
  }

  final String contributionId;
  final String receiptNumber;
  final String verifiedAt;
}

double? _number(dynamic value) {
  if (value is num) return value.toDouble();
  return double.tryParse(value?.toString() ?? '');
}

int? _integer(dynamic value) {
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '');
}
