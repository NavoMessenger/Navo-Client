import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_delivery_work.dart';
import 'package:navo/notifications/notification_work_lease.dart';
import 'package:navo/notifications/push_device_registrar.dart';
import 'package:navo/notifications/tdlib_runtime_ownership.dart';

void main() {
  test(
    'inline actions use the live account runtime without replaying a push',
    () async {
      final owner = TdlibRuntimeOwnership.shared;
      final events = <String>[];
      owner.activate(
        handler: (_, _) async {
          events.add('push');
          return true;
        },
        actionHandler: (payload, action, input) async {
          events.add('$payload/$action/$input');
          return true;
        },
      );
      addTearDown(owner.deactivate);
      Future<bool?> respond() => owner.delegateToForeground(
        'target',
        'delivery',
        action: 'navo.reply',
        input: 'hello',
      );
      expect(await respond(), isTrue);
      owner.beginShutdown();
      expect(await respond(), isFalse);
      expect(events, ['target/navo.reply/hello']);
    },
  );
  test(
    'shutdown reservation prevents a background engine taking the live database',
    () async {
      final owner = TdlibRuntimeOwnership.shared;
      owner.activate(handler: (_, _) async => true);
      addTearDown(owner.deactivate);
      expect(await owner.delegateToForeground('payload', 'delivery'), true);
      owner.beginShutdown();
      expect(await owner.delegateToForeground('payload', 'delivery'), false);
      owner.deactivate();
      expect(await owner.delegateToForeground('payload', 'delivery'), isNull);
    },
  );
  test(
    'TDLib result must still wait for presentation and its follow-up work',
    () async {
      final tracker = NotificationDeliveryWork();
      final first = Completer<void>(), second = Completer<void>();
      tracker.track(1, first.future);
      var finished = false;
      final draining = tracker.drain(1, sinceFailureRevision: 0).then((ok) {
        finished = true;
        return ok;
      });
      tracker.track(1, second.future);
      first.complete();
      await Future<void>.delayed(Duration.zero);
      expect(finished, false);
      second.complete();
      expect(await draining, true);
    },
  );
  test(
    'failed presentation and timeout cannot be acknowledged as delivered',
    () async {
      final tracker = NotificationDeliveryWork();
      tracker.track(1, Future<void>.error(StateError('show failed')));
      expect(await tracker.drain(1, sinceFailureRevision: 0), false);
      final stalled = Completer<void>();
      tracker.track(1, stalled.future);
      expect(
        await tracker.drain(1, sinceFailureRevision: 1, timeout: Duration.zero),
        false,
      );
      stalled.complete();
    },
  );
  test('shutdown waits for local work after TDLib has drained', () async {
    final lease = NotificationWorkLease.shared..clear();
    addTearDown(lease.clear);
    final tracker = NotificationDeliveryWork(
      onPendingChanged: lease.setPresentationPending,
    );
    final show = Completer<void>();
    tracker.track(1, show.future);
    lease.update(1, false);
    expect(lease.hasPendingNotifications, true);
    final shutdown = lease.waitForIdle(const Duration(seconds: 1));
    show.complete();
    expect(await shutdown, true);
  });
  test(
    'two pushes for one client cannot overwrite presentation ownership',
    () async {
      final coordinator = PushDeliveryCoordinator.shared..reset();
      final barrier = Completer<void>();
      final seen = <String>[];
      final first = coordinator.runProcessing(
        clientId: 1,
        owner: PushPresentationOwner.remoteSystem,
        deliveryId: 'first',
        operation: () async {
          seen.add(coordinator.claimProcessingPresentation(1)!.deliveryId!);
          await barrier.future;
          expect(
            coordinator.claimProcessingPresentation(1)!.deliveryId,
            'first',
          );
        },
      );
      final second = coordinator.runProcessing(
        clientId: 1,
        owner: PushPresentationOwner.noVisual,
        deliveryId: 'second',
        operation: () async {
          seen.add(coordinator.claimProcessingPresentation(1)!.deliveryId!);
        },
      );
      await Future<void>.delayed(Duration.zero);
      expect(seen, ['first']);
      barrier.complete();
      await Future.wait([first, second]);
      expect(seen, ['first', 'second']);
      expect(coordinator.claimProcessingPresentation(1), isNull);
    },
  );
  test(
    'different clients proceed independently and a failed push does not block the next',
    () async {
      final coordinator = PushDeliveryCoordinator.shared..reset();
      final barrier = Completer<void>();
      final blocked = coordinator.runProcessing(
        clientId: 1,
        owner: PushPresentationOwner.noVisual,
        operation: () => barrier.future,
      );
      expect(
        await coordinator.runProcessing(
          clientId: 2,
          owner: PushPresentationOwner.noVisual,
          operation: () async => 42,
        ),
        42,
      );
      barrier.complete();
      await blocked;
      await expectLater(
        coordinator.runProcessing<void>(
          clientId: 1,
          owner: PushPresentationOwner.noVisual,
          operation: () async => throw StateError('failed'),
        ),
        throwsStateError,
      );
      expect(
        await coordinator.runProcessing(
          clientId: 1,
          owner: PushPresentationOwner.noVisual,
          operation: () async => 7,
        ),
        7,
      );
    },
  );
}
