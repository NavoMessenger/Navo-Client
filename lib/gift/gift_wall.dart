//
//  gift_wall.dart
//
//  Profile gifts grid (getReceivedGifts) with detail sheet and
//  toggleGiftIsSaved for the owner. For self, also surfaces locally
//  selected wall gifts from LocalGiftStyleStore (preview-only).
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../components/app_icons.dart';
import '../components/auto_pagination_trigger.dart';
import '../components/navo_feedback.dart';
import '../components/presentation_change_set.dart';
import '../components/viewport_visibility.dart';
import '../l10n/app_localizations.dart';
import '../profile/peer_profile/profile_collectible_grid.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import 'collectible_gift_card.dart';
import 'gift_models.dart';
import 'gift_sticker_view.dart';
import 'gift_wear.dart';
import 'local_gift_style_store.dart';
import 'upgraded_gift_detail_view.dart';

class GiftWallSection extends StatefulWidget {
  const GiftWallSection({
    super.key,
    this.userId = 0,
    this.chatId = 0,
    required this.isMe,
    this.onProfileGiftsChanged,
  }) : assert(userId != 0 || chatId != 0);

  /// User profile gifts (`messageSenderUser`).
  final int userId;

  /// Channel / chat gifts (`messageSenderChat`).
  final int chatId;
  final bool isMe;
  final ValueChanged<GiftDetailChangeSet>? onProfileGiftsChanged;

  @override
  State<GiftWallSection> createState() => _GiftWallSectionState();
}

class _GiftWallSectionState extends State<GiftWallSection> {
  bool _loading = true;
  bool _hidden = false;
  List<ReceivedGiftItem> _gifts = const [];
  String _offset = '';
  bool _hasMore = false;
  bool _loadingMore = false;
  bool _loadMoreFailed = false;
  int _totalCount = 0;

  /// Cached cards keyed by gift slug.
  final Map<String, CollectibleGiftCardData> _localCards = {};
  final Set<String> _fetching = {};
  List<String> _syncedWallNames = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_load(reset: true));
  }

  @override
  void didUpdateWidget(covariant GiftWallSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.userId != widget.userId ||
        oldWidget.chatId != widget.chatId) {
      unawaited(_load(reset: true));
    }
  }

  Map<String, dynamic> get _ownerId {
    if (widget.chatId != 0) {
      return {'@type': 'messageSenderChat', 'chat_id': widget.chatId};
    }
    return {'@type': 'messageSenderUser', 'user_id': widget.userId};
  }

  List<String> _wallSlugs(LocalGiftStyleStore store) {
    if (!widget.isMe) return const [];
    return store.wallGiftNames;
  }

  Future<void> _ensureLocalCards(List<String> slugs) async {
    final wanted = {
      for (final s in slugs)
        if (s.trim().isNotEmpty) s.trim(),
    };
    // Drop cards no longer on the wall.
    final removed = _localCards.keys.where((k) => !wanted.contains(k)).toList();
    if (removed.isNotEmpty) {
      for (final k in removed) {
        _localCards.remove(k);
      }
      if (mounted) setState(() {});
    }
    _syncedWallNames = slugs;

    for (final slug in wanted) {
      if (_localCards.containsKey(slug) || _fetching.contains(slug)) continue;
      _fetching.add(slug);
      final stub = CollectibleGiftCardData(name: slug, title: slug, number: 0);
      if (mounted) {
        setState(() => _localCards[slug] = stub);
      } else {
        _localCards[slug] = stub;
      }
      try {
        final raw = await fetchUpgradedGiftByName(slug);
        if (!mounted) return;
        if (!_syncedWallNames.contains(slug)) {
          _localCards.remove(slug);
          _fetching.remove(slug);
          continue;
        }
        if (raw != null) {
          final parsed = CollectibleGiftCardData.fromUpgradedGift(raw);
          setState(() {
            _localCards[slug] = parsed ?? stub;
            _fetching.remove(slug);
          });
        } else {
          setState(() => _fetching.remove(slug));
        }
      } catch (_) {
        if (!mounted) return;
        setState(() => _fetching.remove(slug));
      }
    }
  }

  Future<void> _load({required bool reset}) async {
    if (reset) {
      setState(() {
        _loading = true;
        _hidden = false;
        _gifts = const [];
        _offset = '';
        _hasMore = false;
        _loadMoreFailed = false;
        _totalCount = 0;
      });
    } else {
      if (_loadingMore || !_hasMore) return;
      setState(() {
        _loadingMore = true;
        _loadMoreFailed = false;
      });
    }
    try {
      final raw = await _queryGifts(offset: reset ? '' : _offset);
      final list = raw.objects('gifts') ?? const <Map<String, dynamic>>[];
      final parsed = <ReceivedGiftItem>[];
      for (final item in list) {
        final gift = GiftParse.receivedGift(item);
        if (gift != null) parsed.add(gift);
      }
      final next = raw.str('next_offset') ?? '';
      final total = raw.integer('total_count') ?? raw.int64('total_count') ?? 0;
      if (!mounted) return;
      setState(() {
        String giftKey(ReceivedGiftItem gift) => gift.receivedGiftId.isNotEmpty
            ? gift.receivedGiftId
            : '${gift.upgradedGiftId}:${gift.date}:${gift.senderUserId}:${gift.senderChatId}:${gift.starCount}';
        final known = {for (final gift in _gifts) giftKey(gift)};
        final unique = [
          for (final gift in parsed)
            if (known.add(giftKey(gift))) gift,
        ];
        _gifts = reset ? parsed : [..._gifts, ...unique];
        _hasMore = next.isNotEmpty && (reset || next != _offset);
        _offset = next;
        if (reset || total > _totalCount) _totalCount = total;
        _loading = false;
        _loadingMore = false;
        _loadMoreFailed = false;
        _hidden = false;
      });
    } catch (e) {
      if (!mounted) return;
      final msg = e.toString().toUpperCase();
      final denied =
          msg.contains('PRIVACY') ||
          msg.contains('FORBIDDEN') ||
          msg.contains('GIFT_PRIVACY') ||
          msg.contains('ALLOW_GIFTS');
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (!reset) _loadMoreFailed = true;
        // Never hide the wall for the owner — show empty / error state instead.
        if (reset && !widget.isMe && denied) {
          _hidden = true;
        }
      });
    }
  }

  Future<Map<String, dynamic>> _queryGifts({required String offset}) async {
    Future<Map<String, dynamic>> once(Map<String, dynamic> extra) {
      return TdClient.shared.query({
        '@type': 'getReceivedGifts',
        'business_connection_id': '',
        'owner_id': _ownerId,
        'collection_id': 0,
        'exclude_unsaved': false,
        'exclude_saved': false,
        'exclude_unlimited': false,
        'exclude_upgradable': false,
        'exclude_non_upgradable': false,
        'exclude_upgraded': false,
        'sort_by_price': false,
        'offset': offset,
        'limit': 100,
        ...extra,
      });
    }

    try {
      return await once({
        'exclude_without_colors': false,
        'exclude_hosted': false,
      });
    } catch (_) {
      // Older TDLib builds may not know newer filter flags.
      return once(const {});
    }
  }

  bool _sameGift(ReceivedGiftItem a, ReceivedGiftItem b) {
    if (a.receivedGiftId.isNotEmpty && b.receivedGiftId.isNotEmpty) {
      return a.receivedGiftId == b.receivedGiftId;
    }
    if (a.upgradedGiftName.isNotEmpty &&
        a.upgradedGiftName == b.upgradedGiftName &&
        a.upgradedGiftNumber == b.upgradedGiftNumber) {
      return true;
    }
    return a.date == b.date &&
        a.starCount == b.starCount &&
        a.isPinned == b.isPinned &&
        a.isSaved == b.isSaved;
  }

  void _openDetail(ReceivedGiftItem gift) {
    unawaited(_openDetailAndRefresh(gift));
  }

  Future<void> _openDetailAndRefresh(ReceivedGiftItem gift) async {
    final changes = await openReceivedGiftDetail(
      context,
      gift: gift,
      isOwner: widget.isMe,
    );
    PresentationChangeDiagnostics.recordClose(changed: changes.changed);
    if (!mounted || !changes.changed) return;
    setState(() {
      var next = List<ReceivedGiftItem>.of(_gifts);
      for (final mutation in changes.mutations) {
        final index = next.indexWhere(
          (item) => item.receivedGiftId == mutation.id,
        );
        switch (mutation.kind) {
          case PresentationMutationKind.created:
            final value = mutation.value;
            if (value != null && index < 0) next.insert(0, value);
          case PresentationMutationKind.updated:
            final value = mutation.value;
            if (value != null) {
              if (index >= 0) {
                next[index] = value;
              } else {
                final fallback = next.indexWhere(
                  (item) => _sameGift(item, value),
                );
                if (fallback >= 0) next[fallback] = value;
              }
            }
          case PresentationMutationKind.removed:
            if (index >= 0) {
              next.removeAt(index);
              if (_totalCount > 0) _totalCount--;
            }
          case PresentationMutationKind.reordered:
            break;
        }
      }
      _gifts = next;
    });
    widget.onProfileGiftsChanged?.call(changes);
    if (changes.requiresReconcile) await _reconcileVisibleGifts();
  }

  Future<void> _reconcileVisibleGifts() async {
    try {
      final raw = await _queryGifts(offset: '');
      final parsed = <ReceivedGiftItem>[
        for (final item
            in raw.objects('gifts') ?? const <Map<String, dynamic>>[])
          if (GiftParse.receivedGift(item) case final gift?) gift,
      ];
      if (!mounted) return;
      setState(() {
        _gifts = parsed;
        _offset = raw.str('next_offset') ?? '';
        _hasMore = _offset.isNotEmpty;
        _totalCount =
            raw.integer('total_count') ??
            raw.int64('total_count') ??
            parsed.length;
      });
    } catch (_) {}
  }

  void _openLocalDetail(CollectibleGiftCardData card) {
    unawaited(
      openUpgradedGiftDetail(
        context,
        giftName: card.name,
        isOwner: widget.isMe,
      ),
    );
  }

  /// Pin server gifts that match any local wall slug to the front.
  List<ReceivedGiftItem> _orderedServerGifts(Set<String> localNames) {
    if (localNames.isEmpty) return _gifts;
    final matched = <ReceivedGiftItem>[];
    final rest = <ReceivedGiftItem>[];
    for (final g in _gifts) {
      if (g.upgradedGiftName.isNotEmpty &&
          localNames.contains(g.upgradedGiftName)) {
        matched.add(g);
      } else {
        rest.add(g);
      }
    }
    if (matched.isEmpty) return _gifts;
    return [...matched, ...rest];
  }

  bool _listEquals(List<String> a, List<String> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    if (_hidden) return const SizedBox.shrink();

    final localStore = widget.isMe
        ? context.watch<LocalGiftStyleStore>()
        : null;
    final wallSlugs = localStore != null
        ? _wallSlugs(localStore)
        : const <String>[];
    if (!_listEquals(wallSlugs, _syncedWallNames) ||
        wallSlugs.any(
          (s) => !_localCards.containsKey(s) && !_fetching.contains(s),
        )) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(_ensureLocalCards(wallSlugs));
      });
    }

    final c = context.colors;
    final localNameSet = wallSlugs.toSet();
    final serverNameSet = {
      for (final g in _gifts)
        if (g.upgradedGiftName.isNotEmpty) g.upgradedGiftName,
    };
    // Local-only cards (not already on the server wall).
    final localOnlyCards = <CollectibleGiftCardData>[
      for (final slug in wallSlugs)
        if (!serverNameSet.contains(slug) && _localCards.containsKey(slug))
          _localCards[slug]!,
    ];
    final pendingOrWaiting = wallSlugs.any(
      (s) => !serverNameSet.contains(s) && !_localCards.containsKey(s),
    );
    final serverGifts = _orderedServerGifts(localNameSet);
    final isEmpty =
        !_hasMore &&
        localOnlyCards.isEmpty &&
        !pendingOrWaiting &&
        wallSlugs.isEmpty &&
        serverGifts.isEmpty;

    if ((_loading || pendingOrWaiting) &&
        serverGifts.isEmpty &&
        localOnlyCards.isEmpty) {
      return const Padding(
        padding: EdgeInsets.only(top: 8, bottom: 24),
        child: Center(child: NavoBusyIndicator()),
      );
    }

    // Profile tabs share the same pinned TabBar baseline. Keep the first
    // gift tile flush with the other media/list tabs instead of adding an
    // extra top inset that becomes visible when switching to Gifts.
    return LayoutBuilder(
      builder: (context, constraints) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 16),
                child: Text(
                  AppStrings.t(AppStringKeys.giftWallEmpty),
                  style: AppTextStyle.callout(c.textSecondary),
                ),
              )
            else ...[
              if (localOnlyCards.isNotEmpty) ...[
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: localOnlyCards.length,
                  gridDelegate: profileCollectibleGrid(
                    constraints.maxWidth - 8,
                    labelScale: MediaQuery.textScalerOf(context).scale(14) / 14,
                  ),
                  itemBuilder: (context, index) {
                    final card = localOnlyCards[index];
                    return _WallTile(
                      data: card,
                      onTap: () => _openLocalDetail(card),
                      localBadgeLabel: AppStrings.t(
                        AppStringKeys.giftWallLocalBadge,
                      ),
                    );
                  },
                ),
                if (serverGifts.isNotEmpty) const SizedBox(height: 8),
              ],
              if (serverGifts.isNotEmpty)
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: serverGifts.length,
                  // Keep the server grid identical to the local card grid so the
                  // gifts tab looks the same when previewing others and self.
                  gridDelegate: profileCollectibleGrid(
                    constraints.maxWidth - 8,
                    labelScale: MediaQuery.textScalerOf(context).scale(14) / 14,
                  ),
                  itemBuilder: (context, index) {
                    final gift = serverGifts[index];
                    final isLocalDup =
                        gift.upgradedGiftName.isNotEmpty &&
                        localNameSet.contains(gift.upgradedGiftName);
                    return _WallTile(
                      data: _serverCardData(gift),
                      onTap: () => _openDetail(gift),
                      pinned: gift.isPinned,
                      unsaved: widget.isMe && !gift.isSaved,
                      localBadgeLabel: isLocalDup
                          ? AppStrings.t(AppStringKeys.giftWallLocalBadge)
                          : null,
                    );
                  },
                ),
            ],
            // 滚动到底自动加载下一页：哨兵进入视口即拉取，守卫复用
            // _loadingMore/_hasMore，避免重复请求。
            if (_hasMore || _loadingMore || _loadMoreFailed)
              AutoPaginationTrigger(
                hasMore: _hasMore,
                loading: _loadingMore,
                failed: _loadMoreFailed,
                pageKey: _offset,
                onLoadMore: () => _load(reset: false),
                onRetry: () => unawaited(_load(reset: false)),
              ),
          ],
        ),
      ),
    );
  }
}

/// Unified gift-wall tile: the same [CollectibleGiftCard] used by the local
/// try-on list, plus optional server-only overlays (pinned / unsaved / local
/// badge). Both wall grid branches (local-only and server gifts) render this.
class _WallTile extends StatelessWidget {
  const _WallTile({
    required this.data,
    required this.onTap,
    this.pinned = false,
    this.unsaved = false,
    this.localBadgeLabel,
  });

  final CollectibleGiftCardData data;
  final VoidCallback onTap;
  final bool pinned;
  final bool unsaved;
  final String? localBadgeLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return ViewportVisibility(
      useGlobalBounds: true,
      builder: (context, visible) => GestureDetector(
        onTap: onTap,
        child: Stack(
          fit: StackFit.expand,
          children: [
            CollectibleGiftCard(
              data: data,
              active: visible,
              playbackMode: GiftPlaybackMode.oncePerVisibility,
            ),
            if (pinned)
              Positioned(
                left: 5,
                top: 5,
                child: Icon(Icons.push_pin, size: 12, color: c.linkBlue),
              ),
            if (unsaved)
              Positioned(
                right: 5,
                top: 5,
                child: Icon(
                  NavoGlyph.eyeSlash,
                  size: 12,
                  color: c.textTertiary,
                ),
              ),
            if (localBadgeLabel != null && localBadgeLabel!.isNotEmpty)
              Positioned(
                left: 6,
                top: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(AppRadius.small),
                  ),
                  child: Text(
                    localBadgeLabel!,
                    style: AppTextStyle.tiny(
                      Colors.white,
                      weight: AppTextWeight.semibold,
                    ).copyWith(fontSize: 9),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Maps a server wall gift onto the same card data used by the local
/// try-on list so every gift tile shares the collectible backdrop style.
CollectibleGiftCardData _serverCardData(ReceivedGiftItem gift) {
  return CollectibleGiftCardData(
    name: gift.upgradedGiftName,
    title: gift.upgradedGiftTitle.isNotEmpty
        ? gift.upgradedGiftTitle
        : gift.upgradedGiftName,
    number: gift.upgradedGiftNumber,
    modelCustomEmojiId: gift.modelCustomEmojiId,
    modelSticker: gift.sticker,
    symbolCustomEmojiId: gift.symbolCustomEmojiId,
    symbolSticker: gift.symbolSticker,
    centerColor: gift.centerColor,
    edgeColor: gift.edgeColor,
    symbolColor: gift.symbolColor,
    starCount: gift.starCount,
    tonCoinCentCount: gift.tonCoinCentCount,
  );
}
