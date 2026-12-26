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
  const BadgeCenterView({super.key, this.accountFactory = BadgeAccount.new});
  final BadgeAccount Function(AccountSummary) accountFactory;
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
    setState(() {
      _account?.close();
      _account = widget.accountFactory(summary);
    });
  }

  @override
  Widget build(BuildContext context) {
    final accounts = context
        .watch<AccountStore>()
        .summaries
        .where((a) => a.userId > 0)
        .toList();
    final first = accounts.where((a) => a.slot == _initial).firstOrNull;
    if (_account == null && first != null) {
      _account = widget.accountFactory(first);
    }
    final selected = _account;
    if (selected != null &&
        !accounts.any(
          (a) => a.slot == selected.slot && a.userId == selected.userId,
        )) {
      selected.close();
    }
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(title: AppStrings.t('badgeCenter')),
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
                                  selected?.name ?? AppStrings.t('badgeSwitch'),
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
  const _BadgeHome({super.key, required this.account});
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

  DateTime get _now => _serverTime?.add(_elapsed.elapsed) ?? DateTime.now();
  @override
  void dispose() {
    _refreshExpiry?.cancel();
    super.dispose();
  }

  bool _loading = false, _received = false, _opening = false;
  Object? _error;
  int _serial = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load({bool more = false, bool verify = false}) async {
    final serial = ++_serial;
    bool current() => mounted && serial == _serial && account.valid;
    setState(() {
      if (!more) {
        _refreshExpiry?.cancel();
        _cursor = null;
        _items.clear();
        _drafts = {};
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
        chat: _chat,
        state: _state,
        cursor: _cursor,
      );
      if (!current()) return;
      setState(() {
        if (!more) {
          _chats = page.chats;
          _drafts = page.drafts;
        }
        _serverTime = page.serverTime;
        _elapsed
          ..reset()
          ..start();
        _items.addAll(page.campaigns);
        _refreshExpiry?.cancel();
        final now = _now;
        final future =
            _items
                .map((c) => c.expiresAt)
                .whereType<DateTime>()
                .where((d) => d.isAfter(now))
                .toList()
              ..sort();
        if (future.isNotEmpty) {
          _refreshExpiry = Timer(
            future.first.difference(now) + const Duration(seconds: 1),
            () {
              if (mounted && account.valid) unawaited(_load());
            },
          );
        }
        _cursor = page.cursor;
      });
    } catch (e) {
      if (current()) setState(() => _error = e);
    } finally {
      if (mounted && serial == _serial) setState(() => _loading = false);
    }
  }

  Future<void> _open({int? id, CommunityBadgeCampaign? campaign}) async {
    if (_opening) return;
    setState(() => _opening = true);
    try {
      final chatId =
          id ??
          campaign?.chatId ??
          await NavoRouter.pushPage<int>(
            context,
            _CommunityPicker(account: account),
          );
      if (chatId == null || !mounted) return;
      await account.requireOwner(chatId);
      if (!mounted || !account.valid) return;
      var next = false;
      if (campaign != null) {
        await showCommunityBadgeDistribution(
          context,
          account: account,
          ownerId: account.userId,
          campaign: campaign,
          onNextEdition: () => next = true,
          onMetrics: () => unawaited(_showMetrics(context, account, campaign)),
        );
      }
      if (!mounted || !account.valid) return;
      if (campaign == null || next) {
        final community = await BadgeCommunity.read(account.query, chatId);
        if (community == null) {
          throw const CommunityPassportException('owner_required');
        }
        if (!mounted || !account.valid) return;
        await NavoRouter.pushPage<void>(
          context,
          CommunityBadgeStudioView(
            account: account,
            chatId: chatId,
            title: community.title,
            username: community.username,
            isChannel: community.channel,
            nextEdition: campaign,
          ),
        );
      }
      if (mounted && account.valid) await _load();
    } catch (e) {
      if (mounted) showToast(context, _friendlyError(e));
    } finally {
      if (mounted) setState(() => _opening = false);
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
          onSelected: (v) {
            _chat = v == 0 ? null : v;
            unawaited(_load());
          },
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
          onSelected: (v) {
            _state = v;
            unawaited(_load());
          },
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
    title: _DraftTitle(
      key: ValueKey(id),
      account: account,
      chat: id,
      fallback: _chats[id] ?? AppStrings.t('badgeDraft'),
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
    final verify =
        _error is CommunityPassportException &&
        (_error as CommunityPassportException).code == 'identity_required';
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
            child: CupertinoSlidingSegmentedControl<bool>(
              groupValue: _received,
              children: {
                false: Text(AppStrings.t('badgeIssued')),
                true: Text(AppStrings.t('badgeReceived')),
              },
              onValueChanged: (v) {
                if (v != null) setState(() => _received = v);
              },
            ),
          ),
        ),
        if (_opening) const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: _received
              ? CommunityPassportView(account: account)
              : RefreshIndicator(
                  onRefresh: _load,
                  child: ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 32),
                    children: [
                      if (!verify) _filters(),
                      if (_drafts.isNotEmpty && _state == 'all') ...[
                        SettingsCard(
                          children: [
                            for (final d in _drafts.entries)
                              _draft(d.key, d.value),
                          ],
                        ),
                        const SizedBox(height: 14),
                      ],
                      ..._items.map(_card),
                      if (_loading)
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
                            verify
                                ? AppStringKeys.resourceBindingStart
                                : 'badgeCatalogRetry',
                          ),
                          onAction: () =>
                              _load(more: _cursor != null, verify: verify),
                        )
                      else if (_cursor != null)
                        TextButton(
                          onPressed: () => _load(more: true),
                          child: Text(AppStrings.t('badgeCatalogMore')),
                        )
                      else if (_items.isEmpty)
                        _CenteredMessage(
                          icon: Icons.workspace_premium_outlined,
                          message: AppStrings.t(
                            _chat == null && _state == 'all'
                                ? 'badgeNoIssues'
                                : 'badgeNoMatch',
                          ),
                        ),
                    ],
                  ),
                ),
        ),
      ],
    );
  }
}

class _DraftTitle extends StatefulWidget {
  const _DraftTitle({
    super.key,
    required this.account,
    required this.chat,
    required this.fallback,
  });
  final BadgeAccount account;
  final int chat;
  final String fallback;
  @override
  State<_DraftTitle> createState() => _DraftTitleState();
}

class _DraftTitleState extends State<_DraftTitle> {
  late final _title = widget.account
      .query({'@type': 'getChat', 'chat_id': widget.chat})
      .then((r) => r.str('title'));
  @override
  Widget build(BuildContext context) => FutureBuilder<String?>(
    future: _title,
    builder: (_, s) => Text(
      s.data ?? widget.fallback,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );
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
        append: (items) => setState(() => _chats.addAll(items)),
      );
    } catch (_) {
      _failed = true;
    } finally {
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
