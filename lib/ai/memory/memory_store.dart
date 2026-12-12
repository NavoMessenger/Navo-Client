//
//  memory_store.dart
//
//  Per-chat editable memory notes (local only).
//

import 'dart:convert';
import '../../auth/local_account_scope.dart';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ChatMemoryNote {
  const ChatMemoryNote({
    required this.chatId,
    required this.text,
    required this.updatedAt,
  });

  final int chatId;
  final String text;
  final DateTime updatedAt;

  Map<String, dynamic> toJson() => {
    'chatId': chatId,
    'text': text,
    'updatedAt': updatedAt.millisecondsSinceEpoch,
  };

  static ChatMemoryNote? fromJson(Map<String, dynamic> json) {
    final chatId = (json['chatId'] as num?)?.toInt();
    final text = (json['text'] as String?)?.trim() ?? '';
    if (chatId == null || text.isEmpty) return null;
    return ChatMemoryNote(
      chatId: chatId,
      text: text,
      updatedAt: DateTime.fromMillisecondsSinceEpoch(
        (json['updatedAt'] as num?)?.toInt() ?? 0,
      ),
    );
  }
}

class ChatMemoryStore extends ChangeNotifier with AccountScopedLocalData {
  ChatMemoryStore(this._prefs, {LocalAccountScope? scope}) {
    bindAccountScope(_prefs, _load, scope: scope);
    _load();
  }

  static const _key = 'ai.memory.v1';

  final SharedPreferences _prefs;
  final Map<int, ChatMemoryNote> _notes = {};

  ChatMemoryNote? noteFor(int chatId) => _notes[chatId];

  List<ChatMemoryNote> get allNotes =>
      _notes.values.toList()
        ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  bool hasNotes(int chatId) {
    final n = _notes[chatId];
    return n != null && n.text.trim().isNotEmpty;
  }

  Future<void> setNote(int chatId, String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) {
      await clear(chatId);
      return;
    }
    _notes[chatId] = ChatMemoryNote(
      chatId: chatId,
      text: trimmed,
      updatedAt: DateTime.now(),
    );
    _save();
    notifyListeners();
  }

  Future<void> clear(int chatId) async {
    if (_notes.remove(chatId) == null) return;
    _save();
    notifyListeners();
  }

  void _load() {
    _notes.clear();
    final raw = accountScope.read(_key);
    if (raw == null || raw.isEmpty) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      for (final entry in decoded.entries) {
        final value = entry.value;
        if (value is! Map) continue;
        final note = ChatMemoryNote.fromJson(Map<String, dynamic>.from(value));
        if (note != null) _notes[note.chatId] = note;
      }
    } catch (e) {
      debugPrint('Memory load failed: $e');
    }
  }

  void _save() {
    final map = <String, dynamic>{};
    for (final e in _notes.entries) {
      map['${e.key}'] = e.value.toJson();
    }
    _prefs.setString(accountScope.key(_key), jsonEncode(map));
  }
}
