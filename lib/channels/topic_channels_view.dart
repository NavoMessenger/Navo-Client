//
//  topic_channels_view.dart
//
//  Root tab for forum/topic chats. This is intentionally separate from
//  MomentsView: 动态 remains stories/channel activity, while 频道 shows topic
//  feeds from chats that TDLib exposes as view_as_topics.
//

import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../chats/chat_list_page_footer.dart';
import '../chats/chat_list_view_model.dart';
import '../components/app_icons.dart';
import '../components/auto_pagination_trigger.dart';
import '../components/desktop.dart';
import 'package:navo/theme/glass_surface_style.dart';
import '../components/modern_ui.dart';
import '../components/photo_avatar.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../l10n/telegram_language_controller.dart';
import '../tdlib/chat_membership.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import 'topic_post_actions.dart';
import 'topic_post_content.dart';
import 'package:navo/app/navo_router.dart';

class TopicChannelsView extends StatefulWidget {
  const TopicChannelsView({super.key, this.onOpenDetail});

  final ValueChanged<Widget>? onOpenDetail;

  @override
  State<TopicChannelsView> createState() => _TopicChannelsViewState();
}

class _TopicPost {
  const _TopicPost({
    required this.chat,
    required this.topicName,
    required this.threadId,
    required this.message,
  });

  final ChatSummary chat;
  final String topicName;
  final int threadId;
  final ChatMessage message;
}

class _TopicChannelsViewState extends State<TopicChannelsView> {
  static const _cachePrefix = 'topicChannels.feed.v1';
  static const _cacheLimit = 120;

  final _model = ChatListViewModel();
  final _clientId = TdClient.shared.requestClientId;
  final _slot = TdClient.shared.activeSlot;
  Future<TdObject> _query(TdObject request) async {
    final client = TdClient.shared;
    if (!mounted || !client.isClientActiveForSlot(_slot, _clientId)) {
      throw StateError('Inactive topic feed');
    }
    return client.queryTo(request, _clientId);
  }

  final _postsByChat = <int, List<_TopicPost>>{};
  final _loadingChats = <int>{};
  final Map<int, ({int date, int messageId, int topicId})> _topicCursors = {};
  final Set<int> _pagingChats = {};
  final Set<int> _pagingFailedChats = {};
  final Map<int, bool> _joinedChatCache = {};
  final _senderCache = <int, TopicPostSenderInfo>{};
  bool _loading = true;
  bool _nonMutedOnly = false;
  int _loadGeneration = 0;

  @override
  void initState() {
    super.initState();
    unawaited(_loadCachedPosts());
    _model.addListener(_onModel);
    _model.onAppear();
  }

  @override
  void dispose() {
    _model.removeListener(_onModel);
    _model.dispose();
    super.dispose();
  }

  void _onModel() {
    if (!mounted) return;
    setState(() {});
    _loadTopics();
  }

  List<ChatSummary> get _topicChats {
    final byId = <int, ChatSummary>{};
    for (final chat in [..._model.chats, ..._model.archived]) {
      if (chat.isForum &&
          (_joinedChatCache[chat.id] ?? true) &&
          (!_nonMutedOnly || !chat.isMuted)) {
        byId[chat.id] = chat;
      }
    }
    return byId.values.toList();
  }

  List<_TopicPost> get _posts {
    final posts = _postsByChat.values.expand((items) => items).toList()
      ..sort((a, b) => b.message.date.compareTo(a.message.date));
    return posts;
  }

  Future<void> _loadTopics() async {
    final chats = _topicChats;
    if (chats.isEmpty) {
      if (mounted) setState(() => _loading = false);
      return;
    }
    for (final chat in chats) {
      if (_postsByChat.containsKey(chat.id) ||
          _loadingChats.contains(chat.id)) {
        continue;
      }
      _loadingChats.add(chat.id);
      unawaited(_loadTopicsForChat(chat, _loadGeneration));
    }
    if (mounted) setState(() => _loading = _loadingChats.isNotEmpty);
  }

  Future<void> _loadTopicsForChat(
    ChatSummary chat,
    int generation, {
    bool append = false,
  }) async {
    try {
      if (!await _isJoinedChat(chat)) return;
      final cursor = append ? _topicCursors[chat.id] : null;
      final response = await _query({
        '@type': 'getForumTopics',
        'chat_id': chat.id,
        'query': '',
        'offset_date': cursor?.date ?? 0,
        'offset_message_id': cursor?.messageId ?? 0,
        'offset_forum_topic_id': cursor?.topicId ?? 0,
        'limit': 40,
      });
      final topics =
          response.objects('topics') ?? const <Map<String, dynamic>>[];
      final posts = <_TopicPost>[];
      final seenMessages = <String>{};
      for (final topic in topics) {
        final info = topic.obj('info') ?? topic;
        final last = topic.obj('last_message');
        final parsedLast = last == null ? null : TDParse.message(last);
        final threadId = _topicId(topic, info) ?? parsedLast?.id;
        final messages = await _recentRootPostsForTopic(
          chat.id,
          threadId,
          parsedLast,
        );
        final topicName = info.str('name') ?? topic.str('name') ?? chat.title;
        for (final message in messages) {
          if (message.isService) continue;
          final key = '${chat.id}:${message.id}';
          if (!seenMessages.add(key)) continue;
          posts.add(
            _TopicPost(
              chat: chat,
              topicName: topicName,
              threadId: threadId ?? message.id,
              message: message,
            ),
          );
        }
      }
      if (generation != _loadGeneration) return;
      final existing = append
          ? (_postsByChat[chat.id] ?? const <_TopicPost>[])
          : const <_TopicPost>[];
      final known = {for (final post in existing) post.message.id};
      final unique = [
        for (final post in posts)
          if (known.add(post.message.id)) post,
      ];
      _postsByChat[chat.id] = [...existing, ...unique];
      final next = (
        date: response.integer('next_offset_date') ?? 0,
        messageId: response.int64('next_offset_message_id') ?? 0,
        topicId: response.int64('next_offset_forum_topic_id') ?? 0,
      );
      _topicCursors[chat.id] = next == cursor
          ? (date: 0, messageId: 0, topicId: 0)
          : next;
      _pagingFailedChats.remove(chat.id);
      unawaited(_saveCachedPosts());
    } catch (_) {
      if (generation != _loadGeneration) return;
      if (append) {
        _pagingFailedChats.add(chat.id);
      } else {
        _postsByChat[chat.id] = const [];
      }
    } finally {
      if (generation == _loadGeneration) {
        _loadingChats.remove(chat.id);
        _pagingChats.remove(chat.id);
        if (mounted) setState(() => _loading = _loadingChats.isNotEmpty);
      }
    }
  }

  bool _cursorHasMore(({int date, int messageId, int topicId})? cursor) =>
      cursor != null &&
      (cursor.date > 0 || cursor.messageId > 0 || cursor.topicId > 0);

  Future<void> _loadMoreTopics() async {
    if (_pagingChats.isNotEmpty) return;
    final chat = _topicChats.cast<ChatSummary?>().firstWhere(
      (item) =>
          item != null &&
          _cursorHasMore(_topicCursors[item.id]) &&
          !_pagingFailedChats.contains(item.id),
      orElse: () => null,
    );
    if (chat == null) return;
    _pagingChats.add(chat.id);
    if (mounted) setState(() {});
    await _loadTopicsForChat(chat, _loadGeneration, append: true);
  }

  void _retryTopicPaging() {
    _pagingFailedChats.clear();
    unawaited(_loadMoreTopics());
  }

  String get _cacheKey => '$_cachePrefix.$_slot';

  Future<void> _loadCachedPosts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      final grouped = <int, List<_TopicPost>>{};
      for (final item in decoded.whereType<Map<String, dynamic>>()) {
        final post = _topicPostFromCache(item);
        if (post == null) continue;
        grouped.putIfAbsent(post.chat.id, () => []).add(post);
      }
      if (grouped.isEmpty || !mounted || _postsByChat.isNotEmpty) return;
      setState(() {
        _postsByChat.addAll(grouped);
      });
    } catch (_) {}
  }

  Future<void> _saveCachedPosts() async {
    try {
      final posts = _posts.take(_cacheLimit).map(_topicPostToCache).toList();
      if (posts.isEmpty) return;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheKey, jsonEncode(posts));
    } catch (_) {}
  }

  Map<String, dynamic> _topicPostToCache(_TopicPost post) {
    final reactionCount = post.message.reactions.fold<int>(
      0,
      (sum, reaction) => sum + reaction.count,
    );
    return {
      'chat_id': post.chat.id,
      'chat_title': post.chat.title,
      'topic_name': post.topicName,
      'thread_id': post.threadId,
      'message_id': post.message.id,
      'date': post.message.date,
      'text': post.message.text,
      'comment_count': post.message.commentCount,
      'reaction_count': reactionCount,
    };
  }

  _TopicPost? _topicPostFromCache(Map<String, dynamic> item) {
    final chatId = _cachedInt(item['chat_id']);
    final messageId = _cachedInt(item['message_id']);
    final threadId = _cachedInt(item['thread_id']);
    if (chatId == null || messageId == null || threadId == null) return null;
    final chatTitle = (item['chat_title'] as String?)?.trim();
    final topicName = (item['topic_name'] as String?)?.trim();
    if (chatTitle == null ||
        chatTitle.isEmpty ||
        topicName == null ||
        topicName.isEmpty) {
      return null;
    }
    final text = (item['text'] as String?) ?? '';
    final date = _cachedInt(item['date']) ?? 0;
    final commentCount = _cachedInt(item['comment_count']) ?? 0;
    final reactionCount = _cachedInt(item['reaction_count']) ?? 0;
    final message =
        ChatMessage(
            id: messageId,
            isOutgoing: false,
            text: text,
            date: date,
            chatId: chatId,
            contentType: 'messageText',
            commentCount: commentCount,
          )
          ..reactions = [
            if (reactionCount > 0)
              MessageReaction(count: reactionCount, chosen: false),
          ];
    final chat = ChatSummary(
      id: chatId,
      title: chatTitle,
      lastMessage: text,
      lastMessageId: messageId,
      date: date,
      unreadCount: 0,
      order: 0,
      isMuted: false,
      kind: ChatKind.group,
      isForum: true,
      lastChatMessage: message,
    );
    return _TopicPost(
      chat: chat,
      topicName: topicName,
      threadId: threadId,
      message: message,
    );
  }

  int? _cachedInt(Object? value) {
    if (value is int) return value;
    if (value is double) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  int? _topicId(Map<String, dynamic> topic, Map<String, dynamic> info) {
    return info.integer('forum_topic_id') ??
        topic.integer('forum_topic_id') ??
        info.int64('message_thread_id') ??
        topic.int64('message_thread_id');
  }

  Future<bool> _isJoinedChat(ChatSummary chat) async {
    final cached = _joinedChatCache[chat.id];
    if (cached != null) return cached;
    final joined = await isJoinedGroupOrChannelChat(chat.id);
    _joinedChatCache[chat.id] = joined;
    if (!joined) {
      _postsByChat.remove(chat.id);
      if (mounted) setState(() {});
    }
    return joined;
  }

  Future<List<ChatMessage>> _recentRootPostsForTopic(
    int chatId,
    int? threadId,
    ChatMessage? fallback,
  ) async {
    if (threadId == null) {
      return fallback == null || fallback.isService ? const [] : [fallback];
    }
    try {
      final response = await _queryForumTopicHistory(chatId, threadId, 30);
      final messages =
          (response.objects('messages') ?? const <Map<String, dynamic>>[])
              .map(TDParse.message)
              .whereType<ChatMessage>()
              .where((message) => !message.isService)
              .toList()
            ..sort((a, b) => b.date.compareTo(a.date));
      final roots = messages
          .where((message) => message.replyToMessageId == null)
          .toList();
      if (roots.isNotEmpty) return roots;
      if (messages.isNotEmpty) return messages;
    } catch (_) {
      // Fall through to the topic's last message as a best-effort preview.
    }
    return fallback == null || fallback.isService ? const [] : [fallback];
  }

  Future<Map<String, dynamic>> _queryForumTopicHistory(
    int chatId,
    int forumTopicId,
    int limit,
  ) async {
    try {
      return await _query({
        '@type': 'getForumTopicHistory',
        'chat_id': chatId,
        'forum_topic_id': forumTopicId,
        'from_message_id': 0,
        'offset': 0,
        'limit': limit,
      });
    } catch (_) {
      return _query({
        '@type': 'getMessageThreadHistory',
        'chat_id': chatId,
        'message_id': forumTopicId,
        'from_message_id': 0,
        'offset': 0,
        'limit': limit,
      });
    }
  }

  void _toggleNonMutedOnly() {
    setState(() {
      _nonMutedOnly = !_nonMutedOnly;
      _loadGeneration += 1;
      _postsByChat.clear();
      _loadingChats.clear();
      _loading = true;
    });
    _loadTopics();
  }

  Future<TopicPostSenderInfo?> _loadSender(int? id) {
    return loadTopicPostSender(id, cache: _senderCache);
  }

  Future<void> _likePost(_TopicPost post, String emoji) {
    return TopicPostActions.toggleReaction(
      context,
      chatId: post.chat.id,
      messageId: post.message.id,
      preferredEmoji: emoji,
      message: post.message,
      onSuccess: (_) async {
        if (mounted) setState(() {});
      },
    ).whenComplete(() {
      if (mounted) setState(() {});
    });
  }

  void _openComments(_TopicPost post) {
    TopicPostActions.openComments(
      context,
      chatId: post.chat.id,
      message: post.message,
      forumTopicId: post.threadId,
      loadSender: _loadSender,
      onSent: () {
        post.message.commentCount += 1;
        if (mounted) setState(() {});
      },
    );
  }

  Future<void> _sharePost(_TopicPost post) {
    return TopicPostActions.sharePost(
      context,
      chatId: post.chat.id,
      messageId: post.message.id,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final posts = _posts;
    return ChatWallpaperLayer(
      child: NavoFixedChrome(
        header: NavHeader(
          title: AppStrings.t(AppStringKeys.tabChannels),
          rootTitle: true,
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _toggleNonMutedOnly,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 0, 8),
                  child: Icon(
                    _nonMutedOnly
                        ? HeroAppIcons.solidBell.data
                        : HeroAppIcons.bellSlash.data,
                    size: 24,
                    color: _nonMutedOnly
                        ? context.colors.action
                        : c.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
        body:
            posts.isEmpty &&
                !_model.pickerHasMore &&
                !_topicCursors.values.any(_cursorHasMore)
            ? _empty()
            : ListView.separated(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.paddingOf(context).bottom,
                ),
                itemCount:
                    posts.length +
                    ((_model.pickerHasMore ||
                            _topicCursors.values.any(_cursorHasMore) ||
                            _pagingChats.isNotEmpty ||
                            _pagingFailedChats.isNotEmpty)
                        ? 1
                        : 0),
                separatorBuilder: (_, _) => const InsetDivider(leadingInset: 0),
                itemBuilder: (context, index) => index >= posts.length
                    ? _model.pickerHasMore
                          ? ChatListPageFooter(model: _model)
                          : AutoPaginationTrigger(
                              hasMore: _topicCursors.values.any(_cursorHasMore),
                              loading: _pagingChats.isNotEmpty,
                              failed: _pagingFailedChats.isNotEmpty,
                              pageKey: _topicCursors.entries
                                  .map((entry) => '${entry.key}:${entry.value}')
                                  .join('|'),
                              onLoadMore: _loadMoreTopics,
                              onRetry: _retryTopicPaging,
                            )
                    : _TopicPostRow(
                        clientId: _clientId,
                        post: posts[index],
                        onOpenDetail: widget.onOpenDetail,
                        onLike: () => _likePost(posts[index], '👍'),
                        onComments: () => _openComments(posts[index]),
                        onShare: () => _sharePost(posts[index]),
                      ),
              ),
      ),
    );
  }

  Widget _empty() {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: AppMetric.splashSpinnerSize,
          height: AppMetric.splashSpinnerSize,
          child: CircularProgressIndicator(strokeWidth: 2.2),
        ),
      );
    }
    return const EmptyState(
      title: AppStringKeys.channelsNoTopicChannels,
      icon: HeroAppIcons.hashtag,
    );
  }
}

class _TopicPostRow extends StatelessWidget {
  const _TopicPostRow({
    required this.clientId,
    required this.post,
    this.onOpenDetail,
    required this.onLike,
    required this.onComments,
    required this.onShare,
  });

  final int clientId;
  final _TopicPost post;
  final ValueChanged<Widget>? onOpenDetail;
  final VoidCallback onLike;
  final VoidCallback onComments;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = _displayText;
    void openDetail() {
      NavoRouter.openChatById(
        context,
        chatId: post.chat.id,
        title: post.topicName,
        threadId: post.threadId,
        messageId: post.message.id,
        chat: post.chat,
        seedMessage: post.message,
        forumTopicsMode: true,
      );
    }

    return glassCard(
      enableBlur: false,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 16, 14, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DesktopClickable(
              onTap: openDetail,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      PhotoAvatar(
                        title: post.chat.title,
                        photo: post.chat.photo,
                        size: 42,
                        square: true,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              post.topicName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.bodyLarge(
                                c.textPrimary,
                                weight: AppTextWeight.semibold,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '# ${post.chat.title}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.footnote(c.textTertiary),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (_hasRenderableContent) ...[
                    const SizedBox(height: 12),
                    TopicPostContent(
                      clientId: clientId,
                      chatId: post.chat.id,
                      message: post.message,
                      text: text,
                      maxTextLines: 6,
                      textOverflow: TextOverflow.ellipsis,
                      textStyle: AppTextStyle.title(
                        c.textPrimary,
                      ).copyWith(height: 1.35),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            TopicPostActionBar(
              message: post.message,
              showDate: true,
              shareIconSize: 27,
              onLike: onLike,
              onComments: onComments,
              onShare: onShare,
            ),
          ],
        ),
      ),
    );
  }

  String get _displayText {
    final text = post.message.text.trim();
    if (text.startsWith('[') && text.endsWith(']')) return '';
    final localFile = AppStrings.t(AppStringKeys.channelsFileAttachment);
    final telegramFile = telegramText(AppStringKeys.channelsFileAttachment);
    if (post.message.document != null &&
        (text.startsWith(localFile) || text.startsWith(telegramFile))) {
      return '';
    }
    return text;
  }

  bool get _hasRenderableContent =>
      _displayText.isNotEmpty ||
      post.message.image != null ||
      post.message.document != null ||
      post.message.buttonRows.isNotEmpty;
}
