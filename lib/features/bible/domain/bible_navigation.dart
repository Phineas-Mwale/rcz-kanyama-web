import 'package:flutter/foundation.dart';

import 'bible_models.dart';

/// One chapter reference inside a translation manifest.
@immutable
class BibleChapterRef {
  const BibleChapterRef({required this.bookId, required this.chapter});

  final String bookId;
  final int chapter;

  @override
  bool operator ==(Object other) =>
      other is BibleChapterRef &&
      other.bookId == bookId &&
      other.chapter == chapter;

  @override
  int get hashCode => Object.hash(bookId, chapter);
}

/// Canonical navigation helpers shared by the reader and tests.
abstract final class BibleNavigation {
  static int bookIndex(BibleTranslationManifest manifest, String bookId) =>
      manifest.books.indexWhere((book) => book.id == bookId);

  static BibleBook? bookAt(BibleTranslationManifest manifest, int index) {
    if (index < 0 || index >= manifest.books.length) return null;
    return manifest.books[index];
  }

  static int totalChapters(BibleTranslationManifest manifest) =>
      manifest.books.fold<int>(0, (total, book) => total + book.chapterCount);

  /// Finds the same book in another translation, preferring OSIS ids.
  static BibleBook? findBook(
    BibleTranslationManifest manifest,
    BibleBook book,
  ) {
    for (final candidate in manifest.books) {
      if (candidate.osisId == book.osisId) return candidate;
    }
    final english = book.englishName.toLowerCase();
    for (final candidate in manifest.books) {
      if (candidate.englishName.toLowerCase() == english) return candidate;
    }
    final local = book.name.toLowerCase();
    for (final candidate in manifest.books) {
      if (candidate.name.toLowerCase() == local) return candidate;
    }
    return null;
  }

  static bool isValid(
    BibleTranslationManifest manifest, {
    required String bookId,
    required int chapter,
  }) {
    final index = bookIndex(manifest, bookId);
    if (index < 0) return false;
    return chapter >= 1 && chapter <= manifest.books[index].chapterCount;
  }

  /// Chapter number across the whole canon, used for reading progress.
  static int globalChapterIndex(
    BibleTranslationManifest manifest, {
    required String bookId,
    required int chapter,
  }) {
    final index = bookIndex(manifest, bookId);
    if (index < 0) return 0;
    var total = 0;
    for (var i = 0; i < index; i++) {
      total += manifest.books[i].chapterCount;
    }
    return total + chapter;
  }

  /// Previous chapter, crossing into the previous book at chapter 1.
  /// Returns null at Genesis 1.
  static BibleChapterRef? previous(
    BibleTranslationManifest manifest, {
    required String bookId,
    required int chapter,
  }) {
    final index = bookIndex(manifest, bookId);
    if (index < 0) return null;
    if (chapter > 1 && chapter <= manifest.books[index].chapterCount) {
      return BibleChapterRef(bookId: bookId, chapter: chapter - 1);
    }
    if (index == 0) return null;
    final previousBook = manifest.books[index - 1];
    return BibleChapterRef(
      bookId: previousBook.id,
      chapter: previousBook.chapterCount,
    );
  }

  /// Next chapter, crossing into the next book after the last chapter.
  /// Returns null at Revelation 22.
  static BibleChapterRef? next(
    BibleTranslationManifest manifest, {
    required String bookId,
    required int chapter,
  }) {
    final index = bookIndex(manifest, bookId);
    if (index < 0) return null;
    final book = manifest.books[index];
    if (chapter < book.chapterCount) {
      return BibleChapterRef(bookId: bookId, chapter: chapter + 1);
    }
    if (index >= manifest.books.length - 1) return null;
    return BibleChapterRef(bookId: manifest.books[index + 1].id, chapter: 1);
  }
}
