//
//  resolve_downloaded_path.dart
//
//  Shared local-path resolution for completed downloads: hint → cache → getFile.
//

import 'dart:io';

import 'package:flutter/foundation.dart';

import '../tdlib/td_image_loader.dart';

/// Resolves an on-disk path for a TDLib [fileId] without starting a download.
///
/// Order: [hintPath] (if it still exists) → [TdFileCenter.cachedPath] →
/// [TdFileCenter.existingLocalPath] (`getFile` only).
///
/// Prefer this for open / reveal so the UI cannot hang on `downloadFile`.
Future<String?> resolveExistingDownloadedPath({
  required int fileId,
  int? accountSlot,
  String? hintPath,
  bool Function(String path)? pathExists,
}) async {
  if (kIsWeb || fileId == 0) return null;
  final exists = pathExists ?? _defaultPathExists;

  final hint = hintPath?.trim();
  if (hint != null && hint.isNotEmpty && exists(hint)) {
    return hint;
  }

  final cached = TdFileCenter.shared.cachedPath(
    fileId,
    accountSlot: accountSlot,
  );
  if (cached != null && cached.isNotEmpty) return cached;

  final fetched = await TdFileCenter.shared.existingLocalPath(
    fileId,
    accountSlot: accountSlot,
  );
  if (fetched != null && fetched.isNotEmpty && exists(fetched)) {
    return fetched;
  }
  return null;
}

/// Resolves a path, downloading via [TdFileCenter.path] if needed.
///
/// Prefer [resolveExistingDownloadedPath] for open/reveal actions.
Future<String?> resolveDownloadedPath({
  required int fileId,
  int? accountSlot,
  String? hintPath,
  bool Function(String path)? pathExists,
}) async {
  final existing = await resolveExistingDownloadedPath(
    fileId: fileId,
    accountSlot: accountSlot,
    hintPath: hintPath,
    pathExists: pathExists,
  );
  if (existing != null) return existing;
  if (kIsWeb || fileId == 0) return null;
  final exists = pathExists ?? _defaultPathExists;
  final fetched = await TdFileCenter.shared.path(
    fileId,
    accountSlot: accountSlot,
  );
  if (fetched != null && fetched.isNotEmpty && exists(fetched)) {
    return fetched;
  }
  return null;
}

/// Returns `['/select,', normalizedPath]` so Explorer selects the file.
///
/// Quoting the whole `/select,"path"` as a single argv element is a common
/// failure mode (quotes become literal).
List<String> windowsExplorerSelectArgs(String path) {
  final normalized = path.replaceAll('/', '\\');
  return ['/select,', normalized];
}

bool _defaultPathExists(String path) {
  try {
    return File(path).existsSync();
  } catch (_) {
    return false;
  }
}
