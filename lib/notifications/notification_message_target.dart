import 'dart:async';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

enum NotificationMessageTargetStatus {
  available,
  transientFailure,
  permanentlyUnavailable,
  invalid,
}

const notificationPushRecoveryWindow = Duration(minutes: 2);

bool notificationPushRecoveryAllowed(
  DateTime? openedAt, {
  DateTime? now,
  bool synchronized = true,
}) =>
    openedAt != null &&
    (!synchronized ||
        (now ?? DateTime.now()).toUtc().isBefore(
          openedAt.toUtc().add(notificationPushRecoveryWindow),
        ));

class NotificationMessageTargetResolution {
  const NotificationMessageTargetResolution({
    required this.status,
    this.threadId,
    this.directMessagesTopic = false,
  });

  final NotificationMessageTargetStatus status;
  final int? threadId;
  final bool directMessagesTopic;
}

bool hasExactNotificationMessageTarget({int? chatId, int? messageId}) =>
    chatId != null && chatId != 0 && messageId != null && messageId != 0;

/// A notification selects a conversation, not an ordinary message's reply
/// thread. Only a forum topic or a channel direct-message topic scopes history.
(int?, bool) notificationMessageTopic(
  Map<String, dynamic>? message, {
  bool isForum = false,
}) {
  int? positive(int? value) => value != null && value > 0 ? value : null;
  final topic = message?.obj('topic_id');
  final legacy = positive(message?.int64('message_thread_id'));
  return switch (topic?.type) {
    'messageTopicForum' => (
      positive(topic?.int64('forum_topic_id')) ?? legacy,
      false,
    ),
    'messageTopicDirectMessages' => (
      positive(topic?.int64('direct_messages_chat_topic_id')),
      true,
    ),
    _ => (
      isForum || message?.boolean('is_topic_message') == true ? legacy : null,
      false,
    ),
  };
}

Future<(int?, bool)> resolveNotificationMessageTopic({
  required int chatId,
  required int messageId,
  required Future<Map<String, dynamic>> Function(Map<String, dynamic>) query,
}) async {
  Map<String, dynamic>? message;
  try {
    message = await query({
      '@type': 'getMessageLocally',
      'chat_id': chatId,
      'message_id': messageId,
    });
  } catch (_) {}
  if (message?.type != 'message') {
    message = await query({
      '@type': 'getMessage',
      'chat_id': chatId,
      'message_id': messageId,
    });
  }
  final explicit = notificationMessageTopic(message);
  if (explicit.$1 != null || (message?.int64('message_thread_id') ?? 0) <= 0)
    return explicit;
  // Older TDLib versions expose only message_thread_id. That field also
  // exists for ordinary supergroup replies, so verify the chat capability.
  final chat = await query({'@type': 'getChat', 'chat_id': chatId});
  final supergroupId = chat.obj('type')?.int64('supergroup_id');
  if (supergroupId == null) return (null, false);
  final group = await query({
    '@type': 'getSupergroup',
    'supergroup_id': supergroupId,
  });
  return notificationMessageTopic(
    message,
    isForum: group.boolean('is_forum') == true,
  );
}

/// Verifies that a notification still names one accessible TDLib message
/// before account switching or route mutation. A missing/deleted message is a
/// terminal result; transport and server failures remain retryable.
Future<NotificationMessageTargetResolution>
resolveExactNotificationMessageTarget({
  required int chatId,
  required int messageId,
  required Future<Map<String, dynamic>> Function(Map<String, dynamic>) query,
  bool recoverPushMessage = false,
  bool requireIncoming = false,
}) async {
  if (!hasExactNotificationMessageTarget(
    chatId: chatId,
    messageId: messageId,
  )) {
    return const NotificationMessageTargetResolution(
      status: NotificationMessageTargetStatus.invalid,
    );
  }

  Map<String, dynamic>? message;
  try {
    message = await query({
      '@type': 'getMessageLocally',
      'chat_id': chatId,
      'message_id': messageId,
    });
  } catch (_) {
    // A local cache miss is expected after a cold start. The network query
    // below is authoritative.
  }
  if (message?.type != 'message') {
    try {
      message = await query({
        '@type': 'getMessage',
        'chat_id': chatId,
        'message_id': messageId,
      });
    } catch (error) {
      if (recoverPushMessage && _isMissingNotificationMessage(error)) {
        message = null;
      } else {
        return NotificationMessageTargetResolution(
          status: _notificationTargetErrorStatus(error),
        );
      }
    }
  }
  if (message?.type != 'message' && recoverPushMessage) {
    // A push can precede the private chat's last_new_message_id. TDLib's
    // getMessage then returns 404 without fetching the newer message at all.
    // Hydrate a bounded window around this exact ID; never select a neighbor.
    try {
      final history = await query({
        '@type': 'getChatHistory',
        'chat_id': chatId,
        'from_message_id': messageId,
        'offset': -1,
        'limit': 3,
        'only_local': false,
      });
      for (final candidate
          in history.objects('messages') ?? <Map<String, dynamic>>[]) {
        if (candidate.int64('id') == messageId &&
            candidate.int64('chat_id') == chatId) {
          message = candidate;
          break;
        }
      }
      if (message?.type != 'message') {
        message = await query({
          '@type': 'getMessageLocally',
          'chat_id': chatId,
          'message_id': messageId,
        });
      }
    } catch (error) {
      return NotificationMessageTargetResolution(
        status: _isMissingNotificationMessage(error)
            ? NotificationMessageTargetStatus.transientFailure
            : _notificationTargetErrorStatus(error),
      );
    }
  }
  if (message?.type != 'message') {
    return NotificationMessageTargetResolution(
      status: recoverPushMessage
          ? NotificationMessageTargetStatus.transientFailure
          : NotificationMessageTargetStatus.permanentlyUnavailable,
    );
  }
  if ((requireIncoming &&
          (message?.int64('chat_id') != chatId ||
              message?.boolean('is_outgoing') == true)) ||
      message?.int64('id') != messageId ||
      (message?.int64('chat_id') != null &&
          message?.int64('chat_id') != chatId)) {
    return const NotificationMessageTargetResolution(
      status: NotificationMessageTargetStatus.invalid,
    );
  }

  final explicit = notificationMessageTopic(message);
  final legacyThread = message?.int64('message_thread_id') ?? 0;
  if (explicit.$1 != null || legacyThread <= 0) {
    return NotificationMessageTargetResolution(
      status: NotificationMessageTargetStatus.available,
      threadId: explicit.$1,
      directMessagesTopic: explicit.$2,
    );
  }
  try {
    final chat = await query({'@type': 'getChat', 'chat_id': chatId});
    final supergroupId = chat.obj('type')?.int64('supergroup_id');
    if (supergroupId == null) {
      return const NotificationMessageTargetResolution(
        status: NotificationMessageTargetStatus.available,
      );
    }
    final group = await query({
      '@type': 'getSupergroup',
      'supergroup_id': supergroupId,
    });
    final topic = notificationMessageTopic(
      message,
      isForum: group.boolean('is_forum') == true,
    );
    return NotificationMessageTargetResolution(
      status: NotificationMessageTargetStatus.available,
      threadId: topic.$1,
      directMessagesTopic: topic.$2,
    );
  } catch (error) {
    return NotificationMessageTargetResolution(
      status: _notificationTargetErrorStatus(error),
    );
  }
}

bool _isMissingNotificationMessage(Object error) =>
    error is TdError &&
    (error.code == 404 ||
        RegExp(
          r'MESSAGE[_ ]NOT[_ ]FOUND|^NOT FOUND$',
          caseSensitive: false,
        ).hasMatch(error.message));

NotificationMessageTargetStatus _notificationTargetErrorStatus(Object error) {
  if (error is TdError) {
    final message = error.message.toUpperCase();
    if (error.code == 401 ||
        error.code == 403 ||
        error.code == 404 ||
        RegExp(
          'MESSAGE_NOT_FOUND|MESSAGE_ID_INVALID|CHAT_NOT_FOUND|'
          'CHAT_ACCESS_DENIED|CHANNEL_PRIVATE|NOT_ENOUGH_RIGHTS',
        ).hasMatch(message)) {
      return NotificationMessageTargetStatus.permanentlyUnavailable;
    }
  }
  if (error is TimeoutException) {
    return NotificationMessageTargetStatus.transientFailure;
  }
  return NotificationMessageTargetStatus.transientFailure;
}
