import '../tdlib/td_models.dart';

enum OutgoingMessageTopicKind { none, thread, forum, directMessages }

Map<String, dynamic> inputMessageReplyToMessage(int messageId) => {
  '@type': 'inputMessageReplyToMessage',
  'message_id': messageId,
};

class OutgoingReplySnapshot {
  OutgoingReplySnapshot.fromMessage(ChatMessage message)
    : messageId = message.id,
      chatId = message.chatId,
      preview = message.text,
      sender = message.senderName,
      date = message.date,
      senderUserId = message.senderId,
      image = message.image,
      entities = List<MessageTextEntity>.unmodifiable(message.textEntities);

  const OutgoingReplySnapshot({
    required this.messageId,
    this.chatId,
    this.preview = '',
    this.sender,
    this.date = 0,
    this.senderUserId,
    this.image,
    this.entities = const [],
  });

  final int messageId;
  final int? chatId;
  final String preview;
  final String? sender;
  final int date;
  final int? senderUserId;
  final TdFileRef? image;
  final List<MessageTextEntity> entities;

  void applyTo(ChatMessage message, {bool inheritTarget = true}) {
    if (message.replyToMessageId != null &&
        message.replyToMessageId != messageId) {
      return;
    }
    if (message.replyToMessageId == null) {
      if (!inheritTarget) return;
      message.replyToMessageId = messageId;
    }
    message.replyToChatId ??= chatId;
    if (message.replyToPreview?.trim().isEmpty ?? true) {
      message.replyToPreview = preview;
    }
    if (message.replyToSender?.trim().isEmpty ?? true) {
      message.replyToSender = sender;
    }
    if (message.replyToEntities.isEmpty && message.replyToPreview == preview) {
      message.replyToEntities = entities;
    }
    message.replyToDate ??= date > 0 ? date : null;
    message.replyToSenderUserId ??= senderUserId;
    message.replyToImage ??= image;
    message.replyQuoteState = message.hasReplyQuoteContent
        ? ReplyQuoteState.resolved
        : ReplyQuoteState.resolving;
  }
}

/// Immutable routing and composer state captured for one outgoing operation.
class OutgoingSendContext {
  const OutgoingSendContext({
    required this.clientId,
    required this.chatId,
    required this.topicKind,
    required this.sendingId,
    this.messageThreadId,
    this.reply,
    this.paidMessageStarCount = 0,
    this.scheduleDate,
    this.scheduleWhenOnline = false,
    this.replyMarkup,
  });

  final int clientId;
  final int chatId;
  final OutgoingMessageTopicKind topicKind;
  final int? messageThreadId;
  final OutgoingReplySnapshot? reply;
  final int paidMessageStarCount;
  final int? scheduleDate;
  final bool scheduleWhenOnline;
  final Map<String, dynamic>? replyMarkup;
  final int sendingId;

  OutgoingSendContext copyWith({
    int? sendingId,
    int? scheduleDate,
    bool? scheduleWhenOnline,
    bool clearScheduleDate = false,
  }) => OutgoingSendContext(
    clientId: clientId,
    chatId: chatId,
    topicKind: topicKind,
    sendingId: sendingId ?? this.sendingId,
    messageThreadId: messageThreadId,
    reply: reply,
    paidMessageStarCount: paidMessageStarCount,
    scheduleDate: clearScheduleDate
        ? null
        : (scheduleDate ?? this.scheduleDate),
    scheduleWhenOnline: scheduleWhenOnline ?? this.scheduleWhenOnline,
    replyMarkup: replyMarkup,
  );

  Map<String, dynamic> attach(Map<String, dynamic> request) {
    final result = Map<String, dynamic>.from(request)..['chat_id'] = chatId;
    final threadId = messageThreadId;
    if (threadId != null && threadId != 0) {
      switch (topicKind) {
        case OutgoingMessageTopicKind.none:
          break;
        case OutgoingMessageTopicKind.thread:
          result['topic_id'] = {
            '@type': 'messageTopicThread',
            'message_thread_id': threadId,
          };
        case OutgoingMessageTopicKind.forum:
          result['topic_id'] = {
            '@type': 'messageTopicForum',
            'forum_topic_id': threadId,
          };
        case OutgoingMessageTopicKind.directMessages:
          result['topic_id'] = {
            '@type': 'messageTopicDirectMessages',
            'direct_messages_chat_topic_id': threadId,
          };
      }
    }
    final reply = this.reply;
    if (reply != null) {
      result['reply_to'] = inputMessageReplyToMessage(reply.messageId);
    }
    final existingOptions = result['options'];
    final options = existingOptions is Map
        ? Map<String, dynamic>.from(existingOptions)
        : <String, dynamic>{};
    final schedulingState = scheduleWhenOnline
        ? <String, dynamic>{'@type': 'messageSchedulingStateSendWhenOnline'}
        : scheduleDate != null
        ? <String, dynamic>{
            '@type': 'messageSchedulingStateSendAtDate',
            'send_date': scheduleDate,
          }
        : null;
    result['options'] = {
      ...options,
      '@type': 'messageSendOptions',
      'sending_id': sendingId,
      if (paidMessageStarCount > 0)
        'paid_message_star_count': paidMessageStarCount,
      'scheduling_state': ?schedulingState,
    };
    if (replyMarkup != null) {
      result['reply_markup'] = Map<String, dynamic>.from(replyMarkup!);
    }
    return result;
  }
}
