import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/live_location_controls.dart';
import 'package:navo/chat/live_location_device.dart';
import 'package:navo/chat/live_location_service.dart';
import 'package:navo/chat/live_location_strings.dart';
import 'package:navo/chat/live_location_tracker.dart';
import 'package:navo/tdlib/json_helpers.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Device implements LiveLocationDevice {
  LiveLocationAccess access = LiveLocationAccess.granted;
  final fixes = StreamController<LiveLocationFix>.broadcast(sync: true);
  @override
  Future<LiveLocationAccess> check() async =>
      guard?.future ?? Future.value(access);
  Completer<LiveLocationAccess>? guard;
  Future<void> close() => fixes.close();
  @override
  Future<LiveLocationFix> current() async => const LiveLocationFix(1, 2, 3);
  @override
  Stream<LiveLocationFix> watch() => fixes.stream;
}

TdObject live(int chat, int id, int remaining, {int period = 3600}) => {
  '@type': 'message',
  'chat_id': chat,
  'id': id,
  'is_outgoing': true,
  'content': {
    '@type': 'messageLiveLocation',
    'expires_in': remaining,
    'location': {
      '@type': 'liveLocation',
      'live_period': period,
      'heading': 0,
      'proximity_alert_radius': 0,
      'location': {'@type': 'location', 'latitude': 12.0, 'longitude': 34.0},
    },
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late TdClient td;
  late _Device device;
  late LiveLocationService service;
  late DateTime now;
  late int loginDate;
  late List<(int, TdObject)> edits;
  late bool failStops;
  late int sent;
  late bool sending;
  Completer<TdObject>? initialMessage;
  void event(TdObject update, [int cid = 10]) =>
      td.applyUpdateForTesting({'@client_id': cid, ...update});
  void connection(bool online) => event({
    '@type': 'updateConnectionState',
    'state': {
      '@type': online
          ? 'connectionStateReady'
          : 'connectionStateWaitingForNetwork',
    },
  });
  void active(List<TdObject> messages) => event({
    '@type': 'updateActiveLiveLocationMessages',
    'messages': messages,
  });
  Future<void> settle() async {
    for (var i = 0; i < 5; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> start() async {
    td = TdClient.forTesting(
      clients: {0: 10, 1: 20},
      query: (req, cid) async {
        switch (req.type) {
          case 'getMe':
            return {'@type': 'user', 'id': cid * 10};
          case 'getActiveSessions':
            return {
              'sessions': [
                {'is_current': true, 'id': '0', 'log_in_date': loginDate},
              ],
            };
          case 'getMessage':
            return initialMessage?.future ??
                Future.value(
                  live(req.int64('chat_id')!, req.int64('message_id')!, 3400),
                );
          case 'sendMessage':
            expect(cid, 10);
            final content = req.obj('input_message_content')!;
            expect(content.type, 'inputMessageLiveLocation');
            expect(content.obj('location')!.integer('live_period'), 3600);
            expect(
              content.obj('location')!.obj('location')!.dbl('latitude'),
              1,
            );
            return {
              ...live(req.int64('chat_id')!, ++sent, 3600),
              if (sending)
                'sending_state': {'@type': 'messageSendingStatePending'},
            };
          case 'deleteMessages':
            edits.add((cid, req));
            return {'@type': 'ok'};
          case 'editMessageLiveLocation':
            edits.add((cid, req));
            final loc = req.obj('location');
            if (loc == null && failStops) throw TimeoutException('offline');
            final period = loc?.integer('live_period') ?? 0;
            return live(
              req.int64('chat_id')!,
              req.int64('message_id')!,
              period,
              period: period,
            );
          case 'logOut':
            return {'@type': 'ok'};
          default:
            throw StateError('Unexpected ${req.type}');
        }
      },
    );
    device = _Device();
    service = LiveLocationService(td, device, now: () => now)..start(prefs);
    event({
      '@type': 'updateAuthorizationState',
      'authorization_state': {'@type': 'authorizationStateReady'},
    });
    connection(true);
    await settle();
  }

  Future<void> share(int chat) async {
    expect(
      await service.send(
        slot: 0,
        clientId: 10,
        userId: 100,
        chatId: chat,
        seconds: 3600,
        buildRequest: (content) => {
          '@type': 'sendMessage',
          'chat_id': chat,
          'input_message_content': content,
        },
      ),
      isTrue,
    );
    await settle();
  }

  Future<void> shutdown() async {
    service.close();
    await device.close();
    await settle();
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    now = DateTime.utc(2026);
    loginDate = 111;
    edits = [];
    failStops = false;
    sent = 0;
    sending = false;
    initialMessage = null;
    await start();
  });
  tearDown(shutdown);

  test(
    'same message, original client and absolute deadline across switches',
    () async {
      await share(901);
      await share(902);
      active([live(901, 1, 3600), live(902, 2, 3600)]);
      await settle();
      now = now.add(const Duration(minutes: 10));
      td.activateForTesting(1);
      expect(service.shares.first.remaining(now), 3000);
      await service.stop(service.shares.first);
      expect(edits.single.$1, 10);
      expect(edits.single.$2.obj('location'), isNull);
      expect(edits.single.$2['chat_id'], 901);
      device.fixes.add(const LiveLocationFix(4, 5, 6));
      await settle();
      expect(edits.last.$1, 10);
      expect(edits.last.$2['chat_id'], 902);
      expect(edits.last.$2.obj('location')!.obj('location')!['latitude'], 4.0);
      expect(service.shares.single.remaining(now), 3000);
      expect(device.fixes.hasListener, isTrue);
      await service.stop(service.shares.single);
      await settle();
      expect(device.fixes.hasListener, isFalse);
    },
  );
  test(
    'offline stop survives restart, retry sends only null and cannot resurrect',
    () async {
      await share(901);
      connection(false);
      await settle();
      await service.stop(service.shares.single);
      expect(service.shares.single.pendingStop, isTrue);
      expect(device.fixes.hasListener, isFalse);
      expect(edits, isEmpty);
      await shutdown();
      failStops = true;
      await start();
      active([live(901, 1, 3500)]);
      await settle();
      expect(service.shares.single.pendingStop, isTrue);
      expect(device.fixes.hasListener, isFalse);
      failStops = false;
      connection(false);
      connection(true);
      await settle();
      active([live(901, 1, 3480)]);
      await settle();
      expect(service.shares, isEmpty);
      expect(edits, isNotEmpty);
      expect(
        edits.every((e) => e.$1 == 10 && e.$2['location'] == null),
        isTrue,
      );
    },
  );
  test(
    'a fresh authorization for the same user and slot never inherits an old share',
    () async {
      await share(901);
      await shutdown();
      loginDate++;
      await start();
      active([live(901, 1, 3590)]);
      await settle();
      expect(service.shares, isEmpty);
      expect(device.fixes.hasListener, isFalse);
      expect(edits, isEmpty);
    },
  );
  test(
    'restart requires active list, retains original end, and expires without a TD update',
    () async {
      await share(901);
      await shutdown();
      now = now.add(const Duration(minutes: 10));
      await start();
      expect(device.fixes.hasListener, isFalse);
      active([live(901, 1, 3600)]);
      await settle();
      expect(service.shares.single.remaining(now), 3000);
      expect(device.fixes.hasListener, isTrue);
      now = now.add(const Duration(minutes: 50));
      device.fixes.add(const LiveLocationFix(2, 3, 4));
      await settle();
      expect(service.shares, isEmpty);
      expect(device.fixes.hasListener, isFalse);
      expect(edits, isEmpty);
    },
  );
  test('permission revocation stops and releases the device', () async {
    await share(901);
    device.access = LiveLocationAccess.revoked;
    device.fixes.add(const LiveLocationFix(1, 2, 3));
    await settle();
    expect(edits.single.$2['location'], isNull);
    expect(device.fixes.hasListener, isFalse);
    expect(service.shares, isEmpty);
  });
  test(
    'logging out stops before logOut and remote logout cancels immediately',
    () async {
      await share(901);
      await td.queryTo({'@type': 'logOut'}, 10);
      expect(edits.single.$2['location'], isNull);
      expect(service.shares, isEmpty);
      await share(902);
      event({
        '@type': 'updateAuthorizationState',
        'authorization_state': {'@type': 'authorizationStateLoggingOut'},
      });
      await settle();
      expect(service.shares, isEmpty);
      expect(device.fixes.hasListener, isFalse);
    },
  );
  test(
    'extension uses the total live period and preserves message identity',
    () async {
      await share(901);
      now = now.add(const Duration(minutes: 10));
      expect(await service.extend(service.shares.single, 900), isTrue);
      expect(edits.single.$2.obj('location')!['live_period'], 4500);
      expect(edits.single.$2['message_id'], 1);
      expect(service.shares.single.remaining(now), 3900);
    },
  );
  test(
    'receiver understands nested liveLocation, expiry and static location',
    () {
      final content = live(901, 1, 61).obj('content')!;
      final model = TDParse.locationAttachment(content)!;
      expect(model.isLive, isTrue);
      expect(model.remainingAt(DateTime.now()), inInclusiveRange(60, 61));
      expect(model.latitude, 12);
      expect(
        TDParse.locationAttachment({
          ...content,
          'expires_in': 0,
        })!.remainingAt(DateTime.now()),
        0,
      );
      expect(
        TDParse.locationAttachment({
          '@type': 'messageLocation',
          'location': content.obj('location')!['location'],
        })!.isLive,
        isFalse,
      );
    },
  );

  test(
    'stopping offline cancels a queued first fix on the original client',
    () async {
      sending = true;
      await share(901);
      connection(false);
      await settle();
      await service.stop(service.shares.single);
      expect(edits.single.$1, 10);
      expect(edits.single.$2.type, 'deleteMessages');
      expect(edits.single.$2['message_ids'], [1]);
      expect(service.shares, isEmpty);
    },
  );
  test('offline expiry also cancels queued first fix', () async {
    sending = true;
    await share(901);
    connection(false);
    now = now.add(const Duration(hours: 2));
    service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await settle();
    expect(edits.single.$2.type, 'deleteMessages');
    expect(service.shares, isEmpty);
  });
  test('offline stop retries a failed journal write before restart', () async {
    await share(901);
    connection(false);
    await settle();
    int writes = 0;
    service.persistForTesting = (key, data) async =>
        ++writes == 1 ? false : prefs.setStringList(key, data);
    await service.stop(service.shares.single);
    expect(service.saveFailed, isTrue);
    service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await settle();
    expect(service.saveFailed, isFalse);
    expect(
      prefs.getStringList('navo.liveLocation.v1')!.single,
      contains('"stop":true'),
    );
    expect(device.fixes.hasListener, isFalse);
  });
  test(
    'a temporary ID from before restart cannot own another message',
    () async {
      sending = true;
      await share(901);
      await shutdown();
      await start();
      event({
        '@type': 'updateMessageSendSucceeded',
        'old_message_id': 1,
        'message': live(901, 77, 3600),
      });
      await settle();
      expect(service.shares, isEmpty);
      expect(edits, isEmpty);
      expect(device.fixes.hasListener, isFalse);
    },
  );
  test('remote extension cannot enlarge this device consent', () async {
    await share(901);
    now = now.add(const Duration(minutes: 10));
    active([
      live(901, 1, MessageLocation.forever, period: MessageLocation.forever),
    ]);
    await settle();
    expect(service.shares.single.remaining(now), 3000);
    expect(service.shares.single.infinite, isFalse);
    now = now.add(const Duration(minutes: 50));
    service.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await settle();
    expect(service.shares, isEmpty);
    expect(device.fixes.hasListener, isFalse);
  });
  test(
    'pending message waits for final ID and ignores duplicate or expired active snapshots',
    () async {
      sending = true;
      await share(901);
      expect(device.fixes.hasListener, isTrue);
      expect(edits, isEmpty);
      active([live(901, 999, 3600)]);
      event({
        '@type': 'updateMessageSendSucceeded',
        'old_message_id': 1,
        'message': live(901, 999, 3599),
      });
      await settle();
      expect(service.shares.single.messageId, 999);
      expect(device.fixes.hasListener, isTrue);
      active([]);
      active([live(901, 999, 3598)]);
      await settle();
      expect(service.shares, isEmpty);
      expect(device.fixes.hasListener, isFalse);
    },
  );

  test('a callback waiting on permission cannot send after a stop', () async {
    await share(901);
    device.guard = Completer();
    device.fixes.add(const LiveLocationFix(55, 66, 7));
    await service.stop(service.shares.single);
    device.guard!.complete(LiveLocationAccess.granted);
    await settle();
    expect(edits.single.$2['location'], isNull);
    expect(device.fixes.hasListener, isFalse);
  });

  test(
    'removing the slot revokes the local grant before its client closes',
    () async {
      await share(901);
      td.onLocationSlotRemoved!(0);
      active([live(901, 1, 3599)]);
      await settle();
      expect(service.shares, isEmpty);
      expect(device.fixes.hasListener, isFalse);
      expect(edits, isEmpty);
    },
  );

  test('detail follows final ID only for the bound client and chat', () async {
    final tracker = LiveLocationTracker(
      td,
      TDParse.locationAttachment(live(901, 1, 600).obj('content'))!,
      slot: 0,
      chatId: 901,
      messageId: 1,
    )..start();
    addTearDown(tracker.dispose);
    void result(int chat, int id, int cid) => event({
      '@type': 'updateMessageSendSucceeded',
      'old_message_id': 1,
      'message': live(chat, id, 500),
    }, cid);
    result(901, 88, 20);
    result(902, 77, 10);
    await settle();
    expect(tracker.messageId, 1);
    result(901, 42, 10);
    await settle();
    expect(tracker.messageId, 42);
    event({
      '@type': 'updateMessageContent',
      'chat_id': 901,
      'message_id': 42,
      'new_content': live(901, 42, 0).obj('content'),
    });
    await settle();
    expect(tracker.remaining, 0);
  });

  test(
    'marker follows exact message only and ignores late initial snapshot after drag',
    () async {
      initialMessage = Completer();
      final tracker = LiveLocationTracker(
        td,
        TDParse.locationAttachment(live(901, 1, 650).obj('content'))!,
        slot: 0,
        chatId: 901,
        messageId: 1,
      )..start();
      addTearDown(tracker.dispose);
      tracker.following = false;
      void update(int chat, int id, double lat, int left, [int cid = 10]) {
        final content = live(chat, id, left).obj('content')!;
        content.obj('location')!.obj('location')!['latitude'] = lat;
        event({
          '@type': 'updateMessageContent',
          'chat_id': chat,
          'message_id': id,
          'new_content': content,
        }, cid);
      }

      update(901, 1, 42, 99);
      update(901, 1, 43, 95, 20);
      update(902, 1, 44, 94);
      update(901, 2, 45, 93);
      await settle();
      initialMessage!.complete(live(901, 1, 600));
      await settle();
      expect(tracker.location.latitude, 42);
      expect(tracker.remaining, inInclusiveRange(98, 99));
      expect(tracker.following, isFalse);
      update(901, 1, 46, 0);
      await settle();
      expect(tracker.remaining, 0);
    },
  );

  test('fresh and stale Windows timestamps are interpreted in seconds', () {
    final raw = DateTime.fromMillisecondsSinceEpoch(
      now.millisecondsSinceEpoch ~/ 1000,
    );
    final normalized = normalizeLiveTimestamp(raw, windows: true);
    expect(normalized.isAtSameMomentAs(now), isTrue);
    expect(normalizeLiveTimestamp(now, windows: true), now);
    expect(normalizeLiveTimestamp(raw, windows: false), raw);
    expect(
      LiveLocationFix(
        50,
        60,
        0,
        normalized,
      ).usable(now.add(const Duration(minutes: 10))),
      isFalse,
    );
  });

  test('logout while retrieving the first fix cancels the send', () async {
    device.guard = Completer();
    final result = service.send(
      slot: 0,
      clientId: 10,
      userId: 100,
      chatId: 901,
      seconds: 3600,
      buildRequest: (content) => {
        '@type': 'sendMessage',
        'chat_id': 901,
        'input_message_content': content,
      },
    );
    await settle();
    await td.queryTo({'@type': 'logOut'}, 10);
    device.guard!.complete(LiveLocationAccess.granted);
    expect(await result, isFalse);
    expect(sent, 0);
  });

  test('until stopped survives restart and does not extend again', () async {
    await share(901);
    expect(
      await service.extend(service.shares.single, MessageLocation.forever),
      isTrue,
    );
    expect(service.shares.single.infinite, isTrue);
    expect(await service.extend(service.shares.single, 900), isFalse);
    await shutdown();
    now = now.add(const Duration(days: 100));
    await start();
    active([
      live(901, 1, MessageLocation.forever, period: MessageLocation.forever),
    ]);
    await settle();
    expect(service.shares.single.remaining(now), MessageLocation.forever);
    expect(device.fixes.hasListener, isTrue);
    await service.stop(service.shares.single);
    expect(service.shares, isEmpty);
  });

  test(
    'restart clears a stopped message even when TDLib sends no active list',
    () async {
      await share(901);
      await shutdown();
      initialMessage = Completer<TdObject>()..complete(live(901, 1, 0));
      await start();
      expect(service.shares, isEmpty);
      expect(device.fixes.hasListener, isFalse);
      expect(edits, isEmpty);
    },
  );

  test('localized privacy prompt does not include chat details', () {
    final labels = LiveLocationStrings.forLocale('zhHans');
    expect(
      '${labels.sharing} · ${labels.remaining(3000)}',
      '正在共享实时位置 · 剩余 50 分钟',
    );
    expect(labels.pending, '本机已停止，等待服务器确认');
    for (final locale in [
      'zhHans',
      'zhHant',
      'ja',
      'ko',
      'de',
      'es',
      'fr',
      'en',
    ]) {
      final copy = LiveLocationStrings.forLocale(locale);
      expect(copy.share, isNotEmpty);
      expect(copy.paused, isNotEmpty);
      expect(copy.remaining(3000), contains('50'));
    }
  });

  testWidgets(
    'generic banner shows only remaining time and stops original share under another account',
    (tester) async {
      await tester.runAsync(() => share(901));
      now = now.add(const Duration(minutes: 10));
      td.activateForTesting(1);
      await tester.pumpWidget(
        MaterialApp(
          home: LiveLocationHost(
            service: service,
            child: const SizedBox.expand(),
          ),
        ),
      );
      final labels = LiveLocationStrings.current;
      expect(
        find.text('${labels.paused} · ${labels.remaining(3000)}'),
        findsOneWidget,
      );
      await tester.runAsync(() async {
        device.fixes.add(const LiveLocationFix(3, 4, 5));
        await settle();
      });
      await tester.pump();
      expect(edits.single.$1, 10);
      edits.clear();
      expect(
        find.text('${labels.sharing} · ${labels.remaining(3000)}'),
        findsOneWidget,
      );
      expect(find.byType(Text), findsNWidgets(2));
      expect(find.textContaining('901'), findsNothing);
      connection(false);
      await tester.pump();
      await tester.tap(find.text(labels.stop));
      await tester.pump();
      expect(find.text(labels.pending), findsOneWidget);
      expect(edits, isEmpty);
      connection(true);
      await tester.runAsync(settle);
      await tester.pumpAndSettle();
      expect(service.shares, isEmpty);
      expect(edits.single.$1, 10);
      expect(edits.single.$2['location'], isNull);
      expect(find.text(labels.pending), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
