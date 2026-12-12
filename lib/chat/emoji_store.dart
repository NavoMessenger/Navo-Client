//
//  emoji_store.dart
//
//  Backs the composer's emoji panel. Standard emoji are plain Unicode
//  (EmojiCatalog); Telegram **Premium** users also get animated custom emoji,
//  loaded here grouped by their installed custom-emoji sets so the panel shows
//  one tab per pack. Recent Unicode emoji are persisted locally.
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../premium/premium_status.dart';
import 'custom_emoji.dart';
import 'sticker_item.dart';

class CustomEmojiPack {
  CustomEmojiPack({
    required this.id,
    required this.title,
    this.cover,
    required this.emoji,
  });
  final int id;
  final String title;
  final TdFileRef? cover;
  final List<StickerItem> emoji;
}

class EmojiStore extends ChangeNotifier {
  EmojiStore._();
  static final EmojiStore shared = EmojiStore._();

  static const _recentPrefsKey = 'composer_recent_emoji_v1';
  static const _recentLimit = 48;

  /// Prefer [PremiumStatus.shared.isPremium]; kept in sync for existing callers.
  bool get isPremium => PremiumStatus.shared.isPremium;
  set isPremium(bool value) {
    // No-op setter kept for reset() callers that assign false.
  }
  List<CustomEmojiPack> customPacks = [];
  List<String> recent = [];
  bool _loaded = false;
  bool _recentLoaded = false;
  bool _listeningPremium = false;

  void reset() {
    customPacks = [];
    _loaded = false;
    notifyListeners();
  }

  void loadIfNeeded() {
    _ensurePremiumListener();
    if (!_recentLoaded) {
      _recentLoaded = true;
      unawaited(_loadRecent());
    }
    if (_loaded) return;
    _loaded = true;
    unawaited(_load());
  }

  void _ensurePremiumListener() {
    if (_listeningPremium) return;
    _listeningPremium = true;
    PremiumStatus.shared.addListener(() {
      notifyListeners();
    });
    unawaited(PremiumStatus.shared.ensureStarted());
  }

  void recordRecent(String emoji) {
    final trimmed = emoji.trim();
    if (trimmed.isEmpty) return;
    recent = [
      trimmed,
      ...recent.where((e) => e != trimmed),
    ].take(_recentLimit).toList();
    notifyListeners();
    unawaited(_persistRecent());
  }

  Future<void> _loadRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_recentPrefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      recent = decoded
          .whereType<String>()
          .map((e) => e.trim())
          .where((e) => e.isNotEmpty)
          .take(_recentLimit)
          .toList();
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _persistRecent() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_recentPrefsKey, jsonEncode(recent));
    } catch (_) {}
  }

  Future<void> _load() async {
    await PremiumStatus.shared.ensureStarted();
    notifyListeners();

    // Always try to load installed custom-emoji packs. Non-Premium accounts
    // typically get an empty list from the server; we no longer hide the path
    // client-side so users can use whatever the server allows.
    try {
      final sets = await TdClient.shared.query({
        '@type': 'getInstalledStickerSets',
        'sticker_type': {'@type': 'stickerTypeCustomEmoji'},
      });
      final infos = sets.objects('sets') ?? const <Map<String, dynamic>>[];
      final result = <CustomEmojiPack>[];
      for (final info in infos) {
        final setId = info.int64('id');
        final title = info.str('title');
        if (setId == null || title == null) continue;
        try {
          final set = await TdClient.shared.query({
            '@type': 'getStickerSet',
            'set_id': setId,
          });
          final emoji = parseStickers(set.objects('stickers'));
          if (emoji.isEmpty) continue;
          result.add(
            CustomEmojiPack(
              id: setId,
              title: title,
              cover: _coverRef(info) ?? emoji.first.thumb,
              emoji: emoji,
            ),
          );
        } catch (_) {}
      }
      customPacks = result;
      notifyListeners();
    } catch (_) {}
  }

  TdFileRef? _coverRef(Map<String, dynamic> info) {
    final thumb = TDParse.fileRef(info.obj('thumbnail')?.obj('file'));
    if (thumb != null) return thumb;
    final covers = info.objects('covers');
    if (covers != null && covers.isNotEmpty) {
      return parseStickers([covers.first]).firstOrNull?.thumb;
    }
    return null;
  }
}

extension _FirstOrNull<E> on List<E> {
  E? get firstOrNull => isEmpty ? null : first;
}
