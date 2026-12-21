import 'package:flutter/foundation.dart';

/// Schema: tool/tdlib_schema.json.
/// Only display-safe fields are exposed. Never persist arbitrary event JSON.
@immutable
class ServiceMessageEvent {
  const ServiceMessageEvent({
    required this.type,
    required this.actorId,
    required this.actorIsChat,
    required this.fields,
    required this.userIds,
    this.targetMessageId,
    this.targetChatId,
    this.topicId,
    this._starsCredit,
  });

  // In-memory only. Never expose this ID to display fields, storage or logs.
  final String? _starsCredit;
  bool get hasStarsCredit => _starsCredit?.isNotEmpty == true;
  bool matchesStarsCredit(String? id) => hasStarsCredit && _starsCredit == id;
  final String type;
  final int actorId;
  final bool actorIsChat;
  final Map<String, Object?> fields;
  final List<int> userIds;
  final int? targetMessageId, targetChatId;
  final int? topicId;
  static const labels = <String, (String, String)>{
    'messageGiveaway': ('赠奖活动', 'Giveaway'),
    'messageGiveawayWinners': ('赠奖获奖名单', 'Giveaway winners'),
    'messageGiveawayPrizeStars': (
      '获得了 Stars 赠奖',
      'received a Stars giveaway prize',
    ),
    'messageGroupCall': ('群通话', 'Group call'),
    'messagePollOptionAdded': ('添加了投票选项', 'added a poll option'),
    'messagePollOptionDeleted': ('删除了投票选项', 'removed a poll option'),
    'messageUpgradedGiftPurchaseOffer': (
      '提出了礼物购买报价',
      'made a gift purchase offer',
    ),
    'messageUpgradedGiftPurchaseOfferRejected': (
      '礼物购买报价已拒绝或过期',
      'gift purchase offer rejected or expired',
    ),
    'messageBasicGroupChatCreate': ('创建了群组', 'created the group'),
    'messageSupergroupChatCreate': ('创建了频道或群组', 'created the chat'),
    'messageChatChangeTitle': ('修改了名称', 'changed the title'),
    'messageChatChangePhoto': ('更新了聊天头像', 'updated the chat photo'),
    'messageChatDeletePhoto': ('移除了聊天头像', 'removed the chat photo'),
    'messageChatOwnerLeft': ('离开并转让了所有权', 'left and transferred ownership'),
    'messageChatOwnerChanged': ('转让了所有权', 'transferred ownership'),
    'messageChatHasProtectedContentToggled': (
      '修改了内容保护',
      'changed content protection',
    ),
    'messageChatHasProtectedContentDisableRequested': (
      '请求关闭内容保护',
      'requested to disable content protection',
    ),
    'messageChatAddMembers': ('邀请了成员', 'added members'),
    'messageChatJoinFromCommunity': ('通过社区加入', 'joined through a community'),
    'messageChatAddedToCommunity': (
      '将聊天加入了社区',
      'added the chat to a community',
    ),
    'messageChatRemovedFromCommunity': (
      '将聊天移出了社区',
      'removed the chat from a community',
    ),
    'messageUnpaidMessagesAllowedByLink': (
      '通过链接获得了免费发言权限',
      'can send messages for free via a link',
    ),
    'messageChatJoinByLink': ('通过邀请链接加入', 'joined via invite link'),
    'messageChatJoinByRequest': ('通过申请加入', 'joined by request'),
    'messageChatDeleteMember': ('移除了成员', 'removed a member'),
    'messageChatUpgradeTo': ('将群组升级为超级群组', 'upgraded the group'),
    'messageChatUpgradeFrom': ('由普通群组升级', 'upgraded from a basic group'),
    'messagePinMessage': ('置顶了一条消息', 'pinned a message'),
    'messageScreenshotTaken': ('截取了屏幕', 'took a screenshot'),
    'messageChatSetBackground': ('更改了聊天背景', 'changed the chat background'),
    'messageChatSetTheme': ('更改了聊天主题', 'changed the chat theme'),
    'messageChatSetMessageAutoDeleteTime': (
      '修改了自动删除时间',
      'changed auto-delete timer',
    ),
    'messageChatBoost': ('助力了聊天', 'boosted the chat'),
    'messageForumTopicCreated': ('创建了话题', 'created a topic'),
    'messageForumTopicEdited': ('修改了话题', 'edited the topic'),
    'messageForumTopicIsClosedToggled': ('修改了话题状态', 'changed topic status'),
    'messageForumTopicIsHiddenToggled': (
      '修改了话题可见性',
      'changed topic visibility',
    ),
    'messageSuggestProfilePhoto': ('建议了新的头像', 'suggested a profile photo'),
    'messageSuggestBirthdate': ('建议了生日信息', 'suggested a birthdate'),
    'messageCustomServiceAction': ('', ''),
    'messageGameScore': ('取得了游戏分数', 'scored in a game'),
    'messageManagedBotCreated': ('创建了托管机器人', 'created a managed bot'),
    'messagePaymentSuccessful': ('付款成功', 'payment successful'),
    'messagePaymentSuccessfulBot': ('收款成功', 'payment received'),
    'messagePaymentRefunded': ('付款已退款', 'payment refunded'),
    'messageGiveawayCreated': ('发起了赠奖活动', 'started a giveaway'),
    'messageGiveawayCompleted': ('赠奖活动已结束', 'giveaway completed'),
    'messagePaidMessagesRefunded': ('付费消息已退款', 'paid messages refunded'),
    'messagePaidMessagePriceChanged': ('修改了消息价格', 'changed message price'),
    'messageDirectMessagePriceChanged': (
      '修改了频道私信设置',
      'changed direct message settings',
    ),
    'messageChecklistTasksDone': ('更新了清单任务状态', 'updated checklist tasks'),
    'messageChecklistTasksAdded': ('添加了清单任务', 'added checklist tasks'),
    'messageSuggestedPostApprovalFailed': ('投稿批准失败', 'post approval failed'),
    'messageSuggestedPostApproved': ('批准了投稿', 'approved the post'),
    'messageSuggestedPostDeclined': ('拒绝了投稿', 'declined the post'),
    'messageSuggestedPostPaid': ('投稿收益已支付', 'post payment completed'),
    'messageSuggestedPostRefunded': ('投稿收益已退款', 'post payment refunded'),
    'messageContactRegistered': ('加入了 Telegram', 'joined Telegram'),
    'messageUsersShared': ('分享了用户资料', 'shared user information'),
    'messageChatShared': ('分享了聊天资料', 'shared chat information'),
    'messageBotWriteAccessAllowed': ('获准发送消息', 'was allowed to send messages'),
    'messageWebAppDataSent': ('提交了应用数据', 'submitted app data'),
    'messageWebAppDataReceived': ('收到了应用数据', 'received app data'),
    'messagePassportDataSent': ('分享了身份资料', 'shared identity information'),
    'messagePassportDataReceived': ('收到了身份资料', 'received identity information'),
    'messageProximityAlertTriggered': (
      '触发了距离提醒',
      'triggered a proximity alert',
    ),
    'messageVideoChatScheduled': ('预约了群通话', 'scheduled a group call'),
    'messageVideoChatStarted': ('开始了群通话', 'started a group call'),
    'messageVideoChatEnded': ('群通话已结束', 'group call ended'),
    'messageInviteVideoChatParticipants': (
      '邀请成员参加群通话',
      'invited members to a group call',
    ),
    'messageExpiredPhoto': ('照片已过期', 'photo expired'),
    'messageExpiredVideo': ('视频已过期', 'video expired'),
    'messageExpiredVideoNote': ('视频消息已过期', 'video message expired'),
    'messageExpiredVoiceNote': ('语音消息已过期', 'voice message expired'),
  };
  static bool supports(String? type) => labels.containsKey(type);
  // Ordinary giveaway posts remain replyable/forwardable content, not service
  // actions; they share the card renderer, not service-message permissions.
  static const normalCardTypes = {'messageGiveaway', 'messageGiveawayWinners'};
  static const giveawayTypes = {
    ...normalCardTypes,
    'messageGiveawayCreated',
    'messageGiveawayCompleted',
    'messageGiveawayPrizeStars',
  };
  bool get isGiveaway => giveawayTypes.contains(type);

  static const cardTypes = {
    ...normalCardTypes,
    'messageGiveawayPrizeStars',
    'messageGroupCall',
    'messageUpgradedGiftPurchaseOffer',
    'messageUpgradedGiftPurchaseOfferRejected',
    'messageChatChangePhoto',
    'messageSuggestProfilePhoto',
    'messageChatSetBackground',
    'messageChatSetTheme',
    'messageSuggestBirthdate',
    'messagePaymentSuccessful',
    'messagePaymentSuccessfulBot',
    'messagePaymentRefunded',
    'messageGiveawayCreated',
    'messageGiveawayCompleted',
    'messageVideoChatScheduled',
    'messageVideoChatStarted',
    'messageVideoChatEnded',
    'messageInviteVideoChatParticipants',
  };
  static const _safeKeys = {
    'title',
    'name',
    'text',
    'duration',
    'start_date',
    'send_date',
    'is_closed',
    'is_hidden',
    'new_has_protected_content',
    'is_expired',
    'message_auto_delete_time',
    'only_for_self',
    'boost_count',
    'score',
    'currency',
    'total_amount',
    'invoice_name',
    'subscription_until_date',
    'is_recurring',
    'paid_message_star_count',
    'star_count',
    'message_count',
    'is_enabled',
    'winner_count',
    'additional_chat_count',
    'only_new_members',
    'is_star_giveaway',
    'was_refunded',
    'unclaimed_prize_count',
    'comment',
    'edit_icon_custom_emoji_id',
    'icon_custom_emoji_id',
    'group_call_id',
    'button_text',
    'distance',
    'prize_description',
    'actual_winners_selection_date',
    'is_unclaimed',
    'is_active',
    'was_missed',
    'is_video',
    'was_expired',
    'expiration_date',
  };
  factory ServiceMessageEvent.fromJson(
    Map<String, dynamic> content,
    Map<String, dynamic>? sender, {
    int? topicId,
  }) {
    int? number(Object? v) => v is int ? v : int.tryParse('$v');
    final ids = <int>[];
    for (final key in ['member_user_ids', 'user_ids']) {
      for (final v in content[key] is List ? content[key] as List : const []) {
        final id = number(v);
        if (id != null && id != 0) ids.add(id);
      }
    }
    for (final key in ['user_id', 'new_owner_user_id', 'bot_user_id']) {
      final id = number(content[key]);
      if (id != null && id != 0) ids.add(id);
    }
    final safe = <String, Object?>{};
    final gift = content['gift'];
    if (gift is Map) {
      for (final key in ['title', 'name', 'number', 'value_usd_amount']) {
        if (gift[key] is String || gift[key] is num)
          safe['gift_$key'] = gift[key];
      }
    }
    if (gift is Map && gift['model'] is Map) {
      final model = gift['model'] as Map;
      if (model['sticker'] is Map) {
        safe['gift_model_sticker'] = _freeze(model['sticker']);
      }
    }
    final sticker = content['sticker'];
    if (sticker is Map && sticker['thumbnail'] is Map)
      safe['sticker_thumbnail'] = _freeze(sticker['thumbnail']);
    final prize = content['prize'];
    if (prize is Map) {
      for (final key in ['star_count', 'month_count']) {
        if (prize[key] is num) safe[key] = prize[key];
      }
    }
    final parameters = content['parameters'];
    if (parameters is Map && content['@type'] == 'messageGiveaway') {
      safe['winners_selection_date'] = number(
        parameters['winners_selection_date'],
      );
      for (final key in [
        'only_new_members',
        'has_public_winners',
        'prize_description',
      ]) {
        if (parameters[key] is bool || parameters[key] is String) {
          safe[key] = parameters[key];
        }
      }
      final chats = parameters['additional_chat_ids'];
      final countries = parameters['country_codes'];
      if (chats is List) {
        safe['additional_chat_ids'] = List<int>.unmodifiable(
          chats.map(number).whereType<int>().where((id) => id < 0).toSet(),
        );
      }
      if (countries is List) {
        safe['country_codes'] = List<String>.unmodifiable(
          countries.whereType<String>(),
        );
      }
    }
    if (content['winner_user_ids'] is List) {
      for (final value in content['winner_user_ids'] as List) {
        final id = number(value);
        if (id != null) ids.add(id);
      }
    }
    for (final value
        in content['users'] is List ? content['users'] as List : const []) {
      if (value is Map) {
        final id = number(value['user_id']);
        if (id != null) ids.add(id);
      }
    }
    final sharedChat = content['chat'];
    if (sharedChat is Map) {
      safe['shared_chat_id'] = number(sharedChat['chat_id']);
      if (sharedChat['title'] is String)
        safe['shared_chat_title'] = sharedChat['title'];
    }
    for (final key in ['traveler_id', 'watcher_id']) {
      final sender = content[key];
      if (sender is Map) {
        final id = number(sender['user_id'] ?? sender['chat_id']);
        safe[key] = id;
        if (id != null && sender['user_id'] != null) ids.add(id);
      }
    }
    for (final key in _safeKeys) {
      final value = content[key];
      if (value is String || value is num || value is bool) safe[key] = value;
    }
    final formatted = content['text'];
    if (formatted is Map && formatted['text'] is String)
      safe['text'] = formatted['text'];
    // Enum discriminators are safe; their nested payloads may not be.
    for (final key in ['reason', 'state']) {
      final value = content[key];
      if (value is Map && value['@type'] is String) safe[key] = value['@type'];
    }
    final price = content['price'];
    if (price is Map) {
      if (price['@type'] is String) safe['price_type'] = price['@type'];
      for (final key in ['star_count', 'toncoin_cent_count']) {
        if (price[key] is num) safe[key] = price[key];
      }
    }
    // Display fields exclude invoice_payload, order_info, transaction IDs,
    // Web App data, passport elements, or credentials.
    for (final key in [
      'marked_as_done_task_ids',
      'marked_as_not_done_task_ids',
    ]) {
      if (content[key] is List)
        safe['${key}_count'] = (content[key] as List).length;
    }
    if (content['tasks'] is List)
      safe['task_count'] = (content['tasks'] as List).length;
    for (final key in ['photo', 'background', 'theme', 'birthdate', 'icon']) {
      if (content[key] is Map<String, dynamic>)
        safe[key] = _freeze(content[key]);
    }
    return ServiceMessageEvent(
      type: content['@type'] as String? ?? 'unknown',
      actorId: number(sender?['user_id'] ?? sender?['chat_id']) ?? 0,
      actorIsChat: sender?['@type'] == 'messageSenderChat',
      fields: Map.unmodifiable(safe),
      starsCredit:
          content['@type'] == 'messageGiveawayPrizeStars' &&
              content['transaction_id'] is String
          ? content['transaction_id'] as String
          : null,
      userIds: List.unmodifiable(ids.toSet()),
      targetChatId: number(
        content['invoice_chat_id'] ??
            content['boosted_chat_id'] ??
            (parameters is Map ? parameters['boosted_chat_id'] : null),
      ),
      topicId: topicId,
      targetMessageId: number(
        content['message_id'] ??
            content['poll_message_id'] ??
            content['offer_message_id'] ??
            content['game_message_id'] ??
            content['checklist_message_id'] ??
            content['suggested_post_message_id'] ??
            content['giveaway_message_id'] ??
            content['invoice_message_id'] ??
            content['request_message_id'],
      ),
    );
  }
  static Object? _freeze(Object? value) => value is Map
      ? Map<String, Object?>.unmodifiable(
          value.map((k, v) => MapEntry(k.toString(), _freeze(v))),
        )
      : value is List
      ? List<Object?>.unmodifiable(value.map(_freeze))
      : value;
  String label(bool chinese) {
    final pair = labels[type];
    return pair == null
        ? (chinese ? '不支持的服务事件' : 'Unsupported service event')
        : chinese
        ? pair.$1
        : pair.$2;
  }
}
