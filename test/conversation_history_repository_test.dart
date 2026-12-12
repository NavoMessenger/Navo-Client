import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/conversation_history_repository.dart';
import 'package:navo/chat/conversation_session_controller.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  testWidgets(
    'centered target page commits without waiting for getMessage metadata',
    (tester) async {
      final metadata = Completer<Map<String, dynamic>>();
      var targetQueries = 0;
      Map<String, dynamic> message(int id) => {
        '@type': 'message',
        'id': id,
        'chat_id': 1,
        'date': 1,
        'content': {
          '@type': 'messageText',
          'text': {'text': 'test'},
        },
      };
      final repo = ConversationHistoryRepository(
        query: (request, client, timeout) async {
          if (request['@type'] == 'getMessageLocally') return metadata.future;
          if (request['@type'] == 'getMessage') {
            targetQueries++;
            return metadata.future;
          }
          return {
            'messages': [message(8), message(9), message(10)],
          };
        },
      );
      final result = await repo.targetWindow(
        const ConversationScope(accountId: 'a', clientId: 1, chatId: 1),
        messageId: 9,
        historyRequest: (offset) => {
          '@type': 'getChatHistory',
          'chat_id': 1,
          'from_message_id': 9,
          'offset': offset,
          'limit': 100,
        },
        parsePage: (raw) => (raw['messages'] as List)
            .cast<Map<String, dynamic>>()
            .map(TDParse.message)
            .whereType<ChatMessage>()
            .toList(),
        isCurrent: () => true,
      );
      expect(metadata.isCompleted, isFalse);
      expect(result.window!.targetId, 9);
      expect(targetQueries, 0);
      metadata.complete(message(9));
      await tester.idle();
    },
  );

  const a = ConversationScope(accountId: 'a', clientId: 1, chatId: 10);
  const b = ConversationScope(accountId: 'b', clientId: 2, chatId: 10);
  const request = {
    '@type': 'getChatHistory',
    'from_message_id': 0,
    'limit': 50,
  };

  testWidgets('late local page wins while network is still pending', (
    tester,
  ) async {
    final local = Completer<Map<String, dynamic>>();
    final network = Completer<Map<String, dynamic>>();
    var networkCalls = 0;
    final repo = ConversationHistoryRepository(
      query: (request, _, _) {
        if (request['only_local'] == true) return local.future;
        networkCalls++;
        return network.future;
      },
    );
    final page = repo.localThenNetwork(
      a,
      {...request, 'only_local': true},
      {...request, 'only_local': false},
    );
    await tester.pump(const Duration(milliseconds: 250));
    expect(networkCalls, 1);
    local.complete({
      'messages': [
        {'id': 5},
      ],
    });
    await tester.pump();
    expect((await page).request['only_local'], isTrue);
    network.complete({
      'messages': [
        {'id': 6},
      ],
    });
    await tester.pump();
  });

  test(
    'semantic query shares a slot; cancelled consumer does not cancel another',
    () async {
      final response = Completer<Map<String, dynamic>>();
      var calls = 0;
      final repo = ConversationHistoryRepository(
        query: (_, _, _) {
          calls++;
          return response.future;
        },
      );
      final old = repo.fetch(a, request, isCurrent: () => false);
      final current = repo.fetch(a, {
        'limit': 50,
        'from_message_id': 0,
        '@type': 'getChatHistory',
      });
      final other = repo.fetch(b, request);
      expect(calls, 2);
      response.complete({
        'messages': [
          {'id': 42},
        ],
      });
      expect((await old).status, ConversationHistoryStatus.cancelled);
      expect((await current).status, ConversationHistoryStatus.page);
      expect((await other).status, ConversationHistoryStatus.page);
    },
  );

  testWidgets('short local page waits briefly for a complete network window', (
    tester,
  ) async {
    final network = Completer<Map<String, dynamic>>();
    var calls = 0;
    final repo = ConversationHistoryRepository(
      query: (request, _, _) async {
        if (request['only_local'] == true) {
          return {
            'messages': [
              {'id': 1},
            ],
          };
        }
        calls++;
        return network.future;
      },
    );
    var completed = false;
    final page = repo
        .localThenNetwork(
          a,
          {...request, 'only_local': true},
          {...request, 'only_local': false},
          minimumLocalMessages: 12,
        )
        .then((result) {
          completed = true;
          return result;
        });
    await tester.pump();
    expect(calls, 1);
    expect(completed, isFalse);
    await tester.pump(const Duration(milliseconds: 50));
    network.complete({
      'messages': List.generate(20, (i) => {'id': i + 1}),
    });
    await tester.pump();
    final result = await page;
    expect(result.fromLocal, isFalse);
    expect(result.response!['messages'], hasLength(20));
    await tester.pump(const Duration(milliseconds: 250));
    expect(calls, 1);
  });

  testWidgets(
    'slow network reveals short local data after 120ms and shares the pending refresh',
    (tester) async {
      final network = Completer<Map<String, dynamic>>();
      var calls = 0;
      final repo = ConversationHistoryRepository(
        query: (request, _, _) async {
          if (request['only_local'] == true) {
            return {
              'messages': [
                {'id': 1},
              ],
            };
          }
          calls++;
          return network.future;
        },
      );
      var completed = false;
      final page = repo
          .localThenNetwork(
            a,
            {...request, 'only_local': true},
            {...request, 'only_local': false},
            minimumLocalMessages: 12,
          )
          .then((result) {
            completed = true;
            return result;
          });
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 119));
      expect(completed, isFalse);
      await tester.pump(const Duration(milliseconds: 1));
      expect((await page).fromLocal, isTrue);
      final refresh = repo.fetch(a, {...request, 'only_local': false});
      expect(calls, 1);
      network.complete({
        'messages': [
          {'id': 1},
          {'id': 2},
        ],
      });
      await tester.pump();
      expect((await refresh).response!['messages'], hasLength(2));
      expect(calls, 1);
    },
  );

  testWidgets(
    'short local fallback rejects an account change during the grace window',
    (tester) async {
      final network = Completer<Map<String, dynamic>>();
      var current = true;
      final repo = ConversationHistoryRepository(
        query: (request, _, _) async => request['only_local'] == true
            ? {
                'messages': [
                  {'id': 1},
                ],
              }
            : network.future,
      );
      final page = repo.localThenNetwork(
        a,
        {...request, 'only_local': true},
        {...request, 'only_local': false},
        minimumLocalMessages: 12,
        isCurrent: () => current,
      );
      await tester.pump();
      current = false;
      await tester.pump(const Duration(milliseconds: 120));
      expect((await page).status, ConversationHistoryStatus.cancelled);
      network.complete({'messages': []});
      await tester.pump();
    },
  );

  testWidgets('full local window does not wait for or start network', (
    tester,
  ) async {
    var calls = 0;
    final repo = ConversationHistoryRepository(
      query: (request, _, _) async {
        calls++;
        return {
          'messages': List.generate(12, (i) => {'id': i + 1}),
        };
      },
    );
    final page = repo.localThenNetwork(
      a,
      {...request, 'only_local': true},
      {...request, 'only_local': false},
      minimumLocalMessages: 12,
    );
    await tester.pump();
    expect((await page).fromLocal, isTrue);
    await tester.pump(const Duration(milliseconds: 250));
    expect(calls, 1);
  });

  testWidgets('transient retry is bounded; short page remains a page', (
    tester,
  ) async {
    var calls = 0;
    final repo = ConversationHistoryRepository(
      query: (_, _, _) async {
        if (++calls == 1) throw TimeoutException('offline');
        return {
          'messages': [
            {'id': 42},
          ],
        };
      },
    );
    final future = repo.fetch(a, request);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final result = await future;
    expect(result.status, ConversationHistoryStatus.page);
    expect(calls, 2);
  });

  test('unavailable and valid empty have distinct outcomes', () async {
    for (final code in [401, 403, 404]) {
      var calls = 0;
      final repo = ConversationHistoryRepository(
        query: (_, _, _) async {
          calls++;
          throw TdError({'code': code, 'message': 'unavailable'});
        },
      );
      expect(
        (await repo.fetch(a, request)).status,
        ConversationHistoryStatus.unavailable,
      );
      expect(calls, 1);
    }
    final empty = ConversationHistoryRepository(
      query: (_, _, _) async => {'messages': []},
    );
    expect(
      (await empty.fetch(a, request)).status,
      ConversationHistoryStatus.empty,
    );
  });
}
