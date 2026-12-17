import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/main.dart';
import 'package:rcz_kanyama/theme/app_theme.dart';

Future<void> _pumpHome(
  WidgetTester tester,
  Size size, {
  required ValueChanged<int> onOpenPage,
}) async {
  await tester.binding.setSurfaceSize(size);
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.light(),
      home: MediaQuery(
        data: MediaQueryData(size: size, disableAnimations: true),
        child: Material(
          child: HomePage(name: 'Guest', section: '', onOpenPage: onOpenPage),
        ),
      ),
    ),
  );
  await tester.pump();
}

Future<void> _scrollToQuickActions(WidgetTester tester) async {
  await tester.drag(find.byType(ListView).first, const Offset(0, -700));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('Home keeps Bible access prominent and uses two mobile columns', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final openedPages = <int>[];
    const size = Size(390, 844);

    await _pumpHome(tester, size, onOpenPage: openedPages.add);
    expect(find.text('Read the Bible'), findsOneWidget);
    await tester.tap(find.text('Read the Bible'));
    expect(openedPages, [6]);

    await _scrollToQuickActions(tester);
    final grid = tester.widget<GridView>(find.byType(GridView).first);
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Home uses four quick-action columns on wide screens', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pumpHome(tester, const Size(1280, 900), onOpenPage: (_) {});
    await _scrollToQuickActions(tester);

    final grid = tester.widget<GridView>(find.byType(GridView).first);
    final delegate =
        grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount;
    expect(delegate.crossAxisCount, 4);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Home remains scrollable without overflow in phone landscape', (
    tester,
  ) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _pumpHome(tester, const Size(844, 390), onOpenPage: (_) {});
    await _scrollToQuickActions(tester);

    expect(tester.takeException(), isNull);
  });
}
