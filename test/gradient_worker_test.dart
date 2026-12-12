import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/td_background_preview.dart';

void main() {
  testWidgets('worker preserves exact gradient pixels and reuses the cache', (
    tester,
  ) async {
    await tester.runAsync(() async {
      FreeformGradientCodec.clearForTesting();
      const colors = [Colors.red, Colors.green, Colors.blue];
      final before =
          FreeformGradientCodec.debugSnapshot['wallpaper_generated']!;
      final image = await FreeformGradientCodec.render(
        colors: colors,
        width: 200,
        height: 160,
        phase: 2,
        progress: 0.5,
      );
      expect(image, isNotNull);
      final data = await image!.toByteData(format: ui.ImageByteFormat.rawRgba);
      final expected = FreeformGradientCodec.renderPixelsForTesting(
        argb: colors.map((c) => c.toARGB32()).toList(),
        width: 200,
        height: 160,
        phase: 2,
        progress: 0.5,
      );
      expect(data!.buffer.asUint8List(), orderedEquals(expected));
      final second = await FreeformGradientCodec.render(
        colors: colors,
        width: 200,
        height: 160,
        phase: 2,
        progress: 0.5,
      );
      expect(
        FreeformGradientCodec.debugSnapshot['wallpaper_generated'],
        before + 1,
      );
      expect(
        FreeformGradientCodec.debugSnapshot['wallpaper_cache_bytes'],
        200 * 160 * 4,
      );
      image.dispose();
      second!.dispose();
      FreeformGradientCodec.clearForTesting();
      await FreeformGradientCodec.shutdownWorker();
      expect(FreeformGradientCodec.debugSnapshot['wallpaper_cache_bytes'], 0);
    });
  });
}
