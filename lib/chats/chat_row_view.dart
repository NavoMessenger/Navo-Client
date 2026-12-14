//
//  chat_row_view.dart
//
//  Reusable chat-list row: avatar with the unread count badged on its top-right
//  corner; title + preview; and a right column holding the timestamp (top) and
//  the mute bell at the row's bottom-right. Port of the Swift `ChatRowView`.
//

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:provider/provider.dart';

import '../chat/message_delivery_ticks.dart';
import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../components/entity_name_line.dart';
import '../components/photo_avatar.dart';
import '../components/ui_components.dart';
import '../miniapp/mini_app_launcher.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/date_text.dart';
import '../theme/theme_controller.dart';
import 'chat_list_perf.dart';
import 'chat_list_view_model.dart';

/// Outer horizontal margin on [ChatRowView] (used by divider inset math).
const double kChatRowHorizontalMargin = 8;

/// Leading inset for [InsetDivider] under chat-list rows:
/// row margin + padding + avatar + gap.
double chatListDividerLeadingInset(double avatarSize) =>
    kChatRowHorizontalMargin + AppSpacing.lg + avatarSize + AppSpacing.lg;

/// Same as [chatListDividerLeadingInset] without the row outer margin
/// (e.g. contact rows inside [SettingsCard]).
double contactListDividerLeadingInset(double avatarSize) =>
    AppSpacing.lg + avatarSize + AppSpacing.lg;

const List<Color> _telegramAccentColors = [
  Color(0xFFCC5049),
  Color(0xFFD67722),
  Color(0xFF955CDB),
  Color(0xFF40A920),
  Color(0xFF309EBA),
  Color(0xFF368AD1),
  Color(0xFFC7508B),
];

class ChatRowView extends StatefulWidget {
  const ChatRowView({
    super.key,
    required this.chat,
    this.archived = false,
    this.selected = false,
    this.menuSelected = false,
    this.listPinned,
    this.onClearUnread,
    this.onJoinSponsored,
  });
  final ChatSummary chat;
  final bool archived;
  final bool selected;

  /// 长按弹出上下文菜单时高亮该行，明确菜单对应的条目。
  final bool menuSelected;

  /// Pin state for the active list (main / folder). Null → use [chat.isPinned].
  final bool? listPinned;
  final VoidCallback? onClearUnread;

  /// One-tap join for MTProxy-sponsored channels (stops row open).
  final VoidCallback? onJoinSponsored;

  @override
  State<ChatRowView> createState() => _ChatRowViewState();
}

class _ChatRowViewState extends State<ChatRowView> {
  bool _hovered = false;
  Timer? _hoverIntent;
  bool get _pinned => widget.listPinned ?? widget.chat.isPinned;

  void _enterHover() {
    _hoverIntent?.cancel();
    if (!_pinned) {
      if (!_hovered) setState(() => _hovered = true);
      return;
    }
    // Sweeping through pinned rows should not flash every white card.
    _hoverIntent = Timer(const Duration(milliseconds: 140), () {
      if (mounted && !_hovered) setState(() => _hovered = true);
    });
  }

  void _exitHover() {
    _hoverIntent?.cancel();
    _hoverIntent = null;
    if (_hovered) setState(() => _hovered = false);
  }

  @override
  void didUpdateWidget(covariant ChatRowView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.chat.id != widget.chat.id ||
        (oldWidget.listPinned ?? oldWidget.chat.isPinned) != _pinned) {
      _hoverIntent?.cancel();
      _hovered = false;
    }
  }

  ChatListViewModel? _model;
  Widget? _cachedBody;
  int _cacheSignature = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 行级实时更新依赖 ChatListViewModel（主列表/归档提供）；搜索等快照
    // 场景不提供该 Provider，行仍按传入的 chat 快照渲染，不抛异常。
    final model = context.read<ChatListViewModel?>();
    if (!identical(model, _model)) {
      _model?.removeListener(_onModel);
      _model = model;
      model?.addListener(_onModel);
    }
  }

  @override
  void dispose() {
    _hoverIntent?.cancel();
    _model?.removeListener(_onModel);
    super.dispose();
  }

  void _onModel() {
    final model = _model;
    if (model == null || !mounted) return;
    // 重排由有稳定Key的列表处理；只有本行显示内容变化才使行失效。
    if (model.lastChangedChatIds.contains(widget.chat.id)) {
      setState(() {});
    }
  }

  int _signature() {
    final theme = context.watch<ThemeController>();
    return Object.hash(
      widget.chat.id,
      widget.archived,
      widget.selected,
      widget.menuSelected,
      widget.listPinned,
      _hovered,
      MediaQuery.disableAnimationsOf(context),
      theme.rowHeight,
      theme.showPremiumNameColors,
      theme.glassStrengthFactor,
      Theme.of(context).brightness,
      AppTheme.brand.toARGB32(),
      identityHashCode(context.colors),
      _model?.chatVersion(widget.chat.id) ?? 0,
    );
  }

  @override
  Widget build(BuildContext context) {
    final signature = _signature();
    final cached = _cachedBody;
    if (cached != null && signature == _cacheSignature) {
      // 未变化：直接复用上次构建的子树实例，Flutter 跳过整行重建。
      return cached;
    }
    ChatListPerf.recordRowBuild();
    final body = _buildRow(context);
    _cachedBody = body;
    _cacheSignature = signature;
    return body;
  }

  Widget _buildRow(BuildContext context) {
    // 行数据以模型最新实例为准：per-chat 更新不重建列表体，行收到自己的
    // 变更通知后从这里取到最新 ChatSummary。
    final chat = _model?.chatById(widget.chat.id) ?? widget.chat;
    final pinned = widget.listPinned ?? chat.isPinned;
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final rowHeight = theme.rowHeight;
    final sponsored = chat.isMtprotoProxySponsored;
    final premiumNameColor =
        !chat.isSavedMessages &&
            theme.showPremiumNameColors &&
            chat.peerIsPremium &&
            !chat.peerIsDeleted
        ? Color.alphaBlend(
            _accentColor(chat.peerAccentColorId).withValues(alpha: 0.38),
            c.textPrimary,
          )
        : c.textPrimary;
    final titleColor = chat.peerIsDeleted ? c.textTertiary : premiumNameColor;
    final title = chat.isSavedMessages
        ? AppStringKeys.savedMessagesTitle.l10n(context)
        : chat.peerIsDeleted
        ? AppStringKeys.deletedAccountName.l10n(context)
        : chat.title;
    Color background;
    if (widget.selected) {
      background = Color.alphaBlend(c.selectedRow, surfaceFill(context));
    } else if (widget.menuSelected) {
      background = Color.alphaBlend(
        c.selectedRow.withValues(alpha: 0.55),
        surfaceFill(context),
      );
    } else if (_hovered) {
      background = pinned
          ? Color.alphaBlend(
              c.hover.withValues(alpha: c.hover.a * 0.35),
              surfaceFill(context),
            )
          : c.hover;
    } else if (pinned) {
      background = surfaceFill(context);
    } else {
      background = Colors.transparent;
    }
    return MouseRegion(
      onEnter: (_) => _enterHover(),
      onExit: (_) => _exitHover(),
      child: AnimatedContainer(
        // No outgoing fade: only the currently hovered row retains feedback.
        duration: AppMotion.reduced(context) || (pinned && !_hovered)
            ? Duration.zero
            : pinned
            ? const Duration(milliseconds: 100)
            : AppDuration.instant,
        height: rowHeight,
        margin: const EdgeInsets.symmetric(
          horizontal: kChatRowHorizontalMargin,
        ),
        padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
        decoration: BoxDecoration(
          color: background,
          borderRadius: DesktopRowStyle.borderRadius,
          border: (widget.selected || widget.menuSelected)
              ? Border.all(
                  color: widget.selected
                      ? c.linkBlue.withValues(
                          alpha: MediaQuery.highContrastOf(context) ? 1 : .48,
                        )
                      : surfaceBorder(context),
                  width: widget.selected ? 1.5 : AppMetric.divider,
                  strokeAlign: BorderSide.strokeAlignOutside,
                )
              : null,
        ),
        child: Row(
          children: [
            _avatar(context, chat),
            const SizedBox(width: AppSpacing.lg),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: EntityNameLine(
                          name: title,
                          nameStyle:
                              AppTextStyle.body(
                                titleColor,
                                weight: chat.isSavedMessages
                                    ? AppTextWeight.semibold
                                    : AppTextWeight.medium,
                              ).copyWith(
                                fontStyle: chat.peerIsDeleted
                                    ? FontStyle.italic
                                    : FontStyle.normal,
                              ),
                          isPremium:
                              !chat.isSavedMessages &&
                              chat.peerIsPremium &&
                              !chat.peerIsDeleted,
                          emojiStatusId: chat.peerEmojiStatusId,
                          isVerified: chat.isVerified && !chat.isSavedMessages,
                          isScam: chat.isScam && !chat.isSavedMessages,
                          isFake: chat.isFake && !chat.isSavedMessages,
                          brandEmojiId: chat.isSavedMessages
                              ? 0
                              : chat.brandEmojiId,
                          showEmojiStatus:
                              context
                                  .watch<ThemeController>()
                                  .showPremiumEmojiStatus &&
                              !chat.isSavedMessages &&
                              !chat.peerIsDeleted,
                          badgeSize: 14,
                          emojiStatusSize: 18,
                          animateEmojiStatus: true,
                          emojiStatusIsGift: chat.peerEmojiStatusIsCollectible,
                          trailing: chat.kind == ChatKind.secret
                              ? Padding(
                                  padding: const EdgeInsets.only(
                                    left: AppSpacing.xs,
                                  ),
                                  child: AppIcon(
                                    HeroAppIcons.lock,
                                    size: AppIconSize.sm,
                                    color: c.textTertiary,
                                  ),
                                )
                              : null,
                        ),
                      ),
                      if (sponsored) ...[
                        const SizedBox(width: AppSpacing.xs),
                        Flexible(
                          child: Text(
                            AppStringKeys.chatListProxySponsor.l10n(context),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.caption(c.textTertiary),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: AppSpacing.xs),
                  if (chat.draftText.trim().isNotEmpty)
                    ChatPreviewText(message: chat.draftText, draft: true)
                  else
                    Row(
                      children: [
                        if (chat.showsLastOutgoingTicks) ...[
                          MessageDeliveryTicks(
                            color: c.textTertiary,
                            isSending: chat.lastChatMessage?.isSending ?? false,
                            isFailed: chat.lastChatMessage?.isFailed ?? false,
                            isRead: chat.lastOutgoingIsRead,
                            size: 12,
                          ),
                          const SizedBox(width: 4),
                        ],
                        Expanded(
                          child: ChatPreviewText(
                            sender: chat.lastSender,
                            message: chat.displayLastMessage,
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            if (chat.peerHasMainWebApp && !sponsored) ...[
              _miniAppOpenChip(context),
              const SizedBox(width: AppSpacing.sm),
            ],
            _rightColumn(context, chat),
          ],
        ),
      ),
    );
  }

  Widget _miniAppOpenChip(BuildContext context) {
    final chat = widget.chat;
    final botUserId = chat.peerUserId;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: botUserId == null || botUserId <= 0
            ? null
            : () {
                unawaited(
                  openMiniAppMainWebApp(
                    context,
                    botUserId: botUserId,
                    chatId: chat.id,
                    title: chat.title,
                  ),
                );
              },
        hoverColor: Colors.transparent,
        highlightColor: Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.pill),
        child: Ink(
          decoration: BoxDecoration(
            color: AppTheme.brand.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(AppRadius.pill),
            border: Border.all(
              color: AppTheme.brand.withValues(alpha: 0.35),
              width: AppMetric.divider,
            ),
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs + 1,
            ),
            child: Text(
              AppStringKeys.miniAppOpen.l10n(context),
              style: AppTextStyle.caption(
                AppTheme.brand,
                weight: AppTextWeight.semibold,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Color _accentColor(int id) {
    if (id >= 0 && id < _telegramAccentColors.length) {
      return _telegramAccentColors[id];
    }
    return AppTheme.brand;
  }

  Widget _avatar(BuildContext context, ChatSummary chat) {
    final theme = context.watch<ThemeController>();
    final circleGroups = theme.circularGroupAvatars;
    final avatarSize = theme.avatarSize;
    final avatar = chat.isSavedMessages
        ? _SavedMessagesAvatar(size: avatarSize)
        : PhotoAvatar(
            title: chat.title,
            photo: chat.photo,
            size: avatarSize,
            square: chat.usesSquareAvatar && !circleGroups,
          );
    if (!chat.isMtprotoProxySponsored) return avatar;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: AppTheme.brand.withValues(alpha: 0.36),
          width: 1.5,
        ),
      ),
      child: avatar,
    );
  }

  Widget _rightColumn(BuildContext context, ChatSummary chat) {
    final pinned = widget.listPinned ?? chat.isPinned;
    final c = context.colors;
    final rowHeight = context.watch<ThemeController>().rowHeight;
    if (chat.isMtprotoProxySponsored) {
      return _sponsoredJoinChip(context, rowHeight);
    }
    final badges = _statusBadges(context, chat, pinned);
    // Tight vertical budget under text scale: keep time on top / badges at
    // bottom, and scale the badge stack down instead of overflowing.
    return SizedBox(
      height: rowHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpacing.md),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Flexible(
              child: Text(
                DateText.listLabel(chat.date),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.clip,
                style: AppTextStyle.caption(c.textTertiary),
              ),
            ),
            Expanded(
              child: Align(
                alignment: Alignment.bottomRight,
                child: badges.isEmpty
                    ? const SizedBox.shrink()
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.bottomRight,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: badges,
                        ),
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<Widget> _statusBadges(
    BuildContext context,
    ChatSummary chat,
    bool pinned,
  ) {
    final muted = widget.archived || chat.isMuted;
    final tertiary = context.colors.textTertiary;
    final badges = <Widget>[];
    void addBadge(Widget badge) {
      if (badges.isNotEmpty) badges.add(const SizedBox(height: 2));
      badges.add(badge);
    }

    if (chat.unreadMentionCount > 0) {
      addBadge(
        UnreadBadge(
          count: chat.unreadMentionCount,
          mention: true,
          muted: muted,
          onClear: widget.onClearUnread,
        ),
      );
    }
    if (chat.unreadReactionCount > 0) {
      addBadge(
        UnreadBadge(
          count: chat.unreadReactionCount,
          reaction: true,
          muted: muted,
          onClear: widget.onClearUnread,
        ),
      );
    }
    if (chat.unreadCount > 0) {
      addBadge(
        UnreadBadge(
          count: chat.unreadCount,
          muted: muted,
          onClear: widget.onClearUnread,
        ),
      );
    } else if (badges.isEmpty) {
      if (chat.isMarkedUnread) {
        badges.add(
          Padding(
            padding: const EdgeInsets.only(right: 3),
            child: RedDot(size: AppMetric.unreadDot, muted: muted),
          ),
        );
      } else if (chat.isMuted) {
        badges.add(
          AppIcon(
            HeroAppIcons.bellSlash,
            size: AppIconSize.sm,
            color: tertiary,
          ),
        );
      } else if (pinned) {
        badges.add(
          Transform.rotate(
            angle: 0.785, // 45°
            child: AppIcon(
              HeroAppIcons.thumbtack,
              size: AppIconSize.xs,
              color: tertiary,
            ),
          ),
        );
      }
    }
    return badges;
  }

  Widget _sponsoredJoinChip(BuildContext context, double rowHeight) {
    final onJoin = widget.onJoinSponsored;
    return SizedBox(
      height: rowHeight,
      child: Center(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onJoin,
            hoverColor: Colors.transparent,
            highlightColor: Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.pill),
            child: Ink(
              decoration: BoxDecoration(
                color: AppTheme.brand,
                borderRadius: BorderRadius.circular(AppRadius.pill),
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.xl,
                  vertical: AppSpacing.sm,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppIcon(
                      HeroAppIcons.plus,
                      size: AppIconSize.xs,
                      color: AppTheme.brandForeground,
                    ),
                    const SizedBox(width: AppSpacing.xs),
                    Text(
                      AppStringKeys.chatListProxySponsorJoin.l10n(context),
                      style: AppTextStyle.caption(
                        AppTheme.brandForeground,
                        weight: AppTextWeight.semibold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Official-style bookmark avatar for Saved Messages / 收藏夹.
class _SavedMessagesAvatar extends StatelessWidget {
  const _SavedMessagesAvatar({required this.size});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: AppTheme.brand, shape: BoxShape.circle),
      alignment: Alignment.center,
      child: AppIcon(
        HeroAppIcons.thumbtack,
        size: size * 0.46,
        color: AppTheme.brandForeground,
      ),
    );
  }
}
