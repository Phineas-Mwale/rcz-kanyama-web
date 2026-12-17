import 'dart:async';

import 'package:flutter/material.dart';

import '../../../theme/app_theme.dart';
import '../bible_service.dart';
import '../data/bible_reader_store.dart';
import '../domain/bible_models.dart';
import '../domain/bible_navigation.dart';
import '../domain/bible_scroll_chrome.dart';
import 'bible_bookmarks_page.dart';
import 'bible_search_page.dart';
import 'bible_translation_manager.dart';
import 'verse_actions_sheet.dart';

class BibleReaderPage extends StatefulWidget {
  const BibleReaderPage({
    required this.service,
    required this.translationId,
    required this.manifest,
    required this.book,
    required this.chapter,
    this.initialVerse,
    this.onChromeVisibilityChanged,
    super.key,
  });

  final BibleService service;
  final String translationId;
  final BibleTranslationManifest manifest;
  final BibleBook book;
  final int chapter;

  /// Used by search results and bookmarks to jump straight to a verse.
  final int? initialVerse;

  /// Notifies the host shell when the reader wants the app bottom navigation
  /// hidden (false) or revealed (true). Null when the reader is shown as a
  /// standalone route.
  final ValueChanged<bool>? onChromeVisibilityChanged;

  @override
  State<BibleReaderPage> createState() => _BibleReaderPageState();
}

class _BibleReaderPageState extends State<BibleReaderPage> {
  late String _translationId = widget.translationId;
  late BibleTranslationManifest _manifest = widget.manifest;
  late BibleBook _book = widget.book;
  late int _chapterNumber = widget.chapter;
  late Future<BibleChapter> _chapterFuture = _load();
  double _fontSize = 19;
  final BibleReaderStore _store = BibleReaderStore.instance;
  final ScrollController _scrollController = ScrollController();
  final Map<int, GlobalKey> _verseKeys = <int, GlobalKey>{};
  int? _pendingVerse;
  int? _focusedVerse;
  final BibleScrollChromeTracker _chromeTracker = BibleScrollChromeTracker();

  void _revealChrome() {
    final wasHidden = !_chromeTracker.visible;
    _chromeTracker.show();
    if (wasHidden) widget.onChromeVisibilityChanged?.call(true);
  }

  bool _handleReaderScroll(ScrollNotification notification) {
    if (notification is! ScrollUpdateNotification ||
        notification.depth != 0 ||
        notification.metrics.axis != Axis.vertical) {
      return false;
    }
    final delta = notification.scrollDelta;
    if (delta == null || delta == 0) return false;
    final changed = _chromeTracker.update(
      delta,
      pixels: notification.metrics.pixels,
    );
    if (changed) {
      widget.onChromeVisibilityChanged?.call(_chromeTracker.visible);
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    _pendingVerse = widget.initialVerse;
    unawaited(
      _store.ensureLoaded().then((_) {
        if (mounted) _rememberPosition();
      }),
    );
    _store.addListener(_onAnnotationsChanged);
  }

  @override
  void dispose() {
    _store.removeListener(_onAnnotationsChanged);
    _scrollController.dispose();
    super.dispose();
  }

  void _onAnnotationsChanged() {
    if (mounted) setState(() {});
  }

  void _rememberPosition() {
    unawaited(
      _store.saveReadingPosition(
        translationId: _translationId,
        bookId: _book.id,
        bookName: _book.name,
        chapter: _chapterNumber,
      ),
    );
  }

  /// Clears any search/bookmark focus and returns to the top of the new
  /// chapter so a stale highlight never flashes on an unrelated passage.
  void _resetReadingPosition() {
    _pendingVerse = null;
    _focusedVerse = null;
    _verseKeys.clear();
    _revealChrome();
    if (!_scrollController.hasClients) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
    });
  }

  Future<void> _focusPendingVerse() async {
    final verse = _pendingVerse;
    if (verse == null) return;
    final target = _verseKeys[verse]?.currentContext;
    _pendingVerse = null;
    if (target == null) return;
    setState(() => _focusedVerse = verse);
    await Scrollable.ensureVisible(
      target,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      alignment: 0.25,
    );
    _revealChrome();
    await Future<void>.delayed(const Duration(milliseconds: 1400));
    if (mounted && _focusedVerse == verse) {
      setState(() => _focusedVerse = null);
    }
  }

  Future<BibleChapter> _load() => widget.service.repository.chapter(
    translationId: _translationId,
    bookId: _book.id,
    chapter: _chapterNumber,
  );

  BibleChapterRef? get _previousChapter => BibleNavigation.previous(
    _manifest,
    bookId: _book.id,
    chapter: _chapterNumber,
  );

  BibleChapterRef? get _nextChapter => BibleNavigation.next(
    _manifest,
    bookId: _book.id,
    chapter: _chapterNumber,
  );

  Future<void> _openPassage(BibleChapterRef target) async {
    final index = BibleNavigation.bookIndex(_manifest, target.bookId);
    if (index < 0) return;
    final book = _manifest.books[index];
    if (target.chapter < 1 || target.chapter > book.chapterCount) return;
    setState(() {
      _book = book;
      _chapterNumber = target.chapter;
      _chapterFuture = _load();
    });
    _resetReadingPosition();
    _rememberPosition();
  }

  void _changeChapter(int delta) {
    final target = delta < 0 ? _previousChapter : _nextChapter;
    if (target != null) unawaited(_openPassage(target));
  }

  Future<void> _choosePassage() async {
    final selected = await showModalBottomSheet<BibleChapterRef>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => FractionallySizedBox(
        heightFactor: .92,
        child: _PassagePicker(
          manifest: _manifest,
          currentBookId: _book.id,
          currentChapter: _chapterNumber,
        ),
      ),
    );
    if (selected == null || !mounted) return;
    await _openPassage(selected);
  }

  Future<void> _switchTranslation() async {
    final selected = await showBibleTranslationManager(
      context: context,
      service: widget.service,
      activeTranslationId: _translationId,
    );
    if (selected == null || selected.id == _translationId || !mounted) return;
    _applyTranslation(selected);
  }

  void _applyTranslation(BibleTranslationManifest selected) {
    final match = BibleNavigation.findBook(selected, _book);
    if (match == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${_book.name} is not available in ${selected.shortName}. Choose '
            'another book after switching.',
          ),
        ),
      );
      return;
    }
    final previousChapter = _chapterNumber;
    final chapter = previousChapter.clamp(1, match.chapterCount);
    setState(() {
      _translationId = selected.id;
      _manifest = selected;
      _book = match;
      _chapterNumber = chapter;
      _chapterFuture = _load();
    });
    _resetReadingPosition();
    _rememberPosition();
    if (chapter != previousChapter) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${match.name} has ${match.chapterCount} chapters in '
            '${selected.shortName}. Opened chapter $chapter.',
          ),
        ),
      );
    }
  }

  void _openSearch() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BibleSearchPage(service: widget.service),
      ),
    );
  }

  void _openBookmarks() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => BibleBookmarksPage(service: widget.service),
      ),
    );
  }

  Future<void> _showReaderSettings() async {
    final size = await showModalBottomSheet<double>(
      context: context,
      showDragHandle: true,
      builder: (context) => _ReaderSettingsSheet(fontSize: _fontSize),
    );
    if (size != null && mounted) setState(() => _fontSize = size);
  }

  void _showTranslationInfo() {
    showDialog<void>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_manifest.name),
        content: SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${_manifest.shortName} • ${_manifest.languageName} • '
                'Version ${_manifest.version}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              if (_manifest.attribution != null) ...[
                const SizedBox(height: 12),
                Text(
                  _manifest.attribution!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
              ],
              if (_manifest.license != null) ...[
                const SizedBox(height: 10),
                Text(
                  _manifest.license!,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    height: 1.5,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Close'),
          ),
        ],
      ),
    );
  }

  Widget _verseWidget(BibleVerse verse, ColorScheme colors) {
    final reference = VerseReference(
      translationId: _translationId,
      bookId: _book.id,
      chapter: _chapterNumber,
      verse: verse.number,
    );
    final highlighted = _store.isHighlighted(reference);
    final focused = _focusedVerse == verse.number;
    final empty = verse.text.trim().isEmpty;
    final background = highlighted
        ? colors.secondaryContainer.withValues(alpha: 0.45)
        : focused
        ? colors.primaryContainer.withValues(alpha: 0.35)
        : null;
    return Padding(
      key: _verseKeys.putIfAbsent(verse.number, GlobalKey.new),
      padding: const EdgeInsets.only(bottom: 11),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 6),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(10),
        ),
        child: SelectableText.rich(
          TextSpan(
            children: [
              TextSpan(
                text: '${verse.number}  ',
                style: TextStyle(
                  fontFamily: 'Manrope',
                  fontSize: _fontSize * .62,
                  height: 1.8,
                  fontWeight: FontWeight.w900,
                  color: colors.secondary,
                ),
              ),
              if (empty)
                TextSpan(
                  text: 'This verse is not included in this translation.',
                  style: TextStyle(
                    fontFamily: 'Manrope',
                    fontSize: _fontSize * .82,
                    height: 1.6,
                    fontStyle: FontStyle.italic,
                    color: colors.onSurfaceVariant,
                  ),
                )
              else
                TextSpan(
                  text: verse.text,
                  style: TextStyle(
                    fontFamily: 'SourceSerif4',
                    fontSize: _fontSize,
                    height: 1.72,
                    letterSpacing: .05,
                    color: colors.onSurface,
                  ),
                ),
            ],
          ),
          onTap: () => showVerseActionsSheet(
            context: context,
            manifest: _manifest,
            book: _book,
            chapter: _chapterNumber,
            verse: verse,
            onChanged: () {
              if (mounted) setState(() {});
            },
          ),
        ),
      ),
    );
  }

  Widget _chapterHeading(BuildContext context, ColorScheme colors) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                _book.testament == 'old' ? 'OLD TESTAMENT' : 'NEW TESTAMENT',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                  color: colors.onSurfaceVariant,
                  letterSpacing: 1.6,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            InkWell(
              borderRadius: BorderRadius.circular(99),
              onTap: _switchTranslation,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 11,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: colors.secondaryContainer,
                  borderRadius: BorderRadius.circular(99),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.translate_rounded,
                      size: 14,
                      color: colors.onSecondaryContainer,
                    ),
                    const SizedBox(width: 5),
                    Text(
                      _manifest.shortName,
                      style: TextStyle(
                        color: colors.onSecondaryContainer,
                        fontSize: 10,
                        letterSpacing: .8,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 18),
        Text(
          _book.name,
          textAlign: TextAlign.center,
          style: Theme.of(context).textTheme.headlineMedium?.copyWith(
            fontFamily: 'SourceSerif4',
            fontWeight: FontWeight.w700,
            letterSpacing: -.3,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          'Chapter $_chapterNumber',
          style: Theme.of(context).textTheme.titleSmall
              ?.copyWith(color: colors.secondary, fontWeight: FontWeight.w800),
        ),
        const SizedBox(height: 16),
        Divider(color: colors.outlineVariant.withValues(alpha: .7)),
        const SizedBox(height: 10),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final previous = _previousChapter;
    final next = _nextChapter;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        title: InkWell(
          onTap: _choosePassage,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _book.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w900),
                      ),
                      Text(
                        'Chapter $_chapterNumber  •  ${_manifest.shortName}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelSmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                Icon(
                  Icons.expand_more_rounded,
                  size: 20,
                  color: colors.onSurfaceVariant,
                ),
              ],
            ),
          ),
        ),
        actions: [
          IconButton(
            tooltip: 'Search the Bible',
            onPressed: _openSearch,
            icon: const Icon(Icons.search_rounded),
          ),
          IconButton(
            tooltip: 'Manage translations',
            onPressed: _switchTranslation,
            icon: const Icon(Icons.translate_rounded),
          ),
          PopupMenuButton<String>(
            tooltip: 'Reader options',
            onSelected: (value) {
              switch (value) {
                case 'bookmarks':
                  _openBookmarks();
                case 'settings':
                  unawaited(_showReaderSettings());
                case 'about':
                  _showTranslationInfo();
              }
            },
            itemBuilder: (context) => const [
              PopupMenuItem(
                value: 'bookmarks',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.bookmarks_outlined),
                  title: Text('Bookmarks'),
                ),
              ),
              PopupMenuItem(
                value: 'settings',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.text_fields_rounded),
                  title: Text('Text size'),
                ),
              ),
              PopupMenuItem(
                value: 'about',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.info_outline_rounded),
                  title: Text('About this translation'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: FutureBuilder<BibleChapter>(
        future: _chapterFuture,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: const Text(
                  'This chapter could not be opened. Please try again.',
                  textAlign: TextAlign.center,
                ),
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final chapter = snapshot.data!;
          if (_pendingVerse != null) {
            WidgetsBinding.instance.addPostFrameCallback(
              (_) => unawaited(_focusPendingVerse()),
            );
          }
          return Column(
            children: [
              Expanded(
                child: SafeArea(
                  top: false,
                  bottom: false,
                  child: NotificationListener<ScrollNotification>(
                    onNotification: _handleReaderScroll,
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 760),
                        child: SingleChildScrollView(
                          controller: _scrollController,
                          padding: const EdgeInsets.fromLTRB(28, 20, 28, 32),
                          child: AnimatedSwitcher(
                            duration: AppMotion.duration(
                              context,
                              AppMotion.content,
                            ),
                            switchInCurve: Curves.easeOutCubic,
                            switchOutCurve: Curves.easeInCubic,
                            transitionBuilder: (child, animation) =>
                                FadeTransition(
                                  opacity: animation,
                                  child: SlideTransition(
                                    position: Tween<Offset>(
                                      begin: const Offset(0, .012),
                                      end: Offset.zero,
                                    ).animate(animation),
                                    child: child,
                                  ),
                                ),
                            child: Column(
                              key: ValueKey(
                                '$_translationId:${_book.id}:$_chapterNumber',
                              ),
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                _chapterHeading(context, colors),
                                ...chapter.verses.map(
                                  (verse) => _verseWidget(verse, colors),
                                ),
                                const SizedBox(height: 20),
                                Text(
                                  'RCZ Kanyama',
                                  textAlign: TextAlign.center,
                                  style: Theme.of(context).textTheme.labelSmall
                                      ?.copyWith(
                                        color: colors.onSurfaceVariant,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: .8,
                                      ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                top: false,
                child: Container(
                  decoration: BoxDecoration(
                    color: colors.surface,
                    border: Border(
                      top: BorderSide(
                        color: colors.outlineVariant.withValues(alpha: .55),
                      ),
                    ),
                  ),
                  padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                  child: Row(
                    children: [
                      IconButton(
                        tooltip: 'Previous chapter',
                        onPressed: previous == null
                            ? null
                            : () => _changeChapter(-1),
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      Expanded(
                        child: FilledButton.tonal(
                          onPressed: _choosePassage,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size(0, 46),
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(Icons.menu_book_rounded, size: 18),
                              const SizedBox(width: 8),
                              Flexible(
                                child: Text(
                                  '${_book.name} $_chapterNumber',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              const Icon(Icons.expand_more_rounded, size: 18),
                            ],
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Next chapter',
                        onPressed: next == null
                            ? null
                            : () => _changeChapter(1),
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Two-step passage chooser: books grouped by testament, then chapters.
class _PassagePicker extends StatefulWidget {
  const _PassagePicker({
    required this.manifest,
    required this.currentBookId,
    required this.currentChapter,
  });

  final BibleTranslationManifest manifest;
  final String currentBookId;
  final int currentChapter;

  @override
  State<_PassagePicker> createState() => _PassagePickerState();
}

class _PassagePickerState extends State<_PassagePicker> {
  final TextEditingController _searchController = TextEditingController();
  BibleBook? _book;
  bool _newTestament = false;
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String get _translationLabel => widget.manifest.shortName;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final book = _book;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
          child: Row(
            children: [
              if (book != null)
                IconButton(
                  tooltip: 'Back to books',
                  onPressed: () => setState(() => _book = null),
                  icon: const Icon(Icons.arrow_back_rounded),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      book == null ? 'Choose a book' : book.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w900),
                    ),
                    Text(
                      book == null
                          ? 'Old and New Testament • $_translationLabel'
                          : '${book.chapterCount} chapters • '
                                'Choose a chapter',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ),
        ),
        Expanded(
          child: book == null
              ? _buildBookList(context)
              : _buildChapterGrid(context, book),
        ),
      ],
    );
  }

  Widget _buildBookList(BuildContext context) {
    final query = _query.toLowerCase();
    final books = widget.manifest.books
        .where(
          (book) =>
              (book.testament == 'new') == _newTestament &&
              (query.isEmpty ||
                  book.name.toLowerCase().contains(query) ||
                  book.englishName.toLowerCase().contains(query)),
        )
        .toList(growable: false);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: TextField(
            controller: _searchController,
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search_rounded),
              hintText: 'Find a book',
              isDense: true,
            ),
            onChanged: (value) => setState(() => _query = value),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
          child: SizedBox(
            width: double.infinity,
            child: SegmentedButton<bool>(
              showSelectedIcon: false,
              expandedInsets: EdgeInsets.zero,
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              segments: const [
                ButtonSegment(value: false, label: Text('Old Testament')),
                ButtonSegment(value: true, label: Text('New Testament')),
              ],
              selected: {_newTestament},
              onSelectionChanged: (values) =>
                  setState(() => _newTestament = values.first),
            ),
          ),
        ),
        Expanded(
          child: books.isEmpty
              ? Center(
                  child: Text(
                    'No books match your search.',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 0, 14, 24),
                  itemCount: books.length,
                  itemBuilder: (context, index) {
                    final candidate = books[index];
                    final canonicalIndex =
                        widget.manifest.books.indexOf(candidate) + 1;
                    final current = candidate.id == widget.currentBookId;
                    return ListTile(
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      leading: CircleAvatar(
                        radius: 17,
                        backgroundColor: current
                            ? Theme.of(context).colorScheme.primary
                            : Theme.of(context)
                                  .colorScheme
                                  .surfaceContainerHighest,
                        child: Text(
                          '$canonicalIndex',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            color: current
                                ? Theme.of(context).colorScheme.onPrimary
                                : Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                          ),
                        ),
                      ),
                      title: Text(
                        candidate.name,
                        style: const TextStyle(fontWeight: FontWeight.w700),
                      ),
                      subtitle: Text('${candidate.chapterCount} chapters'),
                      trailing: current
                          ? const Icon(Icons.check_circle_rounded, size: 20)
                          : const Icon(Icons.chevron_right_rounded, size: 20),
                      onTap: () => setState(() => _book = candidate),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildChapterGrid(BuildContext context, BibleBook book) {
    final colors = Theme.of(context).colorScheme;
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = width >= 560
            ? 8
            : width >= 460
            ? 7
            : width >= 360
            ? 6
            : 4;
        return GridView.builder(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          itemCount: book.chapterCount,
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: columns,
            mainAxisSpacing: 9,
            crossAxisSpacing: 9,
          ),
          itemBuilder: (context, index) {
            final number = index + 1;
            final current =
                book.id == widget.currentBookId &&
                number == widget.currentChapter;
            return Material(
              color: current ? colors.primary : colors.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(13),
              child: InkWell(
                borderRadius: BorderRadius.circular(13),
                onTap: () => Navigator.pop(
                  context,
                  BibleChapterRef(bookId: book.id, chapter: number),
                ),
                child: Center(
                  child: Text(
                    '$number',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: current
                          ? colors.onPrimary
                          : colors.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }
}

class _ReaderSettingsSheet extends StatefulWidget {
  const _ReaderSettingsSheet({required this.fontSize});

  final double fontSize;

  @override
  State<_ReaderSettingsSheet> createState() => _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends State<_ReaderSettingsSheet> {
  late double _size = widget.fontSize;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Reading comfort',
              style: Theme.of(context).textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w900),
            ),
            const SizedBox(height: 4),
            Text(
              'Adjust the Scripture text size. Verse numbers scale with it.',
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.onSurfaceVariant),
            ),
            const SizedBox(height: 18),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: colors.outlineVariant),
              ),
              child: Text(
                '“Your word is a lamp for my feet, a light on my path.”',
                style: TextStyle(
                  fontFamily: 'SourceSerif4',
                  fontSize: _size,
                  height: 1.7,
                  color: colors.onSurface,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                const Icon(Icons.text_fields_rounded, size: 18),
                Expanded(
                  child: Slider(
                    value: _size,
                    min: 14,
                    max: 26,
                    divisions: 12,
                    label: _size.round().toString(),
                    onChanged: (value) => setState(() => _size = value),
                  ),
                ),
                SizedBox(
                  width: 30,
                  child: Text(
                    '${_size.round()}',
                    textAlign: TextAlign.right,
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                TextButton(
                  onPressed: () => setState(() => _size = 19),
                  child: const Text('Reset'),
                ),
                const Spacer(),
                FilledButton(
                  onPressed: () => Navigator.pop(context, _size),
                  child: const Text('Done'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
