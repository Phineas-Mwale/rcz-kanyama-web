import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/features/secretariat/domain/secretariat_helpers.dart';

void main() {
  final members = <Map<String, dynamic>>[
    {'name': 'Grace Phiri', 'phone': '0971111111', 'section': 'B2'},
    {'name': 'John Banda', 'phone': '0972222222', 'section': 'A1'},
    {'name': 'Ruth Zulu', 'phone': '0973333333', 'section': 'B2'},
  ];

  test('member filtering combines section and search query', () {
    expect(filterSecretariatMembers(members).length, 3);
    expect(
      filterSecretariatMembers(members, section: 'B2').map((m) => m['name']),
      ['Grace Phiri', 'Ruth Zulu'],
    );
    expect(
      filterSecretariatMembers(members, query: 'banda').single['name'],
      'John Banda',
    );
    expect(
      filterSecretariatMembers(
        members,
        section: 'B2',
        query: '0973',
      ).single['name'],
      'Ruth Zulu',
    );
    expect(
      filterSecretariatMembers(members, section: 'C2', query: 'grace'),
      isEmpty,
    );
  });

  test('largest section handles ties, empty data and missing sections', () {
    expect(largestSecretariatSection(members), 'B2');
    expect(largestSecretariatSection(const []), '—');
    expect(
      largestSecretariatSection([
        {'section': 'A1'},
        {'section': null},
      ]),
      'A1',
    );
  });

  test('recovery reason labels and initials are safe', () {
    expect(
      secretariatRecoveryReasonLabel('phone_verification'),
      contains('Phone verification'),
    );
    expect(
      secretariatRecoveryReasonLabel('member_profile_change'),
      contains('profile'),
    );
    expect(secretariatRecoveryReasonLabel('other'), contains('verification'));
    expect(secretariatMemberInitials('Grace Phiri'), 'GP');
    expect(secretariatMemberInitials('grace'), 'G');
    expect(secretariatMemberInitials('   '), '?');
  });

  test('dashboard keeps four destinations and existing workflows', () {
    final dashboard = File(
      'lib/features/secretariat/presentation/secretariat_dashboard_page.dart',
    ).readAsStringSync();
    final state = dashboard.substring(
      0,
      dashboard.indexOf('class _OverviewScreen'),
    );
    final main = File('lib/main.dart').readAsStringSync();
    final recoveryService = File(
      'lib/features/secretariat/data/secretariat_recovery_service.dart',
    ).readAsStringSync();

    expect(dashboard.contains('NavigationBar('), isTrue);
    expect(dashboard.contains('IndexedStack('), isTrue);
    for (final label in ['Overview', 'Notices', 'Recoveries', 'Members']) {
      expect(dashboard.contains("label: '$label'"), isTrue, reason: label);
    }
    expect(dashboard.contains('_OverviewScreen'), isTrue);
    expect(dashboard.contains('_NoticesScreen'), isTrue);
    expect(dashboard.contains('_RecoveriesScreen'), isTrue);
    expect(dashboard.contains('_MembersScreen'), isTrue);

    // Existing Supabase operations and realtime subscription remain wired.
    expect(state.contains("from('church_notices')"), isTrue);
    expect(state.contains("from('members')"), isTrue);
    expect(state.contains('_recoveryService.listRecoveryRequests'), isTrue);
    expect(state.contains('_recoveryService.reviewRecoveryRequest'), isTrue);
    expect(
      recoveryService.contains("rpc('list_member_recovery_requests')"),
      isTrue,
    );
    expect(
      recoveryService.contains("'review_member_recovery_request'"),
      isTrue,
    );
    expect(state.contains('channel('), isTrue);
    expect(state.contains('removeChannel'), isTrue);
    expect(state.contains('_cleanupExpiredPhotos'), isTrue);
    expect(state.contains('_exportMembers'), isTrue);
    expect(state.contains('_signOut'), isTrue);

    // The old monolithic dashboard class was removed from main.dart.
    expect(main.contains('class SecretariatDashboardPage'), isFalse);
    expect(
      main.contains(
        "import 'features/secretariat/presentation/secretariat_dashboard_page.dart';",
      ),
      isTrue,
    );
    expect(main.contains('SecretariatDashboardPage('), isTrue);
  });
}
