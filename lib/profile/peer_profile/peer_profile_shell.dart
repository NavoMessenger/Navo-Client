import '../../components/navo_feedback.dart';
import '../../tdlib/user_read_refresh.dart';
//
//  peer_profile_shell.dart
//
//  NestedScrollView shell: collapsing header + actions + info + pinned tabs.
//

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../../community_passport/profile_badges.dart';
import '../../components/app_icons.dart';
import '../../components/entity_name_line.dart';
import '../../components/navo_glass_components.dart';
import '../../components/photo_avatar.dart';
import '../../gift/gift_backdrop.dart';
import '../../gift/gift_models.dart';
import '../../premium/profile_accent_colors_store.dart';
import '../../tdlib/td_models.dart';
import '../../theme/app_theme.dart';
import '../../theme/glass_surface_style.dart';
import '../../theme/navo_motion.dart';
import 'peer_profile_mode.dart';
import 'profile_actions_bar.dart';
import 'profile_info_rows.dart';
import 'profile_pinned_gifts.dart';

class PeerProfileShell extends StatefulWidget {
  final int? flightId;
  const PeerProfileShell({
    this.flightId,
    super.key,
    required this.title,
    required this.subtitle,
    required this.photo,
    required this.actions,
    required this.onAction,
    required this.infoRows,
    required this.tabs,
    required this.tabBuilder,
    this.onBack,
    this.onAppBarAction,
    this.appBarActionIcon,
    this.onShareAction,
    this.shareActionIcon,
    this.onAvatarTap,
    this.prominentAction,
    this.isPremium = false,
    this.emojiStatusId = 0,
    this.emojiStatusIsCollectible = false,
    this.isVerified = false,
    this.isScam = false,
    this.isFake = false,
    this.brandEmojiId = 0,
    this.communityBadgeUserId = 0,
    this.onEmojiStatusTap,
    this.squareAvatar = false,
    this.headerTrailing,
    this.initialTab = 0,
    this.preferredInitialTabKind,
    this.botProfile = false,
    this.maxWidth = 760,
    this.loading = false,
    this.errorKey,
    this.onRetry,
    this.backdropCenterColor,
    this.backdropEdgeColor,
    this.backdropSymbolColor,
    this.backdropSymbolEmojiId = 0,
    this.backdropSolidColor,
    this.profileAccentColorId = -1,
    this.pinnedGifts = const [],
    this.onPinnedGiftTap,
  });

  final String title;
  final String subtitle;
  final TdFileRef? photo;
  final List<ProfileActionSpec> actions;
  final ValueChanged<ProfileActionKind> onAction;
  final List<ProfileInfoRowData> infoRows;
  final List<PeerProfileTabSpec> tabs;
  final Widget Function(BuildContext context, PeerProfileTabKind kind)
  tabBuilder;
  final VoidCallback? onBack;
  final VoidCallback? onAvatarTap;

  /// Full-width prominent call-to-action rendered between the action strip
  /// and the info rows (e.g. the bot mini-app "Open" button).
  final Widget? prominentAction;

  /// Optional trailing AppBar action (e.g. Edit on own profile). Not the
  /// primary overflow menu — that lives on the action bar "More" button.
  final VoidCallback? onAppBarAction;
  final AppIconData? appBarActionIcon;

  /// Optional secondary AppBar action (e.g. Share profile card screenshot).
  /// Rendered after [onAppBarAction].
  final VoidCallback? onShareAction;
  final AppIconData? shareActionIcon;

  final bool isPremium;
  final int emojiStatusId;

  /// Whether [emojiStatusId] is a worn collectible gift. Visible collectible
  /// statuses loop through the gift-specific shared native renderer.
  final bool emojiStatusIsCollectible;
  final bool isVerified;
  final bool isScam;
  final bool isFake;
  final int brandEmojiId;
  final int communityBadgeUserId;
  final VoidCallback? onEmojiStatusTap;
  final bool squareAvatar;
  final Widget? headerTrailing;
  final int initialTab;

  /// Used when asynchronously discovered, until the user chooses a tab.
  final PeerProfileTabKind? preferredInitialTabKind;
  final bool botProfile;
  final double maxWidth;
  final bool loading;
  final String? errorKey;
  final VoidCallback? onRetry;

  final int? backdropCenterColor;
  final int? backdropEdgeColor;
  final int? backdropSymbolColor;
  final int backdropSymbolEmojiId;

  /// When both a solid background color and a gift decoration are set, this
  /// flat color replaces the radial gradient while the symbol pattern still
  /// renders on top (solid background + gift overlay).
  final Color? backdropSolidColor;
  final int profileAccentColorId;

  /// Upgraded gifts saved and pinned on the profile cover. Occurrences are
  /// drawn around the avatar and don't replace the gifts tab below.
  final List<ReceivedGiftItem> pinnedGifts;
  final ValueChanged<ReceivedGiftItem>? onPinnedGiftTap;

  @override
  State<PeerProfileShell> createState() => _PeerProfileShellState();
}

class _PeerProfileShellState extends State<PeerProfileShell>
    with TickerProviderStateMixin {
  TabController? _tabController;
  int _lastBuiltTabIndex = -1;
  bool _hasSelectedTab = false;

  @override
  void initState() {
    super.initState();
    _hasSelectedTab = widget.initialTab != 0;
    _syncTabs();
  }

  @override
  void didUpdateWidget(covariant PeerProfileShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tabs.length != widget.tabs.length ||
        !_sameTabKinds(oldWidget.tabs, widget.tabs)) {
      final oldIndex = _tabController == null || oldWidget.tabs.isEmpty
          ? -1
          : _tabController!.index.clamp(0, oldWidget.tabs.length - 1).toInt();
      _syncTabs(
        preserveKind: oldIndex >= 0 ? oldWidget.tabs[oldIndex].kind : null,
      );
    }
  }

  bool _sameTabKinds(List<PeerProfileTabSpec> a, List<PeerProfileTabSpec> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].kind != b[i].kind) return false;
    }
    return true;
  }

  void _syncTabs({PeerProfileTabKind? preserveKind}) {
    // Keep the semantic tab selected when the asynchronously probed tab list
    // changes (for example when member/gift data arrives). Recreating the
    // controller at index zero made the profile jump and briefly remount the
    // visible tab after an otherwise unrelated network update.
    final previousKind = preserveKind;
    _tabController?.removeListener(_onTabChanged);
    _tabController?.dispose();
    if (widget.tabs.isEmpty) {
      _tabController = null;
      _lastBuiltTabIndex = -1;
      return;
    }
    final preservedIndex = previousKind == null
        ? -1
        : widget.tabs.indexWhere((tab) => tab.kind == previousKind);
    final preferredIndex =
        _hasSelectedTab || widget.preferredInitialTabKind == null
        ? -1
        : widget.tabs.indexWhere(
            (tab) => tab.kind == widget.preferredInitialTabKind,
          );
    final index =
        (preferredIndex >= 0
                ? preferredIndex
                : preservedIndex >= 0
                ? preservedIndex
                : widget.initialTab.clamp(0, widget.tabs.length - 1))
            .toInt();
    _tabController = TabController(
      length: widget.tabs.length,
      vsync: this,
      initialIndex: index,
      // Profile tabs are transparent over the shared wallpaper and several
      // pages begin their first TDLib request only when mounted. A timed page
      // slide therefore exposes a transient empty/loading frame. Keep the
      // tab switch atomic; the page itself remains alive and can still be
      // swiped horizontally by the TabBarView.
      animationDuration: Duration.zero,
    )..addListener(_onTabChanged);
    _lastBuiltTabIndex = index;
  }

  void _onTabChanged() {
    if (!mounted) return;
    final index = _tabController?.index ?? -1;
    if (index == _lastBuiltTabIndex) return;
    _lastBuiltTabIndex = index;
    _hasSelectedTab = true;
    // Rebuild so only the active tab attaches to PrimaryScrollController.
    setState(() {});
  }

  @override
  void dispose() {
    _tabController?.removeListener(_onTabChanged);
    _tabController?.dispose();
    super.dispose();
  }

  bool get _hasGiftTheme =>
      widget.backdropCenterColor != null ||
      widget.backdropEdgeColor != null ||
      widget.backdropSymbolEmojiId != 0;

  List<Color> _accentColors(BuildContext context) {
    if (widget.profileAccentColorId < 0) return const [];
    final store = context.watch<ProfileAccentColorsStore>();
    final info = store[widget.profileAccentColorId];
    if (info == null) return const [];
    if (Theme.of(context).brightness == Brightness.dark &&
        info.darkColors.isNotEmpty) {
      return info.darkColors;
    }
    return info.colors;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    if (widget.loading) {
      return const Center(child: NavoBusyIndicator());
    }
    if (widget.errorKey != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppStrings.t(widget.errorKey!),
              style: AppTextStyle.body(c.textSecondary),
            ),
            if (widget.onRetry != null) ...[
              const SizedBox(height: 12),
              TextButton(
                onPressed: () => runUserReadRefresh(widget.onRetry!),
                child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
              ),
            ],
          ],
        ),
      );
    }

    final tabs = widget.tabs;
    final controller = _tabController;
    final accentColors = _accentColors(context);
    // TDLib profile background_colors are ordered edge, then center. Use the
    // center as the pinned app-bar fill so collapse doesn't visibly switch to
    // the edge shade.
    final accent = accentColors.isEmpty ? null : accentColors.last;
    // Official always paints a profile header. Gift/accent headers use their
    // own palette; otherwise fall back to the themed header surface instead
    // of letting the chat wallpaper show through a transparent bar.
    final appBarBg =
        widget.backdropSolidColor ??
        (_hasGiftTheme
            ? giftTdRgb(widget.backdropEdgeColor ?? widget.backdropCenterColor)
            : (accent ??
                  (widget.pinnedGifts.isNotEmpty
                      ? (Theme.of(context).brightness == Brightness.dark
                            ? const Color(0xFF293442)
                            : const Color(0xFF526174))
                      : opaqueSurfaceColor(context, elevated: true))));
    // Headers always paint a background (gift/accent/default). Resolve both
    // controls and text against the actual server/theme supplied color rather
    // than guessing from a luminance threshold.
    final chromeColor = readableForeground(
      appBarBg,
      preferred: context.colors.action,
      minimumContrast: 3,
    );
    final titleColor = readableForeground(appBarBg, preferred: c.textPrimary);
    final lightFg = titleColor == Colors.white;
    final profileTabCanvas = opaqueSurfaceColor(context, elevated: true);
    final compactTabs = widget.botProfile && tabs.length <= 3;

    return RepaintBoundary(
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: widget.maxWidth),
          // 头像背景（头部渐变/礼物底）顶部圆角：裁剪滚动容器顶部，内容滚动时
          // 头部 pinned 在顶部，圆角始终保留。
          child: ClipRRect(
            borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
            // NestedScrollView's coordinator attaches multiple ScrollPositions to
            // one controller. DesktopScrollBehavior's always-visible Scrollbar
            // asserts a single position — disable thumbs inside this profile shell.
            child: ScrollConfiguration(
              behavior: const _ProfileNestScrollBehavior(),
              child: NestedScrollView(
                headerSliverBuilder: (context, innerBoxIsScrolled) {
                  return [
                    SliverAppBar(
                      pinned: true,
                      expandedHeight: widget.communityBadgeUserId > 0
                          ? 316
                          : 252,
                      backgroundColor: appBarBg,
                      surfaceTintColor: Colors.transparent,
                      foregroundColor: chromeColor,
                      leadingWidth: 60,
                      actionsPadding: const EdgeInsetsDirectional.only(end: 8),
                      leading: widget.onBack == null
                          ? null
                          : NavoGlassIconButton.compact(
                              onPressed: widget.onBack!,
                              icon: AppIcon(
                                HeroAppIcons.back(context),
                                color: chromeColor,
                              ),
                              semanticLabel: MaterialLocalizations.of(
                                context,
                              ).backButtonTooltip,
                            ),
                      actions: [
                        if (widget.onAppBarAction != null ||
                            widget.onShareAction != null)
                          NavoActionRow(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.onAppBarAction != null)
                                NavoGlassIconButton.compact(
                                  onPressed: widget.onAppBarAction!,
                                  icon: AppIcon(
                                    widget.appBarActionIcon ?? HeroAppIcons.pen,
                                    color: chromeColor,
                                  ),
                                ),
                              if (widget.onShareAction != null)
                                NavoGlassIconButton.compact(
                                  onPressed: widget.onShareAction!,
                                  icon: AppIcon(
                                    widget.shareActionIcon ??
                                        HeroAppIcons.share,
                                    color: chromeColor,
                                  ),
                                ),
                            ],
                          ),
                      ],
                      title: AnimatedOpacity(
                        opacity: innerBoxIsScrolled ? 1 : 0,
                        duration: AppMotion.duration(
                          context,
                          const Duration(milliseconds: 150),
                        ),
                        child: Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.title(
                            titleColor,
                            weight: AppTextWeight.semibold,
                          ),
                        ),
                      ),
                      flexibleSpace: FlexibleSpaceBar(
                        collapseMode: CollapseMode.pin,
                        background: _HeaderExpanded(
                          flightId: widget.flightId,
                          title: widget.title,
                          subtitle: widget.subtitle,
                          photo: widget.photo,
                          isPremium: widget.isPremium,
                          emojiStatusId: widget.emojiStatusId,
                          emojiStatusIsCollectible:
                              widget.emojiStatusIsCollectible,
                          isVerified: widget.isVerified,
                          isScam: widget.isScam,
                          isFake: widget.isFake,
                          brandEmojiId: widget.brandEmojiId,
                          communityBadgeUserId: widget.communityBadgeUserId,
                          onAvatarTap: widget.onAvatarTap,
                          onEmojiStatusTap: widget.onEmojiStatusTap,
                          squareAvatar: widget.squareAvatar,
                          trailing: widget.headerTrailing,
                          foregroundColor: titleColor,
                          backdropCenterColor: widget.backdropCenterColor,
                          backdropEdgeColor: widget.backdropEdgeColor,
                          backdropSymbolColor: widget.backdropSymbolColor,
                          backdropSymbolEmojiId: widget.backdropSymbolEmojiId,
                          accentColors: accentColors,
                          fallbackColor: appBarBg,
                          solidColor: widget.backdropSolidColor,
                          pinnedGifts: widget.pinnedGifts,
                          onPinnedGiftTap: widget.onPinnedGiftTap,
                        ),
                      ),
                    ),
                    SliverToBoxAdapter(
                      child: ColoredBox(
                        color: appBarBg.withValues(alpha: lightFg ? 1 : 0),
                        child: ProfileActionsBar(
                          actions: widget.actions,
                          circular: widget.botProfile,
                          onAction: widget.onAction,
                          onColoredHeader: lightFg,
                        ),
                      ),
                    ),
                    if (widget.infoRows.isNotEmpty)
                      SliverToBoxAdapter(
                        child: ProfileInfoSection(rows: widget.infoRows),
                      ),
                    if (widget.prominentAction != null)
                      SliverToBoxAdapter(child: widget.prominentAction!),
                    if (tabs.isNotEmpty && controller != null)
                      SliverPersistentHeader(
                        pinned: true,
                        delegate: _TabBarDelegate(
                          child: ColoredBox(
                            // A pinned sliver is painted over the scrolling
                            // grid. Give the glass control an opaque canvas so
                            // cards cannot show through its labels.
                            color: profileTabCanvas,
                            child: Center(
                              child: SizedBox(
                                width: compactTabs
                                    ? tabs.length *
                                          MediaQuery.textScalerOf(
                                            context,
                                          ).scale(14) *
                                          6
                                    : double.infinity,
                                child: NavoGlassTabBar(
                                  controller: controller,
                                  onTap: (_) => _hasSelectedTab = true,
                                  isScrollable: !compactTabs,
                                  height: compactTabs ? 40 : 46,
                                  tabs: [
                                    for (final tab in tabs)
                                      NavoGlassTab(
                                        label: AppStrings.t(tab.labelKey),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ];
                },
                body: tabs.isEmpty || controller == null
                    ? const SizedBox.shrink()
                    : TabBarView(
                        controller: controller,
                        children: [
                          for (var i = 0; i < tabs.length; i++)
                            _ProfileTabKeepAlive(
                              key: ValueKey(
                                'peer-profile-tab-${tabs[i].kind.name}',
                              ),
                              active: controller.index == i,
                              child: _tabBody(
                                active: controller.index == i,
                                child: widget.tabBuilder(context, tabs[i].kind),
                              ),
                            ),
                        ],
                      ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// Only the visible tab may attach to NestedScrollView's primary controller.
  Widget _tabBody({required bool active, required Widget child}) {
    if (active) return child;
    return PrimaryScrollController.none(child: child);
  }
}

/// Keeps profile tabs mounted while [TabBarView] pages move off screen.
///
/// Media/member/gift tabs all own request caches and scroll positions. The
/// default PageView child delegate is allowed to evict pages that are outside
/// its viewport, which made returning to a tab show a loading frame and repeat
/// its initial TDLib request. Keeping the lightweight tab subtree alive avoids
/// that visual reset without changing the data or pagination semantics.
class _ProfileTabKeepAlive extends StatefulWidget {
  const _ProfileTabKeepAlive({
    super.key,
    required this.active,
    required this.child,
  });

  final bool active;
  final Widget child;

  @override
  State<_ProfileTabKeepAlive> createState() => _ProfileTabKeepAliveState();
}

class _ProfileTabKeepAliveState extends State<_ProfileTabKeepAlive>
    with AutomaticKeepAliveClientMixin<_ProfileTabKeepAlive> {
  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    // Do not let off-screen media tabs continue ticking animations while their
    // state remains alive. Their existing visibility logic can resume them as
    // soon as the page becomes active again.
    return TickerMode(enabled: widget.active, child: widget.child);
  }
}

class _HeaderExpanded extends StatefulWidget {
  final int? flightId;
  const _HeaderExpanded({
    required this.flightId,
    required this.title,
    required this.subtitle,
    required this.photo,
    required this.isPremium,
    required this.emojiStatusId,
    required this.emojiStatusIsCollectible,
    required this.isVerified,
    required this.isScam,
    required this.isFake,
    required this.brandEmojiId,
    required this.communityBadgeUserId,
    this.onAvatarTap,
    required this.onEmojiStatusTap,
    required this.squareAvatar,
    required this.foregroundColor,
    required this.backdropCenterColor,
    required this.backdropEdgeColor,
    required this.backdropSymbolColor,
    required this.backdropSymbolEmojiId,
    required this.accentColors,
    required this.fallbackColor,
    this.solidColor,
    this.trailing,
    this.pinnedGifts = const [],
    this.onPinnedGiftTap,
  });

  final String title;
  final String subtitle;
  final TdFileRef? photo;
  final bool isPremium;
  final int emojiStatusId;
  final bool emojiStatusIsCollectible;
  final bool isVerified;
  final bool isScam;
  final bool isFake;
  final int brandEmojiId;
  final int communityBadgeUserId;
  final VoidCallback? onAvatarTap;
  final VoidCallback? onEmojiStatusTap;
  final bool squareAvatar;
  final Color foregroundColor;
  final int? backdropCenterColor;
  final int? backdropEdgeColor;
  final int? backdropSymbolColor;
  final int backdropSymbolEmojiId;
  final List<Color> accentColors;
  final Color fallbackColor;

  /// Flat background color used when both a solid color and a gift decoration
  /// are set — the symbol pattern still overlays on top.
  final Color? solidColor;
  final Widget? trailing;
  final List<ReceivedGiftItem> pinnedGifts;
  final ValueChanged<ReceivedGiftItem>? onPinnedGiftTap;

  @override
  State<_HeaderExpanded> createState() => _HeaderExpandedState();
}

class _HeaderExpandedState extends State<_HeaderExpanded> {
  final GlobalKey _hostKey = GlobalKey();
  final GlobalKey _avatarKey = GlobalKey();
  Rect? _avatarRect;

  @override
  void initState() {
    super.initState();
    _scheduleMeasure();
  }

  @override
  void didUpdateWidget(covariant _HeaderExpanded oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleMeasure();
  }

  void _scheduleMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) => _measureAvatar());
  }

  /// Official anchors the pattern ring to the real avatar rect; measure it
  /// relative to the header host instead of guessing from layout constants.
  void _measureAvatar() {
    final avatarCtx = _avatarKey.currentContext;
    final hostCtx = _hostKey.currentContext;
    if (avatarCtx == null || hostCtx == null || !mounted) return;
    final avatarBox = avatarCtx.findRenderObject();
    final hostBox = hostCtx.findRenderObject();
    if (avatarBox is! RenderBox ||
        hostBox is! RenderBox ||
        !avatarBox.attached ||
        !hostBox.attached) {
      return;
    }
    final tl =
        avatarBox.localToGlobal(Offset.zero) -
        hostBox.localToGlobal(Offset.zero);
    final rect = tl & avatarBox.size;
    final old = _avatarRect;
    if (old == null ||
        (rect.left - old.left).abs() > 0.5 ||
        (rect.top - old.top).abs() > 0.5 ||
        (rect.width - old.width).abs() > 0.5 ||
        (rect.height - old.height).abs() > 0.5) {
      setState(() => _avatarRect = rect);
    }
  }

  @override
  Widget build(BuildContext context) {
    final widget = this.widget;
    final nameColor = widget.foregroundColor;
    // Subtitle copy is small text, so keep the validated foreground opaque.
    final subColor = widget.foregroundColor;

    final content = SafeArea(
      key: _hostKey,
      bottom: false,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ProfilePinnedGiftsOverlay(
            gifts: widget.pinnedGifts,
            avatarRect: _avatarRect,
            onGiftTap: widget.onPinnedGiftTap,
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 48, 16, 10),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.end,
              mainAxisSize: MainAxisSize.min,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: widget.onAvatarTap,
                  child: PeerAvatarFlight(
                    key: _avatarKey,
                    chatId: widget.flightId,
                    child: PhotoAvatar(
                      title: widget.title,
                      photo: widget.photo,
                      size: 84,
                      square: widget.squareAvatar,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: EntityNameLine(
                        name: widget.title,
                        nameStyle: AppTextStyle.display(
                          nameColor,
                          weight: AppTextWeight.bold,
                        ).copyWith(fontSize: AppTextSize.sectionTitle),
                        isPremium: widget.isPremium,
                        emojiStatusId: widget.emojiStatusId,
                        isVerified: widget.isVerified,
                        isScam: widget.isScam,
                        isFake: widget.isFake,
                        brandEmojiId: widget.brandEmojiId,
                        badgeSize: 16,
                        emojiStatusSize: 20,
                        onEmojiStatusTap: widget.onEmojiStatusTap,
                        animateEmojiStatus: true,
                        emojiStatusIsGift: widget.emojiStatusIsCollectible,
                        // Official keeps the worn-gift status animation looping
                        // beside the name (default); a one-shot play can end on a
                        // frame the user never sees.
                      ),
                    ),
                    if (widget.trailing != null) ...[
                      const SizedBox(width: 6),
                      widget.trailing!,
                    ],
                  ],
                ),
                if (widget.communityBadgeUserId > 0) ...[
                  const SizedBox(height: 8),
                  ProfileBadgeStrip(userId: widget.communityBadgeUserId),
                ],
                if (widget.subtitle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    widget.subtitle,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote(subColor),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );

    final hasGift =
        widget.backdropCenterColor != null ||
        widget.backdropEdgeColor != null ||
        widget.backdropSymbolEmojiId != 0;
    if (hasGift) {
      return GiftBackdrop(
        centerColor: widget.backdropCenterColor,
        edgeColor: widget.backdropEdgeColor,
        symbolColor: widget.backdropSymbolColor,
        symbolCustomEmojiId: widget.backdropSymbolEmojiId,
        solidColor: widget.solidColor,
        avatarRect: _avatarRect,
        // Official: statusBar + actionBar(48) − 21 + radius/2(96).
        gradientCenterY: MediaQuery.paddingOf(context).top + 27 + 96,
        child: content,
      );
    }
    if (widget.accentColors.isNotEmpty) {
      if (widget.accentColors.length == 1) {
        return ColoredBox(color: widget.accentColors.first, child: content);
      }
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0, -0.35),
            radius: 1.15,
            // Official clients interpret profile background_colors as
            // [edge, center]. Flutter's radial gradient is [center, edge].
            colors: widget.accentColors.reversed.toList(growable: false),
          ),
        ),
        child: content,
      );
    }
    // Official always paints a profile header; default to the themed header
    // surface instead of showing the chat wallpaper through a transparent bar.
    return DecoratedBox(
      decoration: BoxDecoration(
        color: widget.fallbackColor,
        gradient: context.colors.atmosphere(
          context,
          base: widget.fallbackColor,
          vivid: true,
        ),
      ),
      child: content,
    );
  }
}

class _TabBarDelegate extends SliverPersistentHeaderDelegate {
  _TabBarDelegate({required this.child});

  final Widget child;

  @override
  double get minExtent => 46;

  @override
  double get maxExtent => 46;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) {
    return child;
  }

  @override
  bool shouldRebuild(covariant _TabBarDelegate oldDelegate) =>
      child != oldDelegate.child;
}

/// Avoid desktop always-on Scrollbar thumbs over NestedScrollView (multi-position).
class _ProfileNestScrollBehavior extends MaterialScrollBehavior {
  const _ProfileNestScrollBehavior();

  @override
  Widget buildScrollbar(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) {
    return child;
  }
}
