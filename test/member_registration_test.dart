import 'package:flutter_test/flutter_test.dart';

import 'package:rcz_kanyama/core/member_registration.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('new member registration is reported as registered', () {
    final result = MemberRegistrationResult.fromResponse({
      'status': 'member_registered',
      'device_id': 'new-device',
    });

    expect(result.status, MemberRegistrationStatus.registered);
    expect(result.isRegistered, isTrue);
    expect(result.deviceId, 'new-device');
  });

  test('a linked member record reports the server device id', () {
    final result = MemberRegistrationResult.fromResponse({
      'status': 'member_reconnected',
      'device_id': 'existing-device',
    });

    expect(result.status, MemberRegistrationStatus.reconnected);
    expect(result.isRegistered, isTrue);
    expect(result.deviceId, 'existing-device');
  });

  test('existing member detection carries the safe match summary', () {
    final result = MemberRegistrationResult.fromResponse({
      'status': 'existing_member_found',
      'match_count': 2,
      'member_name': 'Grace Phiri',
      'member_section': 'B2',
      'device_id': 'must-not-be-used',
    });

    expect(result.status, MemberRegistrationStatus.existingMemberFound);
    expect(result.isRegistered, isFalse);
    expect(result.matchCount, 2);
    expect(result.memberName, 'Grace Phiri');
    expect(result.memberSection, 'B2');
    // Existing-member matches never expose or reuse another member's device id.
    expect(result.deviceId, isNull);
  });

  test('device collision is a retry signal, not a registration', () {
    final result = MemberRegistrationResult.fromResponse({
      'status': 'device_in_use',
    });

    expect(result.status, MemberRegistrationStatus.deviceInUse);
    expect(result.isRegistered, isFalse);
    expect(result.deviceId, isNull);
  });

  test('unknown or missing statuses are rejected', () {
    expect(
      () => MemberRegistrationResult.fromResponse({'status': 'mystery'}),
      throwsFormatException,
    );
    expect(
      () => MemberRegistrationResult.fromResponse({'status': null}),
      throwsFormatException,
    );
    expect(
      () => MemberRegistrationResult.fromResponse('not-a-map'),
      throwsFormatException,
    );
  });

  test('successful statuses require a non-empty device id', () {
    for (final status in ['member_registered', 'member_reconnected']) {
      expect(
        () => MemberRegistrationResult.fromResponse({'status': status}),
        throwsFormatException,
        reason: status,
      );
      expect(
        () => MemberRegistrationResult.fromResponse({
          'status': status,
          'device_id': '',
        }),
        throwsFormatException,
        reason: status,
      );
      expect(
        () => MemberRegistrationResult.fromResponse({
          'status': status,
          'device_id': null,
        }),
        throwsFormatException,
        reason: status,
      );
    }
  });

  test(
    'legacy fallback is limited to a genuinely missing six-arg function',
    () {
      expect(
        isMissingSixArgumentRegisterMemberFunction(
          const PostgrestException(
            message:
                'Could not find the function public.register_member('
                'p_app_version, p_confirm_new_member, p_device_id, p_name, '
                'p_phone, p_section) in the schema cache',
            code: 'PGRST202',
          ),
        ),
        isTrue,
      );
      expect(
        isMissingSixArgumentRegisterMemberFunction(
          const PostgrestException(
            message: 'Could not find the function public.other_member_function',
            code: 'PGRST202',
          ),
        ),
        isFalse,
      );
      expect(
        isMissingSixArgumentRegisterMemberFunction(
          const PostgrestException(
            message: 'permission denied for function register_member',
            code: '42501',
          ),
        ),
        isFalse,
      );
      expect(
        isMissingSixArgumentRegisterMemberFunction(
          const PostgrestException(
            message: 'register_member failed a check',
            code: 'P0001',
          ),
        ),
        isFalse,
      );
    },
  );
}
