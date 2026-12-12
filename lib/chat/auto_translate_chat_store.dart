//
//  auto_translate_chat_store.dart
//
//  Per-chat auto-translate overrides (default inherited from global settings), persisted in
//  SharedPreferences so the choice survives restarts.
//

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AutoTranslateChatStore extends ChangeNotifier {
  AutoTranslateChatStore(this._prefs) {
    _load();
  }

  static const _key = 'translation.autoTranslateChats.v1';

  final SharedPreferences _prefs;
  final Map<int, bool> _chatPrefs = {};

  void _load() {
    final raw = _prefs.getString(_key);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          final id = int.tryParse(entry.key.toString());
          if (id == null) continue;
          _chatPrefs[id] = entry.value == true;
        }
      }
    } catch (_) {}
  }

  String _overrideKey(int accountId, int chatId) => '$_key.$accountId.$chatId';

  bool isChatEnabled(
    int chatId, {
    required bool defaultEnabled,
    int? accountId,
  }) {
    final override = accountId == null
        ? null
        : _prefs.getBool(_overrideKey(accountId, chatId));
    return override ?? (defaultEnabled && _chatPrefs[chatId] != false);
  }

  void setChatEnabled(int chatId, bool value, {int? accountId}) {
    if (accountId == null) {
      if (_chatPrefs[chatId] == value) return;
      _chatPrefs[chatId] = value;
      _persist();
    } else {
      final key = _overrideKey(accountId, chatId);
      if (_prefs.getBool(key) == value) return;
      _prefs.setBool(key, value);
    }
    notifyListeners();
  }

  void _persist() {
    _prefs.setString(
      _key,
      jsonEncode({for (final e in _chatPrefs.entries) '${e.key}': e.value}),
    );
  }
}
