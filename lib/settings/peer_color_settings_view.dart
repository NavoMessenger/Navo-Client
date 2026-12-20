//
//  peer_color_settings_view.dart
//
//  Official Profile | Name color settings: server accent colors, logo pickers,
//  Use Gift (wear owned collectibles), Apply via TDLib (Premium).
//

import 'package:navo/components/page_layout.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../chat/custom_emoji.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/navo_feedback.dart';
import '../components/navo_glass_components.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../components/auto_pagination_trigger.dart';
import '../components/viewport_visibility.dart';
import '../gift/collectible_gift_card.dart';
import '../gift/gift_models.dart';
import '../gift/gift_sticker_view.dart';
import '../gift/gift_wear.dart';
import '../premium/accent_colors_store.dart';
import '../premium/premium_status.dart';
import '../premium/profile_accent_colors_store.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'accent_color_picker_view.dart';

enum PeerColorTab { profile, name }

class PeerColorSettingsView extends StatefulWidget {
  const PeerColorSettingsView({
    super.key,
    this.initialTab = PeerColorTab.profile,
    this.initialNameColorId = 0,
    this.initialProfileColorId = -1,
    this.initialNameEmojiId = 0,
    this.initialProfileEmojiId = 0,
    this.displayName = '',
    this.photo,
  });

  final PeerColorTab initialTab;
  final int initialNameColorId;
  final int initialProfileColorId;
  final int initialNameEmojiId;
  final int initialProfileEmojiId;
  final String displayName;
  final TdFileRef? photo;

  @override
  State<PeerColorSettingsView> createState() => _PeerColorSettingsViewState();
}

class _PeerColorSettingsViewState extends State<PeerColorSettingsView>
    with SingleTickerProviderStateMixin {
  late final TabController _tabs;
  late int _nameColorId;
  late int _profileColorId;
  late int _nameEmojiId;
  late int _profileEmojiId;

  List<CollectibleGiftCardData> _ownedGifts = const [];
  List<_CatalogCollection> _catalog = const [];
  int _giftCategory = 0;
  bool _giftsLoading = true;
  int _meUserId = 0;
  String _ownedOffset = '';
  bool _ownedHasMore = false;
  bool _ownedLoadingMore = false;
  bool _ownedLoadMoreFailed = false;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(
      length: 2,
      vsync: this,
      initialIndex: widget.initialTab == PeerColorTab.name ? 1 : 0,
    );
    _nameColorId = widget.initialNameColorId;
    _profileColorId = widget.initialProfileColorId;
    _nameEmojiId = widget.initialNameEmojiId;
    _profileEmojiId = widget.initialProfileEmojiId;
    unawaited(AccentColorsStore.shared.ensureStarted());
    unawaited(ProfileAccentColorsStore.shared.ensureStarted());
    unawaited(_loadGifts());
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _loadGifts() async {
    try {
      final meFuture = TdClient.shared.query({'@type': 'getMe'});
      final catalogFuture = TdClient.shared.query({
        '@type': 'getAvailableGifts',
      });
      final me = await meFuture;
      final uid = me.int64('id') ?? 0;
      _meUserId = uid;
      final ownedRes = await TdClient.shared.query({
        '@type': 'getReceivedGifts',
        'business_connection_id': '',
        'owner_id': {'@type': 'messageSenderUser', 'user_id': uid},
        'collection_id': 0,
        'exclude_unsaved': false,
        'exclude_saved': false,
        'exclude_unlimited': false,
        'exclude_upgradable': false,
        'exclude_non_upgradable': false,
        'exclude_upgraded': false,
        'exclude_without_colors': false,
        'exclude_hosted': false,
        'sort_by_price': false,
        'offset': '',
        'limit': 100,
      });

      final owned = <CollectibleGiftCardData>[];
      for (final raw
          in ownedRes.objects('gifts') ?? const <Map<String, dynamic>>[]) {
        final g = GiftParse.receivedGift(raw);
        if (g == null || !g.isUpgraded || g.upgradedGiftName.isEmpty) continue;
        owned.add(
          CollectibleGiftCardData(
            name: g.upgradedGiftName,
            title: g.upgradedGiftTitle.isNotEmpty
                ? g.upgradedGiftTitle
                : g.upgradedGiftName,
            number: g.upgradedGiftNumber,
            modelCustomEmojiId: g.modelCustomEmojiId,
            modelSticker: g.sticker,
            starCount: g.sellStarCount,
            owned: true,
          ),
        );
      }

      final catalog = <_CatalogCollection>[];
      try {
        final available = await catalogFuture;
        for (final raw
            in available.objects('gifts') ?? const <Map<String, dynamic>>[]) {
          final gift = GiftParse.availableGift(raw);
          if (gift == null) continue;
          if (!gift.hasColors && gift.upgradeStarCount <= 0) continue;
          catalog.add(
            _CatalogCollection(giftId: gift.id, sticker: gift.sticker),
          );
        }
      } catch (_) {}

      final nextOwned = ownedRes.str('next_offset') ?? '';
      if (!mounted) return;
      setState(() {
        _ownedGifts = owned;
        _ownedOffset = nextOwned;
        _ownedHasMore = nextOwned.isNotEmpty;
        _catalog = catalog;
        _giftsLoading = false;
      });
      unawaited(_enrichOwnedGifts());
      unawaited(_prefetchCatalogTitles());
    } catch (_) {
      if (!mounted) return;
      setState(() => _giftsLoading = false);
    }
  }

  /// 滚动到底自动加载下一页“我的礼物”（getReceivedGifts offset 分页）。
  Future<void> _loadMoreOwned() async {
    if (_ownedLoadingMore || !_ownedHasMore || _giftsLoading) return;
    setState(() {
      _ownedLoadingMore = true;
      _ownedLoadMoreFailed = false;
    });
    try {
      final raw = await TdClient.shared.query({
        '@type': 'getReceivedGifts',
        'business_connection_id': '',
        'owner_id': {'@type': 'messageSenderUser', 'user_id': _meUserId},
        'collection_id': 0,
        'exclude_unsaved': false,
        'exclude_saved': false,
        'exclude_unlimited': false,
        'exclude_upgradable': false,
        'exclude_non_upgradable': false,
        'exclude_upgraded': false,
        'exclude_without_colors': false,
        'exclude_hosted': false,
        'sort_by_price': false,
        'offset': _ownedOffset,
        'limit': 100,
      });
      final parsed = <CollectibleGiftCardData>[];
      for (final item
          in raw.objects('gifts') ?? const <Map<String, dynamic>>[]) {
        final g = GiftParse.receivedGift(item);
        if (g == null || !g.isUpgraded || g.upgradedGiftName.isEmpty) continue;
        parsed.add(
          CollectibleGiftCardData(
            name: g.upgradedGiftName,
            title: g.upgradedGiftTitle.isNotEmpty
                ? g.upgradedGiftTitle
                : g.upgradedGiftName,
            number: g.upgradedGiftNumber,
            modelCustomEmojiId: g.modelCustomEmojiId,
            modelSticker: g.sticker,
            starCount: g.sellStarCount,
            owned: true,
          ),
        );
      }
      final next = raw.str('next_offset') ?? '';
      if (!mounted) return;
      setState(() {
        final known = {
          for (final gift in _ownedGifts) '${gift.name}:${gift.number}',
        };
        final unique = [
          for (final gift in parsed)
            if (known.add('${gift.name}:${gift.number}')) gift,
        ];
        _ownedGifts = [..._ownedGifts, ...unique];
        _ownedHasMore = next.isNotEmpty && next != _ownedOffset;
        _ownedOffset = next;
        _ownedLoadingMore = false;
        _ownedLoadMoreFailed = false;
      });
      unawaited(_enrichOwnedGifts());
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _ownedLoadingMore = false;
        _ownedLoadMoreFailed = true;
      });
    }
  }

  Future<void> _enrichOwnedGifts() async {
    const batch = 6;
    for (var start = 0; start < _ownedGifts.length; start += batch) {
      if (!mounted) return;
      final end = (start + batch).clamp(0, _ownedGifts.length);
      final futures = <Future<(int, CollectibleGiftCardData?)>>[];
      for (var i = start; i < end; i++) {
        final tile = _ownedGifts[i];
        if (tile.centerColor != null && tile.gift != null) continue;
        futures.add(() async {
          try {
            final raw = await fetchUpgradedGiftByName(tile.name);
            if (raw == null) return (i, null);
            return (i, tile.enrichFromGift(raw));
          } catch (_) {
            return (i, null);
          }
        }());
      }
      final results = await Future.wait(futures);
      if (!mounted || results.isEmpty) continue;
      setState(() {
        final next = List<CollectibleGiftCardData>.from(_ownedGifts);
        for (final (i, enriched) in results) {
          if (enriched != null) next[i] = enriched;
        }
        _ownedGifts = next;
      });
    }
  }

  Future<void> _prefetchCatalogTitles() async {
    const batch = 4;
    for (var start = 0; start < _catalog.length; start += batch) {
      if (!mounted) return;
      final end = (start + batch).clamp(0, _catalog.length);
      await Future.wait([
        for (var i = start; i < end; i++) _fetchCatalogTitle(i),
      ]);
    }
  }

  Future<void> _fetchCatalogTitle(int index) async {
    if (index < 0 || index >= _catalog.length) return;
    final col = _catalog[index];
    if (col.title.isNotEmpty) return;
    try {
      final res = await TdClient.shared.query({
        '@type': 'searchGiftsForResale',
        'gift_id': col.giftId,
        'order': {'@type': 'giftForResaleOrderPrice'},
        'for_crafting': false,
        'for_stars': true,
        'attributes': <Map<String, dynamic>>[],
        'offset': '',
        'limit': 1,
      });
      final list = res.objects('gifts') ?? const <Map<String, dynamic>>[];
      if (list.isEmpty) return;
      final gift = list.first.obj('gift') ?? list.first;
      final title = gift.str('title')?.trim() ?? '';
      if (title.isEmpty || !mounted) return;
      setState(() => col.title = title);
    } catch (_) {}
  }

  Future<void> _selectGiftCategory(int index) async {
    if (_giftCategory == index && (index == 0 || _catalog[index - 1].loaded)) {
      return;
    }
    setState(() => _giftCategory = index);
    if (index > 0) await _ensureCatalogLoaded(index - 1);
  }

  Future<void> _ensureCatalogLoaded(int catalogIndex) async {
    if (catalogIndex < 0 || catalogIndex >= _catalog.length) return;
    final col = _catalog[catalogIndex];
    if (col.loaded || col.loading) return;
    setState(() => col.loading = true);
    try {
      final res = await TdClient.shared.query({
        '@type': 'searchGiftsForResale',
        'gift_id': col.giftId,
        'order': {'@type': 'giftForResaleOrderPrice'},
        'for_crafting': false,
        'for_stars': true,
        'attributes': <Map<String, dynamic>>[],
        'offset': '',
        'limit': 36,
      });
      final samples = <CollectibleGiftCardData>[];
      for (final raw
          in res.objects('gifts') ?? const <Map<String, dynamic>>[]) {
        final gift = raw.obj('gift') ?? raw;
        final owned = (raw.str('received_gift_id') ?? '').isNotEmpty;
        final parsed = CollectibleGiftCardData.fromUpgradedGift(
          gift,
          owned: owned,
        );
        if (parsed != null) samples.add(parsed);
      }
      if (samples.isNotEmpty && col.title.isEmpty) {
        col.title = samples.first.title;
      }
      col.samples = samples;
      col.loaded = true;
    } catch (_) {
      col.loaded = true;
    }
    if (!mounted) return;
    setState(() => col.loading = false);
  }

  Color _nameSwatchColor(int id) {
    if (id >= 0 && id < kAccentColors.length) return kAccentColors[id];
    return AccentColorsStore.shared[id]?.primary ?? AppTheme.brand;
  }

  Color? _profileSwatchColor(int id) {
    if (id < 0) return null;
    if (id < kAccentColors.length) return kAccentColors[id];
    return ProfileAccentColorsStore.shared[id]?.primary ??
        AccentColorsStore.shared[id]?.primary ??
        AppTheme.brand;
  }

  List<(int, List<Color>)> _profileSwatches() {
    final out = <(int, List<Color>)>[];
    for (var i = 0; i < kAccentColors.length; i++) {
      out.add((i, [kAccentColors[i]]));
    }
    for (final info in ProfileAccentColorsStore.shared.sorted) {
      if (info.id < kAccentColors.length) continue;
      out.add((info.id, info.colors));
    }
    for (final info in AccentColorsStore.shared.sorted) {
      if (info.id < kAccentColors.length) continue;
      if (out.any((e) => e.$1 == info.id)) continue;
      out.add((info.id, info.colors));
    }
    return out;
  }

  List<(int, List<Color>)> _nameSwatches() {
    final out = <(int, List<Color>)>[];
    for (var i = 0; i < kAccentColors.length; i++) {
      out.add((i, [kAccentColors[i]]));
    }
    for (final info in AccentColorsStore.shared.sorted) {
      if (info.id < kAccentColors.length) continue;
      out.add((info.id, info.colors));
    }
    return out;
  }

  Future<void> _apply() async {
    if (!PremiumStatus.shared.isPremium) {
      showToast(
        context,
        AppStrings.t(AppStringKeys.editProfileColorPremiumRequired),
      );
      return;
    }
    final isName = _tabs.index == 1;
    try {
      if (isName) {
        await TdClient.shared.query({
          '@type': 'setAccentColor',
          'accent_color_id': _nameColorId,
          'background_custom_emoji_id': _nameEmojiId,
        });
      } else {
        await TdClient.shared.query({
          '@type': 'setProfileAccentColor',
          'profile_accent_color_id': _profileColorId,
          'profile_background_custom_emoji_id': _profileEmojiId,
        });
      }
      if (!mounted) return;
      Navigator.of(context).pop(
        PeerColorSettingsResult(
          nameColorId: _nameColorId,
          profileColorId: _profileColorId,
          nameEmojiId: _nameEmojiId,
          profileEmojiId: _profileEmojiId,
        ),
      );
    } catch (e) {
      if (!mounted) return;
      showToast(context, e.toString());
    }
  }

  Future<void> _pickEmoji({required bool forProfile}) async {
    final ids = await _loadCustomEmojiIds();
    if (!mounted) return;
    final picked = await showGlassSheet<int>(
      context: context,
      scrollMode: OverlayScrollMode.content,
      builder: (ctx) {
        final c = ctx.colors;
        return SafeArea(
          child: SizedBox(
            height: MediaQuery.of(ctx).size.height * 0.5,
            child: Column(
              children: [
                ListTile(
                  shape: DesktopRowStyle.shape,
                  title: Text(AppStrings.t(AppStringKeys.peerColorNotSelected)),
                  onTap: () => Navigator.pop(ctx, 0),
                ),
                const Divider(height: 1),
                Expanded(
                  child: ids.isEmpty
                      ? Center(
                          child: Text(
                            AppStrings.t(
                              AppStringKeys.emojiStatusNoAvailableStatuses,
                            ),
                            style: AppTextStyle.body(c.textSecondary),
                          ),
                        )
                      : GridView.builder(
                          padding: const EdgeInsets.all(12),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: 6,
                                mainAxisSpacing: 8,
                                crossAxisSpacing: 8,
                              ),
                          itemCount: ids.length,
                          itemBuilder: (_, i) {
                            final id = ids[i];
                            return GestureDetector(
                              onTap: () => Navigator.pop(ctx, id),
                              child: CustomEmojiView(id: id, size: 36),
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
    if (picked == null || !mounted) return;
    setState(() {
      if (forProfile) {
        _profileEmojiId = picked;
      } else {
        _nameEmojiId = picked;
      }
    });
  }

  Future<List<int>> _loadCustomEmojiIds() async {
    final ids = <int>[];
    try {
      final res = await TdClient.shared.query({
        '@type': 'getInstalledStickerSets',
        'sticker_type': {'@type': 'stickerTypeCustomEmoji'},
      });
      final setIds = [
        for (final set in res.objects('sets') ?? const <Map<String, dynamic>>[])
          if (set.int64('id') case final id?) id,
      ];
      for (final setId in setIds.take(3)) {
        try {
          final set = await TdClient.shared.query({
            '@type': 'getStickerSet',
            'set_id': setId,
          });
          for (final s
              in set.objects('stickers') ?? const <Map<String, dynamic>>[]) {
            final id = s.obj('full_type')?.int64('custom_emoji_id') ?? 0;
            if (id != 0) ids.add(id);
          }
        } catch (_) {}
        if (ids.length > 48) break;
      }
    } catch (_) {}
    if (ids.isEmpty) {
      try {
        final res = await TdClient.shared.query({
          '@type': 'getDefaultEmojiStatuses',
        });
        for (final s
            in res.objects('emoji_statuses') ??
                const <Map<String, dynamic>>[]) {
          final id =
              s.obj('type')?.int64('custom_emoji_id') ??
              s.int64('custom_emoji_id') ??
              0;
          if (id != 0) ids.add(id);
        }
        for (final id in res.int64Array('custom_emoji_ids') ?? const <int>[]) {
          if (id != 0) ids.add(id);
        }
      } catch (_) {}
    }
    return ids.toSet().take(72).toList();
  }

  Future<void> _onGiftTile(CollectibleGiftCardData tile) async {
    if (!tile.owned) {
      showToast(context, AppStrings.t(AppStringKeys.peerColorBrowseGifts));
      return;
    }
    try {
      var raw = tile.gift;
      raw ??= await fetchUpgradedGiftByName(tile.name);
      if (raw == null) {
        if (mounted) {
          showToast(context, AppStrings.t(AppStringKeys.editProfileSaveFailed));
        }
        return;
      }
      await wearUpgradedGiftStatus(raw);
      if (!mounted) return;
      showToast(context, AppStrings.t(AppStringKeys.giftWearSuccess));
    } catch (e) {
      if (!mounted) return;
      showToast(context, e.toString());
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    context.watch<AccentColorsStore>();
    context.watch<ProfileAccentColorsStore>();
    final isPremium = context.watch<PremiumStatus>().isPremium;
    final name = widget.displayName.isEmpty
        ? AppStrings.t(AppStringKeys.editProfileTitle)
        : widget.displayName;

    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            NavHeader(
              title: AppStrings.t(AppStringKeys.peerColorTitle),
              trailing: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _apply,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Text(
                    AppStrings.t(AppStringKeys.peerColorApply),
                    style: AppTextStyle.bodyLarge(
                      isPremium ? context.colors.action : c.textTertiary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
              ),
            ),
            if (!isPremium)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Text(
                  AppStrings.t(AppStringKeys.editProfileColorPremiumRequired),
                  style: AppTextStyle.footnote(c.textSecondary),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: c.searchFill,
                  borderRadius: BorderRadius.circular(AppRadius.control),
                ),
                child: NavoGlassTabBar(
                  controller: _tabs,
                  onTap: (_) => setState(() {}),
                  tabs: [
                    NavoGlassTab(
                      label: AppStrings.t(AppStringKeys.peerColorTabProfile),
                    ),
                    NavoGlassTab(
                      label: AppStrings.t(AppStringKeys.peerColorTabName),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: NavoPageContent(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                  children: [
                    if (_tabs.index == 0)
                      _profilePreview(name)
                    else
                      _namePreview(name),
                    const SizedBox(height: 14),
                    glassCard(
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Wrap(
                          spacing: 14,
                          runSpacing: 14,
                          children: [
                            if (_tabs.index == 0)
                              _colorDot(
                                id: -1,
                                colors: const [],
                                selected: _profileColorId < 0,
                                onTap: () => setState(() {
                                  _profileColorId = -1;
                                }),
                                empty: true,
                              ),
                            for (final e
                                in _tabs.index == 0
                                    ? _profileSwatches()
                                    : _nameSwatches())
                              _colorDot(
                                id: e.$1,
                                colors: e.$2,
                                selected: _tabs.index == 0
                                    ? _profileColorId == e.$1
                                    : _nameColorId == e.$1,
                                onTap: () => setState(() {
                                  if (_tabs.index == 0) {
                                    _profileColorId = e.$1;
                                  } else {
                                    _nameColorId = e.$1;
                                  }
                                }),
                              ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    _iconRow(
                      title: AppStrings.t(
                        _tabs.index == 0
                            ? AppStringKeys.peerColorProfileIcon
                            : AppStringKeys.peerColorReplyIcon,
                      ),
                      valueId: _tabs.index == 0
                          ? _profileEmojiId
                          : _nameEmojiId,
                      onTap: () => _pickEmoji(forProfile: _tabs.index == 0),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 8, 4, 14),
                      child: Text(
                        AppStrings.t(
                          _tabs.index == 0
                              ? AppStringKeys.peerColorProfileIconHint
                              : AppStringKeys.peerColorReplyIconHint,
                        ),
                        style: AppTextStyle.footnote(
                          c.textTertiary,
                        ).copyWith(height: 1.35),
                      ),
                    ),
                    _giftSection(),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _profilePreview(String name) {
    final c = context.colors;
    final color = _profileSwatchColor(_profileColorId);
    final foreground = readableForeground(color ?? c.groupedBackground);
    final bg = color != null
        ? ColoredBox(color: color)
        : ColoredBox(color: c.groupedBackground);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: SizedBox(
        height: 168,
        child: Stack(
          fit: StackFit.expand,
          children: [
            bg,
            if (_profileEmojiId != 0)
              Positioned.fill(
                child: IgnorePointer(
                  child: Opacity(
                    opacity: 0.22,
                    child: ColorFiltered(
                      colorFilter: ColorFilter.mode(
                        foreground.withValues(alpha: 0.9),
                        BlendMode.srcIn,
                      ),
                      child: Align(
                        alignment: Alignment.center,
                        child: CustomEmojiView(id: _profileEmojiId, size: 48),
                      ),
                    ),
                  ),
                ),
              ),
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  PhotoAvatar(title: name, photo: widget.photo, size: 72),
                  const SizedBox(height: 8),
                  Text(
                    name,
                    style: AppTextStyle.title(
                      foreground,
                      weight: AppTextWeight.bold,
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

  Widget _namePreview(String name) {
    final c = context.colors;
    final accent = _nameSwatchColor(_nameColorId);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: ColoredBox(
        color: c.searchFill,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Align(
            alignment: Alignment.centerLeft,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: glassSurface(
                semantic: GlassSemantic.card,
                enableBlur: false,
                borderRadius: BorderRadius.circular(AppRadius.control),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        style: AppTextStyle.callout(
                          accent,
                          weight: AppTextWeight.semibold,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.only(left: 8),
                        decoration: BoxDecoration(
                          border: Border(
                            left: BorderSide(color: accent, width: 2.5),
                          ),
                        ),
                        child: Text(
                          AppStrings.t(AppStringKeys.peerColorNamePreviewBody),
                          style: AppTextStyle.callout(
                            c.textPrimary,
                          ).copyWith(height: 1.35),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _colorDot({
    required int id,
    required List<Color> colors,
    required bool selected,
    required VoidCallback onTap,
    bool empty = false,
  }) {
    final primary = colors.isNotEmpty ? colors.first : null;
    final secondary = colors.length > 1 ? colors[1] : primary;
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: AppMotion.duration(
          context,
          const Duration(milliseconds: 120),
        ),
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: empty || primary == null
              ? null
              : (secondary != null && secondary != primary
                    ? LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [primary, secondary],
                      )
                    : null),
          color: empty ? Colors.transparent : primary,
          border: Border.all(
            color: selected
                ? Colors.white
                : (empty ? context.colors.textTertiary : Colors.transparent),
            width: selected ? 3 : 1.2,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: (primary ?? AppTheme.brand).withValues(alpha: 0.45),
                    blurRadius: 8,
                  ),
                ]
              : null,
        ),
        child: empty
            ? AppIcon(
                HeroAppIcons.ban,
                size: 16,
                color: context.colors.textTertiary,
              )
            : (selected
                  ? Icon(
                      NavoGlyph.check,
                      color: readableForeground(primary ?? AppTheme.brand),
                      size: 18,
                    )
                  : null),
      ),
    );
  }

  Widget _iconRow({
    required String title,
    required int valueId,
    required VoidCallback onTap,
  }) {
    final c = context.colors;
    return glassCard(
      child: ListTile(
        shape: DesktopRowStyle.shape,
        onTap: onTap,
        title: Text(title, style: AppTextStyle.bodyLarge(c.textPrimary)),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (valueId != 0)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: CustomEmojiView(id: valueId, size: 22),
              )
            else
              Text(
                AppStrings.t(AppStringKeys.peerColorNotSelected),
                style: AppTextStyle.body(c.textTertiary),
              ),
            AppIcon(
              HeroAppIcons.next(context),
              size: 14,
              color: c.textTertiary,
            ),
          ],
        ),
      ),
    );
  }

  Widget _giftSection() {
    final c = context.colors;
    final isProfile = _tabs.index == 0;
    final tiles = _giftCategory == 0
        ? _ownedGifts
        : (_giftCategory - 1 < _catalog.length
              ? _catalog[_giftCategory - 1].samples
              : const <CollectibleGiftCardData>[]);
    final categoryLoading =
        _giftCategory > 0 &&
        _giftCategory - 1 < _catalog.length &&
        _catalog[_giftCategory - 1].loading;

    return glassCard(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              AppStrings.t(AppStringKeys.peerColorUseGift),
              style: AppTextStyle.bodyLarge(
                c.textPrimary,
                weight: AppTextWeight.semibold,
              ),
            ),
            const SizedBox(height: 10),
            if (_giftsLoading)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Center(child: NavoBusyIndicator()),
              )
            else ...[
              SizedBox(
                height: 36,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: 1 + _catalog.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (_, i) {
                    final selected = _giftCategory == i;
                    final label = i == 0
                        ? AppStrings.t(AppStringKeys.peerColorMyGifts)
                        : (_catalog[i - 1].title.isNotEmpty
                              ? _catalog[i - 1].title
                              : AppStrings.t(
                                  AppStringKeys.peerColorGiftCatalogChip,
                                ));
                    final sticker = i > 0 ? _catalog[i - 1].sticker : null;
                    return GestureDetector(
                      onTap: () => unawaited(_selectGiftCategory(i)),
                      child: AnimatedContainer(
                        duration: AppMotion.duration(
                          context,
                          const Duration(milliseconds: 120),
                        ),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: selected
                              ? context.colors.action.withValues(alpha: 0.14)
                              : c.searchFill,
                          borderRadius: BorderRadius.circular(AppRadius.card),
                          border: Border.all(
                            color: selected
                                ? AppTheme.brand
                                : Colors.transparent,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (sticker != null) ...[
                              GiftStickerView(media: sticker, size: 20),
                              const SizedBox(width: 6),
                            ],
                            Text(
                              label,
                              style: AppTextStyle.footnote(
                                selected
                                    ? context.colors.action
                                    : c.textPrimary,
                                weight: selected
                                    ? AppTextWeight.semibold
                                    : AppTextWeight.medium,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
              if (categoryLoading)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Center(child: NavoBusyIndicator()),
                )
              else if (tiles.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    AppStrings.t(
                      _giftCategory == 0
                          ? (isProfile
                                ? AppStringKeys.peerColorGiftEmptyProfile
                                : AppStringKeys.peerColorGiftEmptyName)
                          : AppStringKeys.peerColorGiftCatalogEmpty,
                    ),
                    style: AppTextStyle.callout(c.textSecondary),
                  ),
                )
              else
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: tiles.length,
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 3,
                    mainAxisSpacing: 8,
                    crossAxisSpacing: 8,
                    childAspectRatio: 0.82,
                  ),
                  itemBuilder: (_, i) {
                    final g = tiles[i];
                    return ViewportVisibility(
                      useGlobalBounds: true,
                      builder: (context, visible) => CollectibleGiftCard(
                        data: g,
                        active: visible,
                        playbackMode: GiftPlaybackMode.oncePerVisibility,
                        onTap: () => unawaited(_onGiftTile(g)),
                      ),
                    );
                  },
                ),
              if (_giftCategory == 0 &&
                  (_ownedHasMore || _ownedLoadingMore || _ownedLoadMoreFailed))
                AutoPaginationTrigger(
                  hasMore: _ownedHasMore,
                  loading: _ownedLoadingMore,
                  failed: _ownedLoadMoreFailed,
                  pageKey: _ownedOffset,
                  onLoadMore: _loadMoreOwned,
                  onRetry: () => unawaited(_loadMoreOwned()),
                ),
            ],
            const SizedBox(height: 10),
            Text(
              AppStrings.t(AppStringKeys.peerColorOfficialGiftFooter),
              style: AppTextStyle.caption(c.textTertiary),
            ),
          ],
        ),
      ),
    );
  }
}

class _CatalogCollection {
  _CatalogCollection({required this.giftId, this.sticker});

  final int giftId;
  final GiftStickerMedia? sticker;
  String title = '';
  List<CollectibleGiftCardData> samples = const [];
  bool loading = false;
  bool loaded = false;
}

class PeerColorSettingsResult {
  const PeerColorSettingsResult({
    required this.nameColorId,
    required this.profileColorId,
    required this.nameEmojiId,
    required this.profileEmojiId,
  });

  final int nameColorId;
  final int profileColorId;
  final int nameEmojiId;
  final int profileEmojiId;
}
