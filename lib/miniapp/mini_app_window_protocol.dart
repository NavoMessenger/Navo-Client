import '../theme/app_theme.dart';
//
//  mini_app_window_protocol.dart
//
//  Shared IPC + window-argument encoding for desktop Mini App windows.
//

import 'dart:convert';
import '../theme/glass_profile.dart';

import 'mini_app_page.dart';

const kMiniAppWindowBusinessId = 'miniapp';
const kMiniAppHostChannel = 'navo/miniapp_host';

/// Default OS window size (Telegram Desktop–style phone chrome).
const double kMiniAppWindowWidth = 420;
const double kMiniAppWindowHeight = 720;

/// Expanded (maximized-ish) size when the Mini App requests expand.
const double kMiniAppWindowExpandedWidth = 900;
const double kMiniAppWindowExpandedHeight = 800;

class MiniAppWindowArgs {
  const MiniAppWindowArgs({
    required this.launch,
    this.themeMode = 'system',
    this.glassPreset = 'standard',
    this.glassTint,
    this.glassPerformanceMode = 'auto',
    this.brandColor = 0xFF000000 | AppTheme.defaultBrand,
    this.localeTag = 'en',
  });

  final MiniAppLaunchArgs launch;
  final String themeMode;
  final String glassPreset;
  final int? glassTint;
  final String glassPerformanceMode;
  final int brandColor;
  int get effectiveGlassTint =>
      decodeGlassTint(tint: glassTint, preset: glassPreset);
  final String localeTag;

  Map<String, dynamic> toJson() => {
    'businessId': kMiniAppWindowBusinessId,
    'url': launch.url,
    'botUserId': launch.botUserId,
    'kind': launch.kind.name,
    'launchId': launch.launchId,
    'buttonText': launch.buttonText,
    'title': launch.title,
    'themeMode': themeMode,
    'glassPreset': legacyGlassPresetForTint(effectiveGlassTint).name,
    'glassTint': effectiveGlassTint,
    'glassPerformanceMode': glassPerformanceMode,
    'brandColor': brandColor,
    'localeTag': localeTag,
  };

  String encode() => jsonEncode(toJson());

  static MiniAppWindowArgs? tryParse(String raw) {
    if (raw.isEmpty) return null;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final json = Map<String, dynamic>.from(map);
      if (json['businessId'] != kMiniAppWindowBusinessId) return null;
      final kindName =
          json['kind']?.toString() ?? MiniAppLaunchKind.urlOnly.name;
      final kind = MiniAppLaunchKind.values.firstWhere(
        (k) => k.name == kindName,
        orElse: () => MiniAppLaunchKind.urlOnly,
      );
      final launchIdRaw = json['launchId'];
      int? launchId;
      if (launchIdRaw is int) {
        launchId = launchIdRaw;
      } else if (launchIdRaw is num) {
        launchId = launchIdRaw.toInt();
      } else if (launchIdRaw is String) {
        launchId = int.tryParse(launchIdRaw);
      }
      return MiniAppWindowArgs(
        launch: MiniAppLaunchArgs(
          url: json['url']?.toString() ?? '',
          botUserId: (json['botUserId'] as num?)?.toInt() ?? 0,
          kind: kind,
          launchId: launchId,
          buttonText: json['buttonText']?.toString() ?? '',
          title: json['title']?.toString() ?? '',
        ),
        themeMode: json['themeMode']?.toString() ?? 'system',
        glassPreset: json['glassPreset']?.toString() ?? 'standard',
        glassPerformanceMode:
            json['glassPerformanceMode']?.toString() ?? 'auto',
        brandColor: decodeThemeAccent(json['brandColor']),
        glassTint: decodeGlassTint(
          tint: json['glassTint'],
          preset: json['glassPreset'],
        ),
        localeTag: json['localeTag']?.toString() ?? 'en',
      );
    } catch (_) {
      return null;
    }
  }
}

bool isMiniAppWindowArguments(String raw) =>
    MiniAppWindowArgs.tryParse(raw) != null;
