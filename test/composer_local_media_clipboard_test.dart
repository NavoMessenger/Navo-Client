import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/composer_local_media.dart';

void main() {
  test('recognises image clipboard bytes without a filename or MIME', () {
    expect(
      imageMimeFromBytes(
        Uint8List.fromList([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]),
      ),
      'image/png',
    );
    expect(
      imageMimeFromBytes(Uint8List.fromList([0xff, 0xd8, 0xff, 0xe0])),
      'image/jpeg',
    );
    expect(imageMimeFromBytes(Uint8List.fromList([0x01, 0x02, 0x03])), isNull);
  });

  test('recognises desktop picker video extensions as video media', () {
    for (final path in <String>[
      '/tmp/clip.3gp',
      '/tmp/clip.avi',
      '/tmp/clip.mpeg',
      '/tmp/clip.wmv',
    ]) {
      expect(classifyLocalMedia(path), ComposerLocalMediaKind.video);
    }
  });
}
