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
import 'package:navo/l10n/app_localizations.dart';

import '../chat/chat_picker_view.dart';
import '../components/app_icons.dart';
import '../components/auto_pagination_trigger.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/modern_ui.dart';
import '../components/navo_feedback.dart';
import '../components/photo_avatar.dart';
import '../components/share_text.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../giveaway/giveaway_admin_view.dart';
import '../giveaway/giveaway_service.dart' show canManageGiveaway;
import '../premium/premium_features_view.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';
import 'boost_models.dart';
import 'boost_registry.dart';
import 'my_boosts_view.dart';
import 'package:navo/app/navo_router.dart';

class ChatBoostView extends StatefulWidget {
  const ChatBoostView({
    super.key,
    required this.chatId,
    this.title,
    this.boostUrl,
    this.embedded = false,
    this.unlockCount = 0,
  });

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
  }) {
    return showFixedGlassSheet<void>(
      context: context,
      heightFraction: AppMetric.sheetMaxHeightFraction,
      useSafeArea: true,
      builder: (_) => ChatBoostView(
        chatId: chatId,
        title: title,
        embedded: true,
        unlockCount: unlockCount,
      ),
    );
  }

  @override
  State<ChatBoostView> createState() => _ChatBoostViewState();
}

class _ChatBoostViewState extends State<ChatBoostView> {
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
      mounted && TdClient.shared.isClientActiveForSlot(_slot, _clientId);
  Future<TdObject> _query(TdObject request) async {
    if (!_active) throw StateError('Account changed');
    final result = await TdClient.shared.queryTo(request, _clientId);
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
  String _boostOffset = '';
  bool _boostLoadingMore = false;
  bool _boostLoadMoreFailed = false;
  StreamSubscription<Map<String, dynamic>>? _sub;

  @override
  void initState() {
    super.initState();
    _slot = TdClient.shared.activeSlot;
    _clientId = TdClient.shared.requestClientId;
    _unlockCount = widget.unlockCount;
    _title = widget.title ?? '';
    _sub = TdClient.shared.subscribe().listen(_onUpdate);
    unawaited(_load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  void _onUpdate(Map<String, dynamic> update) {
    if (!_active) return;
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

  Future<void> _load({bool quiet = false}) async {
    if (!_active) return;
    final generation = ++_generation;
    if (!quiet) {
      setState(() {
        _loading = true;
        _error = null;
      });
    } else {
      setState(() => _refreshing = true);
    }
    try {
      final statusJson = await _query({
        '@type': 'getChatBoostStatus',
        'chat_id': widget.chatId,
      });
      TdObject slotsJson;
      try {
        slotsJson = await _query({'@type': 'getAvailableChatBoostSlots'});
      } on TdError catch (error) {
        if (!error.message.contains('PREMIUM_ACCOUNT_REQUIRED')) rethrow;
        slotsJson = const {'slots': <TdObject>[]};
      }
      final status = BoostStatus.fromJson(statusJson);
      final slots = [
        for (final s
            in slotsJson.objects('slots') ?? const <Map<String, dynamic>>[])
          BoostSlot.fromJson(s),
      ];

      var isAdmin = false, canPublish = false;
      var chatTitle = _title;
      TdFileRef? photo = _photo;
      var isChannel = _isChannel;
      try {
        final chat = await _query({
          '@type': 'getChat',
          'chat_id': widget.chatId,
        });
        chatTitle = chat.str('title') ?? chatTitle;
        photo = TDParse.smallPhoto(chat.obj('photo')) ?? photo;
        final type = chat.obj('type');
        if (type?.type == 'chatTypeSupergroup') {
          isChannel = type?.boolean('is_channel') ?? false;
          if (!_active || generation != _generation) return;
          _supergroupId = type?.int64('supergroup_id');
          if (_supergroupId != null) {
            final group = await _query({
              '@type': 'getSupergroup',
              'supergroup_id': _supergroupId,
            });
            final role = group.obj('status');
            isAdmin =
                role?.type == 'chatMemberStatusCreator' ||
                role?.type == 'chatMemberStatusAdministrator';
            canPublish = canManageGiveaway(isChannel, role);
          }
          if (!isChannel && _supergroupId != null) {
            final full = await _query({
              '@type': 'getSupergroupFullInfo',
              'supergroup_id': _supergroupId,
            });
            if (!_active || generation != _generation) return;
            _unlockCount =
                full.integer('unrestrict_boost_count') ?? _unlockCount;
          }
        }
      } catch (_) {}

      var perks = const <BoostLevelPerks>[];
      try {
        final features = await _query({
          '@type': 'getChatBoostFeatures',
          'is_channel': isChannel,
        });
        perks = parseBoostLevelPerks(
          features.objects('features') ?? const <Map<String, dynamic>>[],
        );
      } catch (_) {}

      var adminBoosts = const <ChatBoostEntry>[];
      var offset = '';
      if (isAdmin) {
        try {
          final boosts = await _query({
            '@type': 'getChatBoosts',
            'chat_id': widget.chatId,
            'only_gift_codes': false,
            'offset': '',
            'limit': 100,
          });
          adminBoosts = [
            for (final b
                in boosts.objects('boosts') ?? const <Map<String, dynamic>>[])
              ChatBoostEntry.fromJson(b),
          ];
          offset = boosts.str('next_offset') ?? '';
        } catch (_) {}
      }

      if (!_active || generation != _generation) return;
      {
        unawaited(
          BoostRegistry.shared.recordStatus(
            widget.chatId,
            status.appliedSlotIds.length,
          ),
        );
      }

      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final freeSlotIds = <int>{
        for (final slot in slots)
          if (!slot.inCooldown(now) &&
              slot.expirationDate > now &&
              slot.boostedChatId == 0)
            slot.slotId,
      };

      if (!mounted) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _error = null;
        final previousSlots = _slots;
        _status = status;
        _slots = slots;
        _title = chatTitle;
        _photo = photo;
        _isChannel = isChannel;
        _perks = perks;
        _adminBoosts = adminBoosts;
        _isAdmin = isAdmin;
        _canPublish = canPublish;
        _boostOffset = offset;
        if (quiet) {
          _selected.removeWhere(
            (id) => !slots.any(
              (s) =>
                  s.slotId == id &&
                  !s.inCooldown(now) &&
                  s.expirationDate > now &&
                  s.boostedChatId != widget.chatId &&
                  previousSlots.any(
                    (old) =>
                        old.slotId == id &&
                        old.boostedChatId == s.boostedChatId,
                  ),
            ),
          );
        } else {
          _selected
            ..clear()
            ..addAll(
              freeSlotIds.take(
                _unlockCount > 0
                    ? (_unlockCount - status.appliedSlotIds.length).clamp(0, 8)
                    : 1,
              ),
            );
        }
      });
    } catch (error) {
      if (!_active || generation != _generation) return;
      setState(() {
        _loading = false;
        _refreshing = false;
        _error = error is TdError ? error.message : error.toString();
      });
    }
  }

  String _screenTitle() => AppStrings.t(
    _isChannel ? AppStringKeys.boostTitle : AppStringKeys.boostGroupTitle,
  );

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) return _buildEmbedded(context);
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: _screenTitle(),
              trailing: _myBoostsTrailing(context),
            ),
            Expanded(child: _buildBody(context)),
          ],
        ),
      ),
    );
  }

  Widget _buildEmbedded(BuildContext context) {
    final c = context.colors;
    return Column(
      children: [
        const SizedBox(height: 10),
        const _SheetHandle(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 10, 10),
          child: Row(
            children: [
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
              _myBoostsTrailing(context),
              const SizedBox(width: 4),
              DesktopClickable(
                onTap: () => Navigator.of(context).maybePop(),
                borderRadius: BorderRadius.circular(AppRadius.control),
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: AppIcon(
                    HeroAppIcons.xmark,
                    size: 18,
                    color: c.textSecondary,
                  ),
                ),
              ),
            ],
          ),
        ),
        Divider(
          height: 1,
          thickness: 0.5,
          color: c.divider.withValues(alpha: 0.6),
        ),
        Expanded(child: _buildBody(context)),
      ],
    );
  }

  Widget _myBoostsTrailing(BuildContext context) {
    return DesktopClickable(
      onTap: _openMyBoosts,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Padding(
        padding: const EdgeInsets.only(left: AppSpacing.lg),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppStrings.t(AppStringKeys.boostMyTitle),
              style: AppTextStyle.body(context.colors.textSecondary),
            ),
            const SizedBox(width: 4),
            AppIcon(
              HeroAppIcons.next(context),
              size: 16,
              color: context.colors.textTertiary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Center(child: NavoBusyIndicator());
    }
    final error = _error;
    if (error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(
                HeroAppIcons.triangleExclamation,
                size: 36,
                color: context.colors.textTertiary,
              ),
              const SizedBox(height: 12),
              Text(
                error,
                textAlign: TextAlign.center,
                style: AppTextStyle.body(context.colors.textSecondary),
              ),
              const SizedBox(height: 16),
              GhostButton(
                label: AppStringKeys.summaryRetry,
                onPressed: () => unawaited(_load()),
              ),
            ],
          ),
        ),
      );
    }

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 40),
      children: [
        _buildHeader(context),
        _buildProgress(context),
        if (!_isChannel && _unlockCount > 0)
          ListTile(
            leading: const Icon(Icons.bolt_rounded),
            title: Text(AppStrings.t(AppStringKeys.boostToUnlock)),
            subtitle: Text(
              AppStrings.t(AppStringKeys.boostLeftToSend, {
                    'value1': _status!.appliedSlotIds.length,
                    'value2': (_unlockCount - _status!.appliedSlotIds.length)
                        .clamp(0, 8),
                  }) +
                  '\n' +
                  AppStrings.t(AppStringKeys.navoBoostReview),
            ),
          ),
        _buildSlots(context),
        _buildLink(context),
        _buildPerks(context),
        if (_isAdmin) _buildAdmin(context),
        if (_isAdmin &&
            (_boostOffset.isNotEmpty ||
                _boostLoadingMore ||
                _boostLoadMoreFailed))
          AutoPaginationTrigger(
            hasMore: _boostOffset.isNotEmpty,
            loading: _boostLoadingMore,
            failed: _boostLoadMoreFailed,
            pageKey: _boostOffset,
            onLoadMore: _loadMoreBoosts,
            onRetry: () => unawaited(_loadMoreBoosts()),
          ),
        if (_refreshing)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Center(
              child: SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation(
                    context.colors.textTertiary,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _loadMoreBoosts() async {
    if (_boostLoadingMore || _boostOffset.isEmpty) return;
    setState(() {
      _boostLoadingMore = true;
      _boostLoadMoreFailed = false;
    });
    try {
      final result = await _query({
        '@type': 'getChatBoosts',
        'chat_id': widget.chatId,
        'only_gift_codes': false,
        'offset': _boostOffset,
        'limit': 100,
      });
      final page = [
        for (final item
            in result.objects('boosts') ?? const <Map<String, dynamic>>[])
          ChatBoostEntry.fromJson(item),
      ];
      if (!mounted) return;
      setState(() {
        final known = {for (final boost in _adminBoosts) boost.id};
        final unique = [
          for (final boost in page)
            if (known.add(boost.id)) boost,
        ];
        _adminBoosts = [..._adminBoosts, ...unique];
        final nextOffset = result.str('next_offset') ?? '';
        _boostOffset = nextOffset == _boostOffset ? '' : nextOffset;
        _boostLoadingMore = false;
        _boostLoadMoreFailed = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _boostLoadingMore = false;
        _boostLoadMoreFailed = true;
      });
    }
  }

  Widget _buildHeader(BuildContext context) {
    final c = context.colors;
    final status = _status;
    final level = status?.level ?? 0;
    return glassCard(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Row(
          children: [
            PhotoAvatar(
              title: _title,
              photo: _photo,
              size: 54,
              square: !_isChannel,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    _title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.title(
                      c.textPrimary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Row(
                    children: [
                      _LevelBadge(level: level),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          AppStrings.t(AppStringKeys.boostCountOfTotal, {
                            'value1': '${status?.boostCount ?? 0}',
                          }),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.caption(c.textSecondary),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildProgress(BuildContext context) {
    final c = context.colors;
    final status = _status;
    if (status == null) return const SizedBox.shrink();
    final current = status.currentLevelBoostCount;
    final next = status.nextLevelBoostCount;
    final fraction = next > 0
        ? (current / next).clamp(0.0, 1.0).toDouble()
        : 1.0;
    final remaining = next - current;

    return glassCard(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              status.isMaxLevel
                  ? AppStrings.t(AppStringKeys.boostMaxLevel)
                  : AppStrings.t(AppStringKeys.boostProgressOf, {
                      'value1': '$current',
                      'value2': '$next',
                    }),
              style: AppTextStyle.body(
                c.textPrimary,
                weight: AppTextWeight.semibold,
              ),
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: fraction,
                minHeight: 8,
                backgroundColor: c.divider,
                valueColor: AlwaysStoppedAnimation(context.colors.action),
              ),
            ),
            if (!status.isMaxLevel) ...[
              const SizedBox(height: 8),
              Text(
                AppStrings.t(AppStringKeys.boostToNextLevel, {
                  'value1': '$remaining',
                  'value2': '${status.level + 1}',
                }),
                style: AppTextStyle.caption(c.textSecondary),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSlots(BuildContext context) {
    final c = context.colors;
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;

    return glassCard(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    AppStrings.t(AppStringKeys.boostYourBoosts),
                    style: AppTextStyle.body(
                      c.textPrimary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
                if (_slots.isNotEmpty)
                  Text(
                    AppStrings.t(AppStringKeys.boostSelectHint),
                    style: AppTextStyle.caption(c.textSecondary),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (_slots.isEmpty)
              _buildNoSlots(context)
            else ...[
              for (final slot in _slots)
                _SlotTile(
                  slot: slot,
                  chatId: widget.chatId,
                  now: now,
                  selected: _selected.contains(slot.slotId),
                  enabled: !_applying,
                  onChanged: (selected) {
                    if (slot.inCooldown(now) ||
                        slot.boostedChatId == widget.chatId) {
                      return;
                    }
                    setState(() {
                      if (selected) {
                        _selected.add(slot.slotId);
                      } else {
                        _selected.remove(slot.slotId);
                      }
                    });
                  },
                ),
              const SizedBox(height: 14),
              PrimaryButton(
                label: _applying
                    ? AppStringKeys.boostApplying
                    : AppStringKeys.boostApply,
                expanded: true,
                enabled: !_applying && _selected.isNotEmpty,
                onPressed: () => unawaited(_applyBoost()),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildNoSlots(BuildContext context) {
    final c = context.colors;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          AppStrings.t(AppStringKeys.boostNoSlots),
          style: AppTextStyle.body(c.textSecondary),
        ),
        const SizedBox(height: 14),
        PrimaryButton(
          label: AppStringKeys.premiumTitle,
          expanded: true,
          onPressed: () {
            NavoRouter.pushPage<void>(context, const PremiumFeaturesView());
          },
        ),
      ],
    );
  }

  Widget _buildLink(BuildContext context) {
    final c = context.colors;
    final url = _status?.boostUrl ?? widget.boostUrl ?? '';
    if (url.isEmpty) return const SizedBox.shrink();
    return glassCard(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t(AppStringKeys.boostLinkSection),
              style: AppTextStyle.body(
                c.textPrimary,
                weight: AppTextWeight.semibold,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              AppStrings.t(
                _isChannel
                    ? AppStringKeys.boostLinkHint
                    : AppStringKeys.boostGroupLinkHint,
              ),
              style: AppTextStyle.caption(c.textSecondary),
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
                const SizedBox(width: 10),
                Expanded(
                  child: _LinkAction(
                    icon: HeroAppIcons.share,
                    label: AppStringKeys.boostShareLink,
                    onTap: () => unawaited(_shareLink(url)),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPerks(BuildContext context) {
    final c = context.colors;
    if (_perks.isEmpty) return const SizedBox.shrink();
    return glassCard(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t(
                _isChannel
                    ? AppStringKeys.boostPerksTitle
                    : AppStringKeys.boostGroupPerksTitle,
              ),
              style: AppTextStyle.body(
                c.textPrimary,
                weight: AppTextWeight.semibold,
              ),
            ),
            const SizedBox(height: 10),
            for (var i = 0; i < _perks.length; i++) ...[
              _PerkLevelRow(entry: _perks[i]),
              if (i != _perks.length - 1) const SizedBox(height: 12),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildAdmin(BuildContext context) {
    final c = context.colors;
    final status = _status;
    if (status == null) return const SizedBox.shrink();
    final showStats =
        status.premiumMemberCount > 0 || status.prepaidGiveawayCount > 0;
    return glassCard(
      margin: const EdgeInsets.only(bottom: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t(AppStringKeys.boostAdminTitle),
              style: AppTextStyle.body(
                c.textPrimary,
                weight: AppTextWeight.semibold,
              ),
            ),
            if (_canPublish)
              TextButton.icon(
                onPressed: () async {
                  if (!_active) return;
                  await openGiveawayAdmin(
                    context,
                    widget.chatId,
                    expectedClientId: _clientId,
                  );
                  if (mounted) await _load(quiet: true);
                },
                icon: const Icon(Icons.card_giftcard_rounded),
                label: Text(AppStrings.t(AppStringKeys.navoCreateGiveaway)),
              ),
            if (showStats) ...[
              const SizedBox(height: 10),
              _AdminStatRow(
                icon: HeroAppIcons.solidStar,
                title: AppStrings.t(AppStringKeys.boostPremiumMembers),
                value:
                    '${status.premiumMemberCount} · ${AppStrings.t(AppStringKeys.boostPremiumPercent, {'value1': '${status.premiumMemberPercentage.round()}'})}',
              ),
              if (status.prepaidGiveawayCount > 0) ...[
                const SizedBox(height: 4),
                _AdminStatRow(
                  icon: HeroAppIcons.heart,
                  title: AppStrings.t(AppStringKeys.boostPrepaidGiveaways),
                  value: '${status.prepaidGiveawayCount}',
                ),
              ],
            ],
            if (_adminBoosts.isNotEmpty) ...[
              const SizedBox(height: 12),
              for (final boost in _adminBoosts) ...[
                _AdminBoostRow(boost: boost),
                if (boost != _adminBoosts.last)
                  Divider(
                    height: 1,
                    thickness: 0.5,
                    indent: 34,
                    color: c.divider.withValues(alpha: 0.6),
                  ),
              ],
            ],
            if (!showStats && _adminBoosts.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  AppStrings.t(AppStringKeys.boostNoBoostsYet),
                  style: AppTextStyle.body(c.textSecondary),
                ),
              ),
          ],
        ),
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
      if (_active && slots is List) {
        await BoostRegistry.shared.recordStatus(id, slots.length);
      }
    } catch (_) {
      // The account may no longer have access to the previous chat.
    }
  }

  Future<void> _applyBoost() async {
    if (!_active || _applying || _refreshing) return;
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
        query: _query,
        current: () =>
            _active &&
            generation == _generation &&
            _selected.length == slotIds.length &&
            slotIds.every(_selected.contains),
        confirmTransfer: () => confirmDialog(
          context,
          title: AppStringKeys.boostMoveConfirmTitle,
          message: AppStringKeys.boostMoveConfirmMessage,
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
      var expiration = 0;
      for (final s in updatedSlots) {
        if (s.boostedChatId == widget.chatId && s.expirationDate > expiration) {
          expiration = s.expirationDate;
        }
      }
      final applied = updatedSlots
          .where((s) => s.boostedChatId == widget.chatId)
          .toList();
      if (!slotIds.every((id) => applied.any((s) => s.slotId == id))) {
        throw StateError('Incomplete boost result');
      }
      await BoostRegistry.shared.recordApplied(
        chatId: widget.chatId,
        boostCount: applied.length,
        expirationDate: expiration,
      );
      if (!mounted || !_active) return;
      for (final source in previousChats) {
        unawaited(_refreshPreviousChat(source));
      }
      setState(_selected.clear);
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
    await Clipboard.setData(ClipboardData(text: url));
    if (mounted) showToast(context, AppStringKeys.topicPostContentCopied);
  }

  Future<void> _shareLink(String url) async {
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
    if (action == null || !mounted) return;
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

  void _openMyBoosts() {
    NavoRouter.pushPage<void>(context, const MyBoostsView());
  }
}

class _LevelBadge extends StatelessWidget {
  const _LevelBadge({required this.level});

  final int level;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: context.colors.action,
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          AppIcon(HeroAppIcons.flash, size: 12, color: context.colors.onAction),
          const SizedBox(width: 4),
          Text(
            AppStrings.t(AppStringKeys.boostLevelBadge, {'value1': '$level'}),
            style: AppTextStyle.footnote(
              context.colors.onAction,
              weight: AppTextWeight.semibold,
            ),
          ),
        ],
      ),
    );
  }
}

class _SlotTile extends StatelessWidget {
  const _SlotTile({
    required this.slot,
    required this.chatId,
    required this.now,
    required this.selected,
    required this.enabled,
    required this.onChanged,
  });

  final BoostSlot slot;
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
    final selectable = enabled && !boostingHere && !cooldown;

    final String statusText;
    if (boostingHere) {
      statusText = AppStrings.t(AppStringKeys.boostSlotBoostingThisChat);
    } else if (cooldown) {
      statusText = AppStrings.t(AppStringKeys.boostSlotCooldown, {
        'value1': DateText.separatorLabel(slot.cooldownUntilDate),
      });
    } else if (slot.boostedChatId != 0) {
      statusText = AppStrings.t(AppStringKeys.boostSlotBoostingOther);
    } else {
      statusText = AppStrings.t(AppStringKeys.boostSlotFree);
    }
    final expiry = slot.expirationDate > 0
        ? ' · ${AppStrings.t(AppStringKeys.boostSlotExpires, {'value1': DateText.separatorLabel(slot.expirationDate)})}'
        : '';

    return InkWell(
      onTap: selectable ? () => onChanged(!selected) : null,
      borderRadius: DesktopRowStyle.borderRadius,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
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
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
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
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: c.divider.withValues(alpha: 0.35),
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            AppIcon(icon, size: 18, color: context.colors.action),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                AppStrings.t(label),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.body(
                  c.textPrimary,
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
  const _PerkLevelRow({required this.entry});

  final BoostLevelPerks entry;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          AppStrings.t(AppStringKeys.boostLevelBadge, {
            'value1': '${entry.level}',
          }),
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

class _AdminStatRow extends StatelessWidget {
  const _AdminStatRow({
    required this.icon,
    required this.title,
    required this.value,
  });

  final AppIconData icon;
  final String title;
  final String value;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          AppIcon(icon, size: 20, color: context.colors.action),
          const SizedBox(width: 12),
          Expanded(child: Text(title, style: AppTextStyle.body(c.textPrimary))),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              style: AppTextStyle.caption(c.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _AdminBoostRow extends StatelessWidget {
  const _AdminBoostRow({required this.boost});

  final ChatBoostEntry boost;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final label = boost.isGiveaway
        ? AppStrings.t(AppStringKeys.boostSourceGiveaway)
        : boost.isGiftCode
        ? AppStrings.t(AppStringKeys.boostSourceGiftCode)
        : AppStrings.t(AppStringKeys.boostSourcePremium);
    final icon = boost.isGiveaway
        ? HeroAppIcons.towerBroadcast
        : boost.isGiftCode
        ? HeroAppIcons.heart
        : HeroAppIcons.solidStar;
    final count = boost.count > 1 ? ' · ${boost.count}' : '';
    final expiry = boost.expirationDate > 0
        ? ' · ${AppStrings.t(AppStringKeys.boostExpiresOn, {'value1': DateText.separatorLabel(boost.expirationDate)})}'
        : '';
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 9),
      child: Row(
        children: [
          AppIcon(icon, size: 18, color: c.textSecondary),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              label + count,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.body(c.textPrimary),
            ),
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              expiry,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.caption(c.textSecondary),
            ),
          ),
        ],
      ),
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
            Text(AppStrings.t(label), style: AppTextStyle.body(c.textPrimary)),
          ],
        ),
      ),
    );
  }
}
