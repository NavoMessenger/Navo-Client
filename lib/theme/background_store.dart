//
//  background_store.dart
//
//  TDLib chat backgrounds: list installed, search by name (t.me/bg/...),
//  set default, and upload a local photo as wallpaper.
//

import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';

class TdBackground {
  TdBackground({
    required this.id,
    required this.name,
    required this.isDark,
    required this.isDefault,
    this.documentFileId,
    this.thumbnailFileId,
    this.type,
    this.fills = const <int>[],
    this.isPattern = false,
    this.isBlurred = false,
    this.isInverted = false,
    this.isMoving = false,
    this.intensity = 50,
    this.rotationAngle = 0,
  });

  final int id;
  final String name;
  final bool isDark;
  final bool isDefault;
  final int? documentFileId;
  final int? thumbnailFileId;
  final String? type;
  final List<int> fills;
  final bool isPattern;
  final bool isBlurred;
  final bool isInverted;
  final bool isMoving;
  final int intensity;

  /// Clockwise degrees for two-color gradients; 0–359, typically 45° steps.
  final int rotationAngle;

  bool get hasImage => documentFileId != null && documentFileId! > 0;
  bool get hasFill => fills.isNotEmpty;

  static TdBackground? fromJson(Map<String, dynamic>? json) {
    if (json == null || json.type != 'background') return null;
    final id = json.int64('id');
    if (id == null) return null;

    final document = json.obj('document');
    final docFile = document?.obj('document');
    final thumb = document?.obj('thumbnail')?.obj('file');

    final type = json.obj('type');
    final typeName = type?.type;
    var fills = <int>[];
    var isPattern = false;
    var isBlurred = false;
    var isInverted = false;
    var isMoving = false;
    var intensity = 50;
    var rotationAngle = 0;

    switch (typeName) {
      case 'backgroundTypeFill':
        final parsed = parseFill(type?.obj('fill'));
        fills = parsed.colors;
        rotationAngle = parsed.rotation;
      case 'backgroundTypeWallpaper':
        isBlurred = type?.boolean('is_blurred') ?? false;
        isMoving = type?.boolean('is_moving') ?? false;
      case 'backgroundTypePattern':
        isPattern = true;
        final parsed = parseFill(type?.obj('fill'));
        fills = parsed.colors;
        rotationAngle = parsed.rotation;
        intensity = type?.integer('intensity') ?? 50;
        isInverted = type?.boolean('is_inverted') ?? false;
        isMoving = type?.boolean('is_moving') ?? false;
        isBlurred = false;
      default:
        break;
    }

    return TdBackground(
      id: id,
      name: json.str('name') ?? '',
      isDark: json.boolean('is_dark') ?? false,
      isDefault: json.boolean('is_default') ?? false,
      documentFileId: docFile?.int64('id') ?? docFile?.integer('id'),
      thumbnailFileId: thumb?.int64('id') ?? thumb?.integer('id'),
      type: typeName,
      fills: fills,
      isPattern: isPattern,
      isBlurred: isBlurred,
      isInverted: isInverted,
      isMoving: isMoving,
      intensity: intensity,
      rotationAngle: rotationAngle,
    );
  }

  static ({List<int> colors, int rotation}) parseFill(
    Map<String, dynamic>? fill,
  ) {
    if (fill == null) return (colors: const <int>[], rotation: 0);
    switch (fill.type) {
      case 'backgroundFillSolid':
        final color = fill.integer('color');
        return (colors: color == null ? const <int>[] : [color], rotation: 0);
      case 'backgroundFillGradient':
        final top = fill.integer('top_color');
        final bottom = fill.integer('bottom_color');
        final rotation = fill.integer('rotation_angle') ?? 0;
        return (
          colors: [if (top != null) top, if (bottom != null) bottom],
          rotation: ((rotation % 360) + 360) % 360,
        );
      case 'backgroundFillFreeformGradient':
        final colors = fill['colors'];
        if (colors is! List) return (colors: const <int>[], rotation: 0);
        return (
          colors: [
            for (final c in colors)
              if (c is int) c else if (c is num) c.toInt(),
          ],
          rotation: 0,
        );
      default:
        return (colors: const <int>[], rotation: 0);
    }
  }
}

abstract final class BackgroundStore {
  static int? _installedCacheSlot;
  static final Map<bool, List<TdBackground>> _installedCache = {};

  static void invalidateInstalledCache() {
    _installedCache.clear();
    _installedCacheSlot = null;
  }

  static void _ensureInstalledCacheSlot() {
    final slot = TdClient.shared.activeSlot;
    if (_installedCacheSlot != slot) {
      _installedCache.clear();
      _installedCacheSlot = slot;
    }
  }

  /// Official Android hides inverted (negative-intensity) wallpapers from the
  /// light-theme picker (`WallpapersListActivity` skips `intensity < 0` when
  /// the theme is not dark) — their dark gradient fills read as a black blob
  /// on a light background and the pattern-intensity slider cannot fix the
  /// fill. Dark themes keep them.
  static List<TdBackground> visibleForTheme(
    List<TdBackground> items, {
    required bool forDarkTheme,
  }) {
    if (forDarkTheme) return List.unmodifiable(items);
    return List.unmodifiable([
      for (final bg in items)
        if (!bg.isInverted) bg,
    ]);
  }

  /// Synchronous peek of the in-memory installed list for [forDarkTheme].
  static List<TdBackground>? peekInstalled({required bool forDarkTheme}) {
    _ensureInstalledCacheSlot();
    final cached = _installedCache[forDarkTheme];
    if (cached == null) return null;
    return List<TdBackground>.unmodifiable(cached);
  }

  static Future<List<TdBackground>> getInstalled({
    required bool forDarkTheme,
    bool forceRefresh = false,
  }) async {
    _ensureInstalledCacheSlot();
    if (!forceRefresh && _installedCache.containsKey(forDarkTheme)) {
      return List<TdBackground>.unmodifiable(_installedCache[forDarkTheme]!);
    }
    final result = await TdClient.shared.query({
      '@type': 'getInstalledBackgrounds',
      'for_dark_theme': forDarkTheme,
    });
    final list = result['backgrounds'];
    if (list is! List) {
      _installedCache[forDarkTheme] = const [];
      return const [];
    }
    final out = <TdBackground>[];
    for (final item in list) {
      if (item is! Map<String, dynamic>) continue;
      final bg = TdBackground.fromJson(item);
      if (bg != null) out.add(bg);
    }
    _installedCache[forDarkTheme] = out;
    return List<TdBackground>.unmodifiable(out);
  }

  static Future<TdBackground?> search(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final result = await TdClient.shared.query({
      '@type': 'searchBackground',
      'name': trimmed,
    });
    return TdBackground.fromJson(result);
  }

  /// Applies [background] as the account default and returns the server object.
  static Future<TdBackground> setDefault(
    TdBackground background, {
    required bool forDarkTheme,
    bool? blur,
    int? intensity,
    bool? isInverted,
    bool? isMoving,
  }) async {
    final type = inputTypeFor(
      background,
      blur: blur,
      intensity: intensity,
      isInverted: isInverted,
      isMoving: isMoving,
    );
    final request = <String, dynamic>{
      '@type': 'setDefaultBackground',
      'background': {
        '@type': 'inputBackgroundRemote',
        // TDLib int64 fields must be decimal strings for large ids.
        'background_id': background.id.toString(),
      },
      'for_dark_theme': forDarkTheme,
    };
    if (type != null) request['type'] = type;
    final result = await TdClient.shared.query(request);
    invalidateInstalledCache();
    return TdBackground.fromJson(result) ?? background;
  }

  /// Uploads a local image as the default wallpaper.
  static Future<TdBackground> setFromLocalFile(
    String path, {
    required bool forDarkTheme,
    bool blur = false,
    bool isMoving = false,
  }) async {
    final result = await TdClient.shared.query({
      '@type': 'setDefaultBackground',
      'background': {
        '@type': 'inputBackgroundLocal',
        'background': {'@type': 'inputFileLocal', 'path': path},
      },
      'type': {
        '@type': 'backgroundTypeWallpaper',
        'is_blurred': blur,
        'is_moving': isMoving,
      },
      'for_dark_theme': forDarkTheme,
    });
    final parsed = TdBackground.fromJson(result);
    if (parsed == null) {
      throw StateError('setDefaultBackground returned unexpected payload');
    }
    invalidateInstalledCache();
    return parsed;
  }

  /// Removes an installed background from the account (custom photo wallpapers).
  static Future<void> remove(TdBackground background) async {
    await TdClient.shared.query({
      // This fork implements the method as removeInstalledBackground
      // (upstream TDLib names it removeBackground); sending the upstream name
      // returns "Method not found" and the delete fails with a toast.
      '@type': 'removeInstalledBackground',
      'background_id': background.id.toString(),
    });
    invalidateInstalledCache();
  }

  /// Deletes a file under documents/wallpapers/ if [path] points there.
  static Future<void> deleteLocalCopyIfCustom(String path) async {
    if (path.isEmpty) return;
    try {
      final dir = await getApplicationDocumentsDirectory();
      final wallDir = Directory('${dir.path}/wallpapers');
      final file = File(path);
      if (!file.path.startsWith(wallDir.path)) return;
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  static Future<String?> resolveLocalPath(
    TdBackground background, {
    int? accountSlot,
  }) async {
    final fileId = background.documentFileId;
    if (fileId == null || fileId <= 0) return null;
    final slot = accountSlot ?? TdClient.shared.activeSlot;
    return TdFileCenter.shared.path(fileId, accountSlot: slot);
  }

  static Future<String?> resolveThumbnailPath(
    TdBackground background, {
    int? accountSlot,
  }) async {
    final fileId = background.thumbnailFileId ?? background.documentFileId;
    if (fileId == null || fileId <= 0) return null;
    final slot = accountSlot ?? TdClient.shared.activeSlot;
    return TdFileCenter.shared.path(fileId, accountSlot: slot);
  }

  /// Downloads the wallpaper (or thumbnail) and copies it into the app
  /// documents folder so rendering does not depend on TDLib's cache path.
  static Future<String?> materializeLocalFile(
    TdBackground background, {
    int? accountSlot,
  }) async {
    final slot = accountSlot ?? TdClient.shared.activeSlot;
    // Pattern masks must come from the document: the server thumbnail is a
    // pre-composited dark preview that renders as a solid black mask.
    final ids = <int?>[background.documentFileId];
    if (!background.isPattern) ids.add(background.thumbnailFileId);
    for (final fileId in ids) {
      if (fileId == null || fileId <= 0) continue;
      try {
        final path = await TdFileCenter.shared.path(fileId, accountSlot: slot);
        if (path == null || path.isEmpty || !await File(path).exists()) {
          continue;
        }
        return await persistLocalCopy(path);
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  /// Copies [sourcePath] into the app documents folder so the wallpaper
  /// survives picker temp-file cleanup.
  static Future<String> persistLocalCopy(String sourcePath) async {
    final src = File(sourcePath);
    if (!await src.exists()) {
      throw StateError('Wallpaper file not found');
    }
    final dir = await getApplicationDocumentsDirectory();
    final wallDir = Directory('${dir.path}/wallpapers');
    if (!await wallDir.exists()) {
      await wallDir.create(recursive: true);
    }
    final slash = sourcePath.lastIndexOf(Platform.pathSeparator);
    final name = slash >= 0 ? sourcePath.substring(slash + 1) : sourcePath;
    final dot = name.lastIndexOf('.');
    final ext = (dot > 0 && dot < name.length - 1)
        ? name.substring(dot)
        : '.jpg';
    final dest = File(
      '${wallDir.path}/custom_${DateTime.now().millisecondsSinceEpoch}$ext',
    );
    await src.copy(dest.path);
    return dest.path;
  }

  /// Pure builder for the `type` field of `setDefaultBackground`
  /// (testable without TDLib).
  static Map<String, dynamic>? inputTypeFor(
    TdBackground background, {
    bool? blur,
    int? intensity,
    bool? isInverted,
    bool? isMoving,
  }) {
    final moving = isMoving ?? background.isMoving;
    switch (background.type) {
      case 'backgroundTypeWallpaper':
        return {
          '@type': 'backgroundTypeWallpaper',
          'is_blurred': blur ?? background.isBlurred,
          'is_moving': moving,
        };
      case 'backgroundTypePattern':
        return {
          '@type': 'backgroundTypePattern',
          'fill': _fillPayload(
            background.fills,
            rotationAngle: background.rotationAngle,
          ),
          'intensity': intensity ?? background.intensity,
          'is_inverted': isInverted ?? background.isInverted,
          'is_moving': moving,
        };
      case 'backgroundTypeFill':
        return {
          '@type': 'backgroundTypeFill',
          'fill': _fillPayload(
            background.fills,
            rotationAngle: background.rotationAngle,
          ),
        };
      default:
        return null;
    }
  }

  static Map<String, dynamic> _fillPayload(
    List<int> fills, {
    int rotationAngle = 0,
  }) {
    if (fills.isEmpty) {
      return {'@type': 'backgroundFillSolid', 'color': 0x292929};
    }
    if (fills.length == 1) {
      return {'@type': 'backgroundFillSolid', 'color': fills.first};
    }
    if (fills.length == 2) {
      return {
        '@type': 'backgroundFillGradient',
        'top_color': fills[0],
        'bottom_color': fills[1],
        'rotation_angle': ((rotationAngle % 360) + 360) % 360,
      };
    }
    return {'@type': 'backgroundFillFreeformGradient', 'colors': fills};
  }
}
