import '../tdlib/user_read_refresh.dart';
//
//  chat_list_view_model.dart
//
//  Drives the 消息 (chat list) screen. Loads the main chat list from TDLib, then
//  keeps it live by folding in the incremental `update*` events. Ordering:
//  MTProxy promo, then pinned (folder tabs inherit main-list pins + local pins),
//  then by TDLib chat-list order desc. Mute does not affect order.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../app/startup_trace.dart';
import '../app/thermal_work_metrics.dart';
import '../chat/chat_snapshot_merge.dart';
import '../chat/chat_state_store.dart';
import '../premium/premium_status.dart';
import '../settings/keyword_blocker.dart';
import '../tdlib/chat_folder_payload.dart';
import '../tdlib/chat_membership.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/service_message_event.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/td_request_builders.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/theme_controller.dart';
import 'chat_list_load_singleflight.dart';
import 'chat_list_perf.dart';
import 'chat_order_projection.dart';
import 'local_pin_store.dart';

enum _ChatListLoadPhase { idle, loading, retrying, exhausted }

enum _ChatListLoadResult { loaded, exhausted, busy, retryableError, stale }

@visibleForTesting
int extendChatListProjectionLimit({
  required int current,
  required int requested,
  required int maximum,
}) {
  assert(requested > 0);
  assert(maximum > 0);
  return (current + requested).clamp(1, maximum);
}

class _ChatListLoadSession {
  int generation = 0;
  bool requestInFlight = false;
  int foregroundHydrations = 0;
  int projectionLimit = 0;
  bool projectionExhausted = false;
  bool projectionReadFailed = false;
  Completer<void>? foregroundIdle;
  _ChatListLoadPhase phase = _ChatListLoadPhase.idle;

  int extendProjection(int amount, {required int maximum}) {
    projectionExhausted = false;
    projectionLimit = extendChatListProjectionLimit(
      current: projectionLimit,
      requested: amount,
      maximum: maximum,
    );
    return projectionLimit;
  }

  void reset() {
    generation += 1;
    requestInFlight = false;
    foregroundHydrations = 0;
    foregroundIdle = null;
    projectionLimit = 0;
    projectionExhausted = false;
    projectionReadFailed = false;
    phase = _ChatListLoadPhase.idle;
  }
}

/// Whether a chat object contains a live positive position for [chatList].
///
/// The shared entity cache is intentionally long-lived and can contain the
/// `updateNewChat` snapshot from before later `updateChatPosition` events. A
/// `getChats` result is enough to tell us that an id belongs to the requested
/// list, but a cached chat without that position must be refreshed before it
/// can be projected safely.
@visibleForTesting
bool chatHasPositivePositionInList(
  Map<String, dynamic> chat,
  Map<String, dynamic> chatList,
) {
  final wantedType = chatList.type ?? chatList['@type'];
  final wantedFolderId = chatList.integer('chat_folder_id');
  for (final position
      in chat.objects('positions') ?? const <Map<String, dynamic>>[]) {
    if ((position.int64('order') ?? 0) <= 0) continue;
    final list = position.obj('list');
    if (list?.type != wantedType) continue;
    if (wantedType != 'chatListFolder' ||
        list?.integer('chat_folder_id') == wantedFolderId) {
      return true;
    }
  }
  return false;
}

class ChatFilterOption {
  const ChatFilterOption({
    required this.title,
    this.folderId,
    this.iconName,
    this.colorId = -1,
    this.unreadChatCount = 0,
    this.unreadMessageCount = 0,
  });

  final String title;
  final int? folderId;
  final String? iconName;
  final int colorId;
  final int unreadChatCount;
  final int unreadMessageCount;

  bool get isAll => folderId == null;

  int countFor(UnreadBadgeMode mode) => switch (mode) {
    UnreadBadgeMode.messages => unreadMessageCount,
    UnreadBadgeMode.chats => unreadChatCount,
  };

  ChatFilterOption copyWith({
    String? title,
    int? folderId,
    String? iconName,
    int? colorId,
    int? unreadChatCount,
    int? unreadMessageCount,
    bool clearIconName = false,
  }) => ChatFilterOption(
    title: title ?? this.title,
    folderId: folderId ?? this.folderId,
    iconName: clearIconName ? null : (iconName ?? this.iconName),
    colorId: colorId ?? this.colorId,
    unreadChatCount: unreadChatCount ?? this.unreadChatCount,
    unreadMessageCount: unreadMessageCount ?? this.unreadMessageCount,
  );
}

class ChatListViewModel extends ChangeNotifier {
  ChatListViewModel({TdClient? client}) : _client = client ?? TdClient.shared;

  @visibleForTesting
  void applyFoldersForTesting(Map<String, dynamic> update) =>
      _applyChatFolders(update);

  @visibleForTesting
  void seedSummaryForTesting(ChatSummary summary) {
    _map[summary.id] = summary;
    _markRowChanged(summary.id);
    _chats = _map.values.toList();
    _visibleChatIds = _chats.map((chat) => chat.id).toSet();
    _listening = true;
    _lifecycleSlot = _client.activeSlot;
    _unreadCacheSub ??= _client.onUnreadCacheChanged.listen(
      (_) => _syncFolderUnread(),
    );
    _subscribeEntities();
    _chatStateSub ??= ChatStateStore.shared.changes.listen(
      _applySharedChatState,
    );
  }

  @visibleForTesting
  void publishProjectionForTesting() {
    _exhaustedChatLists.add(_chatListKey(_activeChatList));
    _resort();
  }

  @visibleForTesting
  void mutateSummaryForTesting(
    int chatId,
    void Function(ChatSummary summary) mutation,
  ) {
    _mutate(chatId, mutation);
  }

  @visibleForTesting
  void applyUpdateForTesting(Map<String, dynamic> update) => _apply(update);

  List<ChatSummary> _chats = [];
  List<ChatSummary> _archived = [];
  List<ChatFilterOption> _filters = const [
    ChatFilterOption(title: AppStringKeys.topicChatAllFilter),
  ];
  ChatFilterOption _selectedFilter = const ChatFilterOption(
    title: AppStringKeys.topicChatAllFilter,
  );
  String? notice;
  bool _initialLoading = true;
  bool _initialStateTraced = false;
  bool _firstRowsTraced = false;
  int? _resortFrame;
  Timer? _archivePreviewTimer;
  Timer? _folderUnreadTimer;
  StreamSubscription<void>? _unreadCacheSub;
  StreamSubscription<TelegramEntityChange>? _entitySub;

  /// Last row state delivered to listeners. Mutations update only their own
  /// entry; `_resort` never rebuilds an all-chat string fingerprint. This is
  /// critical during TDLib's cold-start update burst, where the old O(n²)
  /// string construction could occupy the iOS main run loop for over a second.
  final Map<int, Object> _lastChatFingerprints = {};
  Set<int> _lastChangedChatIds = const {};
  Set<int> _visibleChatIds = const {};
  final Map<int, int> _chatVersions = {};
  bool _lastNotifyStructural = false;
  List<int> _lastNotifiedChatIds = const [];
  List<int> _lastNotifiedArchiveIds = const [];
  int? _lastNotifiedFolderId;

  /// Chat ids whose row data changed in the latest notify. Rows short-circuit
  /// their rebuild unless their id is here or the list structure changed.
  Set<int> get lastChangedChatIds => _lastChangedChatIds;

  /// True when the latest notify changed the visible id order / folder switch
  /// (every row must rebuild); false for pure per-chat updates.
  bool get lastNotifyStructural => _lastNotifyStructural;

  /// Bumped whenever the visible id order / folder / initial state changes.
  /// The list body rebuilds on this signal only; per-chat updates are handled
  /// by each row's own narrow listener (avoids 30+ full ListView rebuilds/sec).
  final ValueNotifier<int> _structuralGeneration = ValueNotifier(0);
  final ValueNotifier<int> _folderPresentationGeneration = ValueNotifier(0);
  List<Object?> _lastFolderPresentation = const [];
  ValueListenable<int> get folderPresentationGeneration =>
      _folderPresentationGeneration;

  ValueListenable<int> get structuralGeneration => _structuralGeneration;

  /// Monotonic per-chat version, bumped whenever the row data changes. Rows
  /// include it in their cache signature so only changed chats rebuild.
  int chatVersion(int chatId) => _chatVersions[chatId] ?? 0;

  static const _shortListContinueThreshold = 24;

  List<ChatSummary> get chats => _chats;
  List<ChatSummary> get archived => _archived;
  // The archive entry aggregates several rows, even when their order is stable.
  int _archiveRevision = 0;
  int get archiveRevision => _archiveRevision;

  /// Authoritative current instance for a chat id (rows re-fetch here on
  /// their own notify so per-chat updates render without a list rebuild).
  ChatSummary? chatById(int id) => _map[id];
  List<ChatFilterOption> get filters => _filters;
  ChatFilterOption get selectedFilter => _selectedFilter;
  bool get isAllFilter => _selectedFilter.isAll;
  bool get isInitialLoading => _initialLoading && _chats.isEmpty;

  /// Authoritative store keyed by chat id; `chats` is a sorted projection.
  final Map<int, ChatSummary> _map = {};
  final Map<int, Map<String, dynamic>> _lastMessagePayloads = {};
  final Set<int> _rowDirtyIds = {};
  final Map<int, Map<int, int>> _folderOrders = {};

  /// folderId → set of chat ids pinned in that folder.
  final Map<int, Set<int>> _folderPinned = {};
  final Map<int, Map<String, Map<String, dynamic>>> _pendingPositions = {};
  final Map<int, bool> _joinedChatCache = {};
  final Map<String, String> _senderNames = {};
  final Map<String, Set<int>> _pendingSenderTargets = {};
  final Map<int, String?> _lastSenderKeys = {};
  final Set<String> _resolvingSenders = {};
  final Set<int> _resolvingPeers = {};
  final Set<int> _resolvingForums = {};
  final Set<int> _resolvingFolders = {};

  /// Unmuted unread totals keyed by folder id; `null` = main / "全部".
  final Map<int?, int> _folderChatUnread = {};
  final Map<int?, int> _folderMessageUnread = {};
  int? _meUserId;
  // Premium flag is owned by [PremiumStatus.shared].
  bool get _meIsPremium => PremiumStatus.shared.isPremium;
  // Conservative offline fallback. The authoritative value is refreshed from
  // TDLib, but a failed option query must never make a free account try to
  // exceed its server quota before falling back to a local pin.
  int _pinLimitMain = 3;
  int _pinLimitFolder = 100;
  bool _pinLimitsReady = false;
  final LocalPinStore _localPins = LocalPinStore.shared;

  final TdClient _client;
  StreamSubscription? _sub;
  StreamSubscription<ChatStateChange>? _chatStateSub;
  bool _listening = false;
  int _lifecycleGeneration = 0;
  int? _lifecycleSlot;
  final Map<String, _ChatListLoadSession> _loadSessions = {};
  final Set<String> _exhaustedChatLists = {};
  static const _pageSize = 100;
  static const _initialPageSize = 36;
  static const _initialArchivePageSize = 24;
  static const _chatHydrateConcurrency = 8;
  // Archive preview hydration must leave enough TDLib/query capacity for an
  // explicit scroll, refresh, folder change, or chat-open action.
  static const _backgroundHydrateConcurrency = 3;
  bool _archiveStartupScheduled = false;

  /// TDLib accepts an int32. Normal viewport demand grows one page at a time.
  static const _maxHydrateLimit = 0x7fffffff;
  static const _markReadLimit = 10000;

  void onAppear({int? initialFolderId}) {
    if (_listening) return;
    if (initialFolderId != null) {
      _selectedFilter = ChatFilterOption(title: '', folderId: initialFolderId);
    }
    _listening = true;
    _lifecycleGeneration += 1;
    _lastMessagePayloads.clear();
    _summaryRefreshAttempts.clear();
    _rowDirtyIds.clear();
    _lifecycleSlot = _client.activeSlot;
    final active = _client.unreadCountsForActiveSlot();
    _folderChatUnread[null] = active.chatCount;
    _folderMessageUnread[null] = active.messageCount;
    _subscribe();
    _unreadCacheSub = _client.onUnreadCacheChanged.listen(
      (_) => _syncFolderUnread(),
    );
    _syncFolderUnread();
    PremiumStatus.shared.addListener(_onPremiumChanged);
    _localPins.addListener(_onLocalPinsChanged);
    unawaited(PremiumStatus.shared.ensureStarted());
    _loadFilters();
    unawaited(_ensureMeAndSavedMessages());
    unawaited(_prepareLocalPins());
    _loadChats(_initialPageSize);
  }

  void _onPremiumChanged() {
    unawaited(_refreshPinLimits());
  }

  void _onLocalPinsChanged() {
    if (_listening) unawaited(_refreshLocalPinProjection());
  }

  Future<void> _refreshLocalPinProjection() async {
    final slot = _lifecycleSlot ?? _client.activeSlot;
    final generation = _lifecycleGeneration;
    await _localPins.ensureSlotLoaded(slot: slot);
    if (!_isCurrentLifecycle(slot, generation)) return;
    final missing = _localPins
        .allPinnedIds(slot: slot)
        .where((chatId) => !_map.containsKey(chatId))
        .toList(growable: false);
    if (missing.isNotEmpty) {
      await _ensureChatsLoadedBatch(missing);
    }
    if (_isCurrentLifecycle(slot, generation)) {
      _resort(forceNotify: true);
    }
  }

  /// Resolve current user and create the Saved Messages chat so an empty
  /// 收藏夹 still appears in the main list (official Telegram behavior).
  Future<void> _ensureMeAndSavedMessages() async {
    final slot = _client.activeSlot;
    final generation = _lifecycleGeneration;
    try {
      final me = await _client.query({'@type': 'getMe'});
      if (!_isCurrentLifecycle(slot, generation)) return;
      final myId = me.int64('id');
      if (myId == null) return;
      _meUserId = myId;
      _retagSavedMessages();
      unawaited(_refreshPinLimits());
      final raw = await _client.query({
        '@type': 'createPrivateChat',
        'user_id': myId,
        'force': false,
      });
      if (!_isCurrentLifecycle(slot, generation)) return;
      await _ingestRawChat(
        raw,
        schedule: true,
        expectedSlot: slot,
        expectedGeneration: generation,
      );
    } catch (_) {}
  }

  Future<void> _prepareLocalPins() async {
    final slot = _client.activeSlot;
    final generation = _lifecycleGeneration;
    await _localPins.ensureSlotLoaded(slot: slot);
    if (!_isCurrentLifecycle(slot, generation)) return;
    // Local pins are allowed to outlive the current TDLib first page. Hydrate
    // them explicitly so their list projection can be restored immediately.
    await _ensureChatsLoadedBatch(_localPins.allPinnedIds(slot: slot).toList());
    if (!_isCurrentLifecycle(slot, generation)) return;
    _scheduleResort();
  }

  Future<void> _refreshPinLimits({
    int? expectedSlot,
    int? expectedGeneration,
    int? expectedClientId,
  }) async {
    final slot = expectedSlot ?? _lifecycleSlot ?? _client.activeSlot;
    final generation = expectedGeneration ?? _lifecycleGeneration;
    final clientId = expectedClientId ?? _client.clientId(slot);
    if (clientId == null || !_isCurrentLifecycle(slot, generation)) return;
    await PremiumStatus.shared.ensureStarted();
    if (!_isCurrentLifecycle(slot, generation)) return;
    final premium = _meIsPremium;

    var main = premium ? 10 : 3;
    var folder = premium ? 200 : 100;
    try {
      final mainOpt = await _client.queryTo({
        '@type': 'getOption',
        'name': premium
            ? 'dialogs_pinned_limit_premium'
            : 'dialogs_pinned_limit_default',
      }, clientId);
      if (!_isCurrentLifecycle(slot, generation)) return;
      final v = mainOpt.integer('value') ?? mainOpt.int64('value');
      if (v != null && v > 0) main = v;
    } catch (_) {}
    try {
      final folderOpt = await _client.queryTo({
        '@type': 'getOption',
        'name': premium
            ? 'dialogs_folder_pinned_limit_premium'
            : 'dialogs_folder_pinned_limit_default',
      }, clientId);
      if (!_isCurrentLifecycle(slot, generation)) return;
      final v = folderOpt.integer('value') ?? folderOpt.int64('value');
      if (v != null && v > 0) folder = v;
    } catch (_) {}
    if (!_isCurrentLifecycle(slot, generation)) return;
    _pinLimitMain = main;
    _pinLimitFolder = folder;
    _pinLimitsReady = true;
  }

  void _markSavedMessages(ChatSummary summary) {
    final me = _meUserId;
    summary.isSavedMessages =
        me != null &&
        summary.kind == ChatKind.privateChat &&
        summary.peerUserId == me;
  }

  void _retagSavedMessages() {
    if (_meUserId == null) return;
    var changed = false;
    for (final chat in _map.values) {
      final before = chat.isSavedMessages;
      _markSavedMessages(chat);
      if (chat.isSavedMessages != before) {
        _markRowChanged(chat.id);
        changed = true;
      }
    }
    if (changed) _scheduleResort();
  }

  @override
  void dispose() {
    _listening = false;
    _lifecycleGeneration += 1;
    _lifecycleSlot = null;
    _lastMessagePayloads.clear();
    _summaryRefreshAttempts.clear();
    _rowDirtyIds.clear();
    _pendingChatHydrations.clear();
    for (final session in _loadSessions.values) {
      session.reset();
    }
    PremiumStatus.shared.removeListener(_onPremiumChanged);
    _localPins.removeListener(_onLocalPinsChanged);
    _sub?.cancel();
    _chatStateSub?.cancel();
    _cancelResortFrame();
    _archivePreviewTimer?.cancel();
    _archivePreviewTimer = null;
    _unreadCacheSub?.cancel();
    _entitySub?.cancel();
    _folderUnreadTimer?.cancel();
    _folderUnreadTimer = null;
    _folderPresentationGeneration.dispose();
    _structuralGeneration.dispose();
    super.dispose();
  }

  /// Single notify funnel so the debug audit can count every model broadcast.
  void _notifyListeners() {
    ThermalWorkMetrics.shared.add(ThermalWorkCounter.chatListNotifications);
    final folders = <Object?>[
      _selectedFilter.folderId,
      for (final f in _filters)
        (
          f.folderId,
          f.title,
          f.iconName,
          f.colorId,
          f.unreadChatCount,
          f.unreadMessageCount,
        ),
    ];
    if (!listEquals(folders, _lastFolderPresentation)) {
      _lastFolderPresentation = folders;
      _folderPresentationGeneration.value++;
    }
    ChatListPerf.recordNotify();
    notifyListeners();
  }

  // MARK: - Loading

  Map<String, dynamic> get _activeChatList => _selectedFilter.folderId == null
      ? {'@type': 'chatListMain'}
      : {'@type': 'chatListFolder', 'chat_folder_id': _selectedFilter.folderId};

  void _loadFilters() {
    final cached = _client.latestChatFoldersUpdate;
    if (cached != null) _applyChatFolders(cached);
  }

  void _applyChatFolders(Map<String, dynamic> object) {
    final raw =
        object.objects('chat_folders') ??
        object.objects('chat_folder_infos') ??
        const <Map<String, dynamic>>[];
    final folders = <ChatFilterOption>[
      ChatFilterOption(
        title: AppStringKeys.topicChatAllFilter,
        unreadChatCount: _folderChatUnread[null] ?? 0,
        unreadMessageCount: _folderMessageUnread[null] ?? 0,
      ),
    ];
    for (final folder in raw) {
      final id = folder.integer('id') ?? folder.integer('chat_folder_id');
      if (id == null) continue;
      final title = _folderTitle(folder, id);
      folders.add(
        ChatFilterOption(
          title: title,
          folderId: id,
          iconName: chatFolderIconName(folder),
          colorId: folder.integer('color_id') ?? -1,
          unreadChatCount: _folderChatUnread[id] ?? 0,
          unreadMessageCount: _folderMessageUnread[id] ?? 0,
        ),
      );
    }
    _filters = folders;
    _syncFolderUnread();
    if (_selectedFilter.folderId != null &&
        !_filters.any((f) => f.folderId == _selectedFilter.folderId)) {
      _selectedFilter = _filters.first;
      _loadChats(_pageSize);
      _resort();
    } else {
      _selectedFilter = _filters.firstWhere(
        (f) => f.folderId == _selectedFilter.folderId,
        orElse: () => _filters.first,
      );
    }
    _notifyListeners();
  }

  void _publishFolderUnread() {
    _filters = [
      for (final filter in _filters)
        filter.copyWith(
          unreadChatCount: _folderChatUnread[filter.folderId] ?? 0,
          unreadMessageCount: _folderMessageUnread[filter.folderId] ?? 0,
        ),
    ];
    _selectedFilter = _filters.firstWhere(
      (f) => f.folderId == _selectedFilter.folderId,
      orElse: () => _filters.first,
    );
    _notifyListeners();
  }

  void _syncFolderUnread() {
    if (!_listening || _lifecycleSlot != _client.activeSlot) return;
    for (final filter in _filters) {
      final counts = _client.unreadCountsForList(
        filter.folderId == null
            ? const {'@type': 'chatListMain'}
            : {'@type': 'chatListFolder', 'chat_folder_id': filter.folderId},
        slot: _lifecycleSlot,
      );
      _folderChatUnread[filter.folderId] = counts.chatCount;
      _folderMessageUnread[filter.folderId] = counts.messageCount;
    }
    _scheduleFolderUnreadPublish();
  }

  /// Debounce folder-tab unread badges: TDLib emits chat/message unread count
  /// updates in bursts during startup; publishing each one rebuilds the folder
  /// strip. Coalesce to one notify per 16ms window.
  void _scheduleFolderUnreadPublish() {
    if (!_listening) return;
    if (_folderUnreadTimer != null) return;
    _folderUnreadTimer = Timer(const Duration(milliseconds: 16), () {
      _folderUnreadTimer = null;
      _publishFolderUnread();
    });
  }

  String _folderTitle(Map<String, dynamic> folder, int id) =>
      folder.obj('name')?.obj('text')?.str('text') ??
      folder.obj('title')?.str('text') ??
      folder.str('title') ??
      folder.str('name') ??
      AppStrings.t(AppStringKeys.chatInfoFolderName, {'value1': id});

  void _ensureFolderOption(int id) {
    if (_filters.any((f) => f.folderId == id)) return;
    _filters = [
      ..._filters,
      ChatFilterOption(
        title: AppStrings.t(AppStringKeys.chatInfoFolderName, {'value1': id}),
        folderId: id,
        unreadChatCount: _folderChatUnread[id] ?? 0,
        unreadMessageCount: _folderMessageUnread[id] ?? 0,
      ),
    ];
    _notifyListeners();
    if (_resolvingFolders.contains(id)) return;
    _resolvingFolders.add(id);
    _client
        .query({'@type': 'getChatFolder', 'chat_folder_id': id})
        .then((folder) {
          _resolvingFolders.remove(id);
          final title = _folderTitle(folder, id);
          final icon = chatFolderIconName(folder);
          final colorId = folder.integer('color_id') ?? -1;
          _filters = [
            for (final filter in _filters)
              filter.folderId == id
                  ? filter.copyWith(
                      title: title,
                      iconName: icon,
                      colorId: colorId,
                      clearIconName: icon == null,
                    )
                  : filter,
          ];
          if (_selectedFilter.folderId == id) {
            _selectedFilter = _filters.firstWhere((f) => f.folderId == id);
          }
          _notifyListeners();
        })
        .catchError((_) {
          _resolvingFolders.remove(id);
        });
  }

  void selectFilter(ChatFilterOption filter) {
    if (filter.folderId == _selectedFilter.folderId) return;
    _selectedFilter = filter;
    _resetLoadSession(_chatListKey(_activeChatList));
    _loadChats(_pageSize);
    _resort();
  }

  void selectAllFilter() {
    if (_selectedFilter.isAll) return;
    _selectedFilter = _filters.first;
    _resetLoadSession('main');
    _loadChats(_pageSize);
    _resort();
  }

  String _chatListKey(Map<String, dynamic> list) =>
      switch (list.type ?? list['@type']) {
        'chatListFolder' => 'folder:${list.integer('chat_folder_id') ?? 0}',
        'chatListArchive' => 'archive',
        _ => 'main',
      };

  _ChatListLoadSession _loadSession(String key) =>
      _loadSessions.putIfAbsent(key, _ChatListLoadSession.new);

  Future<_ChatListLoadResult> _loadChatList(
    Map<String, dynamic> list,
    int limit, {
    bool background = false,
  }) async {
    final key = _chatListKey(list);
    final session = _loadSession(key);
    if (_exhaustedChatLists.contains(key) ||
        session.phase == _ChatListLoadPhase.exhausted) {
      return _ChatListLoadResult.exhausted;
    }
    if (session.requestInFlight) return _ChatListLoadResult.busy;
    final generation = session.generation;
    final slot = _client.activeSlot;
    session.requestInFlight = true;
    session.phase = _ChatListLoadPhase.loading;
    try {
      await ChatListLoadSingleflight.run<Map<String, dynamic>>(
        slot: slot,
        listKey: key,
        load: () {
          ChatListPerf.recordLoadChats(key);
          return _client.query({
            '@type': 'loadChats',
            'chat_list': list,
            'limit': limit,
          });
        },
      );
      if (!_listening ||
          session.generation != generation ||
          _client.activeSlot != slot) {
        return _ChatListLoadResult.stale;
      }
      session.phase = _ChatListLoadPhase.idle;
      return _ChatListLoadResult.loaded;
    } catch (error) {
      if (!_listening ||
          session.generation != generation ||
          _client.activeSlot != slot) {
        return _ChatListLoadResult.stale;
      }
      if (error is TdError && error.code == 404) {
        _exhaustedChatLists.add(key);
        session.phase = _ChatListLoadPhase.exhausted;
        // 404 means TDLib has finished loading this list into its own memory.
        // It does not mean the UI must synchronously materialize every chat.
        // The projection grows only when the viewport asks for more rows.
        return _ChatListLoadResult.exhausted;
      }
      session.phase = _ChatListLoadPhase.retrying;
      return _ChatListLoadResult.retryableError;
    } finally {
      session.requestInFlight = false;
    }
  }

  void _loadChats(int limit) {
    unawaited(_loadAndHydrateChatList(_activeChatList, limit));
  }

  void _deferArchivePreviewAfterInitial() {
    // The archive fold needs a small preview, but the main list stays
    // demand-driven. TDLib owns network synchronization and update delivery;
    // eagerly draining every locally known chat here only floods the Dart UI
    // isolate with parsing/sorting work immediately after the first frame.
    final generation = _lifecycleGeneration;
    final slot = _lifecycleSlot ?? _client.activeSlot;
    _archivePreviewTimer?.cancel();
    _archivePreviewTimer = Timer(const Duration(milliseconds: 300), () {
      _archivePreviewTimer = null;
      if (!_isCurrentLifecycle(slot, generation) || _initialLoading) return;
      if (!_archiveStartupScheduled) {
        _archiveStartupScheduled = true;
        _loadArchive(_initialArchivePageSize, background: true);
      }
    });
  }

  void _loadArchive(int limit, {bool background = false}) {
    unawaited(
      _loadAndHydrateChatList(
        {'@type': 'chatListArchive'},
        limit,
        background: background,
      ),
    );
  }

  ChatSummary? get savedMessages => _map[_meUserId];

  // A picker displays main and archive together. Neither the short archive
  // preview nor a TDLib 404 means that every cached row is materialized.
  bool _listHasMore(String key) {
    final session = _loadSession(key);
    return session.projectionLimit < _maxHydrateLimit &&
        !(session.projectionExhausted && _exhaustedChatLists.contains(key));
  }

  bool get pickerHasMore => _listHasMore('main') || _listHasMore('archive');

  bool get archiveHasMore => _listHasMore('archive');

  Future<void> loadPickerPage({bool archiveOnly = false}) async {
    _archiveStartupScheduled = true;
    _archivePreviewTimer?.cancel();
    await Future.wait([
      for (final key in [if (!archiveOnly) 'main', 'archive'])
        if (_listHasMore(key)) _loadPickerList(key),
    ]);
  }

  Future<void> _loadPickerList(String key) async {
    final session = _loadSession(key);
    if (session.foregroundHydrations > 0 || session.requestInFlight) {
      await session.foregroundIdle?.future;
      return;
    }
    await _loadAndHydrateChatList({
      '@type': key == 'main' ? 'chatListMain' : 'chatListArchive',
    }, _pageSize);
    if (session.projectionReadFailed ||
        session.phase == _ChatListLoadPhase.retrying) {
      throw StateError('Chat list unavailable');
    }
  }

  void loadMore() => _loadChats(_pageSize);

  /// Scroll / short-list helper: load another page unless already exhausted.
  void loadMoreIfNeeded() {
    final key = _chatListKey(_activeChatList);
    final session = _loadSession(key);
    if (!_listHasMore(key) || session.foregroundHydrations > 0) {
      return;
    }
    if (session.requestInFlight) return;
    loadMore();
  }

  bool get isActiveListExhausted =>
      !_listHasMore(_chatListKey(_activeChatList));

  Future<void> refresh() async {
    if (!isUserReadRefresh) return runUserReadRefresh(refresh);
    final activeKey = _chatListKey(_activeChatList);
    _resetLoadSession(activeKey);
    _resetLoadSession('archive');
    _loadFilters();
    await Future.wait([
      _client.refreshUnreadCounts(),
      _loadAndHydrateChatList(_activeChatList, _pageSize),
      _loadAndHydrateChatList({'@type': 'chatListArchive'}, _pageSize),
    ]);
    _resort();
  }

  void _resetLoadSession(String key) {
    final session = _loadSession(key);
    session.reset();
    _exhaustedChatLists.remove(key);
  }

  Future<void> _loadAndHydrateChatList(
    Map<String, dynamic> list,
    int limit, {
    bool background = false,
  }) async {
    final slot = _client.activeSlot;
    final generation = _lifecycleGeneration;
    final session = _loadSession(_chatListKey(list));
    final projectionLimit = session.extendProjection(
      limit,
      maximum: _maxHydrateLimit,
    );
    if (!background) {
      session.foregroundHydrations++;
      session.foregroundIdle ??= Completer<void>();
      ChatListPerf.recordInteractiveLoad();
    }
    try {
      // Cache-first: paint whatever TDLib already has in memory, then ask it to
      // load more from the local DB / network. Awaiting loadChats first used to
      // block the skeleton screen on weak networks even when chats were cached.
      final firstHydrate = _hydrateChatList(
        list,
        limit: projectionLimit,
        allowEmptyFinish: false,
        // 首屏先行（awaitBatch 默认 false）：逐条 getChat 由 _scheduleResort
        // 驱动，第一条聊天 ingest 即翻转骨架，不再等整批返回；第二遍 hydrate
        // 仍整批补页。
      );
      final loaded = _loadChatList(list, limit, background: background);
      await firstHydrate;
      final loadResult = await loaded;
      if (!_isCurrentLifecycle(slot, generation)) return;
      // Keep skeleton until we have rows — empty finish here caused
      // skeleton → empty → fill flash on cold start.
      await _hydrateChatList(
        list,
        limit: projectionLimit,
        allowEmptyFinish: false,
        awaitBatch: true,
        background: background,
      );
      if (!_isCurrentLifecycle(slot, generation)) return;
      // Empty list after load+hydrate: drop skeleton (new account / filtered).
      if (_map.isEmpty && loadResult == _ChatListLoadResult.exhausted) {
        _finishInitialLoadingIfNeeded(force: true);
      }
      _scheduleResort();
    } finally {
      if (!background) {
        session.foregroundHydrations--;
        if (session.foregroundHydrations == 0) {
          session.foregroundIdle?.complete();
          session.foregroundIdle = null;
        }
      }
    }
  }

  /// Gives paint/input work a turn and, when necessary, lets an explicit list
  /// action finish before this low-priority completion loop continues.
  Future<void> _yieldBackgroundWork(
    _ChatListLoadSession session, {
    bool delay = false,
  }) async {
    ChatListPerf.recordBackgroundYield();
    await Future<void>.delayed(Duration.zero);
    final foreground = session.foregroundIdle;
    if (foreground != null) await foreground.future;
    if (delay) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
  }

  Future<void> _hydrateChatList(
    Map<String, dynamic> list, {
    required int limit,
    bool allowEmptyFinish = true,
    bool awaitBatch = false,
    bool background = false,
  }) async {
    final slot = _client.activeSlot;
    final generation = _lifecycleGeneration;
    // getChats returns the top N chats already managed by TDLib. Query exactly
    // the viewport demand accumulated by the load session; never double to an
    // implicit 10,000-chat sweep during cold start.
    final requestLimit = limit.clamp(1, _maxHydrateLimit);
    final session = _loadSession(_chatListKey(list));
    try {
      final res = await _client.query({
        '@type': 'getChats',
        'chat_list': list,
        'limit': requestLimit,
      });
      if (!_isCurrentLifecycle(slot, generation)) return;
      session.projectionReadFailed = false;
      final ids = res.int64Array('chat_ids') ?? const <int>[];
      session.projectionExhausted = ids.length < requestLimit;
      if (ids.isEmpty) {
        if (allowEmptyFinish) _finishInitialLoadingIfNeeded(force: true);
        return;
      }
      final forceIds = <int>{
        for (final id in ids)
          if (_needsPositionRefresh(id, list)) id,
      };
      if (awaitBatch) {
        await _ensureChatsLoadedBatch(
          ids,
          forceIds: forceIds,
          background: background,
          afterBackgroundBatch: background
              ? () => _yieldBackgroundWork(session)
              : null,
        );
      } else {
        for (final id in ids) {
          // A folder row can already exist from the main list, so refresh it
          // once when that list position is still missing. Stable rows reuse
          // the shared entity cache instead of re-fetching every hydrate pass.
          _ensureChatLoaded(id, force: forceIds.contains(id));
        }
      }
    } catch (_) {
      if (!_isCurrentLifecycle(slot, generation)) return;
      session.projectionReadFailed = true;
      if (allowEmptyFinish) _finishInitialLoadingIfNeeded(force: true);
    }
  }

  // MARK: - Row actions (swipe)

  int get _pinProjectionSlot => _lifecycleSlot ?? _client.activeSlot;

  bool _mainEffectivePinned(ChatSummary chat, {int? slot}) {
    return chat.isPinned ||
        _localPins.isPinned(
          LocalPinStore.mainKey,
          chat.id,
          slot: slot ?? _pinProjectionSlot,
        );
  }

  bool _folderEffectivePinned(int folderId, ChatSummary chat, {int? slot}) {
    if (_folderPinned[folderId]?.contains(chat.id) ?? false) return true;
    if (_localPins.isPinned(
      LocalPinStore.folderKey(folderId),
      chat.id,
      slot: slot ?? _pinProjectionSlot,
    )) {
      return true;
    }
    return _mainEffectivePinned(chat, slot: slot);
  }

  /// Pin state for the list currently shown (main / archive / folder).
  bool isPinnedInCurrentList(ChatSummary chat, {bool archived = false}) {
    if (archived) {
      return chat.isPinned ||
          _localPins.isPinned(
            LocalPinStore.archiveKey,
            chat.id,
            slot: _pinProjectionSlot,
          );
    }
    final folderId = _selectedFilter.folderId;
    if (folderId != null) return _folderEffectivePinned(folderId, chat);
    return _mainEffectivePinned(chat);
  }

  void togglePin(ChatSummary chat, {bool archived = false}) {
    // MTProxy-sponsored chats are pinned by TDLib while unsubscribed; they
    // cannot be toggled with toggleChatIsPinned (official client behavior).
    if (chat.isMtprotoProxySponsored) return;
    unawaited(_togglePin(chat, archived: archived));
  }

  Future<void> _togglePin(ChatSummary chat, {bool archived = false}) async {
    final slot = _lifecycleSlot ?? _client.activeSlot;
    final generation = _lifecycleGeneration;
    final clientId = _client.clientId(slot);
    if (clientId == null || !_isCurrentLifecycle(slot, generation)) return;
    final id = chat.id;
    final folderId = archived ? null : _selectedFilter.folderId;
    final listKey = archived
        ? LocalPinStore.archiveKey
        : folderId == null
        ? LocalPinStore.mainKey
        : LocalPinStore.folderKey(folderId);
    final chatList = archived
        ? <String, dynamic>{'@type': 'chatListArchive'}
        : folderId == null
        ? <String, dynamic>{'@type': 'chatListMain'}
        : <String, dynamic>{
            '@type': 'chatListFolder',
            'chat_folder_id': folderId,
          };

    await _localPins.ensureSlotLoaded(slot: slot);
    if (!_isCurrentLifecycle(slot, generation)) return;
    if (!_pinLimitsReady) {
      await _refreshPinLimits(
        expectedSlot: slot,
        expectedGeneration: generation,
        expectedClientId: clientId,
      );
      if (!_isCurrentLifecycle(slot, generation)) return;
    }

    final currentlyPinned = archived
        ? chat.isPinned ||
              _localPins.isPinned(LocalPinStore.archiveKey, id, slot: slot)
        : folderId == null
        ? _mainEffectivePinned(chat, slot: slot)
        : _folderEffectivePinned(folderId, chat, slot: slot);
    final newValue = !currentlyPinned;
    final serverPinned = folderId == null
        ? chat.isPinned
        : _folderPinned[folderId]?.contains(id) ?? false;

    if (!newValue) {
      // Unpin in the current list. Folder view also clears inherited main pins
      // so the chat no longer appears pinned inside this folder.
      await _localPins.setPinned(listKey, id, false, slot: slot);
      if (!_isCurrentLifecycle(slot, generation)) return;

      if (folderId != null) {
        final folderServerPinned =
            _folderPinned[folderId]?.contains(id) ?? false;
        if (folderServerPinned) {
          final mutation = _applyOptimisticPin(chat, chatList, false);
          try {
            await _client.queryTo({
              '@type': 'toggleChatIsPinned',
              'chat_list': chatList,
              'chat_id': id,
              'is_pinned': false,
            }, clientId);
          } catch (error) {
            if (!_isCurrentLifecycle(slot, generation)) return;
            await ChatStateStore.shared.rollbackOrRefresh(mutation);
            notice = _pinErrorNotice(error);
            return;
          }
        }

        if (_mainEffectivePinned(chat, slot: slot)) {
          await _localPins.setPinned(
            LocalPinStore.mainKey,
            id,
            false,
            slot: slot,
          );
          if (!_isCurrentLifecycle(slot, generation)) return;
          final mainServerPinned = chat.isPinned;
          if (mainServerPinned) {
            final mutation = _applyOptimisticPin(chat, const {
              '@type': 'chatListMain',
            }, false);
            try {
              await _client.queryTo({
                '@type': 'toggleChatIsPinned',
                'chat_list': {'@type': 'chatListMain'},
                'chat_id': id,
                'is_pinned': false,
              }, clientId);
            } catch (error) {
              if (!_isCurrentLifecycle(slot, generation)) return;
              await ChatStateStore.shared.rollbackOrRefresh(mutation);
              notice = _pinErrorNotice(error);
              return;
            }
          } else {
            _resort();
          }
        } else {
          _resort();
        }
        return;
      }

      // Main / archive unpin.
      if (!serverPinned) {
        _resort();
        return;
      }
      final mutation = _applyOptimisticPin(chat, chatList, false);
      try {
        await _client.queryTo({
          '@type': 'toggleChatIsPinned',
          'chat_list': chatList,
          'chat_id': id,
          'is_pinned': false,
        }, clientId);
      } catch (error) {
        if (!_isCurrentLifecycle(slot, generation)) return;
        await ChatStateStore.shared.rollbackOrRefresh(mutation);
        notice = _pinErrorNotice(error);
      }
      return;
    }

    // Pin: sync while under quota; otherwise local-only + toast.
    final pinnedCount = archived
        ? _archived.where((c) => c.isPinned).length
        : folderId == null
        ? _map.values.where((c) => c.order > 0 && c.isPinned).length
        : _folderPinned[folderId]?.length ?? 0;
    final pinLimit = folderId == null ? _pinLimitMain : _pinLimitFolder;
    final underQuota = pinnedCount < pinLimit;
    if (underQuota) {
      final mutation = _applyOptimisticPin(chat, chatList, true);
      try {
        await _client.queryTo({
          '@type': 'toggleChatIsPinned',
          'chat_list': chatList,
          'chat_id': id,
          'is_pinned': true,
        }, clientId);
      } catch (error) {
        if (!_isCurrentLifecycle(slot, generation)) return;
        await ChatStateStore.shared.rollbackOrRefresh(mutation);
        if (isServerPinLimitError(error)) {
          await _pinLocally(listKey, id, slot: slot, generation: generation);
        } else {
          notice = _pinErrorNotice(error);
        }
      }
      return;
    }

    await _pinLocally(listKey, id, slot: slot, generation: generation);
  }

  OptimisticChatMutation _applyOptimisticPin(
    ChatSummary chat,
    Map<String, dynamic> chatList,
    bool pinned,
  ) {
    final folderId = chatList.integer('chat_folder_id');
    final order = switch (chatList.type) {
      'chatListArchive' => chat.archiveOrder,
      'chatListFolder' => _folderOrders[folderId]?[chat.id] ?? chat.order,
      _ => chat.order,
    };
    return ChatStateStore.shared.applyOptimisticPositions(chat.id, [
      {
        '@type': 'chatPosition',
        'list': chatList,
        'order': order,
        'is_pinned': pinned,
      },
    ], accountSlot: _lifecycleSlot);
  }

  Future<void> _pinLocally(
    String listKey,
    int chatId, {
    required int slot,
    required int generation,
  }) async {
    if (!_isCurrentLifecycle(slot, generation)) return;
    await _localPins.setPinned(listKey, chatId, true, slot: slot);
    if (!_isCurrentLifecycle(slot, generation)) return;
    notice = AppStringKeys.chatListLocalPinOnlyNotice;
    _resort();
  }

  void markUnread(ChatSummary chat) {
    unawaited(_markUnread(chat));
  }

  Future<void> _markUnread(ChatSummary chat) async {
    if (chat.isMarkedUnread) return;
    final mutation = ChatStateStore.shared.applyOptimistic(
      chat.id,
      const ChatStatePatch({'is_marked_as_unread': true}),
      accountSlot: _lifecycleSlot,
    );
    try {
      await _client.query({
        '@type': 'toggleChatIsMarkedAsUnread',
        'chat_id': chat.id,
        'is_marked_as_unread': true,
      });
    } catch (_) {
      await ChatStateStore.shared.rollbackOrRefresh(mutation);
    }
  }

  void markRead(ChatSummary chat) {
    unawaited(_markRead(chat));
  }

  Future<void> _markRead(ChatSummary chat) async {
    if (chat.unreadCount <= 0 &&
        !chat.isMarkedUnread &&
        chat.unreadMentionCount <= 0 &&
        chat.unreadReactionCount <= 0) {
      return;
    }
    final slot = _lifecycleSlot ?? _client.activeSlot;
    final generation = _lifecycleGeneration;
    final clientId = _client.clientId(slot);
    if (clientId == null || !_isCurrentLifecycle(slot, generation)) return;
    final previousUnread = chat.unreadCount;
    final previousMarked = chat.isMarkedUnread;
    final previousMentions = chat.unreadMentionCount;
    final previousReactions = chat.unreadReactionCount;
    final mutation = ChatStateStore.shared.applyOptimistic(
      chat.id,
      const ChatStatePatch({
        'unread_count': 0,
        'unread_mention_count': 0,
        'unread_reaction_count': 0,
        'is_marked_as_unread': false,
      }),
      accountSlot: _lifecycleSlot,
    );

    try {
      if (previousMarked) {
        await _client.queryTo({
          '@type': 'toggleChatIsMarkedAsUnread',
          'chat_id': chat.id,
          'is_marked_as_unread': false,
        }, clientId);
      }
      if (!_isCurrentLifecycle(slot, generation) ||
          _client.clientId(slot) != clientId)
        return;
      if (previousUnread > 0 || previousMentions > 0 || previousReactions > 0) {
        await _forceReadChat(
          chat,
          clientId: clientId,
          slot: slot,
          generation: generation,
        );
      }
    } catch (_) {
      await ChatStateStore.shared.rollbackOrRefresh(mutation);
    }
  }

  /// Mute for [muteForSeconds] (INT32_MAX-style forever when huge), or unmute
  /// when [muteForSeconds] is 0.
  Future<void> setMutedFor(ChatSummary chat, int muteForSeconds) async {
    if (chat.isMtprotoProxySponsored) return;
    final muted = muteForSeconds > 0;
    final currentSettings =
        ChatStateStore.shared
            .state(chat.id, accountSlot: _lifecycleSlot)
            ?.raw
            .obj('notification_settings') ??
        <String, dynamic>{};
    final optimisticSettings = TdRequestBuilders.notificationSettingsWithMute(
      currentSettings,
      muted: muted,
      muteForSeconds: muted ? muteForSeconds : null,
    );
    final mutation = ChatStateStore.shared.applyOptimistic(
      chat.id,
      ChatStatePatch({'notification_settings': optimisticSettings}),
      accountSlot: _lifecycleSlot,
    );
    try {
      final raw = await _client.query({'@type': 'getChat', 'chat_id': chat.id});
      final current = raw.obj('notification_settings') ?? <String, dynamic>{};
      final next = TdRequestBuilders.notificationSettingsWithMute(
        current,
        muted: muted,
        muteForSeconds: muted ? muteForSeconds : null,
      );
      await _client.query({
        '@type': 'setChatNotificationSettings',
        'chat_id': chat.id,
        'notification_settings': next,
      });
    } catch (_) {
      await ChatStateStore.shared.rollbackOrRefresh(mutation);
    }
  }

  Future<void> setArchived(ChatSummary chat, bool archived) async {
    if (chat.isMtprotoProxySponsored || chat.isSavedMessages) return;
    final previousArchive = chat.archiveOrder;
    final previousOrder = chat.order;
    // Provisional high order so the chat jumps to the top of the target list
    // immediately; TDLib updateChatPosition replaces it with the real order.
    final provisionalMain = _provisionalListOrder(
      (c) => c.order,
      fallback: previousOrder,
    );
    final provisionalArchive = _provisionalListOrder(
      (c) => c.archiveOrder,
      fallback: previousArchive,
    );
    final mutation = ChatStateStore.shared.applyOptimisticPositions(chat.id, [
      {
        '@type': 'chatPosition',
        'list': {'@type': 'chatListMain'},
        'order': archived ? 0 : provisionalMain,
        'is_pinned': false,
      },
      {
        '@type': 'chatPosition',
        'list': {'@type': 'chatListArchive'},
        'order': archived ? provisionalArchive : 0,
        'is_pinned': false,
      },
    ], accountSlot: _lifecycleSlot);
    try {
      await _client.query({
        '@type': 'addChatToList',
        'chat_id': chat.id,
        'chat_list': {'@type': archived ? 'chatListArchive' : 'chatListMain'},
      });
    } catch (_) {
      await ChatStateStore.shared.rollbackOrRefresh(mutation);
    }
  }

  /// Next order above every chat currently in [_map] for [read], so optimistic
  /// archive / unarchive paints at the top without waiting on TDLib.
  int _provisionalListOrder(
    int Function(ChatSummary) read, {
    int fallback = 0,
  }) {
    var maxOrder = fallback;
    for (final c in _map.values) {
      final o = read(c);
      if (o > maxOrder) maxOrder = o;
    }
    if (maxOrder <= 0) {
      return DateTime.now().microsecondsSinceEpoch;
    }
    return maxOrder + 1;
  }

  Future<void> clearHistory(ChatSummary chat, {bool revoke = false}) async {
    if (chat.isMtprotoProxySponsored) return;
    await _client.query({
      '@type': 'deleteChatHistory',
      'chat_id': chat.id,
      'remove_from_chat_list': false,
      'revoke': revoke,
    });
    _client.emitLocalUpdate({
      '@type': 'navoChatHistoryCleared',
      'chat_id': chat.id,
    });
    ChatStateStore.shared.applyOptimistic(
      chat.id,
      const ChatStatePatch({
        'last_message': null,
        'unread_count': 0,
        'is_marked_as_unread': false,
        'draft_message': null,
      }),
      accountSlot: _lifecycleSlot,
    );
    _mutate(chat.id, (s) {
      s.lastMessage = '';
      s.lastMessageId = 0;
      s.lastChatMessage = null;
      s.unreadCount = 0;
      s.isMarkedUnread = false;
      s.draftText = '';
    });
    _resort();
  }

  bool isChatInFolder(int chatId, int folderId) =>
      (_folderOrders[folderId]?[chatId] ?? 0) != 0;

  Future<void> setChatInFolder(
    ChatSummary chat,
    int folderId, {
    required bool include,
  }) async {
    if (chat.isMtprotoProxySponsored) return;
    final previousOrder = _folderOrders[folderId]?[chat.id];
    final wasPinned = _folderPinned[folderId]?.contains(chat.id) ?? false;
    if (include) {
      _folderOrders.putIfAbsent(folderId, () => {})[chat.id] = 1;
    } else {
      _folderOrders[folderId]?.remove(chat.id);
      _folderPinned[folderId]?.remove(chat.id);
    }
    _notifyListeners();
    try {
      if (include) {
        await _client.query({
          '@type': 'addChatToList',
          'chat_id': chat.id,
          'chat_list': {'@type': 'chatListFolder', 'chat_folder_id': folderId},
        });
      } else {
        final folder = await _client.query({
          '@type': 'getChatFolder',
          'chat_folder_id': folderId,
        });
        final included = {...?folder.int64Array('included_chat_ids')}
          ..remove(chat.id);
        final excluded = {...?folder.int64Array('excluded_chat_ids')}
          ..add(chat.id);
        await _client.query({
          '@type': 'editChatFolder',
          'chat_folder_id': folderId,
          'folder': chatFolderPayloadFromExisting(
            folder,
            includedChatIds: included,
            excludedChatIds: excluded,
          ),
        });
      }
    } catch (_) {
      if (include) {
        if (previousOrder == null) {
          _folderOrders[folderId]?.remove(chat.id);
        } else {
          _folderOrders.putIfAbsent(folderId, () => {})[chat.id] =
              previousOrder;
        }
      } else {
        if (previousOrder != null) {
          _folderOrders.putIfAbsent(folderId, () => {})[chat.id] =
              previousOrder;
        }
        if (wasPinned) {
          _folderPinned.putIfAbsent(folderId, () => {}).add(chat.id);
        }
      }
      notice = AppStringKeys.topicPostContentActionFailed;
      _notifyListeners();
    }
  }

  void markAllRead() {
    // Ignore the currently selected folder — mark every loaded chat that still
    // has unread (main list + archive), matching the messages-tab badge clear.
    final targets = _map.values
        .where(
          (chat) =>
              chat.unreadCount > 0 ||
              chat.isMarkedUnread ||
              chat.unreadMentionCount > 0 ||
              chat.unreadReactionCount > 0,
        )
        .where((chat) => chat.order > 0 || chat.archiveOrder > 0)
        .toList();
    for (final chat in targets) {
      markRead(chat);
    }
  }

  /// Marks exactly the chats represented by a folder tab. The folder may not
  /// be the currently selected one: long-pressing a tab must never clear a
  /// different list. Load its TDLib list to exhaustion first so chats below
  /// the initial viewport are not missed, then bound read requests to avoid a
  /// burst of hundreds of simultaneous RPCs.
  Future<void> markReadInFilter(ChatFilterOption filter) async {
    final slot = _lifecycleSlot ?? _client.activeSlot;
    final generation = _lifecycleGeneration;
    final list = filter.folderId == null
        ? <String, dynamic>{'@type': 'chatListMain'}
        : <String, dynamic>{
            '@type': 'chatListFolder',
            'chat_folder_id': filter.folderId,
          };
    await _loadChatListForRead(list);
    if (!_isCurrentLifecycle(slot, generation)) return;

    final folderId = filter.folderId;
    final orders = folderId == null ? null : _folderOrders[folderId];
    final targets = _map.values
        .where(
          (chat) =>
              folderId == null ? chat.order > 0 : (orders?[chat.id] ?? 0) > 0,
        )
        .where(
          (chat) =>
              chat.unreadCount > 0 ||
              chat.isMarkedUnread ||
              chat.unreadMentionCount > 0 ||
              chat.unreadReactionCount > 0,
        )
        .toList(growable: false);
    await _markReadBatch(targets);
  }

  Future<void> _loadChatListForRead(Map<String, dynamic> list) async {
    const maxPasses = 32;
    final key = _chatListKey(list);
    var passes = 0;
    while (_listening &&
        !_exhaustedChatLists.contains(key) &&
        passes < maxPasses) {
      if (_loadSession(key).requestInFlight) {
        await Future<void>.delayed(const Duration(milliseconds: 24));
        continue;
      }
      final result = await _loadChatList(list, _pageSize);
      passes++;
      if (result == _ChatListLoadResult.exhausted ||
          result == _ChatListLoadResult.retryableError ||
          result == _ChatListLoadResult.stale) {
        break;
      }
    }
    if (_listening) {
      await _hydrateChatList(list, limit: _markReadLimit, awaitBatch: true);
      _resort();
    }
  }

  Future<void> _markReadBatch(List<ChatSummary> targets) async {
    final slot = _lifecycleSlot ?? _client.activeSlot;
    final generation = _lifecycleGeneration;
    const concurrency = 6;
    for (var start = 0; start < targets.length; start += concurrency) {
      if (!_isCurrentLifecycle(slot, generation)) return;
      final end = (start + concurrency).clamp(0, targets.length);
      await Future.wait([
        for (var index = start; index < end; index++) _markRead(targets[index]),
      ]);
    }
  }

  Future<void> _forceReadChat(
    ChatSummary chat, {
    required int clientId,
    required int slot,
    required int generation,
  }) async {
    bool current() =>
        _isCurrentLifecycle(slot, generation) &&
        _client.clientId(slot) == clientId;
    Future<Map<String, dynamic>> send(Map<String, dynamic> request) {
      if (!current()) throw StateError('Read command owner changed');
      return _client.queryTo(request, clientId);
    }

    var messageId = chat.lastMessageId;
    if (messageId <= 0) {
      final raw = await send({'@type': 'getChat', 'chat_id': chat.id});
      if (!current()) return;
      final fresh = TDParse.chat(raw);
      if (fresh != null) {
        messageId = fresh.lastMessageId;
        _map[chat.id] = fresh;
      }
    }
    if (messageId > 0) {
      await send({
        '@type': 'viewMessages',
        'chat_id': chat.id,
        'message_ids': [messageId],
        'force_read': true,
      });
    }
    await send({'@type': 'readAllChatMentions', 'chat_id': chat.id});
    await send({'@type': 'readAllChatReactions', 'chat_id': chat.id});
  }

  Future<void> deleteChat(ChatSummary chat) async {
    // TDLib rejects deleting MTProxy-sponsored chats ("Can't delete the chat").
    if (chat.isMtprotoProxySponsored) return;
    if (chat.kind == ChatKind.secret) {
      await _deleteSecretChat(chat.id);
      return;
    }
    await _client.query({
      '@type': 'deleteChatHistory',
      'chat_id': chat.id,
      'remove_from_chat_list': true,
      'revoke': false,
    });
  }

  /// Secret chats need history removal plus [closeSecretChat] with
  /// `secret_chat_id` (not chat_id), or they linger / refuse deletion.
  Future<void> _deleteSecretChat(int chatId) async {
    int? secretChatId;
    try {
      final chat = await _client.query({'@type': 'getChat', 'chat_id': chatId});
      final type = chat.obj('type');
      if (type?.type == 'chatTypeSecret') {
        secretChatId =
            type?.integer('secret_chat_id') ?? type?.int64('secret_chat_id');
      }
    } catch (_) {}

    try {
      await _client.query({'@type': 'deleteChat', 'chat_id': chatId});
    } catch (_) {
      try {
        await _client.query({
          '@type': 'deleteChatHistory',
          'chat_id': chatId,
          'remove_from_chat_list': true,
          'revoke': true,
        });
      } catch (_) {
        await _client.query({
          '@type': 'deleteChatHistory',
          'chat_id': chatId,
          'remove_from_chat_list': true,
          'revoke': false,
        });
      }
    }

    if (secretChatId != null) {
      try {
        await _client.query({
          '@type': 'closeSecretChat',
          'secret_chat_id': secretChatId,
        });
      } catch (_) {}
    }
    _removeChat(chatId);
  }

  Future<void> leaveAndDeleteChat(ChatSummary chat) async {
    if (chat.isMtprotoProxySponsored) return;
    await _client.query({'@type': 'leaveChat', 'chat_id': chat.id});
    await deleteChat(chat);
  }

  /// Join an MTProxy-sponsored channel from the chat list CTA.
  Future<void> joinSponsoredChat(ChatSummary chat) async {
    if (!chat.isMtprotoProxySponsored) return;
    try {
      await _client.query({'@type': 'joinChat', 'chat_id': chat.id});
    } catch (_) {}
  }

  void clearNotice() {
    notice = null;
    _notifyListeners();
  }

  // MARK: - Update stream

  void _subscribe() {
    _sub = _client.subscribe().listen((update) {
      if (!TelegramEntityStore.isEntityUpdate(update.type)) _apply(update);
    });
    _subscribeEntities();
    _chatStateSub = ChatStateStore.shared.changes.listen(_applySharedChatState);
  }

  void _subscribeEntities() {
    _entitySub ??= TelegramEntityStore.shared.changes.listen((change) {
      if (!_listening ||
          change.accountSlot != _lifecycleSlot ||
          _lifecycleSlot != _client.activeSlot)
        return;
      final store = TelegramEntityStore.shared;
      if (change.type == TelegramEntityType.user) {
        if (change.fields.every(
          const {'id', 'status', 'navo_partial'}.contains,
        ))
          return;
        final user = store.cached(change.type, change.id);
        if (user != null) _applyPeerUser(user);
        return;
      }
      if (change.type != TelegramEntityType.supergroup) return;
      final group = store.cached(change.type, change.id);
      if (group == null) return;
      final badges = TDParse.verificationBadges(group);
      for (final summary in _map.values) {
        final chat = store.cached(TelegramEntityType.chat, summary.id);
        if (chat?.obj('type')?.int64('supergroup_id') != change.id) continue;
        summary.isVerified = badges.verified;
        summary.isScam = badges.scam;
        summary.isFake = badges.fake;
        summary.brandEmojiId = badges.brandEmojiId;
        summary.isForum = group.boolean('is_forum') ?? summary.isForum;
        _joinedChatCache.remove(summary.id);
        _publishRowChange(summary.id);
      }
    });
  }

  void _applySharedChatState(ChatStateChange change) {
    if (!_listening || change.key.accountSlot != _lifecycleSlot) return;
    final summary = _map[change.key.chatId];
    final raw = ChatStateStore.shared
        .state(change.key.chatId, accountSlot: change.key.accountSlot)
        ?.raw;
    if (summary == null || raw == null) return;
    final parsed = TDParse.chat(raw);
    if (parsed == null) return;
    final fields = change.fields;
    // A shared state update is deliberately field-scoped. TDLib frequently
    // sends an aggregate update while a separate getChat/updateChatLastMessage
    // is still resolving. Re-projecting every field used TDParse's safe
    // defaults for absent data and erased already-rendered message previews.
    TDParse.applyChatSummaryFields(summary, parsed, fields);
    if (fields.contains('last_message')) {
      final last = raw.obj('last_message');
      final content = last?.obj('content');
      if (summary.kind == ChatKind.channel &&
          TDParse.isServiceContent(content?.type)) {
        summary.lastMessage = TDParse.serviceText(
          content,
          isChannel: true,
          sender: last?.obj('sender_id'),
        );
      }
      summary.lastMessage = _previewText(summary.lastMessage);
    }
    if (fields.contains('type')) {
      _markSavedMessages(summary);
    }
    if (fields.contains('last_message')) {
      final lastMessage = raw.obj('last_message');
      if (lastMessage == null) {
        _lastMessagePayloads.remove(summary.id);
      } else {
        _lastMessagePayloads[summary.id] = lastMessage;
        _resolveSenderIfNeeded(summary.id, lastMessage);
      }
    }
    if (fields.contains('positions')) {
      for (final orders in _folderOrders.values) {
        orders.remove(summary.id);
      }
      for (final pinned in _folderPinned.values) {
        pinned.remove(summary.id);
      }
    }
    if (fields.contains('positions')) {
      _applyPositions(summary.id, raw.objects('positions'));
    }
    _markRowChanged(summary.id);
    if (fields.any(
      const {'last_message', 'positions', 'draft_message'}.contains,
    )) {
      _scheduleResort();
    } else {
      _publishRowChange(summary.id);
    }
  }

  void _apply(Map<String, dynamic> update) {
    switch (update.type) {
      case 'updateUnreadChatCount':
      case 'updateUnreadMessageCount':
        // TdClient has already cached this authoritative aggregate.
        _syncFolderUnread();
        return;

      case 'updateNewChat':
        final chat = update.obj('chat');
        if (chat == null) return;
        // TDLib emits this in bursts while restoring its local database.
        // Fold all arrivals from one frame into a single projection update.
        unawaited(_ingestRawChat(chat, schedule: true));

      case 'updateChatFolders':
        _applyChatFolders(update);

      case 'updateChatPosition':
        final id = update.int64('chat_id');
        if (id == null) return;
        // The shared store can receive the new position before this list has
        // projected the chat. A cached chat is not necessarily a visible row.
        // This happens especially for an unjoined MTProxy sponsor on connect.
        if (!_map.containsKey(id)) {
          final position = update.obj('position');
          if (position != null) _applyPosition(id, position);
          _ensureChatLoaded(id);
        }

      case 'updateChatAddedToList':
        final id = update.int64('chat_id');
        final list = update.obj('chat_list');
        if (id == null || list == null) return;
        _joinedChatCache.remove(id);
        _ensureChatLoaded(id);
        if (list.type == 'chatListFolder') {
          final folderId = list.integer('chat_folder_id');
          if (folderId != null) {
            _folderOrders.putIfAbsent(folderId, () => {})[id] = 1;
          }
        }
        _scheduleResort();

      case 'updateChatRemovedFromList':
        final id = update.int64('chat_id');
        final list = update.obj('chat_list');
        if (id == null || list == null) return;
        switch (list.type) {
          case 'chatListMain':
            _mutate(id, (s) => s.order = 0);
          case 'chatListArchive':
            _mutate(id, (s) => s.archiveOrder = 0);
          case 'chatListFolder':
            final folderId = list.integer('chat_folder_id');
            if (folderId != null) {
              _folderOrders[folderId]?.remove(id);
              _folderPinned[folderId]?.remove(id);
            }
        }
        _scheduleResort();

      case 'updateChatViewAsTopics':
        final id = update.int64('chat_id');
        if (id == null) return;
        _mutate(
          id,
          (s) => s.isForum = update.boolean('view_as_topics') ?? true,
        );
        _scheduleResort();

      case 'updateUser':
        final user = update.obj('user');
        final id = user?.int64('id');
        if (user == null || id == null) return;
        _applyPeerUser(user);
    }
  }

  // MARK: - Mutation helpers

  void _mutate(int id, void Function(ChatSummary) body) {
    final s = _map[id];
    if (s == null) return;
    body(s);
    _markRowChanged(id);
  }

  void _markRowChanged(int chatId) {
    final summary = _map[chatId];
    if (summary == null) return;
    if (_lastChatFingerprints[chatId] == _chatFingerprint(summary)) {
      _rowDirtyIds.remove(chatId);
    } else {
      _rowDirtyIds.add(chatId);
    }
  }

  /// Makes a row-level visual mutation visible even while background list
  /// hydration is suppressing structural list churn.
  void _publishRowChange(int chatId) {
    if (!_listening) return;
    final summary = _map[chatId];
    if (summary == null) return;
    _markRowChanged(chatId);
    if (!_rowDirtyIds.contains(chatId) || !_visibleChatIds.contains(chatId)) {
      return;
    }
    final fingerprint = _chatFingerprint(summary);
    _lastChatFingerprints[chatId] = fingerprint;
    _rowDirtyIds.remove(chatId);
    if (summary.archiveOrder > 0) _archiveRevision++;
    _lastChangedChatIds = {chatId};
    _lastNotifyStructural = false;
    _chatVersions[chatId] = (_chatVersions[chatId] ?? 0) + 1;
    _notifyListeners();
  }

  void _applyPositions(int id, List<Map<String, dynamic>>? positions) {
    if (positions == null) return;
    for (final position in positions) {
      _applyPosition(id, position);
    }
  }

  void _applyPosition(int id, Map<String, dynamic> position) {
    final list = position.obj('list');
    if (!_map.containsKey(id)) {
      final key = switch (list?.type) {
        'chatListMain' => 'main',
        'chatListArchive' => 'archive',
        'chatListFolder' => 'folder:${list?.integer('chat_folder_id') ?? 0}',
        _ => null,
      };
      if (key != null) {
        _pendingPositions.putIfAbsent(id, () => {})[key] = position;
      }
      return;
    }
    switch (list?.type) {
      case 'chatListMain':
        final fromProxy =
            position.obj('source')?.type == 'chatSourceMtprotoProxy';
        final order = position.int64('order') ?? 0;
        final pinned = fromProxy
            ? true
            : (position.boolean('is_pinned') ?? false);
        final wasProxy = _map[id]?.isMtprotoProxySponsored ?? false;
        if (order > 0) _joinedChatCache.remove(id);
        _mutate(id, (s) {
          s.order = order;
          s.isPinned = pinned;
          s.isMtprotoProxySponsored = fromProxy;
        });
        if (fromProxy) {
          // Still the proxy promo row — keep as list-visible even if unjoined.
          break;
        }
        if (wasProxy && order > 0) {
          // Promo cleared because the user joined (or the chat became a normal
          // dialog). Invalidate membership cache and re-ingest.
          _joinedChatCache.remove(id);
          _ensureChatLoaded(id, force: true);
          break;
        }
        // Promo expired / dismissed while still unjoined — drop the row.
        if (order <= 0) {
          final existing = _map[id];
          if (existing != null &&
              (existing.kind == ChatKind.group ||
                  existing.kind == ChatKind.channel) &&
              _joinedChatCache[id] == false) {
            _removeChat(id);
          }
        }
      case 'chatListArchive':
        final archiveOrder = position.int64('order') ?? 0;
        if (archiveOrder > 0) _joinedChatCache.remove(id);
        _mutate(id, (s) => s.archiveOrder = archiveOrder);
      case 'chatListFolder':
        final folderId = list?.integer('chat_folder_id');
        if (folderId == null) return;
        _ensureFolderOption(folderId);
        final order = position.int64('order') ?? 0;
        final pinned = position.boolean('is_pinned') ?? false;
        final orders = _folderOrders.putIfAbsent(folderId, () => {});
        final pinnedSet = _folderPinned.putIfAbsent(folderId, () => {});
        if (order > 0) {
          _joinedChatCache.remove(id);
          orders[id] = order;
          if (pinned) {
            pinnedSet.add(id);
          } else {
            pinnedSet.remove(id);
          }
        } else {
          orders.remove(id);
          pinnedSet.remove(id);
        }
        _markRowChanged(id);
    }
  }

  final Map<(int, int, int, bool), Future<void>> _pendingChatHydrations = {};
  final Set<int> _summaryRefreshAttempts = {};

  /// `getChats` yields ids, not display-ready chat entities. A cached
  /// updateNewChat may still have an empty last_message, so request getChat
  /// once before accepting that row as hydrated.
  bool _needsCompleteSummary(int id) {
    final summary = _map[id];
    if (summary == null) return true;
    final raw =
        ChatStateStore.shared.state(id, accountSlot: _lifecycleSlot)?.raw ??
        TelegramEntityStore.shared.cached(TelegramEntityType.chat, id);
    return raw?.obj('last_message') == null &&
        !_summaryRefreshAttempts.contains(id);
  }

  Future<void> _hydrateChatOnce(int id, {bool force = false}) {
    final slot = _client.activeSlot;
    final generation = _lifecycleGeneration;
    final key = (slot, generation, id, force);
    final pending = _pendingChatHydrations[key];
    if (pending != null) {
      ChatListPerf.recordInputEvent('hydrate_shared');
      return pending;
    }
    ChatListPerf.recordInputEvent('hydrate_started');
    return _pendingChatHydrations.putIfAbsent(key, () {
      late final Future<void> task;
      task = TelegramEntityStore.shared
          .getChat(id, force: force)
          .then((raw) async {
            if (!_isCurrentLifecycle(slot, generation)) return;
            await _ingestRawChat(
              raw,
              notify: false,
              expectedSlot: slot,
              expectedGeneration: generation,
            );
          })
          .whenComplete(() {
            if (identical(_pendingChatHydrations[key], task)) {
              _pendingChatHydrations.remove(key);
            }
          });
      return task;
    });
  }

  void _ensureChatLoaded(int id, {bool force = false}) {
    final needsCompleteSummary = !force && _needsCompleteSummary(id);
    if (!force && !needsCompleteSummary && _map.containsKey(id)) return;
    if (needsCompleteSummary) _summaryRefreshAttempts.add(id);
    final slot = _client.activeSlot;
    final generation = _lifecycleGeneration;
    _hydrateChatOnce(id, force: force || needsCompleteSummary)
        .then((_) {
          if (_isCurrentLifecycle(slot, generation)) _scheduleResort();
        })
        .catchError((_) {});
  }

  /// First-screen hydrate: wait for a batch of getChat then one resort.
  Future<void> _ensureChatsLoadedBatch(
    List<int> ids, {
    bool force = false,
    Set<int> forceIds = const {},
    bool background = false,
    Future<void> Function()? afterBackgroundBatch,
  }) async {
    final slot = _client.activeSlot;
    final generation = _lifecycleGeneration;
    if (!_isCurrentLifecycle(slot, generation)) return;
    final missing = <int>[];
    for (final id in ids) {
      if (!force && !forceIds.contains(id) && _map.containsKey(id)) continue;
      missing.add(id);
    }
    if (missing.isEmpty) {
      _scheduleResort();
      return;
    }
    for (
      var start = 0;
      start < missing.length;
      start += background
          ? _backgroundHydrateConcurrency
          : _chatHydrateConcurrency
    ) {
      final concurrency = background
          ? _backgroundHydrateConcurrency
          : _chatHydrateConcurrency;
      final end = (start + concurrency).clamp(0, missing.length);
      await Future.wait([
        for (var index = start; index < end; index++)
          _hydrateChatOnce(
            missing[index],
            force: force || forceIds.contains(missing[index]),
          ).catchError((_) {}),
      ]);
      if (!_isCurrentLifecycle(slot, generation)) return;
      if (background) {
        await (afterBackgroundBatch?.call() ?? Future<void>.value());
      }
    }
    if (_isCurrentLifecycle(slot, generation)) _resort();
  }

  bool _isCurrentLifecycle(int slot, int generation) =>
      _listening &&
      _lifecycleSlot == slot &&
      _client.activeSlot == slot &&
      _lifecycleGeneration == generation;

  bool _needsPositionRefresh(int id, Map<String, dynamic> list) {
    final summary = _map[id];
    if (summary != null) {
      final hasPosition = switch (list.type ?? list['@type']) {
        'chatListMain' => summary.order > 0,
        'chatListArchive' => summary.archiveOrder > 0,
        'chatListFolder' =>
          (_folderOrders[list.integer('chat_folder_id')]?[id] ?? 0) > 0,
        _ => true,
      };
      return !hasPosition;
    }

    // A cache miss will naturally issue getChat. A cache hit can be stale
    // because the entity store caches updateNewChat objects but list positions
    // continue changing through incremental updates.
    final cached = TelegramEntityStore.shared.cached(
      TelegramEntityType.chat,
      id,
    );
    return cached != null && !chatHasPositivePositionInList(cached, list);
  }

  Future<void> _ingestRawChat(
    Map<String, dynamic> raw, {
    bool schedule = false,
    bool notify = true,
    int? expectedSlot,
    int? expectedGeneration,
  }) async {
    final slot = expectedSlot ?? _client.activeSlot;
    final generation = expectedGeneration ?? _lifecycleGeneration;
    if (!_isCurrentLifecycle(slot, generation)) return;
    final rawId = raw.int64('id');
    final before = rawId == null
        ? null
        : TelegramEntityStore.shared.cached(TelegramEntityType.chat, rawId);
    var summary = TDParse.chat(raw);
    if (summary == null) return;
    // Prefer TDLib list positions: a chat with order > 0 on main/archive/folder
    // belongs in the client list even if a transient membership lookup says Left.
    final locallyPinned = _localPins.isPinnedAnywhere(summary.id, slot: slot);
    final pendingPositions = _pendingPositions[summary.id]?.values;
    final pendingProxySponsor =
        pendingPositions?.any(
          (position) =>
              (position.int64('order') ?? 0) > 0 &&
              position.obj('list')?.type == 'chatListMain' &&
              position.obj('source')?.type == 'chatSourceMtprotoProxy',
        ) ??
        false;
    if (pendingProxySponsor) summary.isMtprotoProxySponsored = true;
    final listed =
        _hasPositiveListPosition(raw.objects('positions')) ||
        (pendingPositions?.any((p) => (p.int64('order') ?? 0) > 0) ?? false);
    final joined = (listed || locallyPinned)
        ? true
        : await _isJoinedSummary(summary, raw);
    if (!_isCurrentLifecycle(slot, generation)) return;
    if (rawId != null) {
      raw = mergeChatSnapshot(
        raw,
        before,
        TelegramEntityStore.shared.cached(TelegramEntityType.chat, rawId),
      );
      summary = TDParse.chat(raw)!;
      if (pendingProxySponsor) summary.isMtprotoProxySponsored = true;
      ChatStateStore.shared.seedChat(raw, accountSlot: slot);
    }
    // Keep MTProxy-associated channels even when not subscribed — TDLib pins
    // them via chatSourceMtprotoProxy while the proxy is active.
    if (!joined && !summary.isMtprotoProxySponsored && !locallyPinned) {
      _removeChat(summary.id);
      return;
    }
    if (!joined && summary.isMtprotoProxySponsored) {
      _joinedChatCache[summary.id] = false;
    } else if (joined) {
      _joinedChatCache[summary.id] = true;
    }
    summary.lastMessage = _previewText(summary.lastMessage);
    _markSavedMessages(summary);
    _map[summary.id] = summary;
    final effectiveLastMessage = raw.obj('last_message');
    _applyPositions(summary.id, raw.objects('positions'));
    final pending = _pendingPositions.remove(summary.id);
    if (pending != null) {
      for (final position in pending.values) {
        _applyPosition(summary.id, position);
      }
    }
    _resolveForumIfNeeded(summary, raw);
    if (!summary.isSavedMessages) {
      _resolvePeerIfNeeded(summary);
    }
    _resolveSenderIfNeeded(summary.id, effectiveLastMessage);
    if (effectiveLastMessage != null) {
      _summaryRefreshAttempts.remove(summary.id);
      _lastMessagePayloads[summary.id] = effectiveLastMessage;
    } else {
      _lastMessagePayloads.remove(summary.id);
    }
    _markRowChanged(summary.id);
    if (!notify) return;
    if (schedule) {
      _scheduleResort();
    } else {
      _resort();
    }
  }

  bool _hasPositiveListPosition(List<Map<String, dynamic>>? positions) {
    if (positions == null) return false;
    for (final position in positions) {
      final order = position.int64('order') ?? 0;
      if (order <= 0) continue;
      switch (position.obj('list')?.type) {
        case 'chatListMain':
        case 'chatListArchive':
        case 'chatListFolder':
          return true;
      }
    }
    return false;
  }

  void _resolveForumIfNeeded(ChatSummary summary, Map<String, dynamic> raw) {
    final type = raw.obj('type');
    if (type?.type != 'chatTypeSupergroup') return;
    final supergroupId = type?.int64('supergroup_id');
    if (supergroupId == null || !_resolvingForums.add(summary.id)) return;
    final slot = _lifecycleSlot ?? _client.activeSlot;
    final generation = _lifecycleGeneration;
    TelegramEntityStore.shared
        .getSupergroup(supergroupId)
        .then((supergroup) {
          if (!_isCurrentLifecycle(slot, generation)) return;
          final badges = TDParse.verificationBadges(supergroup);
          final isForum = (supergroup.boolean('is_forum') ?? false);
          _mutate(summary.id, (s) {
            if (isForum) s.isForum = true;
            s.isVerified = badges.verified;
            s.isScam = badges.scam;
            s.isFake = badges.fake;
            s.brandEmojiId = badges.brandEmojiId;
          });
          _scheduleResort();
        })
        .catchError((_) {})
        .whenComplete(() => _resolvingForums.remove(summary.id));
  }

  Future<bool> _isJoinedSummary(
    ChatSummary summary,
    Map<String, dynamic> raw,
  ) async {
    if (summary.kind != ChatKind.group && summary.kind != ChatKind.channel) {
      return true;
    }
    // Always re-check membership for proxy-sponsored rows so joining converts
    // them into a normal chat once TDLib clears chatSourceMtprotoProxy.
    if (!summary.isMtprotoProxySponsored) {
      final cached = _joinedChatCache[summary.id];
      if (cached != null) return cached;
    }
    final joined = await isJoinedGroupOrChannelChat(summary.id, chat: raw);
    _joinedChatCache[summary.id] = joined;
    return joined;
  }

  bool _isVisibleInChatList(ChatSummary chat) {
    if (chat.isMtprotoProxySponsored) return true;
    if (_localPins.isPinnedAnywhere(chat.id, slot: _pinProjectionSlot)) {
      return true;
    }
    return _joinedChatCache[chat.id] ?? true;
  }

  void _removeChat(int id) {
    _summaryRefreshAttempts.remove(id);
    _lastMessagePayloads.remove(id);
    _rowDirtyIds.remove(id);
    if (_map.remove(id) == null) return;
    _lastChatFingerprints.remove(id);
    _chatVersions.remove(id);
    for (final orders in _folderOrders.values) {
      orders.remove(id);
    }
    for (final pinned in _folderPinned.values) {
      pinned.remove(id);
    }
    _joinedChatCache[id] = false;
    _scheduleResort();
  }

  String _previewText(String text) {
    return KeywordBlocker.shared.matches(text)
        ? AppStringKeys.chatListBlockedPlaceholder
        : text;
  }

  // MARK: - Sorting

  void _resort({bool forceNotify = false}) {
    ThermalWorkMetrics.shared.add(ThermalWorkCounter.chatListResorts);
    _cancelResortFrame();
    if (!_listening) return;
    final wasInitialLoading = _initialLoading;
    final pinSlot = _pinProjectionSlot;
    final all = _map.values.where(_isVisibleInChatList).toList();
    _archived = projectChatOrder(
      previous: _archived,
      identity: (chat) => chat.id,
      candidates: all
          .where(
            (c) =>
                c.archiveOrder > 0 ||
                _localPins.isPinned(
                  LocalPinStore.archiveKey,
                  c.id,
                  slot: pinSlot,
                ),
          )
          .toList(),
      compare: (a, b) => _compareListOrder(
        a,
        b,
        aPinned:
            a.isPinned ||
            _localPins.isPinned(LocalPinStore.archiveKey, a.id, slot: pinSlot),
        bPinned:
            b.isPinned ||
            _localPins.isPinned(LocalPinStore.archiveKey, b.id, slot: pinSlot),
        aOrder: a.archiveOrder,
        bOrder: b.archiveOrder,
      ),
    );
    if (_selectedFilter.folderId == null) {
      _chats = projectChatOrder(
        previous: _chats,
        identity: (chat) => chat.id,
        candidates: all
            .where(
              (c) =>
                  c.order > 0 ||
                  _localPins.isPinned(
                    LocalPinStore.mainKey,
                    c.id,
                    slot: pinSlot,
                  ),
            )
            .toList(),
        compare: (a, b) => _compareListOrder(
          a,
          b,
          aPinned: _mainEffectivePinned(a, slot: pinSlot),
          bPinned: _mainEffectivePinned(b, slot: pinSlot),
          aOrder: a.order,
          bOrder: b.order,
        ),
      );
    } else {
      final folderId = _selectedFilter.folderId!;
      final folderOrders = _folderOrders[folderId] ?? const {};
      _chats = projectChatOrder(
        previous: _chats,
        identity: (chat) => chat.id,
        candidates: all
            .where(
              (c) =>
                  (folderOrders[c.id] ?? 0) > 0 ||
                  _localPins.isPinned(
                    LocalPinStore.folderKey(folderId),
                    c.id,
                    slot: pinSlot,
                  ),
            )
            .toList(),
        compare: (a, b) => _compareListOrder(
          a,
          b,
          aPinned: _folderEffectivePinned(folderId, a, slot: pinSlot),
          bPinned: _folderEffectivePinned(folderId, b, slot: pinSlot),
          aOrder: folderOrders[a.id] ?? 0,
          bOrder: folderOrders[b.id] ?? 0,
        ),
      );
    }
    _traceFirstRowsIfNeeded();
    _finishInitialLoadingIfNeeded();
    if (!_listening) return;
    // Keep structure and row state separate. The previous implementation
    // rebuilt one giant String fingerprint for every loaded chat on every
    // ingest. On a large warm TDLib database that became O(n²) work during
    // cold start and was captured by iOS HangTracer as a 1.35s main-runloop
    // stall. Mutations now mark their own row; structure compares ids only.
    final initialFlipped = wasInitialLoading != _initialLoading;
    final idsNow = [for (final c in _chats) c.id];
    final archiveIdsNow = [for (final c in _archived) c.id];
    final structural =
        _selectedFilter.folderId != _lastNotifiedFolderId ||
        !_sameIdOrder(idsNow, _lastNotifiedChatIds) ||
        !_sameIdOrder(archiveIdsNow, _lastNotifiedArchiveIds);
    final visibleIds = idsNow.toSet();
    visibleIds.addAll(archiveIdsNow);
    _visibleChatIds = visibleIds;
    final changed = <int>{..._rowDirtyIds.where(visibleIds.contains)};

    // A folder switch or explicit pin refresh can alter effective row state
    // without mutating ChatSummary. Scan once for that user-driven structural
    // event, never once per TDLib chat arrival.
    if (structural || forceNotify) {
      for (final chat in _chats) {
        if (_lastChatFingerprints[chat.id] != _chatFingerprint(chat)) {
          changed.add(chat.id);
        }
      }
    }
    final notify =
        forceNotify || initialFlipped || structural || changed.isNotEmpty;
    if (notify) {
      for (final id in changed) {
        final chat = _map[id];
        if (chat != null) _lastChatFingerprints[id] = _chatFingerprint(chat);
        _rowDirtyIds.remove(id);
        _chatVersions[id] = (_chatVersions[id] ?? 0) + 1;
      }
      if (structural ||
          changed.any((id) => (_map[id]?.archiveOrder ?? 0) > 0)) {
        _archiveRevision++;
      }
      _lastChangedChatIds = changed;
      _lastNotifyStructural = structural;
      _lastNotifiedChatIds = idsNow;
      _lastNotifiedArchiveIds = archiveIdsNow;
      _lastNotifiedFolderId = _selectedFilter.folderId;
      if (structural || initialFlipped) {
        _structuralGeneration.value++;
      }
      _notifyListeners();
    }
    _maybeContinueLoadingActiveList();
  }

  /// Per-chat fingerprint: every field the row renders. Same fingerprint →
  /// identical row content; used to skip row rebuilds on unrelated notifies.
  Object _chatFingerprint(ChatSummary c) {
    ChatListPerf.recordRowFingerprint();
    return (
      // Rank changes belong to the id-order projection, not row content.
      unread: c.unreadCount,
      mentions: c.unreadMentionCount,
      reactions: c.unreadReactionCount,
      messageId: c.lastMessageId,
      date: c.date,
      sender: c.lastSender,
      draft: c.draftText,
      message: c.lastMessage,
      title: c.title,
      effectivePinned: _isRowPinned(c),
      serverPinned: c.isPinned,
      muted: c.isMuted,
      markedUnread: c.isMarkedUnread,
      premium: c.peerIsPremium,
      accent: c.peerAccentColorId,
      emojiStatus: c.peerEmojiStatusId,
      emojiGift: c.peerEmojiStatusGiftName,
      collectible: c.peerEmojiStatusIsCollectible,
      verified: c.isVerified,
      scam: c.isScam,
      fake: c.isFake,
      brandEmoji: c.brandEmojiId,
      bot: c.peerIsBot,
      deleted: c.peerIsDeleted,
      webApp: c.peerHasMainWebApp,
      kind: c.kind,
      saved: c.isSavedMessages,
      sponsored: c.isMtprotoProxySponsored,
      photoId: c.photo?.id,
      readOutbox: c.lastReadOutboxMessageId,
      sending: c.lastChatMessage?.isSending ?? false,
      failed: c.lastChatMessage?.isFailed ?? false,
    );
  }

  bool _sameIdOrder(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  bool _isRowPinned(ChatSummary c) {
    if (_selectedFilter.folderId == null) return _mainEffectivePinned(c);
    return _folderEffectivePinned(_selectedFilter.folderId!, c);
  }

  /// When the visible list is still short, extend the UI demand once more so a
  /// short viewport does not wait for a scroll notification.
  void _maybeContinueLoadingActiveList() {
    final key = _chatListKey(_activeChatList);
    final session = _loadSession(key);
    // A failed read must not feed completion -> sort -> load back into itself.
    // Explicit viewport demand / refresh can retry; realtime updates still flow.
    if (!_listening ||
        session.requestInFlight ||
        session.foregroundHydrations > 0 ||
        session.projectionReadFailed ||
        session.phase == _ChatListLoadPhase.retrying ||
        session.projectionExhausted ||
        session.projectionLimit >= _maxHydrateLimit) {
      return;
    }
    if (_chats.length >= _shortListContinueThreshold) return;
    unawaited(_loadAndHydrateChatList(_activeChatList, _pageSize));
  }

  void _cancelResortFrame() {
    final frame = _resortFrame;
    if (frame != null)
      SchedulerBinding.instance.cancelFrameCallbackWithId(frame);
    _resortFrame = null;
  }

  void _scheduleResort({bool forceNotify = false}) {
    if (!_listening) return;
    if (forceNotify) {
      _cancelResortFrame();
      _resort(forceNotify: true);
      return;
    }
    _resortFrame ??= SchedulerBinding.instance.scheduleFrameCallback((_) {
      _resortFrame = null;
      _resort();
    });
  }

  void _finishInitialLoadingIfNeeded({bool force = false}) {
    if (!_initialLoading) return;
    if (!(force || _map.isNotEmpty)) return;
    _initialLoading = false;
    if (!_initialStateTraced) {
      _initialStateTraced = true;
      final session = _loadSession(_chatListKey(_activeChatList));
      StartupTrace.shared.record('chat_list_initial_state', {
        'projected_rows': _chats.length,
        'projection_limit': session.projectionLimit,
      });
    }
    if (kDebugMode) {
      debugPrint('[startup] first-chat: chat list revealed');
    }
    _deferArchivePreviewAfterInitial();
  }

  void _traceFirstRowsIfNeeded() {
    if (_firstRowsTraced || _chats.isEmpty) return;
    _firstRowsTraced = true;
    final session = _loadSession(_chatListKey(_activeChatList));
    StartupTrace.shared.record('chat_list_first_rows', {
      'projected_rows': _chats.length,
      'known_chats': _map.length,
      'projection_limit': session.projectionLimit,
    });
  }

  /// pinned → TDLib chat-list order desc (mute does not reorder).
  static int _compareListOrder(
    ChatSummary a,
    ChatSummary b, {
    required bool aPinned,
    required bool bPinned,
    required int aOrder,
    required int bOrder,
  }) {
    // MTProxy-sponsored chats use TDLib's elevated sponsored order and should
    // stay above ordinary pinned chats while unsubscribed.
    if (a.isMtprotoProxySponsored != b.isMtprotoProxySponsored) {
      return a.isMtprotoProxySponsored ? -1 : 1;
    }
    if (aPinned != bPinned) return aPinned ? -1 : 1;
    if (aOrder != bOrder) return bOrder.compareTo(aOrder);
    return b.id.compareTo(a.id);
  }

  // MARK: - Chat-list Premium display metadata (private chats)

  void _resolvePeerIfNeeded(ChatSummary summary) {
    final userId = summary.peerUserId;
    if (userId == null || _resolvingPeers.contains(userId)) return;
    _resolvingPeers.add(userId);
    final slot = _lifecycleSlot ?? _client.activeSlot;
    final generation = _lifecycleGeneration;
    TelegramEntityStore.shared
        .getUser(userId)
        .then((user) {
          _resolvingPeers.remove(userId);
          if (!_isCurrentLifecycle(slot, generation)) return;
          _applyPeerUser(user);
        })
        .catchError((_) {
          _resolvingPeers.remove(userId);
        });
  }

  void _applyPeerUser(Map<String, dynamic> user) {
    final userId = user.int64('id');
    if (userId == null) return;
    var changed = false;
    final isPremium = user.boolean('is_premium') ?? false;
    final accent = user.integer('accent_color_id') ?? -1;
    final status = TDParse.peerEmojiStatus(user);
    final badges = TDParse.verificationBadges(user);
    final userType = user.obj('type');
    final isBot = userType?.type == 'userTypeBot';
    final isDeleted = TDParse.isDeletedUser(user);
    final hasMainWebApp =
        isBot && (userType?.boolean('has_main_web_app') ?? false);
    final deletedTitle = isDeleted
        ? AppStrings.t(AppStringKeys.deletedAccountName)
        : null;
    for (final chat in _map.values) {
      if (chat.peerUserId != userId) continue;
      final nextKind = isBot && !chat.isSavedMessages
          ? ChatKind.bot
          : chat.kind;
      if (chat.peerIsPremium == isPremium &&
          chat.peerAccentColorId == accent &&
          chat.peerEmojiStatusId == status.customEmojiId &&
          chat.peerEmojiStatusGiftName == status.giftName &&
          chat.peerEmojiStatusIsCollectible == status.isCollectible &&
          chat.isVerified == badges.verified &&
          chat.isScam == badges.scam &&
          chat.isFake == badges.fake &&
          chat.brandEmojiId == badges.brandEmojiId &&
          chat.peerIsBot == isBot &&
          chat.peerIsDeleted == isDeleted &&
          chat.peerHasMainWebApp == hasMainWebApp &&
          chat.kind == nextKind &&
          (deletedTitle == null || chat.title == deletedTitle)) {
        continue;
      }
      chat.peerIsPremium = isPremium;
      chat.peerAccentColorId = accent;
      chat.peerEmojiStatusId = status.customEmojiId;
      chat.peerEmojiStatusGiftName = status.giftName;
      chat.peerEmojiStatusIsCollectible = status.isCollectible;
      chat.isVerified = badges.verified;
      chat.isScam = badges.scam;
      chat.isFake = badges.fake;
      chat.brandEmojiId = badges.brandEmojiId;
      chat.peerIsBot = isBot;
      chat.peerIsDeleted = isDeleted;
      chat.peerHasMainWebApp = hasMainWebApp;
      if (deletedTitle != null && !chat.isSavedMessages) {
        chat.title = deletedTitle;
      }
      if (isBot && !chat.isSavedMessages) {
        chat.kind = ChatKind.bot;
      }
      _markRowChanged(chat.id);
      changed = true;
    }
    if (changed) _scheduleResort();
  }

  void _refreshServicePreview(
    int id,
    Map<String, dynamic>? message, {
    bool resolveNames = true,
  }) {
    final summary = _map[id];
    final content = message?.obj('content');
    if (summary == null ||
        content == null ||
        !TDParse.isServiceContent(content.type)) {
      return;
    }
    final event = ServiceMessageEvent.fromJson(
      content,
      message?.obj('sender_id'),
    );
    final names = <int, String>{};
    for (final userId in event.userIds) {
      final key = _senderKey('user', userId);
      final name = _senderNames[key];
      if (name != null) {
        names[userId] = name;
      } else if (resolveNames) {
        _resolveUserName(userId, id, key);
      }
    }
    final text = _previewText(
      TDParse.serviceText(
        content,
        sender: message?.obj('sender_id'),
        isChannel: summary.kind == ChatKind.channel,
        users: names,
      ),
    );
    if (summary.lastMessage != text) {
      summary.lastMessage = text;
      _markRowChanged(id);
    }
  }

  // MARK: - Last-message sender resolution (groups & channels)

  void _resolveSenderIfNeeded(int id, Map<String, dynamic>? lastMessage) {
    _refreshServicePreview(id, lastMessage);
    final summary = _map[id];
    if (summary == null) return;
    if (summary.kind != ChatKind.group && summary.kind != ChatKind.channel) {
      return;
    }
    if (summary.kind == ChatKind.group &&
        lastMessage?.boolean('is_outgoing') == true) {
      _lastSenderKeys[id] = 'self';
      _setLastSender(AppStrings.t(AppStringKeys.chatMeLabel), id);
      return;
    }
    final sender = lastMessage?.obj('sender_id');
    if (sender == null) {
      _lastSenderKeys[id] = null;
      _setLastSender(null, id);
      return;
    }

    switch (sender.type) {
      case 'messageSenderUser':
        final userId = sender.int64('user_id');
        if (userId == null) return;
        final key = _senderKey('user', userId);
        _lastSenderKeys[id] = key;
        final name = _senderNames[key];
        if (name != null) {
          _setLastSender(name, id);
        } else {
          _setLastSender(null, id);
          _resolveUserName(userId, id, key);
        }
      case 'messageSenderChat':
        final senderChatId = sender.int64('chat_id');
        if (senderChatId == null) return;
        if (senderChatId == id) {
          _lastSenderKeys[id] = null;
          _setLastSender(null, id);
          return;
        }
        final key = _senderKey('chat', senderChatId);
        _lastSenderKeys[id] = key;
        final name = _senderNames[key];
        if (name != null) {
          _setLastSender(name, id);
        } else {
          _setLastSender(null, id);
          _resolveChatTitle(senderChatId, id, key);
        }
      default:
        _lastSenderKeys[id] = null;
        _setLastSender(null, id);
    }
  }

  void _setLastSender(String? name, int id) =>
      _mutate(id, (s) => s.lastSender = name);

  String _senderKey(String type, int id) => '$type:$id';

  void _resolveUserName(int userId, int id, String key) {
    _pendingSenderTargets.putIfAbsent(key, () => <int>{}).add(id);
    if (_resolvingSenders.contains(key)) return;
    _resolvingSenders.add(key);
    final slot = _client.activeSlot;
    final generation = _lifecycleGeneration;
    _client
        .query({'@type': 'getUser', 'user_id': userId})
        .then((user) {
          if (!_isCurrentLifecycle(slot, generation)) return;
          _resolvingSenders.remove(key);
          final name = TDParse.userName(user);
          _senderNames[key] = name;
          final targets = _pendingSenderTargets.remove(key) ?? {id};
          for (final chatId in targets) {
            if (_lastSenderKeys[chatId] == key) _setLastSender(name, chatId);
            _refreshServicePreview(
              chatId,
              _lastMessagePayloads[chatId],
              resolveNames: false,
            );
          }
          _scheduleResort();
        })
        .catchError((_) {
          if (!_isCurrentLifecycle(slot, generation)) return;
          _resolvingSenders.remove(key);
          _pendingSenderTargets.remove(key);
        });
  }

  void _resolveChatTitle(int senderChatId, int id, String key) {
    _pendingSenderTargets.putIfAbsent(key, () => <int>{}).add(id);
    if (_resolvingSenders.contains(key)) return;
    _resolvingSenders.add(key);
    _client
        .query({'@type': 'getChat', 'chat_id': senderChatId})
        .then((chat) {
          _resolvingSenders.remove(key);
          final title = chat.str('title');
          if (title == null) {
            _pendingSenderTargets.remove(key);
            return;
          }
          _senderNames[key] = title;
          final targets = _pendingSenderTargets.remove(key) ?? {id};
          for (final chatId in targets) {
            if (_lastSenderKeys[chatId] != key) continue;
            _setLastSender(title, chatId);
          }
          _scheduleResort();
        })
        .catchError((_) {
          _resolvingSenders.remove(key);
          _pendingSenderTargets.remove(key);
        });
  }

  String _pinErrorNotice(Object error) {
    final message = error is TdError ? error.message : error.toString();
    final text = message.trim();
    final normalized = text.toLowerCase().replaceAll('_', ' ');
    final hitPinned =
        normalized.contains('pin') ||
        normalized.contains('pinned') ||
        normalized.contains(AppStringKeys.chatInfoPin);
    final hitLimit =
        normalized.contains('limit') ||
        normalized.contains('too many') ||
        normalized.contains('too much') ||
        normalized.contains('many') ||
        normalized.contains('much') ||
        normalized.contains(AppStringKeys.chatInfoPinLimit);
    if (hitPinned && hitLimit) {
      return AppStringKeys.chatInfoPinLimitReachedError;
    }
    return text.isEmpty
        ? AppStringKeys.chatInfoPinFailed
        : AppStrings.t(AppStringKeys.chatInfoPinFailedWithReason, {
            'value1': text,
          });
  }
}
