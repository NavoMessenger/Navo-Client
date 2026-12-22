import 'package:flutter/widgets.dart';
import 'service_message_event.dart';
import 'td_models.dart';

enum ServiceActionKind { user, chat, message, topic, details }

class ServiceAction {
  const ServiceAction(this.kind, this.id, {this.chatId});
  final ServiceActionKind kind;
  final int id;
  final int? chatId;
}

class ServiceTextPart {
  const ServiceTextPart(this.text, [this.action]);
  final String text;
  final ServiceAction? action;
}

class ServiceMessagePresentation {
  const ServiceMessagePresentation(this.parts, {this.card = false});
  final List<ServiceTextPart> parts;
  final bool card;
  String get text => parts.map((p) => p.text).join();

  static ServiceMessagePresentation resolve(
    ServiceMessageEvent e, {
    required bool chinese,
    required int chatId,
    bool isChannel = false,
    int? selfId,
    String actorName = '',
    Map<int, String> users = const {},
    ChatMessage? target,
    String fallbackActor = '',
    bool includeActor = true,
    bool includeOptionText = true,
  }) {
    String tr(String zh, String en) => chinese ? zh : en;
    final f = e.fields;
    final actor = e.actorId == selfId && !e.actorIsChat
        ? tr('你', 'You')
        : actorName.isNotEmpty
        ? actorName
        : fallbackActor.isNotEmpty
        ? fallbackActor
        : tr(e.actorIsChat ? '频道' : '成员', e.actorIsChat ? 'Channel' : 'Member');
    final actorAction = e.actorId == 0
        ? null
        : ServiceAction(
            e.actorIsChat ? ServiceActionKind.chat : ServiceActionKind.user,
            e.actorId,
          );
    final parts = <ServiceTextPart>[];
    void plain(String s) => parts.add(ServiceTextPart(s));
    void who() {
      if (!includeActor) return;
      if (e.actorId == 0 && actorName.isEmpty && fallbackActor.isEmpty) return;
      parts.add(ServiceTextPart(actor, actorAction));
      plain(' ');
    }

    void user(int id) => parts.add(
      ServiceTextPart(
        id == selfId ? tr('你', 'you') : users[id] ?? tr('成员', 'member'),
        ServiceAction(ServiceActionKind.user, id),
      ),
    );
    void members() {
      for (var i = 0; i < e.userIds.length; i++) {
        if (i > 0) plain(tr('、', ', '));
        user(e.userIds[i]);
      }
    }

    void targetPart(String text) => parts.add(
      ServiceTextPart(
        text,
        e.targetMessageId == null || e.targetMessageId == 0
            ? null
            : ServiceAction(
                ServiceActionKind.message,
                e.targetMessageId!,
                chatId: e.targetChatId ?? chatId,
              ),
      ),
    );
    String quoted(Object? s) =>
        s is String && s.isNotEmpty ? ' “${s.characters.take(80)}”' : '';
    switch (e.type) {
      case 'messagePinMessage':
        who();
        plain(tr('已置顶 ', 'pinned '));
        targetPart(
          target == null ? tr('一条消息', 'a message') : preview(target, chinese),
        );
      case 'messageChatAddMembers':
        who();
        if (e.userIds.length == 1 && e.userIds.first == e.actorId) {
          plain(tr('加入了群组', 'joined the group'));
        } else {
          plain(tr('邀请了 ', 'added '));
          members();
        }
      case 'messageChatDeleteMember':
        who();
        if (e.userIds.contains(e.actorId)) {
          plain(tr('退出了群组', 'left the group'));
        } else {
          plain(tr('移除了 ', 'removed '));
          members();
        }
      case 'messageChatOwnerChanged':
      case 'messageChatOwnerLeft':
        who();
        plain(tr('将所有权转让给 ', 'transferred ownership to '));
        members();
        if (e.type == 'messageChatOwnerLeft')
          plain(tr('并退出了群组', ' and left the group'));
      case 'messageChatChangeTitle':
        who();
        plain(e.label(chinese) + quoted(f['title']));
      case 'messageBasicGroupChatCreate':
      case 'messageSupergroupChatCreate':
        who();
        plain(e.label(chinese) + quoted(f['title']));
      case 'messageForumTopicCreated':
      case 'messageForumTopicEdited':
        who();
        parts.add(
          ServiceTextPart(
            e.label(chinese) + quoted(f['name']),
            e.topicId == null
                ? null
                : ServiceAction(
                    ServiceActionKind.topic,
                    e.topicId!,
                    chatId: chatId,
                  ),
          ),
        );
        if (f['edit_icon_custom_emoji_id'] == true)
          plain(tr('，更新了图标', ', updated the icon'));
      case 'messageForumTopicIsClosedToggled':
        who();
        plain(
          f['is_closed'] == true
              ? tr('关闭了话题', 'closed the topic')
              : tr('重新打开了话题', 'reopened the topic'),
        );
      case 'messageForumTopicIsHiddenToggled':
        who();
        plain(
          f['is_hidden'] == true
              ? tr('隐藏了 General 话题', 'hid the General topic')
              : tr('显示了 General 话题', 'unhid the General topic'),
        );
      case 'messageChatHasProtectedContentToggled':
        who();
        plain(
          f['new_has_protected_content'] == true
              ? tr('开启了内容保护', 'enabled content protection')
              : tr('关闭了内容保护', 'disabled content protection'),
        );
      case 'messageChatSetMessageAutoDeleteTime':
        who();
        final seconds = f['message_auto_delete_time'];
        plain(
          seconds == 0
              ? tr('关闭了自动删除', 'disabled auto-delete')
              : tr('将自动删除时间设为 ', 'set auto-delete to ') +
                    (seconds is int
                        ? _duration(seconds, chinese)
                        : tr('未知', 'unknown')),
        );
      case 'messageChatBoost':
        who();
        plain(e.label(chinese));
        if (f['boost_count'] != null) plain(' ×${f['boost_count']}');
      case 'messageCustomServiceAction':
        plain(
          f['text'] as String? ?? tr('不支持的服务事件', 'Unsupported service event'),
        );
      case 'messagePollOptionAdded':
      case 'messagePollOptionDeleted':
        who();
        targetPart(
          e.label(chinese) + (includeOptionText ? quoted(f['text']) : ''),
        );
      case 'messageGroupCall':
        plain(
          isChannel && f['is_active'] == true
              ? tr('频道直播进行中', 'Live stream in progress')
              : isChannel && f['was_missed'] == true
              ? tr('未接频道直播', 'Missed live stream')
              : isChannel
              ? tr('频道直播已结束', 'Live stream ended')
              : f['is_active'] == true
              ? tr('群通话进行中', 'Group call in progress')
              : f['was_missed'] == true
              ? tr('未接群通话', 'Missed group call')
              : tr('群通话已结束', 'Group call ended'),
        );
      case 'messageVideoChatScheduled':
      case 'messageVideoChatStarted':
      case 'messageVideoChatEnded':
      case 'messageInviteVideoChatParticipants':
        who();
        final channelLabel = switch (e.type) {
          'messageVideoChatScheduled' => tr(
            '预约了频道直播',
            'scheduled a live stream',
          ),
          'messageVideoChatStarted' => tr('开始了频道直播', 'started a live stream'),
          'messageVideoChatEnded' => tr('频道直播已结束', 'live stream ended'),
          _ => tr('邀请成员参加频道直播', 'invited members to a live stream'),
        };
        targetPart(isChannel ? channelLabel : e.label(chinese));
        if (e.type == 'messageInviteVideoChatParticipants') {
          plain(' ');
          members();
        }
      case 'messageUpgradedGiftPurchaseOfferRejected':
        plain(
          f['was_expired'] == true
              ? tr('礼物购买报价已过期', 'Gift purchase offer expired')
              : tr('礼物购买报价已拒绝', 'Gift purchase offer rejected'),
        );
      case 'messageUsersShared':
        who();
        plain(e.label(chinese));
        plain(' ');
        members();
      case 'messageChatShared':
        who();
        plain(e.label(chinese));
        final id = f['shared_chat_id'];
        if (id is int)
          parts.add(
            ServiceTextPart(
              quoted(f['shared_chat_title']),
              ServiceAction(ServiceActionKind.chat, id),
            ),
          );
      case 'messageProximityAlertTriggered':
        plain(e.label(chinese));
        final meters = f['distance'];
        if (meters is num) plain(tr('（$meters 米）', ' ($meters m)'));
      case 'messageChatHasProtectedContentDisableRequested':
        who();
        plain(
          f['is_expired'] == true
              ? tr(
                  '关闭内容保护的请求已过期',
                  'request to disable content protection expired',
                )
              : e.label(chinese),
        );
      case 'messageChatSetTheme':
        who();
        plain(e.label(chinese));
        final theme = f['theme'];
        if (theme is Map) plain(quoted(theme['name'] ?? theme['emoji']));
      case 'messageChatSetBackground':
        who();
        plain(e.label(chinese));
        if (f['only_for_self'] == true)
          plain(tr('（仅自己可见）', ' (only for themselves)'));
      case 'messageExpiredPhoto':
      case 'messageExpiredVideo':
      case 'messageExpiredVideoNote':
      case 'messageExpiredVoiceNote':
        plain(e.label(chinese));
      case 'messagePaidMessagePriceChanged':
      case 'messageDirectMessagePriceChanged':
        who();
        final n = f['paid_message_star_count'];
        plain(
          e.type == 'messageDirectMessagePriceChanged' &&
                  f['is_enabled'] == false
              ? tr('关闭了频道私信', 'disabled direct messages')
              : n == 0
              ? tr('取消了消息收费', 'disabled paid messages')
              : tr('将每条消息价格设为 ', 'set message price to ') +
                    (n == null ? tr('未知', 'unknown') : '$n Stars'),
        );
      case 'messageChecklistTasksDone':
        who();
        targetPart(e.label(chinese));
        final done = f['marked_as_done_task_ids_count'],
            undone = f['marked_as_not_done_task_ids_count'];
        if (done != null) plain(tr('，完成 $done 项', ', completed $done'));
        if (undone != null) plain(tr('，取消完成 $undone 项', ', unchecked $undone'));
      case 'messageChecklistTasksAdded':
        who();
        targetPart(e.label(chinese));
        if (f['task_count'] != null) plain(' (${f['task_count']})');
      case 'messageGameScore':
        who();
        targetPart(e.label(chinese));
        if (f['score'] != null) plain(' ${f['score']}');
      default:
        who();
        targetPart(e.label(chinese));
        if (e.type == 'messageChatUpgradeFrom') plain(quoted(f['title']));
        if (f['invoice_name'] != null) plain(quoted(f['invoice_name']));
        if (f['winner_count'] != null)
          plain(
            tr('，${f['winner_count']} 位获奖者', ', ${f['winner_count']} winners'),
          );
    }
    return ServiceMessagePresentation(
      List.unmodifiable(parts),
      card: ServiceMessageEvent.cardTypes.contains(e.type),
    );
  }

  static String preview(ChatMessage m, bool zh) {
    String tr(String a, String b) => zh ? a : b;
    final kind = switch (m.contentType) {
      'messagePhoto' => tr('照片', 'a photo'),
      'messageVideo' => tr('视频', 'a video'),
      'messageAnimation' => tr('GIF 动图', 'a GIF'),
      'messageAudio' => tr('音乐', 'music'),
      'messageVoiceNote' => tr('语音消息', 'a voice message'),
      'messageVideoNote' => tr('视频消息', 'a video message'),
      'messageDocument' => tr('文件', 'a file'),
      'messageSticker' => tr('贴纸', 'a sticker'),
      'messagePoll' => tr('投票', 'a poll'),
      'messageChecklist' => tr('清单', 'a checklist'),
      _ => '',
    };
    if (kind.isNotEmpty) return kind;
    final normalized = m.text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (normalized.isEmpty) return tr('一条消息', 'a message');
    final chars = normalized.characters;
    return '“${chars.take(40)}${chars.length > 40 ? '…' : ''}”';
  }

  static String _duration(int seconds, bool zh) {
    for (final unit in [
      (86400, '天', 'day'),
      (3600, '小时', 'hour'),
      (60, '分钟', 'minute'),
      (1, '秒', 'second'),
    ]) {
      if (seconds % unit.$1 == 0) {
        final n = seconds ~/ unit.$1;
        return zh ? '$n ${unit.$2}' : '$n ${unit.$3}${n == 1 ? '' : 's'}';
      }
    }
    return '$seconds';
  }
}
