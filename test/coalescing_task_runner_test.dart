import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/coalescing_task_runner.dart';

void main() {
  test(
    'one active run and one latest pending state replace a burst of snapshots',
    () async {
      var value = 1;
      final firstWrite = Completer<void>();
      final seen = <int>[];
      final runner = CoalescingTaskRunner(() async {
        seen.add(value);
        if (seen.length == 1) await firstWrite.future;
      });
      final first = runner.request();
      await Future<void>.delayed(Duration.zero);
      Future<void>? pending;
      for (var i = 2; i <= 1000; i++) {
        value = i;
        final next = runner.request();
        if (pending != null) expect(identical(pending, next), isTrue);
        pending = next;
      }
      expect(runner.debugSnapshot['pending'], 1);
      firstWrite.complete();
      await first;
      await pending;
      await runner.flush();
      expect(seen, [1, 1000]);
      expect(runner.debugSnapshot['runs'], 2);
      expect(runner.debugSnapshot['coalesced'], 998);
    },
  );

  test(
    'a failed write reaches its callers without poisoning a newer repair',
    () async {
      final gate = Completer<void>();
      var runs = 0;
      final runner = CoalescingTaskRunner(() async {
        if (++runs == 1) {
          await gate.future;
          throw StateError('synthetic write failure');
        }
      });
      final first = runner.request();
      final failed = expectLater(first, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      final repair = runner.request();
      gate.complete();
      await failed;
      await repair;
      await runner.flush();
      expect(runs, 2);
    },
  );

  test(
    'flush also waits for work requested by an active reconciliation',
    () async {
      var runs = 0;
      late CoalescingTaskRunner runner;
      runner = CoalescingTaskRunner(() async {
        if (++runs == 1) unawaited(runner.request());
      });
      unawaited(runner.request());
      await runner.flush();
      expect(runs, 2);
      expect(runner.debugSnapshot['active'], 0);
      expect(runner.debugSnapshot['pending'], 0);
    },
  );
}
