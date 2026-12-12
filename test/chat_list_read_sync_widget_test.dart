import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_state_store.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chats/chat_list_view_model.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  testWidgets(
    'aggregate chat state updates preserve an already projected preview',
    (tester) async {
      ChatStateStore.shared.resetForTesting();
      const slot = 0;
      ChatStateStore.shared.seedChat({
        '@type': 'chat',
        'id': 42,
        'title': 'chat',
        'type': {'@type': 'chatTypePrivate', 'user_id': 2},
        'last_message': {
          '@type': 'message',
          'id': 100,
          'chat_id': 42,
          'date': 1,
          'is_outgoing': false,
          'content': {
            '@type': 'messageText',
            'text': {'text': 'authoritative preview'},
          },
        },
        'last_read_inbox_message_id': 0,
        'last_read_outbox_message_id': 0,
        'unread_count': 3,
        'unread_mention_count': 0,
        'unread_reaction_count': 0,
        'is_marked_as_unread': false,
        'notification_settings': {
          '@type': 'chatNotificationSettings',
          'mute_for': 0,
        },
        'positions': const [],
      }, accountSlot: slot);
      final summary = ChatSummary(
        id: 42,
        title: 'chat',
        lastMessage: 'already rendered preview',
        lastMessageId: 99,
        date: 1,
        unreadCount: 3,
        order: 1,
        isMuted: false,
      );
      final list = ChatListViewModel()..seedSummaryForTesting(summary);

      ChatStateStore.shared.applyUpdateForTesting({
        '@type': 'updateChatUnreadMentionCount',
        'chat_id': 42,
        'unread_mention_count': 1,
      }, accountSlot: slot);
      await tester.pump();

      expect(summary.lastMessage, 'already rendered preview');
      expect(summary.lastMessageId, 99);
      expect(summary.unreadMentionCount, 1);

      ChatStateStore.shared.applyUpdateForTesting({
        '@type': 'updateNewMessage',
        'message': {
          '@type': 'message',
          'id': 101,
          'chat_id': 42,
          'date': 2,
          'is_outgoing': false,
          'content': {
            '@type': 'messageText',
            'text': {'text': 'new shared preview'},
          },
        },
      }, accountSlot: slot);
      await tester.pump();

      expect(summary.lastMessage, 'new shared preview');
      expect(summary.lastMessageId, 101);
      list.dispose();
      ChatStateStore.shared.resetForTesting();
    },
  );

  for (final unread in [1, 5, 6, 22]) {
    testWidgets('open chat clears list badge while stationary ($unread)', (
      tester,
    ) async {
      ChatStateStore.shared.resetForTesting();
      final summary = ChatSummary(
        id: 1,
        title: 'chat',
        lastMessage: 'tip',
        lastMessageId: 90000,
        date: 1,
        unreadCount: unread,
        order: 1,
        isMuted: false,
      );
      final list = ChatListViewModel()..seedSummaryForTesting(summary);
      ChatStateStore.shared.seedChat({
        '@type': 'chat',
        'id': 1,
        'title': 'chat',
        'type': {'@type': 'chatTypePrivate', 'user_id': 2},
        'last_message': {
          '@type': 'message',
          'id': 90000,
          'chat_id': 1,
          'date': 1,
          'is_outgoing': false,
          'content': {'@type': 'messageChatJoinByLink'},
        },
        'last_read_inbox_message_id': 0,
        'last_read_outbox_message_id': 0,
        'unread_count': unread,
        'unread_mention_count': 0,
        'unread_reaction_count': 0,
        'is_marked_as_unread': false,
        'notification_settings': {
          '@type': 'chatNotificationSettings',
          'mute_for': 0,
        },
        'positions': [
          {
            '@type': 'chatPosition',
            'list': {'@type': 'chatListMain'},
            'order': 1,
            'is_pinned': false,
          },
        ],
      });
      final chat = ChatViewModel(
        chatId: 1,
        title: 'chat',
        markReadOnOpen: false,
        initialChat: summary,
        receiptSink: (_, _) {},
      );
      chat.mergeHistoryPageForTesting({
        'messages': [
          {
            '@type': 'message',
            'id': 90000,
            'chat_id': 1,
            'date': 1,
            'is_outgoing': false,
            'content': {'@type': 'messageChatJoinByLink'},
          },
        ],
      });
      await tester.pumpWidget(
        MaterialApp(
          home: ListenableBuilder(
            listenable: list,
            builder: (_, _) => Text('unread:${summary.unreadCount}'),
          ),
        ),
      );
      expect(find.text('unread:$unread'), findsOneWidget);
      chat.markExposedMessagesRead([90000]);
      await tester.pump();
      expect(find.text('unread:0'), findsOneWidget);
      chat.markExposedMessagesRead([90000]);
      expect(ChatStateStore.shared.state(1)?.unreadCount, 0);
      await tester.pumpWidget(const SizedBox.shrink());
      chat.dispose();
      list.dispose();
      ChatStateStore.shared.resetForTesting();
    });
  }
}
