import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart' show AssetBundle, rootBundle;

import 'bible_local_store.dart';

/// The offline NIV shipped inside the app binary.
///
/// The asset is a zip in the same manifest/`books/{bookId}/{chapter}.json`
/// layout as downloadable translations. On first open it is imported into the
/// local Sembast/IndexedDB library so the rest of the app keeps using one
/// offline storage format and works without any network call.
class BundledNiv {
  const BundledNiv._();

  static const String translationId = 'niv';
  static const String assetPath = 'assets/bibles/niv.zip';
  static const int expectedBooks = 66;
  static const int expectedChapters = 1189;
  static const int expectedVerses = 31103;

  /// Installs the bundled NIV if it is missing or damaged. Returns `true` when
  /// the asset was (re)written into the local store.
  static Future<bool> ensureInstalled(
    BibleLocalStore store, {
    AssetBundle? bundle,
  }) async {
    if (await store.isTranslationInstalled(translationId)) {
      try {
        final manifestJson = await store.readManifestJson(translationId);
        final decoded = jsonDecode(manifestJson) as Map<String, dynamic>;
        final translation = decoded['translation'] as Map<String, dynamic>?;
        if (decoded['schemaVersion'] == 1 &&
            translation?['id'] == translationId) {
          return false;
        }
      } catch (_) {
        // Damaged manifest: reinstall from the bundled asset below.
      }
    }

    final data = await (bundle ?? rootBundle).load(assetPath);
    final bytes = data.buffer.asUint8List(
      data.offsetInBytes,
      data.lengthInBytes,
    );
    final files = decodePackage(bytes);
    await store.installFiles(translationId, files);
    return true;
  }

  /// Validates and decodes the bundled archive into relative path -> text.
  static Map<String, String> decodePackage(List<int> bytes) {
    final archive = ZipDecoder().decodeBytes(bytes, verify: true);
    if (archive.files.length > 2500) {
      throw const FormatException(
        'The bundled Bible package has too many files.',
      );
    }
    final files = <String, String>{};
    var expandedBytes = 0;
    for (final entry in archive.files) {
      if (!entry.isFile) continue;
      final path = _safeRelativePath(entry.name);
      if (path == null) continue;
      final content = entry.content;
      final data = content is List<int>
          ? content
          : List<int>.from(content as Iterable);
      expandedBytes += data.length;
      if (expandedBytes > 25 * 1024 * 1024) {
        throw const FormatException('The bundled Bible package is too large.');
      }
      if (path.endsWith('.json') || path.endsWith('.txt')) {
        files[path] = utf8.decode(data, allowMalformed: false);
      }
    }

    final manifestJson = files['manifest.json'];
    if (manifestJson == null) {
      throw const FormatException('The bundled Bible has no manifest.json.');
    }
    final decoded = jsonDecode(manifestJson) as Map<String, dynamic>;
    final translation = decoded['translation'] as Map<String, dynamic>?;
    if (decoded['schemaVersion'] != 1 || translation?['id'] != translationId) {
      throw const FormatException('The bundled Bible manifest is invalid.');
    }
    if (!files.keys.any((path) => path.startsWith('books/'))) {
      throw const FormatException('The bundled Bible has no chapter files.');
    }
    return files;
  }

  static String? _safeRelativePath(String input) {
    final normalized = input.replaceAll('\\', '/');
    if (normalized.startsWith('/') || normalized.contains(':')) return null;
    final parts = normalized.split('/');
    if (parts.any((part) => part == '..' || part.isEmpty || part == '.')) {
      return null;
    }
    return normalized;
  }
}
