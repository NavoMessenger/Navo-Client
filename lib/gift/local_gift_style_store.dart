//
//  local_gift_style_store.dart
//
//  Per-account local peer style (profile / name): solid accent colors, logo
//  emojis, and optional collectible gift backdrop — visible only on this
//  device (never sent via setEmojiStatus / setAccentColor).
//

import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

class LocalGiftProfileStyle {
  const LocalGiftProfileStyle({
    this.enabled = false,
    this.colorId = -1,
    this.emojiId = 0,
    this.giftName = '',
    this.giftId = 0,
    this.modelEmojiId = 0,
    this.symbolEmojiId = 0,
    this.centerColor,
    this.edgeColor,
    this.symbolColor,
    this.textColor,
  });

  final bool enabled;

  /// Solid profile accent from palette; -1 = none. Cleared when gift backdrop
  /// is applied.
  final int colorId;

  /// Profile logo custom emoji (non-gift path).
  final int emojiId;

  final String giftName;
  final int giftId;
  final int modelEmojiId;
  final int symbolEmojiId;
  final int? centerColor;
  final int? edgeColor;
  final int? symbolColor;
  final int? textColor;

  bool get hasBackdrop =>
      enabled &&
      (centerColor != null || edgeColor != null || symbolEmojiId != 0);

  bool get hasSolidColor => enabled && !hasBackdrop && colorId >= 0;

  bool get isActive => enabled && (hasBackdrop || colorId >= 0 || emojiId != 0);

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'colorId': colorId,
    'emojiId': emojiId,
    'giftName': giftName,
    'giftId': giftId,
    'modelEmojiId': modelEmojiId,
    'symbolEmojiId': symbolEmojiId,
    if (centerColor != null) 'centerColor': centerColor,
    if (edgeColor != null) 'edgeColor': edgeColor,
    if (symbolColor != null) 'symbolColor': symbolColor,
    if (textColor != null) 'textColor': textColor,
  };

  factory LocalGiftProfileStyle.fromJson(Map<String, dynamic>? raw) {
    if (raw == null) return const LocalGiftProfileStyle();
    return LocalGiftProfileStyle(
      enabled: raw['enabled'] == true,
      colorId: _asInt(raw['colorId'], fallback: -1),
      emojiId: _asInt(raw['emojiId']),
      giftName: (raw['giftName'] as String?)?.trim() ?? '',
      giftId: _asInt(raw['giftId']),
      modelEmojiId: _asInt(raw['modelEmojiId']),
      symbolEmojiId: _asInt(raw['symbolEmojiId']),
      centerColor: _asIntOrNull(raw['centerColor']),
      edgeColor: _asIntOrNull(raw['edgeColor']),
      symbolColor: _asIntOrNull(raw['symbolColor']),
      textColor: _asIntOrNull(raw['textColor']),
    );
  }
}

class LocalGiftNameStyle {
  const LocalGiftNameStyle({
    this.enabled = false,
    this.colorId = -1,
    this.giftName = '',
    this.giftId = 0,
    this.accentColor,
    this.replyEmojiId = 0,
  });

  final bool enabled;

  /// Palette accent id; -1 when driven by gift RGB or cleared.
  final int colorId;

  final String giftName;
  final int giftId;

  /// RGB24 accent used for local name / reply tint.
  final int? accentColor;
  final int replyEmojiId;

  Color? get accent => accentColor == null
      ? null
      : Color(0xFF000000 | (accentColor! & 0xFFFFFF));

  bool get isActive =>
      enabled && (accentColor != null || replyEmojiId != 0 || colorId >= 0);

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'colorId': colorId,
    'giftName': giftName,
    'giftId': giftId,
    if (accentColor != null) 'accentColor': accentColor,
    'replyEmojiId': replyEmojiId,
  };

  factory LocalGiftNameStyle.fromJson(Map<String, dynamic>? raw) {
    if (raw == null) return const LocalGiftNameStyle();
    return LocalGiftNameStyle(
      enabled: raw['enabled'] == true,
      colorId: _asInt(raw['colorId'], fallback: -1),
      giftName: (raw['giftName'] as String?)?.trim() ?? '',
      giftId: _asInt(raw['giftId']),
      accentColor: _asIntOrNull(raw['accentColor']),
      replyEmojiId: _asInt(raw['replyEmojiId']),
    );
  }
}

int _asInt(Object? v, {int fallback = 0}) {
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}

int? _asIntOrNull(Object? v) {
  if (v == null) return null;
  if (v is int) return v;
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v);
  return null;
}

class LocalGiftStyleStore extends ChangeNotifier {
  LocalGiftStyleStore._();
  static final LocalGiftStyleStore shared = LocalGiftStyleStore._();

  static const _keyPrefix = 'navo.localGiftStyle.v1.s';

  SharedPreferences? _prefs;
  LocalGiftProfileStyle _profile = const LocalGiftProfileStyle();
  LocalGiftNameStyle _name = const LocalGiftNameStyle();

  /// Ordered, de-duped gift slugs shown on the self gift wall (local only).
  List<String> _wallGiftNames = const [];
  int _loadedSlot = -1;

  LocalGiftProfileStyle get profile {
    _ensureSlot();
    return _profile;
  }

  LocalGiftNameStyle get name {
    _ensureSlot();
    return _name;
  }

  List<String> get wallGiftNames {
    _ensureSlot();
    return List.unmodifiable(_wallGiftNames);
  }

  bool isOnWall(String name) {
    final slug = name.trim();
    if (slug.isEmpty) return false;
    _ensureSlot();
    return _wallGiftNames.any((e) => e == slug);
  }

  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
    _reloadForSlot(TdClient.shared.activeSlot);
  }

  /// Call after account slot switches.
  void onSlotChanged() {
    _reloadForSlot(TdClient.shared.activeSlot);
  }

  List<String> _parseWallNames(Object? raw) {
    if (raw is! List) return const [];
    final out = <String>[];
    final seen = <String>{};
    for (final item in raw) {
      final s = item is String ? item.trim() : '';
      if (s.isEmpty || !seen.add(s)) continue;
      out.add(s);
    }
    return out;
  }

  /// If wall list is empty but a profile gift is worn, seed it once.
  List<String> _seedWallFromProfile(List<String> wall) {
    if (wall.isNotEmpty) return wall;
    final worn = _profile.giftName.trim();
    if (worn.isEmpty) return wall;
    return [worn];
  }

  void _reloadForSlot(int slot) {
    final prefs = _prefs;
    if (prefs == null) return;
    _loadedSlot = slot;
    _loadForSlot(slot);
    notifyListeners();
  }

  /// Pure synchronous load of the per-slot data. Never notifies, so it is
  /// safe to run from getters that are read during `build` (e.g. provider
  /// `select`/`watch` callbacks). The deferred [notifyListeners] in
  /// [_ensureSlot] triggers the rebuild after the current frame instead of
  /// throwing "setState() or markNeedsBuild() called during build".
  void _loadForSlot(int slot) {
    final prefs = _prefs;
    if (prefs == null) return;
    final raw = prefs.getString('$_keyPrefix$slot');
    if (raw == null || raw.isEmpty) {
      _profile = const LocalGiftProfileStyle();
      _name = const LocalGiftNameStyle();
      _wallGiftNames = const [];
      return;
    }
    var shouldPersistSeed = false;
    try {
      final map = jsonDecode(raw) as Map<String, dynamic>;
      _profile = LocalGiftProfileStyle.fromJson(
        map['profile'] is Map
            ? Map<String, dynamic>.from(map['profile'] as Map)
            : null,
      );
      _name = LocalGiftNameStyle.fromJson(
        map['name'] is Map
            ? Map<String, dynamic>.from(map['name'] as Map)
            : null,
      );
      final parsed = _parseWallNames(map['wallGiftNames']);
      final seeded = _seedWallFromProfile(parsed);
      shouldPersistSeed = parsed.isEmpty && seeded.isNotEmpty;
      _wallGiftNames = seeded;
    } catch (_) {
      _profile = const LocalGiftProfileStyle();
      _name = const LocalGiftNameStyle();
      _wallGiftNames = const [];
    }
    if (shouldPersistSeed) {
      unawaited(_persist());
    }
  }

  void _ensureSlot() {
    final slot = TdClient.shared.activeSlot;
    if (_loadedSlot == slot || _prefs == null) return;
    // Claim the slot and load synchronously (build-safe), then notify after
    // the current frame so provider dependents rebuild with the fresh data.
    _loadedSlot = slot;
    _loadForSlot(slot);
    scheduleMicrotask(notifyListeners);
  }

  Future<void> _persist() async {
    final prefs = _prefs ?? await SharedPreferences.getInstance();
    _prefs = prefs;
    final slot = TdClient.shared.activeSlot;
    await prefs.setString(
      '$_keyPrefix$slot',
      jsonEncode({
        'profile': _profile.toJson(),
        'name': _name.toJson(),
        'wallGiftNames': _wallGiftNames,
      }),
    );
  }

  /// Adds [name] to the local wall list if missing (no-op when empty/dup).
  Future<void> addWallGift(String name) async {
    _ensureSlot();
    final slug = name.trim();
    if (slug.isEmpty || isOnWall(slug)) return;
    _wallGiftNames = [..._wallGiftNames, slug];
    notifyListeners();
    await _persist();
  }

  Future<void> removeWallGift(String name) async {
    _ensureSlot();
    final slug = name.trim();
    if (slug.isEmpty || !isOnWall(slug)) return;
    _wallGiftNames = [
      for (final e in _wallGiftNames)
        if (e != slug) e,
    ];
    notifyListeners();
    await _persist();
  }

  /// Toggle presence on the local gift wall. Returns whether it is now on wall.
  Future<bool> toggleWallGift(String name) async {
    _ensureSlot();
    final slug = name.trim();
    if (slug.isEmpty) return false;
    if (isOnWall(slug)) {
      await removeWallGift(slug);
      return false;
    }
    await addWallGift(slug);
    return true;
  }

  /// Solid palette + logo for profile (clears gift backdrop).
  Future<void> applyProfilePalette({
    required int colorId,
    required int emojiId,
  }) async {
    _ensureSlot();
    _profile = LocalGiftProfileStyle(
      enabled: true,
      colorId: colorId,
      emojiId: emojiId,
    );
    notifyListeners();
    await _persist();
  }

  /// Solid palette + reply logo for name (clears gift-derived name).
  Future<void> applyNamePalette({
    required int colorId,
    required int accentRgb,
    required int replyEmojiId,
  }) async {
    _ensureSlot();
    _name = LocalGiftNameStyle(
      enabled: true,
      colorId: colorId,
      accentColor: accentRgb & 0xFFFFFF,
      replyEmojiId: replyEmojiId,
    );
    notifyListeners();
    await _persist();
  }

  /// Apply upgraded gift JSON as local profile and/or name style.
  /// Clears solid palette fields for the targets being written.
  Future<void> applyFromUpgradedGift(
    Map<String, dynamic> gift, {
    required bool forProfile,
    required bool forName,
  }) async {
    _ensureSlot();
    final id = gift.int64('id') ?? 0;
    final name = gift.str('name')?.trim() ?? gift.str('title')?.trim() ?? '';
    final modelId =
        gift
            .obj('model')
            ?.obj('sticker')
            ?.obj('full_type')
            ?.int64('custom_emoji_id') ??
        gift.obj('model')?.int64('custom_emoji_id') ??
        0;
    final symbolId =
        gift
            .obj('symbol')
            ?.obj('sticker')
            ?.obj('full_type')
            ?.int64('custom_emoji_id') ??
        0;
    final colors = gift.obj('backdrop')?.obj('colors');
    final center = colors?.integer('center_color');
    final edge = colors?.integer('edge_color');
    final symbol = colors?.integer('symbol_color');
    final text = colors?.integer('text_color');

    if (forProfile) {
      _profile = LocalGiftProfileStyle(
        enabled: true,
        giftName: name,
        giftId: id,
        modelEmojiId: modelId,
        symbolEmojiId: symbolId,
        centerColor: center,
        edgeColor: edge,
        symbolColor: symbol,
        textColor: text,
      );
      // Wearing a profile gift also pins it on the local wall.
      if (name.isNotEmpty && !isOnWall(name)) {
        _wallGiftNames = [..._wallGiftNames, name];
      }
    }
    if (forName) {
      final accent = text ?? center ?? edge;
      _name = LocalGiftNameStyle(
        enabled: true,
        colorId: -1,
        giftName: name,
        giftId: id,
        accentColor: accent,
        replyEmojiId: symbolId != 0 ? symbolId : modelId,
      );
    }
    notifyListeners();
    await _persist();
  }

  Future<void> clearProfile() async {
    // Clears wear style only — wallGiftNames stays independent.
    _profile = const LocalGiftProfileStyle();
    notifyListeners();
    await _persist();
  }

  Future<void> clearName() async {
    _name = const LocalGiftNameStyle();
    notifyListeners();
    await _persist();
  }

  Future<void> clearAll() async {
    // Clears wear styles only — does not clear wallGiftNames.
    _profile = const LocalGiftProfileStyle();
    _name = const LocalGiftNameStyle();
    notifyListeners();
    await _persist();
  }

  Future<void> clearWallGifts() async {
    _ensureSlot();
    if (_wallGiftNames.isEmpty) return;
    _wallGiftNames = const [];
    notifyListeners();
    await _persist();
  }
}
