//
//  bot_ton_revenue_test.dart
//
//  Guards the Navo TDLib fork extension for bot/channel TON revenue:
//  request builders, TonRevenueStatistics parsing and TON formatting.
//

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/monetization/monetization_models.dart';

void main() {
  const owner = {
    '@type': 'messageSenderUser',
    'user_id': 123,
  };

  group('MonetizationApi request builders', () {
    test('peerTonRevenueStatisticsRequest', () {
      expect(
        MonetizationApi.peerTonRevenueStatisticsRequest(
          owner: owner,
          isDark: true,
        ),
        {
          '@type': 'getPeerTonRevenueStatistics',
          'owner_id': owner,
          'is_dark': true,
        },
      );
    });

    test('tonRevenueTransactionsRequest', () {
      expect(
        MonetizationApi.tonRevenueTransactionsRequest(
          owner: owner,
          offset: 'abc',
          limit: 25,
        ),
        {
          '@type': 'getTonRevenueTransactions',
          'owner_id': owner,
          'offset': 'abc',
          'limit': 25,
        },
      );
    });

    test('tonRevenueWithdrawalRequest', () {
      expect(
        MonetizationApi.tonRevenueWithdrawalRequest(
          owner: owner,
          password: 'pw',
        ),
        {
          '@type': 'getTonRevenueWithdrawalUrl',
          'owner_id': owner,
          'password': 'pw',
        },
      );
    });
  });

  group('TonRevenueStatistics', () {
    test('parses status, usd_rate and graph', () {
      final stats = TonRevenueStatistics.fromJson({
        'revenue_by_day_graph': {'@type': 'statisticalGraph'},
        'status': {
          'total_amount': 3000000000,
          'balance_amount': 1000000000,
          'available_amount': 500000000,
          'withdrawal_enabled': true,
        },
        'usd_rate': 0.00000042,
      });
      expect(stats, isNotNull);
      expect(stats!.status, isNotNull);
      expect(stats.status!.total, 3000000000);
      expect(stats.status!.balance, 1000000000);
      expect(stats.status!.available, 500000000);
      expect(stats.status!.withdrawalEnabled, isTrue);
      expect(stats.usdRate, 0.00000042);
      expect(stats.revenueByDayGraph, isNotNull);
    });

    test('tolerates missing fields', () {
      final stats = TonRevenueStatistics.fromJson(const {});
      expect(stats, isNotNull);
      expect(stats!.status, isNull);
      expect(stats.usdRate, 0);
      expect(TonRevenueStatistics.fromJson(null), isNull);
    });
  });

  group('formatTon', () {
    test('nanoton to TON with 2-6 decimals', () {
      expect(formatTon(0), '0.00');
      expect(formatTon(1000000000), '1.00');
      expect(formatTon(123456789), '0.123457');
      expect(formatTon(250000000), '0.25');
    });
  });
}
