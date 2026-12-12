//
//  accent_colors_store.dart
//
//  Caches accent colors from updateAccentColors so the picker can show
//  Premium palettes beyond the built-in 0–6 ids.
//

import 'dart:async';
import 'dart:ui';

import 'package:flutter/foundation.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

class AccentColorInfo {
  const AccentColorInfo({
    required this.id,
    required this.colors,
    this.darkColors = const [],
    this.minBrowseLevel = 0,
  });

  final int id;
  final List<Color> colors;
  final List<Color> darkColors;
  final int minBrowseLevel;

  Color get primary =>
      colors.isNotEmpty ? colors.first : const Color(0xFF368AD1);
}

class AccentColorsStore extends ChangeNotifier {
  AccentColorsStore._();
  static final AccentColorsStore shared = AccentColorsStore._();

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
        .subscribe(types: const {'updateAccentColors'})
        .listen(_onUpdate);
    final cached = TdClient.shared.latestUpdate('updateAccentColors');
    if (cached != null) _onUpdate(cached);
  }

  void reset() {
    if (_colors.isEmpty) return;
    _colors.clear();
    notifyListeners();
  }

  AccentColorInfo? operator [](int id) => _colors[id];

  void _onUpdate(Map<String, dynamic> update) {
    if (update.type != 'updateAccentColors') return;
    final list = update.objects('colors') ?? const <Map<String, dynamic>>[];
    var changed = false;
    for (final raw in list) {
      final id = raw.integer('id') ?? raw.int64('id');
      if (id == null) continue;
      final parsed = _parseColors(raw['light_theme_colors']);
      if (parsed.isEmpty) continue;
      final minLevel = raw.integer('min_channel_chat_boost_level') ?? 0;
      _colors[id] = AccentColorInfo(
        id: id,
        colors: parsed,
        darkColors: _parseColors(raw['dark_theme_colors']),
        minBrowseLevel: minLevel,
      );
      changed = true;
    }
    if (changed) notifyListeners();
  }

  static List<Color> _parseColors(Object? raw) {
    return parseColorsPublic(raw);
  }

  /// Shared by [ProfileAccentColorsStore].
  static List<Color> parseColorsPublic(Object? raw) {
    if (raw is! List) return const [];
    final out = <Color>[];
    for (final item in raw) {
      if (item is int) {
        out.add(Color(0xFF000000 | item));
      } else if (item is num) {
        out.add(Color(0xFF000000 | item.toInt()));
      } else if (item is Map) {
        final map = Map<String, dynamic>.from(item);
        final v = map.integer('value') ?? map.int64('value');
        if (v != null) out.add(Color(0xFF000000 | v));
      }
    }
    return out;
  }
}
