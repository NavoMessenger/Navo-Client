import 'package:flutter_test/flutter_test.dart';
import 'package:navo/gift/gift_models.dart';
import 'package:navo/l10n/app_localizations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('GiftParse detects gift content types', () {
    expect(GiftParse.isGiftContentType('messageGift'), isTrue);
    expect(GiftParse.isGiftContentType('messageGiftedStars'), isTrue);
    expect(GiftParse.isGiftContentType('messageText'), isFalse);
  });

  test('GiftParse.messageGiftInfo parses regular gift', () {
    final info = GiftParse.messageGiftInfo({
      '@type': 'messageGift',
      'gift': {
        '@type': 'gift',
        'id': 42,
        'star_count': 15,
        'sticker': {
          '@type': 'sticker',
          'width': 100,
          'height': 100,
          'format': {'@type': 'stickerFormatWebp'},
          'sticker': {'@type': 'file', 'id': 9},
        },
      },
      'text': {'@type': 'formattedText', 'text': 'Happy birthday'},
      'is_private': true,
      'received_gift_id': 'abc',
    });
    expect(info, isNotNull);
    expect(info!.giftId, 42);
    expect(info.starCount, 15);
    expect(info.text, 'Happy birthday');
    expect(info.isPrivate, isTrue);
    expect(info.sticker?.hasVisual, isTrue);
  });

  test('GiftParse.previewText for stars gift', () {
    final text = GiftParse.previewText({
      '@type': 'messageGiftedStars',
      'star_count': 50,
    });
    expect(text.contains('50'), isTrue);
    expect(
      text.contains(AppStrings.t(AppStringKeys.tdMessageGift)) ||
          text.contains('🎁'),
      isTrue,
    );
  });

  test('GiftParse parses Premium gift code activation fields', () {
    final info = GiftParse.messageGiftInfo({
      '@type': 'messagePremiumGiftCode',
      'code': 'PREMIUM-CODE',
      'is_unclaimed': true,
      'month_count': 3,
      'day_count': 0,
      'text': {'@type': 'formattedText', 'text': 'Enjoy Premium'},
    });
    expect(info, isNotNull);
    expect(info!.isPremiumGiftCode, isTrue);
    expect(info.premiumGiftCode, 'PREMIUM-CODE');
    expect(info.isUnclaimed, isTrue);
    expect(info.monthCount, 3);
  });

  test('received gift copyWith preserves collectible presentation fields', () {
    const gift = ReceivedGiftItem(
      receivedGiftId: 'received',
      date: 1,
      isUpgraded: true,
      modelCustomEmojiId: 10,
      symbolCustomEmojiId: 20,
      centerColor: 1,
      edgeColor: 2,
      symbolColor: 3,
      canBeTransferred: true,
      sellStarCount: 25,
    );
    final updated = gift.copyWith(isSaved: true);
    expect(updated.isSaved, isTrue);
    expect(updated.isUpgraded, isTrue);
    expect(updated.modelCustomEmojiId, 10);
    expect(updated.symbolCustomEmojiId, 20);
    expect(updated.centerColor, 1);
    expect(updated.edgeColor, 2);
    expect(updated.symbolColor, 3);
    expect(updated.canBeTransferred, isTrue);
    expect(updated.sellStarCount, 25);
  });
}
