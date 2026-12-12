//
//  profile_accent_colors_store.dart
//
//  Caches profile accent colors from updateProfileAccentColors (separate
//  from name accent colors in AccentColorsStore).
//

import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'accent_colors_store.dart';

class ProfileAccentColorsStore extends ChangeNotifier {
  ProfileAccentColorsStore._();
  static final ProfileAccentColorsStore shared = ProfileAccentColorsStore._();

  // ignore: cancel_subscriptions, unused_field
  StreamSubscription<Map<String, dynamic>>? _sub;
  bool _started = false;
  final Map<int, AccentColorInfo> _colors = {};

  Map<int, AccentColorInfo> get colors => Map.unmodifiable(_colors);

  List<AccentColorInfo> get sorted {
    final list = _colors.values.toList()..sort((a, b) => a.id.compareTo(b.id));
    return list;
  }

  Future<void> ensureStarted() async {
    if (_started) return;
    _started = true;
    _sub = TdClient.shared
        .subscribe(types: const {'updateProfileAccentColors'})
        .listen(_onUpdate);
    final cached = TdClient.shared.latestUpdate('updateProfileAccentColors');
    if (cached != null) _onUpdate(cached);
  }

  void reset() {
    if (_colors.isEmpty) return;
    _colors.clear();
    notifyListeners();
  }

  AccentColorInfo? operator [](int id) => _colors[id];

  @visibleForTesting
  void applyUpdateForTest(Map<String, dynamic> update) => _onUpdate(update);

  void _onUpdate(Map<String, dynamic> update) {
    if (update.type != 'updateProfileAccentColors') return;
    final list = update.objects('colors') ?? const <Map<String, dynamic>>[];
    var changed = false;
    for (final raw in list) {
      final id = raw.integer('id') ?? raw.int64('id');
      if (id == null) continue;
      // Unlike updateAccentColors, profile colors are not a flat list.
      // TDLib sends a profileAccentColors object containing separate
      // background/palette/story lists. The profile cover must use
      // background_colors; parsing the wrapper as a list silently produced an
      // empty palette and made the header fall back to an unrelated color.
      final parsed = _parseProfileBackgroundColors(
        raw['light_theme_colors'],
        legacyFallback: raw['palette_colors'],
      );
      if (parsed.isEmpty) continue;
      final minLevel =
          raw.integer('min_channel_chat_boost_level') ??
          raw.integer('min_profile_boost_level') ??
          0;
      _colors[id] = AccentColorInfo(
        id: id,
        colors: parsed,
        darkColors: _parseProfileBackgroundColors(raw['dark_theme_colors']),
        minBrowseLevel: minLevel,
      );
      changed = true;
    }
    if (changed) notifyListeners();
  }

  static List<Color> _parseProfileBackgroundColors(
    Object? raw, {
    Object? legacyFallback,
  }) {
    if (raw is Map) {
      final map = Map<String, dynamic>.from(raw);
      final background = AccentColorsStore.parseColorsPublic(
        map['background_colors'],
      );
      if (background.isNotEmpty) return background;
      // Some early TDLib snapshots populated only palette_colors. It is still
      // a closer fallback than the unrelated name-accent color table.
      final palette = AccentColorsStore.parseColorsPublic(
        map['palette_colors'],
      );
      if (palette.isNotEmpty) return palette;
    }
    // Compatibility with the short-lived flat-list payload used by older
    // bundled builds and with existing persisted test fixtures.
    final direct = AccentColorsStore.parseColorsPublic(raw);
    if (direct.isNotEmpty) return direct;
    return AccentColorsStore.parseColorsPublic(legacyFallback);
  }
}
