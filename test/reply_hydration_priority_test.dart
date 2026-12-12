import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/reply_hydration_priority.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  test('visible replies are prioritized ahead of off-screen history', () {
    final ids = <int>[10, 20, 30, 40, 50, 60, 70];

    ids.sort(
      (a, b) => compareReplyHydrationPriority(
        a,
        b,
        visibleMinId: 40,
        visibleMaxId: 50,
      ),
    );

    expect(ids.take(2), <int>[50, 40]);
    expect(ids.indexOf(30), lessThan(ids.indexOf(10)));
    expect(ids.indexOf(60), lessThan(ids.indexOf(70)));
  });

  test('newest replies win before the first viewport layout', () {
    final ids = <int>[10, 30, 20]
      ..sort(
        (a, b) => compareReplyHydrationPriority(
          a,
          b,
          visibleMinId: null,
          visibleMaxId: null,
        ),
      );

    expect(ids, <int>[30, 20, 10]);
  });

  test('unread landing wins before the first viewport layout', () {
    final ids = <int>[10, 40, 80, 110]
      ..sort(
        (a, b) => compareReplyHydrationPriority(
          a,
          b,
          visibleMinId: null,
          visibleMaxId: null,
          focusMessageId: 75,
        ),
      );

    expect(ids.first, 80);
    expect(ids.indexOf(40), lessThan(ids.indexOf(10)));
  });

  test('resolved text reply without thumbnail never rehydrates', () {
    final message =
        ChatMessage(
            id: 2,
            isOutgoing: false,
            text: 'body',
            date: 1,
            replyToMessageId: 1,
          )
          ..replyToPreview = 'plain text quote'
          ..replyQuoteState = ReplyQuoteState.resolved;

    expect(message.replyToImage, isNull);
    expect(replyQuoteNeedsHydration(message), isFalse);
  });

  test('only unresolved reply state requests hydration', () {
    final message = ChatMessage(
      id: 2,
      isOutgoing: false,
      text: 'body',
      date: 1,
      replyToMessageId: 1,
    );

    expect(replyQuoteNeedsHydration(message), isTrue);
    message.replyQuoteState = ReplyQuoteState.missing;
    expect(replyQuoteNeedsHydration(message), isFalse);
  });
}
