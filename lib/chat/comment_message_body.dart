//
//  comment_message_body.dart
//
//  Constrained MessageBubble for channel / topic / moments comment lists —
//  full content (media, poll, inline buttons) without chat chrome extras.
//

import 'package:flutter/material.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../tdlib/td_models.dart';
import 'message_bubble.dart';
import 'reply_quote_updates.dart';
import 'reply_quote_visibility.dart';

class CommentMessageBody extends StatelessWidget {
  const CommentMessageBody({
    super.key,
    required this.message,
    required this.peerTitle,
    this.peerPhoto,
    this.meName,
    this.mePhoto,
    this.onOpenImage,
    this.replyQuoteUpdates,
    this.replyQuoteRoots = const [],
    this.onPlayVideo,
    this.onOpenSticker,
    this.onButtonTap,
    this.onVotePoll,
    this.onToggleChecklistTask,
    this.onOpenForward,
    this.onBotCommandTap,
  });

  final ReplyQuoteUpdates? replyQuoteUpdates;
  final List<ReplyQuoteRoot> replyQuoteRoots;
  final ChatMessage message;
  final String peerTitle;
  final TdFileRef? peerPhoto;
  final String? meName;
  final TdFileRef? mePhoto;
  final ValueChanged<ChatMessage>? onOpenImage;
  final ValueChanged<ChatMessage>? onPlayVideo;
  final ValueChanged<ChatMessage>? onOpenSticker;
  final void Function(ChatMessage message, MessageButton button)? onButtonTap;
  final void Function(ChatMessage message, List<int> optionIds)? onVotePoll;
  final void Function(ChatMessage message, int taskId, bool completed)?
  onToggleChecklistTask;
  final ValueChanged<ChatMessage>? onOpenForward;
  final ValueChanged<String>? onBotCommandTap;

  @override
  Widget build(BuildContext context) {
    return MessageBubble(
      message: message,
      replyQuoteUpdates: replyQuoteUpdates,
      replyQuoteRoots: replyQuoteRoots,
      peerTitle: peerTitle,
      peerPhoto: peerPhoto,
      isGroup: true,
      meName: meName ?? AppStringKeys.chatMeLabel,
      mePhoto: mePhoto,
      onOpenImage: onOpenImage,
      onPlayVideo: onPlayVideo,
      onOpenSticker: onOpenSticker,
      onButtonTap: onButtonTap,
      onVotePoll: onVotePoll,
      onToggleChecklistTask: onToggleChecklistTask,
      onOpenForward: onOpenForward,
      onBotCommandTap: onBotCommandTap,
    );
  }
}
