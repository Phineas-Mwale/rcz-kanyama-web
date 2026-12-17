import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rcz_kanyama/features/bible/data/bundled_niv.dart';
import 'package:rcz_kanyama/features/bible/domain/bible_models.dart';
import 'package:rcz_kanyama/features/bible/domain/bible_navigation.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Map<String, String> files;
  late BibleTranslationManifest manifest;

  setUpAll(() async {
    final data = await rootBundle.load(BundledNiv.assetPath);
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    files = BundledNiv.decodePackage(bytes);
    manifest = BibleTranslationManifest.fromJson(
      jsonDecode(files['manifest.json']!) as Map<String, dynamic>,
    );
  });

  group('bundled NIV package', () {
    test('is compact enough to ship inside the app', () {
      final size = File(BundledNiv.assetPath).lengthSync();
      expect(size, greaterThan(500 * 1024));
      expect(
        size,
        lessThan(3 * 1024 * 1024),
        reason:
            'the bundled NIV should stay a small asset, not inflate the app',
      );
    });

    test('manifest has all 66 books, 1,189 chapters and 31,103 verses', () {
      expect(manifest.id, 'niv');
      expect(manifest.shortName, 'NIV');
      expect(manifest.books, hasLength(66));
      expect(manifest.books.first.id, 'gen');
      expect(manifest.books.last.id, 'rev');
      expect(BibleNavigation.totalChapters(manifest), 1189);

      final oldTestament = manifest.books
          .where((book) => book.testament == 'old')
          .toList();
      final newTestament = manifest.books
          .where((book) => book.testament == 'new')
          .toList();
      expect(oldTestament, hasLength(39));
      expect(newTestament, hasLength(27));
      expect(oldTestament.last.id, 'mal');
      expect(newTestament.first.id, 'mat');

      var verses = 0;
      var emptyVerses = 0;
      for (final book in manifest.books) {
        expect(book.chapterCount, greaterThan(0));
        for (var chapter = 1; chapter <= book.chapterCount; chapter++) {
          final raw = files['books/${book.id}/$chapter.json'];
          expect(
            raw,
            isNotNull,
            reason: 'missing ${book.name} chapter $chapter',
          );
          final parsed = BibleChapter.fromJson(
            jsonDecode(raw!) as Map<String, dynamic>,
          );
          expect(parsed.bookId, book.id);
          expect(parsed.chapter, chapter);
          expect(parsed.verses, isNotEmpty);
          for (var index = 0; index < parsed.verses.length; index++) {
            final verse = parsed.verses[index];
            expect(
              verse.number,
              index + 1,
              reason: '${book.name} $chapter has a gap in verse numbers',
            );
            if (verse.text.trim().isEmpty) emptyVerses++;
          }
          verses += parsed.verses.length;
        }
      }
      expect(verses, 31103);
      // The supplied dataset deliberately leaves these verses empty; we keep
      // the source text exactly and never invent replacements.
      expect(emptyVerses, 16);
    });

    test('keeps the supplied NIV text and attribution', () {
      BibleVerse verse(String bookId, int chapter, int number) {
        final parsed = BibleChapter.fromJson(
          jsonDecode(files['books/$bookId/$chapter.json']!)
              as Map<String, dynamic>,
        );
        return parsed.verses[number - 1];
      }

      expect(
        verse('gen', 1, 1).text,
        startsWith('In the beginning God created'),
      );
      expect(verse('jhn', 3, 16).text, contains('For God so loved the world'));
      expect(verse('psa', 23, 1).text, startsWith('The Lord is my shepherd'));
      expect(verse('mat', 17, 21).text.trim(), isEmpty);
      expect(verse('rev', 22, 21).text, contains('grace of the Lord Jesus'));

      expect(manifest.attribution, contains('Biblica'));
      expect(files['ATTRIBUTION.txt'], contains('Biblica'));
      expect(files['LICENSE.txt'], contains('MIT License'));
      expect(files.containsKey('manifest.json'), isTrue);
    });

    test(
      'all 1,189 chapters are valid and uniquely numbered in canon order',
      () {
        final seen = <int>{};
        var expectedGlobal = 1;
        for (final book in manifest.books) {
          for (var chapter = 1; chapter <= book.chapterCount; chapter++) {
            expect(
              BibleNavigation.isValid(
                manifest,
                bookId: book.id,
                chapter: chapter,
              ),
              isTrue,
            );
            final global = BibleNavigation.globalChapterIndex(
              manifest,
              bookId: book.id,
              chapter: chapter,
            );
            expect(global, expectedGlobal);
            expect(seen.add(global), isTrue);
            expectedGlobal++;
          }
        }
        expect(seen, hasLength(1189));
        expect(
          BibleNavigation.isValid(manifest, bookId: 'rev', chapter: 23),
          isFalse,
        );
        expect(
          BibleNavigation.isValid(manifest, bookId: 'gen', chapter: 0),
          isFalse,
        );
        expect(
          BibleNavigation.isValid(manifest, bookId: 'unknown', chapter: 1),
          isFalse,
        );
      },
    );

    test('previous/next chapter navigation crosses every book boundary', () {
      expect(
        BibleNavigation.previous(manifest, bookId: 'gen', chapter: 1),
        isNull,
      );
      expect(
        BibleNavigation.next(manifest, bookId: 'rev', chapter: 22),
        isNull,
      );
      expect(
        BibleNavigation.next(manifest, bookId: 'gen', chapter: 1),
        const BibleChapterRef(bookId: 'gen', chapter: 2),
      );
      expect(
        BibleNavigation.next(manifest, bookId: 'gen', chapter: 50),
        const BibleChapterRef(bookId: 'exo', chapter: 1),
      );
      expect(
        BibleNavigation.previous(manifest, bookId: 'exo', chapter: 1),
        const BibleChapterRef(bookId: 'gen', chapter: 50),
      );
      expect(
        BibleNavigation.next(manifest, bookId: 'mal', chapter: 4),
        const BibleChapterRef(bookId: 'mat', chapter: 1),
      );
      expect(
        BibleNavigation.previous(manifest, bookId: 'mat', chapter: 1),
        const BibleChapterRef(bookId: 'mal', chapter: 4),
      );
      expect(
        BibleNavigation.next(manifest, bookId: 'rev', chapter: 21),
        const BibleChapterRef(bookId: 'rev', chapter: 22),
      );

      // Every chapter's next/previous links agree with each other.
      for (final book in manifest.books) {
        for (var chapter = 1; chapter <= book.chapterCount; chapter++) {
          final next = BibleNavigation.next(
            manifest,
            bookId: book.id,
            chapter: chapter,
          );
          if (next != null) {
            expect(
              BibleNavigation.previous(
                manifest,
                bookId: next.bookId,
                chapter: next.chapter,
              ),
              BibleChapterRef(bookId: book.id, chapter: chapter),
            );
          }
          final previous = BibleNavigation.previous(
            manifest,
            bookId: book.id,
            chapter: chapter,
          );
          if (previous != null) {
            expect(
              BibleNavigation.next(
                manifest,
                bookId: previous.bookId,
                chapter: previous.chapter,
              ),
              BibleChapterRef(bookId: book.id, chapter: chapter),
            );
          }
        }
      }
    });

    test('finds the same book when switching translations by OSIS id', () {
      final minimal = BibleTranslationManifest(
        schemaVersion: 1,
        id: 'other',
        name: 'Other Translation',
        shortName: 'OTH',
        languageCode: 'ny',
        languageName: 'Chichewa',
        version: '1',
        books: const [
          BibleBook(
            id: 'gen',
            osisId: 'Gen',
            name: 'Genesis',
            englishName: 'Genesis',
            testament: 'old',
            chapterCount: 50,
          ),
          BibleBook(
            id: 'rev',
            osisId: 'Rev',
            name: 'Revelation',
            englishName: 'Revelation',
            testament: 'new',
            chapterCount: 22,
          ),
        ],
      );
      final psalms = manifest.books.firstWhere((book) => book.id == 'psa');
      expect(BibleNavigation.findBook(minimal, psalms), isNull);
      final genesis = manifest.books.firstWhere((book) => book.id == 'gen');
      expect(BibleNavigation.findBook(minimal, genesis)?.id, 'gen');
      final revelation = manifest.books.firstWhere((book) => book.id == 'rev');
      expect(BibleNavigation.findBook(minimal, revelation)?.id, 'rev');
    });
  });
}
