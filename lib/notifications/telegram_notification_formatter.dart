import 'package:flutter/foundation.dart';

import '../l10n/app_localizations.dart';
import '../l10n/telegram_language_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/service_message_event.dart';
import '../tdlib/service_message_presentation.dart';
import '../tdlib/td_models.dart';
import 'notification_message_target.dart';

enum TelegramNotificationTargetKind { message, call, system }

@immutable
class TelegramNotificationPresentation {
  const TelegramNotificationPresentation({
    required this.title,
    required this.body,
    required this.messageId,
    required this.isOutgoing,
    this.targetKind = TelegramNotificationTargetKind.message,
    this.threadId,
    this.directMessagesTopic = false,
    this.contentHidden = false,
  });

  final String title;
  final String body;
  final int? messageId;
  final bool isOutgoing;
  final TelegramNotificationTargetKind targetKind;
  final int? threadId;
  final bool directMessagesTopic;
  final bool contentHidden;
}

/// Formats TDLib Notification API objects into one platform-independent
/// presentation. OS-specific code is deliberately limited to grouping and
/// delivery; title/body/privacy semantics live here.
abstract final class TelegramNotificationFormatter {
  static const appName = 'Navo';

  static final _lineBreaks = RegExp(r'[\r\n\t\u2028\u2029]+');

  static String _compact(String text) =>
      text.replaceAll(_lineBreaks, ' ').trim();

  static TelegramNotificationPresentation format({
    required Map<String, dynamic> notification,
    required String chatTitle,
    required String senderName,
    required bool isGroup,
    bool isChannel = false,
    required bool showPreview,
    Map<int, String> serviceUsers = const {},
  }) {
    final title = _compact(chatTitle);
    final type = notification.obj('type');
    if (type == null) return _fallback(showPreview: showPreview);

    Map<String, dynamic>? content;
    int? messageId;
    int? threadId;
    var directMessagesTopic = false;
    var outgoing = false;
    switch (type.type) {
      case 'notificationTypeNewMessage':
        final message = type.obj('message');
        outgoing = message?.boolean('is_outgoing') ?? false;
        messageId = message?.int64('id');
        final route = notificationMessageTopic(message);
        threadId = route.$1;
        directMessagesTopic = route.$2;
        content = message?.obj('content');
        break;
      case 'notificationTypeNewPushMessage':
        outgoing = type.boolean('is_outgoing') ?? false;
        messageId = type.int64('message_id');
        final route = notificationMessageTopic(type);
        threadId = route.$1;
        directMessagesTopic = route.$2;
        content = type.obj('content');
        break;
      case 'notificationTypeNewCall':
        return TelegramNotificationPresentation(
          title: showPreview && title.isNotEmpty ? title : appName,
          body: showPreview
              ? telegramText(AppStringKeys.tdMessageVoiceCall)
              : genericMessageBody(),
          messageId: null,
          isOutgoing: false,
          contentHidden: !showPreview,
          targetKind: TelegramNotificationTargetKind.call,
        );
      case 'notificationTypeNewSecretChat':
        return TelegramNotificationPresentation(
          title: appName,
          body: genericMessageBody(),
          contentHidden: true,
          messageId: null,
          isOutgoing: false,
          targetKind: TelegramNotificationTargetKind.system,
        );
      default:
        return _fallback(showPreview: showPreview);
    }

    if (!showPreview || _contentMustStayHidden(content)) {
      return TelegramNotificationPresentation(
        title: appName,
        body: genericMessageBody(),
        contentHidden: true,
        messageId: messageId,
        isOutgoing: outgoing,
        threadId: threadId,
        directMessagesTopic: directMessagesTopic,
      );
    }

    final sender = _compact(senderName);
    final resolvedSender = sender.isNotEmpty
        ? sender
        : _compact(type.str('sender_name') ?? '');
    final membership = _pushMembershipSummary(content, resolvedSender);
    final service = TDParse.isServiceContent(content?.type);
    var contentText =
        membership ??
        (service
            ? TDParse.serviceText(
                content,
                sender: type.obj('message')?.obj('sender_id'),
                actorName: resolvedSender,
                users: serviceUsers,
                includeActor: true,
                isChannel: isChannel,
              )
            : summaryForContent(content, isChannel: isChannel));
    contentText = _compact(contentText);
    if (contentText.isEmpty) contentText = genericMessageBody();
    if (type.boolean('is_pinned') == true ||
        content?.boolean('is_pinned') == true) {
      contentText = AppStrings.t(AppStringKeys.notificationPinnedMessage, {
        'value1': contentText,
      });
    }
    final body =
        isGroup && !service && membership == null && resolvedSender.isNotEmpty
        ? '$resolvedSender: $contentText'
        : contentText;
    return TelegramNotificationPresentation(
      title: title.isEmpty ? appName : title,
      body: body,
      messageId: messageId,
      isOutgoing: outgoing,
      threadId: threadId,
      directMessagesTopic: directMessagesTopic,
    );
  }

  // A push carries display names and flags instead of member IDs. Normalize
  // those into the same membership semantics used by full service messages.
  static String? _pushMembershipSummary(
    Map<String, dynamic>? content,
    String actor,
  ) {
    if (content == null) return null;
    final type = content.type;
    final String messageType;
    final fields = <String, dynamic>{};
    switch (type) {
      case 'pushMessageContentChatAddMembers':
        messageType = 'messageChatAddMembers';
        fields['member_user_ids'] = [
          content.boolean('is_returned') == true ? 1 : 2,
        ];
      case 'pushMessageContentChatDeleteMember':
        messageType = 'messageChatDeleteMember';
        fields['user_id'] = content.boolean('is_left') == true ? 1 : 2;
      case 'pushMessageContentChatJoinByLink':
        messageType = 'messageChatJoinByLink';
      case 'pushMessageContentChatJoinByRequest':
        messageType = 'messageChatJoinByRequest';
      default:
        return null;
    }
    final chinese = AppStrings.currentLocaleKey.startsWith('zh');
    final member = content.boolean('is_current_user') == true
        ? (chinese ? '你' : 'you')
        : content.str('member_name')?.trim() ?? '';
    return ServiceMessagePresentation.resolve(
      ServiceMessageEvent.fromJson(
        {'@type': messageType, ...fields},
        {'@type': 'messageSenderUser', 'user_id': 1},
      ),
      chinese: chinese,
      chatId: 0,
      actorName: actor,
      fallbackActor: chinese ? '成员' : 'Member',
      users: {if (member.isNotEmpty) 2: member},
    ).text;
  }

  static String summaryForContent(
    Map<String, dynamic>? content, {
    bool isChannel = false,
  }) {
    if (content == null) return genericMessageBody();
    final membership = _pushMembershipSummary(content, '');
    if (membership != null) return membership;
    final type = content.type ?? '';
    if (type == 'messageCall' &&
        content.obj('discard_reason')?.type == 'callDiscardReasonMissed') {
      return AppStrings.t(
        content.boolean('is_video') == true
            ? AppStringKeys.notificationMissedVideoCall
            : AppStringKeys.notificationMissedVoiceCall,
      );
    }
    if (type == 'messageVoiceNote' || type == 'pushMessageContentVoiceNote') {
      final caption = _firstText(content, const ['caption']);
      if (caption.isNotEmpty) return caption;
      final seconds = content.obj('voice_note')?.integer('duration') ?? 0;
      final label = telegramText(AppStringKeys.composerVoicePreview);
      return seconds > 0
          ? '$label · ${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}'
          : label;
    }
    if (type.startsWith('message')) {
      final text =
          (isChannel && TDParse.isServiceContent(type)
                  ? TDParse.serviceText(content, isChannel: true)
                  : TDParse.messageText(content))
              .replaceAll('\n', ' ')
              .trim();
      if (text.isNotEmpty) return text;
    }

    if (isChannel) {
      final chinese = AppStrings.currentLocaleKey.startsWith('zh');
      if (type == 'pushMessageContentVideoChatStarted') {
        return chinese ? '频道直播已开始' : 'Live stream started';
      }
      if (type == 'pushMessageContentVideoChatEnded') {
        return chinese ? '频道直播已结束' : 'Live stream ended';
      }
    }

    final explicit = _firstText(content, const [
      'text',
      'caption',
      'title',
      'game_name',
      'poll_question',
    ]);
    if (explicit.isNotEmpty) return explicit;

    final lower = type.toLowerCase();
    final exact = switch (lower) {
      'pushmessagecontentbasicgroupchatcreate' =>
        AppStringKeys.tdMessageGroupCreated,
      'pushmessagecontentchatchangetitle' =>
        AppStringKeys.tdMessageGroupNameChanged,
      'pushmessagecontentchatchangephoto' =>
        AppStringKeys.tdMessageGroupPhotoUpdated,
      'pushmessagecontentvideochatstarted' =>
        AppStringKeys.tdMessageGroupVideoChatStarted,
      'pushmessagecontentvideochatended' =>
        AppStringKeys.tdMessageGroupVideoChatEnded,
      'pushmessagecontentcontactregistered' =>
        AppStringKeys.tdMessageUserJoinedTelegram,
      'pushmessagecontentgame' ||
      'pushmessagecontentgamescore' => AppStringKeys.tdMessageGame,
      'pushmessagecontentgift' ||
      'pushmessagecontentupgradedgift' ||
      'pushmessagecontentpremiumgiftcode' => AppStringKeys.tdMessageGift,
      'pushmessagecontentchecklisttasksadded' ||
      'pushmessagecontentchecklisttasksdone' =>
        AppStringKeys.tdMessageChecklist,
      'messageexpiredphoto' => AppStringKeys.tdMessageExpiredPhoto,
      'messageexpiredvideo' => AppStringKeys.tdMessageExpiredVideo,
      _ => null,
    };
    if (exact != null) return telegramText(exact);
    if (lower.contains('reaction') || content['reaction'] != null) {
      final reaction = _reactionText(content['reaction']);
      return reaction.isEmpty
          ? genericMessageBody()
          : AppStrings.t(AppStringKeys.notificationReactedToMessage, {
              'value1': reaction,
            });
    }
    if (lower.contains('videonote')) {
      return telegramText(AppStringKeys.tdMessageVideoMessage);
    }
    if (lower.contains('voicenote')) {
      return telegramText(AppStringKeys.composerVoicePreview);
    }
    if (lower.contains('paidmedia')) {
      return telegramText(AppStringKeys.tdMessagePaidContent);
    }
    if (lower.contains('forwards')) {
      return telegramText(AppStringKeys.tdMessageSubmission);
    }
    if (lower.contains('mediaalbum')) {
      final count = content.integer('total_count') ?? 0;
      final label = telegramText(AppStringKeys.tdMessagePhotoVideo);
      return count > 1 ? '$label × $count' : label;
    }
    if (lower.contains('photo')) {
      return telegramText(AppStringKeys.composerImagePreview);
    }
    if (lower.contains('video')) {
      return telegramText(AppStringKeys.chatVideoPlaceholder);
    }
    if (lower.contains('animation')) {
      return telegramText(AppStringKeys.composerAnimatedEmojiPreview);
    }
    if (lower.contains('audio')) {
      return telegramText(AppStringKeys.tdMessageMusic);
    }
    if (lower.contains('document')) {
      final name = content.obj('document')?.str('file_name')?.trim();
      if (name != null && name.isNotEmpty) return name;
      return telegramText(AppStringKeys.channelsFileAttachment);
    }
    if (lower.contains('sticker')) {
      final emoji = content.str('emoji')?.trim() ?? '';
      return emoji.isEmpty
          ? telegramText(AppStringKeys.tdMessageStickerPreview)
          : telegramText(AppStringKeys.tdMessageStickerWithEmoji, {
              'value1': emoji,
            });
    }
    if (lower.contains('contact')) {
      return telegramText(AppStringKeys.tdMessageContactCard);
    }
    if (lower.contains('location') || lower.contains('venue')) {
      return telegramText(AppStringKeys.composerLocationPreview);
    }
    if (lower.contains('poll') || lower.contains('quiz')) {
      return telegramText(AppStringKeys.tdMessagePoll);
    }
    if (lower.contains('dice')) {
      return telegramText(AppStringKeys.tdMessageDice);
    }
    if (lower.contains('checklist')) {
      return telegramText(AppStringKeys.tdMessageChecklist);
    }
    if (lower.contains('story')) {
      return telegramText(AppStringKeys.tdMessageForwardedStory);
    }
    if (lower.contains('giveaway')) {
      return telegramText(AppStringKeys.tdMessageGiveaway);
    }
    if (lower.contains('invoice')) {
      return telegramText(AppStringKeys.tdMessageProduct);
    }
    if (lower.contains('call') || lower.contains('videochat')) {
      return telegramText(AppStringKeys.tdMessageVoiceCall);
    }
    return genericMessageBody();
  }

  static bool _contentMustStayHidden(Map<String, dynamic>? content) {
    final type = content?.type?.toLowerCase() ?? '';
    return content?.boolean('is_secret') == true ||
        content?.boolean('has_spoiler') == true ||
        type.contains('hidden') ||
        type.contains('encrypted');
  }

  static String _firstText(Map<String, dynamic> object, List<String> keys) {
    for (final key in keys) {
      final value = object[key];
      if (value is String && value.trim().isNotEmpty) return value.trim();
      if (value is Map) {
        final text = value['text'];
        if (text is String && text.trim().isNotEmpty) return text.trim();
      }
    }
    return '';
  }

  static String _reactionText(Object? value) {
    if (value is String) return value.trim();
    if (value is Map) {
      final emoji = value['emoji'];
      if (emoji is String) return emoji.trim();
    }
    return '';
  }

  static TelegramNotificationPresentation _fallback({
    required bool showPreview,
  }) => TelegramNotificationPresentation(
    title: appName,
    body: genericMessageBody(),
    contentHidden: true,
    messageId: null,
    isOutgoing: false,
    targetKind: TelegramNotificationTargetKind.system,
  );

  static String genericMessageBody() =>
      AppStrings.t(AppStringKeys.notificationNewMessage);
}
