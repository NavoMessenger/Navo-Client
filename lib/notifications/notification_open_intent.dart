import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../tdlib/json_helpers.dart';

enum NotificationOpenSource { local, remote }

enum NotificationOpenKind { message, call, system, unresolved }

enum NotificationOpenResult {
  landedExactly,
  transientFailure,
  permanentlyUnavailable,
  invalidTarget,
  cancelled,
}

extension NotificationOpenResultState on NotificationOpenResult {
  bool get isTerminal =>
      this == NotificationOpenResult.permanentlyUnavailable ||
      this == NotificationOpenResult.invalidTarget;
}

/// Content-free navigation metadata shared by local and remote notification
/// callbacks. [transportPayload] is an opaque TDLib transport envelope; title,
/// body and preview text are never copied into the normalized fields.
@immutable
class NotificationOpenIntent {
  const NotificationOpenIntent({
    required this.source,
    required this.kind,
    this.transportPayload,
    this.deliveryId,
    this.platformRequestId,
    this.pushInboxId,
    this.receiverId,
    this.telegramUserId,
    this.accountSlot,
    this.accountKey,
    this.chatId,
    this.messageId,
    this.threadId,
    this.directMessagesTopic = false,
    this.openedAt,
  });

  factory NotificationOpenIntent.local(String payload) {
    Map<String, dynamic>? data;
    try {
      final decoded = jsonDecode(payload);
      if (decoded is Map) data = Map<String, dynamic>.from(decoded);
    } on FormatException {
      // The handler will classify the malformed target as invalid.
    }
    final kind = switch (data?.str('target_kind')) {
      'call' => NotificationOpenKind.call,
      'system' => NotificationOpenKind.system,
      _ => NotificationOpenKind.message,
    };
    return NotificationOpenIntent(
      source: NotificationOpenSource.local,
      kind: kind,
      transportPayload: payload,
      deliveryId: data?.str('delivery_id'),
      pushInboxId: data?.str('push_inbox_id'),
      accountSlot: data?.integer('account_slot'),
      accountKey: data?.str('account_key'),
      chatId: data?.int64('chat_id'),
      messageId: data?.int64('message_id'),
      threadId: data?.int64('thread_id'),
      directMessagesTopic: data?.boolean('direct_messages_topic') == true,
    );
  }

  factory NotificationOpenIntent.fromJson(
    Map<String, dynamic> json,
  ) => NotificationOpenIntent(
    source: NotificationOpenSource.values.firstWhere(
      (value) => value.name == json['source'],
      orElse: () => json['kind'] == 'remote'
          ? NotificationOpenSource.remote
          : NotificationOpenSource.local,
    ),
    kind: NotificationOpenKind.values.firstWhere(
      (value) => value.name == json['target_kind'],
      orElse: () => NotificationOpenKind.message,
    ),
    transportPayload:
        json['transport_payload']?.toString() ?? json['payload']?.toString(),
    deliveryId: json['delivery_id']?.toString(),
    platformRequestId:
        json['platform_request_id']?.toString() ??
        json['request_id']?.toString(),
    pushInboxId: json['push_inbox_id']?.toString(),
    receiverId: _integer(json['receiver_id']),
    telegramUserId: _integer(json['telegram_user_id']),
    accountSlot: _integer(json['account_slot']),
    accountKey: json['account_key']?.toString(),
    chatId: _integer(json['chat_id']),
    messageId: _integer(json['message_id']),
    threadId: _integer(json['thread_id']),
    directMessagesTopic: json['direct_messages_topic'] == true,
    openedAt: DateTime.tryParse(json['received_at']?.toString() ?? '')?.toUtc(),
  );

  final NotificationOpenSource source;
  final NotificationOpenKind kind;
  final String? transportPayload;
  final String? deliveryId;
  final String? platformRequestId;
  final String? pushInboxId;
  final int? receiverId;
  final int? telegramUserId;
  final int? accountSlot;
  final String? accountKey;
  final int? chatId;
  final int? messageId;
  final int? threadId;
  final bool directMessagesTopic;

  /// Coordinator's persisted click time, independent of push delivery time.
  final DateTime? openedAt;
  Map<String, dynamic> toJson() => {
    'source': source.name,
    'target_kind': kind.name,
    if (transportPayload != null) 'transport_payload': transportPayload,
    if (deliveryId != null) 'delivery_id': deliveryId,
    if (platformRequestId != null) 'platform_request_id': platformRequestId,
    if (pushInboxId != null) 'push_inbox_id': pushInboxId,
    if (receiverId != null) 'receiver_id': receiverId,
    if (telegramUserId != null) 'telegram_user_id': telegramUserId,
    if (accountSlot != null) 'account_slot': accountSlot,
    if (accountKey != null) 'account_key': accountKey,
    if (chatId != null) 'chat_id': chatId,
    if (messageId != null) 'message_id': messageId,
    if (threadId != null) 'thread_id': threadId,
    if (directMessagesTopic) 'direct_messages_topic': true,
    if (openedAt != null) 'received_at': openedAt!.toUtc().toIso8601String(),
  };
}

int? _integer(Object? value) => switch (value) {
  final int number => number,
  final Object value => int.tryParse(value.toString()),
  _ => null,
};
