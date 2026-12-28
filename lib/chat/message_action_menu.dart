//
//  message_action_menu.dart
//
//  The rounded HUD menu shown when a message bubble is long-pressed. A grid of
//  context actions (复制 / 引用 / 转发 / 收藏 / 删除, plus 存表情 for stickers).
//  Icon/label colors follow the theme so light frosted glass stays readable.
//  Port of the Swift `MessageActionMenu`.
//

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:provider/provider.dart';

import '../chat_tools/tools_store.dart' show ToolFlags;
import '../components/app_icons.dart';
import '../components/desktop.dart';
import '../l10n/telegram_language_controller.dart';
import '../settings/translation_controller.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';

enum MessageAction {
  retrySend(HeroAppIcons.paperPlane, 'mediaTaskRetry'),
  copy(HeroAppIcons.file, AppStringKeys.messageActionCopy),
  selectText(HeroAppIcons.font, AppStringKeys.messageActionSelectText),
  readTime(HeroAppIcons.clock, AppStringKeys.privateReadTime),
  copyLink(HeroAppIcons.link, AppStringKeys.messageActionCopyLink),
  edit(HeroAppIcons.pen, AppStringKeys.messageActionEdit),
  translate(HeroAppIcons.language, AppStringKeys.messageActionTranslate),
  aiDraft(HeroAppIcons.wandMagicSparkles, AppStringKeys.messageActionAiDraft),
  reply(HeroAppIcons.quoteLeft, AppStringKeys.messageActionQuote),
  repeat(HeroAppIcons.rotate, AppStringKeys.messageActionRepeat),
  replies(HeroAppIcons.comments, AppStringKeys.messageActionReplies),
  forward(HeroAppIcons.share, AppStringKeys.messageActionForward),
  report(HeroAppIcons.triangleExclamation, AppStringKeys.messageActionReport),
  block(HeroAppIcons.ban, AppStringKeys.messageActionBlock),
  playMuted(HeroAppIcons.volumeXmark, AppStringKeys.messageActionPlayMuted),
  addToPlaylist(HeroAppIcons.music, AppStringKeys.musicPlayerAddToPlaylist),
  multiSelect(HeroAppIcons.circleCheck, AppStringKeys.messageActionMultiSelect),
  pinTodo(HeroAppIcons.thumbtack, AppStringKeys.messageActionSetTodo),
  unpinTodo(HeroAppIcons.thumbtack, AppStringKeys.messageActionUnsetTodo),
  organize(HeroAppIcons.tableCells, 'toolOrganize'),
  remember(HeroAppIcons.thumbtack, 'toolRemember'),
  readLater(HeroAppIcons.clock, AppStringKeys.readLaterAction),
  save(HeroAppIcons.thumbtack, AppStringKeys.messageActionFavorite),
  saveToDevice(
    HeroAppIcons.download,
    AppStringKeys.downloadManagerSaveToDevice,
  ),
  saveSticker(HeroAppIcons.circlePlus, AppStringKeys.imageEditAdd),
  viewStickerSet(HeroAppIcons.tableCells, AppStringKeys.messageActionSticker),
  delete(HeroAppIcons.trash, AppStringKeys.chatDelete);

  const MessageAction(this.glyph, this.label);
  final AppIconData glyph;
  final String label;

  bool get isDestructive =>
      this == MessageAction.delete ||
      this == MessageAction.report ||
      this == MessageAction.block;
}

enum MessageActionSource { normal, video }

/// The capability snapshot returned by TDLib's `getMessageProperties`.
///
/// Keeping this separate from [ChatMessage] is intentional: the properties
/// are context-sensitive and can change with membership/admin rights without
/// requiring every transcript item to be rebuilt.
class MessageActionPermissions {
  const MessageActionPermissions({
    this.canCopy = true,
    this.canReadTime = false,
    this.canGetLink = true,
    this.canEdit = true,
    this.canReply = true,
    this.canOpenReplies = true,
    this.canForward = true,
    this.canPin = true,
    this.canSave = true,
    this.canDelete = true,
    this.canReport = false,
  });

  final bool canCopy;
  final bool canReadTime;
  final bool canGetLink;
  final bool canEdit;
  final bool canReply;
  final bool canOpenReplies;
  final bool canForward;
  final bool canPin;
  final bool canSave;
  final bool canDelete;
  final bool canReport;

  MessageActionPermissions forChat({
    required bool protected,
    required bool secret,
    required bool saved,
    required bool canReplyHere,
  }) => copyWith(
    canCopy: canCopy && !protected,
    canForward: canForward && !protected && !secret,
    canReply: canReply && canReplyHere,
    canSave: canSave && !protected,
    canGetLink: canGetLink && !secret && !saved,
    canReport: canReport && !secret && !saved,
  );

  MessageActionPermissions copyWith({
    bool? canCopy,
    bool? canReadTime,
    bool? canGetLink,
    bool? canEdit,
    bool? canReply,
    bool? canOpenReplies,
    bool? canForward,
    bool? canPin,
    bool? canSave,
    bool? canDelete,
    bool? canReport,
  }) {
    return MessageActionPermissions(
      canCopy: canCopy ?? this.canCopy,
      canReadTime: canReadTime ?? this.canReadTime,
      canGetLink: canGetLink ?? this.canGetLink,
      canEdit: canEdit ?? this.canEdit,
      canReply: canReply ?? this.canReply,
      canOpenReplies: canOpenReplies ?? this.canOpenReplies,
      canForward: canForward ?? this.canForward,
      canPin: canPin ?? this.canPin,
      canSave: canSave ?? this.canSave,
      canDelete: canDelete ?? this.canDelete,
      canReport: canReport ?? this.canReport,
    );
  }
}

class MessageActionMenu extends StatelessWidget {
  const MessageActionMenu({
    super.key,
    required this.message,
    required this.isPinned,
    required this.onSelect,
    this.source = MessageActionSource.normal,
    this.allowEdit,
    this.permissions = const MessageActionPermissions(),
    this.canPinMessages = true,
    this.showCommentActions = false,
    this.showCopyLink = false,
    this.maxWidth = double.infinity,
    this.selectedText,
    this.hasSelectableText = false,
    this.aiDraftEnabled = false,
    this.allowReadLater = true,
    this.canRepeat = false,
    this.inSavedMessages = false,
  });
  final ChatMessage message;
  final bool isPinned;
  final ValueChanged<MessageAction> onSelect;
  final MessageActionSource source;
  final double maxWidth;

  /// When non-null, overrides [ChatMessage.canEditInComposer] (e.g. channel admin).
  final bool? allowEdit;

  /// Per-message TDLib capabilities, intersected with chat-level rights by
  /// the caller. Options requiring a denied capability are not rendered.
  final MessageActionPermissions permissions;

  /// When false, pin / unpin actions are hidden (group/channel without rights).
  final bool canPinMessages;

  /// Channel posts only — hide discussion/replies entry in regular groups.
  final bool showCommentActions;

  /// Groups and channels only — private chats hide "Copy Message Link".
  final bool showCopyLink;

  /// Non-empty when the bubble has an active text selection (复制所选).
  final String? selectedText;

  /// True when the visible row is a media member but its caption is hosted by
  /// another album message. This keeps "选择文本" available without making
  /// the member's filename/placeholder copyable.
  final bool hasSelectableText;

  /// Controlled by the AI assistant master switch. Defaults off so callers
  /// that do not explicitly provide feature state cannot expose AI actions.
  final bool aiDraftEnabled;

  /// Only eligible messages in supported chats expose the action.
  final bool allowReadLater;
  final bool canRepeat;
  final bool inSavedMessages;

  static const double _minimumItemWidth = 64;
  static const double _preferredItemWidth = 80;
  static const double rowHeight = 86;

  bool get _hasSelection => (selectedText ?? '').trim().isNotEmpty;

  bool get _hasCopyableText {
    if (_hasSelection) return true;
    final text = message.supportsCaptionEdit
        ? message.captionText
        : message.text;
    return text.trim().isNotEmpty;
  }

  bool get _canEdit =>
      permissions.canEdit && (allowEdit ?? message.canEditInComposer);

  List<MessageAction> _actions(bool translationEnabled) {
    // Call logs / special messages: only 删除 (no copy/reply/forward/react).
    if (message.isCall || message.isOneTimeNote) {
      return [
        if (permissions.canReport) MessageAction.report,
        if (permissions.canDelete) MessageAction.delete,
        if (!permissions.canDelete) ...[
          MessageAction.multiSelect,
          if (allowReadLater && !message.isOneTimeNote) MessageAction.readLater,
        ],
      ];
    }
    // Service / system banners: official shows reply + delete (+ reactions bar).
    if (message.isService) {
      return [
        if (permissions.canReply) MessageAction.reply,
        if (permissions.canReport) MessageAction.report,
        if (permissions.canDelete) MessageAction.delete,
        MessageAction.multiSelect,
      ];
    }
    final result = <MessageAction>[];
    if (_hasCopyableText && permissions.canCopy) {
      result.add(MessageAction.copy);
      if (translationEnabled) result.add(MessageAction.translate);
    }
    // Mobile: partial copy is a separate sheet, including captions hosted by
    // another member of a media/document group.
    if (permissions.canCopy &&
        !isDesktopPlatform &&
        !_hasSelection &&
        (hasSelectableText || _hasCopyableText)) {
      result.add(MessageAction.selectText);
    }
    if (permissions.canReadTime && message.isOutgoing)
      result.add(MessageAction.readTime);
    if (showCopyLink && permissions.canGetLink) {
      result.add(MessageAction.copyLink);
    }
    if (_canEdit) {
      result.add(MessageAction.edit);
    }
    if (aiDraftEnabled && !message.isOutgoing && permissions.canReply) {
      result.add(MessageAction.aiDraft);
    }
    if (permissions.canReply) result.add(MessageAction.reply);
    if (showCommentActions &&
        permissions.canOpenReplies &&
        (message.hasCommentThread ||
            message.commentCount > 0 ||
            message.lastCommentMessageId != null)) {
      result.add(MessageAction.replies);
    }
    if (permissions.canForward) result.add(MessageAction.forward);
    if (permissions.canReport) result.add(MessageAction.report);
    if ((message.video != null ||
            (message.document != null &&
                (message.document!.mimeType ?? '').toLowerCase().startsWith(
                  'video/',
                ))) &&
        source == MessageActionSource.video) {
      result.add(MessageAction.playMuted);
    }
    if (permissions.canSave && message.music?.file != null) {
      result.add(MessageAction.addToPlaylist);
    }
    result.add(MessageAction.multiSelect);
    if (canPinMessages && permissions.canPin) {
      result.add(isPinned ? MessageAction.unpinTodo : MessageAction.pinTodo);
    }
    if (allowReadLater &&
        permissions.canCopy &&
        !message.restrictedForTools &&
        !message.isOneTimeNote &&
        _hasCopyableText) {
      if (ToolFlags.organize) result.add(MessageAction.organize);
      if (ToolFlags.memory) result.add(MessageAction.remember);
    }
    if (allowReadLater) result.add(MessageAction.readLater);
    if (!inSavedMessages && permissions.canForward) {
      result.add(MessageAction.save);
    }
    if (permissions.canSave &&
        (message.image != null ||
            message.video != null ||
            message.document?.file != null ||
            message.music?.file != null ||
            message.voice?.file != null) &&
        message.stickerFileId == null &&
        message.animatedSticker == null &&
        message.videoSticker == null) {
      result.add(MessageAction.saveToDevice);
    }
    // Always expose add / pack actions; TDLib rejects Premium-only ops server-side.
    if (message.stickerFileId != null) {
      result.add(MessageAction.saveSticker);
    }
    if (message.stickerSetId != null) {
      result.add(MessageAction.viewStickerSet);
    }
    if (permissions.canDelete) result.add(MessageAction.delete);
    if (message.isFailed && message.isOutgoing && message.canRetrySend)
      result.add(MessageAction.retrySend);
    if (canRepeat) result.add(MessageAction.repeat);
    return result;
  }

  MessageActionMenuLayout layout(bool translationEnabled) {
    final actions = _actions(translationEnabled);
    final preferredColumns = actions.length <= 4
        ? actions.length.clamp(1, 4)
        : actions.length <= 8
        ? 4
        : 5;
    final availableItemWidth = maxWidth.isFinite
        ? (maxWidth - 20).clamp(_minimumItemWidth, double.infinity)
        : preferredColumns * _preferredItemWidth;
    final fittingColumns = maxWidth.isFinite
        ? (availableItemWidth / _minimumItemWidth).floor().clamp(1, 5)
        : 5;
    final columns = preferredColumns.clamp(1, fittingColumns);
    final itemWidth = (availableItemWidth / columns).clamp(
      _minimumItemWidth,
      _preferredItemWidth,
    );
    final rowCount = (actions.length / columns).ceil();
    const dividerHeight = 16 + AppMetric.divider;
    return MessageActionMenuLayout(
      actions: actions,
      columns: columns,
      itemWidth: itemWidth,
      width: columns * itemWidth + 20,
      height: 24 + rowCount * rowHeight + (rowCount - 1) * dividerHeight,
    );
  }

  @override
  Widget build(BuildContext context) {
    final menuLayout = layout(context.watch<TranslationController>().enabled);
    final actions = menuLayout.actions;
    final columns = menuLayout.columns;
    final rows = <List<MessageAction>>[];
    for (var i = 0; i < actions.length; i += columns) {
      rows.add(
        actions.sublist(
          i,
          i + columns > actions.length ? actions.length : i + columns,
        ),
      );
    }
    return glassSurface(
      semantic: GlassSemantic.overlay,
      showShadow: true,
      borderRadius: BorderRadius.circular(AppRadius.sheet),
      width: menuLayout.width,
      padding: const EdgeInsets.fromLTRB(10, 12, 10, 12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var r = 0; r < rows.length; r++) ...[
            if (r > 0) ...[
              const SizedBox(height: 8),
              Container(
                height: AppMetric.divider,
                color: surfaceBorder(context).withValues(alpha: 0.45),
              ),
              const SizedBox(height: 8),
            ],
            _ActionRow(
              actions: rows[r],
              itemWidth: menuLayout.itemWidth,
              onSelect: onSelect,
              copyLabel: _hasSelection
                  ? AppStringKeys.messageActionCopySelection
                  : null,
            ),
          ],
        ],
      ),
    );
  }
}

class MessageActionMenuLayout {
  const MessageActionMenuLayout({
    required this.actions,
    required this.columns,
    required this.itemWidth,
    required this.width,
    required this.height,
  });

  final List<MessageAction> actions;
  final int columns;
  final double itemWidth;
  final double width;
  final double height;
}

class _ActionRow extends StatelessWidget {
  const _ActionRow({
    required this.actions,
    required this.itemWidth,
    required this.onSelect,
    this.copyLabel,
  });

  final List<MessageAction> actions;
  final double itemWidth;
  final ValueChanged<MessageAction> onSelect;
  final String? copyLabel;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    // Light frosted glass needs dark ink; dark glass keeps near-white labels.
    final ink = c.textPrimary;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final action in actions)
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => onSelect(action),
            child: SizedBox(
              width: itemWidth,
              height: MessageActionMenu.rowHeight,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AppIcon(
                    action.glyph,
                    size: 22,
                    color: action.isDestructive ? context.colors.danger : ink,
                  ),
                  const SizedBox(height: 4),
                  Text(
                    telegramText(
                      action == MessageAction.copy && copyLabel != null
                          ? copyLabel!
                          : action.label,
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                    style: AppTextStyle.tiny(
                      action.isDestructive ? context.colors.danger : ink,
                    ).copyWith(height: 1.08),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}
