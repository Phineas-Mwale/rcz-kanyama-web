import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:rcz_kanyama/features/treasury/data/treasury_service.dart';

const _memberDeviceId = 'member-device-1';

Map<String, dynamic> _row({
  String id = 'contribution-1',
  String category = 'tithe',
  String amount = '250.00',
  String date = '2026-02-08',
  String? verifiedAt = '2026-02-08T10:15:00Z',
}) => {
  'id': id,
  'member_device_id': _memberDeviceId,
  'category': category,
  'amount': amount,
  'contribution_date': date,
  'payment_method': 'cash',
  'receipt_number': 'RCZ-2026-000123',
  'verified_at': verifiedAt,
  'created_at': '2026-02-08T10:15:00Z',
};

http.Response _json(http.Request request, Object body, {int status = 200}) =>
    http.Response(
      jsonEncode(body),
      status,
      request: request,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );

TreasuryService _service(
  Future<http.Response> Function(http.Request request) handler,
) {
  final client = SupabaseClient(
    'https://example.supabase.co',
    'test-anon-key',
    authOptions: const AuthClientOptions(autoRefreshToken: false),
    httpClient: MockClient(handler),
  );
  return TreasuryService(client: client);
}

void main() {
  test(
    'zero-contribution member loads an empty history, not an error',
    () async {
      final service = _service((request) async {
        if (request.url.path.contains('/rpc/')) {
          return _json(request, {
            'code': '42501',
            'message':
                'permission denied for function '
                'treasury_get_member_contribution_history',
          }, status: 401);
        }
        return _json(request, <Map<String, dynamic>>[]);
      });

      final history = await service.getMemberContributionHistory(
        memberDeviceId: _memberDeviceId,
      );

      expect(history, isEmpty);
    },
  );

  test('history RPC failure falls back to the verified ledger table', () async {
    var tableQueried = false;
    final service = _service((request) async {
      if (request.url.path.contains('/rpc/')) {
        return _json(request, {
          'code': '42501',
          'message':
              'permission denied for function '
              'treasury_get_member_contribution_history',
        }, status: 401);
      }
      tableQueried = true;
      expect(
        request.url.queryParameters['member_device_id'],
        'eq.$_memberDeviceId',
      );
      return _json(request, [_row()]);
    });

    final history = await service.getMemberContributionHistory(
      memberDeviceId: _memberDeviceId,
    );

    expect(tableQueried, isTrue);
    expect(history, hasLength(1));
    expect(history.single.category, 'tithe');
    expect(history.single.amount, 250);
    expect(history.single.receiptNumber, 'RCZ-2026-000123');
  });

  test('unparseable RPC rows fall back to the verified ledger table', () async {
    final service = _service((request) async {
      if (request.url.path.contains('/rpc/')) {
        // The live RPC is not guaranteed to include every ledger column.
        return _json(request, [_row(verifiedAt: null)]);
      }
      return _json(request, [_row(category: 'offering', amount: '75.50')]);
    });

    final history = await service.getMemberContributionHistory(
      memberDeviceId: _memberDeviceId,
    );

    expect(history, hasLength(1));
    expect(history.single.category, 'offering');
    expect(history.single.amount, 75.5);
  });

  test('history fallback still applies date and category filters', () async {
    final service = _service((request) async {
      if (request.url.path.contains('/rpc/')) {
        return _json(request, {
          'code': '42501',
          'message':
              'permission denied for function '
              'treasury_get_member_contribution_history',
        }, status: 401);
      }
      return _json(request, [
        _row(id: 'a', category: 'tithe', date: '2026-01-05'),
        _row(id: 'b', category: 'offering', date: '2026-02-05'),
        _row(id: 'c', category: 'tithe', date: '2025-12-31'),
      ]);
    });

    final history = await service.getMemberContributionHistory(
      memberDeviceId: _memberDeviceId,
      from: DateTime(2026, 1, 1),
      to: DateTime(2026, 2, 28),
      category: 'tithe',
    );

    expect(history, hasLength(1));
    expect(history.single.id, 'a');
  });
}
