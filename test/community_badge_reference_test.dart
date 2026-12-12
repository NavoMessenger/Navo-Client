import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/community_passport/community_badge_reference.dart';

Future<Uint8List> transparentPng(int width, int height) async {
  final recorder = ui.PictureRecorder();
  ui.Canvas(recorder);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'normalizes large icons preserving aspect ratio and transparency',
    () async {
      final reference = await CommunityBadgeReference.prepare(
        await transparentPng(1200, 600),
      );
      final codec = await ui.instantiateImageCodec(reference.bytes);
      final image = (await codec.getNextFrame()).image;
      try {
        expect(image.width, 511);
        expect(image.height, 256);
        expect(reference.bytes.length, lessThanOrEqualTo(512 * 1024));
        final pixels = await image.toByteData();
        expect(pixels!.getUint8(3), 0);
      } finally {
        image.dispose();
        codec.dispose();
      }
      expect(
        CommunityBadgeReference.restore(reference.dataUrl)!.bytes,
        reference.bytes,
      );
    },
  );

  test('old drafts and malformed references restore safely', () {
    expect(CommunityBadgeReference.restore(null), isNull);
    expect(CommunityBadgeReference.restore('file:///private/icon.png'), isNull);
    expect(
      CommunityBadgeReference.restore('data:image/png;base64,invalid'),
      isNull,
    );
    expect(
      CommunityBadgeReference.restore(
        'data:image/png;base64,${base64Encode(Uint8List(60))}',
      ),
      isNull,
    );
  });

  test('rejects oversized and undecodable source files', () async {
    await expectLater(
      CommunityBadgeReference.prepare(Uint8List(10 * 1024 * 1024 + 1)),
      throwsFormatException,
    );
    await expectLater(
      CommunityBadgeReference.prepare(Uint8List.fromList([1, 2, 3])),
      throwsA(anything),
    );
  });
}
