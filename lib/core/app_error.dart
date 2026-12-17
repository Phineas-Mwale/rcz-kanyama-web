import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// User-facing messages for the situations ordinary members encounter.
///
/// These strings deliberately avoid database, network and implementation detail.
const offlineMessage =
    "You're currently offline. Please connect to the internet and try again.";
const connectionInterruptedMessage =
    "We couldn't complete your request because your connection was "
    'interrupted. Please try again.';
const serverUnavailableMessage =
    "We're having trouble connecting to the service. Please try again "
    'shortly.';
const permissionDeniedMessage =
    "You don't have permission to perform this action.";
const genericFailureMessage =
    'Something went wrong while processing your request. Please try again.';
const emptyContentMessage = 'There is nothing to display here yet.';
const sessionExpiredMessage = 'Your session has expired. Please sign in again.';
const invalidCredentialsMessage = 'The email or password is incorrect.';
const emailNotConfirmedMessage =
    'Please confirm your email address before signing in.';

/// An exception that already carries a message written for members.
///
/// Use this only for conditions the app intentionally detects and explains.
/// Technical failures must go through [friendlyErrorMessage] instead so raw
/// exception text never reaches the interface.
class AppMessageException implements Exception {
  const AppMessageException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Records technical detail for developers without showing it to members.
void logAppError(String operation, Object error, [StackTrace? stackTrace]) {
  if (!kDebugMode) return;
  debugPrint('[RCZ] $operation failed: $error');
  if (stackTrace != null) {
    debugPrintStack(stackTrace: stackTrace);
  }
}

/// Converts any failure into a clear, member-friendly message.
///
/// [fallback] is used when the failure cannot be classified more precisely.
String friendlyErrorMessage(
  Object error, {
  String fallback = genericFailureMessage,
}) {
  if (error is AppMessageException) return error.message;

  if (error is PostgrestException) {
    final code = (error.code ?? '').trim();
    final text = '${error.message} ${error.details ?? ''} ${error.hint ?? ''}'
        .toLowerCase();

    if (code == '42501' ||
        text.contains('permission denied') ||
        text.contains('row-level security') ||
        text.contains('not authorized') ||
        text.contains('unauthorized') ||
        text.contains('access denied')) {
      return permissionDeniedMessage;
    }
    if (code == 'PGRST301' ||
        code == 'PGRST302' ||
        text.contains('jwt expired') ||
        text.contains('invalid jwt') ||
        text.contains('session missing') ||
        text.contains('not authenticated')) {
      return sessionExpiredMessage;
    }
    if (_looksOffline(text)) return offlineMessage;
    if (_looksLikeTimeout(text)) return connectionInterruptedMessage;
    if (code == '42883' ||
        code == '42P01' ||
        code == 'PGRST202' ||
        code == '08006' ||
        code == '08003' ||
        text.contains('does not exist') ||
        text.contains('schema cache') ||
        text.contains('could not find the function')) {
      return serverUnavailableMessage;
    }
    return fallback;
  }

  if (error is AuthException) {
    final text = error.message.toLowerCase();
    if (_looksOffline(text)) return offlineMessage;
    if (text.contains('invalid login credentials') ||
        text.contains('invalid credentials')) {
      return invalidCredentialsMessage;
    }
    if (text.contains('email not confirmed') ||
        text.contains('email not verified')) {
      return emailNotConfirmedMessage;
    }
    if (text.contains('user already registered') ||
        text.contains('already been registered')) {
      return 'An account with this email already exists. Check the status of '
          'your existing application instead.';
    }
    if (text.contains('rate limit') || text.contains('too many requests')) {
      return 'Too many attempts. Please wait a moment and try again.';
    }
    if (_looksLikeTimeout(text)) return connectionInterruptedMessage;
    if (text.contains('jwt') ||
        text.contains('session') ||
        text.contains('refresh token') ||
        text.contains('token has expired')) {
      return sessionExpiredMessage;
    }
    return fallback;
  }

  if (error is TimeoutException) return connectionInterruptedMessage;

  final text = error.toString().toLowerCase();
  if (_looksOffline(text)) return offlineMessage;
  if (_looksLikeTimeout(text)) return connectionInterruptedMessage;
  if (text.contains('internal server error') ||
      text.contains('bad gateway') ||
      text.contains('service unavailable') ||
      text.contains('gateway timeout') ||
      text.contains('http status 5')) {
    return serverUnavailableMessage;
  }
  return fallback;
}

bool _looksOffline(String text) {
  const signals = <String>[
    'socketexception',
    'clientexception',
    'failed host lookup',
    'host lookup failed',
    'no address associated with hostname',
    'network is unreachable',
    'network unreachable',
    'network error',
    'network_error',
    'connection refused',
    'connection reset',
    'connection closed',
    'connection abort',
    'software caused connection abort',
    'xmlhttprequest error',
    'temporary failure in name resolution',
    'no internet',
    'internet connection appears to be offline',
    'offline',
  ];
  for (final signal in signals) {
    if (text.contains(signal)) return true;
  }
  return false;
}

bool _looksLikeTimeout(String text) {
  return text.contains('timeout') ||
      text.contains('timed out') ||
      text.contains('deadline exceeded');
}
