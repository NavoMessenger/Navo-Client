//
//  message_bubble.dart
//
//  One conversation message, reference-styled. Plain rounded bubbles (no tail).
//  Renders text (with highlighted links), inline images (tap → full-screen
//  viewer), stickers (.tgs Lottie), voice notes, location cards, and document
//  cards. Swipe a bubble left to reply. Port of the Swift `MessageBubble`.
//

import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:intl/intl.dart' show NumberFormat;
import 'package:flutter/services.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:navo/l10n/app_localizations.dart';
import '../media/local_upload_preview.dart';
import 'local_video_metadata.dart';
import 'local_video_poster.dart';
import 'media_album_layout.dart';
import 'swipe_reply.dart';

import 'package:provider/provider.dart';
import 'package:video_player/video_player.dart';

import 'package:navo/theme/glass_surface_style.dart';

import '../app/resource_recovery_coordinator.dart';
import '../components/app_icons.dart';
import '../components/button_label_text.dart';
import '../components/desktop.dart';
import '../components/media_loading_backdrop.dart';
import '../components/photo_avatar.dart';
import '../gift/gift_bubble.dart';
import '../games/telegram_widget_view.dart';
import '../media/media_session_coordinator.dart';
import '../media/animation_playback_scheduler.dart';
import '../miniapp/telegram_invoice_checkout.dart';
import '../moments/story_viewer_view.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_image_loader.dart';
import '../tdlib/td_models.dart';
import '../tdlib/telegram_entity_store.dart';
import '../theme/date_text.dart';
import '../theme/conversation_appearance.dart';
import '../theme/app_theme.dart';
import '../theme/appearance_apply_previews.dart';
import '../theme/navo_motion.dart';
import '../theme/theme_controller.dart';
import '../theme/theme_pack.dart';
import 'animated_sticker_view.dart';
import 'animated_emoji_interaction.dart';
import 'document_file_row.dart';
import 'inline_animation_view.dart';
import 'link_handler.dart';
import 'location_detail_view.dart';
import 'message_action_menu.dart';
import 'message_bubble_chrome.dart';
import 'message_presentation.dart';
import 'message_metadata_updates.dart';
import 'service_message_row.dart';
import 'message_sender_header.dart';
import 'message_body_layout.dart';
import 'message_content_sections.dart';
import 'message_text_content.dart';
import 'message_forward_header.dart';
import 'telegram_rich_text.dart';
import 'message_reaction_chip.dart';
import 'phone_entity_actions.dart';
import 'reply_quote_resolver.dart';
import 'reply_quote_updates.dart';
import 'reply_quote_visibility.dart';
import 'music_player_controller.dart';
import 'video_sticker_view.dart';
import 'video_player_view.dart';
import 'voice_audio.dart';
import 'private_note_player.dart';
import '../components/toast.dart';
import 'voice_message_content.dart';
import 'package:navo/app/navo_router.dart';

/// Max display width for chat photo/video thumbnails (and albums).
/// Shared width for single attachments and albums; bounded on wide panes.
double chatMediaMaxWidth(double chatWidth) {
  final soft = chatWidth * 0.88;
  final cap = isDesktopPlatform ? 420.0 : 340.0;
  return math.max(1.0, math.min(soft, cap));
}

/// Keep caption cards wide while bounding portrait height. The renderer uses
/// contain plus a backdrop so changing the card never crops the attachment.
Size chatCaptionMediaSize(
  Size natural,
  double maxWidth, {
  required bool grouped,
}) => grouped ? Size(maxWidth, math.min(natural.height, maxWidth)) : natural;

/// Decode within the paint bounds without changing the source aspect ratio.
Size? chatMediaDecodeSize({
  required int? sourceWidth,
  required int? sourceHeight,
  required Size logicalBounds,
  required double devicePixelRatio,
}) {
  final width = sourceWidth, height = sourceHeight;
  if (width == null || height == null || width <= 0 || height <= 0) {
    return null;
  }
  final maxWidth = math.max(1.0, logicalBounds.width * devicePixelRatio);
  final maxHeight = math.max(1.0, logicalBounds.height * devicePixelRatio);
  final scale = math.min(maxWidth / width, maxHeight / height);
  return Size(math.max(1.0, width * scale), math.max(1.0, height * scale));
}

/// Max display height for a single photo/video thumbnail.
double chatMediaMaxHeight(double maxWidth) {
  if (isDesktopPlatform) {
    return math.min(360.0, maxWidth * 1.2);
  }
  return math.min(maxWidth * 1.25, 400.0);
}

/// 聊天气泡最大宽度（与气泡布局完全一致）：行宽 × 0.75，桌面端硬上限 480。
double chatBubbleMaxWidth(double layoutWidth) {
  final soft = layoutWidth * 0.75;
  final capped = isDesktopPlatform ? math.min(soft, 480.0) : soft;
  return math.max(1.0, capped);
}

class MessageBubble extends StatefulWidget {
  const MessageBubble({
    super.key,
    required this.message,
    required this.peerTitle,
    this.peerPhoto,
    required this.isGroup,
    this.meName = AppStringKeys.chatMeLabel,
    this.mePhoto,
    this.onLongPress,
    this.onReply,
    this.replyQuoteUpdates,
    this.replyQuoteRoots = const [],
    this.onAvatarTap,
    this.onAvatarLongPress,
    this.onOpenReply,
    this.onOpenImage,
    this.onOpenImageFrom,
    this.animateEntry = false,
    this.entryOrigin,
    this.onOpenRichImage,
    this.onOpenSticker,
    this.onOpenCustomEmoji,
    this.onPlayVideo,
    this.onButtonTap,
    this.onBotCommandTap,
    this.onOpenComments,
    this.showCommentAttachment = false,
    this.onToggleReaction,
    this.onShowReactionUsers,
    this.onRedial,
    this.onCancelSend,
    this.onToggleChecklistTask,
    this.onVotePoll,
    this.onOpenForward,
    this.onOpenContact,
    this.onViaBotTap,
    this.isRead = false,
    this.isChannel = false,
    this.textSelectMode = false,
    this.onTextSelectionChanged,
    this.onTextLinkSelectionChanged,
    this.onRequestTextSelection,
    this.animationsActive = true,
    this.gifAnimationsActive,
  });

  final ReplyQuoteUpdates? replyQuoteUpdates;
  final List<ReplyQuoteRoot> replyQuoteRoots;
  final ChatMessage message;
  final String peerTitle;
  final TdFileRef? peerPhoto;
  final bool isGroup;
  final String meName;
  final TdFileRef? mePhoto;
  final void Function(
    ChatMessage message,
    Rect? bounds,
    MessageActionSource source, [
    String? selectedText,
  ])?
  onLongPress;
  final ValueChanged<ChatMessage>? onReply;
  final ValueChanged<ChatMessage>? onAvatarTap;
  final ValueChanged<ChatMessage>? onAvatarLongPress;
  final ValueChanged<ChatMessage>? onOpenReply;
  final bool animateEntry;
  final Offset? entryOrigin;
  final ValueChanged<ChatMessage>? onOpenImage;
  final void Function(ChatMessage, Rect)? onOpenImageFrom;
  final void Function(ChatMessage, TdFileRef)? onOpenRichImage;
  final ValueChanged<ChatMessage>? onOpenSticker;
  final ValueChanged<int>? onOpenCustomEmoji;
  final ValueChanged<ChatMessage>? onPlayVideo;
  final void Function(ChatMessage message, MessageButton button)? onButtonTap;
  final ValueChanged<String>? onBotCommandTap;
  final ValueChanged<ChatMessage>? onOpenComments;
  final bool showCommentAttachment;
  final ValueChanged<MessageReaction>? onToggleReaction;
  final void Function(ChatMessage message, MessageReaction reaction)?
  onShowReactionUsers;
  final ValueChanged<bool>?
  onRedial; // tap a call log to redial (bool = isVideo)
  /// Cancel an outgoing pending upload (Telegram-style).
  final ValueChanged<ChatMessage>? onCancelSend;
  final void Function(ChatMessage message, int taskId, bool completed)?
  onToggleChecklistTask;
  final void Function(ChatMessage message, List<int> optionIds)? onVotePoll;
  final ValueChanged<ChatMessage>? onOpenForward;
  final ValueChanged<MessageContact>? onOpenContact;
  final ValueChanged<String>? onViaBotTap;
  final bool isRead; // outgoing message read by the peer (✓✓)
  /// Channel posts are always laid out on the left like official Telegram.
  final bool isChannel;

  /// Mobile only: interactive text selection for partial copy.
  final bool textSelectMode;

  /// Mobile: bubble 内文本选区变化时通知父级（空串=无选区），用于显示
  /// 「复制所选 / 取消」操作条；桌面端不使用。
  final ValueChanged<String?>? onTextSelectionChanged;

  final ValueChanged<List<String>>? onTextLinkSelectionChanged;
  final VoidCallback? onRequestTextSelection;

  /// When false the bubble's animated media (tgs sticker, webm sticker, GIF)
  /// is paused/released. The chat transcript drives this from scroll
  /// visibility so off-screen rows stop animating.
  final bool animationsActive;

  /// Separate native-video admission for GIF/MPEG4. A visible GIF row may
  /// still animate custom emoji in its caption while the GIF itself remains
  /// on a static thumbnail because another row owns the decoder slot.
  final bool? gifAnimationsActive;

  @override
  State<MessageBubble> createState() => _MessageBubbleState();
}

class _MessageBubbleState extends State<MessageBubble> {
  VoicePlayer? _voicePlayer;
  final int _accountSlot = TdClient.shared.activeSlot;
  final int _storyClient = TdClient.shared.requestClientId;
  final GlobalKey _bubbleKey = GlobalKey();
  // Decisions belong to the mounted row, not to subsequent server IDs.
  late final _sendShape = messageSendShape(widget.message);
  late final bool _enter = widget.animateEntry;
  bool _hasBuilt = false;
  bool _hadReactions = false;
  bool _hadEdit = false;
  bool _showEditCue = false;
  bool _reactionsAdded = false;
  late final Offset? _entryOrigin = widget.entryOrigin;
  bool _stickerReady = false;
  int? _emojiReplayCycle;
  bool _videoStickerReady = false;
  bool _inlineVideoReady = false;
  bool _musicPressed = false;
  Set<Object>? _pendingPollChoices;

  // IDs survive option reordering. Legacy polls only had integer indices.
  Object _optionKey(MessagePoll poll, int index) {
    final id = poll.options[index].id;
    return id.isEmpty ? index : id;
  }

  List<int> _pollSelection(MessagePoll poll) => [
    for (var i = 0; i < poll.options.length; i++)
      if (_pendingPollChoices?.contains(_optionKey(poll, i)) ??
          poll.options[i].isChosen)
        i,
  ];
  double? _layoutWidth;
  String _selectedText = '';

  @override
  void didUpdateWidget(MessageBubble oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.message.id != message.id ||
        oldWidget.message.chatId != message.chatId ||
        message.poll == null ||
        message.poll!.isClosed) {
      _pendingPollChoices = null;
    }
    if (oldWidget.message.id != widget.message.id ||
        oldWidget.message.voice?.file?.id != widget.message.voice?.file?.id) {
      _voicePlayer?.dispose();
      _voicePlayer = null;
    }
    if (oldWidget.message.video?.id != widget.message.video?.id ||
        oldWidget.message.video?.localPath != widget.message.video?.localPath) {
      _inlineVideoReady = false;
    }
    if (oldWidget.animationsActive && !widget.animationsActive) {
      _inlineVideoReady = false;
    }
    if (!widget.textSelectMode && oldWidget.textSelectMode) {
      _selectedText = '';
      // 退出选择模式时通知父级清空选区状态。
      widget.onTextSelectionChanged?.call('');
      widget.onTextLinkSelectionChanged?.call(const []);
    }
  }

  void _showTextMenu(Offset? anchor) =>
      _handleLongPress(MessageActionSource.normal, anchor);

  void _handleLongPress([
    MessageActionSource source = MessageActionSource.normal,
    Offset? desktopAnchor,
  ]) {
    final box = _bubbleKey.currentContext?.findRenderObject() as RenderBox?;
    Rect? bounds = desktopAnchor == null
        ? null
        : Rect.fromLTWH(desktopAnchor.dx, desktopAnchor.dy, 0, 0);
    if (bounds == null && box != null && box.hasSize) {
      bounds = box.localToGlobal(Offset.zero) & box.size;
    }
    final selected = _selectedText.trim();
    widget.onLongPress?.call(
      message,
      bounds,
      source,
      selected.isEmpty ? null : selected,
    );
  }

  ChatMessage get message => widget.message;

  /// Outgoing as channel/supergroup identity (TDLib chat ids are negative).
  bool get _outgoingAsChatSender {
    final sid = message.senderId;
    return message.isOutgoing && sid != null && sid < 0;
  }

  String get _outgoingAvatarTitle {
    if (_outgoingAsChatSender) {
      return message.senderName ?? widget.peerTitle;
    }
    return widget.meName;
  }

  TdFileRef? get _outgoingAvatarPhoto {
    if (_outgoingAsChatSender) {
      return message.senderPhoto ?? widget.peerPhoto;
    }
    return widget.mePhoto;
  }

  Color _outgoingBubbleFill() {
    // Prefer watch over select: these helpers run from LayoutBuilder callbacks
    // where context.select asserts (context is MessageBubble, not LayoutBuilder).
    final palette = context.colors.outgoingBubble;
    return Color.alphaBlend(
      palette.fill,
      context.colors.background,
    ).withValues(alpha: 1);
  }

  Color _incomingBubbleFill() {
    final c = context.colors;
    return Color.alphaBlend(
      c.bubbleIncoming,
      c.background,
    ).withValues(alpha: 1);
  }

  BoxDecoration _glassBubbleDecoration(bool outgoing) {
    final c = context.colors;
    final decoration = BoxDecoration(
      color: outgoing ? _outgoingBubbleFill() : _incomingBubbleFill(),
      borderRadius: messageBubbleCorners(outgoing),
      border: messageSurfaceBorder(
        brightness: Theme.of(context).brightness,
        color: outgoing
            ? c.outgoingBubble.border.withValues(alpha: .12)
            : surfaceBorder(context),
        width: AppMetric.divider,
      ),
    );
    if (!outgoing) return decoration;
    final themed = Theme.of(context).extension<ConversationBubbleFill>();
    return themed?.decorate(decoration) ?? decoration;
  }

  double _bubbleMaxWidth() {
    final width = _layoutWidth ?? MediaQuery.sizeOf(context).width;
    if (message.contentType == 'messageRichMessage' &&
        message.richBlocks.any((block) => block.photo?.image != null)) {
      return chatMediaMaxWidth(width);
    }
    if (const {
      'messagePhoto',
      'messageVideo',
      'messageAnimation',
    }.contains(message.contentType)) {
      return chatMediaMaxWidth(width);
    }
    return chatBubbleMaxWidth(width);
  }

  double _mediaMaxWidth() {
    final layout = _layoutWidth ?? MediaQuery.sizeOf(context).width;
    // Never exceed the bubble cap — otherwise ConstrainedBox shrinks width on
    // the next frame and the media appears to jump from large → small.
    return math.min(chatMediaMaxWidth(layout), _bubbleMaxWidth());
  }

  @override
  void dispose() {
    _voicePlayer?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (message.isService || message.serviceEvent != null)
      return ServiceMessageRow(
        message: message,
        chatTitle: widget.peerTitle,
        onToggleReaction: widget.onToggleReaction,
        onShowReactionUsers: widget.onShowReactionUsers,
      );
    // A new reaction row should pop only on an already mounted message.
    _reactionsAdded =
        _hasBuilt && !_hadReactions && message.reactions.isNotEmpty;
    _hadReactions = message.reactions.isNotEmpty;
    _showEditCue =
        _hasBuilt && !_hadEdit && message.isEdited && widget.animationsActive;
    _hadEdit = message.isEdited;
    _hasBuilt = true;
    return MessageTypographyScope(child: _buildMessage(context));
  }

  Widget _buildMessage(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      _layoutWidth = constraints.maxWidth.isFinite
          ? constraints.maxWidth
          : MediaQuery.sizeOf(context).width;
      return _row(message.isOutgoing && !widget.isChannel);
    },
  );

  Widget _row(bool outgoing) {
    final body = SwipeReply(
      key: ValueKey(message.id),
      preferChildDrag: message.voice != null,
      onReply: widget.onReply == null || widget.textSelectMode
          ? null
          : () => widget.onReply!(message),
      color: context.chatThemeAccent,
      child: GestureDetector(
        key: _bubbleKey,
        behavior: HitTestBehavior.deferToChild,
        onSecondaryTapUp: widget.onLongPress == null
            ? null
            : (event) => _showTextMenu(event.globalPosition),
        onLongPress:
            widget.onLongPress == null ||
                widget.textSelectMode && _selectedText.trim().isEmpty
            ? null
            : _handleLongPress,
        child: _contentBody(outgoing),
      ),
    );
    final content = ConstrainedBox(
      constraints: BoxConstraints(maxWidth: _bubbleMaxWidth()),
      child: !_enter
          ? body
          : MotionCue(
              initial: true,
              origin: _entryOrigin,
              shape: outgoing ? _sendShape : SendShape.text,
              kind: outgoing ? MotionKind.send : MotionKind.receive,
              anchor: outgoing ? Alignment.bottomRight : Alignment.bottomLeft,
              child: RepaintBoundary(child: body),
            ),
    );

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: outgoing
            ? [
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      Flexible(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: content,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onAvatarTap?.call(message),
                  child: PhotoAvatar(
                    title: _outgoingAvatarTitle.l10n(context),
                    photo: _outgoingAvatarPhoto,
                    size: 38,
                  ),
                ),
              ]
            : [
                if (!widget.isChannel) ...[
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => widget.onAvatarTap?.call(message),
                    onLongPress: () => widget.onAvatarLongPress?.call(message),
                    onSecondaryTap: () =>
                        widget.onAvatarLongPress?.call(message),
                    child: PhotoAvatar(
                      title: widget.isGroup
                          ? (message.senderName ?? widget.peerTitle)
                          : widget.peerTitle,
                      photo: widget.isGroup
                          ? message.senderPhoto
                          : widget.peerPhoto,
                      size: 38,
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (_showSenderHeader && !_isBubbleBackgroundContent)
                        Padding(
                          padding: const EdgeInsets.only(left: 4, bottom: 3),
                          child: _senderHeaderRow()!,
                        )
                      else if (_viaBotLabel() != null)
                        Padding(
                          padding: const EdgeInsets.only(left: 4, bottom: 3),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: _viaBotChip(),
                          ),
                        ),
                      Row(children: [Flexible(child: content)]),
                    ],
                  ),
                ),
              ],
      ),
    );
  }

  /// Received group messages show a sender name / title row. Media & stickers
  /// keep it above the bubble; bubble-background types render it inside.
  bool get _showSenderHeader =>
      widget.isGroup &&
      !widget.isChannel &&
      !message.isOutgoing &&
      message.senderName != null;

  /// True for content that paints a bubble/card background (text, call, dice,
  /// voice, file, music, location, poll, checklist, gift). Media and stickers
  /// have no bubble background, so their sender row stays outside.
  bool get _isBubbleBackgroundContent =>
      message.isCall ||
      message.isDice ||
      message.document != null ||
      message.music != null ||
      message.location != null ||
      message.contact != null ||
      message.voice != null ||
      message.checklist != null ||
      message.poll != null ||
      message.isGift ||
      (message.animatedSticker == null &&
          message.videoSticker == null &&
          message.video == null &&
          message.image == null &&
          message.stickerFileId == null);

  /// Sender name + admin custom title (RoleTag) + via-bot + premium status.
  /// Rendered either above the bubble (media/stickers) or inside it
  /// (bubble-background types). Colors match the previous above-bubble row.
  Widget? _senderHeaderRow() => !_showSenderHeader
      ? null
      : MessageSenderHeader(
          message: message,
          animationsActive: widget.animationsActive,
          onViaBotTap: widget.onViaBotTap,
        );

  String? _viaBotLabel() => (message.viaBotUsername?.trim().isEmpty ?? true)
      ? null
      : message.viaBotUsername!.trim();
  Widget _viaBotChip() =>
      MessageViaBot(username: _viaBotLabel()!, onTap: widget.onViaBotTap);

  Widget _reactionChips({required bool onBubble, required bool outgoing}) {
    return MessageReactionWrap(
      children: [
        for (final r in message.reactions)
          MessageReactionChip(
            key: ValueKey((r.isPaid, r.customEmojiId, r.emoji)),
            animateAddition: _reactionsAdded,
            reaction: r,
            outgoing: outgoing,
            onBubble: onBubble,
            showAvatars: widget.isGroup,
            active: widget.animationsActive,
            onTap: () => widget.onToggleReaction?.call(r),
            onLongPress: () => widget.onShowReactionUsers?.call(message, r),
            onSecondaryTap: () => widget.onShowReactionUsers?.call(message, r),
          ),
      ],
    );
  }

  // MARK: - Content router

  Widget _contentBody(bool outgoing) {
    late final Widget body;
    // Text bubbles paint the reply quote inside their decoration; everything
    // else gets it wrapped above the content (stickers / media / files).
    var replyOutside = true;
    if (message.isCall) {
      body = _callBubble(outgoing);
      return _withButtonRows(
        _withFloatingMeta(_wrapReplyQuote(body, outgoing), outgoing),
        outgoing,
      );
    }
    if (message.animatedSticker != null) {
      final s = _stickerSize();
      body = SizedBox(
        width: s.width,
        height: s.height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (message.image != null && !_stickerReady)
              TDImage(
                photo: message.image,
                cacheWidth: _cachePx(s.width),
                cacheHeight: _cachePx(s.height),
              ),
            AnimatedStickerView(
              file: message.animatedSticker!,
              playbackCycle: message.isAnimatedEmoji ? _emojiReplayCycle : null,
              releaseImmediately: message.isAnimatedEmoji,
              placeholder: message.isAnimatedEmoji
                  ? Center(
                      child: Text(
                        message.text,
                        style: TextStyle(fontSize: s.width * .75),
                      ),
                    )
                  : null,
              fallback: message.image,
              onReady: () {
                if (!_stickerReady && mounted) {
                  setState(() => _stickerReady = true);
                }
              },
              active: widget.animationsActive,
              playbackMode: AnimationPlaybackMode.oncePerVisibility,
              lazyLoad: true,
              physicalSize: _cachePx(s.width),
            ),
          ],
        ),
      );
      return _withButtonRows(
        _withFloatingMeta(
          _wrapReplyQuote(_stickerTap(body), outgoing),
          outgoing,
        ),
        outgoing,
      );
    }
    if (message.videoSticker != null) {
      final s = _stickerSize();
      body = SizedBox(
        width: s.width,
        height: s.height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            // Static thumbnail until the webm decodes its first frame.
            if (message.image != null && !_videoStickerReady)
              TDImage(
                photo: message.image,
                cacheWidth: _cachePx(s.width),
                cacheHeight: _cachePx(s.height),
              ),
            VideoStickerView(
              key: message.isAnimatedEmoji ? ValueKey(_emojiReplayCycle) : null,
              file: message.videoSticker!,
              fallback: message.image,
              onReady: () {
                if (!_videoStickerReady && mounted) {
                  setState(() => _videoStickerReady = true);
                }
              },
              active: widget.animationsActive,
              playbackMode: AnimationPlaybackMode.oncePerVisibility,
            ),
          ],
        ),
      );
      return _withButtonRows(
        _withFloatingMeta(
          _wrapReplyQuote(_stickerTap(body), outgoing),
          outgoing,
        ),
        outgoing,
      );
    }
    if (message.isOneTimeNote || message.videoNote != null) {
      body = Container(
        decoration: _glassBubbleDecoration(outgoing),
        padding: const EdgeInsets.all(12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_senderHeaderRow() case final header?) header,
            TextButton.icon(
              icon: Icon(
                message.isOneTimeNote
                    ? Icons.looks_one_outlined
                    : Icons.play_circle,
              ),
              label: Text(
                AppStrings.t(
                  message.isOneTimeNote
                      ? AppStringKeys.oneTimeNote
                      : AppStringKeys.tdMessageVideoMessage,
                ),
              ),
              onPressed: message.isOneTimeNote && outgoing
                  ? null
                  : () => openPrivateNote(context, message, _accountSlot),
            ),
            if (_showMessageMeta)
              _messageMetaRow(
                outgoing: outgoing,
                color: _inlineMetaColor(outgoing),
                compactSignature: true,
              ),
          ],
        ),
      );
    } else if (message.isDice) {
      body = _diceBubble(outgoing);
    } else if (message.isAnimation && message.video != null) {
      body = _animationContent(outgoing);
    } else if (message.video != null) {
      body = _videoContent(outgoing);
    } else if (message.stickerFileId != null && message.image != null) {
      body = _staticStickerContent(message.image!);
    } else if (message.document != null) {
      // Documents must win over [message.image]: video/image files often ship
      // a thumbnail in `image`, but opening them as photos breaks the viewer.
      body = _fileCard(message.document!, outgoing);
    } else if (message.image != null) {
      body = _imageContent(message.image!, outgoing);
    } else if (message.music != null) {
      body = _musicCard(message.music!, outgoing);
    } else if (message.location != null) {
      body = _locationBubble(message.location!);
    } else if (message.contact != null) {
      body = _contactCard(message.contact!, outgoing);
    } else if (message.voice != null) {
      body = _voiceBubble(message.voice!, outgoing);
    } else if (message.product case final product?) {
      body = _productCard(product, outgoing);
    } else if (message.checklist != null) {
      body = _checklistCard(message.checklist!, outgoing);
    } else if (message.poll != null) {
      body = _pollCard(message.poll!, outgoing);
    } else if (message.isGift) {
      body = GiftBubble(
        message: message,
        outgoing: outgoing,
        maxWidth: _bubbleMaxWidth(),
        senderHeader: _senderHeaderRow(),
        footer: _messageFooter(outgoing),
        active: widget.animationsActive,
      );
    } else {
      body = _textBubble(_displayText, outgoing);
      replyOutside = false;
    }
    final content = replyOutside ? _wrapReplyQuote(body, outgoing) : body;
    return _withButtonRows(_withFloatingMeta(content, outgoing), outgoing);
  }

  /// Reply quote above stickers / media / files (text keeps it inside the bubble).

  Future<void> _retryQuote(ChatMessage current) async {
    if (widget.replyQuoteUpdates != null) {
      widget.replyQuoteUpdates!.retry(current.id);
      return;
    }
    setState(() => current.replyQuoteState = ReplyQuoteState.resolving);
    await resolveReplyQuotes([current], chatId: current.chatId ?? 0);
    if (mounted) setState(() {});
  }

  Widget _quoteRegion(bool outgoing) => ReplyQuoteRegion(
    message: message,
    updates: widget.replyQuoteUpdates,
    builder: (current) {
      if (!current.hasReplyQuoteContent &&
          !current.hasReplyQuotePending &&
          current.replyQuoteState != ReplyQuoteState.failed)
        return const SizedBox.shrink();
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (current.hasReplyQuotePending)
            _replyQuotePlaceholder(outgoing)
          else if (current.hasReplyQuoteContent)
            _replyQuote(outgoing, quoteMessage: current),
          if (current.replyQuoteState == ReplyQuoteState.failed)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () => _retryQuote(current),
                icon: const Icon(NavoGlyph.arrowsRotate, size: 16),
                label: Text(AppStrings.t(AppStringKeys.summaryRetry)),
              ),
            ),
          const SizedBox(height: 5),
        ],
      );
    },
  );

  Widget _wrapReplyQuote(Widget child, bool outgoing) {
    final quote = shouldShowReplyQuote(
      message,
      threadRoots: widget.replyQuoteRoots,
    );
    final forward =
        _hasForwardOrigin &&
        (message.isGift ||
            message.isDice ||
            message.music != null ||
            message.location != null ||
            message.videoNote != null ||
            message.stickerFileId != null ||
            message.animatedSticker != null ||
            message.videoSticker != null);
    if (!quote && !forward) return child;
    return Column(
      crossAxisAlignment: outgoing
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (forward)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: _forwardHeader(false),
          ),
        if (quote)
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: _bubbleMaxWidth()),
            child: _quoteRegion(outgoing),
          ),
        child,
      ],
    );
  }

  Widget _withFloatingMeta(Widget child, bool outgoing) {
    final show = context.watch<ThemeController>().showMessageMetaIndicators;
    final hasReactions = _hasReactions;
    // Text embeds time/ticks inline; photo/video/GIF overlay inside
    // _mediaWithCaption. Stickers also carry an [image] thumbnail but do NOT
    // go through _mediaWithCaption — they need the floating Stack below.
    // Document previews also keep [image] but use _fileCard, not media overlay.
    final mediaMetaAlreadyInChild =
        message.document == null &&
        (message.image != null || message.video != null) &&
        message.animatedSticker == null &&
        message.videoSticker == null &&
        message.stickerFileId == null;
    // Document cards always own their metadata: without a caption it is the
    // DocumentFileRow trailing widget; with a caption/reactions it is the
    // shared caption/footer region. Adding floating meta here produced two
    // overlapping timestamps on file messages.
    final contentOwnsMeta =
        message.voice != null ||
        message.document != null ||
        (message.music != null && _caption() != null);
    if (_usesInlineMeta || mediaMetaAlreadyInChild || contentOwnsMeta) {
      return child;
    }
    if (!show && !hasReactions) return child;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Padding(
          padding: EdgeInsets.only(bottom: hasReactions ? 30 : 0),
          child: child,
        ),
        if (hasReactions)
          Positioned(
            left: 8,
            right: 8,
            bottom: 6,
            child: _reactionChips(onBubble: true, outgoing: outgoing),
          ),
        if (show)
          Positioned(
            right: 6,
            bottom: 6,
            child: _floatingMeta(outgoing, onMedia: _usesMediaMetaPill),
          ),
      ],
    );
  }

  bool get _usesInlineMeta {
    if (message.isCall) return true;
    if (message.isGift) return true;
    if (message.image != null || message.video != null) return false;
    if (message.animatedSticker != null || message.videoSticker != null) {
      return false;
    }
    if (message.diceEmoji != null) return false;
    if (message.document != null ||
        message.music != null ||
        message.voice != null ||
        message.location != null ||
        message.contact != null) {
      return false;
    }
    if (message.stickerFileId != null) return false;
    return true;
  }

  bool get _usesMediaMetaPill =>
      message.image != null ||
      message.video != null ||
      message.animatedSticker != null ||
      message.videoSticker != null ||
      message.stickerFileId != null;

  bool get _showMessageMeta =>
      context.watch<ThemeController>().showMessageMetaIndicators;

  Widget _floatingMeta(bool outgoing, {required bool onMedia}) {
    final c = context.colors;
    final Color fg;
    final Color? bg;
    if (onMedia) {
      fg = Colors.white;
      bg = Colors.black.withValues(alpha: 0.45);
    } else if (outgoing) {
      fg = context.colors.outgoingBubble.primary;
      bg = null;
    } else {
      fg = c.textTertiary;
      bg = c.card.withValues(alpha: 0.72);
    }
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: onMedia ? 5 : 0,
            vertical: onMedia ? 2 : 0,
          ),
          child: _messageMetaRow(
            outgoing: outgoing,
            color: fg,
            compactSignature: true,
          ),
        ),
      ),
    );
  }

  /// Views + time + edited + delivery ticks (Telegram-style trailing meta).
  Widget _messageMetaRow({
    required bool outgoing,
    required Color color,
    bool compactSignature = false,
  }) => MessageMetadataRegion(
    message: message,
    updates: MessageMetadataScope.of(context),
    builder: (current) => MessageMeta(
      message: MessageMetaSnapshot.fromMessage(current),
      animateEdit: _showEditCue,
      outgoing: outgoing,
      color: color,
      isRead:
          MessageMetadataScope.of(context)?.isRead(current) ?? widget.isRead,
      isChannel: widget.isChannel,
      maxWidth: _bubbleMaxWidth(),
      compactSignature: compactSignature,
    ),
  );

  Widget _stickerTap(Widget child) => message.isAnimatedEmoji
      ? AnimatedEmojiInteraction(
          key: ValueKey((_accountSlot, message.chatId, message.id)),
          chatId: message.chatId ?? 0,
          messageId: message.id,
          emoji: message.text,
          active: widget.animationsActive,
          onReplay: (cycle) {
            if (mounted) setState(() => _emojiReplayCycle = cycle);
          },
          child: child,
        )
      : GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => widget.onOpenSticker?.call(message),
          child: child,
        );

  Widget _withButtonRows(Widget body, bool outgoing) {
    final showComments =
        widget.showCommentAttachment &&
        (message.commentCount > 0 || message.hasCommentThread);
    // When caption is grouped into the media glass bubble, or this is a plain
    // text bubble, the comment footer is painted inside that chrome.
    final commentsInMediaBubble =
        showComments && _groupsMediaCaption(_caption());
    final commentsInTextBubble = showComments && _isPlainTextCommentHost;
    final attachComments =
        showComments && !commentsInMediaBubble && !commentsInTextBubble;
    final hasInlineButtons = message.buttonRows.any(
      (row) => row.any((button) => !button.isReplyKeyboard),
    );
    if (!hasInlineButtons && !attachComments) return body;
    final chromeWidth = _bubbleMaxWidth();
    final c = context.colors;
    final radius = BorderRadius.circular(AppRadius.bubble);

    final Widget messageBlock;
    if (attachComments) {
      // Official: Leave-a-comment sits in the same card as the post, not a
      // separate pill under a gap.
      messageBlock = Container(
        width: chromeWidth,
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: radius,
          border: messageSurfaceBorder(
            brightness: Theme.of(context).brightness,
            color: c.divider.withValues(alpha: 0.7),
            width: 0.5,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            body,
            Divider(
              height: 0.5,
              thickness: 0.5,
              color: c.divider.withValues(alpha: 0.7),
            ),
            _commentThreadFooter(outgoing),
          ],
        ),
      );
    } else {
      messageBlock = SizedBox(width: chromeWidth, child: body);
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: outgoing
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        messageBlock,
        if (hasInlineButtons) ...[
          const SizedBox(height: 6),
          SizedBox(width: chromeWidth, child: _buttonRows(outgoing)),
        ],
      ],
    );
  }

  bool get _attachCommentsInBubble =>
      widget.showCommentAttachment &&
      (message.commentCount > 0 || message.hasCommentThread);

  /// Text-only channel posts: comment footer lives inside [_textBubble].
  bool get _isPlainTextCommentHost =>
      !message.isCall &&
      !message.isDice &&
      !message.isAnimation &&
      message.animatedSticker == null &&
      message.videoSticker == null &&
      message.stickerFileId == null &&
      message.video == null &&
      message.document == null &&
      message.image == null &&
      message.music == null &&
      message.location == null &&
      message.contact == null &&
      message.voice == null &&
      message.checklist == null &&
      message.poll == null;

  bool get _hasReactions => message.reactions.isNotEmpty;

  /// The common bottom-right anchor used by card types that render their own
  /// chrome. Reactions stay on the left while views/time/edit/delivery state
  /// remain pinned to the trailing edge.
  Widget? _messageFooter(bool outgoing) {
    final Widget content;
    if (_hasReactions) {
      content = _inBubbleReactionRow(outgoing, showMeta: _showMessageMeta);
    } else {
      if (!_showMessageMeta) return null;
      content = Align(
        alignment: Alignment.centerRight,
        child: _messageMetaRow(
          outgoing: outgoing,
          color: _inlineMetaColor(outgoing),
        ),
      );
    }
    return Padding(padding: const EdgeInsets.only(top: 6), child: content);
  }

  /// Official: reaction pills sit inside the bubble bottom-left, meta right.
  Widget _inBubbleReactionRow(bool outgoing, {required bool showMeta}) {
    final reactions = _reactionChips(onBubble: true, outgoing: outgoing);
    if (!showMeta) return reactions;
    return MessageBodyLayout(
      body: reactions,
      footer: _messageMetaRow(
        outgoing: outgoing,
        color: _inlineMetaColor(outgoing),
      ),
    );
  }

  Widget _commentThreadFooter(bool outgoing) => MessageCommentsContent(
    message: message,
    isChannel: widget.isChannel,
    onOpen: widget.onOpenComments,
  );

  Widget _buttonRows(bool outgoing) {
    final rows = message.buttonRows
        .map((row) => row.where((b) => !b.isReplyKeyboard).toList())
        .where((row) => row.isNotEmpty)
        .toList();
    if (rows.isEmpty) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var i = 0; i < rows.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var j = 0; j < rows[i].length; j++) ...[
                if (j > 0) const SizedBox(width: 6),
                Expanded(child: _buttonCell(rows[i][j], outgoing)),
              ],
            ],
          ),
        ],
      ],
    );
  }

  bool _isLinkLikeInlineButton(MessageButton button) {
    if (button.isWebApp) return true;
    if ((button.url ?? '').isNotEmpty) return true;
    if ((button.copyText ?? '').isNotEmpty) return true;
    if ((button.switchInlineQuery ?? '').isNotEmpty) return true;
    switch (button.type) {
      case 'inlineKeyboardButtonTypeUrl':
      case 'inlineKeyboardButtonTypeLoginUrl':
      case 'inlineKeyboardButtonTypeSwitchInline':
      case 'inlineKeyboardButtonTypeSwitchInlineChosenChats':
      case 'inlineKeyboardButtonTypeCopyText':
      case 'inlineKeyboardButtonTypeUser':
        return true;
      default:
        return false;
    }
  }

  Widget _buttonCell(MessageButton button, bool outgoing, {bool rich = false}) {
    final c = context.colors;
    final radius = BorderRadius.circular(rich ? 24 : AppRadius.control);
    // Inline keyboard sits on the chat canvas under the bubble (not inside it),
    // so day-mode outgoing must not use white-on-translucent styling.
    final primary = button.style == 'buttonStylePrimary';
    final bg = primary
        ? context.chatThemeAccent
        : rich
        ? c.textPrimary.withValues(alpha: 0.045)
        : c.card;
    final fg = primary
        ? context.chatThemeAccentForeground
        : rich
        ? c.textPrimary
        : _isLinkLikeInlineButton(button)
        ? c.linkBlue
        : c.textPrimary;
    final border = c.divider.withValues(alpha: 0.65);
    return Material(
      color: bg,
      borderRadius: radius,
      child: InkWell(
        borderRadius: radius,
        onTap: button.disabled
            ? null
            : () => widget.onButtonTap?.call(message, button),
        child: Container(
          constraints: const BoxConstraints(minHeight: 36),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
          decoration: BoxDecoration(
            borderRadius: radius,
            border: rich ? null : Border.all(color: border, width: 0.5),
          ),
          child: ButtonLabelText(
            button.text,
            style: AppTextStyle.footnote(
              fg,
              weight: AppTextWeight.semibold,
            ).copyWith(fontSize: 13.5, height: 1.25),
          ),
        ),
      ),
    );
  }

  // MARK: - Text bubble

  Widget _diceBubble(bool outgoing) {
    final c = context.colors;
    final value = message.diceValue;
    final senderHeader = _senderHeaderRow();
    return Container(
      constraints: BoxConstraints(maxWidth: _bubbleMaxWidth()),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 11),
      decoration: _glassBubbleDecoration(outgoing),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (senderHeader != null) ...[
            senderHeader,
            const SizedBox(height: 2),
          ],
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0.88, end: 1),
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutBack,
            builder: (context, scale, child) =>
                Transform.scale(scale: scale, child: child),
            child: Text(
              message.diceEmoji ?? message.text,
              style: const TextStyle(fontSize: 64, height: 1),
            ),
          ),
          if (value != null) ...[
            const SizedBox(height: 6),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
              decoration: BoxDecoration(
                color: outgoing
                    ? context.colors.outgoingBubble.primary.withValues(
                        alpha: 0.16,
                      )
                    : c.searchFill,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '$value',
                style: AppTextStyle.footnote(
                  outgoing
                      ? context.colors.outgoingBubble.primary
                      : c.textSecondary,
                  weight: AppTextWeight.bold,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _htmlWidget(MessageHtmlWidget media, bool outgoing) =>
      TelegramWidgetView(
        key: ValueKey(('html-widget', message.id)),
        media: media,
        chatId: message.chatId ?? 0,
        messageId: message.id,
        maxWidth: _bubbleMaxWidth() - 24,
        active: widget.animationsActive,
        chatType: widget.isChannel
            ? 'channel'
            : widget.isGroup
            ? 'group'
            : 'private',
        outgoing: outgoing,
      );

  Widget _textBubble(
    String text,
    bool outgoing, {
    bool includeReply = true,
    bool includeForward = true,
  }) {
    final c = context.colors;
    final baseColor = outgoing
        ? context.colors.outgoingBubble.primary
        : c.bubbleIncomingText;
    final linkColor = outgoing
        ? context.colors.outgoingBubble.link
        : c.linkBlue;
    final emojiOnly =
        message.image == null &&
        message.video == null &&
        message.document == null &&
        message.music == null &&
        _isEmojiOnlyText(text);
    final textFontSize = emojiOnly ? 34.0 : MessagePresentationStyle.bodySize;
    final hasReactions = _hasReactions;
    final hasTranslationBlock =
        message.isTranslating || (message.translationText?.isNotEmpty ?? false);
    final appendMeta =
        _showMessageMeta && !hasReactions && !hasTranslationBlock;
    final attachComments = _attachCommentsInBubble && _isPlainTextCommentHost;
    final footer = hasReactions ? _messageFooter(outgoing) : null;
    final textWidgets = _richTextWidgets(
      text,
      baseColor,
      linkColor,
      outgoing,
      null,
      textFontSize,
      appendMeta,
    );
    final textAndBlocks = GestureDetector(
      behavior: HitTestBehavior.translucent,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (message.storyReference case final ref?)
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: () {
                  if (!TdClient.shared.isClientActiveForSlot(
                    _accountSlot,
                    _storyClient,
                  ))
                    return;
                  NavoRouter.pushPage<void>(
                    context,
                    StoryViewerView(
                      chatId: ref.poster,
                      storyIds: [ref.id],
                      expectedClientId: _storyClient,
                    ),
                  );
                },
                icon: const Icon(Icons.auto_stories_outlined, size: 18),
                label: Text(AppStrings.t(AppStringKeys.channelStatsStory)),
              ),
            ),
          if (message.contentType != 'messageRichMessage' ||
              message.richBlocks.isEmpty)
            ...textWidgets,
          if (message.richBlocks.isNotEmpty) ...[
            if (text.isNotEmpty) const SizedBox(height: 8),
            ..._richBlockWidgets(message.richBlocks, outgoing),
            if (message.contentType == 'messageRichMessage' && appendMeta)
              Align(
                alignment: Alignment.centerRight,
                child: _messageMetaRow(
                  outgoing: outgoing,
                  color: _inlineMetaColor(outgoing),
                ),
              ),
          ],
        ],
      ),
    );
    // When the comment footer is fused into this card, lock width to the bubble
    // cap — otherwise a shrink-wrapped Column can leave the footer Row without a
    // stable max width and overflow by ~footer height (~37px) on the trailing edge.
    final inner = Padding(
      // Match official Telegram text-bubble insets (compact single-line height).
      padding: emojiOnly
          ? const EdgeInsets.symmetric(horizontal: 10, vertical: 6)
          : MessagePresentationStyle.contentPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (includeForward && _hasForwardOrigin) ...[
            _forwardHeader(outgoing),
            const SizedBox(height: 3),
          ],
          if (includeReply &&
              shouldShowReplyQuote(
                message,
                threadRoots: widget.replyQuoteRoots,
              ))
            _quoteRegion(outgoing),
          if (message.linkPreview?.showAboveText ?? false) ...[
            _linkPreviewOrThemePack(outgoing),
            if (text.isNotEmpty) const SizedBox(height: 6),
          ],
          if (message.game case final game?) ...[
            _linkPreviewCard(
              game.cover,
              outgoing,
              onTap: () {
                for (final row in message.buttonRows) {
                  for (final button in row) {
                    if (button.type == 'inlineKeyboardButtonTypeCallbackGame') {
                      widget.onButtonTap?.call(message, button);
                      return;
                    }
                  }
                }
              },
            ),
            if (text.isNotEmpty) const SizedBox(height: 7),
          ],
          if (message.htmlWidget case final media? when !media.captionAbove)
            _htmlWidget(media, outgoing),
          textAndBlocks,
          if (message.htmlWidget case final media? when media.captionAbove)
            _htmlWidget(media, outgoing),
          if (_shouldShowThemePackBelowText ||
              (message.linkPreview != null &&
                  !message.linkPreview!.showAboveText)) ...[
            if (text.isNotEmpty || message.richBlocks.isNotEmpty)
              const SizedBox(height: 7),
            _linkPreviewOrThemePack(outgoing),
          ],
          if (message.isTranslating ||
              (message.translationText?.isNotEmpty ?? false)) ...[
            const SizedBox(height: 7),
            _translationBlock(
              outgoing,
              appendMeta: _showMessageMeta && !hasReactions,
            ),
          ],
          ?footer,
        ],
      ),
    );
    final hasInlineCustomEmoji =
        message.textEntities.any((e) => e.isCustomEmoji) ||
        message.translationEntities.any((e) => e.isCustomEmoji);
    final hasInlineMath =
        message.textEntities.any((e) => e.isMathematicalExpression) ||
        message.translationEntities.any((e) => e.isMathematicalExpression);
    final useIntrinsicWidth =
        !attachComments &&
        !(includeReply &&
            (message.hasReplyQuoteContent || message.hasReplyQuotePending)) &&
        !(includeForward && _hasForwardOrigin) &&
        message.linkPreview == null &&
        message.game == null &&
        message.htmlWidget == null &&
        message.richBlocks.isEmpty &&
        // WidgetSpans that embed LayoutBuilder / complex paint (custom emoji,
        // LaTeX) cannot be measured by IntrinsicWidth dry layout.
        !hasInlineCustomEmoji &&
        !hasInlineMath &&
        // The reaction row contains a Flexible + meta Row (end-aligned), which
        // cannot be reliably measured / resolved in an unbounded IntrinsicWidth
        // dry layout.
        !hasReactions;
    // IntrinsicWidth must wrap the stretch Column — not sit inside it.
    // CrossAxisAlignment.stretch passes constraints.maxWidth to children, which
    // forces an inner IntrinsicWidth to the bubble cap and defeats shrink-wrap.
    Widget column = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        inner,
        if (attachComments) ...[
          Divider(
            height: 0.5,
            thickness: 0.5,
            color: c.divider.withValues(alpha: 0.7),
          ),
          _commentThreadFooter(outgoing),
        ],
      ],
    );
    if (useIntrinsicWidth) {
      column = IntrinsicWidth(child: column);
    }
    final senderHeader = _senderHeaderRow();
    return Container(
      width: attachComments ? _bubbleMaxWidth() : null,
      constraints: BoxConstraints(maxWidth: _bubbleMaxWidth()),
      clipBehavior: attachComments ? Clip.antiAlias : Clip.none,
      decoration: _glassBubbleDecoration(outgoing),
      // Sender row sits inside the bubble but OUTSIDE the intrinsic-width
      // content, so the shrink-wrap measurement stays intact.
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (senderHeader != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 6, 10, 0),
              child: senderHeader,
            ),
            const SizedBox(height: 3),
          ],
          column,
        ],
      ),
    );
  }

  bool _isEmojiOnlyText(String text) {
    final stripped = text.replaceAll(RegExp(r'\s+'), '');
    if (stripped.isEmpty) return false;
    var count = 0;
    for (final cluster in stripped.characters) {
      if (!_isEmojiCluster(cluster)) return false;
      count++;
    }
    return count > 1;
  }

  bool _isEmojiCluster(String cluster) {
    final runes = cluster.runes.toList();
    final keycap = runes.contains(0x20E3);
    for (final rune in runes) {
      if (_isEmojiModifier(rune)) continue;
      if (keycap && _isKeycapBase(rune)) continue;
      if (!_isEmojiCodepoint(rune)) return false;
    }
    return true;
  }

  bool _isEmojiModifier(int rune) =>
      rune == 0x200D ||
      rune == 0xFE0E ||
      rune == 0xFE0F ||
      rune == 0x20E3 ||
      (rune >= 0x1F3FB && rune <= 0x1F3FF);

  bool _isKeycapBase(int rune) =>
      (rune >= 0x30 && rune <= 0x39) || rune == 0x23 || rune == 0x2A;

  bool _isEmojiCodepoint(int rune) =>
      rune == 0x00A9 ||
      rune == 0x00AE ||
      rune == 0x203C ||
      rune == 0x2049 ||
      rune == 0x2122 ||
      rune == 0x2139 ||
      rune == 0x3030 ||
      rune == 0x303D ||
      rune == 0x3297 ||
      rune == 0x3299 ||
      (rune >= 0x2194 && rune <= 0x21AA) ||
      (rune >= 0x2300 && rune <= 0x23FF) ||
      (rune >= 0x2600 && rune <= 0x27BF) ||
      (rune >= 0x2934 && rune <= 0x2935) ||
      (rune >= 0x1F000 && rune <= 0x1FAFF);

  List<Widget> _richBlockWidgets(List<RichMessageBlock> blocks, bool outgoing) {
    final widgets = <Widget>[];
    for (final block in blocks) {
      if (widgets.isNotEmpty) widgets.add(const SizedBox(height: 8));
      if (block.isTable) {
        widgets.add(_richTableBlock(block, outgoing));
      } else if (block.isMath) {
        widgets.add(_richMathBlock(block.mathExpression!, outgoing));
      } else if (block.photo?.image case final image?) {
        final media = block.photo!;
        widgets.add(
          LayoutBuilder(
            builder: (context, constraints) {
              final width = math.min(_mediaMaxWidth(), constraints.maxWidth);
              final natural = _fitSize(
                width: media.width,
                height: media.height,
                maxWidth: width,
                maxHeight: chatMediaMaxHeight(width),
                fallback: Size(width, width * 0.72),
              );
              final size = chatCaptionMediaSize(natural, width, grouped: true);
              return Align(
                alignment: Alignment.centerLeft,
                child: GestureDetector(
                  key: ValueKey(('rich-photo', message.id, image.id)),
                  behavior: HitTestBehavior.opaque,
                  onTap: () => widget.onOpenRichImage?.call(message, image),
                  child: SizedBox(
                    width: size.width,
                    height: size.height,
                    child: _attachmentPoster(
                      image,
                      size,
                      7,
                      sourceWidth: media.width,
                      sourceHeight: media.height,
                    ),
                  ),
                ),
              );
            },
          ),
        );
      } else if (block.buttons.isNotEmpty) {
        widgets.add(
          Row(
            children: [
              for (var i = 0; i < block.buttons.length; i++) ...[
                if (i > 0) const SizedBox(width: 6),
                Expanded(
                  child: _buttonCell(block.buttons[i], outgoing, rich: true),
                ),
              ],
            ],
          ),
        );
      } else if (block.text.isNotEmpty) {
        widgets.addAll(
          _richTextWidgets(
            block.text,
            outgoing
                ? context.colors.outgoingBubble.primary
                : context.colors.bubbleIncomingText,
            outgoing
                ? context.colors.outgoingBubble.link
                : context.colors.linkBlue,
            outgoing,
            block.entities,
          ),
        );
      }
    }
    return widgets;
  }

  Widget _richMathBlock(String expression, bool outgoing) {
    final c = context.colors;
    final base = outgoing
        ? context.colors.outgoingBubble.primary
        : c.textPrimary;
    final fill = outgoing
        ? context.colors.outgoingBubble.primary.withValues(alpha: 0.14)
        : c.searchFill.withValues(alpha: 0.72);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(AppRadius.bubble),
        border: Border.all(
          color: outgoing
              ? context.colors.outgoingBubble.primary.withValues(alpha: 0.14)
              : c.divider.withValues(alpha: 0.8),
        ),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: _LatexView(
          expression: expression,
          style: AppTextStyle.body(base),
          display: true,
        ),
      ),
    );
  }

  Widget _richTableBlock(RichMessageBlock block, bool outgoing) {
    final c = context.colors;
    final base = outgoing
        ? context.colors.outgoingBubble.primary
        : c.textPrimary;
    final secondary = outgoing
        ? context.colors.outgoingBubble.secondary
        : c.textSecondary;
    final link = outgoing ? context.colors.outgoingBubble.link : c.linkBlue;
    final border = outgoing
        ? context.colors.outgoingBubble.primary.withValues(alpha: 0.22)
        : c.divider.withValues(alpha: 0.9);
    final headerFill = outgoing
        ? context.colors.outgoingBubble.primary.withValues(alpha: 0.16)
        : base.withValues(alpha: 0.045);
    final cellFill = outgoing
        ? context.colors.outgoingBubble.primary.withValues(alpha: 0.07)
        : c.card.withValues(alpha: 0.88);
    final maxColumns = block.tableRows.fold<int>(
      0,
      (max, row) => row.length > max ? row.length : max,
    );
    if (maxColumns == 0) return const SizedBox.shrink();
    final rows = <TableRow>[];
    for (var rowIndex = 0; rowIndex < block.tableRows.length; rowIndex++) {
      final row = block.tableRows[rowIndex];
      rows.add(
        TableRow(
          children: [
            for (var column = 0; column < maxColumns; column++)
              _richTableCell(
                column < row.length ? row[column] : null,
                base: base,
                link: link,
                secondary: secondary,
                fill:
                    column < row.length &&
                        (row[column].isHeader || rowIndex.isEven)
                    ? headerFill
                    : cellFill,
              ),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (block.caption.isNotEmpty) ...[
          ..._richTextWidgets(
            block.caption,
            base,
            link,
            outgoing,
            block.captionEntities,
          ),
          const SizedBox(height: 6),
        ],
        ClipRRect(
          borderRadius: BorderRadius.circular(AppRadius.small),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SizedBox(
              width: math.max(240, _bubbleMaxWidth() - 28),
              child: Table(
                defaultColumnWidth: const FlexColumnWidth(),
                columnWidths: maxColumns == 2
                    ? const {0: FlexColumnWidth(1), 1: FlexColumnWidth(2)}
                    : const {},
                border: TableBorder.all(color: border, width: 0.8),
                children: rows,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _richTableCell(
    RichMessageTableCell? cell, {
    required Color base,
    required Color link,
    required Color secondary,
    required Color fill,
  }) {
    final text = cell?.text ?? '';
    return Container(
      constraints: const BoxConstraints(minWidth: 72, maxWidth: 180),
      color: fill,
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
      child: text.isEmpty
          ? Text('', style: AppTextStyle.footnote(secondary))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: _richTextWidgets(
                text,
                base,
                link,
                false,
                cell?.entities ?? const [],
                MessagePresentationStyle.bodySize,
              ),
            ),
    );
  }

  Widget _translationBlock(bool outgoing, {bool appendMeta = false}) =>
      MessageTranslationContent(
        message: message,
        outgoing: outgoing,
        onToggle: _toggleTranslationView,
        hiddenBodyFooter: appendMeta
            ? Align(
                alignment: Alignment.centerRight,
                child: _messageMetaRow(
                  outgoing: outgoing,
                  color: _inlineMetaColor(outgoing),
                ),
              )
            : null,
        body: MessageTextContent(
          text: message.translationText ?? '',
          entities: message.translationEntities,
          color: outgoing
              ? context.colors.outgoingBubble.primary
              : context.colors.bubbleIncomingText,
          linkColor: outgoing
              ? context.colors.outgoingBubble.link
              : context.colors.linkBlue,
          chatId: message.chatId,
          chatTitle: widget.peerTitle,
          selectable: isDesktopPlatform || widget.textSelectMode,
          selectionMode: widget.textSelectMode,
          onMessageMenu: widget.onLongPress == null ? null : _showTextMenu,
          animationsActive: widget.animationsActive,
          onOpenCustomEmoji: widget.onOpenCustomEmoji,
          onBotCommandTap: widget.onBotCommandTap,
          onSelectionChanged: (selection) {
            _selectedText = selection.text;
            widget.onTextSelectionChanged?.call(selection.text);
            widget.onTextLinkSelectionChanged?.call(selection.linkTargets);
          },
          footer: appendMeta
              ? _messageMetaRow(
                  outgoing: outgoing,
                  color: _inlineMetaColor(outgoing),
                )
              : null,
        ),
      );

  List<Widget> _translationAfterCaption(
    bool outgoing, {
    bool appendMeta = false,
  }) {
    if (!message.isTranslating &&
        (message.translationText?.isNotEmpty ?? false) == false) {
      return const [];
    }
    return [
      const SizedBox(height: 8),
      _translationBlock(outgoing, appendMeta: appendMeta),
    ];
  }

  String get _displayText =>
      (message.autoTranslated && !message.showOriginal) ? '' : message.text;

  String _captionText(String caption) =>
      (message.autoTranslated && !message.showOriginal) ? '' : caption;

  void _toggleTranslationView() {
    setState(() {
      message.showOriginal = !message.showOriginal;
    });
  }

  Widget _linkPreviewOrThemePack(bool outgoing) {
    final found = _themePackFromMessage();
    if (found != null) {
      final (pack, url) = found;
      return ThemePackLinkCard(
        pack: pack,
        url: url,
        outgoing: outgoing,
        maxWidth: _bubbleMaxWidth(),
        onTap: () => openLink(context, url),
      );
    }
    final preview = message.linkPreview;
    if (preview == null) return const SizedBox.shrink();
    return _linkPreviewCard(preview, outgoing);
  }

  bool get _shouldShowThemePackBelowText {
    if (_themePackFromMessage() == null) return false;
    final preview = message.linkPreview;
    if (preview == null) return true;
    return !preview.showAboveText;
  }

  (ThemePack, String)? _themePackFromMessage() {
    for (final candidate in _themePackUrlCandidates()) {
      final pack = ThemePack.tryParseLink(candidate);
      if (pack != null) return (pack, candidate);
    }
    return null;
  }

  Iterable<String> _themePackUrlCandidates() sync* {
    final text = message.text.trim();
    if (text.isNotEmpty) {
      yield text;
      final match = RegExp(
        r'https?://(?:www\.)?navo\.im/theme#[A-Za-z0-9_\-]+',
        caseSensitive: false,
      ).firstMatch(text);
      if (match != null) yield match.group(0)!;
      final navo = RegExp(
        r'navo://theme\?[^\s]+',
        caseSensitive: false,
      ).firstMatch(text);
      if (navo != null) yield navo.group(0)!;
    }
    final previewUrl = message.linkPreview?.url.trim() ?? '';
    if (previewUrl.isNotEmpty) yield previewUrl;
  }

  void _activateLinkPreview(MessageLinkPreview preview) {
    final video = preview.video;
    if (video == null) {
      if (preview.url.isNotEmpty) openLink(context, preview.url);
      return;
    }
    if (widget.onPlayVideo case final play?) {
      play(message);
      return;
    }
    unawaited(
      showAdaptiveMediaRoute<void>(
        context: context,
        builder: (_) => VideoPlayerView(
          video: video,
          thumb: preview.image,
          width: preview.imageWidth,
          height: preview.imageHeight,
          videoDuration: Duration(seconds: preview.videoDuration ?? 0),
          sourceChatId: message.chatId,
          messageId: message.id,
        ),
      ),
    );
  }

  Widget _linkPreviewCard(
    MessageLinkPreview preview,
    bool outgoing, {
    VoidCallback? onTap,
  }) {
    final c = context.colors;
    final base = outgoing
        ? context.colors.outgoingBubble.primary
        : c.textPrimary;
    final secondary = outgoing
        ? context.colors.outgoingBubble.secondary
        : c.textSecondary;
    final link = outgoing ? context.colors.outgoingBubble.link : c.linkBlue;
    final maxWidth = _bubbleMaxWidth();
    final media = _linkPreviewMedia(preview, maxWidth);
    final textChildren = <Widget>[
      if (preview.siteName.isNotEmpty)
        Text(
          preview.siteName,
          style: AppTextStyle.caption(link, weight: AppTextWeight.semibold),
        ),
      if (preview.title.isNotEmpty)
        Text(
          preview.title,
          maxLines: preview.isVideoPreview ? 4 : null,
          overflow: preview.isVideoPreview
              ? TextOverflow.ellipsis
              : TextOverflow.clip,
          style: AppTextStyle.body(
            base,
            weight: AppTextWeight.semibold,
          ).copyWith(height: 1.2),
        ),
      if (preview.description.isNotEmpty)
        ..._richTextWidgets(
          preview.description,
          base,
          link,
          outgoing,
          preview.descriptionEntities,
          MessagePresentationStyle.bodySize,
          false,
          preview.video == null ? null : () => _activateLinkPreview(preview),
          preview.isVideoPreview ? 5 : null,
        ),
      if (preview.displayUrl.isNotEmpty)
        Text(
          preview.displayUrl,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyle.caption(secondary),
        ),
    ];

    return GestureDetector(
      key: ValueKey(('link-preview', message.id)),
      behavior: HitTestBehavior.opaque,
      onTap:
          onTap ??
          (preview.video != null || preview.url.isNotEmpty
              ? () => _activateLinkPreview(preview)
              : null),
      child: Container(
        width: maxWidth,
        decoration: BoxDecoration(
          color: outgoing
              ? context.colors.outgoingBubble.primary.withValues(alpha: 0.10)
              : c.searchFill.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(AppRadius.small),
          border: Border(
            left: BorderSide(
              color: outgoing ? context.colors.outgoingBubble.link : link,
              width: 3,
            ),
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (media != null && preview.showMediaAboveDescription) media,
            if (textChildren.isNotEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < textChildren.length; i++) ...[
                      if (i > 0) const SizedBox(height: 4),
                      textChildren[i],
                    ],
                  ],
                ),
              ),
            if (media != null && !preview.showMediaAboveDescription) media,
          ],
        ),
      ),
    );
  }

  Widget? _linkPreviewMedia(MessageLinkPreview preview, double maxWidth) {
    final media = preview.image;
    final gameAnimation = identical(preview, message.game?.cover)
        ? message.game?.animation
        : null;
    if (media == null && preview.video == null && gameAnimation == null) {
      return null;
    }
    final large =
        preview.showLargeMedia || preview.type == 'linkPreviewTypePhoto';
    final width = large ? maxWidth : math.min(maxWidth, 210.0);
    final size = _fitSize(
      width: preview.imageWidth,
      height: preview.imageHeight,
      maxWidth: width,
      maxHeight: large ? 180 : 120,
      fallback: Size(width, large ? 140 : 96),
    );
    return SizedBox(
      width: size.width,
      height: size.height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (media != null)
            TDImage(
              photo: media,
              cornerRadius: 0,
              cacheWidth: _cachePx(size.width),
              cacheHeight: _cachePx(size.height),
            ),
          if (gameAnimation != null)
            InlineAnimationView(
              file: gameAnimation,
              thumb: media,
              cornerRadius: 0,
              active: widget.gifAnimationsActive ?? widget.animationsActive,
              playbackMode: AnimationPlaybackMode.loop,
              textureBudget: mediaPreviewTextureBudget(
                logicalWidth: size.width,
                logicalHeight: size.height,
                devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
              ),
            ),
          if (preview.video != null)
            Center(
              child: Container(
                width: 38,
                height: 38,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.45),
                  shape: BoxShape.circle,
                ),
                child: const AppIcon(
                  HeroAppIcons.play,
                  color: Colors.white,
                  size: 20,
                ),
              ),
            ),
        ],
      ),
    );
  }

  // MARK: - Music

  Widget _musicCard(MessageMusic music, bool outgoing) {
    final c = context.colors;
    final maxWidth = math.min(MediaQuery.sizeOf(context).width * 0.70, 300.0);
    final caption = _caption();
    final performer = (music.performer ?? '').trim();
    final canPlay = music.file != null;
    final musicPlayer = MusicPlayerController.shared;
    final toggle = canPlay ? () => musicPlayer.play(widget.message) : null;
    final senderHeader = _senderHeaderRow();
    final card = AnimatedBuilder(
      animation: musicPlayer,
      builder: (context, _) {
        final active = musicPlayer.isActive(music.file);
        final playing = active && musicPlayer.isPlaying;
        final loading = active && musicPlayer.isLoading;

        return Container(
          width: maxWidth,
          decoration: BoxDecoration(
            color: c.card,
            borderRadius: BorderRadius.circular(AppRadius.control),
            border: messageSurfaceBorder(
              brightness: Theme.of(context).brightness,
              color: c.divider,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (senderHeader != null) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                  child: senderHeader,
                ),
                const SizedBox(height: 3),
              ],
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 13, 14, 12),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            music.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.bodyLarge(
                              c.textPrimary,
                              weight: AppTextWeight.medium,
                            ).copyWith(fontSize: 18, height: 1.25),
                          ),
                          if (performer.isNotEmpty) ...[
                            const SizedBox(height: 10),
                            Text(
                              performer,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.bodyLarge(
                                c.textSecondary,
                              ).copyWith(height: 1.25),
                            ),
                          ],
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    _musicCover(
                      music.cover,
                      loading: loading,
                      playing: playing,
                      onTap: toggle,
                      pressed: _musicPressed,
                      onTapDown: canPlay
                          ? () => setState(() => _musicPressed = true)
                          : null,
                      onTapEnd: canPlay
                          ? () => setState(() => _musicPressed = false)
                          : null,
                    ),
                  ],
                ),
              ),
              Divider(height: 1, thickness: 0.5, color: c.divider),
              _musicProviderBar(),
            ],
          ),
        );
      },
    );
    if (caption == null) return card;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: outgoing
          ? CrossAxisAlignment.end
          : CrossAxisAlignment.start,
      children: [
        card,
        const SizedBox(height: 4),
        _textBubble(
          _captionText(caption),
          outgoing,
          includeReply: false,
          includeForward: false,
        ),
      ],
    );
  }

  Widget _musicProviderBar() {
    final c = context.colors;
    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 7, 14, 8),
      child: Row(
        children: [
          Container(
            width: 18,
            height: 18,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              // NetEase Music identity tile, independent of destructive actions.
              color: const Color(0xFFFF3B30),
              borderRadius: BorderRadius.circular(4),
            ),
            child: const AppIcon(
              HeroAppIcons.music,
              color: Colors.white,
              size: 14,
            ),
          ),
          const SizedBox(width: 7),
          Text(
            AppStringKeys.netemoMusicLabel.l10n(context),
            style: AppTextStyle.callout(c.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _musicCover(
    TdFileRef? cover, {
    required bool loading,
    required bool playing,
    required bool pressed,
    VoidCallback? onTap,
    VoidCallback? onTapDown,
    VoidCallback? onTapEnd,
  }) {
    final c = context.colors;
    const size = 58.0;
    final art = cover != null
        ? TDImage(
            photo: cover,
            cacheWidth: _cachePx(size),
            cacheHeight: _cachePx(size),
          )
        : Container(
            color: context.chatThemeAccent.withValues(alpha: 0.12),
            alignment: Alignment.center,
            child: AppIcon(
              HeroAppIcons.compactDisc,
              size: 28,
              color: c.textSecondary,
            ),
          );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      onTapDown: (_) => onTapDown?.call(),
      onTapCancel: onTapEnd,
      onTapUp: (_) => onTapEnd?.call(),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.control),
        ),
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            art,
            AnimatedContainer(
              duration: AppMotion.duration(
                context,
                const Duration(milliseconds: 90),
              ),
              color: Colors.black.withValues(alpha: pressed ? 0.34 : 0.18),
            ),
            Center(
              child: Container(
                width: 32,
                height: 32,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.42),
                  shape: BoxShape.circle,
                ),
                child: loading
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          valueColor: AlwaysStoppedAnimation(Colors.white),
                        ),
                      )
                    : AppIcon(
                        playing ? HeroAppIcons.pause : HeroAppIcons.play,
                        color: Colors.white,
                        size: 17,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // MARK: - Call log bubble (custom: icon + status, tap to redial)

  /// A messageCall rendered like the reference app's call-log bubble: a phone/video glyph plus
  /// the call's outcome (通话时长 MM:SS when it connected, otherwise 已取消 /
  /// 未接听 / 已拒绝). Tapping the bubble places the same kind of call again
  /// (点击重拨). The glyph sits toward the bubble's outer edge like profile.
  Widget _callBubble(bool outgoing) {
    final c = context.colors;
    final isVideo = message.callIsVideo;
    final connected = message.callDuration > 0;
    final baseColor = outgoing
        ? context.colors.outgoingBubble.primary
        : c.bubbleIncomingText;

    String label;
    bool missed = false;
    if (connected) {
      label = AppStrings.t(AppStringKeys.messageBubbleCallDuration, {
        'value1': _formatCallDuration(message.callDuration),
      });
    } else {
      switch (message.callDiscardReason) {
        case 'callDiscardReasonDeclined':
          label = AppStrings.t(
            outgoing
                ? AppStringKeys.messageBubbleCallDeclinedByOther
                : AppStringKeys.messageBubbleCallDeclined,
          );
          missed = !outgoing;
        case 'callDiscardReasonMissed':
          label = AppStrings.t(
            outgoing
                ? AppStringKeys.messageBubbleCallNoAnswer
                : AppStringKeys.messageBubbleCallMissed,
          );
          missed = !outgoing;
        default: // HungUp / Empty / Disconnected with no duration
          label = AppStrings.t(AppStringKeys.messageBubbleCallCanceled);
      }
    }
    final accent = missed ? context.colors.danger : baseColor;
    final senderHeader = _senderHeaderRow();

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => widget.onRedial?.call(isVideo),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: _glassBubbleDecoration(outgoing),
        // Call glyph always on the left of the status, both directions.
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (senderHeader != null) ...[
              senderHeader,
              const SizedBox(height: 3),
            ],
            Wrap(
              spacing: 10,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      isVideo
                          ? HeroAppIcons.video.data
                          : HeroAppIcons.phone.data,
                      size: 18,
                      color: accent,
                    ),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(label, style: AppTextStyle.body(accent)),
                    ),
                  ],
                ),
                if (_showMessageMeta)
                  _messageMetaRow(
                    outgoing: outgoing,
                    compactSignature: true,
                    color: outgoing
                        ? context.colors.outgoingBubble.secondary
                        : c.textTertiary,
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  String _formatCallDuration(int seconds) {
    final s = seconds < 0 ? 0 : seconds;
    String two(int v) => v.toString().padLeft(2, '0');
    final h = s ~/ 3600;
    final m = (s % 3600) ~/ 60;
    final sec = s % 60;
    return h > 0 ? '${two(h)}:${two(m)}:${two(sec)}' : '${two(m)}:${two(sec)}';
  }

  bool get _hasForwardOrigin => messageHasForwardOrigin(message);

  /// 转发 attribution shown above forwarded content: `转发自 …`.
  Widget _forwardHeader(bool outgoing) {
    return MessageForwardHeader(
      message: message,
      outgoing: outgoing,
      onOpen: widget.onOpenForward,
    );
  }

  Widget _replyQuotePlaceholder(bool outgoing) => MessageReplyContent(
    message: message,
    outgoing: outgoing,
    peerTitle: widget.peerTitle,
  );
  Widget _replyQuote(bool outgoing, {ChatMessage? quoteMessage}) =>
      MessageReplyContent(
        message: quoteMessage ?? message,
        outgoing: outgoing,
        peerTitle: widget.peerTitle,
        animationsActive: widget.animationsActive,
        onOpenReply: widget.onOpenReply,
      );

  Color _inlineMetaColor(bool outgoing) => outgoing
      ? context.colors.outgoingBubble.secondary
      : context.colors.textTertiary;

  List<Widget> _richTextWidgets(
    String text,
    Color base,
    Color link,
    bool outgoing, [
    List<MessageTextEntity>? entities,
    double fontSize = MessagePresentationStyle.bodySize,
    bool appendMeta = false,
    VoidCallback? onTap,
    int? maxLines,
  ]) => [
    MessageTextContent(
      text: text,
      underlineLinks: message.contentType != 'messageRichMessage',
      entities: entities ?? message.textEntities,
      color: base,
      linkColor: link,
      fontSize: fontSize,
      maxLines: maxLines,
      overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
      chatId: message.chatId,
      chatTitle: widget.peerTitle,
      selectable: isDesktopPlatform || widget.textSelectMode,
      selectionMode: widget.textSelectMode,
      onMessageMenu: widget.onLongPress == null ? null : _showTextMenu,
      onTap: onTap,
      animationsActive: widget.animationsActive,
      onOpenCustomEmoji: widget.onOpenCustomEmoji,
      onBotCommandTap: widget.onBotCommandTap,
      onSelectionChanged: (selection) {
        _selectedText = selection.text;
        widget.onTextSelectionChanged?.call(selection.text);
        widget.onTextLinkSelectionChanged?.call(selection.linkTargets);
      },
      onRequestTextSelection: widget.onRequestTextSelection,
      footer: appendMeta
          ? _messageMetaRow(
              outgoing: outgoing,
              color: _inlineMetaColor(outgoing),
            )
          : null,
    ),
  ];

  int _cachePx(double logical) =>
      (logical * MediaQuery.devicePixelRatioOf(context)).ceil();

  Widget _imageContent(TdFileRef image, bool outgoing) {
    final size = _imageDisplaySize();
    final caption = _caption();
    final grouped = _groupsMediaCaption(caption);
    // Square bottom corners when comments share this card (outer clip rounds).
    final mediaRadius = (grouped || _attachCommentsInBubble) ? 0.0 : 12.0;
    final media = Builder(
      builder: (sourceContext) => GestureDetector(
        onTap: () {
          final box = sourceContext.findRenderObject();
          final open = widget.onOpenImageFrom;
          if (open != null && box is RenderBox && box.attached && box.hasSize) {
            open(message, box.localToGlobal(Offset.zero) & box.size);
          } else {
            widget.onOpenImage?.call(message);
          }
        },
        child: SizedBox(
          width: size.width,
          height: size.height,
          child: SizedBox.expand(
            child: _attachmentPoster(image, size, mediaRadius),
          ),
        ),
      ),
    );
    return _mediaWithCaption(
      media: media,
      caption: caption,
      outgoing: outgoing,
      mediaWidth: size.width,
    );
  }

  bool _groupsMediaCaption(String? caption) =>
      caption != null && context.watch<ThemeController>().groupImageMessages;

  Widget _captionContent(bool outgoing, {bool includeFooter = true}) {
    return MessageCaptionContent(
      message: message,
      outgoing: outgoing,
      onBotCommandTap: widget.onBotCommandTap,
      onRequestTextSelection: widget.onRequestTextSelection,
      chatTitle: widget.peerTitle,
      selectable: isDesktopPlatform || widget.textSelectMode,
      selectionMode: widget.textSelectMode,
      onMessageMenu: widget.onLongPress == null ? null : _showTextMenu,
      animationsActive: widget.animationsActive,
      onOpenCustomEmoji: widget.onOpenCustomEmoji,
      onToggleTranslation: _toggleTranslationView,
      onSelectionChanged: (selection) {
        _selectedText = selection.text;
        widget.onTextSelectionChanged?.call(selection.text);
        widget.onTextLinkSelectionChanged?.call(selection.linkTargets);
      },
      metadata: includeFooter && _showMessageMeta
          ? _messageMetaRow(
              outgoing: outgoing,
              color: _inlineMetaColor(outgoing),
            )
          : null,
      reactions: includeFooter && _hasReactions
          ? _messageFooter(outgoing)
          : null,
    );
  }

  Widget _mediaWithCaption({
    required Widget media,
    required String? caption,
    required bool outgoing,
    double? mediaWidth,
  }) {
    final hasCaption = caption != null && caption.trim().isNotEmpty;
    final above = hasCaption && message.captionAboveMedia;
    final grouped = _groupsMediaCaption(caption);
    final mediaWithMeta = _overlayMediaMeta(
      media,
      outgoing,
      showReactions: !hasCaption,
      showMeta: !hasCaption || (above && grouped && !_hasReactions),
    );
    if (!grouped) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: outgoing
            ? CrossAxisAlignment.end
            : CrossAxisAlignment.start,
        children: [
          if (_hasForwardOrigin) ...[
            // Outside bubble chrome: keep link colors readable on the chat bg.
            Padding(
              padding: const EdgeInsets.only(left: 2, bottom: 4),
              child: _forwardHeader(false),
            ),
          ],
          if (!above) mediaWithMeta,
          if (hasCaption) ...[
            if (!above) const SizedBox(height: 4),
            _textBubble(
              _captionText(caption),
              outgoing,
              includeReply: false,
              includeForward: false,
            ),
          ],
          if (above) ...[const SizedBox(height: 4), mediaWithMeta],
        ],
      );
    }

    final c = context.colors;
    final attachComments = _attachCommentsInBubble;
    // Lock bubble to media width so long captions wrap under the image
    // instead of stretching the bubble and leaving empty space beside it.
    // Floor to 50 % of the normal bubble width so narrow images (e.g. tall
    // sticker previews) don't force captions into an unreadable column.
    final cappedWidth = mediaWidth != null
        ? math.max(mediaWidth, _bubbleMaxWidth() * 0.5)
        : null;
    return Container(
      width: cappedWidth,
      decoration: _glassBubbleDecoration(outgoing),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_hasForwardOrigin)
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 7, 8, 0),
              child: _forwardHeader(outgoing),
            ),
          if (!above) mediaWithMeta,
          Padding(
            padding: MessagePresentationStyle.contentPadding,
            child: _captionContent(outgoing, includeFooter: !above),
          ),
          if (above) mediaWithMeta,
          if (above && _hasReactions)
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
              child: _messageFooter(outgoing),
            ),
          if (attachComments) ...[
            Divider(
              height: 0.5,
              thickness: 0.5,
              color: c.divider.withValues(alpha: 0.7),
            ),
            _commentThreadFooter(outgoing),
          ],
        ],
      ),
    );
  }

  /// Dark time/ticks pill over photos and videos (Telegram style).
  Widget _overlayMediaMeta(
    Widget media,
    bool outgoing, {
    bool showReactions = true,
    bool showMeta = true,
  }) {
    final show = showMeta && _showMessageMeta;
    // Channel posts use incoming-style bubble colors even when the current
    // account is uploading them. `isOutgoing` is therefore a layout concern,
    // not a reliable upload-state predicate.
    final showUpload = message.isSending;
    final hasReactions = showReactions && _hasReactions;
    if (!show && !showUpload && !hasReactions) return media;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        media,
        if (showUpload) Positioned.fill(child: _uploadOverlay()),
        if (hasReactions)
          Positioned(
            left: 6,
            right: 6,
            bottom: 6,
            child: _reactionChips(onBubble: true, outgoing: outgoing),
          ),
        if (show)
          Positioned(
            right: 6,
            bottom: 6,
            child: _floatingMeta(outgoing, onMedia: true),
          ),
      ],
    );
  }

  Widget _uploadOverlay() {
    return MessageMetadataRegion(
      message: message,
      updates: MessageMetadataScope.of(context),
      builder: _uploadOverlayFor,
    );
  }

  Widget _uploadOverlayFor(ChatMessage current) {
    final progress = current.uploadProgress;
    return Material(
      color: Colors.black.withValues(alpha: 0.35),
      child: InkWell(
        onTap: widget.onCancelSend == null
            ? null
            : () => widget.onCancelSend!(current),
        child: Center(
          child: Container(
            width: 52,
            height: 52,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: 0.45),
              shape: BoxShape.circle,
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 40,
                  height: 40,
                  child: CircularProgressIndicator(
                    value: progress,
                    strokeWidth: 2.5,
                    valueColor: const AlwaysStoppedAnimation(Colors.white),
                    backgroundColor: Colors.white24,
                  ),
                ),
                const AppIcon(
                  HeroAppIcons.xmark,
                  color: Colors.white,
                  size: 18,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _staticStickerContent(TdFileRef image) {
    final size = _stickerSize();
    return _stickerTap(
      SizedBox(
        width: size.width,
        height: size.height,
        child: TDImage(
          photo: image,
          fit: BoxFit.contain,
          cacheWidth: _cachePx(size.width),
          cacheHeight: _cachePx(size.height),
        ),
      ),
    );
  }

  /// Chat GIFs use the same visibility-gated, budgeted player as other inline
  /// animation media.  The thumbnail remains underneath until the decoder has
  /// produced a frame, and is also the safe fallback when the animation budget
  /// is exhausted or initialization fails.
  Widget _animationContent(bool outgoing) {
    final size = _imageDisplaySize();
    final textureBudget = mediaPreviewTextureBudget(
      logicalWidth: size.width,
      logicalHeight: size.height,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    final caption = _caption();
    final grouped = _groupsMediaCaption(caption);
    final mediaRadius = (grouped || _attachCommentsInBubble) ? 0.0 : 12.0;
    final media = GestureDetector(
      onTap: () => widget.onPlayVideo?.call(message),
      onLongPress: () => _handleLongPress(MessageActionSource.video),
      onSecondaryTapUp: (details) =>
          _handleLongPress(MessageActionSource.video, details.globalPosition),
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            InlineAnimationView(
              file: message.video!,
              fallbackWidget: message.image != null
                  ? TDImage(
                      photo: message.image,
                      cornerRadius: mediaRadius,
                      fit: BoxFit.contain,
                      cacheWidth: _cachePx(size.width),
                      cacheHeight: _cachePx(size.height),
                      loadIntent: MediaImageLoadIntent.thumbnail,
                      showProgress: true,
                    )
                  : DecoratedBox(
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.24),
                        borderRadius: BorderRadius.circular(mediaRadius),
                      ),
                    ),
              cornerRadius: mediaRadius,
              fit: BoxFit.contain,
              active: widget.gifAnimationsActive ?? widget.animationsActive,
              playbackMode: AnimationPlaybackMode.loop,
              textureBudget: textureBudget,
            ),
            Positioned(
              left: 6,
              bottom: 6,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text('GIF', style: AppTextStyle.tiny(Colors.white)),
              ),
            ),
          ],
        ),
      ),
    );
    return _mediaWithCaption(
      media: media,
      caption: caption,
      outgoing: outgoing,
      mediaWidth: size.width,
    );
  }

  /// Play a visible video silently in the bubble through the shared decoder
  /// pool. Keep the poster beneath it until a real frame is available; a tap
  /// still opens the fullscreen player with its normal sound and controls.
  Widget _videoContent(bool outgoing) {
    final size = _imageDisplaySize();
    final textureBudget = mediaPreviewTextureBudget(
      logicalWidth: size.width,
      logicalHeight: size.height,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    final caption = _caption();
    final dur = message.videoDuration ?? 0;
    final grouped = _groupsMediaCaption(caption);
    final mediaRadius = (grouped || _attachCommentsInBubble) ? 0.0 : 12.0;
    final media = GestureDetector(
      onTap: () => widget.onPlayVideo?.call(message),
      onLongPress: () => _handleLongPress(MessageActionSource.video),
      onSecondaryTapUp: (details) =>
          _handleLongPress(MessageActionSource.video, details.globalPosition),
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(mediaRadius),
              child:
                  message.video != null &&
                      hasLocalUploadPreview(
                        message.video!,
                        outgoing: message.isOutgoing || message.isSending,
                      )
                  ? LocalVideoPoster(
                      video: message.video!,
                      outgoing: message.isOutgoing || message.isSending,
                      fallback: message.image == null
                          ? MediaLoadingBackdrop(seed: message.video!.id)
                          : _attachmentPoster(
                              message.image!,
                              size,
                              mediaRadius,
                            ),
                    )
                  : message.image != null
                  ? SizedBox.expand(
                      child: _attachmentPoster(
                        message.image!,
                        size,
                        mediaRadius,
                      ),
                    )
                  : _inlineVideoReady
                  ? MediaLoadingBackdrop(seed: message.video?.id ?? 0)
                  : _OutgoingVideoPoster(
                      video: message.video,
                      logicalWidth: size.width,
                      logicalHeight: size.height,
                      active: widget.animationsActive,
                    ),
            ),
            if (message.video case final video?)
              InlineAnimationView(
                file: video,
                allowUploadingLocalPath:
                    message.isOutgoing || message.isSending,
                allowChannelUploadSource: widget.isChannel,
                preferCompletedPath:
                    (message.isOutgoing || widget.isChannel) &&
                    !message.isSending,
                cornerRadius: mediaRadius,
                fit: BoxFit.contain,
                active: widget.animationsActive,
                playbackMode: AnimationPlaybackMode.loop,
                textureBudget: textureBudget,
                onReady: () {
                  if (!_inlineVideoReady && mounted) {
                    setState(() => _inlineVideoReady = true);
                  }
                },
              ),
            if (!_inlineVideoReady)
              Center(
                child: Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.45),
                    shape: BoxShape.circle,
                  ),
                  child: const AppIcon(
                    HeroAppIcons.play,
                    color: Colors.white,
                    size: 24,
                  ),
                ),
              ),
            // Duration badge.
            if (dur > 0)
              Positioned(
                left: 6,
                bottom: 6,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.black.withValues(alpha: 0.5),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    _durationString(dur),
                    style: AppTextStyle.tiny(Colors.white),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
    return _mediaWithCaption(
      media: media,
      caption: caption,
      outgoing: outgoing,
      mediaWidth: size.width,
    );
  }

  bool _addingTask = false;
  Future<void> _addTask(MessageChecklist checklist) async {
    final td = TdClient.shared;
    final owner = td.clientId(_accountSlot);
    final target = message;
    final chatId = target.chatId;
    if (owner == null ||
        chatId == null ||
        _addingTask ||
        !checklist.canAddTasks)
      return;
    bool current() =>
        mounted &&
        td.isClientActiveForSlot(_accountSlot, owner) &&
        message.id == target.id &&
        message.chatId == chatId;
    if (!current()) return;
    _addingTask = true;
    try {
      var text = '';
      final result = await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(AppStrings.t(AppStringKeys.checklistComposerAddTask)),
          content: TextField(
            autofocus: true,
            maxLines: 1,
            onChanged: (s) => text = s,
            onSubmitted: (s) => Navigator.pop(ctx, s.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text(MaterialLocalizations.of(ctx).cancelButtonLabel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(ctx, text.trim()),
              child: Text(MaterialLocalizations.of(ctx).okButtonLabel),
            ),
          ],
        ),
      );
      if (!current() ||
          result == null ||
          result.isEmpty ||
          result.contains('\n'))
        return;
      final props = await td.queryTo({
        '@type': 'getMessageProperties',
        'chat_id': chatId,
        'message_id': target.id,
      }, owner);
      if (props['can_add_tasks'] != true) throw StateError('Not allowed');
      final latest = await td.queryTo({
        '@type': 'getMessage',
        'chat_id': chatId,
        'message_id': target.id,
      }, owner);
      final list = TDParse.checklistAttachment(latest.obj('content'));
      if (!current()) return;
      if (list == null || !list.canAddTasks) throw StateError('Not allowed');
      final next = 1 + list.tasks.fold<int>(0, (id, t) => math.max(id, t.id));
      await td.queryTo({
        '@type': 'addChecklistTasks',
        'chat_id': chatId,
        'message_id': target.id,
        'tasks': [
          {
            '@type': 'inputChecklistTask',
            'id': next,
            'text': {'@type': 'formattedText', 'text': result},
          },
        ],
      }, owner);
    } catch (_) {
      if (mounted && current())
        showToast(context, AppStringKeys.topicPostContentActionFailed);
    } finally {
      _addingTask = false;
    }
  }

  // Each field has its own UTF-16 offset space. Never apply the title
  // entities to another row or parse a generated label as a caption.
  Widget _formattedField(
    String text,
    List<MessageTextEntity> entities,
    TextStyle style,
    bool outgoing,
  ) => TelegramRichText(
    text: text,
    entities: entities,
    style: style,
    linkColor: outgoing
        ? context.colors.outgoingBubble.link
        : context.colors.linkBlue,
    chatId: message.chatId,
    chatTitle: widget.peerTitle,
    onBotCommandTap: widget.onBotCommandTap,
    onOpenCustomEmoji: widget.onOpenCustomEmoji,
    animationsActive: widget.animationsActive,
  );

  Widget _cardSummary(Widget label, bool outgoing) {
    final centered = Center(child: label);
    if (_hasReactions || !_showMessageMeta) return centered;
    return MessageBodyLayout(
      body: centered,
      forceFooterLine: message.poll != null,
      footer: _messageMetaRow(
        outgoing: outgoing,
        color: _inlineMetaColor(outgoing),
        compactSignature: true,
      ),
    );
  }

  Future<void> _unlockMedia(MessageProduct product) async {
    final td = TdClient.shared;
    final owner = td.clientId(_accountSlot);
    final chatId = message.chatId;
    final messageId = message.id;
    if (owner == null ||
        chatId == null ||
        product.amount <= 0 ||
        !td.isClientActiveForSlot(_accountSlot, owner)) {
      return;
    }
    await openTelegramInvoiceCheckout(
      context,
      clientId: owner,
      inputInvoice: {
        '@type': 'inputInvoiceMessage',
        'chat_id': chatId,
        'message_id': messageId,
      },
      expectedUnlockStars: product.amount,
      validateBeforeSubmit: () async {
        final current = await td.queryTo(
          {'@type': 'getMessage', 'chat_id': chatId, 'message_id': messageId},
          owner,
          refresh: true,
        );
        final content = current.obj('content');
        if (!mounted ||
            !td.isClientActiveForSlot(_accountSlot, owner) ||
            message.chatId != chatId ||
            message.id != messageId ||
            current.int64('id') != messageId ||
            current.int64('chat_id') != chatId ||
            content?.type != 'messagePaidMedia' ||
            content?.int64('star_count') != product.amount ||
            content
                    ?.objects('media')
                    ?.any((item) => item.type == 'paidMediaPreview') !=
                true) {
          throw StateError('Paid media changed');
        }
      },
    );
  }

  Widget _paidAlbum(MessageProduct product) => LayoutBuilder(
    builder: (context, bounds) {
      final layout = buildTelegramMediaAlbumLayout(
        items: [
          for (final m in product.media)
            MediaAlbumItem(width: m.width, height: m.height),
        ],
        maxWidth: math.min(bounds.maxWidth, _mediaMaxWidth()),
        gap: 2,
      );
      Widget tile(int index) {
        final media = product.media[index];
        final file = media.video ?? media.image;
        final mini = media.image?.miniThumb;
        final duration = media.videoDuration ?? 0;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: product.locked || file == null || file.id <= 0
              ? null
              : () => widget.onOpenRichImage?.call(message, file),
          child: Stack(
            fit: StackFit.expand,
            children: [
              MediaLoadingBackdrop(
                seed: message.id + index,
                image: product.locked && mini != null
                    ? MemoryImage(mini)
                    : null,
              ),
              if (!product.locked && media.image != null)
                TDImage(
                  photo: media.image!,
                  cornerRadius: 0,
                  cacheWidth: _cachePx(layout.tiles[index].width),
                ),
              if (!product.locked && media.video != null)
                const Center(
                  child: Icon(
                    Icons.play_circle_fill_rounded,
                    color: Colors.white,
                    size: 42,
                    shadows: [Shadow(blurRadius: 6)],
                  ),
                ),
              if (duration > 0)
                Positioned(
                  left: 5,
                  top: 5,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 5,
                        vertical: 2,
                      ),
                      child: Text(
                        '${duration ~/ 60}:${(duration % 60).toString().padLeft(2, '0')}',
                        style: AppTextStyle.tiny(Colors.white),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      }

      return ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: layout.width,
          height: layout.height,
          child: Stack(
            children: [
              for (var i = 0; i < layout.tiles.length; i++)
                Positioned.fromRect(rect: layout.tiles[i], child: tile(i)),
              if (product.locked)
                Positioned.fill(
                  child: GestureDetector(
                    onTap: product.amount > 0
                        ? () => _unlockMedia(product)
                        : null,
                    child: ColoredBox(
                      color: Colors.black12,
                      child: Center(
                        child: Container(
                          margin: const EdgeInsets.all(6),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 11,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black54,
                            borderRadius: BorderRadius.circular(24),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.lock_outline_rounded,
                                size: 17,
                                color: Colors.white,
                              ),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  AppStrings.t('paidMediaUnlock', {
                                    'value1': product.amount,
                                  }),
                                  textAlign: TextAlign.center,
                                  style: AppTextStyle.callout(
                                    Colors.white,
                                    weight: AppTextWeight.semibold,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    },
  );

  Widget _productCard(MessageProduct product, bool outgoing) {
    final c = context.colors;
    final color = outgoing ? c.outgoingBubble.primary : c.bubbleIncomingText;
    final secondary = outgoing ? c.outgoingBubble.secondary : c.textSecondary;
    final invoice = message.contentType == 'messageInvoice';
    final caption = invoice ? null : _caption();
    final above = message.captionAboveMedia;
    final sender = _senderHeaderRow();
    String amount = '';
    if (product.currency == 'XTR' && product.amount > 0) {
      amount = '⭐ ${product.amount}';
    } else if (product.currency.isNotEmpty && product.amount > 0) {
      final format = NumberFormat.currency(name: product.currency);
      amount = format.format(
        product.amount / math.pow(10, format.decimalDigits ?? 2),
      );
    }
    return Container(
      constraints: BoxConstraints(maxWidth: math.min(350, _bubbleMaxWidth())),
      decoration: _glassBubbleDecoration(outgoing),
      padding: MessagePresentationStyle.contentPadding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (sender != null) ...[sender, const SizedBox(height: 4)],
          if (_hasForwardOrigin) ...[
            _forwardHeader(outgoing),
            const SizedBox(height: 4),
          ],
          Text(
            invoice ? message.text : AppStrings.t(AppStringKeys.paidMediaLabel),
            style: AppTextStyle.body(color, weight: AppTextWeight.semibold),
          ),
          if (caption != null && above) ...[
            const SizedBox(height: 6),
            _captionContent(outgoing, includeFooter: false),
          ],
          if (product.media.isNotEmpty) ...[
            const SizedBox(height: 6),
            _paidAlbum(product),
          ],
          if (product.blocks.isNotEmpty) ...[
            const SizedBox(height: 6),
            ..._richBlockWidgets(product.blocks, outgoing),
          ],
          if ((invoice || !product.locked || product.media.isEmpty) &&
              (amount.isNotEmpty || product.locked || product.isTest))
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (product.locked)
                    Icon(Icons.lock_outline, size: 15, color: secondary),
                  if (amount.isNotEmpty)
                    Text(amount, style: AppTextStyle.callout(color)),
                  if (product.isTest)
                    Text(
                      AppStrings.t(AppStringKeys.testInvoiceLabel),
                      style: AppTextStyle.footnote(secondary),
                    ),
                ],
              ),
            ),
          if (caption != null && !above) ...[
            const SizedBox(height: 6),
            _captionContent(outgoing, includeFooter: false),
          ],
          ?_messageFooter(outgoing),
        ],
      ),
    );
  }

  Widget _checklistCard(MessageChecklist checklist, bool outgoing) {
    final c = context.colors;
    final primary = outgoing ? c.outgoingBubble.primary : c.textPrimary;
    final secondary = outgoing ? c.outgoingBubble.secondary : c.textSecondary;
    final accent = outgoing ? c.outgoingBubble.status : context.chatThemeAccent;
    final interactive =
        !_hasForwardOrigin && widget.onToggleChecklistTask != null;
    final senderHeader = _senderHeaderRow();
    final footer = _hasReactions ? _messageFooter(outgoing) : null;
    final divider = secondary.withValues(alpha: .19);
    return Container(
      constraints: BoxConstraints(maxWidth: math.min(350, _bubbleMaxWidth())),
      padding: const EdgeInsets.fromLTRB(12, 9, 12, 8),
      decoration: _glassBubbleDecoration(outgoing),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (senderHeader != null) ...[
            senderHeader,
            const SizedBox(height: 4),
          ],
          if (_hasForwardOrigin) ...[
            _forwardHeader(outgoing),
            const SizedBox(height: 4),
          ],
          if (checklist.title.isNotEmpty) ...[
            _formattedField(
              checklist.title,
              checklist.titleEntities,
              AppTextStyle.body(primary, weight: AppTextWeight.semibold),
              outgoing,
            ),
            const SizedBox(height: 3),
          ],
          Text(
            AppStrings.t(
              checklist.othersCanMarkAsDone
                  ? AppStringKeys.checklistGroupLabel
                  : AppStringKeys.composerChecklist,
            ),
            style: AppTextStyle.footnote(secondary),
          ),
          const SizedBox(height: 5),
          for (final task in checklist.tasks) ...[
            _checklistTask(
              task,
              outgoing: outgoing,
              primary: primary,
              secondary: secondary,
              accent: accent,
              enabled: interactive && checklist.canMarkAsDone && !task.updating,
            ),
            Padding(
              padding: const EdgeInsetsDirectional.only(start: 32),
              child: Divider(
                height: 1,
                thickness: AppMetric.divider,
                color: divider,
              ),
            ),
          ],
          if (interactive && checklist.canAddTasks)
            TextButton.icon(
              icon: const Icon(Icons.add),
              label: Text(AppStrings.t(AppStringKeys.checklistComposerAddTask)),
              onPressed: () => _addTask(checklist),
            ),
          const SizedBox(height: 8),
          _cardSummary(
            Text(
              key: const ValueKey('checklist-progress'),
              AppStrings.t(AppStringKeys.checklistProgress, {
                'done': checklist.completedCount,
                'total': checklist.tasks.length,
              }),
              textAlign: TextAlign.center,
              style: AppTextStyle.footnote(secondary),
            ),
            outgoing,
          ),
          ?footer,
        ],
      ),
    );
  }

  Widget _checklistTask(
    MessageChecklistTask task, {
    required bool outgoing,
    required Color primary,
    required Color secondary,
    required Color accent,
    required bool enabled,
  }) {
    final done = task.isCompleted;
    final sender = done ? task.completedBy : null;
    final user = sender?.type == 'messageSenderUser';
    final id = sender?.int64(user ? 'user_id' : 'chat_id');
    final actor = id == null
        ? null
        : TelegramEntityStore.shared.cachedForSlot(
            _accountSlot,
            user ? TelegramEntityType.user : TelegramEntityType.chat,
            id,
          );
    final name = actor == null
        ? ''
        : user
        ? TDParse.userName(actor)
        : actor.str('title') ?? '';
    final completed = [
      if (name.isNotEmpty) name,
      if (done && task.completionDate > 0)
        DateText.quoteLabel(task.completionDate),
    ].join(' · ');
    return Semantics(
      key: ValueKey(('checklist-task', task.id)),
      checked: done,
      enabled: enabled,
      child: InkWell(
        onTap: enabled
            ? () => widget.onToggleChecklistTask!(message, task.id, !done)
            : null,
        child: ConstrainedBox(
          constraints: BoxConstraints(minHeight: isDesktopPlatform ? 36 : 44),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 7),
            child: Row(
              children: [
                SizedBox.square(
                  dimension: 19,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: done ? accent : null,
                      border: Border.all(
                        color: done ? accent : secondary.withValues(alpha: .45),
                        width: 1.3,
                      ),
                    ),
                    child: done
                        ? Icon(
                            Icons.check_rounded,
                            size: 15,
                            color:
                                ThemeData.estimateBrightnessForColor(accent) ==
                                    Brightness.dark
                                ? Colors.white
                                : Colors.black,
                          )
                        : null,
                  ),
                ),
                const SizedBox(width: 13),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _formattedField(
                        task.text,
                        task.entities,
                        AppTextStyle.body(done ? secondary : primary).copyWith(
                          decoration: done ? TextDecoration.lineThrough : null,
                        ),
                        outgoing,
                      ),
                      if (completed.isNotEmpty)
                        Row(
                          children: [
                            if (actor != null && name.isNotEmpty) ...[
                              PhotoAvatar(
                                size: 16,
                                title: name,
                                photo: TDParse.smallPhoto(
                                  actor.obj(user ? 'profile_photo' : 'photo'),
                                ),
                              ),
                              const SizedBox(width: 4),
                            ],
                            Flexible(
                              child: Text(
                                completed,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.footnote(secondary),
                              ),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _pollCard(MessagePoll poll, bool outgoing) {
    final c = context.colors;
    final titleColor = outgoing
        ? context.colors.outgoingBubble.primary
        : c.textPrimary;
    final subColor = outgoing
        ? context.colors.outgoingBubble.secondary
        : c.textSecondary;
    final barTrack = outgoing
        ? context.colors.outgoingBubble.primary.withValues(alpha: 0.22)
        : c.textTertiary.withValues(alpha: 0.22);
    final barFill = outgoing
        ? context.colors.outgoingBubble.status
        : context.chatThemeAccent;
    final canVote =
        !poll.isClosed &&
        !poll.restricted &&
        !poll.options.any((o) => o.isBeingChosen) &&
        (!poll.hasChosen || poll.allowsRevoting) &&
        widget.onVotePoll != null;
    final showResults = poll.showResults;
    final total = poll.totalVoterCount;
    final senderHeader = _senderHeaderRow();
    final footer = _hasReactions ? _messageFooter(outgoing) : null;
    return Container(
      constraints: BoxConstraints(maxWidth: math.min(350, _bubbleMaxWidth())),
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: _glassBubbleDecoration(outgoing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (senderHeader != null) ...[
            senderHeader,
            const SizedBox(height: 4),
          ],
          if (_hasForwardOrigin) ...[
            _forwardHeader(outgoing),
            const SizedBox(height: 6),
          ],
          _formattedField(
            poll.question.isEmpty
                ? AppStrings.t(AppStringKeys.tdMessagePoll)
                : poll.question,
            poll.questionEntities,
            AppTextStyle.body(titleColor, weight: AppTextWeight.semibold),
            outgoing,
          ),
          const SizedBox(height: 3),
          Text(
            [
              AppStrings.t(
                poll.isAnonymous
                    ? AppStringKeys.pollAnonymousLabel
                    : AppStringKeys.pollPublicLabel,
              ),
              if (poll.isQuiz) AppStrings.t(AppStringKeys.pollQuizLabel),
              if (poll.allowMultipleAnswers)
                AppStrings.t(AppStringKeys.pollMultipleLabel),
              if (poll.isClosed) AppStrings.t(AppStringKeys.pollEndedLabel),
            ].join(' · '),
            style: AppTextStyle.footnote(subColor),
          ),
          if (poll.description.trim().isNotEmpty) ...[
            const SizedBox(height: 5),
            _formattedField(
              poll.description,
              poll.descriptionEntities,
              AppTextStyle.callout(titleColor),
              outgoing,
            ),
          ],
          if (poll.image != null) ...[
            const SizedBox(height: 8),
            _pollMediaThumb(
              poll.image!,
              width: poll.imageWidth,
              height: poll.imageHeight,
              maxWidth: _bubbleMaxWidth() - 24,
            ),
          ],
          const SizedBox(height: 8),
          for (var i = 0; i < poll.options.length; i++) ...[
            if (i > 0) const SizedBox(height: 6),
            _pollOptionRow(
              poll: poll,
              index: poll.displayIndex(i),
              outgoing: outgoing,
              titleColor: titleColor,
              subColor: subColor,
              barTrack: barTrack,
              barFill: barFill,
              canVote: canVote,
              showResults: showResults,
              total: total,
            ),
          ],
          const SizedBox(height: 8),
          if (canVote && poll.allowMultipleAnswers)
            Center(
              child: TextButton(
                key: const ValueKey('poll-submit'),
                onPressed:
                    _pendingPollChoices == null ||
                        (!poll.hasChosen && _pollSelection(poll).isEmpty)
                    ? null
                    : () {
                        final selected = _pollSelection(poll);
                        setState(() => _pendingPollChoices = null);
                        widget.onVotePoll?.call(message, selected);
                      },
                child: Text(AppStrings.t(AppStringKeys.pollSubmitVotes)),
              ),
            ),
          if (poll.isQuiz && showResults) ...[
            if (poll.explanationImage != null)
              _pollMediaThumb(
                poll.explanationImage!,
                maxWidth: _bubbleMaxWidth() - 24,
              ),
            if (poll.explanation.isNotEmpty)
              _formattedField(
                poll.explanation,
                poll.explanationEntities,
                AppTextStyle.callout(titleColor),
                outgoing,
              ),
            if (poll.explanationImage != null || poll.explanation.isNotEmpty)
              const SizedBox(height: 8),
          ],
          _cardSummary(
            Text(
              AppStrings.t(
                total == 1
                    ? AppStringKeys.pollOneVote
                    : AppStringKeys.pollVoteCount,
                {'value1': total},
              ),
              textAlign: TextAlign.center,
              style: AppTextStyle.footnote(subColor),
            ),
            outgoing,
          ),
          ?footer,
        ],
      ),
    );
  }

  Widget _pollOptionRow({
    required MessagePoll poll,
    required int index,
    required bool outgoing,
    required Color titleColor,
    required Color subColor,
    required Color barTrack,
    required Color barFill,
    required bool canVote,
    required bool showResults,
    required int total,
  }) {
    final option = poll.options[index];
    final percent = !showResults
        ? 0
        : (option.votePercentage ??
                  (total == 0 ? 0 : (100 * option.voterCount / total).round()))
              .clamp(0, 100);
    final ratio = percent / 100.0;
    final chosen = canVote && poll.allowMultipleAnswers
        ? _pendingPollChoices?.contains(_optionKey(poll, index)) ??
              option.isChosen
        : option.isChosen;
    final graded =
        showResults && poll.isQuiz && poll.correctOptionIds.isNotEmpty;
    final correct = graded && poll.correctOptionIds.contains(index);
    final wrong = graded && chosen && !correct;
    final child = Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(10, 8, 10, 8),
      decoration: BoxDecoration(
        color: chosen
            ? (outgoing
                  ? context.colors.outgoingBubble.primary.withValues(
                      alpha: 0.18,
                    )
                  : context.chatThemeAccent.withValues(alpha: 0.10))
            : Colors.transparent,
        borderRadius: BorderRadius.circular(AppRadius.control),
        border: Border.all(
          color: outgoing
              ? context.colors.outgoingBubble.primary.withValues(alpha: 0.28)
              : surfaceBorder(context),
          width: AppMetric.divider,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (correct || wrong)
                Icon(
                  correct ? Icons.check_circle_rounded : Icons.cancel_rounded,
                  color: correct
                      ? barFill
                      : Theme.of(context).colorScheme.error,
                  semanticLabel: AppStrings.t(
                    correct
                        ? AppStringKeys.pollCorrectLabel
                        : AppStringKeys.pollWrongLabel,
                  ),
                  size: 18,
                )
              else
                Icon(
                  poll.allowMultipleAnswers
                      ? (chosen
                            ? Icons.check_box_rounded
                            : Icons.check_box_outline_blank_rounded)
                      : (chosen
                            ? Icons.radio_button_checked_rounded
                            : Icons.radio_button_off_rounded),
                  size: 18,
                  color: titleColor,
                ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (option.image != null) ...[
                      _pollMediaThumb(
                        option.image!,
                        width: option.imageWidth,
                        height: option.imageHeight,
                        maxWidth: _bubbleMaxWidth() - 72,
                      ),
                      const SizedBox(height: 6),
                    ],
                    _formattedField(
                      option.text,
                      option.entities,
                      AppTextStyle.body(titleColor),
                      outgoing,
                    ),
                  ],
                ),
              ),
              if (showResults)
                Text('$percent%', style: AppTextStyle.footnote(subColor)),
            ],
          ),
          if (showResults) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: ratio,
                minHeight: 4,
                backgroundColor: barTrack,
                color: barFill,
              ),
            ),
          ],
        ],
      ),
    );
    if (!canVote) return child;
    return InkWell(
      borderRadius: BorderRadius.circular(AppRadius.control),
      onTap: () {
        if (poll.allowMultipleAnswers) {
          setState(() {
            final choices = _pendingPollChoices ??= <Object>{
              for (var i = 0; i < poll.options.length; i++)
                if (poll.options[i].isChosen) _optionKey(poll, i),
            };
            final key = _optionKey(poll, index);
            if (!choices.remove(key)) choices.add(key);
          });
        } else {
          widget.onVotePoll?.call(message, chosen ? const <int>[] : [index]);
        }
      },
      child: child,
    );
  }

  Widget _pollMediaThumb(
    TdFileRef image, {
    int? width,
    int? height,
    required double maxWidth,
  }) {
    final size = _fitSize(
      width: width,
      height: height,
      maxWidth: maxWidth.clamp(80, _bubbleMaxWidth()),
      maxHeight: 180,
      fallback: Size(maxWidth.clamp(80, 200), 120),
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppRadius.control),
      child: SizedBox(
        width: size.width,
        height: size.height,
        child: TDImage(
          photo: image,
          cornerRadius: 0,
          cacheWidth: _cachePx(size.width),
          cacheHeight: _cachePx(size.height),
          showProgress: true,
        ),
      ),
    );
  }

  String? _caption() {
    // Keep original text so TDLib entity offsets stay aligned; only use trim
    // to decide emptiness / placeholders.
    final raw = message.captionText;
    if (raw.trim().isEmpty) return null;
    return raw;
  }

  Widget _attachmentPoster(
    TdFileRef image,
    Size size,
    double radius, {
    int? sourceWidth,
    int? sourceHeight,
  }) {
    final width = sourceWidth ?? message.imageWidth ?? 0;
    final height = sourceHeight ?? message.imageHeight ?? 0;
    final letterbox =
        width > 0 &&
        height > 0 &&
        (width / height - size.aspectRatio).abs() > 0.01;
    final decodeSize = chatMediaDecodeSize(
      sourceWidth: width,
      sourceHeight: height,
      logicalBounds: size,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    Widget imageLayer(BoxFit fit, {bool progress = false}) => TDImage(
      allowUploadingLocalPath: message.isOutgoing || message.isSending,
      photo: image,
      cornerRadius: 0,
      fit: fit,
      cacheWidth: decodeSize?.width.ceil() ?? _cachePx(size.width),
      cacheHeight: decodeSize?.height.ceil(),
      showProgress: progress,
    );
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (letterbox) MediaBackdropBlur(child: imageLayer(BoxFit.cover)),
          imageLayer(BoxFit.contain, progress: true),
        ],
      ),
    );
  }

  Size _imageDisplaySize() {
    final maxWidth = _mediaMaxWidth();
    final maxHeight = chatMediaMaxHeight(maxWidth);
    final natural = _fitSize(
      width: message.imageWidth,
      height: message.imageHeight,
      maxWidth: maxWidth,
      maxHeight: maxHeight,
      fallback: Size(maxWidth, maxWidth * 0.72),
    );
    // A caption belongs to the attachment card, not the narrow portrait frame.
    return chatCaptionMediaSize(
      natural,
      maxWidth,
      grouped: _groupsMediaCaption(_caption()),
    );
  }

  Size _fitSize({
    required int? width,
    required int? height,
    required double maxWidth,
    required double maxHeight,
    required Size fallback,
  }) {
    final w = width, h = height;
    if (w == null || h == null || w <= 0 || h <= 0) {
      return fallback;
    }
    final aspect = w / h;
    var dw = maxWidth;
    var dh = dw / aspect;
    if (dh > maxHeight) {
      dh = maxHeight;
      dw = dh * aspect;
    }
    return Size(dw, dh);
  }

  Size _stickerSize() {
    const maxSide = 120.0;
    final w = message.imageWidth, h = message.imageHeight;
    if (w == null || h == null || w <= 0 || h <= 0) {
      return const Size(maxSide, maxSide);
    }
    final aspect = w / h;
    return aspect >= 1
        ? Size(maxSide, maxSide / aspect)
        : Size(maxSide * aspect, maxSide);
  }

  // MARK: - Voice

  Widget _voiceBubble(MessageVoice voice, bool outgoing) {
    final player = _voicePlayer ??= VoicePlayer();
    final colors = context.colors;
    final accent = outgoing
        ? colors.outgoingBubble.primary
        : context.chatThemeAccent;
    final senderHeader = _senderHeaderRow();
    final showMeta = _showMessageMeta;
    final hasCaption = _caption() != null;
    return AnimatedBuilder(
      animation: player,
      child: hasCaption ? _captionContent(outgoing) : null,
      builder: (context, caption) {
        final total = player.total.inMilliseconds > 0
            ? player.total
            : Duration(seconds: voice.duration);
        final fraction = total.inMilliseconds > 0
            ? (player.position.inMilliseconds / total.inMilliseconds).clamp(
                0.0,
                1.0,
              )
            : 0.0;
        return Container(
          width: math.min(300, _bubbleMaxWidth()),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: _glassBubbleDecoration(outgoing),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (senderHeader != null) ...[
                senderHeader,
                const SizedBox(height: 4),
              ],
              if (_hasForwardOrigin) ...[
                _forwardHeader(outgoing),
                const SizedBox(height: 4),
              ],
              VoiceMessageContent(
                voice: voice,
                accountSlot: _accountSlot,
                chatId: message.chatId ?? 0,
                messageId: message.id,
                accent: accent,
                textColor: outgoing
                    ? colors.outgoingBubble.primary
                    : colors.bubbleIncomingText,
                secondary: outgoing
                    ? colors.outgoingBubble.secondary
                    : colors.textSecondary,
                track: outgoing
                    ? accent.withValues(alpha: .3)
                    : colors.textTertiary.withValues(alpha: .6),
                playing: player.isPlaying,
                loading: player.isLoading,
                position: player.position,
                fraction: fraction,
                onPlay: () => player.toggleVoice(
                  voice.file,
                  chatId: message.chatId,
                  messageId: message.id,
                  accountSlot: _accountSlot,
                ),
                onSeek: (fraction) =>
                    player.seekFraction(fraction, voice.duration),
                metadata: showMeta && !hasCaption
                    ? _messageMetaRow(
                        outgoing: outgoing,
                        color: outgoing
                            ? colors.outgoingBubble.secondary
                            : colors.textTertiary,
                      )
                    : null,
              ),
              if (caption != null) ...[
                const SizedBox(height: 6),
                caption,
              ] else if (_hasReactions) ...[
                const SizedBox(height: 6),
                _reactionChips(onBubble: true, outgoing: outgoing),
              ],
            ],
          ),
        );
      },
    );
  }

  static String _durationString(int seconds) =>
      '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

  // MARK: - Contact

  Widget _contactCard(MessageContact contact, bool outgoing) {
    final c = context.colors;
    final primary = outgoing ? c.outgoingBubble.primary : c.bubbleIncomingText;
    final secondary = outgoing ? c.outgoingBubble.secondary : c.textSecondary;
    final senderHeader = _senderHeaderRow();
    final phone = contact.formattedPhone.trim();

    void openContact() {
      if (contact.userId > 0) {
        widget.onOpenContact?.call(contact);
      } else if (phone.isNotEmpty) {
        unawaited(showPhoneNumberActions(context, phone));
      }
    }

    return Semantics(
      button: contact.userId > 0 || phone.isNotEmpty,
      label: contact.displayName,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: openContact,
        child: Container(
          width: math.min(280, _bubbleMaxWidth()),
          padding: EdgeInsets.fromLTRB(12, 10, 12, _showMessageMeta ? 28 : 12),
          decoration: _glassBubbleDecoration(outgoing),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (senderHeader != null) ...[
                senderHeader,
                const SizedBox(height: 8),
              ],
              if (_hasForwardOrigin) ...[
                _forwardHeader(outgoing),
                const SizedBox(height: 8),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  PhotoAvatar(
                    title: contact.displayName,
                    photo: contact.photo,
                    size: 46,
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          contact.displayName,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.body(
                            primary,
                            weight: AppTextWeight.semibold,
                          ),
                        ),
                        if (phone.isNotEmpty) ...[
                          const SizedBox(height: 3),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => unawaited(
                              showPhoneNumberActions(context, phone),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: Text(
                                phone,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.footnote(secondary),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  // MARK: - Location

  Widget _locationBubble(MessageLocation location) {
    final c = context.colors;
    final senderHeader = _senderHeaderRow();
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => NavoRouter.pushPage<void>(
        context,
        LocationDetailView(
          location: location,
          chatId: widget.message.chatId,
          messageId: widget.message.id,
          accountSlot: _accountSlot,
        ),
      ),
      child: Container(
        width: 220,
        decoration: BoxDecoration(
          color: c.card,
          borderRadius: BorderRadius.circular(AppRadius.control),
          border: messageSurfaceBorder(
            brightness: Theme.of(context).brightness,
            color: c.divider,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (senderHeader != null) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                child: senderHeader,
              ),
              const SizedBox(height: 3),
            ],
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (location.title?.isNotEmpty ?? false)
                        ? location.title!
                        : AppStrings.t(AppStringKeys.composerLocation),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.body(
                      c.bubbleIncomingText,
                      weight: AppTextWeight.medium,
                    ),
                  ),
                  if (location.address?.isNotEmpty ?? false) ...[
                    const SizedBox(height: 3),
                    Text(
                      location.address!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.caption(c.textSecondary),
                    ),
                  ],
                ],
              ),
            ),
            _MapThumbnail(
              latitude: location.latitude,
              longitude: location.longitude,
            ),
          ],
        ),
      ),
    );
  }

  // MARK: - File card

  Widget _fileCard(MessageDocument doc, bool outgoing) {
    final c = context.colors;
    final caption = _fileCaptionText;
    final maxWidth = math.min(_bubbleMaxWidth(), 280.0);
    final titleColor = outgoing
        ? context.colors.outgoingBubble.primary
        : c.bubbleIncomingText;
    final secondaryColor = outgoing
        ? context.colors.outgoingBubble.secondary
        : c.textSecondary;
    final preview = message.image;
    final videoDoc = doc.looksLikeVideo;
    final previewSize = preview == null
        ? null
        : _fitSize(
            width: message.imageWidth,
            height: message.imageHeight,
            maxWidth: maxWidth - 4,
            maxHeight: chatMediaMaxHeight(maxWidth),
            fallback: Size(maxWidth - 4, (maxWidth - 4) * 0.56),
          );
    // 图片/视频文档下载完成后，行点击打开应用内置浏览器而非设备打开。
    final Future<void> Function()? builtinOpen;
    if (videoDoc) {
      builtinOpen = widget.onPlayVideo != null
          ? () async => widget.onPlayVideo!(message)
          : null;
    } else if (message.isPhoto || doc.looksLikeImage) {
      builtinOpen = widget.onOpenImage != null
          ? () async => widget.onOpenImage!(message)
          : null;
    } else {
      builtinOpen = null;
    }
    final senderHeader = _senderHeaderRow();
    final footer = _hasReactions ? _messageFooter(outgoing) : null;

    return Container(
      width: maxWidth,
      padding: const EdgeInsets.fromLTRB(10, 10, 12, 10),
      decoration: _glassBubbleDecoration(outgoing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (senderHeader != null) ...[
            senderHeader,
            const SizedBox(height: 6),
          ],
          if (_hasForwardOrigin) ...[
            _forwardHeader(outgoing),
            const SizedBox(height: 6),
          ],
          if (preview != null && previewSize != null) ...[
            GestureDetector(
              onTap: () {
                if (videoDoc) {
                  widget.onPlayVideo?.call(message);
                } else if (message.isPhoto || doc.looksLikeImage) {
                  widget.onOpenImage?.call(message);
                }
              },
              onLongPress: videoDoc
                  ? () => _handleLongPress(MessageActionSource.video)
                  : null,
              onSecondaryTapUp: videoDoc
                  ? (details) => _handleLongPress(
                      MessageActionSource.video,
                      details.globalPosition,
                    )
                  : null,
              child: SizedBox(
                width: previewSize.width,
                height: previewSize.height,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(AppRadius.control),
                      child: TDImage(
                        photo: preview,
                        cornerRadius: 10,
                        cacheWidth: _cachePx(previewSize.width),
                        cacheHeight: _cachePx(previewSize.height),
                        showProgress: true,
                      ),
                    ),
                    if (videoDoc)
                      Center(
                        child: Container(
                          width: 44,
                          height: 44,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.45),
                            shape: BoxShape.circle,
                          ),
                          child: const AppIcon(
                            HeroAppIcons.play,
                            color: Colors.white,
                            size: 22,
                          ),
                        ),
                      ),
                    if (videoDoc && (message.videoDuration ?? 0) > 0)
                      Positioned(
                        left: 6,
                        bottom: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.5),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            _durationString(message.videoDuration!),
                            style: AppTextStyle.tiny(Colors.white),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
          ],
          DocumentFileRow(
            revealOnContextGesture: widget.onLongPress == null,
            doc: doc,
            chatId: message.chatId,
            messageId: message.id,
            titleColor: titleColor,
            secondaryColor: secondaryColor,
            linkColor: outgoing
                ? context.colors.outgoingBubble.link
                : c.linkBlue,
            uploading: message.isSending,
            uploadGlyph: message.isSending
                ? _fileUploadGlyph(outgoing: outgoing)
                : null,
            onOpenBuiltin: builtinOpen,
            trailing: caption.isEmpty && !_hasReactions && _showMessageMeta
                ? _messageMetaRow(
                    outgoing: outgoing,
                    color: _inlineMetaColor(outgoing),
                    compactSignature: true,
                  )
                : null,
          ),
          if (caption.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              height: 0.5,
              color: outgoing
                  ? context.colors.outgoingBubble.primary.withValues(
                      alpha: 0.22,
                    )
                  : c.divider,
            ),
            const SizedBox(height: 8),
            ..._richTextWidgets(
              caption,
              titleColor,
              outgoing ? context.colors.outgoingBubble.link : c.linkBlue,
              outgoing,
              null,
              MessagePresentationStyle.bodySize,
              _showMessageMeta &&
                  !_hasReactions &&
                  !message.isTranslating &&
                  !(message.translationText?.isNotEmpty ?? false),
            ),
            ..._translationAfterCaption(
              outgoing,
              appendMeta: _showMessageMeta && !_hasReactions,
            ),
            ?footer,
          ],
          if (caption.isEmpty && footer != null) footer,
        ],
      ),
    );
  }

  String get _fileCaptionText {
    return message.captionText;
  }

  Widget _fileUploadGlyph({required bool outgoing}) {
    return MessageMetadataRegion(
      message: message,
      updates: MessageMetadataScope.of(context),
      builder: (current) => _fileUploadGlyphFor(current, outgoing: outgoing),
    );
  }

  Widget _fileUploadGlyphFor(ChatMessage current, {required bool outgoing}) {
    final progress = current.uploadProgress;
    // 出站气泡背景跟随品牌色，环必须使用对应的动态前景色；入站气泡
    // 继续使用品牌色环。
    final ringColor = outgoing
        ? context.colors.outgoingBubble.status
        : context.chatThemeAccent;
    final trackColor = outgoing
        ? context.colors.outgoingBubble.primary.withValues(alpha: 0.25)
        : context.chatThemeAccent.withValues(alpha: 0.2);
    return GestureDetector(
      onTap: widget.onCancelSend == null
          ? null
          : () => widget.onCancelSend!(current),
      child: SizedBox(
        width: 44,
        height: 48,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 36,
              height: 36,
              child: CircularProgressIndicator(
                value: progress,
                strokeWidth: 2.5,
                valueColor: AlwaysStoppedAnimation(ringColor),
                backgroundColor: trackColor,
              ),
            ),
            AppIcon(HeroAppIcons.xmark, size: 16, color: ringColor),
          ],
        ),
      ),
    );
  }

  AppColors get c => context.colors;
}

/// A local video has no TDLib thumbnail while it is being uploaded. Showing a
/// paused first frame avoids the old transparent bubble that left only the
/// play button visible. Once TDLib provides [ChatMessage.image], the parent
/// switches back to the normal cached thumbnail automatically.
class _OutgoingVideoPoster extends StatefulWidget {
  const _OutgoingVideoPoster({
    required this.video,
    required this.logicalWidth,
    required this.logicalHeight,
    required this.active,
  });

  final TdFileRef? video;
  final double logicalWidth;
  final double logicalHeight;
  final bool active;

  @override
  State<_OutgoingVideoPoster> createState() => _OutgoingVideoPosterState();
}

class _OutgoingVideoPosterState extends State<_OutgoingVideoPoster> {
  late final int _accountSlot = TdClient.shared.activeSlot;
  MediaSession? _session;
  MediaSession? _openingSession;
  VideoPlayerController? _controller;
  Uint8List? _poster;
  String? _loadedPath;
  Future<void> _loadSerial = Future<void>.value();
  int _loadGeneration = 0;
  StreamSubscription<void>? _recoverySubscription;
  Timer? _inactiveReleaseTimer;

  @override
  void initState() {
    super.initState();
    _recoverySubscription = ResourceRecoveryCoordinator.shared.onRecovered
        .listen((_) {
          if (mounted &&
              widget.active &&
              _controller == null &&
              _poster == null) {
            _load();
          }
        });
    _load();
  }

  @override
  void didUpdateWidget(covariant _OutgoingVideoPoster oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      if (widget.active) {
        _inactiveReleaseTimer?.cancel();
        _inactiveReleaseTimer = null;
      } else {
        _scheduleInactiveRelease();
      }
      _session?.setVisible(widget.active);
      _openingSession?.setVisible(widget.active);
    }
    if (oldWidget.video?.id != widget.video?.id ||
        oldWidget.video?.localPath != widget.video?.localPath ||
        oldWidget.logicalWidth != widget.logicalWidth ||
        oldWidget.logicalHeight != widget.logicalHeight ||
        oldWidget.active != widget.active) {
      _load();
    }
  }

  Future<void> _load() async {
    final generation = ++_loadGeneration;
    final previous = _loadSerial;
    final task = () async {
      try {
        await previous;
      } catch (_) {}
      await _loadForGeneration(generation);
    }();
    _loadSerial = task;
    return task;
  }

  Future<void> _loadForGeneration(int generation) async {
    if (!mounted || generation != _loadGeneration) return;
    if (!widget.active) {
      _session?.setVisible(false);
      _scheduleInactiveRelease();
      return;
    }
    _inactiveReleaseTimer?.cancel();
    _inactiveReleaseTimer = null;
    final ref = widget.video;
    if (ref == null) {
      _loadedPath = null;
      await _releaseCommitted();
      return;
    }
    final localPath = ref.localPath;
    // This poster is display-only and has an image error fallback, so reuse
    // the path already validated by TdFileCenter without a synchronous stat on
    // every message-row rebuild.
    final cachedPath = TdFileCenter.shared.peekCompletedPath(
      ref.id,
      accountSlot: _accountSlot,
    );
    String? path;
    if (localPath != null &&
        localPath.isNotEmpty &&
        await File(localPath).exists()) {
      path = localPath;
    } else if (cachedPath != null && cachedPath.isNotEmpty) {
      // TdFileCenter validates completed paths before publishing them. Avoid a
      // second synchronous stat every time a parent message row rebuilds.
      path = cachedPath;
    }
    if (path == null) {
      _loadedPath = null;
      await _releaseCommitted();
      return;
    }
    if (_loadedPath == path && (_controller != null || _poster != null)) {
      _session?.setVisible(true);
      return;
    }

    await _releaseCommitted();
    if (!mounted || generation != _loadGeneration) return;
    _loadedPath = path;
    if (Platform.isMacOS) {
      final poster = await _loadStaticPoster(path, generation);
      if (!mounted ||
          generation != _loadGeneration ||
          TdClient.shared.activeSlot != _accountSlot) {
        return;
      }
      if (poster != null) {
        setState(() => _poster = poster);
        return;
      }
    }
    final textureBudget = mediaPreviewTextureBudget(
      logicalWidth: widget.logicalWidth,
      logicalHeight: widget.logicalHeight,
      devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
    );
    MediaSession? candidate;
    try {
      candidate = await MediaSessionCoordinator.shared.open(
        MediaSource.file(path),
        kind: MediaKind.preview,
        textureBudget: textureBudget,
      );
      _openingSession = candidate;
      if (!mounted || generation != _loadGeneration || candidate.isReleased) {
        await _releaseCandidate(candidate);
        return;
      }
      final controller = candidate.controller;
      await controller.setVolume(0);
      if (candidate.isReleased) {
        await _releaseCandidate(candidate);
        return;
      }
      // Seek once after initialization so formats with a dark preroll show a
      // real frame. It remains paused; this is a poster, not another player.
      if (controller.value.duration > const Duration(milliseconds: 160)) {
        await controller.seekTo(const Duration(milliseconds: 80));
      }
      if (candidate.isReleased) {
        await _releaseCandidate(candidate);
        return;
      }
      await controller.pause();
      if (!mounted || generation != _loadGeneration || _loadedPath != path) {
        await _releaseCandidate(candidate);
        return;
      }
      if (candidate.isReleased) {
        await _releaseCandidate(candidate);
        return;
      }
      _openingSession = null;
      candidate.setVisible(true);
      candidate.addReleaseListener(_onSessionReleased);
      setState(() {
        _session = candidate;
        _controller = controller;
      });
    } catch (_) {
      if (candidate != null) await _releaseCandidate(candidate);
      if (generation == _loadGeneration) _loadedPath = null;
      // Keep the opaque fallback; a send must never expose the wallpaper as a
      // fake transparent video preview.
    }
  }

  Future<Uint8List?> _loadStaticPoster(String path, int generation) async {
    try {
      final info = await LocalVideoMetadata.chatPoster.load(
        path,
        thumbnail: true,
        isCurrent: () =>
            mounted &&
            generation == _loadGeneration &&
            widget.active &&
            TdClient.shared.activeSlot == _accountSlot,
      );
      return info?.thumbnail;
    } catch (_) {
      // The original texture-based poster remains the compatibility fallback.
      return null;
    }
  }

  Future<void> _releaseCandidate(MediaSession candidate) async {
    if (identical(_openingSession, candidate)) _openingSession = null;
    try {
      await candidate.release();
    } catch (_) {}
  }

  Future<void> _releaseCommitted() async {
    final session = _session;
    _session = null;
    _controller = null;
    if (_poster != null) {
      _poster = null;
      if (mounted) setState(() {});
    }
    if (session == null) return;
    session.removeReleaseListener(_onSessionReleased);
    try {
      await session.release();
    } catch (_) {}
  }

  void _scheduleInactiveRelease() {
    if (_inactiveReleaseTimer != null ||
        (_session == null && _poster == null)) {
      return;
    }
    _inactiveReleaseTimer = Timer(const Duration(seconds: 3), () {
      _inactiveReleaseTimer = null;
      if (!mounted || widget.active) return;
      unawaited(_releaseCommitted());
    });
  }

  void _onSessionReleased() {
    final session = _session;
    if (session == null || !session.isReleased) return;
    _loadGeneration++;
    _session = null;
    _controller = null;
    _loadedPath = null;
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _loadGeneration += 1;
    _inactiveReleaseTimer?.cancel();
    _recoverySubscription?.cancel();
    _poster = null;
    _session?.setVisible(false);
    _openingSession?.setVisible(false);
    unawaited(_releaseCommitted());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final poster = _poster;
    if (poster != null) {
      return Image.memory(
        poster,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) =>
            MediaLoadingBackdrop(seed: widget.video?.id ?? 0),
      );
    }
    final session = _session;
    final controller = _controller;
    if (session == null ||
        session.isReleased ||
        controller == null ||
        !controller.value.isInitialized) {
      return MediaLoadingBackdrop(seed: widget.video?.id ?? 0);
    }
    return FittedBox(
      fit: BoxFit.cover,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: controller.value.size.width,
        height: controller.value.size.height,
        child: VideoPlayer(controller),
      ),
    );
  }
}

/// Static map preview for a location message. Telegram renders the map tile via
/// getMapThumbnailFile (no marker); we overlay a centre pin.
class _MapThumbnail extends StatefulWidget {
  const _MapThumbnail({required this.latitude, required this.longitude});
  final double latitude;
  final double longitude;

  @override
  State<_MapThumbnail> createState() => _MapThumbnailState();
}

class _MapThumbnailState extends State<_MapThumbnail> {
  TdFileRef? _ref;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await TdClient.shared.query({
        '@type': 'getMapThumbnailFile',
        'location': {
          '@type': 'location',
          'latitude': widget.latitude,
          'longitude': widget.longitude,
        },
        'zoom': 16,
        'width': 220,
        'height': 120,
        'scale': 2,
        'chat_id': 0,
      });
      final id = res.integer('id');
      if (mounted && id != null) setState(() => _ref = TdFileRef(id: id));
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SizedBox(
      height: 120,
      width: double.infinity,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (_ref != null)
            TDImage(photo: _ref, cornerRadius: 0)
          else
            Container(color: c.groupedBackground),
          Center(
            child: AppIcon(
              HeroAppIcons.locationPin,
              size: 32,
              color: context.chatThemeAccent,
            ),
          ),
        ],
      ),
    );
  }
}

class _LatexView extends StatelessWidget {
  const _LatexView({
    required this.expression,
    required this.style,
    this.display = false,
  });

  final String expression;
  final TextStyle style;
  final bool display;

  @override
  Widget build(BuildContext context) {
    try {
      return Math.tex(
        expression,
        textStyle: style,
        mathStyle: display ? MathStyle.display : MathStyle.text,
        onErrorFallback: (error) => Text(expression, style: style),
      );
    } catch (_) {
      return Text(expression, style: style);
    }
  }
}

SendShape messageSendShape(ChatMessage m) {
  if (m.forwardOrigin != null ||
      m.forwardFromChatId != null ||
      m.forwardFromUserId != null) {
    return SendShape.forward;
  }
  if (m.isAnimatedEmoji) return SendShape.sticker;
  return switch (m.contentType) {
    'messageSticker' || 'messageAnimatedEmoji' => SendShape.sticker,
    'messageVoiceNote' || 'messageAudio' => SendShape.voice,
    'messageDocument' => SendShape.file,
    'messageVideo' ||
    'messageVideoNote' ||
    'messageAnimation' => SendShape.video,
    'messagePhoto' => SendShape.photo,
    _ when m.replyToMessageId != null => SendShape.reply,
    _ when m.text.length > 90 || m.text.contains('\n') => SendShape.paragraph,
    _ => SendShape.text,
  };
}
