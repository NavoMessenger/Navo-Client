import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_state_store.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/tdlib/td_models.dart';

Map<String, dynamic> row(int id, {bool outgoing = false}) => {
  '@type': 'message',
  'id': id,
  'chat_id': 41,
  'date': id,
  'is_outgoing': outgoing,
  'content': {
    '@type': 'messageText',
    'text': {'text': 'row'},
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(ChatStateStore.shared.resetForTesting);
  tearDown(ChatStateStore.shared.resetForTesting);

  test(
    'new visible message commits while the older receipt is still pending',
    () async {
      final replies = <Completer<bool>>[];
      final batches = <List<int>>[];
      final vm = ChatViewModel(
        chatId: 41,
        title: 'chat',
        markReadOnOpen: false,
        receiptQuery: (r, _) {
          batches.add((r['message_ids'] as List).cast<int>());
          final reply = Completer<bool>();
          replies.add(reply);
          return reply.future;
        },
      );
      addTearDown(vm.dispose);
      vm.mergeHistoryPageForTesting({
        'messages': [row(10), row(20)],
      });
      vm.unreadCount = 2;
      final first = vm.markExposedMessagesRead([10]);
      expect(vm.unreadCount, 1);
      final second = vm.markExposedMessagesRead([20]);
      expect(vm.unreadCount, 0);
      expect(batches, [
        [10],
        [20],
      ]);
      expect(await vm.markExposedMessagesRead([20]), isFalse);
      replies[1].complete(true);
      expect(await second, isTrue);
      replies[0].complete(true);
      expect(await first, isTrue);
    },
  );

  for (final reverse in [false, true]) {
    for (final firstOk in [false, true]) {
      for (final secondOk in [false, true]) {
        test(
          'overlapping receipts rollback correctly: reverse=$reverse first=$firstOk second=$secondOk',
          () async {
            final replies = <Completer<bool>>[];
            final vm = ChatViewModel(
              chatId: 41,
              title: 'chat',
              markReadOnOpen: false,
              receiptQuery: (_, _) {
                final r = Completer<bool>();
                replies.add(r);
                return r.future;
              },
            );
            addTearDown(vm.dispose);
            vm.mergeHistoryPageForTesting({
              'messages': [row(10), row(20)],
            });
            vm.unreadCount = 2;
            final first = vm.markExposedMessagesRead([10]);
            final second = vm.markExposedMessagesRead([20]);
            expect(replies, hasLength(2));
            if (reverse) {
              replies[1].complete(secondOk);
              await second;
              replies[0].complete(firstOk);
              await first;
            } else {
              replies[0].complete(firstOk);
              await first;
              replies[1].complete(secondOk);
              await second;
            }
            expect(
              vm.lastReadInboxId,
              secondOk
                  ? 20
                  : firstOk
                  ? 10
                  : 0,
            );
            expect(
              vm.unreadCount,
              secondOk
                  ? 0
                  : firstOk
                  ? 1
                  : 2,
            );
          },
        );
      }
    }
  }

  test(
    'an exposed outgoing tip clears the earlier unread backlog immediately',
    () async {
      final reply = Completer<bool>();
      final batches = <List<int>>[];
      final vm = ChatViewModel(
        chatId: 41,
        title: 'chat',
        markReadOnOpen: false,
        initialChat: ChatSummary(
          id: 41,
          title: 'chat',
          lastMessage: 'mine',
          lastMessageId: 30,
          date: 1,
          unreadCount: 22,
          order: 1,
          isMuted: false,
        ),
        receiptQuery: (r, _) {
          batches.add((r['message_ids'] as List).cast<int>());
          return reply.future;
        },
      );
      addTearDown(vm.dispose);
      vm.mergeHistoryPageForTesting({
        'messages': [row(10), row(20), row(30, outgoing: true)],
      });
      final reading = vm.markExposedMessagesRead([20, 30]);
      expect(vm.unreadCount, 0);
      expect(vm.lastReadInboxId, 20);
      expect(batches, [
        [20, 30],
      ]);
      reply.complete(true);
      await reading;
    },
  );
  test(
    'a delayed unread aggregate at the exposed known tip is reconciled without reopening',
    () async {
      var calls = 0;
      final vm = ChatViewModel(
        chatId: 41,
        title: 'chat',
        markReadOnOpen: false,
        initialChat: ChatSummary(
          id: 41,
          title: 'chat',
          lastMessage: 'tip',
          lastMessageId: 20,
          date: 1,
          unreadCount: 1,
          order: 1,
          isMuted: false,
        ),
        receiptQuery: (_, _) async {
          calls++;
          return true;
        },
      );
      addTearDown(vm.dispose);
      vm.mergeHistoryPageForTesting({
        'messages': [row(20)],
      });
      await vm.markExposedMessagesRead([20]);
      expect(vm.unreadCount, 0);
      vm.unreadCount =
          1; // late getChat/update still carries the pre-read count
      expect(await vm.markExposedMessagesRead([20]), isTrue);
      expect(vm.unreadCount, 0);
      expect(calls, 2);
    },
  );
  for (final reverse in [false, true]) {
    test(
      'overlapping attention rollback keeps independent targets reverse=$reverse',
      () async {
        final replies = <Completer<bool>>[];
        final vm = ChatViewModel(
          chatId: 41,
          title: 'chat',
          markReadOnOpen: false,
          receiptQuery: (_, _) {
            final reply = Completer<bool>();
            replies.add(reply);
            return reply.future;
          },
        );
        addTearDown(vm.dispose);
        vm.mergeHistoryPageForTesting({
          'messages': [row(10), row(20)],
        });
        vm.unreadMentionCount = 2;
        vm.unreadReactionCount = 2;
        for (final m in vm.messages) {
          m.containsUnreadMention = true;
          m.unreadReactionCount = 3;
        }
        final first = vm.markExposedMessagesRead([
          10,
        ], includeRegularMessages: false);
        final second = vm.markExposedMessagesRead([
          20,
        ], includeRegularMessages: false);
        expect(vm.unreadMentionCount, 0);
        expect(vm.unreadReactionCount, 0);
        if (reverse) {
          replies[1].complete(true);
          await second;
          replies[0].complete(false);
          await first;
        } else {
          replies[0].complete(false);
          await first;
          replies[1].complete(true);
          await second;
        }
        expect(vm.unreadMentionCount, 1);
        expect(vm.unreadReactionCount, 1);
        expect(vm.messages.first.containsUnreadMention, true);
        expect(vm.messages.first.unreadReactionCount, 3);
        expect(vm.messages.last.containsUnreadMention, false);
        expect(vm.messages.last.unreadReactionCount, 0);
      },
    );
    for (final firstOk in [false, true]) {
      for (final secondOk in [false, true]) {
        test(
          'disposed view reconciles shared pending reads reverse=$reverse first=$firstOk second=$secondOk',
          () async {
            final store = ChatStateStore.shared;
            store.seedChat({
              'id': 41,
              'title': 'chat',
              'unread_count': 2,
              'last_read_inbox_message_id': 0,
              'unread_mention_count': 0,
              'unread_reaction_count': 0,
              'positions': <Map<String, dynamic>>[],
            }, accountSlot: 0);
            final replies = <Completer<bool>>[];
            final vm = ChatViewModel(
              chatId: 41,
              title: 'chat',
              markReadOnOpen: false,
              receiptQuery: (_, _) {
                final reply = Completer<bool>();
                replies.add(reply);
                return reply.future;
              },
            )..subscribeSharedReadStateForTesting(0);
            vm.mergeHistoryPageForTesting({
              'messages': [row(10), row(20)],
            });
            vm.unreadCount = 2;
            final first = vm.markExposedMessagesRead([10]);
            final second = vm.markExposedMessagesRead([20]);
            expect(store.state(41, accountSlot: 0)!.unreadCount, 0);
            vm.dispose();
            if (reverse) {
              replies[1].complete(secondOk);
              await second;
              replies[0].complete(firstOk);
              await first;
            } else {
              replies[0].complete(firstOk);
              await first;
              replies[1].complete(secondOk);
              await second;
            }
            expect(
              store.state(41, accountSlot: 0)!.unreadCount,
              secondOk
                  ? 0
                  : firstOk
                  ? 1
                  : 2,
            );
            expect(
              store.state(41, accountSlot: 0)!.lastReadInboxMessageId,
              secondOk
                  ? 20
                  : firstOk
                  ? 10
                  : 0,
            );
          },
        );
      }
    }
  }
}
