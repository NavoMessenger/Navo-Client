import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/bot_share_consent.dart';

void main() {
  BotShareKey key({
    int client = 10,
    int account = 21,
    int slot = 1,
    int source = 50,
    int button = 7,
  }) => (
    slot: slot,
    client: client,
    account: account,
    chat: 9,
    source: source,
    button: button,
  );

  test('one approval per source and button, even across composers', () async {
    final reply = Completer<void>();
    final first = BotShareAttempt.acquire(key())!;
    expect(BotShareAttempt.acquire(key()), isNull);
    final send = first.submit(
      targets: {-8},
      sharingChat: true,
      after: 51,
      send: () => reply.future,
    );
    expect(BotShareAttempt.acquire(key()), isNull);
    for (final other in [
      key(slot: 2),
      key(client: 20),
      key(account: 22),
      key(source: 52),
      key(button: 2),
    ]) {
      final attempt = BotShareAttempt.acquire(other)!;
      expect(attempt.pending, false);
      attempt.finish();
    }
    reply.complete();
    await send;
    first.finish();
    final subsequent = BotShareAttempt.acquire(key())!;
    expect(subsequent.pending, false);
    subsequent.finish();
  });

  test(
    'remount retains ambiguous targets, retries only inspect receipts',
    () async {
      final targets = {-8};
      final first = BotShareAttempt.acquire(key())!;
      var sends = 0;
      Future<void> send() async {
        sends++;
        throw TimeoutException('lost response');
      }

      await expectLater(
        first.submit(
          targets: targets,
          sharingChat: true,
          after: 51,
          send: send,
        ),
        throwsA(isA<TimeoutException>()),
      );
      first.finish();
      targets.add(-9);
      final retry = BotShareAttempt.acquire(key())!;
      expect(retry.pending, true);
      await expectLater(
        retry.submit(targets: {-9}, sharingChat: true, after: 51, send: send),
        throwsStateError,
      );
      expect(sends, 1);
      Map<String, dynamic> receipt(int target) => {
        'id': 52,
        'is_outgoing': true,
        'chat_id': 9,
        'content': {
          '@type': 'messageChatShared',
          'button_id': 7,
          'chat': {'chat_id': target},
        },
      };
      expect(retry.acceptReceipt(receipt(-9)), false);
      final other = BotShareAttempt.acquire(key(account: 23))!;
      expect(other.acceptReceipt(receipt(-8)), false);
      other.finish();
      expect(retry.pending, true);
      expect(retry.acceptReceipt(receipt(-8)), true);
      expect(retry.pending, false);
      retry.finish();
    },
  );
}
