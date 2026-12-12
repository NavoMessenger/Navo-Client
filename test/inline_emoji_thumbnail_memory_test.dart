import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/inline_emoji_thumbnail_cache.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late File source;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('navo-thumb-memory-');
    source = File('${directory.path}/thumb.png');
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawColor(const ui.Color(0xff123456), ui.BlendMode.src);
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, 40, 24),
      ui.Paint()..color = const ui.Color(0xffabcdef),
    );
    final picture = recorder.endRecording();
    final image = await picture.toImage(128, 64);
    picture.dispose();
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    await source.writeAsBytes(png!.buffer.asUint8List());
  });

  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await directory.delete(recursive: true);
  });

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    test(
      '$platform thumbnails retain one image owner and no second LRU',
      () async {
        debugDefaultTargetPlatformOverride = platform;
        final cache = InlineEmojiThumbnailCache.forTesting(
          resolvePath: (_, _) async => source.path,
        );
        addTearDown(cache.dispose);
        final flutterCache = PaintingBinding.instance.imageCache;
        flutterCache.clear();
        flutterCache.clearLiveImages();
        final leases = await Future.wait([
          for (var i = 0; i < 24; i++)
            cache.acquire(
              key: const InlineEmojiThumbnailKey(
                accountSlot: 1,
                fileId: 42,
                physicalSizeBucket: 96,
              ),
              file: TdFileRef(id: 42),
              configuration: ImageConfiguration.empty,
            ),
        ]);
        expect(leases, everyElement(isNotNull));
        final image = leases.first!.image;
        expect(image.width, 96);
        expect(image.height, 64); // Same no-upscale policy as ResizeImage.
        expect(leases.every((lease) => identical(lease!.image, image)), isTrue);
        expect(image.debugGetOpenHandleStackTraces(), hasLength(1));
        expect(cache.entryCount, 1);
        expect(cache.decodedBytes, 96 * 64 * 4);
        expect(flutterCache.currentSizeBytes, 0);
        expect(flutterCache.liveImageCount, 0);

        cache.clearInactive();
        expect(image.debugDisposed, isFalse);
        for (final lease in leases) {
          lease!.release();
          lease.release(); // Releasing twice cannot steal another view's lease.
        }
        cache.clearInactive();
        expect(cache.decodedBytes, 0);
        expect(cache.entryCount, 0);
        expect(image.debugDisposed, isTrue);
      },
    );
  }

  test(
    'owned decode is pixel-identical to the previous ResizeImage path',
    () async {
      final provider = ResizeImage(FileImage(source), width: 96, height: 96);
      final stream = provider.resolve(ImageConfiguration.empty);
      final ready = Completer<ImageInfo>();
      late ImageStreamListener listener;
      listener = ImageStreamListener((info, _) {
        stream.removeListener(listener);
        ready.complete(info);
      }, onError: ready.completeError);
      stream.addListener(listener);
      final previous = await ready.future;
      addTearDown(previous.dispose);
      final cache = InlineEmojiThumbnailCache.forTesting(
        resolvePath: (_, _) async => source.path,
      );
      addTearDown(cache.dispose);
      final lease = await cache.acquire(
        key: const InlineEmojiThumbnailKey(
          accountSlot: 1,
          fileId: 42,
          physicalSizeBucket: 96,
        ),
        file: TdFileRef(id: 42),
        configuration: ImageConfiguration.empty,
      );
      expect(lease, isNotNull);
      final oldPixels = await previous.image.toByteData();
      final newPixels = await lease!.image.toByteData();
      expect(newPixels!.buffer.asUint8List(), oldPixels!.buffer.asUint8List());
      lease.release();
    },
  );

  test(
    'concurrent oversized requests are rejected without stale leases',
    () async {
      final cache = InlineEmojiThumbnailCache.forTesting(
        resolvePath: (_, _) async => source.path,
        maximumBytes: 64,
      );
      addTearDown(cache.dispose);
      final leases = await Future.wait([
        for (var i = 0; i < 8; i++)
          cache.acquire(
            key: const InlineEmojiThumbnailKey(
              accountSlot: 1,
              fileId: 42,
              physicalSizeBucket: 96,
            ),
            file: TdFileRef(id: 42),
            configuration: ImageConfiguration.empty,
          ),
      ]);
      expect(leases, everyElement(isNull));
      expect(cache.decodedBytes, 0);
      expect(cache.entryCount, 0);
    },
  );
}
