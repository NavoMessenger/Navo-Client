import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/media_loading_backdrop.dart';

void main() {
  testWidgets(
    'shared album preview contains media on black without blur or tint',
    (tester) async {
      final bytes = await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        final canvas = ui.Canvas(recorder);
        canvas.drawRect(
          const Rect.fromLTWH(0, 0, 200, 100),
          Paint()..color = const Color(0xFFFF0000),
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(200, 100);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        picture.dispose();
        return data!.buffer.asUint8List();
      });
      final provider = MemoryImage(bytes!);
      final boundary = GlobalKey();
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 400,
              height: 400,
              child: RepaintBoundary(
                key: boundary,
                child: MediaViewerPlaceholder(
                  image: provider,
                  mediaIdentity: 'desktop-album-photo',
                ),
              ),
            ),
          ),
        ),
      );
      await tester.runAsync(
        () => precacheImage(provider, boundary.currentContext!),
      );
      await tester.pump();
      expect(find.byType(ImageFiltered), findsNothing);
      expect(find.byType(MediaLoadingBackdrop), findsNothing);
      expect(tester.widget<Image>(find.byType(Image)).fit, BoxFit.contain);
      await tester.runAsync(() async {
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await render.toImage();
        final raw = (await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        ))!;
        List<int> pixel(int x, int y) =>
            raw.buffer.asUint8List((y * image.width + x) * 4, 4);
        expect(pixel(200, 20), [0, 0, 0, 255]);
        expect(pixel(200, 200), [255, 0, 0, 255]);
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox.shrink());
      await provider.evict();
    },
  );
}
