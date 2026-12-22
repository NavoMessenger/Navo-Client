import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Use exclusively with the path returned by a video-note camera capture.
/// The circular export has its own file and never needs the raw input again.
Future<T> withVideoNoteCapture<T>(
  String path,
  Future<T> Function() encode, {
  String? operatingSystem,
  Directory? temporaryDirectory,
}) async {
  try {
    return await encode();
  } finally {
    try {
      await _removeCameraInput(
        File(path),
        operatingSystem ?? Platform.operatingSystem,
        temporaryDirectory,
      );
    } catch (_) {
      // Cleanup must not mask the encoder result or an earlier cancellation.
    }
  }
}

Future<void> _removeCameraInput(
  File file,
  String platform,
  Directory? temporaryDirectory,
) async {
  if (!file.isAbsolute) return;
  final name = file.uri.pathSegments.last;
  final cameraName = switch (platform) {
    'macos' || 'windows' => RegExp(r'^camera_desktop_video_[0-9]+\.mp4$'),
    'ios' => RegExp(
      r'^image_picker_[^/\\]+\.(mov|mp4|m4v)$',
      caseSensitive: false,
    ),
    // ImagePickerDelegate calls File.createTempFile(UUID, ".mp4", cache).
    'android' => RegExp(
      r'^[a-f0-9]{8}-(?:[a-f0-9]{4}-){3}[a-f0-9]{12}[0-9]*\.mp4$',
    ),
    _ => null,
  };
  if (cameraName == null || !cameraName.hasMatch(name)) return;
  final root =
      temporaryDirectory ??
      (platform == 'android'
          ? await getTemporaryDirectory()
          : Directory.systemTemp);
  if (await FileSystemEntity.type(file.parent.path, followLinks: false) !=
          FileSystemEntityType.directory ||
      !await FileSystemEntity.identical(file.parent.path, root.path) ||
      await FileSystemEntity.type(file.path, followLinks: false) !=
          FileSystemEntityType.file) {
    return;
  }
  await file.delete();
}
