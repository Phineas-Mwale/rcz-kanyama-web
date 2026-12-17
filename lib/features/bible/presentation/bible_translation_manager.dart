import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../../theme/app_theme.dart';
import '../bible_service.dart';
import '../data/bible_catalog_service.dart';
import '../data/bible_download_manager.dart';
import '../data/bundled_niv.dart';
import '../domain/bible_models.dart';

/// Opens the in-reader translation manager. Returns the translation the person
/// chose to read (or null when the sheet was dismissed).
Future<BibleTranslationManifest?> showBibleTranslationManager({
  required BuildContext context,
  required BibleService service,
  required String activeTranslationId,
}) {
  return showModalBottomSheet<BibleTranslationManifest>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    useSafeArea: true,
    builder: (context) => FractionallySizedBox(
      heightFactor: .92,
      child: BibleTranslationManagerSheet(
        service: service,
        activeTranslationId: activeTranslationId,
      ),
    ),
  );
}

class BibleTranslationManagerSheet extends StatefulWidget {
  const BibleTranslationManagerSheet({
    required this.service,
    required this.activeTranslationId,
    super.key,
  });

  final BibleService service;
  final String activeTranslationId;

  @override
  State<BibleTranslationManagerSheet> createState() =>
      _BibleTranslationManagerSheetState();
}

class _BibleTranslationManagerSheetState
    extends State<BibleTranslationManagerSheet> {
  final Map<String, BibleTranslationManifest> _installed = {};
  List<String> _installedIds = const [];
  List<BibleCatalogTranslation> _catalog = const [];
  bool _loadingLocal = true;
  bool _loadingCatalog = true;
  String? _localError;
  String? _installingId;
  double _progress = 0;
  BibleDownloadManager? _downloads;
  int _lastCompleted = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_refreshAll());
    unawaited(_attachDownloadManager());
  }

  @override
  void dispose() {
    _downloads?.removeListener(_onDownloadsChanged);
    super.dispose();
  }

  Future<void> _attachDownloadManager() async {
    try {
      final preferences = await SharedPreferences.getInstance();
      final manager = await BibleDownloadManager.create(
        client: Supabase.instance.client,
        preferences: preferences,
      );
      if (!mounted) return;
      manager.addListener(_onDownloadsChanged);
      setState(() => _downloads = manager);
    } catch (error) {
      debugPrint('Translation manager could not read download status: $error');
    }
  }

  void _onDownloadsChanged() {
    if (!mounted) return;
    final manager = _downloads;
    if (manager != null &&
        manager.completed != _lastCompleted &&
        !manager.running) {
      _lastCompleted = manager.completed;
      unawaited(_loadLocal());
    }
    setState(() {});
  }

  Future<void> _refreshAll() async {
    await Future.wait<void>([_loadLocal(), _loadCatalog()]);
  }

  Future<void> _loadLocal() async {
    if (mounted) setState(() => _localError = null);
    try {
      var ids = await widget.service.store.installedTranslationIds();
      if (!ids.contains(BundledNiv.translationId)) {
        try {
          await BundledNiv.ensureInstalled(widget.service.store);
          widget.service.repository.clearCache();
          ids = await widget.service.store.installedTranslationIds();
        } catch (error) {
          debugPrint('Bundled NIV could not be restored: $error');
        }
      }
      final manifests = <String, BibleTranslationManifest>{};
      for (final id in ids) {
        try {
          manifests[id] = await widget.service.repository.translation(id);
        } catch (error) {
          debugPrint('Installed translation $id could not be read: $error');
        }
      }
      if (!mounted) return;
      setState(() {
        _installedIds = ids;
        _installed
          ..clear()
          ..addAll(manifests);
        _loadingLocal = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingLocal = false;
        _localError =
            'Downloaded translations could not be read on this device.';
      });
    }
  }

  Future<void> _loadCatalog() async {
    if (mounted) setState(() => _loadingCatalog = true);
    try {
      final translations = await widget.service.catalog.fetchCatalog();
      if (!mounted) return;
      setState(() {
        _catalog = translations
            .where(
              (translation) =>
                  translation.isAvailable &&
                  translation.id != BundledNiv.translationId,
            )
            .toList(growable: false);
        _loadingCatalog = false;
      });
    } catch (_) {
      // Offline is expected. Installed translations remain fully usable.
      if (!mounted) return;
      setState(() => _loadingCatalog = false);
    }
  }

  Future<void> _install(BibleCatalogTranslation translation) async {
    if (_installingId != null || (_downloads?.running ?? false)) {
      _showMessage('A Bible download is already in progress.');
      return;
    }
    final path = translation.packagePath;
    final sha = translation.sha256;
    if (!translation.isAvailable || path == null || sha == null) return;
    setState(() {
      _installingId = translation.id;
      _progress = 0;
    });
    try {
      await widget.service.installer.install(
        translationId: translation.id,
        packageUrl: path,
        expectedSha256: sha,
        onProgress: (value) {
          if (mounted) setState(() => _progress = value);
        },
      );
      widget.service.repository.clearCache();
      await _downloads?.allowAutomaticDownload(translation.id);
      await _loadLocal();
      if (!mounted) return;
      setState(() => _installingId = null);
      _showMessage('${translation.shortName} is ready for offline reading.');
    } catch (error) {
      debugPrint('Bible translation install failed: $error');
      if (!mounted) return;
      setState(() => _installingId = null);
      _showMessage(
        'The download could not be completed. Check your connection and free '
        'storage, then try again.',
      );
    }
  }

  Future<void> _remove(BibleTranslationManifest manifest) async {
    if (manifest.id == BundledNiv.translationId) {
      _showMessage('The NIV is bundled with the app and cannot be removed.');
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Remove ${manifest.shortName}?'),
        content: const Text(
          'This downloaded translation will be removed from the device. You '
          'can download it again later.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.service.installer.uninstall(manifest.id);
      widget.service.repository.clearCache();
      await _downloads?.skipAutomaticDownload(manifest.id);
      await _loadLocal();
      _showMessage('${manifest.shortName} was removed from this device.');
    } catch (error) {
      debugPrint('Bible translation removal failed: $error');
      _showMessage('The translation could not be removed. Please try again.');
    }
  }

  void _showMessage(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final installed = _installed.values.toList(growable: false)
      ..sort((a, b) {
        final active = widget.activeTranslationId;
        if (a.id == active) return -1;
        if (b.id == active) return 1;
        if (a.id == BundledNiv.translationId) return -1;
        if (b.id == BundledNiv.translationId) return 1;
        return a.name.compareTo(b.name);
      });
    final downloadable = _catalog
        .where((translation) => !_installedIds.contains(translation.id))
        .toList(growable: false);

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 12, 8),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Translations',
                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.w900),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Switch, download or remove offline Bibles.',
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
          child: RefreshIndicator(
            onRefresh: _refreshAll,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(
                parent: BouncingScrollPhysics(),
              ),
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 28),
              children: [
                _sectionLabel(context, 'INSTALLED • READ OFFLINE'),
                if (_loadingLocal)
                  const Padding(
                    padding: EdgeInsets.all(24),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (_localError != null)
                  _ManagerNotice(
                    icon: Icons.sd_card_alert_outlined,
                    title: 'Library unavailable',
                    message: _localError!,
                  )
                else
                  ...installed.map(
                    (manifest) => _InstalledTranslationCard(
                      manifest: manifest,
                      active: manifest.id == widget.activeTranslationId,
                      bundled: manifest.id == BundledNiv.translationId,
                      onSwitch: () => Navigator.pop(context, manifest),
                      onRemove: () => unawaited(_remove(manifest)),
                    ),
                  ),
                if (_downloads?.running ?? false) ...[
                  const SizedBox(height: 10),
                  _ManagerNotice(
                    icon: Icons.cloud_download_outlined,
                    title:
                        'Downloading ${_downloads!.activeTranslationName ?? 'translation'}',
                    message:
                        '${(_downloads!.activeProgress * 100).round()}% complete',
                  ),
                ],
                const SizedBox(height: 18),
                _sectionLabel(context, 'DOWNLOAD MORE'),
                if (_loadingCatalog)
                  const Padding(
                    padding: EdgeInsets.all(20),
                    child: Center(
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2.4),
                      ),
                    ),
                  )
                else if (downloadable.isEmpty)
                  _ManagerNotice(
                    icon: Icons.check_circle_outline_rounded,
                    title: _catalog.isEmpty
                        ? 'You are offline'
                        : 'Everything available is installed',
                    message: _catalog.isEmpty
                        ? 'The bundled NIV and your downloaded translations keep working without the internet.'
                        : 'More translations will appear here when the catalogue is updated.',
                  )
                else
                  ...downloadable.map(
                    (translation) => _DownloadableTranslationCard(
                      translation: translation,
                      installing: _installingId == translation.id,
                      progress: _installingId == translation.id
                          ? _progress
                          : _downloads?.activeTranslationId == translation.id
                          ? _downloads!.activeProgress
                          : 0,
                      onDownload: () => unawaited(_install(translation)),
                    ),
                  ),
                const SizedBox(height: 16),
                Text(
                  'The NIV is bundled with this app and always available '
                  'offline. Downloaded translations are stored only on this '
                  'device. Source and attribution notices are retained with '
                  'each package.',
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colors.onSurfaceVariant, height: 1.5),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _sectionLabel(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.fromLTRB(2, 10, 2, 10),
    child: Text(
      text,
      style: Theme.of(context).textTheme.labelSmall?.copyWith(
        letterSpacing: 1.4,
        fontWeight: FontWeight.w900,
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
  );
}

class _InstalledTranslationCard extends StatelessWidget {
  const _InstalledTranslationCard({
    required this.manifest,
    required this.active,
    required this.bundled,
    required this.onSwitch,
    required this.onRemove,
  });

  final BibleTranslationManifest manifest;
  final bool active;
  final bool bundled;
  final VoidCallback onSwitch;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: active ? null : onSwitch,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
          child: Row(
            children: [
              _TranslationBadge(
                shortName: manifest.shortName,
                bundled: bundled,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      manifest.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      '${manifest.shortName} • ${manifest.languageName} • Offline',
                      style: Theme.of(context).textTheme.bodySmall
                          ?.copyWith(color: colors.onSurfaceVariant),
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        if (active)
                          _Pill(
                            label: 'READING NOW',
                            color: colors.primary,
                            background: colors.primaryContainer,
                          )
                        else
                          _Pill(
                            label: bundled ? 'BUNDLED' : 'INSTALLED',
                            color: colors.onSurfaceVariant,
                            background: colors.surfaceContainerHighest,
                          ),
                        if (!active) ...[
                          const SizedBox(width: 8),
                          Text(
                            'Tap to switch',
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(color: colors.onSurfaceVariant),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
              if (!bundled)
                PopupMenuButton<String>(
                  tooltip: 'Translation options',
                  onSelected: (value) {
                    if (value == 'remove') onRemove();
                  },
                  itemBuilder: (context) => const [
                    PopupMenuItem(
                      value: 'remove',
                      child: Text('Remove download'),
                    ),
                  ],
                )
              else
                const Padding(
                  padding: EdgeInsets.only(left: 4, right: 6),
                  child: Icon(Icons.lock_rounded, size: 18),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DownloadableTranslationCard extends StatelessWidget {
  const _DownloadableTranslationCard({
    required this.translation,
    required this.installing,
    required this.progress,
    required this.onDownload,
  });

  final BibleCatalogTranslation translation;
  final bool installing;
  final double progress;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final size = translation.packageBytes;
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                _TranslationBadge(shortName: translation.shortName),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        translation.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        '${translation.shortName} • ${translation.languageCode.toUpperCase()}${size == null ? '' : ' • ${(size / (1024 * 1024)).toStringAsFixed(1)} MB'}',
                        style: Theme.of(context).textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                if (!installing)
                  FilledButton.tonalIcon(
                    onPressed: onDownload,
                    icon: const Icon(Icons.download_rounded, size: 17),
                    label: const Text('Download'),
                  ),
              ],
            ),
            if (installing) ...[
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(99),
                child: LinearProgressIndicator(value: progress, minHeight: 6),
              ),
              const SizedBox(height: 6),
              Text(
                'Preparing your Bible… ${(progress * 100).round()}%',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TranslationBadge extends StatelessWidget {
  const _TranslationBadge({required this.shortName, this.bundled = false});

  final String shortName;
  final bool bundled;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final label = shortName.length > 3
        ? shortName.substring(0, 3).toUpperCase()
        : shortName.toUpperCase();
    return Container(
      width: 46,
      height: 52,
      decoration: BoxDecoration(
        color: bundled ? colors.primary : colors.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(13),
      ),
      alignment: Alignment.center,
      child: Text(
        label,
        style: TextStyle(
          color: bundled ? colors.onPrimary : colors.onSurfaceVariant,
          fontSize: 12,
          fontWeight: FontWeight.w900,
        ),
      ),
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({
    required this.label,
    required this.color,
    required this.background,
  });

  final String label;
  final Color color;
  final Color background;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
    decoration: BoxDecoration(
      color: background,
      borderRadius: BorderRadius.circular(99),
    ),
    child: Text(
      label,
      style: TextStyle(
        color: color,
        fontSize: 9,
        letterSpacing: .8,
        fontWeight: FontWeight.w900,
      ),
    ),
  );
}

class _ManagerNotice extends StatelessWidget {
  const _ManagerNotice({
    required this.icon,
    required this.title,
    required this.message,
  });

  final IconData icon;
  final String title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadii.card),
        border: Border.all(color: colors.outlineVariant),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: colors.primary),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.w800),
                ),
                const SizedBox(height: 3),
                Text(
                  message,
                  style: Theme.of(context).textTheme.bodySmall
                      ?.copyWith(color: colors.onSurfaceVariant, height: 1.45),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
