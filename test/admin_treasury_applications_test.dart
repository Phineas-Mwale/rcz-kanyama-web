import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/features/admin/presentation/admin_accounts_view.dart';

Widget _applicationList(Map<String, dynamic> application) => MaterialApp(
  home: Scaffold(
    body: AdminAccountsView(
      title: 'Treasury applications',
      description: 'Review Treasury applications.',
      accounts: [application],
      showRole: true,
      showSection: true,
      allowAccountManagementActions: false,
      pendingOnlyActions: true,
      onAction: (_, _) async {},
    ),
  ),
);

void main() {
  testWidgets(
    'pending Atumiki request displays requested section and actions',
    (tester) async {
      await tester.pumpWidget(
        _applicationList({
          'user_id': 'applicant-id',
          'display_name': 'Treasury Applicant',
          'email': 'applicant@example.com',
          'requested_role': 'atumiki',
          'role': 'atumiki',
          'assigned_section': 'B2',
          'status': 'pending',
          'is_active': false,
        }),
      );

      expect(find.text('Requested section: B2'), findsOneWidget);
      expect(find.text('Approve'), findsOneWidget);
      expect(find.text('Reject'), findsOneWidget);
      expect(find.text('Deactivate'), findsNothing);
      expect(find.text('Reactivate'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'active Treasury account shows final section without review actions',
    (tester) async {
      await tester.pumpWidget(
        _applicationList({
          'user_id': 'officer-id',
          'display_name': 'Treasury Officer',
          'requested_role': 'atumiki',
          'role': 'atumiki',
          'assigned_section': 'F1',
          'status': 'active',
          'is_active': true,
        }),
      );

      expect(find.text('Section: F1'), findsOneWidget);
      expect(find.text('Approve'), findsNothing);
      expect(find.text('Reject'), findsNothing);
      expect(find.text('Deactivate'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
