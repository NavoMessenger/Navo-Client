//
//  archived_chats_view.dart
//
//  Official-style Archive: chats in chatListArchive folded behind a single
//  entry. GroupAssistantRow is the collapsed row in the 消息 list; tapping it
//  pushes ArchivedChatsView. Port of the Swift `ArchivedChatsView`.
//

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:provider/provider.dart';

import '../app/branch_motion.dart';
import '../app/navo_router.dart';
import '../chat/message_delete_options_sheet.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/desktop.dart';
import '../components/navo_glass_components.dart';
import '../components/ui_components.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/chat_wallpaper.dart';

import '../theme/glass_surface_style.dart';
import '../theme/theme_controller.dart';
import 'chat_list_context_menu.dart';
import 'chat_list_page_footer.dart';
import 'chat_list_view_model.dart';
import 'chat_row_view.dart';

class GroupAssistantRow extends StatelessWidget {
  const GroupAssistantRow({
    super.key,
    required this.archived,
    this.onClearUnread,
  });
  final List<ChatSummary> archived;
  final VoidCallback? onClearUnread;

  static bool get touchLayout =>
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;

  static double height(ThemeController theme) =>
      theme.archiveCollapsed ? (touchLayout ? 48.0 : 36.0) : theme.rowHeight;

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final c = context.colors;
    final title = AppStrings.t(AppStringKeys.archiveTitle);
    if (theme.archiveCollapsed) {
      return Container(
        height: height(theme),
        margin: const EdgeInsets.symmetric(horizontal: 10),
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: c.divider),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              AppIcon(
                HeroAppIcons.archiveBox,
                size: 18,
                color: c.textSecondary,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.body(c.textSecondary),
                ),
              ),
              AppIcon(
                HeroAppIcons.next(context),
                size: 14,
                color: c.textSecondary,
              ),
            ],
          ),
        ),
      );
    }
    final unread = archived.fold<int>(0, (sum, chat) => sum + chat.unreadCount);
    return Container(
      height: height(theme),
      color: c.background,
      padding: const EdgeInsets.symmetric(horizontal: AppSpacing.xl),
      child: Row(
        children: [
          Container(
            width: theme.avatarSize,
            height: theme.avatarSize,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: c.action, shape: BoxShape.circle),
            child: AppIcon(
              HeroAppIcons.archiveBox,
              size: theme.scaled(24),
              color: c.onAction,
            ),
          ),
          const SizedBox(width: AppSpacing.lg),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.bodyLarge(
                    c.textPrimary,
                    weight: AppTextWeight.medium,
                  ),
                ),
                const SizedBox(height: AppSpacing.xs),
                Flexible(
                  child: Text(
                    archived.take(8).map((chat) => chat.title).join(', '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.body(c.textSecondary),
                  ),
                ),
              ],
            ),
          ),
          if (unread > 0) ...[
            const SizedBox(width: AppSpacing.md),
            UnreadBadge(count: unread, muted: true, onClear: onClearUnread),
          ],
        ],
      ),
    );
  }
}

class ArchivedChatsView extends StatefulWidget {
  const ArchivedChatsView({
    super.key,
    required this.chats,
    this.model,
    this.onClearUnread,
    this.onOpenChat,
    this.showBackButton = true,
    this.onBack,
  });
  final List<ChatSummary> chats;
  final ChatListViewModel? model;
  final ValueChanged<ChatSummary>? onClearUnread;
  final ValueChanged<ChatSummary>? onOpenChat;

  /// Hide when opened in desktop split detail (sidebar stays visible).
  final bool showBackButton;

  /// When set (e.g. bottom-tab tools chrome), used instead of [Navigator.maybePop].
  final VoidCallback? onBack;

  @override
  State<ArchivedChatsView> createState() => _ArchivedChatsViewState();
}

class _ArchivedChatsViewState extends State<ArchivedChatsView> {
  final _hostKey = GlobalKey();
  _ArchiveContextMenu? _menu;

  /// Prefer live [ChatListViewModel.archived] so unarchive removes the row
  /// immediately; [widget.chats] is only a fallback when no model is passed.
  List<ChatSummary> _chats(ThemeController theme) {
    final chats = widget.model?.archived ?? widget.chats;
    if (!theme.hideDeletedAccounts) return chats;
    return chats.where((chat) => !chat.peerIsDeleted).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final model = widget.model;
    if (model == null) return _buildScaffold(context);
    return ListenableBuilder(
      listenable: model,
      builder: (context, _) => _buildScaffold(context),
    );
  }

  Widget _buildScaffold(BuildContext context) {
    final theme = context.watch<ThemeController>();
    final chats = _chats(theme);
    return Scaffold(
      backgroundColor: opaqueSurfaceColor(context),
      body: ChatWallpaperLayer(
        child: Stack(
          key: _hostKey,
          children: [
            NavoFixedChrome(
              header: NavHeader(
                title: AppStrings.t(AppStringKeys.archivedChatsGroupAssistant),
                automaticallyImplyBack: widget.showBackButton,
                onBack: widget.showBackButton
                    ? (widget.onBack ?? () => Navigator.of(context).maybePop())
                    : null,
              ),
              body: ListView.builder(
                padding: EdgeInsets.only(
                  bottom: MediaQuery.paddingOf(context).bottom,
                ),
                itemCount: chats.length + (widget.model == null ? 0 : 1),
                itemBuilder: (context, i) {
                  if (i == chats.length) {
                    return ChatListPageFooter(
                      model: widget.model!,
                      archiveOnly: true,
                    );
                  }
                  final chat = chats[i];
                  final isLast = i == chats.length - 1;
                  final inset = chatListDividerLeadingInset(
                    context.watch<ThemeController>().avatarSize,
                  );
                  final row = BranchRow(
                    index: i,
                    child: DesktopClickable.row(
                      onTap: () {
                        final open = widget.onOpenChat;
                        if (open != null) {
                          open(chat);
                          return;
                        }
                        NavoRouter.openChatById(
                          context,
                          chatId: chat.id,
                          title: chat.isSavedMessages
                              ? AppStrings.t(AppStringKeys.savedMessagesTitle)
                              : chat.title,
                        );
                      },
                      onSecondaryTapDown: (details) =>
                          _showMenu(chat, details.globalPosition),
                      onLongPressStart: (details) =>
                          _showMenu(chat, details.globalPosition),
                      child: Row(
                        children: [
                          Expanded(
                            child: ChatRowView(
                              chat: chat,
                              archived: true,
                              onClearUnread: () =>
                                  widget.onClearUnread?.call(chat),
                            ),
                          ),
                          if (widget.model case final model?)
                            NavoGlassIconButton.compact(
                              tooltip: AppStrings.t(
                                AppStringKeys.chatListUnarchive,
                              ),
                              icon: const AppIcon(HeroAppIcons.inbox, size: 18),
                              onPressed: () =>
                                  unawaited(model.setArchived(chat, false)),
                            ),
                        ],
                      ),
                    ),
                  );
                  if (isLast) return row;
                  return Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      row,
                      InsetDivider(leadingInset: inset),
                    ],
                  );
                },
              ),
            ),
            if (_menu != null) _menuOverlay(),
          ],
        ),
      ),
    );
  }

  void _showMenu(ChatSummary chat, Offset globalPosition) {
    final model = widget.model;
    if (model == null) return;
    setState(() {
      _menu = _ArchiveContextMenu(
        chat: chat,
        position: globalPosition,
        entries: _entries(chat, model),
      );
    });
  }

  List<ChatContextMenuEntry> _entries(
    ChatSummary chat,
    ChatListViewModel model,
  ) {
    final hasUnread = chat.unreadCount > 0 || chat.isMarkedUnread;
    return [
      ChatContextMenuEntry.action(
        title: chat.isPinned
            ? AppStringKeys.chatListUnpin
            : AppStringKeys.chatInfoPin,
        icon: HeroAppIcons.thumbtack,
        onTap: () => model.togglePin(chat, archived: true),
      ),
      if (chat.isMuted)
        ChatContextMenuEntry.action(
          title: AppStringKeys.chatUnmute,
          icon: HeroAppIcons.bell,
          onTap: () => unawaited(model.setMutedFor(chat, 0)),
        )
      else
        const ChatContextMenuEntry.action(
          id: 'mute',
          title: AppStringKeys.chatListMute,
          icon: HeroAppIcons.bellSlash,
          hasSubmenu: true,
        ),
      ChatContextMenuEntry.action(
        title: hasUnread
            ? AppStringKeys.chatListMarkRead
            : AppStringKeys.chatListMarkUnread,
        icon: HeroAppIcons.message,
        onTap: () => hasUnread ? model.markRead(chat) : model.markUnread(chat),
      ),
      const ChatContextMenuEntry.divider(),
      ChatContextMenuEntry.action(
        title: AppStringKeys.chatListUnarchive,
        icon: HeroAppIcons.inbox,
        onTap: () => unawaited(model.setArchived(chat, false)),
      ),
      const ChatContextMenuEntry.divider(),
      ChatContextMenuEntry.action(
        title: AppStringKeys.chatInfoClearHistory,
        icon: HeroAppIcons.circleXmark,
        onTap: () => unawaited(_confirmClear(chat, model)),
      ),
      if (!chat.isSavedMessages)
        ChatContextMenuEntry.action(
          title: switch (chat.kind) {
            ChatKind.group => AppStringKeys.chatInfoLeaveGroup,
            ChatKind.channel => AppStringKeys.topicChatLeaveChannel,
            _ => AppStringKeys.chatListDeleteChat,
          },
          icon: HeroAppIcons.trash,
          destructive: true,
          onTap: () => unawaited(_confirmDelete(chat, model)),
        ),
    ];
  }

  List<ChatContextMenuEntry> _submenu(
    ChatSummary chat,
    ChatListViewModel model,
    ChatContextMenuEntry entry,
  ) {
    if (entry.id != 'mute') return const [];
    return [
      ChatContextMenuEntry.action(
        title: AppStringKeys.chatListMuteFor1Hour,
        icon: HeroAppIcons.clock,
        onTap: () => unawaited(model.setMutedFor(chat, 3600)),
      ),
      ChatContextMenuEntry.action(
        title: AppStringKeys.chatListMuteFor8Hours,
        icon: HeroAppIcons.clock,
        onTap: () => unawaited(model.setMutedFor(chat, 8 * 3600)),
      ),
      ChatContextMenuEntry.action(
        title: AppStringKeys.chatListMuteFor2Days,
        icon: HeroAppIcons.clock,
        onTap: () => unawaited(model.setMutedFor(chat, 2 * 24 * 3600)),
      ),
      ChatContextMenuEntry.action(
        title: AppStringKeys.chatListMuteForever,
        icon: HeroAppIcons.bellSlash,
        onTap: () => unawaited(model.setMutedFor(chat, 2147483647)),
      ),
    ];
  }

  Widget _menuOverlay() {
    final menu = _menu!;
    final model = widget.model;
    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final hostBox =
              _hostKey.currentContext?.findRenderObject() as RenderBox?;
          final local = hostBox != null && hostBox.attached
              ? hostBox.globalToLocal(menu.position)
              : menu.position;
          return ChatListContextMenuOverlay(
            position: local,
            entries: menu.entries,
            onDismiss: () => setState(() => _menu = null),
            submenuBuilder: model == null
                ? null
                : (entry) => _submenu(menu.chat, model, entry),
          );
        },
      ),
    );
  }

  Future<void> _confirmClear(ChatSummary chat, ChatListViewModel model) async {
    final revoke = await showClearHistoryConfirm(
      context,
      canRevokeForBoth: canRevokeChatHistoryForBoth(chat),
    );
    if (revoke == null || !mounted) return;
    await model.clearHistory(chat, revoke: revoke);
  }

  Future<void> _confirmDelete(ChatSummary chat, ChatListViewModel model) async {
    final isGroup = chat.kind == ChatKind.group;
    final isChannel = chat.kind == ChatKind.channel;
    final ok = await confirmDialog(
      context,
      title: isChannel
          ? AppStringKeys.topicChatLeaveChannel
          : isGroup
          ? AppStringKeys.chatInfoLeaveGroup
          : AppStringKeys.chatListDeleteChatQuestion,
      message: isChannel || isGroup
          ? AppStrings.t(
              AppStringKeys.chatListLeaveAndDeleteGroupConfirmation,
              {'value1': chat.title},
            )
          : AppStrings.t(AppStringKeys.chatInfoClearHistoryDescription),
      confirmText: isChannel
          ? AppStringKeys.topicChatLeaveChannel
          : isGroup
          ? AppStringKeys.chatInfoLeaveGroup
          : AppStringKeys.chatListDeleteChat,
      destructive: true,
    );
    if (!ok || !mounted) return;
    if (isGroup || isChannel) {
      await model.leaveAndDeleteChat(chat);
    } else {
      await model.deleteChat(chat);
    }
  }
}

class _ArchiveContextMenu {
  const _ArchiveContextMenu({
    required this.chat,
    required this.position,
    required this.entries,
  });
  final ChatSummary chat;
  final Offset position;
  final List<ChatContextMenuEntry> entries;
}
