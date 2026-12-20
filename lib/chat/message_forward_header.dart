//
//  message_forward_header.dart
//
//  Shared "Forwarded from …" attribution used by MessageBubble and album
//  galleries. Clickable when the origin resolves to a user or chat.
//

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../components/app_icons.dart';
import '../l10n/telegram_language_controller.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import 'message_presentation.dart';

bool messageHasForwardOrigin(ChatMessage message) =>
    (message.forwardOrigin ?? '').trim().isNotEmpty ||
    message.forwardFromUserId != null ||
    message.forwardFromChatId != null;

/// First album item that carries forward attribution (albums share origin).
ChatMessage? albumForwardMessage(List<ChatMessage> group) {
  for (final message in group) {
    if (messageHasForwardOrigin(message)) return message;
  }
  return null;
}

/// 转发 attribution shown above forwarded content: `转发自 …`.
class MessageForwardHeader extends StatelessWidget {
  const MessageForwardHeader({
    super.key,
    required this.message,
    required this.outgoing,
    this.onOpen,
  });

  final ChatMessage message;
  final bool outgoing;
  final ValueChanged<ChatMessage>? onOpen;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final accent = outgoing
        ? context.colors.outgoingBubble.status
        : context.colors.action;
    final name = (message.forwardOrigin ?? '').trim();
    final signature = message.forwardAuthorSignature?.trim() ?? '';
    final canOpen =
        onOpen != null &&
        (message.forwardFromUserId != null ||
            message.forwardFromChatId != null);
    final label = telegramText(AppStringKeys.messageBubbleForwardedFrom, {
      'value1': name.isEmpty ? '…' : name,
    });
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: canOpen ? () => onOpen!(message) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 3),
                child: AppIcon(
                  HeroAppIcons.share,
                  size: 11,
                  color: accent.withValues(alpha: 0.9),
                ),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style:
                      MessagePresentationStyle.auxiliary(
                        canOpen
                            ? (outgoing
                                  ? context.colors.outgoingBubble.link
                                  : c.linkBlue)
                            : (outgoing
                                  ? context.colors.outgoingBubble.link
                                  : c.textSecondary),
                        weight: AppTextWeight.semibold,
                      ).copyWith(
                        decoration: canOpen
                            ? TextDecoration.underline
                            : TextDecoration.none,
                        decorationColor: canOpen
                            ? (outgoing
                                  ? context.colors.outgoingBubble.link
                                  : c.linkBlue)
                            : null,
                      ),
                ),
              ),
            ],
          ),
          if (signature.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 15, top: 2),
              child: Text(
                signature,
                style: MessagePresentationStyle.meta(
                  outgoing
                      ? context.colors.outgoingBubble.secondary
                      : c.textSecondary,
                ).copyWith(height: 1.2),
              ),
            ),
        ],
      ),
    );
  }
}
