//
//  topic_chat_view.dart
//
//  Forum/topic chat surface. This is not the normal Telegram chat screen:
//  it presents a topic tab strip and post feed for chats that TDLib exposes as
//  view_as_topics.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:navo/components/scroll_under_chrome.dart';
import 'package:provider/provider.dart';

import '../components/auto_pagination_trigger.dart';
import '../tdlib/chat_search_cursor.dart';
import '../tdlib/forum_topic_pages.dart';
import '../app/navo_router.dart';
import '../chat/chat_members_view.dart';
import '../auth/account_store.dart';
import '../chat/anchored_transcript_viewport.dart';
import '../chat/chat_initial_surface.dart';
import '../chat/conversation_session_controller.dart';
import '../chat/conversation_history_repository.dart';
import '../chat/custom_emoji.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/drawer_controller.dart' as dc;
import 'package:navo/theme/glass_surface_style.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../l10n/app_localizations.dart';
import '../l10n/telegram_language_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/td_request_builders.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';
import 'forum_topic_browser_view.dart';
import 'topic_post_actions.dart';
import 'topic_post_content.dart';
import 'package:navo/components/navo_glass_components.dart';

class TopicChatView extends StatefulWidget {
  const TopicChatView({
    super.key,
    required this.chat,
    this.initialThreadId,
    this.initialMessageId,
    this.showBackButton = true,
    this.headerHeight = AppMetric.splitPaneHeaderHeight,
    this.headerColor,
    this.chatRouteBelow = false,
    this.onOpenChatView,
  });

  final ChatSummary chat;
  final int? initialThreadId;
  final int? initialMessageId;
  final bool showBackButton;
  final double headerHeight;
  final Color? headerColor;
  final bool chatRouteBelow;
  final VoidCallback? onOpenChatView;

  @override
  State<TopicChatView> createState() => _TopicChatViewState();
}

class _ForumTopic {
  const _ForumTopic({
    required this.id,
    required this.name,
    required this.lastMessage,
    required this.isPinned,
    required this.isMuted,
    required this.unreadCount,
    required this.iconCustomEmojiId,
    required this.iconColor,
  });

  final int id;
  final String name;
  final ChatMessage lastMessage;
  final bool isPinned;
  final bool isMuted;
  final int unreadCount;
  final int iconCustomEmojiId;
  final Color? iconColor;
}

class _TopicPost {
  const _TopicPost({required this.topic, required this.message});

  final _ForumTopic topic;
  final ChatMessage message;
}

class _TopicChatViewState extends State<TopicChatView> {
  final _session = ConversationSessionController();
  late final int _clientId = TdClient.shared.requestClientId;
  late final String _accountId =
      context.read<AccountStore>().activeSummary?.userId.toString() ??
      _clientId.toString();
  Future<Map<String, dynamic>> _query(Map<String, dynamic> request) async {
    if (!mounted || _clientId != TdClient.shared.requestClientId)
      throw StateError('Conversation cancelled');
    final result = await TdClient.shared.queryTo(
      request,
      _clientId,
      timeout:
          const {
            'getMessageProperties',
            'getMessageThread',
            'getForumTopics',
            'getForumTopic',
          }.contains(request['@type'])
          ? const Duration(seconds: 2)
          : const Duration(seconds: 45),
    );
    if (!mounted || _clientId != TdClient.shared.requestClientId)
      throw StateError('Conversation cancelled');
    return result;
  }

  final _history = ConversationHistoryRepository.shared;
  ConversationScope _scope(int? threadId) => ConversationScope(
    accountId: _accountId,
    clientId: _clientId,
    chatId: widget.chat.id,
    kind: ConversationKind.posts,
    topicId: threadId ?? 0,
  );
  final _topics = <_ForumTopic>[];
  final _topicMessages = <int, List<ChatMessage>>{};
  final _loadingThreads = <int>{};
  final _senderCache = <int, TopicPostSenderInfo>{};
  final _readingPositions = <int?, ConversationAnchor>{};
  Object? _loadError;
  int _requestVersion = 0;
  dc.TabBarVisibility? _tabBarVisibility;
  bool _loading = true;
  int? _selectedThreadId;
  int? _scrollTargetPostId;
  var _didScrollToInitial = false;

  @override
  void initState() {
    super.initState();
    _selectedThreadId = widget.initialThreadId;
    _session.changeScope(_scope(_selectedThreadId));
    _scrollTargetPostId = widget.initialMessageId;
    _loadTopics();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _retainTabBarSuppression();
    });
  }

  void _retainTabBarSuppression() {
    if (!mounted) return;
    dc.TabBarVisibility? tabBarVisibility;
    try {
      tabBarVisibility = context.read<dc.TabBarVisibility>();
    } on ProviderNotFoundException {
      tabBarVisibility = null;
    }
    if (identical(_tabBarVisibility, tabBarVisibility)) return;
    _tabBarVisibility?.releaseChatSuppression();
    _tabBarVisibility = tabBarVisibility;
    _tabBarVisibility?.retainChatSuppression();
  }

  @override
  void dispose() {
    _tabBarVisibility?.releaseChatSuppression();
    _session.dispose();
    super.dispose();
  }

  Future<void> _loadTopics() async {
    final requestVersion = ++_requestVersion;
    _session.retry();
    setState(() {
      _loading = true;
      _loadError = null;
    });
    try {
      final rawTopics = await readForumTopics(
        widget.chat.id,
        _query,
        () => mounted && requestVersion == _requestVersion,
      );
      if (!mounted || requestVersion != _requestVersion) return;
      final next = <_ForumTopic>[];
      for (final topic in rawTopics) {
        final info = topic.obj('info') ?? topic;
        final last = topic.obj('last_message');
        final message = last == null ? null : TDParse.message(last);
        if (message?.isService == true) continue;
        final id = _topicId(topic, info) ?? message?.id;
        if (id == null || id == 0) continue;
        next.add(
          _ForumTopic(
            id: id,
            name:
                info.str('name') ??
                topic.str('name') ??
                AppStringKeys.topicChatTopicTitle,
            lastMessage: message ?? _fallbackTopicMessage(id, info, topic),
            isPinned: topic.boolean('is_pinned') ?? false,
            isMuted:
                (topic.obj('notification_settings')?.integer('mute_for') ?? 0) >
                0,
            unreadCount: _topicUnreadCount(topic, info),
            iconCustomEmojiId: _topicCustomEmojiId(topic, info),
            iconColor: _topicIconColor(topic, info),
          ),
        );
      }
      next.sort((a, b) => b.lastMessage.date.compareTo(a.lastMessage.date));
      _topics
        ..clear()
        ..addAll(next);
      if (_selectedThreadId != null &&
          !_topics.any((topic) => topic.id == _selectedThreadId)) {
        _selectedThreadId = null;
      }
      await _loadVisibleThreads();
    } catch (error) {
      if (!mounted || requestVersion != _requestVersion) return;
      _loadError = error;
      _session.fail(_session.version, ConversationFailure.network);
      return;
    } finally {
      if (mounted && requestVersion == _requestVersion)
        setState(() => _loading = false);
    }
    if (!mounted || requestVersion != _requestVersion) return;
    await _scrollToInitialMessageIfNeeded();
    if (_session.phase == ConversationPhase.waitingData && _posts.isNotEmpty) {
      unawaited(
        _session.dispatch(
          ConversationIntent.unread,
          rowId: _posts.first.message.id,
        ),
      );
    }
  }

  /// The post feed uses the same staged target-window protocol as ChatView.
  Future<void> _scrollToInitialMessageIfNeeded() async {
    final target = widget.initialMessageId;
    if (target == null || _didScrollToInitial || !mounted) return;
    final requestVersion = _requestVersion;
    bool current() =>
        mounted &&
        requestVersion == _requestVersion &&
        _clientId == TdClient.shared.requestClientId;
    var index = _posts.indexWhere((post) => post.message.id == target);
    if (index < 0) {
      try {
        final metadata = await _history.fetch(_scope(_selectedThreadId), {
          '@type': 'getMessage',
          'chat_id': widget.chat.id,
          'message_id': target,
        }, isCurrent: current);
        if (!current()) return;
        if (!metadata.succeeded) {
          if (metadata.status == ConversationHistoryStatus.unavailable) {
            _didScrollToInitial = true;
            showToast(context, AppStringKeys.chatJumpToMessageFailed);
            return;
          }
          _loadError =
              metadata.error ?? StateError('Target metadata unavailable');
          _session.fail(_session.version, ConversationFailure.network);
          return;
        }
        final raw = metadata.response!;
        final topicId = raw.obj('topic_id');
        final threadId =
            topicId?.int64('forum_topic_id') ??
            raw.int64('message_thread_id') ??
            widget.initialThreadId ??
            _selectedThreadId ??
            0;
        if (threadId == 0) throw StateError('Target topic unknown');
        if (!_topics.any((topic) => topic.id == threadId)) {
          final topic = await _query({
            '@type': 'getForumTopic',
            'chat_id': widget.chat.id,
            'forum_topic_id': threadId,
          });
          if (!current()) return;
          final info = topic.obj('info') ?? topic;
          _topics.add(
            _ForumTopic(
              id: threadId,
              name: info.str('name') ?? AppStringKeys.topicChatTopicTitle,
              lastMessage:
                  TDParse.message(topic.obj('last_message') ?? raw) ??
                  _fallbackTopicMessage(threadId, info, topic),
              isPinned: topic.boolean('is_pinned') ?? false,
              isMuted:
                  (topic.obj('notification_settings')?.integer('mute_for') ??
                      0) >
                  0,
              unreadCount: _topicUnreadCount(topic, info),
              iconCustomEmojiId: _topicCustomEmojiId(topic, info),
              iconColor: _topicIconColor(topic, info),
            ),
          );
        }
        final result = await _history.targetWindow(
          _scope(threadId),
          messageId: target,
          historyRequest: (offset) => {
            '@type': 'getForumTopicHistory',
            'chat_id': widget.chat.id,
            'forum_topic_id': threadId,
            'from_message_id': target,
            'offset': offset,
            'limit': 100,
          },
          parsePage: (response) =>
              (response.objects('messages') ?? const <Map<String, dynamic>>[])
                  .map(TDParse.message)
                  .whereType<ChatMessage>()
                  .toList(),
          isCurrent: current,
        );
        if (!current()) return;
        if (result.window == null) {
          _loadError = result.error ?? StateError('Target window unavailable');
          _session.fail(
            _session.version,
            result.status == ConversationHistoryStatus.unavailable
                ? ConversationFailure.unavailable
                : ConversationFailure.network,
          );
          return;
        }
        _selectedThreadId = threadId;
        _session.changeScope(_scope(threadId));
        _topicMessages[threadId] = result.window!.messages
            .where((message) => !message.isService)
            .toList();
        index = _posts.indexWhere((post) => post.message.id == target);
      } catch (error) {
        if (!current()) return;
        _loadError = error;
        _session.fail(_session.version, ConversationFailure.network);
        return;
      }
    }
    if (!current() || index < 0) return;
    _didScrollToInitial = true;
    setState(() => _scrollTargetPostId = target);
    final landed = await _session.dispatch(
      ConversationIntent.message,
      rowId: target,
    );
    if (!current() || !landed) return;
    Future<void>.delayed(const Duration(milliseconds: 360), () {
      if (current() && _scrollTargetPostId == target)
        setState(() => _scrollTargetPostId = null);
    });
  }

  Future<void> _loadVisibleThreads() async {
    final selected = _selectedThreadId;
    final threads = selected == null
        ? _topics.take(12)
        : _topics.where((topic) => topic.id == selected);
    await Future.wait(threads.map(_loadThreadMessages));
  }

  Future<void> _loadThreadMessages(_ForumTopic topic) async {
    if (_topicMessages.containsKey(topic.id) ||
        _loadingThreads.contains(topic.id)) {
      return;
    }
    _loadingThreads.add(topic.id);
    try {
      final response = await _queryForumTopicHistory(
        topic.id,
        _selectedThreadId == null ? 6 : 40,
      );
      if (!mounted || _clientId != TdClient.shared.requestClientId) return;
      final messages =
          (response.objects('messages') ?? const <Map<String, dynamic>>[])
              .map(TDParse.message)
              .whereType<ChatMessage>()
              .where((message) => !message.isService)
              .where((message) => message.replyToMessageId == null)
              .toList()
            ..sort((a, b) => b.date.compareTo(a.date));
      _topicMessages[topic.id] = messages.isEmpty
          ? [topic.lastMessage]
          : messages;
      unawaited(_resolveSenders(_topicMessages[topic.id]!));
    } catch (_) {
      if (!mounted || _clientId != TdClient.shared.requestClientId) return;
      _topicMessages[topic.id] = [topic.lastMessage];
      unawaited(_resolveSenders(_topicMessages[topic.id]!));
    } finally {
      _loadingThreads.remove(topic.id);
      if (mounted) setState(() {});
    }
  }

  Future<Map<String, dynamic>> _queryForumTopicHistory(
    int forumTopicId,
    int limit,
  ) async {
    return _history.raw(_scope(forumTopicId), {
      '@type': 'getForumTopicHistory',
      'chat_id': widget.chat.id,
      'forum_topic_id': forumTopicId,
      'from_message_id': 0,
      'offset': 0,
      'limit': limit,
    });
  }

  void _selectTopic(int? threadId) {
    if (_selectedThreadId == threadId) return;
    final rows = _session.exposure?.rows;
    if (rows != null && rows.isNotEmpty)
      _readingPositions[_selectedThreadId] = rows.first;
    final requestVersion = ++_requestVersion;
    _session.changeScope(_scope(threadId));
    setState(() {
      _selectedThreadId = threadId;
      _loadError = null;
      _scrollTargetPostId = null;
    });
    unawaited(
      _loadVisibleThreads().then((_) {
        if (!mounted || requestVersion != _requestVersion || _posts.isEmpty)
          return;
        final anchor = _readingPositions[threadId];
        final restore =
            anchor != null &&
            _posts.any((post) => post.message.id == anchor.rowId);
        unawaited(
          _session.dispatch(
            restore ? ConversationIntent.restore : ConversationIntent.unread,
            rowId: restore ? anchor.rowId : _posts.first.message.id,
            offset: restore ? anchor.offset : 0,
          ),
        );
      }),
    );
  }

  int _topicUnreadCount(Map<String, dynamic> topic, Map<String, dynamic> info) {
    final count =
        topic.integer('unread_count') ??
        info.integer('unread_count') ??
        topic.integer('unread_mention_count') ??
        info.integer('unread_mention_count') ??
        0;
    return count < 0 ? 0 : count;
  }

  int? _topicId(Map<String, dynamic> topic, Map<String, dynamic> info) {
    return info.integer('forum_topic_id') ??
        topic.integer('forum_topic_id') ??
        info.int64('message_thread_id') ??
        topic.int64('message_thread_id');
  }

  ChatMessage _fallbackTopicMessage(
    int id,
    Map<String, dynamic> info,
    Map<String, dynamic> topic,
  ) {
    final created =
        info.integer('creation_date') ?? topic.integer('creation_date') ?? 0;
    return ChatMessage(
      id: id,
      text:
          info.str('name') ??
          topic.str('name') ??
          AppStrings.t(AppStringKeys.topicChatTopicTitle),
      date: created,
      isOutgoing: false,
      chatId: widget.chat.id,
    );
  }

  int _topicCustomEmojiId(
    Map<String, dynamic> topic,
    Map<String, dynamic> info,
  ) {
    return info.obj('icon')?.int64('custom_emoji_id') ??
        topic.obj('icon')?.int64('custom_emoji_id') ??
        info.int64('icon_custom_emoji_id') ??
        topic.int64('icon_custom_emoji_id') ??
        0;
  }

  Color? _topicIconColor(
    Map<String, dynamic> topic,
    Map<String, dynamic> info,
  ) {
    final raw =
        info.obj('icon')?.integer('color') ??
        topic.obj('icon')?.integer('color') ??
        info.integer('icon_color') ??
        topic.integer('icon_color');
    if (raw == null || raw == 0) return null;
    return Color(0xFF000000 | (raw & 0xFFFFFF));
  }

  List<_TopicPost> get _posts {
    final selected = _selectedThreadId;
    final posts = <_TopicPost>[];
    for (final topic in _topics) {
      if (selected != null && topic.id != selected) continue;
      final messages = _topicMessages[topic.id] ?? [topic.lastMessage];
      for (final message in messages) {
        posts.add(_TopicPost(topic: topic, message: message));
      }
    }
    posts.sort((a, b) => b.message.date.compareTo(a.message.date));
    return posts;
  }

  Future<void> _resolveSenders(List<ChatMessage> messages) async {
    for (final message in messages) {
      final id = message.senderId;
      if (id == null || _senderCache.containsKey(id)) continue;
      await loadTopicPostSender(id, cache: _senderCache);
    }
    if (mounted) setState(() {});
  }

  /// 回复入口：打开当前话题的线程聊天（标准输入框/引用回复/附件，
  /// 消息限定在该话题内）。未选中具体话题时打开话题列表。
  void _openSelectedTopicThread() {
    final threadId = _selectedThreadId;
    if (threadId == null) {
      NavoRouter.pushPage<void>(
        context,
        ForumTopicBrowserView(chats: const [], initialChat: widget.chat),
      );
      return;
    }
    NavoRouter.openChatById(
      context,
      chatId: widget.chat.id,
      title: _topicNameFor(threadId) ?? widget.chat.title,
      threadId: threadId,
    );
  }

  String? _topicNameFor(int threadId) {
    for (final topic in _topics) {
      if (topic.id == threadId) return topic.name;
    }
    return null;
  }

  void _openSearch() {
    NavoRouter.pushPage<void>(
      context,
      _TopicSearchView(chat: widget.chat, topics: _topics),
    );
  }

  void _openSettings() {
    _ForumTopic? currentTopic;
    final selected = _selectedThreadId;
    if (selected != null) {
      for (final topic in _topics) {
        if (topic.id == selected) {
          currentTopic = topic;
          break;
        }
      }
    }
    NavoRouter.pushPage<void>(
      context,
      _TopicChannelSettingsView(
        chat: widget.chat,
        currentTopic: currentTopic,
        topics: _topics,
        onOpenMessages: () {
          Navigator.of(context).pop();
          final topic = currentTopic;
          if (topic != null) _selectTopic(topic.id);
        },
        onTopicChanged: () async {
          _topicMessages.clear();
          await _loadTopics();
        },
      ),
    );
  }

  Future<void> _openChatView() async {
    if (!mounted) return;
    final onOpenChatView = widget.onOpenChatView;
    if (onOpenChatView != null) {
      onOpenChatView();
      return;
    }
    if (widget.chatRouteBelow) {
      Navigator.of(context).pop();
      return;
    }
    // 打开当前话题线程；未选中具体话题则打开话题列表。
    _openSelectedTopicThread();
  }

  void _openComments(_TopicPost post, TopicPostSenderInfo? sender) {
    TopicPostActions.openComments(
      context,
      chatId: widget.chat.id,
      message: post.message,
      forumTopicId: post.topic.id,
      loadSender: _loadSender,
      onSent: () {
        post.message.commentCount += 1;
        if (mounted) setState(() {});
      },
      peer: sender,
    );
  }

  Future<void> _sharePost(_TopicPost post) {
    return TopicPostActions.sharePost(
      context,
      chatId: widget.chat.id,
      messageId: post.message.id,
    );
  }

  Future<void> _addReaction(_TopicPost post, String emoji) {
    return TopicPostActions.toggleReaction(
      context,
      chatId: widget.chat.id,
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

  void _showReactionPicker(_TopicPost post) {
    TopicPostActions.showReactionPicker(
      context,
      chatId: widget.chat.id,
      messageId: post.message.id,
      onPick: (emoji) => _addReaction(post, emoji),
    );
  }

  Future<TopicPostSenderInfo?> _loadSender(int? id) {
    return loadTopicPostSender(id, cache: _senderCache);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ChatWallpaperLayer(
        child: NavoFixedChrome(
          bodyBackgroundColor: Colors.transparent,
          header: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _header(),
              if (_selectedThreadId == null &&
                  widget.chat.lastMessage.isNotEmpty)
                _pinnedLine(),
            ],
          ),
          body: ScrollUnderChrome(
            frostFooter: true,
            footer: _bottomComposer(),
            bodyBuilder: (_, insets) => _content(insets),
          ),
        ),
      ),
    );
  }

  Widget _header() {
    final c = context.colors;
    final top = MediaQuery.of(context).padding.top;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        pageHeaderBar(
          child: Padding(
            padding: EdgeInsets.only(top: top),
            child: SizedBox(
              height: widget.headerHeight,
              child: Row(
                children: [
                  if (widget.showBackButton)
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () {
                        // From group chat → topic mode: restore chat preference
                        // and pop back to ChatView. Otherwise leave the stack.
                        if (widget.chatRouteBelow ||
                            widget.onOpenChatView != null) {
                          unawaited(_openChatView());
                        } else {
                          Navigator.of(context).maybePop();
                        }
                      },
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppSpacing.sm,
                        ),
                        child: AppIcon(
                          HeroAppIcons.chevronLeft,
                          size: 24,
                          color: c.textPrimary,
                        ),
                      ),
                    )
                  else
                    const SizedBox(width: AppSpacing.sm),
                  PhotoAvatar(
                    title: widget.chat.title,
                    photo: widget.chat.photo,
                    size: 32,
                    square: true,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.chat.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.bodyLarge(
                            c.textPrimary,
                            weight: AppTextWeight.medium,
                          ),
                        ),
                        Text(
                          _topics.isEmpty
                              ? AppStrings.t(
                                  AppStringKeys.topicChatGroupChatTitle,
                                )
                              : AppStrings.t(
                                  AppStringKeys.topicChatTopicCount,
                                  {'value1': _topics.length},
                                ),
                          style: AppTextStyle.caption(c.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _openSearch,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: AppIcon(
                        HeroAppIcons.magnifyingGlass,
                        size: 25,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _openChatView,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: AppIcon(
                        HeroAppIcons.message,
                        size: 25,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xl),
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: _openSettings,
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: AppIcon(
                        HeroAppIcons.bars,
                        size: 25,
                        color: c.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.xl),
                ],
              ),
            ),
          ),
        ),
        _topicTabs(),
      ],
    );
  }

  Widget _topicTabs({bool inHeader = false}) {
    final c = context.colors;
    final visibleTopics = _topics.take(8).toList();
    return Container(
      height: inHeader ? 44 : 52,
      decoration: BoxDecoration(
        color: inHeader ? Colors.transparent : c.background,
        border: Border(bottom: BorderSide(color: c.divider, width: 0.5)),
      ),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        itemBuilder: (context, index) {
          final all = index == 0;
          final topic = all ? null : visibleTopics[index - 1];
          final id = topic?.id;
          final selected = id == _selectedThreadId;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => _selectTopic(id),
            child: SizedBox(
              height: inHeader ? 44 : 52,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _TopicTabIcon(topic: topic, selected: selected),
                      const SizedBox(width: 5),
                      Text(
                        all
                            ? AppStringKeys.topicChatAllFilter.l10n(context)
                            : topic!.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.body(
                          c.textPrimary,
                          weight: selected
                              ? AppTextWeight.semibold
                              : AppTextWeight.medium,
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: inHeader ? 7 : 9),
                  Container(
                    width: 38,
                    height: 4,
                    decoration: BoxDecoration(
                      color: selected
                          ? context.colors.action
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(4),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
        separatorBuilder: (_, _) => const SizedBox(width: 28),
        itemCount: visibleTopics.length + 1,
      ),
    );
  }

  Widget _pinnedLine() {
    final c = context.colors;
    return pageHeaderBar(
      child: SizedBox(
        height: 44,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
          child: Row(
            children: [
              Text(
                telegramText(AppStringKeys.topicChatPinnedPrefix),
                style: AppTextStyle.body(c.textSecondary),
              ),
              Expanded(
                child: Text(
                  widget.chat.lastMessage,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.body(c.textPrimary),
                ),
              ),
              Text(
                AppStringKeys.topicChatExpand.l10n(context),
                style: AppTextStyle.callout(c.textTertiary),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _content(EdgeInsets insets) {
    final posts = _posts;
    return ListenableBuilder(
      listenable: _session,
      builder: (context, _) => ChatInitialSurface(
        revealed: _session.hasReadableContent,
        status: _loadError != null || _session.phase == ConversationPhase.failed
            ? TextButton(
                onPressed: _loadTopics,
                child: Text(
                  AppStringKeys.chatInitialRequestRetry.l10n(context),
                ),
              )
            : _loading && !_session.hasReadableContent
            ? const CircularProgressIndicator()
            : posts.isEmpty
            ? Text(AppStringKeys.topicChatNoMoreContent.l10n(context))
            : null,
        child: AnchoredTranscriptViewport(
          session: _session,
          rowIds: [for (final post in posts) post.message.id],
          messageIds: (index) => [posts[index].message.id],
          contentInsets: insets,
          itemBuilder: (context, index) {
            final post = posts[index];
            return Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DecoratedBox(
                  decoration: BoxDecoration(
                    color: post.message.id == _scrollTargetPostId
                        ? Theme.of(
                            context,
                          ).colorScheme.primary.withValues(alpha: 0.08)
                        : Colors.transparent,
                  ),
                  child: _TopicPostRow(
                    chatId: widget.chat.id,
                    post: post,
                    sender: _senderCache[post.message.senderId],
                    onLike: () => _addReaction(post, '❤️'),
                    onPickReaction: () => _showReactionPicker(post),
                    onComments: () => _openComments(
                      post,
                      _senderCache[post.message.senderId],
                    ),
                    onShare: () => _sharePost(post),
                  ),
                ),
                if (index + 1 < posts.length)
                  const InsetDivider(leadingInset: 0),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _bottomComposer() {
    final c = context.colors;
    return SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 8, 14, 10),
        child: Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _openSelectedTopicThread,
                child: glassSurface(
                  semantic: GlassSemantic.control,
                  height: 46,
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  borderRadius: BorderRadius.circular(AppRadius.pill),
                  child: Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text(
                      AppStrings.t(AppStringKeys.topicChatAwaitingYourPost),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.body(c.textTertiary),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: _openSelectedTopicThread,
              child: AppIcon(
                HeroAppIcons.penToSquare,
                size: 26,
                color: context.colors.action,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TopicTabIcon extends StatelessWidget {
  const _TopicTabIcon({required this.topic, required this.selected});

  final _ForumTopic? topic;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final topic = this.topic;
    if (topic == null) {
      return AppIcon(
        HeroAppIcons.hashtag,
        size: 17,
        color: selected ? context.colors.action : c.textSecondary,
      );
    }
    if (topic.iconCustomEmojiId != 0) {
      return CustomEmojiView(id: topic.iconCustomEmojiId, size: 18);
    }
    return AppIcon(
      HeroAppIcons.solidMessage,
      size: 17,
      color:
          topic.iconColor ??
          (selected ? context.colors.action : c.textSecondary),
    );
  }
}

class _TopicPostRow extends StatelessWidget {
  const _TopicPostRow({
    required this.chatId,
    required this.post,
    required this.onLike,
    required this.onPickReaction,
    required this.onComments,
    required this.onShare,
    this.sender,
  });

  final int chatId;
  final _TopicPost post;
  final TopicPostSenderInfo? sender;
  final VoidCallback onLike;
  final VoidCallback onPickReaction;
  final VoidCallback onComments;
  final VoidCallback onShare;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final text = _displayText;
    final name = sender?.name.trim().isNotEmpty == true
        ? sender!.name.trim()
        : post.message.senderName ?? post.topic.name;
    return glassCard(
      enableBlur: false,
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 18, 14, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                PhotoAvatar(title: name, photo: sender?.photo, size: 48),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.body(
                          c.textPrimary,
                          weight: AppTextWeight.semibold,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        DateText.listLabel(post.message.date),
                        style: AppTextStyle.callout(c.textTertiary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            if (_hasRenderableContent) ...[
              const SizedBox(height: 14),
              TopicPostContent(
                chatId: chatId,
                message: post.message,
                text: text,
                textStyle: AppTextStyle.bodyLarge(
                  c.textPrimary,
                ).copyWith(height: 1.35),
                imageReactions: _ExtraReactions(message: post.message),
              ),
            ],
            const SizedBox(height: 13),
            TopicPostActionBar(
              message: post.message,
              likeIcon: HeroAppIcons.heart,
              likeCountMode: TopicPostLikeCountMode.likeReactionsOnly,
              onLike: onLike,
              onPickReaction: onPickReaction,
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
    if (post.message.document != null &&
        text.startsWith(AppStringKeys.channelsFileAttachment)) {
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

class _ExtraReactions extends StatelessWidget {
  const _ExtraReactions({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final extra = message.reactions
        .where(
          (reaction) => reaction.count > 0 && !isTopicLikeReaction(reaction),
        )
        .toList();
    if (extra.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final reaction in extra)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: c.searchFill,
                borderRadius: BorderRadius.circular(AppRadius.control),
              ),
              child: Text(
                '${reaction.emoji ?? '⭐'} ${reaction.count}',
                style: AppTextStyle.footnote(c.textPrimary),
              ),
            ),
        ],
      ),
    );
  }
}

class _TopicSearchView extends StatefulWidget {
  const _TopicSearchView({required this.chat, required this.topics});

  final ChatSummary chat;
  final List<_ForumTopic> topics;

  @override
  State<_TopicSearchView> createState() => _TopicSearchViewState();
}

class _TopicSearchViewState extends State<_TopicSearchView> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<ChatMessage> _results = const [];
  int _cursor = 0, _revision = 0;
  bool _failed = false;
  bool _loading = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _changed(String value) {
    setState(() {
      _revision++;
      _cursor = 0;
      _failed = false;
      _loading = false;
      _results = const [];
    });
    _debounce?.cancel();
    if (value.trim().isEmpty) {
      setState(() => _results = const []);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () => _run(value));
  }

  Future<void> _run(String query) async {
    if (_loading) return;
    final version = _revision;
    final from = _cursor;
    setState(() {
      _loading = true;
      _failed = false;
    });
    try {
      final response = await TdClient.shared.query({
        '@type': 'searchChatMessages',
        'chat_id': widget.chat.id,
        'query': query,
        'sender_id': null,
        'from_message_id': from,
        'offset': 0,
        'limit': 50,
        'filter': {'@type': 'searchMessagesFilterEmpty'},
      });
      final results =
          (response.objects('messages') ?? const <Map<String, dynamic>>[])
              .map(TDParse.message)
              .whereType<ChatMessage>()
              .where((message) => !message.isService)
              .toList();
      if (!mounted || version != _revision || query != _controller.text) return;
      setState(() {
        _cursor = chatSearchCursor(response, from, 50);
        _results = <int, ChatMessage>{
          for (final m in [..._results, ...results]) m.id: m,
        }.values.toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted && version == _revision)
        setState(() {
          _loading = false;
          _failed = true;
        });
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ChatWallpaperLayer(
        child: SafeArea(
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(8, 10, 14, 12),
                child: NavoActionRow(
                  children: [
                    NavoGlassIconButton(
                      icon: AppIcon(
                        HeroAppIcons.chevronLeft,
                        color: c.textPrimary,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                    Expanded(
                      child: Container(
                        height: 42,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: glassFieldFill(context),
                          borderRadius: BorderRadius.circular(AppRadius.small),
                        ),
                        child: TextField(
                          controller: _controller,
                          autofocus: true,
                          onChanged: _changed,
                          style: AppTextStyle.bodyLarge(c.textPrimary),
                          decoration: InputDecoration(
                            border: InputBorder.none,
                            icon: AppIcon(
                              HeroAppIcons.magnifyingGlass,
                              color: glassFieldHintColor(context),
                            ),
                            hintText: AppStrings.t(
                              AppStringKeys.topicChatSearch,
                            ),
                            hintStyle: TextStyle(
                              color: glassFieldHintColor(context),
                            ),
                            suffixIcon: _controller.text.isEmpty
                                ? null
                                : NavoGlassIconButton(
                                    icon: AppIcon(
                                      HeroAppIcons.solidCircleXmark,
                                      color: c.textTertiary,
                                    ),
                                    onPressed: () {
                                      _controller.clear();
                                      _changed('');
                                    },
                                  ),
                          ),
                        ),
                      ),
                    ),
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(
                        AppStringKeys.countryPickerCancel.l10n(context),
                        style: AppTextStyle.body(context.colors.action),
                      ),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 4, 18, 12),
                child: Row(
                  children: [
                    _filterPill(c, AppStringKeys.topicChatSelectSection),
                    const SizedBox(width: 10),
                    _filterPill(c, AppStringKeys.topicChatSelectTime),
                    const Spacer(),
                    Text(
                      AppStringKeys.topicChatMostRelevant.l10n(context),
                      style: AppTextStyle.body(c.textPrimary),
                    ),
                    const SizedBox(width: 3),
                    const AppIcon(HeroAppIcons.arrowsUpDown, size: 17),
                  ],
                ),
              ),
              Expanded(
                child: _loading && _results.isEmpty
                    ? const Center(child: CircularProgressIndicator())
                    : ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 18),
                        itemCount:
                            _results.length +
                            ((_cursor != 0 || _failed) ? 1 : 0),
                        separatorBuilder: (_, _) => Divider(color: c.divider),
                        itemBuilder: (context, index) =>
                            index == _results.length
                            ? AutoPaginationTrigger(
                                hasMore: _cursor != 0 || _failed,
                                loading: _loading,
                                failed: _failed,
                                pageKey: _cursor,
                                scopeKey: _revision,
                                onLoadMore: () => _run(_controller.text),
                                onRetry: () => _run(_controller.text),
                              )
                            : _SearchResultRow(message: _results[index]),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filterPill(AppColors c, String text) {
    return Container(
      height: 34,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        border: Border.all(color: c.divider),
        borderRadius: BorderRadius.circular(AppRadius.card),
      ),
      child: Row(
        children: [
          Text(text.l10n(context), style: AppTextStyle.callout(c.textPrimary)),
          const SizedBox(width: 6),
          AppIcon(HeroAppIcons.chevronDown, size: 14, color: c.textPrimary),
        ],
      ),
    );
  }
}

class _SearchResultRow extends StatelessWidget {
  const _SearchResultRow({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final name = message.senderName ?? AppStringKeys.topicChatUsers;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          PhotoAvatar(title: name, photo: message.senderPhoto, size: 38),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: AppTextStyle.body(
                    c.textPrimary,
                    weight: AppTextWeight.semibold,
                  ),
                ),
                const SizedBox(height: 8),
                if (message.text.trim().isNotEmpty)
                  Text(
                    message.text,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.body(
                      c.textPrimary,
                    ).copyWith(height: 1.35),
                  ),
                if (message.image != null) ...[
                  const SizedBox(height: 8),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(AppRadius.small),
                    child: SizedBox(
                      width: 160,
                      height: 92,
                      child: TDImage(photo: message.image, cornerRadius: 6),
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Row(
                  children: [
                    Text(
                      DateText.listLabel(message.date),
                      style: AppTextStyle.footnote(c.textTertiary),
                    ),
                    const Spacer(),
                    Text(
                      AppStrings.t(AppStringKeys.topicChatLikeCommentSummary, {
                        'value1': message.reactions.fold<int>(
                          0,
                          (sum, item) => sum + item.count,
                        ),
                        'value2': message.commentCount,
                      }),
                      style: AppTextStyle.footnote(c.textTertiary),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _TopicMemberInfo {
  const _TopicMemberInfo({required this.name, this.photo});

  final String name;
  final TdFileRef? photo;
}

class _TopicChannelSettingsView extends StatefulWidget {
  const _TopicChannelSettingsView({
    required this.chat,
    required this.currentTopic,
    required this.topics,
    required this.onOpenMessages,
    required this.onTopicChanged,
  });

  final ChatSummary chat;
  final _ForumTopic? currentTopic;
  final List<_ForumTopic> topics;
  final VoidCallback onOpenMessages;
  final Future<void> Function() onTopicChanged;

  @override
  State<_TopicChannelSettingsView> createState() =>
      _TopicChannelSettingsViewState();
}

class _TopicChannelSettingsViewState extends State<_TopicChannelSettingsView> {
  final _members = <_TopicMemberInfo>[];
  int _memberCount = 0;
  bool _loadingMembers = true;
  late bool _topicPinned = widget.currentTopic?.isPinned ?? false;
  late bool _topicMuted = widget.currentTopic?.isMuted ?? false;

  _ForumTopic? get _topic => widget.currentTopic;

  @override
  void initState() {
    super.initState();
    _loadMembers();
  }

  Future<void> _loadMembers() async {
    try {
      final chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': widget.chat.id,
      });
      final type = chat.obj('type');
      List<Map<String, dynamic>> raw = [];
      if (type?.type == 'chatTypeBasicGroup') {
        final gid = type?.int64('basic_group_id');
        if (gid != null) {
          final full = await TdClient.shared.query({
            '@type': 'getBasicGroupFullInfo',
            'basic_group_id': gid,
          });
          raw = full.objects('members') ?? const <Map<String, dynamic>>[];
          _memberCount = raw.length;
        }
      } else if (type?.type == 'chatTypeSupergroup') {
        final sgid = type?.int64('supergroup_id');
        if (sgid != null) {
          try {
            final full = await TdClient.shared.query({
              '@type': 'getSupergroupFullInfo',
              'supergroup_id': sgid,
            });
            _memberCount = full.integer('member_count') ?? _memberCount;
          } catch (_) {}
          final result = await TdClient.shared.query({
            '@type': 'getSupergroupMembers',
            'supergroup_id': sgid,
            'filter': {'@type': 'supergroupMembersFilterRecent'},
            'offset': 0,
            'limit': 30,
          });
          // Preview only — do not use total_count (channel enumerable cap ~200).
          raw = result.objects('members') ?? const <Map<String, dynamic>>[];
        }
      }
      await _resolveMembers(raw);
    } catch (_) {
      _memberCount = _members.length;
    } finally {
      if (mounted) setState(() => _loadingMembers = false);
    }
  }

  Future<void> _resolveMembers(List<Map<String, dynamic>> raw) async {
    final result = <_TopicMemberInfo>[];
    for (final entry in raw.take(12)) {
      final memberId = entry.obj('member_id');
      if (memberId?.type != 'messageSenderUser') continue;
      final uid = memberId?.int64('user_id');
      if (uid == null) continue;
      try {
        final user = await TdClient.shared.query({
          '@type': 'getUser',
          'user_id': uid,
        });
        result.add(
          _TopicMemberInfo(
            name: TDParse.userName(user),
            photo: TDParse.smallPhoto(user.obj('profile_photo')),
          ),
        );
        if (mounted) {
          setState(() {
            _members
              ..clear()
              ..addAll(result);
          });
        }
      } catch (_) {}
    }
  }

  void _openMembers() {
    NavoRouter.pushPage<void>(
      context,
      ChatMembersView(chatId: widget.chat.id, title: widget.chat.title),
    );
  }

  Future<void> _setTopicPinned(bool value) async {
    final topic = _topic;
    if (topic == null) return;
    setState(() => _topicPinned = value);
    try {
      await TdClient.shared.query({
        '@type': 'toggleForumTopicIsPinned',
        'chat_id': widget.chat.id,
        'forum_topic_id': topic.id,
        'is_pinned': value,
      });
      await widget.onTopicChanged();
    } catch (e) {
      if (!mounted) return;
      setState(() => _topicPinned = !value);
      showToast(
        context,
        _tdActionError(AppStringKeys.topicChatSetPinnedFailed, e),
      );
    }
  }

  Future<void> _setTopicMuted(bool value) async {
    final topic = _topic;
    if (topic == null) return;
    setState(() => _topicMuted = value);
    try {
      final currentTopic = await TdClient.shared.query({
        '@type': 'getForumTopic',
        'chat_id': widget.chat.id,
        'forum_topic_id': topic.id,
      });
      final next = TdRequestBuilders.notificationSettingsWithMute(
        currentTopic.obj('notification_settings') ?? const {},
        muted: value,
      );
      await TdClient.shared.query({
        '@type': 'setForumTopicNotificationSettings',
        'chat_id': widget.chat.id,
        'forum_topic_id': topic.id,
        'notification_settings': next,
      });
      await widget.onTopicChanged();
    } catch (e) {
      if (!mounted) return;
      setState(() => _topicMuted = !value);
      showToast(context, _tdActionError(AppStringKeys.topicChatMuteFailed, e));
    }
  }

  String _tdActionError(String fallback, Object error) {
    if (error is TdError && error.message.trim().isNotEmpty) {
      return '$fallback：${error.message.trim()}';
    }
    final text = error.toString().trim();
    return text.isEmpty ? fallback : '$fallback：$text';
  }

  Future<void> _exitTopic() async {
    final topic = _topic;
    if (topic == null) return;
    final ok = await confirmDialog(
      context,
      title: AppStringKeys.topicChatLeaveChannel,
      message: AppStrings.t(AppStringKeys.topicChatLeaveChannelConfirm, {
        'value1': topic.name,
      }),
      confirmText: AppStringKeys.topicChatLeave,
      destructive: true,
    );
    if (!ok) return;
    try {
      await TdClient.shared.query({
        '@type': 'deleteForumTopic',
        'chat_id': widget.chat.id,
        'forum_topic_id': topic.id,
      });
      await widget.onTopicChanged();
      if (mounted) Navigator.of(context).pop();
    } catch (_) {
      if (mounted) {
        showToast(context, AppStringKeys.topicChatLeaveChannelFailed);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final topic = _topic;
    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ChatWallpaperLayer(
        child: SafeArea(
          child: Column(
            children: [
              SizedBox(
                height: 58,
                child: NavoActionRow(
                  children: [
                    NavoGlassIconButton(
                      onPressed: () => Navigator.of(context).pop(),
                      icon: AppIcon(
                        HeroAppIcons.chevronLeft,
                        color: c.textPrimary,
                      ),
                    ),
                    Expanded(
                      child: Text(
                        AppStrings.t(
                          AppStringKeys.topicChatChannelSettings,
                        ).l10n(context),
                        textAlign: TextAlign.center,
                        style: AppTextStyle.title(
                          c.textPrimary,
                          weight: AppTextWeight.semibold,
                        ),
                      ),
                    ),
                    NavoGlassIconButton(
                      onPressed: () {},
                      icon: AppIcon(HeroAppIcons.share, color: c.textPrimary),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(18, 18, 18, 28),
                  children: [
                    Row(
                      children: [
                        PhotoAvatar(
                          title: widget.chat.title,
                          photo: widget.chat.photo,
                          size: 72,
                          square: true,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.chat.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.bodyLarge(
                                  c.textPrimary,
                                  weight: AppTextWeight.semibold,
                                ).copyWith(fontSize: 18),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                AppStrings.t(
                                  AppStringKeys.topicChatChannelNumber,
                                  {'value1': widget.chat.id.abs()},
                                ).l10n(context),
                                style: AppTextStyle.callout(c.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        AppIcon(
                          HeroAppIcons.qrcode,
                          size: 26,
                          color: c.textPrimary,
                        ),
                      ],
                    ),
                    const SizedBox(height: 22),
                    SettingsCard.rows(
                      children: [
                        SettingsRow(
                          title: AppStrings.t(
                            AppStringKeys.topicChatChannelMembers,
                          ),
                          value: _loadingMembers
                              ? AppStrings.t(AppStringKeys.topicChatLoading)
                              : AppStrings.t(
                                  AppStringKeys.topicChatMemberCount,
                                  {'value1': _memberCount},
                                ),
                          onTap: _openMembers,
                        ),
                        _memberStrip(c),
                      ],
                    ),
                    const SizedBox(height: 16),
                    const SettingsCard.rows(
                      children: [
                        SettingsRow(
                          title: AppStringKeys.topicChatMyProfile,
                          value: 'ieb',
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    SettingsCard.rows(
                      children: [
                        SettingsRow(
                          title: AppStrings.t(
                            AppStringKeys.topicChatChannelMessages,
                          ),
                          value:
                              topic?.name ??
                              AppStrings.t(AppStringKeys.topicChatAllTopics),
                          onTap: widget.onOpenMessages,
                        ),
                        SettingsSwitchRow(
                          title: AppStrings.t(AppStringKeys.topicChatPinToggle),
                          value: _topicPinned,
                          onChanged: topic == null
                              ? (_) {}
                              : (value) => unawaited(_setTopicPinned(value)),
                        ),
                        SettingsSwitchRow(
                          title: AppStrings.t(
                            AppStringKeys.topicChatMuteMessagesToggle,
                          ),
                          value: _topicMuted,
                          onChanged: topic == null
                              ? (_) {}
                              : (value) => unawaited(_setTopicMuted(value)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    if (topic != null)
                      SettingsCard(
                        children: [
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: _exitTopic,
                            child: Center(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  vertical: 16,
                                ),
                                child: Text(
                                  AppStrings.t(
                                    AppStringKeys.topicChatLeaveChannel,
                                  ).l10n(context),
                                  style: AppTextStyle.bodyLarge(
                                    context.colors.danger,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _memberStrip(AppColors c) {
    final people = _members.take(4).toList();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      child: Row(
        children: [
          for (final person in people) ...[
            Expanded(
              child: Column(
                children: [
                  PhotoAvatar(
                    title: person.name,
                    photo: person.photo,
                    size: 42,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    person.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.caption(c.textSecondary),
                  ),
                ],
              ),
            ),
          ],
          Expanded(
            child: Column(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.searchFill,
                    shape: BoxShape.circle,
                  ),
                  child: AppIcon(HeroAppIcons.plus, color: c.textSecondary),
                ),
                const SizedBox(height: 6),
                Text(
                  AppStringKeys.topicChatInvite.l10n(context),
                  style: AppTextStyle.caption(c.textSecondary),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
