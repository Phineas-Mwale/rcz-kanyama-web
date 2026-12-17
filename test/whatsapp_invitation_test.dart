import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/features/media_team/domain/whatsapp_invitation.dart';

void main() {
  test(
    'only valid WhatsApp group invite links are accepted and normalised',
    () {
      final valid = validateWhatsAppInviteLink(
        '  https://chat.whatsapp.com/KcKMEjhMR4P8bmyRwBr8lz  ',
      );
      expect(valid.isValid, isTrue);
      expect(
        valid.normalizedUrl,
        'https://chat.whatsapp.com/KcKMEjhMR4P8bmyRwBr8lz',
      );

      final upperHost = validateWhatsAppInviteLink(
        'https://CHAT.WHATSAPP.COM/AbC123xyz',
      );
      expect(upperHost.isValid, isTrue);
      expect(upperHost.normalizedUrl, 'https://chat.whatsapp.com/AbC123xyz');

      for (final invalid in [
        null,
        '',
        '   ',
        'http://chat.whatsapp.com/AbC123xyz',
        'https://www.whatsapp.com/AbC123xyz',
        'https://chat.whatsapp.com/',
        'https://chat.whatsapp.com/AbC-123',
        'https://chat.whatsapp.com/AbC/123',
        'https://chat.whatsapp.com/AbC123?foo=bar',
        'https://chat.whatsapp.com/AbC123#fragment',
        'https://user@chat.whatsapp.com/AbC123',
        'https://chat.whatsapp.com:443/AbC123',
        'not a url',
      ]) {
        final result = validateWhatsAppInviteLink(invalid);
        expect(result.isValid, isFalse, reason: '$invalid');
        expect(result.errorMessage, isNotEmpty);
      }
      expect(validateWhatsAppInviteLink('').errorMessage, contains('Enter'));
    },
  );

  test(
    'database rows map to configured, missing, invalid and unavailable states',
    () {
      expect(
        whatsAppInvitationFromRow(null).status,
        WhatsAppInvitationStatus.notConfigured,
      );
      expect(
        whatsAppInvitationFromRow({'whatsapp_invite_link': null}).status,
        WhatsAppInvitationStatus.notConfigured,
      );
      expect(
        whatsAppInvitationFromRow({
          'whatsapp_invite_link': '  ',
          'updated_at': '2026-01-01T10:00:00Z',
        }).lastUpdatedLabel,
        isNot('Not recorded'),
      );
      expect(
        whatsAppInvitationFromRow({
          'whatsapp_invite_link': 'https://example.com/not-whatsapp',
        }).status,
        WhatsAppInvitationStatus.invalid,
      );

      final configured = whatsAppInvitationFromRow({
        'whatsapp_invite_link': 'https://chat.whatsapp.com/AbC123xyz',
        'updated_at': '2026-02-03T09:05:00Z',
        'updated_by': 'user-1',
      });
      expect(configured.status, WhatsAppInvitationStatus.configured);
      expect(configured.isConfigured, isTrue);
      expect(configured.url, 'https://chat.whatsapp.com/AbC123xyz');
      expect(configured.uri.toString(), 'https://chat.whatsapp.com/AbC123xyz');
      expect(configured.lastUpdatedLabel, isNot('Not recorded'));
      expect(configured.updatedBy, 'user-1');

      const unavailable = WhatsAppInvitation.unavailable(
        message: 'Please try again.',
      );
      expect(unavailable.isConfigured, isFalse);
      expect(unavailable.uri, isNull);
      expect(unavailable.statusLabel, 'Unavailable');
      expect(unavailable.publicUnavailableMessage, 'Please try again.');
      expect(
        const WhatsAppInvitation.notConfigured().publicUnavailableMessage,
        contains('not been configured'),
      );
    },
  );

  test('write payload is singleton, confirmed and never sets updated_at', () {
    final payload = buildWhatsAppInvitationPayload(
      normalizedUrl: 'https://chat.whatsapp.com/AbC123xyz',
      userId: 'media-user-id',
    );

    expect(payload.keys.toSet(), {
      'singleton',
      'whatsapp_invite_link',
      'updated_by',
    });
    expect(payload['singleton'], isTrue);
    expect(
      payload['whatsapp_invite_link'],
      'https://chat.whatsapp.com/AbC123xyz',
    );
    expect(payload['updated_by'], 'media-user-id');
    expect(payload.containsKey('updated_at'), isFalse);

    expect(
      isConfirmedWhatsAppInvitationRow({
        'whatsapp_invite_link': 'https://chat.whatsapp.com/AbC123xyz',
      }, 'https://chat.whatsapp.com/AbC123xyz'),
      isTrue,
    );
    expect(
      isConfirmedWhatsAppInvitationRow(
        null,
        'https://chat.whatsapp.com/AbC123xyz',
      ),
      isFalse,
    );
    expect(
      isConfirmedWhatsAppInvitationRow({
        'whatsapp_invite_link': 'https://chat.whatsapp.com/OtherCode',
      }, 'https://chat.whatsapp.com/AbC123xyz'),
      isFalse,
    );
  });

  test(
    'shared service uses media_public_settings with no hardcoded fallback',
    () {
      final service = File(
        'lib/features/media_team/data/whatsapp_invitation_service.dart',
      ).readAsStringSync();
      final domain = File(
        'lib/features/media_team/domain/whatsapp_invitation.dart',
      ).readAsStringSync();
      final dashboard = File(
        'lib/features/media_team/presentation/media_team_dashboard_page.dart',
      ).readAsStringSync();
      final main = File('lib/main.dart').readAsStringSync();

      expect(
        domain.contains("whatsAppInvitationTable = 'media_public_settings'"),
        isTrue,
      );
      expect(
        service.contains('.upsert(payload, onConflict: \'singleton\')'),
        isTrue,
      );
      expect(
        service.contains(
          '.select(\'whatsapp_invite_link, updated_at, updated_by\')',
        ),
        isTrue,
      );
      expect(
        service.contains('.eq(\'singleton\', whatsAppInvitationSingleton)'),
        isTrue,
      );
      expect(service.contains('currentUser'), isTrue);
      expect(service.contains('isConfirmedWhatsAppInvitationRow'), isTrue);
      expect(service.contains('updated_at\':'), isFalse);

      // No part of the app retains the old hardcoded public invitation link.
      for (final source in [service, domain, dashboard, main]) {
        expect(source.contains('KcKMEjhMR4P8bmyRwBr8lz'), isFalse);
      }
      expect(domain.contains('https://chat.whatsapp.com/\${'), isTrue);
      expect(service.contains('https://chat.whatsapp.com'), isFalse);

      expect(dashboard.contains('WhatsApp Group Invitation'), isTrue);
      expect(dashboard.contains('Change Link'), isTrue);
      expect(dashboard.contains('_loadInvitation'), isTrue);
      expect(dashboard.contains('_changeInvitationLink'), isTrue);
      expect(dashboard.contains('CURRENT LINK'), isTrue);
      expect(dashboard.contains('Last updated:'), isTrue);
      expect(dashboard.contains('_saving'), isTrue);

      expect(main.contains('class _ChurchWhatsAppTile'), isTrue);
      expect(main.contains('_service.fetchInvitation()'), isTrue);
      expect(main.contains('const _ChurchWhatsAppTile()'), isTrue);
      expect(main.contains('launchUrl(uri'), isTrue);
    },
  );
}
