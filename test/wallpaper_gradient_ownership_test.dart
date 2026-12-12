import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/wallpaper_gradient_codec.dart';

void main() {
  testWidgets(
    'oversized concurrent frames are shared but never pinned outside the LRU budget',
    (tester) async {
      await tester.runAsync(() async {
        FreeformGradientCodec.clearForTesting();
        final before =
            FreeformGradientCodec.debugSnapshot['wallpaper_generated']!;
        final frames = await Future.wait([
          for (var i = 0; i < 4; i++)
            FreeformGradientCodec.render(
              colors: const [Colors.red, Colors.green, Colors.blue],
              width: 1024,
              height: 513,
            ),
        ]);
        expect(frames, everyElement(isNotNull));
        expect(
          FreeformGradientCodec.debugSnapshot['wallpaper_generated'],
          before + 1,
        );
        expect(FreeformGradientCodec.debugSnapshot['wallpaper_cache_bytes'], 0);
        expect(FreeformGradientCodec.debugSnapshot['wallpaper_inflight'], 0);
        expect(
          frames.skip(1).every((image) => image!.isCloneOf(frames.first!)),
          true,
        );
        frames.first!.dispose();
        expect(frames.last!.debugDisposed, false);
        for (final frame in frames.skip(1)) {
          frame!.dispose();
        }
        FreeformGradientCodec.clearForTesting();
        await FreeformGradientCodec.shutdownWorker();
      });
    },
  );
  testWidgets(
    'pressure during overlapping frame completion preserves returned handles',
    (tester) async {
      await tester.runAsync(() async {
        FreeformGradientCodec.clearForTesting();
        final frames = await Future.wait([
          for (var phase = 0; phase < 8; phase++)
            FreeformGradientCodec.render(
              colors: const [Colors.red, Colors.green, Colors.blue],
              width: 60,
              height: 80,
              phase: phase,
            ).then((image) {
              if (phase == 0) FreeformGradientCodec.clearForMemoryPressure();
              return image;
            }),
        ]);
        expect(frames.first, isNotNull);
        for (final image in frames.whereType<ui.Image>()) {
          expect(image.debugDisposed, false);
          expect(await image.toByteData(), isNotNull);
          image.dispose();
        }
        FreeformGradientCodec.clearForTesting();
        await FreeformGradientCodec.shutdownWorker();
      });
    },
  );
}
