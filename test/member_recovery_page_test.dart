import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/core/app_error.dart';
import 'package:rcz_kanyama/core/member_reconnection.dart';
import 'package:rcz_kanyama/features/members/presentation/member_recovery_page.dart';
import 'package:rcz_kanyama/theme/app_theme.dart';

void main() {
  testWidgets('recovery page asks for name, phone and exactly 16 sections', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MemberRecoveryPage(onRecover: (_, _, _) async {}),
      ),
    );

    expect(find.text('Recover My Membership'), findsWidgets);
    expect(find.text('Welcome back'), findsOneWidget);
    expect(find.text('Full name'), findsOneWidget);
    expect(find.text('Phone number'), findsOneWidget);
    expect(find.text('Church section'), findsOneWidget);
    final grid = tester.widget<GridView>(find.byType(GridView));
    expect(grid.childrenDelegate.estimatedChildCount, 16);

    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Recover My Membership'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Recover My Membership'));
    await tester.pump();
    expect(find.text('Please enter your full name.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('valid recovery calls the service and closes the screen', (
    tester,
  ) async {
    String? submittedName;
    String? submittedPhone;
    String? submittedSection;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => MemberRecoveryPage(
                      onRecover: (name, phone, section) async {
                        submittedName = name;
                        submittedPhone = phone;
                        submittedSection = section;
                      },
                    ),
                  ),
                ),
                child: const Text('Open recovery'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open recovery'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).at(0), 'Grace Phiri');
    await tester.enterText(find.byType(TextField).at(1), '+260 971 234 567');
    await tester.ensureVisible(find.text('B2'));
    await tester.tap(find.text('B2'));
    await tester.pump();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Recover My Membership'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Recover My Membership'));
    await tester.pumpAndSettle();

    expect(submittedName, 'Grace Phiri');
    expect(submittedPhone, '0971234567');
    expect(submittedSection, 'B2');
    expect(find.text('Open recovery'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('failed recovery shows the safe message and allows retry', (
    tester,
  ) async {
    var attempts = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MemberRecoveryPage(
          onRecover: (_, _, _) async {
            attempts++;
            throw const AppMessageException(memberRecoveryNoMatchMessage);
          },
        ),
      ),
    );

    await tester.enterText(find.byType(TextField).at(0), 'Grace Phiri');
    await tester.enterText(find.byType(TextField).at(1), '0971234567');
    await tester.ensureVisible(find.text('B2'));
    await tester.tap(find.text('B2'));
    await tester.pump();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Recover My Membership'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Recover My Membership'));
    await tester.pumpAndSettle();

    expect(attempts, 1);
    expect(find.text(memberRecoveryNoMatchMessage), findsOneWidget);
    expect(find.text('Recover My Membership'), findsWidgets);
    expect(tester.takeException(), isNull);
  });
}
