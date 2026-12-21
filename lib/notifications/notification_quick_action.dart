import 'dart:convert';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../chat/outgoing_send_context.dart';
import '../chat/chat_send_permissions.dart';
import '../l10n/app_localizations.dart';
import '../settings/app_lock_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'android_notification_channels.dart';
import 'android_push_inbox.dart';
import 'notification_accounts.dart';
import 'notification_delivery_ledger.dart';
import 'notification_delivery_preferences.dart';
import 'notification_message_target.dart';
import 'notification_open_coordinator.dart';
import 'notification_store.dart';

const replyActionId = 'navo.reply';
const readActionId = 'navo.read';
const replyCategory = 'navo.message.reply';
const replyOnlyCategory = 'navo.message.replyOnly';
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

/// Recheck old notifications on their owning client, including restrictions
/// that aren't present in the chat's default permissions.
Future<bool> resolveNotificationReply(
  TdObject? chat,
  Future<TdObject> Function(TdObject) query, {
  int? topicId,
  bool forSend = true,
}) async {
  if (chat == null || chat.type != 'chat') return false;
  final type = chat.obj('type');
  final id = type?.int64('supergroup_id');
  final basic = type?.int64('basic_group_id');
  final defaults = notificationReplyAllowed(chat);
  if (forSend && type?.type == 'chatTypePrivate') {
    try {
      return defaults && await canSendFreePrivateMessage(chat, query);
    } catch (_) {
      return false;
    }
  }
  if (id == null && basic == null) return defaults;
  if (!notificationReplyAllowed({
    ...chat,
    'permissions': {'can_send_basic_messages': true},
  }))
    return false;
  if (!forSend && defaults) return true;
  try {
    final group = await query(
      id != null
          ? {'@type': 'getSupergroup', 'supergroup_id': id}
          : {'@type': 'getBasicGroup', 'basic_group_id': basic},
    );
    if (group['is_channel'] == true ||
        group['is_direct_messages_group'] == true ||
        (group.int64('paid_message_star_count') ?? 0) > 0)
      return false;
    final status = group.obj('status');
    final creator =
        status?.type == 'chatMemberStatusCreator' &&
        status?['is_member'] != false;
    final admin = status?.type == 'chatMemberStatusAdministrator';
    if (topicId != null && group['is_forum'] == true) {
      final topic = await query({
        '@type': 'getForumTopic',
        'chat_id': chat['id'],
        'forum_topic_id': topicId,
      });
      final info = topic.obj('info');
      if (info == null ||
          ((info['is_closed'] == true || info['is_hidden'] == true) &&
              !creator &&
              !(admin && status?.obj('rights')?['can_manage_topics'] == true)))
        return false;
    }
    if (creator || admin) return true;
    if (group['is_broadcast_group'] == true) return false;
    final restricted = status?.type == 'chatMemberStatusRestricted';
    if (restricted &&
        (status?['is_member'] != true ||
            status?.obj('permissions')?['can_send_basic_messages'] != true))
      return false;
    if (!restricted && status?.type != 'chatMemberStatusMember') return false;
    if (id == null) return restricted || defaults;
    final full = await query({
      '@type': 'getSupergroupFullInfo',
      'supergroup_id': id,
    });
    if ((full.int64('outgoing_paid_message_star_count') ?? 0) > 0) return false;
    if (!restricted && GroupBoostAccess.fromFull(full).unlocked) return true;
    return (restricted || defaults) &&
        ((full['slow_mode_delay_expires_in'] as num?) ?? 0) <= 0;
  } catch (_) {
    return false;
  }
}

List<AndroidNotificationAction> androidMessageActions({
  required bool canReply,
}) => [
  if (canReply &&
      NotificationDeliveryPreferences.shared.allows(NotificationOption.reply))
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
  if (NotificationDeliveryPreferences.shared.allows(NotificationOption.read))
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
  final settings = NotificationDeliveryPreferences.shared;
  final allowReply =
      notificationActionsUnlocked && settings.allows(NotificationOption.reply);
  final allowRead =
      notificationActionsUnlocked && settings.allows(NotificationOption.read);
  return [
    const DarwinNotificationCategory('navo.message', options: options),
    for (final category in [readCategory, 'c'])
      DarwinNotificationCategory(
        category,
        actions: [if (allowRead) read],
        options: options,
      ),
    DarwinNotificationCategory(
      replyOnlyCategory,
      actions: [if (allowReply) reply],
      options: options,
    ),
    for (final category in [replyCategory, 'r', 'm', 'gr', 'gm'])
      DarwinNotificationCategory(
        category,
        actions: [if (allowReply) reply, if (allowRead) read],
        options: options,
      ),
  ];
}

const windowsReplyInput = 'navo.text';

/// Windows returns the button arguments as the payload, and form fields
/// separately. Pass only an opaque delivery id, never a draft or chat label.
({List<WindowsInput> inputs, List<WindowsAction> actions})
windowsMessageActions({
  required String deliveryId,
  required bool canReply,
  required bool canRead,
}) => (
  inputs: [
    if (canReply)
      WindowsTextInput(
        id: windowsReplyInput,
        placeHolderContent: AppStrings.t('chatMessageInputPlaceholder'),
      ),
  ],
  actions: [
    if (canReply)
      WindowsAction(
        content: AppStrings.t('messageActionReplies'),
        arguments: '$replyActionId:$deliveryId',
        inputId: windowsReplyInput,
      ),
    if (canRead)
      WindowsAction(
        content: AppStrings.t('chatListMarkRead'),
        arguments: '$readActionId:$deliveryId',
      ),
  ],
);

final _windowsAction = RegExp(r'^(navo\.(?:reply|read)):([0-9a-f]{64})$');

Future<bool?> handleWindowsMessageAction(
  NotificationResponse response, {
  NotificationDeliveryLedger ledger = const NotificationDeliveryLedger(),
  required Future<bool> Function(
    NotificationDeliveryRecord,
    NotificationQuickAction,
  )
  run,
}) async {
  final raw = response.payload ?? response.actionId ?? '';
  if (!raw.startsWith('navo.')) return null;
  final match = _windowsAction.firstMatch(raw);
  if (match == null || !notificationActionsUnlocked) return false;
  final text = response.data[windowsReplyInput];
  final action = NotificationQuickAction.parse(
    match[1],
    text is String ? text : null,
  );
  if (action == null || !action.enabled) return false;
  final record = await ledger.find(match[2]!);
  if (record == null ||
      record.owner != NotificationPresentationOwner.detailedLocal ||
      record.status != NotificationDeliveryStatus.presented ||
      record.systemNotificationId == null ||
      (response.id != null && response.id != record.systemNotificationId) ||
      record.hasAmbiguousAccount ||
      record.hasAmbiguousTarget ||
      record.hasAmbiguousChat ||
      (action.text != null && !record.replyAllowed)) {
    return false;
  }
  return run(record, action);
}

/// User input is transient. Neither notification payloads nor the durable
/// action receipts contain the reply text.
class NotificationQuickAction {
  const NotificationQuickAction._(this.id, this.text);
  final String id;
  final String? text;
  bool get enabled => NotificationDeliveryPreferences.shared.allows(
    id == replyActionId ? NotificationOption.reply : NotificationOption.read,
  );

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
          !await resolveNotificationReply(
            chat,
            query,
            topicId: resolution.threadId,
          ) ||
          !current()) {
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
    if (!enabled) return false;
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
        enabled &&
        notificationActionsUnlocked &&
        accounts.isCurrent(slot, key) &&
        client.clientId(slot) == clientId;
    var attempted = false;
    var done = false;
    try {
      done = await execute(
        accountKey: key,
        chatId: chat,
        messageId: message,
        current: current,
        delivery: record,
        query: (request) {
          if (request.type == 'sendMessage' || request.type == 'viewMessages') {
            attempted = true;
          }
          return client.queryTo(
            request,
            clientId,
            timeout: const Duration(seconds: 5),
            refresh: true,
          );
        },
      );
    } finally {
      if (attempted && !done && current()) {
        await NotificationOpenCoordinator.shared.noteUnconfirmedAction();
      }
    }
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

/// A push can time out after TDLib bound an exact message but before it
/// posted the detailed notification. Never infer a target from the receiver.
bool hasRoutedAndroidFallback(NotificationDeliveryRecord record) =>
    record.owner == NotificationPresentationOwner.genericLocal &&
    record.channel == NotificationDeliveryChannel.pushGeneric &&
    record.receiverId != 0 &&
    record.systemNotificationId != null &&
    !record.hasAmbiguousAccount &&
    !record.hasAmbiguousChat &&
    !record.hasAmbiguousTarget &&
    record.accountSlot != null &&
    (record.accountKey?.isNotEmpty ?? false) &&
    (record.chatId ?? 0) != 0 &&
    (record.messageId ?? 0) > 0 &&
    record.notificationGroupId != null &&
    record.notificationId != null;

// A successful processPushNotification only acknowledges transport. A
// replacement can still be waiting for TDLib or for the native show call.
bool androidFallbackCanRetire(NotificationDeliveryRecord? delivery) {
  if (delivery == null) return false;
  // A cancelled attempt to show details is not a dismissal of the fallback.
  if (delivery.status == NotificationDeliveryStatus.opened ||
      delivery.status == NotificationDeliveryStatus.removed) {
    return true;
  }
  return delivery.status == NotificationDeliveryStatus.presented &&
      delivery.owner == NotificationPresentationOwner.detailedLocal &&
      delivery.systemNotificationId != null;
}

bool matchesAndroidFallback(
  ActiveNotification item,
  int id,
  String deliveryId,
) =>
    item.id == id &&
    item.tag == null &&
    item.groupKey == androidGenericNotificationGroup(deliveryId);

// Android reuses a single fallback notification ID per receiver. An inline
// reply can complete after a newer notification has replaced the old one.
Future<void> finishAndroidFallbackAction(
  NotificationDeliveryRecord record,
) async {
  await const AndroidPushInbox().remove(record.id);
  await cancelMatchingAndroidFallback(record.systemNotificationId!, record.id);
}

Future<void> cancelMatchingAndroidFallback(
  int systemId,
  String deliveryId,
) async {
  final plugin = FlutterLocalNotificationsPlugin();
  final active = await plugin.getActiveNotifications();
  if (active.any(
    (item) => matchesAndroidFallback(item, systemId, deliveryId),
  )) {
    await plugin.cancel(id: systemId);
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
  if (data is! Map<String, dynamic>) return null;
  if (data['push_inbox_id'] case final String inboxId) {
    if (data['action_delivery_id'] != inboxId || inboxId.isEmpty) return null;
    final fallback = await ledger.find(inboxId);
    if (fallback == null ||
        fallback.status != NotificationDeliveryStatus.presented ||
        !hasRoutedAndroidFallback(fallback)) {
      return null;
    }
    return fallback;
  }
  if (data['td_notification'] != true || data['target_kind'] != 'message') {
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
