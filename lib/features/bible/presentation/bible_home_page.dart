import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../bible_service.dart';
import '../data/bible_download_manager.dart';
import '../data/bible_reader_store.dart';
import '../data/bundled_niv.dart';
import '../domain/bible_models.dart';
import 'bible_reader_pages.dart';

/// The Bible entry point. It opens directly into the reader using the last
/// reading position, or Genesis 1 for a first visit, using the bundled NIV.
class BibleHomePage extends StatefulWidget {
  const BibleHomePage({this.onChromeVisibilityChanged, super.key});

  /// Lets the host shell hide/reveal its bottom navigation as the reader is
  /// scrolled down and back up.
  final ValueChanged<bool>? onChromeVisibilityChanged;

  @override
  State<BibleHomePage> createState() => _BibleHomePageState();
}

class _BibleHomePageState extends State<BibleHomePage> {
  late Future<BibleService> _serviceFuture = BibleService.create(
    Supabase.instance.client,
  );

  void _retry() {
    setState(() {
      _serviceFuture = BibleService.create(Supabase.instance.client);
    });
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<BibleService>(
      future: _serviceFuture,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _BibleErrorPage(
            message: 'The Bible library could not be opened on this device. Please try again.',
            onRetry: _retry,
          );
        }
        if (!snapshot.hasData) return const _BibleLoadingPage();
        return _BibleReaderEntry(
          service: snapshot.data!,
          onChromeVisibilityChanged: widget.onChromeVisibilityChanged,
        );
      },
    );
  }
}

class _InitialReading {
  const _InitialReading({
    required this.manifest,
    required this.book,
    required this.chapter,
  });

  final BibleTranslationManifest manifest;
  final BibleBook book;
  final int chapter;
}

class _BibleReaderEntry extends StatefulWidget {
  const _BibleReaderEntry({
    required this.service,
    this.onChromeVisibilityChanged,
  });

  final BibleService service;
  final ValueChanged<bool>? onChromeVisibilityChanged;

  @override
  State<_BibleReaderEntry> createState() => _BibleReaderEntryState();
}

class _BibleReaderEntryState extends State<_BibleReaderEntry> {
  late Future<_InitialReading> _initial = _resolve();

  Future<_InitialReading> _resolve() async {
    final store = BibleReaderStore.instance;
    await store.ensureLoaded();
    final saved = store.readingPosition;

    BibleTranslationManifest? manifest;
    if (saved != null && saved.translationId.isNotEmpty) {
      try {
        manifest = await widget.service.repository.translation(
          saved.translationId,
        );
      } catch (_) {
        // The saved translation was removed. Fall back to the bundled NIV.
        manifest = null;
      }
    }
    if (manifest == null) {
      if (!await widget.service.store.isTranslationInstalled(
        BundledNiv.translationId,
      )) {
        await BundledNiv.ensureInstalled(widget.service.store);
        widget.service.repository.clearCache();
      }
      manifest = await widget.service.repository.translation(
        BundledNiv.translationId,
      );
    }

    BibleBook? book;
    var chapter = 1;
    if (saved != null) {
      for (final candidate in manifest.books) {
        if (candidate.id == saved.bookId || candidate.osisId == saved.bookId) {
          book = candidate;
          break;
        }
      }
      chapter = saved.chapter;
    }
    book ??= manifest.books.first;
    chapter = chapter.clamp(1, book.chapterCount);
    return _InitialReading(manifest: manifest, book: book, chapter: chapter);
  }

  void _retry() {
    widget.service.repository.clearCache();
    setState(() => _initial = _resolve());
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_InitialReading>(
      future: _initial,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return _BibleErrorPage(
            message:
                'The offline Bible could not be prepared. Please try again.',
            onRetry: _retry,
          );
        }
        if (!snapshot.hasData) return const _BibleLoadingPage();
        final initial = snapshot.data!;
        return BibleReaderPage(
          service: widget.service,
          translationId: initial.manifest.id,
          manifest: initial.manifest,
          book: initial.book,
          chapter: initial.chapter,
          onChromeVisibilityChanged: widget.onChromeVisibilityChanged,
        );
      },
    );
  }
}

class _BibleLoadingPage extends StatelessWidget {
  const _BibleLoadingPage();

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('The Bible')),
    body: const Center(child: CircularProgressIndicator()),
  );
}

class _BibleErrorPage extends StatelessWidget {
  const _BibleErrorPage({required this.message, this.onRetry});
  final String message;
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(title: const Text('The Bible')),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 66,
                  height: 66,
                  decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Icon(
                    Icons.menu_book_rounded,
                    size: 29,
                    color: colors.primary,
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  'We couldn’t open the Bible',
                  style: Theme.of(context).textTheme.titleLarge,
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: Theme.of(context).textTheme.bodyMedium
                      ?.copyWith(color: colors.onSurfaceVariant, height: 1.55),
                ),
                if (onRetry != null) ...[
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    label: const Text('Try again'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class BibleMediaPreferencesPage extends StatefulWidget {
  const BibleMediaPreferencesPage({super.key});

  @override
  State<BibleMediaPreferencesPage> createState() =>
      _BibleMediaPreferencesPageState();
}

class _BibleMediaPreferencesPageState extends State<BibleMediaPreferencesPage> {
  BibleDownloadManager? _manager;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    unawaited(_loadManager());
  }

  @override
  void dispose() {
    _manager?.removeListener(_onManagerChanged);
    super.dispose();
  }

  Future<void> _loadManager() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final manager = await BibleDownloadManager.create(
        client: Supabase.instance.client,
        preferences: preferences,
      );
      if (!mounted) return;
      manager.addListener(_onManagerChanged);
      setState(() {
        _manager = manager;
        _loading = false;
      });
      unawaited(manager.startIfNeeded());
    } catch (error) {
      debugPrint('Media preferences could not load: $error');
      if (mounted) setState(() => _loading = false);
    }
  }

  void _retryLoad() => unawaited(_loadManager());

  void _onManagerChanged() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Media Preferences')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text(
                'Manage automatic Bible downloads and mobile-data use.',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 16),
              if (_manager != null)
                _BibleDownloadCard(
                  manager: _manager!,
                  onRetry: () => unawaited(_manager!.retryFailed()),
                )
              else if (_loading)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: CircularProgressIndicator(),
                  ),
                )
              else
                _ErrorCard(
                  message: 'Media preferences could not be loaded. Reopen this page to try again.',
                  onRetry: _retryLoad,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BibleDownloadCard extends StatelessWidget {
  const _BibleDownloadCard({required this.manager, required this.onRetry});

  final BibleDownloadManager manager;
  final VoidCallback onRetry;

  String get _status {
    if (manager.running) {
      final name = manager.activeTranslationName;
      if (name != null) {
        return 'Downloading $name… ${(manager.activeProgress * 100).round()}%';
      }
      return 'Checking your offline library…';
    }
    final failed = manager.failedTranslationIds.length;
    if (failed > 0) {
      return '$failed ${failed == 1 ? 'translation needs' : 'translations need'} another attempt.';
    }
    return manager.message ??
        'Available translations download quietly when you are online.';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: colors.primaryContainer,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(
                    Icons.cloud_download_outlined,
                    size: 19,
                    color: colors.primary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Offline downloads',
                        style: Theme.of(context).textTheme.titleSmall,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _status,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: colors.onSurfaceVariant,
                          height: 1.45,
                        ),
                      ),
                    ],
                  ),
                ),
                if (manager.running)
                  SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.4,
                      value: manager.activeTranslationName == null
                          ? null
                          : manager.activeProgress,
                    ),
                  )
                else if (manager.failedTranslationIds.isNotEmpty)
                  IconButton(
                    tooltip: 'Retry failed downloads',
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                  ),
              ],
            ),
            if (manager.running && manager.activeTranslationName != null) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(20),
                child: LinearProgressIndicator(
                  value: manager.activeProgress,
                  minHeight: 5,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                manager.total > 0
                    ? '${manager.completed} of ${manager.total} translations ready'
                    : 'Preparing translations',
                style: Theme.of(context).textTheme.labelSmall
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ],
            const SizedBox(height: 4),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: manager.autoDownloadEnabled,
              onChanged: (value) => manager.setAutoDownloadEnabled(value),
              title: Text(
                'Download automatically',
                style: Theme.of(context).textTheme.bodyMedium
                    ?.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
            SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              value: manager.wifiOnly,
              onChanged: manager.autoDownloadEnabled
                  ? (value) => manager.setWifiOnly(value)
                  : null,
              title: Text(
                'Wi-Fi only',
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                  color: manager.autoDownloadEnabled
                      ? colors.onSurface
                      : colors.onSurfaceVariant,
                ),
              ),
              subtitle: Text(
                'Protect mobile data on phones and tablets',
                style: Theme.of(context).textTheme.bodySmall
                    ?.copyWith(color: colors.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ErrorCard extends StatelessWidget {
  const _ErrorCard({required this.message, required this.onRetry});
  final String message;
  final VoidCallback onRetry;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(18),
        child: Column(
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: colors.errorContainer,
                borderRadius: BorderRadius.circular(17),
              ),
              child: Icon(
                Icons.cloud_off_rounded,
                size: 26,
                color: colors.onErrorContainer,
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'Could not load the Bible library',
              style: Theme.of(context).textTheme.titleSmall,
            ),
            const SizedBox(height: 6),
            Text(
              message,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodySmall
                  ?.copyWith(color: colors.onSurfaceVariant, height: 1.5),
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: onRetry,
              icon: const Icon(Icons.refresh_rounded, size: 18),
              label: const Text('Try again'),
            ),
          ],
        ),
      ),
    );
  }
}
