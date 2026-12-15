import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_delivery_ledger.dart';

void main() {
  late NotificationDeliveryLedger ledger;
  final now = DateTime.utc(2026, 12, 15);

  setUp(() async {
    final dir = await Directory.systemTemp.createTemp('navo-discovery-alerts-');
    addTearDown(() => dir.delete(recursive: true));
    ledger = NotificationDeliveryLedger(
      directoryOverride: dir,
      clock: () => now,
    );
  });

  Future<String> ordinary(
    int message, {
    String key = 'a',
    int chat = -5,
    NotificationPresentationOwner owner =
        NotificationPresentationOwner.detailedLocal,
    NotificationDeliveryStatus status = NotificationDeliveryStatus.processing,
    bool ambiguous = false,
  }) async {
    final id = NotificationDeliveryLedger.idForPayload(
      'ordinary:$key:$chat:$message',
    );
    await ledger.upsert(
      NotificationDeliveryRecord(
        id: id,
        receiverId: 0,
        accountSlot: 0,
        accountKey: key,
        chatId: chat,
        messageId: message,
        owner: owner,
        status: status,
        receivedAt: now,
        hasAmbiguousTarget: ambiguous,
      ),
    );
    return id;
  }

  Future<({String id, int systemId, int count})?> discover(
    List<(int, int)> targets, {
    bool current = true,
    String key = 'a',
    int slot = 0,
  }) => ledger.claimDiscovery(
    accountSlot: slot,
    accountKey: key,
    targets: targets,
    isCurrent: () => current,
  );

  Future<bool> present(String id, {bool generic = false}) =>
      ledger.claimPresentation(
        id,
        owner: generic
            ? NotificationPresentationOwner.genericLocal
            : NotificationPresentationOwner.detailedLocal,
        channel: generic
            ? NotificationDeliveryChannel.pushGeneric
            : NotificationDeliveryChannel.messages,
        systemId: 101,
      );

  test(
    'summary excludes displayed, dismissed, opened and pending visuals but allows muted messages',
    () async {
      await ordinary(1, status: NotificationDeliveryStatus.presented);
      await ordinary(2, status: NotificationDeliveryStatus.removed);
      await ordinary(3, status: NotificationDeliveryStatus.opened);
      await ordinary(
        4,
        owner: NotificationPresentationOwner.genericLocal,
        status: NotificationDeliveryStatus.presenting,
      );
      await ordinary(
        5,
        owner: NotificationPresentationOwner.remoteSystem,
        status: NotificationDeliveryStatus.presented,
      );
      await ordinary(
        6,
        owner: NotificationPresentationOwner.noVisual,
        status: NotificationDeliveryStatus.presented,
      );
      await ordinary(
        7,
        status: NotificationDeliveryStatus.presented,
        ambiguous: true,
      );
      final targets = [
        for (int i = 1; i <= 7; i++) (-5, i),
        (-5, 6),
        (-6, 1),
        (0, 2),
        (-1, 0),
      ];
      final summary = await discover(targets);
      expect(summary?.count, 3);
      final record = (await ledger.find(summary!.id))!;
      expect(record.channel, NotificationDeliveryChannel.discovery);
      expect(record.chatId, isNull);
      expect(record.messageId, isNull);
      expect(record.notificationGroupId, isNull);
      expect(record.systemNotificationId, summary.systemId);
      expect(await discover(targets), isNull);
    },
  );

  test(
    'summary suppresses later exact local and generic claims without affecting unrelated chats',
    () async {
      final summary = (await discover([(-5, 1), (-5, 2)]))!;
      await PushProcessingContext(
        ledger: ledger,
        deliveryId: summary.id,
      ).commitPresentation(alertEmitted: true);
      expect(await present(await ordinary(1)), isFalse);
      expect(await present(await ordinary(2), generic: true), isFalse);
      expect(await present(await ordinary(1, chat: -6)), isTrue);
      expect(await present(await ordinary(1, key: 'new-session')), isTrue);
    },
  );

  test(
    'stale sessions cannot claim, and slot reuse cannot inherit a claim',
    () async {
      const target = [(-5, 1)];
      expect(await discover(target, current: false), isNull);
      expect(await discover(target, key: ''), isNull);
      expect(await ledger.records(), isEmpty);
      expect(await discover(target), isNotNull);
      expect(await discover(target, key: 'b'), isNotNull);
      expect(await discover(target, slot: 1), isNotNull);
    },
  );

  test(
    'database arbitrates concurrent discovery and ordinary presentation',
    () async {
      final id = await ordinary(1);
      final wins = await Future.wait([
        present(id),
        discover([(-5, 1)]).then((value) => value != null),
        discover([(-5, 1)]).then((value) => value != null),
      ]);
      expect(wins.where((e) => e), hasLength(1));
    },
  );

  test(
    'failed presentation releases claims and expired summaries are pruned',
    () async {
      final failed = (await discover([(-5, 1)]))!;
      await ledger.update(
        failed.id,
        (r) => r.copyWith(status: NotificationDeliveryStatus.cancelled),
      );
      expect(await present(await ordinary(1)), isTrue);
      final summary = (await discover([(-5, 2)]))!;
      await PushProcessingContext(
        ledger: ledger,
        deliveryId: summary.id,
      ).commitPresentation(alertEmitted: true);
      await ledger.prune(now: now.add(const Duration(hours: 25)));
      expect(await ledger.find(summary.id), isNull);
      expect(
        await ledger.store.transaction((tx) => tx.all('discovery_claims')),
        isEmpty,
      );
      expect(await present(await ordinary(2)), isTrue);
    },
  );
}
