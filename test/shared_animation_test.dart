import 'package:flutter_test/flutter_test.dart';
import 'package:navo/media/shared_animation.dart';

void main() {
  test('shared animation source keys deduplicate loops and isolate cycles', () {
    const loopA = SharedAnimationSourceKey(
      accountSlot: 1,
      fileId: 42,
      format: SharedAnimationFormat.webm,
      physicalSizeBucket: 96,
      mode: SharedAnimationMode.loop,
    );
    const loopB = SharedAnimationSourceKey(
      accountSlot: 1,
      fileId: 42,
      format: SharedAnimationFormat.webm,
      physicalSizeBucket: 96,
      mode: SharedAnimationMode.loop,
    );
    const once = SharedAnimationSourceKey(
      accountSlot: 1,
      fileId: 42,
      format: SharedAnimationFormat.webm,
      physicalSizeBucket: 96,
      mode: SharedAnimationMode.oncePerVisibility,
      playbackCycle: 2,
    );

    expect(loopA, loopB);
    expect(loopA, isNot(once));
  });

  test('physical animation sizes use bounded canonical buckets', () {
    expect(sharedAnimationSizeBucket(1), 32);
    expect(sharedAnimationSizeBucket(33), 64);
    expect(sharedAnimationSizeBucket(129), 192);
    expect(sharedAnimationSizeBucket(10000), 720);
  });

  test('resource governor preserves center and throttles visible edges', () {
    final governor = AnimationResourceGovernor.shared;
    addTearDown(() {
      governor
        ..setLifecycle(foreground: true, compact: false, severePressure: false)
        ..reportLoad(
          workerUtilization: 0,
          missedDeadlines: 0,
          textureBytes: 0,
          now: DateTime(2100),
        );
    });
    governor
      ..setLifecycle(foreground: true, compact: false, severePressure: false)
      ..reportLoad(
        workerUtilization: .97,
        missedDeadlines: 10,
        textureBytes: 1,
      );

    expect(governor.qualityFor(0), SharedAnimationQuality.full);
    expect(governor.qualityFor(1), SharedAnimationQuality.fps4);

    governor.setLifecycle(
      foreground: false,
      compact: true,
      severePressure: false,
    );
    expect(governor.qualityFor(0), SharedAnimationQuality.paused);
  });
}
