import 'package:flutter/material.dart';
import '../components/app_icons.dart';
import '../components/photo_avatar.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/date_text.dart';
import '../theme/navo_motion.dart';
import 'message_presentation.dart';
import 'message_text_content.dart';
import 'message_text_selection.dart';
import 'telegram_rich_text.dart';

class MessageCaptionContent extends StatelessWidget {
  const MessageCaptionContent({
    super.key,
    required this.message,
    required this.outgoing,
    required this.selectable,
    required this.chatTitle,
    this.metadata,
    this.reactions,
    this.onToggleTranslation,
    this.onSelectionChanged,
    this.onOpenCustomEmoji,
    this.onBotCommandTap,
    this.onRequestTextSelection,
    this.animationsActive = true,
    this.selectionMode = false,
  });
  final ChatMessage message;
  final bool outgoing, selectable, animationsActive;
  final bool selectionMode;
  final String chatTitle;
  final Widget? metadata, reactions;
  final VoidCallback? onToggleTranslation;
  final ValueChanged<MessageTextSelection>? onSelectionChanged;
  final ValueChanged<int>? onOpenCustomEmoji;
  final ValueChanged<String>? onBotCommandTap;
  final VoidCallback? onRequestTextSelection;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final translated =
        message.isTranslating || (message.translationText?.isNotEmpty ?? false);
    final hideOriginal = message.autoTranslated && !message.showOriginal;
    Widget text(
      String value,
      List<MessageTextEntity> entities,
      Widget? footer,
    ) => MessageTextContent(
      text: value,
      entities: entities,
      color: outgoing ? c.outgoingBubble.primary : c.bubbleIncomingText,
      linkColor: outgoing ? c.outgoingBubble.link : c.linkBlue,
      chatId: message.chatId,
      chatTitle: chatTitle,
      selectable: selectable,
      selectionMode: selectionMode,
      animationsActive: animationsActive,
      onSelectionChanged: onSelectionChanged,
      onBotCommandTap: onBotCommandTap,
      onRequestTextSelection: onRequestTextSelection,
      onOpenCustomEmoji: onOpenCustomEmoji,
      footer: footer,
    );
    return MessageContentFrame(
      body: hideOriginal
          ? null
          : text(
              message.text,
              message.textEntities,
              !translated && reactions == null ? metadata : null,
            ),
      translation: translated
          ? Padding(
              padding: EdgeInsets.only(top: hideOriginal ? 0 : 7),
              child: MessageTranslationContent(
                message: message,
                outgoing: outgoing,
                onToggle: onToggleTranslation,
                body: text(
                  message.translationText ?? '',
                  message.translationEntities,
                  reactions == null ? metadata : null,
                ),
              ),
            )
          : null,
      reactions: reactions,
      comments:
          translated &&
              reactions == null &&
              (message.isTranslating ||
                  (message.autoTranslated && message.showOriginal))
          ? Align(alignment: Alignment.centerRight, child: metadata)
          : null,
    );
  }
}

class MessageReplyContent extends StatefulWidget {
  const MessageReplyContent({
    super.key,
    required this.message,
    required this.outgoing,
    this.peerTitle = '',
    this.animationsActive = true,
    this.onOpenReply,
    this.onCopy,
  });
  final ChatMessage message;
  final bool outgoing, animationsActive;
  final String peerTitle;
  final ValueChanged<ChatMessage>? onOpenReply;
  final ValueChanged<String>? onCopy;
  @override
  State<MessageReplyContent> createState() => _MessageReplyContentState();
}

class _MessageReplyContentState extends State<MessageReplyContent> {
  ChatMessage get message => widget.message;
  @override
  Widget build(BuildContext context) => message.hasReplyQuotePending
      ? _replyQuotePlaceholder(widget.outgoing)
      : _replyQuote(widget.outgoing);

  /// Lightweight bar while reply preview is still resolving.
  Widget _replyQuotePlaceholder(bool outgoing) {
    final c = context.colors;
    final labelColor = outgoing
        ? context.colors.outgoingBubble.secondary
        : c.textTertiary;
    return Container(
      key: ValueKey('reply-quote-placeholder-${message.id}'),
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: _replyQuoteBackground(outgoing),
        borderRadius: BorderRadius.circular(AppRadius.control),
      ),
      child: Stack(
        children: [
          Positioned(
            left: 0,
            top: 0,
            bottom: 0,
            width: 3,
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: outgoing
                    ? context.colors.outgoingBubble.status
                    : context.colors.action,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 11),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 72,
                  height: 7,
                  decoration: BoxDecoration(
                    color: labelColor,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 7),
                Container(
                  width: double.infinity,
                  height: 7,
                  decoration: BoxDecoration(
                    color: labelColor.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 引用 quote block shown above a reply's text.
  Widget _replyQuote(bool outgoing, {ChatMessage? quoteMessage}) {
    final message = quoteMessage ?? this.message;
    final c = context.colors;
    final labelColor = outgoing
        ? context.colors.outgoingBubble.primary
        : c.textPrimary;
    final faded = outgoing
        ? context.colors.outgoingBubble.secondary
        : c.textSecondary;
    final sender = message.replyToSender ?? '';
    final time = DateText.quoteLabel(message.replyToDate ?? 0);
    final targetId = message.replyToMessageId;
    final thumb = message.replyToImage;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: targetId == null || message.replyToMissing
          ? null
          : () => widget.onOpenReply?.call(message),
      onLongPress: () {
        final text = (message.replyToPreview ?? '').trim();
        if (text.isNotEmpty) widget.onCopy?.call(text);
      },
      child: Container(
        key: ValueKey('reply-quote-${message.id}'),
        width: double.infinity,
        padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
        decoration: BoxDecoration(
          color: _replyQuoteBackground(outgoing),
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: Stack(
          children: [
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: 3,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: outgoing
                      ? context.colors.outgoingBubble.status
                      : context.colors.action,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 11),
              child: Row(
                children: [
                  if (thumb != null) ...[
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.small),
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: TDImage(
                          photo: thumb,
                          cornerRadius: 0,
                          cacheWidth:
                              (40 * MediaQuery.devicePixelRatioOf(context))
                                  .ceil(),
                          cacheHeight:
                              (40 * MediaQuery.devicePixelRatioOf(context))
                                  .ceil(),
                          downloadPriority: 24,
                          downloadTimeout: const Duration(seconds: 12),
                          downloadRetries: 2,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (sender.isNotEmpty || time.isNotEmpty)
                          Text.rich(
                            TextSpan(
                              children: [
                                if (sender.isNotEmpty)
                                  TextSpan(
                                    text: sender,
                                    style: const TextStyle(
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                if (time.isNotEmpty)
                                  TextSpan(
                                    text: sender.isEmpty ? time : ' $time',
                                  ),
                              ],
                            ),
                            style: MessagePresentationStyle.auxiliary(
                              labelColor,
                            ),
                          ),
                        if ((message.replyToPreview ?? '')
                            .trim()
                            .isNotEmpty) ...[
                          if (sender.isNotEmpty || time.isNotEmpty)
                            const SizedBox(height: 2),
                          TelegramRichText(
                            text: message.replyToPreview ?? '',
                            entities: message.replyToEntities,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: MessagePresentationStyle.auxiliary(
                              faded,
                            ).copyWith(height: 1.22),
                            chatId: message.chatId,
                            chatTitle: widget.peerTitle,
                            animationsActive: widget.animationsActive,
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Color _replyQuoteBackground(bool outgoing) {
    final base = outgoing
        ? context.colors.outgoingBubble.fill
        : context.colors.bubbleIncoming;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Color.lerp(base, dark ? Colors.white : Colors.black, 0.10)!;
  }
}

class MessageCommentsContent extends StatelessWidget {
  const MessageCommentsContent({
    super.key,
    required this.message,
    required this.isChannel,
    this.onOpen,
  });
  final ChatMessage message;
  final bool isChannel;
  final ValueChanged<ChatMessage>? onOpen;
  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final count = message.commentCount;
    final String label;
    if (count <= 0) {
      label = AppStrings.t(AppStringKeys.messageLeaveComment);
    } else if (isChannel) {
      label = AppStrings.t(AppStringKeys.momentsCommentCount, {
        'value1': count,
      });
    } else {
      label = AppStrings.t(AppStringKeys.topicChatReplyCount, {
        'value1': count,
      });
    }
    final fg = c.textPrimary;
    final sub = c.linkBlue;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => onOpen?.call(message),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        child: Row(
          children: [
            Icon(HeroAppIcons.comments.data, size: 18, color: sub),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: MessagePresentationStyle.auxiliary(
                  fg,
                  weight: AppTextWeight.semibold,
                ).copyWith(height: 1.2, decoration: TextDecoration.none),
              ),
            ),
            Icon(HeroAppIcons.chevronRight.data, size: 17, color: sub),
          ],
        ),
      ),
    );
  }
}

class MessageTranslationContent extends StatelessWidget {
  const MessageTranslationContent({
    super.key,
    required this.message,
    required this.outgoing,
    required this.body,
    this.onToggle,
    this.hiddenBodyFooter,
  });
  final ChatMessage message;
  final bool outgoing;
  final Widget body;
  final Widget? hiddenBodyFooter;
  final VoidCallback? onToggle;
  @override
  Widget build(BuildContext context) => MotionCue(
    kind: MotionKind.expand,
    event: (message.isTranslating, message.showOriginal),
    anchor: Alignment.topCenter,
    child: _content(context),
  );
  Widget _content(BuildContext context) {
    final c = context.colors;
    final secondary = outgoing ? c.outgoingBubble.secondary : c.textSecondary;
    final link = outgoing ? c.outgoingBubble.link : c.linkBlue;
    return Container(
      decoration: BoxDecoration(
        color: outgoing
            ? c.outgoingBubble.primary.withValues(alpha: 0.10)
            : c.searchFill.withValues(alpha: 0.80),
        borderRadius: BorderRadius.circular(AppRadius.small),
        border: Border(left: BorderSide(color: secondary, width: 2.5)),
      ),
      padding: const EdgeInsets.fromLTRB(10, 7, 10, 8),
      child: MessageContentFrame(
        header: Row(
          children: [
            if (message.isTranslating) ...[
              SizedBox(
                width: 13,
                height: 13,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  valueColor: AlwaysStoppedAnimation(secondary),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Text(
                (message.isTranslating
                        ? AppStringKeys.messageBubbleTranslating
                        : AppStringKeys.messageActionTranslate)
                    .l10n(context),
                style: MessagePresentationStyle.meta(secondary),
              ),
            ),
            if (message.autoTranslated)
              GestureDetector(
                onTap: onToggle,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.only(left: 12, bottom: 4),
                  child: Text(
                    (message.showOriginal
                            ? AppStringKeys.translationShowTranslation
                            : AppStringKeys.translationShowOriginal)
                        .l10n(context),
                    style: MessagePresentationStyle.meta(link),
                  ),
                ),
              ),
          ],
        ),
        body:
            message.isTranslating ||
                (message.autoTranslated && message.showOriginal)
            ? hiddenBodyFooter
            : Padding(padding: const EdgeInsets.only(top: 4), child: body),
      ),
    );
  }
}
