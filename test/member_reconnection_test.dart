import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/core/app_error.dart';
import 'package:rcz_kanyama/core/member_reconnection.dart';
import 'package:rcz_kanyama/features/members/domain/member_sections.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('expired or missing sessions produce a safe reconnection outcome', () {
    final expired = memberReconnectionErrorMessage(
      const PostgrestException(message: 'JWT expired', code: 'PGRST301'),
    );
    expect(expired, memberSessionUnavailableMessage);
    expect(expired, isNot(contains('JWT')));

    final missing = memberReconnectionErrorMessage(
      const AuthException('Auth session missing!'),
    );
    expect(missing, memberSessionUnavailableMessage);

    final required = memberReconnectionErrorMessage(
      const PostgrestException(
        message: 'A signed-in app session is required to request recovery.',
        code: 'P0001',
      ),
    );
    expect(required, memberSessionUnavailableMessage);
  });

  test('network failures keep friendly offline and timeout messages', () {
    final offline = memberReconnectionErrorMessage(
      const SocketException('Failed host lookup: xyz.supabase.co'),
    );
    expect(offline, offlineMessage);
    expect(offline, isNot(contains('supabase')));

    expect(
      memberReconnectionErrorMessage(TimeoutException('request timed out')),
      connectionInterruptedMessage,
    );
  });

  test('device-in-use retries once and then guides the member safely', () {
    expect(memberDeviceInUseMessage, contains('device'));
    expect(memberDeviceInUseMessage, contains('Secretariat'));
    expect(
      memberReconnectionErrorMessage(
        const AppMessageException(memberDeviceInUseMessage),
      ),
      memberDeviceInUseMessage,
    );

    final service = File(
      'lib/features/members/data/member_recovery_service.dart',
    ).readAsStringSync();
    expect(
      service.contains('for (var attempt = 0; attempt < 2; attempt++)'),
      isTrue,
    );
    expect(service.contains('MemberRegistrationStatus.deviceInUse'), isTrue);
    expect(
      service.contains(
        'throw const AppMessageException(memberDeviceInUseMessage)',
      ),
      isTrue,
    );
  });

  test('existing member matches remain explicit and use direct recovery', () {
    final main = File('lib/main.dart').readAsStringSync();
    expect(main.contains("'Existing member record found'"), isTrue);
    expect(main.contains("'Recover My Membership'"), isTrue);
    expect(main.contains("'Register as new'"), isTrue);
    expect(main.contains("'Not now'"), isTrue);
    expect(main.contains("'Request account recovery'"), isFalse);
    expect(main.contains("'Recovery request sent'"), isFalse);
    expect(main.contains('MemberRecoveryPage'), isTrue);

    final dialog = main.substring(
      main.indexOf('Future<void> _showExistingMemberDialog'),
      main.indexOf('Widget _softGlow('),
    );
    final recoveryCondition = dialog.indexOf(
      'choice != _ExistingMemberChoice.recovery',
    );
    expect(recoveryCondition, greaterThan(0));
    // Recovery is only requested after the explicit recovery choice.
    expect(
      dialog.substring(0, recoveryCondition).contains('_openRecovery'),
      isFalse,
    );
    expect(
      dialog.substring(0, recoveryCondition).contains('onRecover('),
      isFalse,
    );
    expect(
      dialog.substring(recoveryCondition).contains('await _openRecovery();'),
      isTrue,
    );
  });

  test('direct reconnect parser accepts tolerant success shapes', () {
    final fromMap = parseDirectReconnectResponse({
      'status': 'reconnected',
      'device_id': 'original-device',
      'name': 'Grace Phiri',
      'phone': '+260971234567',
      'section': 'B2',
    });
    expect(fromMap.deviceId, 'original-device');
    expect(fromMap.profile, isNotNull);
    expect(fromMap.profile!.name, 'Grace Phiri');
    expect(fromMap.profile!.phone, '0971234567');
    expect(fromMap.profile!.section, 'B2');

    final fromList = parseDirectReconnectResponse([
      {
        'status': 'reconnected',
        'device_id': 'original-device',
        'profile': {
          'name': 'Grace Phiri',
          'phone': '0971234567',
          'section': 'B2',
        },
      },
    ]);
    expect(fromList.deviceId, 'original-device');
    expect(fromList.profile!.section, 'B2');

    final fromString = parseDirectReconnectResponse(
      '{"device_id":"original-device","name":"Grace Phiri",'
      '"phone":"0971234567","section":"B2"}',
    );
    expect(fromString.deviceId, 'original-device');
    expect(fromString.profile!.name, 'Grace Phiri');

    // Missing status is accepted when the device id is present; an incomplete
    // profile defers confirmation to get_member_recovery_status.
    final partial = parseDirectReconnectResponse({
      'device_id': 'original-device',
      'name': 'Grace Phiri',
    });
    expect(partial.deviceId, 'original-device');
    expect(partial.profile, isNull);
  });

  test(
    'direct reconnect parser rejects non-success or incomplete payloads',
    () {
      expect(
        () => parseDirectReconnectResponse({'status': 'pending'}),
        throwsFormatException,
      );
      expect(
        () => parseDirectReconnectResponse({
          'status': 'rejected',
          'device_id': 'original-device',
        }),
        throwsFormatException,
      );
      expect(
        () => parseDirectReconnectResponse({'status': 'reconnected'}),
        throwsFormatException,
      );
      expect(
        () => parseDirectReconnectResponse({
          'status': 'reconnected',
          'device_id': '  ',
        }),
        throwsFormatException,
      );
      expect(() => parseDirectReconnectResponse([]), throwsFormatException);
      expect(
        () => parseDirectReconnectResponse('not json'),
        throwsFormatException,
      );
      expect(() => parseDirectReconnectResponse(null), throwsFormatException);
    },
  );

  test('direct reconnect errors map to safe, distinct messages', () {
    expect(
      memberReconnectionErrorMessage(
        const PostgrestException(
          message:
              'No member record matches the provided name, phone number and '
              'section.',
          code: 'P0001',
        ),
      ),
      memberRecoveryNoMatchMessage,
    );
    expect(
      memberReconnectionErrorMessage(
        const PostgrestException(
          message: 'More than one member record matches these details.',
          code: 'P0001',
        ),
      ),
      memberRecoveryAmbiguousMessage,
    );
    expect(memberRecoveryAmbiguousMessage, contains('Secretariat'));
    expect(memberRecoveryNoMatchMessage, isNot(contains('P0001')));
  });

  test('pending, rejected and guest statuses have distinct safe outcomes', () {
    expect(
      parseMemberRecoveryStatus({
        'status': 'approved',
        'device_id': 'member-device',
        'name': 'Grace Phiri',
        'phone': '0971234567',
        'section': 'B2',
      }),
      MemberRecoveryStatus.approved,
    );
    expect(
      parseMemberRecoveryStatus({
        'status': 'pending',
        'request_id': 'request-1',
      }),
      MemberRecoveryStatus.pending,
    );
    expect(
      parseMemberRecoveryStatus({
        'status': 'rejected',
        'request_id': 'request-1',
      }),
      MemberRecoveryStatus.rejected,
    );
    expect(
      parseMemberRecoveryStatus({'status': 'guest'}),
      MemberRecoveryStatus.guest,
    );
    expect(
      () => parseMemberRecoveryStatus({'status': 'mystery'}),
      throwsFormatException,
    );
    expect(() => parseMemberRecoveryStatus('bad'), throwsFormatException);
    expect(
      () => parseMemberRecoveryStatus({'status': 'approved'}),
      throwsFormatException,
    );
    expect(
      () => parseMemberRecoveryStatus({'status': 'pending'}),
      throwsFormatException,
    );

    expect(
      memberRecoveryStatusMessage(MemberRecoveryStatus.pending),
      memberRecoveryPendingMessage,
    );
    expect(
      memberRecoveryStatusMessage(MemberRecoveryStatus.rejected),
      memberRecoveryRejectedMessage,
    );
    expect(
      memberRecoveryStatusMessage(MemberRecoveryStatus.guest),
      memberRecoveryGuestMessage,
    );
    expect(
      memberRecoveryStatusMessage(MemberRecoveryStatus.approved),
      memberRecoveryVerifiedMessage,
    );
  });

  test('Secretariat review and ownership conflicts never expose internals', () {
    expect(
      memberReconnectionErrorMessage(
        const PostgrestException(
          message: 'MEMBER_SECRETARIAT_REVIEW',
          code: 'P0001',
        ),
      ),
      memberSecretariatReviewMessage,
    );

    final ownership = memberReconnectionErrorMessage(
      const PostgrestException(
        message: 'This member record is linked to another app account.',
        code: 'P0001',
      ),
    );
    expect(ownership, memberAccountLinkedElsewhereMessage);
    expect(ownership, isNot(contains('auth')));

    final permission = memberReconnectionErrorMessage(
      const PostgrestException(
        message: 'new row violates row-level security policy',
        code: '42501',
        details: 'relation "public.member_recovery_requests"',
      ),
    );
    expect(permission, permissionDeniedMessage);
    expect(permission, isNot(contains('member_recovery_requests')));
    expect(permission, isNot(contains('row-level security')));
  });

  test('no match, malformed responses and unexpected failures stay safe', () {
    final noMatch = memberReconnectionErrorMessage(
      const PostgrestException(
        message:
            'No possible existing member was found for Secretariat review.',
        code: 'P0001',
      ),
    );
    expect(noMatch, memberRecoveryNoMatchMessage);

    final unexpected = memberReconnectionErrorMessage(
      const PostgrestException(
        message: 'duplicate key value violates unique constraint',
        code: '23505',
        details:
            'Key (id)=(11111111-2222-3333-4444-555555555555) already exists.',
      ),
    );
    expect(unexpected, genericFailureMessage);
    expect(unexpected, isNot(contains('11111111')));
    expect(unexpected, isNot(contains('unique constraint')));

    final missingFunction = memberReconnectionErrorMessage(
      const PostgrestException(
        message: 'Could not find the function public.register_member',
        code: 'PGRST202',
      ),
    );
    expect(missingFunction, serverUnavailableMessage);

    expect(
      memberReconnectionErrorMessage(
        const AppMessageException(memberRecoveryNotConfirmedMessage),
      ),
      memberRecoveryNotConfirmedMessage,
    );
  });

  test('there are exactly 16 member sections and no C3', () {
    expect(memberSections, hasLength(16));
    expect(memberSections.toSet(), hasLength(16));
    expect(memberSections, isNot(contains('C3')));
    expect(
      memberSections,
      containsAll(<String>['A1', 'B3', 'C1', 'C2', 'D3', 'E2', 'F3']),
    );
  });

  test('six-arg register_member and aligned recovery SQL are present', () {
    final sql = File('supabase/member_recovery.sql')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(
      sql.contains(
        'create function public.register_member(\n'
        '  p_device_id text,\n'
        '  p_name text,\n'
        '  p_phone text,\n'
        '  p_section text,\n'
        "  p_app_version text default '1.0.0',\n"
        '  p_confirm_new_member boolean default false\n'
        ')',
      ),
      isTrue,
    );
    expect(sql, isNot(contains("'C3'")));

    final request = sql.substring(
      sql.indexOf('create or replace function public.request_member_recovery'),
      sql.indexOf(
        'create or replace function public.list_member_recovery_requests',
      ),
    );
    expect(request.contains('right(v_phone, 9)'), isTrue);
    expect(
      request.contains(
        'or (member.auth_user_id is null and member.section = p_section)',
      ),
      isTrue,
    );

    final list = sql.substring(
      sql.indexOf(
        'create or replace function public.list_member_recovery_requests',
      ),
      sql.indexOf(
        'create or replace function public.review_member_recovery_request',
      ),
    );
    expect(list.contains('coalesce(request.submitted_phone'), isTrue);
    expect(list.contains('member.auth_user_id is null'), isTrue);
    expect(
      list.contains('and member.section = request.submitted_section'),
      isTrue,
    );

    final review = sql.substring(
      sql.indexOf(
        'create or replace function public.review_member_recovery_request',
      ),
      sql.indexOf(
        'create or replace function public.get_member_recovery_status',
      ),
    );
    expect(
      review.contains('or member.section = v_request.submitted_section'),
      isFalse,
    );
    expect(
      review.contains(
        'v_candidate.auth_user_id is not null\n'
        '    and v_candidate.auth_user_id <> v_request.requester_user_id',
      ),
      isTrue,
    );
    // A linked record is transferred after a strong match, not refused solely
    // because the requesting Auth account changed.
    expect(
      review.contains('This member record is linked to another app account.'),
      isFalse,
    );
    expect(review.contains("outcome = 'reconnected'"), isTrue);
    expect(review.contains('previous_auth_user_id'), isTrue);
    expect(
      review.contains('More than one member record matches these details.'),
      isTrue,
    );
  });

  test('applied direct-reconnect migration preserves member records', () {
    final migration = File(
      'supabase/migrations/'
      'direct_member_reconnection_without_secretariat_approval.sql',
    ).readAsStringSync().replaceAll('\r\n', '\n').toLowerCase();
    expect(
      migration.contains(
        'create or replace function public.reconnect_member_direct(',
      ),
      isTrue,
    );
    expect(migration.contains('p_device_id text'), isTrue);
    expect(migration.contains('p_name text'), isTrue);
    expect(migration.contains('p_phone text'), isTrue);
    expect(migration.contains('p_section text'), isTrue);
    // Only auth ownership changes; device_id and member/Treasury rows stay.
    expect(
      migration.contains(
        'update public.members\n    set auth_user_id = v_user_id',
      ),
      isTrue,
    );
    expect(migration.contains('delete from public.members'), isFalse);
    expect(migration.contains('delete from public.treasury'), isFalse);
    expect(migration.contains('update public.treasury'), isFalse);
    expect(migration.contains("'status', 'reconnected'"), isTrue);
    expect(migration.contains("outcome = 'reconnected'"), isTrue);
    expect(migration.contains('previous_auth_user_id'), isTrue);
    expect(migration.contains('more than one member record matches'), isTrue);
    expect(migration.contains('no member record matches'), isTrue);
    expect(
      migration.contains(
        'grant execute on function public.reconnect_member_direct(text, text, text, text)\n'
        '  to authenticated;',
      ),
      isTrue,
    );
    expect(migration.contains('to anon'), isFalse);
    // A compatibility wrapper stays idempotent instead of duplicating logic.
    expect(
      migration.contains(
        'return public.reconnect_member_direct(p_device_id, p_name, p_phone, p_section);',
      ),
      isTrue,
    );
  });

  test('recovery RPC execution is granted to authenticated only', () {
    final sql = File('supabase/member_recovery.sql')
        .readAsStringSync()
        .replaceAll('\r\n', '\n');
    expect(
      sql.contains(
        'grant execute on function public.request_member_recovery(text, text, text, text)\n'
        '  to authenticated;',
      ),
      isTrue,
    );
    expect(sql.contains('to anon'), isFalse);
  });
}
