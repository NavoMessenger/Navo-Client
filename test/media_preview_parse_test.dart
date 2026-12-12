import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  test('videoAttachment keeps minithumbnail when thumbnail.file is missing', () {
    final mini = base64Encode(Uint8List.fromList([0xFF, 0xD8, 0xFF]));
    final media = TDParse.videoAttachment({
      '@type': 'video',
      'duration': 12,
      'width': 1280,
      'height': 720,
      'minithumbnail': {
        '@type': 'minithumbnail',
        'width': 40,
        'height': 22,
        'data': mini,
      },
      'thumbnail': {
        '@type': 'thumbnail',
        'width': 320,
        'height': 180,
        // no file — common while thumb is still remote-only
      },
      'video': {
        '@type': 'file',
        'id': 42,
        'size': 1000,
      },
    });

    expect(media.video?.id, 42);
    expect(media.image, isNotNull);
    expect(media.image!.id, 0);
    expect(media.image!.miniThumb, isNotNull);
    expect(media.width, 1280);
    expect(media.height, 720);
  });

  test('videoAttachment uses thumbnail size when video size is missing', () {
    final media = TDParse.videoAttachment({
      '@type': 'video',
      'duration': 3,
      'thumbnail': {
        '@type': 'thumbnail',
        'width': 640,
        'height': 360,
        'file': {
          '@type': 'file',
          'id': 7,
          'size': 200,
        },
      },
      'video': {
        '@type': 'file',
        'id': 8,
        'size': 900,
      },
    });

    expect(media.image?.id, 7);
    expect(media.width, 640);
    expect(media.height, 360);
  });

  test('photoAttachment ignores tiny minithumbnail dimensions for layout', () {
    final mini = base64Encode(Uint8List.fromList([0xFF, 0xD8, 0xFF]));
    final media = TDParse.photoAttachment({
      '@type': 'photo',
      'minithumbnail': {
        '@type': 'minithumbnail',
        'width': 40,
        'height': 22,
        'data': mini,
      },
      'sizes': const <Map<String, dynamic>>[],
    });

    expect(media.image, isNotNull);
    expect(media.width, isNull);
    expect(media.height, isNull);
  });

  test('photoAttachment uses mid size file but largest dimensions', () {
    final media = TDParse.photoAttachment({
      '@type': 'photo',
      'sizes': [
        {
          '@type': 'photoSize',
          'type': 'm',
          'width': 320,
          'height': 240,
          'photo': {'@type': 'file', 'id': 1, 'size': 10},
        },
        {
          '@type': 'photoSize',
          'type': 'y',
          'width': 1280,
          'height': 960,
          'photo': {'@type': 'file', 'id': 2, 'size': 80},
        },
        {
          '@type': 'photoSize',
          'type': 'i',
          'width': 4032,
          'height': 3024,
          'photo': {'@type': 'file', 'id': 3, 'size': 4000},
        },
      ],
    });

    expect(media.width, 4032);
    expect(media.height, 3024);
    expect(media.image?.id, 2); // prefer ~1280 display file
  });
}
