import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_delivery_ledger.dart';
import 'package:navo/notifications/notification_store.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  late Directory directory;
  late NotificationStore store;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'navo-notification-store-',
    );
    store = NotificationStore(directoryOverride: directory);
  });
  tearDown(() => directory.delete(recursive: true));

  test(
    'write-lock contention yields to UI timers and preserves updates',
    () async {
      await store.transaction((tx) => tx.write('test', 'locked', {'value': 1}));
      final lock = sqlite3.open('${directory.path}/notifications.sqlite');
      lock.execute('BEGIN IMMEDIATE');
      var beats = 0;
      final heartbeat = Timer.periodic(
        const Duration(milliseconds: 10),
        (_) => beats++,
      );
      final release = Timer(
        const Duration(milliseconds: 150),
        () => lock.execute('COMMIT'),
      );
      var calls = 0;
      try {
        await store.transaction((tx) {
          calls++;
          final row = tx.read('test', 'locked')!;
          tx.write('test', 'locked', {'value': (row['value'] as int) + 1});
        });
        expect(beats, greaterThanOrEqualTo(5));
        expect(calls, 1);
        expect(
          (await store.transaction(
            (tx) => tx.read('test', 'locked'),
          ))!['value'],
          2,
        );
      } finally {
        release.cancel();
        heartbeat.cancel();
        lock.close();
      }
    },
  );

  test('transactions roll back a partial write', () async {
    await expectLater(
      store.transaction<void>((tx) {
        tx.write('test', 'a', {'id': 'a'});
        throw StateError('interrupted');
      }),
      throwsStateError,
    );
    expect(await store.transaction((tx) => tx.read('test', 'a')), isNull);
  });

  test(
    'concurrent background engines cannot lose updates or both claim display',
    () async {
      final path = directory.path;
      await store.transaction((tx) => tx.write('counter', 'a', {'value': 0}));
      await Future.wait(
        List.generate(
          3,
          (_) => Isolate.run(() async {
            final db = NotificationStore(directoryOverride: Directory(path));
            for (var i = 0; i < 15; i++) {
              await db.transaction((tx) {
                final n = tx.read('counter', 'a')!['value'] as int;
                tx.write('counter', 'a', {'value': n + 1});
              });
            }
          }),
        ),
      );
      expect(
        (await store.transaction((tx) => tx.read('counter', 'a')))!['value'],
        45,
      );
      final ledger = NotificationDeliveryLedger(directoryOverride: directory);
      final id = NotificationDeliveryLedger.idForPayload('one-delivery');
      await ledger.upsert(
        NotificationDeliveryRecord(
          id: id,
          receiverId: 1,
          accountSlot: 1,
          owner: NotificationPresentationOwner.noVisual,
          status: NotificationDeliveryStatus.received,
          receivedAt: DateTime.now(),
        ),
      );
      final wins = await Future.wait(
        List.generate(
          3,
          (_) => Isolate.run(
            () => NotificationDeliveryLedger(directoryOverride: Directory(path))
                .claimPresentation(
                  id,
                  owner: NotificationPresentationOwner.genericLocal,
                  channel: NotificationDeliveryChannel.pushGeneric,
                  systemId: 1,
                ),
          ),
        ),
      );
      expect(wins.where((win) => win), hasLength(1));
    },
  );

  test(
    'legacy migration is idempotent and cannot overwrite committed state',
    () async {
      final file = File('${directory.path}/legacy.json');
      await file.writeAsString(jsonEncode({'id': 'legacy', 'value': 1}));
      await store.transaction(
        (tx) => tx.write('deliveries', 'legacy', {'id': 'legacy', 'value': 2}),
      );
      await store.migrate('deliveries', 'unused');
      await store.migrate('deliveries', 'unused');
      expect(
        (await store.transaction(
          (tx) => tx.read('deliveries', 'legacy'),
        ))!['value'],
        2,
      );
      expect(await file.exists(), isFalse);
    },
  );

  test(
    'routing is bound even while another engine is presenting a generic alert',
    () async {
      final ledger = NotificationDeliveryLedger(directoryOverride: directory);
      final id = NotificationDeliveryLedger.idForPayload('generic-tap');
      await ledger.upsert(
        NotificationDeliveryRecord(
          id: id,
          receiverId: 1,
          accountSlot: null,
          owner: NotificationPresentationOwner.genericLocal,
          status: NotificationDeliveryStatus.presenting,
          receivedAt: DateTime.now(),
        ),
      );
      await ledger.bindRoute(
        id,
        accountSlot: 2,
        accountKey: 'user:session',
        notificationGroupId: 3,
        notificationId: 4,
        chatId: 5,
        messageId: 6,
      );
      final result = await ledger.find(id);
      expect(result!.status, NotificationDeliveryStatus.presenting);
      expect(result.accountSlot, 2);
      expect(result.messageId, 6);
      expect(result.owner, NotificationPresentationOwner.genericLocal);
    },
  );

  test('account generation changes canonical local identity', () {
    String id(String key) => NotificationDeliveryLedger.idForNotification(
      accountSlot: 0,
      accountKey: key,
      notificationGroupId: 1,
      notificationId: 1,
    );
    expect(id('user:session1'), isNot(id('user:session2')));
  });

  test(
    'an interrupted presentation can reconcile and retry without losing target',
    () async {
      final ledger = NotificationDeliveryLedger(directoryOverride: directory);
      final id = NotificationDeliveryLedger.idForPayload('interrupted');
      await ledger.upsert(
        NotificationDeliveryRecord(
          id: id,
          receiverId: 1,
          accountSlot: 1,
          accountKey: 'account:session',
          chatId: 22,
          messageId: 33,
          owner: NotificationPresentationOwner.noVisual,
          status: NotificationDeliveryStatus.received,
          receivedAt: DateTime.now(),
        ),
      );
      expect(
        await ledger.claimPresentation(
          id,
          owner: NotificationPresentationOwner.detailedLocal,
          channel: NotificationDeliveryChannel.messages,
          systemId: 1,
        ),
        isTrue,
      );
      await PushProcessingContext(
        ledger: ledger,
        deliveryId: id,
      ).fail('startup_reconcile_missing');
      expect(
        await ledger.claimPresentation(
          id,
          owner: NotificationPresentationOwner.detailedLocal,
          channel: NotificationDeliveryChannel.messagesSilent,
          systemId: 1,
        ),
        isTrue,
      );
      expect((await ledger.find(id))!.messageId, 33);
    },
  );
}
