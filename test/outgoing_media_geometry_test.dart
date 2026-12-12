import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:navo/chat/composer_local_media.dart';
import 'package:navo/chat/media_send_prepare.dart';
import 'package:navo/chat/outgoing_media_files.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('outgoing media geometry', () {
    test('keeps ordinary landscape geometry', () {
      final geometry = normalizeOutgoingMediaGeometry(
        encodedWidth: 1920,
        encodedHeight: 1080,
        source: OutgoingMediaProbeSource.fvpContainer,
      );
      expect(geometry, isNotNull);
      expect(geometry!.displayWidth, 1920);
      expect(geometry.displayHeight, 1080);
    });

    test('applies pixel aspect ratio before rotation exactly once', () {
      final geometry = normalizeOutgoingMediaGeometry(
        encodedWidth: 720,
        encodedHeight: 576,
        pixelAspectRatio: 16 / 15,
        rotationDegrees: 90,
        source: OutgoingMediaProbeSource.fvpContainer,
      );
      expect(geometry, isNotNull);
      expect(geometry!.displayWidth, 576);
      expect(geometry.displayHeight, 768);
    });

    test('normalizes negative quarter-turn rotation', () {
      final geometry = normalizeOutgoingMediaGeometry(
        encodedWidth: 1080,
        encodedHeight: 1920,
        rotationDegrees: -90,
        source: OutgoingMediaProbeSource.fvpContainer,
      );
      expect(geometry, isNotNull);
      expect(geometry!.rotationDegrees, 270);
      expect(geometry.displayWidth, 1920);
      expect(geometry.displayHeight, 1080);
    });

    test('falls back to square pixels for malformed PAR', () {
      final geometry = normalizeOutgoingMediaGeometry(
        encodedWidth: 640,
        encodedHeight: 480,
        pixelAspectRatio: double.nan,
        source: OutgoingMediaProbeSource.fvpContainer,
      );
      expect(geometry, isNotNull);
      expect(geometry!.pixelAspectRatio, 1);
      expect(geometry.displayWidth, 640);
      expect(geometry.displayHeight, 480);
    });

    test('rejects zero, oversized, and non-quarter-turn geometry', () {
      expect(
        normalizeOutgoingMediaGeometry(
          encodedWidth: 0,
          encodedHeight: 100,
          source: OutgoingMediaProbeSource.imageDecoder,
        ),
        isNull,
      );
      expect(
        normalizeOutgoingMediaGeometry(
          encodedWidth: outgoingMediaMaximumDimension + 1,
          encodedHeight: 100,
          source: OutgoingMediaProbeSource.imageDecoder,
        ),
        isNull,
      );
      expect(
        normalizeOutgoingMediaGeometry(
          encodedWidth: 100,
          encodedHeight: 100,
          rotationDegrees: 45,
          source: OutgoingMediaProbeSource.fvpContainer,
        ),
        isNull,
      );
    });

    test('oriented JPEG reports decoded display dimensions', () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-media-geometry-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final source = img.Image(width: 120, height: 80);
      source.exif.imageIfd.orientation = 6;
      final path = '${directory.path}/rotated.jpg';
      await File(path).writeAsBytes(img.encodeJpg(source));

      final geometry = await probeOutgoingMediaGeometry(
        path,
        kind: ComposerLocalMediaKind.photo,
      );

      // image's JPEG decoder bakes orientation and clears the EXIF tag.
      expect(geometry.encodedWidth, 80);
      expect(geometry.encodedHeight, 120);
      expect(geometry.displayWidth, 80);
      expect(geometry.displayHeight, 120);

      final content = await buildOutgoingPhotoContent(path);
      final photo = content['photo'] as Map<String, dynamic>;
      expect(photo['width'], 80);
      expect(photo['height'], 120);
      expect(photo['width'], isNot(0));
      expect(photo['height'], isNot(0));
    });

    test('invalid photo never degrades to a zero-sized payload', () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-media-invalid-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final path = '${directory.path}/invalid.jpg';
      await File(path).writeAsBytes(const [1, 2, 3, 4]);

      expect(
        () => probeOutgoingMediaGeometry(
          path,
          kind: ComposerLocalMediaKind.photo,
        ),
        throwsA(isA<OutgoingMediaGeometryException>()),
      );
    });

    test(
      'prepared output reuses worker geometry without decoding again',
      () async {
        final cache = OutgoingMediaGeometryCache();
        const path = '/path/owned/by/the/send-worker.jpg';
        final geometry = normalizeOutgoingMediaGeometry(
          encodedWidth: 1280,
          encodedHeight: 720,
          source: OutgoingMediaProbeSource.imageDecoder,
        )!;
        cache.remember(
          path,
          kind: ComposerLocalMediaKind.photo,
          geometry: geometry,
        );

        final content = await buildOutgoingPhotoContent(
          path,
          geometryCache: cache,
        );
        final photo = content['photo'] as Map<String, dynamic>;
        expect(photo['width'], 1280);
        expect(photo['height'], 720);
      },
    );

    test(
      'pads extreme photo ratios in both quality modes without changing the source',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navo-media-photo-ratio-',
        );
        const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          pathProvider,
          (_) async => directory.path,
        );
        addTearDown(() async {
          try {
            await OutgoingMediaFiles.flush();
            await directory.delete(recursive: true);
          } finally {
            messenger.setMockMethodCallHandler(pathProvider, null);
          }
        });

        for (final (width, height) in [(1280, 59), (59, 1280)]) {
          final sourcePath = '${directory.path}/source-${width}x$height.jpg';
          final source = img.Image(width: width, height: height);
          source.clear(img.ColorRgb8(24, 35, 44));
          img.fillRect(
            source,
            x1: width ~/ 3,
            y1: height ~/ 3,
            x2: width * 2 ~/ 3,
            y2: height * 2 ~/ 3,
            color: img.ColorRgb8(230, 160, 80),
          );
          final original = img.encodeJpg(source);
          await File(sourcePath).writeAsBytes(original);

          for (final quality in MediaSendQuality.values) {
            final cache = OutgoingMediaGeometryCache();
            final uploadPath = await prepareLocalMediaPath(
              sourcePath,
              kind: ComposerLocalMediaKind.photo,
              quality: quality,
              sendAsFile: false,
              geometryCache: cache,
            );
            addTearDown(() => OutgoingMediaFiles.release(uploadPath));
            expect(uploadPath, isNot(sourcePath));
            final decoded = img.decodeJpg(
              await File(uploadPath).readAsBytes(),
            )!;
            expect((
              decoded.width,
              decoded.height,
            ), width > height ? (1280, 64) : (64, 1280));
            expect(
              decoded.getPixel(decoded.width ~/ 2, decoded.height ~/ 2).r,
              closeTo(230, 8),
            );

            final content = await buildOutgoingPhotoContent(
              uploadPath,
              geometryCache: cache,
            );
            final photo = content['photo'] as Map<String, dynamic>;
            expect(content['@type'], 'inputMessagePhoto');
            expect(photo['photo']['path'], uploadPath);
            expect(
              (photo['width'], photo['height']),
              (decoded.width, decoded.height),
            );
          }
          expect(await File(sourcePath).readAsBytes(), original);
          expect(
            await prepareLocalMediaPath(
              sourcePath,
              kind: ComposerLocalMediaKind.photo,
              quality: MediaSendQuality.original,
              sendAsFile: true,
            ),
            sourcePath,
          );
        }

        final limitPath = '${directory.path}/limit.jpg';
        await File(
          limitPath,
        ).writeAsBytes(img.encodeJpg(img.Image(width: 1280, height: 64)));
        expect(
          await prepareLocalMediaPath(
            limitPath,
            kind: ComposerLocalMediaKind.photo,
            quality: MediaSendQuality.original,
            sendAsFile: false,
          ),
          limitPath,
        );
      },
    );

    test(
      'photo preparation returns resized JPEG and authoritative geometry',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'navo-media-prepare-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final sourcePath = '${directory.path}/large.png';
        await File(
          sourcePath,
        ).writeAsBytes(img.encodePng(img.Image(width: 2560, height: 1440)));
        const pathProvider = MethodChannel('plugins.flutter.io/path_provider');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(pathProvider, (call) async {
              if (call.method == 'getTemporaryDirectory') return directory.path;
              return null;
            });
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(pathProvider, null),
        );
        final cache = OutgoingMediaGeometryCache();

        final preparedPath = await prepareLocalMediaPath(
          sourcePath,
          kind: ComposerLocalMediaKind.photo,
          quality: MediaSendQuality.compressed,
          sendAsFile: false,
          geometryCache: cache,
        );
        addTearDown(() async {
          if (preparedPath != sourcePath) {
            try {
              await File(preparedPath).delete();
            } catch (_) {}
          }
        });

        expect(preparedPath, isNot(sourcePath));
        expect(await File(preparedPath).length(), greaterThan(0));
        final geometry = await cache.probe(
          preparedPath,
          kind: ComposerLocalMediaKind.photo,
        );
        expect(geometry.displayWidth, 1280);
        expect(geometry.displayHeight, 720);
      },
    );
  });
  test(
    'native sampled preparation keeps EXIF display orientation and bounded output',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-native-prepare-',
      );
      addTearDown(() => directory.delete(recursive: true));
      for (final orientation in [1, 2, 3, 4, 5, 6, 7, 8]) {
        final image = img.Image(width: 120, height: 80);
        image.exif.imageIfd.orientation = orientation;
        final path = '${directory.path}/source-$orientation.jpg';
        final bytes = img.encodeJpg(image);
        await File(path).writeAsBytes(bytes);
        final output = '${directory.path}/out-$orientation.jpg';
        final geometry = await preparePhotoWithNativeCodec(
          path,
          output,
          maxEdge: 60,
        );
        expect(geometry, isNotNull);
        final swapsAxes = orientation >= 5;
        expect(geometry!.displayWidth, swapsAxes ? 40 : 60);
        expect(geometry.displayHeight, swapsAxes ? 60 : 40);
        final decoded = img.decodeJpg(await File(output).readAsBytes())!;
        expect(decoded.width, geometry.displayWidth);
        expect(decoded.height, geometry.displayHeight);
        expect(await File(path).readAsBytes(), bytes);
      }
    },
  );

  test(
    'native sampled preparation caps a large photo before JPEG encoding',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-native-large-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final source = '${directory.path}/source.jpg';
      await File(
        source,
      ).writeAsBytes(img.encodeJpg(img.Image(width: 3200, height: 2400)));
      final watch = Stopwatch()..start();
      final geometry = await preparePhotoWithNativeCodec(
        source,
        '${directory.path}/out.jpg',
      );
      watch.stop();
      expect(geometry!.displayWidth, 1280);
      expect(geometry.displayHeight, 960);
      // A host-side sample, not a physical-phone frame-time assertion.
      debugPrint(
        'sampled 3200x2400 photo preparation: ${watch.elapsedMilliseconds} ms',
      );
    },
  );
}
