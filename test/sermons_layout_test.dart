import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/features/sermons/presentation/sermons_layout.dart';

void main() {
  const playerKey = Key('player');
  const listKey = Key('sermon-list');

  Widget player() => const AspectRatio(
    key: playerKey,
    aspectRatio: 16 / 9,
    child: ColoredBox(color: Colors.black),
  );

  Widget details(BuildContext context, SermonsLayoutSpec spec) => SizedBox(
    height: spec.compact ? 60 : 80,
    child: const Text('NOW PLAYING'),
  );

  Widget list() => ListView.builder(
    key: listKey,
    physics: const AlwaysScrollableScrollPhysics(),
    itemCount: 40,
    itemBuilder: (_, index) =>
        SizedBox(height: 64, child: Text('Sermon $index')),
  );

  Future<void> pumpLayout(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SermonsLayout(
            player: player(),
            detailsBuilder: details,
            list: list(),
          ),
        ),
      ),
    );
    await tester.pump();
  }

  group('SermonsLayoutSpec', () {
    test('phone landscape uses the compact split layout', () {
      final spec = SermonsLayoutSpec.resolve(
        maxWidth: 844,
        maxHeight: 390,
        orientation: Orientation.landscape,
      );
      expect(spec.useSplit, isTrue);
      expect(spec.compact, isTrue);
      expect(spec.showDetails, isTrue);
      expect(
        spec.playerColumnWidth,
        lessThanOrEqualTo(844 - SermonsLayoutSpec.listMinWidth),
      );
      final playerHeight = (spec.playerColumnWidth - 28 - 8) * 9 / 16;
      expect(
        playerHeight + 60,
        lessThanOrEqualTo(390 + 8),
        reason: 'the 16:9 player plus metadata must fit the viewport height',
      );
    });

    test('very short landscape viewport still fits the player', () {
      final spec = SermonsLayoutSpec.resolve(
        maxWidth: 844,
        maxHeight: 306,
        orientation: Orientation.landscape,
      );
      expect(spec.useSplit, isTrue);
      expect(spec.showDetails, isTrue);
      final playerHeight = (spec.playerColumnWidth - 28 - 8) * 9 / 16;
      expect(playerHeight + 60, lessThanOrEqualTo(306 + 8));
    });

    test('tiny landscape height hides the metadata instead of overflowing', () {
      final spec = SermonsLayoutSpec.resolve(
        maxWidth: 844,
        maxHeight: 180,
        orientation: Orientation.landscape,
      );
      expect(spec.useSplit, isTrue);
      expect(spec.showDetails, isFalse);
      expect(spec.playerColumnWidth, lessThanOrEqualTo(844));
    });

    test('narrow portrait keeps the stacked layout', () {
      final spec = SermonsLayoutSpec.resolve(
        maxWidth: 390,
        maxHeight: 844,
        orientation: Orientation.portrait,
      );
      expect(spec.useSplit, isFalse);
      expect(spec.showDetails, isTrue);
    });

    test('tablet landscape uses the regular split layout', () {
      final spec = SermonsLayoutSpec.resolve(
        maxWidth: 1180,
        maxHeight: 820,
        orientation: Orientation.landscape,
      );
      expect(spec.useSplit, isTrue);
      expect(spec.compact, isFalse);
      expect(spec.showDetails, isTrue);
      expect(
        spec.playerColumnWidth,
        lessThanOrEqualTo(1180 - SermonsLayoutSpec.listMinWidth),
      );
    });
  });

  group('SermonsLayout rendering', () {
    testWidgets('phone landscape 844x390 has no overflow and a 16:9 player', (
      tester,
    ) async {
      await pumpLayout(tester, const Size(844, 390));
      expect(tester.takeException(), isNull);
      final size = tester.getSize(find.byKey(playerKey));
      expect(size.width / size.height, closeTo(16 / 9, 0.02));
      expect(size.height, lessThan(390));
      expect(find.byKey(listKey), findsOneWidget);
    });

    testWidgets('short landscape 844x306 has no overflow', (tester) async {
      await pumpLayout(tester, const Size(844, 306));
      expect(tester.takeException(), isNull);
      final size = tester.getSize(find.byKey(playerKey));
      expect(size.width, greaterThan(0));
      expect(size.height, lessThan(306));
    });

    testWidgets('scrolling the list never resizes the player', (tester) async {
      await pumpLayout(tester, const Size(844, 390));
      final before = tester.getSize(find.byKey(playerKey));
      final scrollable = find.descendant(
        of: find.byKey(listKey),
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      expect(position.pixels, 0);

      await tester.drag(find.byKey(listKey), const Offset(0, -220));
      await tester.pumpAndSettle();

      expect(position.pixels, greaterThan(0));
      final after = tester.getSize(find.byKey(playerKey));
      expect(after, before);
      expect(tester.takeException(), isNull);
    });

    testWidgets('portrait 390x844 keeps the stacked layout and scrolls', (
      tester,
    ) async {
      await pumpLayout(tester, const Size(390, 844));
      expect(tester.takeException(), isNull);
      final playerSize = tester.getSize(find.byKey(playerKey));
      expect(playerSize.width / playerSize.height, closeTo(16 / 9, 0.02));
      expect(playerSize.width, closeTo(390 - 40 - 8, 1));

      final scrollable = find.descendant(
        of: find.byKey(listKey),
        matching: find.byType(Scrollable),
      );
      final position = tester.state<ScrollableState>(scrollable).position;
      await tester.drag(find.byKey(listKey), const Offset(0, -200));
      await tester.pumpAndSettle();
      expect(position.pixels, greaterThan(0));
      expect(tester.takeException(), isNull);
    });
  });
}
