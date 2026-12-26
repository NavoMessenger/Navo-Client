import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/android_push_inbox.dart';
import 'package:navo/notifications/firebase_push_background.dart';
import 'package:navo/notifications/notification_delivery_ledger.dart';

void main() {
  late Directory directory;
  late AndroidPushInbox inbox;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('navo-push-inbox-');
    inbox = AndroidPushInbox(directoryOverride: directory);
  });

  tearDown(() async {
    if (await directory.exists()) await directory.delete(recursive: true);
  });

  test(
    'FCM confirmation upgrades an earlier data-only wake and survives replay',
    () async {
      const payload = '{"p":"wake"}';
      await inbox.enqueue(payload, receiverId: 7);
      await inbox.enqueue(
        payload,
        receiverId: 7,
        systemPresented: true,
        remoteMessageId: 'fcm-7',
      );
      final item = await inbox.enqueue(payload, receiverId: 7);
      expect(item.systemPresented, isTrue);
      expect(item.remoteMessageId, 'fcm-7');
      expect(
        mayPresentGenericNotificationForTesting(item: item, delivery: null),
        isFalse,
      );
      expect((await inbox.pending()).single.systemPresented, isTrue);
    },
  );

  test('one file per payload deduplicates and retains opened state', () async {
    final first = await inbox.enqueue(
      '{"p":"encrypted"}',
      receiverId: 17,
      systemPresented: true,
      remoteMessageId: 'fcm-17',
    );
    final duplicate = await inbox.enqueue(
      '{"p":"encrypted"}',
      receiverId: 17,
      opened: true,
    );

    expect(duplicate.id, first.id);
    expect(duplicate.opened, isTrue);
    final pending = await inbox.pending();
    expect(pending, hasLength(1));
    expect(pending.single.receiverId, 17);
    expect(pending.single.opened, isTrue);
    expect(pending.single.systemPresented, isTrue);
    expect(pending.single.remoteMessageId, 'fcm-17');
    await inbox.markGenericShown(first.id);
    expect((await inbox.find(first.id))?.genericShown, isTrue);
    expect(
      (await inbox.find(first.id))?.genericPresentation,
      AndroidGenericPresentation.presented,
    );
  });

  test(
    'generic presenting state survives a crash before show commits',
    () async {
      final item = await inbox.enqueue('{"p":"crash-window"}', receiverId: 9);
      await inbox.markGenericPresenting(item.id);

      final restored = await inbox.find(item.id);
      expect(
        restored?.genericPresentation,
        AndroidGenericPresentation.presenting,
      );
      expect(restored?.genericMayBeShown, isTrue);
      expect(restored?.genericShown, isFalse);
    },
  );

  test('duplicate generic delivery cannot present or alert again', () {
    final item = AndroidPushInboxItem(
      id: 'a' * 64,
      payload: '{"p":"encrypted"}',
      receiverId: 42,
      receivedAt: DateTime.utc(2026),
      opened: false,
      genericShown: true,
      genericPresentation: AndroidGenericPresentation.presented,
    );
    final delivery = NotificationDeliveryRecord(
      id: item.id,
      receiverId: item.receiverId,
      accountSlot: 0,
      owner: NotificationPresentationOwner.genericLocal,
      status: NotificationDeliveryStatus.presented,
      receivedAt: item.receivedAt,
      channel: NotificationDeliveryChannel.pushGeneric,
      alertAlreadyEmitted: true,
    );

    expect(
      mayPresentGenericNotificationForTesting(item: item, delivery: delivery),
      isFalse,
    );
  });

  test('prunes expired items and keeps only the newest 32', () async {
    final now = DateTime.utc(2026, 9, 9, 12);
    await inbox.enqueue(
      '{"p":"expired"}',
      receiverId: 1,
      receivedAt: now.subtract(const Duration(hours: 25)),
    );
    for (var index = 0; index < 35; index++) {
      await inbox.enqueue(
        '{"p":"$index"}',
        receiverId: index,
        receivedAt: now.add(Duration(seconds: index)),
      );
    }

    final pending = await inbox.pending(
      now: now.add(const Duration(minutes: 1)),
    );
    expect(pending, hasLength(androidPushInboxLimit));
    expect(pending.any((item) => item.payload.contains('expired')), isFalse);
    expect(pending.first.payload, contains('3'));
    expect(pending.last.payload, contains('34'));
  });

  test('rejects unsafe inbox identifiers', () async {
    expect(await inbox.find('../payload'), isNull);
    await inbox.remove('../payload');
    expect(await directory.list().toList(), isEmpty);
  });
}
