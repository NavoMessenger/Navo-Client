import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/first_frame_image.dart';

class _DelayedImage extends ImageProvider<_DelayedImage> {
  final decoded = Completer<ImageInfo>();

  @override
  Future<_DelayedImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    _DelayedImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(decoded.future);
}

Future<ImageInfo> _frame() async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawPaint(ui.Paint()..color = const Color(0xff4488ff));
  final picture = recorder.endRecording();
  final image = await picture.toImage(2, 2);
  picture.dispose();
  return ImageInfo(image: image);
}

Widget _host(ImageProvider? provider, String preview, {Object? identity}) =>
    Directionality(
      textDirection: TextDirection.ltr,
      child: SizedBox(
        width: 200,
        height: 200,
        child: FirstFrameImage(
          image: provider,
          placeholder: Text(preview),
          mediaIdentity: identity,
        ),
      ),
    );

void main() {
  testWidgets(
    'content callback waits for a decoded frame and stops after disposal',
    (tester) async {
      final provider = _DelayedImage();
      var frames = 0;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 100,
            height: 100,
            child: FirstFrameImage(
              image: provider,
              placeholder: const Text('loading'),
              onFrame: () => frames++,
            ),
          ),
        ),
      );
      expect(frames, 0);
      provider.decoded.complete(await tester.runAsync(_frame));
      await tester.pumpAndSettle();
      expect(frames, greaterThan(0));
      await tester.pumpWidget(const SizedBox.shrink());
      final disposedFrames = frames;
      await tester.pump();
      expect(frames, disposedFrames);
    },
  );

  testWidgets('preview remains until decoding completes, including rebuilds', (
    tester,
  ) async {
    final provider = _DelayedImage();
    await tester.pumpWidget(_host(null, 'preview'));
    expect(find.text('preview'), findsOneWidget);
    await tester.pumpWidget(_host(provider, 'preview'));
    await tester.pumpWidget(_host(provider, 'preview'));
    expect(find.text('preview'), findsOneWidget);
    provider.decoded.complete(await tester.runAsync(_frame));
    await tester.pumpAndSettle();
    expect(find.text('preview'), findsNothing);
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
  });

  testWidgets(
    'same media resize retains decoded pixels; a new identity clears them',
    (tester) async {
      final first = _DelayedImage();
      final resized = _DelayedImage();
      final other = _DelayedImage();
      await tester.pumpWidget(_host(first, 'preview', identity: 'media-a'));
      first.decoded.complete(await tester.runAsync(_frame));
      await tester.pumpAndSettle();
      final pixels = tester.widget<RawImage>(find.byType(RawImage)).image;
      await tester.pumpWidget(_host(resized, 'preview', identity: 'media-a'));
      expect(
        tester.widget<RawImage>(find.byType(RawImage)).image,
        same(pixels),
      );
      await tester.pumpWidget(
        _host(other, 'other preview', identity: 'media-b'),
      );
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNull);
      expect(find.text('other preview'), findsOneWidget);
      resized.decoded.complete(await tester.runAsync(_frame));
      other.decoded.complete(await tester.runAsync(_frame));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'new media shows its own preview while decoding, then recovers on error',
    (tester) async {
      final first = _DelayedImage();
      final next = _DelayedImage();
      await tester.pumpWidget(_host(first, 'first preview'));
      first.decoded.complete(await tester.runAsync(_frame));
      await tester.pumpAndSettle();
      await tester.pumpWidget(_host(next, 'next preview'));
      expect(find.text('first preview'), findsNothing);
      expect(find.text('next preview'), findsOneWidget);
      expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNull);
      next.decoded.completeError(StateError('decode failed'));
      await tester.pump();
      expect(find.text('next preview'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
