import 'dart:async';

import 'package:flutter/material.dart';

import '../bible_service.dart';
import '../domain/bible_models.dart';
import 'bible_bookmarks_page.dart';
import 'bible_search_page.dart';

import 'bible_reader_page.dart';

export 'bible_reader_page.dart';

class BibleBooksPage extends StatefulWidget {
  const BibleBooksPage({
    required this.service,
    required this.translationId,
    required this.translationName,
    super.key,
  });
  final BibleService service;
  final String translationId;
  final String translationName;

  @override
  State<BibleBooksPage> createState() => _BibleBooksPageState();
}

class _BibleBooksPageState extends State<BibleBooksPage> {
  late final Future<BibleTranslationManifest> _manifestFuture = widget
      .service
      .repository
      .translation(widget.translationId);
  String _query = '';

  Future<void> _chooseChapter(
    BibleTranslationManifest manifest,
    BibleBook book,
  ) async {
    final chapter = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (context) => _ChapterPicker(book: book),
    );
    if (chapter == null || !mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BibleReaderPage(
          service: widget.service,
          translationId: widget.translationId,
          manifest: manifest,
          book: book,
          chapter: chapter,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          widget.translationName,
          style: const TextStyle(fontWeight: FontWeight.w800),
        ),
        actions: [
          IconButton(
            tooltip: 'Search the Bible',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BibleSearchPage(service: widget.service),
              ),
            ),
            icon: const Icon(Icons.search_rounded),
          ),
          IconButton(
            tooltip: 'Bookmarked verses',
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => BibleBookmarksPage(service: widget.service),
              ),
            ),
            icon: const Icon(Icons.bookmarks_outlined),
          ),
        ],
      ),
      body: FutureBuilder<BibleTranslationManifest>(
        future: _manifestFuture,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Could not read this translation. ${snapshot.error}',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final manifest = snapshot.data!;
          final filtered = manifest.books
              .where(
                (book) =>
                    book.name.toLowerCase().contains(_query.toLowerCase()) ||
                    book.englishName.toLowerCase().contains(
                      _query.toLowerCase(),
                    ),
              )
              .toList();
          final oldBooks = filtered
              .where((book) => book.testament == 'old')
              .toList();
          final newBooks = filtered
              .where((book) => book.testament == 'new')
              .toList();
          return CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 6, 18, 16),
                  child: Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(22),
                      color: colors.primaryContainer,
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.auto_stories_rounded,
                          size: 34,
                          color: colors.onPrimaryContainer,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                manifest.name,
                                style: TextStyle(
                                  fontWeight: FontWeight.w900,
                                  fontSize: 17,
                                  color: colors.onPrimaryContainer,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                '${manifest.books.length} books  •  ${manifest.books.fold<int>(0, (sum, book) => sum + book.chapterCount)} chapters  •  Offline',
                                style: TextStyle(
                                  fontSize: 11,
                                  color: colors.onPrimaryContainer.withValues(
                                    alpha: .8,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(18, 0, 18, 12),
                sliver: SliverToBoxAdapter(
                  child: TextField(
                    decoration: const InputDecoration(
                      prefixIcon: Icon(Icons.search_rounded),
                      hintText: 'Find a book',
                      isDense: true,
                    ),
                    onChanged: (value) => setState(() => _query = value),
                  ),
                ),
              ),
              if (oldBooks.isNotEmpty) ...[
                _SectionHeading(title: 'OLD TESTAMENT', count: oldBooks.length),
                _BookGrid(
                  books: oldBooks,
                  onTap: (book) => _chooseChapter(manifest, book),
                ),
              ],
              if (newBooks.isNotEmpty) ...[
                _SectionHeading(title: 'NEW TESTAMENT', count: newBooks.length),
                _BookGrid(
                  books: newBooks,
                  onTap: (book) => _chooseChapter(manifest, book),
                ),
              ],
              if (filtered.isEmpty)
                const SliverToBoxAdapter(
                  child: Padding(
                    padding: EdgeInsets.all(28),
                    child: Center(child: Text('No books match your search.')),
                  ),
                ),
              const SliverToBoxAdapter(child: SizedBox(height: 28)),
            ],
          );
        },
      ),
    );
  }
}

class _SectionHeading extends StatelessWidget {
  const _SectionHeading({required this.title, required this.count});
  final String title;
  final int count;
  @override
  Widget build(BuildContext context) => SliverToBoxAdapter(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 10),
      child: Row(
        children: [
          Text(
            title,
            style: Theme.of(context).textTheme.labelMedium
                ?.copyWith(fontWeight: FontWeight.w900, letterSpacing: 1.3),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Divider(color: Theme.of(context).colorScheme.outlineVariant),
          ),
          const SizedBox(width: 8),
          Text('$count', style: Theme.of(context).textTheme.labelSmall),
        ],
      ),
    ),
  );
}

class _BookGrid extends StatelessWidget {
  const _BookGrid({required this.books, required this.onTap});
  final List<BibleBook> books;
  final ValueChanged<BibleBook> onTap;
  @override
  Widget build(BuildContext context) => SliverPadding(
    padding: const EdgeInsets.symmetric(horizontal: 18),
    sliver: SliverGrid.builder(
      itemCount: books.length,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        mainAxisSpacing: 9,
        crossAxisSpacing: 9,
        childAspectRatio: 2.35,
      ),
      itemBuilder: (context, index) {
        final book = books[index];
        return Material(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(15),
          child: InkWell(
            borderRadius: BorderRadius.circular(15),
            onTap: () => onTap(book),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    alignment: Alignment.center,
                    child: Text(
                      '${index + 1}',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: Theme.of(context).colorScheme.onPrimaryContainer,
                      ),
                    ),
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          book.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        Text(
                          '${book.chapterCount} chapters',
                          style: Theme.of(context).textTheme.labelSmall
                              ?.copyWith(
                                color: Theme.of(context)
                                    .colorScheme
                                    .onSurfaceVariant,
                              ),
                        ),
                      ],
                    ),
                  ),
                  const Icon(Icons.chevron_right_rounded, size: 17),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

class _ChapterPicker extends StatelessWidget {
  const _ChapterPicker({required this.book});
  final BibleBook book;
  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            book.name,
            style: Theme.of(context).textTheme.headlineSmall
                ?.copyWith(fontWeight: FontWeight.w900),
          ),
          const SizedBox(height: 4),
          Text(
            'Choose a chapter to begin reading',
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            height: 300,
            child: GridView.builder(
              itemCount: book.chapterCount,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 6,
                mainAxisSpacing: 9,
                crossAxisSpacing: 9,
              ),
              itemBuilder: (context, index) => Material(
                color: Theme.of(context).colorScheme.surfaceContainerHighest,
                borderRadius: BorderRadius.circular(13),
                child: InkWell(
                  borderRadius: BorderRadius.circular(13),
                  onTap: () => Navigator.pop(context, index + 1),
                  child: Center(
                    child: Text(
                      '${index + 1}',
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
