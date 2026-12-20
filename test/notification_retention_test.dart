import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/android_notification_channels.dart';
import 'package:navo/notifications/notification_delivery_ledger.dart';
import 'package:navo/notifications/notification_retention.dart';

Map<String, dynamic> item(int id, int message, {bool push = false}) => {
  'id': id,
  'type': push
      ? {'@type': 'notificationTypeNewPushMessage', 'message_id': message}
      : {
          '@type': 'notificationTypeNewMessage',
          'message': {'id': message},
        },
};

NotificationDeliveryRecord record(int id) => NotificationDeliveryRecord(
  id: NotificationDeliveryLedger.idForPayload('test-$id'),
  receiverId: 16,
  accountSlot: 1,
  accountKey: 'A',
  notificationId: id,
  notificationGroupId: 4,
  systemNotificationId: 100 + id,
  chatId: 77,
  messageId: 1000 + id,
  owner: NotificationPresentationOwner.detailedLocal,
  status: NotificationDeliveryStatus.presented,
  receivedAt: DateTime.utc(2026),
);

void main() {
  late Directory temp;
  late NotificationDeliveryLedger ledger;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('navo-retain');
    ledger = NotificationDeliveryLedger(directoryOverride: temp);
  });
  tearDown(() => temp.delete(recursive: true));

  test(
    'push removal during sync and a different TDLib ID keep one owner',
    () async {
      final push = record(1);
      await ledger.upsert(push);
      for (final remaining in [
        <int, Map<String, dynamic>>{},
        {2: item(2, 1001)},
      ]) {
        expect(
          keepDeliveredMessage(
            removedId: 1,
            removed: item(1, 1001, push: true),
            totalCount: remaining.length,
            remaining: remaining,
          ),
          isTrue,
        );
      }
      final full = record(2).copyWith(
        messageId: 1001,
        owner: NotificationPresentationOwner.noVisual,
        status: NotificationDeliveryStatus.processing,
      );
      await ledger.upsert(full);
      expect(
        await ledger.claimPresentation(
          full.id,
          owner: NotificationPresentationOwner.detailedLocal,
          channel: NotificationDeliveryChannel.messages,
          systemId: 102,
        ),
        isFalse,
      );
      expect(
        (await ledger.find(push.id))!.status,
        NotificationDeliveryStatus.presented,
      );
      expect(
        keepDeliveredMessage(
          removedId: 2,
          removed: item(2, 1001),
          totalCount: 0,
          remaining: {},
        ),
        isFalse,
      );
    },
  );

  test(
    'overflow, group eviction, same-ID edits and real withdrawals differ',
    () {
      final tail = {for (var i = 2; i <= 11; ++i) i: item(i, 1000 + i)};
      bool keep(int count, Map<int, Map<String, dynamic>> remaining) =>
          keepDeliveredMessage(
            removedId: 1,
            removed: item(1, 1001),
            totalCount: count,
            remaining: remaining,
          );
      expect(keep(11, tail), isTrue);
      expect(keep(10, tail), isFalse);
      expect(keep(3, {}), isTrue);
      expect(keep(0, {}), isFalse);
      expect(keep(1, {1: item(1, 1001)}), isTrue);
      expect(keep(1, {2: item(2, 1001)}), isTrue);
      expect(keep(1, {2: item(2, 1002)}), isFalse);
    },
  );

  test(
    'empty startup never retires routed, remote or in-flight posts on omission alone',
    () async {
      final records = [
        record(1),
        record(2).copyWith(owner: NotificationPresentationOwner.remoteSystem),
        record(3).copyWith(owner: NotificationPresentationOwner.genericLocal),
        record(4).copyWith(status: NotificationDeliveryStatus.presenting),
        record(5),
        record(6).copyWith(accountKey: 'B'),
      ];
      for (final r in records) {
        await ledger.upsert(r);
      }
      await ledger.retireInactiveNotifications(
        accountSlot: 1,
        accountKey: 'A',
        isActive: (_, _) => false,
        isCurrentAccount: () => true,
        missingLocalDeliveries: {for (final r in records.skip(1)) r.id},
      );
      for (final r in records) {
        expect(
          (await ledger.find(r.id))!.status,
          r.notificationId == 5 ? NotificationDeliveryStatus.removed : r.status,
        );
      }
    },
  );

  test(
    'read and permanent delete still reach off-list deliveries with account and topic isolation',
    () {
      final index = DeliveredMessageIndex();
      final original = record(1);
      index.remember(101, original);
      index.remember(102, record(2).copyWith(threadId: 99));
      index.remember(103, record(3).copyWith(accountKey: 'B'));
      index.remember(104, record(4).copyWith(accountSlot: 2));
      index.remember(105, record(5).copyWith(chatId: 78));
      index.remember(106, record(6).copyWith(hasAmbiguousTarget: true));
      final chat = index.forChat(1, 77).where((e) => e.value.accountKey == 'A');
      expect(chat.map((e) => e.key), [101, 102]);
      final read = NotificationRetirement.read(1003);
      expect(chat.where((e) => read.matchesDelivery(e.value)).single.key, 101);
      expect(
        NotificationRetirement.read(1000).matchesDelivery(original),
        isFalse,
      );
      final deletion = {
        '@type': 'updateDeleteMessages',
        'is_permanent': true,
        'message_ids': ['1002'],
      };
      expect(
        NotificationRetirement.fromUpdate({...deletion, 'from_cache': true}),
        isNull,
      );
      final deleted = NotificationRetirement.fromUpdate(deletion)!;
      expect(
        chat.where((e) => deleted.matchesDelivery(e.value)).single.key,
        102,
      );
      index.remember(101, record(7));
      expect(index.contains(101, original), isFalse);
      index.clearSlot(1);
      expect(index.forAccount(1, 'A'), isEmpty);
      expect(index.forAccount(2, 'A').single.key, 104);
    },
  );

  test(
    'a reappearing ID or a reused slot cannot be marked removed by a stale delta',
    () async {
      final r = record(7);
      await ledger.upsert(r);
      for (final key in ['A', 'B']) {
        await ledger.markNotification(
          accountSlot: 1,
          accountKey: key,
          notificationGroupId: 4,
          notificationId: 7,
          status: NotificationDeliveryStatus.removed,
          stillRemoved: () => key != 'A',
        );
        expect(
          (await ledger.find(r.id))!.status,
          NotificationDeliveryStatus.presented,
        );
      }
    },
  );

  test(
    'remote cleanup only selects the active account even when the slot and target match',
    () async {
      for (final (id, key) in [(1, 'A'), (2, 'B')]) {
        await ledger.upsert(
          record(id).copyWith(
            owner: NotificationPresentationOwner.remoteSystem,
            accountKey: key,
            messageId: 77,
            remoteMessageId: 'fcm-$id',
            remoteRequestId: 'apns-$id',
          ),
        );
      }
      final matches = await ledger.forTarget(
        accountSlot: 1,
        accountKey: 'B',
        chatId: 77,
        messageId: 77,
      );
      expect(matches.single.remoteRequestId, 'apns-2');
      expect(matches.single.remoteMessageId, 'fcm-2');
    },
  );

  test(
    'a blocked Android detail channel leaves a usable fallback and a read stays final',
    () async {
      final fallback = record(5).copyWith(
        owner: NotificationPresentationOwner.genericLocal,
        channel: NotificationDeliveryChannel.pushGeneric,
      );
      await ledger.upsert(fallback);
      final context = PushProcessingContext(
        ledger: ledger,
        deliveryId: fallback.id,
      );
      Future<bool> upgrade() => ledger.claimPresentation(
        fallback.id,
        owner: NotificationPresentationOwner.detailedLocal,
        channel: NotificationDeliveryChannel.messagesSilent,
        systemId: 42,
        replacement: true,
      );
      expect(await upgrade(), isTrue);
      expect(
        await androidDetailIsVisible(
          active: () async => const [
            ActiveNotification(id: 42, groupKey: 'navo.2.4'),
            ActiveNotification(id: 42, groupKey: 'navo.1.4', tag: 'remote'),
            ActiveNotification(id: 43, groupKey: 'navo.1.4'),
          ],
          systemId: 42,
          slot: 1,
          groupId: 4,
        ),
        isFalse,
      );
      expect(await context.restoreFallback(fallback, 42), isTrue);
      final restored = (await ledger.find(fallback.id))!;
      expect(restored.systemNotificationId, 105);
      expect(restored.owner, NotificationPresentationOwner.genericLocal);
      expect(restored.status, NotificationDeliveryStatus.presented);
      expect(await upgrade(), isTrue);
      await context.remove();
      expect(await context.restoreFallback(fallback, 42), isFalse);
      var attempts = 0;
      expect(
        await androidDetailIsVisible(
          active: () async => ++attempts < 4
              ? []
              : const [ActiveNotification(id: 42, groupKey: 'navo.1.4.t9')],
          systemId: 42,
          slot: 1,
          groupId: 4,
        ),
        isTrue,
      );
      expect(attempts, 4);
    },
  );
}
