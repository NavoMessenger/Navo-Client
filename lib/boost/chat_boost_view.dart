//
//  chat_boost_view.dart
//
//  Full Telegram-style chat boost screen: level + progress, the caller's
//  premium boost slots, the chat boost link, level perks and (for admins) the
//  per-boost breakdown. Mirrors the official client's Boost Channel screen.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:navo/app/navo_router.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';

import '../chat/chat_picker_view.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/modern_ui.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import '../components/photo_avatar.dart';
import '../components/section_label.dart';
import '../components/share_text.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../giveaway/giveaway_admin_view.dart';
import '../giveaway/giveaway_orders.dart';
import '../giveaway/giveaway_service.dart'
    show GiveawaySession, canManageGiveaway;
import '../miniapp/telegram_invoice_checkout.dart'
    show telegramDirectInvoiceSupported;
import '../miniapp/telegram_purchase_links.dart';
import '../premium/premium_features_view.dart';
import '../premium/premium_gift_detail_view.dart';
import '../premium/premium_status.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';
import '../theme/navo_motion.dart';
import 'boost_models.dart';
import 'boost_actions.dart';
import 'boost_action_sheet.dart';
import 'boost_registry.dart';
import 'my_boosts_view.dart';

part 'boost_dashboard.dart';

enum _BoostPanel { overview, slots, features }

class ChatBoostView extends StatefulWidget {
  const ChatBoostView({
    super.key,
    required this.chatId,
    this.title,
    this.boostUrl,
    this.embedded = false,
    this.unlockCount = 0,
    this.openSlots = false,
    this.openFeatures = false,
    this.client,
  });

  final TdClient? client;
  final bool openSlots;
  final bool openFeatures;
  final int chatId;
  final int unlockCount;
  final String? title;
  final String? boostUrl;

  /// When true the view renders inside a glass bottom sheet (compact header
  /// + drag handle) instead of a full-screen page.
  final bool embedded;

  /// Presents the boost screen as a liquid-glass modal bottom sheet.
  static Future<void> show(
    BuildContext context, {
    required int chatId,
    String? title,
    int unlockCount = 0,
    bool openSlots = false,
    bool openFeatures = false,
  }) async {
    final slot = TdClient.shared.activeSlot;
    final owner = TdClient.shared.requestClientId;
    final open = await showFixedGlassSheet<String>(
      context: context,
      heightFraction: AppMetric.sheetMaxHeightFraction,
      useSafeArea: true,
      builder: (_) => ChatBoostView(
        chatId: chatId,
        title: title,
        embedded: true,
        unlockCount: unlockCount,
        openSlots: openSlots,
        openFeatures: openFeatures,
      ),
    );
    if (open != null &&
        context.mounted &&
        TdClient.shared.isClientActiveForSlot(slot, owner)) {
      NavoRouter.openChatById(context, chatId: chatId, title: open);
    }
  }

  @override
  State<ChatBoostView> createState() => _ChatBoostViewState();
}

class _ChatBoostViewState extends State<ChatBoostView>
    with WidgetsBindingObserver {
  late final TdClient _client = widget.client ?? TdClient.shared;
  int _successes = 0;
  late _BoostPanel _panel = widget.openFeatures
      ? _BoostPanel.features
      : widget.openSlots || widget.unlockCount > 0
      ? _BoostPanel.slots
      : _BoostPanel.overview;
  String _link = '';
  List<GiveawayOffer> _prepaid = const [];
  final _users = <int, Future<TdObject?>>{};
  final _sources = <int, TdObject?>{};
  Timer? _timer;
  bool _slotsFailed = false;
  int _total = 0;
  bool _loading = true;
  bool _refreshing = false;
  String? _error;
  String _title = '';
  TdFileRef? _photo;
  bool _isChannel = true;
  late final int _clientId;
  late final int _slot;
  int? _supergroupId;
  late int _unlockCount;
  int _generation = 0;
  bool get _active =>
      mounted && _client.isClientActiveForSlot(_slot, _clientId);
  Future<TdObject> _query(TdObject request) async {
    if (!_active) throw StateError('Account changed');
    final result = await _client.queryTo(request, _clientId);
    if (result.type == 'error') throw TdError(result);
    if (!_active) throw StateError('Account changed');
    return result;
  }

  BoostStatus? _status;
  List<BoostSlot> _slots = const [];
  List<BoostLevelPerks> _perks = const [];
  final Set<int> _selected = {};
  bool _applying = false;
  List<ChatBoostEntry> _adminBoosts = const [];
  bool _isAdmin = false;
  bool _canPublish = false;
  bool _giftsAvailable = false;
  List<BoostAction> _availableActions = const [];
  bool _managing = false;
  Future<void> _manage([BoostAction? action]) async {
    if (!_active || _managing) return;
    setState(() => _managing = true);
    try {
      final session = GiveawaySession.capture(_client);
      if (action == null) {
        await chooseBoostGift(context, session, widget.chatId);
      } else {
        await manageBoostPerk(context, session, widget.chatId, action);
      }
    } catch (_) {
      if (_active)
        showToast(context, AppStringKeys.topicPostContentActionFailed);
    } finally {
      if (mounted) setState(() => _managing = false);
      if (_active) await _load(quiet: true);
    }
  }

  String _boostOffset = '';
  bool _boostLoadingMore = false;
  bool _boostLoadMoreFailed = false;
  StreamSubscription<Map<String, dynamic>>? _sub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _slot = _client.activeSlot;
    _clientId = _client.requestClientId;
    _unlockCount = widget.unlockCount;
    _title = widget.title ?? '';
    _sub = _client
        .subscribe(
          types: const {
            'updateSupergroupFullInfo',
            'updateSupergroup',
            'updateChatBoost',
          },
        )
        .listen(_onUpdate);
    unawaited(_load());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // updateChatBoost is bot-only. A user may have reassigned boosts or
    // finished a Premium purchase while this sheet was in the background.
    if (state == AppLifecycleState.resumed &&
        _active &&
        !_loading &&
        !_applying &&
        !_refreshing &&
        ModalRoute.of(context)?.isCurrent == true) {
      unawaited(_load(quiet: true));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _sub?.cancel();
    super.dispose();
  }

  void _onUpdate(Map<String, dynamic> update) {
    if (!_active) return;
    if (update.type == 'updateSupergroup' &&
        _supergroupId != null &&
        update.obj('supergroup')?.int64('id') == _supergroupId) {
      final role = update.obj('supergroup')?.obj('status');
      final admin =
          role?.type == 'chatMemberStatusCreator' ||
          role?.type == 'chatMemberStatusAdministrator';
      if (_status != null &&
          (_isAdmin != admin ||
              _canPublish != canManageGiveaway(_isChannel, role))) {
        setState(() {
          _isAdmin = false;
          _canPublish = false;
        });
        unawaited(_load(quiet: true));
      }
      return;
    }
    if (update.type == 'updateSupergroupFullInfo' &&
        _supergroupId != null &&
        update.int64('supergroup_id') == _supergroupId) {
      final next = update
          .obj('supergroup_full_info')
          ?.integer('unrestrict_boost_count');
      if (next != null && next != _unlockCount) {
        setState(() {
          _unlockCount = next;
          _selected.clear();
        });
      }
      return;
    }
    if (update.type != 'updateChatBoost') return;
    if (update.int64('chat_id') != widget.chatId) return;
    if (!mounted) return;
    unawaited(_load(quiet: true));
  }

  Future<TdObject?> _optional(TdObject request) async {
    try {
      return await _query(request);
    } catch (_) {
      return null;
    }
  }

  Future<void> _load({bool quiet = false}) async {
    if (!_active) return;
    final generation = ++_generation;
    bool current() => _active && generation == _generation;
    setState(() {
      _loading = !quiet || _status == null;
      _refreshing = !_loading;
      _error = null;
    });
    try {
      final statusFuture = _query({
        '@type': 'getChatBoostStatus',
        'chat_id': widget.chatId,
      });
      final chatFuture = _optional({
        '@type': 'getChat',
        'chat_id': widget.chatId,
      });
      final slotsFuture = _readSlots();
      final raw = await statusFuture;
      if (!current()) return;
      if (raw.type != 'chatBoostStatus') throw const FormatException();
      final status = BoostStatus.fromJson(raw);
      final chat = await chatFuture;
      if (!current()) return;
      final type = chat?.obj('type');
      final id = type?.int64('supergroup_id');
      if (type?.type != 'chatTypeSupergroup' || id == null) {
        throw const FormatException();
      }
      final channel = type?.boolean('is_channel') ?? _isChannel;
      _supergroupId = id;
      final groupFuture = _optional({
        '@type': 'getSupergroup',
        'supergroup_id': id,
      });
      final fullFuture = channel
          ? null
          : _optional({'@type': 'getSupergroupFullInfo', 'supergroup_id': id});
      final perksFuture = _optional({
        '@type': 'getChatBoostFeatures',
        'is_channel': channel,
      });
      final linkFuture = status.boostUrl.isEmpty
          ? _optional({'@type': 'getChatBoostLink', 'chat_id': widget.chatId})
          : null;
      final role = (await groupFuture)?.obj('status');
      final admin =
          role?.type == 'chatMemberStatusCreator' ||
          role?.type == 'chatMemberStatusAdministrator';
      final full = await fullFuture;
      final features = await perksFuture;
      final unlocked = admin && status.level > 0
          ? await _optional({
              '@type': 'getChatBoostLevelFeatures',
              'is_channel': channel,
              'level': status.level,
            })
          : null;
      final url = status.boostUrl.isNotEmpty
          ? status.boostUrl
          : (await linkFuture)?.str('link') ?? widget.boostUrl ?? '';
      final slots = await slotsFuture;
      if (!current()) return;
      final now = giveawayNow;
      final previous = _slots;
      setState(() {
        _status = status;
        _loading = _refreshing = false;
        _title = chat?.str('title') ?? _title;
        _photo = TDParse.smallPhoto(chat?.obj('photo')) ?? _photo;
        _link = url;
        _isChannel = channel;
        _isAdmin = admin;
        _availableActions = boostActions(role, unlocked, channel);
        _giftsAvailable = false;
        _canPublish = canManageGiveaway(channel, role);
        _unlockCount = channel
            ? 0
            : full?.integer('unrestrict_boost_count') ?? _unlockCount;
        _perks = parseBoostLevelPerks(
          features?.objects('features') ?? const [],
        );
        _prepaid = admin ? GiveawayOffer.parse(raw).toList() : const [];
        _slotsFailed = slots == null;
        _slots = slots ?? const [];
        _users.clear();
        _adminBoosts = [];
        _boostOffset = '';
        _total = 0;
        _boostLoadingMore = _boostLoadMoreFailed = false;
        if (quiet) {
          _selected.removeWhere(
            (id) => !_slots.any(
              (s) =>
                  s.slotId == id &&
                  s.availableFor(widget.chatId, now) &&
                  previous.any(
                    (old) =>
                        old.slotId == id &&
                        old.boostedChatId == s.boostedChatId,
                  ),
            ),
          );
        } else {
          _selectFree();
        }
        if (!status.canApply(_unlockCount)) _selected.clear();
      });
      if (admin) unawaited(_loadMoreBoosts());
      if (_canPublish && telegramDirectInvoiceSupported) {
        unawaited(_checkGifts(generation));
      }
      _scheduleSlotUpdate();
      if (widget.client == null) {
        unawaited(
          BoostRegistry.shared.recordStatus(
            widget.chatId,
            status.appliedSlotIds.length,
          ),
        );
      }
      for (final slot in _slots) {
        final source = slot.boostedChatId;
        if (source == 0 ||
            source == widget.chatId ||
            _sources.containsKey(source)) {
          continue;
        }
        _sources[source] = null;
        unawaited(_resolveSource(source));
      }
    } catch (error) {
      if (!current()) return;
      setState(() {
        _loading = _refreshing = false;
        _error = error is TdError
            ? error.message
            : AppStrings.t(AppStringKeys.giveawayRetry);
      });
    }
  }

  Future<List<BoostSlot>?> _readSlots() async {
    try {
      final data = await _query({'@type': 'getAvailableChatBoostSlots'});
      if (data.type != 'chatBoostSlots') return null;
      return data.objects('slots')?.map(BoostSlot.fromJson).toList();
    } on TdError catch (e) {
      if (e.message.contains('PREMIUM_ACCOUNT_REQUIRED')) return const [];
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<void> _resolveSource(int id) async {
    final chat = await _optional({'@type': 'getChat', 'chat_id': id});
    if (!_active) return;
    if (chat == null) {
      _sources.remove(id);
    } else {
      setState(() => _sources[id] = chat);
    }
  }

  void _selectFree() {
    final now = giveawayNow;
    final needed = _unlockCount - _status!.appliedSlotIds.length;
    _selected
      ..clear()
      ..addAll(
        _slots
            .where(
              (s) => s.boostedChatId == 0 && s.availableFor(widget.chatId, now),
            )
            .take(needed > 0 ? needed : 1)
            .map((s) => s.slotId),
      );
  }

  // One wake-up at the next boundary rather than a timer rebuilding every row.
  void _scheduleSlotUpdate() {
    _timer?.cancel();
    final now = DateTime.now().millisecondsSinceEpoch;
    final edges = [
      for (final s in _slots) ...[s.cooldownUntilDate, s.expirationDate],
    ].where((t) => t * 1000 > now).toList()..sort();
    if (edges.isEmpty) return;
    _timer = Timer(Duration(milliseconds: edges.first * 1000 - now), () {
      if (!_active) return;
      setState(() {
        _selected.removeWhere(
          (id) => !_slots.any(
            (s) => id == s.slotId && s.availableFor(widget.chatId, giveawayNow),
          ),
        );
      });
      _scheduleSlotUpdate();
    });
  }

  Future<void> _loadMoreBoosts() async {
    if (!_active || !_isAdmin || _boostLoadingMore) return;
    final generation = _generation;
    final offset = _boostOffset;
    setState(() {
      _boostLoadingMore = true;
      _boostLoadMoreFailed = false;
    });
    final page = await _optional({
      '@type': 'getChatBoosts',
      'chat_id': widget.chatId,
      'only_gift_codes': false,
      'offset': offset,
      'limit': 20,
    });
    if (!_active || generation != _generation) return;
    setState(() {
      _boostLoadingMore = false;
      final rows = page?.objects('boosts');
      if (page == null || page.type != 'foundChatBoosts' || rows == null) {
        _boostLoadMoreFailed = true;
        return;
      }
      final known = {for (final b in _adminBoosts) b.id};
      final added = rows
          .map(ChatBoostEntry.fromJson)
          .where((b) => known.add(b.id))
          .toList();
      _adminBoosts.addAll(added);
      _total = page.integer('total_count') ?? _adminBoosts.length;
      final next = page.str('next_offset') ?? '';
      _boostOffset = next == offset || added.isEmpty ? '' : next;
    });
  }

  Future<void> _checkGifts(int generation) async {
    final admin = GiveawayAdmin(
      GiveawaySession.capture(_client),
      widget.chatId,
      direct: telegramDirectInvoiceSupported,
    );
    try {
      final access = await admin.purchaseAccess();
      if (_active && _generation == generation) {
        setState(() => _giftsAvailable = access.premium);
      }
    } catch (_) {
      // The ordinary giveaway action still allows managing prepaid campaigns.
    }
  }

  Future<void> _giveaway([String? id]) async {
    if (!_active || !_canPublish) return;
    await openGiveawayAdmin(
      context,
      widget.chatId,
      expectedClientId: _clientId,
      prepaidId: id,
    );
    if (_active) await _load(quiet: true);
  }

  void _switchPanel(_BoostPanel panel) {
    if (_applying || (!_active && panel != _BoostPanel.overview)) return;
    setState(() {
      _panel = panel;
      if (panel == _BoostPanel.slots &&
          _selected.isEmpty &&
          _status?.canApply(_unlockCount) == true) {
        _selectFree();
      }
    });
  }

  String _screenTitle() => AppStrings.t(switch (_panel) {
    _BoostPanel.features =>
      _isChannel
          ? AppStringKeys.boostPerksTitle
          : AppStringKeys.boostGroupPerksTitle,
    _BoostPanel.slots =>
      _isChannel ? AppStringKeys.boostTitle : AppStringKeys.boostGroupTitle,
    _BoostPanel.overview => AppStringKeys.boostAdminTitle,
  });

  @override
  Widget build(BuildContext context) {
    final detail = _panel != _BoostPanel.overview;
    final c = context.colors;
    final trailing = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_refreshing)
          const Padding(
            padding: EdgeInsets.all(12),
            child: SizedBox.square(dimension: 18, child: NavoBusyIndicator()),
          )
        else
          IconButton(
            tooltip: AppStrings.t(AppStringKeys.giveawayRefresh),
            onPressed: _loading || _applying ? null : () => _load(quiet: true),
            icon: AppIcon(
              HeroAppIcons.arrowsRotate,
              size: 18,
              color: c.textSecondary,
            ),
          ),
        IconButton(
          tooltip: AppStrings.t(AppStringKeys.boostMyTitle),
          onPressed: _applying ? null : _openMyBoosts,
          icon: AppIcon(HeroAppIcons.flash, size: 20, color: c.action),
        ),
      ],
    );
    void back() => _switchPanel(_BoostPanel.overview);
    final body = Column(
      children: [
        if (widget.embedded) ...[
          const SizedBox(height: 10),
          const _SheetHandle(),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            child: Row(
              children: [
                IconButton(
                  tooltip: detail
                      ? MaterialLocalizations.of(context).backButtonTooltip
                      : MaterialLocalizations.of(context).closeButtonTooltip,
                  onPressed: detail
                      ? back
                      : () => Navigator.of(context).maybePop(),
                  icon: AppIcon(
                    detail ? HeroAppIcons.back(context) : HeroAppIcons.xmark,
                    size: 18,
                    color: c.textPrimary,
                  ),
                ),
                Expanded(
                  child: Text(
                    _screenTitle(),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.title(
                      c.textPrimary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
                trailing,
              ],
            ),
          ),
        ] else
          NavHeader(
            title: _screenTitle(),
            trailing: trailing,
            onBack: detail ? back : null,
          ),
        Expanded(
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 660),
              child: _buildBody(context),
            ),
          ),
        ),
      ],
    );
    return PopScope<Object?>(
      canPop: !detail,
      onPopInvokedWithResult: (popped, _) {
        if (!popped && detail) back();
      },
      child: widget.embedded
          ? body
          : Scaffold(
              backgroundColor: opaqueSurfaceColor(context),
              body: ChatWallpaperLayer(child: body),
            ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) return const Center(child: NavoBusyIndicator());
    if (_error != null) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: AppTextStyle.body(context.colors.textSecondary),
              ),
              const SizedBox(height: 12),
              GhostButton(label: AppStringKeys.summaryRetry, onPressed: _load),
            ],
          ),
        ),
      );
    }
    final c = context.colors;
    final status = _status!;
    final overview = _panel == _BoostPanel.overview;
    final slots = _panel == _BoostPanel.slots;
    Widget label(String text) => NavoSectionLabel(
      title: Text(text),
      padding: const EdgeInsetsDirectional.fromSTEB(6, 20, 6, 8),
    );
    final rows = <Widget Function()>[
      if (_panel != _BoostPanel.features) () => _header(context, status),
      if (overview) ...[
        () => _actions(context, status),
        if (_isAdmin) ...[
          () => label(AppStrings.t(AppStringKeys.channelStatsOverview)),
          () => _BoostOverview(status),
          if (_prepaid.isNotEmpty) ...[
            () => label(AppStrings.t(AppStringKeys.giveawayPrepaidList)),
            for (final prize in _prepaid)
              () => NavoGlassCard(
                padding: EdgeInsets.zero,
                margin: const EdgeInsets.only(bottom: 6),
                child: ListTile(
                  leading: AppIcon(
                    prize.stars > 0
                        ? HeroAppIcons.solidStar
                        : HeroAppIcons.gift,
                    color: c.action,
                  ),
                  title: Text(prize.prize(context.l10n)),
                  trailing: _canPublish
                      ? AppIcon(
                          HeroAppIcons.next(context),
                          size: 16,
                          color: c.textTertiary,
                        )
                      : null,
                  onTap: _canPublish ? () => _giveaway(prize.prepaid) : null,
                ),
              ),
          ],
          () => label(
            _total > 0
                ? AppStrings.t(AppStringKeys.boostSupporters, {
                    'value1': _total,
                  })
                : AppStrings.t(AppStringKeys.boostActive),
          ),
          for (final b in _adminBoosts)
            () => NavoGlassCard(
              key: ValueKey(b.id),
              padding: EdgeInsets.zero,
              margin: const EdgeInsets.only(bottom: 4),
              child: _BoosterRow(
                boost: b,
                user: b.userId <= 0
                    ? null
                    : _users.putIfAbsent(
                        b.userId,
                        () => _optional({
                          '@type': 'getUser',
                          'user_id': b.userId,
                        }),
                      ),
                open: b.giftCode.isEmpty && b.userId <= 0
                    ? null
                    : () {
                        if (!_active) return;
                        if (b.giftCode.isNotEmpty) {
                          unawaited(openNavoGiftCode(context, b.giftCode));
                        } else {
                          unawaited(
                            NavoRouter.openUserProfile(
                              context,
                              userId: b.userId,
                            ),
                          );
                        }
                      },
              ),
            ),
          if (_boostLoadingMore)
            () => const Padding(
              padding: EdgeInsets.all(12),
              child: Center(child: NavoBusyIndicator()),
            )
          else if (_boostLoadMoreFailed || _boostOffset.isNotEmpty)
            () => GhostButton(
              label: _boostLoadMoreFailed
                  ? AppStringKeys.summaryRetry
                  : AppStringKeys.giftWallLoadMore,
              onPressed: _loadMoreBoosts,
            )
          else if (_adminBoosts.isEmpty)
            () => NavoGlassCard(
              child: Text(
                AppStrings.t(AppStringKeys.boostNoBoostsYet),
                style: AppTextStyle.body(c.textSecondary),
              ),
            ),
        ],
      ],
      if (slots && status.canApply(_unlockCount)) ...[
        if (!_isChannel && _unlockCount > 0) () => _unlockHint(context, status),
        () => _buildSlots(context),
      ],
      if (_panel != _BoostPanel.features && _link.isNotEmpty) ...[
        () => label(AppStrings.t(AppStringKeys.boostLinkSection)),
        () => _buildLink(context),
      ],
      if (overview && _canPublish && _giftsAvailable)
        () => NavoGlassCard(
          margin: const EdgeInsets.only(top: 14),
          padding: EdgeInsets.zero,
          child: ListTile(
            leading: AppIcon(HeroAppIcons.gift, color: c.action),
            title: Text(
              AppStrings.t(AppStringKeys.boostDirectGift),
              style: AppTextStyle.body(c.action),
            ),
            subtitle: status.giftCodeBoostCount > 0
                ? Text(
                    AppStrings.t(AppStringKeys.boostCountOfTotal, {
                      'value1': status.giftCodeBoostCount,
                    }),
                  )
                : null,
            onTap: _managing ? null : () => _manage(),
          ),
        ),
      if (_panel == _BoostPanel.features && _availableActions.isNotEmpty)
        () => NavoGlassCard(
          margin: const EdgeInsets.only(bottom: 12),
          padding: EdgeInsets.zero,
          child: Column(
            children: [
              if (_managing) const LinearProgressIndicator(),
              for (final action in _availableActions)
                ListTile(
                  title: Text(
                    AppStrings.t(action.label),
                    style: AppTextStyle.body(c.action),
                  ),
                  trailing: AppIcon(
                    HeroAppIcons.next(context),
                    size: 18,
                    color: c.textSecondary,
                  ),
                  onTap: _managing ? null : () => _manage(action),
                ),
            ],
          ),
        ),
      if (_panel == _BoostPanel.features || slots) ...[
        if (_perks.isEmpty)
          () => GhostButton(
            label: AppStringKeys.summaryRetry,
            onPressed: () => _load(quiet: true),
          ),
        for (final perk in _perks)
          if (!slots || perk.level > status.level)
            () => NavoGlassCard(
              margin: const EdgeInsets.only(bottom: 8),
              child: _PerkLevelRow(
                entry: perk,
                unlocked: perk.level <= status.level,
              ),
            ),
      ],
      () => Center(
        child: TextButton.icon(
          onPressed: _openMyBoosts,
          icon: const AppIcon(HeroAppIcons.flash, size: 18),
          label: Text(AppStrings.t(AppStringKeys.boostMyTitle)),
        ),
      ),
    ];
    return ListView.builder(
      key: PageStorageKey((widget.chatId, _panel)),
      itemCount: rows.length,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 36),
      itemBuilder: (_, i) => rows[i](),
    );
  }

  Widget _header(BuildContext context, BoostStatus status) {
    final c = context.colors;
    return NavoGlassCard(
      margin: const EdgeInsets.only(bottom: 10),
      child: Column(
        children: [
          InkWell(
            onTap: () {
              if (!_active) return;
              if (widget.embedded) {
                Navigator.pop(context, _title);
              } else {
                NavoRouter.openChatById(
                  context,
                  chatId: widget.chatId,
                  title: _title,
                );
              }
            },
            child: Row(
              children: [
                PhotoAvatar(
                  title: _title,
                  size: 40,
                  photo: _photo,
                  square: !_isChannel,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    _title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.title(
                      c.textPrimary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
                AppIcon(
                  HeroAppIcons.next(context),
                  size: 16,
                  color: c.textTertiary,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          MotionCue(
            event: _successes,
            kind: MotionKind.celebrate,
            child: _BoostMeter(status: status),
          ),
          if (!status.isMaxLevel) ...[
            const SizedBox(height: 10),
            Text(
              AppStrings.t(AppStringKeys.boostToNextLevel, {
                'value1': status.remaining,
                'value2': status.level + 1,
              }),
              style: AppTextStyle.body(
                c.textPrimary,
                weight: AppTextWeight.semibold,
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 5),
            Text(
              AppStrings.t(
                _isChannel
                    ? AppStringKeys.boostChannelIntro
                    : AppStringKeys.boostGroupIntro,
              ),
              style: AppTextStyle.caption(c.textSecondary),
              textAlign: TextAlign.center,
            ),
          ],
        ],
      ),
    );
  }

  Widget _actions(BuildContext context, BoostStatus status) {
    final actions = [
      if (status.canApply(_unlockCount))
        _BoostAction(
          HeroAppIcons.flash,
          AppStringKeys.boostApply,
          () => _switchPanel(_BoostPanel.slots),
        ),
      if (_canPublish)
        _BoostAction(HeroAppIcons.gift, AppStringKeys.giveawayTitle, _giveaway),
      _BoostAction(
        HeroAppIcons.circleInfo,
        AppStringKeys.boostFeatures,
        () => _switchPanel(_BoostPanel.features),
      ),
    ];
    return LayoutBuilder(
      builder: (context, size) {
        final narrow =
            size.maxWidth <
            MediaQuery.textScalerOf(context).scale(actions.length * 83);
        if (narrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final action in actions)
                Padding(
                  padding: const EdgeInsets.only(bottom: 6),
                  child: action,
                ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            for (var i = 0; i < actions.length; i++) ...[
              if (i > 0) const SizedBox(width: 8),
              Expanded(child: actions[i]),
            ],
          ],
        );
      },
    );
  }

  Widget _unlockHint(BuildContext context, BoostStatus status) {
    final left = (_unlockCount - status.appliedSlotIds.length).clamp(
      0,
      _unlockCount,
    );
    return NavoGlassCard(
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            AppStrings.t(AppStringKeys.boostToUnlock),
            style: AppTextStyle.body(context.colors.textPrimary),
          ),
          const SizedBox(height: 4),
          Text(
            AppStrings.t(AppStringKeys.boostLeftToSend, {
              'value1': status.appliedSlotIds.length,
              'value2': left,
            }),
            style: AppTextStyle.body(context.colors.action),
          ),
          Text(
            AppStrings.t(AppStringKeys.navoBoostReview),
            style: AppTextStyle.caption(context.colors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _buildSlots(BuildContext context) {
    final c = context.colors;
    final now = giveawayNow;
    final hasActive = _slots.any((s) => s.expirationDate > now);
    final premium = hasActive || PremiumStatus.shared.isPremium;
    final allHere = !_slots.any(
      (s) => s.expirationDate > now && s.boostedChatId != widget.chatId,
    );
    return NavoGlassCard(
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            AppStrings.t(AppStringKeys.boostYourBoosts),
            style: AppTextStyle.body(
              c.textPrimary,
              weight: AppTextWeight.semibold,
            ),
          ),
          const SizedBox(height: 8),
          if (_slotsFailed)
            GhostButton(
              label: AppStringKeys.summaryRetry,
              onPressed: () => _load(quiet: true),
            )
          else ...[
            for (final slot in _slots)
              _SlotTile(
                slot: slot,
                chatId: widget.chatId,
                now: now,
                source: _sources[slot.boostedChatId],
                selected: _selected.contains(slot.slotId),
                enabled: !_applying && !_refreshing,
                onChanged: (selected) {
                  if (!slot.availableFor(widget.chatId, giveawayNow)) return;
                  setState(() {
                    if (selected) {
                      _selected.add(slot.slotId);
                    } else {
                      _selected.remove(slot.slotId);
                    }
                  });
                },
              ),
            const SizedBox(height: 10),
            if (allHere) ...[
              Text(
                AppStrings.t(
                  premium
                      ? AppStringKeys.boostNewSlot
                      : AppStringKeys.boostNoSlots,
                ),
                style: AppTextStyle.body(c.textSecondary),
              ),
              const SizedBox(height: 10),
              PrimaryButton(
                label: premium
                    ? AppStringKeys.boostGiftPremium
                    : AppStringKeys.premiumTitle,
                expanded: true,
                onPressed: () {
                  if (!_active) return;
                  if (premium) {
                    unawaited(
                      openTelegramPurchaseLink(
                        context,
                        const {'@type': 'internalLinkTypePremiumGiftPurchase'},
                        _clientId,
                        () => _active,
                      ),
                    );
                  } else {
                    NavoRouter.pushPage<void>(
                      context,
                      const PremiumFeaturesView(),
                    );
                  }
                },
              ),
            ] else
              PrimaryButton(
                label: _applying
                    ? AppStringKeys.boostApplying
                    : AppStringKeys.boostApply,
                expanded: true,
                enabled: !_applying && !_refreshing && _selected.isNotEmpty,
                onPressed: () => unawaited(_applyBoost()),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildLink(BuildContext context) {
    final c = context.colors;
    final url = _link;
    return NavoGlassCard(
      margin: const EdgeInsets.only(bottom: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Material(
            color: c.searchFill,
            borderRadius: BorderRadius.circular(AppRadius.control),
            child: Row(
              children: [
                Expanded(
                  child: InkWell(
                    onTap: () => _copyLink(url),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 14,
                      ),
                      child: Text(
                        url.replaceFirst(RegExp(r'^https://'), ''),
                        textDirection: TextDirection.ltr,
                        style: AppTextStyle.body(c.textPrimary),
                      ),
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  icon: AppIcon(
                    HeroAppIcons.ellipsis,
                    size: 20,
                    color: c.textSecondary,
                  ),
                  onSelected: (_) => _copyLink(url),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'copy',
                      child: Text(AppStrings.t(AppStringKeys.boostCopyLink)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: _LinkAction(
                  icon: HeroAppIcons.copy,
                  label: AppStringKeys.boostCopyLink,
                  onTap: () => _copyLink(url),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _LinkAction(
                  icon: HeroAppIcons.share,
                  label: AppStringKeys.boostShareLink,
                  onTap: () => _shareLink(url),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            AppStrings.t(
              _isChannel
                  ? AppStringKeys.boostLinkHint
                  : AppStringKeys.boostGroupLinkHint,
            ),
            style: AppTextStyle.caption(c.textSecondary),
          ),
        ],
      ),
    );
  }

  Future<void> _refreshPreviousChat(int id) async {
    try {
      final status = await _query({
        '@type': 'getChatBoostStatus',
        'chat_id': id,
      });
      final slots = status['applied_slot_ids'];
      if (widget.client == null && _active && slots is List) {
        await BoostRegistry.shared.recordStatus(id, slots.length);
      }
    } catch (_) {
      // The account may no longer have access to the previous chat.
    }
  }

  String _transferMessage(List<int> ids, Set<int> sources) {
    final moving = _slots.where(
      (slot) =>
          ids.contains(slot.slotId) && sources.contains(slot.boostedChatId),
    );
    return [
      AppStrings.t(AppStringKeys.boostSourceCount, {
        'value1': sources.length,
        'value2': moving.length,
      }),
      for (final source in sources)
        '${_sources[source]?.str("title") ?? source} · ×${moving.where((s) => s.boostedChatId == source).length}',
      '',
      AppStrings.t(AppStringKeys.boostMoveConfirmMessage),
    ].join('\n');
  }

  Future<void> _applyBoost() async {
    if (!_active ||
        _applying ||
        _refreshing ||
        _status?.canApply(_unlockCount) != true) {
      return;
    }
    final slotIds = _selected.toList()..sort();
    if (slotIds.isEmpty) {
      showToast(context, AppStringKeys.boostNoSelection);
      return;
    }
    final generation = _generation;
    final previousChats = {
      for (final slot in _slots)
        if (slotIds.contains(slot.slotId) && slot.boostedChatId != 0)
          slot.boostedChatId,
    };
    setState(() => _applying = true);
    try {
      final result = await submitVerifiedBoost(
        chatId: widget.chatId,
        slotIds: slotIds,
        displayed: _slots,
        applied: _status!.appliedSlotIds,
        requiredForUnlock: _unlockCount,
        query: _query,
        current: () =>
            _active &&
            generation == _generation &&
            _selected.length == slotIds.length &&
            slotIds.every(_selected.contains),
        confirmTransfer: () => confirmDialog(
          context,
          title: AppStringKeys.boostMoveConfirmTitle,
          message: _transferMessage(slotIds, previousChats),
          confirmText: AppStringKeys.boostApply,
        ),
      );
      if (result == null) {
        if (_active) {
          setState(_selected.clear);
          await _load(quiet: true);
        }
        return;
      }
      final updatedSlots = [
        for (final s
            in result.objects('slots') ?? const <Map<String, dynamic>>[])
          BoostSlot.fromJson(s),
      ];
      final applied = updatedSlots
          .where((s) => s.boostedChatId == widget.chatId)
          .toList();
      if (!slotIds.every((id) => applied.any((s) => s.slotId == id))) {
        throw StateError('Incomplete boost result');
      }
      if (!_active) return;
      if (widget.client == null) {
        await BoostRegistry.shared.recordApplied(
          chatId: widget.chatId,
          boostCount: applied.length,
          expirationDate: applied
              .map((s) => s.expirationDate)
              .reduce((a, b) => a < b ? a : b),
        );
      }
      if (!mounted || !_active) return;
      for (final source in previousChats) {
        unawaited(_refreshPreviousChat(source));
      }
      setState(() {
        _selected.clear();
        _successes++;
        _panel = _BoostPanel.overview;
      });
      showToast(context, AppStringKeys.peerProfileBoostApplied);
      await _load(quiet: true);
    } catch (error) {
      if (!mounted || !_active) return;
      showToast(
        context,
        error is TdError
            ? (error.message.trim().isEmpty
                  ? AppStrings.t(AppStringKeys.peerProfileBoostFailed)
                  : error.message)
            : AppStrings.t(AppStringKeys.peerProfileBoostFailed),
      );
    } finally {
      if (mounted) setState(() => _applying = false);
    }
  }

  Future<void> _copyLink(String url) async {
    if (!_active) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) showToast(context, AppStringKeys.topicPostContentCopied);
  }

  Future<void> _shareLink(String url) async {
    if (!_active) return;
    final action = await showGlassSheet<String>(
      context: context,
      builder: (sheetCtx) {
        final c = sheetCtx.colors;
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 10),
              const _SheetHandle(),
              const SizedBox(height: 8),
              _ShareSheetRow(
                icon: HeroAppIcons.share,
                label: AppStringKeys.boostShareSystem,
                onTap: () => Navigator.of(sheetCtx).pop('system'),
              ),
              Divider(
                height: 1,
                thickness: 0.5,
                indent: 52,
                color: c.divider.withValues(alpha: 0.6),
              ),
              _ShareSheetRow(
                icon: HeroAppIcons.message,
                label: AppStringKeys.boostShareToChat,
                onTap: () => Navigator.of(sheetCtx).pop('chat'),
              ),
              Divider(
                height: 1,
                thickness: 0.5,
                indent: 52,
                color: c.divider.withValues(alpha: 0.6),
              ),
              _ShareSheetRow(
                icon: HeroAppIcons.copy,
                label: AppStringKeys.boostCopyLink,
                onTap: () => Navigator.of(sheetCtx).pop('copy'),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
    if (action == null || !mounted || !_active) return;
    switch (action) {
      case 'system':
        await shareTextLink(context, url);
      case 'copy':
        await _copyLink(url);
      case 'chat':
        await _sendLinkToChat(url);
    }
  }

  Future<void> _sendLinkToChat(String url) async {
    final picked = await NavoRouter.pushPage<ChatSummary>(
      context,
      const ChatPickerView(),
    );
    if (picked == null || !mounted) return;
    try {
      await _query({
        '@type': 'sendMessage',
        'chat_id': picked.id,
        'input_message_content': {
          '@type': 'inputMessageText',
          'text': {'@type': 'formattedText', 'text': url, 'entities': []},
        },
      });
      if (mounted) showToast(context, AppStringKeys.boostLinkSent);
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.peerProfileBoostFailed);
      }
    }
  }

  Future<void> _openMyBoosts() async {
    if (!_active) return;
    await NavoRouter.pushPage<void>(context, const MyBoostsView());
    if (_active) await _load(quiet: true);
  }
}

class _SlotTile extends StatelessWidget {
  const _SlotTile({
    required this.slot,
    required this.source,
    required this.chatId,
    required this.now,
    required this.selected,
    required this.enabled,
    required this.onChanged,
  });

  final BoostSlot slot;
  final TdObject? source;
  final int chatId;
  final int now;
  final bool selected;
  final bool enabled;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final boostingHere = slot.boostedChatId == chatId;
    final cooldown = slot.inCooldown(now);
    final selectable = enabled && slot.availableFor(chatId, now);

    final String statusText;
    if (slot.expirationDate <= now) {
      statusText = AppStrings.t(AppStringKeys.boostExpired);
    } else if (boostingHere) {
      statusText = AppStrings.t(AppStringKeys.boostSlotBoostingThisChat);
    } else if (cooldown) {
      statusText = AppStrings.t(AppStringKeys.boostSlotCooldown, {
        'value1': DateText.fullDateTime(slot.cooldownUntilDate),
      });
    } else if (slot.boostedChatId != 0) {
      statusText = AppStrings.t(AppStringKeys.boostSlotBoostingOther);
    } else {
      statusText = AppStrings.t(AppStringKeys.boostSlotFree);
    }
    final expiry = slot.expirationDate > 0
        ? ' · ${AppStrings.t(AppStringKeys.boostSlotExpires, {'value1': DateText.fullDateTime(slot.expirationDate)})}'
        : '';

    return InkWell(
      onTap: selectable ? () => onChanged(!selected) : null,
      borderRadius: DesktopRowStyle.borderRadius,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            if (source != null) ...[
              PhotoAvatar(
                title: source!.str('title') ?? '',
                photo: TDParse.smallPhoto(source!.obj('photo')),
                size: 34,
              ),
              const SizedBox(width: 8),
            ],
            _SlotCheckbox(
              checked: selected || boostingHere,
              enabled: selectable || boostingHere,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    source?.str('title') ??
                        AppStrings.t(AppStringKeys.boostSlotNumber, {
                          'value1': '${slot.slotId}',
                        }),
                    style: AppTextStyle.body(
                      c.textPrimary,
                      weight: AppTextWeight.medium,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    statusText + expiry,
                    style: AppTextStyle.caption(
                      boostingHere ? context.colors.action : c.textSecondary,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SlotCheckbox extends StatelessWidget {
  const _SlotCheckbox({required this.checked, required this.enabled});

  final bool checked;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fill = checked ? context.colors.action : Colors.transparent;
    final border = checked
        ? context.colors.action
        : c.divider.withValues(alpha: enabled ? 1 : 0.45);
    return Container(
      width: 24,
      height: 24,
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadius.small),
        border: Border.all(color: border, width: 1.5),
      ),
      child: checked
          ? Icon(NavoGlyph.check, size: 16, color: readableForeground(fill))
          : null,
    );
  }
}

class _LinkAction extends StatelessWidget {
  const _LinkAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final AppIconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return DesktopClickable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Container(
        constraints: const BoxConstraints(minHeight: 44),
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          color: c.selectionFill,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppIcon(icon, size: 18, color: c.action),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                AppStrings.t(label),
                maxLines: 2,
                textAlign: TextAlign.center,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.body(
                  c.action,
                  weight: AppTextWeight.medium,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PerkLevelRow extends StatelessWidget {
  const _PerkLevelRow({required this.entry, required this.unlocked});
  final bool unlocked;

  final BoostLevelPerks entry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          [
            AppStrings.t(AppStringKeys.boostLevelBadge, {
              'value1': entry.level,
            }),
            if (unlocked) AppStrings.t(AppStringKeys.boostUnlocked),
          ].join(' · '),
          style: AppTextStyle.caption(
            context.colors.action,
            weight: AppTextWeight.semibold,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [for (final perk in entry.perks) _PerkChip(perk: perk)],
        ),
      ],
    );
  }
}

class _PerkChip extends StatelessWidget {
  const _PerkChip({required this.perk});

  final BoostPerk perk;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final label = perk.count > 0
        ? '${AppStrings.t(perk.titleKey)} · ${perk.count}'
        : AppStrings.t(perk.titleKey);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: c.divider.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Text(label, style: AppTextStyle.caption(c.textPrimary)),
    );
  }
}

class _SheetHandle extends StatelessWidget {
  const _SheetHandle();

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Container(
        width: 36,
        height: 4,
        decoration: BoxDecoration(
          color: c.textTertiary.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(2),
        ),
      ),
    );
  }
}

class _ShareSheetRow extends StatelessWidget {
  const _ShareSheetRow({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final AppIconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return DesktopClickable(
      onTap: onTap,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        child: Row(
          children: [
            AppIcon(icon, size: 20, color: context.colors.action),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                AppStrings.t(label),
                style: AppTextStyle.body(c.textPrimary),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
