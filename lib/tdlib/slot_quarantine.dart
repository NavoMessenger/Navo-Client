import 'dart:convert';
import 'dart:io';

/// Quarantine is a reversible move, never an authorization revocation. A small
/// write-ahead journal lets startup finish a move before opening any clients.
class SlotQuarantine {
  SlotQuarantine(this.supportDirectory);
  final String supportDirectory;
  Directory get root => Directory('$supportDirectory/tdlib-quarantine');
  String sourcePath(int slot) => slot == 0
      ? '$supportDirectory/tdlib'
      : '$supportDirectory/tdlib/account-$slot';

  Future<List<Map<String, dynamic>>> pending() async {
    if (!await root.exists()) return [];
    final result = <Map<String, dynamic>>[];
    await for (final file in root.list()) {
      if (file is! File || !file.path.endsWith('.pending.json')) continue;
      final record =
          jsonDecode(await file.readAsString()) as Map<String, dynamic>;
      final slot = record['slot'];
      final id = record['id'];
      if (slot is! int ||
          slot < 0 ||
          id is! String ||
          !RegExp(r'^slot-\d+-\d+$').hasMatch(id)) {
        throw const FormatException('Invalid slot quarantine journal');
      }
      result.add(record);
    }
    return result;
  }

  Future<Map<String, dynamic>> stage(int slot, String reason) async {
    await root.create(recursive: true);
    final id = 'slot-$slot-${DateTime.now().microsecondsSinceEpoch}';
    final record = <String, dynamic>{
      'version': 1,
      'id': id,
      'slot': slot,
      'reason': reason,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
    };
    final temp = File('${root.path}/$id.tmp');
    await temp.writeAsString(jsonEncode(record), flush: true);
    await temp.rename('${root.path}/$id.pending.json');
    return record;
  }

  Future<void> finish(Map<String, dynamic> record) async {
    final slot = record['slot'] as int;
    final id = record['id'] as String;
    final source = Directory(sourcePath(slot));
    final destination = Directory('${root.path}/$id');
    if (slot == 0) {
      await destination.create(recursive: true);
      if (await source.exists()) {
        await for (final item in source.list(followLinks: false)) {
          final name = item.uri.pathSegments.where((s) => s.isNotEmpty).last;
          // Slot zero is the parent of all other account directories.
          if (name.startsWith('account-')) continue;
          final target = '${destination.path}/$name';
          if (await FileSystemEntity.type(target) !=
              FileSystemEntityType.notFound) {
            throw StateError('Quarantine destination already exists');
          }
          await item.rename(target);
        }
      }
    } else if (await source.exists()) {
      if (await destination.exists()) {
        throw StateError('Quarantine destination already exists');
      }
      await source.rename(destination.path);
    }
    // Keep the slot's unsynced discovery database recoverable with the login.
    // A pending journal can be replayed after either directory was moved.
    final discovery = Directory('$supportDirectory/discovery/$slot');
    if (await discovery.exists()) {
      final target = Directory('${root.path}/$id.discovery');
      if (await target.exists())
        throw StateError('Discovery already quarantined');
      await discovery.rename(target.path);
    }
    final journal = File('${root.path}/$id.pending.json');
    if (await journal.exists()) await journal.rename('${root.path}/$id.json');
  }
}

/// Identity includes both user and authorization fingerprint. Sharing a user
/// alone is never enough evidence to remove a different device session.
Map<int, int> duplicateAuthorizationSlots(
  Map<int, String> identities, {
  required int activeSlot,
  required Set<int> protectedSlots,
}) {
  final groups = <String, List<int>>{};
  for (final entry in identities.entries) {
    groups.putIfAbsent(entry.value, () => []).add(entry.key);
  }
  final result = <int, int>{};
  for (final slots in groups.values) {
    slots.sort();
    final keeper = slots.contains(activeSlot)
        ? activeSlot
        : slots.firstWhere(protectedSlots.contains, orElse: () => slots.first);
    for (final slot in slots) {
      if (slot != keeper && !protectedSlots.contains(slot)) {
        result[slot] = keeper;
      }
    }
  }
  return result;
}

typedef SlotSessionIdentity = ({int userId, int sessionId, bool isRecovery});

/// Cloud evidence is an exact (user, server-session) match from a verified
/// canonical record. Device names alone never authorize isolation.
Map<int, String> planHistoricalSlotQuarantine({
  required Map<int, SlotSessionIdentity> sessions,
  required Set<int> emptyLoginSlots,
  required Set<String> verifiedCloudSessions,
  required int activeSlot,
  required Set<int> protectedSlots,
}) {
  final protected = {...protectedSlots, activeSlot};
  final identities = {
    for (final entry in sessions.entries)
      entry.key: '${entry.value.userId}:${entry.value.sessionId}',
  };
  final reasons = <int, String>{
    for (final slot in duplicateAuthorizationSlots(
      identities,
      activeSlot: activeSlot,
      protectedSlots: protected,
    ).keys)
      slot: 'duplicate_server_session',
    for (final slot in emptyLoginSlots) slot: 'abandoned_empty_login',
  };
  for (final entry in sessions.entries) {
    final identity = entry.value;
    if (!identity.isRecovery ||
        !verifiedCloudSessions.contains(identities[entry.key])) {
      continue;
    }
    final hasDeviceSession = sessions.entries.any(
      (other) =>
          other.key != entry.key &&
          other.value.userId == identity.userId &&
          !other.value.isRecovery &&
          !reasons.containsKey(other.key),
    );
    if (hasDeviceSession) reasons[entry.key] = 'backed_icloud_recovery';
  }
  reasons.removeWhere((slot, _) => protected.contains(slot));
  return reasons;
}
