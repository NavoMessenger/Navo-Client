import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_read_cache.dart';

void main() {
  for (final reaction in [false, true]) {
    test(
      'message-level ${reaction ? 'reaction' : 'mention'} counts win over late getChat including zero',
      () async {
        final cache = TdReadCache();
        final field = reaction
            ? 'unread_reaction_count'
            : 'unread_mention_count';
        final pending = Completer<Map<String, dynamic>>();
        final request = {'@type': 'getChat', 'chat_id': 1};
        final read = cache.read(10, request, () => pending.future);
        cache.ingest(10, {
          '@type': reaction
              ? 'updateMessageUnreadReactions'
              : 'updateMessageMentionRead',
          'chat_id': 1,
          'message_id': 9,
          field: 0,
        });
        pending.complete({'id': 1, field: 5});
        expect((await read)[field], 0);
        expect(cache.cached(10, request)?[field], 0);
        expect(cache.cached(20, request), null);
      },
    );
  }
  test(
    'read commands invalidate unconfirmed attention counts; live update remains authoritative',
    () async {
      final cache = TdReadCache();
      const request = {'@type': 'getChat', 'chat_id': 1};
      cache.ingest(10, {
        '@type': 'updateNewChat',
        'chat': {'id': 1, 'unread_mention_count': 4},
      });
      const command = {'@type': 'readAllChatMentions', 'chat_id': 1};
      await cache.runCommand(10, command, () async => {});
      expect(cache.cached(10, request), null);
      await cache.read(
        10,
        request,
        () async => {'id': 1, 'unread_mention_count': 4},
      );
      await cache.runCommand(10, command, () async {
        cache.ingest(10, {
          '@type': 'updateMessageMentionRead',
          'chat_id': 1,
          'message_id': 3,
          'unread_mention_count': 0,
        });
        return {};
      });
      expect(cache.cached(10, request)?['unread_mention_count'], 0);
    },
  );
}
