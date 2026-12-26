import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/settings/keyword_blocker.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> message(int id) => {
  '@type': 'message',
  'id': id,
  'chat_id': 1,
  'date': id,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': 2},
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'row', 'entities': []},
  },
};

Map<String, dynamic> serviceMessage(int id) => {
  '@type': 'message',
  'id': id,
  'chat_id': 1,
  'date': id,
  'is_outgoing': false,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': 2},
  'content': {
    '@type': 'messageChatAddMembers',
    'member_user_ids': [2],
  },
};

void main() {
  test(
    'reading several reactions on one message decrements one aggregate message',
    () {
      final vm = ChatViewModel(
        chatId: 1,
        title: 'chat',
        markReadOnOpen: false,
        receiptSink: (_, _) {},
      );
      addTearDown(vm.dispose);
      vm.mergeHistoryPageForTesting({
        'messages': [message(10), message(20)],
      });
      vm.messages.first.unreadReactionCount = 3;
      vm.unreadReactionCount = 2;
      vm.completeUnreadReactionJump(10);
      expect(vm.unreadReactionCount, 1);
      expect(vm.messages.first.unreadReactionCount, 0);
      vm.completeUnreadReactionJump(10);
      expect(vm.unreadReactionCount, 1);
    },
  );

  test('navigation seed is not proof of the chat unread boundary', () {
    final vm = ChatViewModel(
      chatId: 1,
      title: 'chat',
      markReadOnOpen: false,
      seedMessage: ChatMessage(
        id: 10,
        isOutgoing: false,
        text: 'target',
        date: 1,
      ),
      receiptSink: (_, _) {},
    );
    vm.unreadCount = 22;
    vm.mergeHistoryPageForTesting({
      'messages': [message(10)],
    });
    vm.markExposedMessagesRead([10]);
    expect(vm.activeUnreadCount, 21);
    vm.dispose();
  });
  for (final unread in [1, 5, 6, 22]) {
    test('reading known tip clears $unread without counting sparse IDs', () {
      final vm = ChatViewModel(
        chatId: 1,
        title: 'chat',
        markReadOnOpen: false,
        receiptSink: (_, _) {},
        initialChat: ChatSummary(
          id: 1,
          title: 'chat',
          lastMessage: 'tip',
          lastMessageId: 90000,
          date: 1,
          unreadCount: unread,
          order: 1,
          isMuted: false,
        ),
      );
      vm.mergeHistoryPageForTesting({
        'messages': [message(10), message(90000)],
      });
      vm.unreadDividerAfterMessageId = 10;
      vm.unreadDividerCount = unread;
      vm.markExposedMessagesRead([90000]);
      expect(vm.activeUnreadCount, 0);
      expect(vm.activeLastReadInboxId, 90000);
      expect(vm.unreadDividerAfterMessageId, isNull);
      expect(vm.unreadDividerCount, 0);
      vm.markExposedMessagesRead([90000]);
      expect(vm.activeUnreadCount, 0);
      vm.dispose();
    });
  }
  test(
    'late history cannot resurrect a deleted message or overwrite a live edit',
    () async {
      final response = Completer<Map<String, dynamic>>();
      final vm = ChatViewModel(
        chatId: 1,
        title: 'chat',
        markReadOnOpen: false,
        conversationQuery: (_, _, _) => response.future,
      );
      final request = vm.loadLatestHistory();
      vm.applyConversationUpdateForTesting({
        '@type': 'updateMessageContent',
        'chat_id': 1,
        'message_id': 20,
        'new_content': {
          '@type': 'messageText',
          'text': {'@type': 'formattedText', 'text': 'edited', 'entities': []},
        },
      });
      vm.applyConversationUpdateForTesting({
        '@type': 'updateDeleteMessages',
        'chat_id': 1,
        'message_ids': [10],
        'is_permanent': true,
      });
      response.complete({
        'messages': [message(10), message(20)],
      });
      expect(await request, isTrue);
      expect(vm.messages.map((m) => m.id), [20]);
      expect(vm.messages.single.text, 'edited');
      vm.dispose();
    },
  );

  test('a partial history album retains the verified jump target', () async {
    final vm = ChatViewModel(
      chatId: 1,
      title: 'chat',
      markReadOnOpen: false,
      conversationQuery: (request, _, _) async {
        if (request['@type'] != 'getChatHistory') {
          return {...message(50), 'media_album_id': 700};
        }
        return {
          'messages': [
            message(48),
            {...message(49), 'media_album_id': 700},
            message(51),
          ],
        };
      },
    );
    addTearDown(vm.dispose);
    expect(await vm.loadAroundMessage(50), isTrue);
    expect(vm.messages.map((m) => m.id), [48, 49, 50, 51]);
    await vm.waitForTargetContextForTesting();
  });

  test(
    'filtered jump targets do not trigger a perpetual network retry',
    () async {
      SharedPreferences.setMockInitialValues({
        'spamBlockKeywordsEnabled': true,
        'spamBlockKeywords': ['row'],
      });
      KeywordBlocker.shared.initialize(await SharedPreferences.getInstance());
      addTearDown(() async {
        SharedPreferences.setMockInitialValues({});
        KeywordBlocker.shared.initialize(await SharedPreferences.getInstance());
      });
      final vm = ChatViewModel(
        chatId: 1,
        title: 'chat',
        markReadOnOpen: false,
        conversationQuery: (request, _, _) async {
          if (request['@type'] != 'getChatHistory') return message(50);
          return {
            'messages': [message(49), message(50), message(51)],
          };
        },
      );
      addTearDown(vm.dispose);
      expect(await vm.loadAroundMessage(50), isFalse);
      expect(vm.isTargetUnavailable(50), isTrue);
      expect(vm.initialHistoryError, isFalse);
      expect(vm.messages, isEmpty);
    },
  );

  test('latest failure does not destroy readable history', () async {
    final vm = ChatViewModel(
      chatId: 1,
      title: 'chat',
      markReadOnOpen: false,
      conversationQuery: (_, _, _) async => throw StateError('disconnected'),
    );
    vm.mergeHistoryPageForTesting({
      'messages': [message(10), message(20)],
    });
    expect(await vm.loadLatestHistory(), isFalse);
    expect(vm.messages.map((m) => m.id), [10, 20]);
    vm.dispose();
  });

  test(
    'single notification target retries both directions until context arrives',
    () async {
      var olderCalls = 0;
      var newerCalls = 0;
      final vm = ChatViewModel(
        chatId: 1,
        title: 'chat',
        markReadOnOpen: false,
        initialMessageId: 50,
        conversationQuery: (request, _, _) async {
          if (request['@type'] == 'getMessageLocally' ||
              request['@type'] == 'getMessage') {
            return message(50);
          }
          final offset = request['offset'];
          if (offset == -30) {
            return {
              'messages': [message(50)],
            };
          }
          if (offset == 0) {
            olderCalls++;
            return {
              'messages': olderCalls == 1
                  ? [message(50)]
                  : [message(49), message(50)],
            };
          }
          if (offset == -99) {
            newerCalls++;
            return {
              'messages': newerCalls == 1
                  ? [message(50)]
                  : [message(50), message(51)],
            };
          }
          return <String, dynamic>{'messages': const []};
        },
      );
      addTearDown(vm.dispose);

      expect(await vm.loadAroundMessage(50), isTrue);
      expect(vm.messages.map((item) => item.id), [50]);
      await vm.waitForTargetContextForTesting();

      expect(vm.messages.map((item) => item.id), [49, 50, 51]);
      expect(olderCalls, 2);
      expect(newerCalls, 2);
    },
  );

  test(
    'real single-message target settles after bounded context probes',
    () async {
      var olderCalls = 0;
      var newerCalls = 0;
      final vm = ChatViewModel(
        chatId: 1,
        title: 'chat',
        markReadOnOpen: false,
        initialMessageId: 50,
        conversationQuery: (request, _, _) async {
          if (request['@type'] == 'getMessageLocally' ||
              request['@type'] == 'getMessage') {
            return message(50);
          }
          final offset = request['offset'];
          if (offset == 0) olderCalls++;
          if (offset == -99) newerCalls++;
          return {
            'messages': [message(50)],
          };
        },
      );
      addTearDown(vm.dispose);

      expect(await vm.loadAroundMessage(50), isTrue);
      await vm.waitForTargetContextForTesting();

      expect(vm.messages.map((item) => item.id), [50]);
      expect(olderCalls, 3);
      expect(newerCalls, 3);
      expect(vm.canLoadOlder, isFalse);
      expect(vm.hasNewerHistory, isFalse);
    },
  );

  test(
    'notification target context retries transient direction failures',
    () async {
      var olderCalls = 0;
      var newerCalls = 0;
      final vm = ChatViewModel(
        chatId: 1,
        title: 'chat',
        markReadOnOpen: false,
        initialMessageId: 50,
        conversationQuery: (request, _, _) async {
          if (request['@type'] == 'getMessageLocally' ||
              request['@type'] == 'getMessage') {
            return message(50);
          }
          final offset = request['offset'];
          if (offset == -30) {
            return {
              'messages': [message(50)],
            };
          }
          if (offset == 0 && ++olderCalls == 1) {
            throw StateError('temporary older failure');
          }
          if (offset == -99 && ++newerCalls == 1) {
            throw StateError('temporary newer failure');
          }
          return {
            'messages': offset == 0
                ? [message(49), message(50)]
                : [message(50), message(51)],
          };
        },
      );
      addTearDown(vm.dispose);

      expect(await vm.loadAroundMessage(50), isTrue);
      await vm.waitForTargetContextForTesting();

      expect(vm.messages.map((item) => item.id), [49, 50, 51]);
      expect(olderCalls, 2);
      expect(newerCalls, 2);
    },
  );

  for (final scope in [
    'private',
    'basicGroup',
    'supergroup',
    'channel',
    'forum',
    'comments',
    'directTopic',
  ]) {
    test(
      '$scope: every jump fills context without an initial route target',
      () async {
        final requests = <Map<String, dynamic>>[];
        final threaded = ['forum', 'comments', 'directTopic'].contains(scope);
        final vm = ChatViewModel(
          chatId: 1,
          title: scope,
          markReadOnOpen: false,
          messageThreadId: threaded ? 42 : null,
          directMessagesTopic: scope == 'directTopic',
          conversationQuery: (request, _, _) async {
            requests.add(request);
            final id =
                (request['from_message_id'] ?? request['message_id']) as int;
            if (request['@type'] == 'getMessageLocally' ||
                request['@type'] == 'getMessage') {
              return message(id);
            }
            return {
              'messages': [
                if (request['offset'] == 0) message(id - 1),
                message(id),
                if (request['offset'] == -99) message(id + 1),
              ],
            };
          },
        );
        addTearDown(vm.dispose);
        vm.isForum = scope == 'forum';
        vm.peerBasicGroupId = scope == 'basicGroup' ? 2 : null;
        vm.peerSupergroupId = ['supergroup', 'channel', 'forum'].contains(scope)
            ? 2
            : null;
        for (final target in [50 << 20, 80 << 20]) {
          expect(await vm.loadAroundMessage(target), isTrue);
          await vm.waitForTargetContextForTesting();
          expect(vm.messages.map((m) => m.id), [
            target - 1,
            target,
            target + 1,
          ]);
        }
        final history = requests.where((r) => r.containsKey('offset'));
        final expectedApi = switch (scope) {
          'forum' => 'getForumTopicHistory',
          'comments' => 'getMessageThreadHistory',
          'directTopic' => 'getDirectMessagesChatTopicHistory',
          _ => 'getChatHistory',
        };
        expect(history, hasLength(6));
        expect(history.every((r) => r['@type'] == expectedApi), isTrue);
        if (threaded) {
          final key = scope == 'forum'
              ? 'forum_topic_id'
              : scope == 'directTopic'
              ? 'topic_id'
              : 'message_id';
          expect(history.every((r) => r[key] == 42), isTrue);
        }
      },
    );
  }

  test('old context cannot enter a newer target window', () async {
    final oldPage = Completer<Map<String, dynamic>>();
    final started = Completer<void>();
    final vm = ChatViewModel(
      chatId: 1,
      title: 'chat',
      markReadOnOpen: false,
      conversationQuery: (request, _, _) async {
        final id = (request['from_message_id'] ?? request['message_id']) as int;
        if (request['@type'] == 'getMessageLocally' ||
            request['@type'] == 'getMessage') {
          return message(id);
        }
        if (id == 50 && request['offset'] == 0) {
          started.complete();
          return oldPage.future;
        }
        return {
          'messages': id == 50
              ? [message(50)]
              : [message(79), message(80), message(81)],
        };
      },
    );
    addTearDown(vm.dispose);
    expect(await vm.loadAroundMessage(50), isTrue);
    final oldTask = vm.waitForTargetContextForTesting();
    await started.future;
    expect(await vm.loadAroundMessage(80), isTrue);
    oldPage.complete({
      'messages': [message(49), message(50)],
    });
    await oldTask;
    await vm.waitForTargetContextForTesting();
    expect(vm.messages.map((m) => m.id), [79, 80, 81]);
  });

  test(
    'cancelled target cannot commit after user starts a new command',
    () async {
      final response = Completer<Map<String, dynamic>>();
      var current = true;
      var calls = 0;
      final vm = ChatViewModel(
        chatId: 1,
        title: 'chat',
        markReadOnOpen: false,
        conversationQuery: (request, _, _) async {
          calls++;
          if (request['@type'] == 'getMessage') return message(40);
          return response.future;
        },
      );
      vm.mergeHistoryPageForTesting({
        'messages': [message(10), message(20)],
      });
      final target = vm.loadAroundMessage(40, canCommit: () => current);
      await Future<void>.delayed(Duration.zero);
      current = false;
      response.complete({
        'messages': [message(30), message(40), message(50)],
      });
      expect(await target, isFalse);
      expect(vm.messages.map((m) => m.id), [10, 20]);
      expect(calls, 2);
      vm.dispose();
    },
  );

  test(
    'receipt contains only exposed ids, not the entire preceding window',
    () {
      final sent = <Map<String, dynamic>>[];
      final vm = ChatViewModel(
        chatId: 1,
        title: 'chat',
        markReadOnOpen: false,
        receiptSink: (request, _) => sent.add(request),
      );
      vm.mergeHistoryPageForTesting({
        'messages': [message(10), message(1000), message(90000)],
      });
      vm.markExposedMessagesRead([1000]);
      expect(sent.single['message_ids'], [1000]);
      vm.dispose();
    },
  );

  test('visible incoming service message is read and clears unread state', () {
    final sent = <Map<String, dynamic>>[];
    final vm = ChatViewModel(
      chatId: 1,
      title: 'chat',
      markReadOnOpen: false,
      receiptSink: (request, _) => sent.add(request),
    );
    vm.lastReadInboxId = 10;
    vm.unreadCount = 1;
    vm.mergeHistoryPageForTesting({
      'messages': [message(10), serviceMessage(20)],
    });

    expect(vm.messages.last.isService, isTrue);
    vm.markExposedMessagesRead([20]);

    expect(sent.single['message_ids'], [20]);
    expect(vm.activeLastReadInboxId, 20);
    expect(vm.activeUnreadCount, 0);
    vm.dispose();
  });
}
