//
//  td_photo_parse_test.dart
//
//  Guards TDParse.bigPhoto: the high-resolution variant used for large avatar
//  previews (e.g. the bot editor). Must resolve profilePhoto.big, the largest
//  chatPhoto.size, and degrade to small / minithumbnail-only refs.
//

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_models.dart';

Map<String, dynamic> _size(int id, int width, int height) => {
  'type': 'x',
  'width': width,
  'height': height,
  'photo': {
    '@type': 'file',
    'id': id,
    'size': width * height,
    'expected_size': width * height,
  },
};

void main() {
  group('TDParse.bigPhoto', () {
    test('picks the largest chatPhoto size', () {
      final photo = TDParse.bigPhoto({
        'minithumbnail': {'data': 'AA==', 'width': 32, 'height': 32},
        'sizes': [
          _size(101, 160, 160),
          _size(102, 640, 640),
          _size(103, 320, 320),
        ],
      });
      expect(photo, isNotNull);
      expect(photo!.id, 102);
    });

    test('prefers profilePhoto.big over small', () {
      final photo = TDParse.bigPhoto({
        'small': {
          '@type': 'file',
          'id': 201,
          'size': 160,
          'expected_size': 160,
        },
        'big': {
          '@type': 'file',
          'id': 202,
          'size': 640,
          'expected_size': 640,
        },
      });
      expect(photo, isNotNull);
      expect(photo!.id, 202);
    });

    test('falls back to profilePhoto.small when big is missing', () {
      final photo = TDParse.bigPhoto({
        'small': {
          '@type': 'file',
          'id': 301,
          'size': 160,
          'expected_size': 160,
        },
      });
      expect(photo, isNotNull);
      expect(photo!.id, 301);
    });

    test('minithumbnail-only chatPhoto degrades to id 0 ref', () {
      final photo = TDParse.bigPhoto({
        'minithumbnail': {'data': 'AA==', 'width': 32, 'height': 32},
        'sizes': [],
      });
      expect(photo, isNotNull);
      expect(photo!.id, 0);
    });

    test('returns null without any photo data', () {
      expect(TDParse.bigPhoto(null), isNull);
      expect(TDParse.bigPhoto(const {}), isNull);
    });
  });
}
