import 'dart:convert';

import 'package:crypto/crypto.dart';

import '../tdlib/json_helpers.dart';
import 'mini_app_checkout.dart';

// No invoice payloads, passwords, contact information or payment tokens are persisted.
String invoiceJournalKey(int account, TdObject invoice) =>
    'navo.invoice.$account.${sha256.convert(utf8.encode(jsonEncode(invoice)))}';

bool repeatableInvoice(TdObject invoice) =>
    invoice.type == 'inputInvoiceName' ||
    (invoice.type == 'inputInvoiceTelegram' &&
        const {
          'telegramPaymentPurposePremiumGift',
          'telegramPaymentPurposePremiumGiftCodes',
          'telegramPaymentPurposeStars',
        }.contains(invoice.obj('purpose')?.type));

/// TDLib's paymentResult has no 3DS order ID. These are recent transactions
/// for human review, never proof that a particular checkout succeeded or failed.
Future<List<String>> recentInvoiceTransactions({
  required int account,
  required TdObject invoice,
  required Future<TdObject> Function(TdObject) query,
}) async {
  if (!repeatableInvoice(invoice)) throw const FormatException();
  final purpose = invoice.obj('purpose');
  final stars = purpose?.type == 'telegramPaymentPurposeStars';
  final slug = invoice.type == 'inputInvoiceName';
  final rows = <String>[];
  String date(TdObject row) {
    final time = row.integer('date')!;
    if (time <= 0) throw const FormatException();
    return DateTime.fromMillisecondsSinceEpoch(
      time * 1000,
    ).toLocal().toString().split('.').first;
  }

  if (purpose?.type == 'telegramPaymentPurposePremiumGiftCodes') {
    final chat = purpose!.int64('boosted_chat_id');
    final ids = purpose.int64Array('user_ids')?.toSet();
    if (chat == null || chat >= 0 || ids == null || ids.isEmpty)
      throw const FormatException();
    final result = await query({
      '@type': 'getChatBoosts',
      'chat_id': chat,
      'only_gift_codes': true,
      'offset': '',
      'limit': 100,
    });
    if (result.type != 'foundChatBoosts') throw const FormatException();
    // A matching active boost helps review an ambiguous purchase, but
    // cannot prove settlement. Do not expose gift codes in the summary.
    for (final item in result.objects('boosts')!) {
      final source = item.obj('source');
      final user = source?.int64('user_id');
      if (source?.type != 'chatBoostSourceGiftCode' || !ids.contains(user))
        continue;
      rows.add(
        "${date({'date': item['start_date']})} · $user · ⚡ ${item.integer('count') ?? 1}",
      );
    }
    return rows;
  }
  if (stars) {
    final result = await query({
      '@type': 'getStarTransactions',
      'owner_id': {'@type': 'messageSenderUser', 'user_id': account},
      'subscription_id': '',
      'direction': {'@type': 'transactionDirectionIncoming'},
      'offset': '',
      'limit': 50,
    });
    if (result.type != 'starTransactions') throw const FormatException();
    for (final tx in result.objects('transactions')!) {
      final count = tx.obj('star_amount')!.int64('star_count')!;
      if (count > 0 && tx.boolean('is_refund') == false) {
        rows.add('${date(tx)} · ⭐ $count · ${tx.str('id')!}');
      }
    }
    return rows;
  }
  final peer = slug
      ? (await query({
          '@type': 'getPaymentForm',
          'input_invoice': invoice,
        })).int64('seller_bot_user_id')
      : purpose?.int64('user_id');
  if (peer == null || peer <= 0) throw const FormatException();
  final history = await query({
    '@type': 'getChatHistory',
    'chat_id': peer,
    'from_message_id': 0,
    'offset': 0,
    'limit': 100,
    'only_local': false,
  });
  if (history.type != 'messages') throw const FormatException();
  for (final row in history.objects('messages')!) {
    final content = row.obj('content')!;
    if (row.int64('chat_id') != peer || row.obj('forward_info') != null) {
      continue;
    }
    if (slug) {
      if (content.type != 'messagePaymentSuccessful' ||
          content.str('invoice_name') != invoice.str('name')) {
        continue;
      }
    } else if (content.type != 'messageGiftedPremium' ||
        content.int64('receiver_user_id') != peer) {
      continue;
    }
    final value = content.int64(slug ? 'total_amount' : 'amount')!;
    final currency = content.str('currency')!;
    final price = currency == 'XTR'
        ? '⭐ $value'
        : miniAppPrice({
            'invoice': {
              'currency': currency,
              'price_parts': [
                {'amount': value},
              ],
            },
          });
    rows.add('${date(row)} · $price · #${row.int64('id')!}');
  }
  return rows;
}
