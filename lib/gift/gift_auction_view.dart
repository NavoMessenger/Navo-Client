import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../components/confirm_dialog.dart';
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
  int me,
  int now,
) {
  if (state.type != 'auctionStateActive' ||
      me <= 0 ||
      (state.integer('start_date') ?? now + 1) > now ||
      (state.integer('end_date') ?? 0) <= now ||
      (state.integer('current_round_end_date') ?? 0) <= now) {
    return null;
  }
  final previous = state.obj('user_bid');
  if (previous != null && previous.obj('owner_id')?.int64('user_id') != me) {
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
    final quote = auctionQuote(current!.obj('state')!, me, now);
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
      if (!await confirmDialog(
            context,
            title: AppStringKeys.navoGiftAuction,
            message:
                AppStrings.t(AppStringKeys.navoBidConfirm, {'value1': total}) +
                (quote.prior > 0
                    ? '\n⭐ ${quote.prior} → $total  (+${total - quote.prior})'
                    : ''),
            confirmText: AppStringKeys.navoBid,
          ) ||
          !active) {
        return;
      }
      final fresh = await fetch();
      final next = auctionQuote(fresh.obj('state')!, me, now);
      if (next != quote || fresh.obj('gift')?['id'].toString() != opened) {
        throw StateError('Bid changed');
      }
      submitted = true;
      final result = await query({
        '@type': quote.prior == 0
            ? 'placeGiftAuctionBid'
            : 'increaseGiftAuctionBid',
        'star_count': total,
        'gift_id': opened,
        if (quote.prior == 0) ...{
          'user_id': me,
          'text': null,
          'is_private': true,
        },
      });
      if (result.type != 'ok') throw StateError('Unverified');
      amount.clear();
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
    final quote = state == null ? null : auctionQuote(state, me, now);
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
                  if (quote != null && !failed) ...[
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
