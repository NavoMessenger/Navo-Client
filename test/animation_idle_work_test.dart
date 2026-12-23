import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/media/animation_work_policy.dart';
import 'package:navo/app/thermal_work_metrics.dart';
import 'package:navo/media/media_session_coordinator.dart';
import 'package:navo/media/shared_animation.dart';
import 'package:navo/media/shared_video_animation_repository.dart';

Future<ui.Image> _image() async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const ui.Color(0xff0088ff), ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(2, 2);
  picture.dispose();
  return image;
}

SharedAnimationSourceKey _key({bool once = false}) => SharedAnimationSourceKey(
  accountSlot: 0,
  fileId: 1,
  format: SharedAnimationFormat.webm,
  physicalSizeBucket: 64,
  mode: once ? SharedAnimationMode.oncePerVisibility : SharedAnimationMode.loop,
);

void main() {
  testWidgets('returning video reuses its hidden frame while budget permits', (
    tester,
  ) async {
    AnimationResourceGovernor.shared.setLifecycle(
      foreground: true,
      compact: false,
      severePressure: false,
    );
    final seed = (await tester.runAsync(_image))!;
    final context = Object();
    var sequence = 0;
    final repository = SharedVideoAnimationRepository.forTesting(
      now: tester.binding.clock.now,
      decodeFrame: (_) async => AnimationDecodedFrame(
        bytes: Uint8List(16),
        width: 2,
        height: 2,
        durationMs: 1000,
        context: context,
        sequence: ++sequence,
      ),
      createImage: (_) async => seed.clone(),
    );
    final first = (await repository.acquire(
      key: _key(),
      path: '/first',
      owner: MediaSessionOwner.decorative,
    ))!;
    first.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
    await tester.pump(const Duration(milliseconds: 34));
    final frame = first.image;
    expect(frame, isNotNull);
    first.release();
    final second = (await repository.acquire(
      key: const SharedAnimationSourceKey(
        accountSlot: 0,
        fileId: 2,
        format: SharedAnimationFormat.webm,
        physicalSizeBucket: 64,
        mode: SharedAnimationMode.loop,
      ),
      path: '/second',
      owner: MediaSessionOwner.decorative,
    ))!;
    second.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
    await tester.pump(const Duration(milliseconds: 34));
    expect(second.image, isNotNull);
    final returning = (await repository.acquire(
      key: _key(),
      path: '/first',
      owner: MediaSessionOwner.decorative,
    ))!;
    expect(identical(returning.image, frame), isTrue);
    repository.clearInactive();
    expect(returning.image, isNull);
    returning.release();
    second.release();
    await repository.disposeForTesting();
    seed.dispose();
  });

  testWidgets(
    'retiring hidden decoders preserves the last image and one-shot timeline',
    (tester) async {
      final governor = AnimationResourceGovernor.shared;
      governor.setLifecycle(
        foreground: true,
        compact: false,
        severePressure: false,
      );
      final seed = (await tester.runAsync(_image))!;
      final positions = <int>[];
      final context = Object();
      final repository = SharedVideoAnimationRepository.forTesting(
        now: tester.binding.clock.now,
        decodeFrame: (request) async {
          positions.add(request.positionMs);
          return AnimationDecodedFrame(
            bytes: Uint8List(16),
            width: 2,
            height: 2,
            durationMs: 1000,
            context: context,
            sequence: positions.length,
          );
        },
        createImage: (_) async => seed.clone(),
      );
      final lease = (await repository.acquire(
        key: _key(once: true),
        path: '/fake',
        owner: MediaSessionOwner.decorative,
      ))!;
      lease.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
      await tester.pump(const Duration(milliseconds: 34));
      final lastFrame = lease.image;
      expect(lastFrame, isNotNull);
      await repository.releaseIdleDecoders();
      expect(
        repository.debugSnapshot['workers'],
        1,
        reason: 'visible work is protected',
      );
      repository.didChangeAppLifecycleState(AppLifecycleState.paused);
      await repository.releaseIdleDecoders();
      expect(repository.debugSnapshot['workers'], 0);
      expect(identical(lease.image, lastFrame), isTrue);
      expect(repository.debugSnapshot['placements'], 1);
      await tester.pump(const Duration(minutes: 5));
      expect(identical(lease.image, lastFrame), isTrue);
      repository.didChangeAppLifecycleState(AppLifecycleState.resumed);
      expect(identical(lease.image, lastFrame), isTrue);
      await tester.pump(const Duration(milliseconds: 34));
      expect(positions.length, greaterThan(1));
      expect(
        positions.last,
        lessThan(100),
        reason: 'background time must not finish a one-shot animation',
      );
      expect(lease.image, isNotNull);
      expect(repository.debugSnapshot['failures'], 0);
      lease.release();
      await repository.disposeForTesting();
      seed.dispose();
    },
  );

  testWidgets(
    'native unchanged result keeps the image and one-shot completion',
    (tester) async {
      final seed = (await tester.runAsync(_image))!;
      final context = Object();
      var reads = 0, uploads = 0;
      final repository = SharedVideoAnimationRepository.forTesting(
        now: tester.binding.clock.now,
        decodeFrame: (_) async {
          final unchanged = reads++ > 0;
          return AnimationDecodedFrame(
            bytes: unchanged ? Uint8List(0) : Uint8List(16),
            width: unchanged ? 0 : 2,
            height: unchanged ? 0 : 2,
            durationMs: 100,
            context: context,
            sequence: 1,
            unchanged: unchanged,
            frameAdvanced: !unchanged,
          );
        },
        createImage: (_) async {
          uploads++;
          return seed.clone();
        },
      );
      final lease = (await repository.acquire(
        key: _key(once: true),
        path: '/fake',
        owner: MediaSessionOwner.decorative,
      ))!;
      lease.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 34));
      }
      expect(reads, greaterThan(1));
      expect(uploads, 1);
      expect(lease.image, isNotNull);
      expect(repository.debugSnapshot['failures'], 0);
      final completedReads = reads;
      await tester.pump(const Duration(seconds: 1));
      expect(reads, completedReads);
      lease.release();
      await repository.disposeForTesting();
      seed.dispose();
    },
  );

  testWidgets('successful frames reset only the consecutive failure budget', (
    tester,
  ) async {
    final seed = (await tester.runAsync(_image))!;
    final context = Object();
    var calls = 0, published = 0;
    final repository = SharedVideoAnimationRepository.forTesting(
      now: tester.binding.clock.now,
      decodeFrame: (_) async => AnimationDecodedFrame(
        bytes: Uint8List(16),
        width: 2,
        height: 2,
        durationMs: 1000,
        context: context,
        sequence: ++calls,
      ),
      createImage: (_) async => calls.isOdd ? null : seed.clone(),
    );
    final lease = (await repository.acquire(
      key: _key(),
      path: '/fake',
      owner: MediaSessionOwner.decorative,
    ))!;
    lease.addListener(() {
      published++;
    });
    lease.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 34));
    }
    expect(
      repository.debugSnapshot['failures'],
      greaterThanOrEqualTo(3),
      reason: 'cumulative diagnostics remain intact',
    );
    expect(repository.debugSnapshot['blockedSources'], 0);
    expect(published, greaterThanOrEqualTo(3));
    expect(lease.image, isNotNull);
    lease.release();
    await repository.disposeForTesting();
    seed.dispose();
  });

  for (final item in <(AnimationDecodeFailure, ThermalWorkCounter)>[
    (AnimationDecodeFailure.prepare, ThermalWorkCounter.videoPrepareFailures),
    (AnimationDecodeFailure.readTimeout, ThermalWorkCounter.videoReadTimeouts),
    (
      AnimationDecodeFailure.invalidFrame,
      ThermalWorkCounter.videoInvalidFrames,
    ),
  ]) {
    testWidgets(
      'decoder failures are classified without payloads: ${item.$1.name}',
      (tester) async {
        ThermalWorkMetrics.shared.drain();
        final repository = SharedVideoAnimationRepository.forTesting(
          now: tester.binding.clock.now,
          decodeFrame: (_) async => throw AnimationDecodeException(item.$1),
          createImage: (_) async => throw StateError('must not upload'),
        );
        final lease = (await repository.acquire(
          key: _key(),
          path: '/not-logged',
          owner: MediaSessionOwner.decorative,
        ))!;
        lease.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 40));
        }
        expect(repository.debugSnapshot['failures'], 3);
        final work = ThermalWorkMetrics.shared.drain();
        expect(work['work_${item.$2.name}_delta'], 3);
        expect(work.toString(), isNot(contains('/not-logged')));
        final ticks = repository.debugSnapshot['schedulerTicks'];
        await tester.pump(const Duration(seconds: 5));
        expect(repository.debugSnapshot['schedulerTicks'], ticks);
        lease.release();
        await repository.disposeForTesting();
      },
    );
  }

  testWidgets(
    'duplicates advance deadlines but allocate and notify only new images',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final seed = (await tester.runAsync(_image))!;
      var reads = 0, images = 0, notifications = 0;
      ThermalWorkMetrics.shared.drain();
      Object? lastNativeContext;
      var lastNativeSequence = 0;
      var context = Object();
      var sequence = 1, edge = 2;
      final repository = SharedVideoAnimationRepository.forTesting(
        now: tester.binding.clock.now,
        decodeFrame: (_) async {
          reads++;
          final advanced =
              !identical(context, lastNativeContext) ||
              sequence != lastNativeSequence;
          lastNativeContext = context;
          lastNativeSequence = sequence;
          return AnimationDecodedFrame(
            frameAdvanced: advanced,
            bytes: Uint8List(edge * edge * 4),
            width: edge,
            height: edge,
            durationMs: 1000,
            context: context,
            sequence: sequence,
          );
        },
        createImage: (_) async {
          images++;
          return seed.clone();
        },
      );
      final lease = (await repository.acquire(
        key: _key(),
        path: '/fake',
        owner: MediaSessionOwner.decorative,
      ))!;
      lease.addListener(() => notifications++);
      await tester.pump(const Duration(seconds: 1));
      expect(
        reads,
        0,
        reason: 'Acquisition without confirmed visibility must stay cold.',
      );
      lease.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(microseconds: 33334));
      }
      expect(reads, inInclusiveRange(6, 7));
      expect(images, 1);
      expect(notifications, 1);
      sequence++;
      await tester.pump(const Duration(milliseconds: 34));
      expect(images, 2);
      context = Object();
      sequence = 1;
      await tester.pump(const Duration(milliseconds: 34));
      expect(
        images,
        3,
        reason: 'A new decoder epoch may reuse sequence numbers.',
      );
      edge = 4;
      await tester.pump(const Duration(milliseconds: 34));
      expect(
        images,
        4,
        reason: 'A changed geometry requires a new publication.',
      );
      final metrics = ThermalWorkMetrics.shared.drain();
      expect(metrics['work_videoImages_delta'], 4);
      expect(metrics['work_videoNewFrames_delta'], 3);
      expect(metrics['work_videoDuplicateFrames_delta'], greaterThan(0));
      lease.updateVisibility(visible: false, normalizedDistanceToCenter: 0);
      final stopped = reads;
      await tester.pump(const Duration(seconds: 1));
      expect(reads, stopped);
      lease.release();
      await repository.disposeForTesting();
      seed.dispose();
    },
  );

  testWidgets(
    'busy worker has no polling timer; late hidden result cannot create an image',
    (tester) async {
      final pending = Completer<AnimationDecodedFrame?>();
      var reads = 0, images = 0;
      final repository = SharedVideoAnimationRepository.forTesting(
        now: tester.binding.clock.now,
        decodeFrame: (_) {
          reads++;
          return pending.future;
        },
        createImage: (_) async {
          images++;
          return null;
        },
      );
      final lease = (await repository.acquire(
        key: _key(),
        path: '/fake',
        owner: MediaSessionOwner.decorative,
      ))!;
      lease.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
      await tester.pump(const Duration(microseconds: 1));
      final scans = repository.debugSnapshot['schedulerTicks'];
      await tester.pump(const Duration(seconds: 1));
      expect(reads, 1);
      expect(repository.debugSnapshot['schedulerTicks'], scans);
      lease.release();
      pending.complete(
        AnimationDecodedFrame(
          bytes: Uint8List(16),
          width: 2,
          height: 2,
          durationMs: 1000,
          context: Object(),
          sequence: 1,
        ),
      );
      await tester.pump();
      expect(images, 0);
      expect(repository.debugSnapshot['schedulerThreads'], 0);
      await repository.disposeForTesting();
    },
  );

  testWidgets('one-shot retains terminal frame and ceases scheduling', (
    tester,
  ) async {
    final seed = (await tester.runAsync(_image))!;
    final context = Object();
    var reads = 0;
    final repository = SharedVideoAnimationRepository.forTesting(
      now: tester.binding.clock.now,
      decodeFrame: (_) async {
        reads++;
        return AnimationDecodedFrame(
          bytes: Uint8List(16),
          width: 2,
          height: 2,
          durationMs: 100,
          context: context,
          sequence: 1,
        );
      },
      createImage: (_) async => seed.clone(),
    );
    final lease = (await repository.acquire(
      key: _key(once: true),
      path: '/fake',
      owner: MediaSessionOwner.decorative,
    ))!;
    lease.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
    await tester.pump();
    for (var i = 0; i < 4; i++) {
      await tester.pump(const Duration(milliseconds: 34));
    }
    expect(lease.completed, isTrue);
    expect(lease.image, isNotNull);
    final stopped = reads;
    await tester.pump(const Duration(seconds: 3));
    expect(reads, stopped);
    expect(repository.debugSnapshot['schedulerThreads'], 0);
    lease.release();
    await repository.disposeForTesting();
    seed.dispose();
  });
  testWidgets(
    'timeout quarantines the worker until native completion; hidden completion stays cold',
    (tester) async {
      ThermalWorkMetrics.shared.drain();
      final pending = Completer<AnimationDecodedFrame?>();
      var calls = 0;
      final repository = SharedVideoAnimationRepository.forTesting(
        now: tester.binding.clock.now,
        decodeFrame: (_) {
          calls++;
          return pending.future;
        },
        createImage: (_) async => throw StateError('must not upload'),
      );
      final lease = (await repository.acquire(
        key: _key(),
        path: '/fake',
        owner: MediaSessionOwner.decorative,
      ))!;
      lease.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
      await tester.pump(const Duration(microseconds: 1));
      await tester.pump(const Duration(seconds: 5));
      expect(calls, 1);
      expect(
        ThermalWorkMetrics.shared.drain()['work_videoOperationTimeouts_delta'],
        1,
      );
      expect(repository.debugSnapshot['busyWorkers'], 1);
      expect(repository.debugSnapshot['schedulerThreads'], 0);
      lease.release();
      pending.complete(null);
      await tester.pump();
      expect(repository.debugSnapshot['busyWorkers'], 0);
      expect(repository.debugSnapshot['textures'], 0);
      await repository.disposeForTesting();
    },
  );

  testWidgets(
    'an image completing after visibility loss is disposed rather than published',
    (tester) async {
      final pendingImage = Completer<ui.Image?>();
      final repository = SharedVideoAnimationRepository.forTesting(
        now: tester.binding.clock.now,
        decodeFrame: (_) async => AnimationDecodedFrame(
          bytes: Uint8List(16),
          width: 2,
          height: 2,
          durationMs: 1000,
          context: Object(),
          sequence: 1,
        ),
        createImage: (_) => pendingImage.future,
      );
      final lease = (await repository.acquire(
        key: _key(),
        path: '/fake',
        owner: MediaSessionOwner.decorative,
      ))!;
      lease.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
      await tester.pump(const Duration(microseconds: 1));
      lease.updateVisibility(visible: false, normalizedDistanceToCenter: 0);
      final late = (await tester.runAsync(_image))!;
      pendingImage.complete(late);
      await tester.pump();
      expect(late.debugDisposed, isTrue);
      expect(lease.image, isNull);
      expect(repository.debugSnapshot['schedulerThreads'], 0);
      lease.release();
      await repository.disposeForTesting();
    },
  );

  testWidgets('replaced source rejects the old decoder result', (tester) async {
    final pending = Completer<AnimationDecodedFrame?>();
    final seed = (await tester.runAsync(_image))!;
    final context = Object();
    var images = 0;
    AnimationDecodedFrame frame() => AnimationDecodedFrame(
      bytes: Uint8List(16),
      width: 2,
      height: 2,
      durationMs: 1000,
      context: context,
      sequence: 1,
    );
    final repository = SharedVideoAnimationRepository.forTesting(
      now: tester.binding.clock.now,
      decodeFrame: (request) =>
          request.path == '/old' ? pending.future : Future.value(frame()),
      createImage: (_) async {
        images++;
        return seed.clone();
      },
    );
    final old = (await repository.acquire(
      key: _key(),
      path: '/old',
      owner: MediaSessionOwner.decorative,
    ))!;
    old.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
    await tester.pump(const Duration(microseconds: 1));
    final next = (await repository.acquire(
      key: _key(),
      path: '/new',
      owner: MediaSessionOwner.decorative,
    ))!;
    next.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
    pending.complete(frame());
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pump(const Duration(milliseconds: 1));
    expect(images, 1);
    expect(old.image, isNull);
    expect(next.image, isNotNull);
    old.release();
    next.release();
    await repository.disposeForTesting();
    seed.dispose();
  });
  testWidgets(
    'recovery invalidates in-flight epochs and restores visible demand after drain',
    (tester) async {
      final pending = Completer<AnimationDecodedFrame?>();
      final seed = (await tester.runAsync(_image))!;
      final context = Object();
      var reads = 0, images = 0;
      AnimationDecodedFrame frame() => AnimationDecodedFrame(
        bytes: Uint8List(16),
        width: 2,
        height: 2,
        durationMs: 1000,
        context: context,
        sequence: 1,
      );
      final repository = SharedVideoAnimationRepository.forTesting(
        now: tester.binding.clock.now,
        decodeFrame: (_) =>
            ++reads == 1 ? pending.future : Future.value(frame()),
        createImage: (_) async {
          images++;
          return seed.clone();
        },
      );
      final lease = (await repository.acquire(
        key: _key(),
        path: '/fake',
        owner: MediaSessionOwner.decorative,
      ))!;
      lease.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
      await tester.pump(const Duration(microseconds: 1));
      repository.clearAll();
      pending.complete(frame());
      await tester.pump(const Duration(milliseconds: 1));
      await tester.pump(const Duration(milliseconds: 1));
      expect(images, 1, reason: 'Only the post-recovery epoch can publish.');
      expect(reads, 2);
      expect(lease.firstFrameReady, isTrue);
      lease.release();
      await repository.disposeForTesting();
      seed.dispose();
    },
  );
}
