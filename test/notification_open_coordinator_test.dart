import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_open_coordinator.dart';
import 'package:navo/notifications/notification_open_dispatch.dart';
import 'package:navo/notifications/notification_open_intent.dart';
import 'package:navo/notifications/notification_status.dart';
import 'package:navo/notifications/notification_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late NotificationStore store;
  late NotificationOpenCoordinator coordinator;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('navo-open-');
    store = NotificationStore(directoryOverride: directory);
    coordinator = NotificationOpenCoordinator.forTesting(store: store);
  });
  tearDown(() async {
    coordinator.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 40));
    await directory.delete(recursive: true);
  });

  Future<void> settle() =>
      Future<void>.delayed(const Duration(milliseconds: 100));

  test(
    'cold local-rendered push waits for identity before consuming the tap',
    () async {
      String? identity;
      coordinator.handler = (_, current) async =>
          notificationAccountIdentityResult(
            expected: 'stable',
            actual: identity,
          ) ??
          NotificationOpenResult.landedExactly;
      await coordinator.submit(
        'bootstrap-push',
        NotificationOpenIntent.local(
          '{"account_slot":0,"account_key":"stable","chat_id":88,"message_id":3145728,"push_message":true}',
        ),
      );
      await settle();
      expect(
        await store.transaction(
          (tx) => tx.read('open_results', 'bootstrap-push'),
        ),
        isNull,
      );
      expect(
        await store.transaction((tx) => tx.read('opens', 'bootstrap-push')),
        isNotNull,
      );
      identity = 'stable';
      coordinator.retry();
      await settle();
      expect(
        (await store.transaction(
          (tx) => tx.read('open_results', 'bootstrap-push'),
        ))?['state'],
        'opened',
      );
    },
  );

  test(
    'opaque remote tap survives persistence until account and target are ready',
    () async {
      var ready = false;
      coordinator.handler = (intent, current) => dispatchNotificationOpen(
        intent: intent,
        openRemote: () async => ready
            ? NotificationOpenResult.landedExactly
            : NotificationOpenResult.transientFailure,
        openLocal: () async =>
            throw StateError('must not guess a local target'),
      );
      await coordinator.submit(
        'encrypted',
        const NotificationOpenIntent(
          source: NotificationOpenSource.remote,
          kind: NotificationOpenKind.unresolved,
          transportPayload: '{"p":"opaque"}',
          deliveryId: 'encrypted',
        ),
      );
      await settle();
      final pending = await store.transaction(
        (tx) => tx.read('opens', 'encrypted'),
      );
      expect(pending?['target_kind'], 'unresolved');
      expect(
        await store.transaction((tx) => tx.read('open_results', 'encrypted')),
        isNull,
      );
      ready = true;
      coordinator.retry();
      await settle();
      expect(
        await store.transaction((tx) => tx.read('opens', 'encrypted')),
        isNull,
      );
      expect(
        (await store.transaction(
          (tx) => tx.read('open_results', 'encrypted'),
        ))?['state'],
        'opened',
      );
    },
  );

  test(
    'open stays pending until page confirms, failed navigation can retry',
    () async {
      final started = Completer<void>();
      final landing = Completer<NotificationOpenResult>();
      coordinator.handler = (_, current) {
        started.complete();
        return landing.future;
      };
      await coordinator.submit(
        'first',
        const NotificationOpenIntent(
          source: NotificationOpenSource.local,
          kind: NotificationOpenKind.message,
        ),
      );
      await started.future;
      expect(
        await store.transaction((tx) => tx.read('open_results', 'first')),
        isNull,
      );
      landing.complete(NotificationOpenResult.transientFailure);
      await settle();
      expect(
        await store.transaction((tx) => tx.read('opens', 'first')),
        isNotNull,
      );
      coordinator.handler = (_, current) async =>
          NotificationOpenResult.landedExactly;
      coordinator.retry();
      await settle();
      expect(
        (await store.transaction(
          (tx) => tx.read('open_results', 'first'),
        ))!['state'],
        'opened',
      );
    },
  );

  test('automatic retries report a pending open only once', () async {
    coordinator.handler = (_, current) async =>
        NotificationOpenResult.transientFailure;
    await coordinator.submit(
      'pending',
      const NotificationOpenIntent(
        source: NotificationOpenSource.local,
        kind: NotificationOpenKind.message,
      ),
    );
    await settle();
    final first = coordinator.transientFeedback.value;
    expect(first?.stage, 'waiting_for_account_or_target');

    coordinator.retry();
    await settle();
    expect(coordinator.transientFeedback.value?.revision, first?.revision);

    coordinator.retry(userInitiated: true);
    await settle();
    expect(
      coordinator.transientFeedback.value!.revision,
      greaterThan(first!.revision),
    );
  });

  test(
    'terminal target failure is consumed once and never left pending',
    () async {
      coordinator.handler = (_, current) async =>
          NotificationOpenResult.permanentlyUnavailable;
      await coordinator.submit(
        'deleted',
        const NotificationOpenIntent(
          source: NotificationOpenSource.local,
          kind: NotificationOpenKind.message,
          chatId: 7,
          messageId: 8,
        ),
      );
      await settle();

      expect(
        await store.transaction((tx) => tx.read('opens', 'deleted')),
        isNull,
      );
      expect(
        (await store.transaction(
          (tx) => tx.read('open_results', 'deleted'),
        ))?['state'],
        NotificationOpenResult.permanentlyUnavailable.name,
      );
      expect(
        coordinator.transientFeedback.value?.result,
        NotificationOpenResult.permanentlyUnavailable,
      );
    },
  );

  test('stale transient opens expire instead of retrying forever', () async {
    coordinator.dispose();
    coordinator = NotificationOpenCoordinator.forTesting(
      store: store,
      clock: () => DateTime.utc(2026, 9, 19, 12),
    );
    await store.transaction((tx) {
      tx.write('opens', 'stale', {
        'id': 'stale',
        'source': 'local',
        'target_kind': 'message',
        'received_at': DateTime.utc(2026, 9, 18, 11).toIso8601String(),
      });
    });
    coordinator.handler = (_, current) async =>
        fail('expired intent must not reach the navigation handler');

    coordinator.retry();
    await settle();

    expect(await store.transaction((tx) => tx.read('opens', 'stale')), isNull);
    expect(
      (await store.transaction(
        (tx) => tx.read('open_results', 'stale'),
      ))?['state'],
      'expired',
    );
  });

  testWidgets('pending open uses a temporary snackbar instead of a banner', (
    tester,
  ) async {
    coordinator.handler = (_, current) async =>
        NotificationOpenResult.transientFailure;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NotificationAccountBanner(coordinator: coordinator),
        ),
      ),
    );

    await tester.runAsync(() async {
      await coordinator.submit(
        'transient',
        const NotificationOpenIntent(
          source: NotificationOpenSource.local,
          kind: NotificationOpenKind.message,
        ),
      );
      await settle();
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(MaterialBanner), findsNothing);
    expect(
      find.text(
        'The notification could not be opened yet. Recovery will continue in the background.',
      ),
      findsOneWidget,
    );
    final snackBar = tester.widget<SnackBar>(find.byType(SnackBar));
    expect(snackBar.duration, const Duration(seconds: 4));
    expect(snackBar.persist, isFalse);
  });

  testWidgets('cold-start feedback waits until a Scaffold is mounted', (
    tester,
  ) async {
    coordinator.handler = (_, current) async =>
        NotificationOpenResult.transientFailure;
    await tester.pumpWidget(
      MaterialApp(home: NotificationAccountBanner(coordinator: coordinator)),
    );

    await tester.runAsync(() async {
      await coordinator.submit(
        'cold-start',
        const NotificationOpenIntent(
          source: NotificationOpenSource.remote,
          kind: NotificationOpenKind.message,
        ),
      );
      await settle();
    });
    await tester.pump();
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: NotificationAccountBanner(coordinator: coordinator),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.byType(SnackBar), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test(
    'latest tap supersedes old async landing and duplicate callbacks',
    () async {
      final started = Completer<void>();
      final landing = Completer<NotificationOpenResult>();
      late bool Function() oldCurrent;
      coordinator.handler = (_, current) {
        oldCurrent = current;
        started.complete();
        return landing.future;
      };
      await coordinator.submit(
        'first',
        const NotificationOpenIntent(
          source: NotificationOpenSource.local,
          kind: NotificationOpenKind.message,
        ),
      );
      await started.future;
      await coordinator.submit(
        'second',
        const NotificationOpenIntent(
          source: NotificationOpenSource.local,
          kind: NotificationOpenKind.message,
        ),
      );
      expect(oldCurrent(), isFalse);
      landing.complete(NotificationOpenResult.landedExactly);
      await settle();
      expect(
        (await store.transaction(
          (tx) => tx.read('open_results', 'first'),
        ))!['state'],
        'superseded',
      );
      var count = 0;
      coordinator.handler = (_, current) async {
        count++;
        return NotificationOpenResult.landedExactly;
      };
      coordinator.retry();
      await settle();
      await coordinator.submit(
        'first',
        const NotificationOpenIntent(
          source: NotificationOpenSource.local,
          kind: NotificationOpenKind.message,
        ),
      );
      await coordinator.submit(
        'second',
        const NotificationOpenIntent(
          source: NotificationOpenSource.local,
          kind: NotificationOpenKind.message,
        ),
      );
      await settle();
      expect(count, 1);
    },
  );

  test('process restart resumes the durable open', () async {
    await coordinator.submit(
      'restore',
      const NotificationOpenIntent(
        source: NotificationOpenSource.local,
        kind: NotificationOpenKind.message,
      ),
    );
    coordinator.dispose();
    coordinator = NotificationOpenCoordinator.forTesting(store: store);
    coordinator.handler = (_, current) async =>
        NotificationOpenResult.landedExactly;
    coordinator.retry();
    await settle();
    expect(
      (await store.transaction(
        (tx) => tx.read('open_results', 'restore'),
      ))!['state'],
      'opened',
    );
  });

  test(
    'remote cold-start intent retains exact target without account guessing',
    () async {
      const payload = '{"receiver_id":"9","chat_id":"-1001","message_id":"42"}';
      await coordinator.submit(
        'remote',
        const NotificationOpenIntent(
          source: NotificationOpenSource.remote,
          kind: NotificationOpenKind.message,
          transportPayload: payload,
          deliveryId: 'remote',
          platformRequestId: 'native-request',
        ),
      );
      final pending = await store.transaction(
        (tx) => tx.read('opens', 'remote'),
      );
      expect(pending?['source'], 'remote');
      expect(pending?['target_kind'], 'message');
      expect(pending?['transport_payload'], payload);
      expect(pending?['delivery_id'], 'remote');
      expect(pending?['platform_request_id'], 'native-request');
      expect(pending?['chosen_slot'], isNull);
    },
  );
}
