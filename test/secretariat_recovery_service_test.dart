import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rcz_kanyama/features/secretariat/data/secretariat_recovery_service.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

http.Response _json(http.Request request, Object body, {int status = 200}) =>
    http.Response(
      jsonEncode(body),
      status,
      request: request,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

SecretariatRecoveryService _service(
  Future<http.Response> Function(http.Request request) handler,
) => SecretariatRecoveryService(
  client: SupabaseClient(
    'https://example.supabase.co',
    'test-anon-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient(handler),
  ),
);

Map<String, dynamic> _requestRow({
  String requestId = 'request-1',
  Object? candidates,
}) => {
  'request_id': requestId,
  'submitted_name': 'Grace Phiri',
  'submitted_phone': '0971234567',
  'submitted_section': 'C2',
  'reason': 'phone_verification',
  'created_at': '2026-02-08T10:15:00Z',
  'candidates':
      candidates ??
      [
        {
          'device_id': 'member-device',
          'name': 'Grace Phiri',
          'phone': '0971234567',
          'section': 'B2',
          'registered_at': '2025-01-01T00:00:00Z',
        },
      ],
};

void main() {
  test('recovery request list validates rows and candidates', () async {
    final service = _service((request) async {
      expect(request.url.path, endsWith('/rpc/list_member_recovery_requests'));
      return _json(request, [_requestRow()]);
    });

    final rows = await service.listRecoveryRequests();

    expect(rows, hasLength(1));
    expect(rows.single['request_id'], 'request-1');
    expect(rows.single['candidates'], hasLength(1));
  });

  test('malformed recovery list responses are rejected', () async {
    final invalidRows = <Object>[
      'not-a-list',
      [
        {'submitted_name': 'Grace Phiri', 'candidates': <Object>[]},
      ],
      [_requestRow(candidates: 'not-a-list')],
      [
        _requestRow(candidates: [<String, dynamic>{}]),
      ],
    ];

    for (final response in invalidRows) {
      final service = _service((request) async => _json(request, response));
      await expectLater(
        service.listRecoveryRequests(),
        throwsFormatException,
        reason: response.toString(),
      );
    }
  });

  test(
    'reconnect sends the selected candidate and confirms the same record',
    () async {
      final service = _service((request) async {
        final body = jsonDecode(request.body) as Map<String, dynamic>;
        expect(body['p_request_id'], isA<String>());
        expect(body['p_action'], isA<String>());
        expect(body['p_candidate_device_id'], isA<String>());
        expect(body['p_request_id'], 'request-1');
        expect(body['p_action'], 'reconnect');
        expect(body['p_candidate_device_id'], 'member-device');
        return _json(request, {
          'status': 'reconnected',
          'device_id': 'member-device',
        });
      });

      final result = await service.reviewRecoveryRequest(
        requestId: 'request-1',
        action: 'reconnect',
        candidateDeviceId: 'member-device',
      );

      expect(result.status, 'reconnected');
      expect(result.deviceId, 'member-device');
    },
  );

  test('review arguments are validated before the RPC is called', () async {
    var called = false;
    final service = _service((request) async {
      called = true;
      return _json(request, {'status': 'rejected'});
    });

    await expectLater(
      service.reviewRecoveryRequest(requestId: ' ', action: 'reject'),
      throwsFormatException,
    );
    await expectLater(
      service.reviewRecoveryRequest(requestId: 'request-1', action: 'mystery'),
      throwsFormatException,
    );
    await expectLater(
      service.reviewRecoveryRequest(
        requestId: 'request-1',
        action: 'reconnect',
      ),
      throwsFormatException,
    );
    await expectLater(
      service.reviewRecoveryRequest(
        requestId: 'request-1',
        action: 'register_new',
        candidateDeviceId: 'member-device',
      ),
      throwsFormatException,
    );
    expect(called, isFalse);
  });

  test('a review response must match the requested action', () async {
    final mismatches = <String, Object>{
      'reject': {'status': 'reconnected', 'device_id': 'member-device'},
      'register_new': {'status': 'reconnected', 'device_id': 'member-device'},
      'reconnect': {'status': 'registered_new'},
    };

    for (final entry in mismatches.entries) {
      final service = _service((request) async => _json(request, entry.value));
      await expectLater(
        service.reviewRecoveryRequest(
          requestId: 'request-1',
          action: entry.key,
          candidateDeviceId: entry.key == 'reconnect' ? 'member-device' : null,
        ),
        throwsFormatException,
        reason: entry.key,
      );
    }
  });

  test(
    'reconnect rejects a different record than the selected candidate',
    () async {
      final service = _service(
        (request) async => _json(request, {
          'status': 'reconnected',
          'device_id': 'other-device',
        }),
      );

      await expectLater(
        service.reviewRecoveryRequest(
          requestId: 'request-1',
          action: 'reconnect',
          candidateDeviceId: 'member-device',
        ),
        throwsFormatException,
      );
    },
  );

  test('reject and register-new parse their explicit statuses', () async {
    final service = _service((request) async {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      return _json(request, {
        'status': body['p_action'] == 'reject' ? 'rejected' : 'registered_new',
      });
    });

    final rejected = await service.reviewRecoveryRequest(
      requestId: 'request-1',
      action: 'reject',
    );
    final registered = await service.reviewRecoveryRequest(
      requestId: 'request-2',
      action: 'register_new',
    );

    expect(rejected.status, 'rejected');
    expect(registered.status, 'registered_new');
  });

  test('candidate and request helpers use the correct identifiers', () {
    final request = _requestRow(requestId: 'request-9');
    final candidate =
        (request['candidates'] as List).single as Map<String, dynamic>;

    expect(recoveryRequestId(request), 'request-9');
    expect(recoveryCandidateDeviceId(candidate), 'member-device');
    expect(
      validateRecoveryCandidate(request, ' member-device '),
      'member-device',
    );
    expect(
      () => validateRecoveryCandidate(request, 'a-different-member'),
      throwsFormatException,
    );
  });

  test('candidate identifiers accept the confirmed list aliases', () {
    final aliased = _requestRow(
      requestId: 'request-10',
      candidates: [
        {
          'member_device_id': 'member-device',
          'name': 'Grace Phiri',
          'phone': '0971234567',
          'section': 'B2',
          'linked_to_another_account': true,
        },
      ],
    );
    final candidate = (aliased['candidates'] as List).single;
    final values = Map<String, dynamic>.from(candidate as Map);

    expect(recoveryCandidateDeviceId(values), 'member-device');
    expect(recoveryCandidateLinkedToAnotherAccount(values), isTrue);
    // The dashboard validates against the same list before the RPC call.
    expect(
      validateRecoveryCandidate(aliased, 'member-device'),
      'member-device',
    );
    expect(
      recoveryCandidateLinkedToAnotherAccount({'device_id': 'unlinked-member'}),
      isFalse,
    );
  });

  test('review accepts confirmed live response shapes', () {
    final shapes = <Object>[
      {'status': 'reconnected', 'device_id': 'member-device'},
      [
        {'status': 'reconnected', 'device_id': 'member-device'},
      ],
      jsonEncode({'status': 'reconnected', 'device_id': 'member-device'}),
      {
        'status': 'approved',
        'outcome': 'reconnected',
        'device_id': 'member-device',
      },
      {'outcome': 'reconnected', 'member_device_id': 'member-device'},
      {'status': 'reconnected'},
    ];

    for (final shape in shapes) {
      final result = parseReviewRecoveryResponse(
        shape,
        action: 'reconnect',
        candidateDeviceId: 'member-device',
      );
      expect(result.status, 'reconnected');
      expect(result.deviceId, 'member-device');
    }
  });

  test('an unreadable response is reported as unconfirmed, not rejected', () {
    final service = _service((request) async => _json(request, {'ok': true}));

    expect(
      () => service.reviewRecoveryRequest(
        requestId: 'request-1',
        action: 'reconnect',
        candidateDeviceId: 'member-device',
      ),
      throwsA(isA<RecoveryReviewUnconfirmedException>()),
    );
  });

  test('ownership and stale-state rejections get clear messages', () {
    final ownership = recoveryReviewErrorMessage(
      const PostgrestException(
        message: 'This member record is linked to another app account.',
        code: 'P0001',
      ),
    );
    expect(ownership, contains('another app account'));
    expect(ownership, isNot(contains('P0001')));

    final stale = recoveryReviewErrorMessage(
      const PostgrestException(
        message: 'This recovery request is no longer pending.',
        code: 'P0001',
      ),
    );
    expect(stale, contains('already been reviewed'));

    final invalid = recoveryReviewErrorMessage(
      const PostgrestException(
        message:
            'The selected member record is not a valid match for this '
            'request.',
        code: 'P0001',
      ),
    );
    expect(invalid, contains('do not match'));
    expect(invalid, isNot(contains('Refresh')));

    final ambiguous = recoveryReviewErrorMessage(
      const PostgrestException(
        message:
            'More than one member record matches these details. Resolve the '
            'duplicate records before reconnecting.',
        code: 'P0001',
      ),
    );
    expect(ambiguous, contains('duplicate records'));
    expect(ambiguous, isNot(contains('P0001')));

    final alreadyLinked = recoveryReviewErrorMessage(
      const PostgrestException(
        message:
            'This app account is already connected to another member '
            'record.',
        code: 'P0001',
      ),
    );
    expect(alreadyLinked, contains('different member record'));
  });

  test('review diagnostics retain RPC arguments and PostgREST fields', () {
    final diagnostic = recoveryReviewDiagnostic(
      const PostgrestException(
        message: 'This member record is linked to another app account.',
        code: 'P0001',
        details: 'candidate record conflict',
        hint: 'Refresh the list.',
      ),
      rpc: 'review_member_recovery_request',
      args: {
        'p_request_id': 'request-1',
        'p_action': 'reconnect',
        'p_candidate_device_id': 'member-device',
      },
    );

    expect(diagnostic, contains('rpc=review_member_recovery_request'));
    expect(diagnostic, contains('p_request_id=request-1'));
    expect(diagnostic, contains('p_action=reconnect'));
    expect(diagnostic, contains('p_candidate_device_id=member-device'));
    expect(diagnostic, contains('code=P0001'));
    expect(
      diagnostic,
      contains('message=This member record is linked to another app account.'),
    );
    expect(diagnostic, contains('details=candidate record conflict'));
    expect(diagnostic, contains('hint=Refresh the list.'));
  });

  test('a reviewed request leaves the local queue immediately', () {
    final remaining = removeRecoveryRequest([
      _requestRow(requestId: 'request-a'),
      _requestRow(requestId: 'request-b'),
    ], ' request-a ');

    expect(remaining, hasLength(1));
    expect(remaining.single['request_id'], 'request-b');
  });
}
