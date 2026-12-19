import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_action_inbox.dart';
import 'package:navo/notifications/notification_controller.dart';
import 'package:navo/notifications/notification_delivery_ledger.dart';
import 'package:navo/notifications/notification_quick_action.dart';
import 'package:navo/notifications/notification_store.dart';
import 'package:navo/notifications/push_device_registrar.dart';

typedef Json = Map<String, dynamic>;

void main() {
  late Directory directory;
  final one = NotificationDeliveryLedger.idForPayload('one');
  final two = NotificationDeliveryLedger.idForPayload('two');
  final apple = NotificationDeliveryLedger.idForPayload('apple');
  final other = NotificationDeliveryLedger.idForPayload('other');
  final next = NotificationDeliveryLedger.idForPayload('next');

  late NotificationStore store;
  late NotificationDeliveryLedger ledger;
  late Json chat;
  late Json message;
  late List<Json> calls;
  late bool current;
  final reply = NotificationQuickAction.parse(replyActionId, '  hello 🔔  ')!;
  final read = NotificationQuickAction.parse(readActionId, null)!;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('navo-quick-');
    store = NotificationStore(directoryOverride: directory);
    ledger = NotificationDeliveryLedger(directoryOverride: directory);
    calls = [];
    current = true;
    chat = {
      '@type': 'chat',
      'id': -42,
      'type': {'@type': 'chatTypeSupergroup', 'is_channel': false},
    };
    message = {
      '@type': 'message',
      'id': 777,
      'chat_id': -42,
      'is_outgoing': false,
    };
  });
  tearDown(() => directory.delete(recursive: true));

  Future<Json> query(Json request) async {
    calls.add(request);
    switch (request['@type']) {
      case 'getMessageLocally':
        return message;
      case 'getChat':
        return chat;
      case 'sendMessage':
        return {'@type': 'message', 'chat_id': -42};
      case 'viewMessages':
        return {'@type': 'ok'};
      default:
        throw StateError('Unexpected command');
    }
  }

  Future<bool> execute(
    NotificationQuickAction action, {
    String key = 'a',
    Future<Json> Function(Json)? handler,
  }) => action.execute(
    accountKey: key,
    chatId: -42,
    messageId: 777,
    current: () => current,
    query: handler ?? query,
    store: store,
  );

  NotificationDeliveryRecord record(
    String id, {
    String key = 'a',
    int messageId = 777,
  }) => NotificationDeliveryRecord(
    id: id,
    accountSlot: 1,
    accountKey: key,
    chatId: -42,
    messageId: messageId,
    notificationGroupId: 22,
    notificationId: 33,
    receiverId: 8,
    owner: NotificationPresentationOwner.noVisual,
    status: NotificationDeliveryStatus.processing,
    receivedAt: DateTime.now().toUtc(),
  );
  Future<bool> claim(String id) =>
      NotificationDeliveryLedger(
        directoryOverride: directory,
      ).claimPresentation(
        id,
        owner: NotificationPresentationOwner.detailedLocal,
        channel: NotificationDeliveryChannel.messages,
        systemId: 12,
      );
  final data = {
    'td_notification': true,
    'target_kind': 'message',
    'delivery_id': one,
    'account_key': 'a',
    'account_slot': 1,
    'chat_id': -42,
    'message_id': 777,
    'notification_group_id': 22,
    'notification_id': 33,
  };

  test('mobile actions use text input and read-only categories', () {
    final android = androidMessageActions(canReply: true);
    expect(android.map((a) => a.id), [replyActionId, readActionId]);
    expect(android.first.inputs, hasLength(1));
    expect(
      android.every((a) => !a.cancelNotification && !a.showsUserInterface),
      isTrue,
    );
    expect(androidMessageActions(canReply: false).single.id, readActionId);
    final ios = {
      for (final c in iosMessageCategories()) c.identifier: c.actions,
    };
    expect(ios['navo.message'], isEmpty);
    expect(ios[readCategory]!.single.identifier, readActionId);
    for (final category in [replyCategory, 'r', 'm', 'gr', 'gm']) {
      expect(ios[category]!.first.buttonTitle, isNotEmpty);
      expect(ios[category]!.last.identifier, readActionId);
    }
    expect(ios['c']!.single.identifier, readActionId);
    expect(
      ios[replyCategory]!.every(
        (a) => a.options.contains(
          DarwinNotificationActionOption.authenticationRequired,
        ),
      ),
      isTrue,
    );
  });
  testWidgets('plugin sends visible inline input and both Apple actions', (
    tester,
  ) async {
    const channel = MethodChannel('dexterous.com/flutter/local_notifications');
    final messenger = tester.binding.defaultBinaryMessenger;
    final requests = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      requests.add(call);
      return call.method == 'initialize' ? true : null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await AndroidFlutterLocalNotificationsPlugin().show(
      id: 1,
      notificationDetails: AndroidNotificationDetails(
        'messages',
        'Messages',
        actions: androidMessageActions(canReply: true),
      ),
    );
    final android =
        requests.single.arguments['platformSpecifics']['actions'] as List;
    expect(android.map((a) => a['id']), [replyActionId, readActionId]);
    expect(
      android.every((a) => a['invisible'] == false && a['title'].isNotEmpty),
      isTrue,
    );
    expect(android.first['inputs'].single['allowFreeFormInput'], isTrue);
    final ios = IOSFlutterLocalNotificationsPlugin();
    await ios.initialize(
      settings: DarwinInitializationSettings(
        notificationCategories: iosMessageCategories(),
      ),
    );
    final categories =
        requests.last.arguments['notificationCategories'] as List;
    for (final replacement in [false, true]) {
      await ios.show(
        id: 1,
        notificationDetails: appleMessageDetails(
          isIOS: true,
          slot: 1,
          groupId: 2,
          replacement: replacement,
          playSound: false,
          actionable: true,
          canReply: true,
        ),
      );
      final category =
          requests.last.arguments['platformSpecifics']['categoryIdentifier'];
      final actions =
          categories.singleWhere((c) => c['identifier'] == category)['actions']
              as List;
      expect(actions.map((a) => a['identifier']), [
        replyActionId,
        readActionId,
      ]);
      expect(actions.first['type'], 'text');
    }
  });

  test(
    'only the exact routed Android fallback can act before a silent upgrade',
    () async {
      await ledger.upsert(record(one));
      await ledger.bindRoute(
        one,
        accountSlot: 1,
        accountKey: 'a',
        notificationGroupId: 22,
        notificationId: 33,
        chatId: -42,
        messageId: 777,
        replyAllowed: true,
      );
      expect(
        await ledger.claimPresentation(
          one,
          owner: NotificationPresentationOwner.genericLocal,
          channel: NotificationDeliveryChannel.pushGeneric,
          systemId: 7,
        ),
        isTrue,
      );
      final routed = (await ledger.find(one))!;
      expect(routed.replyAllowed, isTrue);
      expect(hasRoutedAndroidFallback(routed), isTrue);
      for (final invalid in [
        routed.copyWith(hasAmbiguousTarget: true),
        routed.copyWith(hasAmbiguousChat: true),
        routed.copyWith(hasAmbiguousAccount: true),
        routed.copyWith(messageId: 0),
        routed.copyWith(accountKey: ''),
        routed.copyWith(chatId: 0),
      ]) {
        expect(hasRoutedAndroidFallback(invalid), isFalse);
      }
      Future<NotificationDeliveryRecord?> target(String actionId) =>
          localActionTarget(
            jsonEncode({'push_inbox_id': one, 'action_delivery_id': actionId}),
            ledger: ledger,
          );
      expect(await target(one), isNull);
      await PushProcessingContext(
        ledger: ledger,
        deliveryId: one,
      ).commitPresentation(alertEmitted: true);
      expect(await target(two), isNull);
      expect((await target(one))?.messageId, 777);
      expect(
        await ledger.claimPresentation(
          one,
          owner: NotificationPresentationOwner.detailedLocal,
          channel: NotificationDeliveryChannel.messagesSilent,
          systemId: 12,
          replacement: true,
        ),
        isTrue,
      );
      await PushProcessingContext(
        ledger: ledger,
        deliveryId: one,
      ).commitPresentation(alertEmitted: true);
      expect(await target(one), isNull);
    },
  );
  test('unknown actions and empty or oversized replies are ignored', () {
    for (final text in [null, '  \n', 'x' * 4097]) {
      expect(NotificationQuickAction.parse(replyActionId, text), isNull);
    }
    expect(NotificationQuickAction.parse('unknown', 'hi'), isNull);
  });
  for (final topic in [
    {'@type': 'messageTopicForum', 'forum_topic_id': 55},
    {
      '@type': 'messageTopicDirectMessages',
      'direct_messages_chat_topic_id': 77,
    },
  ]) {
    test(
      'one reply to the verified ${topic['@type']} survives concurrent callbacks',
      () async {
        message['topic_id'] = topic;
        final results = await Future.wait([execute(reply), execute(reply)]);
        expect(results.where((ok) => ok), hasLength(1));
        final sent = calls.singleWhere((c) => c['@type'] == 'sendMessage');
        expect(sent['topic_id'], topic);
        expect(sent['chat_id'], -42);
        expect(sent['reply_to']['message_id'], 777);
        expect(sent['input_message_content']['text']['text'], 'hello 🔔');
        expect(sent['input_message_content']['clear_draft'], false);
        expect(calls.where((c) => c['@type'] == 'viewMessages'), hasLength(1));
        final receipts = await store.transaction(
          (tx) => tx.all('quick_actions'),
        );
        expect(receipts, hasLength(1));
        expect(jsonEncode(receipts), isNot(contains('hello')));
      },
    );
  }
  test(
    'mark read targets only the original message, scoped by session',
    () async {
      expect(await execute(read), isTrue);
      expect(await execute(read), isFalse);
      expect(await execute(read, key: 'b'), isTrue);
      expect(calls.where((c) => c['@type'] == 'sendMessage'), isEmpty);
      expect(calls.where((c) => c['@type'] == 'viewMessages'), hasLength(2));
      expect(calls.last, {
        '@type': 'viewMessages',
        'chat_id': -42,
        'message_ids': [777],
        'source': {'@type': 'messageSourceNotification'},
        'force_read': true,
      });
    },
  );
  test(
    'changed accounts, wrong chat, wrong message and outgoing messages cannot trigger writes',
    () async {
      for (final changed in [
        {'chat_id': 23},
        {'id': 776},
        {'is_outgoing': true},
      ]) {
        final original = message;
        message = {...original, ...changed};
        expect(await execute(reply), isFalse);
        message = original;
      }
      expect(
        await execute(
          reply,
          handler: (request) async {
            if (request['@type'] == 'getChat') current = false;
            return query(request);
          },
        ),
        isFalse,
      );
      expect(
        calls.where(
          (c) => ['sendMessage', 'viewMessages'].contains(c['@type']),
        ),
        isEmpty,
      );
    },
  );
  test('channels, paid and read-only chats do not send', () async {
    for (final restriction in [
      {
        'type': {'@type': 'chatTypeSupergroup', 'is_channel': true},
      },
      {'outgoing_paid_message_star_count': 1},
      {
        'permissions': {'can_send_basic_messages': false},
      },
    ]) {
      final original = chat;
      chat = {...original, ...restriction};
      expect(await execute(reply), isFalse);
      chat = original;
    }
    expect(calls.where((c) => c['@type'] == 'sendMessage'), isEmpty);
  });
  test(
    'uncertain send is never automatically retried or marked read',
    () async {
      await expectLater(
        execute(
          reply,
          handler: (request) async {
            if (request['@type'] == 'sendMessage') throw StateError('timeout');
            return query(request);
          },
        ),
        throwsStateError,
      );
      expect(await execute(reply), isFalse);
      expect(
        calls.where(
          (c) => ['sendMessage', 'viewMessages'].contains(c['@type']),
        ),
        isEmpty,
      );
    },
  );
  test('action requires a matching live delivery and all IDs', () async {
    await ledger.upsert(
      record(one).copyWith(
        owner: NotificationPresentationOwner.detailedLocal,
        status: NotificationDeliveryStatus.presented,
      ),
    );
    Future<NotificationDeliveryRecord?> resolve(Json changes) =>
        localActionTarget(jsonEncode({...data, ...changes}), ledger: ledger);
    expect((await resolve({}))?.id, one);
    for (final field in data.keys) {
      expect(await resolve({field: null}), isNull, reason: field);
    }
    await ledger.update(
      one,
      (r) => r.copyWith(status: NotificationDeliveryStatus.removed),
    );
    expect(await resolve({}), isNull);
    expect(await localActionTarget('bad json', ledger: ledger), isNull);
  });
  test(
    'different transports share a single claim only for the same account and message',
    () async {
      for (final r in [
        record(one),
        record(two),
        record(other, key: 'b'),
        record(next, messageId: 778),
      ]) {
        await ledger.upsert(r);
      }
      final path = directory.path;
      final winners = await Future.wait([
        for (final id in [one, two])
          Isolate.run(
            () => NotificationDeliveryLedger(directoryOverride: Directory(path))
                .claimPresentation(
                  id,
                  owner: NotificationPresentationOwner.detailedLocal,
                  channel: NotificationDeliveryChannel.messages,
                  systemId: id == one ? 12 : 13,
                ),
          ),
      ]);
      expect(winners.where((won) => won), hasLength(1));
      expect(await claim(other), isTrue);
      expect(await claim(next), isTrue);
    },
  );
  test(
    'remote presentation and terminal replay block a late local copy',
    () async {
      final remote = record(apple).copyWith(
        owner: NotificationPresentationOwner.remoteSystem,
        status: NotificationDeliveryStatus.presented,
        alertAlreadyEmitted: true,
        remoteRequestId: 'request',
      );
      await ledger.upsert(remote);
      await ledger.upsert(record(one));
      expect(await claim(one), isFalse);
      await ledger.update(
        apple,
        (r) => r.copyWith(status: NotificationDeliveryStatus.opened),
      );
      await ledger.upsert(remote);
      expect(
        (await ledger.find(apple))?.status,
        NotificationDeliveryStatus.opened,
      );
      expect(await claim(one), isFalse);
    },
  );
  test(
    'a routed fallback blocks another delivery but allows its own silent upgrade',
    () async {
      await ledger.upsert(record(one));
      await ledger.upsert(record(two));
      expect(
        await ledger.claimPresentation(
          one,
          owner: NotificationPresentationOwner.genericLocal,
          channel: NotificationDeliveryChannel.pushGeneric,
          systemId: 7,
        ),
        isTrue,
      );
      expect(await claim(two), isFalse);
      await PushProcessingContext(
        ledger: ledger,
        deliveryId: one,
      ).commitPresentation(alertEmitted: true);
      expect(await claim(two), isFalse);
      expect(
        await ledger.claimPresentation(
          one,
          owner: NotificationPresentationOwner.detailedLocal,
          channel: NotificationDeliveryChannel.messagesSilent,
          systemId: 12,
          replacement: true,
        ),
        isTrue,
      );
    },
  );
  test('conflicting route does not fall back to a plausible payload', () async {
    await ledger.upsert(record(one));
    await ledger.bindRoute(
      one,
      accountSlot: 1,
      accountKey: 'a',
      notificationGroupId: 22,
      notificationId: 33,
      chatId: -42,
      messageId: 778,
    );
    final delivery = await ledger.find(one);
    expect(delivery?.hasAmbiguousTarget, isTrue);
    expect(
      exactPushMessageTarget(
        payloadTarget: const ApplePushTarget(chatId: -42, messageId: 778),
        delivery: delivery,
      ),
      isNull,
    );
  });
  test('dismissal during preflight revokes the right to send', () async {
    final live = record(one).copyWith(
      owner: NotificationPresentationOwner.detailedLocal,
      status: NotificationDeliveryStatus.presented,
    );
    await ledger.upsert(live);
    final sent = await reply.execute(
      accountKey: 'a',
      chatId: -42,
      messageId: 777,
      current: () => true,
      store: store,
      delivery: live,
      query: (request) async {
        if (request['@type'] == 'getChat') {
          await ledger.update(
            one,
            (r) => r.copyWith(status: NotificationDeliveryStatus.removed),
          );
        }
        return query(request);
      },
    );
    expect(sent, isFalse);
    expect(calls.where((c) => c['@type'] == 'sendMessage'), isEmpty);
  });
  test('a transient read failure permits a manual retry', () async {
    expect(
      await execute(
        read,
        handler: (request) async {
          if (request['@type'] == 'viewMessages') throw StateError('offline');
          return query(request);
        },
      ),
      isFalse,
    );
    expect(await execute(read), isTrue);
  });
  test('updated previews coalesce taps, actions never become opens', () async {
    final inbox = NotificationActionInbox(directoryOverride: directory);
    Future<void> enqueue(NotificationResponseType type, Json changes) =>
        inbox.enqueue(
          NotificationResponse(
            notificationResponseType: type,
            payload: jsonEncode({...data, ...changes}),
          ),
        );
    await enqueue(NotificationResponseType.selectedNotificationAction, {});
    expect(await inbox.pending(), isEmpty);
    await enqueue(NotificationResponseType.selectedNotification, {});
    await enqueue(NotificationResponseType.selectedNotification, {
      'push_message': true,
    });
    await enqueue(NotificationResponseType.selectedNotification, {
      'account_key': 'b',
    });
    expect(await inbox.pending(), hasLength(2));
  });
}
