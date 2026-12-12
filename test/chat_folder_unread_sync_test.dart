import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_state_store.dart';
import 'package:navo/chats/chat_list_view_model.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';

Map<String, dynamic> count(int? folderId, int count) => {
  '@type': 'updateUnreadChatCount',
  '@client_id': 10,
  'chat_list': folderId == null
      ? {'@type': 'chatListMain'}
      : {'@type': 'chatListFolder', 'chat_folder_id': folderId},
  'unread_count': 100,
  'unread_unmuted_count': count,
};
const folders = {
  '@type': 'updateChatFolders',
  'chat_folders': [
    {'id': 1, 'name': 'Private'},
    {'id': 2, 'name': 'Groups'},
  ],
};
ChatSummary summary() => ChatSummary(
  id: 1,
  title: 'chat',
  lastMessage: '',
  lastMessageId: 100,
  date: 1,
  unreadCount: 3,
  order: 1,
  isMuted: false,
);

void main() {
  setUp(ChatStateStore.shared.resetForTesting);
  tearDown(ChatStateStore.shared.resetForTesting);

  testWidgets(
    'folder counts restore before loading pages and update on next frame',
    (tester) async {
      final client = TdClient.forTesting(
        clients: {0: 10},
        query: (_, _) async => {},
      );
      client.applyUpdateForTesting(count(null, 4));
      client.applyUpdateForTesting(count(1, 3));
      client.applyUpdateForTesting(count(2, 1));
      final model = ChatListViewModel(client: client)
        ..seedSummaryForTesting(summary());
      model.applyFoldersForTesting(folders);
      await tester.pump(const Duration(milliseconds: 16));
      expect(model.filters.map((f) => f.unreadChatCount), [4, 3, 1]);
      client.applyUpdateForTesting(count(1, 0));
      await tester.pump(const Duration(milliseconds: 16));
      expect(model.filters.map((f) => f.unreadChatCount), [4, 0, 1]);
      model.dispose();
      final reopened = ChatListViewModel(client: client)
        ..seedSummaryForTesting(summary());
      reopened.applyFoldersForTesting(folders);
      await tester.pump(const Duration(milliseconds: 16));
      expect(reopened.filters.map((f) => f.unreadChatCount), [4, 0, 1]);
      reopened.dispose();
    },
  );

  for (final aggregateFirst in [true, false]) {
    testWidgets(
      'chat read updates never double-adjust aggregates (aggregate first: $aggregateFirst)',
      (tester) async {
        final client = TdClient.forTesting(
          clients: {0: 10},
          query: (_, _) async => {},
        );
        client.applyUpdateForTesting(count(null, 4));
        final model = ChatListViewModel(client: client)
          ..seedSummaryForTesting(summary());
        model.applyFoldersForTesting(folders);
        ChatStateStore.shared.seedChat({
          'id': 1,
          'title': 'chat',
          'type': {'@type': 'chatTypePrivate', 'user_id': 2},
          'unread_count': 3,
          'is_marked_as_unread': false,
        }, accountSlot: 0);
        await tester.pump(const Duration(milliseconds: 16));
        void authoritative() => client.applyUpdateForTesting(count(null, 3));
        void read() => ChatStateStore.shared.applyUpdateForTesting({
          '@type': 'updateChatReadInbox',
          'chat_id': 1,
          'unread_count': 0,
          'last_read_inbox_message_id': 100,
        }, accountSlot: 0);
        if (aggregateFirst) {
          authoritative();
          read();
        } else {
          read();
          authoritative();
        }
        await tester.pump(const Duration(milliseconds: 16));
        expect(model.filters.first.unreadChatCount, 3);
        expect(client.unreadCountsForActiveSlot().chatCount, 3);
        model.dispose();
      },
    );
  }

  test(
    'folder definitions changing during snapshot wait for explicit refresh',
    () async {
      final results = <Completer<Map<String, dynamic>>>[];
      final client = TdClient.forTesting(
        clients: {0: 10},
        query: (_, _) {
          final result = Completer<Map<String, dynamic>>();
          results.add(result);
          return result.future;
        },
      );
      final pending = client.refreshUnreadCounts();
      await Future<void>.delayed(Duration.zero);
      client.applyUpdateForTesting({...folders, '@client_id': 10});
      results.first.complete({
        'updates': [count(99, 8)],
      });
      await pending;
      await Future<void>.delayed(Duration.zero);
      expect(results, hasLength(1));
      final explicit = client.refreshUnreadCounts();
      await Future<void>.delayed(Duration.zero);
      expect(results, hasLength(2));
      results.last.complete({
        'updates': [count(1, 2), count(2, 1)],
      });
      await explicit;
      expect(
        client.unreadCountsForList({
          '@type': 'chatListFolder',
          'chat_folder_id': 99,
        }).chatCount,
        0,
      );
      expect(
        client.unreadCountsForList({
          '@type': 'chatListFolder',
          'chat_folder_id': 1,
        }).chatCount,
        2,
      );
    },
  );
  test(
    'chat list connection readiness never re-queries the main list',
    () async {
      var calls = 0;
      final client = TdClient.forTesting(
        clients: {0: 10},
        query: (_, _) async {
          calls++;
          return {};
        },
      );
      final model = ChatListViewModel(client: client);
      model.applyUpdateForTesting({
        '@type': 'updateConnectionState',
        'state': {'@type': 'connectionStateReady'},
      });
      await Future<void>.delayed(Duration.zero);
      expect(calls, 0);
      model.dispose();
    },
  );
}
