import 'dart:convert';

import '../l10n/app_localizations.dart';
import 'file_name_extension.dart';

enum DownloadNameOrigin { original, generated, legacy }

class ResolvedDownloadName {
  const ResolvedDownloadName(this.fileName, this.origin, this.originalFileName);
  final String fileName;
  final DownloadNameOrigin origin;
  final String? originalFileName;
}

/// The timestamp is chosen once by the caller and persisted with the result.
ResolvedDownloadName resolveDownloadName({
  String? originalFileName,
  String? mimeType,
  String kind = 'document',
  DateTime? date,
}) {
  final original = originalFileName?.trim();
  if (original != null && original.isNotEmpty) {
    return ResolvedDownloadName(
      sanitizeExportFileName(ensureFileNameExtension(original, mimeType)),
      DownloadNameOrigin.original,
      original,
    );
  }
  final key = switch (kind) {
    'photo' || 'wallpaper' => AppStringKeys.sharedMediaPhotos,
    'video' || 'animation' => AppStringKeys.sharedMediaVideos,
    'audio' => AppStringKeys.composerAudio,
    'voice' => AppStringKeys.sharedMediaVoice,
    _ => AppStringKeys.profileDetailMediaFiles,
  };
  final instant = (date ?? DateTime.now()).toLocal();
  String two(int v) => v.toString().padLeft(2, '0');
  final base =
      '${AppStrings.t(key)}_${instant.year}-${two(instant.month)}-'
      '${two(instant.day)}_${two(instant.hour)}${two(instant.minute)}${two(instant.second)}';
  final mime =
      mimeType ??
      switch (kind) {
        'photo' || 'wallpaper' => 'image/jpeg',
        'video' || 'animation' => 'video/mp4',
        'voice' => 'audio/ogg',
        'audio' => 'audio/mpeg',
        _ => null,
      };
  return ResolvedDownloadName(
    sanitizeExportFileName(ensureFileNameExtension(base, mime)),
    DownloadNameOrigin.generated,
    null,
  );
}

/// Produces a single safe display name for save panels and exported files.
/// Telegram filenames are untrusted and may contain separators or Windows
/// device names even when Navo is running on another platform.
String sanitizeExportFileName(String? value, {String fallback = 'file'}) {
  var name = (value ?? '').trim().replaceAll(
    RegExp(r'[\\/:*?"<>|\x00-\x1F]'),
    '_',
  );
  name = name.replaceAll(RegExp(r'[. ]+$'), '').trim();
  if (name.isEmpty || name == '.' || name == '..') name = fallback;
  const reserved = {
    'con',
    'prn',
    'aux',
    'nul',
    'com1',
    'com2',
    'com3',
    'com4',
    'com5',
    'com6',
    'com7',
    'com8',
    'com9',
    'lpt1',
    'lpt2',
    'lpt3',
    'lpt4',
    'lpt5',
    'lpt6',
    'lpt7',
    'lpt8',
    'lpt9',
  };
  final stem = name.split('.').first.trim().toLowerCase();
  if (reserved.contains(stem)) name = '_$name';
  final dot = name.lastIndexOf('.');
  final compound = RegExp(
    r'\.tar\.(?:gz|bz2|xz|zst)$',
    caseSensitive: false,
  ).firstMatch(name);
  final suffixStart = compound?.start ?? dot;
  final suffix =
      suffixStart > 0 && utf8.encode(name.substring(suffixStart)).length < 64
      ? name.substring(suffixStart)
      : '';
  if (utf8.encode(name).length > 240) {
    final stem = suffix.isEmpty ? name : name.substring(0, suffixStart);
    final budget = 240 - utf8.encode(suffix).length;
    final runes = <int>[];
    var size = 0;
    for (final rune in stem.runes) {
      final bytes = utf8.encode(String.fromCharCode(rune)).length;
      if (size + bytes > budget) break;
      runes.add(rune);
      size += bytes;
    }
    name = '${String.fromCharCodes(runes)}$suffix';
  }
  return name;
}

/// A content/Photos identifier is not a basename. Old file destinations can be
/// shown without touching or renaming the exported resource.
String? exportedNameFromLocation(String? location) {
  if (location == null || location.isEmpty) return null;
  if (RegExp(r'^[A-Za-z]:[\\/]').hasMatch(location) ||
      location.startsWith(r'\\')) {
    final name = location.replaceAll('\\', '/').split('/').last;
    return name.isEmpty ? null : name;
  }
  final uri = Uri.tryParse(location);
  if (uri == null || (uri.hasScheme && uri.scheme != 'file')) return null;
  final segments = uri.pathSegments;
  return segments.isEmpty || segments.last.isEmpty ? null : segments.last;
}
