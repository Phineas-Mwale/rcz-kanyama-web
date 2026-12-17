import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/main.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('first launch asks for the member name', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    await tester.pumpWidget(RczKanyamaApp(preferences: preferences));

    expect(find.text('Welcome home'), findsOneWidget);
    expect(
      find.text('Tell us how you would like to be greeted.'),
      findsOneWidget,
    );
    expect(find.text('Your name'), findsOneWidget);
    expect(find.text('Continue'), findsOneWidget);
  });

  testWidgets('onboarding accepts +260 and offers exactly 16 sections', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();

    await tester.pumpWidget(RczKanyamaApp(preferences: preferences));

    await tester.enterText(find.byType(TextField), 'Grace Phiri');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), '+260 971 234 567');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();

    expect(find.text('Find your section'), findsOneWidget);
    final grid = tester.widget<GridView>(find.byType(GridView));
    expect(grid.childrenDelegate.estimatedChildCount, 16);
    expect(find.text('A1'), findsOneWidget);
    expect(find.text('C1'), findsOneWidget);
    expect(find.text('C3'), findsNothing);
  });

  testWidgets('first guest visit gets the church-family welcome', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'is_guest': true});
    final preferences = await SharedPreferences.getInstance();

    await tester.pumpWidget(RczKanyamaApp(preferences: preferences));
    await tester.pump();

    expect(find.text('Welcome to your\nchurch family.'), findsOneWidget);
    expect(find.text('TIYENI LIMODZI  ·  YOU BELONG HERE'), findsOneWidget);
    expect(find.text("Let's get started"), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
