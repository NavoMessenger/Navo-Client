import 'dart:convert';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../l10n/app_localizations.dart';
import '../miniapp/invoice_journal.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'giveaway_service.dart';

int get giveawayNow => DateTime.now().millisecondsSinceEpoch ~/ 1000;

/// A price and prize stay together as a single Telegram offer. The per-winner
/// amount isn't computed by dividing the pool (Telegram may round it).
class GiveawayOffer {
  const GiveawayOffer({
    required this.winners,
    this.stars = 0,
    this.months = 0,
    this.each = 0,
    this.currency = '',
    this.amount = 0,
    this.prepaid = '',
  });
  final int winners, stars, months, each, amount;
  final String currency, prepaid;
  bool get isPrepaid => prepaid.isNotEmpty;

  static Iterable<GiveawayOffer> parse(TdObject response) sync* {
    final paid = response.type == 'chatBoostStatus';
    final rows = response.objects(paid ? 'prepaid_giveaways' : 'options');
    for (final row in rows ?? const <TdObject>[]) {
      final id = row.int64('id') ?? 0;
      final prize = paid ? row.obj('prize') : row;
      final stars = prize?.int64('star_count') ?? 0;
      final months = prize?.integer('month_count') ?? 0;
      final currency = row.str('currency') ?? '';
      final amount = row.int64('amount') ?? 0;
      if ((stars > 0) == (months > 0) ||
          (paid
              ? id == 0
              : amount <= 0 || !RegExp(r'^[A-Z]{3}$').hasMatch(currency))) {
        continue;
      }
      for (final option
          in (!paid && stars > 0
              ? row.objects('winner_options') ?? const <TdObject>[]
              : [row])) {
        final winners = option.integer('winner_count') ?? 0;
        if (winners <= 0) continue;
        yield GiveawayOffer(
          winners: winners,
          stars: stars,
          months: months,
          each: option.int64('won_star_count') ?? 0,
          currency: currency,
          amount: amount,
          prepaid: paid ? '$id' : '',
        );
      }
    }
  }

  String get price {
    if (isPrepaid) return '#$prepaid';
    final format = NumberFormat.currency(
      name: currency,
      symbol: '$currency ',
      decimalDigits: currency == 'XTR' ? 0 : null,
    );
    return format.format(amount / math.pow(10, format.decimalDigits ?? 2));
  }

  String prize(AppLocalizations l) {
    final pool = stars > 0
        ? l.t(AppStringKeys.giveawayStars, {'value1': stars})
        : l.t(AppStringKeys.giveawayMonths, {'value1': months});
    final count = winners == 1
        ? l.t(AppStringKeys.giveawaySingle)
        : l.t(AppStringKeys.giveawayPrizes, {'value1': winners});
    final part = each > 0
        ? ' · ${l.t(AppStringKeys.giveawayEach, {'value1': each})}'
        : '';
    return '$pool · $count$part';
  }

  TdObject request(TdObject parameters) {
    final fields = {'parameters': parameters, 'winner_count': winners};
    if (isPrepaid) {
      return {
        '@type': 'launchPrepaidGiveaway',
        'giveaway_id': prepaid,
        ...fields,
        'star_count': stars,
      };
    }
    return {
      '@type': 'inputInvoiceTelegram',
      'purpose': {
        '@type': stars > 0
            ? 'telegramPaymentPurposeStarGiveaway'
            : 'telegramPaymentPurposePremiumGiveaway',
        ...fields,
        'currency': currency,
        'amount': amount,
        if (stars > 0) 'star_count': stars else 'month_count': months,
      },
    };
  }

  bool matches(GiveawayOffer other) =>
      stars == other.stars &&
      months == other.months &&
      prepaid == other.prepaid &&
      winners == other.winners &&
      each == other.each &&
      currency == other.currency &&
      amount == other.amount;
}

class GiveawayLimits {
  const GiveawayLimits(this.chats, this.countries, this.duration);
  final int chats, countries, duration;

  TdObject parameters({
    required int host,
    required List<int> additional,
    required int until,
    required bool onlyNew,
    required bool public,
    required List<String> countryCodes,
    required String description,
  }) {
    if (host >= 0 ||
        additional.any((id) => id >= 0 || id == host) ||
        additional.length > chats ||
        additional.toSet().length != additional.length ||
        until < giveawayNow + 60 ||
        until > giveawayNow + duration ||
        countryCodes.length > countries ||
        countryCodes.toSet().length != countryCodes.length ||
        countryCodes.any(
          (c) => c == 'FT' || !RegExp(r'^[A-Z]{2}$').hasMatch(c),
        ) ||
        description.runes.length > 128) {
      throw const FormatException();
    }
    return {
      '@type': 'giveawayParameters',
      'boosted_chat_id': host,
      'additional_chat_ids': additional,
      'winners_selection_date': until,
      'only_new_members': onlyNew,
      'has_public_winners': public,
      'country_codes': countryCodes,
      'prize_description': description,
    };
  }
}

class GiveawayPaymentFailed implements Exception {
  const GiveawayPaymentFailed();
}

enum GiveawayState {
  pending,
  verifying,
  unknown,
  paid,
  published,
  canceled,
  failed,
}

/// Only public prize and price fields plus a digest of the rules are saved.
/// No payment form, receipt payload, credentials or gift codes are retained.
class GiveawayOrder {
  GiveawayOrder(this.data);
  final TdObject data;
  int get post => data.int64('post') ?? 0;
  int get cursor => data.int64('cursor') ?? 0;
  String get prepaid => data.str('prepaid') ?? '';
  GiveawayState get _operation =>
      GiveawayState.values.byName(data.str('state')!);

  // A matching post proves publication only. Old records marked "published"
  // did not retain a checkout outcome and must never imply a verified payment.
  GiveawayState? get paymentState => prepaid.isNotEmpty
      ? null
      : _operation == GiveawayState.published
      ? GiveawayState.unknown
      : _operation;
  bool get paymentUnconfirmed =>
      post > 0 && prepaid.isEmpty && paymentState != GiveawayState.paid;
  GiveawayState get state => post == 0
      ? _operation
      : paymentUnconfirmed
      ? GiveawayState.unknown
      : GiveawayState.published;
  bool get unresolved =>
      post == 0 &&
      state != GiveawayState.canceled &&
      state != GiveawayState.failed;
  bool blocks(GiveawayOffer offer, TdObject rules) {
    if (!unresolved && post == 0) return false;
    if (prepaid == offer.prepaid && (unresolved || prepaid.isNotEmpty)) {
      return true;
    }
    return data.str('digest') ==
        digest(rules, offer.stars, offer.months, offer.winners);
  }

  static String digest(TdObject rules, int stars, int months, int winners) {
    final chats = rules.int64Array('additional_chat_ids') ?? [];
    final countries = rules.strs('country_codes');
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              rules.int64('boosted_chat_id'),
              chats..sort(),
              rules.integer('winners_selection_date'),
              rules.boolean('only_new_members'),
              rules.boolean('has_public_winners'),
              countries..sort(),
              rules.str('prize_description'),
              stars,
              months,
              winners,
            ]),
          ),
        )
        .toString();
  }

  bool matchesPost(TdObject message, int host) {
    final content = message.obj('content');
    if (message.int64('chat_id') != host ||
        message.obj('forward_info') != null ||
        (message.int64('id') ?? 0) <= (data.int64('after') ?? 0) ||
        content?.type != 'messageGiveaway') {
      return false;
    }
    final rules = content!.obj('parameters');
    final prize = content.obj('prize');
    return rules != null &&
        prize != null &&
        data.str('digest') ==
            digest(
              rules,
              prize.int64('star_count') ?? 0,
              prize.integer('month_count') ?? 0,
              content.integer('winner_count') ?? 0,
            );
  }
}

class GiveawayAdmin {
  GiveawayAdmin(this.session, this.host, {required this.direct});
  final GiveawaySession session;
  final int host;
  final bool direct;
  static final _busy = <String>{};
  late int owner;
  late SharedPreferences _prefs;
  String get _key => 'navo.giveaway.v1.$owner.$host';
  List<GiveawayOrder> get orders => [
    for (final raw in _prefs.getStringList(_key) ?? const <String>[])
      GiveawayOrder(jsonDecode(raw) as TdObject),
  ];

  Future<GiveawayChat> initialize() async {
    owner = await session.me();
    _prefs = await SharedPreferences.getInstance();
    // The checkout writes its marker before sendPaymentForm. A new-format
    // order interrupted before that marker cannot have been charged. Never
    // infer this for legacy verifying orders or for prepaid launches.
    if (_busy.add(_key)) {
      try {
        for (final order in orders) {
          if (order.prepaid.isNotEmpty ||
              order.post != 0 ||
              (order.state != GiveawayState.pending &&
                  order.state != GiveawayState.verifying)) {
            continue;
          }
          final key = order.data.str('journal');
          if (key == null && order.state == GiveawayState.verifying) continue;
          final status = key == null ? null : _prefs.getString(key);
          await _save(order, switch (status) {
            null || 'cancelled' => GiveawayState.canceled,
            'failed' => GiveawayState.failed,
            'paid' => GiveawayState.paid,
            _ => GiveawayState.unknown,
          });
        }
      } finally {
        _busy.remove(_key);
      }
    }
    return session.chat(host, adminId: owner);
  }

  Future<GiveawayLimits> limits() async {
    Future<int> read(String option) async {
      final reply = await session.ask({
        '@type': 'getOption',
        'name': 'giveaway_$option',
      });
      final value = reply.integer('value');
      if (value == null || value < 0) throw const FormatException();
      return value;
    }

    return GiveawayLimits(
      await read('additional_chat_count_max'),
      await read('country_count_max'),
      await read('duration_max'),
    );
  }

  Future<({bool premium, bool stars})> purchaseAccess() async {
    if (!direct) return (premium: false, stars: false);
    final config = await session.ask({'@type': 'getApplicationConfig'});
    final members = config.objects('members') ?? const <TdObject>[];
    bool flag(String key) => members.any(
      (member) =>
          member.str('key') == key &&
          member.obj('value')?.type == 'jsonValueBoolean' &&
          member.obj('value')?.boolean('value') == true,
    );
    final enabled = flag('giveaway_gifts_purchase_available');
    return (
      premium: enabled,
      stars: enabled && !flag('stars_purchase_blocked'),
    );
  }

  Future<List<GiveawayOffer>> catalog({bool? stars}) async {
    final reply = await session.ask(
      stars == null
          ? {'@type': 'getChatBoostStatus', 'chat_id': host}
          : stars
          ? {'@type': 'getStarGiveawayPaymentOptions'}
          : {
              '@type': 'getPremiumGiveawayPaymentOptions',
              'boosted_chat_id': host,
            },
    );
    if (reply.type !=
        (stars == null
            ? 'chatBoostStatus'
            : stars
            ? 'starGiveawayPaymentOptions'
            : 'premiumGiveawayPaymentOptions')) {
      throw const FormatException();
    }
    return GiveawayOffer.parse(reply).toList();
  }

  Future<void> _save(GiveawayOrder order, [GiveawayState? state]) async {
    if (state != null) order.data['state'] = state.name;
    final entries = orders
        .where((o) => o.data['id'] != order.data['id'])
        .toList();
    // Keep evidence for any older duplicate still awaiting reconciliation,
    // even after the ordinary receipt list rolls over.
    final pending = {
      for (final row in [order, ...entries])
        if (row.unresolved) row.data['digest'],
    };
    bool retain(GiveawayOrder row) =>
        row.unresolved ||
        row.paymentUnconfirmed ||
        (row.post > 0 && pending.contains(row.data['digest']));
    final history = [
      order,
      ...entries.where(retain),
      ...entries.where((o) => !retain(o)).take(20),
    ];
    if (!await _prefs.setStringList(
      _key,
      history.map((o) => jsonEncode(o.data)).toList(),
    )) {
      throw StateError('Giveaway record unavailable');
    }
  }

  Future<List<TdObject>> _history([int from = 0]) async {
    final page = await session.ask({
      '@type': 'getChatHistory',
      'chat_id': host,
      'from_message_id': from,
      'offset': 0,
      'limit': 50,
      'only_local': false,
    });
    if (page.type != 'messages' || page.objects('messages') == null) {
      throw const FormatException();
    }
    return page.objects('messages')!;
  }

  /// Re-read rights and price after the preview. A successful invoice already
  /// creates its giveaway, so only a prepaid request ever invokes launch.
  Future<GiveawayOrder> submit(
    GiveawayOffer offer,
    TdObject rules,
    Future<bool?> Function(TdObject invoice) checkout, {
    required bool Function() visible,
  }) async {
    if (!_busy.add(_key)) throw StateError('Order in progress');
    try {
      if (rules.int64('boosted_chat_id') != host ||
          await session.me() != owner ||
          orders.any((o) => o.blocks(offer, rules))) {
        throw const GiveawayUnavailable();
      }
      if (!offer.isPrepaid) {
        final access = await purchaseAccess();
        if (!(offer.stars > 0 ? access.stars : access.premium)) {
          throw const GiveawayUnavailable();
        }
      }
      final options = await catalog(
        stars: offer.isPrepaid ? null : offer.stars > 0,
      );
      if (!options.any(offer.matches)) throw const GiveawayUnavailable();
      final history = await _history();
      await Future.wait(
        [
          host,
          ...?rules.int64Array('additional_chat_ids'),
        ].map((id) => session.chat(id, adminId: owner)),
      );
      if (!visible() ||
          !session.current() ||
          (rules.integer('winners_selection_date') ?? 0) < giveawayNow + 60) {
        throw const GiveawayUnavailable();
      }
      final request = offer.request(rules);
      final order = GiveawayOrder({
        if (!offer.isPrepaid) 'journal': invoiceJournalKey(owner, request),
        'id': DateTime.now().microsecondsSinceEpoch,
        'date': giveawayNow,
        'prepaid': offer.prepaid,
        'stars': offer.stars,
        'months': offer.months,
        'winners': offer.winners,
        'currency': offer.currency,
        'amount': offer.amount,
        'digest': GiveawayOrder.digest(
          rules,
          offer.stars,
          offer.months,
          offer.winners,
        ),
        'after': history.firstOrNull?.int64('id') ?? 0,
      });
      await _save(order, GiveawayState.pending);
      var result = GiveawayState.unknown;
      if (!offer.isPrepaid) await _save(order, GiveawayState.verifying);
      if (!visible() || !session.current()) {
        await _save(order, GiveawayState.canceled);
        return order;
      }
      try {
        if (offer.isPrepaid) {
          final ack = await session.ask(request);
          if (ack.type == 'ok') result = GiveawayState.verifying;
        } else {
          result = switch (await checkout(request)) {
            true => GiveawayState.paid,
            false => GiveawayState.canceled,
            null => GiveawayState.unknown,
          };
        }
      } on GiveawayPaymentFailed {
        result = GiveawayState.failed;
      } on TdError catch (error) {
        if (error.code == 400 || error.code == 403) {
          result = GiveawayState.failed;
        }
      } catch (_) {
        // An interrupted request may already have succeeded server-side.
      }
      await _save(order, result);
      if (order.unresolved && session.current()) {
        try {
          await _reconcile(order);
        } catch (_) {
          // Keep the durable state and offer a read-only verification action.
        }
      }
      return order;
    } finally {
      _busy.remove(_key);
    }
  }

  Future<void> reconcile(GiveawayOrder order) async {
    if (!_busy.add(_key)) throw StateError('Order in progress');
    try {
      final current = orders.firstWhere(
        (o) => o.data['id'] == order.data['id'],
      );
      if (current.unresolved) await _reconcile(current);
    } finally {
      _busy.remove(_key);
    }
  }

  Future<void> _reconcile(GiveawayOrder order) async {
    final attributed = {
      for (final other in orders)
        if (other.post > 0 && other.data['id'] != order.data['id']) other.post,
    };
    if (order.prepaid.isNotEmpty) {
      final available = (await catalog()).any(
        (offer) => offer.prepaid == order.prepaid,
      );
      if (available) return;
      if (order.data['consumed'] != true) {
        order.data['consumed'] = true;
        await _save(order);
      }
    }
    // TDLib can return fewer than the requested number of messages. Keep
    // advancing through older pages across manual checks and app restarts.
    // After reaching the pre-order boundary, check newest activity next time.
    var from = order.cursor;
    for (var page = 0; page < 5; page++) {
      final history = await _history(from);
      final post = history
          .where(
            (m) =>
                !attributed.contains(m.int64('id')) &&
                order.matchesPost(m, host),
          )
          .firstOrNull;
      if (post != null) {
        order.data.remove('cursor');
        order.data['post'] = post.int64('id');
        await _save(order);
        return;
      }
      final last = history.lastOrNull?.int64('id') ?? 0;
      if (last <= (order.data.int64('after') ?? 0) || last == from) {
        from = 0;
        break;
      }
      from = last;
    }
    if (from != order.cursor) {
      order.data['cursor'] = from;
      await _save(order);
    }
  }
}
