import '../tdlib/td_models.dart';

/// Whether a reply still needs its original message fetched.
///
/// A thumbnail is optional in TDLib, so completion must be driven by the
/// explicit quote state. In particular, a resolved text reply without media
/// must never re-enter hydration.
bool replyQuoteNeedsHydration(ChatMessage message) {
  if (message.replyToMessageId == null) return false;
  return switch (message.replyQuoteState) {
    ReplyQuoteState.none => !message.hasReplyQuoteContent,
    ReplyQuoteState.resolving => true,
    ReplyQuoteState.resolved ||
    ReplyQuoteState.missing ||
    ReplyQuoteState.failed => false,
  };
}

/// Select neighbors by list position, never by TDLib's sparse numeric IDs.
List<ChatMessage> replyHydrationWindow(
  List<ChatMessage> messages, {
  required int? visibleMinId,
  required int? visibleMaxId,
  int padding = 24,
}) {
  if (messages.isEmpty || visibleMinId == null || visibleMaxId == null)
    return messages;
  final visible = <int>[
    for (var i = 0; i < messages.length; i++)
      if (messages[i].id >= visibleMinId && messages[i].id <= visibleMaxId) i,
  ];
  if (visible.isEmpty) return const [];
  return messages.sublist(
    (visible.first - padding).clamp(0, messages.length),
    (visible.last + padding + 1).clamp(0, messages.length),
  );
}

/// Orders reply/sender enrichment so messages nearest the visible transcript
/// are handled before off-screen history.
int compareReplyHydrationPriority(
  int a,
  int b, {
  required int? visibleMinId,
  required int? visibleMaxId,
  int? focusMessageId,
}) {
  final priority =
      replyHydrationPriority(
        a,
        visibleMinId: visibleMinId,
        visibleMaxId: visibleMaxId,
        focusMessageId: focusMessageId,
      ).compareTo(
        replyHydrationPriority(
          b,
          visibleMinId: visibleMinId,
          visibleMaxId: visibleMaxId,
          focusMessageId: focusMessageId,
        ),
      );
  if (priority != 0) return priority;
  return b.compareTo(a);
}

int replyHydrationPriority(
  int messageId, {
  required int? visibleMinId,
  required int? visibleMaxId,
  int? focusMessageId,
}) {
  if (visibleMinId == null || visibleMaxId == null) {
    if (focusMessageId != null && focusMessageId >= 0) {
      return (messageId - focusMessageId).abs();
    }
    return -messageId;
  }
  if (messageId < visibleMinId) return visibleMinId - messageId;
  if (messageId > visibleMaxId) return messageId - visibleMaxId;
  return 0;
}
