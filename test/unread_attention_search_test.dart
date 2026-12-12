import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/unread_attention_search.dart';

void main() {
  for (final topic in [
    null,
    {'@type': 'messageTopicForum', 'forum_topic_id': 9},
    {'@type': 'messageTopicThread', 'message_thread_id': 9},
    {'@type': 'messageTopicDirectMessages', 'direct_messages_chat_topic_id': 9},
  ]) {
    test('oldest unread beyond 50 rows; correct scope $topic', () async {
      final requests = <Map<String, dynamic>>[];
      final id = await findUnreadAttention(
        chatId: 5,
        reactions: false,
        afterId: 0,
        topic: topic,
        isCurrent: () => true,
        query: (r) async {
          requests.add(r);
          expect(r.containsKey('message_thread_id'), false);
          expect(r['topic_id'], topic);
          final from = r['from_message_id'] as int;
          final rows = [
            for (var i = 151; i >= 1; i--)
              if (from == 0 || i < from) {'id': i},
          ].take(100).toList();
          return {'messages': rows};
        },
      );
      expect(id, 1);
      expect(requests.length, 3);
    });
  }
  test('cursor chooses next target and repeated terminal page stops', () async {
    var calls = 0;
    final id = await findUnreadAttention(
      chatId: 5,
      reactions: true,
      afterId: 5,
      topic: null,
      isCurrent: () => true,
      query: (r) async {
        calls++;
        expect(
          (r['filter'] as Map)['@type'],
          'searchMessagesFilterUnreadReaction',
        );
        return {
          'messages': [
            {'id': 9},
            {'id': 6},
          ],
        };
      },
    );
    expect(id, 6);
    expect(calls, 2);
  });
  test(
    'late search after account or scope switch cannot yield target',
    () async {
      var current = true;
      final pending = Completer<Map<String, dynamic>>();
      final result = findUnreadAttention(
        chatId: 5,
        reactions: false,
        afterId: 0,
        topic: null,
        isCurrent: () => current,
        query: (_) => pending.future,
      );
      current = false;
      pending.complete({
        'messages': [
          {'id': 7},
        ],
      });
      expect(await result, null);
    },
  );
}
