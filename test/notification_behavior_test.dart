import 'dart:io';

import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/android_notification_channels.dart';
import 'package:navo/notifications/notification_artwork.dart';
import 'package:navo/notifications/notification_controller.dart';
import 'package:navo/notifications/notification_delivery_ledger.dart';
import 'package:navo/notifications/notification_delivery_preferences.dart';
import 'package:navo/notifications/notification_open_coordinator.dart';
import 'package:navo/notifications/notification_open_intent.dart';
import 'package:navo/notifications/notification_quick_action.dart';
import 'package:navo/notifications/notification_viewport.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final prefs = NotificationDeliveryPreferences.shared;
  late Directory temp;
  late DateTime now;
  late NotificationDeliveryLedger ledger;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs.initialize(await SharedPreferences.getInstance());
    temp = await Directory.systemTemp.createTemp('navo-behavior');
    now = DateTime.utc(2026);
    ledger = NotificationDeliveryLedger(
      directoryOverride: temp,
      clock: () => now,
    );
  });
  tearDown(() async {
    await temp.delete(recursive: true);
  });

  test(
    'unconfirmed actions show one short-lived notice without saving text',
    () async {
      final coordinator = NotificationOpenCoordinator.forTesting(
        store: ledger.store,
        clock: () => now,
      );
      await coordinator.noteUnconfirmedAction();
      final row = await ledger.store.transaction(
        (tx) => tx.read('action_feedback', 'pending'),
      );
      expect(row, {'received_at': now.toIso8601String()});
      await coordinator.consumeActionFeedback();
      expect(coordinator.transientFeedback.value?.stage, 'action_unconfirmed');
      coordinator.transientFeedback.value = null;
      await coordinator.consumeActionFeedback();
      expect(coordinator.transientFeedback.value, isNull);
      await coordinator.noteUnconfirmedAction();
      now = now.add(const Duration(minutes: 15));
      await coordinator.consumeActionFeedback();
      expect(coordinator.transientFeedback.value, isNull);
    },
  );

  String delivery(int i) =>
      NotificationDeliveryLedger.idForPayload('message-$i');
  Future<NotificationClaim> post(
    int i, {
    String account = 'a',
    int chat = 2,
    int thread = 3,
    bool group = true,
    bool sound = true,
    int album = 0,
    int? message,
  }) async {
    final id = delivery(i);
    await ledger.upsert(
      NotificationDeliveryRecord(
        id: id,
        receiverId: 4,
        accountSlot: 1,
        accountKey: account,
        chatId: chat,
        threadId: thread,
        messageId: message ?? i,
        notificationGroupId: 3,
        notificationId: i,
        replyAllowed: true,
        owner: NotificationPresentationOwner.noVisual,
        status: NotificationDeliveryStatus.received,
        receivedAt: now,
      ),
    );
    return ledger.claimWithAlert(
      id,
      owner: NotificationPresentationOwner.detailedLocal,
      channel: NotificationDeliveryChannel.messages,
      systemId: i,
      groupMessages: group,
      audible: sound,
      albumId: album,
    );
  }

  test(
    'FCM processing alone cannot retire a fallback before detail is posted',
    () async {
      await post(7);
      final pending = (await ledger.find(delivery(7)))!;
      expect(androidFallbackCanRetire(null), isFalse);
      expect(androidFallbackCanRetire(pending), isFalse);
      expect(
        androidFallbackCanRetire(
          pending.copyWith(status: NotificationDeliveryStatus.cancelled),
        ),
        isFalse,
      );
      expect(
        androidFallbackCanRetire(
          pending.copyWith(status: NotificationDeliveryStatus.opened),
        ),
        isTrue,
      );
      final visible = pending.copyWith(
        status: NotificationDeliveryStatus.presented,
      );
      expect(
        androidFallbackCanRetire(
          visible.copyWith(owner: NotificationPresentationOwner.genericLocal),
        ),
        isFalse,
      );
      expect(androidFallbackCanRetire(visible), isTrue);
      expect(
        androidFallbackCanRetire(
          pending.copyWith(status: NotificationDeliveryStatus.removed),
        ),
        isTrue,
      );
    },
  );

  test(
    'delayed cleanup cannot cancel another fallback using the same receiver ID',
    () {
      final newer = ActiveNotification(
        id: 7,
        groupKey: androidGenericNotificationGroup(delivery(2)),
      );
      expect(matchesAndroidFallback(newer, 7, delivery(1)), isFalse);
      expect(matchesAndroidFallback(newer, 7, delivery(2)), isTrue);
      expect(matchesAndroidFallback(newer, 9, delivery(2)), isFalse);
      expect(
        matchesAndroidFallback(
          ActiveNotification(id: 7, groupKey: newer.groupKey, tag: 'remote'),
          7,
          delivery(2),
        ),
        isFalse,
      );
    },
  );

  test(
    'late native success survives shutdown but cannot revive a read message',
    () async {
      for (final id in [1, 2]) {
        await post(id);
        final context = PushProcessingContext(
          ledger: ledger,
          deliveryId: delivery(id),
        );
        if (id == 2) await context.remove();
        await context.commitPresentation(alertEmitted: true);
        final saved = await ledger.find(delivery(id));
        expect(
          saved!.status,
          id == 1
              ? NotificationDeliveryStatus.presented
              : NotificationDeliveryStatus.removed,
        );
      }
    },
  );

  test(
    'missing message identity cannot clear remote alerts across a chat',
    () async {
      await post(11);
      await post(12);
      expect(
        await ledger.forTarget(accountSlot: 1, chatId: 2, messageId: null),
        isEmpty,
      );
      expect(
        (await ledger.forTarget(
          accountSlot: 1,
          chatId: 2,
          messageId: 12,
        )).single.id,
        delivery(12),
      );
    },
  );

  test(
    'burst throttling is isolated by account, peer and topic, without extending the window',
    () async {
      expect(await post(1), NotificationClaim.normal);
      now = now.add(const Duration(milliseconds: 2900));
      expect(await post(2), NotificationClaim.quiet);
      expect(await post(3, account: 'b'), NotificationClaim.normal);
      expect(await post(4, chat: 5), NotificationClaim.normal);
      expect(await post(5, thread: 8), NotificationClaim.normal);
      expect(await post(6, group: false), NotificationClaim.normal);
      now = now.add(const Duration(milliseconds: 100));
      expect(await post(7), NotificationClaim.normal);
      expect(await post(8, message: 7), NotificationClaim.denied);
    },
  );
  test('only one alert wins when local and push deliveries race', () async {
    final claims = await Future.wait([for (int i = 1; i <= 10; i++) post(i)]);
    expect(claims.where((c) => c == NotificationClaim.normal), hasLength(1));
    expect(claims.where((c) => c == NotificationClaim.quiet), hasLength(9));
  });
  test(
    'silent messages and failed OS presentations do not spend the next alert',
    () async {
      await post(1, sound: false);
      expect(await post(2), NotificationClaim.normal);
      await PushProcessingContext(
        ledger: ledger,
        deliveryId: delivery(2),
      ).fail('show');
      expect(await post(3), NotificationClaim.normal);
    },
  );
  test('album rolls over the sound window without a second alert', () async {
    expect(await post(1, album: 7), NotificationClaim.normal);
    now = now.add(const Duration(seconds: 5));
    expect(await post(2, album: 7), NotificationClaim.quiet);
    expect(await post(3, album: 8), NotificationClaim.normal);
  });
  Map<String, dynamic> entry(int id, {int? topic}) => {
    'type': {
      '@type': 'notificationTypeNewMessage',
      'message': {
        'id': id,
        'media_album_id': '52',
        if (topic != null)
          'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': topic},
      },
    },
  };
  test('only the latest album entry per topic in one delta is presented', () {
    expect(
      latestAlbumNotifications(
        [1, 2, 3],
        {1: entry(1), 2: entry(2, topic: 2), 3: entry(3)},
      ),
      {1},
    );
  });
  test('read cutoff excludes other topics and newer incoming messages', () {
    final matches = notificationRetirementFilter({
      '@type': 'updateChatReadInbox',
      'last_read_inbox_message_id': 7,
    })!;
    expect(matches(entry(7)), isTrue);
    expect(matches(entry(8)), isFalse);
    expect(matches(entry(3, topic: 1)), isFalse);
    final deletion = {
      '@type': 'updateDeleteMessages',
      'message_ids': [3],
      'is_permanent': true,
    };
    expect(
      notificationRetirementFilter({...deletion, 'from_cache': true}),
      isNull,
    );
    expect(notificationRetirementFilter(deletion)!(entry(3, topic: 1)), isTrue);
    expect(notificationRetirementFilter(deletion)!(entry(4)), isFalse);
  });
  test(
    'reading history does not suppress new messages or change tap routing',
    () {
      final viewport = NotificationViewport(
        slot: 1,
        chatId: 2,
        threadId: () => 3,
        visible: () => true,
        ready: () => true,
        seesMessage: (id) => id == 8,
        cancel: () {},
        locate: (_) async => NotificationOpenResult.landedExactly,
      );
      NotificationViewports.register(viewport);
      addTearDown(() => NotificationViewports.unregister(viewport));
      expect(NotificationViewports.seesIncoming(1, 2, 3, 8), isTrue);
      expect(NotificationViewports.seesIncoming(1, 2, 3, 9), isFalse);
      expect(NotificationViewports.seesIncoming(1, 2, 4, 8), isFalse);
      expect(NotificationViewports.visible(1, 2, 3), viewport);
    },
  );
  test('group keys survive topic changes and ungrouped delivery', () {
    final key = androidDetailedNotificationGroup(
      2,
      7,
      threadId: 4,
      notificationId: 10,
    );
    expect(androidDetailedNotificationSlot(key), 2);
    expect(androidDetailedGroupMatches(key, 2, 7), isTrue);
    expect(androidDetailedGroupMatches(key, 2, 70), isFalse);
    expect(androidDetailedGroupMatches('navo.2.7', 2, 7), isTrue);
  });
  test(
    'iOS local only remains usable when the app can process background updates',
    () {
      expect(
        localNotificationPresentationAllowed(
          isAndroid: false,
          isIOS: true,
          isMacOS: false,
          isWindows: false,
          appResumed: false,
          mainWindowVisibleAndKey: false,
          remoteDeliveryOperational: false,
        ),
        isTrue,
      );
    },
  );
  test(
    'device options persist independently and gate Apple and Android actions',
    () async {
      await prefs.setOption(NotificationOption.reply, false);
      prefs.initialize(await SharedPreferences.getInstance());
      expect(androidMessageActions(canReply: true).single.id, readActionId);
      expect(
        iosMessageCategories()
            .firstWhere((c) => c.identifier == 'gm')
            .actions
            .single
            .identifier,
        readActionId,
      );
      await prefs.setOption(NotificationOption.read, false);
      expect(androidMessageActions(canReply: true), isEmpty);
      expect(
        iosMessageCategories().firstWhere((c) => c.identifier == 'c').actions,
        isEmpty,
      );
      expect(prefs.allows(NotificationOption.media), isTrue);
      expect(prefs.localAlertsEnabled && prefs.remotePushEnabled, isTrue);
    },
  );
  test(
    'Windows routes only a live action, never the visible conversation or a stale toast',
    () async {
      await post(1);
      await PushProcessingContext(
        ledger: ledger,
        deliveryId: delivery(1),
      ).commitPresentation(alertEmitted: true);
      final buttons = windowsMessageActions(
        deliveryId: delivery(1),
        canReply: true,
        canRead: true,
      );
      expect(buttons.inputs.single.id, windowsReplyInput);
      var calls = 0;
      Future<bool?> tap(String payload) => handleWindowsMessageAction(
        NotificationResponse(
          notificationResponseType:
              NotificationResponseType.selectedNotificationAction,
          payload: payload,
          data: const {windowsReplyInput: 'hello'},
        ),
        ledger: ledger,
        run: (record, action) async {
          expect(record.messageId, 1);
          expect(action.text, 'hello');
          calls++;
          return true;
        },
      );
      expect(await tap(buttons.actions.first.arguments), isTrue);
      expect(await tap('{"td_notification":true}'), isNull);
      expect(await tap('navo.reply:bad'), isFalse);
      await ledger.update(
        delivery(1),
        (r) => r.copyWith(status: NotificationDeliveryStatus.removed),
      );
      expect(await tap(buttons.actions.first.arguments), isFalse);
      expect(calls, 1);
    },
  );
  test(
    'attachments use a disposable copy, never hidden or self-destruct media',
    () async {
      final file = await File('${temp.path}/thumb.jpg').writeAsBytes([1, 2]);
      final chat = {
        'photo': {
          'small': {
            'local': {'is_downloading_completed': true, 'path': file.path},
          },
        },
      };
      expect(
        await cachedNotificationArtwork(
          chat: chat,
          message: null,
          preview: false,
        ),
        isNull,
      );
      expect(
        await cachedNotificationArtwork(
          chat: chat,
          message: {'self_destruct_type': {}},
          preview: true,
        ),
        isNull,
      );
      final image = await cachedNotificationArtwork(
        chat: chat,
        message: null,
        preview: true,
      );
      expect(image, file.path);
      final copy = await copyNotificationAttachment(image);
      expect(copy!.path, isNot(file.path));
      await removeNotificationAttachment(copy.parent);
      expect(await file.exists(), isTrue);
    },
  );
}
