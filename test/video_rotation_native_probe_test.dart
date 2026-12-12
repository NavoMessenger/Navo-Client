import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:fvp/src/player.dart' show NativePlayerDeleteWorker;
import 'package:image/image.dart' as img;
import 'package:navo/chat/local_video_metadata.dart';
import 'package:navo/media/media_session_coordinator.dart';
import 'package:navo/media/shared_animation.dart';
import 'package:navo/media/shared_video_animation_repository.dart';

void main() {
  final fixtures = Platform.environment['NAVO_ROTATION_FIXTURES'];
  final frameworks = Platform.environment['NAVO_NATIVE_FRAMEWORKS'];
  testWidgets(
    'native display matrices survive raw decoding, poster generation and shared leases',
    (tester) async {
      await tester.runAsync(() async {
        final original = Directory.current;
        if (frameworks != null) {
          Directory.current = frameworks;
          DynamicLibrary.open(
            '$frameworks/FlutterMacOS.framework/Versions/A/FlutterMacOS',
          );
        }
        final repository = SharedVideoAnimationRepository.shared;
        AnimationResourceGovernor.shared.setLifecycle(
          foreground: true,
          compact: false,
          severePressure: false,
        );
        final cache = LocalVideoMetadata();
        try {
          for (final ccw in [0, 90, 180, 270]) {
            final path =
                '$fixtures/${ccw == 0 ? 'plain.mp4' : 'rotate$ccw.mov'}';
            final expectedClockwise = (360 - ccw) % 360;
            final probe = (await fvp.probeMediaMetadata(
              path,
              includePreview: true,
            ))!;
            final header = (await fvp.probeMediaMetadata(path))!;
            expect(
              (
                header.width,
                header.height,
                header.durationMilliseconds,
                header.rotationDegrees,
                header.pixelAspectRatio,
              ),
              (
                probe.width,
                probe.height,
                probe.durationMilliseconds,
                probe.rotationDegrees,
                probe.pixelAspectRatio,
              ),
            );
            expect(header.previewRgba, isNull);
            expect(probe.width, 160);
            expect(probe.height, 90);
            expect(
              ((probe.rotationDegrees % 360) + 360) % 360,
              expectedClockwise,
            );
            expect(
              probe.previewWidth,
              greaterThan(probe.previewHeight),
              reason:
                  'native readback is encoded landscape pixels, not a display-oriented frame',
            );
            final info = (await cache.load(path, thumbnail: true))!;
            final poster = img.decodeJpg(info.thumbnail!)!;
            expect(poster.width < poster.height, ccw == 90 || ccw == 270);
            final corner = poster.getPixel(5, 5);
            switch (ccw) {
              case 0:
                expect(corner.r, greaterThan(180));
                expect(corner.g, lessThan(50));
                expect(corner.b, lessThan(50));
              case 90:
                expect(corner.g, greaterThan(80));
                expect(corner.r, lessThan(50));
                expect(corner.b, lessThan(50));
              case 180:
                expect(corner.r, greaterThan(180));
                expect(corner.g, greaterThan(180));
                expect(corner.b, lessThan(50));
              case 270:
                expect(corner.b, greaterThan(180));
                expect(corner.r, lessThan(50));
                expect(corner.g, lessThan(50));
            }
            final lease = (await repository.acquire(
              key: SharedAnimationSourceKey(
                accountSlot: 0,
                fileId: 9000 + ccw,
                format: SharedAnimationFormat.mpeg4,
                physicalSizeBucket: 192,
                mode: SharedAnimationMode.loop,
              ),
              path: path,
              owner: MediaSessionOwner.inlineChat,
            ))!;
            final ready = Completer<void>();
            lease.addListener(() {
              if (lease.image != null && !ready.isCompleted) ready.complete();
            });
            lease.updateVisibility(
              visible: true,
              normalizedDistanceToCenter: 0,
            );
            await ready.future.timeout(const Duration(seconds: 10));
            expect(
              ((lease.rotationDegrees % 360) + 360) % 360,
              expectedClockwise,
            );
            expect(lease.pixelAspectRatio, 1);
            expect(lease.image!.width, 160);
            expect(lease.image!.height, 90);
            final raw = (await lease.image!.toByteData(
              format: ui.ImageByteFormat.rawRgba,
            ))!;
            expect(raw.getUint8(0), greaterThan(180));
            expect(raw.getUint8(1), lessThan(50));
            expect(raw.getUint8(2), lessThan(50));
            // No rotated copy is uploaded: each placement paints this same raw
            // image with the propagated display transform.
            print(
              'native rotation ccw=$ccw clockwise=${lease.rotationDegrees} raw=${lease.image!.width}x${lease.image!.height} poster=${poster.width}x${poster.height}',
            );
            lease.release();
          }
        } finally {
          await repository.disposeForTesting();
          await NativePlayerDeleteWorker.shutdown();
          Directory.current = original;
        }
      });
    },
    // Native libraries and generated quadrant clips are opt-in on CI.
    skip: fixtures == null || frameworks == null,
  );
}
