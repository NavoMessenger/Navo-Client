//
//  forum_topic_controller.dart
//
//  Shared forum-topic state for the topic browser and thread headers: list
//  cache per chat, live update merge (updateForumTopicInfo / updateForumTopic
//  / updateTopicMessageCount), pagination, search, permissions, topic
//  mutations, and locally-persisted "mark as unread" flags (TDLib has no
//  per-topic unread API; official desktop keeps the flag locally too).
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../app/bounded_lru_map.dart';
import '../chat/draft_session_store.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/forum_topic_pages.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/td_request_builders.dart';

class ForumTopicItem {
  ForumTopicItem({
    required this.id,
    required this.name,
    this.lastMessage,
    this.unreadCount = 0,
    this.unreadMentionCount = 0,
    this.unreadReactionCount = 0,
    this.isMuted = false,
    this.iconCustomEmojiId = 0,
    this.iconColor = 0,
    this.order = 0,
    this.isGeneral = false,
    this.isClosed = false,
    this.isHidden = false,
    this.isPinned = false,
    this.creatorId = 0,
    this.lastReadInboxMessageId = 0,
    this.notificationSettings = const {},
  });

  final int id;
  String name;
  ChatMessage? lastMessage;
  int unreadCount;
  int unreadMentionCount;
  int unreadReactionCount;
  bool isMuted;
  int iconCustomEmojiId;
  int iconColor;
  int order;
  bool isGeneral;
  bool isClosed;
  bool isHidden;
  bool isPinned;
  int creatorId;
  int lastReadInboxMessageId;
  Map<String, dynamic> notificationSettings;

  ForumTopicItem copy() => ForumTopicItem(
    id: id,
    name: name,
    lastMessage: lastMessage,
    unreadCount: unreadCount,
    unreadMentionCount: unreadMentionCount,
    unreadReactionCount: unreadReactionCount,
    isMuted: isMuted,
    iconCustomEmojiId: iconCustomEmojiId,
    iconColor: iconColor,
    order: order,
    isGeneral: isGeneral,
    isClosed: isClosed,
    isHidden: isHidden,
    isPinned: isPinned,
    creatorId: creatorId,
    lastReadInboxMessageId: lastReadInboxMessageId,
    notificationSettings: Map<String, dynamic>.of(notificationSettings),
  );
}

/// Partitions a forum's topics into the main list and the admin-only hidden
/// section (official TopicsFragment keeps hidden topics at the bottom under a
/// separate "Hidden" header). General topics never enter the hidden group —
/// General visibility is controlled separately and filtered by callers.
({List<ForumTopicItem> visible, List<ForumTopicItem> hidden}) splitForumTopics(
  List<ForumTopicItem> topics, {
  required bool canManage,
}) {
  final visible = <ForumTopicItem>[];
  final hidden = <ForumTopicItem>[];
  for (final topic in topics) {
    if (!topic.isGeneral && topic.isHidden) {
      hidden.add(topic);
    } else {
      visible.add(topic);
    }
  }
  return (visible: visible, hidden: canManage ? hidden : const []);
}

class ForumTopicController extends ChangeNotifier {
  ForumTopicController._() : _client = TdClient.shared;

  @visibleForTesting
  ForumTopicController.forTesting(this._client);
  static final ForumTopicController shared = ForumTopicController._();

  void _notifySafely() {
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.idle) {
      notifyListeners();
    } else {
      Future<void>.microtask(notifyListeners);
    }
  }

  static const _unreadKey = 'forumTopicUnread.v2';
  static const _pageSize = 100;
  static const _maxCachedChats = 24;
  static const _maxCachedSenders = 2048;

  final TdClient _client;

  Future<Map<String, dynamic>> _ownedQuery(
    Map<String, dynamic> request, {
    Duration timeout = const Duration(seconds: 45),
  }) async {
    final generation = _generation;
    final clientId = _client.requestClientId;
    final result = await _client.queryTo(request, clientId, timeout: timeout);
    if (generation != _generation || clientId != _client.requestClientId) {
      throw StateError('stale topic account');
    }
    return result;
  }

  Future<void>? _identityLoad;
  final Map<(int, int, int, int), Future<ForumTopicItem>> _topicLoads = {};

  Future<void> _ensureAccountIdentity() {
    if (_meUserId != null) return Future.value();
    final pending = _identityLoad;
    if (pending != null) return pending;
    late final Future<void> future;
    future =
        (() async {
          final me = await _ownedQuery({
            '@type': 'getMe',
          }, timeout: const Duration(seconds: 2));
          _meUserId = me.int64('id');
          _notifySafely();
        })().whenComplete(() {
          if (identical(_identityLoad, future)) _identityLoad = null;
        });
    _identityLoad = future;
    return future;
  }

  String? _unreadToken(int chatId, int topicId) =>
      _meUserId == null ? null : '$_meUserId:$chatId:$topicId';

  Future<ForumTopicItem> ensureTopic(int chatId, int topicId) {
    _ensureSubscribed();
    final cached = topicOf(chatId, topicId);
    // Identity only resolves the local manual marker; server read cursors are
    // already authoritative and must not wait for this auxiliary request.
    unawaited(_ensureAccountIdentity().catchError((Object _) {}));
    if (cached != null) return Future.value(cached);
    final key = (_client.requestClientId, _generation, chatId, topicId);
    return _topicLoads.putIfAbsent(key, () async {
      try {
        final raw = await _ownedQuery({
          '@type': 'getForumTopic',
          'chat_id': chatId,
          'forum_topic_id': topicId,
        }, timeout: const Duration(seconds: 2));
        final topic = _parseTopic(raw);
        if (topic == null) throw StateError('invalid forum topic');
        final existing = topicOf(chatId, topicId);
        if (existing != null) return existing;
        _rememberTopics(chatId, [...?_byChat[chatId], topic]);
        _notifySafely();
        return topic;
      } finally {
        _topicLoads.remove(key);
      }
    });
  }

  SharedPreferences? _prefs;
  Set<String> _locallyUnread = {};
  bool _subscribed = false;
  bool _meLoading = false;
  int? _meUserId;

  final Map<int, List<ForumTopicItem>> _byChat = {};
  final List<int> _chatLru = <int>[];
  final Map<int, bool> _loading = {};
  final Map<int, int> _loadVersions = {};
  final Map<int, bool> _loadingMore = {};
  final Map<int, bool> _loadMoreFailed = {};
  final Map<int, ForumTopicCursor> _nextPage = {};
  final Map<int, Set<ForumTopicCursor>> _visitedPages = {};
  final Map<int, String> _pageQuery = {};
  final Map<int, String> _query = {};
  final Map<int, bool> _canCreate = {};
  final Map<int, bool> _canManage = {};
  final BoundedLruMap<int, String> _senderCache = BoundedLruMap<int, String>(
    maximumSize: _maxCachedSenders,
  );
  final Set<int> _resolvingSenders = {};
  final Map<int, Timer> _refreshTimers = {};
  final Map<int, int> _chatByTopic = {};
  int _generation = 0;

  void initialize(SharedPreferences prefs) {
    _prefs = prefs;
    try {
      final raw = prefs.getString(_unreadKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          _locallyUnread = decoded.whereType<String>().toSet();
        }
      }
    } catch (_) {}
  }

  void _ensureSubscribed() {
    if (_subscribed) return;
    _subscribed = true;
    _client.subscribe().listen(_onUpdate);
  }

  // MARK: - Public state

  List<ForumTopicItem> topicsOf(int chatId) {
    _touchChat(chatId);
    return List.unmodifiable(_byChat[chatId] ?? const []);
  }

  /// Privacy-safe cache counts used by the process watchdog.
  int get cachedChatCount => _byChat.length;
  int get cachedTopicCount =>
      _byChat.values.fold<int>(0, (total, topics) => total + topics.length);
  int get cachedSenderCount => _senderCache.length;

  /// Drops only cold snapshots. The visible forum is promoted by [topicsOf]
  /// and will therefore be retained; an evicted chat reloads through the
  /// existing public [load] path without changing topic ordering/pagination.
  void trimForMemoryPressure() {
    _trimChatCacheTo(6);
    _senderCache.trimTo(_maxCachedSenders ~/ 4);
  }

  /// Clears account-owned snapshots while keeping the singleton subscription.
  /// In-flight loads are invalidated so a previous account cannot repopulate
  /// the active account's cache after a switch.
  void reset() {
    _generation += 1;
    for (final timer in _refreshTimers.values) {
      timer.cancel();
    }
    _refreshTimers.clear();
    _byChat.clear();
    _chatLru.clear();
    _loading.clear();
    _loadVersions.clear();
    _loadingMore.clear();
    _loadMoreFailed.clear();
    _nextPage.clear();
    _visitedPages.clear();
    _pageQuery.clear();
    _query.clear();
    _canCreate.clear();
    _canManage.clear();
    _senderCache.clear();
    _resolvingSenders.clear();
    _chatByTopic.clear();
    _meLoading = false;
    _meUserId = null;
    _identityLoad = null;
    _topicLoads.clear();
    _notifySafely();
  }

  bool isLoading(int chatId) => _loading[chatId] ?? false;
  bool isLoadingMore(int chatId) => _loadingMore[chatId] ?? false;
  bool loadMoreFailed(int chatId) => _loadMoreFailed[chatId] ?? false;
  bool canLoadMore(int chatId) =>
      hasPage(chatId) && _nextPage.containsKey(chatId);
  String paginationKey(int chatId) => _nextPage[chatId]?.toString() ?? '';
  // A single getForumTopic result and a previous search are not a page.
  bool hasPage(int chatId) => _pageQuery[chatId] == (_query[chatId] ?? '');
  bool hasSearch(int chatId) => (_query[chatId] ?? '').isNotEmpty;
  bool canCreateTopics(int chatId) => _canCreate[chatId] ?? false;
  bool canManageTopics(int chatId) => _canManage[chatId] ?? false;

  ForumTopicItem? topicOf(int chatId, int topicId) {
    _touchChat(chatId);
    for (final t in _byChat[chatId] ?? const <ForumTopicItem>[]) {
      if (t.id == topicId) return t;
    }
    return null;
  }

  bool isLocallyUnread(int chatId, int topicId) =>
      _locallyUnread.contains(_unreadToken(chatId, topicId));

  // MARK: - Loading / search / pagination

  Future<void> load(int chatId, {bool refresh = false}) async {
    _ensureSubscribed();
    if (!refresh && (hasPage(chatId) || _loading[chatId] == true)) {
      _touchChat(chatId);
      return;
    }
    final generation = _generation;
    final slot = _client.activeSlot;
    final version = (_loadVersions[chatId] ?? 0) + 1;
    _loadVersions[chatId] = version;
    final requestQuery = _query[chatId] ?? '';
    _loading[chatId] = true;
    _notifySafely();
    try {
      final result = await _fetchTopics(
        chatId,
        query: requestQuery,
        cursor: (0, 0, 0),
      );
      if (version != _loadVersions[chatId] ||
          requestQuery != (_query[chatId] ?? '') ||
          result == null ||
          generation != _generation ||
          slot != _client.activeSlot) {
        return;
      }
      _rememberTopics(chatId, result.items);
      for (final t in result.items) {
        _chatByTopic[t.id] = chatId;
      }
      _pageQuery[chatId] = requestQuery;
      _visitedPages[chatId] = {(0, 0, 0)};
      _advancePage(chatId, result.next);
      _loadMoreFailed[chatId] = false;
      _resolveSenders(chatId);
    } finally {
      if (version == _loadVersions[chatId] &&
          generation == _generation &&
          slot == _client.activeSlot) {
        _loading[chatId] = false;
        _notifySafely();
      }
    }
  }

  Future<void> loadMore(int chatId) async {
    if (_loadingMore[chatId] == true || _loading[chatId] == true) return;
    final generation = _generation;
    final slot = _client.activeSlot;
    final cursor = _nextPage[chatId];
    if (cursor == null || !hasPage(chatId)) return;
    final version = _loadVersions[chatId];
    final query = _query[chatId] ?? '';
    _loadingMore[chatId] = true;
    _loadMoreFailed[chatId] = false;
    notifyListeners();
    try {
      final result = await _fetchTopics(chatId, query: query, cursor: cursor);
      if (generation != _generation ||
          slot != _client.activeSlot ||
          version != _loadVersions[chatId] ||
          query != (_query[chatId] ?? '') ||
          cursor != _nextPage[chatId]) {
        return;
      }
      if (result == null) {
        _loadMoreFailed[chatId] = true;
        return;
      }
      final existing = _byChat[chatId] ?? [];
      final known = {for (final t in existing) t.id};
      for (final t in result.items) {
        if (known.add(t.id)) {
          existing.add(t);
          _chatByTopic[t.id] = chatId;
        }
      }
      _sort(existing);
      _rememberTopics(chatId, existing);
      _advancePage(chatId, result.next);
      _loadMoreFailed[chatId] = false;
      _resolveSenders(chatId);
    } finally {
      if (generation == _generation && slot == _client.activeSlot) {
        _loadingMore[chatId] = false;
        _notifySafely();
      }
    }
  }

  Future<void> search(int chatId, String query) async {
    final q = query.trim();
    if ((_query[chatId] ?? '') == q) return;
    _query[chatId] = q;
    _scheduleRefresh(chatId, delay: const Duration(milliseconds: 300));
  }

  Future<void> refresh(int chatId) async {
    await load(chatId, refresh: true);
  }

  void _scheduleRefresh(int chatId, {Duration? delay}) {
    _refreshTimers[chatId]?.cancel();
    final generation = _generation;
    final slot = _client.activeSlot;
    _refreshTimers[chatId] = Timer(
      delay ?? const Duration(milliseconds: 300),
      () {
        _refreshTimers.remove(chatId);
        if (generation != _generation || slot != _client.activeSlot) return;
        unawaited(load(chatId, refresh: true));
      },
    );
  }

  void _rememberTopics(int chatId, List<ForumTopicItem> topics) {
    final previous = _byChat[chatId];
    if (previous != null && !identical(previous, topics)) {
      for (final topic in previous) {
        if (_chatByTopic[topic.id] == chatId) {
          _chatByTopic.remove(topic.id);
        }
      }
    }
    _byChat[chatId] = topics;
    for (final topic in topics) {
      _chatByTopic[topic.id] = chatId;
    }
    _touchChat(chatId);
    _trimChatCacheTo(_maxCachedChats);
  }

  void _touchChat(int chatId) {
    if (!_byChat.containsKey(chatId)) return;
    _chatLru.remove(chatId);
    _chatLru.add(chatId);
  }

  void _trimChatCacheTo(int targetSize) {
    while (_byChat.length > targetSize && _chatLru.isNotEmpty) {
      _evictChat(_chatLru.first);
    }
  }

  void _evictChat(int chatId) {
    final topics = _byChat.remove(chatId);
    _chatLru.remove(chatId);
    if (topics != null) {
      for (final topic in topics) {
        if (_chatByTopic[topic.id] == chatId) {
          _chatByTopic.remove(topic.id);
        }
      }
    }
    _nextPage.remove(chatId);
    _visitedPages.remove(chatId);
    _pageQuery.remove(chatId);
    _query.remove(chatId);
    _canCreate.remove(chatId);
    _canManage.remove(chatId);
    _refreshTimers.remove(chatId)?.cancel();
  }

  void _advancePage(int chatId, ForumTopicCursor next) {
    if (_visitedPages[chatId]?.add(next) == true) {
      _nextPage[chatId] = next;
    } else {
      _nextPage.remove(chatId);
    }
  }

  Future<({List<ForumTopicItem> items, ForumTopicCursor next})?> _fetchTopics(
    int chatId, {
    required String query,
    required ForumTopicCursor cursor,
  }) async {
    try {
      final response = await _ownedQuery({
        '@type': 'getForumTopics',
        'chat_id': chatId,
        'query': query,
        'offset_date': cursor.$1,
        'offset_message_id': cursor.$2,
        'offset_forum_topic_id': cursor.$3,
        'limit': _pageSize,
      }).timeout(const Duration(seconds: 12));
      final raw = response.objects('topics') ?? const <Map<String, dynamic>>[];
      final items = <ForumTopicItem>[];
      for (final topic in raw) {
        final item = _parseTopic(topic);
        if (item != null) items.add(item);
      }
      _sort(items);
      return (items: items, next: forumTopicCursor(response));
    } catch (_) {
      return null;
    }
  }

  ForumTopicItem? _parseTopic(Map<String, dynamic> topic) {
    final info = topic.obj('info') ?? topic;
    final id =
        info.integer('forum_topic_id') ??
        topic.integer('forum_topic_id') ??
        info.int64('message_thread_id') ??
        topic.int64('message_thread_id');
    if (id == null || id == 0) return null;
    final last = topic.obj('last_message');
    final icon = info.obj('icon') ?? topic.obj('icon');
    final notificationSettings =
        topic.obj('notification_settings') ?? const <String, dynamic>{};
    final mutedFor = notificationSettings.integer('mute_for') ?? 0;
    final creator = info.obj('creator_id');
    final unread =
        topic.integer('unread_count') ??
        info.integer('unread_count') ??
        topic.integer('unread_mention_count') ??
        0;
    return ForumTopicItem(
      id: id,
      name:
          info.str('name') ??
          topic.str('name') ??
          AppStrings.t(AppStringKeys.topicChatTopicTitle),
      lastMessage: last == null ? null : TDParse.message(last),
      unreadCount: unread < 0 ? 0 : unread,
      isMuted: mutedFor > 0,
      notificationSettings: Map<String, dynamic>.of(notificationSettings),
      iconCustomEmojiId:
          icon?.int64('custom_emoji_id') ??
          info.int64('icon_custom_emoji_id') ??
          topic.int64('icon_custom_emoji_id') ??
          0,
      iconColor:
          icon?.integer('color') ??
          info.integer('icon_color') ??
          topic.integer('icon_color') ??
          0,
      order: topic.int64('order') ?? 0,
      isGeneral: info.boolean('is_general') ?? false,
      isClosed: info.boolean('is_closed') ?? false,
      isHidden: info.boolean('is_hidden') ?? false,
      isPinned: topic.boolean('is_pinned') ?? false,
      creatorId: creator?.int64('user_id') ?? creator?.int64('chat_id') ?? 0,
      lastReadInboxMessageId: topic.int64('last_read_inbox_message_id') ?? 0,
      unreadMentionCount: topic.integer('unread_mention_count') ?? 0,
      unreadReactionCount: topic.integer('unread_reaction_count') ?? 0,
    );
  }

  void _sort(List<ForumTopicItem> topics) {
    topics.sort((a, b) {
      if (a.isGeneral != b.isGeneral) return a.isGeneral ? -1 : 1;
      if (a.isPinned != b.isPinned) return a.isPinned ? -1 : 1;
      final order = b.order.compareTo(a.order);
      if (order != 0) return order;
      final bd = b.lastMessage?.date ?? 0;
      final ad = a.lastMessage?.date ?? 0;
      return bd.compareTo(ad);
    });
  }

  void _resolveSenders(int chatId) {
    for (final topic in _byChat[chatId] ?? const <ForumTopicItem>[]) {
      final message = topic.lastMessage;
      final senderId = message?.senderId;
      if (message == null ||
          senderId == null ||
          message.senderName?.trim().isNotEmpty == true) {
        continue;
      }
      final cached = _senderCache[senderId];
      if (cached != null) {
        message.senderName = cached;
        continue;
      }
      if (_resolvingSenders.contains(senderId)) continue;
      _resolvingSenders.add(senderId);
      unawaited(_resolveSender(senderId));
    }
  }

  Future<void> _resolveSender(int senderId) async {
    final generation = _generation;
    final slot = _client.activeSlot;
    String resolvedName;
    try {
      if (senderId > 0) {
        final user = await _ownedQuery({
          '@type': 'getUser',
          'user_id': senderId,
        });
        resolvedName = TDParse.userName(user);
      } else {
        final chat = await _ownedQuery({
          '@type': 'getChat',
          'chat_id': senderId,
        });
        resolvedName =
            chat.str('title') ?? AppStrings.t(AppStringKeys.topicChatUsers);
      }
    } catch (_) {
      resolvedName = AppStrings.t(AppStringKeys.topicChatUsers);
    }
    if (generation != _generation || slot != _client.activeSlot) return;
    _senderCache[senderId] = resolvedName;
    _resolvingSenders.remove(senderId);
    for (final chatId in List<int>.of(_byChat.keys)) {
      for (final topic in _byChat[chatId]!) {
        final message = topic.lastMessage;
        if (message?.senderId == senderId) {
          message?.senderName = resolvedName;
        }
      }
    }
    _notifySafely();
  }

  // MARK: - Permissions

  Future<void> ensurePermissions(int chatId) async {
    final generation = _generation;
    final clientId = _client.requestClientId;
    bool current() =>
        generation == _generation && clientId == _client.requestClientId;
    if (_canCreate.containsKey(chatId) && _canManage.containsKey(chatId)) {
      return;
    }
    try {
      final chat = await _ownedQuery({
        '@type': 'getChat',
        'chat_id': chatId,
      }).timeout(const Duration(seconds: 8));
      _canCreate[chatId] =
          chat.obj('permissions')?.boolean('can_create_topics') ?? false;
    } catch (_) {
      if (!current()) return;
      _canCreate.remove(chatId);
    }
    if (_meUserId == null && !_meLoading) {
      _meLoading = true;
      try {
        final me = await _ownedQuery({
          '@type': 'getMe',
        }).timeout(const Duration(seconds: 8));
        _meUserId = me.int64('id') ?? me.integer('id');
      } catch (_) {}
      if (!current()) return;
      _meLoading = false;
    }
    final me = _meUserId;
    if (me != null) {
      try {
        final member = await _ownedQuery({
          '@type': 'getChatMember',
          'chat_id': chatId,
          'member_id': {'@type': 'messageSenderUser', 'user_id': me},
        }).timeout(const Duration(seconds: 8));
        final status = member.obj('status');
        final type = status?.type;
        _canManage[chatId] =
            type == 'chatMemberStatusCreator' ||
            (type == 'chatMemberStatusAdministrator' &&
                (status?.obj('rights')?.boolean('can_manage_topics') ?? false));
      } catch (_) {
        if (!current()) return;
        _canManage.remove(chatId);
      }
    } else {
      _canManage.remove(chatId);
    }
    notifyListeners();
  }

  /// 完整管理权：群主或拥有 can_manage_topics 的管理员。
  bool canManageTopic(int chatId, ForumTopicItem topic) {
    return canManageTopics(chatId);
  }

  /// 话题创建者本人（官方允许其编辑/关闭/删除自己创建的话题，但不能置顶）。
  bool isTopicCreator(int chatId, ForumTopicItem topic) {
    final me = _meUserId;
    return me != null && topic.creatorId != 0 && topic.creatorId == me;
  }

  // MARK: - Local mark-as-unread

  Future<void> markUnread(int chatId, int topicId) async {
    await _ensureAccountIdentity();
    _locallyUnread.add(_unreadToken(chatId, topicId)!);
    await _persistUnread();
    notifyListeners();
  }

  void applyLocalRead(
    int chatId,
    int topicId, {
    required int unread,
    required int through,
  }) {
    final topic = topicOf(chatId, topicId);
    if (topic == null) return;
    topic.unreadCount = unread;
    if (through > topic.lastReadInboxMessageId)
      topic.lastReadInboxMessageId = through;
    _notifySafely();
  }

  Future<bool> clearLocalUnreadMarker(int chatId, int topicId) async {
    await _ensureAccountIdentity();
    final removed = _locallyUnread.remove(_unreadToken(chatId, topicId));
    await _persistUnread();
    if (removed) _notifySafely();
    return removed;
  }

  Future<void> markRead(int chatId, int topicId) async {
    await _ensureAccountIdentity();
    final wasUnread = _locallyUnread.remove(_unreadToken(chatId, topicId));
    final generation = _generation;
    await _persistUnread();
    if (generation != _generation) return;
    final topic = topicOf(chatId, topicId);
    final last = topic?.lastMessage;
    if (last != null && last.id > 0) {
      try {
        await _ownedQuery({
          '@type': 'viewMessages',
          'chat_id': chatId,
          'message_ids': [last.id],
          'source': {'@type': 'messageSourceForumTopicHistory'},
          'force_read': true,
        }).timeout(const Duration(seconds: 10));
        if (generation != _generation) return;
        await _ownedQuery({
          '@type': 'readAllForumTopicMentions',
          'chat_id': chatId,
          'forum_topic_id': topicId,
        });
        if (generation != _generation) return;
        await _ownedQuery({
          '@type': 'readAllForumTopicReactions',
          'chat_id': chatId,
          'forum_topic_id': topicId,
        });
        if (generation != _generation) return;
        if (topic != null) {
          topic.unreadCount = 0;
          if (last.id > topic.lastReadInboxMessageId) {
            topic.lastReadInboxMessageId = last.id;
          }
        }
      } catch (_) {
        if (generation != _generation) return;
        if (wasUnread) {
          _locallyUnread.add(_unreadToken(chatId, topicId)!);
          await _persistUnread();
        }
      }
    }
    if (wasUnread || topic != null) notifyListeners();
  }

  Future<void> _persistUnread() async {
    try {
      await _prefs?.setString(_unreadKey, jsonEncode(_locallyUnread.toList()));
    } catch (_) {}
  }

  // MARK: - Topic mutations

  Future<bool> createTopic(
    int chatId,
    String name, {
    required int iconColor,
    required int iconCustomEmojiId,
    ValueChanged<int>? onCreated,
  }) async {
    try {
      final result = await _ownedQuery({
        '@type': 'createForumTopic',
        'chat_id': chatId,
        'name': name,
        'is_name_implicit': false,
        'icon': {
          '@type': 'forumTopicIcon',
          'color': iconColor,
          'custom_emoji_id': iconCustomEmojiId,
        },
      }).timeout(const Duration(seconds: 15));
      final id = _parseTopic(result)?.id;
      if (id != null) onCreated?.call(id);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> editTopic(
    int chatId,
    int topicId,
    String name, {
    required int iconCustomEmojiId,
  }) async {
    try {
      await _ownedQuery({
        '@type': 'editForumTopic',
        'chat_id': chatId,
        'forum_topic_id': topicId,
        'name': name,
        'edit_icon_custom_emoji': true,
        'icon_custom_emoji_id': iconCustomEmojiId,
      }).timeout(const Duration(seconds: 15));
      final topic = topicOf(chatId, topicId);
      if (topic != null) {
        topic.name = name;
        topic.iconCustomEmojiId = iconCustomEmojiId;
      }
      notifyListeners();
      _scheduleRefresh(chatId);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> setMuted(int chatId, int topicId, bool muted) async {
    try {
      final topic = topicOf(chatId, topicId);
      final next = TdRequestBuilders.notificationSettingsWithMute(
        topic?.notificationSettings ?? const {},
        muted: muted,
      );
      await _ownedQuery({
        '@type': 'setForumTopicNotificationSettings',
        'chat_id': chatId,
        'forum_topic_id': topicId,
        'notification_settings': next,
      }).timeout(const Duration(seconds: 15));
      if (topic != null) {
        topic.isMuted = muted;
        topic.notificationSettings = next;
      }
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> setClosed(int chatId, int topicId, bool closed) async {
    try {
      await _ownedQuery({
        '@type': 'toggleForumTopicIsClosed',
        'chat_id': chatId,
        'forum_topic_id': topicId,
        'is_closed': closed,
      }).timeout(const Duration(seconds: 15));
      final topic = topicOf(chatId, topicId);
      if (topic != null) topic.isClosed = closed;
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> setPinned(int chatId, int topicId, bool pinned) async {
    try {
      await _ownedQuery({
        '@type': 'toggleForumTopicIsPinned',
        'chat_id': chatId,
        'forum_topic_id': topicId,
        'is_pinned': pinned,
      }).timeout(const Duration(seconds: 15));
      final topics = _byChat[chatId];
      if (topics != null) {
        for (final t in topics) {
          if (t.id == topicId) t.isPinned = pinned;
        }
        _sort(topics);
      }
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteTopic(int chatId, int topicId) async {
    try {
      await _ownedQuery({
        '@type': 'deleteForumTopic',
        'chat_id': chatId,
        'forum_topic_id': topicId,
      }).timeout(const Duration(seconds: 15));
      final topics = _byChat[chatId];
      if (topics != null) {
        topics.removeWhere((t) => t.id == topicId);
        _chatByTopic.remove(topicId);
      }
      _locallyUnread.remove(_unreadToken(chatId, topicId));
      await _persistUnread();
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> setGeneralHidden(int chatId, bool hidden) async {
    try {
      await _ownedQuery({
        '@type': 'toggleGeneralForumTopicIsHidden',
        'chat_id': chatId,
        'is_hidden': hidden,
      }).timeout(const Duration(seconds: 15));
      final topics = _byChat[chatId];
      if (topics != null) {
        for (final t in topics) {
          if (t.isGeneral) t.isHidden = hidden;
        }
      }
      notifyListeners();
      _scheduleRefresh(chatId);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<String?> topicLink(int chatId, int topicId) async {
    try {
      final result = await _ownedQuery({
        '@type': 'getForumTopicLink',
        'chat_id': chatId,
        'forum_topic_id': topicId,
      }).timeout(const Duration(seconds: 10));
      return result.str('link');
    } catch (_) {
      return null;
    }
  }

  Future<bool> setViewAsTopics(int chatId, bool viewAsTopics) async {
    try {
      await _ownedQuery({
        '@type': 'toggleChatViewAsTopics',
        'chat_id': chatId,
        'view_as_topics': viewAsTopics,
      }).timeout(const Duration(seconds: 10));
      if (!viewAsTopics) {
        _evictChat(chatId);
      }
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  void applyLocalAttention(
    int chatId,
    int topicId, {
    int? mentions,
    int? reactions,
  }) {
    final topic = topicOf(chatId, topicId);
    if (topic == null) return;
    if (mentions != null) topic.unreadMentionCount = mentions;
    if (reactions != null) topic.unreadReactionCount = reactions;
    _notifySafely();
  }

  // MARK: - Live updates

  void _onUpdate(Map<String, dynamic> update) {
    switch (update.type) {
      case 'updateForumTopicInfo':
        _onTopicInfo(update.obj('info'));
        break;
      case 'updateForumTopic':
        _onTopicUpdate(update);
        break;
      case 'updateTopicMessageCount':
        _onTopicMessageCount(update);
        break;
      case 'updateChatViewAsTopics':
        final chatId = update.int64('chat_id') ?? 0;
        if (chatId != 0 &&
            update.boolean('view_as_topics') == false &&
            _byChat.containsKey(chatId)) {
          _evictChat(chatId);
          notifyListeners();
        }
        break;
      default:
        break;
    }
  }

  void _onTopicInfo(Map<String, dynamic>? info) {
    if (info == null) return;
    final chatId = info.int64('chat_id') ?? 0;
    final topicId = info.integer('forum_topic_id') ?? 0;
    if (chatId == 0 || topicId == 0) return;
    if (!_byChat.containsKey(chatId)) return;
    final topic = topicOf(chatId, topicId);
    if (topic == null) {
      _scheduleRefresh(chatId);
      return;
    }
    topic.name = info.str('name') ?? topic.name;
    final icon = info.obj('icon');
    if (icon != null) {
      topic.iconCustomEmojiId = icon.int64('custom_emoji_id') ?? 0;
      topic.iconColor = icon.integer('color') ?? 0;
    }
    topic.isClosed = info.boolean('is_closed') ?? topic.isClosed;
    topic.isHidden = info.boolean('is_hidden') ?? topic.isHidden;
    topic.isGeneral = info.boolean('is_general') ?? topic.isGeneral;
    final creator = info.obj('creator_id');
    if (creator != null) {
      topic.creatorId =
          creator.int64('user_id') ?? creator.int64('chat_id') ?? 0;
    }
    notifyListeners();
  }

  void _onTopicUpdate(Map<String, dynamic> update) {
    final chatId = update.int64('chat_id') ?? 0;
    final topicId = update.integer('forum_topic_id') ?? 0;
    if (chatId == 0 || topicId == 0) return;
    if (update.containsKey('draft_message')) {
      final store = DraftSessionStore.forScope(
        _client.requestClientId,
        'forum',
      );
      final remote = update.obj('draft_message');
      if (remote == null) {
        store
          ..acknowledgeRemoteClear(chatId, topicId)
          ..clearEntry(chatId, topicId);
      } else if (store.hasRecentSent(chatId, topicId)) {
        final text = TDParse.draftComposerText(remote);
        final replyId = remote.obj('reply_to')?.int64('message_id');
        if (!store.shouldRejectRemoteNonEmpty(
          chatId,
          topicId,
          text: text,
          replyMessageId: replyId,
          remoteDate: remote.integer('date') ?? 0,
        )) {
          store.put(
            chatId,
            topicId,
            text: text,
            replyMessageId: replyId,
            serverDate: remote.integer('date') ?? 0,
          );
        }
      }
    }

    if (!_byChat.containsKey(chatId)) return;
    final topic = topicOf(chatId, topicId);
    if (topic == null) {
      _scheduleRefresh(chatId);
      return;
    }
    if (update.containsKey('is_pinned')) {
      topic.isPinned = update.boolean('is_pinned') ?? topic.isPinned;
    }
    final settings = update.obj('notification_settings');
    if (settings != null) {
      topic.isMuted = (settings.integer('mute_for') ?? 0) > 0;
      topic.notificationSettings = Map<String, dynamic>.of(settings);
    }
    topic.unreadCount = update.integer('unread_count') ?? topic.unreadCount;
    topic.unreadMentionCount =
        update.integer('unread_mention_count') ?? topic.unreadMentionCount;
    topic.unreadReactionCount =
        update.integer('unread_reaction_count') ?? topic.unreadReactionCount;
    final lastRead = update.int64('last_read_inbox_message_id') ?? 0;
    if (lastRead > 0 && lastRead > topic.lastReadInboxMessageId) {
      topic.lastReadInboxMessageId = lastRead;
    }
    notifyListeners();
    _scheduleRefresh(chatId);
  }

  void _onTopicMessageCount(Map<String, dynamic> update) {
    final chatId = update.int64('chat_id') ?? 0;
    if (chatId == 0 || !_byChat.containsKey(chatId)) return;
    _scheduleRefresh(chatId);
  }
}
