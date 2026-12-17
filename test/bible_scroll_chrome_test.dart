import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/features/bible/domain/bible_scroll_chrome.dart';

void main() {
  test('navigation starts visible and ignores tiny scroll noise', () {
    final tracker = BibleScrollChromeTracker();

    expect(tracker.visible, isTrue);
    expect(tracker.update(4, pixels: 120), isFalse);
    expect(tracker.update(-3, pixels: 117), isFalse);
    expect(tracker.update(10, pixels: 127), isFalse);
    expect(tracker.visible, isTrue);
  });

  test('reading downward hides after the threshold and offset guard', () {
    final tracker = BibleScrollChromeTracker();

    // Near the top of the chapter the navigation stays available.
    expect(tracker.update(80, pixels: 40), isFalse);
    expect(tracker.visible, isTrue);

    // Once past the offset guard, accumulated downward movement hides it.
    expect(tracker.update(30, pixels: 150), isFalse);
    expect(tracker.update(30, pixels: 180), isTrue);
    expect(tracker.visible, isFalse);
  });

  test('upward reading reveals after accumulated movement', () {
    final tracker = BibleScrollChromeTracker();
    tracker.update(60, pixels: 200);
    expect(tracker.visible, isFalse);

    expect(tracker.update(-20, pixels: 180), isFalse);
    expect(tracker.update(-20, pixels: 160), isFalse);
    expect(tracker.update(-20, pixels: 140), isTrue);
    expect(tracker.visible, isTrue);
  });

  test('reversing direction resets partial accumulation', () {
    final tracker = BibleScrollChromeTracker();
    tracker.update(60, pixels: 200);
    expect(tracker.visible, isFalse);

    expect(tracker.update(-30, pixels: 170), isFalse);
    expect(tracker.update(10, pixels: 180), isFalse);
    expect(tracker.update(-30, pixels: 150), isFalse);
    expect(tracker.update(-30, pixels: 120), isTrue);
    expect(tracker.visible, isTrue);
  });

  test('hidden navigation reappears at the top and with show()', () {
    final tracker = BibleScrollChromeTracker();
    tracker.update(60, pixels: 120);
    expect(tracker.visible, isFalse);
    expect(tracker.update(-1, pixels: 0), isTrue);
    expect(tracker.visible, isTrue);

    tracker.update(60, pixels: 220);
    expect(tracker.visible, isFalse);
    expect(tracker.show(), isTrue);
    expect(tracker.visible, isTrue);
    expect(tracker.show(), isFalse);
  });

  test(
    'reader removes overall progress UI and keeps only the short footer',
    () {
      final reader = File(
        'lib/features/bible/presentation/bible_reader_page.dart',
      ).readAsStringSync();
      final home = File('lib/features/bible/presentation/bible_home_page.dart')
          .readAsStringSync();
      final shell = File('lib/main.dart').readAsStringSync();

      expect(reader.contains('LinearProgressIndicator'), isFalse);
      expect(reader.contains('globalChapterIndex'), isFalse);
      expect(reader.contains('totalChapters'), isFalse);
      expect(reader.contains('of \${'), isFalse);
      expect(reader.contains("'RCZ Kanyama'"), isTrue);
      expect(reader.contains('onChromeVisibilityChanged'), isTrue);
      expect(reader.contains('BibleScrollChromeTracker'), isTrue);
      expect(
        reader.contains('NotificationListener<ScrollNotification>'),
        isTrue,
      );
      expect(reader.contains('EdgeInsets.fromLTRB(28, 20, 28, 32)'), isTrue);
      expect(reader.contains('SafeArea'), isTrue);
      expect(reader.contains('titleSpacing: 12'), isTrue);

      // Genuine download/content progress remains available.
      expect(home.contains('LinearProgressIndicator'), isTrue);
      expect(home.contains('onChromeVisibilityChanged: widget'), isTrue);

      expect(shell.contains('AnimatedSize('), isTrue);
      expect(shell.contains('_bottomNavVisible'), isTrue);
      expect(shell.contains('onChromeVisibilityChanged: (visible)'), isTrue);
      expect(shell.contains('6 => BibleHomePage('), isTrue);
      expect(shell.contains('_bottomNavVisible = true'), isTrue);
    },
  );
}
