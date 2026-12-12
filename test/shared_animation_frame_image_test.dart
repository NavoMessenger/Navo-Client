import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/media/shared_animation_frame_image.dart';

Future<ui.Image> solid(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(const Color(0xffff0000), BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  picture.dispose();
  return image;
}

void main() {
  for (final constraints in [
    const BoxConstraints(maxWidth: 96, maxHeight: 96),
    const BoxConstraints.tightFor(width: 48, height: 48),
    const BoxConstraints(maxWidth: 256, maxHeight: 256),
  ]) {
    testWidgets('native pixels retain legacy layout under $constraints', (
      tester,
    ) async {
      final native = await solid(64, 32);
      final enlarged = await solid(128, 64);
      addTearDown(native.dispose);
      addTearDown(enlarged.dispose);
      Widget host(Widget child) => Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: ConstrainedBox(constraints: constraints, child: child),
        ),
      );
      await tester.pumpWidget(
        host(
          RawImage(
            image: enlarged,
            fit: BoxFit.contain,
            filterQuality: FilterQuality.low,
          ),
        ),
      );
      final previousSize = tester.getSize(find.byType(RawImage));
      await tester.pumpWidget(
        host(SharedAnimationFrameImage(image: native, physicalSizeBucket: 128)),
      );
      expect(tester.getSize(find.byType(RawImage)), previousSize);
      final image = tester.widget<RawImage>(find.byType(RawImage));
      expect(identical(image.image, native), isTrue);
      expect(image.fit, BoxFit.contain);
      expect(image.filterQuality, FilterQuality.low);
      expect(
        tester.layers.whereType<PictureLayer>().any(
          (layer) => layer.willChangeHint,
        ),
        isTrue,
      );
      await tester.pumpWidget(const SizedBox());
    });
  }
}
