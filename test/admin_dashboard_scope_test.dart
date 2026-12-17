import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  final source = File(
    'lib/features/admin/presentation/admin_dashboard_page.dart',
  ).readAsStringSync();

  test(
    'Admin dashboard does not mount Treasury finance or ticket surfaces',
    () {
      expect(source.contains('AdminTreasuryFinancePage'), isFalse);
      expect(source.contains('admin_treasury_finance_page'), isFalse);
      expect(source.contains('TreasuryTicketsPage'), isFalse);
      expect(source.contains('_loadSermons'), isFalse);
      expect(source.contains('Recently added sermons'), isFalse);
    },
  );

  test('Admin dashboard keeps the church office approval workflows', () {
    expect(source.contains('admin_list_secretariat'), isTrue);
    expect(source.contains('admin_list_media_team'), isTrue);
    expect(source.contains('admin_list_treasury_applications'), isTrue);
    expect(source.contains('admin_approve_treasury_application'), isTrue);
    expect(source.contains('admin_reject_treasury_application'), isTrue);
    expect(source.contains('admin_approve_secretariat'), isTrue);
    expect(source.contains('admin_approve_media_team'), isTrue);
  });
}
