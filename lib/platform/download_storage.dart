import 'package:flutter/services.dart';

const _channel = MethodChannel('navo/download_storage');

/// Returns free bytes on the volume that will receive the file. A null result
/// means the platform cannot provide a reliable preflight value; callers must
/// still handle ENOSPC while copying.
Future<int?> availableDownloadStorageBytes({String? path}) async {
  try {
    return await _channel.invokeMethod<int>('availableBytes', {
      if (path != null && path.isNotEmpty) 'path': path,
    });
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

Future<bool> hasDownloadStorageCapacity(
  int expectedBytes, {
  String? path,
  int reserveBytes = 16 * 1024 * 1024,
}) async {
  if (expectedBytes <= 0) return true;
  final available = await availableDownloadStorageBytes(path: path);
  if (available == null) return true;
  return available >= expectedBytes + reserveBytes;
}

Future<void> excludeDownloadPathFromBackup(String path) async {
  try {
    await _channel.invokeMethod<void>('excludeFromBackup', {'path': path});
  } on MissingPluginException {
    // Only Apple platforms need this attribute.
  } on PlatformException {
    // A failed exclusion must not make downloads unusable.
  }
}
