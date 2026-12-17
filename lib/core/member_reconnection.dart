import 'dart:convert';

import 'package:supabase_flutter/supabase_flutter.dart';

import '../features/members/domain/member_sections.dart';
import '../features/members/domain/zambian_phone.dart';
import 'app_error.dart';

/// Clear outcomes for member reconnection and recovery flows.
///
/// These messages intentionally avoid SQL, table/column names, UUIDs, stack
/// traces and auth token details. Technical failures are classified here and
/// logged through [logAppError] by the caller instead.
const memberSessionUnavailableMessage =
    'Your app session is missing or has expired. Please reopen the app and '
    'try again.';
const memberDeviceInUseMessage =
    'This device is already linked to another member record. Please contact '
    'the Secretariat for help, or continue as a guest.';
const memberAccountLinkedElsewhereMessage =
    'This member record is already linked to another app account. Please '
    'contact the Secretariat for help, or continue as a guest.';
const memberRecoveryNoMatchMessage =
    "We couldn't find an existing member record matching those details. "
    'Check your full name, phone number and section, or continue as a guest.';
const memberRecoveryAmbiguousMessage =
    'More than one member record matches those details. Please contact the '
    'Secretariat for help, or continue as a guest.';
const memberRecoveryNotConfirmedMessage =
    'Your membership could not be confirmed just now. Please try again.';
const memberRecoveryPendingMessage =
    'The Secretariat is reviewing your recovery request. You can continue '
    'using the app as a guest and check the status later from the More page.';
const memberRecoveryRejectedMessage =
    'Your recovery request was not approved. Please contact the Secretariat '
    'for help; you can continue using the app as a guest.';
const memberRecoveryVerifiedMessage = 'Your membership has been verified.';
const memberRecoveryGuestMessage =
    'There is no pending recovery request for this app account.';
const memberSecretariatReviewMessage =
    'This change needs Secretariat review before your member record can be '
    'updated. Your existing member details have not been changed.';
const memberRegistrationNotConfirmedMessage =
    'Your registration could not be confirmed. Please try again.';
const memberRecoveryStatusUnavailableMessage =
    "We couldn't check your membership status right now. Please try again.";

enum MemberRecoveryStatus { approved, pending, rejected, guest }

/// Verified member details returned by `get_member_recovery_status`.
class ApprovedMemberProfile {
  const ApprovedMemberProfile({
    required this.deviceId,
    required this.name,
    required this.phone,
    required this.section,
  });

  final String deviceId;
  final String name;
  final String phone;
  final String section;
}

/// Parsed response from `get_member_recovery_status`.
class MemberRecoveryStatusResponse {
  const MemberRecoveryStatusResponse({
    required this.status,
    this.requestId,
    this.profile,
  });

  final MemberRecoveryStatus status;
  final String? requestId;
  final ApprovedMemberProfile? profile;
}

/// Result of `reconnect_member_direct`.
///
/// The database always returns the original member `device_id`. Profile fields
/// are returned when available; otherwise the caller confirms them through
/// `get_member_recovery_status` before reporting success.
class DirectMemberReconnection {
  const DirectMemberReconnection({required this.deviceId, this.profile});

  final String deviceId;
  final ApprovedMemberProfile? profile;
}

const _directReconnectSuccessStatuses = <String>{
  'reconnected',
  'reconnected_direct',
  'member_reconnected',
  'approved',
  'success',
  'ok',
};

/// Parses the response of `reconnect_member_direct` tolerantly across the
/// shapes PostgREST can return for a jsonb-returning RPC.
///
/// Accepts a map, a single-item list, or a JSON-encoded string. A present
/// status must indicate success and a non-empty `device_id` is required, so a
/// pending/rejected or incomplete payload can never be mistaken for a restored
/// membership.
DirectMemberReconnection parseDirectReconnectResponse(dynamic response) {
  dynamic decoded = response;
  if (decoded is String) {
    try {
      decoded = jsonDecode(decoded);
    } catch (_) {
      throw const FormatException(
        'The member reconnection response was invalid.',
      );
    }
  }
  if (decoded is List) {
    if (decoded.length != 1) {
      throw const FormatException(
        'The member reconnection response was invalid.',
      );
    }
    decoded = decoded.single;
  }
  if (decoded is! Map) {
    throw const FormatException(
      'The member reconnection response was invalid.',
    );
  }
  final Map<String, dynamic> values;
  try {
    values = Map<String, dynamic>.from(decoded);
  } catch (_) {
    throw const FormatException(
      'The member reconnection response was invalid.',
    );
  }

  final status = values['status'];
  if (status != null) {
    if (status is! String ||
        !_directReconnectSuccessStatuses.contains(
          status.trim().toLowerCase(),
        )) {
      throw const FormatException('The member reconnection was not confirmed.');
    }
  }

  final rawDeviceId =
      values['device_id']?.toString() ?? values['member_device_id']?.toString();
  final deviceId = rawDeviceId?.trim() ?? '';
  if (deviceId.isEmpty) {
    throw const FormatException(
      'The member reconnection response was incomplete.',
    );
  }

  var profileSource = values;
  final nested = values['member'] ?? values['profile'];
  if (nested is Map) {
    try {
      profileSource = {...values, ...Map<String, dynamic>.from(nested)};
    } catch (_) {
      profileSource = values;
    }
  }

  ApprovedMemberProfile? profile;
  if (profileSource.containsKey('name') ||
      profileSource.containsKey('phone') ||
      profileSource.containsKey('section')) {
    try {
      profile = _parseApprovedProfile({
        ...profileSource,
        'device_id': deviceId,
      });
    } catch (_) {
      // Incomplete or malformed profile fields are confirmed through
      // get_member_recovery_status instead of trusting partial data.
      profile = null;
    }
  }

  return DirectMemberReconnection(deviceId: deviceId, profile: profile);
}

/// Parses and validates the explicit status returned by
/// `get_member_recovery_status`.
///
/// Approved responses must include a complete, valid member profile; pending
/// and rejected responses must identify their request. Incomplete payloads are
/// rejected rather than silently treated as a successful reconnection.
MemberRecoveryStatusResponse parseMemberRecoveryStatusResponse(
  dynamic response,
) {
  if (response is! Map) {
    throw const FormatException(
      'The member recovery status response was invalid.',
    );
  }
  final Map<String, dynamic> values;
  try {
    values = Map<String, dynamic>.from(response);
  } catch (_) {
    throw const FormatException(
      'The member recovery status response was invalid.',
    );
  }
  final status = values['status'];
  if (status is! String) {
    throw const FormatException(
      'The member recovery status response was incomplete.',
    );
  }
  switch (status) {
    case 'approved':
      return MemberRecoveryStatusResponse(
        status: MemberRecoveryStatus.approved,
        profile: _parseApprovedProfile(values),
      );
    case 'pending':
      return MemberRecoveryStatusResponse(
        status: MemberRecoveryStatus.pending,
        requestId: _parseRequestId(values),
      );
    case 'rejected':
      return MemberRecoveryStatusResponse(
        status: MemberRecoveryStatus.rejected,
        requestId: _parseRequestId(values),
      );
    case 'guest':
      return const MemberRecoveryStatusResponse(
        status: MemberRecoveryStatus.guest,
      );
    default:
      throw const FormatException(
        'The member recovery status response was incomplete.',
      );
  }
}

/// Parses the explicit status returned by `get_member_recovery_status`.
MemberRecoveryStatus parseMemberRecoveryStatus(dynamic response) =>
    parseMemberRecoveryStatusResponse(response).status;

ApprovedMemberProfile _parseApprovedProfile(Map<String, dynamic> values) {
  String requiredText(String key) {
    final value = values[key];
    if (value is! String || value.trim().isEmpty) {
      throw const FormatException(
        'The verified member profile was incomplete.',
      );
    }
    return value.trim();
  }

  final deviceId = requiredText('device_id');
  final name = requiredText('name');
  if (name.length < 2) {
    throw const FormatException('The verified member profile was incomplete.');
  }
  final phone = normalizeZambianPhone(requiredText('phone'));
  final section = requiredText('section');
  if (!memberSections.contains(section)) {
    throw const FormatException('The verified member profile was incomplete.');
  }
  return ApprovedMemberProfile(
    deviceId: deviceId,
    name: name,
    phone: phone,
    section: section,
  );
}

String _parseRequestId(Map<String, dynamic> values) {
  final value = values['request_id'];
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException(
      'The member recovery status response was incomplete.',
    );
  }
  return value.trim();
}

String memberRecoveryStatusMessage(MemberRecoveryStatus status) {
  return switch (status) {
    MemberRecoveryStatus.approved => memberRecoveryVerifiedMessage,
    MemberRecoveryStatus.pending => memberRecoveryPendingMessage,
    MemberRecoveryStatus.rejected => memberRecoveryRejectedMessage,
    MemberRecoveryStatus.guest => memberRecoveryGuestMessage,
  };
}

/// True for expired, missing or rejected Supabase Auth sessions.
bool isMemberSessionFailure(Object error) {
  if (error is PostgrestException) {
    final code = (error.code ?? '').trim();
    if (code == 'PGRST301' || code == 'PGRST302') return true;
    final text = _postgrestText(error);
    return _hasSessionSignal(text);
  }
  if (error is AuthException) {
    return _hasSessionSignal(error.message.toLowerCase());
  }
  return _hasSessionSignal(error.toString().toLowerCase());
}

bool _hasSessionSignal(String text) {
  const signals = <String>[
    'jwt expired',
    'invalid jwt',
    'jwt invalid',
    'session missing',
    'not authenticated',
    'auth session missing',
    'session has expired',
    'app session is required',
    'signed-in app session is required',
    'refresh token',
    'token has expired',
  ];
  for (final signal in signals) {
    if (text.contains(signal)) return true;
  }
  return false;
}

String _postgrestText(PostgrestException error) =>
    '${error.message} ${error.details ?? ''} ${error.hint ?? ''}'.toLowerCase();

/// Converts failures from registration, recovery requests and status checks
/// into safe member-facing messages for every supported failure scenario.
String memberReconnectionErrorMessage(
  Object error, {
  String fallback = genericFailureMessage,
}) {
  if (error is AppMessageException) return error.message;
  if (isMemberSessionFailure(error)) return memberSessionUnavailableMessage;

  if (error is PostgrestException) {
    final text = _postgrestText(error);
    if (text.contains('no possible existing member') ||
        text.contains('no member record matches') ||
        text.contains('no matching member') ||
        text.contains('no member record match')) {
      return memberRecoveryNoMatchMessage;
    }
    if (text.contains('more than one member record') ||
        text.contains('more than one record') ||
        text.contains('multiple member record') ||
        text.contains('ambiguous')) {
      return memberRecoveryAmbiguousMessage;
    }
    if (text.contains('member_secretariat_review') ||
        text.contains('member_verification_required')) {
      return memberSecretariatReviewMessage;
    }
    if (text.contains('linked to another app account') ||
        text.contains('linked to another auth user') ||
        text.contains('another member record') ||
        text.contains('already connected to another member record')) {
      return memberAccountLinkedElsewhereMessage;
    }
    if (text.contains('device_in_use')) return memberDeviceInUseMessage;
    if (text.contains('already connected to a member record')) {
      return memberSecretariatReviewMessage;
    }
  }

  final message = friendlyErrorMessage(error, fallback: fallback);
  if (message == sessionExpiredMessage) return memberSessionUnavailableMessage;
  return message;
}
