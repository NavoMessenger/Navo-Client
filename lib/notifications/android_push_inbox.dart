import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'notification_store.dart';

const androidPushInboxLimit = 32;
const androidPushInboxTtl = Duration(hours: 24);

enum AndroidGenericPresentation { none, presenting, presented }

@immutable
class AndroidPushInboxItem {
  const AndroidPushInboxItem({
    required this.id,
    required this.payload,
    required this.receiverId,
    required this.receivedAt,
    required this.opened,
    this.systemPresented = false,
    this.genericShown = false,
    this.genericPresentation = AndroidGenericPresentation.none,
    this.remoteMessageId,
  });

  factory AndroidPushInboxItem.fromJson(Map<String, dynamic> json) {
    final id = json['id']?.toString() ?? '';
    final payload = json['payload']?.toString() ?? '';
    final receivedAt = DateTime.tryParse(json['received_at']?.toString() ?? '');
    if (id.isEmpty || payload.isEmpty || receivedAt == null) {
      throw const FormatException('Invalid Android push inbox item');
    }
    final rawReceiverId = json['receiver_id'];
    return AndroidPushInboxItem(
      id: id,
      payload: payload,
      receiverId: rawReceiverId is int
          ? rawReceiverId
          : int.tryParse(rawReceiverId?.toString() ?? '') ?? 0,
      receivedAt: receivedAt.toUtc(),
      opened: json['opened'] == true,
      systemPresented: json['system_presented'] == true,
      genericShown: json['generic_shown'] == true,
      genericPresentation: AndroidGenericPresentation.values.firstWhere(
        (value) => value.name == json['generic_presentation'],
        orElse: () => json['generic_shown'] == true
            ? AndroidGenericPresentation.presented
            : AndroidGenericPresentation.none,
      ),
      remoteMessageId: json['remote_message_id']?.toString(),
    );
  }

  final String id;
  final String payload;
  final int receiverId;
  final DateTime receivedAt;
  final bool opened;
  final bool systemPresented;
  final bool genericShown;
  final AndroidGenericPresentation genericPresentation;
  bool get genericMayBeShown =>
      genericShown || genericPresentation != AndroidGenericPresentation.none;
  final String? remoteMessageId;

  Map<String, dynamic> toJson() => {
    'id': id,
    'payload': payload,
    'receiver_id': receiverId,
    'received_at': receivedAt.toUtc().toIso8601String(),
    'opened': opened,
    'system_presented': systemPresented,
    'generic_shown': genericShown,
    'generic_presentation': genericPresentation.name,
    if (remoteMessageId != null) 'remote_message_id': remoteMessageId,
  };

  AndroidPushInboxItem copyWith({
    bool? opened,
    bool? systemPresented,
    String? remoteMessageId,
    bool? genericShown,
    AndroidGenericPresentation? genericPresentation,
  }) => AndroidPushInboxItem(
    id: id,
    payload: payload,
    receiverId: receiverId,
    receivedAt: receivedAt,
    opened: opened ?? this.opened,
    systemPresented: systemPresented ?? this.systemPresented,
    genericShown: genericShown ?? this.genericShown,
    genericPresentation: genericPresentation ?? this.genericPresentation,
    remoteMessageId: remoteMessageId ?? this.remoteMessageId,
  );
}

/// Durable FCM inbox sharing a transaction store with delivery and action state.
class AndroidPushInbox {
  const AndroidPushInbox({this.directoryOverride});
  final Directory? directoryOverride;
  NotificationStore get store =>
      NotificationStore(directoryOverride: directoryOverride);

  @visibleForTesting
  static String idForPayload(String payload) =>
      sha256.convert(utf8.encode(payload)).toString();

  Future<AndroidPushInboxItem> enqueue(
    String payload, {
    required int receiverId,
    bool opened = false,
    bool systemPresented = false,
    bool genericShown = false,
    String? remoteMessageId,
    DateTime? receivedAt,
  }) async {
    await store.migrate('push', 'push-inbox');
    final id = idForPayload(payload);
    return store.transaction((tx) {
      final raw = tx.read('push', id);
      final existing = raw == null ? null : AndroidPushInboxItem.fromJson(raw);
      final item =
          existing?.copyWith(
            opened: existing.opened || opened,
            systemPresented: existing.systemPresented || systemPresented,
            remoteMessageId: existing.remoteMessageId ?? remoteMessageId,
            genericShown: existing.genericShown || genericShown,
          ) ??
          AndroidPushInboxItem(
            id: id,
            payload: payload,
            receiverId: receiverId,
            receivedAt: (receivedAt ?? DateTime.now()).toUtc(),
            opened: opened,
            systemPresented: systemPresented,
            genericShown: genericShown,
            genericPresentation: genericShown
                ? AndroidGenericPresentation.presented
                : AndroidGenericPresentation.none,
            remoteMessageId: remoteMessageId,
          );
      tx.write('push', id, item.toJson());
      return item;
    });
  }

  Future<List<AndroidPushInboxItem>> pending({
    DateTime? now,
    FutureOr<void> Function(AndroidPushInboxItem item)? onPruned,
  }) async {
    await store.migrate('push', 'push-inbox');
    final pruned = await prune(now: now);
    final items = await store.transaction(
      (tx) =>
          tx.all('push').map(AndroidPushInboxItem.fromJson).toList()
            ..sort((a, b) => a.receivedAt.compareTo(b.receivedAt)),
    );
    if (onPruned != null) {
      final retained = items.map((e) => e.receiverId).toSet();
      for (final item in pruned) {
        if (!retained.contains(item.receiverId)) await onPruned(item);
      }
    }
    return items;
  }

  Future<AndroidPushInboxItem?> find(String id) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) return null;
    await store.migrate('push', 'push-inbox');
    return store.transaction((tx) {
      final raw = tx.read('push', id);
      return raw == null ? null : AndroidPushInboxItem.fromJson(raw);
    });
  }

  Future<void> _update(
    String id,
    AndroidPushInboxItem Function(AndroidPushInboxItem) change,
  ) => store.transaction((tx) {
    final raw = tx.read('push', id);
    if (raw != null)
      tx.write('push', id, change(AndroidPushInboxItem.fromJson(raw)).toJson());
  });
  Future<void> markOpened(String id) =>
      _update(id, (e) => e.copyWith(opened: true));
  Future<void> markGenericShown(String id) => _update(
    id,
    (e) => e.copyWith(
      genericShown: true,
      genericPresentation: AndroidGenericPresentation.presented,
    ),
  );
  Future<void> markGenericPresenting(String id) => _update(
    id,
    (e) =>
        e.copyWith(genericPresentation: AndroidGenericPresentation.presenting),
  );
  Future<void> remove(String id) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) return;
    await store.transaction((tx) => tx.remove('push', id));
  }

  Future<List<AndroidPushInboxItem>> prune({
    DateTime? now,
  }) => store.transaction((tx) {
    final cutoff = (now ?? DateTime.now()).toUtc().subtract(
      androidPushInboxTtl,
    );
    final items = tx.all('push').map(AndroidPushInboxItem.fromJson).toList()
      ..sort((a, b) => b.receivedAt.compareTo(a.receivedAt));
    final removed = <AndroidPushInboxItem>[];
    var unreferenced = 0;
    for (final item in items) {
      // A visible generic/remote alert or an explicit tap must retain its target.
      if (item.opened || item.genericMayBeShown || item.systemPresented)
        continue;
      if (item.receivedAt.isBefore(cutoff) ||
          ++unreferenced > androidPushInboxLimit) {
        tx.remove('push', item.id);
        removed.add(item);
      }
    }
    return removed;
  });
}
