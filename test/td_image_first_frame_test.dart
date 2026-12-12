import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/photo_avatar.dart';
import 'package:navo/tdlib/td_models.dart';

Future<ImageInfo> _frame(Color color) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder).drawColor(color, ui.BlendMode.src);
  final picture = recorder.endRecording();
  final image = await picture.toImage(2, 2);
  picture.dispose();
  return ImageInfo(image: image);
}

Widget _host(TdFileRef photo) => MaterialApp(
  home: Center(
    child: SizedBox(
      width: 100,
      height: 100,
      child: TDImage(photo: photo, cacheWidth: 32, cacheHeight: 32),
    ),
  ),
);

void main() {
  testWidgets(
    'sender upload shows the local image without a completed download',
    (tester) async {
      final file = File('assets/app_icon.png');
      await tester.runAsync(() async {
        await tester.pumpWidget(
          _host(
            TdFileRef(
              id: 7088,
              localPath: file.path,
              localIsUploadSource: true,
              size: await file.length(),
            ),
          ),
        );
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await tester.pump();
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Image &&
              w.image == ResizeImage.resizeIfNeeded(32, 32, FileImage(file)),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  for (final fails in [false, true]) {
    testWidgets('TDImage keeps mini through pending decode or failure: $fails', (
      tester,
    ) async {
      final file = File('assets/app_icon.png');
      final bytes = file.readAsBytesSync();
      final main = ResizeImage.resizeIfNeeded(32, 32, FileImage(file));
      final mini = ResizeImage.resizeIfNeeded(32, 32, MemoryImage(bytes));
      final cache = tester.binding.imageCache;
      cache.clear();
      cache.clearLiveImages();
      final mainFrame = Completer<ImageInfo>();
      final mainKey = await main.obtainKey(ImageConfiguration.empty);
      final miniKey = await mini.obtainKey(ImageConfiguration.empty);
      final miniFrame = await tester.runAsync(() => _frame(Colors.red));
      cache.putIfAbsent(
        mainKey,
        () => OneFrameImageStreamCompleter(mainFrame.future),
      );
      cache.putIfAbsent(
        miniKey,
        () => OneFrameImageStreamCompleter(Future.value(miniFrame)),
      );
      await tester.pumpWidget(
        _host(
          TdFileRef(
            id: fails ? 0 : 7001,
            miniThumb: bytes,
            localPath: file.path,
            localIsCompleted: true,
          ),
        ),
      );
      await tester.pump();
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
      expect(
        find.byWidgetPredicate((w) => w is Image && w.image == mini),
        findsOneWidget,
      );
      // Parent rebuilds do not remove the preview while the full file is pending.
      await tester.pumpWidget(
        _host(
          TdFileRef(
            id: fails ? 0 : 7001,
            miniThumb: Uint8List.fromList(bytes),
            localPath: file.path,
            localIsCompleted: true,
          ),
        ),
      );
      expect(
        find.byWidgetPredicate((w) => w is Image && w.image == mini),
        findsOneWidget,
      );
      if (fails) {
        mainFrame.completeError(StateError('broken still image'));
      } else {
        mainFrame.complete(await tester.runAsync(() => _frame(Colors.blue)));
      }
      await tester.pump();
      await tester.pump();
      expect(
        find.byWidgetPredicate((w) => w is Image && w.image == mini),
        fails ? findsOneWidget : findsNothing,
      );
      expect(tester.takeException(), isNull);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
      await tester.pumpWidget(const SizedBox());
      cache.clear();
      cache.clearLiveImages();
    });
  }
}
