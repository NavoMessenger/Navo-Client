import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/android_push_inbox.dart';
import 'package:navo/notifications/notification_delivery_ledger.dart';
import 'package:navo/notifications/notification_open_dispatch.dart';
import 'package:navo/notifications/notification_open_intent.dart';
import 'package:navo/notifications/telegram_push_envelope.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'cold-start identity waits without accepting a reused or removed account',
    () {
      expect(
        notificationAccountIdentityResult(expected: 'stable', actual: null),
        NotificationOpenResult.transientFailure,
      );
      expect(
        notificationAccountIdentityResult(expected: 'stable', actual: 'stable'),
        isNull,
      );
      expect(
        notificationAccountIdentityResult(expected: 'old', actual: 'new'),
        NotificationOpenResult.permanentlyUnavailable,
      );
      expect(
        notificationAccountIdentityResult(
          expected: 'stable',
          actual: null,
          removed: true,
        ),
        NotificationOpenResult.permanentlyUnavailable,
      );
      expect(
        notificationAccountIdentityResult(expected: null, actual: 'stable'),
        NotificationOpenResult.invalidTarget,
      );
    },
  );
  test(
    'encrypted remote click is unresolved and reaches target recovery',
    () async {
      const payload = '{"p":"opaque-test-ciphertext"}';
      final parsed = TelegramPushEnvelope.parse(payload)!;
      expect(parsed.kind, NotificationOpenKind.unresolved);
      expect(parsed.target, isNull);
      final intent = NotificationOpenIntent.fromJson(
        const NotificationOpenIntent(
          source: NotificationOpenSource.remote,
          kind: NotificationOpenKind.unresolved,
          transportPayload: payload,
        ).toJson(),
      );
      expect(intent.kind, NotificationOpenKind.unresolved);
      var ready = false;
      var attempts = 0;
      Future<NotificationOpenResult> open() => dispatchNotificationOpen(
        intent: intent,
        openRemote: () async {
          attempts++;
          return ready
              ? NotificationOpenResult.landedExactly
              : NotificationOpenResult.transientFailure;
        },
        openLocal: () async => throw StateError('must not use local fallback'),
      );
      expect(await open(), NotificationOpenResult.transientFailure);
      ready = true;
      expect(await open(), NotificationOpenResult.landedExactly);
      expect(attempts, 2);
    },
  );

  test(
    'legacy system-classified encrypted remote intents are recoverable',
    () async {
      final result = await dispatchNotificationOpen(
        intent: const NotificationOpenIntent(
          source: NotificationOpenSource.remote,
          kind: NotificationOpenKind.system,
          transportPayload: '{"data":{"p":"opaque"}}',
        ),
        openRemote: () async => NotificationOpenResult.landedExactly,
        openLocal: () async => throw StateError('wrong source'),
      );
      expect(result, NotificationOpenResult.landedExactly);
    },
  );

  test('plain APNs and FCM message envelopes share remote handling', () async {
    for (final payload in [
      '{"aps":{"alert":"message"},"from_id":88,"msg_id":3,"user_id":99}',
      '{"data":{"custom":{"channel_id":123,"msg_id":45},"user_id":99}}',
    ]) {
      expect(
        await dispatchNotificationOpen(
          intent: NotificationOpenIntent(
            source: NotificationOpenSource.remote,
            kind: NotificationOpenKind.message,
            transportPayload: payload,
          ),
          openRemote: () async => NotificationOpenResult.landedExactly,
          openLocal: () async => throw StateError('wrong source'),
        ),
        NotificationOpenResult.landedExactly,
      );
    }
  });

  test(
    'control, system and call notifications never jump to a message',
    () async {
      for (final marker in [
        'MESSAGE_DELETED',
        'READ_HISTORY',
        'MUTE',
        'SILENT_WAKE',
      ]) {
        final result = await dispatchNotificationOpen(
          intent: NotificationOpenIntent(
            source: NotificationOpenSource.remote,
            kind: NotificationOpenKind.message,
            transportPayload:
                '{"loc_key":"$marker","p":"opaque","custom":{"from_id":88,"msg_id":3}}',
          ),
          openRemote: () async => throw StateError('control must not navigate'),
          openLocal: () async => throw StateError('control must not navigate'),
        );
        expect(result, NotificationOpenResult.invalidTarget);
      }
      expect(
        await dispatchNotificationOpen(
          intent: const NotificationOpenIntent(
            source: NotificationOpenSource.remote,
            kind: NotificationOpenKind.call,
            transportPayload: '{"loc_key":"PHONE_CALL_REQUEST","call_id":7}',
          ),
          openRemote: () async => throw StateError('call must not navigate'),
          openLocal: () async => throw StateError('call must not navigate'),
        ),
        NotificationOpenResult.landedExactly,
      );
    },
  );

  test('local notification uses original exact target path', () async {
    expect(
      await dispatchNotificationOpen(
        intent: NotificationOpenIntent.local(
          '{"account_slot":2,"chat_id":88,"message_id":3145728}',
        ),
        openRemote: () async =>
            throw StateError('must preserve local behavior'),
        openLocal: () async => NotificationOpenResult.landedExactly,
      ),
      NotificationOpenResult.landedExactly,
    );
  });

  test(
    'generic Android tap survives inbox removal and retains exact identity',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-open-fallback-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final inbox = AndroidPushInbox(directoryOverride: directory);
      final ledger = NotificationDeliveryLedger(directoryOverride: directory);
      final item = await inbox.enqueue('{"p":"ciphertext"}', receiverId: 77);
      await ledger.upsert(
        NotificationDeliveryRecord(
          id: item.id,
          receiverId: 77,
          accountSlot: 2,
          accountKey: 'stable-account-2',
          chatId: -100123,
          messageId: 45 << 20,
          owner: NotificationPresentationOwner.genericLocal,
          status: NotificationDeliveryStatus.presented,
          receivedAt: DateTime.now().toUtc(),
        ),
      );
      Future<NotificationOpenResult> dispatch({bool current = true}) =>
          dispatchAndroidNotificationOpen(
            id: item.id,
            inbox: inbox,
            ledger: ledger,
            current: () => current,
            openInbox: (_) async => NotificationOpenResult.transientFailure,
            openDelivery: (delivery) async {
              expect(delivery.accountSlot, 2);
              expect(delivery.accountKey, 'stable-account-2');
              expect(delivery.chatId, -100123);
              expect(delivery.messageId, 45 << 20);
              return NotificationOpenResult.landedExactly;
            },
          );
      expect(await dispatch(), NotificationOpenResult.transientFailure);
      await inbox.remove(item.id);
      expect(await dispatch(), NotificationOpenResult.landedExactly);
      expect(await dispatch(current: false), NotificationOpenResult.cancelled);
      await ledger.update(
        item.id,
        (r) => r.copyWith(hasAmbiguousAccount: true),
      );
      expect(await dispatch(), NotificationOpenResult.invalidTarget);
    },
  );

  test(
    'missing generic alert history never falls back to active account',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-missing-open-',
      );
      addTearDown(() => directory.delete(recursive: true));
      expect(
        await dispatchAndroidNotificationOpen(
          id: NotificationDeliveryLedger.idForPayload('expired'),
          inbox: AndroidPushInbox(directoryOverride: directory),
          ledger: NotificationDeliveryLedger(directoryOverride: directory),
          current: () => true,
          openInbox: (_) async => throw StateError('no inbox'),
          openDelivery: (_) async => throw StateError('no retained route'),
        ),
        NotificationOpenResult.permanentlyUnavailable,
      );
    },
  );
}
