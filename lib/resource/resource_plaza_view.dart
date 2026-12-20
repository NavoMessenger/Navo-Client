//
//  resource_plaza_view.dart
//
//  Curated Telegram resource plaza: browse categories, search, join, favorite
//  and share. "我的" keeps favorites, recent views and the admin's listing
//  queue for the group promotion plan.
//

import 'package:navo/components/section_label.dart';
import 'dart:async';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:provider/provider.dart';

import '../chat/telegram_link_parser.dart';
import '../app/navo_router.dart';
import '../auth/account_store.dart';
import '../chat/link_handler.dart';
import '../components/search_field.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/navo_glass_components.dart';
import '../components/photo_avatar.dart';
import '../components/share_text.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../components/viewport_visibility.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'l10n.dart';
import 'resource_api.dart';
import 'resource_catalog.dart';
import 'resource_controller.dart';
import 'resource_meta.dart';

Widget _resourceGlassAction({
  required VoidCallback? onPressed,
  required Widget icon,
  required Widget label,
  bool prominent = false,
}) {
  return NavoGlassButton(
    onPressed: onPressed,
    prominent: prominent,
    child: Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        icon,
        const SizedBox(width: 8),
        Flexible(child: label),
      ],
    ),
  );
}

class ResourcePlazaView extends StatefulWidget {
  const ResourcePlazaView({super.key, this.showBackButton = true});

  /// 在分栏详情栏中打开时由栏架负责返回，隐藏页面内返回按钮。
  final bool showBackButton;

  @override
  State<ResourcePlazaView> createState() => _ResourcePlazaViewState();
}

class _ResourcePlazaViewState extends State<ResourcePlazaView> {
  final _searchController = TextEditingController();
  final _resultsScrollController = ScrollController();
  Timer? _searchDebounce;
  int _tab = 0;
  String _query = '';
  String? _category;
  int? _accountSlot;

  @override
  void initState() {
    super.initState();
    _resultsScrollController.addListener(_onResultsScroll);
    ResourceController.shared.addListener(_onResourceChanged);
    ResourceMetaStore.shared.addListener(_onResourceChanged);
    _accountSlot = TdClient.shared.activeSlot;
    unawaited(ResourceController.shared.reloadForAccount(_accountSlot!));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final slot = Provider.of<AccountStore>(context).activeSlot;
    if (slot != _accountSlot) {
      _accountSlot = slot;
      unawaited(ResourceController.shared.reloadForAccount(slot));
    }
  }

  final _resourceRevision = ValueNotifier<int>(0);

  void _onResourceChanged() {
    if (mounted) _resourceRevision.value++;
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _resultsScrollController.dispose();
    ResourceController.shared.removeListener(_onResourceChanged);
    ResourceMetaStore.shared.removeListener(_onResourceChanged);
    _resourceRevision.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onResultsScroll() {
    if (!_resultsScrollController.hasClients ||
        _resultsScrollController.position.extentAfter > 480) {
      return;
    }
    unawaited(ResourceController.shared.loadMoreCatalog());
  }

  void _updateFilter({bool debounce = false}) {
    _searchDebounce?.cancel();
    void load() {
      if (!mounted) return;
      final controller = ResourceController.shared;
      final category = controller.categories.any((c) => c.slug == _category)
          ? _category
          : null;
      if (_resultsScrollController.hasClients) {
        _resultsScrollController.jumpTo(0);
      }
      unawaited(controller.setCatalogFilter(category: category, query: _query));
    }

    if (debounce) {
      _searchDebounce = Timer(const Duration(milliseconds: 300), load);
    } else {
      load();
    }
  }

  @override
  Widget build(BuildContext context) {
    return NavoGlassScaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: SafeArea(
          top: false,
          bottom: false,
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 920),
              child: Column(
                children: [
                  NavHeader(
                    title: AppStrings.t(AppStringKeys.resourcePlazaTitle),
                    automaticallyImplyBack: widget.showBackButton,
                    trailing: _submitEntryButton(context),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                    child: _tabSwitch(context),
                  ),
                  Expanded(
                    child: switch (_tab) {
                      0 => _discover(context),
                      _ => ListenableBuilder(
                        listenable: _resourceRevision,
                        builder: (context, _) => _mine(context),
                      ),
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _tabSwitch(BuildContext context) {
    final c = context.colors;
    return Container(
      height: 38,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: c.divider.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(AppRadius.pill),
      ),
      child: Row(
        children: [
          _seg(context, AppStringKeys.resourceRecommended, 0),
          _seg(context, AppStringKeys.resourceTabMine, 1),
        ],
      ),
    );
  }

  /// 头部「申请上架」入口：提交/更新资源统一走 hisou_bot。
  Widget _submitEntryButton(BuildContext context) {
    return DesktopClickable(
      onTap: () => unawaited(openLink(context, botSubmitLink())),
      borderRadius: BorderRadius.circular(AppRadius.pill),
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: context.colors.action.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(AppRadius.pill),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(HeroAppIcons.plus, size: 14, color: context.colors.action),
            const SizedBox(width: 5),
            Text(
              AppStrings.t(AppStringKeys.resourceApplyListing),
              style: AppTextStyle.caption(
                context.colors.action,
                weight: AppTextWeight.bold,
              ).copyWith(fontSize: AppTextSize.footnote),
            ),
          ],
        ),
      ),
    );
  }

  Widget _seg(BuildContext context, String label, int value) {
    final c = context.colors;
    final selected = _tab == value;
    return Expanded(
      child: DesktopClickable(
        onTap: () => setState(() => _tab = value),
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: Container(
          decoration: BoxDecoration(
            color: selected ? surfaceFill(context) : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.pill - 3),
          ),
          child: Center(
            child: Text(
              AppStrings.t(label),
              style: AppTextStyle.callout(
                selected ? context.colors.action : c.textSecondary,
                weight: AppTextWeight.semibold,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _discover(BuildContext context) => Column(
    children: [
      _searchField(context),
      Expanded(
        child: ListenableBuilder(
          listenable: _resourceRevision,
          builder: (context, _) => _discoverResults(context),
        ),
      ),
    ],
  );

  Widget _discoverResults(BuildContext context) {
    final controller = ResourceController.shared;
    final activeCategory =
        _category != null &&
            controller.categories.any((c) => c.slug == _category)
        ? _category
        : null;
    final entries = controller.catalog;
    return Column(
      children: [
        if (_query.isEmpty)
          _PromoStrip(onTap: (e) => unawaited(_openPromoChat(e))),
        _categoryChips(context),
        Expanded(
          child: _discoverBody(
            context,
            entries,
            waitingForFilter:
                activeCategory != controller.catalogCategory ||
                _query.trim() != controller.catalogQuery,
          ),
        ),
      ],
    );
  }

  /// 推广卡片点击：直接进入对应聊天窗口（解析 chat_id → 加入如需要 → 打开）。
  Future<void> _openPromoChat(ResourceEntry e) async {
    await performResourceJoin(context, e);
  }

  /// 目录完全在线获取：加载中显示 loading；失败提示重试；成功后才渲染
  /// 服务端条目。不回落任何本地占位数据。
  Widget _discoverBody(
    BuildContext context,
    List<ResourceEntry> entries, {
    bool waitingForFilter = false,
  }) {
    final controller = ResourceController.shared;
    if (waitingForFilter ||
        !controller.loaded ||
        (controller.catalogLoading && entries.isEmpty)) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            const SizedBox(height: 12),
            Text(
              ResourceL10n.catalogLoading,
              style: AppTextStyle.footnote(context.colors.textSecondary),
            ),
          ],
        ),
      );
    }
    if (controller.catalogFailed && entries.isEmpty) {
      return _catalogError(context);
    }
    if (entries.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              AppStrings.t(AppStringKeys.resourceEmpty),
              style: TextStyle(color: context.colors.textSecondary),
            ),
            const SizedBox(height: 14),
            _resourceGlassAction(
              prominent: true,
              onPressed: () => unawaited(openLink(context, botSubmitLink())),
              icon: AppIcon(
                HeroAppIcons.plus,
                size: 16,
                color: context.colors.textPrimary,
              ),
              label: Text(AppStrings.t(AppStringKeys.resourceApplyListing)),
            ),
          ],
        ),
      );
    }
    return ListView.builder(
      controller: _resultsScrollController,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 24),
      itemCount: entries.length + (controller.catalogHasMore ? 1 : 0),
      itemBuilder: (context, index) {
        if (index < entries.length) return _resourceTile(entries[index]);
        if (!controller.catalogLoading && !controller.catalogFailed) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) unawaited(controller.loadMoreCatalog());
          });
        }
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 20),
          child: Center(
            child: controller.catalogFailed
                ? TextButton(
                    onPressed: () => unawaited(controller.retryCatalog()),
                    child: Text(ResourceL10n.catalogRetry),
                  )
                : const CircularProgressIndicator(),
          ),
        );
      },
    );
  }

  Widget _catalogError(BuildContext context) {
    final c = context.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            AppStrings.t(AppStringKeys.resourceOpenRetry),
            style: TextStyle(color: c.textSecondary),
          ),
          const SizedBox(height: 14),
          NavoGlassButton(
            prominent: true,
            onPressed: () =>
                unawaited(ResourceController.shared.retryCatalog()),
            child: Text(ResourceL10n.catalogRetry),
          ),
        ],
      ),
    );
  }

  Widget _resourceTile(ResourceEntry e) {
    unawaited(ResourceMetaStore.shared.load(e));
    return _ResourceTile(
      key: ValueKey('entry-${e.id}'),
      entry: e,
      onTap: () => _openDetail(e),
    );
  }

  Widget _searchField(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      child: NavoSearchField(
        controller: _searchController,
        placeholder: AppStrings.t(AppStringKeys.resourceSearchHint),
        autocorrect: true,
        textInputAction: TextInputAction.done,
        onChanged: (value) {
          setState(() => _query = value);
          _updateFilter(debounce: true);
        },
        onClear: () {
          _searchController.clear();
          setState(() => _query = '');
          _updateFilter();
        },
      ),
    );
  }

  Widget _categoryChips(BuildContext context) {
    final c = context.colors;
    final controller = ResourceController.shared;
    final items = <ResourceCategory?>[null, ...controller.categories];
    return SizedBox(
      height: 38,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, index) {
          final cat = items[index];
          final selected = cat == null
              ? _category == null ||
                    !controller.categories.any((c) => c.slug == _category)
              : _category == cat.slug;
          return DesktopClickable(
            onTap: () {
              setState(() => _category = cat?.slug);
              _updateFilter();
            },
            borderRadius: BorderRadius.circular(AppRadius.pill),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected
                    ? context.colors.action.withValues(alpha: 0.16)
                    : c.divider.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(AppRadius.pill),
                border: Border.all(
                  color: selected
                      ? context.colors.action.withValues(alpha: 0.5)
                      : Colors.transparent,
                ),
              ),
              child: Text(
                cat == null
                    ? AppStrings.t(AppStringKeys.resourceRecommended)
                    : ResourceL10n.categoryNameFor(cat.slug, cat.labels),
                style: AppTextStyle.footnote(
                  selected ? context.colors.action : c.textSecondary,
                  weight: AppTextWeight.semibold,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _mine(BuildContext context) {
    final controller = ResourceController.shared;
    final recent = controller.recentEntries.take(10).toList();
    const validStatuses = {
      'pending',
      'approved',
      'rejected',
      'removed',
      'listed',
    };
    final subs = controller.submissions
        .where((s) => validStatuses.contains(s.status))
        .toList();
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
      children: [
        _sectionTitle(context, AppStringKeys.resourceRecent),
        if (recent.isEmpty)
          _emptyLine(context, AppStringKeys.resourceEmpty)
        else
          for (final e in recent) ..._tileWithMeta(e),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: _sectionTitle(context, AppStringKeys.resourceMyGroups),
            ),
            DesktopClickable(
              onTap: () => unawaited(
                ResourceController.shared.syncRemoteSubmissions().then((_) {
                  if (context.mounted && ResourceApi.isConfigured) {
                    showToast(context, ResourceL10n.refreshStatus);
                  }
                }),
              ),
              borderRadius: BorderRadius.circular(AppRadius.small),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                child: Text(
                  ResourceL10n.refreshStatus,
                  style: AppTextStyle.caption(
                    context.colors.action,
                    weight: AppTextWeight.semibold,
                  ).copyWith(fontSize: AppTextSize.footnote),
                ),
              ),
            ),
          ],
        ),
        if (subs.isEmpty)
          _emptyLine(context, AppStringKeys.resourceEmpty)
        else
          for (final s in subs) _submissionTile(context, s),
      ],
    );
  }

  Widget _sectionTitle(BuildContext context, String key) => NavoSectionLabel(
    title: Text(AppStrings.t(key)),
    padding: const EdgeInsetsDirectional.fromSTEB(16, 0, 16, 8),
  );

  Widget _emptyLine(BuildContext context, String key) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 10),
      child: Text(
        AppStrings.t(key),
        style: AppTextStyle.footnote(context.colors.textTertiary),
      ),
    );
  }

  Widget _submissionTile(BuildContext context, ResourceSubmission s) {
    final c = context.colors;
    final listed = s.status == 'listed' || s.status == 'approved';
    return glassCard(
      semantic: GlassSemantic.list,
      margin: const EdgeInsets.only(bottom: 8),
      child: DesktopClickable(
        onTap: () => unawaited(_openSubmissionDetail(s)),
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      s.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.body(
                        c.textPrimary,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                    if (listed && s.metrics != null) ...[
                      const SizedBox(height: 3),
                      _submissionMetricsLine(context, s.metrics!),
                    ],
                    if (s.description.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        s.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption(
                          c.textSecondary,
                        ).copyWith(fontSize: AppTextSize.footnote),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              _KindPill(
                kind:
                    s.kind ??
                    (s.username.toLowerCase().contains('bot')
                        ? 'bot'
                        : 'group'),
              ),
              const SizedBox(width: 8),
              Text(
                AppStrings.t(
                  listed
                      ? AppStringKeys.resourceSubmissionListed
                      : AppStringKeys.resourceSubmissionPending,
                ),
                style: AppTextStyle.caption(
                  listed ? context.colors.action : c.textTertiary,
                  weight: AppTextWeight.semibold,
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.chevron_right_rounded,
                size: 18,
                color: c.textTertiary,
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 群主侧收益摘要：加入/安装/得分，让群主打开「我的」即见收益。
  Widget _submissionMetricsLine(
    BuildContext context,
    Map<String, dynamic> metrics,
  ) {
    final c = context.colors;
    int v(String key) => (metrics[key] as num?)?.toInt() ?? 0;
    final joins = v('joins');
    final installs = v('installs');
    final score = v('score');
    return Wrap(
      spacing: 10,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          '${ResourceL10n.metricsJoins} $joins · ${ResourceL10n.metricsInstalls} $installs',
          style: AppTextStyle.tiny(
            c.textSecondary,
            weight: AppTextWeight.semibold,
          ).copyWith(fontSize: AppTextSize.caption),
        ),
        if (score > 0)
          Text(
            '${ResourceL10n.metricsScore} $score',
            style: AppTextStyle.tiny(
              c.textSecondary,
              weight: AppTextWeight.semibold,
            ).copyWith(fontSize: AppTextSize.caption),
          ),
      ],
    );
  }

  Future<void> _openDetail(ResourceEntry entry) async {
    ResourceController.shared.recordView(entry.id);
    await showGlassSheet<void>(
      context: context,
      scrollMode: OverlayScrollMode.content,
      builder: (_) => _ResourceDetailSheet(entry: entry),
    );
  }

  List<Widget> _tileWithMeta(ResourceEntry e) {
    unawaited(ResourceMetaStore.shared.load(e));
    return [
      _ResourceTile(
        key: ValueKey('entry-${e.id}'),
        entry: e,
        onTap: () => _openDetail(e),
      ),
    ];
  }

  Future<void> _openSubmissionDetail(ResourceSubmission s) async {
    await showGlassSheet<void>(
      context: context,
      scrollMode: OverlayScrollMode.content,
      builder: (_) => _SubmissionDetailSheet(submission: s),
    );
    unawaited(ResourceController.shared.syncRemoteSubmissions());
  }
}

class _ResourceTile extends StatelessWidget {
  const _ResourceTile({super.key, required this.entry, required this.onTap});

  final ResourceEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final meta = ResourceMetaStore.shared.metaFor(entry.id);
    return DesktopClickable(
      onTap: onTap,
      child: glassCard(
        semantic: GlassSemantic.list,
        margin: const EdgeInsets.only(bottom: 8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          child: Row(
            children: [
              PhotoAvatar(
                title: entry.title,
                photo: meta?.photo,
                networkUrl: entry.avatarUrl,
                size: 46,
                square: entry.kind == ResourceKind.group,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            entry.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.body(
                              c.textPrimary,
                              weight: AppTextWeight.semibold,
                            ),
                          ),
                        ),
                        if (entry.recommended) ...[
                          const SizedBox(width: 6),
                          _Badge(
                            label: AppStringKeys.resourceRecommended,
                            color: context.colors.warning,
                          ),
                        ],
                        if (entry.promoted) ...[
                          const SizedBox(width: 6),
                          _Badge(
                            label: AppStringKeys.resourcePromoted,
                            color: context.colors.action,
                          ),
                        ],
                      ],
                    ),
                    if (_countsText(context) != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        _countsText(context)!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.tiny(
                          c.textTertiary,
                          weight: AppTextWeight.semibold,
                        ).copyWith(fontSize: AppTextSize.caption),
                      ),
                    ],
                    const SizedBox(height: 3),
                    Text(
                      entry.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption(
                        c.textSecondary,
                      ).copyWith(fontSize: AppTextSize.footnote),
                    ),
                    const SizedBox(height: 2),
                    if (entry.shareLink case final link? when link.isPublic)
                      Text(
                        link.display,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.tiny(
                          c.textTertiary,
                        ).copyWith(fontSize: AppTextSize.caption),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  NavoGlassButton(
                    height: 34,
                    prominent: true,
                    onPressed: () => unawaited(_join(context)),
                    child: Text(
                      AppStrings.t(
                        entry.kind == ResourceKind.bot
                            ? AppStringKeys.resourceOpen
                            : AppStringKeys.resourceJoin,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _join(BuildContext context) async {
    // 直接加入未打开详情：补记一次浏览，保证浏览/加入归因一致。
    ResourceController.shared.recordView(entry.id);
    final ok = await performResourceJoin(context, entry);
    if (context.mounted && ok) {
      showToast(context, AppStringKeys.resourceJoined);
    }
  }

  String? _countsText(BuildContext context) {
    final m = ResourceMetaStore.shared.metaFor(entry.id);
    String fmt(int v) => NumberFormat.compact(
      locale: Localizations.localeOf(context).toLanguageTag(),
    ).format(v);
    switch (entry.kind) {
      case ResourceKind.channel:
        final c = entry.verifiedMemberCount ?? m?.memberCount;
        if (c == null || c <= 0) return null;
        return AppStrings.t(AppStringKeys.chatInfoSubscriberCount, {
          'value1': fmt(c),
        });
      case ResourceKind.group:
        final c = entry.verifiedMemberCount ?? m?.memberCount;
        final o = entry.verifiedOnlineCount ?? m?.onlineCount;
        if (c != null && c > 0 && o != null && o > 0) {
          return AppStrings.t(AppStringKeys.chatMemberCountOnline, {
            'value1': fmt(c),
            'value2': fmt(o),
          });
        }
        if (c != null && c > 0) {
          return AppStrings.t(AppStringKeys.chatMemberCount, {
            'value1': fmt(c),
          });
        }
        return null;
      case ResourceKind.bot:
        final mau = m?.botMau;
        if (mau == null || mau <= 0) return null;
        return AppStrings.t(AppStringKeys.botMonthlyActiveUsers, {
          'value1': fmt(mau),
        });
    }
  }
}

/// 顶部推广横条：横向滑动卡片；多条时自动轮播，用户触摸时暂停片刻再恢复。
class _PromoStrip extends StatefulWidget {
  const _PromoStrip({required this.onTap});

  final ValueChanged<ResourceEntry> onTap;

  @override
  State<_PromoStrip> createState() => _PromoStripState();
}

class _PromoStripState extends State<_PromoStrip> {
  final ScrollController _controller = ScrollController();
  Timer? _timer;
  bool _visualActive = false;
  static const _autoPlayInterval = Duration(milliseconds: 3600);
  static const _resumeDelay = Duration(seconds: 3);
  static const _cardExtent = 220.0; // 卡片宽 210 + 间距 10

  List<ResourceEntry> get _promoted =>
      ResourceController.shared.promotedEntries;

  @override
  void initState() {
    super.initState();
    _startAutoPlay();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _startAutoPlay() {
    _timer?.cancel();
    if (!_visualActive) return;
    if (_promoted.length < 2) return;
    _timer = Timer.periodic(_autoPlayInterval, (_) {
      if (!mounted || !_controller.hasClients) return;
      if (_promoted.length < 2) return;
      final pos = _controller.position;
      final next = pos.pixels + _cardExtent >= pos.maxScrollExtent
          ? 0.0
          : pos.pixels + _cardExtent;
      _controller.animateTo(
        next,
        duration: const Duration(milliseconds: 420),
        curve: Curves.easeOutCubic,
      );
    });
  }

  bool _onScrollNotification(ScrollNotification n) {
    // 用户拖动时暂停自动轮播，松手片刻后恢复。
    if (n is ScrollStartNotification && n.dragDetails != null) {
      _timer?.cancel();
      _timer = Timer(_resumeDelay, _startAutoPlay);
    }
    return false;
  }

  @override
  Widget build(BuildContext context) => ViewportVisibility(
    useGlobalBounds: true,
    onVisibilityChanged: (active) {
      _visualActive = active;
      _startAutoPlay();
    },
    builder: (context, _) => _buildContent(context),
  );

  Widget _buildContent(BuildContext context) {
    final promoted = _promoted;
    if (promoted.isEmpty) return const SizedBox.shrink();
    for (final e in promoted) {
      unawaited(ResourceMetaStore.shared.load(e));
    }
    return SizedBox(
      height: 100,
      child: NotificationListener<ScrollNotification>(
        onNotification: _onScrollNotification,
        child: ListView.separated(
          controller: _controller,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
          itemCount: promoted.length,
          separatorBuilder: (_, _) => const SizedBox(width: 10),
          itemBuilder: (context, index) {
            final e = promoted[index];
            return _PromoCard(
              entry: e,
              meta: ResourceMetaStore.shared.metaFor(e.id),
              onTap: () => widget.onTap(e),
            );
          },
        ),
      ),
    );
  }
}

/// 顶部推广横条卡片：付费推广位独立展示。
class _PromoCard extends StatelessWidget {
  const _PromoCard({
    required this.entry,
    required this.meta,
    required this.onTap,
  });

  final ResourceEntry entry;
  final ResourceEntryMeta? meta;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      width: 210,
      // 与列表资源卡同款玻璃样式，保持推广位与全站视觉一致。
      child: glassCard(
        semantic: GlassSemantic.list,
        margin: EdgeInsets.zero,
        borderRadius: BorderRadius.circular(AppRadius.card),
        child: DesktopClickable(
          onTap: onTap,
          borderRadius: BorderRadius.circular(AppRadius.card),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                PhotoAvatar(
                  title: entry.title,
                  photo: meta?.photo,
                  networkUrl: entry.avatarUrl,
                  size: 42,
                  square: entry.kind == ResourceKind.group,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              entry.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.footnote(
                                c.textPrimary,
                                weight: AppTextWeight.semibold,
                              ).copyWith(fontSize: AppTextSize.callout),
                            ),
                          ),
                          const SizedBox(width: 6),
                          _Badge(
                            label: AppStringKeys.resourcePromoted,
                            color: context.colors.action,
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      if (entry.shareLink case final link? when link.isPublic)
                        Text(
                          link.display,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.tiny(c.textSecondary),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Badge extends StatelessWidget {
  const _Badge({required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1.5),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.13),
        borderRadius: BorderRadius.circular(AppRadius.small),
      ),
      child: Text(
        AppStrings.t(label),
        style: AppTextStyle.tiny(
          color,
          weight: AppTextWeight.bold,
        ).copyWith(fontSize: 9.5),
      ),
    );
  }
}

class _ResourceDetailSheet extends StatefulWidget {
  const _ResourceDetailSheet({required this.entry});

  final ResourceEntry entry;

  @override
  State<_ResourceDetailSheet> createState() => _ResourceDetailSheetState();
}

class _ResourceDetailSheetState extends State<_ResourceDetailSheet> {
  bool _joining = false;
  bool _joined = false;

  @override
  void initState() {
    super.initState();
    unawaited(ResourceMetaStore.shared.load(widget.entry));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final e = widget.entry;
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: c.textTertiary.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      PhotoAvatar(
                        title: e.title,
                        photo: ResourceMetaStore.shared.metaFor(e.id)?.photo,
                        networkUrl: e.avatarUrl,
                        size: 64,
                        square: e.kind == ResourceKind.group,
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              e.title,
                              style: AppTextStyle.bodyLarge(
                                c.textPrimary,
                                weight: AppTextWeight.bold,
                              ).copyWith(fontSize: 18),
                            ),
                            const SizedBox(height: 2),
                            if (e.shareLink case final link? when link.isPublic)
                              Text(
                                link.display,
                                style: AppTextStyle.footnote(c.textSecondary),
                              ),
                            const SizedBox(height: 6),
                            if (_detailCounts(context) != null) ...[
                              Text(
                                _detailCounts(context)!,
                                style: AppTextStyle.caption(
                                  c.textTertiary,
                                  weight: AppTextWeight.semibold,
                                ).copyWith(fontSize: AppTextSize.footnote),
                              ),
                              const SizedBox(height: 6),
                            ],
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                if (e.recommended)
                                  _Badge(
                                    label: AppStringKeys.resourceRecommended,
                                    color: context.colors.warning,
                                  ),
                                if (e.promoted)
                                  _Badge(
                                    label: AppStringKeys.resourcePromoted,
                                    color: context.colors.action,
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Text(
                    e.description,
                    style: AppTextStyle.callout(
                      c.textPrimary,
                    ).copyWith(fontSize: AppTextSize.body, height: 1.45),
                  ),
                  const SizedBox(height: 16),
                  _LinkRow(entry: e),
                  const SizedBox(height: 16),
                  _promoteGuideSection(context),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 16),
              child: SizedBox(
                width: double.infinity,
                child: _resourceGlassAction(
                  prominent: true,
                  onPressed: _joining ? null : () => unawaited(_join()),
                  icon: _joining
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Icon(
                          _joined
                              ? NavoGlyph.check
                              : Icons.arrow_forward_rounded,
                          size: 20,
                        ),
                  label: Text(
                    AppStrings.t(
                      _joined
                          ? AppStringKeys.resourceJoined
                          : e.kind == ResourceKind.bot
                          ? AppStringKeys.resourceOpen
                          : AppStringKeys.resourceJoin,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  String? _detailCounts(BuildContext context) {
    final m = ResourceMetaStore.shared.metaFor(widget.entry.id);
    String fmt(int v) => NumberFormat.compact(
      locale: Localizations.localeOf(context).toLanguageTag(),
    ).format(v);
    final e = widget.entry;
    switch (e.kind) {
      case ResourceKind.channel:
        final c = e.verifiedMemberCount ?? m?.memberCount;
        if (c == null || c <= 0) return null;
        return AppStrings.t(AppStringKeys.chatInfoSubscriberCount, {
          'value1': fmt(c),
        });
      case ResourceKind.group:
        final c = e.verifiedMemberCount ?? m?.memberCount;
        final o = e.verifiedOnlineCount ?? m?.onlineCount;
        if (c != null && c > 0 && o != null && o > 0) {
          return AppStrings.t(AppStringKeys.chatMemberCountOnline, {
            'value1': fmt(c),
            'value2': fmt(o),
          });
        }
        if (c != null && c > 0) {
          return AppStrings.t(AppStringKeys.chatMemberCount, {
            'value1': fmt(c),
          });
        }
        return null;
      case ResourceKind.bot:
        final mau = m?.botMau;
        if (mau == null || mau <= 0) return null;
        return AppStrings.t(AppStringKeys.botMonthlyActiveUsers, {
          'value1': fmt(mau),
        });
    }
  }

  Future<void> _join() async {
    if (_joining) return;
    setState(() => _joining = true);
    final ok = await performResourceJoin(context, widget.entry);
    if (!mounted) return;
    setState(() {
      _joining = false;
      if (ok) _joined = true;
    });
    if (ok) {
      Navigator.of(context).pop();
      showToast(context, AppStringKeys.resourceJoined);
    }
  }

  /// 引导区：提示所有者到对应群/频道/Bot 资料页提交推广。
  Widget _promoteGuideSection(BuildContext context) {
    final c = context.colors;
    final e = widget.entry;
    // 三态：群主已提交（claimed）/ 采集待提交（有采集来源）/ 普通引导。
    final submitted = e.claimStatus == 'claimed';
    final collected = !submitted && e.claimSource.trim().isNotEmpty;
    final source = e.claimSource.trim();
    // 已收录走 Bot 资料刷新；尚未收录走投稿或认领。
    final accent = submitted ? context.colors.success : context.colors.action;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(AppRadius.control),
        border: Border.all(color: accent.withValues(alpha: 0.28)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                submitted
                    ? Icons.verified_rounded
                    : collected
                    ? Icons.inventory_2_rounded
                    : Icons.workspace_premium_rounded,
                size: 18,
                color: accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  AppStrings.t(
                    submitted
                        ? AppStringKeys.resourcePromoteGuideListedTitle
                        : collected
                        ? AppStringKeys.resourcePromoteGuideCollectedTitle
                        : AppStringKeys.resourcePromoteGuideTitle,
                  ),
                  style: AppTextStyle.callout(
                    c.textPrimary,
                    weight: AppTextWeight.bold,
                  ),
                ),
              ),
              if (source.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: c.divider.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    AppStrings.t(
                      submitted
                          ? AppStringKeys.resourceSourceSubmitted
                          : AppStringKeys.resourceSourceCollected,
                      submitted ? const {} : {'value1': source},
                    ),
                    style: AppTextStyle.tiny(
                      c.textSecondary,
                      weight: AppTextWeight.semibold,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            AppStrings.t(
              submitted
                  ? AppStringKeys.resourcePromoteGuideListedHint
                  : collected
                  ? AppStringKeys.resourcePromoteGuideCollectedHint
                  : AppStringKeys.resourcePromoteGuideHint,
              collected ? {'value1': source} : const {},
            ),
            style: AppTextStyle.caption(
              c.textSecondary,
            ).copyWith(fontSize: AppTextSize.footnote, height: 1.4),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: _resourceGlassAction(
              onPressed: () => unawaited(
                openLink(
                  context,
                  submitted && e.chatId != null && e.chatId != 0
                      ? botRefreshLink(e.chatId!)
                      : botSubmitLink(e.username),
                ),
              ),
              icon: const Icon(Icons.smart_toy_rounded, size: 18),
              label: Text(
                AppStrings.t(
                  submitted
                      ? AppStringKeys.resourceAvatarRefresh
                      : AppStringKeys.resourcePromoteGuideBot,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

(String, Color) _resourceKindStyle(String kind) => switch (kind) {
  'channel' => (AppStringKeys.resourceKindChannel, const Color(0xFF30B0C7)),
  'bot' => (AppStringKeys.resourceKindBot, const Color(0xFFAF52DE)),
  _ => (AppStringKeys.resourceKindGroup, AppTheme.brand),
};

/// 执行加入：公开资源搜索并 joinChat；私密资源走邀请链接；
/// 已在群/待审核不报错仍打开；仅真正新加入（或 Bot 打开）才计互动分。
Future<bool> performResourceJoin(BuildContext context, ResourceEntry e) async {
  final overlay = Overlay.maybeOf(context);
  if (overlay == null) return false;
  if (!TdClient.shared.isActiveAccountReady) {
    showToastOverlay(
      overlay,
      AppStrings.t(AppStringKeys.resourceOpenLoginRequired),
    );
    return false;
  }
  var rateLimited = false;
  for (var attempt = 0; attempt < 2; attempt++) {
    if (!context.mounted) return false;
    final result = await _joinOnce(overlay, context, e);
    switch (result) {
      case _JoinResult.success:
        return true;
      case _JoinResult.rateLimited:
        rateLimited = true;
        // 429（FLOOD_WAIT）：按 Telegram 返回的等待秒数重试一次。
        await Future<void>.delayed(Duration(seconds: _lastFloodWaitSeconds));
        continue;
      case _JoinResult.failed:
        return false;
    }
  }
  if (rateLimited) {
    showToastOverlay(
      overlay,
      AppStrings.t(AppStringKeys.resourceOpenRateLimited),
    );
  }
  return false;
}

/// 最近一次 429 的等待秒数（FLOOD_WAIT），用于自动重试。
int _lastFloodWaitSeconds = 3;

int _parseFloodWait(String message) {
  final m = RegExp(r'\d+').firstMatch(message);
  if (m != null) {
    final v = int.tryParse(m.group(0)!);
    if (v != null && v > 0) return v.clamp(1, 30);
  }
  return 3;
}

enum _JoinResult { success, failed, rateLimited }

Future<_JoinResult> _joinOnce(
  OverlayState overlay,
  BuildContext context,
  ResourceEntry e,
) async {
  var resolveFailed = false;
  try {
    int chatId = 0;
    var joinedNow = false;
    final isPublic =
        e.username.trim().isNotEmpty && !e.username.startsWith('entry-');
    final invite = isPublic ? '' : (e.inviteLink?.trim() ?? '');
    if (invite.isNotEmpty) {
      try {
        final info = await TdClient.shared.query({
          '@type': 'checkChatInviteLink',
          'invite_link':
              TelegramLinkParser.parse(invite)?.normalizedUrl ?? invite,
        });
        chatId = info.int64('chat_id') ?? 0;
        if (chatId == 0) throw StateError('resolve failed');
        await TdClient.shared.query({
          '@type': 'joinChatByInviteLink',
          'invite_link':
              TelegramLinkParser.parse(invite)?.normalizedUrl ?? invite,
        });
        joinedNow = true;
      } catch (_) {
        if (chatId == 0) {
          resolveFailed = true;
          rethrow;
        }
      }
    } else {
      // 优先用服务端预解析的 chat_id（或头像解析时缓存的 chatId）按 id
      // 加入，避免 searchPublicChat 触发 Telegram 429 限流。
      chatId = e.chatId ?? ResourceMetaStore.shared.metaFor(e.id)?.chatId ?? 0;
      if (chatId == 0) {
        final res = await TdClient.shared.query({
          '@type': 'searchPublicChat',
          'username': e.username,
        });
        chatId = res.int64('id') ?? 0;
      }
      if (chatId == 0) throw StateError('resolve failed');
      if (e.kind != ResourceKind.bot) {
        try {
          await TdClient.shared.query({'@type': 'joinChat', 'chat_id': chatId});
          joinedNow = true;
        } catch (_) {}
      }
    }
    if (e.kind != ResourceKind.bot && joinedNow) {
      ResourceController.shared.recordJoin(e.id);
    } else if (e.kind == ResourceKind.bot) {
      // Bot 无法“加入”：打开视为等价互动（按设备/日去重）。
      ResourceController.shared.recordJoin(e.id);
    }
    if (context.mounted) {
      NavoRouter.openChatById(context, chatId: chatId, title: e.title);
    }
    return _JoinResult.success;
  } catch (err) {
    // 具体错误写入调试日志，便于定位；用户侧按原因给出明确提示。
    developer.log('[plaza] join ${e.username} failed: $err', name: 'navo');
    final String msg;
    if (err is TdError) {
      if (err.code == 429) {
        _lastFloodWaitSeconds = _parseFloodWait(err.message);
        showToastOverlay(
          overlay,
          AppStrings.t(AppStringKeys.resourceOpenRateLimited),
        );
        return _JoinResult.rateLimited;
      } else if (err.code == 401) {
        msg = AppStringKeys.resourceOpenLoginRequired;
      } else if (err.message.toLowerCase().contains('network') ||
          err.message.toLowerCase().contains('connection') ||
          err.message.toLowerCase().contains('migration')) {
        msg = AppStringKeys.resourceOpenRetry;
      } else {
        msg = AppStringKeys.resourceOpenFailed;
      }
    } else if (err is TimeoutException) {
      msg = AppStringKeys.resourceOpenRetry;
    } else {
      msg = resolveFailed
          ? AppStringKeys.resourceInviteInvalid
          : AppStringKeys.resourceOpenFailed;
    }
    if (kDebugMode) {
      // 调试期把具体错误展示在提示里，便于用户回报根因。
      showToastOverlay(
        overlay,
        '${AppStrings.t(msg)}\n($err)',
        visibleFor: const Duration(milliseconds: 4200),
      );
    } else {
      showToastOverlay(overlay, AppStrings.t(msg));
    }
    return _JoinResult.failed;
  }
}

class _KindPill extends StatelessWidget {
  const _KindPill({required this.kind, this.fontSize = 11});

  final String? kind;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final (label, color) = _resourceKindStyle(kind ?? 'group');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        AppStrings.t(label),
        style: AppTextStyle.caption(
          color,
          weight: AppTextWeight.semibold,
        ).copyWith(fontSize: fontSize),
      ),
    );
  }
}

class _SubmissionDetailSheet extends StatefulWidget {
  const _SubmissionDetailSheet({required this.submission});

  final ResourceSubmission submission;

  @override
  State<_SubmissionDetailSheet> createState() => _SubmissionDetailSheetState();
}

class _SubmissionDetailSheetState extends State<_SubmissionDetailSheet> {
  bool _referralBusy = false;
  bool _metricsLoading = false;
  bool _avatarRefreshing = false;
  String? _token;
  Map<String, dynamic>? _metrics;

  ResourceSubmission get s => widget.submission;
  bool get _listed =>
      (s.status == 'listed' || s.status == 'approved') && s.entryId != null;

  String _formatTime(int secs) {
    final dt = DateTime.fromMillisecondsSinceEpoch(secs * 1000).toLocal();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} '
        '${two(dt.hour)}:${two(dt.minute)}';
  }

  /// 复用已有推广 token，没有再创建（避免每次点击触发 token_limit）。
  Future<String?> _ensureToken() async {
    if (_token != null && _token!.isNotEmpty) return _token;
    final entryId = s.entryId;
    if (entryId == null) return null;
    final clientId = await ResourceController.shared.getOrCreateClientId();
    var token = await ResourceApi.fetchMyReferral(
      entryDbId: entryId,
      clientId: clientId,
      ownerTg: ResourceController.shared.boundTgUserId,
    );
    token ??= await ResourceApi.createReferral(
      entryDbId: entryId,
      clientId: clientId,
      ownerTg: ResourceController.shared.boundTgUserId,
    );
    if (token != null && token.isNotEmpty) _token = token;
    return _token;
  }

  Future<void> _copyReferral() async {
    if (_referralBusy || s.entryId == null) return;
    setState(() => _referralBusy = true);
    try {
      final token = await _ensureToken();
      if (token == null || token.isEmpty) {
        if (mounted) showToast(context, ResourceL10n.referralFailed);
        return;
      }
      // 直接复制 Bot 链接：用户按「开始」即记录 open + 待归因安装。
      final url =
          'https://navo.social/${ResourceApi.promoBotUsername}?start=navo_install_$token';
      await Clipboard.setData(ClipboardData(text: url));
      if (mounted) showToast(context, ResourceL10n.referralCopied);
    } finally {
      if (mounted) setState(() => _referralBusy = false);
    }
  }

  Future<void> _loadMetrics() async {
    if (_metricsLoading) return;
    setState(() => _metricsLoading = true);
    try {
      final token = await _ensureToken();
      if (token == null || token.isEmpty) {
        if (mounted) showToast(context, ResourceL10n.referralFailed);
        return;
      }
      final metrics = await ResourceApi.referralMetrics(token);
      if (mounted) {
        setState(() => _metrics = metrics);
      }
    } finally {
      if (mounted) setState(() => _metricsLoading = false);
    }
  }

  Future<void> _refreshAvatar() async {
    final entryId = s.entryId;
    if (_avatarRefreshing || entryId == null) return;
    setState(() => _avatarRefreshing = true);
    try {
      final clientId = await ResourceController.shared.getOrCreateClientId();
      final result = await ResourceApi.refreshEntryAvatar(
        entryDbId: entryId,
        ownerTg: ResourceController.shared.boundTgUserId,
        clientId: clientId,
      );
      if (!mounted) return;
      showToast(
        context,
        result == 'ok'
            ? AppStringKeys.resourceAvatarRefreshed
            : result == 'bot_required'
            ? AppStringKeys.resourceRefreshBotRequired
            : AppStringKeys.resourceAvatarRefreshFailed,
      );
      if (result == 'ok') {
        // 刷新目录与收录，让新头像生效。
        unawaited(
          ResourceController.shared.reloadForAccount(
            TdClient.shared.activeSlot,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _avatarRefreshing = false);
    }
  }

  String _kindLabel() => AppStrings.t(switch (s.kind) {
    'channel' => AppStringKeys.resourceKindChannel,
    'bot' => AppStringKeys.resourceKindBot,
    _ => AppStringKeys.resourceKindGroup,
  });

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final listed = s.status == 'listed' || s.status == 'approved';
    return SafeArea(
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const SizedBox(height: 10),
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: c.textTertiary.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          s.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.bodyLarge(
                            c.textPrimary,
                            weight: AppTextWeight.bold,
                          ).copyWith(fontSize: 18),
                        ),
                      ),
                      const SizedBox(width: 10),
                      _KindPill(
                        kind:
                            s.kind ??
                            (s.username.toLowerCase().contains('bot')
                                ? 'bot'
                                : 'group'),
                        fontSize: AppTextSize.caption,
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: listed
                              ? context.colors.action.withValues(alpha: 0.14)
                              : c.divider.withValues(alpha: 0.5),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          AppStrings.t(
                            listed
                                ? AppStringKeys.resourceSubmissionListed
                                : AppStringKeys.resourceSubmissionPending,
                          ),
                          style: AppTextStyle.caption(
                            listed ? context.colors.action : c.textSecondary,
                            weight: AppTextWeight.semibold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  _infoRow(context, ResourceL10n.categoryName(s.category)),
                  if (s.createdAt > 0)
                    _infoRow(context, _formatTime(s.createdAt)),
                  if (s.reviewNote != null && s.reviewNote!.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      ResourceL10n.reviewNote,
                      style: AppTextStyle.footnote(
                        c.textSecondary,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      s.reviewNote!,
                      style: AppTextStyle.footnote(
                        c.textPrimary,
                      ).copyWith(fontSize: AppTextSize.callout, height: 1.4),
                    ),
                  ],
                  if (s.description.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      s.description,
                      style: AppTextStyle.footnote(
                        c.textSecondary,
                      ).copyWith(fontSize: AppTextSize.callout, height: 1.45),
                    ),
                  ],
                  const SizedBox(height: 14),
                  glassSurface(
                    semantic: GlassSemantic.card,
                    borderRadius: BorderRadius.circular(AppRadius.control),
                    child: Padding(
                      padding: const EdgeInsets.all(13),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              color: context.colors.action.withValues(
                                alpha: 0.14,
                              ),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.trending_up_rounded,
                              size: 18,
                              color: context.colors.action,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              AppStrings.t(
                                _listed
                                    ? AppStringKeys.resourceMotivationListed
                                    : AppStringKeys.resourceMotivationPending,
                                _listed ? {'value1': _kindLabel()} : const {},
                              ),
                              style: AppTextStyle.caption(c.textSecondary)
                                  .copyWith(
                                    fontSize: AppTextSize.footnote,
                                    height: 1.45,
                                  ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_listed) ...[
                    const SizedBox(height: 18),
                    Row(
                      children: [
                        Expanded(
                          child: _resourceGlassAction(
                            onPressed: _referralBusy
                                ? null
                                : () => unawaited(_copyReferral()),
                            icon: _referralBusy
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(NavoGlyph.link, size: 18),
                            label: Text(ResourceL10n.referralCopy),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _resourceGlassAction(
                            prominent: true,
                            onPressed: _metricsLoading
                                ? null
                                : () => unawaited(_loadMetrics()),
                            icon: _metricsLoading
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(Icons.bar_chart_rounded, size: 18),
                            label: Text(ResourceL10n.metricsTitle),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _resourceGlassAction(
                            onPressed: _avatarRefreshing
                                ? null
                                : () => unawaited(_refreshAvatar()),
                            icon: _avatarRefreshing
                                ? const SizedBox(
                                    width: 16,
                                    height: 16,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                    ),
                                  )
                                : const Icon(NavoGlyph.arrowsRotate, size: 18),
                            label: Text(
                              AppStrings.t(AppStringKeys.resourceAvatarRefresh),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    if (_metrics != null) _metricsCard(context),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _infoRow(BuildContext context, String value) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(value, style: AppTextStyle.footnote(c.textSecondary)),
    );
  }

  Widget _metricsCard(BuildContext context) {
    final c = context.colors;
    final totals = _metrics?['totals'];
    if (totals is! Map) return const SizedBox.shrink();
    int v(String key) => (totals[key] as num?)?.toInt() ?? 0;
    final opens = v('opens');
    final views = v('views');
    final joins = v('joins');
    final installs = v('installs');
    final score = v('score');
    return glassSurface(
      semantic: GlassSemantic.card,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  ResourceL10n.metricsTitle,
                  style: AppTextStyle.callout(
                    c.textPrimary,
                    weight: AppTextWeight.bold,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _metricCell(context, ResourceL10n.metricsOpen, opens),
                _metricCell(context, ResourceL10n.metricsViews, views),
                _metricCell(context, ResourceL10n.metricsJoins, joins),
                _metricCell(context, ResourceL10n.metricsInstalls, installs),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                Text(
                  ResourceL10n.metricsScore,
                  style: AppTextStyle.caption(
                    c.textSecondary,
                  ).copyWith(fontSize: AppTextSize.footnote),
                ),
                const Spacer(),
                Text(
                  '$score',
                  style: AppTextStyle.bodyLarge(
                    context.colors.action,
                    weight: AppTextWeight.bold,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _metricCell(BuildContext context, String label, int value) {
    final c = context.colors;
    return Expanded(
      child: Column(
        children: [
          Text(
            '$value',
            style: AppTextStyle.title(
              c.textPrimary,
              weight: AppTextWeight.bold,
            ),
          ),
          const SizedBox(height: 2),
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.tiny(
              c.textTertiary,
            ).copyWith(fontSize: AppTextSize.caption),
          ),
        ],
      ),
    );
  }
}

class _LinkRow extends StatelessWidget {
  const _LinkRow({required this.entry});

  final ResourceEntry entry;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final invite = entry.shareLink;
    if (invite == null) return const SizedBox.shrink();
    final link = invite.url;
    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
            decoration: BoxDecoration(
              color: c.divider.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            child: Text(
              invite.display,
              style: AppTextStyle.footnote(c.textSecondary),
            ),
          ),
        ),
        const SizedBox(width: 8),
        DesktopClickable(
          onTap: () async {
            await Clipboard.setData(ClipboardData(text: link));
            if (context.mounted) {
              showToast(context, AppStringKeys.resourcePromoCopied);
            }
          },
          borderRadius: BorderRadius.circular(AppRadius.control),
          child: Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: c.divider.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            child: AppIcon(HeroAppIcons.copy, size: 18, color: c.textPrimary),
          ),
        ),
        const SizedBox(width: 8),
        DesktopClickable(
          onTap: () => unawaited(shareTextLink(context, link)),
          borderRadius: BorderRadius.circular(AppRadius.control),
          child: Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: c.divider.withValues(alpha: 0.35),
              borderRadius: BorderRadius.circular(AppRadius.control),
            ),
            child: AppIcon(HeroAppIcons.share, size: 18, color: c.textPrimary),
          ),
        ),
      ],
    );
  }
}
