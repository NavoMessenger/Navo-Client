import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:navo/chat/tgs_frame_pictures.dart';

const _animation = {
  'v': '5.5.7',
  'fr': 30,
  'ip': 0,
  'op': 30,
  'w': 32,
  'h': 32,
  'layers': [
    {
      'ty': 1,
      'sw': 8,
      'sh': 8,
      'sc': '#ff0000',
      'ip': 0,
      'op': 30,
      'st': 0,
      'ks': {
        'o': {'k': 100},
        'r': {'k': 0},
        'a': {
          'k': [0, 0],
        },
        's': {
          'k': [100, 100],
        },
        'p': {
          'a': 1,
          'k': [
            {
              't': 0,
              's': [0, 0],
              'e': [20, 20],
              'o': {'x': 0.33, 'y': 0},
              'i': {'x': 0.67, 'y': 1},
            },
            {
              't': 30,
              's': [20, 20],
            },
          ],
        },
      },
    },
  ],
};

Future<List<int>> pixels(ui.Picture picture) async {
  final image = await picture.toImage(32, 32);
  final bytes = await image.toByteData();
  image.dispose();
  return bytes!.buffer.asUint8List().toList();
}

class _CountingDrawable extends LottieDrawable {
  _CountingDrawable(super.composition);
  int updates = 0;
  @override
  bool setProgress(double value) {
    updates++;
    return super.setProgress(value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'clearing loop history preserves the currently displayed picture',
    () async {
      final composition = await LottieComposition.fromBytes(
        utf8.encode(jsonEncode(_animation)),
      );
      final history = TgsPictureHistory();
      final frames = TgsFramePictures(
        drawable: LottieDrawable(composition),
        size: 32,
        history: history,
      );
      frames.pictureFor(0);
      final current = frames.pictureFor(0.5)!;
      final before = await pixels(current);
      expect(history.length, 1);
      history.clear();
      expect(history.length, 0);
      expect(history.bytes, 0);
      expect(identical(frames.pictureFor(0.5), current), isTrue);
      expect(await pixels(current), before);
      frames.dispose();
    },
  );

  test('one-shot playback retains only the displayed frame', () async {
    final composition = await LottieComposition.fromBytes(
      utf8.encode(jsonEncode(_animation)),
    );
    final history = TgsPictureHistory();
    final frames = TgsFramePictures(
      drawable: LottieDrawable(composition),
      size: 32,
      history: history,
      cacheHistory: false,
    );
    addTearDown(frames.dispose);
    frames.pictureFor(0);
    final current = frames.pictureFor(0.5)!;
    expect(history.bytes, 0);
    expect(frames.pictureFor(0.5), same(current));
    expect(await pixels(current), isNotEmpty);
  });

  test(
    'same rounded frame and loop cache hits skip layer graph updates',
    () async {
      final composition = await LottieComposition.fromBytes(
        utf8.encode(jsonEncode(_animation)),
      );
      final drawable = _CountingDrawable(composition);
      final frames = TgsFramePictures(
        drawable: drawable,
        size: 32,
        history: TgsPictureHistory(),
      );
      addTearDown(frames.dispose);
      final first = frames.pictureFor(0)!;
      final firstUpdates = drawable.updates;
      expect(identical(frames.pictureFor(0.001), first), isTrue);
      expect(drawable.updates, firstUpdates);
      final middle = frames.pictureFor(0.5)!;
      final recordedUpdates = drawable.updates;
      expect(identical(frames.pictureFor(0), first), isTrue);
      expect(identical(frames.pictureFor(0.5), middle), isTrue);
      expect(drawable.updates, recordedUpdates);
      final fresh = frames.pictureFor(0.9)!;
      expect(drawable.updates, recordedUpdates + 1);
      final reference = LottieDrawable(composition)..setProgress(0.9);
      final recorder = ui.PictureRecorder();
      reference.draw(
        Canvas(recorder),
        const Rect.fromLTWH(0, 0, 32, 32),
        fit: BoxFit.contain,
        alignment: Alignment.center,
      );
      final expected = recorder.endRecording();
      expect(await pixels(fresh), await pixels(expected));
      expected.dispose();
    },
  );

  test(
    'cached output matches custom and maximum frame-rate quantization',
    () async {
      final composition = await LottieComposition.fromBytes(
        utf8.encode(jsonEncode(_animation)),
      );
      for (final rate in [const FrameRate(15), FrameRate.max]) {
        final frames = TgsFramePictures(
          drawable: LottieDrawable(composition, frameRate: rate),
          size: 32,
          history: TgsPictureHistory(),
        );
        final reference = LottieDrawable(composition, frameRate: rate);
        for (final progress in [0.0, 0.1, 0.101, 0.5, 0.1, 0.9, 0.5, 1.0]) {
          reference.setProgress(progress);
          final recorder = ui.PictureRecorder();
          reference.draw(
            Canvas(recorder),
            const Rect.fromLTWH(0, 0, 32, 32),
            fit: BoxFit.contain,
            alignment: Alignment.center,
          );
          final expected = recorder.endRecording();
          expect(
            await pixels(frames.pictureFor(progress)!),
            await pixels(expected),
            reason: 'rate $rate progress $progress',
          );
          expected.dispose();
        }
        frames.dispose();
      }
    },
  );

  test('rounded frames and loop hits preserve exact uncached pixels', () async {
    final composition = await LottieComposition.fromBytes(
      utf8.encode(jsonEncode(_animation)),
    );
    final history = TgsPictureHistory();
    final frames = TgsFramePictures(
      drawable: LottieDrawable(composition),
      size: 32,
      history: history,
    );
    addTearDown(frames.dispose);
    final first = frames.pictureFor(0)!;
    expect(identical(frames.pictureFor(0.001), first), isTrue);
    final middle = frames.pictureFor(0.5)!;
    expect(identical(first, middle), isFalse);
    expect(identical(frames.pictureFor(0), first), isTrue);
    expect(history.length, 1);
    final reference = LottieDrawable(composition);
    for (final progress in [0.5, 0.9, 0.1, 0.5, 0.0, 1.0]) {
      final cached = frames.pictureFor(progress)!;
      reference.setProgress(progress);
      final recorder = ui.PictureRecorder();
      reference.draw(
        Canvas(recorder),
        const Rect.fromLTWH(0, 0, 32, 32),
        fit: BoxFit.contain,
        alignment: Alignment.center,
      );
      final fresh = recorder.endRecording();
      expect(
        await pixels(cached),
        await pixels(fresh),
        reason: 'progress $progress',
      );
      fresh.dispose();
    }
    frames.dispose();
    expect(history.length, 0);
    expect(history.bytes, 0);
    expect(frames.pictureFor(0), isNull);
  });

  test(
    'static animation retains one picture across progress changes',
    () async {
      final json = jsonDecode(jsonEncode(_animation)) as Map<String, dynamic>;
      json['layers'][0]['ks']['p'] = {
        'k': [0, 0],
      };
      final composition = await LottieComposition.fromBytes(
        utf8.encode(jsonEncode(json)),
      );
      final history = TgsPictureHistory();
      final frames = TgsFramePictures(
        drawable: LottieDrawable(composition),
        size: 32,
        history: history,
      );
      addTearDown(frames.dispose);
      final first = frames.pictureFor(0);
      for (final progress in [0.1, 0.5, 1.0, 0.0]) {
        expect(identical(frames.pictureFor(progress), first), isTrue);
      }
      expect(history.length, 0);
    },
  );

  test(
    'global eviction bounds all owners and preserves current frames',
    () async {
      final composition = await LottieComposition.fromBytes(
        utf8.encode(jsonEncode(_animation)),
      );
      final history = TgsPictureHistory(maxFrames: 2);
      final owners = List.generate(
        3,
        (_) => TgsFramePictures(
          drawable: LottieDrawable(composition),
          size: 32,
          history: history,
        ),
      );
      addTearDown(() {
        for (final owner in owners) {
          owner.dispose();
        }
      });
      for (final owner in owners) {
        for (final p in [0.0, 0.2, 0.4, 0.6]) {
          owner.pictureFor(p);
        }
        expect(history.length, lessThanOrEqualTo(2));
      }
      for (final owner in owners) {
        expect(await pixels(owner.pictureFor(0.6)!), isNotEmpty);
      }
      for (final owner in owners) {
        owner.dispose();
      }
      expect(history.bytes, 0);
      final noHistory = TgsPictureHistory(maxBytes: 0);
      final frames = TgsFramePictures(
        drawable: LottieDrawable(composition),
        size: 32,
        history: noHistory,
      );
      frames.pictureFor(0);
      expect(await pixels(frames.pictureFor(0.5)!), isNotEmpty);
      expect(noHistory.length, 0);
      frames.dispose();
    },
  );
}
