//
//  shared_media_view.dart
//
//  Shared-content browser for a chat (群相册 / 文件). Tabs run `searchChatMessages`
//  with a media filter — photos in a grid, videos / documents / links / voice in
//  lists. Opened from the chat-info screen.
//

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/l10n/app_localizations.dart';

import '../app/navo_router.dart';
import '../components/app_icons.dart';
import '../components/navo_glass_components.dart';
import '../components/desktop.dart';
import '../components/glass_popup_menu.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/modern_ui.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../components/auto_pagination_trigger.dart';
import '../l10n/telegram_language_controller.dart';
import '../settings/download_manager_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';
import 'document_file_row.dart';
import 'full_image_viewer.dart';
import 'link_handler.dart';
import 'music_player_controller.dart';
import 'video_player_view.dart';
import 'voice_audio.dart';

class _MediaTab {
  const _MediaTab(
    this.label,
    this.filter,
    this.grid, {
    this.videoOnly = false,
    this.musicOnly = false,
  });
  final String label;
  final String filter;
  final bool grid;
  final bool videoOnly;
  final bool musicOnly;
}

enum _SharedMediaFileFilter { all, downloaded, notDownloaded }

enum _SharedMediaMenuAction { openOriginal, deleteCache }

class _SharedFileState {
  const _SharedFileState({
    required this.fileId,
    this.downloaded = 0,
    this.total = 0,
    this.completed = false,
    this.active = false,
    this.path,
  });

  final int fileId;
  final int downloaded;
  final int total;
  final bool completed;
  final bool active;
  final String? path;

  bool get hasLocalBytes => downloaded > 0 || completed;
}

class SharedMediaView extends StatefulWidget {
  const SharedMediaView({
    super.key,
    required this.chatId,
    required this.title,
    this.initialTab = 0,
    this.displayTitle = AppStringKeys.sharedMediaChatFiles,
    this.lockedTab = false,
    this.showBackButton = true,
    this.embedded = false,
    this.hideInternalTabs = false,
  });
  final int chatId;
  final String title;
  final int
  initialTab; // 0 media, 1 files, 2 links, 3 voice/video notes, 4 videos, 5 music, 6 gifs, 7 polls
  final String displayTitle;
  final bool lockedTab;
  final bool showBackButton;

  /// Skip Scaffold/header/toolbar chrome for PeerProfileShell embedding.
  final bool embedded;

  /// When embedded under an outer TabBar, hide this view's own tab strip.
  final bool hideInternalTabs;

  @override
  State<SharedMediaView> createState() => _SharedMediaViewState();
}

class _SharedMediaViewState extends State<SharedMediaView> {
  static const _pageSize = 80;

  static const _tabs = [
    _MediaTab(
      AppStringKeys.sharedMediaPhotosAndVideos,
      'searchMessagesFilterPhotoAndVideo',
      true,
    ),
    _MediaTab(
      AppStringKeys.topicPostContentFile,
      'searchMessagesFilterDocument',
      false,
    ),
    _MediaTab(AppStringKeys.sharedMediaLinks, 'searchMessagesFilterUrl', false),
    _MediaTab(
      AppStringKeys.sharedMediaVoice,
      'searchMessagesFilterVoiceAndVideoNote',
      false,
    ),
    _MediaTab(
      AppStringKeys.sharedMediaVideos,
      'searchMessagesFilterVideo',
      true,
      videoOnly: true,
    ),
    _MediaTab(
      AppStringKeys.profileDetailMusic,
      'searchMessagesFilterAudio',
      false,
      musicOnly: true,
    ),
    _MediaTab(
      AppStringKeys.peerProfileTabGifs,
      'searchMessagesFilterAnimation',
      true,
    ),
    _MediaTab(
      AppStringKeys.peerProfileTabPolls,
      'searchMessagesFilterPoll',
      false,
    ),
  ];

  final TdClient _client = TdClient.shared;
  late int _tab = widget.initialTab;
  final Map<int, List<ChatMessage>> _cache = {};
  final Set<int> _loading = {};
  final Set<int> _loadingMore = {};
  final Set<int> _errors = {};
  final Map<int, bool> _hasMore = {};
  final Map<int, String> _globalOffsets = {};
  final Map<int, int> _autoLoadMoreAttempts = {};
  final Map<int, _SharedFileState> _files = {};
  final Map<int, String> _sourceTitles = {};
  List<ChatMessage> _recentGlobalVideos = const [];
  final TextEditingController _search = TextEditingController();
  final VoicePlayer _voice = VoicePlayer();
  late final int _accountSlot = TdClient.shared.activeSlot;
  StreamSubscription? _updateSub;
  Timer? _searchDebounce;
  Timer? _messageRefreshDebounce;
  int _requestVersion = 0;
  String _query = '';
  _SharedMediaFileFilter _fileFilter = _SharedMediaFileFilter.all;

  /// Global / chat search must not hang the files UI forever (no storage
  /// permission involved — TDLib query can stall on poor networks).
  static const _searchTimeout = Duration(seconds: 20);
  static const _maxAutoLoadMoreAttempts = 5;

  @override
  void initState() {
    super.initState();
    _updateSub = _client.subscribe().listen(_handleUpdate);
    DownloadManagerController.shared.addListener(_onDownloadsChanged);
    _load(_tab);
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _messageRefreshDebounce?.cancel();
    _updateSub?.cancel();
    DownloadManagerController.shared.removeListener(_onDownloadsChanged);
    _voice.dispose();
    _search.dispose();
    super.dispose();
  }

  Future<void> _load(int tab, {bool loadMore = false}) async {
    if (loadMore) {
      if (_loadingMore.contains(tab) || _hasMore[tab] != true) return;
      _loadingMore.add(tab);
    } else {
      if (_cache.containsKey(tab) || _loading.contains(tab)) return;
      _loading.add(tab);
      _autoLoadMoreAttempts.remove(tab);
    }
    _errors.remove(tab);
    final query = _query.trim();
    final version = _requestVersion;
    final existing = _cache[tab] ?? const <ChatMessage>[];
    final fromMessageId = loadMore && existing.isNotEmpty
        ? existing.last.id
        : 0;
    if (mounted) setState(() {});
    try {
      if (_usesGlobalSearch(tab)) {
        await _loadGlobalMessages(
          tab,
          query,
          version,
          loadMore: loadMore,
          existing: existing,
        );
        return;
      }
      final res = await _client
          .query({
            '@type': 'searchChatMessages',
            'chat_id': widget.chatId,
            'query': query,
            'sender_id': null,
            'from_message_id': fromMessageId,
            'offset': 0,
            'limit': _pageSize,
            'filter': {'@type': _tabs[tab].filter},
          })
          .timeout(_searchTimeout);
      final list = res.objects('messages') ?? const <Map<String, dynamic>>[];
      var parsed = list.map(TDParse.message).whereType<ChatMessage>().toList();
      parsed = _applyTabMediaFilter(tab, parsed);
      if (!mounted || version != _requestVersion) return;
      final combined = loadMore
          ? _mergeUniqueMessages(existing, parsed)
          : parsed;
      setState(() {
        _cache[tab] = combined;
        _loading.remove(tab);
        _loadingMore.remove(tab);
        _errors.remove(tab);
        _hasMore[tab] =
            parsed.length >= _pageSize &&
            parsed.isNotEmpty &&
            parsed.last.id != fromMessageId &&
            (!loadMore || combined.length > existing.length);
      });
      _primeFileStates(parsed);
    } catch (_) {
      if (!mounted || version != _requestVersion) return;
      setState(() {
        _loading.remove(tab);
        _loadingMore.remove(tab);
        _errors.add(tab);
      });
    }
  }

  List<ChatMessage> _mergeUniqueMessages(
    List<ChatMessage> existing,
    List<ChatMessage> incoming,
  ) {
    final seen = existing.map((message) => message.id).toSet();
    return [
      ...existing,
      for (final message in incoming)
        if (seen.add(message.id)) message,
    ];
  }

  void _handleUpdate(Map<String, dynamic> update) {
    if (_client.activeSlot != _accountSlot) return;
    switch (update.type) {
      case 'updateFile':
        final file = update.obj('file');
        if (file != null) _applyFile(file);
      case 'updateNewMessage':
        final message = update.obj('message');
        if (message?.int64('chat_id') == widget.chatId) {
          _scheduleMessageRefresh();
        }
      case 'updateDeleteMessages':
        if (update.int64('chat_id') == widget.chatId) {
          _scheduleMessageRefresh();
        }
    }
  }

  void _scheduleMessageRefresh() {
    if (widget.chatId == 0) return;
    _messageRefreshDebounce?.cancel();
    _messageRefreshDebounce = Timer(const Duration(milliseconds: 180), () {
      if (!mounted) return;
      setState(() {
        _requestVersion++;
        _cache.clear();
        _loading.clear();
        _loadingMore.clear();
        _errors.clear();
        _hasMore.clear();
        _globalOffsets.clear();
        _autoLoadMoreAttempts.clear();
      });
      _load(_tab);
    });
  }

  bool _usesGlobalSearch(int tab) => widget.chatId == 0;

  Future<void> _loadGlobalMessages(
    int tab,
    String query,
    int version, {
    required bool loadMore,
    required List<ChatMessage> existing,
  }) async {
    final filter = _tabs[tab].filter;
    final offset = loadMore ? (_globalOffsets[tab] ?? '') : '';
    if (loadMore && offset.isEmpty) {
      if (!mounted || version != _requestVersion) return;
      setState(() {
        _loadingMore.remove(tab);
        _hasMore[tab] = false;
      });
      return;
    }

    final found = await _searchGlobalMessages(
      query: query,
      filter: filter,
      offset: offset,
    );
    var parsed = found.messages
        .map(TDParse.message)
        .whereType<ChatMessage>()
        .toList();
    parsed = _applyTabMediaFilter(tab, parsed);
    if (_tabs[tab].videoOnly && query.isEmpty && !loadMore) {
      _recentGlobalVideos = parsed;
    } else if (_tabs[tab].videoOnly && _recentGlobalVideos.isNotEmpty) {
      final seen = parsed.map((m) => '${m.chatId}:${m.id}').toSet();
      parsed = [
        ...parsed,
        for (final message in _recentGlobalVideos)
          if (!seen.contains('${message.chatId}:${message.id}')) message,
      ];
    }
    for (final chatId
        in parsed.map((m) => m.chatId).whereType<int>().take(40)) {
      unawaited(_resolveSourceTitle(chatId));
    }
    if (!mounted || version != _requestVersion) return;
    final combined = loadMore ? _mergeUniqueMessages(existing, parsed) : parsed;
    setState(() {
      _cache[tab] = combined;
      _loading.remove(tab);
      _loadingMore.remove(tab);
      _errors.remove(tab);
      _globalOffsets[tab] = found.nextOffset;
      _hasMore[tab] = found.nextOffset.isNotEmpty && found.messages.isNotEmpty;
    });
    _primeFileStates(parsed);
  }

  /// Aligns with [search_view]: search Main (+ Archive on first page) with an
  /// explicit `chat_list`, never an unbounded all-lists query that can stall.
  Future<({List<Map<String, dynamic>> messages, String nextOffset})>
  _searchGlobalMessages({
    required String query,
    required String filter,
    required String offset,
  }) async {
    if (offset.isNotEmpty) {
      final page = await _searchMessagesInChatList(
        query: query,
        filter: filter,
        chatList: const {'@type': 'chatListMain'},
        offset: offset,
      );
      return (messages: page.messages, nextOffset: page.nextOffset);
    }

    final main = await _searchMessagesInChatList(
      query: query,
      filter: filter,
      chatList: const {'@type': 'chatListMain'},
      offset: '',
    );
    final archive = await _searchMessagesInChatList(
      query: query,
      filter: filter,
      chatList: const {'@type': 'chatListArchive'},
      offset: '',
    );
    if (!main.ok && !archive.ok) {
      throw TimeoutException('searchMessages');
    }
    final seen = <String>{};
    final messages = <Map<String, dynamic>>[];
    for (final object in [...main.messages, ...archive.messages]) {
      final chatId = object.int64('chat_id');
      final id = object.int64('id');
      final key = '$chatId:$id';
      if (seen.add(key)) messages.add(object);
    }
    return (messages: messages, nextOffset: main.nextOffset);
  }

  Future<({List<Map<String, dynamic>> messages, String nextOffset, bool ok})>
  _searchMessagesInChatList({
    required String query,
    required String filter,
    required Map<String, dynamic> chatList,
    required String offset,
  }) async {
    try {
      // TDLib 1.8.20+: opaque string `offset` / `next_offset`.
      final res = await _client
          .query({
            '@type': 'searchMessages',
            'chat_list': chatList,
            'query': query,
            'offset': offset,
            'limit': _pageSize,
            'filter': {'@type': filter},
            'min_date': 0,
            'max_date': 0,
          })
          .timeout(_searchTimeout);
      return (
        messages: res.objects('messages') ?? const <Map<String, dynamic>>[],
        nextOffset: res.str('next_offset') ?? '',
        ok: true,
      );
    } catch (_) {
      if (offset.isNotEmpty) {
        return (
          messages: const <Map<String, dynamic>>[],
          nextOffset: '',
          ok: false,
        );
      }
      // Retry the first page with an explicit chat list.
      try {
        final res = await _client
            .query({
              '@type': 'searchMessages',
              'chat_list': chatList,
              'query': query,
              'offset': '',
              'limit': _pageSize,
              'filter': {'@type': filter},
              'min_date': 0,
              'max_date': 0,
            })
            .timeout(_searchTimeout);
        return (
          messages: res.objects('messages') ?? const <Map<String, dynamic>>[],
          nextOffset: res.str('next_offset') ?? '',
          ok: true,
        );
      } catch (_) {
        return (
          messages: const <Map<String, dynamic>>[],
          nextOffset: '',
          ok: false,
        );
      }
    }
  }

  List<ChatMessage> _applyTabMediaFilter(int tab, List<ChatMessage> messages) {
    final spec = _tabs[tab];
    if (spec.videoOnly) {
      return messages.where((message) => message.video != null).toList();
    }
    return messages;
  }

  Future<void> _resolveSourceTitle(int chatId) async {
    if (_sourceTitles.containsKey(chatId)) return;
    try {
      final chat = await _client.query({'@type': 'getChat', 'chat_id': chatId});
      final title = chat.str('title');
      if (!mounted || title == null || title.isEmpty) return;
      setState(() => _sourceTitles[chatId] = title);
    } catch (_) {}
  }

  void _select(int tab) {
    setState(() => _tab = tab);
    _load(tab);
  }

  void _onSearchChanged(String value) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 260), () {
      if (!mounted) return;
      setState(() {
        _requestVersion++;
        _query = value;
        _cache.clear();
        _loading.clear();
        _loadingMore.clear();
        _errors.clear();
        _hasMore.clear();
        _globalOffsets.clear();
        _autoLoadMoreAttempts.clear();
      });
      _load(_tab);
    });
  }

  void _setFileFilter(_SharedMediaFileFilter filter) {
    if (_fileFilter == filter) return;
    setState(() {
      _fileFilter = filter;
      _autoLoadMoreAttempts.remove(_tab);
    });
  }

  void _onDownloadsChanged() {
    if (!mounted) return;
    var changed = false;
    final dm = DownloadManagerController.shared;
    for (final item in [...dm.activeDownloads, ...dm.recentDownloads]) {
      final previous = _files[item.fileId];
      if (item.accountSlot != _accountSlot || previous == null) continue;
      final next = _SharedFileState(
        fileId: item.fileId,
        downloaded: item.downloaded,
        total: item.total > 0 ? item.total : previous.total,
        completed: item.isCompleted,
        active: item.isActive,
        path: item.localPath ?? previous.path,
      );
      if (previous.completed != next.completed ||
          previous.total != next.total ||
          previous.active != next.active ||
          previous.downloaded != next.downloaded ||
          previous.path != next.path) {
        _files[item.fileId] = next;
        if (next.completed) {
          _markDocumentDownloaded(item.fileId);
        } else if (previous.completed) {
          _markDocumentNotDownloaded(item.fileId);
        }
        changed = true;
      }
    }
    if (changed) setState(() {});
  }

  void _applyFile(Map<String, dynamic> file) {
    final id = file.int64('id');
    final local = file.obj('local');
    final previous = _files[id];
    if (!mounted || id == null || local == null || previous == null) return;
    final ref = TDParse.fileRef(file);
    if (ref == null) return;
    setState(() {
      final next = _stateFromRef(
        ref,
        fallbackSize: previous.total,
        useCachedPath: false,
      );
      _files[id] = next;
      if (next.completed) {
        _markDocumentDownloaded(id);
      } else if (previous.completed) {
        _markDocumentNotDownloaded(id);
      }
    });
  }

  _SharedFileState _stateFromRef(
    TdFileRef ref, {
    int fallbackSize = 0,
    bool useCachedPath = true,
  }) {
    final size = ref.size > 0 ? ref.size : fallbackSize;
    final cached = useCachedPath
        ? TdFileCenter.shared.peekCompletedPath(
            ref.id,
            accountSlot: _accountSlot,
          )
        : null;
    final localPath = ref.localPath;
    final path = localPath != null && localPath.isNotEmpty ? localPath : null;
    final completed = cached != null || (ref.localIsCompleted && path != null);
    return _SharedFileState(
      fileId: ref.id,
      downloaded: completed && size > 0
          ? size
          : math.max(ref.localDownloadedSize, ref.localDownloadedPrefixSize),
      total: size,
      active: !completed && ref.localIsDownloadingActive,
      completed: completed,
      path: cached ?? path,
    );
  }

  void _primeFileStates(Iterable<ChatMessage> messages) {
    // Both shared-media queries already return each attachment's TDLib file.
    // Preserve progress from updateFile when a later page repeats the same id.
    for (final message in messages) {
      final ref = _fileRef(message);
      if (ref == null || ref.id <= 0 || _files.containsKey(ref.id)) continue;
      _files[ref.id] = _stateFromRef(ref, fallbackSize: _declaredSize(message));
    }
    _onDownloadsChanged();
  }

  bool _isLocallyCompleted(ChatMessage message) {
    final state = _stateFor(message);
    return state?.completed == true && state?.path?.isNotEmpty == true;
  }

  void _markDocumentDownloaded(int fileId) {
    for (final list in _cache.values) {
      for (final message in list) {
        final doc = message.document;
        if (doc?.file?.id == fileId) {
          doc!.isDownloaded = true;
        }
      }
    }
  }

  void _markDocumentNotDownloaded(int fileId) {
    for (final list in _cache.values) {
      for (final message in list) {
        final doc = message.document;
        if (doc?.file?.id == fileId) {
          doc!.isDownloaded = false;
        }
      }
    }
  }

  Future<void> _deleteLocalCache(ChatMessage message) async {
    final id = _fileId(message);
    if (id == null) return;
    try {
      final clientId = _client.clientId(_accountSlot);
      if (clientId == null) return;
      await _client.queryTo({'@type': 'deleteFile', 'file_id': id}, clientId);
      TdFileCenter.shared.clearCachedPath(id, accountSlot: _accountSlot);
      DownloadManagerController.shared.invalidateLocal(
        id,
        accountSlot: _accountSlot,
      );
      _markDocumentNotDownloaded(id);
      if (!mounted) return;
      setState(() {
        final previous = _files[id];
        _files[id] = _SharedFileState(
          fileId: id,
          total: previous?.total ?? _declaredSize(message),
        );
      });
      showToast(context, AppStrings.t(AppStringKeys.sharedMediaCacheDeleted));
    } catch (_) {
      if (mounted) {
        showToast(
          context,
          AppStrings.t(AppStringKeys.sharedMediaCacheDeleteFailed),
        );
      }
    }
  }

  void _toggleMusicPlaylist(ChatMessage message) {
    final added = MusicPlayerController.shared.togglePlaylist(
      _musicPlayerMessage(message),
    );
    showToast(
      context,
      added
          ? AppStrings.t(AppStringKeys.musicPlayerAddedToPlaylist)
          : AppStrings.t(AppStringKeys.musicPlayerRemovedFromPlaylist),
    );
  }

  bool _isMusicInPlaylist(ChatMessage message) {
    return MusicPlayerController.shared.isInPlaylist(
      _musicPlayerMessage(message),
    );
  }

  void _playMusicMessage(ChatMessage message) {
    final music = message.music;
    if (music?.file == null) {
      _openSourceMessage(message);
      return;
    }
    MusicPlayerController.shared.play(
      _musicPlayerMessage(message),
      visibleQueue: _visibleMusicMessages(),
    );
  }

  List<ChatMessage> _visibleMusicMessages() {
    final cached = _cache[_tab] ?? const <ChatMessage>[];
    if (!_tabs[_tab].musicOnly || cached.isEmpty) {
      return const <ChatMessage>[];
    }
    return _filteredItems(cached)
        .where((message) => message.music?.file != null)
        .map(_musicPlayerMessage)
        .toList();
  }

  ChatMessage _musicPlayerMessage(ChatMessage message) {
    return ChatMessage(
      id: message.id,
      isOutgoing: message.isOutgoing,
      text: '',
      date: message.date,
      chatId: _sourceChatIdFor(message),
      senderName: _sourceTitleFor(message),
      music: message.music,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.embedded) {
      return Column(
        children: [
          if (!widget.hideInternalTabs && !widget.lockedTab) _tabStrip(),
          Expanded(child: _body()),
        ],
      );
    }
    return NavoGlassScaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: NavoFixedChrome(
          header: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _header(),
              _toolbar(),
              if (!widget.lockedTab) _tabStrip(),
            ],
          ),
          body: _body(),
        ),
      ),
    );
  }

  Widget _header() {
    return NavHeader(
      title: telegramText(widget.displayTitle),
      automaticallyImplyBack: false,
      onBack: widget.showBackButton
          ? () => Navigator.of(context).maybePop()
          : null,
    );
  }

  Widget _tabStrip() {
    final c = context.colors;
    return pageHeaderBar(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 8),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            for (var i = 0; i < _tabs.length; i++) ...[
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _select(i),
                child: glassPill(
                  height: 34,
                  tint: _tab == i ? AppTheme.brand : null,
                  fill: _tab == i
                      ? AppTheme.brand.withValues(alpha: 0.16)
                      : surfaceFill(context),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: Center(
                    child: Text(
                      AppStrings.t(_tabs[i].label),
                      style: AppTextStyle.footnote(
                        _tab == i ? AppTheme.brand : c.textSecondary,
                        weight: _tab == i
                            ? AppTextWeight.semibold
                            : AppTextWeight.regular,
                      ),
                    ),
                  ),
                ),
              ),
              if (i != _tabs.length - 1) const SizedBox(width: 8),
            ],
          ],
        ),
      ),
    );
  }

  Widget _toolbar() {
    final showFileFilters = _tabs[_tab].videoOnly || _tab == 1;
    return pageHeaderBar(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
      child: Column(
        children: [
          SearchPill(
            placeholder: _tabs[_tab].videoOnly
                ? AppStrings.t(AppStringKeys.sharedMediaSearchVideosHint)
                : AppStrings.t(AppStringKeys.sharedMediaSearchFilesHint),
            filled: true,
            controller: _search,
            onChanged: _onSearchChanged,
            onClear: () {
              _search.clear();
              _onSearchChanged('');
            },
          ),
          if (showFileFilters) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                _filterChip(
                  AppStrings.t(AppStringKeys.sharedMediaFilterAll),
                  _SharedMediaFileFilter.all,
                ),
                const SizedBox(width: 8),
                _filterChip(
                  AppStrings.t(AppStringKeys.sharedMediaFilterDownloaded),
                  _SharedMediaFileFilter.downloaded,
                ),
                const SizedBox(width: 8),
                _filterChip(
                  AppStrings.t(AppStringKeys.sharedMediaFilterNotDownloaded),
                  _SharedMediaFileFilter.notDownloaded,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _filterChip(String label, _SharedMediaFileFilter filter) {
    final c = context.colors;
    final selected = _fileFilter == filter;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => _setFileFilter(filter),
      child: Container(
        height: 28,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: selected ? AppTheme.brand : c.searchFill,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Text(
          label,
          style: AppTextStyle.footnote(
            selected ? AppTheme.brandForeground : c.textSecondary,
            weight: selected ? AppTextWeight.semibold : AppTextWeight.regular,
          ),
        ),
      ),
    );
  }

  Widget _body() {
    final c = context.colors;
    final items = _cache[_tab];
    if (items == null) {
      if (_errors.contains(_tab)) return _loadError(() => _load(_tab));
      return const Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: CircularProgressIndicator.adaptive(strokeWidth: 2),
        ),
      );
    }
    if (items.isEmpty) {
      return Center(
        child: Text(
          AppStringKeys.sharedMediaEmpty.l10n(context),
          style: AppTextStyle.callout(c.textSecondary),
        ),
      );
    }
    final filtered = _filteredItems(items);
    if (filtered.isEmpty) {
      if (_hasMore[_tab] == true) {
        final attempts = _autoLoadMoreAttempts[_tab] ?? 0;
        if (attempts < _maxAutoLoadMoreAttempts &&
            !_loadingMore.contains(_tab) &&
            !_errors.contains(_tab)) {
          _autoLoadMoreAttempts[_tab] = attempts + 1;
          scheduleMicrotask(() => _load(_tab, loadMore: true));
        }
        if (_errors.contains(_tab)) {
          return _loadError(() => _load(_tab, loadMore: true));
        }
        // Still paging for filter matches — show spinner only while a request
        // is in flight; otherwise fall through to "no matches".
        if (_loadingMore.contains(_tab) &&
            attempts < _maxAutoLoadMoreAttempts) {
          return const Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator.adaptive(strokeWidth: 2),
            ),
          );
        }
      }
      return Center(
        child: Text(
          telegramText(AppStringKeys.sharedMediaNoMatches),
          style: AppTextStyle.callout(c.textSecondary),
        ),
      );
    }
    final content = _tabs[_tab].grid && !_tabs[_tab].videoOnly
        ? _grid(filtered)
        : _list(filtered);
    return content;
  }

  Widget _loadError(VoidCallback retry) {
    final c = context.colors;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.error_outline, size: 30, color: c.textTertiary),
          const SizedBox(height: 8),
          _retryButton(retry),
        ],
      ),
    );
  }

  Widget _retryButton(VoidCallback retry) {
    return Padding(
      padding: const EdgeInsets.all(8),
      child: NavoGlassButton(
        onPressed: retry,
        child: Text(AppStrings.t(AppStringKeys.summaryRetry)),
      ),
    );
  }

  List<ChatMessage> _filteredItems(List<ChatMessage> items) {
    final query = _query.trim().toLowerCase();
    var filtered = items.where((message) {
      if ((_tabs[_tab].videoOnly || _tab == 1) &&
          !_matchesFileFilter(message)) {
        return false;
      }
      if (query.isEmpty) return true;
      final fields = [
        message.text,
        message.senderName ?? '',
        _sourceTitleFor(message),
        message.document?.fileName ?? '',
        message.music?.title ?? '',
        message.music?.performer ?? '',
      ].join(' ').toLowerCase();
      return fields.contains(query);
    }).toList();
    if (_tabs[_tab].videoOnly) {
      filtered.sort((a, b) {
        final byPriority = _videoPriority(b).compareTo(_videoPriority(a));
        if (byPriority != 0) return byPriority;
        return b.date.compareTo(a.date);
      });
    }
    if (_tabs[_tab].musicOnly) {
      filtered = _dedupeMusic(filtered);
    }
    return filtered;
  }

  List<ChatMessage> _dedupeMusic(List<ChatMessage> items) {
    final seen = <String>{};
    final unique = <ChatMessage>[];
    for (final message in items) {
      final key = _musicDedupeKey(message);
      if (seen.add(key)) unique.add(message);
    }
    return unique;
  }

  String _musicDedupeKey(ChatMessage message) {
    final music = message.music;
    if (music == null) return 'message:${message.chatId}:${message.id}';
    final title = music.title.trim().toLowerCase();
    final performer = (music.performer ?? '').trim().toLowerCase();
    if (title.isEmpty && performer.isEmpty && music.duration <= 0) {
      return 'file:${music.file?.id ?? message.id}';
    }
    return '$title|$performer|${music.duration}';
  }

  int _videoPriority(ChatMessage message) {
    final state = _stateFor(message);
    if (state?.completed == true) return 3;
    if ((state?.downloaded ?? 0) > 0) return 2;
    if (state?.active == true) return 1;
    return 0;
  }

  bool _matchesFileFilter(ChatMessage message) {
    return switch (_fileFilter) {
      _SharedMediaFileFilter.all => true,
      _SharedMediaFileFilter.downloaded => _isLocallyCompleted(message),
      _SharedMediaFileFilter.notDownloaded => !_isLocallyCompleted(message),
    };
  }

  Widget _grid(List<ChatMessage> items) {
    final tab = _tabs[_tab];
    final media = items.where((m) {
      if (tab.videoOnly) return mediaViewerVideoFor(m) != null;
      // GIF / animation tab and generic grids: show thumbnailed media.
      return m.image != null || mediaViewerVideoFor(m) != null || m.isAnimation;
    }).toList();
    return GridView.builder(
      padding: EdgeInsets.fromLTRB(
        2,
        2,
        2,
        54 + MediaQuery.paddingOf(context).bottom,
      ),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 112,
        mainAxisSpacing: 2,
        crossAxisSpacing: 2,
      ),
      itemCount:
          media.length +
          ((_hasMore[_tab] == true ||
                  _loadingMore.contains(_tab) ||
                  _errors.contains(_tab))
              ? 1
              : 0),
      itemBuilder: (context, i) {
        if (i >= media.length) return _paginationTrigger(items);
        final m = media[i];
        return _mediaTile(m, media);
      },
    );
  }

  Widget _mediaTile(ChatMessage message, List<ChatMessage> media) {
    final video = mediaViewerVideoFor(message);
    final dateLabel = DateText.listLabel(message.date);
    final image = message.image;
    final thumbnail = image?.thumbnail;
    final hasThumbnail =
        thumbnail != null && thumbnail.id > 0 && thumbnail.id != image?.id;
    return DesktopClickable(
      key: ValueKey((message.chatId, message.id)),
      onTap: () {
        // GIF/animation keeps its dedicated playback behavior and does not
        // enter the photo/video sequence.
        if (message.isAnimation && message.video != null) {
          showAdaptiveMediaRoute<void>(
            context: context,
            maxWidthFraction: 0.86,
            maxHeightFraction: 0.9,
            builder: (_) => VideoPlayerView(
              video: message.video!,
              thumb: message.image,
              width: message.imageWidth,
              height: message.imageHeight,
              sourceChatId: _sourceChatIdFor(message),
              messageId: message.id,
            ),
          );
          return;
        }
        final sequence = MediaViewerSequence.fromMessages(
          media,
          selected: message,
        );
        if (sequence.isEmpty) return;
        showAdaptiveMediaRoute<void>(
          context: context,
          maxWidthFraction: 0.86,
          maxHeightFraction: 0.9,
          builder: (_) => FullImageViewer(
            items: sequence.items,
            videos: sequence.videos,
            animations: sequence.animations,
            messages: sequence.messages,
            startIndex: sequence.startIndex,
            enableAds: true,
          ),
        );
      },
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(
            color: video == null ? Colors.transparent : Colors.black26,
            child: TDImage(
              photo: message.image,
              loadIntent: MediaImageLoadIntent.thumbnail,
              // A grid cell needs only its thumbnail. Fetch the main image
              // when there is no separate thumbnail, or when the viewer opens.
              upgradeToPreview: !hasThumbnail,
            ),
          ),
          if (video != null) ...[
            Container(color: Colors.black.withValues(alpha: 0.16)),
            Center(
              child: Container(
                width: 36,
                height: 36,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.48),
                  shape: BoxShape.circle,
                ),
                child: const AppIcon(
                  HeroAppIcons.play,
                  size: 18,
                  color: Colors.white,
                ),
              ),
            ),
            if ((message.videoDuration ?? 0) > 0)
              Positioned(
                left: 5,
                right: 38,
                top: 5,
                child: Align(
                  alignment: Alignment.topLeft,
                  child: _overlayPill(_duration(message.videoDuration!)),
                ),
              ),
          ],
          if (dateLabel.isNotEmpty)
            Positioned(
              left: 5,
              right: 5,
              bottom: 5,
              child: Align(
                alignment: Alignment.bottomLeft,
                child: _overlayPill(dateLabel),
              ),
            ),
          Positioned(top: 4, right: 4, child: _overlayMenu(message)),
        ],
      ),
    );
  }

  Widget _list(List<ChatMessage> items) {
    return ListView.builder(
      primary: widget.embedded,
      padding: EdgeInsets.only(
        bottom: 54 + MediaQuery.paddingOf(context).bottom,
      ),
      itemCount:
          items.length +
          ((_hasMore[_tab] == true ||
                  _loadingMore.contains(_tab) ||
                  _errors.contains(_tab))
              ? 1
              : 0),
      itemBuilder: (context, i) =>
          i < items.length ? _listRow(items[i]) : _paginationTrigger(items),
    );
  }

  Widget _paginationTrigger(List<ChatMessage> items) {
    final pageKey = _usesGlobalSearch(_tab)
        ? (_globalOffsets[_tab] ?? '')
        : ((_cache[_tab]?.isEmpty ?? true) ? 0 : _cache[_tab]!.last.id);
    return AutoPaginationTrigger(
      hasMore: _hasMore[_tab] == true,
      loading: _loadingMore.contains(_tab),
      failed: _errors.contains(_tab),
      pageKey: pageKey,
      scopeKey: '${widget.chatId}:$_tab',
      onLoadMore: () => _load(_tab, loadMore: true),
      onRetry: () => unawaited(_load(_tab, loadMore: true)),
    );
  }

  Widget _listRow(ChatMessage m) {
    final c = context.colors;
    if (_tabs[_tab].videoOnly && mediaViewerVideoFor(m) != null) {
      return _videoRow(m);
    }
    if (_tabs[_tab].musicOnly && m.music != null) return _musicRow(m);
    final isVoice = m.voice != null;
    if (isVoice) return _voiceRow(m);
    final doc = m.document;
    if (doc != null) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: c.background,
          border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
        ),
        child: Row(
          children: [
            Expanded(
              child: DocumentFileRow(
                doc: doc,
                chatId: m.chatId,
                messageId: m.id,
                compact: true,
                trailing: _messageDate(m),
              ),
            ),
            _rowMenu(m),
          ],
        ),
      );
    }
    final isLink = !isVoice;
    final title = _linkTitle(m);
    final subtitle = _linkUrl(m);
    final meta = _messageMeta(m);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        if (isLink && m.text.isNotEmpty) {
          openLink(context, m.text);
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: c.background,
          border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
        ),
        child: Row(
          children: [
            _fileThumb(m, isVoice: isVoice, isLink: isLink),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.replaceAll('\n', ' '),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.body(c.textPrimary),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: isLink ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption(c.textTertiary),
                  ),
                  if (meta.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption(c.textTertiary),
                    ),
                  ],
                ],
              ),
            ),
            _rowMenu(m),
          ],
        ),
      ),
    );
  }

  Widget _voiceRow(ChatMessage message) {
    final c = context.colors;
    final voice = message.voice;
    if (voice == null) return const SizedBox.shrink();
    return AnimatedBuilder(
      animation: _voice,
      builder: (context, _) {
        final active = _voice.isActive(voice.file, accountSlot: _accountSlot);
        final total = active && _voice.total.inMilliseconds > 0
            ? _voice.total
            : Duration(seconds: voice.duration);
        final position = active ? _voice.position : Duration.zero;
        final fraction = total.inMilliseconds > 0
            ? (position.inMilliseconds / total.inMilliseconds).clamp(0.0, 1.0)
            : 0.0;
        final durationText = active && position > Duration.zero
            ? '${_duration(position.inSeconds)} / ${_duration(voice.duration)}'
            : _duration(voice.duration);
        final sender = _voiceSenderLabel(message);
        final source = _sourceTitleFor(message);
        final subtitle = [
          durationText,
          DateText.listLabel(message.date),
          if (source.isNotEmpty)
            AppStrings.t(AppStringKeys.sharedMediaFromSource, {
              'value1': source,
            }),
        ].join(' · ');
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _voice.toggleVoice(
            voice.file,
            accountSlot: _accountSlot,
            chatId: message.chatId,
            messageId: message.id,
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: c.background,
              border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
            ),
            child: Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppTheme.brand.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                  ),
                  child: _voice.isLoading && active
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator.adaptive(
                            strokeWidth: 2,
                          ),
                        )
                      : AppIcon(
                          active && _voice.isPlaying
                              ? HeroAppIcons.pause
                              : HeroAppIcons.play,
                          size: 16,
                          color: AppTheme.brand,
                        ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        sender,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.body(
                          c.textPrimary,
                          weight: AppTextWeight.semibold,
                        ),
                      ),
                      const SizedBox(height: 5),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(2),
                        child: LinearProgressIndicator(
                          value: fraction,
                          minHeight: 3,
                          backgroundColor: c.searchFill,
                          valueColor: AlwaysStoppedAnimation<Color>(
                            AppTheme.brand,
                          ),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption(c.textTertiary),
                      ),
                    ],
                  ),
                ),
                _rowMenu(message),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _musicRow(ChatMessage message) {
    final c = context.colors;
    final music = message.music;
    if (music == null) return const SizedBox.shrink();
    final controller = MusicPlayerController.shared;
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final active = controller.isActive(music.file);
        final subtitle = [
          if ((music.performer ?? '').trim().isNotEmpty)
            music.performer!.trim(),
          DateText.listLabel(message.date),
          if (_usesGlobalSearch(_tab) && _sourceTitleFor(message).isNotEmpty)
            AppStrings.t(AppStringKeys.sharedMediaFromSource, {
              'value1': _sourceTitleFor(message),
            }),
        ].join(' · ');
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => _playMusicMessage(message),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: c.background,
              border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
            ),
            child: Row(
              children: [
                ClipOval(
                  child: SizedBox(
                    width: 48,
                    height: 48,
                    child: music.cover != null
                        ? TDImage(photo: music.cover)
                        : Container(
                            alignment: Alignment.center,
                            color: AppTheme.brand.withValues(alpha: 0.14),
                            child: AppIcon(
                              HeroAppIcons.music,
                              size: 23,
                              color: AppTheme.brand,
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _musicName(music),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.body(
                          c.textPrimary,
                          weight: active
                              ? AppTextWeight.semibold
                              : AppTextWeight.medium,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.caption(c.textTertiary),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                _musicPlaylistButton(message),
                Text(
                  _duration(music.duration),
                  style: AppTextStyle.caption(
                    active ? AppTheme.brand : c.textTertiary,
                  ),
                ),
                _rowMenu(message),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _musicPlaylistButton(ChatMessage message) {
    final c = context.colors;
    final inPlaylist = _isMusicInPlaylist(message);
    return SizedBox(
      width: 32,
      height: 32,
      child: NavoGlassIconButton(
        tooltip: inPlaylist
            ? AppStrings.t(AppStringKeys.musicPlayerRemoveFromPlaylist)
            : AppStrings.t(AppStringKeys.musicPlayerAddToPlaylist),
        padding: EdgeInsets.zero,
        onPressed: message.music?.file == null
            ? null
            : () => _toggleMusicPlaylist(message),
        icon: AppIcon(
          inPlaylist ? HeroAppIcons.circleCheck : HeroAppIcons.plus,
          size: 18,
          color: inPlaylist ? AppTheme.brand : c.textTertiary,
        ),
      ),
    );
  }

  Widget _videoRow(ChatMessage message) {
    final c = context.colors;
    final state = _stateFor(message);
    final title = _videoTitle(message);
    final subtitle = [
      DateText.listLabel(message.date),
      if ((message.videoDuration ?? 0) > 0) _duration(message.videoDuration!),
      _downloadLabel(message, state),
    ].join(' · ');
    final caption = message.captionText.trim();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        final video = mediaViewerVideoFor(message)?.file;
        if (video == null) return;
        showAdaptiveMediaRoute<void>(
          context: context,
          maxWidthFraction: 0.86,
          maxHeightFraction: 0.9,
          builder: (_) => VideoPlayerView(
            video: video,
            thumb: message.image,
            width: message.imageWidth,
            height: message.imageHeight,
            sourceChatId: _sourceChatIdFor(message),
            messageId: message.id,
          ),
        );
      },
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: c.background,
          border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 86,
              height: 56,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(7),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(
                      color: Colors.black26,
                      child: TDImage(
                        photo: message.image,
                        loadIntent: MediaImageLoadIntent.thumbnail,
                      ),
                    ),
                    Container(color: Colors.black.withValues(alpha: 0.12)),
                    Center(
                      child: Container(
                        width: 28,
                        height: 28,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.52),
                          shape: BoxShape.circle,
                        ),
                        child: const AppIcon(
                          HeroAppIcons.play,
                          size: 14,
                          color: Colors.white,
                        ),
                      ),
                    ),
                    if ((message.videoDuration ?? 0) > 0)
                      Positioned(
                        right: 5,
                        bottom: 5,
                        child: _overlayPill(_duration(message.videoDuration!)),
                      ),
                  ],
                ),
              ),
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
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.body(
                            c.textPrimary,
                            weight: AppTextWeight.semibold,
                          ),
                        ),
                      ),
                      _downloadBadge(state),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption(c.textTertiary),
                  ),
                  if (caption.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      caption,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.footnote(c.textSecondary),
                    ),
                  ],
                  const SizedBox(height: 3),
                  Text(
                    AppStrings.t(AppStringKeys.sharedMediaFromSource, {
                      'value1':
                          '${_sourceTitleFor(message)}${(message.senderName ?? '').isEmpty ? '' : ' | ${message.senderName}'}',
                    }),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption(c.textTertiary),
                  ),
                ],
              ),
            ),
            _rowMenu(message),
          ],
        ),
      ),
    );
  }

  Widget _fileThumb(
    ChatMessage m, {
    required bool isVoice,
    required bool isLink,
  }) {
    final c = context.colors;
    final state = _stateFor(m);
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: state?.completed == true
                ? AppTheme.brand.withValues(alpha: 0.16)
                : AppTheme.brand.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(
            isVoice
                ? HeroAppIcons.microphone.data
                : isLink
                ? HeroAppIcons.link.data
                : HeroAppIcons.solidFile.data,
            size: 21,
            color: state?.completed == true ? AppTheme.brand : AppTheme.brand,
          ),
        ),
        if (state?.completed == true)
          Positioned(
            right: -4,
            bottom: -4,
            child: Container(
              width: 18,
              height: 18,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: AppTheme.brand,
                shape: BoxShape.circle,
                border: Border.all(color: c.background, width: 2),
              ),
              child: AppIcon(
                HeroAppIcons.check,
                size: 11,
                color: AppTheme.brandForeground,
              ),
            ),
          ),
      ],
    );
  }

  Widget _downloadBadge(_SharedFileState? state) {
    if (state?.completed != true) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(left: 8),
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: AppTheme.brand.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        AppStrings.t(AppStringKeys.sharedMediaFilterDownloaded),
        style: AppTextStyle.tiny(
          AppTheme.brand,
          weight: AppTextWeight.semibold,
        ),
      ),
    );
  }

  Widget _overlayPill(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.62),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyle.tiny(Colors.white).copyWith(fontSize: 10),
      ),
    );
  }

  Widget? _messageDate(ChatMessage message) {
    final label = DateText.listLabel(message.date);
    if (label.isEmpty) return null;
    return Text(
      label,
      key: ValueKey('shared-media-date-${message.id}'),
      style: AppTextStyle.caption(context.colors.textTertiary),
    );
  }

  Widget _rowMenu(ChatMessage message) {
    final c = context.colors;
    final state = _stateFor(message);
    return GlassPopupMenu<_SharedMediaMenuAction>(
      trigger: AppIcon(
        HeroAppIcons.ellipsisVertical,
        size: 18,
        color: c.textTertiary,
      ),
      items: [
        glass.GlassMenuItem(
          enabled: _canOpenSourceMessage(message),
          title: AppStrings.t(AppStringKeys.momentsOpenOriginalMessage),
          onTap: () => _openSourceMessage(message),
        ),
        if (_fileId(message) != null) ...[
          const glass.GlassMenuDivider(),
          glass.GlassMenuItem(
            enabled: state?.hasLocalBytes == true,
            title: AppStrings.t(AppStringKeys.sharedMediaDeleteLocalCache),
            isDestructive: state?.hasLocalBytes == true,
            onTap: () => _deleteLocalCache(message),
          ),
        ],
      ],
    );
  }

  Widget _overlayMenu(ChatMessage message) {
    return Container(
      width: 30,
      height: 30,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.42),
        shape: BoxShape.circle,
      ),
      child: GlassPopupMenu<_SharedMediaMenuAction>(
        trigger: const AppIcon(
          HeroAppIcons.ellipsis,
          size: 18,
          color: Colors.white,
        ),
        items: [
          glass.GlassMenuItem(
            enabled: _canOpenSourceMessage(message),
            title: AppStrings.t(AppStringKeys.momentsOpenOriginalMessage),
            onTap: () => _openSourceMessage(message),
          ),
        ],
      ),
    );
  }

  String _linkTitle(ChatMessage message) {
    final preview = message.linkPreview;
    final title = preview?.title.trim() ?? '';
    if (title.isNotEmpty) return title;
    final siteName = preview?.siteName.trim() ?? '';
    if (siteName.isNotEmpty) return siteName;
    final text = message.text.trim().replaceAll('\n', ' ');
    return text.isEmpty ? telegramText(AppStringKeys.sharedMediaLinks) : text;
  }

  String _linkUrl(ChatMessage message) {
    final previewUrl = message.linkPreview?.url.trim() ?? '';
    if (previewUrl.isNotEmpty) return previewUrl;
    final displayUrl = message.linkPreview?.displayUrl.trim() ?? '';
    if (displayUrl.isNotEmpty) return displayUrl;
    final text = message.text.trim();
    final match = RegExp(r'https?://\S+').firstMatch(text);
    if (match != null) return match.group(0)!;
    return text;
  }

  String _messageMeta(ChatMessage message) {
    final parts = [
      DateText.listLabel(message.date),
      if (_usesGlobalSearch(_tab) && _sourceTitleFor(message).isNotEmpty)
        AppStrings.t(AppStringKeys.sharedMediaFromSource, {
          'value1': _sourceTitleFor(message),
        }),
      if (!_usesGlobalSearch(_tab) && (message.senderName ?? '').isNotEmpty)
        AppStrings.t(AppStringKeys.sharedMediaFromSource, {
          'value1': message.senderName,
        }),
    ].where((item) => item.isNotEmpty).toList();
    return parts.join(' · ');
  }

  String _voiceSenderLabel(ChatMessage message) {
    final sender = message.senderName?.trim();
    if (sender != null && sender.isNotEmpty) return sender;
    if (message.isOutgoing) return AppStrings.t(AppStringKeys.chatMeLabel);
    return telegramText(AppStringKeys.sharedMediaVoiceMessages);
  }

  String _downloadLabel(ChatMessage message, _SharedFileState? state) {
    final declared = _declaredSize(message);
    final total = state?.total == 0 ? declared : (state?.total ?? declared);
    final downloaded = state?.completed == true
        ? total
        : (state?.downloaded ?? 0);
    if (state?.completed == true) {
      return AppStrings.t(AppStringKeys.sharedMediaDownloadedSize, {
        'value1': _fileSize(total),
      });
    }
    if (downloaded > 0) {
      return AppStrings.t(AppStringKeys.sharedMediaDownloadProgress, {
        'value1': _fileSize(downloaded),
        'value2': _fileSize(total),
      });
    }
    return AppStrings.t(AppStringKeys.sharedMediaNotDownloadedSize, {
      'value1': _fileSize(total),
    });
  }

  String _videoTitle(ChatMessage message) {
    final text = message.text.trim().replaceAll('\n', ' ');
    if (text.isNotEmpty) return text;
    return AppStrings.t(AppStringKeys.sharedMediaVideoTitleWithDate, {
      'value1': DateText.listLabel(message.date),
    });
  }

  String _musicName(MessageMusic music) {
    final title = music.title.trim().replaceAll('\n', ' ');
    final performer = (music.performer ?? '').trim().replaceAll('\n', ' ');
    if (title.isNotEmpty) return title;
    if (performer.isNotEmpty) return performer;
    return AppStrings.t(AppStringKeys.profileDetailMusic);
  }

  bool _canOpenSourceMessage(ChatMessage message) =>
      _sourceChatIdFor(message) != 0 && message.id != 0;

  void _openSourceMessage(ChatMessage message) {
    if (!_canOpenSourceMessage(message)) return;
    final sourceChatId = _sourceChatIdFor(message);
    final title = _sourceTitleFor(message).trim();
    // Push the chat onto the current navigator so Back returns to this media
    // browser (chat info / profile「聊天文件」/ global files alike).
    NavoRouter.openChatById(
      context,
      chatId: sourceChatId,
      title: title.isNotEmpty ? title : widget.title,
      messageId: message.id,
    );
  }

  int _sourceChatIdFor(ChatMessage message) => message.chatId ?? widget.chatId;

  String _sourceTitleFor(ChatMessage message) {
    final sourceChatId = message.chatId;
    if (sourceChatId != null) {
      return _sourceTitles[sourceChatId] ?? widget.title;
    }
    return widget.title;
  }

  TdFileRef? _fileRef(ChatMessage message) =>
      message.document?.file ?? message.video;

  int? _fileId(ChatMessage message) => _fileRef(message)?.id;

  int _declaredSize(ChatMessage message) => message.document?.size ?? 0;

  _SharedFileState? _stateFor(ChatMessage message) {
    final id = _fileId(message);
    return id == null ? null : _files[id];
  }

  String _fileSize(int bytes) {
    if (bytes >= 1 << 20) return '${(bytes / (1 << 20)).toStringAsFixed(1)} MB';
    if (bytes >= 1 << 10) return '${(bytes / (1 << 10)).toStringAsFixed(0)} KB';
    return '$bytes B';
  }

  String _duration(int seconds) {
    final h = seconds ~/ 3600;
    final m = (seconds % 3600) ~/ 60;
    final s = seconds % 60;
    String two(int value) => value.toString().padLeft(2, '0');
    return h > 0 ? '$h:${two(m)}:${two(s)}' : '$m:${two(s)}';
  }
}
