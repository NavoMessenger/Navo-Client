import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/reply_quote_visibility.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  const discussion = (chatId: -100, messageId: 10);
  const channel = (chatId: -200, messageId: 20);
  const roots = [discussion, channel];

  ChatMessage comment({int? replyId = 10, int? replyChatId}) =>
      ChatMessage(
          id: 30,
          isOutgoing: false,
          text: 'comment',
          date: 1,
          replyToMessageId: replyId,
        )
        ..chatId = discussion.chatId
        ..replyToChatId = replyChatId;

  test('ordinary comments omit the discussion root in every quote state', () {
    for (final state in ReplyQuoteState.values) {
      for (final explicitChat in [null, discussion.chatId]) {
        final message = comment(replyChatId: explicitChat)
          ..replyQuoteState = state;
        expect(shouldShowReplyQuote(message, threadRoots: roots), isFalse);
        // Hiding the visual quote must preserve the actual reply relationship.
        expect(message.replyToMessageId, discussion.messageId);
      }
    }
  });

  test('channel original and discussion copy both count as the root', () {
    final message = comment(replyId: 20, replyChatId: channel.chatId);
    expect(shouldShowReplyQuote(message, threadRoots: roots), isFalse);
  });

  test('reply to another comment retains its quote', () {
    expect(
      shouldShowReplyQuote(comment(replyId: 11), threadRoots: roots),
      isTrue,
    );
  });

  test('matching message ID in another chat is not the current root', () {
    expect(
      shouldShowReplyQuote(comment(replyChatId: -300), threadRoots: roots),
      isTrue,
    );
  });

  test('ordinary chat and forum views keep their original reply quotes', () {
    expect(shouldShowReplyQuote(comment()), isTrue);
  });

  test('manual snippet and poll option remain visible even on the root', () {
    final manual = comment()..replyToQuoteIsManual = true;
    final poll = comment()..replyToPollOptionId = 'option';
    expect(shouldShowReplyQuote(manual, threadRoots: roots), isTrue);
    expect(shouldShowReplyQuote(poll, threadRoots: roots), isTrue);
  });

  test(
    'no reply and invalid or unknown roots do not hide unrelated quotes',
    () {
      expect(shouldShowReplyQuote(comment(replyId: null)), isFalse);
      expect(
        shouldShowReplyQuote(
          comment(),
          threadRoots: [(chatId: -100, messageId: 0)],
        ),
        isTrue,
      );
      final unknownChat = comment()..chatId = null;
      expect(shouldShowReplyQuote(unknownChat, threadRoots: roots), isTrue);
    },
  );
}
