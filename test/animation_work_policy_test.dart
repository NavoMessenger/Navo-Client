import 'package:flutter_test/flutter_test.dart';
import 'package:navo/media/animation_work_policy.dart';

void main() {
  test('EOS recovery is bounded to a known trailing presentation interval', () {
    int? retry({
      int code = -8,
      int position = 699,
      int duration = 700,
      double fps = 30,
    }) => animationTailRetryPositionMs(
      nativeCode: code,
      positionMs: position,
      durationMs: duration,
      frameRate: fps,
    );
    expect(retry(), 666);
    expect(retry(position: 667), 666);
    expect(retry(position: 650), isNull);
    expect(retry(code: -1), isNull);
    expect(retry(code: -4), isNull);
    expect(retry(duration: 0), isNull);
    expect(retry(fps: 0), isNull);
    expect(retry(fps: double.nan), isNull);
    expect(retry(position: 0, duration: 1), isNull);
    expect(retry(position: 1, duration: 2, fps: 1000), isNull);
  });

  test(
    'decoder endpoint stays inside the stream without changing logical completion',
    () {
      expect(animationDecodePositionMs(700, 700), 699);
      expect(animationDecodePositionMs(699, 700), 699);
      expect(animationDecodePositionMs(1000, 700), 699);
      expect(animationDecodePositionMs(-1, 700), 0);
      expect(animationDecodePositionMs(0, 0), 0);
      expect(animationDecodePositionMs(1, 1), 0);
    },
  );
  test(
    'over-capacity selection reuses an eligible decoder without extra prepares',
    () {
      final result = assignAnimationWorkers(
        workers: ['a', 'b'],
        dueSources: ['c', 'a', 'b'],
        canReuse: (worker, source) => worker == source,
      );
      expect(result.toSet(), {('a', 'a'), ('b', 'c')});
      expect(result.where((pair) => pair.$1 != pair.$2).length, 1);
    },
  );

  test('affinity cannot displace overdue sources or starve first frames', () {
    final result = assignAnimationWorkers(
      workers: ['a', 'b'],
      dueSources: ['c', 'd', 'a', 'b'],
      canReuse: (worker, source) => worker == source,
    );
    expect(result.map((pair) => pair.$2).toList(), ['c', 'd']);
    expect(result.map((pair) => pair.$1).toSet().length, 2);
    expect(
      assignAnimationWorkers<String, String>(
        workers: [],
        dueSources: ['a'],
        canReuse: (_, _) => true,
      ),
      isEmpty,
    );
  });

  test(
    'duplicate or late frames do not publish; context and geometry changes do',
    () {
      final gate = FramePublicationGate();
      final context = Object();
      bool accepts(Object owner, int sequence, [int width = 64]) =>
          gate.shouldPublish(
            context: owner,
            sequence: sequence,
            width: width,
            height: 64,
          );
      expect(accepts(context, 1), isTrue);
      expect(gate.sequenceFor(context), 0);
      gate.published(context: context, sequence: 1, width: 64, height: 64);
      expect(gate.sequenceFor(context), 1);
      expect(gate.sequenceFor(Object()), 0);
      expect(accepts(context, 1), isFalse);
      expect(accepts(context, 0), isFalse);
      expect(accepts(context, 2), isTrue);
      expect(accepts(context, 1, 128), isTrue);
      expect(accepts(Object(), 1), isTrue);
      expect(accepts(context, 3, 0), isFalse);
      gate.clear();
      expect(gate.sequenceFor(context), 0);
      expect(accepts(context, 1), isTrue);
    },
  );
  test(
    'idle sources do not arm a timer and earliest deadlines retain phase',
    () {
      final now = DateTime(2026);
      expect(nextAnimationWake(now, []), isNull);
      expect(
        nextAnimationWake(now, [now.subtract(const Duration(seconds: 1))]),
        Duration.zero,
      );
      expect(
        nextAnimationWake(now, [
          now.add(const Duration(milliseconds: 66)),
          now.add(const Duration(milliseconds: 33)),
        ]),
        const Duration(milliseconds: 33),
      );
    },
  );
}
