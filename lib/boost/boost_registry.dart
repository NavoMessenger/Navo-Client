//
//  boost_registry.dart
//
//  Local "My Boosts" tracker. TDLib 1.8.70 has no
//  getMyBoostStatus, so this store remembers which chats the current account
//  boosted and for how long. It is fed from successful boostChat calls and
//  from getChatBoostStatus reads, and powers the My Boosts overview.
//

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/td_client.dart';
import 'boost_models.dart';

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

/// Show the earliest upcoming expiration per chat. A later slot expiring
/// does not extend the earlier one.
List<BoostedChatRecord> recordsFromBoostSlots(
  Iterable<BoostSlot> slots,
  int now,
) {
  final records = <int, BoostedChatRecord>{};
  for (final slot in slots) {
    final id = slot.boostedChatId;
    if (id == 0 || slot.expirationDate <= now) continue;
    final old = records[id];
    records[id] = BoostedChatRecord(
      chatId: id,
      boostCount: (old?.boostCount ?? 0) + 1,
      expirationDate: old != null && old.expirationDate < slot.expirationDate
          ? old.expirationDate
          : slot.expirationDate,
      updatedAt: old != null && old.updatedAt > slot.startDate
          ? old.updatedAt
          : slot.startDate,
    );
  }
  return records.values.toList()
    ..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));
}

/// Per-account, device-local boosted-chat overview.
class BoostRegistry extends ChangeNotifier {
  BoostRegistry._();

  static final BoostRegistry shared = BoostRegistry._();

  static const _keyPrefix = 'navo.boostRegistry.v1.s';

  SharedPreferences? _prefs;
  final Map<int, Map<int, BoostedChatRecord>> _bySlot = {};

  Future<SharedPreferences> _ensurePrefs() async {
    return _prefs ??= await SharedPreferences.getInstance();
  }

  Future<void> ensureLoaded() async {
    if (_bySlot.containsKey(TdClient.shared.activeSlot)) return;
    final prefs = await _ensurePrefs();
    final slot = TdClient.shared.activeSlot;
    if (_bySlot.containsKey(slot)) return;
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
  }

  void invalidateSlot(int slot) {
    _bySlot.remove(slot);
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
    final slot = TdClient.shared.activeSlot;
    final clientId = TdClient.shared.requestClientId;
    await ensureLoaded();
    if (!TdClient.shared.isClientActiveForSlot(slot, clientId)) return;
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
    final slot = TdClient.shared.activeSlot;
    final clientId = TdClient.shared.requestClientId;
    await ensureLoaded();
    if (!TdClient.shared.isClientActiveForSlot(slot, clientId)) return;
    final records = _bySlot.putIfAbsent(slot, () => {});
    final existing = records[chatId];
    if (existing == null && boostCount == 0) return;
    if (boostCount <= 0) {
      records.remove(chatId);
      notifyListeners();
      await _persist(slot, records);
      return;
    }
    records[chatId] = BoostedChatRecord(
      chatId: chatId,
      boostCount: boostCount,
      expirationDate: existing?.expirationDate ?? 0,
      updatedAt:
          existing?.updatedAt ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
    );
    notifyListeners();
    await _persist(slot, records);
  }

  Future<void> remove(int chatId) async {
    final slot = TdClient.shared.activeSlot;
    final clientId = TdClient.shared.requestClientId;
    await ensureLoaded();
    if (!TdClient.shared.isClientActiveForSlot(slot, clientId)) return;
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
