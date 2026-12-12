import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/media/animation_work_policy.dart';
import 'package:navo/media/media_session_coordinator.dart';
import 'package:navo/media/shared_animation.dart';
import 'package:navo/media/shared_video_animation_repository.dart';

void main() {
  testWidgets('repository reserves bounded frame bytes before native decode', (
    tester,
  ) async {
    final pending = Completer<AnimationDecodedFrame?>();
    AnimationDecodeRequest? started;
    final governor = AnimationResourceGovernor.shared;
    governor.setLifecycle(
      foreground: true,
      compact: false,
      severePressure: false,
    );
    final repository = SharedVideoAnimationRepository.forTesting(
      now: () => DateTime(2026),
      decodeFrame: (request) {
        started = request;
        return pending.future;
      },
      createImage: (_) async => throw StateError('No frame was delivered'),
    );
    final leases = <SharedVideoAnimationLease>[];
    for (var i = 0; i < 100; i++) {
      final lease = (await repository.acquire(
        key: SharedAnimationSourceKey(
          accountSlot: 0,
          fileId: i,
          format: SharedAnimationFormat.mpeg4,
          physicalSizeBucket: 720,
          mode: SharedAnimationMode.loop,
        ),
        path: '/synthetic/$i.mp4',
        owner: MediaSessionOwner.decorative,
      ))!;
      leases.add(lease);
      lease.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
    }
    await tester.pump(const Duration(milliseconds: 1));
    expect(started, isNotNull);
    expect(started!.width, governor.frameSizeFor(720, visibleSources: 100));
    expect(started!.width, lessThan(720));
    expect(
      repository.debugSnapshot['reservedFrameBytes'],
      started!.width * started!.height * 4,
    );
    expect(
      repository.debugSnapshot['reservedFrameBytes'],
      lessThanOrEqualTo(governor.textureBudgetBytes),
    );
    for (final lease in leases) {
      lease.release();
    }
    pending.complete(null);
    await tester.pump();
    expect(repository.debugSnapshot['reservedFrameBytes'], 0);
    await repository.disposeForTesting();
  });
}
