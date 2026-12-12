import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/resource_registry.dart';

void main() {
  test('shutdown follows phase order and releases each lease once', () async {
    final registry = ResourceRegistry();
    final order = <String>[];
    registry.register<int>(
      value: 1,
      phase: ResourceShutdownPhase.tdlib,
      label: 'tdlib',
      dispose: (_) => order.add('tdlib'),
    );
    final player = registry.register<int>(
      value: 2,
      phase: ResourceShutdownPhase.players,
      label: 'player',
      dispose: (_) => order.add('player'),
    );
    registry.register<int>(
      value: 3,
      phase: ResourceShutdownPhase.stopAccepting,
      label: 'admission',
      dispose: (_) => order.add('admission'),
    );

    await registry.shutdown();
    await registry.shutdown();
    await player.release();

    expect(order, <String>['admission', 'player', 'tdlib']);
    expect(registry.activeLeaseCount, 0);
    expect(registry.isAccepting, isFalse);
  });

  test('a failed lease does not skip later critical phases', () async {
    final registry = ResourceRegistry();
    final order = <String>[];
    final errors = <String>[];
    registry.register<void>(
      value: null,
      phase: ResourceShutdownPhase.calls,
      label: 'call',
      dispose: (_) => throw StateError('failed'),
    );
    registry.register<void>(
      value: null,
      phase: ResourceShutdownPhase.tdlib,
      label: 'tdlib',
      dispose: (_) => order.add('tdlib'),
    );

    await registry.shutdown(onError: (label, _, _) => errors.add(label));

    expect(errors, <String>['call']);
    expect(order, <String>['tdlib']);
    expect(
      () => registry.register<void>(
        value: null,
        phase: ResourceShutdownPhase.players,
        label: 'late',
        dispose: (_) {},
      ),
      throwsStateError,
    );
  });

  test('lease timeout is reported and teardown continues', () async {
    final registry = ResourceRegistry();
    var tdClosed = false;
    registry.register<void>(
      value: null,
      phase: ResourceShutdownPhase.players,
      label: 'stuck player',
      timeout: const Duration(milliseconds: 10),
      dispose: (_) => Completer<void>().future,
    );
    registry.register<void>(
      value: null,
      phase: ResourceShutdownPhase.tdlib,
      label: 'tdlib',
      dispose: (_) => tdClosed = true,
    );
    final errors = <Object>[];

    await registry.shutdown(onError: (_, error, _) => errors.add(error));

    expect(errors.single, isA<TimeoutException>());
    expect(tdClosed, isTrue);
  });

  test(
    'process-critical lease waits for native completion without timeout',
    () async {
      final registry = ResourceRegistry();
      final nativeDone = Completer<void>();
      var tdClosed = false;
      registry.register<void>(
        value: null,
        phase: ResourceShutdownPhase.calls,
        label: 'native call',
        timeout: null,
        dispose: (_) => nativeDone.future,
      );
      registry.register<void>(
        value: null,
        phase: ResourceShutdownPhase.tdlib,
        label: 'tdlib',
        dispose: (_) => tdClosed = true,
      );

      final shutdown = registry.shutdown();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(tdClosed, isFalse);
      nativeDone.complete();
      await shutdown;

      expect(tdClosed, isTrue);
    },
  );
}
