import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_startup_operation.dart';

void main() {
  test(
    'concurrent callers await readiness instead of observing false success',
    () async {
      final op = TdStartupOperation();
      final ready = Completer<void>();
      var creates = 0;
      final a = op.start(() {
        creates++;
        return ready.future;
      });
      final b = op.start(() async {
        creates++;
      });
      expect(identical(a, b), isTrue);
      expect(op.value, TdStartupPhase.starting);
      ready.complete();
      await a;
      expect(op.value, TdStartupPhase.running);
      expect(creates, 1);
      op.dispose();
    },
  );
  test('failed configuration is retryable', () async {
    final op = TdStartupOperation();
    await expectLater(
      op.start(() async => throw StateError('injected')),
      throwsStateError,
    );
    expect(op.value, TdStartupPhase.failed);
    await op.start(() async {});
    expect(op.value, TdStartupPhase.running);
    op.dispose();
  });
  test('stop waits for in-flight startup and rejects new starts', () async {
    final op = TdStartupOperation();
    final ready = Completer<void>();
    final start = op.start(() => ready.future);
    final stop = op.beginStop();
    await expectLater(op.start(() async {}), throwsStateError);
    ready.complete();
    await Future.wait([start, stop]);
    expect(op.value, TdStartupPhase.stopping);
    op.dispose();
  });
  test('dead receive pump allows a new attempt', () async {
    final op = TdStartupOperation();
    await op.start(() async {});
    op.receiveFailed();
    expect(op.value, TdStartupPhase.failed);
    await op.start(() async {});
    expect(op.value, TdStartupPhase.running);
    op.dispose();
  });

  test('confirmed temporary shutdown permits repeated push runtimes', () async {
    final op = TdStartupOperation();
    var creates = 0;
    for (var callback = 0; callback < 3; callback++) {
      await op.start(() async => creates++);
      expect(op.value, TdStartupPhase.running);
      await op.beginStop();
      await expectLater(op.start(() async => creates++), throwsStateError);
      op.resetAfterConfirmedStop();
      expect(op.value, TdStartupPhase.idle);
    }
    expect(creates, 3);
    op.dispose();
  });

  test(
    'reset cannot race unfinished startup or ordinary running state',
    () async {
      final op = TdStartupOperation();
      expect(op.resetAfterConfirmedStop, throwsStateError);
      final ready = Completer<void>();
      final start = op.start(() => ready.future);
      final stop = op.beginStop();
      expect(op.resetAfterConfirmedStop, throwsStateError);
      ready.complete();
      await Future.wait([start, stop]);
      op.resetAfterConfirmedStop();
      await op.start(() async {});
      expect(op.resetAfterConfirmedStop, throwsStateError);
      op.dispose();
    },
  );
}
