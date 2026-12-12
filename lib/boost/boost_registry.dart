//
//  boost_registry.dart
//
//  Local "My Boosts" tracker. TDLib 1.8.65 (the pinned build) has no
//  getMyBoostStatus, so this store remembers which chats the current account
//  boosted and for how long. It is fed from successful boostChat calls and
//  from getChatBoostStatus reads, and powers the My Boosts overview.
//

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/td_client.dart';

class BoostedChatRecord {
  const BoostedChatRecord({
    required this.chatId,
    required this.boostCount,
    required this.expirationDate,
    required this.updatedAt,
  });

  factory BoostedChatRecord.fromJson(Map<String, dynamic> json) =>
      BoostedChatRecord(
        chatId: json['chat_id'] is num
            ? (json['chat_id'] as num).toInt()
            : int.tryParse(json['chat_id']?.toString() ?? '') ?? 0,
        boostCount: json['boost_count'] is num
            ? (json['boost_count'] as num).toInt()
            : 0,
        expirationDate: json['expiration_date'] is num
            ? (json['expiration_date'] as num).toInt()
            : 0,
        updatedAt: json['updated_at'] is num
            ? (json['updated_at'] as num).toInt()
            : 0,
      );

  final int chatId;
  final int boostCount;
  final int expirationDate;
  final int updatedAt;

  Map<String, dynamic> toJson() => {
    'chat_id': chatId,
    'boost_count': boostCount,
    'expiration_date': expirationDate,
    'updated_at': updatedAt,
  };
}

/// Per-account, device-local boosted-chat overview.
class BoostRegistry extends ChangeNotifier {
  BoostRegistry._();

  static final BoostRegistry shared = BoostRegistry._();

  static const _keyPrefix = 'navo.boostRegistry.v1.s';

  SharedPreferences? _prefs;
  final Map<int, Map<int, BoostedChatRecord>> _bySlot = {};
  bool _loaded = false;

  Future<SharedPreferences> _ensurePrefs() async {
    return _prefs ??= await SharedPreferences.getInstance();
  }

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    final prefs = await _ensurePrefs();
    final slot = TdClient.shared.activeSlot;
    if (_bySlot.containsKey(slot)) {
      _loaded = true;
      return;
    }
    final raw = prefs.getString('$_keyPrefix$slot');
    final records = <int, BoostedChatRecord>{};
    if (raw != null && raw.isNotEmpty) {
      try {
        final map = jsonDecode(raw);
        if (map is Map) {
          for (final entry in map.entries) {
            final value = entry.value;
            if (value is! Map) continue;
            final record = BoostedChatRecord.fromJson(
              Map<String, dynamic>.from(value),
            );
            if (record.chatId != 0) records[record.chatId] = record;
          }
        }
      } catch (_) {}
    }
    _bySlot[slot] = records;
    _loaded = true;
  }

  void invalidateSlot(int slot) {
    _bySlot.remove(slot);
    _loaded = false;
  }

  /// Boosted chats for the active account, most recent first.
  Future<List<BoostedChatRecord>> boostedChats() async {
    await ensureLoaded();
    final records = List<BoostedChatRecord>.of(
      _bySlot[TdClient.shared.activeSlot]?.values ?? const [],
    );
    records.sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
    return records;
  }

  /// Records a successful boostChat(result) for [chatId].
  Future<void> recordApplied({
    required int chatId,
    required int boostCount,
    required int expirationDate,
  }) async {
    await ensureLoaded();
    final slot = TdClient.shared.activeSlot;
    final records = _bySlot.putIfAbsent(slot, () => {});
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    records[chatId] = BoostedChatRecord(
      chatId: chatId,
      boostCount: boostCount,
      expirationDate: expirationDate > 0
          ? expirationDate
          : (records[chatId]?.expirationDate ?? 0),
      updatedAt: now,
    );
    notifyListeners();
    await _persist(slot, records);
  }

  /// Refreshes the slot count from a getChatBoostStatus read; keeps the last
  /// known expiration when the status no longer reports one.
  Future<void> recordStatus(int chatId, int boostCount) async {
    await ensureLoaded();
    final slot = TdClient.shared.activeSlot;
    final records = _bySlot.putIfAbsent(slot, () => {});
    final existing = records[chatId];
    if (existing == null) return;
    records[chatId] = BoostedChatRecord(
      chatId: chatId,
      boostCount: boostCount,
      expirationDate: existing.expirationDate,
      updatedAt: existing.updatedAt,
    );
    notifyListeners();
    await _persist(slot, records);
  }

  Future<void> remove(int chatId) async {
    await ensureLoaded();
    final slot = TdClient.shared.activeSlot;
    final records = _bySlot[slot];
    if (records == null || records.remove(chatId) == null) return;
    notifyListeners();
    await _persist(slot, records);
  }

  Future<void> _persist(int slot, Map<int, BoostedChatRecord> records) async {
    final prefs = await _ensurePrefs();
    await prefs.setString(
      '$_keyPrefix$slot',
      jsonEncode({
        for (final entry in records.entries)
          '${entry.key}': entry.value.toJson(),
      }),
    );
  }
}
