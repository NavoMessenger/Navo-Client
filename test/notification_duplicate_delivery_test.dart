import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/apple_alert_verifier.dart';
import 'package:navo/notifications/notification_delivery_ledger.dart';

const _payload = '{"user_id":42,"from_id":88,"msg_id":9,"aps":{"alert":"A"}}';
const _decorated =
    '{"aps":{"alert":"A","_ddie":1},"user_id":"42","from_id":88,"msg_id":9}';
const _message = 9 << 20;
Map<String, Object> _banner(String payload) => {
  'systemPresented': true,
  'requestIdentifier': 'remote-9',
  'payload': payload,
};

void main() {
  late Directory directory;
  late NotificationDeliveryLedger ledger;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('navo-duplicate-');
    ledger = NotificationDeliveryLedger(directoryOverride: directory);
  });
  tearDown(() => directory.delete(recursive: true));

  NotificationDeliveryRecord local(
    int id, {
    String key = 'a',
    int chat = 88,
    int message = _message,
  }) => NotificationDeliveryRecord(
    id: NotificationDeliveryLedger.idForNotification(
      accountSlot: 73,
      accountKey: key,
      notificationGroupId: 8,
      notificationId: id,
    ),
    receiverId: 0,
    accountSlot: 73,
    accountKey: key,
    chatId: chat,
    messageId: message,
    notificationId: id,
    notificationGroupId: 8,
    owner: NotificationPresentationOwner.noVisual,
    status: NotificationDeliveryStatus.processing,
    receivedAt: DateTime.utc(2026, 12, 26, 2, 23, 22),
  );

  Future<bool> show(NotificationDeliveryRecord record) async {
    await ledger.upsert(record);
    return ledger.claimPresentation(
      record.id,
      owner: NotificationPresentationOwner.detailedLocal,
      channel: NotificationDeliveryChannel.messages,
      systemId: record.notificationId!,
    );
  }

  test(
    'Apple initial miss then enriched APNs receipt blocks independent TDLib 23s later',
    () async {
      var calls = 0;
      final verifier = AppleAlertVerifier(
        () async => ++calls == 1 ? [] : [_banner(_decorated)],
        delays: const [Duration.zero, Duration.zero],
      );
      final saving = Completer<void>();
      final release = Completer<void>();
      final ingress = verifier.record(
        payload: _payload,
        presented: null,
        requestId: null,
        persist: (shown, request) async {
          saving.complete();
          await release.future;
          expect(shown, isTrue);
          expect(request, 'remote-9');
          await ledger.upsert(
            NotificationDeliveryRecord(
              id: NotificationDeliveryLedger.idForPayload(_payload),
              receiverId: 7,
              accountSlot: 73,
              accountKey: 'a',
              telegramUserId: 42,
              chatId: 88,
              messageId: _message,
              owner: NotificationPresentationOwner.remoteSystem,
              status: NotificationDeliveryStatus.presented,
              remoteRequestId: request,
              alertAlreadyEmitted: true,
              receivedAt: DateTime.utc(2026, 12, 26, 2, 22, 59),
            ),
          );
        },
      );
      var ready = false;
      final waiting = verifier.waitFor(42, 88, _message).then((_) {
        ready = true;
      });
      await saving.future;
      await verifier.waitFor(43, 88, _message);
      await verifier.waitFor(42, 89, _message);
      await verifier.waitFor(42, 88, _message + 1);
      expect(ready, isFalse);
      release.complete();
      await ingress;
      await waiting;
      expect(calls, 2);
      expect(
        (await ledger.deliveredAppleMessages(
          accountSlot: 73,
          accountKey: 'a',
          chatId: 88,
          messageId: _message,
        )).single.remoteRequestId,
        'remote-9',
      );
      expect(await show(local(51)), isFalse);
      expect(await show(local(52, key: 'new-session')), isTrue);
      expect(await show(local(53, message: _message + 1)), isTrue);
      expect(await show(local(54, chat: 89)), isTrue);
    },
  );

  test(
    'Apple late lookup ignores different targets, control events and missing proof',
    () async {
      var visible = false;
      final verifier = AppleAlertVerifier(
        () async => [
          _banner(_payload.replaceFirst('42', '43')),
          _banner(_payload.replaceFirst('88', '89')),
          _banner(_payload.replaceFirst(':9', ':10')),
          _banner(_payload.replaceFirst('"user_id":42,', '')),
          _banner(
            _payload.replaceFirst('"aps"', '"loc_key":"READ_HISTORY","aps"'),
          ),
          {..._banner(_payload), 'systemPresented': false},
          {..._banner(_payload), 'requestIdentifier': ''},
          if (visible) _banner(_decorated),
        ],
        delays: const [Duration.zero],
      );
      await verifier.record(
        payload: _payload,
        presented: null,
        requestId: null,
        persist: (shown, id) async {
          expect(shown, isNull);
          expect(id, isNull);
        },
      );
      expect(await verifier.waitFor(42, 88, _message), isNull);
      visible = true;
      expect((await verifier.waitFor(42, 88, _message))?.id, 'remote-9');
      expect(await verifier.waitFor(42, 88, _message), isNull);
    },
  );

  test(
    'Apple explicit foreground veto and confirmed receipt bypass inventory',
    () async {
      var calls = 0;
      final verifier = AppleAlertVerifier(() async {
        calls++;
        return [_banner(_payload)];
      });
      for (final shown in [false, true]) {
        await verifier.record(
          payload: _payload,
          presented: shown,
          requestId: 'req',
          persist: (result, id) async {
            expect(result, shown);
            expect(id, 'req');
          },
        );
        await verifier.waitFor(42, 88, _message);
      }
      expect(calls, 0);
    },
  );

  test('Apple inventory failure does not disable local fallback', () async {
    final verifier = AppleAlertVerifier(
      () async => throw StateError('unavailable'),
      delays: const [Duration.zero],
    );
    await verifier.record(
      payload: _payload,
      presented: null,
      requestId: null,
      persist: (shown, id) async {
        expect(shown, isNull);
        expect(id, isNull);
      },
    );
    expect(await verifier.waitFor(42, 88, _message), isNull);
    expect(await show(local(1)), isTrue);
  });

  test(
    'Windows and shared local path reserve once across distinct notification IDs',
    () async {
      final results = await Future.wait([show(local(1)), show(local(2))]);
      expect(results.where((r) => r), hasLength(1));
      expect(await show(local(3)), isFalse);
      expect(await show(local(4, key: 'b')), isTrue);
    },
  );

  test(
    'Android headless FCM reserves the exact target only for a current receiver',
    () async {
      await ledger.store.transaction((tx) {
        tx.write('accounts', '73', {
          'id': '73',
          'slot': 73,
          'user_id': 42,
          'key': 'a',
          'revoked': false,
        });
        tx.write('receivers', '7', {'id': '7', 'slot': 73, 'key': 'a'});
      });
      Future<void> wake(int msg, int user) => ledger.upsertAndroidWake(
        NotificationDeliveryRecord(
          id: NotificationDeliveryLedger.idForPayload('fcm-$msg'),
          receiverId: 7,
          accountSlot: null,
          telegramUserId: user,
          chatId: 88,
          messageId: msg,
          owner: NotificationPresentationOwner.remoteSystem,
          status: NotificationDeliveryStatus.presented,
          alertAlreadyEmitted: true,
          receivedAt: DateTime.utc(2026),
        ),
      );
      await wake(_message, 42);
      final alert = await ledger.androidPresentationFor(
        accountSlot: 73,
        accountKey: 'a',
        groupId: 8,
        notificationId: 1,
        chatId: 88,
        messageId: _message,
      );
      expect(alert?.isDeliveredRemoteAlert, isTrue);
      expect(alert?.isDeliveredAppleAlert, isFalse);
      await ledger.bindNotification(
        alert!.id,
        accountSlot: 73,
        notificationGroupId: 8,
        notificationId: 1,
        chatId: 88,
        messageId: _message,
        owner: NotificationPresentationOwner.noVisual,
        status: NotificationDeliveryStatus.processing,
      );
      expect((await ledger.find(alert.id))?.isDeliveredRemoteAlert, isTrue);
      expect(await show(local(1)), isFalse);
      await wake(_message + 1, 43);
      expect(await show(local(2, message: _message + 1)), isTrue);
      await ledger.store.transaction((tx) {
        tx.write('accounts', '73', {
          ...tx.read('accounts', '73')!,
          'revoked': true,
        });
      });
      await wake(_message + 2, 42);
      expect(await show(local(3, message: _message + 2)), isTrue);
    },
  );

  test(
    'Android reuses a generic fallback for silent detail without claiming a second banner',
    () async {
      final wake = NotificationDeliveryRecord(
        id: NotificationDeliveryLedger.idForPayload('generic'),
        receiverId: 7,
        accountSlot: 73,
        accountKey: 'a',
        chatId: 88,
        messageId: _message,
        owner: NotificationPresentationOwner.genericLocal,
        status: NotificationDeliveryStatus.presented,
        systemNotificationId: 45,
        alertAlreadyEmitted: true,
        receivedAt: DateTime.utc(2026),
      );
      await ledger.upsert(wake);
      final record = await ledger.androidPresentationFor(
        accountSlot: 73,
        accountKey: 'a',
        groupId: 8,
        notificationId: 1,
        chatId: 88,
        messageId: _message,
      );
      expect(record?.id, wake.id);
      expect(await show(local(1)), isFalse);
      expect(
        await ledger.claimPresentation(
          record!.id,
          owner: NotificationPresentationOwner.detailedLocal,
          channel: NotificationDeliveryChannel.messagesSilent,
          systemId: 1,
          replacement: true,
        ),
        isTrue,
      );
      expect(
        await ledger.androidPresentationFor(
          accountSlot: 73,
          accountKey: 'a',
          groupId: 8,
          notificationId: 2,
          chatId: 88,
          messageId: _message,
        ),
        isNull,
      );
      final second = NotificationDeliveryRecord(
        id: NotificationDeliveryLedger.idForPayload('delayed-generic'),
        receiverId: 7,
        accountSlot: 73,
        accountKey: 'a',
        chatId: 88,
        messageId: _message,
        owner: NotificationPresentationOwner.noVisual,
        status: NotificationDeliveryStatus.received,
        receivedAt: DateTime.utc(2026),
      );
      await ledger.upsert(second);
      expect(
        await ledger.claimPresentation(
          second.id,
          owner: NotificationPresentationOwner.genericLocal,
          channel: NotificationDeliveryChannel.pushGeneric,
          systemId: 45,
        ),
        isFalse,
      );
    },
  );
}
