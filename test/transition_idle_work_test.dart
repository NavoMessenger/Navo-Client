import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/route_work_owner.dart';
import 'package:navo/app/transition_coordinator.dart';
import 'package:navo/app/transition_frame_windows.dart';
import 'package:navo/app/transition_idle_work.dart';

void main() {
  testWidgets(
    'keyed work keeps the latest callback and invalid revisions never run',
    (tester) async {
      final scheduler = TransitionIdleWork();
      final owner = RouteWorkOwner();
      addTearDown(scheduler.dispose);
      final token = TransitionCoordinator.shared.begin(TransitionKind.page);
      final calls = <int>[];
      scheduler.enqueue(
        () => calls.add(1),
        isCurrent: owner.capture(),
        owner: owner,
        taskKey: 'data',
      );
      scheduler.enqueue(
        () => calls.add(2),
        isCurrent: owner.capture(),
        owner: owner,
        taskKey: 'data',
      );
      expect(scheduler.pendingCount, 1);
      owner.invalidate();
      scheduler.enqueue(
        () => calls.add(3),
        isCurrent: owner.capture(),
        owner: owner,
        taskKey: 'data',
      );
      await tester.pump();
      expect(calls, isEmpty);
      TransitionCoordinator.shared.end(token);
      await tester.pump();
      expect(calls, [3]);
      scheduler.enqueue(
        () => calls.add(4),
        isCurrent: owner.capture(),
        owner: owner,
      );
      owner.dispose();
      await tester.pump();
      expect(calls, [3]);
    },
  );

  testWidgets(
    'retained inactive routes do not spin frames or block visible work',
    (tester) async {
      var visible = false;
      final scheduler = TransitionIdleWork();
      final owner = RouteWorkOwner(runCheck: () => visible);
      addTearDown(scheduler.dispose);
      final calls = <int>[];
      scheduler.enqueue(
        () => calls.add(1),
        isCurrent: () => true,
        owner: owner,
        taskKey: 'data',
      );
      scheduler.enqueue(() => calls.add(2), isCurrent: () => true);
      await tester.pump();
      expect(calls, [2]);
      expect(tester.binding.hasScheduledFrame, isFalse);
      visible = true;
      scheduler.resume();
      await tester.pump();
      expect(calls, [2, 1]);
      owner.dispose();
    },
  );

  testWidgets('scope cancellation drops queued work immediately', (
    tester,
  ) async {
    final scheduler = TransitionIdleWork();
    final owner = RouteWorkOwner();
    addTearDown(scheduler.dispose);
    var calls = 0;
    scheduler.enqueue(
      () => calls++,
      isCurrent: () => true,
      owner: owner,
      taskKey: 'data',
    );
    scheduler.cancelOwner(owner);
    expect(scheduler.pendingCount, 0);
    await tester.pump();
    expect(calls, 0);
  });

  testWidgets(
    'waits for all motion, runs one launch per frame, drops stale owners',
    (tester) async {
      final coordinator = TransitionCoordinator.shared;
      final scheduler = TransitionIdleWork();
      addTearDown(scheduler.dispose);
      final one = coordinator.begin(TransitionKind.page);
      final two = coordinator.begin(TransitionKind.modal);
      final calls = <int>[];
      var current = true;
      scheduler.enqueue(() => calls.add(0), isCurrent: () => current);
      scheduler.enqueue(() => calls.add(1), isCurrent: () => true);
      scheduler.enqueue(() => calls.add(2), isCurrent: () => true);
      current = false;
      await tester.pump();
      expect(calls, isEmpty);
      coordinator.end(one);
      await tester.pump();
      expect(calls, isEmpty);
      coordinator.end(two);
      await tester.pump();
      expect(calls, [1]);
      await tester.pump();
      expect(calls, [1, 2]);
    },
  );

  testWidgets('a new transition cancels the already-scheduled idle frame', (
    tester,
  ) async {
    final scheduler = TransitionIdleWork();
    addTearDown(scheduler.dispose);
    var ran = false;
    scheduler.enqueue(() => ran = true, isCurrent: () => true);
    final token = TransitionCoordinator.shared.begin(TransitionKind.tab);
    await tester.pump();
    expect(ran, false);
    TransitionCoordinator.shared.end(token);
    await tester.pump();
    expect(ran, true);
  });

  testWidgets('disposing scheduler drops pending work', (tester) async {
    final scheduler = TransitionIdleWork();
    var ran = false;
    scheduler.enqueue(() => ran = true, isCurrent: () => true);
    scheduler.dispose();
    await tester.pump();
    expect(ran, false);
  });

  test(
    'delayed frame batches remain attributable after reverse motion ends',
    () {
      final windows = TransitionFrameWindows(capacity: 2);
      final token = Object();
      windows.begin(token, 100);
      expect(windows.overlaps(50, 110), true);
      expect(windows.overlaps(0, 99), false);
      windows.end(token, 200);
      expect(windows.overlaps(150, 230), true);
      expect(windows.overlaps(201, 300), false);
      for (var i = 0; i < 2; i++) {
        final next = Object();
        windows.begin(next, 400 + i * 100);
        windows.end(next, 450 + i * 100);
      }
      expect(windows.overlaps(100, 200), false);
      windows.clear();
      expect(windows.overlaps(400, 600), false);
    },
  );
}
