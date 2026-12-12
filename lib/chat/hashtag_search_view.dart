//
//  hashtag_search_view.dart
//
//  Official-style hashtag / cashtag search: This Chat · My Messages · Public Posts.
//

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../app/navo_router.dart';
import '../components/modern_ui.dart';
import '../components/search_field.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/photo_avatar.dart';
import '../components/ui_components.dart';
import '../components/auto_pagination_trigger.dart';
import '../l10n/telegram_language_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';
import 'hashtag_navigation.dart';

enum _HashtagTab { thisChat, myMessages, publicPosts }

class HashtagSearchView extends StatefulWidget {
  const HashtagSearchView({
    super.key,
    required this.initialQuery,
    this.chatId,
    this.chatTitle = '',
    this.showBackButton = true,
    this.onOpenChat,
  });

  final String initialQuery;
  final int? chatId;
  final String chatTitle;
  final bool showBackButton;
  final void Function(int chatId, String title, int? messageId)? onOpenChat;

  @override
  State<HashtagSearchView> createState() => _HashtagSearchViewState();
}

class _HashtagSearchViewState extends State<HashtagSearchView> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  final _scroll = ScrollController();
  final _client = TdClient.shared;

  late _HashtagTab _tab;
  late String _query;
  var _loading = false;
  var _loadingMore = false;
  var _loadMoreFailed = false;
  var _generation = 0;
  String _pageOffset = '';
  int? _totalCount;
  final _results = <_HashtagHit>[];

  bool get _hasThisChat => widget.chatId != null;

  List<_HashtagTab> get _tabs => [
    if (_hasThisChat) _HashtagTab.thisChat,
    _HashtagTab.myMessages,
    _HashtagTab.publicPosts,
  ];

  bool get _supportsPaging =>
      _tab == _HashtagTab.myMessages || _tab == _HashtagTab.publicPosts;

  @override
  void initState() {
    super.initState();
    _query = hashtagQuery(widget.initialQuery);
    _controller.text = _query;
    // Official hashtag search defaults to Public Posts (global discovery).
    _tab = _HashtagTab.publicPosts;
    _scroll.addListener(_onScroll);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_search(reset: true));
      Future.delayed(const Duration(milliseconds: 250), () {
        if (mounted) _focus.requestFocus();
      });
    });
  }

  @override
  void dispose() {
    _scroll
      ..removeListener(_onScroll)
      ..dispose();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (_loadingMore || _loading || _loadMoreFailed || !_supportsPaging) return;
    if (_pageOffset.isEmpty) return;
    if (!_scroll.hasClients) return;
    final pos = _scroll.position;
    if (pos.pixels < pos.maxScrollExtent - 480) return;
    unawaited(_search(reset: false));
  }

  String _tabLabel(_HashtagTab tab) {
    switch (tab) {
      case _HashtagTab.thisChat:
        final title = widget.chatTitle.trim();
        if (title.isEmpty) {
          return AppStrings.t(AppStringKeys.hashtagSearchThisChat);
        }
        return title.length > 22 ? '${title.substring(0, 22)}…' : title;
      case _HashtagTab.myMessages:
        return telegramText(AppStringKeys.hashtagSearchMyMessages);
      case _HashtagTab.publicPosts:
        return telegramText(AppStringKeys.hashtagSearchPublicPosts);
    }
  }

  /// TDLib `searchPublicMessagesByTag.tag` — hashtag without `#`, cashtag with `$`.
  String get _apiTag {
    final raw = _query.trim();
    final body = normalizeHashtag(raw);
    if (body == null) {
      if (raw.startsWith('#') || raw.startsWith(r'$')) {
        return raw.substring(1);
      }
      return raw;
    }
    return raw.startsWith(r'$') ? '\$$body' : body;
  }

  String get _displayTag {
    final q = _query.trim();
    if (q.startsWith('#') || q.startsWith(r'$')) return q;
    return '#$q';
  }

  Future<void> _search({required bool reset}) async {
    final q = _query.trim();
    if (q.isEmpty) {
      setState(() {
        _loading = false;
        _loadingMore = false;
        _results.clear();
        _pageOffset = '';
        _totalCount = null;
        _loadMoreFailed = false;
      });
      return;
    }

    final generation = ++_generation;
    if (reset) {
      setState(() {
        _loading = true;
        _loadingMore = false;
        _results.clear();
        _pageOffset = '';
        _totalCount = null;
      });
    } else {
      if (_pageOffset.isEmpty) return;
      setState(() {
        _loadingMore = true;
        _loadMoreFailed = false;
      });
    }

    try {
      final hits = switch (_tab) {
        _HashtagTab.thisChat => await _searchThisChat(),
        _HashtagTab.myMessages => await _searchMyMessages(reset: reset),
        _HashtagTab.publicPosts => await _searchPublicPosts(reset: reset),
      };
      if (!mounted || generation != _generation) return;
      setState(() {
        if (reset) {
          _results
            ..clear()
            ..addAll(hits);
        } else {
          var added = false;
          final seen = {
            for (final h in _results) '${h.chatId}:${h.message.id}',
          };
          for (final hit in hits) {
            if (seen.add('${hit.chatId}:${hit.message.id}')) {
              _results.add(hit);
              added = true;
            }
          }
          if (!added) _pageOffset = '';
        }
        _loading = false;
        _loadingMore = false;
        _loadMoreFailed = false;
      });
    } catch (_) {
      if (!mounted || generation != _generation) return;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (!reset) _loadMoreFailed = true;
        if (reset) _results.clear();
      });
    }
  }

  Future<List<_HashtagHit>> _searchThisChat() async {
    final chatId = widget.chatId;
    if (chatId == null) return const [];
    final res = await _client.query({
      '@type': 'searchChatMessages',
      'chat_id': chatId,
      'query': _query,
      'from_message_id': 0,
      'offset': 0,
      'limit': 50,
      'filter': {'@type': 'searchMessagesFilterEmpty'},
    });
    final total = res.integer('total_count');
    if (total != null && total >= 0) _totalCount = total;
    _pageOffset = '';
    final out = <_HashtagHit>[];
    for (final raw
        in res.objects('messages') ?? const <Map<String, dynamic>>[]) {
      final message = TDParse.message(raw);
      if (message == null) continue;
      out.add(
        _HashtagHit(
          chatId: chatId,
          chatTitle: widget.chatTitle,
          message: message,
        ),
      );
    }
    return out;
  }

  Future<List<_HashtagHit>> _searchMyMessages({required bool reset}) async {
    try {
      final res = await _client.query({
        '@type': 'searchMessages',
        'query': _query,
        'offset': reset ? '' : _pageOffset,
        'limit': 50,
        'filter': {'@type': 'searchMessagesFilterEmpty'},
        'min_date': 0,
        'max_date': 0,
      });
      _pageOffset = res.str('next_offset') ?? '';
      final total = res.integer('total_count');
      if (total != null && total >= 0) _totalCount = total;
      return await _hitsFromFound(res);
    } catch (_) {
      // Retry the first page separately for each chat list.
      if (!reset) {
        _pageOffset = '';
        return const [];
      }
      final raw = <Map<String, dynamic>>[
        ...await _searchMessagesByChatList({'@type': 'chatListMain'}),
        ...await _searchMessagesByChatList({'@type': 'chatListArchive'}),
      ];
      final seen = <String>{};
      final out = <_HashtagHit>[];
      for (final object in raw) {
        final chatId = object.int64('chat_id');
        final message = TDParse.message(object);
        if (chatId == null || message == null) continue;
        if (!seen.add('$chatId:${message.id}')) continue;
        final source = await _chatMeta(chatId);
        out.add(
          _HashtagHit(
            chatId: chatId,
            chatTitle: source.$1,
            chatPhoto: source.$2,
            message: message,
          ),
        );
      }
      out.sort((a, b) => b.message.date.compareTo(a.message.date));
      _pageOffset = '';
      _totalCount = out.length;
      return out;
    }
  }

  Future<List<Map<String, dynamic>>> _searchMessagesByChatList(
    Map<String, dynamic> chatList,
  ) async {
    try {
      final res = await _client.query({
        '@type': 'searchMessages',
        'chat_list': chatList,
        'query': _query,
        'offset': '',
        'limit': 50,
        'filter': {'@type': 'searchMessagesFilterEmpty'},
        'min_date': 0,
        'max_date': 0,
      });
      return res.objects('messages') ?? const <Map<String, dynamic>>[];
    } catch (_) {
      return const [];
    }
  }

  Future<List<_HashtagHit>> _searchPublicPosts({required bool reset}) async {
    final res = await _client.query({
      '@type': 'searchPublicMessagesByTag',
      'tag': _apiTag,
      'offset': reset ? '' : _pageOffset,
      'limit': 30,
    });
    _pageOffset = res.str('next_offset') ?? '';
    final total = res.integer('total_count');
    if (total != null && total >= 0) _totalCount = total;
    return _hitsFromFound(res);
  }

  Future<List<_HashtagHit>> _hitsFromFound(Map<String, dynamic> res) async {
    final out = <_HashtagHit>[];
    for (final object
        in res.objects('messages') ?? const <Map<String, dynamic>>[]) {
      final chatId = object.int64('chat_id');
      final message = TDParse.message(object);
      if (chatId == null || message == null) continue;
      final source = await _chatMeta(chatId);
      out.add(
        _HashtagHit(
          chatId: chatId,
          chatTitle: source.$1,
          chatPhoto: source.$2,
          message: message,
        ),
      );
    }
    return out;
  }

  Future<(String, TdFileRef?)> _chatMeta(int chatId) async {
    try {
      final chat = await TelegramEntityStore.shared.getChat(chatId);
      return (chat.str('title') ?? '', TDParse.smallPhoto(chat.obj('photo')));
    } catch (_) {
      return ('', null);
    }
  }

  void _selectTab(_HashtagTab tab) {
    if (_tab == tab) return;
    setState(() => _tab = tab);
    unawaited(_search(reset: true));
  }

  void _open(_HashtagHit hit) {
    final open = widget.onOpenChat;
    if (open != null) {
      open(hit.chatId, hit.chatTitle, hit.message.id);
      return;
    }
    unawaited(() async {
      ChatMessage? seed;
      try {
        final chat = await TdClient.shared.query({
          '@type': 'getChat',
          'chat_id': hit.chatId,
        });
        seed = TDParse.chat(chat)?.lastChatMessage;
      } catch (_) {}
      if (!mounted) return;
      NavoRouter.openChatById(
        context,
        chatId: hit.chatId,
        title: hit.chatTitle,
        messageId: hit.message.id,
        seedMessage: seed,
      );
    }());
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Column(
          children: [
            _header(),
            Expanded(child: _body()),
          ],
        ),
      ),
    );
  }

  Widget _header() {
    return SearchToolbar(
      onBack: widget.showBackButton
          ? () => Navigator.of(context).maybePop()
          : null,
      field: _searchField(),
      bottom: _tabBar(),
    );
  }

  Widget _searchField() {
    final c = context.colors;
    return NavoSearchSurface(
      onClear: _query.isEmpty
          ? null
          : () {
              _controller.clear();
              setState(() => _query = '');
              unawaited(_search(reset: true));
            },
      editor: CupertinoTextField(
        controller: _controller,
        focusNode: _focus,
        autocorrect: false,
        textInputAction: TextInputAction.search,
        style: AppTextStyle.body(c.textPrimary),
        placeholder: AppStrings.t(AppStringKeys.hashtagSearchHint),
        placeholderStyle: AppTextStyle.body(glassFieldHintColor(context)),
        padding: EdgeInsets.zero,
        decoration: null,
        onChanged: (value) {
          setState(() => _query = value);
        },
        onSubmitted: (value) {
          setState(() => _query = hashtagQuery(value));
          _controller.text = _query;
          unawaited(_search(reset: true));
        },
      ),
    );
  }

  Widget _tabBar() {
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8),
        children: [for (final tab in _tabs) _tabButton(tab)],
      ),
    );
  }

  Widget _tabButton(_HashtagTab tab) {
    final c = context.colors;
    final selected = _tab == tab;
    return DesktopClickable(
      onTap: () => _selectTab(tab),
      borderRadius: BorderRadius.circular(8),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        child: SizedBox(
          height: 44,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Text(
                _tabLabel(tab),
                maxLines: 1,
                style: AppTextStyle.body(
                  selected ? c.textPrimary : c.textSecondary,
                  weight: selected ? AppTextWeight.bold : AppTextWeight.medium,
                ),
              ),
              Positioned(
                bottom: 4,
                left: 0,
                right: 0,
                child: Center(
                  child: AnimatedContainer(
                    duration: AppMotion.duration(
                      context,
                      const Duration(milliseconds: 160),
                    ),
                    width: selected ? 28 : 0,
                    height: 3,
                    decoration: BoxDecoration(
                      color: AppTheme.brand,
                      borderRadius: BorderRadius.circular(2),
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

  Widget _body() {
    final c = context.colors;
    if (_loading && _results.isEmpty) {
      return const Center(child: CupertinoActivityIndicator());
    }
    if (_results.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            AppStrings.t(
              _tab == _HashtagTab.publicPosts
                  ? AppStringKeys.hashtagSearchNoPosts
                  : AppStringKeys.chatSearchNoMessagesFound,
            ),
            textAlign: TextAlign.center,
            style: AppTextStyle.callout(c.textSecondary),
          ),
        ),
      );
    }

    final showPublicHeader = _tab == _HashtagTab.publicPosts;
    final count = (_totalCount != null && _totalCount! >= 0)
        ? _totalCount!
        : _results.length;

    return ListView.builder(
      controller: _scroll,
      padding: EdgeInsets.zero,
      itemCount:
          _results.length +
          (showPublicHeader ? 1 : 0) +
          ((_pageOffset.isNotEmpty || _loadingMore || _loadMoreFailed) ? 1 : 0),
      itemBuilder: (context, index) {
        if (showPublicHeader && index == 0) {
          return _publicHeader(count);
        }
        final hitIndex = showPublicHeader ? index - 1 : index;
        if (hitIndex >= _results.length) {
          return AutoPaginationTrigger(
            hasMore: _pageOffset.isNotEmpty,
            loading: _loadingMore,
            failed: _loadMoreFailed,
            pageKey: _pageOffset,
            scopeKey: '${_tab.name}:$_query',
            onLoadMore: () => _search(reset: false),
            onRetry: () => unawaited(_search(reset: false)),
          );
        }
        return _hitRow(_results[hitIndex]);
      },
    );
  }

  Widget _publicHeader(int count) {
    final c = context.colors;
    final previews = _results.take(3).toList();
    return Container(
      color: c.background,
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
      child: Row(
        children: [
          SizedBox(
            width: 54,
            height: 36,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                for (var i = 0; i < previews.length; i++)
                  Positioned(
                    left: i * 12.0,
                    child: PhotoAvatar(
                      title: previews[i].chatTitle,
                      photo: previews[i].chatPhoto,
                      size: 28,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  AppStrings.t(AppStringKeys.hashtagSearchFoundPosts, {
                    'value1': '$count',
                  }),
                  style: AppTextStyle.bodyLarge(
                    c.textPrimary,
                    weight: AppTextWeight.semibold,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  AppStrings.t(AppStringKeys.hashtagSearchViewRelated, {
                    'value1': _displayTag,
                  }),
                  style: AppTextStyle.footnote(c.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _hitRow(_HashtagHit hit) {
    final c = context.colors;
    final text = hit.message.text.trim().replaceAll('\n', ' ');
    final preview = text.isEmpty
        ? telegramText(AppStringKeys.chatSearchMessageResultLabel)
        : text;
    return Column(
      children: [
        DesktopClickable.row(
          onTap: () => _open(hit),
          child: Container(
            color: c.background,
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                PhotoAvatar(
                  title: hit.chatTitle,
                  photo: hit.chatPhoto,
                  size: 44,
                  square: true,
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
                              hit.chatTitle.isEmpty
                                  ? telegramText(
                                      AppStringKeys.hashtagSearchPublicPosts,
                                    )
                                  : hit.chatTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.bodyLarge(
                                c.textPrimary,
                                weight: AppTextWeight.semibold,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            DateText.listLabel(hit.message.date),
                            style: AppTextStyle.footnote(c.textTertiary),
                          ),
                        ],
                      ),
                      const SizedBox(height: 3),
                      Text(
                        preview,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.callout(c.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const InsetDivider(leadingInset: 72),
      ],
    );
  }
}

class _HashtagHit {
  const _HashtagHit({
    required this.chatId,
    required this.chatTitle,
    required this.message,
    this.chatPhoto,
  });

  final int chatId;
  final String chatTitle;
  final TdFileRef? chatPhoto;
  final ChatMessage message;
}
