import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/media/media_session_coordinator.dart';
import 'package:navo/media/shared_animation.dart';
import 'package:navo/media/shared_video_animation_repository.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('background duration is excluded from retained animation timelines', () {
    final beforeLock = DateTime(2026, 9, 25, 10);
    expect(
      shiftAnimationTimestampForPause(beforeLock, const Duration(minutes: 3)),
      DateTime(2026, 9, 25, 10, 3),
    );
    expect(
      shiftAnimationTimestampForPause(null, const Duration(minutes: 3)),
      isNull,
    );
  });

  tearDown(SharedVideoAnimationRepository.shared.clearAll);

  testWidgets(
    'retained hidden sources retire the pool once without background polling',
    (tester) async {
      final repository = SharedVideoAnimationRepository.shared;
      final lease = (await repository.acquire(
        key: const SharedAnimationSourceKey(
          accountSlot: 0,
          fileId: 7654,
          format: SharedAnimationFormat.webm,
          physicalSizeBucket: 64,
          mode: SharedAnimationMode.loop,
        ),
        path: '/not-decoded/hidden.webm',
        owner: MediaSessionOwner.decorative,
      ))!;
      lease.updateVisibility(visible: false, normalizedDistanceToCenter: 1);
      await tester.pump(const Duration(seconds: 44));
      expect(repository.debugSnapshot['workers'], greaterThan(0));
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(repository.debugSnapshot['workers'], 0);
      expect(repository.debugSnapshot['sources'], 1);
      expect(repository.debugSnapshot['idleDecoderReleasePending'], 0);
      await tester.pump(const Duration(minutes: 5));
      expect(repository.debugSnapshot['workers'], 0);
      expect(repository.debugSnapshot['idleDecoderReleasePending'], 0);
      lease.release();
      await tester.pump(SharedVideoAnimationRepository.inactiveGrace);
      await tester.pump();
    },
  );

  for (final format in [
    SharedAnimationFormat.gif,
    SharedAnimationFormat.mpeg4,
    SharedAnimationFormat.webm,
  ]) {
    testWidgets('$format releases the idle pool after the last source grace', (
      tester,
    ) async {
      final repository = SharedVideoAnimationRepository.shared;
      final key = SharedAnimationSourceKey(
        accountSlot: 0,
        fileId: 8123,
        format: format,
        physicalSizeBucket: 96,
        mode: SharedAnimationMode.loop,
      );
      Future<SharedVideoAnimationLease?> acquire() => repository.acquire(
        key: key,
        path: '/not-decoded/idle.media',
        owner: MediaSessionOwner.decorative,
      );
      final first = (await acquire())!;
      final workers = repository.debugSnapshot['workers'];
      first.release();
      await tester.pump(const Duration(seconds: 1));
      expect(repository.debugSnapshot['workers'], workers);
      final returning = (await acquire())!;
      await tester.pump(const Duration(seconds: 2));
      expect(repository.debugSnapshot['sources'], 1);
      expect(repository.debugSnapshot['workers'], workers);
      returning.release();
      await tester.pump(SharedVideoAnimationRepository.inactiveGrace);
      await tester.pump();
      expect(repository.debugSnapshot['sources'], 0);
      expect(repository.debugSnapshot['workers'], 0);
      expect(repository.debugSnapshot['decoderContexts'], 0);
    });
  }

  testWidgets('hidden retained placements stop the scheduler across resume', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final repository = SharedVideoAnimationRepository.shared;
    final lease = await repository.acquire(
      key: const SharedAnimationSourceKey(
        accountSlot: 0,
        fileId: 9999,
        format: SharedAnimationFormat.webm,
        physicalSizeBucket: 96,
        mode: SharedAnimationMode.loop,
      ),
      path: '/not-decoded/hidden.webm',
      owner: MediaSessionOwner.decorative,
    );
    lease!.updateVisibility(visible: false, normalizedDistanceToCenter: 1);
    final ticks = repository.debugSnapshot['schedulerTicks'];
    await tester.pump(const Duration(seconds: 1));
    expect(repository.debugSnapshot['placements'], 1);
    expect(repository.debugSnapshot['schedulerThreads'], 0);
    expect(repository.debugSnapshot['schedulerTicks'], ticks);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 1));
    expect(repository.debugSnapshot['schedulerThreads'], 0);
    expect(repository.debugSnapshot['schedulerTicks'], ticks);
    lease.release();
    await tester.pump(SharedVideoAnimationRepository.inactiveGrace);
    await tester.pump();
  });

  testWidgets('screen lock retains shared video animation sources', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final repository = SharedVideoAnimationRepository.shared;
    final lease = await repository.acquire(
      key: const SharedAnimationSourceKey(
        accountSlot: 0,
        fileId: 9001,
        format: SharedAnimationFormat.webm,
        physicalSizeBucket: 96,
        mode: SharedAnimationMode.oncePerVisibility,
      ),
      path: '/not-decoded/retained.webm',
      owner: MediaSessionOwner.decorative,
    );
    expect(repository.debugSnapshot['sources'], 1);
    expect(repository.debugSnapshot['placements'], 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(repository.debugSnapshot['sources'], 1);
    expect(repository.debugSnapshot['placements'], 1);
    expect(repository.debugSnapshot['schedulerThreads'], 0);

    lease?.updateVisibility(visible: false, normalizedDistanceToCenter: 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(repository.debugSnapshot['sources'], 1);
    expect(repository.debugSnapshot['placements'], 1);
    lease?.release();
    await tester.pump(SharedVideoAnimationRepository.inactiveGrace);
    await tester.pump();
  });

  test('unique source count does not grow the fixed player pool', () async {
    final repository = SharedVideoAnimationRepository.shared;
    final leases = <SharedVideoAnimationLease>[];
    for (var fileId = 1; fileId <= 10; fileId++) {
      final lease = await repository.acquire(
        key: SharedAnimationSourceKey(
          accountSlot: 0,
          fileId: fileId,
          format: SharedAnimationFormat.webm,
          physicalSizeBucket: 64,
          mode: SharedAnimationMode.loop,
        ),
        path: '/not-decoded/$fileId.webm',
        owner: MediaSessionOwner.decorative,
      );
      leases.add(lease!);
    }

    final tenSourceSnapshot = repository.debugSnapshot;
    expect(tenSourceSnapshot['sources'], 10);
    expect(
      tenSourceSnapshot['workers'],
      AnimationResourceGovernor.shared.targetWorkerCount,
    );

    for (var fileId = 11; fileId <= 100; fileId++) {
      final lease = await repository.acquire(
        key: SharedAnimationSourceKey(
          accountSlot: 0,
          fileId: fileId,
          format: SharedAnimationFormat.webm,
          physicalSizeBucket: 64,
          mode: SharedAnimationMode.loop,
        ),
        path: '/not-decoded/$fileId.webm',
        owner: MediaSessionOwner.decorative,
      );
      leases.add(lease!);
    }

    final snapshot = repository.debugSnapshot;
    expect(snapshot['sources'], 100);
    expect(snapshot['workers'], tenSourceSnapshot['workers']);
    expect(
      snapshot['workers'],
      AnimationResourceGovernor.shared.targetWorkerCount,
    );
    expect(snapshot['decoderContexts'], 0);
    expect(snapshot['codecThreadLimit'], 0);
    expect(snapshot['inFlight'], 0);
    expect(snapshot['queuedSources'], 0);

    for (final lease in leases) {
      lease.release();
    }
  });

  test('one source fans out without another worker or frame buffer', () async {
    final repository = SharedVideoAnimationRepository.shared;
    const key = SharedAnimationSourceKey(
      accountSlot: 1,
      fileId: 7,
      format: SharedAnimationFormat.gif,
      physicalSizeBucket: 96,
      mode: SharedAnimationMode.loop,
    );
    final leases = <SharedVideoAnimationLease>[];
    for (var placement = 0; placement < 100; placement++) {
      leases.add(
        (await repository.acquire(
          key: key,
          path: '/not-decoded/shared.gif',
          owner: MediaSessionOwner.decorative,
        ))!,
      );
    }

    final snapshot = repository.debugSnapshot;
    expect(snapshot['sources'], 1);
    expect(snapshot['placements'], 100);
    expect(snapshot['frameBuffers'], 0);
    expect(
      snapshot['workers'],
      AnimationResourceGovernor.shared.targetWorkerCount,
    );

    for (final lease in leases) {
      lease.release();
    }
  });
}
