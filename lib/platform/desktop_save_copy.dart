import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Saves to the real system Downloads/Navo directory. The macOS target needs
/// the Downloads Folder sandbox entitlement; Windows resolves a Known Folder.
Future<String> saveToDesktopDownloads(
  File source,
  String fileName, {
  Directory? downloadsDirectory,
}) async {
  if (fileName.isEmpty ||
      fileName == '.' ||
      fileName == '..' ||
      fileName.contains('/') ||
      fileName.contains('\\')) {
    throw ArgumentError.value(fileName, 'fileName', 'Unsafe file name');
  }
  final downloads = downloadsDirectory ?? await getDownloadsDirectory();
  if (downloads == null) {
    throw const FileSystemException('System Downloads folder unavailable');
  }
  final folder = Directory('${downloads.path}${Platform.pathSeparator}Navo');
  await folder.create(recursive: true);
  final compound = RegExp(
    r'\.tar\.(?:gz|bz2|xz|zst)$',
    caseSensitive: false,
  ).firstMatch(fileName);
  final dot = compound?.start ?? fileName.lastIndexOf('.');
  final stem = dot > 0 ? fileName.substring(0, dot) : fileName;
  final extension = dot > 0 ? fileName.substring(dot) : '';
  for (var index = 0; index < 10000; index++) {
    final numbered = index == 0 ? fileName : '$stem ($index)$extension';
    final target = File('${folder.path}${Platform.pathSeparator}$numbered');
    if (await target.exists()) continue;
    try {
      await target.create(exclusive: true);
    } on FileSystemException {
      if (await target.exists()) continue;
      rethrow;
    }
    try {
      await copyToSelectedDesktopFile(source, target.path);
      return target.path;
    } catch (_) {
      if (await target.exists()) await target.delete();
      rethrow;
    }
  }
  throw const FileSystemException('Too many files with the same name');
}

/// Copies a completed download to the path confirmed by the system save panel.
/// A macOS sandbox grants access to that file, not to arbitrary sibling paths.
Future<void> copyToSelectedDesktopFile(
  File source,
  String destination, {
  bool? macOS,
}) async {
  final target = File(destination);
  if (await target.exists() &&
      await FileSystemEntity.identical(source.path, destination)) {
    return;
  }
  final sourceSize = await source.length();
  if (macOS ?? Platform.isMacOS) {
    final backupDirectory = await Directory.systemTemp.createTemp('navo-save-');
    final backup = File('${backupDirectory.path}/original');
    final existed = await target.exists();
    try {
      if (existed) await target.copy(backup.path);
      await source.copy(destination);
      if (await target.length() != sourceSize) {
        throw const FileSystemException('Incomplete saved file');
      }
    } catch (_) {
      if (existed && await backup.exists()) {
        await backup.copy(destination);
      } else if (!existed && await target.exists()) {
        await target.delete();
      }
      rethrow;
    } finally {
      try {
        await backupDirectory.delete(recursive: true);
      } on FileSystemException {
        // Cleanup must not turn a verified save into a reported failure.
      }
    }
    return;
  }

  // Windows: keep the incomplete copy out of the chosen filename, and do not
  // touch any pre-existing .navo-part file that belongs to the user.
  final nonce = '$pid-${DateTime.now().microsecondsSinceEpoch}';
  final partial = File('$destination.navo-part-$nonce');
  final backup = File('$destination.navo-backup-$nonce');
  var backedUp = false;
  try {
    await source.copy(partial.path);
    if (await partial.length() != sourceSize) {
      throw const FileSystemException('Incomplete saved file');
    }
    if (await target.exists()) {
      await target.rename(backup.path);
      backedUp = true;
    }
    await partial.rename(destination);
    if (backedUp) await backup.delete();
  } catch (_) {
    if (backedUp && await backup.exists()) {
      if (await target.exists()) await target.delete();
      await backup.rename(destination);
    }
    rethrow;
  } finally {
    try {
      if (await partial.exists()) await partial.delete();
    } on FileSystemException {
      // Do not mask the result of saving the selected file.
    }
  }
}
