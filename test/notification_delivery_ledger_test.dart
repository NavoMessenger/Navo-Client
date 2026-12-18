import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_delivery_ledger.dart';

void main() {
  test('replayed wakes cannot reopen a local presentation claim', () async {
    final directory = await Directory.systemTemp.createTemp('navo-claim-');
    addTearDown(() => directory.delete(recursive: true));
    final ledger = NotificationDeliveryLedger(directoryOverride: directory);
    for (final owner in [
      NotificationPresentationOwner.genericLocal,
      NotificationPresentationOwner.detailedLocal,
    ]) {
      final wake = NotificationDeliveryRecord(
        id: NotificationDeliveryLedger.idForPayload(owner.name),
        receiverId: 1,
        accountSlot: 1,
        owner: NotificationPresentationOwner.noVisual,
        status: NotificationDeliveryStatus.received,
        receivedAt: DateTime.utc(2026),
      );
      await ledger.upsert(wake);
      Future<bool> claim() => ledger.claimPresentation(
        wake.id,
        owner: owner,
        channel: owner == NotificationPresentationOwner.genericLocal
            ? NotificationDeliveryChannel.pushGeneric
            : NotificationDeliveryChannel.messages,
        systemId: 11,
      );
      expect(await claim(), isTrue);
      await ledger.upsert(wake);
      expect(await claim(), isFalse);
      final context = PushProcessingContext(
        ledger: ledger,
        deliveryId: wake.id,
      );
      await context.commitPresentation(alertEmitted: true);
      await ledger.upsert(
        wake.copyWith(status: NotificationDeliveryStatus.processing),
      );
      expect(await claim(), isFalse);
      await context.remove();
      await context.fail('late_failure');
      await context.commitPresentation();
      expect(
        (await ledger.find(wake.id))!.status,
        NotificationDeliveryStatus.removed,
      );
    }
  });

  test(
    'confirmed remote alert wins over late local completion and fallback',
    () async {
      final directory = await Directory.systemTemp.createTemp('navo-remote-');
      addTearDown(() => directory.delete(recursive: true));
      final ledger = NotificationDeliveryLedger(directoryOverride: directory);
      final remote = NotificationDeliveryRecord(
        id: NotificationDeliveryLedger.idForPayload('remote'),
        receiverId: 1,
        accountSlot: 1,
        accountKey: 'a',
        chatId: 2,
        messageId: 3,
        owner: NotificationPresentationOwner.remoteSystem,
        status: NotificationDeliveryStatus.presented,
        remoteRequestId: 'apns',
        alertAlreadyEmitted: true,
        receivedAt: DateTime.utc(2026),
      );
      await ledger.upsert(remote);
      await ledger.bindNotification(
        remote.id,
        accountSlot: 1,
        chatId: 2,
        notificationGroupId: 4,
        notificationId: 5,
        messageId: 3,
        owner: NotificationPresentationOwner.detailedLocal,
        status: NotificationDeliveryStatus.presented,
        alertAlreadyEmitted: false,
      );
      expect((await ledger.find(remote.id))!.isDeliveredAppleAlert, isTrue);
      final fallback = NotificationDeliveryRecord(
        id: NotificationDeliveryLedger.idForPayload('fallback'),
        receiverId: 1,
        accountSlot: 1,
        accountKey: 'a',
        chatId: 2,
        messageId: 3,
        owner: NotificationPresentationOwner.noVisual,
        status: NotificationDeliveryStatus.processing,
        receivedAt: DateTime.utc(2026),
      );
      await ledger.upsert(fallback);
      expect(
        await ledger.claimPresentation(
          fallback.id,
          owner: NotificationPresentationOwner.genericLocal,
          channel: NotificationDeliveryChannel.pushGeneric,
          systemId: 12,
        ),
        isFalse,
      );
    },
  );

  test('a push claim cannot own a different TDLib notification', () {
    final claim = NotificationDeliveryRecord(
      id: 'push',
      receiverId: 42,
      accountSlot: 1,
      accountKey: 'current',
      chatId: 10,
      messageId: 100,
      owner: NotificationPresentationOwner.remoteSystem,
      status: NotificationDeliveryStatus.processing,
      receivedAt: DateTime.utc(2026),
    );

    bool matches(
      NotificationDeliveryRecord record, {
      int slot = 1,
      String accountKey = 'current',
      int group = 3,
      int notification = 4,
      int chat = 10,
      int? message = 100,
    }) => record.matchesNotification(
      accountSlot: slot,
      accountKey: accountKey,
      groupId: group,
      notificationId: notification,
      chatId: chat,
      messageId: message,
    );

    expect(matches(claim), isTrue);
    expect(matches(claim, slot: 2), isFalse);
    expect(matches(claim, accountKey: 'signed-out-session'), isFalse);
    expect(matches(claim, chat: 11), isFalse);
    expect(matches(claim, message: 101), isFalse);
    expect(matches(claim.copyWith(hasAmbiguousTarget: true)), isFalse);
    final bound = claim.copyWith(notificationGroupId: 3, notificationId: 4);
    expect(matches(bound), isTrue);
    expect(matches(bound, group: 5), isFalse);
    expect(matches(bound, notification: 6), isFalse);
  });

  test(
    'Apple dedup requires a displayed alert for the exact account and message',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-apple-dedup-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final ledger = NotificationDeliveryLedger(directoryOverride: directory);
      NotificationDeliveryRecord record(
        String id, {
        String accountKey = 'current',
        bool presented = true,
        bool ambiguous = false,
      }) => NotificationDeliveryRecord(
        id: NotificationDeliveryLedger.idForPayload(id),
        receiverId: 5,
        accountSlot: 1,
        accountKey: accountKey,
        chatId: 42,
        messageId: 101,
        owner: NotificationPresentationOwner.remoteSystem,
        remoteRequestId: 'native-42',
        status: presented
            ? NotificationDeliveryStatus.presented
            : NotificationDeliveryStatus.received,
        alertAlreadyEmitted: presented,
        hasAmbiguousTarget: ambiguous,
        receivedAt: DateTime.utc(2026, 11, 30),
      );
      final remote = record('remote');
      await ledger.upsert(remote);
      await ledger.upsert(record('unpresented', presented: false));
      await ledger.upsert(record('other-account', accountKey: 'other'));
      await ledger.upsert(record('ambiguous', ambiguous: true));

      // A late foreground callback must not wipe proof of real OS presentation.
      await ledger.upsert(
        remote.copyWith(
          owner: NotificationPresentationOwner.noVisual,
          status: NotificationDeliveryStatus.processing,
          alertAlreadyEmitted: false,
        ),
      );
      final matches = await ledger.deliveredAppleMessages(
        accountSlot: 1,
        accountKey: 'current',
        chatId: 42,
        messageId: 101,
      );
      expect(matches.map((record) => record.id), [remote.id]);
      expect(
        await ledger.deliveredAppleMessages(
          accountSlot: 1,
          accountKey: 'current',
          chatId: 42,
          messageId: null,
        ),
        isEmpty,
      );
      expect(
        await ledger.deliveredAppleMessages(
          accountSlot: 1,
          accountKey: 'current',
          chatId: 42,
          messageId: 102,
        ),
        isEmpty,
      );
    },
  );

  test('a duplicate wake preserves an already presented local alert', () async {
    final directory = await Directory.systemTemp.createTemp('navo-wake-dedup-');
    addTearDown(() => directory.delete(recursive: true));
    final ledger = NotificationDeliveryLedger(directoryOverride: directory);
    final local = NotificationDeliveryRecord(
      id: NotificationDeliveryLedger.idForPayload('local'),
      receiverId: 5,
      accountSlot: 1,
      owner: NotificationPresentationOwner.detailedLocal,
      status: NotificationDeliveryStatus.presented,
      receivedAt: DateTime.utc(2026, 11, 30),
    );
    await ledger.upsert(local);
    await ledger.upsert(
      local.copyWith(
        owner: NotificationPresentationOwner.noVisual,
        status: NotificationDeliveryStatus.received,
      ),
    );
    final record = await ledger.find(local.id);
    expect(record?.owner, NotificationPresentationOwner.detailedLocal);
    expect(record?.status, NotificationDeliveryStatus.presented);
  });

  test(
    'active snapshot retires old history only for its stable account and preserves live routes',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-ledger-reconcile-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final ledger = NotificationDeliveryLedger(directoryOverride: directory);
      for (final name in ['live', 'old', 'other-account']) {
        await ledger.upsert(
          NotificationDeliveryRecord(
            id: NotificationDeliveryLedger.idForPayload(name),
            receiverId: 5,
            accountSlot: 1,
            accountKey: name == 'other-account' ? 'other' : 'current',
            owner: NotificationPresentationOwner.detailedLocal,
            status: NotificationDeliveryStatus.presented,
            receivedAt: DateTime.utc(2025),
            notificationGroupId: 3,
            notificationId: name == 'live' ? 10 : 11,
          ),
        );
      }
      await ledger.retireInactiveNotifications(
        accountSlot: 1,
        accountKey: 'current',
        isActive: (group, id) => id == 10,
        isCurrentAccount: () => true,
      );
      expect(
        (await ledger.find(
          NotificationDeliveryLedger.idForPayload('live'),
        ))!.status,
        NotificationDeliveryStatus.presented,
      );
      expect(
        (await ledger.find(
          NotificationDeliveryLedger.idForPayload('old'),
        ))!.status,
        NotificationDeliveryStatus.removed,
      );
      expect(
        (await ledger.find(
          NotificationDeliveryLedger.idForPayload('other-account'),
        ))!.status,
        NotificationDeliveryStatus.presented,
      );
      await ledger.prune();
      expect(
        await ledger.find(NotificationDeliveryLedger.idForPayload('old')),
        isNull,
      );
      await ledger.retireInactiveNotifications(
        accountSlot: 1,
        accountKey: 'current',
        isActive: (_, _) => false,
        isCurrentAccount: () => false,
      );
      expect(
        (await ledger.find(
          NotificationDeliveryLedger.idForPayload('live'),
        ))!.status,
        NotificationDeliveryStatus.presented,
      );
    },
  );
  test(
    'ledger stores only redacted delivery correlation and binds TD ids',
    () async {
      final directory = await Directory.systemTemp.createTemp('navo-ledger-');
      addTearDown(() => directory.delete(recursive: true));
      final ledger = NotificationDeliveryLedger(directoryOverride: directory);
      final id = NotificationDeliveryLedger.idForPayload(
        '{"p":"encrypted-secret-payload"}',
      );
      final parentId = NotificationDeliveryLedger.idForPayload('parent');
      await ledger.upsert(
        NotificationDeliveryRecord(
          id: id,
          receiverId: 44,
          telegramUserId: 991,
          accountSlot: null,
          owner: NotificationPresentationOwner.remoteSystem,
          status: NotificationDeliveryStatus.received,
          receivedAt: DateTime.utc(2026, 9, 10),
          remoteMessageId: 'fcm-1',
          remoteRequestId: 'apns-request-1',
          remoteTag: 'fcm-tag',
          parentDeliveryId: parentId,
          remotePayloadDigest: 'normalized-digest',
        ),
      );
      await ledger.bindNotification(
        id,
        accountSlot: 2,
        notificationGroupId: 8,
        notificationId: 9,
        chatId: 10,
        messageId: 11,
        threadId: 12,
        directMessagesTopic: true,
        owner: NotificationPresentationOwner.remoteSystem,
        status: NotificationDeliveryStatus.presented,
        systemNotificationId: 99,
        channel: NotificationDeliveryChannel.remoteSystem,
        alertAlreadyEmitted: true,
      );

      final record = await ledger.find(id);
      expect(record?.accountSlot, 2);
      expect(record?.telegramUserId, 991);
      expect(record?.notificationGroupId, 8);
      expect(record?.notificationId, 9);
      expect(record?.systemNotificationId, 99);
      expect(record?.channel, NotificationDeliveryChannel.remoteSystem);
      expect(record?.alertAlreadyEmitted, isTrue);
      expect(record?.remotePayloadDigest, 'normalized-digest');
      expect(record?.remoteTag, 'fcm-tag');
      expect(record?.remoteRequestId, 'apns-request-1');
      expect(record?.parentDeliveryId, parentId);
      expect(record?.threadId, 12);
      expect(record?.directMessagesTopic, isTrue);
      final route = NotificationRouteTarget.fromRecord(record!);
      expect(route.accountSlot, 2);
      expect(route.chatId, 10);
      expect(route.messageId, 11);
      expect(route.threadId, 12);
      expect(route.directMessagesTopic, isTrue);
      final persisted = (await ledger.store.transaction(
        (tx) => tx.read('deliveries', id),
      )).toString();
      expect(persisted, isNot(contains('encrypted-secret-payload')));
    },
  );

  test(
    'presentation is persisted before show and committed after it',
    () async {
      final directory = await Directory.systemTemp.createTemp('navo-ledger-');
      addTearDown(() => directory.delete(recursive: true));
      final ledger = NotificationDeliveryLedger(directoryOverride: directory);
      final id = NotificationDeliveryLedger.idForPayload('generic');
      await ledger.upsert(
        NotificationDeliveryRecord(
          id: id,
          receiverId: 7,
          accountSlot: 1,
          owner: NotificationPresentationOwner.genericLocal,
          status: NotificationDeliveryStatus.received,
          receivedAt: DateTime.utc(2026, 9, 10),
        ),
      );
      final context = PushProcessingContext(ledger: ledger, deliveryId: id);

      await context.beginPresentation(
        owner: NotificationPresentationOwner.genericLocal,
        channel: NotificationDeliveryChannel.pushGeneric,
        systemNotificationId: 71,
      );
      expect(
        (await ledger.find(id))?.status,
        NotificationDeliveryStatus.presenting,
      );

      await context.commitPresentation(alertEmitted: true);
      final presented = await ledger.find(id);
      expect(presented?.status, NotificationDeliveryStatus.presented);
      expect(presented?.alertAlreadyEmitted, isTrue);
      expect(presented?.channel, NotificationDeliveryChannel.pushGeneric);

      await context.beginPresentation(
        owner: NotificationPresentationOwner.detailedLocal,
        channel: NotificationDeliveryChannel.messagesSilent,
        systemNotificationId: 72,
        alertAlreadyEmitted: true,
      );
      await context.commitPresentation();
      final replaced = await ledger.find(id);
      expect(replaced?.owner, NotificationPresentationOwner.detailedLocal);
      expect(replaced?.channel, NotificationDeliveryChannel.messagesSilent);
      expect(replaced?.alertAlreadyEmitted, isTrue);
    },
  );

  test(
    'one remote push with multiple TD notifications is not guessed',
    () async {
      final directory = await Directory.systemTemp.createTemp('navo-ledger-');
      addTearDown(() => directory.delete(recursive: true));
      final ledger = NotificationDeliveryLedger(directoryOverride: directory);
      final id = NotificationDeliveryLedger.idForPayload('multi');
      await ledger.upsert(
        NotificationDeliveryRecord(
          id: id,
          receiverId: 7,
          accountSlot: 1,
          owner: NotificationPresentationOwner.remoteSystem,
          status: NotificationDeliveryStatus.processing,
          receivedAt: DateTime.utc(2026, 9, 10),
        ),
      );
      for (final target in const [(10, 100), (11, 101)]) {
        await ledger.bindNotification(
          id,
          accountSlot: 1,
          notificationGroupId: target.$1,
          notificationId: target.$2,
          chatId: target.$1,
          messageId: target.$2,
          owner: NotificationPresentationOwner.remoteSystem,
          status: NotificationDeliveryStatus.presented,
        );
      }
      expect((await ledger.find(id))?.hasAmbiguousTarget, isTrue);
    },
  );

  test(
    'duplicate processing cannot regress an already presented owner',
    () async {
      final directory = await Directory.systemTemp.createTemp('navo-ledger-');
      addTearDown(() => directory.delete(recursive: true));
      final ledger = NotificationDeliveryLedger(directoryOverride: directory);
      final id = NotificationDeliveryLedger.idForPayload('duplicate');
      final receivedAt = DateTime.utc(2026, 9, 10);
      await ledger.upsert(
        NotificationDeliveryRecord(
          id: id,
          receiverId: 9,
          accountSlot: 1,
          owner: NotificationPresentationOwner.remoteSystem,
          status: NotificationDeliveryStatus.presented,
          receivedAt: receivedAt,
          channel: NotificationDeliveryChannel.remoteSystem,
          alertAlreadyEmitted: true,
        ),
      );
      await ledger.upsert(
        NotificationDeliveryRecord(
          id: id,
          receiverId: 9,
          accountSlot: 1,
          owner: NotificationPresentationOwner.remoteSystem,
          status: NotificationDeliveryStatus.processing,
          receivedAt: receivedAt,
        ),
      );

      final record = await ledger.find(id);
      expect(record?.status, NotificationDeliveryStatus.presented);
      expect(record?.alertAlreadyEmitted, isTrue);
    },
  );

  test('local notification delivery ids include stable account isolation', () {
    final first = NotificationDeliveryLedger.idForNotification(
      accountSlot: 1,
      notificationGroupId: 2,
      notificationId: 3,
    );
    final same = NotificationDeliveryLedger.idForNotification(
      accountSlot: 1,
      notificationGroupId: 2,
      notificationId: 3,
    );
    final otherAccount = NotificationDeliveryLedger.idForNotification(
      accountSlot: 2,
      notificationGroupId: 2,
      notificationId: 3,
    );
    expect(first, same);
    expect(first, isNot(otherAccount));
    expect(first, hasLength(64));
  });

  test(
    'live notifications survive age and volume limits; removed records expire',
    () async {
      final directory = await Directory.systemTemp.createTemp('navo-ledger-');
      addTearDown(() => directory.delete(recursive: true));
      final ledger = NotificationDeliveryLedger(directoryOverride: directory);
      final now = DateTime.utc(2026, 9, 10, 12);
      for (var i = 0; i < 130; i++) {
        await ledger.upsert(
          NotificationDeliveryRecord(
            id: NotificationDeliveryLedger.idForPayload('payload-$i'),
            receiverId: i,
            accountSlot: null,
            owner: NotificationPresentationOwner.noVisual,
            status: NotificationDeliveryStatus.received,
            receivedAt: now.add(Duration(minutes: i)),
          ),
        );
      }
      await ledger.upsert(
        NotificationDeliveryRecord(
          id: NotificationDeliveryLedger.idForPayload('expired'),
          receiverId: 999,
          accountSlot: null,
          owner: NotificationPresentationOwner.noVisual,
          status: NotificationDeliveryStatus.removed,
          receivedAt: now.subtract(const Duration(hours: 25)),
        ),
      );
      await ledger.prune(now: now.add(const Duration(minutes: 130)));
      final records = await ledger.records();
      expect(records.length, 130);
      expect(records.any((record) => record.receiverId == 999), isFalse);
    },
  );
}
