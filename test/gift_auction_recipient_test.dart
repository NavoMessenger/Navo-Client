import 'package:flutter_test/flutter_test.dart';
import 'package:navo/gift/gift_auction_view.dart';

void main() {
  test('a new bid binds a real user to the exact amount and original text', () {
    final req = auctionBidRequest(
      '100',
      55,
      400,
      0,
      private: true,
      text: '@me t.me/me',
    );
    expect(req['user_id'], 55);
    expect(req['is_private'], true);
    expect(req['star_count'], 400);
    expect(req['text']['text'], '@me t.me/me');
    expect(() => auctionBidRequest('100', -1, 400, 0), throwsFormatException);
  });
  test(
    'an increase can never redirect the gift, rewrite text or change privacy',
    () {
      final req = auctionBidRequest(
        '100',
        55,
        500,
        400,
        private: false,
        text: 'new',
      );
      expect(req, {
        '@type': 'increaseGiftAuctionBid',
        'star_count': 500,
        'gift_id': '100',
      });
      expect(
        () => auctionBidRequest('100', 55, 400, 400),
        throwsFormatException,
      );
    },
  );
}
