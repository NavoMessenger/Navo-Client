import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  test(
    'profile photos preserve cached paths and a progressive small variant',
    () {
      final photo = <String, dynamic>{
        'small': {
          'id': 11,
          'local': {
            'path': '/profile-small.jpg',
            'is_downloading_completed': true,
          },
        },
        'big': {
          'id': 12,
          'local': {
            'path': '/profile-big.jpg',
            'is_downloading_completed': true,
          },
        },
      };
      expect(TDParse.smallPhoto(photo)?.localPath, '/profile-small.jpg');
      final big = TDParse.bigPhoto(photo)!;
      expect(big.localPath, '/profile-big.jpg');
      expect(big.localIsCompleted, isTrue);
      expect(big.thumbnail?.localPath, '/profile-small.jpg');
      expect(TDParse.bigPhoto({'small': photo['small']})?.thumbnail, isNull);
    },
  );
  group('chatPhoto avatar parsing', () {
    Map<String, dynamic> chatPhoto({int? emojiId, int animationId = 0}) {
      return {
        'id': 123,
        'added_date': 1000,
        'minithumbnail': {'width': 40, 'height': 40, 'data': 'x'},
        'sizes': [
          {
            'type': 's',
            'width': 100,
            'height': 100,
            'photo': {'id': 11, 'size': 100},
          },
          {
            'type': 'm',
            'width': 200,
            'height': 200,
            'photo': {'id': 12, 'size': 200},
          },
        ],
        if (animationId != 0)
          'animation': {
            'length': 2,
            'file': {'id': animationId, 'size': 999},
            'main_frame_timestamp': 0.5,
          },
        if (emojiId != null)
          'sticker': {
            'type': {
              '@type': 'chatPhotoStickerTypeCustomEmoji',
              'custom_emoji_id': emojiId,
            },
            'background_fill': {'@type': 'backgroundFillSolid', 'color': 0},
          },
      };
    }

    test('emoji sticker id is parsed from chatPhotoStickerTypeCustomEmoji', () {
      expect(TDParse.chatPhotoEmojiStickerId(chatPhoto(emojiId: 777)), 777);
      expect(TDParse.chatPhotoEmojiStickerId(chatPhoto()), 0);
    });

    test('chatPhotoAvatarRef carries image, animation and emoji id', () {
      final ref = TDParse.chatPhotoAvatarRef(
        chatPhoto(emojiId: 42, animationId: 99),
      );
      expect(ref, isNotNull);
      expect(ref!.id, 12); // best (largest) photo size
      expect(ref.animation?.id, 99);
      expect(ref.emojiStickerId, 42);
    });

    test('chatPhotoAvatarRef without sticker keeps emoji id 0', () {
      final ref = TDParse.chatPhotoAvatarRef(chatPhoto());
      expect(ref!.emojiStickerId, 0);
      expect(ref.animation, isNull);
    });

    test('copyWith preserves fields and updates emoji id', () {
      final ref = TDParse.chatPhotoAvatarRef(chatPhoto(emojiId: 1))!;
      final next = ref.copyWith(emojiStickerId: 5);
      expect(next.emojiStickerId, 5);
      expect(next.id, ref.id);
    });
  });
}
