import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../app/navo_router.dart';
import '../chat/chat_picker_view.dart';
import '../components/confirm_dialog.dart';
import '../tdlib/td_models.dart';
import '../components/navo_glass_components.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../settings/app_lock_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'gift_models.dart';
import 'gift_sticker_view.dart';

/// Increases are quoted as the new total. Never change the recipient of a
/// previous bid, or treat a higher server minimum as consent to spend more.
({int prior, int minimum, int round})? auctionQuote(
  TdObject state,
  int recipient,
  int now,
) {
  if (state.type != 'auctionStateActive' ||
      recipient <= 0 ||
      (state.integer('start_date') ?? now + 1) > now ||
      (state.integer('end_date') ?? 0) <= now ||
      (state.integer('current_round_end_date') ?? 0) <= now) {
    return null;
  }
  final previous = state.obj('user_bid');
  if (previous != null &&
      previous['was_returned'] != true &&
      previous.obj('owner_id')?.int64('user_id') != recipient) {
    return null;
  }
  final prior = previous?['was_returned'] == true
      ? 0
      : previous?.int64('star_count') ?? 0;
  final min = state.int64('min_bid') ?? 0;
  if (min <= 0 || prior < 0) return null;
  return (
    prior: prior,
    minimum: math.max(
      math.max(min, prior + 1),
      previous?.int64('next_bid_star_count') ?? 0,
    ),
    round: state.integer('current_round_number') ?? 0,
  );
}

TdObject auctionBidRequest(
  String gift,
  int recipient,
  int total,
  int prior, {
  String text = '',
  bool private = true,
}) {
  if ((int.tryParse(gift) ?? 0) <= 0 ||
      recipient <= 0 ||
      prior < 0 ||
      total <= prior ||
      total > 9007199254740991)
    throw const FormatException();
  return {
    '@type': prior == 0 ? 'placeGiftAuctionBid' : 'increaseGiftAuctionBid',
    'star_count': total,
    'gift_id': gift,
    if (prior == 0) ...{
      'user_id': recipient,
      'text': text.isEmpty
          ? null
          : {'@type': 'formattedText', 'text': text, 'entities': <Object>[]},
      'is_private': private,
    },
  };
}

class GiftAuctionView extends StatefulWidget {
  const GiftAuctionView({
    super.key,
    required this.auction,
    required this.clientId,
  });
  final String auction;
  final int clientId;
  @override
  State<GiftAuctionView> createState() => _AuctionState();
}

class _AuctionState extends State<GiftAuctionView> {
  final td = TdClient.shared;
  final amount = TextEditingController();
  late final int slot;
  int me = 0;
  int? selected;
  final note = TextEditingController();
  int maxText = 0;
  bool private = true;
  String? selectedTitle;
  final _names = <int, String>{};
  int? _existing(TdObject? state) {
    final bid = state?.obj('user_bid');
    return bid == null || bid['was_returned'] == true
        ? null
        : bid.obj('owner_id')?.int64('user_id');
  }

  int _target(TdObject? state) => _existing(state) ?? selected ?? me;
  String name(int id) => id == me
      ? AppStrings.t(AppStringKeys.navoBidMe)
      : '${_names[id] ?? (id == selected ? selectedTitle : null) ?? ""} · $id';
  Future<TdObject> _user(int id) async {
    final user = await query({'@type': 'getUser', 'user_id': id});
    if (user.int64('id') != id || user.obj('type')?.type != 'userTypeRegular')
      throw StateError('Unavailable recipient');
    return user;
  }

  Future<void> choose() async {
    if (!active || busy || _existing(current?.obj('state')) != null) return;
    setState(() => busy = true);
    try {
      final chat = await NavoRouter.pushPage<ChatSummary>(
        context,
        ChatPickerView(
          chatFilter: (chat) =>
              chat.kind == ChatKind.privateChat &&
              !chat.peerIsDeleted &&
              chat.id > 0 &&
              chat.id != me,
        ),
      );
      if (chat == null || !active) return;
      final user = await _user(chat.id);
      if (!active) return;
      selected = chat.id;
      selectedTitle = TDParse.userName(user);
      _names[chat.id] = selectedTitle!;
      note.clear();
      private = true;
      if ((user.int64('paid_message_star_count') ?? 0) > 0) {
        maxText = 0;
      } else {
        final option = await query({
          '@type': 'getOption',
          'name': 'gift_text_length_max',
        });
        maxText = option.int64('value') ?? 0;
      }
    } catch (_) {
      maxText = 0;
      if (mounted && active)
        showToast(context, AppStringKeys.topicPostContentActionFailed);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> wins() async {
    if (!active || busy || opened == null) return;
    setState(() => busy = true);
    try {
      final result = await query({
        '@type': 'getGiftAuctionAcquiredGifts',
        'gift_id': opened,
      });
      final items = result.objects('gifts')!;
      if (!mounted || !active) return;
      await showGlassModalPanel<void>(
        context: context,
        maxWidth: 520,
        heightFraction: .65,
        builder: (ctx) => SafeArea(
          child: ListView(
            children: [
              ListTile(
                title: Text(AppStrings.t(AppStringKeys.navoAuctionWins)),
              ),
              for (final item in items)
                ListTile(
                  title: Text(
                    '#${item['unique_gift_number']} · ⭐ ${item['star_count']}',
                  ),
                  subtitle: Text(
                    DateFormat.yMMMd().add_jm().format(
                      DateTime.fromMillisecondsSinceEpoch(
                        (item.integer('date') ?? 0) * 1000,
                      ),
                    ),
                  ),
                  trailing: Text(
                    '#${item['auction_round_number']} / ${item['auction_round_position']}',
                  ),
                ),
            ],
          ),
        ),
      );
    } catch (_) {
      if (mounted && active)
        showToast(context, AppStringKeys.topicPostContentActionFailed);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  bool busy = false, failed = false;
  TdObject? current;
  StreamSubscription<TdObject>? sub;
  String? opened;
  bool get active =>
      mounted &&
      td.isClientActiveForSlot(slot, widget.clientId) &&
      !AppLockController.shared.locked &&
      !AppLockController.shared.decoyMode;
  int get now => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  Future<TdObject> query(TdObject data) async {
    if (!active) throw StateError('Stale session');
    final result = await td.queryTo(data, widget.clientId);
    if (!active) throw StateError('Stale session');
    return result;
  }

  Future<TdObject> fetch() =>
      query({'@type': 'getGiftAuctionState', 'auction_id': widget.auction});
  @override
  void initState() {
    super.initState();
    slot = td.activeSlot;
    sub = td.subscribe().listen((update) {
      final item = update.obj('state');
      if (active &&
          !busy &&
          update.type == 'updateGiftAuctionState' &&
          item?.obj('gift')?.obj('auction_info')?['id'] == widget.auction) {
        setState(() => current = item);
      }
    });
    unawaited(refresh());
  }

  Future<void> refresh() async {
    if (!active || busy) return;
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      me = (await query({'@type': 'getMe'})).int64('id')!;
      final item = await fetch();
      final gift = item.obj('gift')!;
      if (gift.obj('auction_info')?['id'] != widget.auction) {
        throw const FormatException();
      }
      if (opened == null) {
        final id = gift['id'].toString();
        await query({'@type': 'openGiftAuction', 'gift_id': id});
        opened = id;
      }
      current = item;
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    unawaited(sub?.cancel());
    amount.dispose();
    note.dispose();
    final id = opened;
    if (id != null && td.clientId(slot) == widget.clientId) {
      unawaited(
        td
            .queryTo({
              '@type': 'closeGiftAuction',
              'gift_id': id,
            }, widget.clientId)
            .then<void>((_) {}, onError: (_, _) {}),
      );
    }
    super.dispose();
  }

  Future<void> bid() async {
    if (!active || busy || current == null || opened == null) return;
    final recipient = _target(current!.obj('state'));
    final quote = auctionQuote(current!.obj('state')!, recipient, now);
    final message = note.text;
    final hidden = private;
    final total = int.tryParse(amount.text);
    if (quote == null ||
        total == null ||
        total < quote.minimum ||
        total > 9007199254740991) {
      showToast(context, AppStringKeys.navoBidPending);
      return;
    }
    setState(() => busy = true);
    var submitted = false;
    try {
      if (recipient != me) {
        final user = await _user(recipient);
        if (quote.prior == 0 &&
            message.isNotEmpty &&
            (user.int64('paid_message_star_count') ?? 0) > 0)
          throw const FormatException();
        _names[recipient] = TDParse.userName(user);
      }
      if (!active || !mounted) return;
      final recipientLabel = name(recipient);
      if (!await confirmDialog(
            context,
            title: AppStringKeys.navoGiftAuction,
            message:
                (recipient == me
                    ? AppStrings.t(AppStringKeys.navoBidConfirm, {
                        'value1': total,
                      })
                    : AppStrings.t(AppStringKeys.navoBidRecipient, {
                        'value1': recipientLabel,
                        'value2': total,
                      })) +
                (quote.prior == 0 && recipient != me
                    ? '\n${AppStrings.t(hidden ? AppStringKeys.navoBidPrivacy : AppStringKeys.navoBidPublic)}${message.isEmpty ? "" : "\n$message"}'
                    : '') +
                (quote.prior > 0
                    ? '\n⭐ ${quote.prior} → $total  (+${total - quote.prior})'
                    : ''),
            confirmText: AppStringKeys.navoBid,
          ) ||
          !active) {
        return;
      }
      final fresh = await fetch();
      final next = auctionQuote(fresh.obj('state')!, recipient, now);
      if (next != quote ||
          _target(fresh.obj('state')) != recipient ||
          fresh.obj('gift')?.obj('auction_info')?['id'] != widget.auction ||
          fresh.obj('gift')?['id'].toString() != opened) {
        throw StateError('Bid changed');
      }
      final request = auctionBidRequest(
        opened!,
        recipient,
        total,
        quote.prior,
        text: message,
        private: hidden,
      );
      submitted = true;
      final result = await query(request);
      if (result.type != 'ok') throw StateError('Unverified');
      amount.clear();
      note.clear();
      selected = null;
      maxText = 0;
      private = true;
      current = await fetch();
    } catch (_) {
      if (submitted) failed = true;
      if (mounted && active) showToast(context, AppStringKeys.navoBidPending);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = current?.obj('state');
    final quote = state == null
        ? null
        : auctionQuote(state, _target(state), now);
    final end = state?.integer('end_date') ?? 0;
    return Scaffold(
      appBar: NavoGlassAppBar(
        title: Text(AppStrings.t(AppStringKeys.navoGiftAuction)),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: busy ? null : refresh,
            tooltip: MaterialLocalizations.of(
              context,
            ).refreshIndicatorSemanticLabel,
          ),
        ],
      ),
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                if (busy) const LinearProgressIndicator(),
                if (failed)
                  TextButton(
                    onPressed: refresh,
                    child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
                  ),
                if (state != null && active) ...[
                  Center(
                    child: GiftStickerView(
                      media: GiftParse.stickerMedia(
                        current?.obj('gift')?.obj('sticker'),
                      ),
                      size: 120,
                    ),
                  ),
                  Text(
                    widget.auction,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                  if (end > 0)
                    Text(
                      DateFormat.yMMMd().add_jm().format(
                        DateTime.fromMillisecondsSinceEpoch(end * 1000),
                      ),
                      textAlign: TextAlign.center,
                    ),
                  if (state.type == 'auctionStateFinished')
                    Text(
                      AppStrings.t(AppStringKeys.resourcePromoEnded),
                      textAlign: TextAlign.center,
                    ),
                  if (state['current_round_number'] != null)
                    Text(
                      '${state['current_round_number']} / ${state['total_round_count']}',
                      textAlign: TextAlign.center,
                    ),
                  if (state.obj('user_bid') case final previous?)
                    ListTile(
                      title: Text(AppStrings.t(AppStringKeys.navoBid)),
                      trailing: Text('⭐ ${previous['star_count']}'),
                    ),
                  if ((state.integer('acquired_item_count') ?? 0) > 0)
                    ListTile(
                      leading: const Icon(Icons.card_giftcard),
                      title: Text(AppStrings.t(AppStringKeys.navoAuctionWins)),
                      trailing: Text('${state['acquired_item_count']}'),
                      onTap: busy ? null : wins,
                    ),
                  if (quote != null && !failed) ...[
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.person_outline),
                      title: Text(
                        AppStrings.t(AppStringKeys.giftSendTo, {
                          'name': name(_target(state)),
                        }),
                      ),
                      onTap: busy || quote.prior > 0 ? null : choose,
                      trailing: quote.prior > 0
                          ? const Icon(Icons.lock_outline)
                          : selected == null
                          ? const Icon(Icons.chevron_right)
                          : IconButton(
                              tooltip: AppStrings.t(AppStringKeys.navoBidMe),
                              onPressed: busy
                                  ? null
                                  : () => setState(() {
                                      selected = null;
                                      note.clear();
                                      maxText = 0;
                                      private = true;
                                    }),
                              icon: const Icon(Icons.close),
                            ),
                    ),
                    if (quote.prior == 0 && selected != null) ...[
                      if (maxText > 0)
                        TextField(
                          controller: note,
                          enabled: !busy,
                          maxLength: maxText,
                          decoration: InputDecoration(
                            labelText: AppStrings.t(
                              AppStringKeys.giftMessageHint,
                            ),
                          ),
                        ),
                      SwitchListTile.adaptive(
                        title: Text(AppStrings.t(AppStringKeys.giftHideName)),
                        subtitle: Text(
                          AppStrings.t(
                            private
                                ? AppStringKeys.navoBidPrivacy
                                : AppStringKeys.navoBidPublic,
                          ),
                        ),
                        contentPadding: EdgeInsets.zero,
                        value: private,
                        onChanged: busy
                            ? null
                            : (v) => setState(() => private = v),
                      ),
                    ],
                    TextField(
                      controller: amount,
                      enabled: !busy,
                      keyboardType: TextInputType.number,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: InputDecoration(
                        labelText:
                            '${AppStrings.t(AppStringKeys.navoBidMinimum)} · ⭐ ${quote.minimum}',
                      ),
                    ),
                    const SizedBox(height: 12),
                    NavoGlassButton(
                      prominent: true,
                      onPressed: busy ? null : bid,
                      child: Text(AppStrings.t(AppStringKeys.navoBid)),
                    ),
                  ],
                  for (final level
                      in state.objects('bid_levels') ?? <TdObject>[])
                    ListTile(
                      leading: Text('#${level['position']}'),
                      title: Text('⭐ ${level['star_count']}'),
                    ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
