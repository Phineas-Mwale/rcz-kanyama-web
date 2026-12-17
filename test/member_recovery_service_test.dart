import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rcz_kanyama/core/app_error.dart';
import 'package:rcz_kanyama/core/member_reconnection.dart';
import 'package:rcz_kanyama/core/member_registration.dart';
import 'package:rcz_kanyama/features/members/data/member_recovery_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

const _userId = '4d2583da-8de4-49d3-9cd1-37a9a74f55bd';

http.Response _json(http.Request request, Object body, {int status = 200}) =>
    http.Response(
      jsonEncode(body),
      status,
      request: request,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

http.Response _empty(http.Request request, {int status = 201}) =>
    http.Response('', status, request: request);

String _base64Url(Map<String, dynamic> value) =>
    base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

Map<String, dynamic> _sessionJson({bool expired = false}) {
  final expiry =
      DateTime.now()
          .add(expired ? const Duration(hours: -1) : const Duration(hours: 1))
          .millisecondsSinceEpoch ~/
      1000;
  final token =
      '${_base64Url({'alg': 'none'})}.'
      '${_base64Url({'sub': _userId, 'exp': expiry, 'is_anonymous': true})}'
      '.signature';
  return {
    'access_token': token,
    'token_type': 'bearer',
    'expires_in': expired ? -3600 : 3600,
    'refresh_token': 'refresh-token',
    'user': {
      'id': _userId,
      'aud': 'authenticated',
      'role': 'authenticated',
      'created_at': '2026-01-01T00:00:00Z',
      'app_metadata': {
        'provider': 'anonymous',
        'providers': ['anonymous'],
      },
      'user_metadata': <String, dynamic>{},
      'is_anonymous': true,
    },
  };
}

class _Backend {
  _Backend(this.rpcHandler, {this.expiredAuth = false});

  final Future<http.Response> Function(http.Request request) rpcHandler;
  final bool expiredAuth;
  final List<http.Request> requests = [];
  int signUpCount = 0;

  Future<http.Response> handle(http.Request request) async {
    requests.add(request);
    final path = request.url.path;
    if (path.endsWith('/auth/v1/signup')) {
      signUpCount++;
      return _json(request, _sessionJson(expired: expiredAuth));
    }
    if (path.endsWith('/auth/v1/token')) {
      return _json(request, {
        'error': 'invalid_grant',
        'error_description': 'Invalid Refresh Token',
      }, status: 400);
    }
    return rpcHandler(request);
  }
}

class _Harness {
  _Harness._(this.client, this.preferences, this.backend, this.service);

  final SupabaseClient client;
  final SharedPreferences preferences;
  final _Backend backend;
  final MemberRecoveryService service;

  static Future<_Harness> create({
    required _Backend backend,
    Map<String, Object> initialPreferences = const {},
    bool preAuthenticate = true,
    String Function()? deviceIdGenerator,
  }) async {
    SharedPreferences.setMockInitialValues(initialPreferences);
    final preferences = await SharedPreferences.getInstance();
    final client = SupabaseClient(
      'https://example.supabase.co',
      'test-anon-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false),
      httpClient: MockClient(backend.handle),
    );
    if (preAuthenticate) {
      await client.auth.signInAnonymously();
    }
    final service = MemberRecoveryService(
      client: client,
      preferences: preferences,
      deviceIdGenerator: deviceIdGenerator ?? () => 'generated-device',
    );
    return _Harness._(client, preferences, backend, service);
  }

  List<http.Request> rpcCalls(String name) => backend.requests
      .where((request) => request.url.path.endsWith('/rpc/$name'))
      .toList(growable: false);
}

Map<String, dynamic> _requestBody(http.Request request) =>
    jsonDecode(request.body) as Map<String, dynamic>;

void main() {
  test(
    'first-time registration creates an anonymous session and registers',
    () async {
      final backend = _Backend((request) async {
        if (request.url.path.endsWith('/rpc/register_member')) {
          final body = _requestBody(request);
          expect(body['p_name'], 'Grace Phiri');
          expect(body['p_phone'], '0971234567');
          expect(body['p_section'], 'B2');
          expect(body['p_app_version'], '1.0.0');
          expect(body['p_confirm_new_member'], isFalse);
          return _json(request, {
            'status': 'member_registered',
            'device_id': 'device-new',
          });
        }
        return _json(request, {'message': 'unexpected request'}, status: 500);
      });
      final harness = await _Harness.create(
        backend: backend,
        preAuthenticate: false,
        deviceIdGenerator: () => 'device-new',
      );

      final result = await harness.service.registerMember(
        name: '  Grace Phiri  ',
        phone: '+260 971 234 567',
        section: 'B2',
      );

      expect(result.status, MemberRegistrationStatus.registered);
      expect(result.deviceId, 'device-new');
      expect(backend.signUpCount, 1);
      expect(harness.rpcCalls('register_member'), hasLength(1));
      expect(harness.preferences.getString('device_id'), 'device-new');
    },
  );

  test(
    'an existing member on the same device is never auto-reconnected',
    () async {
      final backend = _Backend((request) async {
        if (request.url.path.endsWith('/rpc/register_member')) {
          return _json(request, {
            'status': 'existing_member_found',
            'match_count': 1,
            'member_name': 'Grace Phiri',
            'member_section': 'B2',
          });
        }
        return _json(request, {'message': 'unexpected request'}, status: 500);
      });
      final harness = await _Harness.create(
        backend: backend,
        initialPreferences: {'device_id': 'device-existing'},
      );

      await expectLater(
        harness.service.registerMember(
          name: 'Grace Phiri',
          phone: '0971234567',
          section: 'B2',
        ),
        throwsA(
          isA<MemberExistingRecordDetected>()
              .having((error) => error.matchCount, 'matchCount', 1)
              .having((error) => error.memberName, 'memberName', 'Grace Phiri')
              .having((error) => error.secretariatReview, 'review', isFalse),
        ),
      );

      expect(harness.rpcCalls('request_member_recovery'), isEmpty);
      expect(harness.preferences.getString('device_id'), 'device-existing');
      expect(harness.backend.signUpCount, 1);
    },
  );

  test(
    'reinstallation reuses the restored session and generates a device id',
    () async {
      final backend = _Backend((request) async {
        if (request.url.path.endsWith('/rpc/register_member')) {
          expect(_requestBody(request)['p_device_id'], 'fresh-device');
          return _json(request, {
            'status': 'member_registered',
            'device_id': 'server-device',
          });
        }
        return _json(request, {'message': 'unexpected request'}, status: 500);
      });
      final harness = await _Harness.create(
        backend: backend,
        deviceIdGenerator: () => 'fresh-device',
      );

      final result = await harness.service.registerMember(
        name: 'Grace Phiri',
        phone: '0971234567',
        section: 'B2',
      );
      await harness.service.saveMemberProfile(
        name: 'Grace Phiri',
        phone: '0971234567',
        section: 'B2',
        deviceId: result.deviceId,
      );

      expect(backend.signUpCount, 1, reason: 'only the setup session');
      expect(harness.preferences.getString('device_id'), 'server-device');
      expect(harness.preferences.getString('member_name'), 'Grace Phiri');
    },
  );

  test(
    'cleared app data restores an approved member with the existing session',
    () async {
      final backend = _Backend((request) async {
        if (request.url.path.endsWith('/rpc/get_member_recovery_status')) {
          return _json(request, {
            'status': 'approved',
            'device_id': 'restored-device',
            'name': 'Grace Phiri',
            'phone': '+260 971 234 567',
            'section': 'B2',
          });
        }
        return _json(request, {'message': 'unexpected request'}, status: 500);
      });
      final harness = await _Harness.create(backend: backend);

      final profile = await harness.service.reconcileCachedMember();

      expect(profile, isNotNull);
      expect(profile!.deviceId, 'restored-device');
      expect(profile.phone, '0971234567');
      expect(harness.preferences.getString('member_name'), 'Grace Phiri');
      expect(harness.preferences.getString('member_phone'), '0971234567');
      expect(harness.preferences.getString('member_section'), 'B2');
      expect(harness.preferences.getString('device_id'), 'restored-device');
      expect(harness.preferences.getBool('is_guest'), isNull);
      expect(backend.signUpCount, 1);
      expect(harness.rpcCalls('register_member'), isEmpty);
    },
  );

  test(
    'direct recovery sends the local device id and restores immediately',
    () async {
      final backend = _Backend((request) async {
        if (request.url.path.endsWith('/rpc/reconnect_member_direct')) {
          final body = _requestBody(request);
          expect(body['p_name'], 'Grace Phiri');
          expect(body['p_phone'], '0971234567');
          expect(body['p_section'], 'C2');
          expect(body['p_device_id'], 'new-install-device');
          return _json(request, {
            'status': 'reconnected',
            'device_id': 'original-member-device',
            'name': 'Grace Phiri',
            'phone': '0971234567',
            'section': 'C2',
          });
        }
        return _json(request, {'message': 'unexpected request'}, status: 500);
      });
      final harness = await _Harness.create(
        backend: backend,
        initialPreferences: {
          'device_id': 'new-install-device',
          'is_guest': true,
        },
      );

      final profile = await harness.service.reconnectMemberDirect(
        name: '  Grace Phiri  ',
        phone: '+260 971 234 567',
        section: 'C2',
      );

      expect(profile.name, 'Grace Phiri');
      expect(profile.phone, '0971234567');
      expect(profile.section, 'C2');
      // The original device id is restored so the member's Treasury history
      // remains linked to exactly the same records.
      expect(profile.deviceId, 'original-member-device');
      expect(
        harness.preferences.getString('device_id'),
        'original-member-device',
      );
      expect(harness.preferences.getString('member_name'), 'Grace Phiri');
      expect(harness.preferences.getString('member_section'), 'C2');
      expect(harness.preferences.getBool('is_guest'), isNull);
      expect(harness.rpcCalls('reconnect_member_direct'), hasLength(1));
      expect(harness.rpcCalls('request_member_recovery'), isEmpty);
      expect(harness.rpcCalls('register_member'), isEmpty);
      expect(backend.signUpCount, 1);
    },
  );

  test(
    'direct recovery confirms the profile when the response omits it',
    () async {
      final backend = _Backend((request) async {
        if (request.url.path.endsWith('/rpc/reconnect_member_direct')) {
          return _json(request, {
            'status': 'reconnected',
            'device_id': 'original-member-device',
          });
        }
        if (request.url.path.endsWith('/rpc/get_member_recovery_status')) {
          return _json(request, {
            'status': 'approved',
            'device_id': 'original-member-device',
            'name': 'Grace Phiri',
            'phone': '0971234567',
            'section': 'B2',
          });
        }
        return _json(request, {'message': 'unexpected request'}, status: 500);
      });
      final harness = await _Harness.create(
        backend: backend,
        initialPreferences: {'device_id': 'install-device', 'is_guest': true},
      );

      final profile = await harness.service.reconnectMemberDirect(
        name: 'Grace Phiri',
        phone: '0971234567',
        section: 'B2',
      );

      expect(profile.deviceId, 'original-member-device');
      expect(profile.name, 'Grace Phiri');
      expect(
        harness.preferences.getString('device_id'),
        'original-member-device',
      );
      expect(harness.preferences.getString('member_name'), 'Grace Phiri');
      expect(harness.preferences.getBool('is_guest'), isNull);
      expect(harness.rpcCalls('reconnect_member_direct'), hasLength(1));
      expect(harness.rpcCalls('get_member_recovery_status'), hasLength(1));
      expect(harness.rpcCalls('register_member'), isEmpty);
    },
  );

  test('direct recovery accepts a single-item list response', () async {
    final backend = _Backend((request) async {
      if (request.url.path.endsWith('/rpc/reconnect_member_direct')) {
        return _json(request, [
          {
            'status': 'reconnected',
            'device_id': 'original-member-device',
            'name': 'Grace Phiri',
            'phone': '0971234567',
            'section': 'B2',
          },
        ]);
      }
      return _json(request, {'message': 'unexpected request'}, status: 500);
    });
    final harness = await _Harness.create(backend: backend);

    final profile = await harness.service.reconnectMemberDirect(
      name: 'Grace Phiri',
      phone: '0971234567',
      section: 'B2',
    );

    expect(profile.deviceId, 'original-member-device');
    expect(
      harness.preferences.getString('device_id'),
      'original-member-device',
    );
  });

  test('direct recovery maps no-match and ambiguous errors safely', () async {
    Future<void> expectDirectError({
      required String serverMessage,
      required String expected,
    }) async {
      final backend = _Backend((request) async {
        if (request.url.path.endsWith('/rpc/reconnect_member_direct')) {
          return _json(request, {
            'message': serverMessage,
            'code': 'P0001',
          }, status: 400);
        }
        return _json(request, {'message': 'unexpected request'}, status: 500);
      });
      final harness = await _Harness.create(
        backend: backend,
        initialPreferences: {
          'device_id': 'install-device',
          'is_guest': true,
        },
      );

      await expectLater(
        harness.service.reconnectMemberDirect(
          name: 'Grace Phiri',
          phone: '0971234567',
          section: 'B2',
        ),
        throwsA(
          isA<AppMessageException>().having(
            (error) => error.message,
            'message',
            expected,
          ),
        ),
      );
      expect(harness.preferences.getString('device_id'), 'install-device');
      expect(harness.preferences.getString('member_name'), isNull);
      expect(harness.preferences.getBool('is_guest'), isTrue);
    }

    await expectDirectError(
      serverMessage: 'No member record matches the provided name, phone number and section.',
      expected: memberRecoveryNoMatchMessage,
    );
    await expectDirectError(
      serverMessage: 'More than one member record matches these details.',
      expected: memberRecoveryAmbiguousMessage,
    );
  });

  test(
    'direct recovery turns connection failures into a safe message',
    () async {
      final backend = _Backend((request) async {
        if (request.url.path.endsWith('/rpc/reconnect_member_direct')) {
          throw const SocketException(
            'Failed host lookup: example.supabase.co',
          );
        }
        return _json(request, {'message': 'unexpected request'}, status: 500);
      });
      final harness = await _Harness.create(
        backend: backend,
        initialPreferences: {'device_id': 'install-device', 'is_guest': true},
      );

      await expectLater(
        harness.service.reconnectMemberDirect(
          name: 'Grace Phiri',
          phone: '0971234567',
          section: 'B2',
        ),
        throwsA(
          isA<AppMessageException>()
              .having((error) => error.message, 'message', offlineMessage)
              .having(
                (error) => error.message.contains('supabase'),
                'raw',
                isFalse,
              ),
        ),
      );
      expect(
        harness.preferences.getString('device_id'),
        'install-device',
        reason: 'a failed recovery never replaces the local device id',
      );
      expect(harness.preferences.getBool('is_guest'), isTrue);
    },
  );

  test('direct recovery requires a usable app session', () async {
    final backend = _Backend(
      (request) async =>
          _json(request, {'message': 'unexpected request'}, status: 500),
      expiredAuth: true,
    );
    final harness = await _Harness.create(
      backend: backend,
      preAuthenticate: false,
    );
    await harness.client.auth.signInAnonymously();
    expect(backend.signUpCount, 1);

    await expectLater(
      harness.service.reconnectMemberDirect(
        name: 'Grace Phiri',
        phone: '0971234567',
        section: 'B2',
      ),
      throwsA(
        isA<AppMessageException>().having(
          (error) => error.message,
          'message',
          memberSessionUnavailableMessage,
        ),
      ),
    );
    expect(backend.signUpCount, 1, reason: 'no replacement anonymous account');
  });

  test('an ambiguous match stays an explicit review outcome', () async {
    final backend = _Backend((request) async {
      if (request.url.path.endsWith('/rpc/register_member')) {
        return _json(request, {
          'status': 'existing_member_found',
          'match_count': 2,
          'member_name': 'Grace Phiri',
          'member_section': 'B2',
        });
      }
      return _json(request, {'message': 'unexpected request'}, status: 500);
    });
    final harness = await _Harness.create(backend: backend);

    await expectLater(
      harness.service.registerMember(
        name: 'Grace Phiri',
        phone: '0971234567',
        section: 'C2',
      ),
      throwsA(
        isA<MemberExistingRecordDetected>().having(
          (error) => error.matchCount,
          'matchCount',
          2,
        ),
      ),
    );
    expect(harness.rpcCalls('request_member_recovery'), isEmpty);
  });

  test('explicit new-member confirmation is sent to the server', () async {
    final backend = _Backend((request) async {
      if (request.url.path.endsWith('/rpc/register_member')) {
        expect(_requestBody(request)['p_confirm_new_member'], isTrue);
        return _json(request, {
          'status': 'member_registered',
          'device_id': 'device-new',
        });
      }
      return _json(request, {'message': 'unexpected request'}, status: 500);
    });
    final harness = await _Harness.create(
      backend: backend,
      deviceIdGenerator: () => 'device-new',
    );

    final result = await harness.service.registerMember(
      name: 'Grace Phiri',
      phone: '0971234567',
      section: 'B2',
      confirmNewMember: true,
    );

    expect(result.status, MemberRegistrationStatus.registered);
  });

  test(
    'a pending recovery status is reported without clearing local state',
    () async {
      final backend = _Backend((request) async {
        if (request.url.path.endsWith('/rpc/get_member_recovery_status')) {
          return _json(request, {
            'status': 'pending',
            'request_id': 'request-1',
          });
        }
        return _json(request, {'message': 'unexpected request'}, status: 500);
      });
      final harness = await _Harness.create(
        backend: backend,
        initialPreferences: {'device_id': 'device-existing'},
      );

      final result = await harness.service.checkMemberRecoveryStatus();

      expect(result.status, MemberRecoveryStatus.pending);
      expect(result.requestId, 'request-1');
      expect(harness.preferences.getString('device_id'), 'device-existing');
      expect(harness.preferences.getString('member_name'), isNull);
    },
  );

  test('a rejected recovery keeps cached member details intact', () async {
    final backend = _Backend((request) async {
      if (request.url.path.endsWith('/rpc/get_member_recovery_status')) {
        return _json(request, {
          'status': 'rejected',
          'request_id': 'request-1',
        });
      }
      return _json(request, {'message': 'unexpected request'}, status: 500);
    });
    final harness = await _Harness.create(
      backend: backend,
      initialPreferences: {
        'device_id': 'device-existing',
        'member_name': 'Cached Member',
        'member_phone': '0970000000',
        'member_section': 'A1',
      },
    );

    final result = await harness.service.checkMemberRecoveryStatus();

    expect(result.status, MemberRecoveryStatus.rejected);
    expect(
      memberRecoveryStatusMessage(result.status),
      memberRecoveryRejectedMessage,
    );
    expect(harness.preferences.getString('member_name'), 'Cached Member');
    expect(harness.preferences.getString('device_id'), 'device-existing');
  });

  test('Secretariat approval persists the authoritative profile', () async {
    final backend = _Backend((request) async {
      if (request.url.path.endsWith('/rpc/get_member_recovery_status')) {
        return _json(request, {
          'status': 'approved',
          'device_id': 'approved-device',
          'name': 'Grace Phiri',
          'phone': '0971234567',
          'section': 'C2',
        });
      }
      return _json(request, {'message': 'unexpected request'}, status: 500);
    });
    final harness = await _Harness.create(
      backend: backend,
      initialPreferences: {'is_guest': true, 'device_id': 'old-device'},
    );

    final result = await harness.service.checkMemberRecoveryStatus();

    expect(result.status, MemberRecoveryStatus.approved);
    expect(result.profile!.deviceId, 'approved-device');
    expect(harness.preferences.getString('member_name'), 'Grace Phiri');
    expect(harness.preferences.getString('member_section'), 'C2');
    expect(harness.preferences.getString('device_id'), 'approved-device');
    expect(harness.preferences.getBool('is_guest'), isNull);
  });

  test('reinstall recovery adopts the original device id without opening another session', () async {
    final backend = _Backend((request) async {
      if (request.url.path.endsWith('/rpc/reconnect_member_direct')) {
        expect(_requestBody(request)['p_device_id'], 'new-install-device');
        return _json(request, {
          'status': 'reconnected',
          'device_id': 'original-member-device',
          'name': 'Grace Phiri',
          'phone': '0971234567',
          'section': 'B2',
        });
      }
      return _json(request, {'message': 'unexpected request'}, status: 500);
    });
    final harness = await _Harness.create(
      backend: backend,
      initialPreferences: {'device_id': 'new-install-device', 'is_guest': true},
    );

    final profile = await harness.service.reconnectMemberDirect(
      name: 'Grace Phiri',
      phone: '0971234567',
      section: 'B2',
    );

    // The recovered membership keeps its original device id, which is what
    // Treasury contributions and receipts reference.
    expect(profile.deviceId, 'original-member-device');
    expect(
      harness.preferences.getString('device_id'),
      'original-member-device',
    );
    expect(harness.preferences.getString('member_name'), 'Grace Phiri');
    expect(harness.preferences.getBool('is_guest'), isNull);
    expect(
      harness.rpcCalls('register_member'),
      isEmpty,
      reason: 'reconnection must never create another member row',
    );
    expect(harness.rpcCalls('reconnect_member_direct'), hasLength(1));
    expect(harness.rpcCalls('request_member_recovery'), isEmpty);
    expect(backend.signUpCount, 1, reason: 'the session is reused');
  });

  test(
    'a session that cannot be refreshed never creates another account',
    () async {
      final backend = _Backend(
        (request) async =>
            _json(request, {'message': 'unexpected request'}, status: 500),
        expiredAuth: true,
      );
      final harness = await _Harness.create(
        backend: backend,
        preAuthenticate: false,
      );
      await harness.client.auth.signInAnonymously();
      expect(backend.signUpCount, 1);

      await expectLater(
        harness.service.registerMember(
          name: 'Grace Phiri',
          phone: '0971234567',
          section: 'B2',
        ),
        throwsA(
          isA<AppMessageException>().having(
            (error) => error.message,
            'message',
            memberSessionUnavailableMessage,
          ),
        ),
      );
      expect(
        backend.signUpCount,
        1,
        reason: 'no replacement anonymous account',
      );
    },
  );

  test(
    'offline status checks fail safely and reconciliation keeps the cache',
    () async {
      final backend = _Backend((request) async {
        if (request.url.path.endsWith('/rpc/get_member_recovery_status')) {
          throw const SocketException(
            'Failed host lookup: example.supabase.co',
          );
        }
        return _json(request, {'message': 'unexpected request'}, status: 500);
      });
      final harness = await _Harness.create(
        backend: backend,
        initialPreferences: {
          'device_id': 'device-existing',
          'member_name': 'Cached Member',
          'member_phone': '0970000000',
          'member_section': 'A1',
        },
      );

      await expectLater(
        harness.service.checkMemberRecoveryStatus(),
        throwsA(isA<SocketException>()),
      );
      final profile = await harness.service.reconcileCachedMember();
      expect(profile, isNull);
      expect(harness.preferences.getString('member_name'), 'Cached Member');
      expect(harness.preferences.getString('device_id'), 'device-existing');
    },
  );

  test('malformed RPC responses never become a success', () async {
    final backend = _Backend((request) async {
      if (request.url.path.endsWith('/rpc/register_member')) {
        return _json(request, {'status': 'member_registered'});
      }
      if (request.url.path.endsWith('/rpc/reconnect_member_direct')) {
        // A success status without the original device id is not enough.
        return _json(request, {'status': 'reconnected'});
      }
      if (request.url.path.endsWith('/rpc/get_member_recovery_status')) {
        return _json(request, {'status': 'approved'});
      }
      return _json(request, {'message': 'unexpected request'}, status: 500);
    });
    final harness = await _Harness.create(backend: backend);

    await expectLater(
      harness.service.registerMember(
        name: 'Grace Phiri',
        phone: '0971234567',
        section: 'B2',
      ),
      throwsA(
        isA<AppMessageException>().having(
          (error) => error.message,
          'message',
          memberRegistrationNotConfirmedMessage,
        ),
      ),
    );
    await expectLater(
      harness.service.reconnectMemberDirect(
        name: 'Grace Phiri',
        phone: '0971234567',
        section: 'B2',
      ),
      throwsA(
        isA<AppMessageException>().having(
          (error) => error.message,
          'message',
          memberRecoveryNotConfirmedMessage,
        ),
      ),
    );
    expect(harness.preferences.getString('member_name'), isNull);
    expect(harness.preferences.getString('member_phone'), isNull);
    expect(harness.preferences.getString('member_section'), isNull);
    await expectLater(
      harness.service.checkMemberRecoveryStatus(),
      throwsA(
        isA<AppMessageException>().having(
          (error) => error.message,
          'message',
          memberRecoveryStatusUnavailableMessage,
        ),
      ),
    );
  });

  test(
    'guest access reuses an existing session and never inserts a member',
    () async {
      final backend = _Backend((request) async {
        if (request.url.path.endsWith('/rest/v1/guest_sessions')) {
          return _empty(request);
        }
        return _json(request, {'message': 'unexpected request'}, status: 500);
      });
      final harness = await _Harness.create(
        backend: backend,
        preAuthenticate: false,
      );

      await harness.service.enterGuest();

      expect(harness.preferences.getBool('is_guest'), isTrue);
      expect(backend.signUpCount, 1);
      final guestCalls = backend.requests
          .where(
            (request) => request.url.path.endsWith('/rest/v1/guest_sessions'),
          )
          .toList();
      expect(guestCalls, hasLength(1));
      expect(guestCalls.single.method, 'POST');
      expect(
        backend.requests.any(
          (request) =>
              request.url.path.endsWith('/rest/v1/members') ||
              request.url.path.endsWith('/rpc/register_member'),
        ),
        isFalse,
      );
    },
  );

  test(
    'the legacy five-argument registration fallback is last-resort only',
    () async {
      var registerCalls = 0;
      final backend = _Backend((request) async {
        if (request.url.path.endsWith('/rpc/register_member')) {
          registerCalls++;
          final body = _requestBody(request);
          if (body.containsKey('p_confirm_new_member')) {
            return _json(request, {
              'code': 'PGRST202',
              'message':
                  'Could not find the function public.register_member('
                  'p_app_version, p_confirm_new_member, p_device_id, p_name, '
                  'p_phone, p_section) in the schema cache',
            }, status: 404);
          }
          expect(body.containsKey('p_confirm_new_member'), isFalse);
          return _json(request, {
            'status': 'member_registered',
            'device_id': 'device-new',
          });
        }
        return _json(request, {'message': 'unexpected request'}, status: 500);
      });
      final harness = await _Harness.create(
        backend: backend,
        deviceIdGenerator: () => 'device-new',
      );

      final result = await harness.service.registerMember(
        name: 'Grace Phiri',
        phone: '0971234567',
        section: 'B2',
      );

      expect(result.status, MemberRegistrationStatus.registered);
      expect(registerCalls, 2);
    },
  );

  test('unrelated RPC failures never trigger the legacy fallback', () async {
    var registerCalls = 0;
    final backend = _Backend((request) async {
      if (request.url.path.endsWith('/rpc/register_member')) {
        registerCalls++;
        return _json(request, {
          'code': '42501',
          'message': 'permission denied for function register_member',
        }, status: 403);
      }
      return _json(request, {'message': 'unexpected request'}, status: 500);
    });
    final harness = await _Harness.create(backend: backend);

    await expectLater(
      harness.service.registerMember(
        name: 'Grace Phiri',
        phone: '0971234567',
        section: 'B2',
      ),
      throwsA(isA<PostgrestException>()),
    );
    expect(registerCalls, 1);
  });
}
