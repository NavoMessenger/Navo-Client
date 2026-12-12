//
//  read_later_store.dart
//
//  Local "稍后读" inbox: chatId + messageId refs persisted in SharedPreferences.
//

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/td_models.dart';
import '../auth/local_account_scope.dart';

class ReadLaterItem {
  const ReadLaterItem({
    required this.chatId,
    required this.messageId,
    required this.chatTitle,
    required this.preview,
    required this.date,
    required this.addedAt,
    this.read = false,
  });

  final int chatId;
  final int messageId;
  final String chatTitle;
  final String preview;
  final int date;
  final int addedAt;
  final bool read;

  String get key => '$chatId:$messageId';

  ReadLaterItem copyWith({bool? read}) => ReadLaterItem(
    chatId: chatId,
    messageId: messageId,
    chatTitle: chatTitle,
    preview: preview,
    date: date,
    addedAt: addedAt,
    read: read ?? this.read,
  );

  Map<String, dynamic> toJson() => {
    'chatId': chatId,
    'messageId': messageId,
    'chatTitle': chatTitle,
    'preview': preview,
    'date': date,
    'addedAt': addedAt,
    'read': read,
  };

  static ReadLaterItem? fromJson(Map<String, dynamic> json) {
    final chatId = (json['chatId'] as num?)?.toInt();
    final messageId = (json['messageId'] as num?)?.toInt();
    if (chatId == null || messageId == null) return null;
    return ReadLaterItem(
      chatId: chatId,
      messageId: messageId,
      chatTitle: (json['chatTitle'] as String?)?.trim() ?? '',
      preview: (json['preview'] as String?)?.trim() ?? '',
      date: (json['date'] as num?)?.toInt() ?? 0,
      addedAt: (json['addedAt'] as num?)?.toInt() ?? 0,
      read: json['read'] == true,
    );
  }

  static ReadLaterItem fromMessage({
    required ChatMessage message,
    required int chatId,
    required String chatTitle,
  }) {
    final text = message.text.trim();
    final preview = text.isNotEmpty
        ? text
        : ((message.contentType ?? '').isNotEmpty
              ? '[${message.contentType}]'
              : '');
    return ReadLaterItem(
      chatId: chatId,
      messageId: message.id,
      chatTitle: chatTitle,
      preview: preview.length > 200 ? '${preview.substring(0, 200)}…' : preview,
      date: message.date,
      addedAt: DateTime.now().millisecondsSinceEpoch,
    );
  }
}

class ReadLaterStore extends ChangeNotifier with AccountScopedLocalData {
  ReadLaterStore._();
  @visibleForTesting
  ReadLaterStore.forTesting();
  static final ReadLaterStore shared = ReadLaterStore._();

  static const _prefsKey = 'navo.readLater.items';

  SharedPreferences? _prefs;
  List<ReadLaterItem> _items = const [];

  List<ReadLaterItem> get items => List.unmodifiable(_items);
  int get unreadCount => _items.where((i) => !i.read).length;

  void initialize(SharedPreferences prefs, {LocalAccountScope? scope}) {
    _prefs = prefs;
    bindAccountScope(prefs, _load, scope: scope);
    _load();
  }

  void _load() {
    final raw = accountScope.read(_prefsKey);
    if (raw == null || raw.isEmpty) {
      _items = const [];
      return;
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) {
        _items = const [];
        return;
      }
      final out = <ReadLaterItem>[];
      for (final entry in decoded) {
        if (entry is! Map) continue;
        final item = ReadLaterItem.fromJson(Map<String, dynamic>.from(entry));
        if (item != null) out.add(item);
      }
      out.sort((a, b) => b.addedAt.compareTo(a.addedAt));
      _items = out;
    } catch (error) {
      debugPrint('ReadLater load failed: $error');
      _items = const [];
    }
  }

  Future<void> _save() async {
    final encoded = jsonEncode(_items.map((e) => e.toJson()).toList());
    await _prefs?.setString(accountScope.key(_prefsKey), encoded);
  }

  bool contains({required int chatId, required int messageId}) {
    return _items.any((i) => i.chatId == chatId && i.messageId == messageId);
  }

  Future<bool> add(ReadLaterItem item) async {
    if (contains(chatId: item.chatId, messageId: item.messageId)) {
      return false;
    }
    _items = [item, ..._items];
    await _save();
    notifyListeners();
    return true;
  }

  Future<void> remove({required int chatId, required int messageId}) async {
    final next = _items
        .where((i) => !(i.chatId == chatId && i.messageId == messageId))
        .toList();
    if (next.length == _items.length) return;
    _items = next;
    await _save();
    notifyListeners();
  }

  Future<void> markRead({required int chatId, required int messageId}) async {
    var changed = false;
    _items = _items.map((item) {
      if (item.chatId == chatId && item.messageId == messageId && !item.read) {
        changed = true;
        return item.copyWith(read: true);
      }
      return item;
    }).toList();
    if (!changed) return;
    await _save();
    notifyListeners();
  }

  Future<void> clear() async {
    _items = const [];
    await _save();
    notifyListeners();
  }
}
