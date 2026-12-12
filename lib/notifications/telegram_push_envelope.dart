import 'dart:convert';

import 'package:flutter/foundation.dart';

import '../tdlib/json_helpers.dart';
import 'notification_open_intent.dart';

/// Content-free routing metadata extracted from Telegram's documented push
/// envelope. The original JSON must still be passed unchanged to TDLib.
@immutable
class TelegramPushEnvelope {
  const TelegramPushEnvelope({
    required this.kind,
    this.userId,
    this.locKey,
    this.target,
    this.isControl = false,
  });

  final NotificationOpenKind kind;
  final int? userId;
  final String? locKey;
  final TelegramPushTarget? target;
  final bool isControl;

  static TelegramPushEnvelope? parse(String payload) {
    try {
      final decoded = jsonDecode(payload);
      if (decoded is! Map) return null;
      final root = Map<String, dynamic>.from(decoded);
      final nested = root['data'];
      final data = nested is Map ? Map<String, dynamic>.from(nested) : root;
      final custom = _customMap(data['custom'] ?? root['custom']);
      // APNs can deliver Telegram's custom keys flattened beside `aps`
      // instead of preserving the documented data.custom container. This is
      // the shape observed from real macOS/iOS Telegram pushes. Treat that
      // map as routing metadata only when no explicit custom object exists.
      final routing = custom ?? data;
      final aps = root['aps'];
      final apsMap = aps is Map ? Map<String, dynamic>.from(aps) : null;
      final apsAlert = apsMap?['alert'];
      final apsAlertMap = apsAlert is Map
          ? Map<String, dynamic>.from(apsAlert)
          : null;
      final userId = _positiveInt(data['user_id'] ?? root['user_id']);
      final locKey =
          data.str('loc_key') ??
          root.str('loc_key') ??
          custom?.str('loc_key') ??
          apsAlertMap?.str('loc-key');

      // These fields are used by Navo's durable local envelope and are already
      // TDLib identifiers. They remain supported for old persisted callbacks.
      final directChatId = _nonZeroInt(data['chat_id'] ?? root['chat_id']);
      final directMessageId = _positiveInt(
        data['message_id'] ?? root['message_id'],
      );
      TelegramPushTarget? target;
      if (directChatId != null && directMessageId != null) {
        target = TelegramPushTarget(
          chatId: directChatId,
          messageId: directMessageId,
        );
      } else {
        final peer = _telegramPeerChatId(routing);
        final shortMessageId = _positiveInt(routing['msg_id']);
        if (peer != null && shortMessageId != null) {
          target = TelegramPushTarget(
            chatId: peer,
            messageId: shortMessageId << 20,
          );
        }
      }

      final marker = <Object?>[
        locKey,
        data['type'],
        root['type'],
        root['call_id'],
        custom?['type'],
        custom?['call_id'],
        apsMap?['category'],
      ].whereType<Object>().join(' ').toUpperCase();
      final control = _isControlMarker(marker);
      if (control) target = null;
      final encrypted = data['p'] ?? root['p'];
      final awaitingMessage =
          (encrypted is String && encrypted.isNotEmpty) ||
          (locKey?.startsWith('MESSAGE_') ?? false) ||
          (locKey?.startsWith('CHAT_MESSAGE_') ?? false) ||
          _telegramPeerChatId(routing) != null;
      final kind = _isCallMarker(marker)
          ? NotificationOpenKind.call
          : control
          ? NotificationOpenKind.system
          : target != null
          ? NotificationOpenKind.message
          : awaitingMessage
          ? NotificationOpenKind.unresolved
          : NotificationOpenKind.system;
      return TelegramPushEnvelope(
        kind: kind,
        userId: userId,
        locKey: locKey,
        target: target,
        isControl: control,
      );
    } on FormatException {
      return null;
    } on TypeError {
      return null;
    }
  }
}

@immutable
class TelegramPushTarget {
  const TelegramPushTarget({required this.chatId, required this.messageId});

  final int chatId;
  final int messageId;
}

Map<String, dynamic>? _customMap(Object? value) {
  if (value is Map) return Map<String, dynamic>.from(value);
  if (value is! String || value.trim().isEmpty) return null;
  try {
    final decoded = jsonDecode(value);
    return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
  } on FormatException {
    return null;
  }
}

int? _nonZeroInt(Object? value) {
  final parsed = switch (value) {
    final int number => number,
    final String text => int.tryParse(text),
    _ => null,
  };
  return parsed == null || parsed == 0 ? null : parsed;
}

int? _positiveInt(Object? value) {
  final parsed = _nonZeroInt(value);
  return parsed != null && parsed > 0 ? parsed : null;
}

int? _telegramPeerChatId(Map<String, dynamic> custom) {
  final channelId = _positiveInt(custom['channel_id']);
  if (channelId != null) return -1000000000000 - channelId;
  final chatId = _positiveInt(custom['chat_id']);
  if (chatId != null) return -chatId;
  return _positiveInt(custom['from_id']);
}

bool _isCallMarker(String marker) => marker.contains('CALL');

bool _isControlMarker(String marker) =>
    marker.contains('MESSAGE_DELETED') ||
    marker.contains('MESSAGES_DELETED') ||
    marker.contains('READ_HISTORY') ||
    marker.contains('HISTORY_READ') ||
    marker.contains('HISTORY_CLEARED') ||
    marker.contains('READ_STORIES') ||
    marker.contains('DC_UPDATE') ||
    marker.contains('SESSION_REVOKE') ||
    marker.contains('MUTE') ||
    marker.contains('SILENT_WAKE');
