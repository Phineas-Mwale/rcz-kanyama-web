import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('no live hardcoded WhatsApp invite link remains in the app source', () {
    final oldLink = ['KcKMEjhMR4', 'P8bmyRwBr8lz'].join();
    final offenders = <String>[];
    final root = Directory('lib');
    for (final entity in root.listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final source = entity.readAsStringSync();
      if (source.contains(oldLink)) offenders.add(entity.path);
    }
    expect(offenders, isEmpty);
  });

  test(
    'media public settings integration does not add a new table or seed data',
    () {
      final service = File(
        'lib/features/media_team/data/whatsapp_invitation_service.dart',
      ).readAsStringSync();
      final domain = File(
        'lib/features/media_team/domain/whatsapp_invitation.dart',
      ).readAsStringSync();

      expect(service.contains('.insert('), isFalse);
      expect(domain.contains('media_public_settings'), isTrue);
      // The only write goes through the existing singleton upsert.
      expect(service.contains('.upsert('), isTrue);
    },
  );
}
