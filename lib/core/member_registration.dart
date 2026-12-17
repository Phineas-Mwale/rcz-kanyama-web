import 'package:supabase_flutter/supabase_flutter.dart';

/// The outcome of `public.register_member` for the current app identity.
///
/// The database returns one of four explicit statuses so the app never has to
/// guess whether a person is new, already linked, or the details resemble an
/// existing member record.
enum MemberRegistrationStatus {
  /// A member row now exists and is linked to the current Auth identity.
  registered,

  /// Kept for compatibility with the previous server revision.
  reconnected,

  /// Name and phone match an existing row; no row was created or changed.
  existingMemberFound,

  /// Another member row already owns the local device id.
  deviceInUse,
}

/// Raised when registration detects an existing member record instead of
/// creating or changing one.
class MemberExistingRecordDetected implements Exception {
  const MemberExistingRecordDetected({
    required this.secretariatReview,
    this.matchCount,
    this.memberName,
    this.memberSection,
  });

  final bool secretariatReview;
  final int? matchCount;
  final String? memberName;
  final String? memberSection;

  @override
  String toString() =>
      'MemberExistingRecordDetected(secretariatReview: '
      '$secretariatReview)';
}

/// Raised when an account/profile conflict requires explicit Secretariat
/// review rather than an automatic client-side remedy.
class MemberSecretariatReviewRequired implements Exception {
  const MemberSecretariatReviewRequired();
}

class MemberRegistrationResult {
  const MemberRegistrationResult({
    required this.status,
    this.deviceId,
    this.matchCount,
    this.memberName,
    this.memberSection,
  });

  factory MemberRegistrationResult.fromResponse(dynamic response) {
    if (response is! Map) {
      throw const FormatException(
        'The member registration response was invalid.',
      );
    }

    final Map<String, dynamic> values;
    try {
      values = Map<String, dynamic>.from(response);
    } catch (_) {
      throw const FormatException(
        'The member registration response was invalid.',
      );
    }
    final status = values['status'];
    if (status is! String) {
      throw const FormatException(
        'The member registration response was incomplete.',
      );
    }
    switch (status) {
      case 'member_registered':
        return MemberRegistrationResult(
          status: MemberRegistrationStatus.registered,
          deviceId: _requiredText(values, 'device_id'),
        );
      case 'member_reconnected':
        return MemberRegistrationResult(
          status: MemberRegistrationStatus.reconnected,
          deviceId: _requiredText(values, 'device_id'),
        );
      case 'existing_member_found':
        return MemberRegistrationResult(
          status: MemberRegistrationStatus.existingMemberFound,
          matchCount:
              int.tryParse(values['match_count']?.toString() ?? '') ?? 1,
          memberName: values['member_name']?.toString(),
          memberSection: values['member_section']?.toString(),
        );
      case 'device_in_use':
        return const MemberRegistrationResult(
          status: MemberRegistrationStatus.deviceInUse,
        );
      default:
        throw const FormatException(
          'The member registration response was incomplete.',
        );
    }
  }

  final MemberRegistrationStatus status;
  final String? deviceId;
  final int? matchCount;
  final String? memberName;
  final String? memberSection;

  bool get isRegistered =>
      status == MemberRegistrationStatus.registered ||
      status == MemberRegistrationStatus.reconnected;
}

String _requiredText(Map<String, dynamic> values, String key) {
  final value = values[key];
  if (value is! String || value.trim().isEmpty) {
    throw const FormatException(
      'The member registration response was incomplete.',
    );
  }
  return value.trim();
}

/// True only when PostgREST reports that the six-argument
/// `public.register_member` signature is missing from the schema cache.
///
/// Other RPC failures (including unrelated missing functions or parameter
/// errors) must never trigger the legacy five-argument fallback.
bool isMissingSixArgumentRegisterMemberFunction(PostgrestException error) {
  final code = (error.code ?? '').trim();
  if (code != 'PGRST202' && code != '42883') return false;
  final text = '${error.message} ${error.details ?? ''} ${error.hint ?? ''}'
      .toLowerCase();
  if (!text.contains('register_member')) return false;
  const missingSignals = <String>[
    'could not find the function',
    'does not exist',
    'schema cache',
    'no function matches',
  ];
  return missingSignals.any(text.contains);
}
