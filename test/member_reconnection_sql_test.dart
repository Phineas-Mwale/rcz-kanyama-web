import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// Static regression guards for the database half of member reconnection.
///
/// These do not execute PostgreSQL. They protect the invariants that make a
/// reconnection a controlled ownership transfer instead of a delete/recreate:
/// the member row keeps its device id, the transfer is recorded, and only an
/// active Secretariat officer can run it.
void main() {
  final canonical = File('supabase/member_recovery.sql').readAsStringSync();
  final migration = File('supabase/member_reconnection_ownership_transfer.sql')
      .readAsStringSync();

  String reviewBody(String sql) {
    final normalized = sql.toLowerCase();
    final start = normalized.indexOf(
      'create or replace function public.review_member_recovery_request',
    );
    final end = normalized.indexOf(
      'revoke all on function public.request_member_recovery',
      start,
    );
    expect(start, isNonNegative);
    expect(end, greaterThan(start));
    return normalized.substring(start, end);
  }

  test('the transfer changes ownership without touching members.device_id', () {
    for (final sql in [canonical, migration]) {
      final review = reviewBody(sql);

      expect(
        review,
        contains('auth_user_id = v_request.requester_user_id'),
        reason: 'the existing member row must be reassigned to the requester',
      );
      expect(review, contains('previous_auth_user_id'));
      expect(review, contains("outcome = 'reconnected'"));
      expect(
        review,
        isNot(contains('delete from public.members')),
        reason: 'reconnection must never delete a member row',
      );

      final updateStart = review.indexOf('update public.members');
      final setStart = review.indexOf('set', updateStart);
      final updateEnd = review.indexOf('where', setStart);
      expect(updateStart, isNonNegative);
      expect(setStart, greaterThan(updateStart));
      expect(updateEnd, greaterThan(setStart));
      final assigned = review
          .substring(setStart, updateEnd)
          .replaceAll(RegExp(r'\s+'), ' ');
      expect(
        assigned,
        isNot(contains('device_id')),
        reason: 'the original device id must be preserved',
      );
      expect(assigned, contains('auth_user_id'));
    }
  });

  test('only active Secretariat officers may review a request', () {
    for (final sql in [canonical, migration]) {
      final review = reviewBody(sql);
      expect(review, contains('secretariat_accounts'));
      expect(review, contains('is_active = true'));
      expect(review, contains("role in ('sec', 'vsec')"));
      expect(review, contains('raise exception'));
    }
  });

  test('the transfer requires a strong name and phone match', () {
    for (final sql in [canonical, migration]) {
      final review = reviewBody(sql);
      // The linked-owner branch performs its own name+phone check before any
      // ownership change.
      expect(review, contains('v_candidate.auth_user_id is not null'));
      expect(
        review,
        contains(
          'regexp_replace(lower(btrim(v_candidate.name)), \'\\s+\', \' \', \'g\')',
        ),
      );
      expect(review, contains('right(v_phone, 9)'));
      expect(
        review,
        contains('more than one member record matches these details'),
      );
    }
  });

  test('both SQL files keep exactly the 16 valid sections', () {
    const sections =
        "'a1','a2','a3','b1','b2','b3','c1','c2',"
        "'d1','d2','d3','e1','e2','f1','f2','f3'";
    for (final sql in [canonical, migration]) {
      expect(
        sql.toLowerCase().replaceAll(RegExp(r'\s+'), ''),
        contains(sections),
      );
    }
  });
}
