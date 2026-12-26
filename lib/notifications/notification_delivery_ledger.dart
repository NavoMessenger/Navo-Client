import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'notification_store.dart';

enum NotificationClaim { denied, normal, quiet }

const notificationDeliveryLedgerTtl = Duration(hours: 24);

enum NotificationPresentationOwner {
  remoteSystem,
  genericLocal,
  detailedLocal,
  noVisual,
}

enum NotificationDeliveryStatus {
  received,
  processing,
  presenting,
  presented,
  opened,
  removed,
  unavailable,
  invalid,
  cancelled,
}

enum NotificationDeliveryChannel {
  none,
  remoteSystem,
  pushGeneric,
  messages,
  messagesSilent,
}

@immutable
class NotificationRouteTarget {
  const NotificationRouteTarget({
    required this.accountSlot,
    this.chatId,
    this.messageId,
    this.threadId,
    this.directMessagesTopic = false,
  });

  final int accountSlot;
  final int? chatId;
  final int? messageId;
  final int? threadId;
  final bool directMessagesTopic;

  factory NotificationRouteTarget.fromRecord(NotificationDeliveryRecord value) {
    return NotificationRouteTarget(
      accountSlot: value.accountSlot!,
      chatId: value.chatId,
      messageId: value.messageId,
      threadId: value.threadId,
      directMessagesTopic: value.directMessagesTopic,
    );
  }
}

@immutable
class NotificationDeliveryRecord {
  const NotificationDeliveryRecord({
    required this.id,
    required this.receiverId,
    required this.accountSlot,
    required this.owner,
    required this.status,
    required this.receivedAt,
    this.accountKey,
    this.telegramUserId,
    this.remoteMessageId,
    this.remoteRequestId,
    this.remoteTag,
    this.parentDeliveryId,
    this.remotePayloadDigest,
    this.notificationGroupId,
    this.notificationId,
    this.chatId,
    this.messageId,
    this.threadId,
    this.directMessagesTopic = false,
    this.replyAllowed = false,
    this.hasAmbiguousChat = false,
    this.hasAmbiguousAccount = false,
    this.hasAmbiguousTarget = false,
    this.systemNotificationId,
    this.channel = NotificationDeliveryChannel.none,
    this.alertAlreadyEmitted = false,
    this.lastFailureStage,
  });

  /// A processPushNotification call can overlap independent live updates.
  /// Only correlate a delivery with a compatible account and exact known target.
  bool matchesNotification({
    required int accountSlot,
    required String accountKey,
    required int groupId,
    required int notificationId,
    required int chatId,
    required int? messageId,
  }) {
    return !hasAmbiguousAccount &&
        !hasAmbiguousChat &&
        !hasAmbiguousTarget &&
        (this.accountSlot == null || this.accountSlot == accountSlot) &&
        (this.accountKey == null || this.accountKey == accountKey) &&
        (notificationGroupId == null || notificationGroupId == groupId) &&
        (this.notificationId == null ||
            this.notificationId == notificationId) &&
        (this.chatId == null || this.chatId == chatId) &&
        (this.messageId == null || this.messageId == messageId);
  }

  factory NotificationDeliveryRecord.fromJson(Map<String, dynamic> json) {
    int? integer(String key) => switch (json[key]) {
      final int value => value,
      final Object value => int.tryParse(value.toString()),
      _ => null,
    };
    final id = json['id']?.toString() ?? '';
    final receivedAt = DateTime.tryParse(json['received_at']?.toString() ?? '');
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id) || receivedAt == null) {
      throw const FormatException('Invalid notification delivery record');
    }
    return NotificationDeliveryRecord(
      id: id,
      receiverId: integer('receiver_id') ?? 0,
      accountSlot: integer('account_slot'),
      owner: NotificationPresentationOwner.values.firstWhere(
        (value) => value.name == json['owner'],
        orElse: () => NotificationPresentationOwner.noVisual,
      ),
      status: NotificationDeliveryStatus.values.firstWhere(
        (value) => value.name == json['status'],
        orElse: () => NotificationDeliveryStatus.received,
      ),
      receivedAt: receivedAt.toUtc(),
      accountKey: json['account_key']?.toString(),
      telegramUserId: integer('telegram_user_id'),
      remoteMessageId: json['remote_message_id']?.toString(),
      remoteRequestId: json['remote_request_id']?.toString(),
      remoteTag: json['remote_tag']?.toString(),
      parentDeliveryId: json['parent_delivery_id']?.toString(),
      remotePayloadDigest: json['remote_payload_digest']?.toString(),
      notificationGroupId: integer('notification_group_id'),
      notificationId: integer('notification_id'),
      chatId: integer('chat_id'),
      messageId: integer('message_id'),
      threadId: integer('thread_id'),
      directMessagesTopic: json['direct_messages_topic'] == true,
      replyAllowed: json['reply_allowed'] == true,
      hasAmbiguousChat: json['has_ambiguous_chat'] == true,
      hasAmbiguousAccount: json['has_ambiguous_account'] == true,
      hasAmbiguousTarget: json['has_ambiguous_target'] == true,
      systemNotificationId: integer('system_notification_id'),
      channel: NotificationDeliveryChannel.values.firstWhere(
        (value) => value.name == json['channel'],
        orElse: () => NotificationDeliveryChannel.none,
      ),
      alertAlreadyEmitted: json['alert_already_emitted'] == true,
      lastFailureStage: json['last_failure_stage']?.toString(),
    );
  }

  final String id;
  final int receiverId;
  final int? accountSlot;
  final NotificationPresentationOwner owner;
  final NotificationDeliveryStatus status;
  final DateTime receivedAt;
  final String? accountKey;
  final int? telegramUserId;
  final String? remoteMessageId;
  final String? remoteRequestId;
  final String? remoteTag;
  final String? parentDeliveryId;
  final String? remotePayloadDigest;
  final int? notificationGroupId;
  final int? notificationId;
  final int? chatId;
  final int? messageId;
  final int? threadId;
  final bool directMessagesTopic;
  // Presentation hint only. The action rechecks live chat permissions.
  final bool replyAllowed;
  final bool hasAmbiguousChat;
  final bool hasAmbiguousAccount;
  final bool hasAmbiguousTarget;
  final int? systemNotificationId;
  final NotificationDeliveryChannel channel;
  final bool alertAlreadyEmitted;
  final String? lastFailureStage;

  bool get isTerminal => switch (status) {
    NotificationDeliveryStatus.opened ||
    NotificationDeliveryStatus.removed ||
    NotificationDeliveryStatus.unavailable ||
    NotificationDeliveryStatus.invalid ||
    NotificationDeliveryStatus.cancelled => true,
    _ => false,
  };

  bool get hasExactMessageRoute =>
      accountSlot != null &&
      accountKey?.isNotEmpty == true &&
      notificationGroupId != null &&
      notificationId != null &&
      (chatId ?? 0) != 0 &&
      (messageId ?? 0) > 0 &&
      !hasAmbiguousAccount &&
      !hasAmbiguousChat &&
      !hasAmbiguousTarget;

  bool get isDeliveredRemoteAlert =>
      owner == NotificationPresentationOwner.remoteSystem &&
      status == NotificationDeliveryStatus.presented &&
      alertAlreadyEmitted;

  bool get isDeliveredAppleAlert =>
      isDeliveredRemoteAlert && remoteRequestId?.isNotEmpty == true;

  Map<String, dynamic> toJson() => {
    'id': id,
    'receiver_id': receiverId,
    if (accountKey != null) 'account_key': accountKey,
    if (telegramUserId != null) 'telegram_user_id': telegramUserId,
    if (accountSlot != null) 'account_slot': accountSlot,
    'owner': owner.name,
    'status': status.name,
    'received_at': receivedAt.toUtc().toIso8601String(),
    if (remoteMessageId != null) 'remote_message_id': remoteMessageId,
    if (remoteRequestId != null) 'remote_request_id': remoteRequestId,
    if (remoteTag != null) 'remote_tag': remoteTag,
    if (parentDeliveryId != null) 'parent_delivery_id': parentDeliveryId,
    if (remotePayloadDigest != null)
      'remote_payload_digest': remotePayloadDigest,
    if (notificationGroupId != null)
      'notification_group_id': notificationGroupId,
    if (notificationId != null) 'notification_id': notificationId,
    if (chatId != null) 'chat_id': chatId,
    if (messageId != null) 'message_id': messageId,
    if (threadId != null) 'thread_id': threadId,
    if (directMessagesTopic) 'direct_messages_topic': true,
    if (replyAllowed) 'reply_allowed': true,
    if (hasAmbiguousChat) 'has_ambiguous_chat': true,
    if (hasAmbiguousAccount) 'has_ambiguous_account': true,
    if (hasAmbiguousTarget) 'has_ambiguous_target': true,
    if (systemNotificationId != null)
      'system_notification_id': systemNotificationId,
    'channel': channel.name,
    'alert_already_emitted': alertAlreadyEmitted,
    if (lastFailureStage != null) 'last_failure_stage': lastFailureStage,
  };

  NotificationDeliveryRecord copyWith({
    NotificationPresentationOwner? owner,
    NotificationDeliveryStatus? status,
    int? accountSlot,
    int? notificationGroupId,
    int? notificationId,
    int? chatId,
    int? messageId,
    String? accountKey,
    int? telegramUserId,
    String? remoteMessageId,
    String? remoteRequestId,
    String? remoteTag,
    String? parentDeliveryId,
    String? remotePayloadDigest,
    int? threadId,
    bool clearThread = false,
    bool? directMessagesTopic,
    bool? replyAllowed,
    bool? hasAmbiguousChat,
    bool? hasAmbiguousAccount,
    bool? hasAmbiguousTarget,
    int? systemNotificationId,
    NotificationDeliveryChannel? channel,
    bool? alertAlreadyEmitted,
    String? lastFailureStage,
  }) => NotificationDeliveryRecord(
    id: id,
    receiverId: receiverId,
    accountSlot: accountSlot ?? this.accountSlot,
    owner: owner ?? this.owner,
    status: status ?? this.status,
    receivedAt: receivedAt,
    accountKey: accountKey ?? this.accountKey,
    telegramUserId: telegramUserId ?? this.telegramUserId,
    remoteMessageId: remoteMessageId ?? this.remoteMessageId,
    remoteRequestId: remoteRequestId ?? this.remoteRequestId,
    remoteTag: remoteTag ?? this.remoteTag,
    parentDeliveryId: parentDeliveryId ?? this.parentDeliveryId,
    remotePayloadDigest: remotePayloadDigest ?? this.remotePayloadDigest,
    notificationGroupId: notificationGroupId ?? this.notificationGroupId,
    notificationId: notificationId ?? this.notificationId,
    chatId: chatId ?? this.chatId,
    messageId: messageId ?? this.messageId,
    threadId: clearThread ? null : threadId ?? this.threadId,
    directMessagesTopic: directMessagesTopic ?? this.directMessagesTopic,
    replyAllowed: replyAllowed ?? this.replyAllowed,
    hasAmbiguousChat: hasAmbiguousChat ?? this.hasAmbiguousChat,
    hasAmbiguousAccount: hasAmbiguousAccount ?? this.hasAmbiguousAccount,
    hasAmbiguousTarget: hasAmbiguousTarget ?? this.hasAmbiguousTarget,
    systemNotificationId: systemNotificationId ?? this.systemNotificationId,
    channel: channel ?? this.channel,
    alertAlreadyEmitted: alertAlreadyEmitted ?? this.alertAlreadyEmitted,
    lastFailureStage: lastFailureStage ?? this.lastFailureStage,
  );
}

/// Persistent delivery correlation backed by cross-engine SQLite transactions.
class NotificationDeliveryLedger {
  const NotificationDeliveryLedger({this.directoryOverride, this.clock});

  final DateTime Function()? clock;
  NotificationStore get store =>
      NotificationStore(directoryOverride: directoryOverride);

  final Directory? directoryOverride;

  static String idForPayload(String payload) =>
      sha256.convert(utf8.encode(payload)).toString();

  static String idForNotification({
    required int accountSlot,
    String? accountKey,
    required int notificationGroupId,
    required int notificationId,
  }) => idForPayload(
    'local:${accountKey ?? accountSlot}:$notificationGroupId:$notificationId',
  );

  // FCM/APNs and TDLib can assign unrelated IDs to one message. Only a
  // fully verified account + chat + message can suppress a second visual.
  String? _messageKey(NotificationDeliveryRecord record) {
    if (record.accountSlot == null ||
        record.accountKey?.isNotEmpty != true ||
        (record.chatId ?? 0) == 0 ||
        (record.messageId ?? 0) <= 0 ||
        record.hasAmbiguousAccount ||
        record.hasAmbiguousChat ||
        record.hasAmbiguousTarget) {
      return null;
    }
    return idForPayload(
      '${record.accountSlot}:${record.accountKey}:${record.chatId}:${record.messageId}',
    );
  }

  void _write(NotificationTransaction tx, NotificationDeliveryRecord record) {
    tx.write('deliveries', record.id, record.toJson());
    if (record.status != NotificationDeliveryStatus.presenting &&
        record.status != NotificationDeliveryStatus.presented) {
      return;
    }
    if (record.owner == NotificationPresentationOwner.noVisual) {
      return;
    }
    final key = _messageKey(record);
    if (key == null) return;
    final current = tx.read('message_presentations', key);
    // A fallback may acquire its route only after another engine posted detail.
    if (record.owner == NotificationPresentationOwner.genericLocal &&
        current != null &&
        current['delivery_id'] != record.id) {
      return;
    }
    // A late local completion must not supersede an APNs banner.
    if (record.owner != NotificationPresentationOwner.remoteSystem &&
        current?['remote'] == true &&
        current?['delivery_id'] != record.id) {
      return;
    }
    tx.write('message_presentations', key, {
      'id': key,
      'delivery_id': record.id,
      'remote': record.owner == NotificationPresentationOwner.remoteSystem,
    });
  }

  // A headless Android callback may precede TDLib startup. Only correlate
  // with a persisted, non-revoked session. Never guess from the active slot.
  Future<void> upsertAndroidWake(NotificationDeliveryRecord wake) async {
    final user = wake.telegramUserId;
    if (wake.chatId == null || wake.messageId == null) return upsert(wake);
    await store.migrate('deliveries', 'notification-deliveries');
    await store.transaction((tx) {
      final receiver = wake.receiverId == 0
          ? null
          : tx.read('receivers', '${wake.receiverId}');
      final matches = tx
          .all('accounts')
          .where(
            (account) =>
                account['revoked'] != true &&
                account['key'] is String &&
                account['slot'] is int &&
                (user == null || account['user_id'] == user) &&
                (receiver == null
                    ? user != null
                    : receiver['slot'] == account['slot'] &&
                          receiver['key'] == account['key']),
          );
      final session = matches.length == 1 ? matches.single : null;
      _upsert(
        tx,
        session == null
            ? wake
            : wake.copyWith(
                accountSlot: session['slot'] as int,
                accountKey: session['key'] as String,
              ),
      );
    });
  }

  Future<void> upsert(NotificationDeliveryRecord record) async {
    await store.migrate('deliveries', 'notification-deliveries');
    await store.transaction((tx) => _upsert(tx, record));
  }

  void _upsert(NotificationTransaction tx, NotificationDeliveryRecord record) {
    final raw = tx.read('deliveries', record.id);
    final existing = raw == null
        ? null
        : NotificationDeliveryRecord.fromJson(raw);
    _write(tx, _merge(record, existing));
  }

  NotificationDeliveryRecord _merge(
    NotificationDeliveryRecord record,
    NotificationDeliveryRecord? existing,
  ) {
    final value = existing == null
        ? record
        : record.copyWith(
            accountKey: record.accountKey ?? existing.accountKey,
            telegramUserId: record.telegramUserId ?? existing.telegramUserId,
            remoteMessageId: record.remoteMessageId ?? existing.remoteMessageId,
            remoteRequestId: record.remoteRequestId ?? existing.remoteRequestId,
            remoteTag: record.remoteTag ?? existing.remoteTag,
            parentDeliveryId:
                record.parentDeliveryId ?? existing.parentDeliveryId,
            remotePayloadDigest:
                record.remotePayloadDigest ?? existing.remotePayloadDigest,
            accountSlot: record.accountSlot ?? existing.accountSlot,
            notificationGroupId:
                record.notificationGroupId ?? existing.notificationGroupId,
            notificationId: record.notificationId ?? existing.notificationId,
            chatId: record.chatId ?? existing.chatId,
            messageId: record.messageId ?? existing.messageId,
            threadId: record.threadId ?? existing.threadId,
            directMessagesTopic:
                record.directMessagesTopic || existing.directMessagesTopic,
            hasAmbiguousChat:
                record.hasAmbiguousChat ||
                existing.hasAmbiguousChat ||
                (record.chatId != null &&
                    existing.chatId != null &&
                    record.chatId != existing.chatId),
            hasAmbiguousAccount:
                record.hasAmbiguousAccount ||
                existing.hasAmbiguousAccount ||
                (record.accountSlot != null &&
                    existing.accountSlot != null &&
                    record.accountSlot != existing.accountSlot) ||
                (record.telegramUserId != null &&
                    existing.telegramUserId != null &&
                    record.telegramUserId != existing.telegramUserId) ||
                (record.accountKey != null &&
                    existing.accountKey != null &&
                    record.accountKey != existing.accountKey),
            hasAmbiguousTarget:
                record.hasAmbiguousTarget ||
                existing.hasAmbiguousTarget ||
                (record.messageId != null &&
                    existing.messageId != null &&
                    record.messageId != existing.messageId),
            systemNotificationId:
                record.systemNotificationId ?? existing.systemNotificationId,
            channel: record.channel == NotificationDeliveryChannel.none
                ? existing.channel
                : record.channel,
            alertAlreadyEmitted:
                record.alertAlreadyEmitted || existing.alertAlreadyEmitted,
            lastFailureStage:
                record.lastFailureStage ?? existing.lastFailureStage,
          );
    if (existing == null) return value;
    if (existing.isTerminal && !record.isTerminal) return existing;

    // A wake carries routing hints, not permission to restart a presentation.
    // A confirmed system banner can still take over via a presented ingress.
    if ((record.status == NotificationDeliveryStatus.received ||
            record.status == NotificationDeliveryStatus.processing) &&
        (existing.status == NotificationDeliveryStatus.presenting ||
            existing.status == NotificationDeliveryStatus.presented) &&
        (existing.owner != NotificationPresentationOwner.noVisual ||
            existing.owner == record.owner)) {
      return value.copyWith(
        owner: existing.owner,
        status: existing.status,
        channel: existing.channel,
        systemNotificationId: existing.systemNotificationId,
        remoteRequestId: existing.remoteRequestId,
      );
    }
    return value;
  }

  Future<NotificationDeliveryRecord?> find(String id) async {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) return null;
    await store.migrate('deliveries', 'notification-deliveries');
    return store.transaction((tx) {
      final raw = tx.read('deliveries', id);
      return raw == null ? null : NotificationDeliveryRecord.fromJson(raw);
    });
  }

  /// Reuse the exact headless delivery even if TDLib reports the message
  /// outside of processPushNotification. Remote presentation takes priority.
  Future<NotificationDeliveryRecord?> androidPresentationFor({
    required int accountSlot,
    required String accountKey,
    required int groupId,
    required int notificationId,
    required int chatId,
    required int? messageId,
  }) async {
    final prior = await forTarget(
      accountSlot: accountSlot,
      accountKey: accountKey,
      chatId: chatId,
      messageId: messageId,
    );
    NotificationDeliveryRecord? fallback;
    for (final record in prior.reversed) {
      if (record.status != NotificationDeliveryStatus.presented ||
          !record.matchesNotification(
            accountSlot: accountSlot,
            accountKey: accountKey,
            groupId: groupId,
            notificationId: notificationId,
            chatId: chatId,
            messageId: messageId,
          )) {
        continue;
      }
      if (record.isDeliveredRemoteAlert) return record;
      if (record.owner == NotificationPresentationOwner.genericLocal) {
        fallback ??= record;
      }
    }
    return fallback;
  }

  Future<List<NotificationDeliveryRecord>> deliveredAppleMessages({
    required int accountSlot,
    required String accountKey,
    required int chatId,
    required int? messageId,
  }) async {
    if (chatId == 0 || messageId == null || messageId <= 0) return [];
    return (await forTarget(
          accountSlot: accountSlot,
          chatId: chatId,
          messageId: messageId,
        ))
        .where(
          (record) =>
              record.accountKey == accountKey &&
              record.isDeliveredAppleAlert &&
              !record.hasAmbiguousAccount &&
              !record.hasAmbiguousChat &&
              !record.hasAmbiguousTarget,
        )
        .toList(growable: false);
  }

  Future<void> update(
    String id,
    NotificationDeliveryRecord Function(NotificationDeliveryRecord) change,
  ) async {
    await store.migrate('deliveries', 'notification-deliveries');
    await store.transaction((tx) {
      final raw = tx.read('deliveries', id);
      if (raw == null) return;
      final current = NotificationDeliveryRecord.fromJson(raw);
      _write(tx, change(current));
    });
  }

  /// Claim before any platform side effect; concurrent engines cannot both win.
  Future<bool> claimPresentation(
    String id, {
    required NotificationPresentationOwner owner,
    required NotificationDeliveryChannel channel,
    required int systemId,
    bool replacement = false,
  }) async =>
      await claimWithAlert(
        id,
        owner: owner,
        channel: channel,
        systemId: systemId,
        replacement: replacement,
      ) !=
      NotificationClaim.denied;

  Future<NotificationClaim> claimWithAlert(
    String id, {
    required NotificationPresentationOwner owner,
    required NotificationDeliveryChannel channel,
    required int systemId,
    bool replacement = false,
    bool groupMessages = false,
    bool audible = false,
    int albumId = 0,
  }) => store.transaction((tx) {
    final raw = tx.read('deliveries', id);
    if (raw == null) return NotificationClaim.denied;
    final record = NotificationDeliveryRecord.fromJson(raw);
    if (record.isTerminal ||
        record.status == NotificationDeliveryStatus.presenting ||
        (record.status == NotificationDeliveryStatus.presented &&
            !replacement)) {
      return NotificationClaim.denied;
    }
    if (owner == NotificationPresentationOwner.detailedLocal ||
        owner == NotificationPresentationOwner.genericLocal) {
      if (record.owner == NotificationPresentationOwner.remoteSystem ||
          record.hasAmbiguousAccount ||
          record.hasAmbiguousChat ||
          record.hasAmbiguousTarget) {
        return NotificationClaim.denied;
      }
      final key = _messageKey(record);
      if (key != null) {
        final previous = tx.read('message_presentations', key)?['delivery_id'];
        if (previous is String && previous != id) {
          final rawOwner = tx.read('deliveries', previous);
          if (rawOwner != null) {
            final other = NotificationDeliveryRecord.fromJson(rawOwner);
            if (_messageKey(other) == key &&
                const {
                  NotificationDeliveryStatus.presenting,
                  NotificationDeliveryStatus.presented,
                  NotificationDeliveryStatus.opened,
                  NotificationDeliveryStatus.removed,
                }.contains(other.status)) {
              return NotificationClaim.denied;
            }
          }
          tx.remove('message_presentations', key);
        }
      }
    }
    // Reserve the sound in the same SQLite transaction as visual ownership.
    // No message content is retained, including for a cross-engine FCM wake.
    var quiet = false;
    if (!replacement &&
        owner == NotificationPresentationOwner.detailedLocal &&
        _messageKey(record) != null &&
        (groupMessages || albumId != 0)) {
      final now = (clock?.call() ?? DateTime.now()).toUtc();
      final scope =
          '${record.accountSlot}:${record.accountKey}:${record.chatId}:'
          '${record.directMessagesTopic}:${record.threadId ?? 0}';
      bool reserve(String suffix, Duration duration) {
        final key = idForPayload('$scope:$suffix');
        final last = tx.read('alert_windows', key);
        final time = DateTime.tryParse(last?['received_at']?.toString() ?? '');
        if (time != null &&
            !now.isBefore(time) &&
            now.difference(time) < duration) {
          final previous = tx.read(
            'deliveries',
            last!['delivery_id'] as String,
          );
          if (previous != null &&
              previous['status'] !=
                  NotificationDeliveryStatus.processing.name &&
              previous['status'] != NotificationDeliveryStatus.cancelled.name) {
            return false;
          }
        }
        tx.write('alert_windows', key, {
          'id': key,
          'received_at': now.toIso8601String(),
          'delivery_id': id,
        });
        return true;
      }

      if (albumId != 0) {
        quiet = !reserve('album:$albumId', notificationDeliveryLedgerTtl);
      }
      if (!quiet && audible && groupMessages) {
        quiet = !reserve('sound', const Duration(seconds: 3));
      }
    }
    _write(
      tx,
      record.copyWith(
        owner: owner,
        channel: quiet && channel == NotificationDeliveryChannel.messages
            ? NotificationDeliveryChannel.messagesSilent
            : channel,
        systemNotificationId: systemId,
        status: NotificationDeliveryStatus.presenting,
      ),
    );
    return quiet ? NotificationClaim.quiet : NotificationClaim.normal;
  });

  /// Route hydration is independent of winning a presentation claim. In
  /// particular, a generic alert can be tapped while detail rendering races it.
  Future<void> bindRoute(
    String id, {
    required int accountSlot,
    required String accountKey,
    required int notificationGroupId,
    required int notificationId,
    required int chatId,
    int? messageId,
    int? threadId,
    bool directMessagesTopic = false,
    bool replyAllowed = false,
  }) => update(
    id,
    (record) => record.copyWith(
      accountSlot: accountSlot,
      accountKey: accountKey,
      notificationGroupId: notificationGroupId,
      notificationId: notificationId,
      chatId: chatId,
      messageId: messageId,
      threadId: threadId,
      directMessagesTopic: directMessagesTopic,
      replyAllowed: replyAllowed,
      hasAmbiguousTarget:
          record.hasAmbiguousTarget ||
          (record.messageId != null &&
              messageId != null &&
              record.messageId != messageId) ||
          (record.notificationId != null &&
              record.notificationId != notificationId),
      hasAmbiguousChat:
          record.hasAmbiguousChat ||
          (record.chatId != null && record.chatId != chatId),
      hasAmbiguousAccount:
          record.hasAmbiguousAccount ||
          (record.accountKey != null && record.accountKey != accountKey) ||
          (record.accountSlot != null && record.accountSlot != accountSlot),
    ),
  );

  Future<void> bindNotification(
    String id, {
    required int accountSlot,
    required int notificationGroupId,
    required int notificationId,
    required int chatId,
    int? messageId,
    int? threadId,
    bool? directMessagesTopic,
    required NotificationPresentationOwner owner,
    required NotificationDeliveryStatus status,
    int? systemNotificationId,
    NotificationDeliveryChannel? channel,
    bool? alertAlreadyEmitted,
  }) => update(id, (record) {
    if (record.isTerminal) return record;
    final keepRemote =
        record.isDeliveredRemoteAlert &&
        owner != NotificationPresentationOwner.remoteSystem;
    final conflictingTarget =
        record.notificationId != null &&
        (record.notificationGroupId != notificationGroupId ||
            record.notificationId != notificationId ||
            record.chatId != chatId ||
            (record.messageId != null &&
                messageId != null &&
                record.messageId != messageId));
    return record.copyWith(
      accountSlot: accountSlot,
      notificationGroupId: notificationGroupId,
      notificationId: notificationId,
      chatId: chatId,
      messageId: messageId,
      threadId: threadId,
      directMessagesTopic: directMessagesTopic,
      hasAmbiguousChat:
          record.hasAmbiguousChat ||
          (record.chatId != null && record.chatId != chatId),
      hasAmbiguousAccount:
          record.hasAmbiguousAccount ||
          (record.accountSlot != null && record.accountSlot != accountSlot),
      hasAmbiguousTarget: record.hasAmbiguousTarget || conflictingTarget,
      owner: keepRemote ? record.owner : owner,
      status: keepRemote ? record.status : status,
      systemNotificationId: systemNotificationId,
      channel: keepRemote ? record.channel : channel,
      alertAlreadyEmitted:
          record.alertAlreadyEmitted || alertAlreadyEmitted == true,
    );
  });

  /// Waits for the synchronous TDLib claim to be enriched by async formatting.
  /// This is used only by notification taps; presentation never waits here.
  Future<NotificationDeliveryRecord?> waitForRoute(
    String id, {
    Duration timeout = const Duration(seconds: 3),
  }) async {
    final deadline = DateTime.now().add(timeout);
    NotificationDeliveryRecord? latest;
    do {
      latest = await find(id);
      if (latest?.accountSlot != null &&
          (latest?.chatId != null || latest?.hasAmbiguousTarget == true)) {
        return latest;
      }
      await Future<void>.delayed(const Duration(milliseconds: 50));
    } while (DateTime.now().isBefore(deadline));
    return latest;
  }

  Future<void> markNotification({
    required int accountSlot,
    String? accountKey,
    bool Function()? stillRemoved,
    required int notificationGroupId,
    required int notificationId,
    required NotificationDeliveryStatus status,
  }) async {
    await store.migrate('deliveries', 'notification-deliveries');
    await store.transaction((tx) {
      if (stillRemoved != null && !stillRemoved()) return;
      for (final raw in tx.all('deliveries')) {
        final record = NotificationDeliveryRecord.fromJson(raw);
        if (record.accountSlot == accountSlot &&
            (accountKey == null || record.accountKey == accountKey) &&
            record.notificationGroupId == notificationGroupId &&
            record.notificationId == notificationId) {
          tx.write(
            'deliveries',
            record.id,
            record.copyWith(status: status).toJson(),
          );
        }
      }
    });
  }

  /// TDLib only lists the newest groups and messages. An exact message
  /// route survives an omission unless the OS also confirmed it was gone.
  /// Never retire another engine's in-flight post during startup.
  Future<void> retireInactiveNotifications({
    required int accountSlot,
    required String accountKey,
    required bool Function(int, int) isActive,
    required bool Function() isCurrentAccount,
    Set<String> missingLocalDeliveries = const {},
  }) async {
    await store.migrate('deliveries', 'notification-deliveries');
    await store.transaction((tx) {
      if (!isCurrentAccount()) return;
      for (final raw in tx.all('deliveries')) {
        final record = NotificationDeliveryRecord.fromJson(raw);
        final group = record.notificationGroupId, id = record.notificationId;
        if (record.accountSlot != accountSlot ||
            record.accountKey != accountKey ||
            group == null ||
            id == null ||
            isActive(group, id) ||
            record.status != NotificationDeliveryStatus.presented ||
            (record.hasExactMessageRoute &&
                record.owner != NotificationPresentationOwner.noVisual &&
                (record.owner != NotificationPresentationOwner.detailedLocal ||
                    !missingLocalDeliveries.contains(record.id)))) {
          continue;
        }
        tx.write(
          'deliveries',
          record.id,
          record.copyWith(status: NotificationDeliveryStatus.removed).toJson(),
        );
      }
    });
  }

  Future<List<NotificationDeliveryRecord>> forTarget({
    required int accountSlot,
    String? accountKey,
    required int chatId,
    required int? messageId,
  }) async {
    // A call, secret-chat event or incomplete push is not a chat-wide clear.
    if (chatId == 0 || messageId == null || messageId <= 0) return [];
    await store.migrate('deliveries', 'notification-deliveries');
    return store.transaction(
      (tx) =>
          tx
              .deliveriesFor(chatId, messageId)
              .map(NotificationDeliveryRecord.fromJson)
              .where(
                (record) =>
                    record.accountSlot == accountSlot &&
                    (accountKey == null || record.accountKey == accountKey) &&
                    record.chatId == chatId &&
                    record.messageId == messageId &&
                    !record.hasAmbiguousAccount &&
                    !record.hasAmbiguousChat &&
                    !record.hasAmbiguousTarget,
              )
              .toList()
            ..sort((a, b) => a.receivedAt.compareTo(b.receivedAt)),
    );
  }

  Future<List<NotificationDeliveryRecord>> records() async {
    await store.migrate('deliveries', 'notification-deliveries');
    return store.transaction(
      (tx) =>
          tx.all('deliveries').map(NotificationDeliveryRecord.fromJson).toList()
            ..sort((a, b) => a.receivedAt.compareTo(b.receivedAt)),
    );
  }

  Future<void> prune({DateTime? now}) async {
    final cutoff = (now ?? clock?.call() ?? DateTime.now()).toUtc().subtract(
      notificationDeliveryLedgerTtl,
    );
    await store.transaction((tx) {
      for (final namespace in [
        'quick_actions',
        'open_results',
        'alert_windows',
      ]) {
        for (final row in tx.all(namespace)) {
          final date = DateTime.tryParse(row['received_at']?.toString() ?? '');
          if (date != null && date.isBefore(cutoff)) {
            tx.remove(namespace, row['id'] as String);
          }
        }
      }
      final pending = <Object?>{};
      for (final event in [...tx.all('actions'), ...tx.all('opens')]) {
        pending.add(event['delivery_id']);
        try {
          final payload = jsonDecode(event['payload']?.toString() ?? '');
          if (payload is Map) {
            pending.add(payload['delivery_id']);
            pending.add(payload['push_inbox_id']);
          }
        } on FormatException {
          /* Not a local notification payload. */
        }
      }
      for (final raw in tx.all('deliveries')) {
        final record = NotificationDeliveryRecord.fromJson(raw);
        // Live notifications retain their routes, regardless of age or volume.
        if ((record.status == NotificationDeliveryStatus.opened ||
                record.status == NotificationDeliveryStatus.removed ||
                record.status == NotificationDeliveryStatus.unavailable ||
                record.status == NotificationDeliveryStatus.invalid ||
                record.status == NotificationDeliveryStatus.cancelled) &&
            record.receivedAt.isBefore(cutoff) &&
            !pending.contains(record.id)) {
          final key = _messageKey(record);
          if (key != null &&
              tx.read('message_presentations', key)?['delivery_id'] ==
                  record.id) {
            tx.remove('message_presentations', key);
          }
          tx.remove('deliveries', record.id);
        }
      }
    });
  }
}

/// Serializes presentation ownership changes for one logical delivery in the
/// current isolate. Persistence is committed before and after platform calls,
/// allowing startup reconciliation to recover an interrupted presentation.
class PushProcessingContext {
  PushProcessingContext({required this.ledger, required this.deliveryId});

  final NotificationDeliveryLedger ledger;
  final String deliveryId;

  static final Map<String, Future<void>> _tails = {};

  Future<T> exclusive<T>(Future<T> Function() operation) async {
    final previous = _tails[deliveryId] ?? Future<void>.value();
    final completer = Completer<void>();
    _tails[deliveryId] = completer.future;
    await previous.catchError((_) {});
    try {
      return await operation();
    } finally {
      completer.complete();
      if (identical(_tails[deliveryId], completer.future)) {
        final _ = _tails.remove(deliveryId);
      }
    }
  }

  Future<void> beginPresentation({
    required NotificationPresentationOwner owner,
    required NotificationDeliveryChannel channel,
    required int systemNotificationId,
    bool alertAlreadyEmitted = false,
  }) => ledger.update(
    deliveryId,
    (record) => record.copyWith(
      owner: owner,
      status: NotificationDeliveryStatus.presenting,
      channel: channel,
      systemNotificationId: systemNotificationId,
      alertAlreadyEmitted: alertAlreadyEmitted,
    ),
  );

  Future<void> commitPresentation({bool alertEmitted = false}) => ledger.update(
    deliveryId,
    (record) => record.status != NotificationDeliveryStatus.presenting
        ? record
        : record.copyWith(
            status: NotificationDeliveryStatus.presented,
            alertAlreadyEmitted: record.alertAlreadyEmitted || alertEmitted,
          ),
  );

  /// A failed silent upgrade must not invalidate the visible fallback's
  /// original system ID and reply/read actions, or undo a concurrent read.
  Future<bool> restoreFallback(
    NotificationDeliveryRecord fallback,
    int systemId,
  ) async {
    if (fallback.id != deliveryId ||
        fallback.owner != NotificationPresentationOwner.genericLocal ||
        fallback.status != NotificationDeliveryStatus.presented ||
        fallback.systemNotificationId == null) {
      return false;
    }
    var restored = false;
    await ledger.update(deliveryId, (record) {
      if (record.status != NotificationDeliveryStatus.presenting ||
          record.owner != NotificationPresentationOwner.detailedLocal ||
          record.systemNotificationId != systemId) {
        return record;
      }
      restored = true;
      return record.copyWith(
        owner: fallback.owner,
        status: fallback.status,
        systemNotificationId: fallback.systemNotificationId,
        channel: fallback.channel,
      );
    });
    return restored;
  }

  Future<void> fail(String stage) => ledger.update(
    deliveryId,
    (record) => record.status != NotificationDeliveryStatus.presenting
        ? record
        : record.copyWith(
            status: NotificationDeliveryStatus.processing,
            lastFailureStage: stage,
          ),
  );

  Future<void> remove() => ledger.update(
    deliveryId,
    (record) => record.copyWith(status: NotificationDeliveryStatus.removed),
  );
}
