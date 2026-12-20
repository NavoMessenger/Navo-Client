//
//  message_reaction_chip.dart
//
//  Shared reaction pill: stronger "chosen by me" styling, optional stacked
//  recent-sender avatars in groups (TDLib recent_sender_ids, max 3).
//

import 'dart:async';
import 'package:navo/theme/glass_surface_style.dart';

import 'package:flutter/material.dart';

import '../components/photo_avatar.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/app_theme.dart';
import '../theme/navo_motion.dart';
import 'message_presentation.dart';
import 'custom_emoji.dart';
import 'sender_profile_cache.dart';
import 'service_message_style.dart';

class MessageReactionChip extends StatelessWidget {
  const MessageReactionChip({
    super.key,
    required this.reaction,
    required this.outgoing,
    required this.onBubble,
    required this.showAvatars,
    this.onService = false,
    this.active = true,
    this.animateAddition = false,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
  });

  final MessageReaction reaction;
  final bool outgoing;
  final bool onBubble;
  final bool showAvatars;
  final bool onService;
  final bool active;
  final bool animateAddition;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final VoidCallback? onSecondaryTap;

  @override
  Widget build(BuildContext context) => MotionCue(
    initial: animateAddition,
    enabled: active,
    event: (reaction.chosen, reaction.count),
    child: _body(context),
  );
  Widget _body(BuildContext context) {
    final c = context.colors;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final chosen = reaction.chosen;

    final Color bg;
    final Color fg;
    final Border? border;
    if (chosen) {
      if (onBubble && outgoing) {
        final palette = context.colors.outgoingBubble;
        bg = palette.status.withValues(alpha: 0.24);
        fg = readableForeground(compositeSurfaceColor(bg, palette.fill));
        border = Border.all(color: palette.status, width: 1.2);
      } else {
        bg = context.colors.selectionFill;
        fg = context.colors.textPrimary;
        border = Border.all(color: context.colors.action, width: 1.2);
      }
    } else if (onService) {
      bg = serviceMessageBackgroundColor(context);
      fg = serviceMessageForegroundColor(context);
      border = null;
    } else if (onBubble) {
      bg = outgoing
          ? context.colors.outgoingBubble.primary.withValues(alpha: 0.14)
          : (isDark
                ? context.colors.outgoingBubble.primary.withValues(alpha: 0.12)
                : Colors.black.withValues(alpha: 0.06));
      fg = outgoing ? context.colors.outgoingBubble.secondary : c.textSecondary;
      border = null;
    } else {
      bg = surfaceFill(context);
      fg = c.textSecondary;
      border = null;
    }

    final avatars = showAvatars
        ? reaction.recentSenders.take(3).toList(growable: false)
        : const <ReactionSenderRef>[];

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onSecondaryTap,
      child: Container(
        padding: EdgeInsets.fromLTRB(avatars.isEmpty ? 7 : 4, 3, 8, 3),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppRadius.control),
          border: border,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (avatars.isNotEmpty) ...[
              _ReactionAvatarStack(senders: avatars),
              const SizedBox(width: 5),
            ],
            reaction.isPaid
                ? const Text(
                    '⭐',
                    style: TextStyle(
                      fontSize: AppTextSize.callout,
                      height: 1.1,
                    ),
                  )
                : reaction.customEmojiId != 0
                ? CustomEmojiView(
                    id: reaction.customEmojiId,
                    size: 15,
                    color: fg,
                    loop: false,
                    active: active,
                    lazyLoad: true,
                  )
                : Text(
                    reaction.emoji ?? '',
                    style: const TextStyle(
                      fontSize: AppTextSize.callout,
                      height: 1.1,
                    ),
                  ),
            const SizedBox(width: 4),
            Text(
              '${reaction.count}',
              style: MessagePresentationStyle.meta(
                fg,
                weight: chosen ? AppTextWeight.bold : AppTextWeight.semibold,
              ).copyWith(height: 1.1),
            ),
          ],
        ),
      ),
    );
  }
}

class _ReactionAvatarStack extends StatelessWidget {
  const _ReactionAvatarStack({required this.senders});

  final List<ReactionSenderRef> senders;

  static const double _size = 17;
  static const double _overlap = 6;

  @override
  Widget build(BuildContext context) {
    final width = _size + (senders.length - 1) * (_size - _overlap);
    return SizedBox(
      width: width,
      height: _size,
      child: Stack(
        children: [
          for (var i = 0; i < senders.length; i++)
            Positioned(
              left: i * (_size - _overlap),
              child: _ReactionSenderAvatar(sender: senders[i], size: _size),
            ),
        ],
      ),
    );
  }
}

class _ReactionSenderAvatar extends StatefulWidget {
  const _ReactionSenderAvatar({required this.sender, required this.size});

  final ReactionSenderRef sender;
  final double size;

  @override
  State<_ReactionSenderAvatar> createState() => _ReactionSenderAvatarState();
}

class _ReactionSenderAvatarState extends State<_ReactionSenderAvatar> {
  String _title = '?';
  TdFileRef? _photo;
  bool _loading = false;

  @override
  void initState() {
    super.initState();
    _hydrate();
  }

  @override
  void didUpdateWidget(covariant _ReactionSenderAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.sender.id != widget.sender.id) {
      _hydrate();
    }
  }

  void _hydrate() {
    final id = widget.sender.id;
    if (id == 0) return;
    if (widget.sender.isUser) {
      final cached = SenderProfileCache.shared.get(id);
      if (cached != null) {
        _title = cached.name.isEmpty ? '?' : cached.name;
        _photo = cached.photo;
        return;
      }
    }
    if (_loading) return;
    _loading = true;
    unawaited(_resolve());
  }

  Future<void> _resolve() async {
    final sender = widget.sender;
    try {
      if (sender.isUser) {
        final user = await TelegramEntityStore.shared.getUser(sender.userId);
        final name = TDParse.userName(user).trim();
        final photo = TDParse.smallPhoto(user.obj('profile_photo'));
        SenderProfileCache.shared.put(
          sender.userId,
          SenderProfile(name: name.isEmpty ? '?' : name, photo: photo),
        );
        if (!mounted || widget.sender.id != sender.id) return;
        setState(() {
          _title = name.isEmpty ? '?' : name;
          _photo = photo;
          _loading = false;
        });
        return;
      }
      final chat = await TdClient.shared.query({
        '@type': 'getChat',
        'chat_id': sender.chatId,
      });
      final name = (chat.str('title') ?? '').trim();
      final photo = TDParse.smallPhoto(chat.obj('photo'));
      if (!mounted || widget.sender.id != sender.id) return;
      setState(() {
        _title = name.isEmpty ? '?' : name;
        _photo = photo;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: widget.size,
      height: widget.size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: context.colors.divider),
      ),
      child: PhotoAvatar(title: _title, photo: _photo, size: widget.size - 2),
    );
  }
}
