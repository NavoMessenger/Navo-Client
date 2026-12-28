//
//  briefing_controller.dart
//
//  Short-lived unread briefing cache keyed by chatId + lastUnreadId.
//

import 'dart:convert';
import '../../auth/local_account_scope.dart';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'briefing_result.dart';

class BriefingController extends ChangeNotifier with AccountScopedLocalData {
  BriefingController(this._prefs, {LocalAccountScope? scope}) {
    bindAccountScope(_prefs, _load, scope: scope);
    _load();
  }

  static const _cacheKey = 'ai.briefing.cache.v1';
  static const cacheTtl = Duration(hours: 6);

  final SharedPreferences _prefs;
  final Map<String, _CachedBriefing> _cache = {};

  String _key(int chatId, int lastUnreadId) => '$chatId:$lastUnreadId';

  BriefingResult? cached({
    required int chatId,
    required int lastUnreadId,
    String? fingerprint,
  }) {
    final entry = _cache[_key(chatId, lastUnreadId)];
    if (entry == null || entry.fingerprint != fingerprint) return null;
    if (DateTime.now().difference(entry.at) > cacheTtl) {
      _cache.remove(_key(chatId, lastUnreadId));
      _save();
      return null;
    }
    return entry.result;
  }

  void put({
    required int chatId,
    required int lastUnreadId,
    required BriefingResult result,
    String? fingerprint,
  }) {
    _cache[_key(chatId, lastUnreadId)] = _CachedBriefing(
      result: result,
      fingerprint: fingerprint,
      at: DateTime.now(),
    );
    if (_cache.length > 40) {
      final sorted = _cache.entries.toList()
        ..sort((a, b) => a.value.at.compareTo(b.value.at));
      for (final e in sorted.take(_cache.length - 40)) {
        _cache.remove(e.key);
      }
    }
    _save();
    notifyListeners();
  }

  void forgetResult(int chat, int id) {
    _cache.remove(_key(chat, id));
    _save();
    notifyListeners();
  }

  /// Flattened cache for work-memory search.
  List<({int chatId, int lastUnreadId, BriefingResult result, DateTime at})>
  get workMemoryEntries {
    final out =
        <
          ({int chatId, int lastUnreadId, BriefingResult result, DateTime at})
        >[];
    final now = DateTime.now();
    for (final e in _cache.entries) {
      if (now.difference(e.value.at) > cacheTtl) continue;
      final parts = e.key.split(':');
      if (parts.length < 2) continue;
      final chatId = int.tryParse(parts[0]);
      final lastUnreadId = int.tryParse(parts[1]);
      if (chatId == null || lastUnreadId == null) continue;
      out.add((
        chatId: chatId,
        lastUnreadId: lastUnreadId,
        result: e.value.result,
        at: e.value.at,
      ));
    }
    return out;
  }

  void _load() {
    _cache.clear();
    final raw = accountScope.read(_cacheKey);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        final atMs = (value['at'] as num?)?.toInt();
        final resultRaw = value['result'];
        if (atMs == null || resultRaw is! Map) continue;
        _cache['${entry.key}'] = _CachedBriefing(
          fingerprint: value['fingerprint'] as String?,
          result: BriefingResult.fromJson(Map<String, dynamic>.from(resultRaw)),
          at: DateTime.fromMillisecondsSinceEpoch(atMs),
        );
      }
    } catch (e) {
      debugPrint('Briefing cache load failed: $e');
    }
  }

  void _save() {
    final map = <String, dynamic>{};
    for (final e in _cache.entries) {
      map[e.key] = {
        'result': e.value.result.toJson(),
        'fingerprint': e.value.fingerprint,
        'at': e.value.at.millisecondsSinceEpoch,
      };
    }
    _prefs.setString(accountScope.key(_cacheKey), jsonEncode(map));
  }
}

class _CachedBriefing {
  const _CachedBriefing({
    required this.result,
    required this.at,
    this.fingerprint,
  });
  final String? fingerprint;
  final BriefingResult result;
  final DateTime at;
}
