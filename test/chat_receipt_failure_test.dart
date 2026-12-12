import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/chat_state_store.dart';

Map<String, dynamic> row(int id) => {
  'id': id,
  'chat_id': 1,
  'date': 1,
  'is_outgoing': false,
  'content': {
    '@type': 'messageText',
    'text': {'text': 'row', 'entities': []},
  },
};
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'optimistic read rolls back on failure; next exposure may retry once',
    () async {
      var calls = 0;
      final reply = Completer<bool>();
      final vm = ChatViewModel(
        chatId: 1,
        title: 'chat',
        markReadOnOpen: false,
        receiptQuery: (r, _) {
          calls++;
          expect(r['message_ids'], [10]);
          return calls == 1 ? reply.future : Future.value(true);
        },
      );
      addTearDown(vm.dispose);
      vm.mergeHistoryPageForTesting({
        'messages': [row(10)],
      });
      vm.unreadCount = 1;
      vm.unreadMentionCount = 1;
      vm.unreadReactionCount = 1;
      vm.messages.single.containsUnreadMention = true;
      vm.messages.single.unreadReactionCount = 3;
      final result = vm.markExposedMessagesRead([10]);
      expect(vm.activeUnreadCount, 0);
      expect(vm.messages.single.containsUnreadMention, false);
      expect(await vm.markExposedMessagesRead([10]), false);
      reply.complete(false);
      expect(await result, false);
      expect(vm.activeUnreadCount, 1);
      expect(vm.activeLastReadInboxId, 0);
      expect(vm.unreadMentionCount, 1);
      expect(vm.unreadReactionCount, 1);
      expect(vm.messages.single.containsUnreadMention, true);
      expect(vm.messages.single.unreadReactionCount, 3);
      expect(await vm.markExposedMessagesRead([10]), false);
      expect(calls, 1);
      vm.retryVisibleReceipts();
      expect(await vm.markExposedMessagesRead([10]), true);
      expect(calls, 2);
    },
  );
  test(
    'new authoritative mention read wins over failed older receipt',
    () async {
      final reply = Completer<bool>();
      final vm = ChatViewModel(
        chatId: 1,
        title: 'chat',
        markReadOnOpen: false,
        receiptQuery: (_, _) => reply.future,
      );
      addTearDown(vm.dispose);
      vm.mergeHistoryPageForTesting({
        'messages': [row(10)],
      });
      vm.unreadMentionCount = 1;
      vm.messages.single.containsUnreadMention = true;
      final result = vm.markExposedMessagesRead([
        10,
      ], includeRegularMessages: false);
      vm.applyConversationUpdateForTesting({
        '@type': 'updateMessageMentionRead',
        'chat_id': 1,
        'message_id': 10,
        'unread_mention_count': 0,
      });
      reply.complete(false);
      await result;
      expect(vm.unreadMentionCount, 0);
      expect(vm.messages.single.containsUnreadMention, false);
    },
  );
  test(
    'channel direct-message topics project read/reaction updates in their own scope',
    () async {
      final pending = Completer<bool>();
      final vm = ChatViewModel(
        chatId: 1,
        title: 'DM',
        markReadOnOpen: false,
        messageThreadId: 9,
        directMessagesTopic: true,
        receiptQuery: (_, _) => pending.future,
      );
      addTearDown(vm.dispose);
      vm.mergeHistoryPageForTesting({
        'messages': [row(10)],
      });
      Map<String, dynamic> update(int reactions) => {
        '@type': 'updateDirectMessagesChatTopic',
        'topic': {
          'chat_id': 1,
          'id': 9,
          'sender_id': {'user_id': 2},
          'unread_count': 0,
          'unread_reaction_count': reactions,
          'last_read_inbox_message_id': 10,
          'last_read_outbox_message_id': 7,
        },
      };
      vm.applyConversationUpdateForTesting(update(3));
      expect(vm.activeLastReadInboxId, 10);
      expect(vm.lastReadOutboxId, 7);
      expect(vm.unreadReactionCount, 3);
      vm.messages.single.unreadReactionCount = 2;
      final result = vm.markExposedMessagesRead([
        10,
      ], includeRegularMessages: false);
      vm.applyConversationUpdateForTesting(update(0));
      pending.complete(false);
      await result;
      expect(vm.unreadReactionCount, 0);
    },
  );
  test(
    'a newer read cursor in shared state is never rolled back after failure',
    () async {
      final store = ChatStateStore.shared;
      store.resetForTesting();
      addTearDown(store.resetForTesting);
      store.seedChat({
        'id': 1,
        'title': 'chat',
        'unread_count': 2,
        'last_read_inbox_message_id': 0,
        'unread_mention_count': 0,
        'unread_reaction_count': 0,
        'positions': <Map<String, dynamic>>[],
      }, accountSlot: 0);
      final pending = Completer<bool>();
      final vm = ChatViewModel(
        chatId: 1,
        title: 'chat',
        markReadOnOpen: false,
        receiptQuery: (_, _) => pending.future,
      )..subscribeSharedReadStateForTesting(0);
      addTearDown(vm.dispose);
      vm.mergeHistoryPageForTesting({
        'messages': [row(10)],
      });
      vm.unreadCount = 2;
      final reading = vm.markExposedMessagesRead([10]);
      store.applyUpdateForTesting({
        '@type': 'updateChatReadInbox',
        'chat_id': 1,
        'last_read_inbox_message_id': 20,
        'unread_count': 0,
      }, accountSlot: 0);
      pending.complete(false);
      await reading;
      expect(vm.activeLastReadInboxId, 20);
      expect(vm.activeUnreadCount, 0);
      expect(store.state(1, accountSlot: 0)?.lastReadInboxMessageId, 20);
    },
  );

  test(
    'unrelated attention update preserves new aggregate and restores failed target flag',
    () async {
      final pending = Completer<bool>();
      final vm = ChatViewModel(
        chatId: 1,
        title: 'chat',
        markReadOnOpen: false,
        receiptQuery: (_, _) => pending.future,
      );
      addTearDown(vm.dispose);
      vm.mergeHistoryPageForTesting({
        'messages': [row(10)],
      });
      vm.unreadMentionCount = 2;
      vm.messages.single.containsUnreadMention = true;
      final reading = vm.markExposedMessagesRead([
        10,
      ], includeRegularMessages: false);
      vm.applyConversationUpdateForTesting({
        '@type': 'updateMessageMentionRead',
        'chat_id': 1,
        'message_id': 999,
        'unread_mention_count': 3,
      });
      pending.complete(false);
      await reading;
      expect(vm.unreadMentionCount, 3);
      expect(vm.messages.single.containsUnreadMention, true);
    },
  );

  test('dispose before failed receipt cannot mutate new view', () async {
    final reply = Completer<bool>();
    final vm = ChatViewModel(
      chatId: 1,
      title: 'chat',
      markReadOnOpen: false,
      receiptQuery: (_, _) => reply.future,
    );
    vm.mergeHistoryPageForTesting({
      'messages': [row(10)],
    });
    vm.unreadCount = 1;
    final result = vm.markExposedMessagesRead([10]);
    vm.dispose();
    reply.complete(false);
    expect(await result, false);
  });
}
