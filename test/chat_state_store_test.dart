import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_state_store.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/telegram_entity_store.dart';

Map<String, dynamic> chatSnapshot({
  required int id,
  int unread = 0,
  int readInbox = 0,
  int mentions = 0,
  int reactions = 0,
  bool marked = false,
}) => {
  '@type': 'chat',
  'id': id,
  'title': 'chat $id',
  'type': {'@type': 'chatTypePrivate', 'user_id': id + 100},
  'last_message': {
    '@type': 'message',
    'id': 1000,
    'chat_id': id,
    'date': 1,
    'is_outgoing': false,
    'content': {
      '@type': 'messageText',
      'text': {'text': 'hello'},
    },
  },
  'last_read_inbox_message_id': readInbox,
  'last_read_outbox_message_id': 0,
  'unread_count': unread,
  'unread_mention_count': mentions,
  'unread_reaction_count': reactions,
  'is_marked_as_unread': marked,
  'notification_settings': {'@type': 'chatNotificationSettings', 'mute_for': 0},
  'positions': [
    {
      '@type': 'chatPosition',
      'list': {'@type': 'chatListMain'},
      'order': 1,
      'is_pinned': false,
    },
  ],
};

void main() {
  final store = ChatStateStore.shared;

  test(
    'evicted sync projections distinguish missing from null across updates',
    () {
      store.resetForTesting();
      addTearDown(store.resetForTesting);
      final entities = TelegramEntityStore.shared;
      const slot = 38;
      store.seedChat({
        'id': 2,
        'title': null,
        'unread_count': 4,
      }, accountSlot: slot);
      entities.clearSlot(slot);
      final before = store.state(2, accountSlot: slot)!.raw;
      expect(before.containsKey('title'), isTrue);
      expect(before['title'], isNull);
      expect(before.containsKey('positions'), isFalse);
      expect(before['navo_partial'], isTrue);
      store.applyUpdateForTesting({
        '@type': 'updateChatTitle',
        'chat_id': 2,
        'title': 'Changed',
      }, accountSlot: slot);
      expect(before['title'], isNull);
      expect(store.state(2, accountSlot: slot)!.raw['title'], 'Changed');
      store.clearSlot(slot);
      entities.clearSlot(slot);
      expect(store.revision(2, accountSlot: slot), 0);
    },
  );

  test(
    'refresh preserves only sync fields changed while awaiting TDLib',
    () async {
      final reply = Completer<Map<String, dynamic>>();
      var requests = 0;
      final client = TdClient.forTesting(
        clients: {0: 81},
        query: (request, id) {
          expect(request['@type'], 'getChat');
          expect(id, 81);
          requests++;
          return reply.future;
        },
      );
      final isolated = ChatStateStore.forTesting(client);
      addTearDown(isolated.resetForTesting);
      isolated.seedChat(chatSnapshot(id: 55, unread: 4, readInbox: 10));
      final first = isolated.refreshChat(55);
      final second = isolated.refreshChat(55);
      isolated.applyUpdateForTesting({
        '@type': 'updateChatReadInbox',
        'chat_id': 55,
        'last_read_inbox_message_id': 12,
        'unread_count': 2,
      }, accountSlot: 0);
      reply.complete({
        ...chatSnapshot(id: 55, unread: 4, readInbox: 10),
        'title': 'From refresh',
        'unread_mention_count': 1,
      });
      await Future.wait([first, second]);
      expect(requests, 1);
      final chat = isolated.state(55)!;
      expect(chat.lastReadInboxMessageId, 12);
      expect(chat.unreadCount, 2);
      expect(chat.unreadMentionCount, 1);
      expect(chat.raw['title'], 'From refresh');
    },
  );

  test('a no-op optimistic token retains its field until it is superseded', () {
    store.resetForTesting();
    addTearDown(store.resetForTesting);
    store.seedChat(chatSnapshot(id: 56, unread: 4));
    final owner = store.applyOptimistic(
      56,
      const ChatStatePatch({'unread_count': 4}),
    );
    store.applyUpdateForTesting({
      '@type': 'updateChatTitle',
      'chat_id': 56,
      'title': 'Unrelated',
    }, accountSlot: 0);
    final rebased = store.rebaseOptimisticField(owner, 'unread_count', 3);
    expect(rebased, isNotNull);
    expect(store.state(56)!.unreadCount, 3);
    store.applyUpdateForTesting({
      '@type': 'updateChatReadInbox',
      'chat_id': 56,
      'last_read_inbox_message_id': 14,
      'unread_count': 2,
    }, accountSlot: 0);
    expect(store.rebaseOptimisticField(rebased!, 'unread_count', 5), isNull);
    expect(store.state(56)!.unreadCount, 2);
  });

  test('publishes a stable read-only snapshot and change set', () async {
    store.resetForTesting();
    addTearDown(store.resetForTesting);
    final changes = <ChatStateChange>[];
    final subscription = store.changes.listen(changes.add);
    addTearDown(subscription.cancel);

    final input = chatSnapshot(id: 601);
    store.seedChat(input, accountSlot: 0);
    final original = store.state(601, accountSlot: 0)!.raw;
    input['title'] = 'Caller edit';
    store.applyUpdateForTesting({
      '@type': 'updateChatTitle',
      'chat_id': 601,
      'title': 'New title',
    }, accountSlot: 0);

    expect(original['title'], 'chat 601');
    expect(store.state(601, accountSlot: 0)!.raw['title'], 'New title');
    expect(() => original['title'] = 'Invalid edit', throwsUnsupportedError);
    expect(() => changes.last.fields.add('invalid'), throwsUnsupportedError);
  });

  test(
    'a query-published payload still notifies shared last-message subscribers',
    () async {
      store.resetForTesting();
      store.seedChat(chatSnapshot(id: 702), accountSlot: 0);
      final changes = <ChatStateChange>[];
      final subscription = store.changes.listen(changes.add);
      final response = chatSnapshot(id: 702);
      response['last_message'] = {
        ...response['last_message'] as Map<String, dynamic>,
        'id': 2000,
      };
      TelegramEntityStore.shared.putForSlot(
        0,
        TelegramEntityType.chat,
        702,
        response,
      );
      store.seedChat(response, accountSlot: 0);
      expect(changes.single.fields, contains('last_message'));
      expect(store.state(702, accountSlot: 0)!.raw['last_message']['id'], 2000);
      await subscription.cancel();
      store.clearSlot(0);
      expect(store.state(702, accountSlot: 0), isNull);
    },
  );

  test('signals follow subscribers rather than every observed chat', () {
    store.resetForTesting();
    store.seedChat(chatSnapshot(id: 700), accountSlot: 0);
    final signal = store.signal(700, accountSlot: 0);
    final other = store.signal(700, accountSlot: 0);
    expect(store.debugSnapshot['signals'], 0);
    var calls = 0;
    void listener() => calls++;
    signal.addListener(listener);
    other.addListener(listener);
    expect(store.debugSnapshot['signals'], 1);
    store.applyUpdateForTesting({
      '@type': 'updateChatReadInbox',
      'chat_id': 700,
      'last_read_inbox_message_id': 10,
      'unread_count': 1,
    }, accountSlot: 0);
    expect(calls, 2);
    signal.removeListener(listener);
    other.removeListener(listener);
    expect(store.debugSnapshot['signals'], 0);
    store.applyUpdateForTesting({
      '@type': 'updateChatReadInbox',
      'chat_id': 700,
      'last_read_inbox_message_id': 20,
      'unread_count': 0,
    }, accountSlot: 0);
    signal.addListener(listener);
    expect(signal.value, store.revision(700, accountSlot: 0));
    signal.removeListener(listener);
  });

  test(
    'evicted payloads become partial while live cursors and rollback survive',
    () async {
      store.resetForTesting();
      store.seedChat(
        chatSnapshot(id: 701, unread: 9, readInbox: 10),
        accountSlot: 0,
      );
      TelegramEntityStore.shared.clearSlot(0);
      expect(store.state(701, accountSlot: 0)!.raw['last_message'], isNull);
      expect(store.state(701, accountSlot: 0)!.raw['navo_partial'], isTrue);
      final mutation = store.applyOptimistic(
        701,
        const ChatStatePatch({'unread_count': 0}),
        accountSlot: 0,
      );
      expect(store.state(701, accountSlot: 0)!.unreadCount, 0);
      expect(
        TelegramEntityStore.shared.cachedForSlot(
          0,
          TelegramEntityType.chat,
          701,
        ),
        isNull,
      );
      await store.rollbackOrRefresh(mutation);
      expect(store.state(701, accountSlot: 0)!.unreadCount, 9);
      store.seedChat(
        chatSnapshot(id: 701, unread: 8, readInbox: 20),
        accountSlot: 0,
      );
      expect(store.state(701, accountSlot: 0)!.raw['navo_partial'], isNull);
      expect(store.state(701, accountSlot: 0)!.raw['last_message'], isNotNull);
    },
  );

  test(
    'video chat updates stay scoped and propagate into authoritative cache',
    () {
      store.resetForTesting();
      store.seedChat(chatSnapshot(id: 50), accountSlot: 0);
      store.seedChat(chatSnapshot(id: 50), accountSlot: 1);
      store.applyUpdateForTesting({
        '@type': 'updateChatVideoChat',
        'chat_id': 50,
        'video_chat': {
          '@type': 'videoChat',
          'group_call_id': 88,
          'has_participants': true,
        },
      }, accountSlot: 0);
      final chat = store.state(50, accountSlot: 0)?.raw;
      expect(chat?['video_chat'], containsPair('group_call_id', 88));
      final other = store.state(50, accountSlot: 1)?.raw;
      expect(other?['video_chat'], isNull);
    },
  );

  setUp(store.resetForTesting);
  tearDown(store.resetForTesting);

  test(
    'message reaction updates share the authoritative message count even offscreen',
    () {
      store.seedChat(
        chatSnapshot(id: 7, unread: 9, mentions: 3, reactions: 4),
        accountSlot: 0,
      );
      store.seedChat(chatSnapshot(id: 7, reactions: 8), accountSlot: 1);
      final update = <String, dynamic>{
        '@type': 'updateMessageUnreadReactions',
        'chat_id': 7,
        'message_id': 900,
        'unread_reactions': [],
        'unread_reaction_count': 2,
      };
      store.applyUpdateForTesting(update, accountSlot: 0);
      final revision = store.revision(7, accountSlot: 0);
      store.applyUpdateForTesting(update, accountSlot: 0);
      expect(store.revision(7, accountSlot: 0), revision);
      expect(store.state(7, accountSlot: 0)!.unreadReactionCount, 2);
      expect(store.state(7, accountSlot: 0)!.unreadMentionCount, 3);
      expect(store.state(7, accountSlot: 0)!.unreadCount, 9);
      expect(store.state(7, accountSlot: 1)!.unreadReactionCount, 8);
    },
  );

  test('mention and reply read updates converge without a loaded message', () {
    store.seedChat(
      chatSnapshot(id: 8, mentions: 4, reactions: 3),
      accountSlot: 0,
    );
    store.applyUpdateForTesting({
      '@type': 'updateMessageMentionRead',
      'chat_id': 8,
      'message_id': 800,
      'unread_mention_count': 1,
    }, accountSlot: 0);
    expect(store.state(8, accountSlot: 0)!.unreadMentionCount, 1);
    expect(store.state(8, accountSlot: 0)!.unreadReactionCount, 3);
  });

  test(
    'live draft clear is delivered even when aggregate was already empty',
    () {
      store.seedChat({
        ...chatSnapshot(id: 77),
        'draft_message': null,
      }, accountSlot: 0);
      final events = <ChatStateChange>[];
      final sub = store.changes.listen(events.add);
      store.applyUpdateForTesting({
        '@type': 'updateChatDraftMessage',
        'chat_id': 77,
        'draft_message': null,
      }, accountSlot: 0);
      expect(events, hasLength(1));
      expect(events.single.remoteDraftUpdate, isTrue);
      expect(events.single.fields, contains('draft_message'));
      sub.cancel();
    },
  );

  test('keeps account snapshots isolated', () {
    store.seedChat(chatSnapshot(id: 1, unread: 3), accountSlot: 0);
    store.seedChat(chatSnapshot(id: 1, unread: 8), accountSlot: 1);

    expect(store.state(1, accountSlot: 0)?.unreadCount, 3);
    expect(store.state(1, accountSlot: 1)?.unreadCount, 8);
  });

  test('a complete snapshot replaces a stale empty latest-message marker', () {
    store.seedChat({
      ...chatSnapshot(id: 63),
      'last_message': null,
    }, accountSlot: 0);
    store.seedChat(chatSnapshot(id: 63), accountSlot: 0);

    expect(
      (store.state(63, accountSlot: 0)?.raw['last_message']
          as Map<String, dynamic>?)?['id'],
      1000,
    );
  });

  test('rejects a read cursor regression and its unread aggregate', () {
    store.seedChat(
      chatSnapshot(id: 2, unread: 4, readInbox: 10),
      accountSlot: 0,
    );
    store.applyUpdateForTesting({
      '@type': 'updateChatReadInbox',
      'chat_id': 2,
      'last_read_inbox_message_id': 20,
      'unread_count': 0,
    }, accountSlot: 0);
    store.applyUpdateForTesting({
      '@type': 'updateChatReadInbox',
      'chat_id': 2,
      'last_read_inbox_message_id': 15,
      'unread_count': 2,
    }, accountSlot: 0);

    final state = store.state(2, accountSlot: 0)!;
    expect(state.lastReadInboxMessageId, 20);
    expect(state.unreadCount, 0);
  });

  test('one optimistic patch updates every unread field atomically', () {
    store.seedChat(
      chatSnapshot(id: 3, unread: 5, mentions: 2, reactions: 4, marked: true),
      accountSlot: 0,
    );
    final revisions = <int>[];
    final sub = store.changes.listen((change) {
      if (change.key.chatId == 3) revisions.add(change.revision);
    });

    store.applyOptimistic(
      3,
      const ChatStatePatch({
        'last_read_inbox_message_id': 1000,
        'unread_count': 0,
        'unread_mention_count': 0,
        'unread_reaction_count': 0,
        'is_marked_as_unread': false,
      }),
      accountSlot: 0,
    );

    final state = store.state(3, accountSlot: 0)!;
    expect(state.unreadCount, 0);
    expect(state.unreadMentionCount, 0);
    expect(state.unreadReactionCount, 0);
    expect(state.isMarkedUnread, isFalse);
    expect(revisions, hasLength(1));
    sub.cancel();
  });

  test('pin and archive positions update in one shared transaction', () {
    store.seedChat(chatSnapshot(id: 31), accountSlot: 0);
    final revisions = <int>[];
    final sub = store.changes.listen((change) {
      if (change.key.chatId == 31) revisions.add(change.revision);
    });

    store.applyOptimisticPositions(31, const [
      {
        '@type': 'chatPosition',
        'list': {'@type': 'chatListMain'},
        'order': 0,
        'is_pinned': false,
      },
      {
        '@type': 'chatPosition',
        'list': {'@type': 'chatListArchive'},
        'order': 99,
        'is_pinned': true,
      },
    ], accountSlot: 0);

    final positions = store.state(31, accountSlot: 0)!.raw['positions'] as List;
    expect(
      positions.singleWhere(
        (position) => position['list']['@type'] == 'chatListArchive',
      )['is_pinned'],
      isTrue,
    );
    expect(revisions, hasLength(1));
    sub.cancel();
  });

  test('does not persist an incomplete optimistic-only chat snapshot', () {
    final slot = TdClient.shared.activeSlot;
    TelegramEntityStore.shared.clearSlot(slot);

    store.applyOptimistic(
      30,
      const ChatStatePatch({'unread_count': 0}),
      accountSlot: slot,
    );

    expect(
      TelegramEntityStore.shared.cached(TelegramEntityType.chat, 30),
      isNull,
    );
  });

  test('rollback preserves a newer update to another field', () async {
    store.seedChat(chatSnapshot(id: 4, unread: 5), accountSlot: 0);
    final mutation = store.applyOptimistic(
      4,
      const ChatStatePatch({'unread_count': 0}),
      accountSlot: 0,
    );
    store.applyUpdateForTesting({
      '@type': 'updateChatUnreadMentionCount',
      'chat_id': 4,
      'unread_mention_count': 1,
    }, accountSlot: 0);

    await store.rollbackOrRefresh(mutation);
    final state = store.state(4, accountSlot: 0)!;
    expect(state.unreadCount, 5);
    expect(state.unreadMentionCount, 1);
  });

  test('uses the real marked-as-unread TDLib update name', () {
    store.seedChat(chatSnapshot(id: 5), accountSlot: 0);
    store.applyUpdateForTesting({
      '@type': 'updateChatIsMarkedAsUnread',
      'chat_id': 5,
      'is_marked_as_unread': true,
    }, accountSlot: 0);
    expect(store.state(5, accountSlot: 0)?.isMarkedUnread, isTrue);
  });

  test('replays an update that arrived before the chat snapshot', () {
    store.applyUpdateForTesting({
      '@type': 'updateChatReadInbox',
      'chat_id': 6,
      'last_read_inbox_message_id': 1000,
      'unread_count': 0,
    }, accountSlot: 0);
    store.seedChat(
      chatSnapshot(id: 6, unread: 8, readInbox: 10),
      accountSlot: 0,
    );

    final state = store.state(6, accountSlot: 0)!;
    expect(state.lastReadInboxMessageId, 1000);
    expect(state.unreadCount, 0);
  });

  test(
    'account clear drops queued updates and invalidates old mutations',
    () async {
      store.applyUpdateForTesting({
        '@type': 'updateChatReadInbox',
        'chat_id': 7,
        'last_read_inbox_message_id': 1000,
        'unread_count': 0,
      }, accountSlot: 4);
      final mutation = store.applyOptimistic(
        8,
        const ChatStatePatch({'unread_count': 0}),
        accountSlot: 4,
      );

      store.clearSlot(4);
      store.seedChat(
        chatSnapshot(id: 7, unread: 6, readInbox: 10),
        accountSlot: 4,
      );
      await store.rollbackOrRefresh(mutation);

      expect(store.state(7, accountSlot: 4)?.lastReadInboxMessageId, 10);
      expect(store.state(7, accountSlot: 4)?.unreadCount, 6);
      expect(store.state(8, accountSlot: 4), isNull);
    },
  );
}
