import 'dart:async';

import 'package:flutter/material.dart';

import '../app/navo_router.dart';
import '../components/navo_glass_components.dart';
import '../components/page_layout.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../premium/premium_gift_detail_view.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/service_message_event.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/app_theme.dart';
import 'giveaway_service.dart';

String giveawayTitle(ServiceMessageEvent e, AppLocalizations l) {
  final key = switch (e.type) {
    'messageGiveawayPrizeStars' =>
      e.fields['is_unclaimed'] == true
          ? AppStringKeys.giveawayReturned
          : AppStringKeys.giveawayReceived,
    'messageGiveawayCreated' => AppStringKeys.giveawayStarted,
    'messageGiveawayCompleted' => AppStringKeys.giveawayEnded,
    'messageGiveawayWinners' => AppStringKeys.giveawayResults,
    _ => AppStringKeys.giveawayTitle,
  };
  return l.t(key);
}

List<String> giveawayLines(
  ServiceMessageEvent e,
  AppLocalizations l,
  String Function(int) name,
) => [...giveawayPrizeLines(e, l), ...giveawayRuleLines(e, l, name)];

List<String> giveawayPrizeLines(ServiceMessageEvent e, AppLocalizations l) {
  final f = e.fields;
  final stars = f['star_count'] as int? ?? 0;
  final months = f['month_count'] as int? ?? 0;
  final count = f['winner_count'];
  final spare = f['unclaimed_prize_count'] as int? ?? 0;
  final main = e.type == 'messageGiveaway';
  final prize = e.type == 'messageGiveawayPrizeStars';
  final created = e.type == 'messageGiveawayCreated';
  return [
    if (f['was_refunded'] == true) l.t(AppStringKeys.giveawayRefunded),
    if (stars > 0)
      prize
          ? l.t(AppStringKeys.giveawayStars, {'value1': stars})
          : l.t(AppStringKeys.giveawayPool, {'value1': stars})
    else if (months > 0)
      l.t(AppStringKeys.giveawayMonths, {'value1': months})
    else if (created || f['is_star_giveaway'] == false)
      'Telegram Premium'
    else if (f['is_star_giveaway'] == true)
      'Telegram Stars',
    if (count != null)
      main
          ? count == 1
                ? l.t(AppStringKeys.giveawaySingle)
                : l.t(AppStringKeys.giveawayPrizes, {'value1': count})
          : count == 1
          ? l.t(AppStringKeys.giveawaySingleWinner)
          : l.t(AppStringKeys.giveawayWinners, {'value1': count}),
    if (spare > 0) l.t(AppStringKeys.giveawayUnallocated, {'value1': spare}),
  ];
}

List<String> giveawayRuleLines(
  ServiceMessageEvent e,
  AppLocalizations l,
  String Function(int) name, {
  bool compact = false,
}) {
  final f = e.fields;
  final date =
      (f['winners_selection_date'] ?? f['actual_winners_selection_date'])
          as int?;
  final countries = f['country_codes'] as List<String>? ?? const [];
  final chats = f['additional_chat_ids'] as List<int>? ?? const [];
  final description = f['prize_description'] as String? ?? '';
  final main = e.type == 'messageGiveaway';
  final created = e.type == 'messageGiveawayCreated';
  return [
    if (e.targetChatId case final host?)
      l.t(AppStringKeys.giveawayHost, {'value1': name(host)}),
    if (main) l.t(AppStringKeys.giveawayJoinHost),
    if (chats.isNotEmpty)
      '${l.t(AppStringKeys.giveawayAlsoJoin)} · ${chats.map(name).join(", ")}',
    if (main && !compact && f['only_new_members'] != true)
      l.t(AppStringKeys.giveawayAllMembers),
    if (main && !compact && countries.isEmpty)
      l.t(AppStringKeys.giveawayAllRegions),
    if (f['only_new_members'] == true) l.t(AppStringKeys.giveawayNewMembers),
    if (countries.isNotEmpty)
      '${l.t(AppStringKeys.giveawayRegions)} · ${countries.map((code) => giveawayCountry(l, code)).join(", ")}',
    if (main)
      f['has_public_winners'] == true
          ? l.t(AppStringKeys.giveawayPublic)
          : l.t(AppStringKeys.giveawayPrivate),
    if (date != null && date > 0)
      '${l.t(AppStringKeys.giveawayDraw)} · ${giveawayDate(date)}',
    if (description.isNotEmpty)
      '${l.t(AppStringKeys.giveawayExtraPrize)} · $description',
    if (created) l.t(AppStringKeys.giveawaySeePost),
  ];
}

class GiveawayView extends StatefulWidget {
  const GiveawayView({
    super.key,
    required this.message,
    required this.session,
    required this.chatTitle,
  });
  final ChatMessage message;
  final String chatTitle;
  final GiveawaySession session;
  @override
  State<GiveawayView> createState() => _GiveawayViewState();
}

class _GiveawayViewState extends State<GiveawayView> {
  final _chats = <int, GiveawayChat>{};
  final _pending = <int>{};
  GiveawayResult? _result;
  bool _busy = false, _denied = false, _joinFailed = false, _missing = false;
  List<TdObject>? _deposits;
  String _next = '';
  bool _checking = false, _txFailed = false;
  bool get _active => mounted && widget.session.current();
  ServiceMessageEvent get _event => widget.message.serviceEvent!;
  AppLocalizations get l => context.l10n;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  Future<void> _refresh({int? join}) async {
    if (!_active || _busy || _checking) return;
    final recheckDeposits = _deposits != null || _txFailed;
    setState(() {
      _deposits = null;
      _next = '';
      _txFailed = false;
      _busy = true;
      _joinFailed = false;
      _denied = false;
      _missing = false;
    });
    try {
      if (join != null) {
        try {
          if (!await widget.session.join(join)) _pending.add(join);
        } catch (_) {
          _joinFailed = true;
        }
      }
      if (!_active) return;
      final result = await widget.session.inspect(widget.message);
      if (!_active) return;
      _result = result;
      _chats.clear();
      await Future.wait(
        result.requiredChats.map((id) async {
          try {
            final chat = await widget.session.chat(id);
            if (!_active) return;
            _chats[id] = chat;
            if (chat.member) _pending.remove(id);
          } catch (_) {
            // A private additional chat must not obscure the draw result.
          }
        }),
      );
    } catch (e) {
      _result = null;
      _denied =
          e is TdError && (e.code == 403 || e.message.contains('PRIVATE'));
      _missing =
          e is GiveawayUnavailable ||
          (e is TdError && (e.code == 404 || e.code == 400));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (recheckDeposits && _active) {
      final host = _result?.host ?? _event.targetChatId;
      if (host != null && (_original > 0 || _event.hasStarsCredit)) {
        await _transactions(host, _original);
      }
    }
  }

  int get _original =>
      _event.targetMessageId ??
      _result?.source.targetMessageId ??
      _result?.messageId ??
      0;

  Future<void> _transactions(int host, int id) async {
    if (!_active || _busy || _checking) return;
    setState(() {
      _checking = true;
      _txFailed = false;
    });
    try {
      final page = await widget.session.deposits(
        host,
        id,
        _next,
        prize: _event,
      );
      if (!_active) return;
      _next = page.next;
      (_deposits ??= []).addAll(page.deposits);
    } catch (_) {
      _txFailed = true;
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  String _name(int id) =>
      _chats[id]?.name ??
      (widget.message.chatId == id && widget.chatTitle.isNotEmpty
          ? widget.chatTitle
          : '$id');

  Future<void> _open(int id) async {
    if (!_active || _busy) return;
    await NavoRouter.openChatInfo<void>(context, chatId: id, title: _name(id));
    if (_active) await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final r = _result;
    final e = _event;
    final host = r?.host ?? e.targetChatId;
    final original = _original;
    final post = r?.source ?? e;
    final info = r?.info;
    final actual = info?.integer('actual_winners_selection_date') ?? 0;
    final winners = info?.integer('winner_count') ?? 0;
    final remaining = (post.fields['winner_count'] as int? ?? 0) - winners;
    final title = giveawayTitle(e, l);
    return Scaffold(
      body: SafeArea(
        child: NavoPageContent(
          child: Column(
            children: [
              NavHeader(title: title),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.all(20),
                  children: [
                    Icon(
                      Icons.card_giftcard_rounded,
                      size: 54,
                      color: context.colors.action,
                    ),
                    const SizedBox(height: 12),
                    if (!widget.session.current())
                      Text(l.t(AppStringKeys.giveawayChangedAccount))
                    else ...[
                      for (final line in giveawayLines(post, l, _name))
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 3),
                          child: Text(line, textAlign: TextAlign.center),
                        ),
                      const Divider(height: 30),
                      if (_busy)
                        const LinearProgressIndicator()
                      else if (r == null)
                        Text(
                          _denied
                              ? l.t(AppStringKeys.giveawayNoAccess)
                              : _missing
                              ? l.t(AppStringKeys.giveawayMissingPost)
                              : l.t(AppStringKeys.giveawayRetry),
                        )
                      else ...[
                        Text(
                          r.status(l, _chats),
                          style: AppTextStyle.body(
                            context.colors.action,
                            weight: AppTextWeight.semibold,
                          ),
                        ),
                        if (actual > 0)
                          Text(
                            '${l.t(AppStringKeys.giveawayDrawn)} · ${giveawayDate(actual)}',
                          ),
                        if (r.ended &&
                            r.info.boolean('was_refunded') != true &&
                            post.type == 'messageGiveaway') ...[
                          Text(
                            l.t(AppStringKeys.giveawaySelected, {
                              'value1': winners,
                            }),
                          ),
                          if (remaining > 0)
                            Text(
                              l.t(AppStringKeys.giveawayUnallocated, {
                                'value1': remaining,
                              }),
                            ),
                        ],
                        if (r.code.isNotEmpty)
                          NavoGlassButton(
                            onPressed: () {
                              if (_active) {
                                unawaited(openNavoGiftCode(context, r.code));
                              }
                            },
                            label: l.t(AppStringKeys.giveawayCheckCode),
                          ),
                        if (_joinFailed)
                          Text(l.t(AppStringKeys.giveawayJoinFailed)),
                        if (post.type == 'messageGiveaway')
                          for (final id in r.requiredChats)
                            ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Text(_name(id)),
                              onTap: () => _open(id),
                              subtitle: Text(
                                _chats[id]?.member == true
                                    ? l.t(AppStringKeys.giveawayJoined)
                                    : _pending.contains(id)
                                    ? l.t(AppStringKeys.giveawayRequested)
                                    : _chats[id]?.canJoin == true
                                    ? l.t(AppStringKeys.giveawayNotJoined)
                                    : l.t(AppStringKeys.giveawayOpenChat),
                              ),
                              trailing:
                                  r.eligible &&
                                      _chats[id]?.canJoin == true &&
                                      !_pending.contains(id)
                                  ? TextButton(
                                      onPressed: () => _refresh(join: id),
                                      child: Text(
                                        _chats[id]?.approval == true
                                            ? l.t(
                                                AppStringKeys
                                                    .giveawayRequestJoin,
                                              )
                                            : l.t(
                                                AppStringKeys.linkHandlerJoin,
                                              ),
                                      ),
                                    )
                                  : const Icon(Icons.chevron_right),
                            ),
                      ],
                      if (e.type == 'messageGiveawayWinners' &&
                          e.fields['was_refunded'] != true) ...[
                        if (e.userIds.isEmpty)
                          Text(l.t(AppStringKeys.giveawayUnavailableList)),
                        for (final user in e.userIds)
                          _Winner(user, widget.session),
                        if ((e.fields['winner_count'] as int? ?? 0) >
                            e.userIds.length)
                          Text(l.t(AppStringKeys.giveawayPartialList)),
                      ],
                      if ((r?.won ?? 0) > 0 ||
                          e.type == 'messageGiveawayPrizeStars') ...[
                        if (post != e) Text(giveawayTitle(e, l)),
                        Text(l.t(AppStringKeys.giveawayCredit)),
                        if (_txFailed)
                          Text(l.t(AppStringKeys.giveawayTransactionError)),
                        if (_deposits?.isEmpty == true)
                          Text(l.t(AppStringKeys.giveawayMissingCredit)),
                        for (final deposit in _deposits ?? const <TdObject>[])
                          Text(
                            '+${deposit.obj("star_amount")?.int64("star_count")} Stars · ${giveawayDate(deposit.integer("date")!)}',
                          ),
                        if (host != null &&
                            (original > 0 || e.hasStarsCredit) &&
                            (_deposits == null || _next.isNotEmpty))
                          TextButton(
                            onPressed: _checking || _busy
                                ? null
                                : () => _transactions(host, original),
                            child: Text(
                              _next.isEmpty
                                  ? l.t(AppStringKeys.giveawayTransactions)
                                  : l.t(AppStringKeys.giveawayOlder),
                            ),
                          ),
                      ],
                      const SizedBox(height: 12),
                      NavoGlassButton(
                        onPressed: _busy || _checking ? null : _refresh,
                        label: l.t(AppStringKeys.giveawayRefresh),
                      ),
                      if (host != null && original > 0 && _result != null)
                        TextButton(
                          onPressed: () {
                            if (_active) {
                              NavoRouter.openChatById(
                                context,
                                chatId: host,
                                title: _name(host),
                                messageId: original,
                              );
                            }
                          },
                          child: Text(l.t(AppStringKeys.giveawayOriginal)),
                        ),
                    ],
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Winner extends StatelessWidget {
  const _Winner(this.id, this.session);
  final int id;
  final GiveawaySession session;

  @override
  Widget build(BuildContext context) {
    final user = TelegramEntityStore.shared.cached(TelegramEntityType.user, id);
    final name = user == null ? '$id' : TDParse.userName(user);
    return ListTile(
      title: Text(name),
      leading: const Icon(Icons.emoji_events_outlined),
      onTap: () {
        if (session.current()) {
          unawaited(
            NavoRouter.openUserProfile(context, userId: id, name: name),
          );
        }
      },
    );
  }
}
