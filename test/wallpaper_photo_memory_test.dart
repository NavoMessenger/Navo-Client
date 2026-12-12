import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_image_loader.dart';
import 'package:navo/theme/background_store.dart';
import 'package:navo/theme/td_background_preview.dart';
import 'package:navo/theme/wallpaper_photo.dart';

void main() {
  testWidgets(
    'photo preview decodes to display bounds rather than original pixels',
    (tester) async {
      late Directory directory;
      late File file;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp(
          'navo-wallpaper-memory-',
        );
        file = File('${directory.path}/large.png');
        final recorder = ui.PictureRecorder();
        ui.Canvas(recorder).drawColor(Colors.blue, ui.BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(4096, 3072);
        picture.dispose();
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        await file.writeAsBytes(bytes!.buffer.asUint8List());
      });
      addTearDown(() async {
        TdFileCenter.shared.clearAllCachedPaths();
        PaintingBinding.instance.imageCache.clear();
        PaintingBinding.instance.imageCache.clearLiveImages();
        await directory.delete(recursive: true);
      });
      TdFileCenter.shared.rememberCompletedPath(717127, file.path);
      tester.view.devicePixelRatio = 2;
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          home: Center(
            child: SizedBox(
              width: 128,
              height: 96,
              child: TdBackgroundPreview(
                background: TdBackground(
                  id: 717127,
                  name: 'photo',
                  isDark: false,
                  isDefault: false,
                  type: 'backgroundTypeWallpaper',
                  documentFileId: 717127,
                ),
              ),
            ),
          ),
        ),
      );
      ui.Image? decoded;
      for (var attempt = 0; attempt < 100; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        final raw = find.byType(RawImage);
        if (raw.evaluate().isNotEmpty) {
          decoded = tester.renderObject<RenderImage>(raw.first).image;
          if (decoded != null) break;
        }
      }
      expect(decoded, isNotNull);
      expect(decoded!.width, lessThanOrEqualTo(256));
      expect(decoded.height, lessThanOrEqualTo(256));
      expect(decoded.width / decoded.height, closeTo(4 / 3, 0.01));
      // A retained navigator can keep its State while its image stream is
      // unmounted. Cold pixels may stay in the bounded LRU, never as live
      // images pinned by a hidden tab.
      await tester.pumpWidget(
        MaterialApp(
          home: TickerMode(
            enabled: false,
            child: WallpaperPhoto(path: file.path),
          ),
        ),
      );
      await tester.pump();
      expect(find.byType(RawImage), findsNothing);
      expect(PaintingBinding.instance.imageCache.liveImageCount, 0);
      await tester.pumpWidget(
        MaterialApp(home: WallpaperPhoto(path: file.path)),
      );
      for (var attempt = 0; attempt < 100; attempt++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
        final raw = find.byType(RawImage);
        if (raw.evaluate().isNotEmpty &&
            tester.renderObject<RenderImage>(raw.first).image != null) {
          break;
        }
      }
      final restored = tester
          .renderObject<RenderImage>(find.byType(RawImage))
          .image;
      expect(restored, isNotNull);
      expect(restored!.width, lessThanOrEqualTo(2560));
      expect(restored.width / restored.height, closeTo(4 / 3, 0.01));
      await tester.pumpWidget(const SizedBox());
    },
  );
}
