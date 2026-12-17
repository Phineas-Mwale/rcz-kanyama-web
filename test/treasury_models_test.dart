import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/features/treasury/domain/treasury_models.dart';

void main() {
  test('Treasury uses exactly the 16 congregation sections', () {
    expect(treasurySections, [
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
    ]);
  });

  test('Treasury member parsing rejects an unknown section', () {
    expect(
      () => TreasuryMember.fromMap({
        'device_id': 'member-device',
        'member_name': 'Member Name',
        'section': 'C9',
      }),
      throwsFormatException,
    );
  });

  test('member directory parsing carries phone and linked identity safely', () {
    final member = TreasuryMember.fromMap({
      'device_id': 'member-device',
      'member_name': 'Grace Phiri',
      'phone': '0971234567',
      'section': 'B2',
      'linked_user_id': '0f1e2d3c-4b5a-6978-8a9b-0c1d2e3f4a5b',
      'has_linked_account': true,
    });

    expect(member.name, 'Grace Phiri');
    expect(member.phone, '0971234567');
    expect(member.section, 'B2');
    expect(member.linkedAuthUserId, '0f1e2d3c-4b5a-6978-8a9b-0c1d2e3f4a5b');
    expect(member.hasLinkedIdentity, isTrue);
    expect(member.initials, 'GP');
  });

  test('legacy member rows remain usable without a linked account', () {
    final member = TreasuryMember.fromMap({
      'device_id': 'legacy-device',
      'member_name': 'Peter Mwale',
      'section': 'A1',
    });

    expect(member.phone, isNull);
    expect(member.linkedAuthUserId, isNull);
    expect(member.hasLinkedIdentity, isFalse);
  });

  test('live directory rows expose assignment state without identifiers', () {
    final member = TreasuryMember.fromMap({
      'member_device_id': 'member-device',
      'member_name': 'John Zulu',
      'phone': '0966000111',
      'section': 'D2',
      'treasury_role': 'vice_treasurer',
      'treasury_active': true,
      'can_assign': false,
    });

    expect(member.deviceId, 'member-device');
    expect(member.treasuryRole, 'vice_treasurer');
    expect(member.treasuryRoleLabel, 'Vice Treasurer');
    expect(member.treasuryActive, isTrue);
    expect(member.canAssign, isFalse);
    expect(member.hasActiveTreasuryRole, isTrue);
  });

  test('live directory rows support available and unlinked members', () {
    final available = TreasuryMember.fromMap({
      'member_device_id': 'available-member',
      'member_name': 'Esther Tembo',
      'section': 'F1',
      'treasury_role': null,
      'treasury_active': false,
      'can_assign': true,
    });
    final blocked = TreasuryMember.fromMap({
      'member_device_id': 'blocked-member',
      'member_name': 'Paul Nyirenda',
      'section': 'F2',
      'can_assign': false,
    });

    expect(available.treasuryRole, isNull);
    expect(available.hasActiveTreasuryRole, isFalse);
    expect(available.canAssign, isTrue);
    expect(blocked.canAssign, isFalse);
  });

  test('contribution summary parsing accepts aggregate aliases', () {
    final totals = TreasuryContributionTotals.tryParse([
      {
        'all_time_total': '1250.50',
        'all_time_count': 7,
        'year_total': 420.0,
        'year_count': 3,
        'month_total': 140,
        'month_count': 1,
      },
    ]);

    expect(totals, isNotNull);
    expect(totals!.allTimeTotal, 1250.5);
    expect(totals.allTimeCount, 7);
    expect(totals.yearTotal, 420);
    expect(totals.yearCount, 3);
    expect(totals.monthTotal, 140);
    expect(totals.monthCount, 1);
  });

  test('contribution summary parsing returns null for unknown shapes', () {
    expect(TreasuryContributionTotals.tryParse([]), isNull);
    expect(
      TreasuryContributionTotals.tryParse([
        {'label': 'Tithe'},
      ]),
      isNull,
    );
  });

  test('officer parsing keeps appointment and deactivation dates', () {
    final officer = TreasuryOfficer.fromMap({
      'user_id': 'officer-id',
      'role': 'vice_treasurer',
      'display_name': 'Mary Banda',
      'is_active': false,
      'appointed_at': '2025-02-01T08:00:00Z',
      'deactivated_at': '2026-01-15T12:30:00Z',
    });

    expect(officer.roleLabel, 'Vice Treasurer');
    expect(officer.isActive, isFalse);
    expect(officer.appointedAt, DateTime.parse('2025-02-01T08:00:00Z'));
    expect(officer.deactivatedAt, DateTime.parse('2026-01-15T12:30:00Z'));
  });
}
