import '../tdlib/td_models.dart';

/// The same post can have a channel ID and a linked discussion message ID.
typedef ReplyQuoteRoot = ({int chatId, int messageId});

/// Thread membership is implicit in the current view. Keep explicit snippets,
/// poll-option replies, and replies to other comments visible.
bool shouldShowReplyQuote(
  ChatMessage message, {
  Iterable<ReplyQuoteRoot> threadRoots = const [],
}) {
  final replyId = message.replyToMessageId;
  if (replyId == null) return false;
  if (message.replyToQuoteIsManual ||
      message.replyToChecklistTaskId != null ||
      message.replyToPollOptionId != null) {
    return true;
  }
  final replyChatId = message.replyToChatId ?? message.chatId;
  return !threadRoots.any(
    (root) =>
        root.messageId != 0 &&
        root.chatId == replyChatId &&
        root.messageId == replyId,
  );
}
