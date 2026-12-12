import 'dart:async';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/video_player_orientation.dart';

void main() {
  group('orientation acknowledgements', () {
    test(
      'in-flight rotation invalidates the previous portrait cache',
      () async {
        final gate = Completer<void>();
        final calls = <List<DeviceOrientation>>[];
        final queue = VideoOrientationRequestQueue((target) async {
          calls.add(target);
          if (target == kVideoPlayerManualLandscapeOrientations ||
              target.contains(DeviceOrientation.landscapeLeft)) {
            await gate.future;
          }
        });
        await queue.request(kAppPortraitPreferredOrientations);
        final opening = queue.request(kVideoPlayerManualLandscapeOrientations);
        await Future<void>.delayed(Duration.zero);
        final closing = queue.request(kAppPortraitPreferredOrientations);
        gate.complete();
        await Future.wait([opening, closing]);
        expect(calls, [
          kAppPortraitPreferredOrientations,
          kVideoPlayerManualLandscapeOrientations,
          kAppPortraitPreferredOrientations,
        ]);
      },
    );
    test('waits for native completion before restoring portrait', () async {
      final gate = Completer<void>();
      final calls = <List<DeviceOrientation>>[];
      final queue = VideoOrientationRequestQueue((target) async {
        calls.add(target);
        if (calls.length == 1) await gate.future;
      });
      final landscape = queue.request(kVideoPlayerManualLandscapeOrientations);
      await Future<void>.delayed(Duration.zero);
      final portrait = queue.request(kAppPortraitPreferredOrientations);
      expect(calls, hasLength(1));
      gate.complete();
      await Future.wait([landscape, portrait]);
      expect(calls, [
        kVideoPlayerManualLandscapeOrientations,
        kAppPortraitPreferredOrientations,
      ]);
    });

    test(
      'drops queued stale targets and caches only confirmed requests',
      () async {
        final calls = <List<DeviceOrientation>>[];
        final queue = VideoOrientationRequestQueue((target) async {
          calls.add(target);
        });
        await Future.wait([
          queue.request(kVideoPlayerManualLandscapeOrientations),
          queue.request(kVideoPlayerUnlockedOrientations),
          queue.request(kAppPortraitPreferredOrientations),
        ]);
        await queue.request(kAppPortraitPreferredOrientations);
        expect(calls, [kAppPortraitPreferredOrientations]);
      },
    );

    test('failed rotation can retry the same direction', () async {
      var attempts = 0;
      final queue = VideoOrientationRequestQueue((target) async {
        if (++attempts == 1)
          throw PlatformException(code: 'orientation_rejected');
      });
      await expectLater(
        queue.request(kVideoPlayerManualLandscapeOrientations),
        throwsA(isA<PlatformException>()),
      );
      await queue.request(kVideoPlayerManualLandscapeOrientations);
      expect(attempts, 2);
    });
  });
  group('videoPlayerShouldAutoLandscape', () {
    test('uses landscape only for a widescreen ordinary phone video', () {
      expect(
        videoPlayerShouldAutoLandscape(
          videoSize: const Size(1920, 1080),
          isPhoneFullscreen: true,
          looping: false,
        ),
        isTrue,
      );
    });

    test('keeps portrait for portrait, square, unknown, or looping media', () {
      for (final videoSize in <Size>[
        const Size(1080, 1920),
        const Size(1080, 1080),
        Size.zero,
      ]) {
        expect(
          videoPlayerShouldAutoLandscape(
            videoSize: videoSize,
            isPhoneFullscreen: true,
            looping: false,
          ),
          isFalse,
        );
      }
      expect(
        videoPlayerShouldAutoLandscape(
          videoSize: const Size(1920, 1080),
          isPhoneFullscreen: true,
          looping: true,
        ),
        isFalse,
      );
    });

    test('does not rotate non-phone fullscreen surfaces', () {
      expect(
        videoPlayerShouldAutoLandscape(
          videoSize: const Size(1920, 1080),
          isPhoneFullscreen: false,
          looping: false,
        ),
        isFalse,
      );
    });
  });
}
