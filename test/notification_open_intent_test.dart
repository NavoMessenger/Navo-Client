import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_open_intent.dart';

void main() {
  test(
    'persisted click time survives replay without resetting recovery grace',
    () {
      final clicked = DateTime.utc(2026, 10, 24);
      final restored = NotificationOpenIntent.fromJson(
        NotificationOpenIntent(
          source: NotificationOpenSource.remote,
          kind: NotificationOpenKind.unresolved,
          openedAt: clicked,
        ).toJson(),
      );
      expect(restored.openedAt, clicked);
    },
  );
  test('local intent keeps exact routing metadata without preview text', () {
    const payload =
        '{"account_slot":2,"account_key":"stable","chat_id":-1001,'
        '"message_id":42,"thread_id":9,"direct_messages_topic":true,'
        '"delivery_id":"delivery","target_kind":"message"}';
    final intent = NotificationOpenIntent.local(payload);

    expect(intent.source, NotificationOpenSource.local);
    expect(intent.kind, NotificationOpenKind.message);
    expect(intent.accountSlot, 2);
    expect(intent.accountKey, 'stable');
    expect(intent.chatId, -1001);
    expect(intent.messageId, 42);
    expect(intent.threadId, 9);
    expect(intent.directMessagesTopic, isTrue);
    expect(intent.toJson(), isNot(contains('title')));
    expect(intent.toJson(), isNot(contains('body')));
  });

  test('non-message targets remain explicitly typed', () {
    final call = NotificationOpenIntent.local(
      '{"target_kind":"call","account_slot":1}',
    );
    final system = NotificationOpenIntent.local(
      '{"target_kind":"system","account_slot":1}',
    );
    expect(call.kind, NotificationOpenKind.call);
    expect(system.kind, NotificationOpenKind.system);
  });

  test('remote intent durably preserves Telegram account identity', () {
    final restored = NotificationOpenIntent.fromJson(
      const NotificationOpenIntent(
        source: NotificationOpenSource.remote,
        kind: NotificationOpenKind.message,
        telegramUserId: 991,
        receiverId: -77,
        chatId: -1001,
        messageId: 42,
      ).toJson(),
    );

    expect(restored.telegramUserId, 991);
    expect(restored.receiverId, -77);
    expect(restored.chatId, -1001);
    expect(restored.messageId, 42);
  });
}
