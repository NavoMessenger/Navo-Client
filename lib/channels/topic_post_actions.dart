//
//  topic_post_actions.dart
//
//  Shared like / comment / share actions for topic post feeds.
//

import 'dart:async';

import 'package:flutter/material.dart';

import '../chat/available_reactions.dart';
import '../chat/chat_picker_view.dart';
import '../chat/forward_options.dart';
import '../chat/message_optimistic.dart';
import '../components/app_icons.dart';
import '../components/confirm_dialog.dart';
import '../components/toast.dart';
import '../l10n/app_localizations.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import '../theme/app_theme.dart';
import '../theme/date_text.dart';
import 'topic_comments_sheet.dart';
import 'package:navo/app/navo_router.dart';

const topicHeartReactions = {'❤️', '❤'};
const topicLikeReactionCandidates = ['❤️', '❤', '👍'];

bool isTopicLikeReaction(MessageReaction reaction) {
  final emoji = reaction.emoji;
  return emoji != null && topicLikeReactionCandidates.contains(emoji);
}

enum TopicPostLikeCountMode { allReactions, likeReactionsOnly }

class TopicPostSenderInfo {
  const TopicPostSenderInfo({required this.name, this.photo});

  final String name;
  final TdFileRef? photo;
}

Future<TopicPostSenderInfo?> loadTopicPostSender(
  int? id, {
  Map<int, TopicPostSenderInfo>? cache,
}) async {
  if (id == null) return null;
  final cached = cache?[id];
  if (cached != null) return cached;
  try {
    if (id > 0) {
      final user = await TdClient.shared.query({
        '@type': 'getUser',
        'user_id': id,
      });
      final info = TopicPostSenderInfo(
        name: TDParse.userName(user),
        photo: TDParse.smallPhoto(user.obj('profile_photo')),
      );
      cache?[id] = info;
      return info;
    }
    final chat = await TdClient.shared.query({
      '@type': 'getChat',
      'chat_id': id,
    });
    final info = TopicPostSenderInfo(
      name: chat.str('title') ?? AppStringKeys.topicChatUsers,
      photo: TDParse.smallPhoto(chat.obj('photo')),
    );
    cache?[id] = info;
    return info;
  } catch (_) {
    return null;
  }
}

class TopicPostActions {
  TopicPostActions._();

  static void bumpLikeReaction(ChatMessage message, String emoji) {
    optimisticBumpReaction(message, emoji);
  }

  static void dropLikeReaction(ChatMessage message, String emoji) {
    optimisticDropReaction(message, emoji);
  }

  /// Toggle like: unlike when already chosen, otherwise add.
  static Future<void> toggleReaction(
    BuildContext context, {
    required int chatId,
    required int messageId,
    required String preferredEmoji,
    ChatMessage? message,
    Future<void> Function(String emoji)? onSuccess,
    bool showSuccessToast = false,
  }) async {
    final chosenEmoji = message == null
        ? null
        : _chosenEmoji(message, preferredEmoji);
    if (chosenEmoji != null) {
      dropLikeReaction(message!, chosenEmoji);
      try {
        await TdClient.shared.query({
          '@type': 'removeMessageReaction',
          'chat_id': chatId,
          'message_id': messageId,
          'reaction_type': {
            '@type': 'reactionTypeEmoji',
            'emoji': chosenEmoji,
          },
        });
        if (onSuccess != null) await onSuccess(chosenEmoji);
      } catch (e) {
        bumpLikeReaction(message, chosenEmoji);
        if (!context.mounted) return;
        showToast(
          context,
          AppStrings.t(AppStringKeys.momentsLikeFailed, {'value1': e}),
        );
      }
      return;
    }
    await addReaction(
      context,
      chatId: chatId,
      messageId: messageId,
      preferredEmoji: preferredEmoji,
      message: message,
      onSuccess: onSuccess,
      showSuccessToast: showSuccessToast,
    );
  }

  static String? _chosenEmoji(ChatMessage message, String preferredEmoji) {
    if (topicHeartReactions.contains(preferredEmoji)) {
      for (final reaction in message.reactions) {
        if (reaction.chosen &&
            topicHeartReactions.contains(reaction.emoji ?? '')) {
          return reaction.emoji;
        }
      }
      return null;
    }
    return reactionChosen(message, preferredEmoji) ? preferredEmoji : null;
  }

  static Future<void> addReaction(
    BuildContext context, {
    required int chatId,
    required int messageId,
    required String preferredEmoji,
    ChatMessage? message,
    Future<void> Function(String emoji)? onSuccess,
    bool showSuccessToast = false,
  }) async {
    // Paint immediately when the caller already owns a message object.
    if (message != null) {
      bumpLikeReaction(message, preferredEmoji);
    }
    try {
      // Prefer the tapped emoji first — skip the available-reactions round trip
      // unless Telegram rejects it (e.g. ❤ vs ❤️ variants).
      var usedEmoji = preferredEmoji;
      try {
        await _sendReaction(
          chatId: chatId,
          messageId: messageId,
          emoji: preferredEmoji,
        );
      } catch (_) {
        final reactionEmoji = await _resolveReactionEmoji(
          chatId: chatId,
          messageId: messageId,
          preferred: preferredEmoji,
        );
        usedEmoji = reactionEmoji;
        try {
          await _sendReaction(
            chatId: chatId,
            messageId: messageId,
            emoji: reactionEmoji,
          );
        } catch (_) {
          final retry = _alternateHeartReaction(reactionEmoji);
          if (retry == null) rethrow;
          usedEmoji = retry;
          await _sendReaction(
            chatId: chatId,
            messageId: messageId,
            emoji: retry,
          );
        }
        if (message != null && usedEmoji != preferredEmoji) {
          // Correct the optimistic heart variant if needed.
          bumpLikeReaction(message, usedEmoji);
        }
      }
      if (onSuccess != null) {
        await onSuccess(usedEmoji);
      }
      if (showSuccessToast && context.mounted) {
        showToast(context, AppStringKeys.momentsLiked);
      }
    } catch (e) {
      if (message != null) {
        dropLikeReaction(message, preferredEmoji);
      }
      if (!context.mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.momentsLikeFailed, {'value1': e}),
      );
    }
  }

  static Future<void> sharePost(
    BuildContext context, {
    required int chatId,
    required int messageId,
  }) async {
    final result = await NavoRouter.pushPage<ChatPickerResult>(context, const ChatPickerView(title: AppStringKeys.chatForwardToTitle, showForwardOptions: true));
    if (result == null || !context.mounted) return;
    final target = result.chat;
    try {
      await forwardMessagesWithOptions(
        client: TdClient.shared,
        targetChatId: target.id,
        fromChatId: chatId,
        messageIds: [messageId],
        options: result.forwardOptions,
      );
      if (!context.mounted) return;
      showToast(
        context,
        AppStrings.t(AppStringKeys.chatForwardedToName, {
          'value1': target.title,
        }),
      );
    } catch (e) {
      if (!context.mounted) return;
      showToast(
        context,
        isForwardProtectedError(e)
            ? AppStringKeys.chatForwardProtected
            : AppStrings.t(AppStringKeys.chatForwardFailed, {'value1': e}),
      );
    }
  }

  static void openComments(
    BuildContext context, {
    required int chatId,
    required ChatMessage message,
    required int forumTopicId,
    required Future<TopicPostSenderInfo?> Function(int? id) loadSender,
    required VoidCallback onSent,
    TopicPostSenderInfo? peer,
  }) {
    showGlassSheet(
      context: context,
      scrollMode: OverlayScrollMode.content,
      builder: (_) => TopicCommentsSheet(
        chatId: chatId,
        message: message,
        forumTopicId: forumTopicId,
        loadSender: loadSender,
        onSent: onSent,
        peerTitle: peer?.name,
      ),
    );
  }

  static void showReactionPicker(
    BuildContext context, {
    required ValueChanged<String> onPick,
    int? chatId,
    int? messageId,
  }) {
    showGlassSheet<void>(
      context: context,
      builder: (context) {
        return SafeArea(
          child: FutureBuilder<List<String>>(
            future: _loadPickerReactions(chatId: chatId, messageId: messageId),
            builder: (context, snapshot) {
              final reactions =
                  snapshot.data ?? const ['❤️', '👍', '😂', '😮', '😢', '🔥'];
              if (reactions.isEmpty) {
                return const SizedBox.shrink();
              }
              return Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  alignment: WrapAlignment.center,
                  children: [
                    for (final emoji in reactions)
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () {
                          Navigator.of(context).pop();
                          onPick(emoji);
                        },
                        child: Text(
                          emoji,
                          style: const TextStyle(fontSize: 28),
                        ),
                      ),
                  ],
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }

  static Future<List<String>> _loadPickerReactions({
    int? chatId,
    int? messageId,
  }) async {
    if (chatId == null || messageId == null) {
      return const ['❤️', '👍', '😂', '😮', '😢', '🔥'];
    }
    try {
      final available = await loadMessageAvailableReactions(
        chatId: chatId,
        messageId: messageId,
      );
      if (available.emojis.isEmpty) return const [];
      return quickReactionsFromAllowed(
        available.emojis,
        preferred: const ['❤️', '👍', '😂', '😮', '😢', '🔥'],
        limit: 12,
      );
    } catch (_) {
      return const ['❤️', '👍', '😂', '😮', '😢', '🔥'];
    }
  }

  static Future<String> _resolveReactionEmoji({
    required int chatId,
    required int messageId,
    required String preferred,
  }) async {
    final candidates = topicHeartReactions.contains(preferred)
        ? topicLikeReactionCandidates
        : <String>[preferred];
    Set<String> emojis;
    try {
      final available = await loadMessageAvailableReactions(
        chatId: chatId,
        messageId: messageId,
      );
      emojis = available.emojis.toSet();
    } catch (_) {
      emojis = const {};
    }
    for (final candidate in candidates) {
      if (emojis.contains(candidate)) return candidate;
    }
    if (emojis.isNotEmpty) {
      throw StateError('Reaction is not available for this message');
    }
    return topicHeartReactions.contains(preferred) ? '❤' : preferred;
  }

  static Future<void> _sendReaction({
    required int chatId,
    required int messageId,
    required String emoji,
  }) {
    return TdClient.shared.query({
      '@type': 'addMessageReaction',
      'chat_id': chatId,
      'message_id': messageId,
      'reaction_type': {'@type': 'reactionTypeEmoji', 'emoji': emoji},
      'is_big': false,
      'update_recent_reactions': true,
    });
  }

  static String? _alternateHeartReaction(String emoji) {
    if (emoji == '❤️') return '❤';
    if (emoji == '❤') return '❤️';
    return null;
  }
}

class TopicPostActionBar extends StatelessWidget {
  const TopicPostActionBar({
    super.key,
    required this.message,
    required this.onLike,
    required this.onComments,
    required this.onShare,
    this.onPickReaction,
    this.likeIcon = HeroAppIcons.thumbsUp,
    this.likeCountMode = TopicPostLikeCountMode.allReactions,
    this.showDate = false,
    this.shareIconSize = 24,
  });

  final ChatMessage message;
  final VoidCallback onLike;
  final VoidCallback onComments;
  final VoidCallback onShare;
  final VoidCallback? onPickReaction;
  final AppIconData likeIcon;
  final TopicPostLikeCountMode likeCountMode;
  final bool showDate;
  final double shareIconSize;

  int get _likeCount {
    if (likeCountMode == TopicPostLikeCountMode.allReactions) {
      return message.reactions.fold<int>(
        0,
        (sum, reaction) => sum + reaction.count,
      );
    }
    return message.reactions.fold<int>(
      0,
      (sum, reaction) =>
          isTopicLikeReaction(reaction) ? sum + reaction.count : sum,
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final likeLabel = likeCountMode == TopicPostLikeCountMode.likeReactionsOnly
        ? '$_likeCount'
        : (_likeCount == 0 ? '' : '$_likeCount');
    final commentLabel =
        message.commentCount == 0 ? '' : '${message.commentCount}';

    return Row(
      children: [
        if (showDate) ...[
          Text(
            DateText.listLabel(message.date),
            style: AppTextStyle.callout(c.textTertiary),
          ),
          const Spacer(),
        ] else
          const Spacer(),
        _TopicPostActionButton(
            icon: likeIcon,
            label: likeLabel,
            onTap: onLike,
            onLongPress: onPickReaction,
          ),
          const SizedBox(width: 18),
          _TopicPostActionButton(
            icon: HeroAppIcons.comment,
            label: commentLabel,
            onTap: onComments,
          ),
          const SizedBox(width: 18),
          _TopicPostActionButton(
            icon: HeroAppIcons.share,
            iconSize: shareIconSize,
            onTap: onShare,
          ),
        ],
      );
  }
}

class _TopicPostActionButton extends StatelessWidget {
  const _TopicPostActionButton({
    required this.icon,
    required this.onTap,
    this.label = '',
    this.iconSize = 24,
    this.onLongPress,
  });

  final AppIconData icon;
  final String label;
  final double iconSize;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onLongPress: onLongPress,
      onSecondaryTap: onLongPress,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppIcon(icon, size: iconSize, color: c.textPrimary),
            if (label.isNotEmpty) ...[
              const SizedBox(width: 5),
              Text(label, style: AppTextStyle.body(c.textPrimary)),
            ],
          ],
        ),
      ),
    );
  }
}
