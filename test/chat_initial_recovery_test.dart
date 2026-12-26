import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_metadata_retry.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  test(
    'a failed read only resumes once for the original connected account',
    () async {
      final td = TdClient.forTesting(
        clients: {0: 11, 1: 12},
        query: (_, _) async => {},
      );
      void ready(int id) => td.applyUpdateForTesting({
        '@type': 'updateConnectionState',
        '@client_id': id,
        'state': {'@type': 'connectionStateReady'},
      });
      var calls = 0;
      final subscription = retryChatReadOnReconnect(
        TimeoutException('offline'),
        11,
        () => calls++,
        client: td,
      );
      td.activateForTesting(1);
      ready(12);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 0);
      td.activateForTesting(0);
      ready(11);
      ready(11);
      await Future<void>.delayed(Duration.zero);
      expect(calls, 1);
      await subscription?.cancel();
      for (final code in [401, 403, 404, 429]) {
        expect(
          retryChatReadOnReconnect(
            TdError({'code': code, 'message': 'rejected'}),
            11,
            () => calls++,
            client: td,
          ),
          isNull,
        );
      }
    },
  );

  test(
    'metadata timeout retries once and returns only the fresh response',
    () async {
      final late = Completer<int>();
      var calls = 0;
      final value = await queryInitialChatMetadata(
        query: () => ++calls == 1 ? late.future : Future.value(2),
        isCurrent: () => true,
        timeout: const Duration(milliseconds: 5),
        backoff: Duration.zero,
      );
      late.complete(1);
      expect(value, 2);
      expect(calls, 2);
    },
  );

  test('metadata permissions and missing targets never retry', () async {
    for (final code in [401, 403, 404]) {
      var calls = 0;
      await expectLater(
        queryInitialChatMetadata<int>(
          query: () async {
            calls++;
            throw TdError({'code': code, 'message': 'unavailable'});
          },
          isCurrent: () => true,
          backoff: Duration.zero,
        ),
        throwsA(isA<TdError>()),
      );
      expect(calls, 1);
    }
  });

  test(
    'persistent connection failure is bounded and account change cancels retry',
    () async {
      var calls = 0;
      await expectLater(
        queryInitialChatMetadata<int>(
          query: () async {
            calls++;
            throw TimeoutException('offline');
          },
          isCurrent: () => true,
          backoff: Duration.zero,
        ),
        throwsA(isA<TimeoutException>()),
      );
      expect(calls, 2);
      var current = true;
      calls = 0;
      await expectLater(
        queryInitialChatMetadata<int>(
          query: () async {
            calls++;
            current = false;
            throw TimeoutException('old account');
          },
          isCurrent: () => current,
          backoff: Duration.zero,
        ),
        throwsA(isA<ChatMetadataCancelled>()),
      );
      expect(calls, 1);
    },
  );
}
