import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/core/app_error.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  test('messages written for members are shown unchanged', () {
    expect(
      friendlyErrorMessage(const AppMessageException('Please try again.')),
      'Please try again.',
    );
  });

  test('permission failures become a friendly permission message', () {
    final message = friendlyErrorMessage(
      const PostgrestException(
        message: 'new row violates row-level security policy',
        code: '42501',
        details: 'relation "treasury_contributions"',
      ),
    );

    expect(message, permissionDeniedMessage);
    expect(message, isNot(contains('row-level security')));
    expect(message, isNot(contains('treasury_contributions')));
  });

  test('expired sessions are reported without JWT detail', () {
    final message = friendlyErrorMessage(
      const PostgrestException(message: 'JWT expired', code: 'PGRST301'),
    );

    expect(message, sessionExpiredMessage);
    expect(message, isNot(contains('JWT')));
  });

  test('missing functions and tables are reported as service trouble', () {
    final missingFunction = friendlyErrorMessage(
      const PostgrestException(
        message: 'Could not find the function public.register_member',
        code: 'PGRST202',
      ),
    );
    final missingTable = friendlyErrorMessage(
      const PostgrestException(
        message: 'relation "public.members" does not exist',
        code: '42P01',
      ),
    );

    expect(missingFunction, serverUnavailableMessage);
    expect(missingTable, serverUnavailableMessage);
    expect(missingTable, isNot(contains('public.members')));
  });

  test('unknown database failures use the safe fallback', () {
    final message = friendlyErrorMessage(
      const PostgrestException(
        message: 'duplicate key value violates unique constraint',
        code: '23505',
        details: 'Key (phone)=(0971234567) already exists.',
      ),
    );

    expect(message, genericFailureMessage);
    expect(message, isNot(contains('unique constraint')));
    expect(message, isNot(contains('0971234567')));
  });

  test('network failures are recognised as offline', () {
    final message = friendlyErrorMessage(
      const SocketException('Failed host lookup: xyz.supabase.co'),
    );

    expect(message, offlineMessage);
    expect(message, isNot(contains('supabase')));
  });

  test('timeouts are reported as interrupted connections', () {
    expect(
      friendlyErrorMessage(TimeoutException('request timed out')),
      connectionInterruptedMessage,
    );
  });

  test('authentication failures are friendly', () {
    expect(
      friendlyErrorMessage(const AuthException('Invalid login credentials')),
      invalidCredentialsMessage,
    );
    expect(
      friendlyErrorMessage(const AuthException('Email not confirmed')),
      emailNotConfirmedMessage,
    );
    expect(
      friendlyErrorMessage(
        const AuthException('Too many requests. Rate limit exceeded.'),
      ),
      'Too many attempts. Please wait a moment and try again.',
    );
  });

  test('a caller fallback is used for unclassified failures', () {
    expect(
      friendlyErrorMessage(
        StateError('internal parser state'),
        fallback: 'That request could not be completed just now.',
      ),
      'That request could not be completed just now.',
    );
  });
}
