//
//  theme_pack.dart
//
//  Shareable ThemePack v2: serialize appearance prefs + wallpaper (builtin /
//  official TDLib background name / embedded custom JPEG) + font family
//  choices to a https://www.navo.im/theme#... or navo://theme?d=... link.
//

import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';

import '../settings/app_icon_controller.dart';
import '../theme/background_store.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/glass_profile.dart';
import '../theme/theme_controller.dart';
import '../theme/wallpaper_source.dart';

Uint8List? _normalizeThemeWallpaperWorker(Map<String, Object> request) {
  final encoded = request['base64']! as String;
  final maxBytes = request['maxBytes']! as int;
  final maxEdge = request['maxEdge']! as int;
  final quality = request['quality']! as int;
  final raw = base64Decode(encoded);
  if (raw.isEmpty || raw.length > maxBytes) return null;
  final decoded = img.decodeImage(raw);
  if (decoded == null) return null;
  var image = decoded;
  final longest = math.max(image.width, image.height);
  if (longest > maxEdge) {
    image = image.width >= image.height
        ? img.copyResize(image, width: maxEdge)
        : img.copyResize(image, height: maxEdge);
  }
  return Uint8List.fromList(img.encodeJpg(image, quality: quality));
}

String? _encodeThemeWallpaperWorker(Map<String, Object> request) {
  final path = request['path']! as String;
  final maxEdge = request['maxEdge']! as int;
  final quality = request['quality']! as int;
  final decoded = img.decodeImage(File(path).readAsBytesSync());
  if (decoded == null) return null;
  var image = decoded;
  final longest = math.max(image.width, image.height);
  if (longest > maxEdge) {
    image = image.width >= image.height
        ? img.copyResize(image, width: maxEdge)
        : img.copyResize(image, height: maxEdge);
  }
  return base64Encode(img.encodeJpg(image, quality: quality));
}

class ThemePack {
  const ThemePack({
    required this.version,
    this.appearanceMode,
    this.brandColor,
    this.chatWallpaperId,
    this.wallpaperSource,
    this.tdBackgroundName,
    this.wallpaperFillColors,
    this.wallpaperIsPattern,
    this.wallpaperBlur,
    this.wallpaperIntensity,
    this.wallpaperIsInverted,
    this.wallpaperIsMoving,
    this.wallpaperRotationAngle,
    this.customWallpaperJpeg,
    this.fontScale,
    this.interfaceScale,
    this.fontChoice,
    this.cjkFontChoice,
    this.customPrimaryFontFamily,
    this.customCjkFontFamily,
    this.monospaceFontChoice,
    this.customMonospaceFontFamily,
    this.emojiFontKey,
    this.emojiFontLabel,
    this.emojiFontLicense,
    this.fontFallbackChain,
    this.showMessageMetaIndicators,
    this.showMemberTags,
    this.circularGroupAvatars,
    this.glassPreset,
    this.glassTint,
    this.appIconId,
  });

  final int version;
  final String? appearanceMode;
  final int? brandColor;
  final String? chatWallpaperId;
  final String? wallpaperSource;
  final String? tdBackgroundName;
  final List<int>? wallpaperFillColors;
  final bool? wallpaperIsPattern;
  final bool? wallpaperBlur;
  final int? wallpaperIntensity;
  final bool? wallpaperIsInverted;
  final bool? wallpaperIsMoving;
  final int? wallpaperRotationAngle;
  final String? customWallpaperJpeg;
  final double? fontScale;
  final double? interfaceScale;
  final String? fontChoice;
  final String? cjkFontChoice;
  final String? customPrimaryFontFamily;
  final String? customCjkFontFamily;
  final String? monospaceFontChoice;
  final String? customMonospaceFontFamily;
  final String? emojiFontKey;
  final String? emojiFontLabel;
  final String? emojiFontLicense;
  final List<String>? fontFallbackChain;
  final bool? showMessageMetaIndicators;
  final bool? showMemberTags;
  final bool? circularGroupAvatars;

  /// One of powerSave, standard or immersive. Legacy free-form strength and
  /// quality fields are normalized during import and never exported again.
  final String? glassPreset;
  final int? glassTint;
  final String? appIconId;

  static const currentVersion = 4;
  static const shareHost = 'navo.im';
  static const sharePath = '/theme';
  static const _maxCustomEdge = 1280;
  static const _jpegQuality = 70;

  /// Reject oversized packs before base64/JSON decode (DoS guard).
  static const _maxPayloadChars = 2 * 1024 * 1024;
  static const _maxFontFamilyLen = 80;
  static const _maxFallbackFonts = 16;
  static const _maxWallpaperBytes = 3 * 1024 * 1024;

  Map<String, dynamic> toJson() {
    final map = <String, dynamic>{'v': version};
    void put(String key, Object? value) {
      if (value != null) map[key] = value;
    }

    put('appearanceMode', appearanceMode);
    put('brandColor', brandColor);
    put('chatWallpaperId', chatWallpaperId);
    put('wallpaperSource', wallpaperSource);
    put('tdBackgroundName', tdBackgroundName);
    put('wallpaperFillColors', wallpaperFillColors);
    put('wallpaperIsPattern', wallpaperIsPattern);
    put('wallpaperBlur', wallpaperBlur);
    put('wallpaperIntensity', wallpaperIntensity);
    put('wallpaperIsInverted', wallpaperIsInverted);
    put('wallpaperIsMoving', wallpaperIsMoving);
    put('wallpaperRotationAngle', wallpaperRotationAngle);
    put('customWallpaperJpeg', customWallpaperJpeg);
    put('fontScale', fontScale);
    put('interfaceScale', interfaceScale);
    put('fontChoice', fontChoice);
    put('cjkFontChoice', cjkFontChoice);
    put('customPrimaryFontFamily', customPrimaryFontFamily);
    put('customCjkFontFamily', customCjkFontFamily);
    put('monospaceFontChoice', monospaceFontChoice);
    put('customMonospaceFontFamily', customMonospaceFontFamily);
    put('emojiFontKey', emojiFontKey);
    put('emojiFontLabel', emojiFontLabel);
    put('emojiFontLicense', emojiFontLicense);
    put('fontFallbackChain', fontFallbackChain);
    put('showMessageMetaIndicators', showMessageMetaIndicators);
    put('showMemberTags', showMemberTags);
    put('circularGroupAvatars', circularGroupAvatars);
    put('glassTint', glassTint);
    put(
      'glassPreset',
      glassTint == null
          ? glassPreset
          : legacyGlassPresetForTint(glassTint!).name,
    );
    put('appIconId', appIconId);
    return map;
  }

  static ThemePack fromJson(Map<String, dynamic> json) {
    final version = (json['v'] as num?)?.toInt() ?? 1;
    List<int>? fills;
    final rawFills = json['wallpaperFillColors'];
    if (rawFills is List) {
      fills = [
        for (final c in rawFills)
          if (c is int) c else if (c is num) c.toInt(),
      ];
    }
    List<String>? fallback;
    final rawFallback = json['fontFallbackChain'];
    if (rawFallback is List) {
      fallback = [
        for (final f in rawFallback)
          if (f is String && f.trim().isNotEmpty) f.trim(),
      ];
    }
    final hasGlass = [
      'glassTint',
      'glassPreset',
      'glassStrength',
      'glassQuality',
      'reduceTransparency',
    ].any(json.containsKey);
    final tint = hasGlass
        ? decodeGlassTint(
            tint: json['glassTint'],
            preset: json['glassPreset'],
            strength: json['glassStrength'],
            quality: json['glassQuality'],
            reduceTransparency: json['reduceTransparency'] == true,
          )
        : null;
    final glassPreset = tint == null
        ? null
        : legacyGlassPresetForTint(tint).name;
    return ThemePack(
      version: version,
      appearanceMode: json['appearanceMode'] as String?,
      brandColor: (json['brandColor'] as num?)?.toInt(),
      chatWallpaperId: json['chatWallpaperId'] as String?,
      wallpaperSource: json['wallpaperSource'] as String?,
      tdBackgroundName: json['tdBackgroundName'] as String?,
      wallpaperFillColors: fills,
      wallpaperIsPattern: json['wallpaperIsPattern'] as bool?,
      wallpaperBlur: json['wallpaperBlur'] as bool?,
      wallpaperIntensity: (json['wallpaperIntensity'] as num?)?.toInt(),
      wallpaperIsInverted: json['wallpaperIsInverted'] as bool?,
      wallpaperIsMoving: json['wallpaperIsMoving'] as bool?,
      wallpaperRotationAngle: (json['wallpaperRotationAngle'] as num?)?.toInt(),
      customWallpaperJpeg: json['customWallpaperJpeg'] as String?,
      fontScale: (json['fontScale'] as num?)?.toDouble(),
      interfaceScale: (json['interfaceScale'] as num?)?.toDouble(),
      fontChoice: json['fontChoice'] as String?,
      cjkFontChoice: json['cjkFontChoice'] as String?,
      customPrimaryFontFamily: json['customPrimaryFontFamily'] as String?,
      customCjkFontFamily: json['customCjkFontFamily'] as String?,
      monospaceFontChoice: json['monospaceFontChoice'] as String?,
      customMonospaceFontFamily: json['customMonospaceFontFamily'] as String?,
      emojiFontKey: json['emojiFontKey'] as String?,
      emojiFontLabel: json['emojiFontLabel'] as String?,
      emojiFontLicense: json['emojiFontLicense'] as String?,
      fontFallbackChain: fallback,
      showMessageMetaIndicators: json['showMessageMetaIndicators'] as bool?,
      showMemberTags: json['showMemberTags'] as bool?,
      circularGroupAvatars: json['circularGroupAvatars'] as bool?,
      glassPreset: glassPreset,
      glassTint: tint,
      appIconId: json['appIconId'] as String?,
    );
  }

  static Future<ThemePack> capture(
    ThemeController theme, {
    AppIconController? appIcons,
  }) async {
    String? customJpeg;
    final needsEmbeddedImage =
        theme.wallpaperSource == WallpaperSource.customLocal ||
        (theme.wallpaperSource == WallpaperSource.tdBackground &&
            theme.tdBackgroundName.isEmpty &&
            theme.customWallpaperPath.isNotEmpty);
    if (needsEmbeddedImage) {
      customJpeg = await _encodeCustomWallpaper(theme.customWallpaperPath);
    }

    final effectiveSource =
        customJpeg != null &&
            theme.wallpaperSource == WallpaperSource.tdBackground &&
            theme.tdBackgroundName.isEmpty
        ? WallpaperSource.customLocal.name
        : theme.wallpaperSource.name;

    return ThemePack(
      version: currentVersion,
      appearanceMode: theme.mode.name,
      brandColor: theme.brandColor.toARGB32(),
      chatWallpaperId: theme.chatWallpaperId,
      wallpaperSource: effectiveSource,
      tdBackgroundName: theme.wallpaperSource == WallpaperSource.tdBackground
          ? (theme.tdBackgroundName.isEmpty ? null : theme.tdBackgroundName)
          : null,
      wallpaperFillColors:
          theme.wallpaperSource == WallpaperSource.tdBackground &&
              theme.wallpaperFillColors.isNotEmpty
          ? theme.wallpaperFillColors
          : null,
      wallpaperIsPattern: theme.wallpaperSource == WallpaperSource.tdBackground
          ? theme.wallpaperIsPattern
          : null,
      wallpaperBlur: theme.wallpaperSource != WallpaperSource.builtin
          ? theme.wallpaperBlur
          : null,
      wallpaperIntensity: theme.wallpaperSource == WallpaperSource.tdBackground
          ? theme.wallpaperIntensity
          : null,
      wallpaperIsInverted: theme.wallpaperSource == WallpaperSource.tdBackground
          ? theme.wallpaperIsInverted
          : null,
      wallpaperIsMoving: theme.wallpaperIsMoving,
      wallpaperRotationAngle:
          theme.wallpaperSource == WallpaperSource.tdBackground
          ? theme.wallpaperRotationAngle
          : null,
      customWallpaperJpeg: customJpeg,
      fontScale: theme.fontScale,
      interfaceScale: theme.interfaceScale,
      fontChoice: theme.fontChoice.name,
      cjkFontChoice: theme.cjkFontChoice.name,
      customPrimaryFontFamily: theme.fontChoice.isCustom
          ? (theme.customPrimaryFontFamily.isEmpty
                ? null
                : theme.customPrimaryFontFamily)
          : null,
      customCjkFontFamily: theme.cjkFontChoice.isCustom
          ? (theme.customCjkFontFamily.isEmpty
                ? null
                : theme.customCjkFontFamily)
          : null,
      monospaceFontChoice: theme.monospaceFontChoice.name,
      customMonospaceFontFamily: theme.monospaceFontChoice.isCustom
          ? (theme.customMonospaceFontFamily.isEmpty
                ? null
                : theme.customMonospaceFontFamily)
          : null,
      emojiFontKey: theme.emojiFontChoice.key,
      emojiFontLabel: theme.emojiFontChoice.isSystem
          ? null
          : theme.emojiFontChoice.label,
      emojiFontLicense: theme.emojiFontChoice.license,
      fontFallbackChain: theme.fontFallbackChain.isEmpty
          ? null
          : theme.fontFallbackChain,
      showMessageMetaIndicators: theme.showMessageMetaIndicators,
      showMemberTags: theme.showMemberTags,
      circularGroupAvatars: theme.circularGroupAvatars,
      glassPreset: theme.glassPreset.name,
      glassTint: theme.glassTint,
      appIconId: appIcons?.variant.key,
    );
  }

  String toShareLink() {
    final raw = base64UrlEncode(
      utf8.encode(jsonEncode(toJson())),
    ).replaceAll('=', '');
    return 'https://www.$shareHost$sharePath#$raw';
  }

  static ThemePack? tryParseLink(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return null;

    String? payload;
    if (uri.scheme == 'navo' && uri.host == 'theme') {
      payload = uri.queryParameters['d'];
    } else if ((uri.scheme == 'https' || uri.scheme == 'http') &&
        _isShareHost(uri.host) &&
        (uri.path == sharePath || uri.path == '$sharePath/')) {
      payload = uri.fragment.isNotEmpty
          ? uri.fragment
          : uri.queryParameters['d'];
    }
    if (payload == null || payload.isEmpty) return null;
    return tryParsePayload(payload);
  }

  static bool _isShareHost(String host) {
    final h = host.toLowerCase();
    return h == shareHost || h == 'www.$shareHost';
  }

  static ThemePack? tryParsePayload(String payload) {
    try {
      var normalized = payload.trim();
      if (normalized.length > _maxPayloadChars) return null;
      // Restore base64 padding.
      final mod = normalized.length % 4;
      if (mod > 0) {
        normalized = normalized.padRight(normalized.length + (4 - mod), '=');
      }
      final decoded = utf8.decode(base64Url.decode(normalized));
      if (decoded.length > _maxPayloadChars) return null;
      final json = jsonDecode(decoded);
      if (json is! Map) return null;
      return fromJson(Map<String, dynamic>.from(json));
    } catch (_) {
      return null;
    }
  }

  Future<void> apply(
    ThemeController theme, {
    AppIconController? appIcons,
  }) async {
    if (appearanceMode != null) {
      final mode = AppearanceMode.values.where((m) => m.name == appearanceMode);
      if (mode.isNotEmpty) theme.mode = mode.first;
    }
    if (brandColor != null) {
      theme.brandColor = Color(brandColor!);
    }
    await _applyWallpaper(theme);
    await _applyFonts(theme);
    if (fontScale != null) {
      theme.fontScale = fontScale!.clamp(
        ThemeController.minFontScale,
        ThemeController.maxFontScale,
      );
    }
    if (interfaceScale != null) {
      theme.interfaceScale = interfaceScale!.clamp(
        ThemeController.minInterfaceScale,
        ThemeController.maxInterfaceScale,
      );
    }
    if (showMessageMetaIndicators != null) {
      theme.showMessageMetaIndicators = showMessageMetaIndicators!;
    }
    if (showMemberTags != null) {
      theme.showMemberTags = showMemberTags!;
    }
    if (circularGroupAvatars != null) {
      theme.circularGroupAvatars = circularGroupAvatars!;
    }
    if (glassTint != null || glassPreset != null) {
      theme.glassTint = decodeGlassTint(tint: glassTint, preset: glassPreset);
      theme.flushGlassTint();
    }
    if (appIconId != null && appIcons != null) {
      final variant = AppIconVariant.fromKey(appIconId);
      await appIcons.setVariant(variant);
    }
  }

  Future<void> _applyFonts(ThemeController theme) async {
    if (fontChoice != null) {
      final match = AppFontChoice.values.where((f) => f.name == fontChoice);
      if (match.isNotEmpty) theme.fontChoice = match.first;
    }
    if (cjkFontChoice != null) {
      final match = AppFontChoice.cjkOptions.where(
        (f) => f.name == cjkFontChoice,
      );
      if (match.isNotEmpty) theme.cjkFontChoice = match.first;
    }
    final primary = _sanitizeFontFamily(customPrimaryFontFamily);
    if (primary != null) theme.customPrimaryFontFamily = primary;
    final cjk = _sanitizeFontFamily(customCjkFontFamily);
    if (cjk != null) theme.customCjkFontFamily = cjk;
    if (monospaceFontChoice != null) {
      final match = AppMonospaceFontChoice.values.where(
        (f) => f.name == monospaceFontChoice,
      );
      if (match.isNotEmpty) theme.monospaceFontChoice = match.first;
    }
    final mono = _sanitizeFontFamily(customMonospaceFontFamily);
    if (mono != null) theme.customMonospaceFontFamily = mono;
    if (fontFallbackChain != null) {
      theme.setFontFallbackChain([
        for (final name in fontFallbackChain!.take(_maxFallbackFonts))
          if (_sanitizeFontFamily(name) case final family?) family,
      ]);
    }
    if (emojiFontKey != null) {
      await theme.applySharedEmojiFont(
        key: emojiFontKey!,
        label: _sanitizeFontFamily(emojiFontLabel) ?? emojiFontLabel,
        license: emojiFontLicense == null
            ? null
            : () {
                final t = emojiFontLicense!.trim();
                if (t.isEmpty) return null;
                return t.length > _maxFontFamilyLen
                    ? t.substring(0, _maxFontFamilyLen)
                    : t;
              }(),
      );
    }
  }

  static String? _sanitizeFontFamily(String? value) {
    final trimmed = value?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    if (trimmed.length > _maxFontFamilyLen) {
      return trimmed.substring(0, _maxFontFamilyLen);
    }
    // Reject path-like / control characters — families are display names only.
    if (trimmed.contains('/') ||
        trimmed.contains('\\') ||
        trimmed.contains('\u0000') ||
        trimmed.contains('\n') ||
        trimmed.contains('\r')) {
      return null;
    }
    return trimmed;
  }

  static bool _usesDarkWallpaper(ThemeController theme) =>
      switch (theme.themeMode) {
        ThemeMode.dark => true,
        ThemeMode.light => false,
        ThemeMode.system =>
          WidgetsBinding.instance.platformDispatcher.platformBrightness ==
              ui.Brightness.dark,
      };

  Future<void> _applyWallpaper(ThemeController theme) async {
    final source = WallpaperSource.fromName(
      wallpaperSource ??
          (chatWallpaperId != null ? WallpaperSource.builtin.name : null),
    );

    switch (source) {
      case WallpaperSource.builtin:
        if (chatWallpaperId != null &&
            ChatWallpapers.all.any((w) => w.id == chatWallpaperId)) {
          theme.useBuiltinWallpaper(
            chatWallpaperId!,
            isMoving: wallpaperIsMoving ?? false,
          );
        }
      case WallpaperSource.tdBackground:
        await _applyTdBackground(theme);
      case WallpaperSource.customLocal:
        await _applyCustomWallpaper(theme);
    }
  }

  TdBackground styledBackground(TdBackground? background) => TdBackground(
    id: background?.id ?? 0,
    name: background?.name ?? tdBackgroundName ?? '',
    isDark: background?.isDark ?? false,
    isDefault: background?.isDefault ?? false,
    documentFileId: background?.documentFileId,
    thumbnailFileId: background?.thumbnailFileId,
    type: background?.type,
    fills: wallpaperFillColors ?? background?.fills ?? const [],
    isPattern: wallpaperIsPattern ?? background?.isPattern ?? false,
    isBlurred: wallpaperBlur ?? background?.isBlurred ?? false,
    isInverted: wallpaperIsInverted ?? background?.isInverted ?? false,
    isMoving: wallpaperIsMoving ?? background?.isMoving ?? false,
    intensity: wallpaperIntensity ?? background?.intensity ?? 50,
    rotationAngle:
        (wallpaperRotationAngle ?? background?.rotationAngle ?? 0) % 360,
  );

  Future<void> _applyTdBackground(ThemeController theme) async {
    final name = tdBackgroundName?.trim() ?? '';
    TdBackground? bg;
    if (name.isNotEmpty) {
      try {
        bg = await BackgroundStore.search(name);
      } catch (_) {
        bg = null;
      }
    }
    if (bg == null && (customWallpaperJpeg?.trim().isNotEmpty ?? false)) {
      await _applyCustomWallpaper(theme);
      return;
    }
    bg = styledBackground(bg);
    var applied = bg;
    try {
      if (applied.id != 0) {
        final forDark = _usesDarkWallpaper(theme);
        try {
          applied = await BackgroundStore.setDefault(
            applied,
            forDarkTheme: forDark,
            blur: wallpaperBlur,
            intensity: wallpaperIntensity,
            isInverted: wallpaperIsInverted,
            isMoving: wallpaperIsMoving,
          );
        } catch (_) {}
      }
      await theme.useTdBackground(
        applied,
        blur: wallpaperBlur,
        intensity: wallpaperIntensity,
        isInverted: wallpaperIsInverted,
        isMoving: wallpaperIsMoving,
        rotationAngle: wallpaperRotationAngle,
        fillColors: wallpaperFillColors,
      );
    } catch (_) {
      // Last resort: keep current wallpaper.
    }
  }

  Future<void> _applyCustomWallpaper(ThemeController theme) async {
    final b64 = customWallpaperJpeg?.trim() ?? '';
    if (b64.isEmpty) return;
    try {
      // Imported theme data is untrusted and may contain a multi-megapixel
      // image. Decode, resize and sanitize it away from the Flutter isolate so
      // applying a theme cannot freeze navigation or the active composer.
      final jpeg =
          await compute(_normalizeThemeWallpaperWorker, <String, Object>{
            'base64': b64,
            'maxBytes': _maxWallpaperBytes,
            'maxEdge': _maxCustomEdge,
            'quality': _jpegQuality,
          }, debugLabel: 'navo-theme-wallpaper-import');
      if (jpeg == null || jpeg.isEmpty) return;
      final dir = await getApplicationDocumentsDirectory();
      final wallDir = Directory('${dir.path}/wallpapers');
      if (!await wallDir.exists()) {
        await wallDir.create(recursive: true);
      }
      final dest = File(
        '${wallDir.path}/shared_${DateTime.now().millisecondsSinceEpoch}.jpg',
      );
      await dest.writeAsBytes(jpeg, flush: true);
      final forDark = _usesDarkWallpaper(theme);
      try {
        final applied = await BackgroundStore.setFromLocalFile(
          dest.path,
          forDarkTheme: forDark,
          blur: wallpaperBlur ?? false,
          isMoving: wallpaperIsMoving ?? false,
        );
        await theme.useTdBackground(
          applied,
          localPath: dest.path,
          blur: wallpaperBlur,
          isMoving: wallpaperIsMoving,
        );
      } catch (_) {
        theme.useCustomWallpaper(
          dest.path,
          blur: wallpaperBlur ?? false,
          isMoving: wallpaperIsMoving ?? false,
        );
      }
    } catch (_) {
      // Ignore corrupt payload.
    }
  }

  static Future<String?> _encodeCustomWallpaper(String path) async {
    if (path.isEmpty || !await File(path).exists()) return null;
    try {
      return await compute(_encodeThemeWallpaperWorker, <String, Object>{
        'path': path,
        'maxEdge': _maxCustomEdge,
        'quality': _jpegQuality,
      }, debugLabel: 'navo-theme-wallpaper-export');
    } catch (_) {
      return null;
    }
  }
}
