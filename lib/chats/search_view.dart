//
//  search_view.dart
//
//  Global chat search — empty query shows Frequent strip (Saved + top users)
//  then Recent (searchRecentlyFoundChats) with official subtitles (members /
//  subscribers / last-seen) and unread badges. Typed query sections Chats /
//  People / Messages. Opening a hit pushes ChatView so search stays for back.
//

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../ai/completions_client.dart';
import '../app/bounded_lru_map.dart';
import '../app/chat_open_request.dart';
import '../app/navo_router.dart';
import '../chat/chat_view.dart';
import '../chat/chat_state_store.dart';
import '../components/search_field.dart';
import '../components/app_icons.dart';
import '../components/auto_pagination_trigger.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/entity_name_line.dart';
import '../components/modern_ui.dart';
import '../components/navo_glass_components.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/telegram_language_controller.dart';
import '../theme/glass_surface_style.dart';
import '../settings/app_lock_controller.dart';
import '../settings/download_list_tiles.dart';
import '../settings/download_manager_controller.dart';
import '../summary/summary_controller.dart';
import '../summary/summary_history.dart';
import '../chat/chat_picker_search.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/telegram_entity_store.dart';
import '../tdlib/td_flood_guard.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';
import '../theme/navo_motion.dart';
import '../theme/theme_controller.dart';
import 'chat_row_view.dart';
import 'recent_search_store.dart';
import 'search_ui_controller.dart';

enum SearchViewTab {
  chats,
  downloads,
  smart,
  posts,
  media,
  links,
  files,
  music,
  voice,
}

_SearchTab _searchTabFromPublic(SearchViewTab tab) => switch (tab) {
  SearchViewTab.chats => _SearchTab.chats,
  SearchViewTab.downloads => _SearchTab.downloads,
  SearchViewTab.smart => _SearchTab.smart,
  SearchViewTab.posts => _SearchTab.posts,
  SearchViewTab.media => _SearchTab.media,
  SearchViewTab.links => _SearchTab.links,
  SearchViewTab.files => _SearchTab.files,
  SearchViewTab.music => _SearchTab.music,
  SearchViewTab.voice => _SearchTab.voice,
};

class SearchView extends StatefulWidget {
  const SearchView({
    super.key,
    this.showBackButton = true,
    this.initialQuery,
    this.initialTab = SearchViewTab.chats,
  });

  final bool showBackButton;
  final String? initialQuery;
  final SearchViewTab initialTab;

  @override
  State<SearchView> createState() => _SearchViewState();
}

class _SearchViewState extends State<SearchView> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _resultsFocus = FocusNode(debugLabel: 'Search results');
  final _highlightedResultKey = GlobalKey();
  final _scrollController = ScrollController();
  final _vm = _SearchViewModel();
  final _downloads = DownloadManagerController.shared;
  final SearchUiController _ui = SearchUiController();
  Timer? _searchDebounce;
  _SearchTab get _tab => _SearchTab.values[_ui.tabIndex];
  set _tab(_SearchTab value) => _ui.setTabIndex(value.index);
  String get _query => _ui.query;
  set _query(String value) => _ui.setQuery(value);
  int? _highlightIndex;
  int _openingGeneration = 0;

  @override
  void initState() {
    super.initState();
    _tab = _searchTabFromPublic(widget.initialTab);
    _downloads.initialize();
    _downloads.addListener(_onDownloadsChanged);
    _vm.smartEnricher = _enrichSmartHits;
    final initial = widget.initialQuery?.trim() ?? '';
    if (initial.isNotEmpty) {
      _query = initial;
      _controller.text = initial;
    }
    _vm.addListener(() {
      if (!mounted) return;
      if (_vm.consumeRateLimited()) {
        showToast(context, AppStringKeys.resourceOpenRateLimited);
      }
      final rows = _visibleRows();
      {
        if (_highlightIndex != null && rows.isNotEmpty) {
          _highlightIndex = _highlightIndex!.clamp(0, rows.length - 1);
        } else if (rows.isEmpty) {
          _highlightIndex = null;
        }
      }
      _resultsRevision.value++;
    });
    _vm.search(_query, _tab);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      Future.delayed(const Duration(milliseconds: 250), () {
        if (mounted) _focus.requestFocus();
      });
    });
  }

  final _resultsRevision = ValueNotifier<int>(0);

  void _onDownloadsChanged() {
    if (mounted && _tab == _SearchTab.downloads) _resultsRevision.value++;
  }

  Future<List<_SearchHit>> _enrichSmartHits(
    String query,
    List<_SearchHit> hits,
  ) async {
    if (!mounted) return hits;
    final summary = context.read<SummaryController>();
    if (!summary.isConfigured) return hits;
    final buf = StringBuffer();
    for (var i = 0; i < hits.length; i++) {
      final h = hits[i];
      buf.writeln(
        '${i + 1}. chat=${h.chatId ?? 0} msg=${h.message?.id ?? 0} '
        'title=${h.title} text=${h.subtitle.replaceAll('\n', ' ')}',
      );
    }
    try {
      final lang = AiCompletionsClient.languageHint(summaryUiLanguageCode());
      final text = await AiCompletionsClient.complete(
        controller: summary,
        system:
            '''
You rerank messenger search hits for relevance to the query.
Reply in $lang only for the "why" text.
Return up to 8 lines: chatId|messageId|short why
The "why" must be a brief phrase in $lang (max 16 words), no English labels like "Mention:" or "Chat with user" unless the UI language is English.
Only use ids from the corpus. No preamble.
''',
        user: 'Query: $query\nHits:\n$buf',
        temperature: 0.1,
      );
      final byKey = {
        for (final h in hits) '${h.chatId ?? 0}:${h.message?.id ?? 0}': h,
      };
      final ranked = <_SearchHit>[];
      final seen = <String>{};
      for (final line in text.split(RegExp(r'\r?\n'))) {
        final parts = line.trim().split('|');
        if (parts.length < 2) continue;
        final chatId =
            int.tryParse(parts[0].replaceAll(RegExp(r'[^0-9-]'), '')) ?? 0;
        final messageId =
            int.tryParse(parts[1].replaceAll(RegExp(r'[^0-9-]'), '')) ?? 0;
        final key = '$chatId:$messageId';
        final hit =
            byKey[key] ?? hits.where((h) => h.chatId == chatId).firstOrNull;
        if (hit == null || !seen.add('${hit.chatId}:${hit.message?.id}')) {
          continue;
        }
        final why = parts.length > 2 ? parts.sublist(2).join('|').trim() : '';
        ranked.add(
          why.isEmpty
              ? hit
              : hit.withSubtitle(
                  why.length > 80 ? '${why.substring(0, 80)}…' : why,
                ),
        );
      }
      if (ranked.isEmpty) return hits;
      // Append leftovers so nothing disappears.
      for (final h in hits) {
        final key = '${h.chatId}:${h.message?.id}';
        if (seen.add(key)) ranked.add(h);
      }
      return ranked;
    } on AiCompletionsException {
      return hits;
    } catch (_) {
      return hits;
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _vm.smartEnricher = null;
    _downloads.removeListener(_onDownloadsChanged);
    _controller.dispose();
    _focus.dispose();
    _resultsFocus.dispose();
    _scrollController.dispose();
    _resultsRevision.dispose();
    _ui.dispose();
    _vm.dispose();
    super.dispose();
  }

  List<_SearchRow> _visibleRows() => _vm.rowsFor(_tab, _query);

  void _updateQuery(String query) {
    _searchDebounce?.cancel();
    _searchDebounce = null;
    setState(() {
      _query = query;
      _highlightIndex = null;
    });
    _vm.updateQuery(query);
    if (query.trim().isEmpty) {
      _vm.search(query, _tab);
      return;
    }
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      _searchDebounce = null;
      _vm.search(query, _tab);
    });
  }

  void _clearQuery() {
    _controller.clear();
    _updateQuery('');
  }

  void _onEscape() {
    if (_query.isNotEmpty) {
      _clearQuery();
      return;
    }
    Navigator.of(context).pop();
  }

  void _moveHighlight(int delta) {
    final rows = _visibleRows().whereType<_SearchHitRow>().toList();
    if (rows.isEmpty) return;
    setState(() {
      final current = _highlightIndex ?? (delta > 0 ? -1 : rows.length);
      _highlightIndex = (current + delta).clamp(0, rows.length - 1);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final context = _highlightedResultKey.currentContext;
      if (mounted && context != null) {
        unawaited(
          Scrollable.ensureVisible(
            context,
            alignmentPolicy: delta > 0
                ? ScrollPositionAlignmentPolicy.keepVisibleAtEnd
                : ScrollPositionAlignmentPolicy.keepVisibleAtStart,
          ),
        );
      }
    });
  }

  void _activateHighlight() {
    final hits = _visibleRows().whereType<_SearchHitRow>().toList();
    final i = _highlightIndex;
    if (i == null || i < 0 || i >= hits.length) return;
    unawaited(_open(hits[i].hit));
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _ui,
      builder: (context, _) => _build(context),
    );
  }

  Widget _build(BuildContext context) {
    return glass.GlassPage(
      enableBackgroundSampling: false,
      child: EscDismissible(
        onEscape: _onEscape,
        autofocus: false,
        child: Shortcuts(
          shortcuts: <ShortcutActivator, Intent>{
            const SingleActivator(LogicalKeyboardKey.arrowDown):
                const _SearchNavigateIntent(1),
            const SingleActivator(LogicalKeyboardKey.arrowUp):
                const _SearchNavigateIntent(-1),
            const SingleActivator(LogicalKeyboardKey.enter):
                const _SearchActivateIntent(),
            const SingleActivator(LogicalKeyboardKey.numpadEnter):
                const _SearchActivateIntent(),
          },
          child: Actions(
            actions: <Type, Action<Intent>>{
              _SearchNavigateIntent:
                  TextInputGuardedAction<_SearchNavigateIntent>(
                    onInvoke: (intent) {
                      _moveHighlight(intent.delta);
                      return null;
                    },
                  ),
              _SearchActivateIntent:
                  TextInputGuardedAction<_SearchActivateIntent>(
                    onInvoke: (_) {
                      _activateHighlight();
                      return null;
                    },
                  ),
            },
            child: CupertinoPageScaffold(
              backgroundColor: opaqueSurfaceColor(context),
              child: ChatWallpaperLayer(
                child: NavoFixedChrome(
                  header: MotionCue(
                    initial: true,
                    kind: MotionKind.expand,
                    anchor: Alignment.centerRight,
                    child: _header(),
                  ),
                  body: Focus(
                    focusNode: _resultsFocus,
                    child: ListenableBuilder(
                      listenable: _resultsRevision,
                      builder: (context, _) => _results(
                        EdgeInsets.only(
                          bottom: MediaQuery.paddingOf(context).bottom,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    final c = context.colors;
    return SearchToolbar(
      onBack: widget.showBackButton ? () => Navigator.of(context).pop() : null,
      bottom: _tabBar(),
      field: NavoSearchSurface(
        onClear: _query.isEmpty ? null : _clearQuery,
        editor: CupertinoTextField(
          controller: _controller,
          focusNode: _focus,
          autocorrect: false,
          textInputAction: TextInputAction.search,
          style: AppTextStyle.body(c.textPrimary),
          placeholder: AppStrings.t(AppStringKeys.topicChatSearch),
          placeholderStyle: AppTextStyle.body(glassFieldHintColor(context)),
          padding: EdgeInsets.zero,
          decoration: null,
          onChanged: _updateQuery,
          onSubmitted: isDesktopPlatform
              ? (query) {
                  if (_searchDebounce != null) {
                    _searchDebounce?.cancel();
                    _searchDebounce = null;
                    _vm.search(query, _tab);
                  }
                  _resultsFocus.requestFocus();
                  if (_highlightIndex == null) _moveHighlight(1);
                }
              : null,
        ),
      ),
    );
  }

  Widget _results(EdgeInsets padding) {
    final c = context.colors;
    if (context.watch<AppLockController>().decoyMode) {
      return _empty(AppStringKeys.chatsSearchNoResults);
    }
    if (_tab == _SearchTab.downloads) {
      return Container(
        color: c.background,
        child: DownloadListBody(
          controller: _downloads,
          query: _query,
          padding: padding + const EdgeInsets.fromLTRB(12, 14, 12, 24),
        ),
      );
    }
    final rows = _visibleRows();
    final emptyQuery = _query.trim().isEmpty;
    // Empty-home (Recent/People) never blocks on a full-screen spinner — like
    // official Telegram — show placeholder until the first snapshot arrives.
    if (_vm.isLoading(_tab) &&
        rows.isEmpty &&
        !(emptyQuery && _tab == _SearchTab.chats)) {
      return Container(
        color: c.groupedBackground,
        alignment: Alignment.center,
        child: const SizedBox(
          width: 22,
          height: 22,
          child: CupertinoActivityIndicator(radius: 11),
        ),
      );
    }
    if (rows.isEmpty && !_vm.canLoadMore(_tab)) {
      return _empty(
        emptyQuery
            ? AppStringKeys.chatsSearchPlaceholder
            : AppStringKeys.chatsSearchNoResults,
      );
    }

    final hitRows = rows.whereType<_SearchHitRow>().toList();
    final list = ListView.builder(
      controller: _scrollController,
      padding: padding,
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount:
          rows.length +
          ((_vm.canLoadMore(_tab) ||
                  _vm.isLoadingMore(_tab) ||
                  _vm.loadMoreFailed(_tab))
              ? 1
              : 0),
      itemBuilder: (context, i) {
        if (i >= rows.length) {
          return AutoPaginationTrigger(
            hasMore: _vm.canLoadMore(_tab),
            loading: _vm.isLoadingMore(_tab),
            failed: _vm.loadMoreFailed(_tab),
            pageKey: _vm.paginationKey(_tab),
            scopeKey: '${_tab.name}:${_vm.chatScope}:${_vm.currentQuery}',
            onLoadMore: () => _vm.loadMore(_tab),
            onRetry: () => unawaited(_vm.loadMore(_tab)),
          );
        }
        final row = rows[i];
        if (row is _SearchHeaderRow) {
          return _sectionHeader(row);
        }
        if (row is _SearchFrequentStripRow) {
          return _frequentStrip(row.hits);
        }
        if (row is _SearchHitRow) {
          final hitIndex = hitRows.indexOf(row);
          final highlighted = _highlightIndex == hitIndex;
          return Column(
            key: highlighted ? _highlightedResultKey : null,
            mainAxisSize: MainAxisSize.min,
            children: [
              DesktopClickable.row(
                onTap: () => unawaited(_open(row.hit)),
                hoverColor: highlighted
                    ? c.hover.withValues(alpha: 0.14)
                    : null,
                child: ColoredBox(
                  color: highlighted
                      ? c.hover.withValues(alpha: 0.10)
                      : Colors.transparent,
                  // Recent rows need the trailing clear-X; ChatRowView alone
                  // does not show it.
                  child: row.recent || row.hit.chat == null
                      ? _hitRow(row.hit, recent: row.recent)
                      : ChatRowView(chat: row.hit.chat!),
                ),
              ),
              const InsetDivider(leadingInset: 78),
            ],
          );
        }
        return const SizedBox.shrink();
      },
    );
    return Container(
      color: c.background,
      child: Scrollbar(
        controller: _scrollController,
        thumbVisibility: isDesktopPlatform,
        child: MotionCue(
          initial: !emptyQuery,
          event: (_tab, emptyQuery),
          kind: MotionKind.pane,
          child: list,
        ),
      ),
    );
  }

  Widget _sectionHeader(_SearchHeaderRow row) {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 14, 12, 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              row.title,
              style: AppTextStyle.footnote(c.textTertiary),
            ),
          ),
          if (row.onClear != null)
            DesktopClickable(
              onTap: () => unawaited(_confirmClearRecent(row.onClear!)),
              borderRadius: BorderRadius.circular(AppRadius.small),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                child: Text(
                  AppStrings.t(AppStringKeys.chatsSearchClearRecent),
                  style: AppTextStyle.footnote(c.linkBlue),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _confirmClearRecent(VoidCallback onClear) async {
    final ok = await confirmDialog(
      context,
      title: AppStrings.t(AppStringKeys.chatsSearchClearRecentTitle),
      message: AppStrings.t(AppStringKeys.chatsSearchClearRecentMessage),
      confirmText: AppStrings.t(AppStringKeys.chatsSearchClearRecent),
      destructive: true,
    );
    if (!mounted || !ok) return;
    onClear();
  }

  /// Official empty-home: large circular avatars in a horizontal scroller
  /// (Saved Messages first, then frequent peers). No section title — matches
  /// official Telegram empty search.
  Widget _frequentStrip(List<_SearchHit> hits) {
    final c = context.colors;
    // 56 avatar + 6 gap + 2×12×1.15 text ≈ 89.6; + padding 12+8 → need ≥110.
    return SizedBox(
      height: 112,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
        itemCount: hits.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (context, i) {
          final hit = hits[i];
          final saved = hit.chat?.isSavedMessages == true;
          final label = saved
              ? AppStrings.t(AppStringKeys.savedMessagesTitle)
              : hit.title;
          return DesktopClickable(
            onTap: () => unawaited(_open(hit)),
            borderRadius: BorderRadius.circular(AppRadius.control),
            child: SizedBox(
              width: 72,
              child: Column(
                children: [
                  if (saved)
                    Container(
                      width: 56,
                      height: 56,
                      decoration: BoxDecoration(
                        color: context.colors.action,
                        shape: BoxShape.circle,
                      ),
                      alignment: Alignment.center,
                      child: AppIcon(
                        HeroAppIcons.thumbtack,
                        size: 26,
                        color: context.colors.onAction,
                      ),
                    )
                  else
                    PhotoAvatar(title: hit.title, photo: hit.photo, size: 56),
                  const SizedBox(height: 6),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.center,
                      style: AppTextStyle.caption(
                        c.textPrimary,
                      ).copyWith(height: 1.15),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _open(_SearchHit hit) async {
    // Pointer and keyboard activation can both arrive before Navigator has
    // installed the next route. Coalesce on a microtask so the last explicit
    // choice wins instead of stacking duplicate ChatViews.
    final openingGeneration = ++_openingGeneration;
    _focus.unfocus();
    await Future<void>.delayed(Duration.zero);
    if (!mounted || openingGeneration != _openingGeneration) return;
    // Always push onto the nearest Navigator (phone root stack or split-pane
    // nested navigator) so SearchView stays underneath and back returns here.
    // Do not call onOpenChat — that replaces the detail pane and destroys search.
    if (hit.message != null && hit.chatId != null) {
      final chatId = hit.chatId!;
      unawaited(
        _vm.addRecentlyFound(chatId, hit: hit.chat != null ? hit : null),
      );
      final title = hit.sourceTitle;
      final resolved = title.isEmpty ? hit.title : title;
      NavoRouter.openChatRequest(
        context,
        ChatOpenRequest(
          chatId: chatId,
          title: resolved,
          targetMessageId: hit.message!.id,
          chat: hit.chat,
          seedMessage: hit.message,
          source: ChatOpenSource.search,
        ),
      );
      if (mounted && openingGeneration == _openingGeneration) {
        unawaited(_vm.refreshChatUnread(chatId));
      }
      return;
    }
    final chat = hit.chat;
    if (chat != null) {
      unawaited(_vm.addRecentlyFound(chat.id, hit: hit));
      final title = chat.isSavedMessages
          ? AppStrings.t(AppStringKeys.savedMessagesTitle)
          : chat.title;
      NavoRouter.openChatRequest(
        context,
        ChatOpenRequest(
          chatId: chat.id,
          title: title,
          chat: chat,
          source: ChatOpenSource.search,
        ),
      );
      if (mounted && openingGeneration == _openingGeneration) {
        unawaited(_vm.refreshChatUnread(chat.id));
      }
      return;
    }
    final userId = hit.userId;
    if (userId == null) return;
    // 未建聊天的联系人：立即 push 过渡页，createPrivateChat 在后台解析，
    // 转场动画不再被网络往返阻塞（与其它 tab 的即时转场一致）。
    int? resolvedId;
    await NavoRouter.pushPage<void>(
      context,
      _OpeningPrivateChatPage(
        userId: userId,
        title: hit.title,
        vm: _vm,
        onResolved: (id) => resolvedId = id,
      ),
    );
    if (mounted &&
        openingGeneration == _openingGeneration &&
        resolvedId != null) {
      unawaited(_vm.refreshChatUnread(resolvedId!));
    }
  }

  Widget _hitRow(_SearchHit hit, {bool recent = false}) {
    final c = context.colors;
    final chat = hit.chat;
    final thumb = _hitThumb(hit);
    final showNames = hit.showsUsernames;
    final showUnread =
        recent &&
        chat != null &&
        (chat.unreadCount > 0 ||
            chat.isMarkedUnread ||
            chat.unreadMentionCount > 0);
    return Container(
      constraints: const BoxConstraints(minHeight: 66),
      padding: const EdgeInsets.symmetric(horizontal: 14),
      color: c.background,
      child: Row(
        children: [
          thumb,
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (hit.message case final msg?
                    when msg.textEntities.isNotEmpty && hit.title == msg.text)
                  Text.rich(
                    messagePreviewSpan(
                      hit.title.replaceAll('\n', ' '),
                      source: msg,
                      style: AppTextStyle.bodyLarge(
                        c.textPrimary,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                else
                  EntityNameLine(
                    name: hit.title,
                    nameStyle: AppTextStyle.bodyLarge(
                      c.textPrimary,
                      weight: AppTextWeight.semibold,
                    ),
                    isPremium: chat?.peerIsPremium ?? false,
                    emojiStatusId: chat?.peerEmojiStatusId ?? 0,
                    isVerified: chat?.isVerified ?? false,
                    isScam: chat?.isScam ?? false,
                    isFake: chat?.isFake ?? false,
                    brandEmojiId: chat?.brandEmojiId ?? 0,
                    showEmojiStatus: context
                        .watch<ThemeController>()
                        .showPremiumEmojiStatus,
                    badgeSize: 14,
                    emojiStatusSize: 18,
                    animateEmojiStatus: true,
                    emojiStatusIsGift:
                        chat?.peerEmojiStatusIsCollectible ?? false,
                  ),
                if (hit.subtitle.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text.rich(
                    messagePreviewSpan(
                      hit.subtitle,
                      source: hit.message ?? chat?.lastChatMessage,
                      style: AppTextStyle.footnote(c.textSecondary),
                    ),
                    maxLines: showNames ? null : 1,
                    overflow: showNames
                        ? TextOverflow.clip
                        : TextOverflow.ellipsis,
                    style: AppTextStyle.footnote(c.textSecondary),
                  ),
                ],
              ],
            ),
          ),
          if (showUnread) ...[
            const SizedBox(width: 8),
            if (chat.unreadMentionCount > 0)
              UnreadBadge(
                count: chat.unreadMentionCount,
                mention: true,
                muted: chat.isMuted,
              )
            else if (chat.unreadCount > 0)
              UnreadBadge(count: chat.unreadCount, muted: chat.isMuted)
            else if (chat.isMarkedUnread)
              Container(
                width: 10,
                height: 10,
                decoration: BoxDecoration(
                  color: context.colors.action,
                  shape: BoxShape.circle,
                ),
              ),
          ],
          if (recent && chat != null)
            DesktopClickable(
              onTap: () => unawaited(_vm.removeRecentlyFound(chat.id)),
              borderRadius: BorderRadius.circular(AppRadius.small),
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: AppIcon(
                  HeroAppIcons.xmark,
                  size: 16,
                  color: c.textTertiary,
                ),
              ),
            )
          else if (hit.timeLabel.isNotEmpty) ...[
            const SizedBox(width: 10),
            Text(hit.timeLabel, style: AppTextStyle.footnote(c.textTertiary)),
          ],
        ],
      ),
    );
  }

  Widget _hitThumb(_SearchHit hit) {
    final image = hit.thumbnail ?? hit.photo;
    if (hit.chat != null || hit.userId != null && hit.message == null) {
      final circleGroups = context
          .watch<ThemeController>()
          .circularGroupAvatars;
      return PhotoAvatar(
        title: hit.title,
        photo: hit.photo,
        size: 54,
        square: hit.chat?.usesSquareAvatar == true && !circleGroups,
      );
    }
    if (image != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(AppRadius.small),
        child: SizedBox(
          width: 54,
          height: 54,
          child: Stack(
            fit: StackFit.expand,
            children: [
              TDImage(photo: image),
              if (hit.message?.video != null)
                Center(
                  child: Container(
                    width: 26,
                    height: 26,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: const Color(0xFF000000).withValues(alpha: 0.50),
                      shape: BoxShape.circle,
                    ),
                    child: const AppIcon(
                      HeroAppIcons.play,
                      size: 13,
                      color: Color(0xFFFFFFFF),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    }
    return Container(
      width: 54,
      height: 54,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: hit.tint.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Icon(hit.icon, size: 24, color: hit.tint),
    );
  }

  Widget _empty(String text) {
    return EmptyState(
      title: text,
      icon: HeroAppIcons.magnifyingGlass,
      compact: true,
    );
  }

  Widget _tabBar() {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Row(
                children: [
                  for (final tab in _SearchTab.values) _tabButton(tab),
                ],
              ),
            ),
          ),
          if (_tab.filter != null)
            PopupMenuButton<String>(
              icon: Icon(
                _vm.chatScope == null ? Icons.filter_list : Icons.filter_alt,
                color: _vm.chatScope == null
                    ? context.colors.textSecondary
                    : context.colors.action,
              ),
              initialValue: _vm.chatScope ?? '',
              onSelected: (scope) {
                _searchDebounce?.cancel();
                setState(() => _highlightIndex = null);
                _vm.changeChatScope(scope, _query, _tab);
              },
              itemBuilder: (_) => [
                for (final entry in const {
                  '': AppStringKeys.resourceCatAll,
                  'searchMessagesChatTypeFilterPrivate':
                      AppStringKeys.autoReactionPrivate,
                  'searchMessagesChatTypeFilterGroup':
                      AppStringKeys.chatFoldersIncludeGroups,
                  'searchMessagesChatTypeFilterChannel':
                      AppStringKeys.chatFoldersIncludeChannels,
                }.entries)
                  CheckedPopupMenuItem(
                    value: entry.key,
                    checked: entry.key == (_vm.chatScope ?? ''),
                    child: Text(AppStrings.t(entry.value)),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _tabButton(_SearchTab tab) {
    final c = context.colors;
    final selected = _tab == tab;
    return DesktopClickable(
      onTap: () {
        if (_tab == tab) return;
        setState(() {
          _tab = tab;
          _highlightIndex = null;
        });
        _searchDebounce?.cancel();
        _searchDebounce = null;
        _vm.search(_query, tab);
      },
      borderRadius: BorderRadius.circular(AppRadius.small),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: SizedBox(
          height: 44,
          child: Stack(
            alignment: Alignment.center,
            children: [
              AnimatedDefaultTextStyle(
                duration: AppMotion.duration(
                  context,
                  const Duration(milliseconds: 160),
                ),
                style: AppTextStyle.body(
                  selected ? context.colors.action : c.textSecondary,
                  weight: selected ? AppTextWeight.bold : AppTextWeight.medium,
                ),
                child: Text(tab.label, maxLines: 1),
              ),
              Positioned(
                bottom: 4,
                child: AnimatedContainer(
                  duration: AppMotion.duration(
                    context,
                    const Duration(milliseconds: 160),
                  ),
                  width: selected ? 18 : 0,
                  height: 3,
                  decoration: BoxDecoration(
                    color: context.colors.action,
                    borderRadius: BorderRadius.circular(2),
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

class _SearchNavigateIntent extends Intent {
  const _SearchNavigateIntent(this.delta);
  final int delta;
}

class _SearchActivateIntent extends Intent {
  const _SearchActivateIntent();
}

enum _SearchTab {
  chats,
  downloads,
  smart,
  posts,
  media,
  links,
  files,
  music,
  voice;

  String get label => switch (this) {
    _SearchTab.chats => AppStrings.t(AppStringKeys.audioSearchChatTab),
    _SearchTab.downloads => AppStrings.t(AppStringKeys.searchTabDownloads),
    _SearchTab.smart => AppStrings.t(AppStringKeys.searchTabSmart),
    _SearchTab.posts => telegramText(
      AppStringKeys.chatSearchMessageResultLabel,
    ).replaceAll('[', '').replaceAll(']', ''),
    _SearchTab.media => telegramText(AppStringKeys.sharedMediaPhotosAndVideos),
    _SearchTab.links => telegramText(AppStringKeys.sharedMediaLinks),
    _SearchTab.files => telegramText(AppStringKeys.topicPostContentFile),
    _SearchTab.music => AppStrings.t(AppStringKeys.profileDetailMusic),
    _SearchTab.voice => telegramText(AppStringKeys.sharedMediaVoice),
  };

  String? get filter => switch (this) {
    _SearchTab.chats => null,
    _SearchTab.downloads => null,
    _SearchTab.smart => 'searchMessagesFilterEmpty',
    _SearchTab.posts => 'searchMessagesFilterEmpty',
    _SearchTab.media => 'searchMessagesFilterPhotoAndVideo',
    _SearchTab.links => 'searchMessagesFilterUrl',
    _SearchTab.files => 'searchMessagesFilterDocument',
    _SearchTab.music => 'searchMessagesFilterAudio',
    _SearchTab.voice => 'searchMessagesFilterVoiceNote',
  };
}

sealed class _SearchRow {}

class _SearchHeaderRow extends _SearchRow {
  _SearchHeaderRow(this.title, {this.onClear});
  final String title;
  final VoidCallback? onClear;
}

class _SearchHitRow extends _SearchRow {
  _SearchHitRow(this.hit, {this.recent = false});
  final _SearchHit hit;
  final bool recent;
}

/// Official empty-home: horizontal frequent contacts (Saved + top people).
class _SearchFrequentStripRow extends _SearchRow {
  _SearchFrequentStripRow(this.hits);
  final List<_SearchHit> hits;
}

/// Per-account empty-home snapshot (Recent + frequent people).
///
/// Survives [SearchView] dispose for instant reopen, but MUST be keyed by
/// [TdClient.activeSlot] — a single global list was shared across accounts
/// and even written into the wrong slot's SharedPreferences on switch.
class _EmptyHomeSession {
  List<_SearchHit> recent = [];
  List<_SearchHit> people = [];
  DateTime? loadedAt;
  int? recentRevision;
  int? meUserId;
}

/// Drops in-memory global-search caches (all account slots). Safe to call from
/// account switch / logout; disk prefs stay per-slot.
void resetGlobalSearchSessionCaches() => _SearchViewModel.resetSessions();

class _SearchViewModel extends ChangeNotifier {
  _SearchViewModel() {
    _updatesSub = ChatStateStore.shared.changes.listen(_onChatStateChange);
    _entitySub = TelegramEntityStore.shared.changes.listen(_onEntityChange);
  }

  bool _rateLimited = false;

  /// 最近一次搜索是否被限流（UI 消费后清零）。
  bool consumeRateLimited() {
    final v = _rateLimited;
    _rateLimited = false;
    return v;
  }

  void _flagRateLimited() {
    if (_rateLimited) return;
    _rateLimited = true;
    notifyListeners();
  }

  static final Map<int, _EmptyHomeSession> _sessions = {};

  static void resetSessions() => _sessions.clear();

  _EmptyHomeSession get _session =>
      _sessions.putIfAbsent(_ownerSlot, _EmptyHomeSession.new);

  // A view model always owns its original account's snapshot.
  List<_SearchHit> get _sessionRecent => _session.recent;
  set _sessionRecent(List<_SearchHit> value) => _session.recent = value;
  List<_SearchHit> get _sessionPeople => _session.people;
  set _sessionPeople(List<_SearchHit> value) => _session.people = value;
  DateTime? get _sessionEmptyHomeAt => _session.loadedAt;
  set _sessionEmptyHomeAt(DateTime? value) => _session.loadedAt = value;
  int? get _cachedMeUserId => _session.meUserId;
  set _cachedMeUserId(int? value) => _session.meUserId = value;

  /// Horizontal frequent strip: Saved + this many top people (official ~5–10).
  /// Keeping this small avoids wiping the Recent list via dedupe.
  static const int _frequentPeopleLimit = 8;
  static const Duration _emptyHomeCacheTtl = Duration(seconds: 45);

  /// Per-account mirror of recently-found chat ids. TDLib's list can come back
  /// empty after a cold start; SharedPreferences survives process death.
  static const int _recentLimit = RecentSearchStore.limit;

  StreamSubscription<ChatStateChange>? _updatesSub;
  StreamSubscription<TelegramEntityChange>? _entitySub;
  final int _ownerSlot = TdClient.shared.activeSlot;
  final int? _ownerClient = TdClient.shared.clientId(
    TdClient.shared.activeSlot,
  );
  late final _recentStore = RecentSearchStore(
    accountSlot: _ownerSlot,
    isValid: () =>
        _ownerClient != null &&
        TdClient.shared.clientId(_ownerSlot) == _ownerClient,
    query: (request) => TdClient.shared.queryTo(
      request,
      _ownerClient!,
      timeout: const Duration(seconds: 5),
    ),
  );
  final _entityRuns = Expando<Object>();
  bool get _currentAccount =>
      !_disposed &&
      _ownerSlot == TdClient.shared.activeSlot &&
      _ownerClient == TdClient.shared.clientId(_ownerSlot);
  final Map<_SearchTab, List<_SearchHit>> _results = {
    for (final tab in _SearchTab.values) tab: <_SearchHit>[],
  };
  final Map<_SearchTab, String?> _cachedQuery = {
    for (final tab in _SearchTab.values) tab: null,
  };
  final Map<_SearchTab, int> _runIds = {
    for (final tab in _SearchTab.values) tab: 0,
  };

  /// Recent lookups are reusable while results own their displayed summaries.
  /// Only the peer identity is needed for subtitle and badge updates.
  final _chatCache = BoundedLruMap<int, ChatSummary>(maximumSize: 256);
  static final _chatTypes = Expando<Map<String, dynamic>>();
  List<_SearchHit> _recent = [];
  List<_SearchHit> _people = [];
  List<_SearchHit> _chats = [];
  List<_SearchHit> _contacts = [];
  List<_SearchHit> _messagePreview = [];
  final Set<_SearchTab> _loading = {};
  final Set<_SearchTab> _loadingMore = {};
  final Set<_SearchTab> _loadMoreFailed = {};
  final Map<_SearchTab, ({String main, String archive})> _messageOffsets = {};
  String _currentQuery = '';
  String? chatScope;
  void changeChatScope(String scope, String query, _SearchTab tab) {
    final next = scope.isEmpty ? null : scope;
    if (chatScope == next) return;
    chatScope = next;
    _invalidateAllCaches();
    search(query, tab);
  }

  bool _disposed = false;

  /// Optional AI rerank for the Smart tab (wired from SearchView).
  Future<List<_SearchHit>> Function(String query, List<_SearchHit> hits)?
  smartEnricher;

  bool isLoading(_SearchTab tab) => _loading.contains(tab);
  String get currentQuery => _currentQuery;
  bool isLoadingMore(_SearchTab tab) => _loadingMore.contains(tab);
  bool loadMoreFailed(_SearchTab tab) => _loadMoreFailed.contains(tab);
  bool canLoadMore(_SearchTab tab) {
    final offsets = _messageOffsets[tab];
    return offsets != null &&
        (offsets.main.isNotEmpty || offsets.archive.isNotEmpty);
  }

  String paginationKey(_SearchTab tab) {
    final offsets = _messageOffsets[tab];
    return offsets == null ? '' : '${offsets.main}|${offsets.archive}';
  }

  @override
  void dispose() {
    _disposed = true;
    _updatesSub?.cancel();
    _entitySub?.cancel();
    _updatesSub = null;
    super.dispose();
  }

  void _onEntityChange(TelegramEntityChange change) {
    if (!_currentAccount || change.accountSlot != _ownerSlot) return;
    if (!const {
      TelegramEntityType.user,
      TelegramEntityType.basicGroup,
      TelegramEntityType.basicGroupFullInfo,
      TelegramEntityType.supergroup,
      TelegramEntityType.supergroupFullInfo,
    }.contains(change.type))
      return;
    final store = TelegramEntityStore.shared;
    var changed = false;
    if (change.type == TelegramEntityType.user) {
      final user = store.cached(change.type, change.id);
      if (user == null || user['navo_partial'] == true) return;
      List<_SearchHit> project(List<_SearchHit> hits) {
        List<_SearchHit>? updated;
        for (var i = 0; i < hits.length; i++) {
          final hit = hits[i];
          if (hit.chat != null || hit.userId != change.id) continue;
          (updated ??= [...hits])[i] = _SearchHit.user(change.id, user);
        }
        changed |= updated != null;
        return updated ?? hits;
      }

      _people = project(_people);
      _contacts = project(_contacts);
      _sessionPeople = project(_sessionPeople);
    }
    final updatedChats = <int>{};
    for (final summary in _displayedChats) {
      final type = _chatTypes[summary];
      final relevant = switch (change.type) {
        TelegramEntityType.user => type?.int64('user_id') == change.id,
        TelegramEntityType.basicGroup ||
        TelegramEntityType.basicGroupFullInfo =>
          type?.int64('basic_group_id') == change.id,
        TelegramEntityType.supergroup ||
        TelegramEntityType.supergroupFullInfo =>
          type?.int64('supergroup_id') == change.id,
        _ => false,
      };
      if (!relevant || !updatedChats.add(summary.id)) continue;
      changed = true;
      final entity = store.cached(change.type, change.id);
      if (entity != null &&
          (change.type == TelegramEntityType.user ||
              change.type == TelegramEntityType.supergroup)) {
        final badges = TDParse.verificationBadges(entity);
        summary.isVerified = badges.verified;
        summary.isScam = badges.scam;
        summary.isFake = badges.fake;
        summary.brandEmojiId = badges.brandEmojiId;
        if (change.type == TelegramEntityType.user) {
          summary.peerIsPremium = entity.boolean('is_premium') ?? false;
          summary.peerIsDeleted = TDParse.isDeletedUser(entity);
        }
      }
      final run = Object();
      _entityRuns[summary] = run;
      unawaited(() async {
        final subtitle = await _officialRecentSubtitle(type, summary);
        if (!_currentAccount ||
            _entityRuns[summary] != run ||
            !_displayedChats.any((chat) => identical(chat, summary))) {
          return;
        }
        _replaceChatSummary(summary.id, summary, subtitle: subtitle);
        _notify();
      }());
    }
    if (changed) _notify();
  }

  void _onChatStateChange(ChatStateChange change) {
    if (!_currentAccount || change.key.accountSlot != _ownerSlot) {
      return;
    }
    final id = change.key.chatId;
    final summary = _knownChat(id);
    if (summary == null) return;
    final raw = ChatStateStore.shared
        .state(id, accountSlot: change.key.accountSlot)
        ?.raw;
    if (raw == null) return;
    final parsed = TDParse.chat(raw);
    if (parsed == null) return;
    TDParse.applyChatSummaryFields(summary, parsed, change.fields);
    _markSavedIfNeeded(summary);
    _chatTypes[summary] = raw.obj('type') ?? _chatTypes[summary];
    if (_replaceChatSummary(summary.id, summary)) _notify();
  }

  ChatSummary? _knownChat(int id) {
    final cached = _chatCache[id];
    if (cached != null) return cached;
    for (final displayed in _displayedChats) {
      if (displayed.id == id) return displayed;
    }
    return null;
  }

  Iterable<ChatSummary> get _displayedChats sync* {
    for (final hits in [
      _recent,
      _people,
      _chats,
      _sessionRecent,
      _sessionPeople,
    ]) {
      for (final hit in hits) {
        if (hit.chat case final chat?) yield chat;
      }
    }
  }

  /// Force-refresh unread badges for one chat (e.g. after popping ChatView).
  Future<void> refreshChatUnread(int chatId) async {
    if (_disposed || chatId == 0) return;
    try {
      await ChatStateStore.shared.refreshChat(chatId);
    } catch (_) {}
  }

  bool _replaceChatSummary(
    int chatId,
    ChatSummary summary, {
    String? subtitle,
  }) {
    var changed = false;
    final names = subtitle == null ? null : _cachedNames(summary);
    List<_SearchHit> replace(List<_SearchHit> hits) {
      List<_SearchHit>? updated;
      for (var i = 0; i < hits.length; i++) {
        final hit = hits[i];
        if (hit.chat?.id != chatId) continue;
        (updated ??= [...hits])[i] = _SearchHit.chat(
          summary,
          subtitle: hit.showsUsernames
              ? names == null
                    ? hit.subtitle
                    : names.isEmpty
                    ? subtitle
                    : TDParse.usernameLabel(names)
              : subtitle ?? hit.subtitle,
          showsUsernames: hit.showsUsernames && names?.isEmpty != true,
        );
      }
      changed |= updated != null;
      return updated ?? hits;
    }

    _recent = replace(_recent);
    _sessionRecent = replace(_sessionRecent);
    _people = replace(_people);
    _sessionPeople = replace(_sessionPeople);
    _chats = replace(_chats);
    return changed;
  }

  /// Soft-refresh unread on session Recent without waiting for empty-home TTL.
  Future<void> refreshRecentUnreadBadges() async {
    if (_disposed) return;
    final ids = <int>{
      for (final h in _recent)
        if (h.chat != null) h.chat!.id,
      for (final h in _sessionRecent)
        if (h.chat != null) h.chat!.id,
    };
    if (ids.isEmpty) return;
    await Future.wait([
      for (final id in ids)
        () async {
          try {
            await ChatStateStore.shared.refreshChat(id);
          } catch (_) {}
        }(),
    ]);
  }

  void _notify() {
    if (_disposed) return;
    notifyListeners();
  }

  bool _hasCache(_SearchTab tab, String query) => _cachedQuery[tab] == query;

  List<_SearchRow> rowsFor(_SearchTab tab, String query) {
    final trimmed = query.trim();
    if (!_hasCache(tab, trimmed)) return const [];
    if (tab == _SearchTab.chats) {
      if (trimmed.isEmpty) {
        // Official order: Frequent (horizontal) first, then Recent (list).
        final rows = <_SearchRow>[];
        if (_people.isNotEmpty) {
          rows.add(_SearchFrequentStripRow(List<_SearchHit>.of(_people)));
        }
        if (_recent.isNotEmpty) {
          rows.add(
            _SearchHeaderRow(
              AppStrings.t(AppStringKeys.chatsSearchRecent),
              onClear: () => unawaited(clearRecentlyFound()),
            ),
          );
          for (final h in _recent) {
            rows.add(_SearchHitRow(h, recent: true));
          }
        }
        return rows;
      }
      final rows = <_SearchRow>[];
      if (_chats.isNotEmpty) {
        rows.add(
          _SearchHeaderRow(AppStrings.t(AppStringKeys.chatsSearchSectionChats)),
        );
        for (final h in _chats) {
          rows.add(_SearchHitRow(h));
        }
      }
      if (_contacts.isNotEmpty) {
        rows.add(
          _SearchHeaderRow(AppStrings.t(AppStringKeys.chatsSearchPeople)),
        );
        for (final h in _contacts) {
          rows.add(_SearchHitRow(h));
        }
      }
      if (_messagePreview.isNotEmpty) {
        rows.add(
          _SearchHeaderRow(
            AppStrings.t(AppStringKeys.chatsSearchSectionMessages),
          ),
        );
        for (final h in _messagePreview) {
          rows.add(_SearchHitRow(h));
        }
      }
      return rows;
    }
    return [
      for (final h in _results[tab] ?? const <_SearchHit>[]) _SearchHitRow(h),
    ];
  }

  /// Query changed: drop all tab caches and fetch [tab].
  void search(String q, _SearchTab tab) {
    updateQuery(q);
    ensureLoaded(_currentQuery, tab);
  }

  void updateQuery(String q) {
    _rateLimited = false;
    final trimmed = q.trim();
    if (trimmed != _currentQuery) {
      _invalidateAllCaches();
      _currentQuery = trimmed;
    }
  }

  /// Tab switch / same query: reuse cache when present.
  void ensureLoaded(String q, _SearchTab tab) {
    final trimmed = q.trim();
    _currentQuery = trimmed;
    if (_hasCache(tab, trimmed)) return;
    if (_loading.contains(tab)) return;
    _startFetch(trimmed, tab);
  }

  void _invalidateAllCaches() {
    for (final tab in _SearchTab.values) {
      _cachedQuery[tab] = null;
      _runIds[tab] = (_runIds[tab] ?? 0) + 1;
      _loading.remove(tab);
      _loadingMore.remove(tab);
      _loadMoreFailed.remove(tab);
      _messageOffsets.remove(tab);
      _results[tab] = <_SearchHit>[];
    }
    // Keep session Recent/People; display lists cleared until empty-home hydrate.
    _recent = [];
    _people = [];
    _chats = [];
    _contacts = [];
    _messagePreview = [];
  }

  void _startFetch(String trimmed, _SearchTab tab) {
    final runId = (_runIds[tab] ?? 0) + 1;
    _runIds[tab] = runId;
    if (tab == _SearchTab.downloads) {
      // Local download list — SearchView listens to DownloadManagerController.
      _cachedQuery[tab] = trimmed;
      _loading.remove(tab);
      _notify();
      return;
    }
    if (tab == _SearchTab.chats) {
      if (trimmed.isEmpty) {
        _hydrateEmptyHomeFromSession();
        // Soft refresh — skip full network when session TTL is still fresh,
        // but always re-pull unread badges (reading a chat must clear them).
        if (_emptyHomeCacheFresh()) {
          unawaited(refreshRecentUnreadBadges());
          return;
        }
        unawaited(_loadEmptyHome(runId));
        return;
      }
      _loading.add(tab);
      _notify();
      unawaited(_runChatsSectioned(trimmed, runId));
      return;
    }
    _loading.add(tab);
    _notify();
    unawaited(_runMessages(trimmed, tab, runId));
  }

  void _hydrateEmptyHomeFromSession() {
    if (_sessionRecent.isEmpty && _sessionPeople.isEmpty) return;
    _recent = List<_SearchHit>.of(_sessionRecent);
    _people = List<_SearchHit>.of(_sessionPeople);
    _chats = [];
    _contacts = [];
    _messagePreview = [];
    _cachedQuery[_SearchTab.chats] = '';
    // Do not persist here — session already mirrors disk/TDLib for this slot.
    // Writing on hydrate previously re-saved another account's Recent into the
    // active slot after a switch.
    _notify();
    // Session rows keep stale unread from before the chat was read.
    unawaited(refreshRecentUnreadBadges());
  }

  bool _emptyHomeCacheFresh() {
    final at = _sessionEmptyHomeAt;
    if (at == null || _session.recentRevision != _recentStore.revision) {
      return false;
    }
    // People-only snapshot still counts as warm, but empty Recent with a warm
    // clock used to block refetch for the whole TTL — require Recent OR a
    // people-only cold start is fine when Recent was never populated.
    if (_sessionRecent.isEmpty && _sessionPeople.isEmpty) return false;
    return DateTime.now().difference(at) < _emptyHomeCacheTtl;
  }

  bool _isStale(_SearchTab tab, int runId, String query) =>
      !_currentAccount || runId != _runIds[tab] || query != _currentQuery;

  Future<int?> _meUserId() async {
    if (_cachedMeUserId != null) return _cachedMeUserId;
    try {
      final me = await TdClient.shared.queryTo({
        '@type': 'getMe',
      }, _ownerClient ?? 0);
      if (!_currentAccount) return null;
      _cachedMeUserId = me.int64('id');
    } catch (_) {}
    return _cachedMeUserId;
  }

  void _markSavedIfNeeded(ChatSummary summary) {
    final me = _cachedMeUserId;
    if (me == null) return;
    if (summary.kind == ChatKind.privateChat && summary.peerUserId == me) {
      summary.isSavedMessages = true;
    }
  }

  Future<ChatSummary?> _chatSummary(int id) async {
    final cached = _chatCache[id];
    if (cached != null) {
      _markSavedIfNeeded(cached);
      return cached;
    }
    try {
      await _meUserId();
      if (!_currentAccount) return null;
      final chat = await TelegramEntityStore.shared.getChat(id);
      if (!_currentAccount) return null;
      final s = TDParse.chat(chat);
      if (s == null) return null;
      _markSavedIfNeeded(s);
      _chatCache[id] = s;
      _chatTypes[s] = chat.obj('type');
      ChatStateStore.shared.seedChat(chat);
      return s;
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadEmptyHome(int runId) async {
    // Reuse session snapshot within TTL — reopen / tab switch feels instant.
    if (_emptyHomeCacheFresh()) {
      _hydrateEmptyHomeFromSession();
      return;
    }
    try {
      await _meUserId();
      final recentRevision = _recentStore.revision;
      final recentFuture = _loadRecentlyFound();
      final peopleFuture = _loadTopPeople();
      final recent = await recentFuture;
      if (_isStale(_SearchTab.chats, runId, '')) return;
      final people = await peopleFuture;
      if (_isStale(_SearchTab.chats, runId, '')) return;

      if (recentRevision != _recentStore.revision) return;

      // Only drop Saved Messages from Recent. Do NOT strip frequent-strip peers —
      // that previously wiped almost all private chats and then cached the empty
      // list for the TTL window ("最近莫名其妙清空").
      final nextRecent = <_SearchHit>[
        for (final h in recent)
          if (h.chat != null && !h.chat!.isSavedMessages) h,
      ];

      if (people.isNotEmpty) {
        _people = people;
        _sessionPeople = List<_SearchHit>.of(people);
      } else if (_sessionPeople.isNotEmpty) {
        _people = List<_SearchHit>.of(_sessionPeople);
      } else {
        _people = const [];
      }

      if (nextRecent.isNotEmpty) {
        _recent = nextRecent;
        _sessionRecent = List<_SearchHit>.of(nextRecent);
      } else if (_sessionRecent.isNotEmpty) {
        // Keep prior Recent when TDLib returns empty / soft-fails.
        _recent = List<_SearchHit>.of(_sessionRecent);
      } else {
        _recent = const [];
        // Do not wipe prefs here — empty enrichment after cold start is common;
        // only clearRecentlyFound / remove should clear durable storage.
      }

      _sessionEmptyHomeAt = DateTime.now();
      _session.recentRevision = recentRevision;
      _cachedQuery[_SearchTab.chats] = '';
      _loading.remove(_SearchTab.chats);
      _notify();
    } catch (_) {
      if (_isStale(_SearchTab.chats, runId, '')) return;
      // Never blank a good session on error.
      if (_sessionRecent.isNotEmpty || _sessionPeople.isNotEmpty) {
        _hydrateEmptyHomeFromSession();
      } else {
        _cachedQuery[_SearchTab.chats] = '';
        _loading.remove(_SearchTab.chats);
        _notify();
      }
    }
  }

  Future<List<_SearchHit>> _loadRecentlyFound() async {
    final version = _recentStore.revision;
    final ids = await _recentStore.load();
    if (!_currentAccount || version != _recentStore.revision) return [];
    _applyRecentIds(ids);
    final known = {for (final hit in _sessionRecent) hit.chat!.id: hit};
    final hits = await Future.wait(ids.map(_recentChatHit));
    return [for (var i = 0; i < ids.length; i++) ?(hits[i] ?? known[ids[i]])];
  }

  Future<List<_SearchHit>> _loadTopPeople() async {
    final out = <_SearchHit>[];
    final saved = await _loadSavedMessagesHit();
    if (saved != null) out.add(saved);
    final savedId = saved?.chat?.id;
    try {
      final res = await TdClient.shared.query({
        '@type': 'getTopChats',
        'category': {'@type': 'topChatCategoryUsers'},
        'limit': _frequentPeopleLimit,
      });
      final ids = [
        for (final id in res.int64Array('chat_ids') ?? const <int>[])
          if (savedId == null || id != savedId) id,
      ].take(_frequentPeopleLimit);
      final hits = await Future.wait(ids.map(_chatHit));
      for (final hit in hits) {
        if (hit == null || hit.chat?.isSavedMessages == true) continue;
        out.add(hit);
      }
    } catch (_) {}
    return out;
  }

  Future<_SearchHit?> _loadSavedMessagesHit() async {
    try {
      final myId = await _meUserId();
      if (myId == null) return null;
      final chat = await TdClient.shared.query({
        '@type': 'createPrivateChat',
        'user_id': myId,
        'force': false,
      });
      final summary = TDParse.chat(chat);
      if (summary == null) return null;
      summary.isSavedMessages = true;
      _chatCache[summary.id] = summary;
      _chatTypes[summary] = chat.obj('type');
      ChatStateStore.shared.seedChat(chat);
      return _SearchHit.chat(summary);
    } catch (_) {
      return null;
    }
  }

  List<String>? _cachedNames(ChatSummary s) {
    if (!_currentAccount) return null;
    final type = _chatTypes[s];
    final group = type?.int64('supergroup_id');
    final user = type?.int64('user_id');
    final store = TelegramEntityStore.shared;
    final entity = group != null
        ? store.cached(TelegramEntityType.supergroup, group)
        : user != null
        ? store.cached(TelegramEntityType.user, user)
        : null;
    return entity == null ? null : TDParse.allActiveUsernames(entity);
  }

  Future<_SearchHit?> _chatHit(
    int id, {
    String? subtitle,
    bool publicResult = false,
  }) async {
    final s = await _chatSummary(id);
    if (s == null) return null;
    if (publicResult && _currentAccount) {
      final names = _cachedNames(s) ?? const <String>[];
      if (names.isNotEmpty) subtitle = TDParse.usernameLabel(names);
    }
    return _SearchHit.chat(
      s,
      subtitle: subtitle,
      showsUsernames: subtitle?.startsWith('@') == true,
    );
  }

  /// Recent-row hit with official-style subtitle (members / status / bot).
  Future<_SearchHit?> _recentChatHit(int id) async {
    try {
      final s = await _chatSummary(id);
      if (s == null || s.isSavedMessages) return null;
      final subtitle = await _officialRecentSubtitle(_chatTypes[s], s);
      return _SearchHit.chat(s, subtitle: subtitle);
    } catch (_) {
      return null;
    }
  }

  static String _formatCount(int n) {
    try {
      return NumberFormat.decimalPattern().format(n);
    } catch (_) {
      return '$n';
    }
  }

  Future<String> _officialRecentSubtitle(
    Map<String, dynamic>? type,
    ChatSummary summary,
  ) async {
    if (summary.kind == ChatKind.bot || summary.peerIsBot) {
      return AppStrings.t(AppStringKeys.chatsSearchBots);
    }
    switch (type?.type) {
      case 'chatTypeBasicGroup':
        final gid = type?.int64('basic_group_id');
        if (gid != null) {
          try {
            final bg = await TelegramEntityStore.shared.getBasicGroup(gid);
            final n =
                TelegramEntityStore.shared.memberCount(
                  TelegramEntityType.basicGroup,
                  gid,
                ) ??
                bg.integer('member_count') ??
                0;
            if (n > 0) {
              return AppStrings.t(AppStringKeys.chatMemberCount, {
                'value1': _formatCount(n),
              });
            }
          } catch (_) {}
        }
        return AppStrings.t(AppStringKeys.linkHandlerGroupLabel);
      case 'chatTypeSupergroup':
        final sgid = type?.int64('supergroup_id');
        if (sgid != null) {
          try {
            final sg = await TelegramEntityStore.shared.getSupergroup(sgid);
            var n =
                TelegramEntityStore.shared.memberCount(
                  TelegramEntityType.supergroup,
                  sgid,
                ) ??
                sg.integer('member_count') ??
                0;
            if (n <= 0) {
              try {
                final full = await TelegramEntityStore.shared
                    .getSupergroupFullInfo(sgid);
                n =
                    TelegramEntityStore.shared.memberCount(
                      TelegramEntityType.supergroup,
                      sgid,
                    ) ??
                    full.integer('member_count') ??
                    0;
              } catch (_) {}
            }
            if (n > 0) {
              final key = summary.kind == ChatKind.channel
                  ? AppStringKeys.chatInfoSubscriberCount
                  : AppStringKeys.chatMemberCount;
              return AppStrings.t(key, {'value1': _formatCount(n)});
            }
          } catch (_) {}
        }
        return summary.kind == ChatKind.channel
            ? AppStrings.t(AppStringKeys.tabChannels)
            : AppStrings.t(AppStringKeys.linkHandlerGroupLabel);
      case 'chatTypePrivate':
      case 'chatTypeSecret':
        final uid = type?.int64('user_id') ?? summary.peerUserId;
        if (uid != null) {
          try {
            final user = await TelegramEntityStore.shared.getUser(uid);
            if (user.obj('type')?.type == 'userTypeBot') {
              return AppStrings.t(AppStringKeys.chatsSearchBots);
            }
            final status = TDParse.userStatus(user);
            if (status.isNotEmpty) return status;
          } catch (_) {}
        }
        return '';
      default:
        return _SearchHit._chatSubtitle(summary);
    }
  }

  /// Include existing chats outside the locally loaded main and archive lists.
  Future<void> _appendServerChatMatches({
    required String query,
    required List<_SearchHit> chats,
    required Set<int> seenChats,
    required Set<int> seenUsers,
  }) async {
    if (!_currentAccount || query.isEmpty) return;
    try {
      final res = await TdClient.shared.query({
        '@type': 'searchChatsOnServer',
        'query': query,
        'limit': 100,
      });
      for (final id in res.int64Array('chat_ids') ?? const <int>[]) {
        if (seenChats.contains(id)) continue;
        final hit = await _chatHit(id);
        if (hit == null) continue;

        seenChats.add(id);
        chats.add(hit);
        final uid = hit.chat?.peerUserId;
        if (uid != null) seenUsers.add(uid);
      }
    } catch (_) {}
  }

  Future<void> addRecentlyFound(int chatId, {_SearchHit? hit}) async {
    if (!_currentAccount || hit?.chat?.isSavedMessages == true) return;
    final save = _recentStore.add(chatId);
    final version = _recentStore.revision;
    if (hit?.chat != null) _mergeRecentOptimistic(hit!);
    try {
      final ids = await save;
      if (!_currentAccount || version != _recentStore.revision) return;
      _applyRecentIds(ids);
      // Let opening history win the route animation; persistence is not delayed.
      await Future<void>.delayed(const Duration(milliseconds: 600));
      if (!_currentAccount || version != _recentStore.revision) return;
      final entry = hit?.chat != null ? hit : await _recentChatHit(chatId);
      if (!_currentAccount || version != _recentStore.revision) return;
      if (entry != null) _mergeRecentOptimistic(entry, notifyIfEmptyHome: true);
    } catch (_) {}
  }

  void _applyRecentIds(List<int> ids) {
    final known = {
      for (final h in [..._sessionRecent, ..._recent])
        if (h.chat != null) h.chat!.id: h,
    };
    _recent = [
      for (final id in ids)
        if (known[id] != null) known[id]!,
    ];
    _sessionRecent = List<_SearchHit>.of(_recent);
    _sessionEmptyHomeAt = null;
  }

  void _mergeRecentOptimistic(
    _SearchHit entry, {
    bool notifyIfEmptyHome = false,
  }) {
    final chatId = entry.chat?.id;
    if (chatId == null || entry.chat!.isSavedMessages) return;
    // While a typed query is active, `_recent` is cleared by invalidate — merge
    // against `_sessionRecent` so opening a search hit does not wipe history.
    final seen = <int>{chatId};
    final merged = <_SearchHit>[entry];
    for (final source in [_recent, _sessionRecent]) {
      for (final h in source) {
        final id = h.chat?.id;
        if (id == null || !seen.add(id)) continue;
        merged.add(h);
        if (merged.length >= _recentLimit) break;
      }
      if (merged.length >= _recentLimit) break;
    }
    _recent = merged;
    _sessionRecent = List<_SearchHit>.of(merged);
    _sessionEmptyHomeAt = DateTime.now();
    if (notifyIfEmptyHome && _cachedQuery[_SearchTab.chats] == '') {
      _notify();
    }
  }

  Future<void> removeRecentlyFound(int chatId) async {
    if (!_currentAccount) return;
    final remove = _recentStore.remove(chatId);
    final version = _recentStore.revision;
    try {
      final ids = await remove;
      if (!_currentAccount || version != _recentStore.revision) return;
      _applyRecentIds(ids);
      _notify();
    } catch (_) {}
  }

  Future<void> clearRecentlyFound() async {
    if (!_currentAccount) return;
    final clear = _recentStore.clear();
    final version = _recentStore.revision;
    try {
      final ids = await clear;
      if (!_currentAccount || version != _recentStore.revision) return;
      _applyRecentIds(ids);
      _notify();
    } catch (_) {}
  }

  Future<void> _runChatsSectioned(String trimmed, int runId) async {
    try {
      final chats = <_SearchHit>[];
      final contacts = <_SearchHit>[];
      final seenChats = <int>{};
      final seenUsers = <int>{};

      final term =
          publicUsernameQuery(trimmed) ??
          trimmed.replaceFirst(RegExp(r'^@+'), '');
      final local = await TdClient.shared.query({
        '@type': 'searchChats',
        'query': term.isEmpty ? trimmed : term,
        'limit': 100,
      });
      for (final id in (local.int64Array('chat_ids') ?? const <int>[])) {
        if (!seenChats.add(id)) continue;
        final hit = await _chatHit(id);
        if (hit == null) continue;
        // Keep every kind: private, group, channel, bot (subtitle labels kind).
        chats.add(hit);
        final uid = hit.chat?.peerUserId;
        if (uid != null) seenUsers.add(uid);
      }

      if (_isStale(_SearchTab.chats, runId, trimmed)) return;
      await _appendServerChatMatches(
        query: term,
        chats: chats,
        seenChats: seenChats,
        seenUsers: seenUsers,
      );

      try {
        final contactRes = await TdClient.shared.query({
          '@type': 'searchContacts',
          'query': term.isEmpty ? trimmed : term,
          'limit': 100,
        });
        for (final id in contactRes.int64Array('user_ids') ?? const <int>[]) {
          if (!seenUsers.add(id)) continue;
          try {
            final user = await TdClient.shared.query({
              '@type': 'getUser',
              'user_id': id,
            });
            // 离线补全联系人 chat 摘要（私聊 chatId == userId）：点按即可
            // 直接 push，避免每次转场前等 createPrivateChat 网络往返。
            final chatHit = await _chatHit(
              id,
              subtitle: _contactSubtitle(user),
            );
            contacts.add(chatHit ?? _SearchHit.user(id, user));
          } catch (_) {}
        }
      } catch (_) {}

      try {
        final public = await TdClient.shared.query({
          '@type': 'searchPublicChats',
          'query': term.isEmpty ? trimmed : term,
        });
        for (final id in (public.int64Array('chat_ids') ?? const <int>[])) {
          if (!seenChats.add(id)) continue;
          final hit = await _chatHit(
            id,
            publicResult: true,
            subtitle: AppStrings.t(
              AppStringKeys.chatsSearchPublicGroupsAndChannels,
            ),
          );
          if (hit != null) chats.add(hit);
        }
      } catch (err) {
        if (isRateLimited(err)) _flagRateLimited();
      }

      final handle = publicUsernameQuery(trimmed);
      if (handle != null) {
        try {
          var cid = TdClient.shared.cachedChatIdForUsername(handle);
          Map<String, dynamic> chat;
          if (cid == null) {
            chat = await TdClient.shared.query({
              '@type': 'searchPublicChat',
              'username': handle,
            });
            cid = chat.int64('id');
            if (cid != null) {
              TdClient.shared.cacheChatIdForUsername(handle, cid);
            }
          } else {
            chat = await TdClient.shared.query({
              '@type': 'getChat',
              'chat_id': cid,
            });
          }
          final id = chat.int64('id');
          if (id != null && !_isStale(_SearchTab.chats, runId, trimmed)) {
            // Exact matches can already be present in the local results.
            // Enrich that row in place instead of dropping the matched alias.
            final type = chat.obj('type');
            final group = type?.int64('supergroup_id');
            final user = type?.int64('user_id');
            final store = TelegramEntityStore.shared;
            var subtitle = '@$handle';
            try {
              final names = TDParse.allActiveUsernames(
                group != null
                    ? await store.getSupergroup(group)
                    : user != null
                    ? await store.getUser(user)
                    : null,
              );
              if (names.isNotEmpty) subtitle = TDParse.usernameLabel(names);
            } catch (_) {
              // Keep the resolved handle if the entity is temporarily unavailable.
            }
            if (_isStale(_SearchTab.chats, runId, trimmed)) return;
            final hit = await _chatHit(id, subtitle: subtitle);
            if (hit != null) {
              final index = chats.indexWhere((row) => row.chat?.id == id);
              if (index >= 0) {
                chats[index] = hit;
              } else {
                chats.add(hit);
              }
              contacts.removeWhere(
                (row) =>
                    row.chat?.id == id || (user != null && row.userId == user),
              );
            }
          }
        } catch (err) {
          if (isRateLimited(err)) _flagRateLimited();
        }
      }

      final messages = <_SearchHit>[];
      try {
        final page = await _searchMessagesInList(
          query: trimmed,
          filter: 'searchMessagesFilterEmpty',
          chatList: {'@type': 'chatListMain'},
          limit: 8,
        );
        final raw = page.messages;
        final seen = <String>{};
        for (final object in raw) {
          final chatId = object.int64('chat_id');
          final message = TDParse.message(object);
          if (chatId == null || message == null) continue;
          final key = '$chatId:${message.id}';
          if (!seen.add(key)) continue;
          final source = await _sourceFor(chatId);
          messages.add(
            _SearchHit.message(message, chatId: chatId, source: source),
          );
        }
      } catch (_) {}

      if (_isStale(_SearchTab.chats, runId, trimmed)) return;
      _chats = chats;
      _contacts = contacts;
      _messagePreview = messages;
      _cachedQuery[_SearchTab.chats] = trimmed;
      _loading.remove(_SearchTab.chats);
      _notify();
    } catch (_) {
      if (_isStale(_SearchTab.chats, runId, trimmed)) return;
      _chats = [];
      _contacts = [];
      _messagePreview = [];
      _cachedQuery[_SearchTab.chats] = trimmed;
      _loading.remove(_SearchTab.chats);
      _notify();
    }
  }

  Future<void> _runMessages(String trimmed, _SearchTab tab, int runId) async {
    final scope = chatScope;
    final filter = tab.filter;
    if (filter == null) return;
    try {
      final main = await _searchMessagesInList(
        query: trimmed,
        filter: filter,
        scope: scope,
        chatList: {'@type': 'chatListMain'},
      );
      final archive = await _searchMessagesInList(
        query: trimmed,
        filter: filter,
        scope: scope,
        chatList: {'@type': 'chatListArchive'},
      );
      final raw = <Map<String, dynamic>>[...main.messages, ...archive.messages];
      final seen = <String>{};
      final out = <_SearchHit>[];
      for (final object in raw) {
        final chatId = object.int64('chat_id');
        final message = TDParse.message(object);
        if (chatId == null || message == null) continue;
        final key = '$chatId:${message.id}';
        if (!seen.add(key)) continue;
        final source = await _sourceFor(chatId);
        out.add(_SearchHit.message(message, chatId: chatId, source: source));
      }
      out.sort((a, b) => b.date.compareTo(a.date));
      var results = out;
      if (tab == _SearchTab.smart &&
          smartEnricher != null &&
          out.isNotEmpty &&
          trimmed.isNotEmpty) {
        try {
          results = [
            ...await smartEnricher!(trimmed, out.take(20).toList()),
            ...out.skip(20),
          ];
        } catch (_) {
          results = out;
        }
      }
      if (_isStale(tab, runId, trimmed)) return;
      _messageOffsets[tab] = (
        main: main.nextOffset,
        archive: archive.nextOffset,
      );
      _finish(tab, runId, trimmed, results);
    } catch (_) {
      _finish(tab, runId, trimmed, const []);
    }
  }

  Future<
    ({List<Map<String, dynamic>> messages, String nextOffset, bool success})
  >
  _searchMessagesInList({
    required String query,
    required String filter,
    required Map<String, dynamic> chatList,
    int limit = 60,
    String? scope,
    String offset = '',
  }) async {
    final client = _ownerClient;
    final unavailable = (
      messages: const <Map<String, dynamic>>[],
      nextOffset: offset,
      success: false,
    );
    if (!_currentAccount || client == null) return unavailable;
    try {
      final res = await TdClient.shared.queryTo(
        {
          '@type': 'searchMessages',
          if (scope != null) 'chat_type_filter': {'@type': scope},
          'chat_list': chatList,
          'query': query,
          'offset': offset,
          'limit': limit,
          'filter': {'@type': filter},
          'min_date': 0,
          'max_date': 0,
        },
        client,
        timeout: const Duration(seconds: 20),
      );
      if (!_currentAccount) return unavailable;
      return (
        messages: res.objects('messages') ?? const <Map<String, dynamic>>[],
        nextOffset: res.str('next_offset') ?? '',
        success: true,
      );
    } catch (_) {
      return unavailable;
    }
  }

  Future<void> loadMore(_SearchTab tab) async {
    if (_loading.contains(tab) || _loadingMore.contains(tab)) return;
    final scope = chatScope;
    final filter = tab.filter;
    final offsets = _messageOffsets[tab];
    final query = _currentQuery;
    if (filter == null || offsets == null || !canLoadMore(tab)) return;
    final runId = _runIds[tab] ?? 0;
    _loadingMore.add(tab);
    _loadMoreFailed.remove(tab);
    _notify();
    try {
      final main = offsets.main.isEmpty
          ? (
              messages: const <Map<String, dynamic>>[],
              nextOffset: '',
              success: true,
            )
          : await _searchMessagesInList(
              query: query,
              filter: filter,
              scope: scope,
              chatList: {'@type': 'chatListMain'},
              offset: offsets.main,
            );
      final archive = offsets.archive.isEmpty
          ? (
              messages: const <Map<String, dynamic>>[],
              nextOffset: '',
              success: true,
            )
          : await _searchMessagesInList(
              query: query,
              filter: filter,
              scope: scope,
              chatList: {'@type': 'chatListArchive'},
              offset: offsets.archive,
            );
      if (_isStale(tab, runId, query)) return;
      if (!main.success || !archive.success) {
        _loadMoreFailed.add(tab);
        return;
      }
      final existing = _results[tab] ?? const <_SearchHit>[];
      final seen = {
        for (final hit in existing) '${hit.chatId}:${hit.message?.id}',
      };
      final appended = <_SearchHit>[];
      for (final object in [...main.messages, ...archive.messages]) {
        final chatId = object.int64('chat_id');
        final message = TDParse.message(object);
        if (chatId == null || message == null) continue;
        if (!seen.add('$chatId:${message.id}')) continue;
        appended.add(
          _SearchHit.message(
            message,
            chatId: chatId,
            source: await _sourceFor(chatId),
          ),
        );
      }
      if (_isStale(tab, runId, query)) return;
      _results[tab] = [...existing, ...appended]
        ..sort((a, b) => b.date.compareTo(a.date));
      _messageOffsets[tab] = (
        main: main.nextOffset == offsets.main ? '' : main.nextOffset,
        archive: archive.nextOffset == offsets.archive
            ? ''
            : archive.nextOffset,
      );
    } catch (_) {
      if (!_isStale(tab, runId, query)) _loadMoreFailed.add(tab);
    } finally {
      if (!_isStale(tab, runId, query)) {
        _loadingMore.remove(tab);
        _notify();
      }
    }
  }

  Future<_SearchSource> _sourceFor(int chatId) async {
    try {
      final chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': chatId,
      });
      return _SearchSource(
        title: chat.str('title') ?? '',
        photo: TDParse.smallPhoto(chat.obj('photo')),
      );
    } catch (_) {
      return const _SearchSource(title: '', photo: null);
    }
  }

  void _finish(_SearchTab tab, int runId, String query, List<_SearchHit> out) {
    if (_isStale(tab, runId, query)) return;
    _results[tab] = out;
    _cachedQuery[tab] = query;
    _loading.remove(tab);
    _notify();
  }
}

/// People-section subtitle: @username when present, else online status.
String _contactSubtitle(Map<String, dynamic> user) {
  final names = TDParse.allActiveUsernames(user);
  return names.isNotEmpty
      ? TDParse.usernameLabel(names)
      : TDParse.userStatus(user);
}

class _SearchHit {
  _SearchHit({
    required this.title,
    required this.subtitle,
    this.showsUsernames = false,
    this.timeLabel = '',
    this.date = 0,
    this.sourceTitle = '',
    this.thumbnail,
    IconData? icon,
    Color? tint,
    this.photo,
    this.chat,
    this.userId,
    this.chatId,
    this.message,
  }) : _tint = tint,
       icon = icon ?? HeroAppIcons.message.data;

  factory _SearchHit.chat(
    ChatSummary chat, {
    String? subtitle,
    bool showsUsernames = false,
  }) => _SearchHit(
    title: chat.isSavedMessages
        ? AppStrings.t(AppStringKeys.savedMessagesTitle)
        : chat.title,
    subtitle: subtitle ?? _chatSubtitle(chat),
    showsUsernames: showsUsernames,
    photo: chat.photo,
    chat: chat,
    userId: chat.peerUserId,
  );

  factory _SearchHit.user(int id, Map<String, dynamic> user) {
    return _SearchHit(
      title: TDParse.userName(user),
      subtitle: _contactSubtitle(user),
      showsUsernames: true,
      photo: TDParse.smallPhoto(user.obj('profile_photo')),
      userId: id,
    );
  }

  factory _SearchHit.message(
    ChatMessage message, {
    required int chatId,
    required _SearchSource source,
  }) {
    final document = message.document;
    final music = message.music;
    final title = document?.fileName ?? music?.title ?? _messageTitle(message);
    final subtitle = _messageSubtitle(message, source.title, title);
    return _SearchHit(
      title: title,
      subtitle: subtitle,
      timeLabel: DateText.listLabel(message.date),
      date: message.date,
      sourceTitle: source.title,
      photo: source.photo,
      thumbnail: message.image ?? music?.cover,
      chatId: chatId,
      message: message,
      icon: _messageIcon(message),
      tint: _messageTint(message),
    );
  }

  final String title;
  final String subtitle;
  final bool showsUsernames;
  final String timeLabel;
  final int date;
  final String sourceTitle;
  final TdFileRef? photo;
  final TdFileRef? thumbnail;
  final ChatSummary? chat;
  final int? userId;
  final int? chatId;
  final ChatMessage? message;
  final IconData icon;
  final Color? _tint;
  Color get tint => _tint ?? AppTheme.brand;

  _SearchHit withSubtitle(String next) => _SearchHit(
    title: title,
    subtitle: next,
    timeLabel: timeLabel,
    date: date,
    sourceTitle: sourceTitle,
    thumbnail: thumbnail,
    icon: icon,
    tint: tint,
    photo: photo,
    chat: chat,
    userId: userId,
    chatId: chatId,
    message: message,
  );

  static String _chatSubtitle(ChatSummary chat) {
    if (chat.kind == ChatKind.group) {
      return AppStrings.t(AppStringKeys.linkHandlerGroupLabel);
    }
    if (chat.kind == ChatKind.channel) {
      return AppStrings.t(AppStringKeys.tabChannels);
    }
    if (chat.kind == ChatKind.bot) {
      return AppStrings.t(AppStringKeys.chatsSearchBots);
    }
    return chat.lastMessage.isEmpty
        ? AppStrings.t(AppStringKeys.audioSearchChatTab)
        : chat.lastMessage;
  }

  static String _messageTitle(ChatMessage message) {
    if (message.music != null) return message.music!.title;
    if (message.voice != null) {
      return telegramText(AppStringKeys.sharedMediaVoiceMessages);
    }
    if (message.textEntities.isNotEmpty && message.text.trim().isNotEmpty) {
      return message.text;
    }
    if (message.video != null) {
      final text = message.text.trim();
      return text.isEmpty ||
              text == telegramText(AppStringKeys.chatVideoPlaceholder)
          ? telegramText(AppStringKeys.chatVideoPlaceholder)
          : text;
    }
    if (message.image != null) {
      final text = message.text.trim();
      return text.isEmpty ||
              text == telegramText(AppStringKeys.composerImagePreview)
          ? telegramText(AppStringKeys.composerImagePreview)
          : text;
    }
    return message.text.trim().isEmpty
        ? telegramText(AppStringKeys.chatSearchMessageResultLabel)
        : message.text.trim();
  }

  static String _messageSubtitle(
    ChatMessage message,
    String sourceTitle,
    String title,
  ) {
    final pieces = <String>[];
    final document = message.document;
    if (document != null && document.size > 0) {
      pieces.add(_fileSize(document.size));
    }
    final music = message.music;
    if (music?.performer?.isNotEmpty == true) pieces.add(music!.performer!);
    if (message.voice != null && message.voice!.duration > 0) {
      pieces.add(_duration(message.voice!.duration));
    }
    if (sourceTitle.isNotEmpty) pieces.add(sourceTitle);
    final text = message.mediaCaption ?? message.text;
    if (text.trim().isNotEmpty &&
        text.trim() != title.trim() &&
        (message.mediaCaption != null ||
            (document == null && music == null && message.voice == null)) &&
        text != telegramText(AppStringKeys.composerImagePreview) &&
        text != telegramText(AppStringKeys.chatVideoPlaceholder)) {
      pieces.add(text.replaceAll('\n', ' '));
    }
    return pieces.join(' · ');
  }

  static IconData _messageIcon(ChatMessage message) {
    if (message.document != null) return HeroAppIcons.solidFile.data;
    if (message.music != null) return HeroAppIcons.music.data;
    if (message.voice != null) return HeroAppIcons.microphone.data;
    if (message.linkPreview != null) return HeroAppIcons.link.data;
    if (message.video != null) return HeroAppIcons.video.data;
    if (message.image != null) return HeroAppIcons.solidImage.data;
    return HeroAppIcons.message.data;
  }

  static Color _messageTint(ChatMessage message) {
    if (message.document != null) return const Color(0xFF4AA3F0);
    if (message.music != null) return const Color(0xFFFF8A2A);
    if (message.voice != null) return const Color(0xFF28A878);
    if (message.linkPreview != null) return const Color(0xFF8E7BFF);
    if (message.video != null) return const Color(0xFF7B61FF);
    if (message.image != null) return const Color(0xFF15A7F7);
    return AppTheme.brand;
  }

  static String _fileSize(int bytes) {
    if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
    if (bytes >= 1 << 10) return '${(bytes / (1 << 10)).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  static String _duration(int seconds) {
    final m = seconds ~/ 60;
    final s = seconds % 60;
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

class _SearchSource {
  const _SearchSource({required this.title, required this.photo});
  final String title;
  final TdFileRef? photo;
}

/// 未建聊天的联系人过渡页：push 立即开始转场，createPrivateChat 在后台
/// 解析，成功后在同一路由内替换为 [ChatView]（返回仍回搜索页）。
class _OpeningPrivateChatPage extends StatefulWidget {
  const _OpeningPrivateChatPage({
    required this.userId,
    required this.title,
    required this.vm,
    this.onResolved,
  });

  final int userId;
  final String title;
  final _SearchViewModel vm;
  final ValueChanged<int>? onResolved;

  @override
  State<_OpeningPrivateChatPage> createState() =>
      _OpeningPrivateChatPageState();
}

class _OpeningPrivateChatPageState extends State<_OpeningPrivateChatPage> {
  bool _failed = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  Future<void> _resolve() async {
    if (_busy) return;
    _busy = true;
    if (mounted) setState(() => _failed = false);
    try {
      final chatObj = await TdClient.shared.query({
        '@type': 'createPrivateChat',
        'user_id': widget.userId,
        'force': false,
      });
      final summary = TDParse.chat(chatObj);
      if (!mounted) return;
      if (summary == null) {
        setState(() => _failed = true);
        return;
      }
      widget.onResolved?.call(summary.id);
      unawaited(
        widget.vm.addRecentlyFound(summary.id, hit: _SearchHit.chat(summary)),
      );
      NavoRouter.openChat(
        context,
        NavoChatTarget(
          chatId: summary.id,
          title: summary.isSavedMessages
              ? AppStrings.t(AppStringKeys.savedMessagesTitle)
              : summary.title,
          chat: summary,
          seedMessage: summary.lastChatMessage,
        ),
        replace: true,
      );
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return NavoGlassScaffold(
      backgroundColor: opaqueSurfaceColor(context),
      appBar: NavoGlassAppBar(
        height: kToolbarHeight,
        pinnedLeading: [
          glass.GlassBarItem.icon(
            id: 'back',
            label: MaterialLocalizations.of(context).backButtonTooltip,
            onTap: () => Navigator.of(context).maybePop(),
            icon: AppIcon(HeroAppIcons.back(context), color: c.textPrimary),
          ),
        ],
        title: Text(
          widget.title,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyle.title(
            c.textPrimary,
            weight: AppTextWeight.semibold,
          ),
        ),
      ),
      body: Center(
        child: _failed
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    AppStrings.t(AppStringKeys.appearanceFontLoadFailed),
                    style: AppTextStyle.body(c.textSecondary),
                  ),
                  const SizedBox(height: 12),
                  NavoGlassButton(
                    prominent: true,
                    onPressed: _resolve,
                    child: Text(
                      AppStrings.t(AppStringKeys.resourceCatalogRetry),
                    ),
                  ),
                ],
              )
            : const CircularProgressIndicator.adaptive(),
      ),
    );
  }
}
