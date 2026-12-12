import 'package:intl/intl.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/service_message_event.dart';

typedef GiftOfferQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic> request);

/// TDLib 1.8.65 prices use whole Stars or hundredths of TON. Keep integer
/// amounts through validation and request construction.
class GiftOfferPrice {
  const GiftOfferPrice(this.amount, {this.ton = false});
  final int amount;
  final bool ton;

  static GiftOfferPrice? parse(Map<String, dynamic>? json) {
    if (json == null) return null;
    final ton = json.type == 'giftResalePriceTon';
    if (!ton && json.type != 'giftResalePriceStar') return null;
    final amount = json.integer(ton ? 'toncoin_cent_count' : 'star_count') ?? 0;
    return amount > 0 ? GiftOfferPrice(amount, ton: ton) : null;
  }

  static GiftOfferPrice? fromInput(String value, {required bool ton}) {
    final text = value.trim();
    if (!RegExp(ton ? r'^\d+(\.\d{1,2})?$' : r'^\d+$').hasMatch(text)) {
      return null;
    }
    final parts = text.split('.');
    final whole = int.tryParse(parts.first);
    if (whole == null || whole > (ton ? 90071992547409 : 9007199254740991)) {
      return null;
    }
    final amount = ton
        ? whole * 100 +
              int.parse((parts.length == 2 ? parts[1] : '').padRight(2, '0'))
        : whole;
    if (amount <= 0 || amount > 9007199254740991) return null;
    return GiftOfferPrice(amount, ton: ton);
  }

  Map<String, dynamic> toJson() => {
    '@type': ton ? 'giftResalePriceTon' : 'giftResalePriceStar',
    if (ton) 'toncoin_cent_count': amount else 'star_count': amount,
  };

  String get label =>
      '${ton ? 'TON' : '★'} ${NumberFormat('#,##0.##').format(ton ? amount / 100 : amount)}';
  String proceedsLabel(int earningsPerMille) =>
      '${ton ? 'TON' : '★'} ${NumberFormat('#,##0.#####').format(amount * earningsPerMille / (ton ? 100000 : 1000))}';
}

class GiftPurchaseOffer {
  GiftPurchaseOffer(ServiceMessageEvent event)
    : fields = event.fields,
      rejectedEvent = event.type == 'messageUpgradedGiftPurchaseOfferRejected';
  final Map<String, Object?> fields;
  final bool rejectedEvent;
  String get name => fields['gift_name'] as String? ?? '';
  String get title =>
      '${fields['gift_title'] ?? ''}${fields['gift_number'] is num ? ' #${fields['gift_number']}' : ''}'
          .trim();
  int get expiration => (fields['expiration_date'] as num?)?.toInt() ?? 0;
  String get state => fields['state'] as String? ?? '';
  bool expired(DateTime now) =>
      fields['was_expired'] == true ||
      state == 'giftPurchaseOfferStatePending' &&
          expiration > 0 &&
          expiration <= now.millisecondsSinceEpoch ~/ 1000;
  bool pending(DateTime now) =>
      !rejectedEvent &&
      state == 'giftPurchaseOfferStatePending' &&
      !expired(now) &&
      expiration > 0 &&
      name.isNotEmpty &&
      price != null;
  GiftOfferPrice? get price => GiftOfferPrice.parse({
    '@type': fields['price_type'],
    'star_count': fields['star_count'],
    'toncoin_cent_count': fields['toncoin_cent_count'],
  });
}

class GiftOfferService {
  GiftOfferService(this.query);
  final GiftOfferQuery query;
  static const durations = [21600, 43200, 86400, 129600, 172800, 259200];

  Future<int> option(String name) async {
    final result = await query({'@type': 'getOption', 'name': name});
    final value = result.integer('value');
    if (result.type != 'optionValueInteger' || value == null) {
      throw StateError('OPTION_UNAVAILABLE');
    }
    return value;
  }

  Future<int> earnings(GiftOfferPrice price) async {
    final rate = await option(
      price.ton
          ? 'gift_resale_toncoin_earnings_per_mille'
          : 'gift_resale_star_earnings_per_mille',
    );
    if (rate < 0 || rate > 1000) throw StateError('INVALID_EARNINGS');
    return rate;
  }

  Future<int?> comparison(GiftPurchaseOffer offer) async {
    final value = (offer.fields['gift_value_usd_amount'] as num?)?.toInt() ?? 0;
    final price = offer.price;
    if (value <= 0 || price == null) return null;
    final rate = await option(
      price.ton ? 'million_toncoin_to_usd_rate' : 'usd_to_thousand_star_rate',
    );
    if (rate <= 0) return null;
    final cents = price.amount * rate / (price.ton ? 1000000 : 1000);
    return ((cents / value - 1) * 100).round();
  }

  Future<void> resolve(int messageId, {required bool accept}) async {
    if (messageId <= 0) throw ArgumentError.value(messageId);
    await query({
      '@type': 'processGiftPurchaseOffer',
      'message_id': messageId,
      'accept': accept,
    });
  }

  Future<void> send({
    required Map<String, dynamic> owner,
    required String name,
    required GiftOfferPrice price,
    required int duration,
    required int paidStars,
  }) async {
    if (!durations.contains(duration) ||
        name.isEmpty ||
        price.amount <= 0 ||
        paidStars < 0 ||
        !(owner.type == 'messageSenderUser' &&
                (owner.integer('user_id') ?? 0) > 0 ||
            owner.type == 'messageSenderChat' &&
                (owner.integer('chat_id') ?? 0) != 0)) {
      throw ArgumentError('INVALID_GIFT_OFFER');
    }
    await query({
      '@type': 'sendGiftPurchaseOffer',
      'owner_id': owner,
      'gift_name': name,
      'price': price.toJson(),
      'duration': duration,
      'paid_message_star_count': paidStars,
    });
  }
}
