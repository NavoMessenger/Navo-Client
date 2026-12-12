import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../theme/theme_controller.dart';

class PlusLegacyCleanup {
  static Future<void> run(ThemeController theme) async {
    try {
      final root = await getApplicationSupportDirectory();
      final original = theme.customWallpaperPath;
      await clean(root, original, (path) async {
        if (theme.customWallpaperPath != original) return false;
        theme.useCustomWallpaper(
          path,
          blur: theme.wallpaperBlur,
          isMoving: theme.wallpaperIsMoving,
        );
        return true;
      });
    } catch (_) {
      // Retrying on the next launch is safer than losing the selected image.
    }
  }

  static Future<void> clean(
    Directory root,
    String selected,
    Future<bool> Function(String) apply,
  ) async {
    final entries = await root.list(followLinks: false).toList();
    final legacy = entries.whereType<File>().where((file) {
      final name = file.uri.pathSegments.last;
      return name.startsWith('plus-wallpaper-') && name.endsWith('.png');
    }).toList();
    for (final file in legacy) {
      if (file.path == selected) {
        final folder = await root.createTemp('wallpaper-');
        final replacement = File('${folder.path}/image.png');
        await file.copy(replacement.path);
        if (!await apply(replacement.path)) {
          await replacement.delete();
          continue;
        }
        // Keep this render's old source until the next launch; the new path is
        // now persisted, so the next pass can remove it without a blank frame.
        continue;
      }
      await file.delete();
    }
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final file = File('${root.path}/navo_plus.sqlite$suffix');
      if (await file.exists()) await file.delete();
    }
  }
}
