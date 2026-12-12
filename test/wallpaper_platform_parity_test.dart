import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/td_background_preview.dart';
import 'package:navo/theme/wallpaper_render_policy.dart';

void main() {
  final references = <bool, Uint8List>{};
  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    for (final inverted in [false, true]) {
      testWidgets(
        '$platform uses the shared compositor and decode policy inverted=$inverted',
        (tester) async {
          debugDefaultTargetPlatformOverride = platform;
          try {
            expect(WallpaperRenderPolicy.decodeEdge(128, 96, 2), 256);
            expect(WallpaperRenderPolicy.decodeEdge(10000, 6000, 3), 2560);
            await tester.runAsync(() async {
              const palette = [Colors.red, Colors.green, Colors.blue];
              final image = await FreeformGradientCodec.render(
                colors: palette,
                width: 60,
                height: 80,
                phase: 3,
                progress: 0.5,
              );
              expect(image, isNotNull);
              final recorder = ui.PictureRecorder();
              Canvas(recorder).drawRect(
                const Rect.fromLTWH(0, 0, 4, 8),
                Paint()..color = const Color(0x80ffffff),
              );
              final patternPicture = recorder.endRecording();
              final pattern = await patternPicture.toImage(8, 8);
              patternPicture.dispose();
              final scene = WallpaperCompositorPainter(
                fills: palette,
                inverted: inverted,
                intensity: 50,
                brightness: Brightness.dark,
                fillImage: image,
                tileImage: pattern,
                tiledPattern: true,
              );
              final output = ui.PictureRecorder();
              scene.paint(Canvas(output), const Size(64, 32));
              final picture = output.endRecording();
              final rendered = await picture.toImage(64, 32);
              picture.dispose();
              final pixels = (await rendered.toByteData())!.buffer
                  .asUint8List();
              references.putIfAbsent(
                inverted,
                () => Uint8List.fromList(pixels),
              );
              expect(pixels, orderedEquals(references[inverted]!));
              rendered.dispose();
              pattern.dispose();
              image!.dispose();
              FreeformGradientCodec.clearForTesting();
            });
          } finally {
            debugDefaultTargetPlatformOverride = null;
          }
        },
      );
    }
  }
}
