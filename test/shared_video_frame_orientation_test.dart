import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/media/animation_work_policy.dart';
import 'package:navo/media/media_session_coordinator.dart';
import 'package:navo/media/shared_animation.dart';
import 'package:navo/media/shared_animation_frame_image.dart';
import 'package:navo/media/shared_video_animation_repository.dart';

const red = Color(0xffff0000), green = Color(0xff00ff00);
const blue = Color(0xff0000ff), yellow = Color(0xffffff00);

Future<ui.Image> quadrants() async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  for (final (rect, color) in [
    (const Rect.fromLTWH(0, 0, 4, 2), red),
    (const Rect.fromLTWH(4, 0, 4, 2), green),
    (const Rect.fromLTWH(0, 2, 4, 2), blue),
    (const Rect.fromLTWH(4, 2, 4, 2), yellow),
  ]) {
    canvas.drawRect(rect, Paint()..color = color);
  }
  final picture = recorder.endRecording();
  final image = await picture.toImage(8, 4);
  picture.dispose();
  return image;
}

void main() {
  for (final (rotation, size, expected) in [
    (0, const Size(80, 40), [red, green, blue, yellow]),
    (90, const Size(40, 80), [blue, red, yellow, green]),
    (180, const Size(80, 40), [yellow, blue, green, red]),
    (270, const Size(40, 80), [green, yellow, red, blue]),
    (-90, const Size(40, 80), [green, yellow, red, blue]),
  ]) {
    testWidgets('raw frame paints container rotation $rotation exactly once', (
      tester,
    ) async {
      final image = (await tester.runAsync(quadrants))!;
      final boundary = GlobalKey();
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SizedBox.fromSize(
              size: size,
              child: RepaintBoundary(
                key: boundary,
                child: ColoredBox(
                  color: const Color(0xff000000),
                  child: SharedAnimationFrameImage(
                    image: image,
                    physicalSizeBucket: 160,
                    rotationDegrees: rotation,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(() async {
        final output =
            await (tester.renderObject(find.byKey(boundary))
                    as RenderRepaintBoundary)
                .toImage(pixelRatio: 1);
        final pixels = (await output.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        var i = 0;
        for (final (x, y) in [(0.2, 0.2), (0.8, 0.2), (0.2, 0.8), (0.8, 0.8)]) {
          final offset =
              ((output.height * y).floor() * output.width +
                  (output.width * x).floor()) *
              4;
          final color = expected[i++];
          expect(
            pixels.getUint8(offset),
            closeTo((color.toARGB32() >> 16) & 255, 5),
          );
          expect(
            pixels.getUint8(offset + 1),
            closeTo((color.toARGB32() >> 8) & 255, 5),
          );
          expect(
            pixels.getUint8(offset + 2),
            closeTo(color.toARGB32() & 255, 5),
          );
        }
        output.dispose();
      });
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, same(image));
      await tester.pumpWidget(const SizedBox.shrink());
      image.dispose();
    });
  }

  testWidgets(
    'pixel aspect is applied before quarter turn without allocating a new source image',
    (tester) async {
      final image = (await tester.runAsync(quadrants))!;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: Center(
            child: SharedAnimationFrameImage(
              image: image,
              physicalSizeBucket: 160,
              rotationDegrees: 90,
              pixelAspectRatio: 2,
            ),
          ),
        ),
      );
      expect(tester.getSize(find.byType(FittedBox)), const Size(40, 160));
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, same(image));
      expect(find.byType(RawImage), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      image.dispose();
    },
  );

  testWidgets(
    'ordinary and invalid-PAR frames retain the original raw paint path',
    (tester) async {
      final image = (await tester.runAsync(quadrants))!;
      for (final par in [1.0, double.nan, 0.0, 101.0]) {
        await tester.pumpWidget(
          Directionality(
            textDirection: TextDirection.ltr,
            child: Center(
              child: SharedAnimationFrameImage(
                image: image,
                physicalSizeBucket: 160,
                rotationDegrees: 360,
                pixelAspectRatio: par,
              ),
            ),
          ),
        );
        expect(find.byType(FittedBox), findsNothing);
        expect(tester.getSize(find.byType(RawImage)), const Size(160, 80));
      }
      await tester.pumpWidget(const SizedBox.shrink());
      image.dispose();
    },
  );

  testWidgets(
    'shared leases retain each source transform across unchanged frames',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      AnimationResourceGovernor.shared.setLifecycle(
        foreground: true,
        compact: false,
        severePressure: false,
      );
      final image = (await tester.runAsync(quadrants))!;
      final context = Object();
      final reads = <String, int>{};
      var uploads = 0;
      final repository = SharedVideoAnimationRepository.forTesting(
        now: tester.binding.clock.now,
        decodeFrame: (request) async {
          final unchanged = (reads[request.path] ?? 0) > 0;
          reads[request.path] = (reads[request.path] ?? 0) + 1;
          return AnimationDecodedFrame(
            bytes: unchanged ? Uint8List(0) : Uint8List(128),
            width: 8,
            height: 4,
            durationMs: 1000,
            context: context,
            sequence: 1,
            unchanged: unchanged,
            frameAdvanced: !unchanged,
            rotationDegrees: request.path == '/rotated' ? 90 : 0,
            pixelAspectRatio: request.path == '/rotated' ? 2 : 1,
          );
        },
        createImage: (_) async {
          uploads++;
          return image.clone();
        },
      );
      Future<SharedVideoAnimationLease> acquire(int id, String path) async =>
          (await repository.acquire(
            key: SharedAnimationSourceKey(
              accountSlot: 0,
              fileId: id,
              format: SharedAnimationFormat.mpeg4,
              physicalSizeBucket: 64,
              mode: SharedAnimationMode.loop,
            ),
            path: path,
            owner: MediaSessionOwner.inlineChat,
          ))!;
      final first = await acquire(1, '/rotated');
      final duplicate = await acquire(1, '/rotated');
      final ordinary = await acquire(2, '/ordinary');
      for (final lease in [first, duplicate, ordinary]) {
        lease.updateVisibility(visible: true, normalizedDistanceToCenter: 0);
      }
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 34));
      }
      expect(first.image, isNotNull);
      expect(first.image, same(duplicate.image));
      expect(first.rotationDegrees, 90);
      expect(duplicate.pixelAspectRatio, 2);
      expect(ordinary.rotationDegrees, 0);
      expect(ordinary.pixelAspectRatio, 1);
      expect(uploads, 2);
      expect(reads['/rotated'], greaterThan(1));
      for (final lease in [first, duplicate, ordinary]) {
        lease.release();
      }
      await repository.disposeForTesting();
      image.dispose();
    },
  );
}
