import '../tdlib/td_models.dart';

/// Canonical description of every chat navigation request.
///
/// Keeping the target and thread semantics together prevents individual entry
/// points from accidentally opening the latest window when they meant to jump
/// to a message.
enum ChatOpenSource {
  normal,
  search,
  notification,
  link,
  reply,
  readLater,
  profile,
  topic,
  splitPane,
  other,
}

class ChatOpenRequest {
  const ChatOpenRequest({
    required this.chatId,
    required this.title,
    this.threadId,
    this.targetMessageId,
    this.chat,
    this.seedMessage,
    this.source = ChatOpenSource.normal,
    this.keepProvidedTitle = false,
    this.directMessagesTopic = false,
    this.forumTopicsMode,
    this.topicRailVertical,
  });

  final int chatId;
  final int? threadId;
  final int? targetMessageId;
  final String title;
  final ChatSummary? chat;
  final ChatMessage? seedMessage;
  final ChatOpenSource source;
  final bool keepProvidedTitle;
  final bool directMessagesTopic;
  final bool? forumTopicsMode;
  final bool? topicRailVertical;

  bool get isMessageTarget => targetMessageId != null;

  ChatOpenRequest normalized() => ChatOpenRequest(
    chatId: chatId,
    title: title,
    threadId: (threadId ?? 0) == 0 ? null : threadId,
    targetMessageId: (targetMessageId ?? 0) == 0 ? null : targetMessageId,
    chat: chat,
    seedMessage: seedMessage,
    source: (targetMessageId ?? 0) == 0 ? ChatOpenSource.normal : source,
    keepProvidedTitle: keepProvidedTitle,
    directMessagesTopic: directMessagesTopic,
    forumTopicsMode: forumTopicsMode,
    topicRailVertical: topicRailVertical,
  );
}
