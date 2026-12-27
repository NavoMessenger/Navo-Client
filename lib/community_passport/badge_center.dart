part of 'community_passport_views.dart';

Future<void> _showMetrics(
  BuildContext context,
  BadgeAccount account,
  CommunityBadgeCampaign campaign,
) async {
  final slot = account.slot;
  final client = account.client;
  try {
    await account.requireOwner(campaign.chatId);
    final owner = account.userId;
    if (!context.mounted || !badgeAccountCurrent(account, slot, client)) {
      return;
    }
    final metrics = await CommunityPassportApi.metrics(campaign.id, owner);
    if (!context.mounted || !badgeAccountCurrent(account, slot, client)) {
      return;
    }
    await showNavoGlassDialog<void>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(AppStrings.t('communityBadgeMetrics')),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 420),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(campaign.badgeTitle),
                const SizedBox(height: 16),
                for (final key in [
                  'claims_total',
                  'wearers_now',
                  if (campaign.isTargeted) 'assigned_total',
                  if (campaign.isTargeted) 'pending_total',
                  'open_community',
                  'view',
                  'open_navo',
                  'download',
                  'share',
                  'claims_30d',
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            AppStrings.t('communityBadgeMetric_$key'),
                          ),
                        ),
                        Text('${metrics[key] ?? 0}'),
                      ],
                    ),
                  ),
                const SizedBox(height: 12),
                Text(AppStrings.t('communityBadgeMetricsNote')),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Icon(NavoGlyph.xmark),
          ),
        ],
      ),
    );
  } catch (error) {
    if (context.mounted && badgeAccountCurrent(account, slot, client)) {
      showToast(context, _friendlyError(error));
    }
  }
}

bool _compactCenter(BuildContext context) =>
    MediaQuery.sizeOf(context).height < 560 ||
    MediaQuery.textScalerOf(context).scale(16) > 21;

class BadgeCenterView extends StatefulWidget {
  const BadgeCenterView({
    super.key,
    this.showReceived = false,
    this.accountFactory = BadgeAccount.new,
  });
  final BadgeAccount Function(AccountSummary) accountFactory;
  final bool showReceived;
  @override
  State<BadgeCenterView> createState() => _BadgeCenterViewState();
}

class _BadgeCenterViewState extends State<BadgeCenterView> {
  BadgeAccount? _account;
  late final int _initial = context.read<AccountStore>().activeSlot;
  @override
  void dispose() {
    _account?.close();
    super.dispose();
  }

  void _select(AccountSummary summary) {
    final selected = _account;
    if (selected != null &&
        selected.valid &&
        selected.slot == summary.slot &&
        selected.userId == summary.userId) {
      return;
    }
    setState(() {
      _account?.close();
      _account = widget.accountFactory(summary);
    });
  }

  @override
  Widget build(BuildContext context) {
    // Unread counters and avatar downloads do not change the center. Keep
    // the client identity in the selection so a recycled slot is detected.
    context.select<AccountStore, List<(int, int, String, int?, bool)>>(
      (store) => [
        for (final a in store.summaries)
          if (a.userId > 0)
            (
              a.slot,
              a.userId,
              a.name,
              TdClient.shared.clientId(a.slot),
              TdClient.shared.isClientReady(
                TdClient.shared.clientId(a.slot) ?? 0,
              ),
            ),
      ],
    );
    final accounts = context
        .read<AccountStore>()
        .summaries
        .where((a) => a.userId > 0)
        .toList();
    final first = accounts.where((a) => a.slot == _initial).firstOrNull;
    if (_account == null && first != null) {
      _account = widget.accountFactory(first);
    }
    final selected = _account;
    final summary = accounts
        .where((a) => a.slot == selected?.slot && a.userId == selected?.userId)
        .firstOrNull;
    if (summary == null) selected?.close();
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t('badgeCenter'),
              trailing:
                  badgeTestnetOrigin == null ||
                      selected == null ||
                      !selected.valid
                  ? null
                  : TextButton(
                      onPressed: () => NavoRouter.pushPage<void>(
                        context,
                        _BadgeEarnings(account: selected),
                      ),
                      child: Text(badgeTonText('收益中心', 'Earnings')),
                    ),
            ),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 720),
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
                        child: SettingsCard(
                          children: [
                            PopupMenuButton<AccountSummary>(
                              tooltip: AppStrings.t('badgeSwitch'),
                              onSelected: _select,
                              itemBuilder: (_) => [
                                if (_compactCenter(context))
                                  PopupMenuItem(
                                    enabled: false,
                                    child: Text(AppStrings.t('badgeLocal')),
                                  ),
                                for (final a in accounts)
                                  CheckedPopupMenuItem(
                                    value: a,
                                    checked: a.slot == selected?.slot,
                                    child: Text(
                                      a.name,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              child: NavigationRow(
                                leading: Icon(
                                  Icons.account_circle_outlined,
                                  color: context.colors.action,
                                ),
                                title: Text(
                                  summary?.name ?? AppStrings.t('badgeSwitch'),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: _compactCenter(context)
                                    ? null
                                    : Text(
                                        AppStrings.t('badgeLocal'),
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                showChevron: false,
                                trailing: const Icon(Icons.unfold_more_rounded),
                              ),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: selected == null || !selected.valid
                            ? _CenteredMessage(
                                icon: Icons.person_outline,
                                message: AppStrings.t(
                                  AppStringKeys.communityPassportAccountChanged,
                                ),
                                actionLabel: AppStrings.t('badgeCatalogRetry'),
                                onAction: () {
                                  final a = accounts
                                      .where(
                                        (e) =>
                                            e.slot ==
                                                (selected?.slot ?? _initial) &&
                                            (selected == null ||
                                                e.userId == selected.userId),
                                      )
                                      .firstOrNull;
                                  if (a != null) _select(a);
                                },
                              )
                            : _BadgeHome(
                                key: ObjectKey(selected),
                                showReceived:
                                    widget.showReceived &&
                                    selected.slot == _initial,
                                account: selected,
                              ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _BadgeHome extends StatefulWidget {
  const _BadgeHome({
    super.key,
    required this.account,
    required this.showReceived,
  });
  final bool showReceived;
  final BadgeAccount account;
  @override
  State<_BadgeHome> createState() => _BadgeHomeState();
}

class _BadgeHomeState extends State<_BadgeHome> {
  BadgeAccount get account => widget.account;
  final _items = <CommunityBadgeCampaign>[];
  Map<int, String> _chats = {};
  Map<int, DateTime> _drafts = {};
  String _state = 'all';
  int? _chat;
  String? _cursor;
  DateTime? _serverTime;
  final _elapsed = Stopwatch();
  Timer? _refreshExpiry;
  late final _received = ValueNotifier(widget.showReceived);
  final _opening = ValueNotifier(false);
  final _draftTitles = <int, Future<String?>>{};
  final _passportKey = GlobalKey<_CommunityPassportViewState>();
  Widget? _passport;
  bool _loading = false;
  bool _failedMore = false;
  bool _complete = false;
  Object? _error;
  int _serial = 0;
  Future<void>? _pending;
  (int?, String)? _requestFilter;

  DateTime get _now => _serverTime?.add(_elapsed.elapsed) ?? DateTime.now();
  @override
  void dispose() {
    _refreshExpiry?.cancel();
    _received.dispose();
    _opening.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (!widget.showReceived) unawaited(_load());
  }

  void _filterBy(int? chat, String state) {
    if (_chat == chat && _state == state) return;
    _chat = chat;
    _state = state;
    // Only a complete unfiltered result can answer a different query locally.
    if (_complete &&
        !_loading &&
        _error == null &&
        _elapsed.elapsed < const Duration(minutes: 1)) {
      setState(() {});
      return;
    }
    unawaited(_load(reset: true));
  }

  Future<void> _load({
    bool more = false,
    bool verify = false,
    bool reset = false,
  }) {
    final filter = (_chat, _state);
    if (_pending != null && _requestFilter == filter) return _pending!;
    if (more && _cursor == null) return Future.value();
    _requestFilter = filter;
    final serial = ++_serial;
    return _pending =
        _fetch(
          serial,
          filter,
          more: more,
          verify: verify,
          reset: reset,
        ).whenComplete(() {
          if (serial == _serial) _pending = null;
        });
  }

  Future<void> _fetch(
    int serial,
    (int?, String) filter, {
    required bool more,
    required bool verify,
    required bool reset,
  }) async {
    bool current() => mounted && serial == _serial && account.valid;
    setState(() {
      if (reset) {
        _refreshExpiry?.cancel();
        _cursor = null;
        _items.clear();
        _drafts = {};
        _complete = false;
      }
      _error = null;
      _loading = true;
    });
    try {
      await account.verify();
      if (!current()) return;
      if (verify && !await account.authorize(fresh: true)) {
        if (!mounted || !current() || !await account.bind(context)) {
          throw const CommunityPassportException('identity_required');
        }
      }
      if (!current()) return;
      final page = await account.page(
        chat: filter.$1,
        state: filter.$2,
        cursor: more ? _cursor : null,
      );
      if (!current()) return;
      if (!more) {
        _items.clear();
        _chats = page.chats;
        _drafts = page.drafts;
        _draftTitles.removeWhere((id, _) => !_drafts.containsKey(id));
      }
      _serverTime = page.serverTime;
      _elapsed
        ..reset()
        ..start();
      _items.addAll(page.campaigns);
      _cursor = page.cursor;
      _complete = filter == (null, 'all') && _cursor == null;
      _scheduleExpiry();
    } catch (e) {
      if (!current()) return;
      _error = e;
      _failedMore = more;
      if (e is CommunityPassportException &&
          (e.code == 'identity_required' || e.code == 'account_changed')) {
        _items.clear();
        _drafts = {};
        _chats = {};
        _draftTitles.clear();
        _cursor = null;
        _complete = false;
        _failedMore = false;
        _refreshExpiry?.cancel();
      }
    } finally {
      if (mounted && serial == _serial) setState(() => _loading = false);
    }
  }

  void _scheduleExpiry() {
    _refreshExpiry?.cancel();
    final now = _now;
    DateTime? next;
    for (final campaign in _items) {
      final date = campaign.expiresAt;
      if (date != null &&
          date.isAfter(now) &&
          (next == null || date.isBefore(next))) {
        next = date;
      }
    }
    if (next == null) return;
    _refreshExpiry = Timer(
      next.difference(now) + const Duration(seconds: 1),
      () {
        if (!mounted || !account.valid) return;
        // Expiry is known from the server clock. Keep loaded pages and cursor.
        setState(_scheduleExpiry);
      },
    );
  }

  bool _matches(CommunityBadgeCampaign c, DateTime now) {
    if (_chat != null && c.chatId != _chat) return false;
    if (_state == 'all') return true;
    final ended =
        c.expiresAt?.isAfter(now) == false ||
        (c.status != 'active' && c.status != 'paused');
    if (ended) return _state == 'ended';
    if (c.status == 'paused') return _state == 'paused';
    return _state == (c.claimedCount >= c.supply ? 'sold' : 'active');
  }

  Future<void> _open({int? id, CommunityBadgeCampaign? campaign}) async {
    if (_opening.value) return;
    _opening.value = true;
    try {
      final chatId =
          id ??
          campaign?.chatId ??
          await NavoRouter.pushPage<int>(
            context,
            _CommunityPicker(account: account),
          );
      if (chatId == null || !mounted) return;
      var next = false;
      if (campaign != null) {
        if (campaign.awaitingTestnetIssue) {
          final active = await completeTestnetIssue(
            context,
            account,
            campaign,
            resumed: true,
          );
          if (!mounted || active == null || !account.valid) return;
          campaign = active;
          CommunityBadgeCatalog.changed(chatId);
          await _pending;
          if (!mounted || !account.valid) return;
          await _load();
          if (!mounted || !account.valid) return;
        } else {
          await account.requireOwner(chatId);
          if (!mounted || !account.valid) return;
        }
        final issued = campaign;
        var enableNft = false;
        await showCommunityBadgeDistribution(
          context,
          account: account,
          ownerId: account.userId,
          campaign: campaign,
          onNextEdition: () => next = true,
          onMetrics: () => unawaited(_showMetrics(context, account, issued)),
          onEnableNft: badgeTestnetOrigin != null && !issued.tonTestnet
              ? () => enableNft = true
              : null,
        );
        if (enableNft && mounted && account.valid) {
          final updated = await completeTestnetIssue(
            context,
            account,
            issued,
            existing: true,
          );
          if (!mounted || !account.valid || updated == null) return;
          await _pending;
          if (!mounted || !account.valid) return;
          final index = _items.indexWhere((c) => c.id == issued.id);
          if (index >= 0) {
            setState(() {
              _items[index] = updated;
              _scheduleExpiry();
            });
          }
          if (updated.tonTestnet) {
            CommunityBadgeCatalog.changed(chatId);
            final passport = _passportKey.currentState;
            if (passport != null &&
                passport._claims.any((c) => c.campaign.id == issued.id)) {
              unawaited(passport._load());
            }
          }
          showToast(
            context,
            updated.tonTestnet
                ? badgeTonText(
                    '已开启 NFT 升级，原领取记录和编号已保留。',
                    'NFT upgrades enabled. Original claims and numbers are preserved.',
                  )
                : badgeTonText(
                    '等待链上确认，可从原徽章继续。',
                    'Awaiting confirmation. Resume from this badge.',
                  ),
          );
          return;
        }
      }
      if (!mounted || !account.valid) return;
      if (campaign == null || next) {
        final community = await BadgeCommunity.read(account.query, chatId);
        if (community == null) {
          throw const CommunityPassportException('owner_required');
        }
        if (!mounted || !account.valid) return;
        var reload = false;
        var draftChanged = false;
        DateTime? draftTime;
        await NavoRouter.pushPage<void>(
          context,
          CommunityBadgeStudioView(
            account: account,
            chatId: chatId,
            title: community.title,
            username: community.username,
            isChannel: community.channel,
            nextEdition: campaign,
            onDraftChanged: (time) {
              draftChanged = true;
              draftTime = time;
            },
            onReloadRequired: () => reload = true,
          ),
        );
        if (!mounted || !account.valid || !(reload || draftChanged)) return;
        // Do not let an older in-flight page overwrite a confirmed write.
        await _pending;
        if (!mounted || !account.valid) return;
        if (reload) {
          await _load();
        } else {
          final updated = draftTime;
          setState(() {
            _drafts.remove(chatId);
            _draftTitles.remove(chatId);
            if (updated != null) {
              _drafts = {chatId: updated, ..._drafts};
              _draftTitles[chatId] = Future.value(community.title);
            }
          });
        }
      }
    } catch (e) {
      if (mounted) showToast(context, _friendlyError(e));
    } finally {
      if (mounted) _opening.value = false;
    }
  }

  static const _states = {
    'all': 'badgeAll',
    'active': 'badgeActive',
    'paused': 'badgeCatalogPaused',
    'sold': 'badgeCatalogSoldOut',
    'ended': 'badgeEnded',
  };
  Widget _filters() => Row(
    children: [
      Expanded(
        child: PopupMenuButton<int>(
          onSelected: (v) => _filterBy(v == 0 ? null : v, _state),
          itemBuilder: (_) => [
            for (final e in {
              0: AppStrings.t('badgeAllChats'),
              ..._chats,
            }.entries)
              CheckedPopupMenuItem(
                value: e.key,
                checked: e.key == (_chat ?? 0),
                child: Text(
                  e.value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          child: _filter(
            _chats[_chat] ?? AppStrings.t('badgeAllChats'),
            Icons.forum_outlined,
          ),
        ),
      ),
      const SizedBox(width: 8),
      Flexible(
        child: PopupMenuButton<String>(
          onSelected: (v) => _filterBy(_chat, v),
          itemBuilder: (_) => [
            for (final e in _states.entries)
              CheckedPopupMenuItem(
                value: e.key,
                checked: e.key == _state,
                child: Text(AppStrings.t(e.value)),
              ),
          ],
          child: _filter(AppStrings.t(_states[_state]!), Icons.tune_rounded),
        ),
      ),
    ],
  );
  Widget _filter(String label, IconData icon) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 13),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 18, color: context.colors.action),
        const SizedBox(width: 6),
        Flexible(
          child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        const Icon(Icons.expand_more, size: 18),
      ],
    ),
  );

  Widget _card(CommunityBadgeCampaign c) {
    final status = communityBadgeStatusKey(c, now: _now);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SettingsCard(
        children: [
          NavigationRow(
            leading: ProfileBadgeImage(
              url: c.artworkThumbUrl.isEmpty ? c.artworkUrl : c.artworkThumbUrl,
              size: 54,
            ),
            title: Text(
              c.badgeTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${c.chatTitle} · ${AppStrings.t('badgeSeriesEdition', {'value1': c.edition})}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 5),
                Text(
                  [
                    if (c.tonTestnet) badgeTonText('TON 测试网', 'TON testnet'),
                    if (c.pendingNftActivation && badgeTestnetOrigin != null)
                      badgeTonText('继续开启 NFT', 'Resume NFT setup'),
                    if (c.awaitingTestnetIssue)
                      badgeTonText('继续发行', 'Resume issuance')
                    else
                      AppStrings.t(
                        status == 'badgeCatalogAvailable'
                            ? 'badgeActive'
                            : status,
                      ),
                    '${c.claimedCount} / ${c.supply}',
                    if (c.expiresAt != null)
                      MaterialLocalizations.of(
                        context,
                      ).formatShortDate(c.expiresAt!.toLocal()),
                  ].join(' · '),
                  style: AppTextStyle.footnote(
                    status == "badgeCatalogAvailable"
                        ? context.colors.action
                        : context.colors.textSecondary,
                  ),
                ),
                const SizedBox(height: 6),
                LinearProgressIndicator(
                  minHeight: 3,
                  value: c.supply == 0
                      ? 0
                      : (c.claimedCount / c.supply).clamp(0, 1),
                  color: context.colors.action,
                ),
              ],
            ),
            onTap: () => _open(campaign: c),
          ),
        ],
      ),
    );
  }

  Widget _draft(int id, DateTime updated) => NavigationRow(
    leading: Icon(Icons.edit_note, color: context.colors.action),
    title: _chats.containsKey(id)
        ? Text(_chats[id]!, maxLines: 1, overflow: TextOverflow.ellipsis)
        : FutureBuilder<String?>(
            key: ValueKey(id),
            future: _draftTitles.putIfAbsent(
              id,
              () => account
                  .query({'@type': 'getChat', 'chat_id': id})
                  .then((r) => r.str('title')),
            ),
            builder: (_, snapshot) => Text(
              snapshot.data ?? AppStrings.t('badgeDraft'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
    subtitle: Text(
      [
        AppStrings.t('badgeDraft'),
        MaterialLocalizations.of(context).formatShortDate(updated),
        MaterialLocalizations.of(
          context,
        ).formatTimeOfDay(TimeOfDay.fromDateTime(updated)),
      ].join(' · '),
    ),
    onTap: () => _open(id: id),
  );

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SettingsCard(
            children: [
              NavigationRow(
                minHeight: 74,
                leading: CircleAvatar(
                  backgroundColor: c.action.withValues(alpha: 0.13),
                  child: Icon(
                    Icons.workspace_premium_rounded,
                    color: c.action,
                    size: 27,
                  ),
                ),
                title: Text(
                  AppStrings.t('badgeCreate'),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    color: c.action,
                  ),
                ),
                subtitle: _compactCenter(context)
                    ? null
                    : Text(
                        AppStrings.t(AppStringKeys.chatMenuCreateBadgeSubtitle),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                onTap: _open,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: ValueListenableBuilder<bool>(
              valueListenable: _received,
              builder: (_, received, _) =>
                  CupertinoSlidingSegmentedControl<bool>(
                    groupValue: received,
                    children: {
                      false: Text(AppStrings.t('badgeIssued')),
                      true: ListenableBuilder(
                        listenable: BadgeNftInbox.shared,
                        builder: (_, _) {
                          final count = BadgeNftInbox.shared
                              .unread(account.userId)
                              .length;
                          final label = badgeTestnetOrigin == null
                              ? AppStrings.t('badgeReceived')
                              : badgeTonText('我的徽章', 'My badges');
                          return Text(count == 0 ? label : '$label · $count');
                        },
                      ),
                    },
                    onValueChanged: (v) {
                      if (v == null || v == _received.value) return;
                      if (v) _passportKey.currentState?._refreshIfStale();
                      if (!v &&
                          !_elapsed.isRunning &&
                          !_loading &&
                          _error == null) {
                        unawaited(_load());
                      }
                      _received.value = v;
                    },
                  ),
            ),
          ),
        ),
        ValueListenableBuilder<bool>(
          valueListenable: _opening,
          builder: (_, opening, _) => opening
              ? const LinearProgressIndicator(minHeight: 2)
              : const SizedBox(height: 2),
        ),
        Expanded(
          child: ValueListenableBuilder<bool>(
            valueListenable: _received,
            child: _issued(),
            builder: (_, received, issued) {
              if (received) {
                _passport ??= CommunityPassportView(
                  key: _passportKey,
                  account: account,
                );
              }
              return IndexedStack(
                index: received ? 1 : 0,
                children: [
                  TickerMode(enabled: !received, child: issued!),
                  if (_passport != null)
                    TickerMode(enabled: received, child: _passport!),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _issued() {
    final verify =
        _error is CommunityPassportException &&
        (_error as CommunityPassportException).code == 'identity_required';
    final now = _now;
    final items = _items.where((c) => _matches(c, now)).toList();
    final drafts = _drafts.entries
        .where((d) => _state == 'all' && (_chat == null || _chat == d.key))
        .toList();
    final header = [
      if (!verify) _filters(),
      if (drafts.isNotEmpty) ...[
        SettingsCard(
          children: [for (final d in drafts) _draft(d.key, d.value)],
        ),
        const SizedBox(height: 14),
      ],
    ];
    final footer = <Widget>[
      if (_loading && (items.isEmpty || _cursor != null))
        const Padding(
          padding: EdgeInsets.all(24),
          child: Center(child: CupertinoActivityIndicator()),
        )
      else if (_error != null)
        _CenteredMessage(
          icon: verify
              ? Icons.verified_user_outlined
              : Icons.cloud_off_outlined,
          message: verify
              ? AppStrings.t('badgeCenterVerify')
              : _friendlyError(_error!),
          actionLabel: AppStrings.t(
            verify ? AppStringKeys.resourceBindingStart : 'badgeCatalogRetry',
          ),
          onAction: () => _load(more: _failedMore, verify: verify),
        )
      else if (!_loading && _cursor != null)
        TextButton(
          onPressed: () => _load(more: true),
          child: Text(AppStrings.t('badgeCatalogMore')),
        )
      else if (items.isEmpty)
        _CenteredMessage(
          icon: Icons.workspace_premium_outlined,
          message: AppStrings.t(
            _chat == null && _state == 'all' ? 'badgeNoIssues' : 'badgeNoMatch',
          ),
        ),
    ];
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView.builder(
        key: ValueKey((_chat, _state)),
        primary: false,
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
        itemCount: header.length + items.length + footer.length,
        itemBuilder: (_, index) {
          if (index < header.length) return header[index];
          final row = index - header.length;
          if (row < items.length) return _card(items[row]);
          return footer[row - items.length];
        },
      ),
    );
  }
}

class _BadgeSteps extends StatelessWidget {
  const _BadgeSteps({required this.step, required this.subtitle});
  final int step;
  final String subtitle;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (var i = 0; i < 3; i++)
              Expanded(
                child: Container(
                  height: 4,
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(2),
                    color: context.colors.action.withValues(
                      alpha: i < step ? 1 : 0.16,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          '$step / 3   ·   $subtitle',
          style: AppTextStyle.body(context.colors.textPrimary),
        ),
      ],
    ),
  );
}

class _CommunityPicker extends StatefulWidget {
  const _CommunityPicker({required this.account});
  final BadgeAccount account;
  @override
  State<_CommunityPicker> createState() => _CommunityPickerState();
}

class _CommunityPickerState extends State<_CommunityPicker> {
  final _chats = <BadgeCommunity>[];
  String _filter = '';
  bool? _channel;
  bool _loading = true, _failed = false;
  Timer? _repaint;

  @override
  void dispose() {
    _repaint?.cancel();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    unawaited(_scan());
  }

  Future<void> _scan() async {
    setState(() {
      _loading = true;
      _failed = false;
      _chats.clear();
    });
    try {
      await widget.account.verify();
      await scanBadgeCommunities(
        widget.account.query,
        current: () => mounted && widget.account.valid,
        append: (items) {
          final first = _chats.isEmpty;
          _chats.addAll(items);
          if (first) {
            setState(() {});
          } else {
            _repaint ??= Timer(const Duration(milliseconds: 120), () {
              _repaint = null;
              if (mounted) setState(() {});
            });
          }
        },
      );
    } catch (_) {
      _failed = true;
    } finally {
      _repaint?.cancel();
      _repaint = null;
      if (mounted) {
        setState(() {
          _loading = false;
          _failed = _failed || !widget.account.valid;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final results = _chats.where((c) => c.matches(_filter, _channel)).toList()
      ..sort((a, b) => a.title.compareTo(b.title));
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t('badgeChoose')),
            Expanded(
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: ListView(
                    padding: const EdgeInsets.all(16),
                    children: [
                      _BadgeSteps(step: 1, subtitle: widget.account.name),
                      TextField(
                        onChanged: (v) => setState(() => _filter = v),
                        decoration: InputDecoration(
                          border: const OutlineInputBorder(),
                          prefixIcon: const Icon(Icons.search_rounded),
                          hintText: AppStrings.t('badgeSearch'),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        children: [
                          for (final v in <bool?>[null, true, false])
                            ChoiceChip(
                              label: Text(
                                AppStrings.t(
                                  v == null
                                      ? 'badgeAll'
                                      : v
                                      ? 'chatFoldersIncludeChannels'
                                      : 'chatFoldersIncludeGroups',
                                ),
                              ),
                              selected: _channel == v,
                              onSelected: (_) => setState(() => _channel = v),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      if (_loading) const LinearProgressIndicator(minHeight: 2),
                      if (_failed)
                        _CenteredMessage(
                          icon: Icons.sync_problem,
                          message: AppStrings.t('badgePartial'),
                          actionLabel: AppStrings.t('badgeCatalogRetry'),
                          onAction: _scan,
                        )
                      else if (!_loading && results.isEmpty)
                        _CenteredMessage(
                          icon: Icons.forum_outlined,
                          message: AppStrings.t(
                            _chats.isEmpty ? 'badgeNoOwned' : 'badgeNoMatch',
                          ),
                          actionLabel: AppStrings.t('badgeCatalogRetry'),
                          onAction: _scan,
                        ),
                      if (!_loading && _chats.isEmpty)
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: Text(AppStrings.t('badgeSwitch')),
                        ),
                      if (results.isNotEmpty)
                        SettingsCard(
                          children: [
                            for (final c in results)
                              NavigationRow(
                                leading: Icon(
                                  c.channel
                                      ? Icons.campaign_outlined
                                      : Icons.groups_rounded,
                                  color: context.colors.action,
                                ),
                                title: Text(
                                  c.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                subtitle: Text(
                                  c.username.isEmpty
                                      ? AppStrings.t('badgePrivate')
                                      : '@${c.username}',
                                ),
                                onTap: () => Navigator.pop(context, c.id),
                              ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
