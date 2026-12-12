import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fvp/fvp.dart' as fvp;
import 'package:fvp/mdk.dart' as mdk;
import 'package:fvp/src/player.dart' show NativePlayerDeleteWorker;
import 'package:image/image.dart' as img;
import 'package:navo/chat/local_video_metadata.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final path = Platform.environment['NAVO_NATIVE_MEDIA_PROBE'];
  final playSample = Platform.environment['NAVO_NATIVE_PLAYBACK_PROBE'] == '1';
  final expectedWidth =
      int.tryParse(
        Platform.environment['NAVO_NATIVE_MEDIA_PROBE_WIDTH'] ?? '',
      ) ??
      160;
  final expectedHeight =
      int.tryParse(
        Platform.environment['NAVO_NATIVE_MEDIA_PROBE_HEIGHT'] ?? '',
      ) ??
      90;
  test(
    'packaged native bridge produces a poster and plays decoded video frames',
    () async {
      final originalDirectory = Directory.current;
      final frameworks = Platform.environment['NAVO_NATIVE_FRAMEWORKS'];
      if (frameworks != null) {
        Directory.current = frameworks;
        DynamicLibrary.open(
          '$frameworks/FlutterMacOS.framework/Versions/A/FlutterMacOS',
        );
      }
      try {
        final header = await fvp.probeMediaMetadata(path!);
        expect(header, isNotNull);
        expect((header!.width, header.height), (expectedWidth, expectedHeight));
        expect(header.durationMilliseconds, greaterThan(0));
        expect(header.previewRgba, isNull);
        expect(fvp.pendingNativeDeleteCount, 0);

        final raw = await fvp.probeMediaMetadata(path, includePreview: true);
        expect(raw, isNotNull);
        expect((raw!.width, raw.height), (expectedWidth, expectedHeight));
        expect(raw.durationMilliseconds, header.durationMilliseconds);
        expect(raw.rotationDegrees, header.rotationDegrees);
        expect(raw.pixelAspectRatio, header.pixelAspectRatio);
        expect(raw.previewWidth, lessThanOrEqualTo(320));
        expect(raw.previewHeight, lessThanOrEqualTo(320));
        expect(raw.previewWidth, lessThanOrEqualTo(expectedWidth));
        expect(raw.previewHeight, lessThanOrEqualTo(expectedHeight));
        expect(
          raw.previewWidth / raw.previewHeight,
          closeTo(expectedWidth / expectedHeight, 1 / raw.previewHeight),
        );
        expect(raw.previewRgba, isNotNull);
        expect(
          raw.previewRgba!.length,
          raw.previewWidth * raw.previewHeight * 4,
        );
        final cache = LocalVideoMetadata();
        final info = await cache
            .load(path, thumbnail: true)
            .timeout(const Duration(seconds: 10));
        expect(info, isNotNull);
        expect(info!.metadata.width, expectedWidth);
        expect(info.metadata.height, expectedHeight);
        expect(info.metadata.durationMilliseconds, greaterThan(0));
        expect(info.thumbnail, isNotNull);
        final poster = img.decodeJpg(info.thumbnail!)!;
        expect(poster.width, greaterThan(0));
        expect(poster.width, lessThanOrEqualTo(320));
        expect(poster.height, lessThanOrEqualTo(320));
        expect(await cache.load(path), same(info));

        final chatCover = await LocalVideoMetadata.chatPoster.load(
          path,
          thumbnail: true,
        );
        if (Platform.environment['NAVO_NATIVE_POSTER_EXPECT_HDR'] == '1') {
          expect(chatCover, isNotNull);
          expect(chatCover!.thumbnail, isNull);
        } else {
          expect(chatCover?.thumbnail, isNotNull);
          final png = img.decodePng(chatCover!.thumbnail!)!;
          final longestEdge = png.width > png.height ? png.width : png.height;
          final sourceEdge = expectedWidth > expectedHeight
              ? expectedWidth
              : expectedHeight;
          expect(longestEdge, sourceEdge.clamp(1, 720));
          if (Platform.environment['NAVO_NATIVE_POSTER_EXPECT_GREEN'] == '1') {
            final center = png.getPixel(png.width ~/ 2, png.height ~/ 2);
            expect(center.g, greaterThan(100));
            expect(center.r, lessThan(10));
            expect(center.b, lessThan(10));
          }
        }
        expect(fvp.livePlayerCount, 0);
        expect(fvp.pendingNativeDeleteCount, 0);

        if (!playSample) return;
        final player = mdk.Player();
        try {
          player
            ..activeAudioTracks = const []
            ..videoDecoders = const ['FFmpeg:threads=1']
            ..setFrameCopyEnabled(true)
            ..setFrameCopyBounds(160, 90)
            ..media = path;
          final loaded = player.onMediaStatus.firstWhere(
            (event) => event.newValue.test(mdk.MediaStatus.loaded),
          );
          expect(
            await player
                .prepare(boost: false)
                .timeout(const Duration(seconds: 5)),
            greaterThanOrEqualTo(0),
          );
          await loaded.timeout(const Duration(seconds: 5));
          player.state = mdk.PlaybackState.playing;
          final playback = Stopwatch()..start();
          var sequence = 0;
          var decodedFrames = 0;
          while (playback.elapsed < const Duration(seconds: 5)) {
            final frame = await player
                .copyCurrentFrame(
                  width: 160,
                  height: 90,
                  afterSequence: sequence,
                )
                .timeout(const Duration(seconds: 2));
            if (frame != null && !frame.unchanged) {
              expect(frame.sequence, greaterThan(sequence));
              expect(frame.bytes.length, 160 * 90 * 4);
              sequence = frame.sequence;
              if (++decodedFrames >= 2) break;
            }
            await Future<void>.delayed(const Duration(milliseconds: 25));
          }
          expect(decodedFrames, greaterThanOrEqualTo(2));
          player.state = mdk.PlaybackState.paused;
          expect(
            await player
                .seek(
                  position: 100,
                  flags: const mdk.SeekFlag(mdk.SeekFlag.fromStart),
                )
                .timeout(const Duration(seconds: 5)),
            greaterThanOrEqualTo(0),
          );
        } finally {
          await player.dispose();
        }
      } finally {
        await NativePlayerDeleteWorker.shutdown();
        Directory.current = originalDirectory;
      }
    },
    skip: path == null
        ? 'Set NAVO_NATIVE_MEDIA_PROBE and framework search paths for the isolated native probe.'
        : false,
  );
}
