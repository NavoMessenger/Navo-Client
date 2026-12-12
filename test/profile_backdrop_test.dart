import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/td_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> durovChannel() => {
        '@type': 'chat',
        'id': -1001006503122,
        'title': 'Pavel Durov',
        'type': {
          '@type': 'chatTypeSupergroup',
          'supergroup_id': 1006503122,
          'is_channel': true,
        },
        'accent_color_id': 12,
        'profile_accent_color_id': 15,
        'profile_background_custom_emoji_id': '5424912684078348533',
        'emoji_status': {
          '@type': 'emojiStatus',
          'type': {
            '@type': 'emojiStatusTypeUpgradedGift',
            'upgraded_gift_id': '5821047735515611527',
            'gift_title': 'Party Sparkler #5277',
            'gift_name': 'PartySparkler-5277',
            'model_custom_emoji_id': '5228932931224887532',
            'symbol_custom_emoji_id': '5440687192718467343',
            'backdrop_colors': {
              '@type': 'upgradedGiftBackdropColors',
              'center_color': 3553080,
              'edge_color': 921359,
              'symbol_color': 7104616,
              'text_color': 9211793,
            },
          },
          'expiration_date': 0,
        },
      };

  test('chat emoji_status (upgraded gift) parses profile backdrop', () {
    final emoji = TDParse.peerEmojiStatus(durovChannel());
    expect(emoji.isCollectible, isTrue);
    expect(emoji.giftName, 'PartySparkler-5277');
    expect(emoji.giftTitle, 'Party Sparkler #5277');
    expect(emoji.customEmojiId, 5228932931224887532);
    expect(emoji.symbolCustomEmojiId, 5440687192718467343);
    expect(emoji.backdropCenterColor, 3553080);
    expect(emoji.backdropEdgeColor, 921359);
    expect(emoji.backdropSymbolColor, 7104616);
    expect(emoji.backdropTextColor, 9211793);
  });

  test('user profile_background_custom_emoji_id is a user-level field', () {
    final user = {
      '@type': 'user',
      'id': 42,
      'first_name': 'X',
      'profile_accent_color_id': 15,
      'profile_background_custom_emoji_id': '5424912684078348533',
      'emoji_status': null,
    };
    expect(user['profile_background_custom_emoji_id'], '5424912684078348533');
    // No collectible status → no gift backdrop fields.
    final emoji = TDParse.peerEmojiStatus(user);
    expect(emoji.isCollectible, isFalse);
    expect(emoji.backdropCenterColor, isNull);
  });
}
