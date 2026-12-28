//
//  chat_search_view.dart
//
//  In-chat message search (查找聊天记录). Runs `searchChatMessages` for the open
//  chat and lists matching messages with sender, snippet and date. Opened from
//  the chat-info screen.
//

import '../chat_tools/tools_ui.dart' as ct;
import '../components/app_icons.dart';
import '../components/navo_feedback.dart';
import '../tdlib/chat_search_cursor.dart';
import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/modern_ui.dart';
import '../components/search_field.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/photo_avatar.dart';
import '../components/auto_pagination_trigger.dart';
import '../l10n/telegram_language_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';

enum _ChatSearchFilter {
  all,
  media,
  links,
  files,
  music,
  voice;

  String get label => switch (this) {
    _ChatSearchFilter.all => AppStrings.t(AppStringKeys.sharedMediaFilterAll),
    _ChatSearchFilter.media => telegramText(
      AppStringKeys.sharedMediaPhotosAndVideos,
    ),
    _ChatSearchFilter.links => telegramText(AppStringKeys.sharedMediaLinks),
    _ChatSearchFilter.files => telegramText(AppStringKeys.topicPostContentFile),
    _ChatSearchFilter.music => AppStrings.t(AppStringKeys.profileDetailMusic),
    _ChatSearchFilter.voice => telegramText(AppStringKeys.sharedMediaVoice),
  };

  String get filterType => switch (this) {
    _ChatSearchFilter.all => 'searchMessagesFilterEmpty',
    _ChatSearchFilter.media => 'searchMessagesFilterPhotoAndVideo',
    _ChatSearchFilter.links => 'searchMessagesFilterUrl',
    _ChatSearchFilter.files => 'searchMessagesFilterDocument',
    _ChatSearchFilter.music => 'searchMessagesFilterAudio',
    _ChatSearchFilter.voice => 'searchMessagesFilterVoiceAndVideoNote',
  };
}

class ChatSearchView extends StatefulWidget {
  const ChatSearchView({
    super.key,
    required this.chatId,
    required this.title,
    this.initialQuery,
    this.secret = false,
    this.loaded = const [],
    this.onMapJump,
    this.topic,
    this.onInspectorClose,
  });
  final int chatId;
  final String title;
  final String? initialQuery;
  final bool secret;
  final List<ChatMessage> loaded;
  final VoidCallback? onMapJump;
  final Map<String, dynamic>? topic;
  final void Function([int?])? onInspectorClose;

  @override
  State<ChatSearchView> createState() => ChatSearchViewState();
}

class ChatSearchViewState extends State<ChatSearchView> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _scrollController = ScrollController();
  final TdClient _client = TdClient.shared;
  Timer? _debounce;
  String _query = '';
  _ChatSearchFilter _filter = _ChatSearchFilter.all;
  bool _loading = false;
  bool _loadingMore = false;
  int _cursor = 0;
  String _secretOffset = '';
  late final int _slot;
  late final int _clientId;
  bool get _current =>
      mounted && _client.isClientActiveForSlot(_slot, _clientId);
  bool _searchable(String q) =>
      q.trim().isNotEmpty || _filter != _ChatSearchFilter.all;
  bool _hasMore = false;
  bool _loadFailed = false;
  int _generation = 0;
  List<ChatMessage> _results = [];

  @override
  void initState() {
    super.initState();
    _slot = _client.activeSlot;
    _clientId = _client.requestClientId;
    _scrollController.addListener(_onScroll);
    final initial = widget.initialQuery?.trim() ?? '';
    if (initial.isNotEmpty) {
      _query = initial;
      _controller.text = initial;
      _loading = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _onChanged(initial);
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _scrollController
      ..removeListener(_onScroll)
      ..dispose();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onChanged(String q) {
    final generation = ++_generation;
    setState(() {
      _query = q;
      _results = [];
      _loading = _searchable(q);
      _loadingMore = false;
      _hasMore = false;
      _loadFailed = false;
    });
    _debounce?.cancel();
    if (!_searchable(q)) {
      return;
    }
    _debounce = Timer(
      const Duration(milliseconds: 350),
      () => _run(q, generation: generation),
    );
  }

  void _selectFilter(_ChatSearchFilter filter) {
    if (_filter == filter) return;
    _debounce?.cancel();
    final generation = ++_generation;
    setState(() {
      _filter = filter;
      _results = [];
      _loadingMore = false;
      _hasMore = false;
      _loadFailed = false;
      _loading = _searchable(_query);
    });
    if (!_searchable(_query)) return;
    _run(_query, generation: generation);
  }

  void _onScroll() {
    if (!_scrollController.hasClients ||
        !_hasMore ||
        _loadingMore ||
        _loadFailed) {
      return;
    }
    if (_scrollController.position.extentAfter < 240) {
      _run(_query, generation: _generation, loadMore: true);
    }
  }

  Future<void> _run(
    String q, {
    required int generation,
    bool loadMore = false,
  }) async {
    if (generation != _generation ||
        !_searchable(q) ||
        (loadMore && _loadingMore))
      return;
    setState(() {
      if (loadMore) {
        _loadingMore = true;
      } else {
        _loading = true;
      }
      _loadFailed = false;
    });
    final fromMessageId = loadMore ? _cursor : 0;
    try {
      if (!_current) throw StateError('Inactive chat search');
      final request = chatSearchRequest(
        chatId: widget.chatId,
        secret: widget.secret,
        query: q,
        filter: _filter.filterType,
        topic: widget.topic,
        fromMessageId: fromMessageId,
        secretOffset: loadMore ? _secretOffset : '',
      );
      final res = await _client.queryTo(request, _clientId);
      if (!_current || generation != _generation) return;
      final list = res.objects('messages') ?? const <Map<String, dynamic>>[];
      final parsed = list
          .map(TDParse.message)
          .whereType<ChatMessage>()
          .toList();
      if (!mounted || generation != _generation || q != _query) return;
      final byId = <int, ChatMessage>{
        if (loadMore)
          for (final message in _results) message.id: message,
        for (final message in parsed) message.id: message,
      };
      setState(() {
        _results = byId.values.toList();
        _loading = false;
        _loadingMore = false;
        if (request.type == 'searchSecretMessages') {
          _secretOffset = res.str('next_offset') ?? '';
          _hasMore =
              _secretOffset.isNotEmpty && _secretOffset != request['offset'];
          _cursor = 0;
        } else {
          _secretOffset = '';
          _cursor = chatSearchCursor(res, fromMessageId, 50);
          _hasMore = _cursor != 0;
        }
      });
    } catch (_) {
      if (!mounted || generation != _generation || q != _query) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        _loadFailed = true;
      });
    }
  }

  void _retry() {
    _run(_query, generation: _generation, loadMore: _results.isNotEmpty);
  }

  void focusQuery() {
    _focus.requestFocus();
    _controller.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _controller.text.length,
    );
  }

  void _close() {
    final close = widget.onInspectorClose;
    if (close != null) {
      close();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final page = Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: NavoFixedChrome(header: _header(), body: _body()),
      ),
    );
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape, includeRepeats: false):
            _close,
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): focusQuery,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true):
            focusQuery,
      },
      child: page,
    );
  }

  Widget _header() {
    final c = context.colors;
    return SearchToolbar(
      onBack: _close,
      bottom: _tabBar(),
      field: NavoSearchSurface(
        onClear: _query.isEmpty
            ? null
            : () {
                _controller.clear();
                _onChanged('');
              },
        editor: CupertinoTextField(
          controller: _controller,
          focusNode: _focus,
          autocorrect: false,
          textInputAction: TextInputAction.search,
          style: AppTextStyle.body(c.textPrimary),
          placeholder: AppStrings.t(AppStringKeys.chatSearchHistoryTitle),
          placeholderStyle: Theme.of(context).textTheme.bodyMedium?.merge(
            AppTextStyle.body(glassFieldHintColor(context)),
          ),
          padding: EdgeInsets.zero,
          decoration: null,
          onChanged: _onChanged,
        ),
      ),
    );
  }

  Widget _tabBar() {
    return SizedBox(
      height: 44,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(
          children: [
            if (ct.ToolFlags.map && !widget.secret && widget.loaded.isNotEmpty)
              TextButton.icon(
                icon: const Icon(Icons.bar_chart_rounded,size:18),
                onPressed: () async {
                  _focus.unfocus();
                  final id = await ct.timeMap(context, widget.loaded);
                  if (!_current || id == null) return;
                  widget.onMapJump?.call();
                  if (widget.onInspectorClose != null) {
                    widget.onInspectorClose!(id);
                  } else if (mounted) {
                    Navigator.pop(context, id);
                  }
                },
                label: Text(ct.tr('Map')),
              ),
            for (final tab in _ChatSearchFilter.values) _tabButton(tab),
          ],
        ),
      ),
    );
  }

  Widget _tabButton(_ChatSearchFilter tab) {
    final c = context.colors;
    final selected = _filter == tab;
    return DesktopClickable(
      onTap: () => _selectFilter(tab),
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
                style: DefaultTextStyle.of(context).style.merge(
                  AppTextStyle.body(
                    selected ? c.linkBlue : c.textSecondary,
                    weight: selected
                        ? AppTextWeight.bold
                        : AppTextWeight.medium,
                  ),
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

  Widget _body() {
    if (_loading && _results.isEmpty) {
      return const Center(child: NavoBusyIndicator());
    }
    if (!_searchable(_query)) {
      return const EmptyState(
        title: AppStringKeys.chatSearchMessagePlaceholder,
        icon: HeroAppIcons.magnifyingGlass,
        compact: true,
      );
    }
    if (_loadFailed && _results.isEmpty) {
      return EmptyState(
        title: AppStringKeys.groupManagementLoadFailed,
        icon: HeroAppIcons.triangleExclamation,
        compact: true,
        actionLabel: AppStringKeys.summaryRetry,
        onAction: _retry,
      );
    }
    if (_results.isEmpty && !_hasMore) {
      return const EmptyState(
        title: AppStringKeys.chatSearchNoMessagesFound,
        icon: HeroAppIcons.magnifyingGlass,
        compact: true,
      );
    }
    return ListView.builder(
      controller: _scrollController,
      padding: EdgeInsets.only(bottom: MediaQuery.paddingOf(context).bottom),
      itemCount:
          _results.length + ((_hasMore || _loadingMore || _loadFailed) ? 1 : 0),
      itemBuilder: (context, i) {
        if (i == _results.length) {
          return AutoPaginationTrigger(
            hasMore: _hasMore,
            loading: _loadingMore,
            failed: _loadFailed,
            pageKey: _secretOffset.isNotEmpty ? _secretOffset : _cursor,
            scopeKey: _generation,
            onLoadMore: () =>
                _run(_query, generation: _generation, loadMore: true),
            onRetry: _retry,
          );
        }
        return _row(_results[i]);
      },
    );
  }

  Widget _row(ChatMessage m) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (!_current) return;
        final close = widget.onInspectorClose;
        if (close != null) {
          close(m.id);
        } else {
          Navigator.of(context).pop(m.id);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PhotoAvatar(
              title: m.senderName ?? widget.title,
              photo: m.senderPhoto,
              size: 40,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          m.senderName ?? widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.body(
                            c.textPrimary,
                            weight: AppTextWeight.medium,
                          ),
                        ),
                      ),
                      Text(
                        DateText.listLabel(m.date),
                        style: AppTextStyle.caption(c.textTertiary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    m.text.isEmpty
                        ? telegramText(
                            AppStringKeys.chatSearchMessageResultLabel,
                          )
                        : m.text.replaceAll('\n', ' '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote(c.textSecondary),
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
