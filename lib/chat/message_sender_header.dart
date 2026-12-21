import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../community_passport/community_badge_wear.dart';
import '../community_passport/community_passport_views.dart';
import '../components/ui_components.dart';
import '../gift/local_gift_style_store.dart';
import '../media/animation_playback_scheduler.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/theme_controller.dart';
import 'custom_emoji.dart';
import 'message_presentation.dart';

const List<Color> _telegramAccentColors = [
  Color(0xFFCC5049),
  Color(0xFFD67722),
  Color(0xFF955CDB),
  Color(0xFF40A920),
  Color(0xFF309EBA),
  Color(0xFF368AD1),
  Color(0xFFC7508B),
];

class MessageSenderHeader extends StatelessWidget {
  const MessageSenderHeader({
    super.key,
    required this.message,
    this.animationsActive = true,
    this.onViaBotTap,
  });
  final ChatMessage message;
  final bool animationsActive;
  final ValueChanged<String>? onViaBotTap;
  bool get _showSenderHeader => message.senderName != null;
  @override
  Widget build(BuildContext context) =>
      _header(context) ?? const SizedBox.shrink();
  Widget? _header(BuildContext context) {
    if (!_showSenderHeader) return null;
    final c = context.colors;
    final theme = context.watch<ThemeController>();
    final showMemberTags = theme.showMemberTags;
    final senderTitle = message.senderTitle?.trim();
    final premiumNameColor =
        (theme.showChatPremiumNameColors && message.senderIsPremium)
        ? Color.alphaBlend(
            _senderAccentColor(
              context,
              message.senderAccentColorId,
            ).withValues(alpha: 0.34),
            c.textSecondary,
          )
        : c.textSecondary;
    final showPremiumStatus =
        theme.showChatPremiumEmojiStatus &&
        message.senderIsPremium &&
        message.senderEmojiStatusId != 0;
    return Wrap(
      spacing: 4,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        if (message.senderRole != null &&
            ((senderTitle != null && senderTitle.isNotEmpty) || showMemberTags))
          RoleTag(
            role: message.senderRole!,
            title: (senderTitle != null && senderTitle.isNotEmpty)
                ? senderTitle
                : null,
          ),
        Text(
          message.senderName!,
          style: MessagePresentationStyle.auxiliary(premiumNameColor),
        ),
        if (message.senderBoostCount > 0 && (message.senderId ?? 0) > 0)
          Text(
            '⚡${message.senderBoostCount}',
            style: MessagePresentationStyle.auxiliary(premiumNameColor),
          ),
        if (_viaBotLabel() != null) _viaBotChip(context),
        if (showPremiumStatus)
          Opacity(
            opacity: 0.65,
            child: CustomEmojiView(
              id: message.senderEmojiStatusId,
              size: 12,
              color: c.textSecondary,
              loop: false,
              playbackMode: AnimationPlaybackMode.oncePerVisibility,
              active: animationsActive,
            ),
          ),
        if ((message.chatId ?? 0) != 0 && (message.senderId ?? 0) > 0)
          CommunityBadgeWearChip(
            chatId: message.chatId!,
            userId: message.senderId!,
            onTap: (wear) => openCommunityBadgeWearDetails(context, wear),
          ),
      ],
    );
  }

  String? _viaBotLabel() {
    final username = message.viaBotUsername?.trim();
    if (username == null || username.isEmpty) return null;
    return username;
  }

  Widget _viaBotChip(BuildContext context) {
    return MessageViaBot(username: _viaBotLabel()!, onTap: onViaBotTap);
  }

  Color _senderAccentColor(BuildContext context, int id) {
    final local = LocalGiftStyleStore.shared.name;
    if (message.isOutgoing && local.enabled && local.accent != null) {
      return local.accent!;
    }
    if (id >= 0 && id < _telegramAccentColors.length) {
      return _telegramAccentColors[id];
    }
    return AppTheme.brand;
  }
}

class MessageViaBot extends StatelessWidget {
  const MessageViaBot({super.key, required this.username, this.onTap});
  final String username;
  final ValueChanged<String>? onTap;
  @override
  Widget build(BuildContext context) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => onTap?.call(username),
    child: Text(
      'via @$username',
      style: MessagePresentationStyle.auxiliary(context.colors.textTertiary),
    ),
  );
}
