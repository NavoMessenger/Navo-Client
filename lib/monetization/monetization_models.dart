//
//  monetization_models.dart
//
//  Parsers for the TDLib 1.8.65 monetization surface used by the
//  channel / bot earnings screens: starRevenueStatus, tonRevenueStatus,
//  chatRevenueAmount and the three transaction families. Mirrors the
//  official Android BotStarsActivity / ChannelMonetizationLayout data.
//

import '../tdlib/json_helpers.dart';

/// Telegram Stars revenue status (`starRevenueStatus`).
class StarRevenueStatus {
  const StarRevenueStatus({
    required this.total,
    required this.current,
    required this.available,
    required this.withdrawalEnabled,
    required this.nextWithdrawalIn,
  });

  final int total;
  final int current;
  final int available;
  final bool withdrawalEnabled;
  final int nextWithdrawalIn;

  static StarRevenueStatus? fromJson(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    final status = StarRevenueStatus(
      total: _starAmount(raw.obj('total_amount')),
      current: _starAmount(raw.obj('current_amount')),
      available: _starAmount(raw.obj('available_amount')),
      withdrawalEnabled: raw.boolean('withdrawal_enabled') ?? false,
      nextWithdrawalIn: raw.integer('next_withdrawal_in') ?? 0,
    );
    return status;
  }

  static int _starAmount(Map<String, dynamic>? amount) =>
      amount?.int64('star_count') ??
      amount?.integer('star_count') ??
      0;
}

/// Toncoin revenue status (`tonRevenueStatus`, current user only).
class TonRevenueStatus {
  const TonRevenueStatus({
    required this.total,
    required this.balance,
    required this.available,
    required this.withdrawalEnabled,
  });

  final int total;
  final int balance;
  final int available;
  final bool withdrawalEnabled;

  static TonRevenueStatus? fromJson(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    return TonRevenueStatus(
      total: raw.int64('total_amount') ?? raw.integer('total_amount') ?? 0,
      balance: raw.int64('balance_amount') ?? raw.integer('balance_amount') ?? 0,
      available:
          raw.int64('available_amount') ?? raw.integer('available_amount') ?? 0,
      withdrawalEnabled: raw.boolean('withdrawal_enabled') ?? false,
    );
  }
}

/// Toncoin revenue statistics of an owned bot or channel
/// (`getPeerTonRevenueStatistics`, fork extension).
class TonRevenueStatistics {
  const TonRevenueStatistics({
    this.revenueByDayGraph,
    this.status,
    this.usdRate = 0,
  });

  /// Raw `StatisticalGraph` payload (parsed but not displayed on the TON page).
  final Map<String, dynamic>? revenueByDayGraph;
  final TonRevenueStatus? status;
  final double usdRate;

  static TonRevenueStatistics? fromJson(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    return TonRevenueStatistics(
      revenueByDayGraph: raw.obj('revenue_by_day_graph'),
      status: TonRevenueStatus.fromJson(raw.obj('status')),
      usdRate: raw.dbl('usd_rate') ?? 0,
    );
  }
}

/// Sponsored-message revenue for a chat (`chatRevenueAmount`).
class ChatRevenueAmount {
  const ChatRevenueAmount({
    required this.cryptocurrency,
    required this.total,
    required this.balance,
    required this.available,
    required this.withdrawalEnabled,
  });

  final String cryptocurrency;
  final int total;
  final int balance;
  final int available;
  final bool withdrawalEnabled;

  static ChatRevenueAmount? fromJson(Map<String, dynamic>? raw) {
    if (raw == null) return null;
    return ChatRevenueAmount(
      cryptocurrency: raw.str('cryptocurrency') ?? 'TON',
      total: raw.int64('total_amount') ?? raw.integer('total_amount') ?? 0,
      balance: raw.int64('balance_amount') ?? raw.integer('balance_amount') ?? 0,
      available:
          raw.int64('available_amount') ?? raw.integer('available_amount') ?? 0,
      withdrawalEnabled: raw.boolean('withdrawal_enabled') ?? false,
    );
  }
}

/// Transaction kind used to pick a short localized label.
enum MonetizationTxKind {
  sale,
  purchase,
  subscription,
  withdrawal,
  deposit,
  gift,
  ads,
  refund,
  other,
}

/// Direction of a Stars transaction, derived from TDLib's signed amount
/// (negative = outgoing).
enum MonetizationTxDirection { incoming, outgoing }

/// True when the current user is the bot's owner. TDLib only populates the
/// four BotFather edit links in `botInfo` for the owner (gated by the
/// internal `can_be_edited_bot` flag), so their presence is the reliable
/// owner signal — `can_get_revenue_statistics` may be false until revenue is
/// actually enabled.
bool botInfoHasEditLinks(Map<String, dynamic>? botInfo) =>
    botInfo?.obj('edit_commands_link') != null ||
    botInfo?.obj('edit_description_link') != null ||
    botInfo?.obj('edit_description_media_link') != null ||
    botInfo?.obj('edit_settings_link') != null;

/// A single revenue / transaction entry (Stars, TON or chat revenue).
class MonetizationTransaction {
  const MonetizationTransaction({
    required this.amount,
    required this.date,
    required this.kind,
    required this.currency,
    this.isRefund = false,
    this.url,
    this.counterpartId,
    this.counterpartIsUser = false,
    this.direction = MonetizationTxDirection.incoming,
  });

  /// Signed amount (TDLib starTransaction.star_count is negative for
  /// outgoing/purchases; ton/chat-revenue amounts are unsigned).
  final int amount;
  final int date;
  final MonetizationTxKind kind;
  final String currency;
  final bool isRefund;

  /// Fragment transaction URL (succeeded withdrawals) opened on tap.
  final String? url;

  /// Counterpart (user or chat) id carried by the transaction type, when
  /// available — used for specific row titles ("@name 的购买").
  final int? counterpartId;
  final bool counterpartIsUser;
  final MonetizationTxDirection direction;
}

MonetizationTransaction? parseStarTransaction(Map<String, dynamic> raw) {
  final amount = raw.obj('star_amount');
  final count =
      amount?.int64('star_count') ??
      amount?.integer('star_count') ??
      raw.int64('star_count') ??
      raw.integer('star_count') ??
      0;
  final type = raw.obj('type');
  final counterpart = _counterpartOf(type);
  return MonetizationTransaction(
    amount: count,
    date: raw.integer('date') ?? 0,
    kind: _starKind(type),
    currency: '⭐',
    isRefund: raw.boolean('is_refund') ?? false,
    url: _withdrawalUrl(type),
    counterpartId: counterpart.$1,
    counterpartIsUser: counterpart.$2,
    direction: count < 0
        ? MonetizationTxDirection.outgoing
        : MonetizationTxDirection.incoming,
  );
}

MonetizationTransaction? parseTonTransaction(Map<String, dynamic> raw) {
  final type = raw.obj('type');
  return MonetizationTransaction(
    amount: raw.int64('ton_amount') ?? raw.int64('gram_amount') ?? 0,
    date: raw.integer('date') ?? 0,
    kind: _tonKind(type),
    currency: 'TON',
    isRefund: raw.boolean('is_refund') ?? false,
    url: _withdrawalUrl(type),
  );
}

/// Extracts the counterpart (user or chat) id from a transaction type object.
(int?, bool) _counterpartOf(Map<String, dynamic>? type) {
  if (type == null) return (null, false);
  final userId = type.int64('user_id') ?? type.integer('user_id');
  if (userId != null && userId != 0) return (userId, true);
  final chatId = type.int64('chat_id') ?? type.integer('chat_id');
  if (chatId != null && chatId != 0) return (chatId, false);
  return (null, false);
}

MonetizationTransaction? parseChatRevenueTransaction(Map<String, dynamic> raw) {
  final type = raw.obj('type');
  return MonetizationTransaction(
    amount:
        raw.int64('cryptocurrency_amount') ??
        raw.integer('cryptocurrency_amount') ??
        0,
    date:
        type?.integer('start_date') ??
        type?.integer('end_date') ??
        type?.integer('withdrawal_date') ??
        type?.integer('refund_date') ??
        0,
    kind: _chatRevenueKind(type),
    currency: raw.str('cryptocurrency') ?? 'TON',
    url: _withdrawalUrl(type),
  );
}

MonetizationTxKind _starKind(Map<String, dynamic>? type) {
  switch (type?.type) {
    // 收入：销售 / 佣金 / 收款 / 礼物出售
    case 'starTransactionTypeBotPaidMediaSale':
    case 'starTransactionTypeChannelPaidMediaSale':
    case 'starTransactionTypeBotInvoiceSale':
    case 'starTransactionTypeChannelSubscriptionSale':
    case 'starTransactionTypeGiftSale':
    case 'starTransactionTypeUpgradedGiftSale':
    case 'starTransactionTypeAffiliateProgramCommission':
    case 'starTransactionTypeBusinessBotTransferReceive':
    case 'starTransactionTypeChannelPaidReactionReceive':
    case 'starTransactionTypePaidGroupCallMessageReceive':
    case 'starTransactionTypePaidGroupCallReactionReceive':
    case 'starTransactionTypePaidMessageReceive':
    case 'starTransactionTypeSuggestedPostPaymentReceive':
      return MonetizationTxKind.sale;
    // 支出：购买 / 发送 / 付费互动 / 搜索
    case 'starTransactionTypeBotPaidMediaPurchase':
    case 'starTransactionTypeChannelPaidMediaPurchase':
    case 'starTransactionTypeBotInvoicePurchase':
    case 'starTransactionTypeBusinessBotTransferSend':
    case 'starTransactionTypeChannelPaidReactionSend':
    case 'starTransactionTypePaidGroupCallMessageSend':
    case 'starTransactionTypePaidGroupCallReactionSend':
    case 'starTransactionTypePaidMessageSend':
    case 'starTransactionTypePremiumPurchase':
    case 'starTransactionTypePublicPostSearch':
    case 'starTransactionTypeSuggestedPostPaymentSend':
    case 'starTransactionTypeUpgradedGiftPurchase':
      return MonetizationTxKind.purchase;
    case 'starTransactionTypeBotSubscriptionPurchase':
    case 'starTransactionTypeChannelSubscriptionPurchase':
      return MonetizationTxKind.subscription;
    case 'starTransactionTypeFragmentWithdrawal':
      return MonetizationTxKind.withdrawal;
    case 'starTransactionTypeTelegramAdsWithdrawal':
      return MonetizationTxKind.ads;
    case 'starTransactionTypeAppStoreDeposit':
    case 'starTransactionTypeGooglePlayDeposit':
    case 'starTransactionTypeFragmentDeposit':
    case 'starTransactionTypeUserDeposit':
    case 'starTransactionTypeGiveawayDeposit':
    case 'starTransactionTypePremiumBotDeposit':
      return MonetizationTxKind.deposit;
    case 'starTransactionTypeGiftPurchase':
    case 'starTransactionTypeGiftPurchaseOffer':
    case 'starTransactionTypeGiftTransfer':
    case 'starTransactionTypeGiftUpgrade':
    case 'starTransactionTypeGiftUpgradePurchase':
    case 'starTransactionTypeGiftAuctionBid':
    case 'starTransactionTypeGiftOriginalDetailsDrop':
      return MonetizationTxKind.gift;
    default:
      return MonetizationTxKind.other;
  }
}

MonetizationTxKind _tonKind(Map<String, dynamic>? type) {
  switch (type?.type) {
    case 'tonTransactionTypeFragmentWithdrawal':
      return MonetizationTxKind.withdrawal;
    case 'tonTransactionTypeSuggestedPostPayment':
      return MonetizationTxKind.purchase;
    default:
      return MonetizationTxKind.other;
  }
}

MonetizationTxKind _chatRevenueKind(Map<String, dynamic>? type) {
  switch (type?.type) {
    case 'chatRevenueTransactionTypeSponsoredMessageEarnings':
    case 'chatRevenueTransactionTypeSuggestedPostEarnings':
      return MonetizationTxKind.sale;
    case 'chatRevenueTransactionTypeFragmentWithdrawal':
      return MonetizationTxKind.withdrawal;
    case 'chatRevenueTransactionTypeFragmentRefund':
      return MonetizationTxKind.refund;
    default:
      return MonetizationTxKind.other;
  }
}

String? _withdrawalUrl(Map<String, dynamic>? type) {
  final state = type?.obj('withdrawal_state');
  if (state?.type == 'revenueWithdrawalStateSucceeded') {
    final url = state?.str('url');
    if (url != null && url.isNotEmpty) return url;
  }
  return null;
}

/// Compact balance formatting used by profile rows and balance cards
/// (e.g. 1250 → "1.2K").
String formatStarsCount(int count) {
  if (count < 1000) return '$count';
  if (count < 1000000) {
    final v = (count ~/ 100) / 10;
    return v == v.roundToDouble()
        ? '${v.toInt()}K'
        : '${v.toStringAsFixed(1)}K';
  }
  final v = (count ~/ 100000) / 10;
  return v == v.roundToDouble()
      ? '${v.toInt()}M'
      : '${v.toStringAsFixed(1)}M';
}

/// TON amounts from TDLib are in the smallest units (nanoton). Displays with
/// at least 2 and at most 6 decimals (official formatter behaviour).
String formatTon(int smallest) {
  final v = smallest / 1000000000;
  var text = v.toStringAsFixed(6);
  if (text.contains('.')) {
    text = text.replaceFirst(RegExp(r'0+$'), '');
    if (text.endsWith('.')) {
      text = '${text}00';
    }
    final decimals = text.length - text.indexOf('.') - 1;
    if (decimals < 2) {
      text = v.toStringAsFixed(2);
    }
  } else {
    text = '$text.00';
  }
  return text;
}

/// Pure request builders + response readers for the withdrawal endpoints
/// (kept free of Flutter/TdClient so they are unit-testable).
abstract final class MonetizationApi {
  static Map<String, dynamic> peerTonRevenueStatisticsRequest({
    required Map<String, dynamic> owner,
    required bool isDark,
  }) => {
    '@type': 'getPeerTonRevenueStatistics',
    'owner_id': owner,
    'is_dark': isDark,
  };

  static Map<String, dynamic> tonRevenueTransactionsRequest({
    required Map<String, dynamic> owner,
    required String offset,
    required int limit,
  }) => {
    '@type': 'getTonRevenueTransactions',
    'owner_id': owner,
    'offset': offset,
    'limit': limit,
  };

  static Map<String, dynamic> tonRevenueWithdrawalRequest({
    required Map<String, dynamic> owner,
    required String password,
  }) => {
    '@type': 'getTonRevenueWithdrawalUrl',
    'owner_id': owner,
    'password': password,
  };

  static Map<String, dynamic> starWithdrawalRequest({
    required Map<String, dynamic> owner,
    required int starCount,
    required String password,
  }) => {
    '@type': 'getStarWithdrawalUrl',
    'owner_id': owner,
    'star_count': starCount,
    'password': password,
  };

  static Map<String, dynamic> chatRevenueWithdrawalRequest({
    required int chatId,
    required String password,
  }) => {
    '@type': 'getChatRevenueWithdrawalUrl',
    'chat_id': chatId,
    'password': password,
  };

  static String? urlFromResponse(Map<String, dynamic> response) {
    final url = response.str('url');
    return url == null || url.isEmpty ? null : url;
  }
}
