import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../core/app_error.dart';
import '../domain/whatsapp_invitation.dart';

/// Reads and updates the congregation WhatsApp invitation from the existing
/// `public.media_public_settings` singleton row.
///
/// No local fallback link is ever returned. Reads work for any signed-in or
/// anonymous client allowed by the existing RLS policies; writes are enforced
/// by the same table's RLS policies and only succeed when Supabase confirms the
/// saved row.
class WhatsAppInvitationService {
  WhatsAppInvitationService(this._client);

  final SupabaseClient _client;

  Future<WhatsAppInvitation> fetchInvitation() async {
    try {
      final row = await _client
          .from(whatsAppInvitationTable)
          .select('whatsapp_invite_link, updated_at, updated_by')
          .eq('singleton', whatsAppInvitationSingleton)
          .limit(1)
          .maybeSingle();
      if (row == null) {
        return const WhatsAppInvitation.notConfigured();
      }
      return whatsAppInvitationFromRow(Map<String, dynamic>.from(row));
    } catch (error, stackTrace) {
      logAppError('Load WhatsApp group invitation', error, stackTrace);
      return WhatsAppInvitation.unavailable(
        message: friendlyErrorMessage(
          error,
          fallback:
              'The WhatsApp group invitation is unavailable right now. '
              'Please try again.',
        ),
      );
    }
  }

  Future<WhatsAppInvitationSaveResult> saveInvitation(String rawLink) async {
    final validation = validateWhatsAppInviteLink(rawLink);
    if (!validation.isValid) {
      return WhatsAppInvitationSaveResult.failed(
        invitation: const WhatsAppInvitation(
          status: WhatsAppInvitationStatus.invalid,
        ),
        message:
            validation.errorMessage ??
            'Enter a valid WhatsApp group invitation link.',
      );
    }

    final user = _client.auth.currentUser;
    if (user == null) {
      return const WhatsAppInvitationSaveResult.failed(
        invitation: WhatsAppInvitation.unavailable(
          message: sessionExpiredMessage,
        ),
        message: sessionExpiredMessage,
      );
    }

    final normalizedUrl = validation.normalizedUrl!;
    final payload = buildWhatsAppInvitationPayload(
      normalizedUrl: normalizedUrl,
      userId: user.id,
    );
    try {
      final row = await _client
          .from(whatsAppInvitationTable)
          .upsert(payload, onConflict: 'singleton')
          .select('whatsapp_invite_link, updated_at, updated_by')
          .single();
      final savedRow = Map<String, dynamic>.from(row);
      if (!isConfirmedWhatsAppInvitationRow(savedRow, normalizedUrl)) {
        logAppError(
          'Save WhatsApp group invitation',
          StateError('Supabase did not confirm the saved invitation row.'),
        );
        return const WhatsAppInvitationSaveResult.failed(
          invitation: WhatsAppInvitation.unavailable(
            message:
                'The WhatsApp group invitation could not be confirmed as '
                'saved. Please try again.',
          ),
          message:
              'The WhatsApp group invitation could not be confirmed as '
              'saved. Please try again.',
        );
      }
      return WhatsAppInvitationSaveResult.saved(
        whatsAppInvitationFromRow(savedRow),
      );
    } catch (error, stackTrace) {
      logAppError('Save WhatsApp group invitation', error, stackTrace);
      final message = friendlyErrorMessage(
        error,
        fallback:
            'The WhatsApp group invitation could not be saved. '
            'Please try again.',
      );
      return WhatsAppInvitationSaveResult.failed(
        invitation: WhatsAppInvitation.unavailable(message: message),
        message: message,
      );
    }
  }
}
