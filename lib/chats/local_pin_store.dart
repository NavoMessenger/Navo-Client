//
//  local_pin_store.dart
//
//  Per-account local (device-only) pin overrides used when the Telegram
//  server pin quota is already full. Synced pins stay in TDLib; extras live
//  here so the in-app list can still float chats to the pin group.
//

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/td_client.dart';

class LocalPinStore extends ChangeNotifier {
  LocalPinStore._();

  @visibleForTesting
  LocalPinStore.testing();

  static final LocalPinStore shared = LocalPinStore._();

  static const _keyPrefix = 'drachma.localPins.v1.s';

  static String mainKey = 'main';
  static String archiveKey = 'archive';
  static String folderKey(int folderId) => 'folder:$folderId';

  SharedPreferences? _prefs;
  final Map<int, Map<String, Set<int>>> _bySlot = {};
  final Map<int, Future<void>> _slotMutations = {};
  final Map<int, int> _slotGenerations = {};

  Future<SharedPreferences> _ensurePrefs() async {
    return _prefs ??= await SharedPreferences.getInstance();
  }

  Future<void> ensureSlotLoaded({int? slot}) async {
    final targetSlot = slot ?? TdClient.shared.activeSlot;
    if (_bySlot.containsKey(targetSlot)) return;
    await _enqueueMutation(targetSlot, () => _loadSlotNow(targetSlot));
  }

  /// Must run inside this slot's mutation chain. Loads and clears share the
  /// same queue so a quickly reused numeric slot can never observe the
  /// discarded account's preferences between invalidate and remove.
  Future<void> _loadSlotNow(int targetSlot) async {
    if (_bySlot.containsKey(targetSlot)) return;
    final generation = _slotGenerations[targetSlot] ?? 0;
    final prefs = await _ensurePrefs();
    if (generation != (_slotGenerations[targetSlot] ?? 0) ||
        _bySlot.containsKey(targetSlot)) {
      return;
    }
    final raw = prefs.getString('$_keyPrefix$targetSlot');
    final parsed = <String, Set<int>>{};
    if (raw != null && raw.isNotEmpty) {
      try {
        final map = jsonDecode(raw);
        if (map is Map) {
          for (final entry in map.entries) {
            final key = entry.key.toString();
            final ids = parsePinnedIds(entry.value);
            if (ids.isNotEmpty) parsed[key] = ids;
          }
        }
      } catch (_) {}
    }
    if (generation != (_slotGenerations[targetSlot] ?? 0)) {
      return;
    }
    _bySlot[targetSlot] = parsed;
  }

  void invalidateSlot(int slot) {
    _slotGenerations[slot] = (_slotGenerations[slot] ?? 0) + 1;
    _bySlot.remove(slot);
  }

  bool isPinned(String listKey, int chatId, {int? slot}) {
    final targetSlot = slot ?? TdClient.shared.activeSlot;
    return _bySlot[targetSlot]?[listKey]?.contains(chatId) ?? false;
  }

  Set<int> pinnedIds(String listKey, {int? slot}) {
    final targetSlot = slot ?? TdClient.shared.activeSlot;
    return Set<int>.of(_bySlot[targetSlot]?[listKey] ?? const <int>{});
  }

  /// All local pins for the active account. Used to hydrate chats that TDLib
  /// has not included in its current first-page list projection yet.
  Set<int> allPinnedIds({int? slot}) {
    final targetSlot = slot ?? TdClient.shared.activeSlot;
    final ids = <int>{};
    for (final list in _bySlot[targetSlot]?.values ?? const <Set<int>>[]) {
      ids.addAll(list);
    }
    return ids;
  }

  bool isPinnedAnywhere(int chatId, {int? slot}) {
    final targetSlot = slot ?? TdClient.shared.activeSlot;
    return _bySlot[targetSlot]?.values.any((ids) => ids.contains(chatId)) ??
        false;
  }

  @visibleForTesting
  static Set<int> parsePinnedIds(Object? raw) {
    if (raw is! List) return const <int>{};
    final parsed = <int>{};
    for (final rawId in raw) {
      final id = switch (rawId) {
        num() => rawId.toInt(),
        String() => int.tryParse(rawId),
        _ => null,
      };
      if (id != null && id > 0) parsed.add(id);
    }
    return parsed;
  }

  Future<void> setPinned(String listKey, int chatId, bool pinned, {int? slot}) {
    final targetSlot = slot ?? TdClient.shared.activeSlot;
    final generation = _slotGenerations[targetSlot] ?? 0;
    return _enqueueMutation(targetSlot, () async {
      if (generation != (_slotGenerations[targetSlot] ?? 0)) return;
      await _loadSlotNow(targetSlot);
      if (generation != (_slotGenerations[targetSlot] ?? 0)) return;
      final lists = _bySlot.putIfAbsent(targetSlot, () => {});
      final ids = lists.putIfAbsent(listKey, () => <int>{});
      if (pinned) {
        if (!ids.add(chatId)) return;
      } else {
        if (!ids.remove(chatId)) return;
        if (ids.isEmpty) lists.remove(listKey);
      }
      await _persist(targetSlot, generation: generation);
      notifyListeners();
    });
  }

  /// Permanently removes device-only pin state for a discarded account slot.
  /// Incrementing its generation first invalidates writes that began before
  /// logout; a later account may safely reuse the numeric slot.
  Future<void> clearSlot(int slot) {
    invalidateSlot(slot);
    final clearGeneration = _slotGenerations[slot] ?? 0;
    return _enqueueMutation(slot, () async {
      final prefs = await _ensurePrefs();
      await prefs.remove('$_keyPrefix$slot');
      if (clearGeneration == (_slotGenerations[slot] ?? 0)) {
        _bySlot.remove(slot);
      }
      notifyListeners();
    });
  }

  Future<void> _enqueueMutation(int slot, Future<void> Function() mutation) {
    final previous = _slotMutations[slot] ?? Future<void>.value();
    final operation = () async {
      try {
        await previous;
      } catch (_) {}
      await mutation();
    }();
    late final Future<void> tracked;
    tracked = operation.whenComplete(() {
      if (identical(_slotMutations[slot], tracked)) {
        _slotMutations.remove(slot);
      }
    });
    _slotMutations[slot] = tracked;
    return tracked;
  }

  Future<void> _persist(int slot, {required int generation}) async {
    if (generation != (_slotGenerations[slot] ?? 0)) return;
    final prefs = await _ensurePrefs();
    if (generation != (_slotGenerations[slot] ?? 0)) return;
    final lists = _bySlot[slot] ?? const <String, Set<int>>{};
    final encoded = <String, List<int>>{
      for (final e in lists.entries)
        if (e.value.isNotEmpty) e.key: e.value.toList()..sort(),
    };
    final key = '$_keyPrefix$slot';
    if (encoded.isEmpty) {
      await prefs.remove(key);
    } else {
      await prefs.setString(key, jsonEncode(encoded));
    }
  }
}

/// TDLib's pin-quota wording is server/version/localisation dependent.  Keep
/// the fallback decision shared by every pin entry point so a full official
/// quota always becomes a device-only pin instead of a failed action.
bool isServerPinLimitError(Object error) {
  final message = error is TdError ? error.message : error.toString();
  final normalized = message.trim().toLowerCase().replaceAll('_', ' ');
  final mentionsPin =
      normalized.contains('pin') || normalized.contains('pinned');
  final mentionsQuota =
      normalized.contains('limit') ||
      normalized.contains('maximum') ||
      normalized.contains('max ') ||
      normalized.contains('too many') ||
      normalized.contains('too much') ||
      normalized.contains('reached') ||
      normalized.contains('exceeded') ||
      normalized.contains('many') ||
      normalized.contains('much');
  return mentionsPin && mentionsQuota;
}
