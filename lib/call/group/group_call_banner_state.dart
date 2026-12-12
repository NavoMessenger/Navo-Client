import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../tdlib/json_helpers.dart';

/// A nonzero TDLib call ID can describe an empty voice/video chat. Keep the
/// candidate subscribed so a subsequent join can make it visible again.
bool shouldShowGroupCallBanner({
  required int callId,
  required bool? hasParticipants,
  required Map<String, dynamic>? call,
}) {
  if (callId == 0 || call == null) return false;
  final scheduled = (call.integer('scheduled_start_date') ?? 0) != 0;
  if (scheduled) return true;
  if (call.boolean('is_active') == false) return false;
  // An RTMP broadcast can be running before its first listener arrives.
  if (call.boolean('is_rtmp_stream') == true &&
      call.boolean('is_active') == true)
    return true;
  if (call.boolean('is_joined') == true) return true;
  if (hasParticipants != null) return hasParticipants;
  final count = call.integer('participant_count');
  return count != null && count > 0;
}

/// Local account slots are persisted and monotonically allocated (never reused
/// for another login). unique_id is TDLib's persistent group-call identity;
/// group_call_id and clientId are process-local and must not be saved here.
class GroupCallBannerDismissalStore extends ChangeNotifier {
  GroupCallBannerDismissalStore({
    Future<SharedPreferences> Function()? preferences,
  }) : _preferences = preferences ?? SharedPreferences.getInstance;
  static final shared = GroupCallBannerDismissalStore();
  static const prefix = 'navo.groupCallBanner.dismissed.v2';
  static const _maxPerAccount = 512;
  final Future<SharedPreferences> Function() _preferences;
  final _hidden = <int, Set<(int, int)>>{};
  final _loaded = <int>{};
  final _loading = <int, Future<void>>{};
  final _writes = <int, Future<void>>{};

  static String key(int slot) => '$prefix.account.$slot';
  bool contains(int slot, int chatId, int uniqueId) =>
      _hidden[slot]?.contains((chatId, uniqueId)) ?? false;

  Future<void> load(int slot) {
    if (_loaded.contains(slot)) return Future.value();
    return _loading[slot] ??= _load(slot).whenComplete(() {
      _loading.remove(slot);
    });
  }

  Future<void> _load(int slot) async {
    final prefs = await _preferences();
    final entries = _hidden.putIfAbsent(slot, () => {});
    for (final value in prefs.getStringList(key(slot)) ?? const <String>[]) {
      final parts = value.split(':');
      if (parts.length != 2) continue;
      final chat = int.tryParse(parts[0]), unique = int.tryParse(parts[1]);
      if (chat != null && chat != 0 && unique != null && unique != 0)
        entries.add((chat, unique));
    }
    while (entries.length > _maxPerAccount) {
      entries.remove(entries.first);
    }
    _loaded.add(slot);
    notifyListeners();
  }

  Future<void> dismiss(int slot, int chatId, int uniqueId) async {
    if (chatId == 0 || uniqueId == 0) return;
    await load(slot);
    final entries = _hidden.putIfAbsent(slot, () => {});
    if (entries.add((chatId, uniqueId))) notifyListeners();
    while (entries.length > _maxPerAccount) {
      entries.remove(entries.first);
    }
    // Serialize snapshots: a late disk write must not drop another dismissal.
    final previous = _writes[slot] ?? Future.value();
    late final Future<void> write;
    write =
        (() async {
          try {
            await previous;
          } catch (_) {
            /* A user retry may repair a failed write. */
          }
          final prefs = await _preferences();
          final snapshot = [
            for (final entry in _hidden[slot] ?? <(int, int)>{})
              '${entry.$1}:${entry.$2}',
          ];
          if (!await prefs.setStringList(key(slot), snapshot))
            throw StateError('Could not save banner dismissal');
        })().whenComplete(() {
          if (identical(_writes[slot], write)) _writes.remove(slot);
        });
    _writes[slot] = write;
    await write;
  }
}
