import 'package:flutter_test/flutter_test.dart';
import 'package:navo/community_passport/badge_market_value.dart';
import 'package:navo/community_passport/badge_ton.dart';
import 'package:navo/community_passport/profile_badges.dart';

void main() {
  test(
    'profile actions distinguish custody, seller, pending and transferred items',
    () {
      final data = {
        'write': true,
        'wallet': 'abc',
        'items': [
          {'claim': 'a'},
          {'claim': 'b', 'active': true},
          {'claim': 'gift', 'transferPending': true},
        ],
        'sales': [
          for (final stage in [
            'prepare',
            'deposit',
            'listed',
            'sold',
            'returned',
            'obsolete',
          ])
            {'claim': stage, 'mine': true, 'stage': stage},
          {'claim': 'foreign', 'stage': 'listed', 'mine': false},
          {'claim': 'check', 'stage': 'listed', 'mine': true, 'pending': true},
          {
            'claim': 'recover',
            'stage': 'deposit',
            'mine': true,
            'recovery': true,
          },
        ],
      };
      final rows = profileSaleActions(data);
      expect(
        rows.keys,
        unorderedEquals([
          'a',
          'prepare',
          'deposit',
          'listed',
          'check',
          'recover',
        ]),
      );
      expect(rows['a'], badgeTonText('出售', 'Sell'));
      expect(rows['listed'], badgeTonText('管理挂单', 'Manage sale'));
      expect(rows['prepare'], badgeTonText('继续挂牌', 'Resume sale'));
      expect(profileSaleActions({...data, 'wallet': null}), isEmpty);
      expect(
        profileSaleActions({...data, 'write': false}).keys,
        unorderedEquals(['listed', 'recover', 'check']),
      );
    },
  );
  test(
    'market return carries only order id, no query or fragment capability',
    () {
      const id = '0063d18e-4a8f-4f18-8bf5-e911ac6ec87b';
      const url = 'navo://passport?market=$id';
      expect(marketReturnId(url), id);
      expect(marketReturnId('$url#secret'), isNull);
      expect(marketReturnId('$url&token=foo'), isNull);
      expect(isBadgeMarketUrl('https://badge.navo.im/market?tab=sell'), isTrue);
      expect(
        isBadgeMarketUrl('https://ton-testnet.navo.im/market#ticket'),
        isTrue,
      );
      expect(isBadgeMarketUrl('https://badge.navo.im/b/$id'), isFalse);
      expect(isBadgeMarketUrl('https://example.org/market'), isFalse);
    },
  );

  test(
    'numbered sale links stay separate from claims and wallet capabilities',
    () {
      const a = "0063d18e-4a8f-4f18-8bf5-e911ac6ec87b";
      const url = "https://badge.navo.im/market/$a";
      expect(badgeMarketLink(url), (id: a, link: null));
      expect(badgeMarketLink("$url#$a"), (id: a, link: a));
      for (final invalid in [
        '$url?x=1',
        '$url#',
        '$url#$a#$a',
        'https://badge.navo.im.evil/market/$a',
        'https://ton-testnet.navo.im/market#$a',
      ]) {
        expect(badgeMarketLink(invalid), isNull);
      }
    },
  );

  test('testnet quotes round trip as integers and split exactly', () {
    for (final price in ['0.1', '1.000001', '9.123456', '1000000']) {
      final n = badgeMarketPrice(price)!;
      expect(badgeMarketAmount(n), price);
      expect(n ~/ 40 * 38 + n ~/ 40 * 2, n);
    }
    expect(badgeMarketPrice('0,1'), 100000000);
    expect(badgeMarketAmount(25000025), '0.025000025');
    for (final invalid in [
      '0',
      '1000000.1',
      '0.00001',
      ' 1e8',
      '0.1000001',
      'NaN',
      '-3',
    ]) {
      expect(badgeMarketPrice(invalid), isNull);
    }
  });
  test('only send the ticket to the dedicated testnet gateway', () {
    final root = Uri.parse('https://ton-testnet.navo.im');
    final token = 'a' * 64;
    expect(badgeMarketTicket('$root/market#$token', root), isNotNull);
    for (final invalid in [
      'https://ton-testnet.navo.im.evil/market#$token',
      '$root/market?ticket=$token',
      '$root/wallet#$token',
      '$root/market#short',
      'https://attacker@ton-testnet.navo.im/market#$token',
    ]) {
      expect(badgeMarketTicket(invalid, root), isNull);
    }
  });
}
