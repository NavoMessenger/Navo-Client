import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../chat/outgoing_send_context.dart';
import '../l10n/app_localizations.dart';
import '../settings/app_lock_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'notification_accounts.dart';
import 'notification_delivery_ledger.dart';
import 'notification_message_target.dart';
import 'notification_store.dart';

const replyActionId = 'navo.reply';
const readActionId = 'navo.read';
const replyCategory = 'navo.message.reply';
const readCategory = 'navo.message.read';

bool get notificationActionsUnlocked {
  final lock = AppLockController.shared;
  return !lock.enabled && !lock.locked && !lock.decoyMode;
}

bool notificationReplyAllowed(Map<String, dynamic>? chat) {
  if (chat == null || chat.type != 'chat') return false;
  final type = chat.obj('type');
  if (type == null || type.boolean('is_channel') == true) return false;
  if (!const {
    'chatTypePrivate',
    'chatTypeBasicGroup',
    'chatTypeSupergroup',
  }.contains(type.type)) {
    return false;
  }
  return chat.obj('permissions')?.boolean('can_send_basic_messages') != false &&
      (chat.int64('outgoing_paid_message_star_count') ?? 0) == 0 &&
      (chat.int64('paid_message_star_count') ?? 0) == 0;
}

List<AndroidNotificationAction> androidMessageActions({
  required bool canReply,
}) => [
  if (canReply)
    AndroidNotificationAction(
      replyActionId,
      AppStrings.t('messageActionReplies'),
      semanticAction: SemanticAction.reply,
      cancelNotification: false,
      inputs: [
        AndroidNotificationActionInput(
          label: AppStrings.t('chatMessageInputPlaceholder'),
        ),
      ],
    ),
  AndroidNotificationAction(
    readActionId,
    AppStrings.t('chatListMarkRead'),
    semanticAction: SemanticAction.markAsRead,
    cancelNotification: false,
  ),
];

List<DarwinNotificationCategory> iosMessageCategories() {
  const auth = {DarwinNotificationActionOption.authenticationRequired};
  const options = {DarwinNotificationCategoryOption.customDismissAction};
  final read = DarwinNotificationAction.plain(
    readActionId,
    AppStrings.t('chatListMarkRead'),
    options: auth,
  );
  final reply = DarwinNotificationAction.text(
    replyActionId,
    AppStrings.t('messageActionReplies'),
    options: auth,
    buttonTitle: AppStrings.t('composerSend'),
    placeholder: AppStrings.t('chatMessageInputPlaceholder'),
  );
  return [
    const DarwinNotificationCategory('navo.message', options: options),
    // Telegram's APNs text/media, group and channel identifiers.
    for (final category in [readCategory, 'c'])
      DarwinNotificationCategory(category, actions: [read], options: options),
    for (final category in [replyCategory, 'r', 'm', 'gr', 'gm'])
      DarwinNotificationCategory(
        category,
        actions: [reply, read],
        options: options,
      ),
  ];
}

/// User input is transient. Neither notification payloads nor the durable
/// action receipts contain the reply text.
class NotificationQuickAction {
  const NotificationQuickAction._(this.id, this.text);
  final String id;
  final String? text;

  static NotificationQuickAction? parse(String? id, String? input) {
    if (id == readActionId) {
      return const NotificationQuickAction._(readActionId, null);
    }
    final text = input?.trim();
    if (id != replyActionId ||
        text == null ||
        text.isEmpty ||
        text.runes.length > 4096) {
      return null;
    }
    return NotificationQuickAction._(replyActionId, text);
  }

  /// Both OS callbacks and separate Flutter engines may receive the same
  /// action. Claim the exact target only after the last preflight read.
  Future<bool> execute({
    required String accountKey,
    required int chatId,
    required int messageId,
    required bool Function() current,
    required Future<Map<String, dynamic>> Function(Map<String, dynamic>) query,
    NotificationStore store = const NotificationStore(),
    NotificationDeliveryRecord? delivery,
  }) async {
    if (accountKey.isEmpty || chatId == 0 || messageId <= 0 || !current()) {
      return false;
    }
    final resolution = await resolveExactNotificationMessageTarget(
      chatId: chatId,
      messageId: messageId,
      recoverPushMessage: true,
      requireIncoming: true,
      query: (request) {
        if (!current()) throw StateError('Notification account changed');
        return query(request);
      },
    );
    if (!current() ||
        resolution.status != NotificationMessageTargetStatus.available) {
      return false;
    }
    if (text != null) {
      final chat = await query({'@type': 'getChat', 'chat_id': chatId});
      if (!current() ||
          chat.int64('id') != chatId ||
          !notificationReplyAllowed(chat)) {
        return false;
      }
    }
    final key = NotificationDeliveryLedger.idForPayload(
      '$accountKey:$chatId:$messageId:$id',
    );
    final claimed = await store.transaction((tx) {
      if (!current() || tx.read('quick_actions', key) != null) return false;
      if (delivery != null) {
        final raw = tx.read('deliveries', delivery.id);
        if (raw == null) return false;
        final live = NotificationDeliveryRecord.fromJson(raw);
        if (live.status != NotificationDeliveryStatus.presented ||
            live.owner != delivery.owner ||
            live.accountKey != accountKey ||
            live.accountSlot != delivery.accountSlot ||
            live.chatId != chatId ||
            live.messageId != messageId ||
            live.hasAmbiguousAccount ||
            live.hasAmbiguousChat ||
            live.hasAmbiguousTarget) {
          return false;
        }
      }
      tx.write('quick_actions', key, {
        'id': key,
        'received_at': DateTime.now().toUtc().toIso8601String(),
      });
      return true;
    });
    if (!claimed) return false;
    // A definitive rejection is safe to retry manually. Retain the receipt
    // after a send timeout because the server may already have accepted it.
    Future<void> release() =>
        store.transaction((tx) => tx.remove('quick_actions', key));
    if (!current()) {
      await release();
      return false;
    }
    if (text != null) {
      final thread = resolution.threadId;
      late final Map<String, dynamic> sent;
      try {
        sent = await query({
          '@type': 'sendMessage',
          'chat_id': chatId,
          if (thread != null)
            'topic_id': resolution.directMessagesTopic
                ? {
                    '@type': 'messageTopicDirectMessages',
                    'direct_messages_chat_topic_id': thread,
                  }
                : {'@type': 'messageTopicForum', 'forum_topic_id': thread},
          'reply_to': inputMessageReplyToMessage(messageId),
          'input_message_content': {
            '@type': 'inputMessageText',
            'text': {'@type': 'formattedText', 'text': text, 'entities': []},
            'clear_draft': false,
          },
        });
      } on TdError catch (error) {
        if (error.code >= 400 && error.code < 500) await release();
        return false;
      }
      if (sent.type != 'message' ||
          sent.int64('chat_id') != chatId ||
          sent.obj('sending_state')?.type == 'messageSendingStateFailed') {
        if (sent.obj('sending_state')?.type == 'messageSendingStateFailed') {
          await release();
        }
        return false;
      }
    }
    if (!current()) return false;
    try {
      final viewed = await query({
        '@type': 'viewMessages',
        'chat_id': chatId,
        'message_ids': [messageId],
        'source': {'@type': 'messageSourceNotification'},
        'force_read': true,
      });
      if (viewed.type == 'ok') return current();
    } catch (_) {
      // Reading is idempotent. Never repeat a reply to retry a read.
    }
    if (text == null) await release();
    return false;
  }

  Future<bool> runBound(NotificationDeliveryRecord record) async {
    final slot = record.accountSlot;
    final key = record.accountKey;
    final chat = record.chatId;
    final message = record.messageId;
    if (slot == null ||
        key == null ||
        chat == null ||
        message == null ||
        record.hasAmbiguousAccount ||
        record.hasAmbiguousChat ||
        record.hasAmbiguousTarget ||
        !notificationActionsUnlocked) {
      return false;
    }
    final accounts = NotificationAccounts.shared;
    final deadline = DateTime.now().add(const Duration(seconds: 4));
    while (true) {
      final actual = await accounts.validate(slot);
      if (actual == key) break;
      if (actual != null ||
          !notificationActionsUnlocked ||
          DateTime.now().isAfter(deadline) ||
          !await accounts.canRestore(slot, key)) {
        return false;
      }
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
    final client = TdClient.shared;
    final clientId = client.clientId(slot);
    if (clientId == null) return false;
    bool current() =>
        notificationActionsUnlocked &&
        accounts.isCurrent(slot, key) &&
        client.clientId(slot) == clientId;
    final done = await execute(
      accountKey: key,
      chatId: chat,
      messageId: message,
      current: current,
      delivery: record,
      query: (request) => client.queryTo(
        request,
        clientId,
        timeout: const Duration(seconds: 5),
        refresh: true,
      ),
    );
    if (!done || !current()) return false;
    await const NotificationDeliveryLedger().update(
      record.id,
      (r) => r.copyWith(status: NotificationDeliveryStatus.opened),
    );
    if (current() &&
        record.notificationGroupId != null &&
        record.notificationId != null) {
      client.sendTo({
        '@type': 'removeNotification',
        'notification_group_id': record.notificationGroupId,
        'notification_id': record.notificationId,
      }, clientId);
    }
    return true;
  }
}

Future<NotificationDeliveryRecord?> localActionTarget(
  String payload, {
  NotificationDeliveryLedger ledger = const NotificationDeliveryLedger(),
}) async {
  Object? data;
  try {
    data = jsonDecode(payload);
  } on FormatException {
    return null;
  }
  if (data is! Map<String, dynamic> ||
      data['td_notification'] != true ||
      data['target_kind'] != 'message') {
    return null;
  }
  final id = data.str('delivery_id');
  if (id == null || id.isEmpty) return null;
  final record = await ledger.find(id);
  if (record == null ||
      record.owner != NotificationPresentationOwner.detailedLocal ||
      record.status != NotificationDeliveryStatus.presented ||
      record.hasAmbiguousAccount ||
      record.hasAmbiguousChat ||
      record.hasAmbiguousTarget ||
      record.accountKey == null ||
      record.accountSlot == null ||
      record.chatId == null ||
      record.messageId == null ||
      record.notificationGroupId == null ||
      record.notificationId == null ||
      record.accountSlot != data.integer('account_slot') ||
      record.accountKey != data.str('account_key') ||
      record.chatId != data.int64('chat_id') ||
      record.messageId != data.int64('message_id') ||
      record.notificationGroupId != data.integer('notification_group_id') ||
      record.notificationId != data.integer('notification_id')) {
    return null;
  }
  return record;
}
