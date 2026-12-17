/// Shared model and validation for the congregation WhatsApp invitation.
///
/// The public link is owned by the `public.media_public_settings` singleton
/// row. Ordinary members and guests only read it; active Media Team accounts
/// may update it. The app never supplies a hardcoded fallback link.
library;

import '../../../core/app_error.dart';

const whatsAppInvitationTable = 'media_public_settings';
const whatsAppInvitationSingleton = true;

const whatsAppInviteLinkExample = 'https://chat.whatsapp.com/…';

enum WhatsAppInvitationStatus {
  configured,
  notConfigured,
  invalid,
  unavailable,
}

class WhatsAppInvitation {
  const WhatsAppInvitation({
    required this.status,
    this.rawValue,
    this.url,
    this.updatedAt,
    this.updatedBy,
    this.message,
  });

  const WhatsAppInvitation.notConfigured({this.updatedAt})
    : status = WhatsAppInvitationStatus.notConfigured,
      rawValue = null,
      url = null,
      updatedBy = null,
      message = null;

  const WhatsAppInvitation.unavailable({required this.message})
    : status = WhatsAppInvitationStatus.unavailable,
      rawValue = null,
      url = null,
      updatedAt = null,
      updatedBy = null;

  final WhatsAppInvitationStatus status;

  /// The stored database value, kept only for diagnostics/known states.
  final String? rawValue;

  /// The normalised `https://chat.whatsapp.com/<code>` URL when configured.
  final String? url;

  final String? updatedAt;
  final String? updatedBy;
  final String? message;

  bool get isConfigured =>
      status == WhatsAppInvitationStatus.configured &&
      url != null &&
      url!.isNotEmpty;

  Uri? get uri => isConfigured ? Uri.tryParse(url!) : null;

  String get statusLabel => switch (status) {
    WhatsAppInvitationStatus.configured => 'Configured',
    WhatsAppInvitationStatus.notConfigured => 'Not configured',
    WhatsAppInvitationStatus.invalid => 'Invalid link',
    WhatsAppInvitationStatus.unavailable => 'Unavailable',
  };

  String get lastUpdatedLabel => formatWhatsAppInvitationUpdatedAt(updatedAt);

  String get publicUnavailableMessage {
    return switch (status) {
      WhatsAppInvitationStatus.configured => '',
      WhatsAppInvitationStatus.notConfigured => 'The congregation WhatsApp group invitation has not been configured yet. Please check again later.',
      WhatsAppInvitationStatus.invalid => 'The congregation WhatsApp group invitation is not available right now. Please check again later.',
      WhatsAppInvitationStatus.unavailable => message ?? 'The congregation WhatsApp group invitation is unavailable right now. Please check again later.',
    };
  }
}

class WhatsAppInviteValidationResult {
  const WhatsAppInviteValidationResult._({
    this.normalizedUrl,
    this.errorMessage,
  });

  const WhatsAppInviteValidationResult.valid(String url)
    : this._(normalizedUrl: url);

  const WhatsAppInviteValidationResult.invalid(String message)
    : this._(errorMessage: message);

  final String? normalizedUrl;
  final String? errorMessage;

  bool get isValid => normalizedUrl != null;
}

final RegExp _whatsAppInviteLinkPattern = RegExp(
  r'^https://chat\.whatsapp\.com/([A-Za-z0-9]+)$',
  caseSensitive: false,
);

/// Validates and normalises a WhatsApp group invitation URL.
///
/// Only `https://chat.whatsapp.com/<alphanumeric code>` is accepted. Anything
/// else is rejected so the app never launches or saves an unrelated URL.
WhatsAppInviteValidationResult validateWhatsAppInviteLink(String? rawValue) {
  final value = rawValue?.trim() ?? '';
  if (value.isEmpty) {
    return const WhatsAppInviteValidationResult.invalid(
      'Enter the WhatsApp group invitation link.',
    );
  }

  final match = _whatsAppInviteLinkPattern.firstMatch(value);
  if (match == null) {
    return const WhatsAppInviteValidationResult.invalid(
      'Enter a valid WhatsApp group link in the format '
      'https://chat.whatsapp.com/…',
    );
  }

  return WhatsAppInviteValidationResult.valid(
    'https://chat.whatsapp.com/${match.group(1)}',
  );
}

/// Converts a database row into a safe display model.
WhatsAppInvitation whatsAppInvitationFromRow(Map<String, dynamic>? row) {
  if (row == null) return const WhatsAppInvitation.notConfigured();

  final raw = row['whatsapp_invite_link']?.toString().trim();
  final updatedAt = row['updated_at']?.toString();
  final updatedBy = row['updated_by']?.toString();
  if (raw == null || raw.isEmpty) {
    return WhatsAppInvitation.notConfigured(updatedAt: updatedAt);
  }

  final validation = validateWhatsAppInviteLink(raw);
  if (!validation.isValid) {
    return WhatsAppInvitation(
      status: WhatsAppInvitationStatus.invalid,
      rawValue: raw,
      updatedAt: updatedAt,
      updatedBy: updatedBy,
    );
  }

  return WhatsAppInvitation(
    status: WhatsAppInvitationStatus.configured,
    rawValue: raw,
    url: validation.normalizedUrl,
    updatedAt: updatedAt,
    updatedBy: updatedBy,
  );
}

/// Payload for creating or updating the singleton settings row.
///
/// `updated_at` is intentionally omitted because the database trigger owns
/// that column. `updated_by` always comes from the signed-in Auth account.
Map<String, dynamic> buildWhatsAppInvitationPayload({
  required String normalizedUrl,
  required String userId,
}) {
  return <String, dynamic>{
    'singleton': whatsAppInvitationSingleton,
    'whatsapp_invite_link': normalizedUrl,
    'updated_by': userId,
  };
}

bool isConfirmedWhatsAppInvitationRow(
  Map<String, dynamic>? row,
  String expectedUrl,
) {
  if (row == null) return false;
  final parsed = whatsAppInvitationFromRow(row);
  return parsed.isConfigured && parsed.url == expectedUrl;
}

class WhatsAppInvitationSaveResult {
  const WhatsAppInvitationSaveResult._({
    required this.saved,
    required this.invitation,
    this.errorMessage,
  });

  const WhatsAppInvitationSaveResult.saved(WhatsAppInvitation invitation)
    : this._(saved: true, invitation: invitation);

  const WhatsAppInvitationSaveResult.failed({
    required WhatsAppInvitation invitation,
    required String message,
  }) : this._(saved: false, invitation: invitation, errorMessage: message);

  final bool saved;
  final WhatsAppInvitation invitation;
  final String? errorMessage;
}

String formatWhatsAppInvitationUpdatedAt(String? raw) {
  if (raw == null || raw.trim().isEmpty) return 'Not recorded';
  final value = DateTime.tryParse(raw)?.toLocal();
  if (value == null) return 'Not recorded';
  const months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];
  final hour = value.hour.toString().padLeft(2, '0');
  final minute = value.minute.toString().padLeft(2, '0');
  return '${value.day} ${months[value.month - 1]} ${value.year} · $hour:$minute';
}

String unconfiguredWhatsAppLinkMessage(WhatsAppInvitation invitation) {
  if (invitation.message != null && invitation.message!.trim().isNotEmpty) {
    return invitation.message!;
  }
  if (invitation.status == WhatsAppInvitationStatus.notConfigured) {
    return invitation.publicUnavailableMessage;
  }
  return invitation.publicUnavailableMessage.isEmpty
      ? serverUnavailableMessage
      : invitation.publicUnavailableMessage;
}
