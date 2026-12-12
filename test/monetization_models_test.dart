import 'package:flutter_test/flutter_test.dart';
import 'package:navo/monetization/monetization_models.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('StarRevenueStatus parses all amount fields', () {
    final status = StarRevenueStatus.fromJson({
      '@type': 'starRevenueStatus',
      'total_amount': {'@type': 'starAmount', 'star_count': '1200'},
      'current_amount': {'@type': 'starAmount', 'star_count': '900'},
      'available_amount': {'@type': 'starAmount', 'star_count': '850'},
      'withdrawal_enabled': true,
      'next_withdrawal_in': 3600,
    });
    expect(status, isNotNull);
    expect(status!.total, 1200);
    expect(status.current, 900);
    expect(status.available, 850);
    expect(status.withdrawalEnabled, isTrue);
    expect(status.nextWithdrawalIn, 3600);
  });

  test('TonRevenueStatus parses smallest-unit balances', () {
    final status = TonRevenueStatus.fromJson({
      '@type': 'tonRevenueStatus',
      'total_amount': '5000000000',
      'balance_amount': '2000000000',
      'available_amount': '1000000000',
      'withdrawal_enabled': true,
    });
    expect(status, isNotNull);
    expect(status!.total, 5000000000);
    expect(status.balance, 2000000000);
    expect(status.available, 1000000000);
    expect(status.withdrawalEnabled, isTrue);
  });

  test('ChatRevenueAmount parses cryptocurrency amounts', () {
    final amount = ChatRevenueAmount.fromJson({
      '@type': 'chatRevenueAmount',
      'cryptocurrency': 'TON',
      'total_amount': '3000000000',
      'balance_amount': '2000000000',
      'available_amount': '1500000000',
      'withdrawal_enabled': true,
    });
    expect(amount, isNotNull);
    expect(amount!.cryptocurrency, 'TON');
    expect(amount.total, 3000000000);
    expect(amount.available, 1500000000);
    expect(amount.withdrawalEnabled, isTrue);
  });

  test('star transaction sale parses amount and kind', () {
    final tx = parseStarTransaction({
      '@type': 'starTransaction',
      'id': 'abc',
      'star_amount': {'@type': 'starAmount', 'star_count': '150'},
      'is_refund': false,
      'date': 1786800000,
      'type': {
        '@type': 'starTransactionTypeBotInvoiceSale',
        'user_id': 42,
        'product_info': {'@type': 'productInfo', 'title': 'x'},
      },
    });
    expect(tx, isNotNull);
    expect(tx!.amount, 150);
    expect(tx.kind, MonetizationTxKind.sale);
    expect(tx.date, 1786800000);
    expect(tx.currency, '⭐');
    expect(tx.counterpartId, 42);
    expect(tx.counterpartIsUser, isTrue);
    expect(tx.direction, MonetizationTxDirection.incoming);
  });

  test('outgoing star transaction amount stays signed', () {
    final tx = parseStarTransaction({
      '@type': 'starTransaction',
      'id': 'w',
      'star_amount': {'@type': 'starAmount', 'star_count': '-1200'},
      'is_refund': false,
      'date': 1786800100,
      'type': {'@type': 'starTransactionTypeFragmentWithdrawal'},
    });
    expect(tx, isNotNull);
    expect(tx!.amount, -1200);
    expect(tx.kind, MonetizationTxKind.withdrawal);
    expect(tx.direction, MonetizationTxDirection.outgoing);
  });

  test('zero star amount defaults to incoming direction', () {
    final tx = parseStarTransaction({
      '@type': 'starTransaction',
      'id': 'z',
      'star_amount': {'@type': 'starAmount', 'star_count': '0'},
      'is_refund': false,
      'date': 1786800100,
      'type': {'@type': 'starTransactionTypeUnsupported'},
    });
    expect(tx, isNotNull);
    expect(tx!.amount, 0);
    expect(tx.direction, MonetizationTxDirection.incoming);
  });

  test('fragment withdrawal transaction carries view url', () {
    final tx = parseStarTransaction({
      '@type': 'starTransaction',
      'id': 'w1',
      'star_amount': {'@type': 'starAmount', 'star_count': '200'},
      'is_refund': false,
      'date': 1786800100,
      'type': {
        '@type': 'starTransactionTypeFragmentWithdrawal',
        'withdrawal_state': {
          '@type': 'revenueWithdrawalStateSucceeded',
          'date': 1786800200,
          'url': 'https://fragment.com/withdraw/abc',
        },
      },
    });
    expect(tx, isNotNull);
    expect(tx!.kind, MonetizationTxKind.withdrawal);
    expect(tx.url, 'https://fragment.com/withdraw/abc');
  });

  test('star transaction kinds classify income/ads/gift-sale correctly', () {
    MonetizationTransaction? tx(String type) => parseStarTransaction({
      '@type': 'starTransaction',
      'id': 'x',
      'star_amount': {'@type': 'starAmount', 'star_count': '10'},
      'is_refund': false,
      'date': 1786800100,
      'type': {'@type': type},
    });

    expect(tx('starTransactionTypeTelegramAdsWithdrawal')!.kind,
        MonetizationTxKind.ads);
    expect(tx('starTransactionTypeGiftSale')!.kind, MonetizationTxKind.sale);
    expect(tx('starTransactionTypeAffiliateProgramCommission')!.kind,
        MonetizationTxKind.sale);
    expect(tx('starTransactionTypePaidMessageReceive')!.kind,
        MonetizationTxKind.sale);
    expect(tx('starTransactionTypeFragmentWithdrawal')!.kind,
        MonetizationTxKind.withdrawal);
    expect(tx('starTransactionTypePremiumPurchase')!.kind,
        MonetizationTxKind.purchase);
    expect(tx('starTransactionTypeGiftUpgrade')!.kind, MonetizationTxKind.gift);
    expect(tx('starTransactionTypeUnsupported')!.kind,
        MonetizationTxKind.other);
  });

  test('ton and chat revenue transactions parse', () {
    final ton = parseTonTransaction({
      '@type': 'tonTransaction',
      'id': 't1',
      'ton_amount': '750000000',
      'is_refund': false,
      'date': 1786800300,
      'type': {'@type': 'tonTransactionTypeFragmentWithdrawal'},
    });
    expect(ton, isNotNull);
    expect(ton!.amount, 750000000);
    expect(ton.kind, MonetizationTxKind.withdrawal);

    final chat = parseChatRevenueTransaction({
      '@type': 'chatRevenueTransaction',
      'cryptocurrency': 'TON',
      'cryptocurrency_amount': '900000000',
      'type': {
        '@type': 'chatRevenueTransactionTypeSponsoredMessageEarnings',
        'start_date': 1786800000,
        'end_date': 1786886400,
      },
    });
    expect(chat, isNotNull);
    expect(chat!.amount, 900000000);
    expect(chat.kind, MonetizationTxKind.sale);
    expect(chat.date, 1786800000);
  });

  test('withdrawal request builders carry owner/amount/password', () {
    final star = MonetizationApi.starWithdrawalRequest(
      owner: {'@type': 'messageSenderChat', 'chat_id': -100},
      starCount: 500,
      password: 'secret',
    );
    expect(star['@type'], 'getStarWithdrawalUrl');
    expect(star['owner_id'], {'@type': 'messageSenderChat', 'chat_id': -100});
    expect(star['star_count'], 500);
    expect(star['password'], 'secret');

    final ton = MonetizationApi.chatRevenueWithdrawalRequest(
      chatId: -100,
      password: 'secret',
    );
    expect(ton['@type'], 'getChatRevenueWithdrawalUrl');
    expect(ton['chat_id'], -100);
    expect(ton['password'], 'secret');
    expect(
      MonetizationApi.urlFromResponse({
        '@type': 'httpUrl',
        'url': 'https://fragment.com/withdraw/x',
      }),
      'https://fragment.com/withdraw/x',
    );
  });

  test('balance formatting helpers', () {
    expect(formatStarsCount(999), '999');
    expect(formatStarsCount(1250), '1.2K');
    expect(formatStarsCount(1200000), '1.2M');
    expect(formatTon(1500000000), '1.50');
    expect(formatTon(2000000000), '2.00');
    expect(formatTon(1234567000), '1.234567');
  });
}
