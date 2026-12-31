part of 'community_passport_views.dart';

// Keep the slot exact across Postgres, native clients and JavaScript.
int _newBadgeDraftId() {
  final random = Random.secure();
  return 1000000000 +
      random.nextInt(1 << 24) * (1 << 24) +
      random.nextInt(1 << 24);
}

Future<void> _showMetrics(
  BuildContext context,
  BadgeAccount account,
  CommunityBadgeCampaign campaign,
) async {
  final slot = account.slot;
  final client = account.client;
  try {
    await account.verify();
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
                  'view',
                  'open_navo',
                  'download',
                  'share',
                  'claims_30d',
                  if ((int.tryParse('${metrics['open_community']}') ?? 0) > 0)
                    'open_community',
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            AppStrings.t(
                              key == 'open_community'
                                  ? 'badgeGuideHistory'
                                  : 'communityBadgeMetric_$key',
                            ),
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
  @override
  void dispose() {
    _account?.close();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Ignore unread counts, avatar changes and all inactive accounts.
    final identity = context.select<AccountStore, (int, int?, int?, bool)>((
      store,
    ) {
      final slot = store.activeSlot;
      final client = TdClient.shared.clientId(slot);
      return (
        slot,
        store.activeSummary?.userId,
        client,
        TdClient.shared.isClientReady(client ?? 0),
      );
    });
    final previous = _account;
    if (previous != null &&
        (!previous.valid ||
            previous.slot != identity.$1 ||
            previous.userId != identity.$2 ||
            identity.$3 != null && identity.$3 != previous.client)) {
      previous.close();
      _account = null;
    }
    if (_account == null) {
      final active = context.read<AccountStore>().activeSummary;
      if (active != null && active.slot == identity.$1 && active.userId > 0) {
        _account = widget.accountFactory(active);
      }
    }
    final selected = _account;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: ColoredBox(
          color: context.colors.background.withValues(alpha: .84),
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
                    child: selected == null || !selected.valid
                        ? _CenteredMessage(
                            icon: Icons.person_outline,
                            message: AppStrings.t(
                              AppStringKeys.communityPassportAccountChanged,
                            ),
                            actionLabel: AppStrings.t('badgeCatalogRetry'),
                            onAction: () => setState(() {}),
                          )
                        : _BadgeHome(
                            key: ObjectKey(selected),
                            showReceived: widget.showReceived,
                            account: selected,
                          ),
                  ),
                ),
              ),
            ],
          ),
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

class _BadgeHomeState extends State<_BadgeHome> with WidgetsBindingObserver {
  bool _managingPortal = false;

  Future<void> _portalManage() async {
    if (_managingPortal || !account.valid) return;
    _managingPortal = true;
    final current = account;
    final cabinet = _received.value;
    try {
      final response = await current.portal('mine');
      if (!mounted || !current.valid || cabinet != _received.value) return;
      final rows = (response[cabinet ? 'items' : 'issued'] as List)
          .whereType<Map>()
          .where((row) {
            final campaign = cabinet ? row['campaign'] : row;
            return campaign is Map &&
                campaign['distribution'] == 'public' &&
                campaign['ton_testnet'] != true &&
                (cabinet ? row['owned'] == true : row['blocked'] != true);
          })
          .toList();
      var busy = false;
      await showGlassSheet<void>(
        context: context,
        isScrollControlled: true,
        showDragHandle: true,
        useSafeArea: true,
        builder: (sheet) => StatefulBuilder(
          builder: (ctx, refresh) => SafeArea(
            child: ListView(
              shrinkWrap: true,
              children: [
                ListTile(
                  title: Text(
                    cabinet
                        ? badgeTonText('我的公开展柜', 'My showcase')
                        : badgeTonText('管理广场展示', 'Manage listings'),
                  ),
                  subtitle: Text(
                    cabinet
                        ? badgeTonText(
                            '仅可展示已上架的作品。',
                            'Only listed badges can be displayed.',
                          )
                        : badgeTonText(
                            '下架后，拿到链接的人仍可领取。定向领取和测试网徽章不上架。',
                            'Anyone with the link can still claim after unlisting. Targeted and testnet badges stay off Discover.',
                          ),
                  ),
                ),
                if (rows.isEmpty)
                  ListTile(
                    title: Text(badgeTonText('暂无可展示的徽章', 'No eligible badges')),
                  ),
                for (final row in rows)
                  SwitchListTile.adaptive(
                    title: Text(
                      (cabinet ? row['campaign'] : row)['badge_title']
                          .toString(),
                    ),
                    subtitle: cabinet
                        ? null
                        : Text(
                            [
                              if (row['public_token'] case final String token
                                  when token.length >= 6)
                                'ID ${token.substring(0, 6).toUpperCase()}',
                              AppStrings.t(
                                row['listed'] == true
                                    ? 'badgeDiscoverListed'
                                    : 'badgeDiscoverUnlisted',
                              ),
                            ].join(' · '),
                          ),
                    value: row[cabinet ? 'shown' : 'listed'] == true,
                    onChanged: busy
                        ? null
                        : (value) async {
                            refresh(() => busy = true);
                            try {
                              await current.portal(
                                cabinet ? 'display' : 'list',
                                cabinet
                                    ? {
                                        'claim': row['public_token'],
                                        'shown': value,
                                        'pinned': row['pinned'] == true,
                                        'position': row['position'] ?? 0,
                                      }
                                    : {
                                        'token': row['public_token'],
                                        'listed': value,
                                      },
                              );
                              if (current.valid) {
                                row[cabinet ? 'shown' : 'listed'] = value;
                              }
                            } catch (_) {
                              if (ctx.mounted && current.valid) {
                                showToast(
                                  ctx,
                                  cabinet
                                      ? badgeTonText(
                                          '未能更新，请确认作品已上架。',
                                          'Update failed. Check listing status.',
                                        )
                                      : badgeTonText(
                                          '广场展示未能更新，请重试。',
                                          'Could not update listing. Try again.',
                                        ),
                                );
                              }
                            } finally {
                              if (ctx.mounted) refresh(() => busy = false);
                            }
                          },
                  ),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted && current.valid && cabinet == _received.value) {
        showToast(context, _friendlyError(e));
      }
    } finally {
      _managingPortal = false;
    }
  }

  BadgeAccount get account => widget.account;
  final _issuedScroll = ScrollController();
  final _items = <CommunityBadgeCampaign>[];
  Future<void> _showDrafts() async {
    if (_opening.value || !account.valid) return;
    _received.value = false;
    _issuedDirty = false;
    _chat = null;
    _state = 'all';
    if (_issuedScroll.hasClients) _issuedScroll.jumpTo(0);
    await _load();
    if (!mounted || !account.valid || _received.value) return;
    if (_issuedScroll.hasClients) _issuedScroll.jumpTo(0);
    if (_drafts.isEmpty && _error == null)
      showToast(
        context,
        tgText('还没有草稿，制作时会自动保存', 'No drafts yet. Work saves automatically.'),
      );
  }

  Map<int, DateTime> _drafts = {};
  Map<int, ({String title, int count, String thumb, DateTime? expiry})>
  _draftInfo = {};
  String _state = 'all';
  int? _chat;
  String? _cursor;
  DateTime? _serverTime;
  final _elapsed = Stopwatch();
  Timer? _refreshExpiry;
  Timer? _syncTimer;
  bool _issuedDirty = false;
  bool _receivedDirty = false;
  bool _paged = false;
  bool _away = false;
  late final _received = ValueNotifier(widget.showReceived);
  final _opening = ValueNotifier(false);
  final _passportKey = GlobalKey<_CommunityPassportViewState>();
  Widget? _passport;
  bool _loading = false;
  bool _failedMore = false;
  bool _complete = false;
  Object? _error;
  int _serial = 0;
  Future<void>? _pending;
  (int?, String)? _requestFilter;

  bool _guideSeen = false;
  bool _inlineGuide = false;
  bool _guideSheet = false;
  late final String _seenKey = 'navo.badgeGuide.v1.${account.userId}';
  late final Future<bool> _previouslySeen = _readSeen();

  Future<bool> _readSeen() async {
    final key = _seenKey;
    try {
      return (await SharedPreferences.getInstance()).getBool(key) ?? false;
    } catch (_) {
      // If local preferences are unavailable, keep the manual preview.
      return true;
    }
  }

  void _rememberGuide() {
    if (!mounted || !account.valid || _guideSeen) return;
    _guideSeen = true;
    final key = _seenKey;
    unawaited(_saveSeen(key));
  }

  static Future<void> _saveSeen(String key) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(key) != true) await prefs.setBool(key, true);
    } catch (_) {
      // The in-memory flag still prevents repeats during this visit.
    }
  }

  void _foldGuide() {
    if (!mounted || !account.valid) return;
    _rememberGuide();
    setState(() => _inlineGuide = false);
  }

  Future<void> _watchGuide() async {
    if (_guideSheet || _opening.value || !account.valid) return;
    _guideSheet = true;
    try {
      final create = await showGlassSheet<bool>(
        context: context,
        scrollMode: OverlayScrollMode.content,
        showDragHandle: true,
        builder: (sheet) => SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(sheet).height * .82,
              maxWidth: 510,
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _BadgeGuide(
                    onSeen: _rememberGuide,
                    onClose: () => Navigator.of(sheet).pop(false),
                  ),
                  const SizedBox(height: 12),
                  NavoGlassButton(
                    prominent: true,
                    label: AppStrings.t('badgeCreate'),
                    onPressed: () => Navigator.of(sheet).pop(true),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      if (!mounted || !account.valid) return;
      _foldGuide();
      if (create == true) await _open();
    } finally {
      _guideSheet = false;
    }
  }

  DateTime get _now => _serverTime?.add(_elapsed.elapsed) ?? DateTime.now();
  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    CommunityBadgeCatalog.changes.removeListener(_changedElsewhere);
    _syncTimer?.cancel();
    _refreshExpiry?.cancel();
    _issuedScroll.dispose();
    _received.dispose();
    _opening.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    CommunityBadgeCatalog.changes.addListener(_changedElsewhere);
    _syncTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!_visible || _opening.value) return;
      if (_received.value) {
        _passportKey.currentState?._refreshIfStale();
      } else if (!_paged &&
          !_loading &&
          _error == null &&
          _elapsed.isRunning &&
          _elapsed.elapsed >= const Duration(seconds: 25)) {
        unawaited(_load(quiet: true));
      }
    });
    if (!widget.showReceived) unawaited(_load());
  }

  bool get _visible =>
      mounted &&
      account.valid &&
      !_away &&
      TickerMode.valuesOf(context).enabled &&
      ModalRoute.isCurrentOf(context) != false;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      _away = true;
    } else if (state == AppLifecycleState.resumed && _away) {
      _away = false;
      _changedElsewhere();
    }
  }

  void _changedElsewhere() {
    _issuedDirty = _receivedDirty = true;
    _refreshVisible();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Returning from a claim page can reveal the center without an app resume.
    final visible = _visible;
    if (visible && (_issuedDirty || _receivedDirty)) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _refreshVisible());
    }
  }

  void _refreshVisible() {
    if (!_visible) return;
    if (_received.value) {
      if (!_receivedDirty) return;
      _receivedDirty = false;
      _passportKey.currentState?._refreshAfterReturn();
    } else if (_issuedDirty) {
      _issuedDirty = false;
      unawaited(_refreshIssued());
    }
  }

  Future<void> _refreshIssued() async {
    // An outstanding read may have started before the other client wrote.
    await _pending;
    if (!mounted || !account.valid) return;
    if (!_visible || _received.value) {
      _issuedDirty = true;
      return;
    }
    await _load(quiet: true);
  }

  Future<void> _openSquare() async {
    await openLink(context, 'https://badge.navo.im/');
    if (mounted && account.valid) _changedElsewhere();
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
    bool quiet = false,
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
          quiet: quiet,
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
    required bool quiet,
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
      _loading = !quiet;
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
        _drafts = page.drafts;
        _draftInfo = page.draftInfo;
        if (page.hasDraftIndex) {
          unawaited(prunePhotoCache(account.userId, page.drafts.keys.toSet()));
        }
      }
      _paged = more;
      _serverTime = page.serverTime;
      _elapsed
        ..reset()
        ..start();
      _items.addAll(page.campaigns);
      _cursor = page.cursor;
      _complete = filter.$1 == null && filter.$2 == 'all' && _cursor == null;
      if (_items.isNotEmpty || _drafts.isNotEmpty) {
        _inlineGuide = false;
        _rememberGuide();
      } else if (_complete && !_guideSeen && !_guideSheet) {
        final seen = await _previouslySeen;
        if (!current()) return;
        _guideSeen = _guideSeen || seen;
        _inlineGuide = !_guideSeen && !_guideSheet;
      }
      _scheduleExpiry();
    } catch (e) {
      if (!current()) return;
      if (quiet && _elapsed.isRunning && e is! CommunityPassportException) {
        return;
      }
      _error = e;
      _failedMore = more;
      if (e is CommunityPassportException &&
          (e.code == 'identity_required' || e.code == 'account_changed')) {
        _items.clear();
        _drafts = {};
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

  bool _hasCollection(CommunityBadgeCampaign c) =>
      badgeTestnetOrigin != null && c.tonCollection.isNotEmpty;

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

  Future<void> _open({
    int? id,
    CommunityBadgeCampaign? campaign,
    bool managePricing = false,
  }) async {
    if (_opening.value) return;
    if (managePricing && (campaign == null || !_hasCollection(campaign))) {
      return;
    }
    _opening.value = true;
    try {
      final chatId = id ?? 0;
      if (!mounted || !account.valid) return;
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
          await account.verify();
          if (!mounted || !account.valid) return;
        }
        final issued = campaign;
        var motion = false;
        var edit = false;
        var enableNft = false;
        var pricing = managePricing;
        if (!managePricing) {
          await showCommunityBadgeDistribution(
            context,
            account: account,
            ownerId: account.userId,
            campaign: campaign,
            onNextEdition: () => next = true,
            onMotion: issued.artworkUrl.isEmpty ? null : () => motion = true,
            onEdit: () => edit = true,
            onMetrics: () => unawaited(_showMetrics(context, account, issued)),
            onPricing: _hasCollection(issued) ? () => pricing = true : null,
            onEnableNft: badgeTestnetOrigin != null && !issued.tonTestnet
                ? () => enableNft = true
                : null,
          );
        }
        if (motion && mounted && account.valid) {
          bool photo = false;
          final result = await _editEffects(
            context,
            issued.artworkUrl,
            historical: true,
            adjustPhoto: () => photo = true,
            initial: [
              issued.motionDisplay ??
                  badgeEffect(issued.artworkUrl) ??
                  'original',
            ],
          );
          if (!account.valid || !mounted) return;
          if (photo) {
            if (!await _manageBadgePhoto(context, account, issued)) return;
          } else {
            if (result == null) return;
            await CommunityPassportApi.editMotion(
              account.userId,
              issued,
              result.restore ? null : result.keys.first,
            );
          }
          if (mounted && account.valid) {
            CommunityBadgeCatalog.changed(chatId);
            CommunityBadgeWearResolver.shared.invalidateCurrentAccount(
              account.slot,
            );
            await _load();
          }
          return;
        }
        if (pricing && mounted && account.valid) {
          await showBadgePricing(context, account, issued);
          if (mounted && account.valid) {
            CommunityBadgeCatalog.changed(chatId);
            await _load();
          }
          return;
        }
        if (edit && mounted && account.valid) {
          final changed = await NavoRouter.pushPage<bool>(
            context,
            _PromotionEditor(account: account, campaign: issued),
          );
          if (changed == true && mounted && account.valid) {
            await _pending;
            if (!mounted || !account.valid) return;
            await _load();
            final passport = _passportKey.currentState;
            if (passport != null) unawaited(passport._load());
          }
          return;
        }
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
        var reload = false;
        _foldGuide();
        var draftChanged = false;

        await NavoRouter.pushPage<void>(
          context,
          CommunityBadgeStudioView(
            account: account,
            draftId: campaign == null && id != null ? id : _newBadgeDraftId(),
            nextEdition: campaign,
            onDraftChanged: (time) {
              draftChanged = true;
            },
            onReloadRequired: () => reload = true,
          ),
        );
        if (!mounted || !account.valid || !(reload || draftChanged)) return;
        // Do not let an older in-flight page overwrite a confirmed write.
        await _pending;
        if (!mounted || !account.valid) return;
        await _load();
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
  Widget _filters() => Align(
    alignment: AlignmentDirectional.centerStart,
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
      child: _filter(
        AppStrings.t(_states[_state] ?? 'badgeAll'),
        Icons.tune_rounded,
      ),
    ),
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
    final colors = context.colors;
    final status = communityBadgeStatusKey(c, now: _now);
    final active = status == 'badgeCatalogAvailable';
    final resume =
        c.awaitingTestnetIssue ||
        (c.pendingNftActivation && badgeTestnetOrigin != null);
    final collection = _hasCollection(c);
    final tint = resume
        ? colors.action
        : active
        ? colors.success
        : colors.textSecondary;
    final state = c.awaitingTestnetIssue
        ? badgeTonText('继续发行', 'Resume issuance')
        : resume
        ? badgeTonText('继续开启 NFT', 'Resume NFT setup')
        : AppStrings.t(active ? 'badgeActive' : status);
    final details = [
      if (c.publicToken.length >= 6)
        'ID ${c.publicToken.substring(0, 6).toUpperCase()}',
      if (c.isBound) c.chatTitle,
      if (c.styles.length > 1)
        tgText(
          '${c.styles.length} 款 · ${c.chooseStyle ? "自由选择" : "随机领取"}',
          '${c.styles.length} designs · ${c.chooseStyle ? "Choice" : "Random"}',
        ),
      AppStrings.t('badgeSeriesEdition', {'value1': c.edition}),
      if (c.isTargeted) AppStrings.t('badgeDistribution_targeted'),
      if (collection)
        badgeTonText('NFT 合集', 'NFT collection')
      else if (c.directNft)
        badgeTonText('直接发行 NFT', 'Direct NFT'),
      if (c.tonTestnet) badgeTonText('TON 测试网', 'TON testnet'),
      if (c.expiresAt != null)
        MaterialLocalizations.of(
          context,
        ).formatShortDate(c.expiresAt!.toLocal()),
    ];
    final count = AppStrings.t('badgeGuideCount', {
      'value1': c.claimedCount,
      'value2': c.supply,
    });
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SettingsCard.rows(
        children: [
          NavigationRow(
            leading: ProfileBadgeImage(
              url: c.artworkThumbUrl.isEmpty ? c.artworkUrl : c.artworkThumbUrl,
              size: 58,
            ),
            title: Text(
              c.badgeTitle,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.bodyLarge(
                colors.textPrimary,
                weight: FontWeight.w600,
              ),
            ),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  details.join(' · '),
                  style: AppTextStyle.footnote(colors.textSecondary),
                ),
                const SizedBox(height: 7),
                Wrap(
                  spacing: 10,
                  runSpacing: 3,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      state,
                      style: AppTextStyle.footnote(
                        tint,
                        weight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      count,
                      style: AppTextStyle.footnote(colors.textSecondary),
                    ),
                  ],
                ),
                const SizedBox(height: 7),
                LinearProgressIndicator(
                  minHeight: 4,
                  borderRadius: BorderRadius.circular(4),
                  value: c.supply == 0
                      ? 0
                      : (c.claimedCount / c.supply).clamp(0, 1),
                  color: colors.action,
                  backgroundColor: colors.action.withValues(alpha: .10),
                ),
              ],
            ),
            onTap: () => _open(campaign: c),
          ),
          if (collection) ...[
            const InsetDivider(leadingInset: 16),
            NavigationRow(
              key: ValueKey('badge-issued-pricing-${c.id}'),
              minHeight: 46,
              leading: Icon(
                Icons.sell_outlined,
                color: colors.action,
                size: 20,
              ),
              title: Wrap(
                alignment: WrapAlignment.spaceBetween,
                spacing: 8,
                runSpacing: 2,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    badgeTonText('定价管理', 'Manage pricing'),
                    style: AppTextStyle.body(
                      colors.action,
                      weight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    _pricingSummary(c),
                    style: AppTextStyle.footnote(colors.textSecondary),
                  ),
                ],
              ),
              onTap: () => _open(campaign: c, managePricing: true),
            ),
          ],
        ],
      ),
    );
  }

  String _pricingSummary(CommunityBadgeCampaign c) {
    if (c.tonLegacy) return badgeTonText('旧版合集', 'Legacy collection');
    final kind = c.directNft
        ? badgeTonText('领取价', 'Mint')
        : badgeTonText('升级价', 'Upgrade');
    if (c.stylePrices.length > 1) {
      return badgeTonText('按款式定价', 'Per design');
    }
    final price = c.priceAt(0);
    return price == null ? kind : '$kind ${badgeTonAmount(price)} TON';
  }

  Widget _draft(int id, DateTime updated) {
    final info = _draftInfo[id];
    final title = info?.title ?? '';
    final thumb = info?.thumb ?? '';
    final local = MaterialLocalizations.of(context);
    return NavigationRow(
      leading: thumb.isEmpty
          ? Icon(Icons.edit_note, color: context.colors.action)
          : ProfileBadgeImage(url: thumb, size: 44),
      title: Text(
        title.isEmpty
            ? [
                AppStrings.t('badgeDraft'),
                if (id > 0 && id < 1000000000) '#$id',
              ].join(' · ')
            : title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (info != null && info.count > 0)
            tgText('${info.count} 款', '${info.count} designs'),
          local.formatShortDate(updated),
          local.formatTimeOfDay(TimeOfDay.fromDateTime(updated)),
          if (info?.expiry?.isBefore(_now.add(const Duration(days: 1))) == true)
            tgText('即将过期', 'Expiring soon'),
        ].join(' · '),
      ),
      onTap: () => _open(id: id),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final compact = _compactCenter(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SettingsCard(
            padding: EdgeInsets.zero,
            children: [
              ValueListenableBuilder<bool>(
                valueListenable: _received,
                builder: (_, received, _) {
                  if (!received && _inlineGuide && _error == null) {
                    return NavoGlassButton(
                      key: const ValueKey('badge-center-create'),
                      label: AppStrings.t('badgeCreate'),
                      prominent: true,
                      icon: const Icon(Icons.add_rounded, size: 24),
                      height: compact ? 48 : 54,
                      onPressed: _open,
                    );
                  }
                  return Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          key: const ValueKey('badge-center-create'),
                          onPressed: _open,
                          style: TextButton.styleFrom(
                            alignment: AlignmentDirectional.centerStart,
                            minimumSize: Size(0, compact ? 48 : 64),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 7,
                            ),
                          ),
                          child: Row(
                            children: [
                              if (!compact) ...[
                                CircleAvatar(
                                  radius: 19,
                                  backgroundColor: c.action.withValues(
                                    alpha: .12,
                                  ),
                                  child: Icon(
                                    Icons.add_rounded,
                                    color: c.action,
                                    size: 25,
                                  ),
                                ),
                                const SizedBox(width: 10),
                              ] else
                                Icon(
                                  Icons.add_rounded,
                                  color: c.action,
                                  size: 21,
                                ),
                              Expanded(
                                child: Text(
                                  AppStrings.t('badgeCreate'),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyle.bodyLarge(
                                    c.action,
                                    weight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      if (compact ||
                          MediaQuery.sizeOf(context).width < 420 ||
                          MediaQuery.textScalerOf(context).scale(16) > 18)
                        IconButton(
                          key: const ValueKey('badge-guide-watch'),
                          tooltip: AppStrings.t('badgeGuideWatch'),
                          icon: Icon(
                            Icons.play_circle_outline_rounded,
                            color: c.action,
                          ),
                          onPressed: _watchGuide,
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: TextButton.icon(
                            key: const ValueKey('badge-guide-watch'),
                            icon: Icon(
                              Icons.play_circle_outline_rounded,
                              size: 17,
                              color: c.action,
                            ),
                            label: Text(
                              AppStrings.t('badgeGuideWatch'),
                              style: AppTextStyle.footnote(c.action),
                            ),
                            onPressed: _watchGuide,
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              TextButton.icon(
                onPressed: _openSquare,
                icon: const Icon(Icons.explore_outlined, size: 19),
                label: Text(badgeTonText('徽章广场', 'Discover')),
              ),
              if (badgeMarketEnabled)
                TextButton.icon(
                  icon: const Icon(Icons.storefront_outlined, size: 19),
                  onPressed: () async {
                    await NavoRouter.pushPage<void>(
                      context,
                      _BadgeMarket(account: account),
                    );
                    if (mounted && account.valid) _refreshVisible();
                  },
                  label: Text(badgeTonText('NFT 市场', 'NFT market')),
                ),
              TextButton.icon(
                key: const ValueKey('badge-drafts'),
                onPressed: _showDrafts,
                icon: const Icon(Icons.edit_note_rounded, size: 19),
                label: Text(badgeTonText('草稿', 'Drafts')),
              ),
              ValueListenableBuilder<bool>(
                valueListenable: _received,
                builder: (_, mine, _) => TextButton.icon(
                  onPressed: _portalManage,
                  icon: Icon(
                    mine ? Icons.shelves : Icons.inventory_2_outlined,
                    size: 18,
                  ),
                  label: Text(
                    mine
                        ? badgeTonText('管理展柜', 'Showcase')
                        : badgeTonText('管理上架', 'Listings'),
                  ),
                ),
              ),
              if (badgeMarketEnabled && _personalMarket)
                TextButton.icon(
                  icon: const Icon(Icons.sell_outlined, size: 19),
                  onPressed: () async {
                    await openBadgeSale(context, account: account);
                    if (mounted && account.valid) _refreshVisible();
                  },
                  label: Text(badgeTonText('出售 NFT', 'Sell NFT')),
                ),
              IconButton(
                tooltip: badgeTonText('在浏览器打开广场', 'Open in browser'),
                icon: const Icon(Icons.open_in_browser_outlined, size: 21),
                onPressed: () async {
                  final opened = await browser
                      .launchUrl(
                        Uri.https('badge.navo.im', '/'),
                        mode: browser.LaunchMode.externalApplication,
                      )
                      .catchError((Object _) => false);
                  if (!opened && context.mounted) {
                    showToast(
                      context,
                      badgeTonText('无法打开网页', 'Could not open website'),
                    );
                  }
                },
              ),
            ],
          ),
        ),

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
                      false: Text(AppStrings.t('badgeIssued')),
                    },
                    onValueChanged: (v) {
                      if (v == null || v == _received.value) return;
                      _received.value = v;
                      if (v && !_receivedDirty) {
                        _passportKey.currentState?._refreshIfStale();
                      } else if (!v &&
                          !_issuedDirty &&
                          !_loading &&
                          _error == null &&
                          (!_elapsed.isRunning ||
                              (!_paged &&
                                  _elapsed.elapsed >=
                                      const Duration(seconds: 15)))) {
                        unawaited(_load(quiet: _elapsed.isRunning));
                      }
                      _refreshVisible();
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
    final drafts =
        _drafts.entries
            .where((d) => _state == 'all' && (_chat == null || _chat == d.key))
            .toList()
          ..sort((a, b) => b.value.compareTo(a.value));
    final guide =
        _inlineGuide &&
        _state == 'all' &&
        _error == null &&
        items.isEmpty &&
        drafts.isEmpty;
    final header = [
      if (items.isEmpty &&
          !_loading &&
          _state == 'all' &&
          account.name.trim().isNotEmpty)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 8),
          child: Text(
            tgText(
              '当前账号 · ${account.name}',
              'Current account · ${account.name}',
            ),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.footnote(context.colors.textSecondary),
          ),
        ),
      if (!verify && (_state != 'all' || items.isNotEmpty || _cursor != null))
        _filters(),
      if (guide)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: _BadgeGuide(
            key: const ValueKey('badge-first-guide'),
            onSeen: _rememberGuide,
            onClose: _foldGuide,
          ),
        ),

      if (drafts.isNotEmpty) ...[
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 10),
          child: Text(
            AppStrings.t('badgeGuideInProgress'),
            style: AppTextStyle.footnote(
              context.colors.textSecondary,
              weight: FontWeight.w600,
            ),
          ),
        ),
        SettingsCard.rows(
          children: [for (final d in drafts) _draft(d.key, d.value)],
        ),
        const SizedBox(height: 14),
      ],
    ];
    final footer = <Widget>[
      if (_loading && !guide && (items.isEmpty || _cursor != null))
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
      else if (items.isEmpty && drafts.isEmpty && !guide)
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
        controller: _issuedScroll,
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
