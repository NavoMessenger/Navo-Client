//
//  forum_topic_browser_view.dart
//
//  Topic browser for forum chats opened from the main chat list: the left rail
//  lists topic chats, the right side lists topics for the selected chat with
//  search, creation, context menus and pagination. State lives in
//  ForumTopicController so thread headers and this list stay in sync.
//

import 'dart:async';
import 'package:navo/theme/glass_surface_style.dart';

import 'package:flutter/material.dart';
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:provider/provider.dart';

import '../app/navo_router.dart';
import '../chat/custom_emoji.dart';
import '../components/navo_feedback.dart';
import '../components/search_field.dart';
import '../components/app_icons.dart';
import '../components/navo_glass_components.dart';
import '../components/desktop.dart';
import '../components/photo_avatar.dart';
import '../components/toast.dart';
import '../components/ui_components.dart';
import '../components/auto_pagination_trigger.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';
import '../theme/date_text.dart';
import 'forum_topic_actions.dart';
import 'forum_topic_controller.dart';
import 'forum_topic_edit_sheet.dart';

class ForumTopicBrowserView extends StatefulWidget {
  const ForumTopicBrowserView({
    super.key,
    required this.chats,
    required this.initialChat,
  });

  final List<ChatSummary> chats;
  final ChatSummary initialChat;

  @override
  State<ForumTopicBrowserView> createState() => _ForumTopicBrowserViewState();
}

class _ForumTopicBrowserViewState extends State<ForumTopicBrowserView> {
  final _searchController = TextEditingController();
  final _scrollController = ScrollController();
  late ChatSummary _selectedChat = widget.initialChat;

  List<ChatSummary> get _chats {
    final byId = <int, ChatSummary>{};
    for (final chat in [widget.initialChat, ...widget.chats]) {
      byId[chat.id] = chat;
    }
    return byId.values.toList()..sort((a, b) => b.date.compareTo(a.date));
  }

  @override
  void initState() {
    super.initState();
    _scrollController.addListener(_onScroll);
    final controller = ForumTopicController.shared;
    unawaited(controller.load(_selectedChat.id));
    unawaited(controller.ensurePermissions(_selectedChat.id));
  }

  @override
  void dispose() {
    if (_searchController.text.isNotEmpty) {
      unawaited(ForumTopicController.shared.search(_selectedChat.id, ''));
    }
    _searchController.dispose();
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients) return;
    if (ForumTopicController.shared.loadMoreFailed(_selectedChat.id)) return;
    final position = _scrollController.position;
    if (position.pixels >= position.maxScrollExtent - 240) {
      unawaited(ForumTopicController.shared.loadMore(_selectedChat.id));
    }
  }

  void _selectChat(ChatSummary chat) {
    if (_selectedChat.id == chat.id) return;
    if (!chat.isForum) {
      NavoRouter.openChatById(
        context,
        chatId: chat.id,
        title: chat.title,
        seedMessage: chat.lastChatMessage,
        chat: chat,
        replace: true,
      );
      return;
    }
    if (_searchController.text.isNotEmpty) {
      unawaited(ForumTopicController.shared.search(_selectedChat.id, ''));
    }
    setState(() {
      _selectedChat = chat;
      _searchController.clear();
    });
    final controller = ForumTopicController.shared;
    unawaited(controller.load(chat.id));
    unawaited(controller.ensurePermissions(chat.id));
  }

  void _openTopic(ForumTopicItem topic) {
    // 官方交互：点话题进入该话题的线程聊天（标准输入框/引用回复/附件，
    // 消息限定在该话题内）。
    NavoRouter.openChatById(
      context,
      chatId: _selectedChat.id,
      title: topic.name,
      threadId: topic.id,
    );
  }

  void _showMenu(ForumTopicItem topic, Rect? anchor) {
    final controller = ForumTopicController.shared;
    unawaited(
      showForumTopicMenu(
        context,
        anchor: anchor,
        chatId: _selectedChat.id,
        topic: topic,
        canManage: controller.canManageTopic(_selectedChat.id, topic),
        canEditOwn: controller.isTopicCreator(_selectedChat.id, topic),
        onChanged: () {},
      ),
    );
  }

  void _createTopic() {
    unawaited(showForumTopicEditSheet(context, chatId: _selectedChat.id));
  }

  Future<void> _toggleViewAsMessages() async {
    final ok = await ForumTopicController.shared.setViewAsTopics(
      _selectedChat.id,
      false,
    );
    if (!mounted) return;
    if (ok) {
      unawaited(Navigator.of(context).maybePop());
    } else {
      showToast(context, AppStringKeys.forumTopicModeSwitchFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final controller = context.watch<ForumTopicController>();
    final chatId = _selectedChat.id;
    final split = splitForumTopics(
      controller.topicsOf(chatId),
      canManage: controller.canManageTopics(chatId),
    );
    final topics = split.visible
        .where((t) => !(t.isGeneral && t.isHidden))
        .toList();
    final hidden = split.hidden;
    final loading = controller.isLoading(chatId) && topics.isEmpty;
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: NavoFixedChrome(
          header: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              NavHeader(
                title: _selectedChat.title,
                onBack: () => Navigator.of(context).maybePop(),
              ),
              _searchRow(c, controller),
            ],
          ),
          body: Row(
            children: [
              _chatRail(c),
              Expanded(
                child: loading
                    ? const Center(child: NavoBusyIndicator())
                    : topics.isEmpty && hidden.isEmpty
                    ? _empty(c, controller)
                    : ListView(
                        controller: _scrollController,
                        padding: EdgeInsets.only(
                          bottom: MediaQuery.paddingOf(context).bottom,
                        ),
                        children: [
                          for (var i = 0; i < topics.length; i++) ...[
                            if (i > 0) const InsetDivider(leadingInset: 58),
                            _TopicBrowserRow(
                              chatId: chatId,
                              topic: topics[i],
                              onTap: () => _openTopic(topics[i]),
                              onMenu: (anchor) => _showMenu(topics[i], anchor),
                            ),
                          ],
                          if (hidden.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Padding(
                              padding: const EdgeInsets.fromLTRB(16, 2, 16, 6),
                              child: Text(
                                AppStrings.t(
                                  AppStringKeys.forumTopicHiddenTopics,
                                ),
                                style: AppTextStyle.footnote(
                                  c.textSecondary,
                                  weight: AppTextWeight.medium,
                                ),
                              ),
                            ),
                            for (final topic in hidden) ...[
                              const InsetDivider(leadingInset: 58),
                              _TopicBrowserRow(
                                chatId: chatId,
                                topic: topic,
                                onTap: () => _openTopic(topic),
                                onMenu: (anchor) => _showMenu(topic, anchor),
                              ),
                            ],
                          ],
                          if (controller.canLoadMore(chatId) ||
                              controller.isLoadingMore(chatId) ||
                              controller.loadMoreFailed(chatId))
                            AutoPaginationTrigger(
                              hasMore: controller.canLoadMore(chatId),
                              loading: controller.isLoadingMore(chatId),
                              failed: controller.loadMoreFailed(chatId),
                              pageKey: controller.paginationKey(chatId),
                              scopeKey: chatId,
                              onLoadMore: () => controller.loadMore(chatId),
                              onRetry: () =>
                                  unawaited(controller.loadMore(chatId)),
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

  Widget _searchRow(AppColors c, ForumTopicController controller) {
    final chatId = _selectedChat.id;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 6, 8, 8),
      child: Row(
        children: [
          Expanded(
            child: NavoSearchField(
              controller: _searchController,
              placeholder: AppStrings.t(AppStringKeys.topicChatSearch),
              autocorrect: true,
              textInputAction: TextInputAction.done,
              showClearButton: false,
              onChanged: (value) => unawaited(controller.search(chatId, value)),
            ),
          ),
          if (controller.canCreateTopics(chatId)) ...[
            const SizedBox(width: 4),
            DesktopClickable(
              onTap: _createTopic,
              tooltip: AppStrings.t(AppStringKeys.forumTopicCreateTitle),
              borderRadius: BorderRadius.circular(AppRadius.small),
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: AppIcon(
                  HeroAppIcons.plus,
                  size: 22,
                  color: c.textPrimary,
                ),
              ),
            ),
          ],
          DesktopClickable(
            onTap: () => unawaited(_toggleViewAsMessages()),
            tooltip: AppStrings.t(AppStringKeys.forumTopicViewAsMessages),
            borderRadius: BorderRadius.circular(AppRadius.small),
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: AppIcon(
                HeroAppIcons.message,
                size: 20,
                color: c.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _empty(AppColors c, ForumTopicController controller) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            AppStrings.t(AppStringKeys.forumTopicEmpty),
            style: AppTextStyle.body(c.textSecondary),
          ),
          if (controller.canCreateTopics(_selectedChat.id)) ...[
            const SizedBox(height: 12),
            NavoGlassButton(
              prominent: true,
              onPressed: _createTopic,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const AppIcon(HeroAppIcons.plus, size: 18),
                  const SizedBox(width: 8),
                  Text(AppStrings.t(AppStringKeys.forumTopicCreateTitle)),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _chatRail(AppColors c) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final hairline = isDark
        ? Colors.white.withValues(alpha: 0.08)
        : Colors.black.withValues(alpha: 0.06);
    return Container(
      width: 72,
      decoration: BoxDecoration(
        color: surfaceFill(context),
        border: Border(
          right: BorderSide(color: hairline, width: AppMetric.divider),
        ),
      ),
      child: ListView.builder(
        padding: const EdgeInsets.symmetric(vertical: 10),
        itemCount: _chats.length,
        itemBuilder: (_, index) {
          final chat = _chats[index];
          final selected = chat.id == _selectedChat.id;
          return _ForumChatRailItem(
            chat: chat,
            selected: selected,
            onTap: () => _selectChat(chat),
          );
        },
      ),
    );
  }
}

class _ForumChatRailItem extends StatelessWidget {
  const _ForumChatRailItem({
    required this.chat,
    required this.selected,
    required this.onTap,
  });

  final ChatSummary chat;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return Tooltip(
      message: chat.title,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: SizedBox(
          width: 72,
          height: 66,
          child: Stack(
            alignment: Alignment.center,
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: 0,
                top: 18,
                bottom: 18,
                child: AnimatedContainer(
                  duration: AppMotion.duration(
                    context,
                    const Duration(milliseconds: 180),
                  ),
                  width: 4,
                  decoration: BoxDecoration(
                    color: selected
                        ? context.colors.action
                        : Colors.transparent,
                    borderRadius: const BorderRadius.horizontal(
                      right: Radius.circular(4),
                    ),
                  ),
                ),
              ),
              AnimatedScale(
                duration: AppMotion.duration(
                  context,
                  const Duration(milliseconds: 180),
                ),
                scale: selected ? 1.06 : 1,
                child: PhotoAvatar(
                  title: chat.title,
                  photo: chat.photo,
                  size: 46,
                  square: chat.usesSquareAvatar,
                ),
              ),
              if (chat.unreadCount > 0)
                Positioned(
                  right: 7,
                  bottom: 6,
                  child: UnreadBadge(
                    count: chat.unreadCount,
                    muted: chat.isMuted,
                  ),
                ),
              if (chat.isMarkedUnread && chat.unreadCount <= 0)
                const Positioned(
                  right: 12,
                  bottom: 10,
                  child: RedDot(size: AppMetric.unreadDot),
                ),
              Positioned(
                bottom: 0,
                child: Container(
                  width: selected ? 18 : 0,
                  height: 3,
                  decoration: BoxDecoration(
                    color: selected
                        ? context.colors.action
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ),
              ),
              Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: selected
                        ? Border.all(color: c.divider.withValues(alpha: 0.18))
                        : null,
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

class _TopicBrowserRow extends StatelessWidget {
  const _TopicBrowserRow({
    required this.chatId,
    required this.topic,
    required this.onTap,
    required this.onMenu,
  });

  final int chatId;
  final ForumTopicItem topic;
  final VoidCallback onTap;
  final ValueChanged<Rect?> onMenu;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final message = topic.lastMessage;
    final preview = message?.text.trim() ?? '';
    final sender = message?.senderName?.trim();
    final secondLine = [
      if (sender != null && sender.isNotEmpty) sender,
      if (preview.isNotEmpty) preview,
    ].join(' · ');
    final hasUnread =
        topic.unreadCount > 0 ||
        ForumTopicController.shared.isLocallyUnread(chatId, topic.id);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: () => onMenu(null),
      onSecondaryTapDown: isDesktopPlatform
          ? (details) => onMenu(
              Rect.fromLTWH(
                details.globalPosition.dx,
                details.globalPosition.dy,
                0,
                0,
              ),
            )
          : null,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        child: Row(
          children: [
            _TopicEmojiIcon(topic: topic),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      if (topic.isPinned) ...[
                        AppIcon(
                          HeroAppIcons.star,
                          size: 13,
                          color: c.textTertiary,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Expanded(
                        child: Text(
                          topic.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.body(
                            c.textPrimary,
                            weight: AppTextWeight.semibold,
                          ),
                        ),
                      ),
                      if (message != null)
                        Text(
                          DateText.listLabel(message.date),
                          style: AppTextStyle.caption(c.textTertiary),
                        ),
                      if (topic.unreadMentionCount > 0) ...[
                        const SizedBox(width: 8),
                        Text(
                          '@${topic.unreadMentionCount}',
                          style: AppTextStyle.caption(c.textPrimary),
                        ),
                      ],
                      if (topic.unreadReactionCount > 0) ...[
                        const SizedBox(width: 8),
                        Text(
                          '♡${topic.unreadReactionCount}',
                          style: AppTextStyle.caption(c.textPrimary),
                        ),
                      ],
                      if (hasUnread) ...[
                        const SizedBox(width: 8),
                        UnreadBadge(
                          count: topic.unreadCount,
                          muted: topic.isMuted,
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    secondLine.isEmpty
                        ? AppStrings.t(AppStringKeys.topicChatTopicTitle)
                        : secondLine,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.footnote(
                      c.textSecondary,
                    ).copyWith(height: 1.15),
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

class _TopicEmojiIcon extends StatelessWidget {
  const _TopicEmojiIcon({required this.topic});

  final ForumTopicItem topic;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final color = topic.iconColor == 0
        ? null
        : Color(0xFF000000 | (topic.iconColor & 0xFFFFFF));
    final bg = (color ?? AppTheme.avatarColor(topic.name)).withValues(
      alpha: Theme.of(context).brightness == Brightness.dark ? 0.32 : 0.16,
    );
    final fg = color ?? context.colors.action;
    return Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: topic.iconCustomEmojiId != 0
          ? CustomEmojiView(id: topic.iconCustomEmojiId, size: 24)
          : AppIcon(
              HeroAppIcons.hashtag,
              size: 20,
              color: topic.isMuted ? c.textTertiary : fg,
            ),
    );
  }
}
