import '../outgoing_media_files.dart';

/// Compatibility entry point for picker exports. Ownership is shared with
/// edited photos, clipboard inputs, compressed outputs and cancelled uploads.
abstract final class LivePhotoFiles {
  static bool owns(String path) => OutgoingMediaFiles.owns(path);
  static void register(String path) => OutgoingMediaFiles.register(path);
  static Future<void> release(String path) => OutgoingMediaFiles.release(path);
}
