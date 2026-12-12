import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/resource_runtime.dart';

void main() {
  test(
    'native teardown remains accounted until its actual completion',
    () async {
      final runtime = ResourceRuntime.shared;
      await runtime.releaseAll();
      final nativeDone = Completer<void>();
      final lease = runtime.register(
        owner: const ResourceOwner(id: 'native-barrier'),
        key: 'frame',
        priority: ResourcePriority.page,
        estimatedBytes: 4096,
        onRelease: () => nativeDone.future,
      );
      lease.release();
      expect(lease.isCurrent, isFalse);
      expect(runtime.debugSnapshot['estimatedBytes'], 4096);
      expect(runtime.debugSnapshot['releasing'], 1);
      nativeDone.complete();
      await runtime.releaseAll();
      expect(runtime.debugSnapshot['estimatedBytes'], 0);
    },
  );

  test(
    'late release cannot remove a replacement with the same owner and key',
    () async {
      final runtime = ResourceRuntime.shared;
      await runtime.releaseAll();
      const owner = ResourceOwner(id: 'replace-native');
      final nativeDone = Completer<void>();
      final first = runtime.register(
        owner: owner,
        key: 'frame',
        priority: ResourcePriority.page,
        estimatedBytes: 100,
        onRelease: () => nativeDone.future,
      );
      first.release();
      final next = runtime.register(
        owner: owner,
        key: 'frame',
        priority: ResourcePriority.visible,
        estimatedBytes: 200,
      );
      expect(runtime.debugSnapshot['estimatedBytes'], 300);
      nativeDone.complete();
      await Future<void>.delayed(Duration.zero);
      expect(next.isCurrent, isTrue);
      expect(runtime.debugSnapshot['estimatedBytes'], 200);
      first.release();
      expect(next.isCurrent, isTrue);
      await runtime.releaseAll();
    },
  );

  test(
    'release callback may release its own lease without double disposal',
    () async {
      final runtime = ResourceRuntime.shared;
      await runtime.releaseAll();
      var calls = 0;
      late ResourceLease lease;
      lease = runtime.register(
        owner: const ResourceOwner(id: 'reentrant'),
        key: 'frame',
        priority: ResourcePriority.page,
        onRelease: () {
          calls++;
          lease.release();
        },
      );
      await runtime.releaseBelow(ResourcePriority.visible);
      expect(calls, 1);
      expect(runtime.activeCount, 0);
    },
  );
  test('leases share an entry and release only after the last lease', () async {
    final runtime = ResourceRuntime.shared;
    await runtime.releaseAll();
    var releases = 0;
    const owner = ResourceOwner(id: 'test-owner', generation: 1);
    final first = runtime.register(
      owner: owner,
      key: 'texture',
      priority: ResourcePriority.visible,
      onRelease: () => releases++,
    );
    final second = runtime.register(
      owner: owner,
      key: 'texture',
      priority: ResourcePriority.visible,
    );
    expect(first.key, second.key);
    first.release();
    await Future<void>.delayed(Duration.zero);
    expect(releases, 0);
    second.release();
    await Future<void>.delayed(Duration.zero);
    expect(releases, 1);
  });

  test('owner release invalidates old leases', () async {
    final runtime = ResourceRuntime.shared;
    await runtime.releaseAll();
    const owner = ResourceOwner(id: 'generation-owner', generation: 1);
    final lease = runtime.register(
      owner: owner,
      key: 'task',
      priority: ResourcePriority.background,
    );
    await runtime.releaseOwner(owner.id);
    expect(lease.isCurrent, isFalse);
  });
}
