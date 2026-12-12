import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/media_preview_policy.dart';
import 'package:navo/components/display_image.dart';

Future<ImageInfo> resolve(ImageProvider provider) async {
  final stream = provider.resolve(ImageConfiguration.empty);
  final result = Completer<ImageInfo>();
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      result.complete(info);
      stream.removeListener(listener);
    },
    onError: (Object error, StackTrace? stack) {
      result.completeError(error, stack);
      stream.removeListener(listener);
    },
  );
  stream.addListener(listener);
  return result.future;
}

class _NativeHttpOverrides extends HttpOverrides {}

void main() {
  testWidgets('network previews use layout bounds and reuse nearby sizes', (
    tester,
  ) async {
    Widget preview(String imageUrl, double width) => MediaQuery(
      data: const MediaQueryData(devicePixelRatio: 2),
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: Center(
          child: SizedBox(
            width: width,
            height: 202.5,
            child: DisplayImage.network(
              imageUrl,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ),
      ),
    );

    const url = 'https://preview.invalid/creative.jpg';
    await tester.pumpWidget(preview(url, 360));
    final first = tester.widget<Image>(find.byType(Image));
    final firstProvider = first.image as DisplayImageProvider;
    expect((firstProvider.width, firstProvider.height), (768, 448));
    expect(tester.getSize(find.byType(Image)), const Size(360, 202.5));
    expect(first.gaplessPlayback, isTrue);

    await tester.pumpWidget(preview(url, 361));
    final resized = tester.widget<Image>(find.byType(Image));
    final resizedProvider = resized.image as DisplayImageProvider;
    expect((resizedProvider.width, resizedProvider.height), (768, 448));
    expect(resized.key, first.key);

    await tester.pumpWidget(preview('$url?new', 361));
    final replacement = tester.widget<Image>(find.byType(Image));
    expect(replacement.key, isNot(first.key));
  });

  test(
    'portrait previews keep enough pixels for the viewport at maximum zoom',
    () {
      final zoomHeight = mediaPreviewDecodeHeight(744, 2, maxZoom: 4);
      expect(zoomHeight, 6144);
      expect(mediaPreviewDecodeHeight(745, 2, maxZoom: 4), zoomHeight);
      final stillHeight = mediaPreviewDecodeHeight(744, 2);
      expect(stillHeight, 1536);
      final longImage = displayImageTargetSize(
        2160,
        16200,
        2048,
        zoomHeight,
        BoxFit.contain,
      );
      expect((longImage.width, longImage.height), (820, 6144));
      final thinImage = displayImageTargetSize(
        1,
        16384,
        2048,
        stillHeight,
        BoxFit.contain,
      );
      expect((thinImage.width, thinImage.height), (1, 1536));
      final ordinary = displayImageTargetSize(
        2000,
        4000,
        2048,
        zoomHeight,
        BoxFit.contain,
      );
      expect((ordinary.width, ordinary.height), (2000, 4000));
    },
  );

  test(
    'cover preserves source aspect and enough crop pixels, without enlargement',
    () {
      final cover = displayImageTargetSize(4000, 3000, 168, 168, BoxFit.cover);
      expect((cover.width, cover.height), (224, 168));
      final contain = displayImageTargetSize(
        4000,
        3000,
        168,
        168,
        BoxFit.contain,
      );
      expect((contain.width, contain.height), (168, 126));
      final portrait = displayImageTargetSize(
        3000,
        4000,
        168,
        168,
        BoxFit.cover,
      );
      expect((portrait.width, portrait.height), (168, 224));
      final small = displayImageTargetSize(32, 16, 168, 168, BoxFit.cover);
      expect((small.width, small.height), (32, 16));
    },
  );

  testWidgets(
    'preview decodes at real DPR; full-resolution provider remains independent',
    (tester) async {
      late Directory directory;
      late File file;
      await tester.runAsync(() async {
        directory = await Directory.systemTemp.createTemp(
          'navo-display-image-',
        );
        file = File('${directory.path}/wide.png');
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        canvas.drawColor(Colors.red, BlendMode.src);
        canvas.drawRect(
          const Rect.fromLTWH(600, 0, 600, 800),
          Paint()..color = Colors.blue,
        );
        final picture = recorder.endRecording();
        final image = await picture.toImage(1200, 800);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        await file.writeAsBytes(png!.buffer.asUint8List());
        image.dispose();
        picture.dispose();
      });
      for (final dpr in [1.0, 2.0, 3.0]) {
        final info = (await tester.runAsync(
          () => resolve(
            DisplayImageProvider(
              FileImage(file),
              width: (64 * dpr).ceil(),
              height: (64 * dpr).ceil(),
              fit: BoxFit.cover,
            ),
          ),
        ))!;
        await tester.pumpWidget(
          MediaQuery(
            data: MediaQueryData(devicePixelRatio: dpr),
            child: Directionality(
              textDirection: TextDirection.ltr,
              child: Center(
                child: DisplayImage.file(file, width: 64, height: 64),
              ),
            ),
          ),
        );
        final widget = tester.widget<Image>(find.byType(Image));
        final key = await widget.image.obtainKey(ImageConfiguration.empty);
        expect(key, isA<DisplayImageKey>());
        expect(info.image.height, (64 * dpr).ceil());
        expect(info.image.width, (96 * dpr).ceil());
        expect(tester.getSize(find.byType(Image)), const Size(64, 64));
        info.dispose();
      }
      final original = (await tester.runAsync(() => resolve(FileImage(file))))!;
      expect((original.image.width, original.image.height), (1200, 800));
      original.dispose();
      await tester.pumpWidget(const SizedBox());
      PaintingBinding.instance.imageCache.clear();
      await tester.runAsync(() => directory.delete(recursive: true));
    },
  );

  testWidgets('network badge previews decode for Retina and keep the source', (
    tester,
  ) async {
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.green, BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(1536, 1024);
      picture.dispose();
      final png = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      image.dispose();

      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        request.response.headers.contentType = ContentType('image', 'png');
        request.response.add(png.buffer.asUint8List());
        await request.response.close();
      });
      try {
        await HttpOverrides.runWithHttpOverrides(() async {
          final client = HttpClient();
          debugNetworkImageHttpClientProvider = () => client;
          final url = 'http://127.0.0.1:${server.port}/artwork.png';
          final widget = DisplayImage.network(url, width: 14, height: 14);
          ImageInfo? preview;
          ImageInfo? original;
          try {
            preview = await resolve(
              DisplayImageProvider(
                widget.source,
                width: 28,
                height: 28,
                fit: BoxFit.cover,
              ),
            );
            original = await resolve(widget.source);
            expect((preview.image.width, preview.image.height), (42, 28));
            expect((original.image.width, original.image.height), (1536, 1024));
          } finally {
            preview?.dispose();
            original?.dispose();
            debugNetworkImageHttpClientProvider = null;
            client.close(force: true);
            PaintingBinding.instance.imageCache.clear();
          }
        }, _NativeHttpOverrides());
      } finally {
        await server.close(force: true);
      }
    });
  });

  testWidgets('failed preview can decode on retry with the same identity', (
    tester,
  ) async {
    final directory = Directory.systemTemp.createTempSync(
      'navo-display-retry-',
    );
    final file = File('${directory.path}/later.png');
    final provider = DisplayImageProvider(
      FileImage(file),
      width: 32,
      height: 32,
      fit: BoxFit.cover,
    );
    await tester.runAsync(() async {
      await expectLater(resolve(provider), throwsA(isA<FileSystemException>()));
      final recorder = ui.PictureRecorder();
      Canvas(recorder).drawColor(Colors.green, BlendMode.src);
      final picture = recorder.endRecording();
      final image = await picture.toImage(64, 64);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
      picture.dispose();
      final info = await resolve(provider);
      expect(info.image.width, 32);
      info.dispose();
      PaintingBinding.instance.imageCache.clear();
      await directory.delete(recursive: true);
    });
  });
}
