import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/bot_share_consent.dart';
import 'package:navo/miniapp/invoice_journal.dart';

void main() {
  test(
    'Premium gift codes allow an independent order after reviewing related boosts',
    () async {
      const invoice = <String, dynamic>{
        '@type': 'inputInvoiceTelegram',
        'purpose': {
          '@type': 'telegramPaymentPurposePremiumGiftCodes',
          'boosted_chat_id': -101,
          'user_ids': [11, 22],
        },
      };
      expect(repeatableInvoice(invoice), isTrue);
      final summary = await recentInvoiceTransactions(
        account: 99,
        invoice: invoice,
        query: (req) async {
          expect(req['@type'], 'getChatBoosts');
          expect(req['chat_id'], -101);
          expect(req['only_gift_codes'], true);
          return {
            '@type': 'foundChatBoosts',
            'boosts': [
              for (final id in [11, 42])
                {
                  'source': {
                    '@type': 'chatBoostSourceGiftCode',
                    'user_id': id,
                    'gift_code': 'private',
                  },
                  'start_date': 1000000000,
                  'count': 4,
                },
            ],
          };
        },
      );
      expect(summary, hasLength(1));
      expect(summary.single, contains('11'));
      expect(summary.single, isNot(contains('private')));
    },
  );
  test(
    'uncertain bot share requires a later outbound receipt for this button and peer',
    () {
      final item = <String, dynamic>{
        'id': 120,
        'chat_id': 44,
        'is_outgoing': true,
        'date': 200,
        'content': {
          '@type': 'messageChatShared',
          'button_id': 2,
          'chat': {'chat_id': -9},
        },
      };
      bool matches(Map<String, dynamic> message) => matchesBotShare(
        message,
        chat: 44,
        button: 2,
        targets: {-9},
        sharingChat: true,
        after: 110,
      );
      expect(matches(item), true);
      for (final delta in [
        {'id': 105},
        {'chat_id': 40},
        {'is_outgoing': false},
        {'sending_state': {}},
        {'forward_info': {}},
        {
          'content': {
            '@type': 'messageChatShared',
            'button_id': 5,
            'chat': {'chat_id': -9},
          },
        },
      ]) {
        expect(matches({...item, ...delta}), false);
      }
      expect(
        matchesBotShare(
          {
            ...item,
            'content': {
              '@type': 'messageUsersShared',
              'button_id': 2,
              'users': [
                {'user_id': 11},
                {'user_id': 12},
              ],
            },
          },
          chat: 44,
          button: 2,
          targets: {11, 12},
          sharingChat: false,
          after: 110,
        ),
        true,
      );
    },
  );
}
