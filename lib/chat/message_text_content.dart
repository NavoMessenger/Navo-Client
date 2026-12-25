import 'package:flutter/material.dart';
import '../components/desktop.dart';
import '../tdlib/td_models.dart';
import 'message_body_layout.dart';
import 'message_presentation.dart';
import 'message_text_selection.dart';
import 'telegram_rich_text.dart';

/// Shared message prose renderer. It owns no downloads or conversation state.
class MessageTextContent extends StatelessWidget {
  const MessageTextContent({
    super.key,
    required this.text,
    required this.color,
    required this.linkColor,
    this.entities = const [],
    this.underlineLinks = true,
    this.chatId,
    this.chatTitle = '',
    this.selectable = false,
    this.animationsActive = true,
    this.fontSize = MessagePresentationStyle.bodySize,
    this.footer,
    this.selectionMode = false,
    this.onTap,
    this.onMessageMenu,
    this.onSelectionChanged,
    this.onRequestTextSelection,
    this.onBotCommandTap,
    this.onOpenCustomEmoji,
    this.maxLines,
    this.overflow = TextOverflow.clip,
  });
  final String text, chatTitle;
  final TextOverflow overflow;
  final List<MessageTextEntity> entities;
  final Color color, linkColor;
  final int? chatId, maxLines;
  final bool selectable, animationsActive;
  final bool selectionMode;
  final bool underlineLinks;
  final double fontSize;
  final Widget? footer;
  final VoidCallback? onTap;
  final ValueChanged<Offset?>? onMessageMenu;
  final ValueChanged<MessageTextSelection>? onSelectionChanged;
  final VoidCallback? onRequestTextSelection;
  final ValueChanged<String>? onBotCommandTap;
  final ValueChanged<int>? onOpenCustomEmoji;
  @override
  Widget build(BuildContext context) {
    // Respect the chosen typeface without importing Material tracking into
    // measured text runs. Captions and message metadata share these widths.
    final typeface = Theme.of(context).textTheme.bodyMedium;
    final style = MessagePresentationStyle.body(color, fontSize: fontSize)
        .copyWith(
          fontFamily: typeface?.fontFamily,
          fontFamilyFallback: typeface?.fontFamilyFallback,
        );
    final allowSelection =
        selectable && (selectionMode || !entities.any((e) => e.isCustomEmoji));
    Widget body = DefaultTextStyle(
      style: style,
      child: TelegramRichText(
        text: text,
        entities: entities,
        style: style,
        linkColor: linkColor,
        underlineLinks: underlineLinks,
        maxLines: maxLines,
        overflow: overflow,
        chatId: chatId,
        chatTitle: chatTitle,
        selectable: allowSelection,
        enableLinkActionsInSelection: isDesktopPlatform,
        suppressContextMenu: !isDesktopPlatform,
        animationsActive: animationsActive,
        onTap: onTap,
        onSelectionChanged: onSelectionChanged,
        onRequestTextSelection: onRequestTextSelection,
        onBotCommandTap: onBotCommandTap,
        onOpenCustomEmoji: onOpenCustomEmoji,
      ),
    );
    final showMenu = onMessageMenu;
    if (allowSelection && !selectionMode && showMenu != null) {
      // Join the gesture arena before SelectableText. A childless translucent
      // detector lets taps, drags and link hit tests reach the text underneath.
      body = Stack(
        children: [
          body,
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              excludeFromSemantics: true,
              onLongPress: () => showMenu(null),
              onSecondaryTapUp: (details) => showMenu(details.globalPosition),
            ),
          ),
        ],
      );
    }
    if (footer == null) return body;
    return MessageBodyLayout(
      body: body,
      footer: footer!,
      forceFooterLine: entities.any(
        (e) =>
            (e.isBlockQuote || e.isPreBlock) &&
            e.end >= text.trimRight().length,
      ),
    );
  }
}

/// Stable composition slots. Media widgets and callbacks stay with the caller.
class MessageContentFrame extends StatelessWidget {
  const MessageContentFrame({
    super.key,
    this.header,
    this.reply,
    this.media,
    this.body,
    this.translation,
    this.reactions,
    this.comments,
  });
  final Widget? header, reply, media, body, translation, reactions, comments;
  @override
  Widget build(BuildContext context) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      for (final child in [
        header,
        reply,
        media,
        body,
        translation,
        reactions,
        comments,
      ])
        if (child != null) child,
    ],
  );
}
