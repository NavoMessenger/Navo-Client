//
//  td_models.dart
//
//  View-facing models parsed from TDLib JSON, plus content→text helpers.
//  The Flutter port of the Swift `TDModels` / `TDParse`.
//

import 'dart:convert';
import 'dart:math' as math;

import 'package:dlibphonenumber/dlibphonenumber.dart';
import 'package:flutter/foundation.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/l10n/telegram_text.dart';

import 'json_helpers.dart';
import 'message_content_diagnostics.dart';
import 'peer_details.dart';
import 'service_message_event.dart';
import 'service_message_presentation.dart';
import '../gift/gift_models.dart';

/// Reference to a downloadable TDLib file (profile photo, thumbnail, …).
class TdFileRef {
  TdFileRef({
    required this.id,
    this.miniThumb,
    this.thumbnail,
    this.animation,
    this.localPath,
    this.hasLocalState = false,
    this.localIsCompleted = false,
    this.localIsUploadSource = false,
    this.localIsDownloadingActive = false,
    this.localDownloadedSize = 0,
    this.localDownloadedPrefixSize = 0,
    this.remoteIsUploadCompleted = false,
    this.size = 0,
    this.emojiStickerId = 0,
  });
  final int id;
  Uint8List? miniThumb; // decoded JPEG for instant placeholder
  TdFileRef? thumbnail; // downloadable thumbnail with the real aspect ratio

  /// `animatedChatPhoto.file` — video/GIF profile avatar (looping MPEG4).
  final TdFileRef? animation;

  /// `file.local.path` — used as a fallback matcher for upload progress
  /// (`updateFile`) when the file id cannot be matched reliably.
  final String? localPath;

  /// TDLib included a local file snapshot, even when its progress is zero.
  final bool hasLocalState;
  final bool localIsCompleted;

  /// TDLib still has the original upload file, even when it is not a
  /// completed download (common for a sender's video message).
  final bool localIsUploadSource;

  /// A channel post can lose its outgoing marker after sendSucceeded. These
  /// TDLib fields distinguish its intact upload source from a partial cache.
  final bool localIsDownloadingActive;
  final int localDownloadedSize;
  final int localDownloadedPrefixSize;
  final bool remoteIsUploadCompleted;
  final int size;

  /// `chatPhotoSticker.type.custom_emoji_id` — when the profile photo is an
  /// animated emoji (dynamic emoji avatar), render it via CustomEmojiView.
  final int emojiStickerId;

  TdFileRef copyWith({TdFileRef? animation, int? emojiStickerId}) => TdFileRef(
    id: id,
    miniThumb: miniThumb,
    thumbnail: thumbnail,
    animation: animation ?? this.animation,
    localPath: localPath,
    hasLocalState: hasLocalState,
    localIsCompleted: localIsCompleted,
    localIsUploadSource: localIsUploadSource,
    localIsDownloadingActive: localIsDownloadingActive,
    localDownloadedSize: localDownloadedSize,
    localDownloadedPrefixSize: localDownloadedPrefixSize,
    remoteIsUploadCompleted: remoteIsUploadCompleted,
    size: size,
    emojiStickerId: emojiStickerId ?? this.emojiStickerId,
  );
}

/// One entry from [getUserProfilePhotos] (`chatPhoto`), with optional animation.
class ProfilePhotoItem {
  const ProfilePhotoItem({required this.image, this.animation});

  /// Largest static size — grid thumbs and still full-screen fallback.
  final TdFileRef image;

  /// `animatedChatPhoto.file` when the profile photo is a video/GIF avatar.
  final TdFileRef? animation;

  bool get isAnimated => animation != null;
}

/// Categories surfaced by the search hub and the media browser.
enum ChatMediaCategory {
  media, // 图片/视频
  file, // 文件
  audio, // 音频/音乐
  link, // 链接
  sticker, // 表情
  voice, // 语音
  member; // 群成员

  String get title => switch (this) {
    ChatMediaCategory.media => telegramText(AppStringKeys.tdMessagePhotoVideo),
    ChatMediaCategory.file => telegramText(AppStringKeys.topicPostContentFile),
    ChatMediaCategory.audio => telegramText(AppStringKeys.composerAudio),
    ChatMediaCategory.link => telegramText(AppStringKeys.sharedMediaLinks),
    ChatMediaCategory.sticker => telegramText(AppStringKeys.tdMessageSticker),
    ChatMediaCategory.voice => telegramText(AppStringKeys.sharedMediaVoice),
    ChatMediaCategory.member => AppStrings.t(
      AppStringKeys.chatInfoGroupMembers,
    ),
  };

  /// The TDLib SearchMessagesFilter `@type`, or null for non-message categories.
  String? get tdFilter => switch (this) {
    ChatMediaCategory.media => 'searchMessagesFilterPhotoAndVideo',
    ChatMediaCategory.file => 'searchMessagesFilterDocument',
    ChatMediaCategory.audio => 'searchMessagesFilterAudio',
    ChatMediaCategory.link => 'searchMessagesFilterUrl',
    ChatMediaCategory.sticker => 'searchMessagesFilterAnimation',
    ChatMediaCategory.voice => 'searchMessagesFilterVoiceNote',
    ChatMediaCategory.member => null,
  };

  String get emptyText => switch (this) {
    ChatMediaCategory.media => telegramText(
      AppStringKeys.tdMessageNoPhotoVideo,
    ),
    ChatMediaCategory.file => telegramText(AppStringKeys.tdMessageNoFiles),
    ChatMediaCategory.audio => telegramText(AppStringKeys.tdMessageNoAudio),
    ChatMediaCategory.link => telegramText(AppStringKeys.tdMessageNoLinks),
    ChatMediaCategory.sticker => telegramText(
      AppStringKeys.tdMessageNoStickers,
    ),
    ChatMediaCategory.voice => telegramText(AppStringKeys.tdMessageNoVoice),
    ChatMediaCategory.member => telegramText(AppStringKeys.tdMessageNoMembers),
  };
}

enum ChatKind { privateChat, group, channel, bot, secret, unknown }

/// A custom (premium) emoji span in a message's text — covers [length] UTF-16
/// units at [offset], rendered inline from custom_emoji_id [id].
class CustomEmojiEntity {
  const CustomEmojiEntity(this.offset, this.length, this.id);
  final int offset;
  final int length;
  final int id;
}

/// A TDLib formattedText entity in message text/caption. Offsets and lengths
/// are UTF-16 code units, matching Dart String indexing.
class MessageTextEntity {
  const MessageTextEntity({
    required this.offset,
    required this.length,
    required this.type,
    this.url,
    this.loginUrlId,
    this.userId,
    this.customEmojiId,
    this.language,
    this.unixTime,
  });

  final int offset;
  final int length;
  final String type;
  final String? url;

  /// TDLib's unique id for inlineKeyboardButtonTypeLoginUrl.
  final int? loginUrlId;
  final int? userId;
  final int? customEmojiId;
  final String? language;

  /// Seconds since epoch for [textEntityTypeDateTime].
  final int? unixTime;

  Map<String, dynamic> toTdJson() => {
    '@type': 'textEntity',
    'offset': offset,
    'length': length,
    'type': {
      '@type': type,
      if (url != null) 'url': url,
      if (userId != null) 'user_id': userId,
      if (customEmojiId != null) 'custom_emoji_id': customEmojiId,
      if (language != null) 'language': language,
      if (unixTime != null) 'unix_time': unixTime,
    },
  };

  int get end => offset + length;
  bool get isCustomEmoji => type == 'textEntityTypeCustomEmoji';
  bool get isDateTime => type == 'textEntityTypeDateTime';
  bool get isBlockQuote =>
      type == 'textEntityTypeBlockQuote' ||
      type == 'textEntityTypeExpandableBlockQuote';
  bool get isExpandableBlockQuote =>
      type == 'textEntityTypeExpandableBlockQuote';
  bool get isPreBlock =>
      type == 'textEntityTypePre' || type == 'textEntityTypePreCode';
  bool get isMathematicalExpression =>
      type == 'textEntityTypeMathematicalExpression';
}

class RichMessageTableCell {
  const RichMessageTableCell({
    required this.text,
    this.entities = const [],
    this.isHeader = false,
  });

  final String text;
  final List<MessageTextEntity> entities;
  final bool isHeader;
}

class RichMessageBlock {
  const RichMessageBlock({
    this.tableRows = const [],
    this.mathExpression,
    this.caption = '',
    this.captionEntities = const [],
    this.text = '',
    this.entities = const [],
    this.photo,
    this.buttons = const [],
  });
  const RichMessageBlock.table(List<List<RichMessageTableCell>> rows)
    : this(tableRows: rows);
  const RichMessageBlock.math(String? expression)
    : this(mathExpression: expression);
  const RichMessageBlock.captionedTable({
    required List<List<RichMessageTableCell>> tableRows,
    String caption = '',
    List<MessageTextEntity> captionEntities = const [],
  }) : this(
         tableRows: tableRows,
         caption: caption,
         captionEntities: captionEntities,
       );

  final List<List<RichMessageTableCell>> tableRows;
  final String? mathExpression;
  final String caption;
  final List<MessageTextEntity> captionEntities;
  final String text;
  final List<MessageTextEntity> entities;
  final MediaAttachment? photo;
  final List<MessageButton> buttons;
  bool get isTable => tableRows.isNotEmpty;
  bool get isMath => mathExpression != null && mathExpression!.isNotEmpty;
}

class _ParsedMarkdownText {
  const _ParsedMarkdownText(this.text, this.entities);

  final String text;
  final List<MessageTextEntity> entities;
}

class _MarkdownMarker {
  const _MarkdownMarker(this.marker, this.type);

  final String marker;
  final String type;
}

class _RichTextBuilder {
  final buffer = StringBuffer();
  final entities = <MessageTextEntity>[];

  int get length => buffer.length;
  bool get isEmpty => buffer.isEmpty;

  void write(String text) => buffer.write(text);

  void blankLine() {
    if (buffer.isEmpty) return;
    final text = buffer.toString();
    if (text.endsWith('\n\n')) return;
    if (text.endsWith('\n')) {
      buffer.write('\n');
    } else {
      buffer.write('\n\n');
    }
  }

  void lineBreak() {
    if (buffer.isNotEmpty && !buffer.toString().endsWith('\n')) {
      buffer.write('\n');
    }
  }

  void entity(
    int start,
    String type, {
    String? url,
    int? userId,
    int? customEmojiId,
    String? language,
    int? unixTime,
  }) {
    final length = this.length - start;
    if (length <= 0) return;
    entities.add(
      MessageTextEntity(
        offset: start,
        length: length,
        type: type,
        url: url,
        userId: userId,
        customEmojiId: customEmojiId,
        language: language,
        unixTime: unixTime,
      ),
    );
  }
}

/// One reaction bucket on a message (emoji or custom-emoji + count + chosen).
class MessageReaction {
  const MessageReaction({
    this.emoji,
    this.customEmojiId = 0,
    this.isPaid = false,
    required this.count,
    required this.chosen,
    this.recentSenders = const [],
    this.paidReactors = const [],
  });
  final String? emoji;
  final int customEmojiId;

  /// True for the channel paid (Stars) reaction bucket.
  final bool isPaid;
  final int count;
  final bool chosen;

  /// Up to 3 recent senders who added this reaction (groups / private).
  final List<ReactionSenderRef> recentSenders;

  /// Top paid reactors from `messageReactions.paid_reactors` (channels).
  final List<PaidReactor> paidReactors;

  /// The TDLib reaction_type for add/removeMessageReaction.
  Map<String, dynamic> get type {
    if (isPaid) return {'@type': 'reactionTypePaid'};
    if (customEmojiId != 0) {
      return {
        '@type': 'reactionTypeCustomEmoji',
        'custom_emoji_id': customEmojiId.toString(),
      };
    }
    return {'@type': 'reactionTypeEmoji', 'emoji': emoji};
  }

  MessageReaction copyWith({
    String? emoji,
    int? customEmojiId,
    bool? isPaid,
    int? count,
    bool? chosen,
    List<ReactionSenderRef>? recentSenders,
    List<PaidReactor>? paidReactors,
  }) {
    return MessageReaction(
      emoji: emoji ?? this.emoji,
      customEmojiId: customEmojiId ?? this.customEmojiId,
      isPaid: isPaid ?? this.isPaid,
      count: count ?? this.count,
      chosen: chosen ?? this.chosen,
      recentSenders: recentSenders ?? this.recentSenders,
      paidReactors: paidReactors ?? this.paidReactors,
    );
  }
}

/// A top paid (Stars) reactor on a channel message.
class PaidReactor {
  const PaidReactor({
    this.senderId = 0,
    this.starCount = 0,
    this.isTop = false,
    this.isMe = false,
    this.isAnonymous = false,
  });

  /// Positive user id, or negative chat id (TDLib chat ids are negative);
  /// 0 for anonymous reactors that aren't the current user.
  final int senderId;
  final int starCount;
  final bool isTop;
  final bool isMe;
  final bool isAnonymous;
}

/// A user or chat that recently added a reaction (from `recent_sender_ids`).
class ReactionSenderRef {
  const ReactionSenderRef({this.userId = 0, this.chatId = 0});

  final int userId;
  final int chatId;

  /// Positive user id, or negative chat id (TDLib chat ids are negative).
  int get id => userId != 0 ? userId : chatId;

  bool get isUser => userId != 0;
}

/// A sender's role in a group/channel.
enum MemberRole { owner, admin, member }

class ChatSummary {
  ChatSummary({
    required this.id,
    required this.title,
    required this.lastMessage,
    required this.lastMessageId,
    required this.date,
    required this.unreadCount,
    required this.order,
    required this.isMuted,
    this.kind = ChatKind.unknown,
    this.photo,
    this.lastSender,
    this.isPinned = false,
    this.isVerified = false,
    this.isScam = false,
    this.isFake = false,
    this.brandEmojiId = 0,
    this.archiveOrder = 0,
    this.isMarkedUnread = false,
    this.draftText = '',
    this.peerUserId,
    this.peerIsPremium = false,
    this.peerIsBot = false,
    this.peerIsDeleted = false,
    this.peerHasMainWebApp = false,
    this.peerAccentColorId = -1,
    this.peerEmojiStatusId = 0,
    this.peerEmojiStatusGiftName = '',
    this.peerEmojiStatusIsCollectible = false,
    this.isForum = false,
    this.lastChatMessage,
    this.lastReadInboxMessageId = 0,
    this.lastReadOutboxMessageId = 0,
    this.isMtprotoProxySponsored = false,
    this.isSavedMessages = false,
    this.unreadMentionCount = 0,
    this.unreadReactionCount = 0,
  });

  final int id;
  String title;
  String lastMessage;
  int lastMessageId;
  int date;
  int unreadCount;
  int order;
  bool isMuted;
  ChatKind kind;
  TdFileRef? photo;
  String? lastSender; // group preview prefix, e.g. "restart:"
  bool isPinned;
  bool isVerified;
  bool isScam;
  bool isFake;

  /// Bot/channel brand verification custom emoji (`bot_verification_icon…`).
  int brandEmojiId;
  int archiveOrder; // > 0 when the chat is in the Archive list
  bool isMarkedUnread; // "标为未读" with no unread count
  String draftText; // unsent draft; shown as "[草稿]" prefix when non-empty
  int? peerUserId; // private/secret chat peer, used for chat-list Premium UI
  bool peerIsPremium;
  bool peerIsBot;

  /// Peer is a deleted / unknown Telegram account.
  bool peerIsDeleted;

  /// Bot has Main Mini App (`userTypeBot.has_main_web_app`).
  bool peerHasMainWebApp;
  int peerAccentColorId;
  int peerEmojiStatusId;

  /// Unique gift slug when [peerEmojiStatusIsCollectible].
  String peerEmojiStatusGiftName;
  bool peerEmojiStatusIsCollectible;
  bool isForum;
  ChatMessage? lastChatMessage;

  /// Incoming messages with id <= this have been read locally. Keeping this
  /// cursor on the list model lets a late TDLib unread aggregate be rejected
  /// when it predates an optimistic in-chat read.
  int lastReadInboxMessageId;

  /// Outgoing messages with id <= this are read by the peer (TDLib outbox).
  int lastReadOutboxMessageId;

  /// TDLib `chatSourceMtprotoProxy`: unjoined channel promoted by the active
  /// MTProto proxy. Official clients keep it pinned at the top of the list.
  bool isMtprotoProxySponsored;

  /// Private chat with the current user (official Saved Messages / 收藏夹).
  bool isSavedMessages;

  /// @mentions + replies to me (TDLib `unread_mention_count`).
  int unreadMentionCount;

  /// Unread reactions on my messages (TDLib `unread_reaction_count`).
  int unreadReactionCount;

  /// Groups & channels use a rounded-square avatar unless UI preferences
  /// override them; people use a circle.
  bool get usesSquareAvatar =>
      kind == ChatKind.group || kind == ChatKind.channel;

  bool get showsRedUnreadIndicator =>
      (unreadCount > 0 && !isMuted) ||
      isMarkedUnread ||
      unreadMentionCount > 0 ||
      unreadReactionCount > 0;

  /// Chat-list preview with mention / reaction badge key prefix for
  /// [ChatPreviewText].
  String get displayLastMessage {
    var text = lastMessage;
    if (unreadMentionCount > 0) {
      const tags = [
        AppStringKeys.commonUiMentionedBySomeoneBadge,
        AppStringKeys.commonUiMentionMeBadge,
      ];
      for (final tag in tags) {
        if (text.startsWith(tag)) return text;
      }
      return '${AppStringKeys.commonUiMentionedBySomeoneBadge} $text';
    }
    if (unreadReactionCount > 0) {
      if (text.startsWith(AppStringKeys.commonUiUnreadReactionBadge)) {
        return text;
      }
      return '${AppStringKeys.commonUiUnreadReactionBadge} $text';
    }
    return text;
  }

  /// Whether the chat-list preview should show outgoing delivery ticks.
  bool get showsLastOutgoingTicks {
    if (kind == ChatKind.channel || isSavedMessages) return false;
    final last = lastChatMessage;
    return last != null && last.isOutgoing;
  }

  /// Last outgoing preview is read by the peer (✓✓).
  bool get lastOutgoingIsRead {
    final last = lastChatMessage;
    if (last == null || !last.isOutgoing || last.isSending || last.isFailed) {
      return false;
    }
    return lastMessageId > 0 && lastMessageId <= lastReadOutboxMessageId;
  }
}

enum ReplyQuoteState { none, resolving, resolved, missing, failed }

/// Lightweight counters for diagnosing reply hydration without logging message
/// text or other user content.
class ReplyQuoteDiagnostics {
  ReplyQuoteDiagnostics._();

  static int stateRegressionBlocked = 0;
}

class ChatMessage {
  ChatMessage({
    required this.id,
    required this.isOutgoing,
    required this.text,
    this.mediaCaption,
    this.captionAboveMedia = false,
    required this.date,
    this.chatId,
    this.senderName,
    this.isService = false,
    this.serviceEvent,
    this.isCall = false,
    this.callIsVideo = false,
    this.callDiscardReason,
    this.callDuration = 0,
    this.contentType,
    this.senderId,
    this.senderBoostCount = 0,
    this.isOneTimeNote = false,
    bool restrictedForTools = false,
    this.autoDeleteAt,
    this.forumTopicId,
    this.videoNote,
    this.senderPhoto,
    this.image,
    this.imageWidth,
    this.imageHeight,
    this.document,
    this.checklist,
    this.game,
    this.htmlWidget,
    this.poll,
    this.music,
    this.senderRole,
    this.senderTitle,
    this.senderIsPremium = false,
    this.senderAccentColorId = -1,
    this.senderEmojiStatusId = 0,
    this.mediaAlbumId = 0,
    this.animatedSticker,
    this.videoSticker,
    this.video,
    this.videoDuration,
    this.diceEmoji,
    this.diceValue,
    this.stickerFileId,
    this.stickerSetId,
    this.isAnimatedEmoji = false,
    this.storyReference,
    this.location,
    this.contact,
    this.voice,
    this.gift,
    this.product,
    this.replyToMessageId,
    this.replyToDate,
    this.replyToEntities = const [],
    this.customEmoji = const [],
    this.textEntities = const [],
    this.linkPreview,
    this.translationText,
    this.translationEntities = const [],
    this.translationLanguageCode,
    this.isTranslating = false,
    this.autoTranslated = false,
    this.showOriginal = false,
    this.buttonRows = const [],
    this.replyKeyboard,
    this.removesReplyKeyboard = false,
    this.richBlocks = const [],
    this.isEdited = false,
    this.canBeEdited = false,
    this.canEditMedia = false,
    this.isSending = false,
    this.isFailed = false,
    this.canRetrySend = false,
    this.sendRetryAfter = 0,
    this.sendErrorMessage,
    this.sendRetryAt,
    this.sendRequiredStars = 0,
    this.sendNeedsDropReply = false,
    this.uploadProgress,
    this.hasCommentThread = false,
    this.commentCount = 0,
    this.lastCommentMessageId,
    int viewCount = 0,
  }) : protectedForTools = restrictedForTools,
       replyQuoteState = replyToMessageId == null
           ? ReplyQuoteState.none
           : ReplyQuoteState.resolving,
       _viewCount = viewCount;

  final int id;
  final bool isOutgoing;
  String text;

  /// Authoritative TDLib caption, including an empty caption. Null is reserved
  /// for non-media/legacy models whose [text] may contain a list preview.
  String? mediaCaption;
  bool captionAboveMedia;

  String get captionText {
    final caption = mediaCaption;
    if (caption != null) return caption;
    // Compatibility for locally constructed models without raw TDLib content.
    final trimmed = text.trim();
    if (trimmed.isEmpty || (trimmed.startsWith('[') && trimmed.endsWith(']')))
      return '';
    final name = document?.fileName.trim() ?? '';
    if (name.isNotEmpty &&
        (trimmed == name || (trimmed.endsWith(name) && trimmed.contains('['))))
      return '';
    return text;
  }

  final int date;
  int? chatId;
  String? senderName;
  bool isService;
  ServiceMessageEvent? serviceEvent;
  bool isCall; // messageCall — a call log; not reactable
  bool callIsVideo; // messageCall.is_video
  // messageCall.discard_reason @type: callDiscardReasonMissed / Declined /
  // Disconnected / HungUp / Empty. Null until the call ends.
  String? callDiscardReason;
  int callDuration; // messageCall.duration, seconds (0 if never connected)
  /// Raw TDLib content @type (messageText / messagePhoto / messageAudio / …).
  /// Kept so we can distinguish kinds the lossy media fields can't (e.g. a
  /// photo vs a video-thumb, or plain text vs an audio/poll placeholder).
  String? contentType;
  int? senderId;
  final int senderBoostCount;
  final bool isOneTimeNote;
  final bool protectedForTools;
  final DateTime? autoDeleteAt;
  // Tools that retain chat content must still exclude timed messages.
  bool get restrictedForTools => protectedForTools || autoDeleteAt != null;
  final int? forumTopicId;
  final TdFileRef? videoNote;
  TdFileRef? senderPhoto;
  TdFileRef? image; // photo / sticker / video-thumb / gif
  int? imageWidth;
  int? imageHeight;
  // Link-preview media remains part of the original text message. Keep its
  // identity for replies/forwarding while selecting the actual playback file.
  TdFileRef? get playbackVideo =>
      video ??
      (document?.looksLikeVideo == true ? document?.file : null) ??
      linkPreview?.video;
  bool get playsLinkPreview =>
      video == null &&
      !(document?.looksLikeVideo ?? false) &&
      linkPreview?.video != null;
  TdFileRef? get playbackThumbnail =>
      playsLinkPreview ? linkPreview?.image : image;
  int? get playbackWidth =>
      playsLinkPreview ? linkPreview?.imageWidth : imageWidth;
  int? get playbackHeight =>
      playsLinkPreview ? linkPreview?.imageHeight : imageHeight;
  int? get playbackDuration =>
      playsLinkPreview ? linkPreview?.videoDuration : videoDuration;

  MessageDocument? document;
  MessageChecklist? checklist;
  MessageGame? game;
  MessageHtmlWidget? htmlWidget;
  MessagePoll? poll;
  MessageMusic? music;
  MemberRole? senderRole;
  String? senderTitle;
  bool senderIsPremium;
  int senderAccentColorId;
  int senderEmojiStatusId;
  int mediaAlbumId;
  TdFileRef? animatedSticker; // .tgs (Lottie) sticker file
  TdFileRef? videoSticker; // .webm video sticker file
  TdFileRef? video; // playable video file (messageVideo)
  int? videoDuration; // seconds, for the duration badge
  String? diceEmoji; // messageDice emoji, e.g. 🎲 / 🎯 / 🏀
  int? diceValue; // messageDice value reported by TDLib
  int? stickerFileId; // any sticker's file id (for "add to favorites")
  int? stickerSetId; // the sticker's set id (for 表情详情)
  bool isAnimatedEmoji; // single-emoji message (messageAnimatedEmoji)
  final ({int poster, int id})? storyReference;
  MessageLocation? location;
  MessageContact? contact;
  MessageVoice? voice;
  MessageGiftInfo? gift;
  MessageProduct? product;

  // 引用 / reply: the message this one replies to, resolved lazily for the quote.
  int? replyToMessageId;
  int? replyToChatId; // chat that owns the quoted message (cross-chat replies)
  int? replyToDate; // unix timestamp of the quoted message
  String? replyToSender; // resolved sender name of the quoted message
  String? replyToPreview; // one-line preview of the quoted message
  List<MessageTextEntity> replyToEntities;
  int?
  replyToSenderUserId; // origin user/chat id when known, for lazy name hydrate
  TdFileRef? replyToImage; // media/poll thumb shown in the quote chrome
  bool replyToQuoteIsManual =
      false; // textQuote.is_manual — keep selected snippet
  int? replyToChecklistTaskId;
  String? replyToPollOptionId; // reply linked to a specific poll option

  ReplyQuoteState replyQuoteState;

  /// Compatibility bridge while call sites migrate to [replyQuoteState].
  bool get replyToMissing => replyQuoteState == ReplyQuoteState.missing;
  set replyToMissing(bool value) {
    if (value) {
      replyQuoteState = ReplyQuoteState.missing;
    } else if (replyToMessageId == null) {
      replyQuoteState = ReplyQuoteState.none;
    } else if (hasReplyQuoteContent) {
      replyQuoteState = ReplyQuoteState.resolved;
    } else {
      replyQuoteState = ReplyQuoteState.resolving;
    }
  }

  /// TDLib `contains_unread_mention` — @me or reply-to-me still unread.
  bool containsUnreadMention = false;

  /// TDLib unread reactions left on this (usually outgoing) message.
  int unreadReactionCount = 0;

  /// Whether the quote chrome has enough content to render (avoid empty gray bars).
  bool get hasReplyQuoteContent {
    if (replyToMessageId == null) return false;
    return (replyToPreview?.trim().isNotEmpty ?? false) ||
        (replyToSender?.trim().isNotEmpty ?? false) ||
        replyToImage != null;
  }

  /// Reply target known but preview still hydrating — show a placeholder bar.
  bool get hasReplyQuotePending =>
      replyToMessageId != null &&
      replyQuoteState == ReplyQuoteState.resolving &&
      !hasReplyQuoteContent;

  /// Carries already-hydrated reply metadata across TDLib message updates.
  ///
  /// A newly parsed update may omit reply details that were resolved locally.
  /// Only merge snapshots for the same target; a changed target must never
  /// inherit the previous quote. Terminal states are monotonic, except that a
  /// newly authoritative resolved payload may replace an older missing state.
  void mergeReplyQuoteSnapshotFrom(
    ChatMessage previous, {
    bool inheritMissingTarget = false,
  }) {
    if (replyToMessageId == null && inheritMissingTarget) {
      replyToMessageId = previous.replyToMessageId;
      replyToChatId = previous.replyToChatId;
    }
    final targetId = replyToMessageId;
    final previousTargetId = previous.replyToMessageId;
    if (targetId == null ||
        previousTargetId == null ||
        targetId != previousTargetId) {
      return;
    }
    if (replyToChatId != null &&
        previous.replyToChatId != null &&
        replyToChatId != previous.replyToChatId) {
      return;
    }

    if ((replyToChecklistTaskId != null &&
            replyToChecklistTaskId != previous.replyToChecklistTaskId) ||
        (replyToPollOptionId != null &&
            replyToPollOptionId != previous.replyToPollOptionId)) {
      return;
    }
    replyToChatId ??= previous.replyToChatId;
    replyToPreview = (replyToPreview?.trim().isNotEmpty ?? false)
        ? replyToPreview
        : previous.replyToPreview;
    if (replyToEntities.isEmpty && replyToPreview == previous.replyToPreview) {
      replyToEntities = previous.replyToEntities;
    }
    replyToSender = (replyToSender?.trim().isNotEmpty ?? false)
        ? replyToSender
        : previous.replyToSender;
    replyToDate ??= previous.replyToDate;
    replyToSenderUserId ??= previous.replyToSenderUserId;
    replyToImage ??= previous.replyToImage;
    replyToQuoteIsManual =
        replyToQuoteIsManual || previous.replyToQuoteIsManual;
    replyToChecklistTaskId ??= previous.replyToChecklistTaskId;
    replyToPollOptionId ??= previous.replyToPollOptionId;

    final nextState = replyQuoteState;
    final previousState = previous.replyQuoteState;
    if (nextState == ReplyQuoteState.resolved) return;
    if (previousState == ReplyQuoteState.resolved ||
        previousState == ReplyQuoteState.missing ||
        previousState == ReplyQuoteState.failed) {
      if (kDebugMode && nextState == ReplyQuoteState.resolving) {
        ReplyQuoteDiagnostics.stateRegressionBlocked++;
      }
      replyQuoteState = previousState;
    }
  }

  // Service messages such as member joins may carry affected user ids, resolved
  // by the chat view model once TDLib can provide display names.

  // Inline custom (premium) emoji spans within `text`.
  List<CustomEmojiEntity> customEmoji;
  List<MessageTextEntity> textEntities;
  MessageLinkPreview? linkPreview;
  String? translationText;
  List<MessageTextEntity> translationEntities;
  String? translationLanguageCode;
  bool isTranslating;

  /// 自动翻译的译文（区别于手动点按翻译）：默认以译文为主体显示，可切回原文。
  bool autoTranslated;

  /// 自动翻译消息是否显示原文（点击“原文”后为 true，再点“译文”恢复）。
  bool showOriginal;

  /// Inline keyboard only (`replyMarkupInlineKeyboard`), rendered under the bubble.
  List<List<MessageButton>> buttonRows;

  /// Reply keyboard attached to this message (`replyMarkupShowKeyboard`).
  ReplyKeyboardMarkup? replyKeyboard;

  /// `replyMarkupRemoveKeyboard` — clears the chat-level reply keyboard.
  bool removesReplyKeyboard;
  List<RichMessageBlock> richBlocks;

  bool isEdited; // shows a "已编辑" tag
  /// TDLib message.can_be_edited — covers own messages and editable channel posts.
  bool canBeEdited;

  /// TDLib message.can_edit_media — 是否可用 editMessageMedia 替换媒体。
  bool canEditMedia;

  /// Outgoing message still uploading / waiting for the server ack.
  bool isSending;

  /// Outgoing message failed to send.
  bool isFailed;
  final bool canRetrySend;
  final double sendRetryAfter;
  final String? sendErrorMessage;
  final DateTime? sendRetryAt;
  final int sendRequiredStars;
  final bool sendNeedsDropReply;

  /// 0..1 while an outgoing media file is uploading; null when unknown/idle.
  double? uploadProgress;
  bool hasCommentThread;
  int
  commentCount; // channel discussion replies/comments, when TDLib exposes it
  int? lastCommentMessageId;

  /// Channel (and some group) post views from `interaction_info.view_count`.
  /// Nullable slot so hot-reloaded instances without the field don't crash.
  int? _viewCount;
  int get viewCount => _viewCount ?? 0;
  set viewCount(int value) => _viewCount = value;
  List<MessageReaction> reactions = const [];
  String? forwardOrigin; // display name of the original author/chat
  String? forwardAuthorSignature; // channel/chat signature (secondary)
  int? forwardFromUserId; // origin user, resolved lazily to forwardOrigin
  int? forwardFromChatId; // origin chat/channel, resolved lazily
  int? forwardFromMessageId; // origin channel message_id when available

  /// Bot that generated this message via an inline query (`via_bot_user_id`).
  int? viaBotUserId;
  String? viaBotUsername;

  /// A plain text message (messageText) — not an audio/poll/contact placeholder.
  bool get isPlainText => contentType == 'messageText';

  bool get isGift => GiftParse.isGiftContentType(contentType);

  /// A real photo (messagePhoto) — not a sticker / GIF / video thumbnail, all
  /// of which also set [image].
  bool get isPhoto => contentType == 'messagePhoto';

  /// Telegram GIF / MPEG4 animation (`messageAnimation`). Stored in [video].
  bool get isAnimation => contentType == 'messageAnimation';

  /// Visual media that Telegram may place in the same media album.
  ///
  /// Stickers, GIFs and video stickers also have thumbnails in [image], but
  /// they are not part of photo/video album merging.
  bool get isAlbumVisualMedia =>
      image != null &&
      (contentType == 'messagePhoto' || contentType == 'messageVideo');

  /// Documents / audio that Telegram groups into a file album.
  bool get isAlbumFileMedia =>
      document != null ||
      music != null ||
      contentType == 'messageDocument' ||
      contentType == 'messageAudio';

  /// Any message that can share a non-zero [mediaAlbumId] with siblings.
  bool get isAlbumMedia => isAlbumVisualMedia || isAlbumFileMedia;

  bool get isDice =>
      contentType == 'messageDice' && (diceEmoji ?? '').isNotEmpty;

  /// Whether message repeat may apply: service messages and call
  /// logs can't be copied by the server; every other kind goes through
  /// forwardMessages(send_copy) and is repeatable.
  bool get isRepeatable => !isService && !isCall && !isOneTimeNote;

  /// Photo / video / document / etc. captions are edited via editMessageCaption.
  bool get supportsCaptionEdit {
    switch (contentType) {
      case 'messagePhoto':
      case 'messageVideo':
      case 'messageDocument':
      case 'messageAnimation':
      case 'messageAudio':
      case 'messageVoiceNote':
        return true;
      default:
        // Album tiles sometimes only carry media fields.
        return isAlbumVisualMedia || isAlbumFileMedia;
    }
  }

  /// True when this message can be edited in the composer (text or caption).
  ///
  /// Prefer TDLib [canBeEdited]; fall back to [isOutgoing] because some channel
  /// / album payloads omit or delay `can_be_edited`.
  bool get canEditInComposer =>
      (canBeEdited || isOutgoing) && (isPlainText || supportsCaptionEdit);

  /// 是否允许替换媒体（照片/视频/动图/文档）。
  bool get hasEditableMedia =>
      canEditMedia ||
      ((canBeEdited || isOutgoing) &&
          (isPhoto ||
              contentType == 'messageVideo' ||
              isAnimation ||
              document != null));

  /// Text shown in the composer when starting an edit (strips media placeholders).
  String get editableComposerText {
    if (isPlainText) return text;
    if (!supportsCaptionEdit) return text;
    return captionText;
  }
}

class MessageButton {
  const MessageButton({
    required this.text,
    required this.type,
    this.url,
    this.loginUrlId,
    this.data,
    this.userId,
    this.copyText,
    this.switchInlineQuery,
    this.switchInlineInCurrentChat = false,
    this.switchInlineAllowUsers = true,
    this.switchInlineAllowBots = true,
    this.switchInlineAllowGroups = true,
    this.switchInlineAllowChannels = true,
    this.isReplyKeyboard = false,
    this.request,
    this.style = 'buttonStyleDefault',
  });

  final String text;
  final String type;
  final String? url;
  final String style;
  final int? loginUrlId;
  final String? data;
  final int? userId;
  final String? copyText;
  final String? switchInlineQuery;
  final bool switchInlineInCurrentChat;
  final bool switchInlineAllowUsers;
  final bool switchInlineAllowBots;
  final bool switchInlineAllowGroups;
  final bool switchInlineAllowChannels;
  final bool isReplyKeyboard;
  final TdObject? request;
  bool get disabled => type == 'inlineKeyboardButtonTypeDisabled';

  bool get isSwitchInline =>
      type == 'inlineKeyboardButtonTypeSwitchInline' ||
      type == 'inlineKeyboardButtonTypeSwitchInlineChosenChats' ||
      (switchInlineQuery ?? '').isNotEmpty;

  bool get isSwitchInlineChosenChats =>
      type == 'inlineKeyboardButtonTypeSwitchInlineChosenChats';

  bool get isCallback =>
      type == 'inlineKeyboardButtonTypeCallback' ||
      type == 'inlineKeyboardButtonTypeCallbackWithPassword' ||
      type == 'inlineKeyboardButtonTypeCallbackGame';

  bool get isBuy => type == 'inlineKeyboardButtonTypeBuy';

  bool get isWebApp =>
      type == 'inlineKeyboardButtonTypeWebApp' ||
      type == 'keyboardButtonTypeWebApp';
}

/// Persistent bot reply keyboard (`replyMarkupShowKeyboard`), shown above/below
/// the composer — not attached to a message bubble.
class ReplyKeyboardMarkup {
  const ReplyKeyboardMarkup({
    required this.rows,
    this.oneTime = false,
    this.isPersonal = false,
    this.isPersistent = false,
    this.inputFieldPlaceholder = '',
  });

  final List<List<MessageButton>> rows;
  final bool oneTime;
  final bool isPersonal;
  final bool isPersistent;
  final String inputFieldPlaceholder;
}

/// New protocol-layer message widgets, distinct from URL-based HTML5 games.
class MessageHtmlWidget {
  const MessageHtmlWidget({
    required this.html,
    this.width = 0,
    this.height = 0,
    this.publicData = '',
    this.chatData = '',
    this.widgetId = 0,
    this.isCopy = false,
    this.canQuery = false,
    this.backgroundQuery = false,
    this.captionAbove = false,
  });
  final String html;
  final int width, height, widgetId;
  final String publicData, chatData;
  final bool isCopy, canQuery, backgroundQuery, captionAbove;
}

/// Telegram HTML5 game identity is kept separate from ordinary link previews.
class MessageGame {
  const MessageGame({
    required this.id,
    required this.shortName,
    required this.title,
    required this.description,
    required this.cover,
    this.animation,
  });
  final int id;
  final String shortName;
  final String title;
  final String description;
  final MessageLinkPreview cover;
  final TdFileRef? animation;
}

class MessageLinkPreview {
  const MessageLinkPreview({
    required this.url,
    required this.displayUrl,
    required this.siteName,
    required this.title,
    required this.description,
    this.descriptionEntities = const [],
    this.image,
    this.imageWidth,
    this.imageHeight,
    this.video,
    this.videoDuration,
    this.showLargeMedia = false,
    this.showMediaAboveDescription = false,
    this.showAboveText = false,
    this.type = '',
  });

  final String url;
  final String displayUrl;
  final String siteName;
  final String title;
  final String description;
  final List<MessageTextEntity> descriptionEntities;
  final TdFileRef? image;
  final int? imageWidth;
  final int? imageHeight;
  final TdFileRef? video;
  final int? videoDuration;
  final bool showLargeMedia;
  final bool showMediaAboveDescription;
  final bool showAboveText;
  final String type;

  bool get hasText =>
      siteName.isNotEmpty ||
      title.isNotEmpty ||
      description.isNotEmpty ||
      displayUrl.isNotEmpty;

  bool get hasMedia => image != null || video != null;

  bool get isVideoPreview =>
      video != null ||
      type == 'linkPreviewTypeVideo' ||
      type == 'linkPreviewTypeEmbeddedVideoPlayer' ||
      type == 'linkPreviewTypeExternalVideo';
}

class MessageDocument {
  MessageDocument({
    required this.fileName,
    required this.size,
    required this.ext,
    required this.file,
    this.mimeType,
    this.isDownloaded = false,
  });
  final String fileName;
  final int size;
  final String ext;
  final TdFileRef? file;

  /// TDLib `document.mime_type` when present.
  final String? mimeType;

  /// Local TDLib download completed (updated live from updateFile / open).
  bool isDownloaded;

  /// True when the document is a video file (mime `video/*` or common video
  /// extensions), even though it was sent as a generic document.
  bool get looksLikeVideo {
    final mime = (mimeType ?? '').toLowerCase();
    if (mime.startsWith('video/')) return true;
    switch (ext.toUpperCase()) {
      case 'MP4':
      case 'MOV':
      case 'M4V':
      case 'WEBM':
      case 'MKV':
      case 'AVI':
      case 'FLV':
      case '3GP':
      case '3G2':
      case 'MPEG':
      case 'MPG':
      case 'WMV':
        return true;
      default:
        return false;
    }
  }

  /// True when the document is an image file (mime `image/*` or common image
  /// extensions), even though it was sent as a generic document.
  bool get looksLikeImage {
    final mime = (mimeType ?? '').toLowerCase();
    if (mime.startsWith('image/')) return true;
    switch (ext.toUpperCase()) {
      case 'PNG':
      case 'JPG':
      case 'JPEG':
      case 'WEBP':
      case 'GIF':
      case 'HEIC':
      case 'HEIF':
      case 'BMP':
        return true;
      default:
        return false;
    }
  }
}

/// Display fields only. Never keep payment payloads or infer a purchase
/// from an inline button. Locked media supplies no full-size attachment.
class MessageProduct {
  const MessageProduct({
    required this.currency,
    required this.amount,
    required this.blocks,
    required this.locked,
    required this.isTest,
    this.media = const [],
    this.canSave = false,
  });
  final List<MediaAttachment> media;
  final String currency;
  final int amount;
  final List<RichMessageBlock> blocks;
  final bool locked, isTest, canSave;
}

class MessageChecklistTask {
  MessageChecklistTask({
    required this.id,
    required this.text,
    required this.isCompleted,
    this.entities = const [],
    this.completionDate = 0,
    this.completedBy,
  });
  final List<MessageTextEntity> entities;
  final int completionDate;
  final TdObject? completedBy;
  bool updating = false;
  final int id;
  final String text;
  bool isCompleted;
}

class MessageChecklist {
  MessageChecklist({
    required this.title,
    required this.tasks,
    this.titleEntities = const [],
    this.othersCanMarkAsDone = false,
    this.canMarkAsDone = false,
    this.canAddTasks = false,
  });
  final String title;
  final List<MessageChecklistTask> tasks;
  final List<MessageTextEntity> titleEntities;
  final bool othersCanMarkAsDone;
  final bool canMarkAsDone;
  final bool canAddTasks;

  int get completedCount => tasks.where((t) => t.isCompleted).length;
}

class MessagePollOption {
  MessagePollOption({
    this.id = '',
    required this.text,
    this.entities = const [],
    this.votePercentage,
    required this.voterCount,
    required this.isChosen,
    this.isBeingChosen = false,
    this.image,
    this.imageWidth,
    this.imageHeight,
  });
  final String id;
  final String text;
  final List<MessageTextEntity> entities;
  final int? votePercentage;
  final int voterCount;
  final bool isChosen;
  final bool isBeingChosen;
  final TdFileRef? image;
  final int? imageWidth;
  final int? imageHeight;
}

class MessagePoll {
  MessagePoll({
    required this.question,
    required this.options,
    required this.totalVoterCount,
    this.questionEntities = const [],
    this.descriptionEntities = const [],
    this.optionOrder = const [],
    this.canSeeResults,
    this.allowsRevoting = true,
    this.restricted = false,
    this.correctOptionIds = const [],
    this.explanation = '',
    this.explanationEntities = const [],
    this.explanationImage,
    this.isAnonymous = true,
    this.allowMultipleAnswers = false,
    this.isClosed = false,
    this.isQuiz = false,
    this.description = '',
    this.image,
    this.imageWidth,
    this.imageHeight,
  });
  final String question;
  final List<MessagePollOption> options;
  final int totalVoterCount;
  final List<MessageTextEntity> questionEntities, descriptionEntities;
  // Keep TDLib indices stable when only the display order is shuffled.
  final List<int> optionOrder;
  final bool? canSeeResults;
  final bool allowsRevoting, restricted;
  final List<int> correctOptionIds;
  final String explanation;
  final List<MessageTextEntity> explanationEntities;
  final TdFileRef? explanationImage;
  int displayIndex(int index) =>
      optionOrder.isEmpty ? index : optionOrder[index];
  final bool isAnonymous;
  final bool allowMultipleAnswers;
  final bool isClosed;
  final bool isQuiz;

  /// Optional poll description (`messagePoll.description`).
  final String description;

  /// Media attached to the poll itself (`messagePoll.media`).
  final TdFileRef? image;
  final int? imageWidth;
  final int? imageHeight;

  bool get hasChosen => options.any((o) => o.isChosen);
  bool get showResults => canSeeResults ?? (isClosed || hasChosen);
}

class MessageMusic {
  MessageMusic({
    required this.title,
    this.performer,
    this.cover,
    this.file,
    this.duration = 0,
  });
  final String title;
  final String? performer;
  final TdFileRef? cover;
  final TdFileRef? file;
  final int duration;
}

class MessageLocation {
  MessageLocation({
    required this.latitude,
    required this.longitude,
    this.title,
    this.address,
    this.livePeriod,
    this.expiresAt,
  });
  final double latitude;
  final double longitude;
  String? title;
  String? address;

  static const forever = 0x7fffffff;
  final int? livePeriod;
  final DateTime? expiresAt;

  bool get isLive => livePeriod != null;

  int remainingAt(DateTime now) {
    final end = expiresAt;
    if (end == null) return livePeriod == forever ? forever : 0;
    return math.max(0, (end.difference(now).inMilliseconds + 999) ~/ 1000);
  }
}

/// Structured payload for a Telegram `messageContact` message.
class MessageContact {
  MessageContact({
    required this.firstName,
    required this.lastName,
    required this.phoneNumber,
    required this.vcard,
    required this.userId,
    this.photo,
  });

  final String firstName;
  final String lastName;
  final String phoneNumber;
  final String vcard;
  final int userId;
  TdFileRef? photo;

  String get name => [
    firstName.trim(),
    lastName.trim(),
  ].where((part) => part.isNotEmpty).join(' ');

  String get formattedPhone => TDParse.formatPhone(phoneNumber);

  String get displayName {
    final value = name;
    if (value.isNotEmpty) return value;
    final phone = formattedPhone.trim();
    if (phone.isNotEmpty) return phone;
    return telegramText(AppStringKeys.tdMessageContactCard);
  }
}

enum VoiceRecognitionStatus { none, pending, text, error }

@immutable
class VoiceRecognitionResult {
  const VoiceRecognitionResult({
    this.status = VoiceRecognitionStatus.none,
    this.text = '',
    this.error = '',
  });

  factory VoiceRecognitionResult.fromJson(Map<String, dynamic>? json) {
    switch (json?['@type']) {
      case 'speechRecognitionResultPending':
        return VoiceRecognitionResult(
          status: VoiceRecognitionStatus.pending,
          text: json?['partial_text'] as String? ?? '',
        );
      case 'speechRecognitionResultText':
        return VoiceRecognitionResult(
          status: VoiceRecognitionStatus.text,
          text: json?['text'] as String? ?? '',
        );
      case 'speechRecognitionResultError':
        return VoiceRecognitionResult(
          status: VoiceRecognitionStatus.error,
          error: (json?['error'] as Map?)?['message'] as String? ?? '',
        );
      default:
        return const VoiceRecognitionResult();
    }
  }

  final VoiceRecognitionStatus status;
  final String text;
  final String error;
}

/// TDLib packs voice amplitudes consecutively into five bits per sample.
List<int> decodeVoiceWaveform(String? encoded) {
  if (encoded == null || encoded.isEmpty) return const [];
  try {
    final bytes = base64Decode(encoded);
    return List<int>.generate(bytes.length * 8 ~/ 5, (index) {
      final bit = index * 5;
      final offset = bit % 8;
      final value =
          bytes[bit ~/ 8] |
          ((bit ~/ 8 + 1 < bytes.length ? bytes[bit ~/ 8 + 1] : 0) << 8);
      return (value >> offset) & 31;
    }, growable: false);
  } on FormatException {
    return const [];
  }
}

class MessageVoice {
  MessageVoice({
    required this.file,
    required this.duration,
    this.waveform = const [],
    this.recognition = const VoiceRecognitionResult(),
  });
  final TdFileRef? file;
  final int duration;
  final List<int> waveform;
  final VoiceRecognitionResult recognition;
}

/// The first public name can be collectible and cannot be changed with
/// setUsername / setSupergroupUsername. Only edit the designated name.
@immutable
class PeerUsernames {
  const PeerUsernames({this.active = const [], this.editable = ''});

  factory PeerUsernames.fromPeer(Map<String, dynamic> peer) => PeerUsernames(
    active: TDParse.allActiveUsernames(peer),
    editable:
        (peer.obj('usernames')?.str('editable_username') ??
                peer.str('username') ??
                '')
            .trim(),
  );

  final List<String> active;
  final String editable;
  String get primary => active.firstOrNull ?? '';
  String get label => TDParse.usernameLabel(active);

  PeerUsernames afterEdit(String value) {
    final next = value.trim();
    final names = [...active];
    final index = names.indexWhere(
      (name) => name.toLowerCase() == editable.toLowerCase(),
    );
    if (index >= 0) names.removeAt(index);
    if (next.isNotEmpty &&
        !names.any((name) => name.toLowerCase() == next.toLowerCase())) {
      names.insert(index < 0 ? names.length : index, next);
    }
    return PeerUsernames(active: names, editable: next);
  }
}

class Contact {
  Contact({
    required this.id,
    required this.name,
    required this.usernames,
    required this.statusText,
    this.photo,
    this.isOnline = false,
  });
  final int id;
  final String name;
  final List<String> usernames;
  String? get username => usernames.firstOrNull;
  String get usernameLabel => TDParse.usernameLabel(usernames);
  bool matchesUsername(String query) {
    final term = query.toLowerCase();
    return usernames.any((name) => name.toLowerCase().contains(term));
  }

  final String statusText;
  TdFileRef? photo;
  bool isOnline;
}

class CurrentUser {
  CurrentUser({
    required this.id,
    required this.name,
    required this.phoneNumber,
    this.usernames = const [],
    this.photo,
    this.emojiStatusId = 0,
    this.emojiStatusGiftName = '',
    this.emojiStatusIsCollectible = false,
    this.isPremium = false,
  });
  int id;
  String name;
  String phoneNumber;
  final List<String> usernames;
  String? get username => usernames.firstOrNull;
  TdFileRef? photo;
  int emojiStatusId; // display custom_emoji_id (or model id for hung gift)
  String emojiStatusGiftName;
  bool emojiStatusIsCollectible;
  bool isPremium; // Telegram Premium subscriber
}

/// Name-line emoji status: custom emoji or worn upgraded (collectible) gift.
class PeerEmojiStatus {
  const PeerEmojiStatus({
    this.kind = PeerEmojiStatusKind.none,
    this.customEmojiId = 0,
    this.upgradedGiftId = 0,
    this.giftTitle = '',
    this.giftName = '',
    this.symbolCustomEmojiId = 0,
    this.backdropCenterColor,
    this.backdropEdgeColor,
    this.backdropSymbolColor,
    this.backdropTextColor,
  });

  static const empty = PeerEmojiStatus();

  final PeerEmojiStatusKind kind;

  /// Display sticker id (`custom_emoji_id` or upgraded gift `model_custom_emoji_id`).
  final int customEmojiId;
  final int upgradedGiftId;
  final String giftTitle;

  /// Unique slug for `getUpgradedGift` / deep links.
  final String giftName;

  /// Pattern emoji for profile / sheet backdrop.
  final int symbolCustomEmojiId;
  final int? backdropCenterColor;
  final int? backdropEdgeColor;
  final int? backdropSymbolColor;
  final int? backdropTextColor;

  bool get isEmpty => kind == PeerEmojiStatusKind.none || customEmojiId == 0;
  bool get isCollectible => kind == PeerEmojiStatusKind.upgradedGift;
  bool get hasBackdrop =>
      isCollectible &&
      (backdropCenterColor != null ||
          backdropEdgeColor != null ||
          symbolCustomEmojiId != 0);
}

enum PeerEmojiStatusKind { none, customEmoji, upgradedGift }

// MARK: - Parsing

abstract final class TDParse {
  static String primaryUsername(Map<String, dynamic>? object) =>
      PeerDetailsParser.primaryUsername(object);

  static List<String> allActiveUsernames(Map<String, dynamic>? object) =>
      PeerDetailsParser.allActiveUsernames(object);

  static String usernameLabel(List<String> names) =>
      names.map((name) => '@$name').join('  ');

  static ChatKind chatKind(Map<String, dynamic> chat) {
    final t = chat.obj('type');
    switch (t?.type) {
      case 'chatTypePrivate':
        return ChatKind.privateChat;
      case 'chatTypeSecret':
        return ChatKind.secret;
      case 'chatTypeBasicGroup':
        return ChatKind.group;
      case 'chatTypeSupergroup':
        return (t?.boolean('is_channel') ?? false)
            ? ChatKind.channel
            : ChatKind.group;
      default:
        return ChatKind.unknown;
    }
  }

  static ChatSummary? chat(Map<String, dynamic> chat) {
    final id = chat.int64('id');
    if (id == null) return null;
    final title = chat.str('title') ?? '—';
    final unread = chat.integer('unread_count') ?? 0;
    final unreadMentions = chat.integer('unread_mention_count') ?? 0;
    final unreadReactions = chat.integer('unread_reaction_count') ?? 0;

    var lastText = '';
    var lastMessageId = 0;
    var date = 0;
    ChatMessage? lastChatMessage;
    final last = chat.obj('last_message');
    if (last != null) {
      lastMessageId = last.int64('id') ?? 0;
      date = last.integer('date') ?? 0;
      lastChatMessage = message(last);
      final content = last.obj('content');
      if (content != null) {
        lastText = isServiceContent(content.type)
            ? serviceText(
                content,
                isChannel: chat.obj('type')?.boolean('is_channel') == true,
                sender: last.obj('sender_id'),
              )
            : messageText(content);
      }
    }

    int order = 0, archiveOrder = 0;
    bool pinned = false;
    var mtprotoProxySponsored = false;
    final positions = chat.objects('positions');
    if (positions != null) {
      for (final pos in positions) {
        switch (pos.obj('list')?.type) {
          case 'chatListMain':
            order = pos.int64('order') ?? 0;
            pinned = pos.boolean('is_pinned') ?? false;
            mtprotoProxySponsored =
                pos.obj('source')?.type == 'chatSourceMtprotoProxy';
            // Official clients pin the proxy-associated channel at the top
            // while it remains unsubscribed; TDLib may leave is_pinned false
            // and rely on the elevated sponsored order instead.
            if (mtprotoProxySponsored) pinned = true;
          case 'chatListArchive':
            archiveOrder = pos.int64('order') ?? 0;
        }
      }
    }

    final muted =
        (chat.obj('notification_settings')?.integer('mute_for') ?? 0) > 0;

    final type = chat.obj('type');
    return ChatSummary(
      id: id,
      title: title,
      lastMessage: lastText,
      lastMessageId: lastMessageId,
      date: date,
      unreadCount: unread,
      order: order,
      isMuted: muted,
      kind: chatKind(chat),
      photo: smallPhoto(chat.obj('photo')),
      isPinned: pinned,
      archiveOrder: archiveOrder,
      isMarkedUnread: chat.boolean('is_marked_as_unread') ?? false,
      draftText: draftText(chat.obj('draft_message')),
      peerUserId: switch (type?.type) {
        'chatTypePrivate' || 'chatTypeSecret' => type?.int64('user_id'),
        _ => null,
      },
      isForum: chat.boolean('view_as_topics') ?? false,
      lastChatMessage: lastChatMessage,
      lastReadInboxMessageId: chat.int64('last_read_inbox_message_id') ?? 0,
      lastReadOutboxMessageId: chat.int64('last_read_outbox_message_id') ?? 0,
      isMtprotoProxySponsored: mtprotoProxySponsored,
      unreadMentionCount: unreadMentions,
      unreadReactionCount: unreadReactions,
    );
  }

  /// Applies only the fields named by a TDLib incremental chat update.
  ///
  /// [chat] parsing intentionally provides safe defaults for incomplete
  /// objects. Those defaults are correct when presenting a full `getChat`
  /// response, but must never replace an already displayed summary after an
  /// unrelated update such as an unread counter or a draft change.
  static void applyChatSummaryFields(
    ChatSummary target,
    ChatSummary source,
    Set<String> fields,
  ) {
    if (fields.contains('title')) target.title = source.title;
    if (fields.contains('last_message')) {
      target
        ..lastMessage = source.lastMessage
        ..lastMessageId = source.lastMessageId
        ..date = source.date
        ..lastChatMessage = source.lastChatMessage;
    }
    if (fields.contains('notification_settings')) {
      target.isMuted = source.isMuted;
    }
    if (fields.contains('photo')) target.photo = source.photo;
    if (fields.contains('unread_count')) {
      target.unreadCount = source.unreadCount;
    }
    if (fields.contains('is_marked_as_unread')) {
      target.isMarkedUnread = source.isMarkedUnread;
    }
    if (fields.contains('draft_message')) target.draftText = source.draftText;
    if (fields.contains('last_read_inbox_message_id')) {
      target.lastReadInboxMessageId = source.lastReadInboxMessageId;
    }
    if (fields.contains('last_read_outbox_message_id')) {
      target.lastReadOutboxMessageId = source.lastReadOutboxMessageId;
    }
    if (fields.contains('unread_mention_count')) {
      target.unreadMentionCount = source.unreadMentionCount;
    }
    if (fields.contains('unread_reaction_count')) {
      target.unreadReactionCount = source.unreadReactionCount;
    }
    if (fields.contains('positions')) {
      target
        ..order = source.order
        ..archiveOrder = source.archiveOrder
        ..isPinned = source.isPinned
        ..isMtprotoProxySponsored = source.isMtprotoProxySponsored;
    }
    if (fields.contains('type')) {
      target
        ..kind = source.kind
        ..peerUserId = source.peerUserId;
    }
    if (fields.contains('view_as_topics')) target.isForum = source.isForum;
  }

  /// Text of a chat's unsent draft for the composer (never uses list-only markers).
  ///
  /// Supports current TDLib (`content` / `draftMessageContentText`) and the
  /// legacy `input_message_text` / `inputMessageText` shape.
  static String draftComposerText(Map<String, dynamic>? draft) {
    if (draft == null) return '';
    final content = draft.obj('content');
    if (content != null) {
      if (content.type != 'draftMessageContentText') return '';
      return content.obj('text')?.str('text') ?? '';
    }
    final legacy = draft.obj('input_message_text');
    if (legacy != null && legacy.type != 'inputMessageText') return '';
    return legacy?.obj('text')?.str('text') ?? '';
  }

  /// Text of a chat's unsent draft for the chat list preview, or '' if none.
  /// Reply-only drafts return a single ellipsis so the list can show [草稿].
  static String draftText(Map<String, dynamic>? draft) {
    if (draft == null) return '';
    final text = draftComposerText(draft);
    if (text.trim().isNotEmpty) return text;
    // Reply-only drafts still need a non-empty marker so the chat list shows
    // the [草稿] badge.
    if (draft.obj('reply_to') != null) return '…';
    return text;
  }

  /// Builds a [draftMessage] payload for [setChatDraftMessage] (current TDLib).
  static Map<String, dynamic> draftMessagePayload({
    required String text,
    List<Map<String, dynamic>> entities = const [],
    int? replyMessageId,
    int? dateSeconds,
  }) {
    return {
      '@type': 'draftMessage',
      'date': dateSeconds ?? DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'content': {
        '@type': 'draftMessageContentText',
        'text': {
          '@type': 'formattedText',
          'text': text,
          if (entities.isNotEmpty) 'entities': entities,
        },
      },
      if (replyMessageId != null)
        'reply_to': {
          '@type': 'inputMessageReplyToMessage',
          'message_id': replyMessageId,
        },
    };
  }

  /// `topic_id` for [setChatDraftMessage], or null for the chat-level draft.
  static Map<String, dynamic>? draftTopicId(int messageThreadId) {
    if (messageThreadId == 0) return null;
    return {
      '@type': 'messageTopicThread',
      'message_thread_id': messageThreadId,
    };
  }

  static ChatMessage? message(Map<String, dynamic> message) {
    final id = message.int64('id');
    if (id == null) return null;
    final chatId = message.int64('chat_id');
    final outgoing = message.boolean('is_outgoing') ?? false;
    final autoDeleteIn = message.dbl('auto_delete_in') ?? 0;
    final date = message.integer('date') ?? 0;
    final content = message.obj('content');
    if (MessageContentDiagnostics.enabled) {
      MessageContentDiagnostics.observe(content, message['reply_markup']);
    }
    final caption = mediaCaption(content);
    final service = isServiceContent(content?.type);
    final isCall = content?.type == 'messageCall';
    final callIsVideo = isCall && (content?.boolean('is_video') ?? false);
    final callDuration = isCall ? (content?.integer('duration') ?? 0) : 0;
    final callDiscardReason = isCall
        ? content?.obj('discard_reason')?.type
        : null;
    final text = service
        ? serviceText(content, sender: message.obj('sender_id'))
        : caption != null && caption.isNotEmpty
        ? caption
        : (content != null
              ? messageText(content)
              : telegramText(AppStringKeys.chatSearchMessageResultLabel));

    int? senderId;
    final sender = message.obj('sender_id');
    switch (sender?.type) {
      case 'messageSenderUser':
        senderId = sender?.int64('user_id');
      case 'messageSenderChat':
        senderId = sender?.int64('chat_id');
    }

    final media = mediaAttachment(content);

    // 转发: forward_info.origin identifies the original author.
    // Display name is user/chat title (resolved lazily); author_signature is
    // secondary and must not become the primary label.
    final origin = message.obj('forward_info')?.obj('origin');
    String? fwdName;
    String? fwdSignature;
    int? fwdUserId, fwdChatId, fwdMessageId;
    switch (origin?.type) {
      case 'messageOriginUser':
        fwdUserId = origin?.int64('sender_user_id');
      case 'messageOriginChat':
        fwdChatId = origin?.int64('sender_chat_id');
        fwdSignature = _cleanString(origin?.str('author_signature'));
      case 'messageOriginChannel':
        fwdChatId = origin?.int64('chat_id');
        fwdMessageId = origin?.int64('message_id');
        fwdSignature = _cleanString(origin?.str('author_signature'));
      case 'messageOriginHiddenUser':
        fwdName = _cleanString(origin?.str('sender_name'));
    }

    // 引用: messageReplyToMessage may already carry quote / content / origin.
    final replyTo = message.obj('reply_to');
    final story = content?.type == 'messageStory'
        ? content
        : replyTo?.type == 'messageReplyToStory'
        ? replyTo
        : null;
    final poster = story?.int64('story_poster_chat_id') ?? 0;
    final storyId = story?.integer('story_id') ?? 0;
    int? replyToMessageId;
    int? replyToChatId;
    int? replyToDate;
    String? replyToPreview;
    String? replyToSender;
    int? replyToSenderUserId;
    TdFileRef? replyToImage;
    List<MessageTextEntity> replyToEntities = const [];
    var replyToQuoteIsManual = false;
    var hasInlineReplyContent = false;
    int? replyToChecklistTaskId;
    String? replyToPollOptionId;
    if (replyTo?.type == 'messageReplyToMessage') {
      final rid = replyTo?.int64('message_id');
      replyToMessageId = (rid == null || rid == 0) ? null : rid;
      final rawReplyChatId = replyTo?.int64('chat_id');
      // TDLib documents 0 as "unknown chat". Keeping 0 as an actual id sends
      // local lookups to an invalid chat and delays every cross-chat quote.
      replyToChatId = rawReplyChatId == null || rawReplyChatId == 0
          ? null
          : rawReplyChatId;
      final originDate = replyTo?.integer('origin_send_date') ?? 0;
      if (originDate > 0) replyToDate = originDate;
      final quote = replyTo?.obj('quote');
      final quoteFormatted = quote?.obj('text');
      final rawQuoteText = quoteFormatted?.str('text') ?? quote?.str('text');
      final quoteEntities = textEntities(quoteFormatted);
      replyToQuoteIsManual = quote?.boolean('is_manual') ?? false;
      final pollOptionId = _cleanString(replyTo?.str('poll_option_id'));
      replyToPollOptionId = pollOptionId;
      final taskId = replyTo?.integer('checklist_task_id') ?? 0;
      if (taskId != 0) replyToChecklistTaskId = taskId;
      final replyContent = replyTo?.obj('content');
      hasInlineReplyContent = replyContent != null;
      final part = replyPart(
        list: taskId == 0 ? null : checklistAttachment(replyContent),
        taskId: replyToChecklistTaskId,
        poll: pollOptionId == null ? null : pollAttachment(replyContent),
        optionId: pollOptionId,
      );
      final formatted = formattedTextForContent(replyContent)?.str('text');
      final rawContentPreview =
          part?.text ??
          (formatted != null && formatted.isNotEmpty
              ? formatted
              : replyContent == null
              ? null
              : messageText(replyContent));
      final contentEntities =
          part?.entities ?? messageTextEntities(replyContent);
      // Manual selection keeps the snippet; otherwise prefer full content
      // (poll question / caption) so short auto-quotes like "Trakt" don't win.
      if (replyToQuoteIsManual && rawQuoteText != null) {
        final normalized = _normalizeReplyText(rawQuoteText, quoteEntities);
        replyToPreview = normalized.text;
        replyToEntities = normalized.entities;
      } else {
        final raw = rawContentPreview ?? rawQuoteText;
        final entities = rawContentPreview != null
            ? contentEntities
            : quoteEntities;
        final normalized = _normalizeReplyText(raw, entities);
        replyToPreview = normalized.text;
        replyToEntities = normalized.entities;
      }
      replyToImage = replyContentImage(
        replyContent,
        pollOptionId: pollOptionId,
      );
      final replyOrigin = replyTo?.obj('origin');
      switch (replyOrigin?.type) {
        case 'messageOriginUser':
          replyToSenderUserId = replyOrigin?.int64('sender_user_id');
        case 'messageOriginHiddenUser':
          replyToSender = _cleanString(replyOrigin?.str('sender_name'));
        case 'messageOriginChat':
          // Resolve chat title lazily — signature is optional secondary text.
          replyToSenderUserId = replyOrigin?.int64('sender_chat_id');
        case 'messageOriginChannel':
          replyToSenderUserId = replyOrigin?.int64('chat_id');
      }
    }

    final parsedEntities = messageTextEntities(content);
    // Skip lightweight markdown when the text has @username tokens: `_…_`
    // italic markers otherwise tear apart common bot names like @foo_bar_bot.
    final markdown =
        !service &&
            content?.type != 'messageGame' &&
            content?.type != 'messageInvoice' &&
            content?.type != 'messagePaidMedia' &&
            content?.type != 'messageChecklist' &&
            content?.type != 'messagePoll' &&
            parsedEntities.isEmpty &&
            !_containsPublicMention(text) &&
            !_containsUrlLike(text)
        ? _markdownText(text)
        : null;
    final interaction = message.obj('interaction_info');
    final replyInfo = interaction?.obj('reply_info');
    final viewCount = interaction?.integer('view_count') ?? 0;
    var displayText = content?.type == 'messageWidget'
        ? caption ?? ''
        : content?.type == 'messageGame'
        ? content?.obj('game')?.obj('text')?.str('text') ?? ''
        : markdown?.text ?? text;
    var displayEntities = markdown?.entities ?? parsedEntities;
    final richBlocks = <RichMessageBlock>[
      if (service)
        ...serviceTextBlocks(content)
      else
        ...richMessageBlocks(content),
    ];
    if (!service &&
        content?.type != 'messageRichMessage' &&
        content?.type != 'messageInvoice' &&
        content?.type != 'messagePaidMedia' &&
        content?.type != 'messageChecklist' &&
        content?.type != 'messagePoll') {
      final extracted = _extractMarkdownTables(displayText, displayEntities);
      displayText = extracted.text;
      displayEntities = extracted.entities;
      richBlocks.addAll(extracted.blocks);
    }

    final buttonRows = messageButtonRows(message.obj('reply_markup'));

    return ChatMessage(
        id: id,
        isOutgoing: outgoing,
        text: displayText,
        captionAboveMedia:
            content?.boolean('show_caption_above_media') ?? false,
        mediaCaption: caption == null
            ? null
            : caption.isEmpty
            ? ''
            : displayText,
        date: date,
        chatId: chatId,
        isService: service,
        serviceEvent:
            ServiceMessageEvent.supports(content?.type) && content != null
            ? ServiceMessageEvent.fromJson(
                content,
                message.obj('sender_id'),
                topicId:
                    message.obj('topic_id')?.int64('forum_topic_id') ??
                    message.obj('topic_id')?.int64('message_thread_id') ??
                    message.int64('message_thread_id'),
              )
            : null,
        isCall: isCall,
        callIsVideo: callIsVideo,
        callDiscardReason: callDiscardReason,
        callDuration: callDuration,
        contentType: content?.type,
        senderId: senderId,
        senderBoostCount:
            sender?.type == 'messageSenderUser' &&
                message['is_outgoing'] != true
            ? message.integer('sender_boost_count') ?? 0
            : 0,
        senderTitle:
            _cleanString(message.str('sender_tag')) ??
            _cleanString(message.str('author_signature')),
        mediaAlbumId: message.int64('media_album_id') ?? 0,
        image: media.image,
        imageWidth: media.width,
        imageHeight: media.height,
        document: media.document,
        checklist: checklistAttachment(content),
        game: gameAttachment(content),
        htmlWidget: htmlWidgetAttachment(content),
        poll: pollAttachment(content),
        music: media.music,
        animatedSticker: media.animated,
        videoSticker: media.videoSticker,
        video: media.video,
        videoDuration: media.videoDuration,
        diceEmoji: content?.type == 'messageDice'
            ? content?.str('emoji')
            : null,
        diceValue: content?.type == 'messageDice'
            ? content?.integer('value')
            : null,
        stickerFileId: media.stickerFileId,
        stickerSetId: media.stickerSetId,
        isAnimatedEmoji: media.isAnimatedEmoji,
        storyReference: poster != 0 && storyId > 0
            ? (poster: poster, id: storyId)
            : null,
        location: locationAttachment(content),
        contact: contactAttachment(content),
        forumTopicId: message.obj('topic_id')?.int64('forum_topic_id'),
        restrictedForTools:
            message['self_destruct_type'] != null ||
            message['is_content_secret'] == true ||
            message['has_protected_content'] == true,
        autoDeleteAt: autoDeleteIn > 0
            ? DateTime.now().add(
                Duration(milliseconds: (autoDeleteIn * 1000).floor()),
              )
            : null,
        isOneTimeNote:
            message.obj('self_destruct_type')?.type ==
                'messageSelfDestructTypeImmediately' &&
            (content?.type == 'messageVoiceNote' ||
                content?.type == 'messageVideoNote'),
        videoNote: content?.type == 'messageVideoNote'
            ? fileRef(content?.obj('video_note')?.obj('video'))
            : null,
        voice: voiceAttachment(content),
        gift: GiftParse.messageGiftInfo(content),
        product: productAttachment(
          content,
          canSave: message.boolean('can_be_saved') == true,
        ),
        replyToMessageId: replyToMessageId,
        customEmoji: customEmojiEntitiesFrom(parsedEntities),
        textEntities: displayEntities,
        linkPreview: linkPreview(content?.obj('link_preview')),
        buttonRows: buttonRows,
        replyKeyboard: replyKeyboardMarkup(message.obj('reply_markup')),
        removesReplyKeyboard: isReplyKeyboardRemove(
          message.obj('reply_markup'),
        ),
        richBlocks: richBlocks,
        isEdited: (message.integer('edit_date') ?? 0) > 0,
        canBeEdited: message.boolean('can_be_edited') ?? false,
        canEditMedia: message.boolean('can_edit_media') ?? false,
        isSending:
            message.obj('sending_state')?.type == 'messageSendingStatePending',
        isFailed:
            message.obj('sending_state')?.type == 'messageSendingStateFailed',
        canRetrySend:
            message.obj('sending_state')?.boolean('can_retry') ?? false,
        sendRequiredStars:
            message
                .obj('sending_state')
                ?.int64('required_paid_message_star_count') ??
            0,
        sendNeedsDropReply:
            message.obj('sending_state')?.boolean('need_drop_reply') ?? false,
        sendRetryAt: message.obj('sending_state')?['retry_after'] is num
            ? DateTime.now().add(
                Duration(
                  milliseconds:
                      ((message.obj('sending_state')!['retry_after'] as num) *
                              1000)
                          .ceil(),
                ),
              )
            : null,
        sendRetryAfter:
            (message.obj('sending_state')?['retry_after'] as num?)
                ?.toDouble() ??
            0,
        sendErrorMessage: message
            .obj('sending_state')
            ?.obj('error')
            ?.str('message'),
        hasCommentThread: replyInfo != null,
        commentCount:
            replyInfo?.integer('reply_count') ??
            replyInfo?.integer('comment_count') ??
            0,
        lastCommentMessageId: replyInfo?.int64('last_message_id'),
        viewCount: viewCount,
      )
      ..reactions = reactionsFrom(message)
      ..containsUnreadMention =
          message.boolean('contains_unread_mention') ?? false
      ..unreadReactionCount =
          (message.objects('unread_reactions') ?? const []).length
      ..forwardOrigin = fwdName
      ..forwardAuthorSignature = fwdSignature
      ..forwardFromUserId = fwdUserId
      ..forwardFromChatId = fwdChatId
      ..forwardFromMessageId = fwdMessageId
      ..viaBotUserId = (() {
        final id = message.int64('via_bot_user_id') ?? 0;
        return id > 0 ? id : null;
      })()
      ..replyToChatId = replyToChatId
      ..replyToDate = replyToDate
      ..replyToPreview = replyToPreview
      ..replyToEntities = replyToEntities
      ..replyToSender = replyToSender
      ..replyToSenderUserId = replyToSenderUserId
      ..replyToImage = replyToImage
      ..replyToQuoteIsManual = replyToQuoteIsManual
      ..replyToChecklistTaskId = replyToChecklistTaskId
      ..replyToPollOptionId = replyToPollOptionId
      ..replyQuoteState = replyToMessageId == null
          ? ReplyQuoteState.none
          // TDLib may provide quote text for a same-chat media reply while
          // leaving `content` null. That text is displayable, but is not proof
          // that the original (and its thumbnail) has been hydrated.
          : hasInlineReplyContent
          ? ReplyQuoteState.resolved
          : ReplyQuoteState.resolving;
  }

  /// A compact still for the 40px reply chrome. Prefer the downloadable
  /// thumbnail while retaining minithumbnail bytes for the first frame.
  static TdFileRef? replyPreviewFileRef(TdFileRef? source) {
    if (source == null) return null;
    final thumbnail = source.thumbnail;
    if (thumbnail == null || thumbnail.id <= 0 || thumbnail.id == source.id) {
      return source;
    }
    return TdFileRef(
      id: thumbnail.id,
      miniThumb: source.miniThumb ?? thumbnail.miniThumb,
      localPath: thumbnail.localPath,
    );
  }

  /// Thumbnail for a reply quote from inline `messageReplyToMessage.content`.
  static TdFileRef? replyContentImage(
    Map<String, dynamic>? content, {
    String? pollOptionId,
  }) {
    if (content == null) return null;
    if (content.type == 'messagePoll') {
      if (pollOptionId != null && pollOptionId.isNotEmpty) {
        final poll = content.obj('poll');
        for (final o
            in poll?.objects('options') ?? const <Map<String, dynamic>>[]) {
          if (o.str('id') == pollOptionId) {
            final optionImage = pollMediaImage(o.obj('media'));
            if (optionImage != null) return replyPreviewFileRef(optionImage);
            break;
          }
        }
      }
      final pollImage = pollMediaImage(content.obj('media'));
      if (pollImage != null) return replyPreviewFileRef(pollImage);
      final poll = content.obj('poll');
      for (final o
          in poll?.objects('options') ?? const <Map<String, dynamic>>[]) {
        final optionImage = pollMediaImage(o.obj('media'));
        if (optionImage != null) return replyPreviewFileRef(optionImage);
      }
      return null;
    }
    return replyPreviewFileRef(mediaAttachment(content).image);
  }

  /// Thumbnail for a reply quote from an already-parsed quoted message.
  static TdFileRef? replyQuoteImage(
    ChatMessage quoted, {
    String? pollOptionId,
  }) {
    final poll = quoted.poll;
    if (poll != null) {
      if (pollOptionId != null && pollOptionId.isNotEmpty) {
        for (final o in poll.options) {
          if (o.id == pollOptionId && o.image != null) {
            return replyPreviewFileRef(o.image);
          }
        }
      }
      if (poll.image != null) return replyPreviewFileRef(poll.image);
      for (final o in poll.options) {
        if (o.image != null) return replyPreviewFileRef(o.image);
      }
    }
    return replyPreviewFileRef(quoted.image);
  }

  /// Applies `updateMessageInteractionInfo` fields onto an existing message.
  static void applyInteractionInfo(
    ChatMessage message,
    Map<String, dynamic>? interaction,
  ) {
    if (interaction == null) return;
    message.viewCount = interaction.integer('view_count') ?? message.viewCount;
    final replyInfo = interaction.obj('reply_info');
    if (replyInfo != null) {
      message.hasCommentThread = true;
      message.commentCount =
          replyInfo.integer('reply_count') ??
          replyInfo.integer('comment_count') ??
          message.commentCount;
      message.lastCommentMessageId =
          replyInfo.int64('last_message_id') ?? message.lastCommentMessageId;
    }
    message.reactions = reactionsFrom({'interaction_info': interaction});
  }

  static String? _cleanString(String? value) {
    final text = value?.trim();
    return text == null || text.isEmpty ? null : text;
  }

  static ({String? text, List<MessageTextEntity> entities}) _normalizeReplyText(
    String? value,
    List<MessageTextEntity> entities,
  ) {
    if (value == null || value.isEmpty) {
      return (text: null, entities: const []);
    }
    final left = value.length - value.trimLeft().length;
    final right = value.trimRight().length;
    if (right <= left) return (text: null, entities: const []);
    final text = value.substring(left, right);
    final mapped = <MessageTextEntity>[];
    for (final entity in entities) {
      final start = (entity.offset - left).clamp(0, text.length).toInt();
      final end = (entity.end - left).clamp(start, text.length).toInt();
      if (end <= start) continue;
      mapped.add(
        MessageTextEntity(
          offset: start,
          length: end - start,
          type: entity.type,
          url: entity.url,
          userId: entity.userId,
          customEmojiId: entity.customEmojiId,
          language: entity.language,
          unixTime: entity.unixTime,
        ),
      );
    }
    return (text: text, entities: mapped);
  }

  static MessageLinkPreview? linkPreview(Map<String, dynamic>? preview) {
    if (preview == null) return null;
    final type = preview.obj('type');
    final media = linkPreviewMedia(type);
    final description = preview.obj('description');
    final link = MessageLinkPreview(
      url: preview.str('url') ?? '',
      displayUrl: preview.str('display_url') ?? '',
      siteName: preview.str('site_name') ?? '',
      title: preview.str('title') ?? '',
      description: description?.str('text') ?? '',
      descriptionEntities: textEntities(description),
      image: media.image,
      imageWidth: media.width,
      imageHeight: media.height,
      video: media.video,
      videoDuration: media.videoDuration,
      showLargeMedia: preview.boolean('show_large_media') ?? false,
      showMediaAboveDescription:
          preview.boolean('show_media_above_description') ?? false,
      showAboveText: preview.boolean('show_above_text') ?? false,
      type: type?.type ?? '',
    );
    return link.hasText || link.hasMedia ? link : null;
  }

  static MediaAttachment linkPreviewMedia(Map<String, dynamic>? type) {
    if (type == null) return const MediaAttachment();
    switch (type.type) {
      case 'linkPreviewTypeArticle':
      case 'linkPreviewTypePhoto':
      case 'linkPreviewTypeBackground':
      case 'linkPreviewTypeTheme':
        return photoAttachment(type.obj('photo'));
      case 'linkPreviewTypeVideo':
      case 'linkPreviewTypeEmbeddedVideoPlayer':
      case 'linkPreviewTypeExternalVideo':
        final video = videoAttachment(type.obj('video'), type);
        final poster = photoAttachment(type.obj('thumbnail'));
        return MediaAttachment(
          image: video.image ?? poster.image,
          video: video.video,
          width: video.width ?? poster.width,
          height: video.height ?? poster.height,
          videoDuration: video.videoDuration,
        );
      case 'linkPreviewTypeAnimation':
      case 'linkPreviewTypeEmbeddedAnimationPlayer':
        return animationAttachment(type.obj('animation'), type);
      case 'linkPreviewTypeAlbum':
        final media = type['media'];
        if (media is List) {
          for (final item in media.whereType<Map<String, dynamic>>()) {
            final attachment = switch (item.type) {
              'linkPreviewAlbumMediaPhoto' => photoAttachment(
                item.obj('photo'),
              ),
              'linkPreviewAlbumMediaVideo' => videoAttachment(
                item.obj('video'),
                item,
              ),
              _ => const MediaAttachment(),
            };
            if (attachment.image != null || attachment.video != null) {
              return attachment;
            }
          }
        }
      case 'linkPreviewTypeDocument':
        final document = type.obj('document');
        return MediaAttachment(
          image: fileRef(document?.obj('thumbnail')?.obj('file')),
        );
      case 'linkPreviewTypeAudio':
      case 'linkPreviewTypeEmbeddedAudioPlayer':
      case 'linkPreviewTypeExternalAudio':
        final audio = type.obj('audio');
        return MediaAttachment(
          image: fileRef(audio?.obj('album_cover_thumbnail')?.obj('file')),
        );
    }
    return const MediaAttachment();
  }

  static MediaAttachment photoAttachment(Map<String, dynamic>? photo) {
    if (photo == null) return const MediaAttachment();
    final mini = decodeMiniThumb(photo.obj('minithumbnail'));
    final sizes = photo.objects('sizes');
    if (sizes == null || sizes.isEmpty) {
      // Upload / sparse payloads may only ship minithumbnail briefly.
      // Do NOT use mini 40×22 for layout — that jumps when real sizes arrive.
      if (mini == null) return const MediaAttachment();
      return MediaAttachment(
        image: TdFileRef(id: 0, miniThumb: mini),
        width: _reasonableMediaSide(photo.integer('width')),
        height: _reasonableMediaSide(photo.integer('height')),
      );
    }
    // Largest size → stable aspect for the bubble. Mid size → decode file so
    // outgoing originals are not painted at camera resolution then swapped.
    final largest = bestPhotoSize(sizes);
    final preferred = photoBubbleDisplaySize(sizes, largest);
    final preferredArea =
        (preferred.integer('width') ?? 0) * (preferred.integer('height') ?? 0);
    final localSizes = sizes.where((size) {
      final file = size.obj('photo');
      final local = file?.obj('local');
      return (size.integer('width') ?? 0) * (size.integer('height') ?? 0) >=
              preferredArea &&
          (local?.str('path')?.isNotEmpty ?? false) &&
          (local?.boolean('is_downloading_completed') == true ||
              file?.obj('remote')?.boolean('is_uploading_active') == true);
    }).toList();
    // Decode dimensions remain bounded by the bubble; a local original need
    // not wait for the preferred cloud rendition to be generated/downloaded.
    final display = localSizes.isEmpty
        ? preferred
        : photoBubbleDisplaySize(localSizes, bestPhotoSize(localSizes));
    final thumbnail = photoThumbnailSize(sizes, largest);
    return MediaAttachment(
      image: fileRef(
        display.obj('photo'),
        miniThumb: mini,
        thumbnail: fileRef(thumbnail?.obj('photo'), miniThumb: mini),
      ),
      width: largest.integer('width'),
      height: largest.integer('height'),
    );
  }

  static int? _reasonableMediaSide(int? value) {
    if (value == null || value < 64) return null;
    return value;
  }

  /// Chat-bubble decode target: prefer ~800–1280px side, not the full original.
  static Map<String, dynamic> photoBubbleDisplaySize(
    List<Map<String, dynamic>> sizes,
    Map<String, dynamic> largest,
  ) {
    const preferred = 1280;
    const minSide = 320;
    Map<String, dynamic>? bestFit;
    var bestDelta = 1 << 30;
    for (final size in sizes) {
      if (size.obj('photo')?.integer('id') == null) continue;
      final side = [
        size.integer('width') ?? 0,
        size.integer('height') ?? 0,
      ].reduce((a, b) => a > b ? a : b);
      if (side < minSide) continue;
      final delta = (side - preferred).abs();
      if (delta < bestDelta) {
        bestDelta = delta;
        bestFit = size;
      }
    }
    return bestFit ?? largest;
  }

  static MediaAttachment videoAttachment(
    Map<String, dynamic>? video, [
    Map<String, dynamic>? fallback,
  ]) {
    if (video == null) {
      return MediaAttachment(
        width: _reasonableMediaSide(fallback?.integer('width')),
        height: _reasonableMediaSide(fallback?.integer('height')),
        videoDuration: fallback?.integer('duration'),
      );
    }
    final thumb = video.obj('thumbnail');
    final mini = decodeMiniThumb(video.obj('minithumbnail'));
    final width = _reasonableMediaSide(
      video.integer('width') ??
          thumb?.integer('width') ??
          fallback?.integer('width'),
    );
    final height = _reasonableMediaSide(
      video.integer('height') ??
          thumb?.integer('height') ??
          fallback?.integer('height'),
    );
    return MediaAttachment(
      image: previewFileRef(thumb?.obj('file'), miniThumb: mini),
      video: fileRef(video.obj('video')),
      videoDuration: video.integer('duration') ?? fallback?.integer('duration'),
      width: width,
      height: height,
    );
  }

  static MediaAttachment animationAttachment(
    Map<String, dynamic>? animation, [
    Map<String, dynamic>? fallback,
  ]) {
    if (animation == null) {
      return MediaAttachment(
        width: fallback?.integer('width'),
        height: fallback?.integer('height'),
        videoDuration: fallback?.integer('duration'),
      );
    }
    final mini = decodeMiniThumb(animation.obj('minithumbnail'));
    final thumbObj = animation.obj('thumbnail');
    final fmt = thumbObj?.obj('format')?.type ?? '';
    // MPEG4 posters are video first-frames — never feed them to Image/TDImage.
    final TdFileRef? still;
    if (fmt == 'thumbnailFormatMpeg4') {
      still = mini != null ? TdFileRef(id: 0, miniThumb: mini) : null;
    } else if (fmt.isEmpty ||
        fmt == 'thumbnailFormatJpeg' ||
        fmt == 'thumbnailFormatPng' ||
        fmt == 'thumbnailFormatWebp' ||
        fmt == 'thumbnailFormatGif') {
      still = previewFileRef(thumbObj?.obj('file'), miniThumb: mini);
    } else {
      still = mini != null ? TdFileRef(id: 0, miniThumb: mini) : null;
    }
    return MediaAttachment(
      image: still,
      video: fileRef(animation.obj('animation'), miniThumb: mini),
      videoDuration:
          animation.integer('duration') ?? fallback?.integer('duration'),
      width: animation.integer('width') ?? fallback?.integer('width'),
      height: animation.integer('height') ?? fallback?.integer('height'),
    );
  }

  /// Parses message.interaction_info.reactions into reaction buckets.
  static List<MessageReaction> reactionsFrom(Map<String, dynamic> message) {
    final reactionsInfo = message.obj('interaction_info')?.obj('reactions');
    final list = reactionsInfo?.objects('reactions');
    if (list == null) return const [];
    return list.map((r) {
      final type = r.obj('type');
      final paid = type?.type == 'reactionTypePaid';
      return MessageReaction(
        emoji: !paid && type?.type == 'reactionTypeEmoji'
            ? type?.str('emoji')
            : null,
        customEmojiId: !paid && type?.type == 'reactionTypeCustomEmoji'
            ? (type?.int64('custom_emoji_id') ?? 0)
            : 0,
        isPaid: paid,
        count: r.integer('total_count') ?? 0,
        chosen: r.boolean('is_chosen') ?? false,
        recentSenders: _reactionRecentSenders(r),
        paidReactors: paid ? _paidReactors(reactionsInfo) : const [],
      );
    }).toList();
  }

  static List<PaidReactor> _paidReactors(Map<String, dynamic>? reactionsInfo) {
    final raw = reactionsInfo?.objects('paid_reactors');
    if (raw == null || raw.isEmpty) return const [];
    final out = <PaidReactor>[];
    for (final reactor in raw) {
      final sender = reactor.obj('sender_id');
      int? id;
      switch (sender?.type) {
        case 'messageSenderUser':
          id = sender?.int64('user_id');
        case 'messageSenderChat':
          id = sender?.int64('chat_id');
      }
      out.add(
        PaidReactor(
          senderId: id ?? 0,
          starCount: reactor.int64('star_count') ?? 0,
          isTop: reactor.boolean('is_top') ?? false,
          isMe: reactor.boolean('is_me') ?? false,
          isAnonymous: reactor.boolean('is_anonymous') ?? false,
        ),
      );
      if (out.length >= 8) break;
    }
    return out;
  }

  /// Merges reaction buckets across an album into one chip row per reaction.
  /// Paid (Stars) is a distinct bucket keyed separately from emoji/custom.
  static List<MessageReaction> mergeReactionBuckets(
    List<MessageReaction> reactions,
  ) {
    final merged = <String, MessageReaction>{};
    for (final r in reactions) {
      final key = r.isPaid
          ? 'paid'
          : r.customEmojiId != 0
          ? 'c:${r.customEmojiId}'
          : 'e:${r.emoji}';
      final existing = merged[key];
      if (existing == null) {
        merged[key] = r;
        continue;
      }
      merged[key] = MessageReaction(
        emoji: existing.emoji ?? r.emoji,
        customEmojiId: existing.customEmojiId != 0
            ? existing.customEmojiId
            : r.customEmojiId,
        isPaid: existing.isPaid || r.isPaid,
        count: math.max(existing.count, r.count),
        chosen: existing.chosen || r.chosen,
        recentSenders: existing.recentSenders.isNotEmpty
            ? existing.recentSenders
            : r.recentSenders,
        paidReactors: existing.paidReactors.isNotEmpty
            ? existing.paidReactors
            : r.paidReactors,
      );
    }
    return merged.values.toList();
  }

  static List<ReactionSenderRef> _reactionRecentSenders(
    Map<String, dynamic> reaction,
  ) {
    final raw = reaction.objects('recent_sender_ids');
    if (raw == null || raw.isEmpty) return const [];
    final out = <ReactionSenderRef>[];
    for (final sender in raw) {
      switch (sender.type) {
        case 'messageSenderUser':
          final id = sender.int64('user_id') ?? 0;
          if (id != 0) out.add(ReactionSenderRef(userId: id));
        case 'messageSenderChat':
          final id = sender.int64('chat_id') ?? 0;
          if (id != 0) out.add(ReactionSenderRef(chatId: id));
      }
      if (out.length >= 3) break;
    }
    return out;
  }

  /// Inline keyboard rows only — shown under the message bubble.
  static List<List<MessageButton>> messageButtonRows(
    Map<String, dynamic>? replyMarkup,
  ) {
    if (replyMarkup == null) return const [];
    if (replyMarkup.type != 'replyMarkupInlineKeyboard') return const [];
    return _buttonRowsFromMarkup(replyMarkup, isReplyKeyboard: false);
  }

  /// Persistent reply keyboard — shown in the composer area, not in history.
  static ReplyKeyboardMarkup? replyKeyboardMarkup(
    Map<String, dynamic>? replyMarkup,
  ) {
    if (replyMarkup == null) return null;
    if (replyMarkup.type != 'replyMarkupShowKeyboard') return null;
    final rows = _buttonRowsFromMarkup(replyMarkup, isReplyKeyboard: true);
    if (rows.isEmpty) return null;
    return ReplyKeyboardMarkup(
      rows: rows,
      oneTime: replyMarkup.boolean('one_time') ?? false,
      isPersonal: replyMarkup.boolean('is_personal') ?? false,
      isPersistent: replyMarkup.boolean('is_persistent') ?? false,
      inputFieldPlaceholder: (replyMarkup.str('input_field_placeholder') ?? '')
          .trim(),
    );
  }

  /// TDLib has already decided whether this incoming prompt applies to
  /// the current account. An empty string still represents an active prompt.
  static String? forceReplyPlaceholder(Map<String, dynamic>? replyMarkup) {
    if (replyMarkup == null) return null;
    final applies = switch (replyMarkup.type) {
      'replyMarkupForceReply' => replyMarkup.boolean('is_personal') == true,
      'replyMarkupShowKeyboard' =>
        replyMarkup.boolean('is_personal') == true &&
            replyMarkup.boolean('force_reply') == true,
      'replyMarkupInlineKeyboard' => replyMarkup.boolean('force_reply') == true,
      _ => false,
    };
    if (!applies) return null;
    return (replyMarkup.str('input_field_placeholder') ?? '').trim();
  }

  static bool isReplyKeyboardRemove(Map<String, dynamic>? replyMarkup) {
    return replyMarkup?.type == 'replyMarkupRemoveKeyboard';
  }

  static List<List<MessageButton>> _buttonRowsFromMarkup(
    Map<String, dynamic> replyMarkup, {
    required bool isReplyKeyboard,
  }) {
    final rows = replyMarkup['rows'];
    if (rows is! List) return const [];
    final out = <List<MessageButton>>[];
    for (final row in rows) {
      if (row is! List) continue;
      final buttons = row
          .whereType<Map<String, dynamic>>()
          .map(
            (button) =>
                _messageButton(button, isReplyKeyboard: isReplyKeyboard),
          )
          .whereType<MessageButton>()
          .toList();
      if (buttons.isNotEmpty) out.add(buttons);
    }
    return out;
  }

  static MessageButton? _messageButton(
    Map<String, dynamic> button, {
    required bool isReplyKeyboard,
  }) {
    final text = (button.str('text') ?? '').trim();
    if (text.isEmpty) return null;
    final type = button.obj('type');
    final typeName = type?.type ?? '';
    final loginUrl = type?.obj('url');
    final webApp = type?.obj('web_app');
    final copyText = type?.obj('copy_text')?.str('text');
    return MessageButton(
      text: text,
      type: typeName,
      url: type?.str('url') ?? loginUrl?.str('url') ?? webApp?.str('url'),
      loginUrlId: type?.int64('id'),
      data: type?.str('data'),
      userId: type?.int64('user_id'),
      copyText: type?.str('text') ?? copyText,
      switchInlineQuery: type?.str('query'),
      switchInlineInCurrentChat: type?.boolean('in_current_chat') ?? false,
      switchInlineAllowUsers: type?.boolean('allow_user_chats') ?? true,
      switchInlineAllowBots: type?.boolean('allow_bot_chats') ?? true,
      switchInlineAllowGroups: type?.boolean('allow_group_chats') ?? true,
      switchInlineAllowChannels: type?.boolean('allow_channel_chats') ?? true,
      isReplyKeyboard: isReplyKeyboard,
      request:
          isReplyKeyboard && typeName.startsWith('keyboardButtonTypeRequest')
          ? type
          : null,
      style: button.obj('style')?.type ?? 'buttonStyleDefault',
    );
  }

  /// Extracts textEntityTypeCustomEmoji spans from a formattedText object.
  static List<CustomEmojiEntity> customEmojiEntities(Map<String, dynamic>? ft) {
    return customEmojiEntitiesFrom(textEntities(ft));
  }

  static List<CustomEmojiEntity> customEmojiEntitiesFrom(
    List<MessageTextEntity> entities,
  ) {
    return entities
        .where((e) => e.customEmojiId != null)
        .map((e) => CustomEmojiEntity(e.offset, e.length, e.customEmojiId!))
        .toList();
  }

  static List<CustomEmojiEntity> customEmojiEntitiesForContent(
    Map<String, dynamic>? content,
  ) {
    return customEmojiEntitiesFrom(messageTextEntities(content));
  }

  static String? mediaCaption(Map<String, dynamic>? content) =>
      switch (content?.type) {
        'messageWidget' ||
        'messageAnimation' ||
        'messageAudio' ||
        'messageDocument' ||
        'messagePaidMedia' ||
        'messagePhoto' ||
        'messageVideo' ||
        'messageVoiceNote' => content?.obj('caption')?.str('text') ?? '',
        _ => null,
      };

  static Map<String, dynamic>? formattedTextForContent(
    Map<String, dynamic>? content,
  ) {
    switch (content?.type) {
      case 'messageChecklist':
        return content?.obj('list')?.obj('title');
      case 'messagePoll':
        return content?.obj('poll')?.obj('question');
      case 'messageGame':
        return content?.obj('game')?.obj('text');
      case 'messageText':
        return content?.obj('text');
      case 'messageWidget':
      case 'messageAnimation':
      case 'messageAudio':
      case 'messageDocument':
      case 'messagePaidMedia':
      case 'messagePhoto':
      case 'messageVideo':
      case 'messageVoiceNote':
        return content?.obj('caption');
      default:
        return null;
    }
  }

  static List<MessageTextEntity> messageTextEntities(
    Map<String, dynamic>? content,
  ) {
    if (content == null) return const [];
    if (content.type == 'messageRichMessage') {
      return _richMessageText(content.obj('message'))?.entities ?? const [];
    }
    return textEntities(formattedTextForContent(content));
  }

  static List<MessageTextEntity> textEntities(Map<String, dynamic>? ft) {
    final raw = ft?.objects('entities');
    if (raw == null) return const [];
    final out = <MessageTextEntity>[];
    for (final e in raw) {
      final type = e.obj('type');
      final typeName = type?.type;
      final offset = e.integer('offset');
      final length = e.integer('length');
      if (typeName == null || offset == null || length == null || length <= 0) {
        continue;
      }
      out.add(
        MessageTextEntity(
          offset: offset,
          length: length,
          type: typeName,
          url: type?.str('url'),
          userId: type?.int64('user_id'),
          customEmojiId: type?.int64('custom_emoji_id'),
          language: type?.str('language'),
          unixTime: type?.integer('unix_time'),
        ),
      );
    }
    return out;
  }

  static String richTextText(Map<String, dynamic>? value) {
    return _richText(value).text;
  }

  static List<MessageTextEntity> richTextEntities(Map<String, dynamic>? value) {
    return _richText(value).entities;
  }

  // Only copy the specific formatted fields meant to be displayed. Keep
  // action labels and generated summaries separate from UTF-16 offsets.
  static List<RichMessageBlock> serviceTextBlocks(TdObject? content) {
    final fields = switch (content?.type) {
      'messagePollOptionAdded' ||
      'messagePollOptionDeleted' => [content?.obj('text')],
      'messageChecklistTasksAdded' => [
        for (final task in content?.objects('tasks') ?? const <TdObject>[])
          task.obj('text'),
      ],
      _ => const <TdObject?>[],
    };
    return [
      for (final field in fields)
        if (field?.str('text') case final String text
            when text.trim().isNotEmpty)
          RichMessageBlock(text: text, entities: textEntities(field)),
    ];
  }

  static List<RichMessageBlock> richMessageBlocks(
    Map<String, dynamic>? content,
  ) {
    if (content?.type != 'messageRichMessage') return const [];
    final blocks = content?.obj('message')?.objects('blocks');
    if (blocks == null || blocks.isEmpty) return const [];
    final out = <RichMessageBlock>[];
    for (final block in blocks) {
      _appendRichBlocks(out, block);
    }
    return out;
  }

  static void _appendRichBlocks(
    List<RichMessageBlock> out,
    Map<String, dynamic> block,
  ) {
    switch (block.type) {
      case 'pageBlockPhoto':
        final media = photoAttachment(block.obj('photo'));
        if (media.image != null) out.add(RichMessageBlock(photo: media));
        final caption = _richBlockCaption(block.obj('caption'));
        if (caption.text.isNotEmpty)
          out.add(
            RichMessageBlock(text: caption.text, entities: caption.entities),
          );
      case 'pageBlockButtonRow':
        final buttons = <MessageButton>[];
        for (final raw
            in block.objects('buttons') ?? const <Map<String, dynamic>>[]) {
          final label = _richText(raw['text']).text;
          final button = _messageButton({
            ...raw,
            'text': label,
          }, isReplyKeyboard: false);
          if (button != null) buttons.add(button);
        }
        if (buttons.isNotEmpty) out.add(RichMessageBlock(buttons: buttons));
      case 'pageBlockTable':
      case 'RichBlockTable':
        final rows = _richTableRows(block['cells'] ?? block['rows']);
        if (rows.isEmpty) return;
        final caption = _richBlockCaption(block.obj('caption'));
        out.add(
          RichMessageBlock.captionedTable(
            tableRows: rows,
            caption: caption.text,
            captionEntities: caption.entities,
          ),
        );
      case 'pageBlockMathematicalExpression':
      case 'RichBlockMathematicalExpression':
        final expression =
            block.str('expression') ??
            block.str('formula') ??
            block.str('source') ??
            '';
        if (expression.trim().isNotEmpty) {
          out.add(RichMessageBlock.math(expression));
        }
      case 'pageBlockCover':
      case 'RichBlockCover':
        final cover = block.obj('cover');
        if (cover != null) _appendRichBlocks(out, cover);
      case 'pageBlockEmbeddedPost':
      case 'pageBlockCollage':
      case 'pageBlockSlideshow':
      case 'pageBlockDetails':
      case 'RichBlockEmbeddedPost':
      case 'RichBlockCollage':
      case 'RichBlockSlideshow':
      case 'RichBlockDetails':
        final nested = block.objects('blocks');
        if (nested == null) return;
        for (final child in nested) {
          _appendRichBlocks(out, child);
        }
      default:
        final parsed = _richMessageText({
          'blocks': [block],
        });
        if (parsed != null)
          out.add(
            RichMessageBlock(text: parsed.text, entities: parsed.entities),
          );
    }
  }

  static _ParsedMarkdownText _richBlockCaption(Map<String, dynamic>? caption) {
    if (caption == null) return const _ParsedMarkdownText('', []);
    final builder = _RichTextBuilder();
    _appendRichText(builder, caption.obj('text') ?? caption);
    _appendCredit(builder, caption.obj('credit'));
    return _ParsedMarkdownText(builder.buffer.toString(), builder.entities);
  }

  static List<List<RichMessageTableCell>> _richTableRows(Object? rows) {
    if (rows is! List) return const [];
    final out = <List<RichMessageTableCell>>[];
    for (final rawRow in rows) {
      final rawCells = rawRow is Map<String, dynamic>
          ? (rawRow['cells'] as Object?)
          : rawRow;
      if (rawCells is! List) continue;
      final row = <RichMessageTableCell>[];
      for (final rawCell in rawCells) {
        if (rawCell is! Map<String, dynamic>) continue;
        final parsed = _richText(rawCell.obj('text') ?? rawCell['content']);
        row.add(
          RichMessageTableCell(
            text: parsed.text,
            entities: parsed.entities,
            isHeader:
                rawCell.boolean('is_header') ??
                rawCell.boolean('isHeader') ??
                false,
          ),
        );
      }
      if (row.isNotEmpty) out.add(row);
    }
    return out;
  }

  static ({
    String text,
    List<MessageTextEntity> entities,
    List<RichMessageBlock> blocks,
  })
  _extractMarkdownTables(String text, List<MessageTextEntity> entities) {
    final lines = text.split('\n');
    final starts = <int>[];
    var offset = 0;
    for (final line in lines) {
      starts.add(offset);
      offset += line.length + 1;
    }
    final removals = <({int start, int end})>[];
    final blocks = <RichMessageBlock>[];
    var i = 0;
    while (i < lines.length - 1) {
      if (!_looksLikeMarkdownTableRow(lines[i]) ||
          !_looksLikeMarkdownSeparatorRow(lines[i + 1])) {
        i++;
        continue;
      }
      final rows = <List<RichMessageTableCell>>[
        _markdownTableCells(lines[i], isHeader: true),
      ];
      var endLine = i + 2;
      while (endLine < lines.length &&
          _looksLikeMarkdownTableRow(lines[endLine])) {
        rows.add(_markdownTableCells(lines[endLine]));
        endLine++;
      }
      if (rows.length > 1) {
        blocks.add(RichMessageBlock.table(rows));
        if (endLine < lines.length && lines[endLine].trim().isEmpty) {
          endLine++;
        }
        final start = starts[i];
        final end = endLine >= lines.length ? text.length : starts[endLine];
        removals.add((start: start, end: end));
        i = endLine;
      } else {
        i++;
      }
    }
    if (removals.isEmpty) {
      return (text: text, entities: entities, blocks: const []);
    }
    final buffer = StringBuffer();
    var cursor = 0;
    for (final removal in removals) {
      buffer.write(text.substring(cursor, removal.start));
      cursor = removal.end;
    }
    buffer.write(text.substring(cursor));
    final stripped = buffer.toString().trimRight();
    final adjusted = <MessageTextEntity>[];
    for (final entity in entities) {
      var removedBefore = 0;
      var overlaps = false;
      for (final removal in removals) {
        if (entity.end <= removal.start) continue;
        if (entity.offset >= removal.end) {
          removedBefore += removal.end - removal.start;
          continue;
        }
        overlaps = true;
        break;
      }
      if (overlaps) continue;
      adjusted.add(
        MessageTextEntity(
          offset: entity.offset - removedBefore,
          length: entity.length,
          type: entity.type,
          url: entity.url,
          userId: entity.userId,
          customEmojiId: entity.customEmojiId,
          language: entity.language,
          unixTime: entity.unixTime,
        ),
      );
    }
    return (text: stripped, entities: adjusted, blocks: blocks);
  }

  static bool _looksLikeMarkdownTableRow(String line) {
    final trimmed = line.trim();
    return trimmed.startsWith('|') &&
        trimmed.endsWith('|') &&
        _splitMarkdownTableRow(trimmed).length >= 2;
  }

  static bool _looksLikeMarkdownSeparatorRow(String line) {
    final cells = _splitMarkdownTableRow(line);
    if (cells.length < 2) return false;
    return cells.every((cell) => RegExp(r'^:?-{3,}:?$').hasMatch(cell.trim()));
  }

  static List<RichMessageTableCell> _markdownTableCells(
    String line, {
    bool isHeader = false,
  }) {
    return _splitMarkdownTableRow(line)
        .map(
          (cell) => RichMessageTableCell(
            text: cell.replaceAll(r'\|', '|').trim(),
            isHeader: isHeader,
          ),
        )
        .toList();
  }

  static List<String> _splitMarkdownTableRow(String line) {
    final trimmed = line.trim();
    // 行内容只有 “|” 时 start=1、end=0 会越界：夹紧到 start。
    final start = trimmed.startsWith('|') ? 1 : 0;
    var end = trimmed.endsWith('|') ? trimmed.length - 1 : trimmed.length;
    if (end < start) end = start;
    final content = trimmed.substring(start, end);
    final cells = <String>[];
    final buffer = StringBuffer();
    var escaped = false;
    for (final codeUnit in content.codeUnits) {
      final char = String.fromCharCode(codeUnit);
      if (escaped) {
        buffer.write(char);
        escaped = false;
      } else if (char == '\\') {
        buffer.write(char);
        escaped = true;
      } else if (char == '|') {
        cells.add(buffer.toString());
        buffer.clear();
      } else {
        buffer.write(char);
      }
    }
    cells.add(buffer.toString());
    return cells;
  }

  static _ParsedMarkdownText _richText(Object? value) {
    final builder = _RichTextBuilder();
    _appendRichText(builder, value);
    return _ParsedMarkdownText(builder.buffer.toString(), builder.entities);
  }

  static void _appendRichText(_RichTextBuilder builder, Object? value) {
    if (value == null) return;
    if (value is String) {
      builder.write(value);
      return;
    }
    if (value is List) {
      for (final item in value) {
        _appendRichText(builder, item);
      }
      return;
    }
    if (value is! Map<String, dynamic>) return;

    final type = value.type;
    final normalizedType = _normalizedRichTextType(type);
    switch (type) {
      case 'textEmpty':
      case 'richTextAnchor':
      case 'RichTextAnchor':
      case 'textAnchor':
        return;
      case 'richTextPlain':
      case 'RichTextPlain':
      case 'textPlain':
        builder.write(value.str('text') ?? '');
        return;
      case 'richTexts':
      case 'RichTexts':
      case 'RichText':
      case 'textConcat':
        for (final item in value.objects('texts') ?? const []) {
          _appendRichText(builder, item);
        }
        return;
      case 'richTextCustomEmoji':
      case 'RichTextCustomEmoji':
        final alt =
            value.str('alternative_text') ??
            value.str('text') ??
            value.str('emoji') ??
            '';
        if (alt.isEmpty) return;
        final start = builder.length;
        builder.write(alt);
        builder.entity(
          start,
          'textEntityTypeCustomEmoji',
          customEmojiId: value.int64('custom_emoji_id'),
        );
        return;
      case 'richTextIcon':
      case 'RichTextIcon':
      case 'textImage':
        builder.write(telegramText(AppStringKeys.composerImagePreview));
        return;
      case 'richTextMathematicalExpression':
      case 'RichTextMathematicalExpression':
        final expression =
            value.str('expression') ??
            value.str('formula') ??
            value.str('source') ??
            '';
        final start = builder.length;
        builder.write(expression);
        builder.entity(start, 'textEntityTypeMathematicalExpression');
        return;
    }

    final child = value['text'];
    final start = builder.length;
    if (child != null) {
      _appendRichText(builder, child);
    } else {
      builder.write(_richTextFallbackText(normalizedType, value));
    }
    final entityType = _richTextEntityType(type);
    if (entityType == null) return;
    builder.entity(
      start,
      entityType,
      url: _richTextEntityUrl(type, value),
      userId: _richTextUserId(value),
      unixTime: value.integer('unix_time'),
    );
  }

  static String _normalizedRichTextType(String? type) {
    if (type == null || type.isEmpty) return '';
    if (type.startsWith('RichText')) {
      return 'richText${type.substring('RichText'.length)}';
    }
    return type;
  }

  static String _richTextFallbackText(
    String normalizedType,
    Map<String, dynamic> value,
  ) {
    final direct = value.str('text') ?? value.str('alternative_text');
    if (direct != null) return direct;
    switch (normalizedType) {
      case 'richTextDateTime':
        return value.str('time_text') ??
            value.str('datetime') ??
            value.str('format') ??
            '';
      case 'richTextEmailAddress':
        return value.str('email_address') ?? '';
      case 'richTextPhoneNumber':
        return value.str('phone_number') ?? '';
      case 'richTextBankCardNumber':
        return value.str('bank_card_number') ?? value.str('number') ?? '';
      case 'richTextMention':
        final username = value.str('username');
        return username == null || username.isEmpty ? '' : '@$username';
      case 'richTextHashtag':
        final hashtag = value.str('hashtag');
        return hashtag == null || hashtag.isEmpty ? '' : '#$hashtag';
      case 'richTextCashtag':
        final cashtag = value.str('cashtag');
        return cashtag == null || cashtag.isEmpty ? '' : '\$$cashtag';
      case 'richTextBotCommand':
        final command = value.str('command');
        return command == null || command.isEmpty ? '' : '/$command';
      case 'richTextAnchorLink':
      case 'richTextReferenceLink':
        return value.str('name') ?? value.str('url') ?? '';
      case 'richTextReference':
        return value.str('name') ?? '';
      default:
        return '';
    }
  }

  static int? _richTextUserId(Map<String, dynamic> value) {
    return value.int64('user_id') ??
        value.obj('user')?.int64('id') ??
        value.obj('text_mention')?.int64('user_id') ??
        value.obj('text_mention')?.obj('user')?.int64('id');
  }

  static String? _richTextEntityType(String? type) {
    switch (_normalizedRichTextType(type)) {
      case 'richTextBold':
      case 'textBold':
        return 'textEntityTypeBold';
      case 'richTextItalic':
      case 'textItalic':
        return 'textEntityTypeItalic';
      case 'richTextUnderline':
      case 'textUnderline':
        return 'textEntityTypeUnderline';
      case 'richTextStrikethrough':
      case 'textStrike':
        return 'textEntityTypeStrikethrough';
      case 'richTextSpoiler':
        return 'textEntityTypeSpoiler';
      case 'richTextCode':
      case 'richTextFixed':
      case 'textFixed':
        return 'textEntityTypeCode';
      case 'richTextTextMention':
      case 'richTextMentionName':
        return 'textEntityTypeMentionName';
      case 'richTextUrl':
      case 'textUrl':
      case 'richTextReferenceLink':
      case 'richTextAnchorLink':
        return 'textEntityTypeTextUrl';
      case 'richTextMention':
        return 'textEntityTypeTextUrl';
      case 'richTextEmailAddress':
      case 'textEmail':
        return 'textEntityTypeEmailAddress';
      case 'richTextPhoneNumber':
      case 'textPhone':
        return 'textEntityTypePhoneNumber';
      case 'richTextHashtag':
        return 'textEntityTypeHashtag';
      case 'richTextCashtag':
        return 'textEntityTypeCashtag';
      case 'richTextBotCommand':
        return 'textEntityTypeBotCommand';
      case 'richTextBankCardNumber':
        return 'textEntityTypeBankCardNumber';
      case 'richTextMarked':
      case 'textMarked':
        return 'textEntityTypeMarked';
      case 'richTextSubscript':
      case 'textSubscript':
        return 'textEntityTypeSubscript';
      case 'richTextSuperscript':
      case 'textSuperscript':
        return 'textEntityTypeSuperscript';
      case 'richTextDateTime':
        return 'textEntityTypeDateTime';
      default:
        return null;
    }
  }

  static String? _richTextEntityUrl(String? type, Map<String, dynamic> value) {
    switch (_normalizedRichTextType(type)) {
      case 'richTextUrl':
      case 'textUrl':
      case 'richTextReferenceLink':
      case 'richTextAnchorLink':
        final url = value.str('url') ?? value.str('href');
        if (url != null && url.isNotEmpty) return url;
        final name = value.str('name');
        return name == null || name.isEmpty ? null : '#$name';
      case 'richTextMention':
        final username = value.str('username');
        return username == null || username.isEmpty
            ? null
            : 'https://t.me/$username';
      default:
        return null;
    }
  }

  static _ParsedMarkdownText? _richMessageText(Map<String, dynamic>? message) {
    final blocks = message?.objects('blocks');
    if (blocks == null || blocks.isEmpty) return null;
    final builder = _RichTextBuilder();
    for (final block in blocks) {
      final before = builder.length;
      _appendPageBlock(builder, block);
      if (builder.length > before) builder.blankLine();
    }
    final text = builder.buffer.toString().trimRight();
    if (text.isEmpty) return null;
    final entities = builder.entities
        .where((entity) => entity.offset < text.length)
        .map(
          (entity) => MessageTextEntity(
            offset: entity.offset,
            length:
                entity.end.clamp(entity.offset, text.length) - entity.offset,
            type: entity.type,
            url: entity.url,
            userId: entity.userId,
            customEmojiId: entity.customEmojiId,
            language: entity.language,
            unixTime: entity.unixTime,
          ),
        )
        .where((entity) => entity.length > 0)
        .toList();
    return _ParsedMarkdownText(text, entities);
  }

  static void _appendPageBlock(
    _RichTextBuilder builder,
    Map<String, dynamic> block,
  ) {
    final start = builder.length;
    switch (block.type) {
      case 'pageBlockTitle':
        _appendRichText(builder, block.obj('title'));
      case 'pageBlockSubtitle':
        _appendRichText(builder, block.obj('subtitle'));
      case 'pageBlockAuthorDate':
        _appendRichText(builder, block.obj('author'));
      case 'pageBlockHeader':
        _appendRichText(builder, block.obj('header'));
      case 'pageBlockSubheader':
        _appendRichText(builder, block.obj('subheader'));
      case 'pageBlockSectionHeading':
        _appendRichText(builder, block.obj('text'));
        builder.entity(start, 'textEntityTypeBold');
      case 'pageBlockParagraph':
      case 'pageBlockThinking':
        _appendRichText(builder, block.obj('text'));
      case 'pageBlockKicker':
        _appendRichText(builder, block.obj('kicker'));
      case 'pageBlockFooter':
        _appendRichText(builder, block.obj('footer'));
      case 'pageBlockPreformatted':
        _appendRichText(builder, block.obj('text'));
        builder.entity(
          start,
          'textEntityTypePreCode',
          language: block.str('language'),
        );
      case 'pageBlockMathematicalExpression':
        return;
      case 'pageBlockList':
        _appendPageBlockList(builder, block.objects('items'));
      case 'pageBlockBlockQuote':
      case 'pageBlockExpandableBlockQuote':
        _appendPageBlocks(builder, block.objects('blocks'));
        _appendCredit(builder, block.obj('credit'));
        builder.entity(start, 'textEntityTypeBlockQuote');
      case 'pageBlockPullQuote':
        _appendRichText(builder, block.obj('text'));
        _appendCredit(builder, block.obj('credit'));
        builder.entity(start, 'textEntityTypeBlockQuote');
      case 'pageBlockAnimation':
      case 'pageBlockAudio':
      case 'pageBlockPhoto':
      case 'pageBlockVideo':
      case 'pageBlockVoiceNote':
      case 'pageBlockEmbedded':
      case 'pageBlockMap':
        _appendCaption(builder, block.obj('caption'));
      case 'pageBlockCover':
        final cover = block.obj('cover');
        if (cover != null) _appendPageBlock(builder, cover);
      case 'pageBlockEmbeddedPost':
      case 'pageBlockCollage':
      case 'pageBlockSlideshow':
        _appendPageBlocks(builder, block.objects('blocks'));
        _appendCaption(builder, block.obj('caption'));
      case 'pageBlockTable':
        return;
      case 'pageBlockDetails':
        _appendRichText(builder, block.obj('header'));
        builder.lineBreak();
        _appendPageBlocks(builder, block.objects('blocks'));
      case 'pageBlockRelatedArticles':
        _appendRichText(builder, block.obj('header'));
        _appendRelatedArticles(builder, block.objects('articles'));
      case 'pageBlockChatLink':
        builder.write(block.str('title') ?? '');
      case 'pageBlockDivider':
      case 'pageBlockAnchor':
        return;
    }
  }

  static void _appendPageBlocks(
    _RichTextBuilder builder,
    List<Map<String, dynamic>>? blocks,
  ) {
    if (blocks == null) return;
    for (final block in blocks) {
      final before = builder.length;
      _appendPageBlock(builder, block);
      if (builder.length > before) builder.lineBreak();
    }
  }

  static void _appendPageBlockList(
    _RichTextBuilder builder,
    List<Map<String, dynamic>>? items,
  ) {
    if (items == null) return;
    for (final item in items) {
      final label = item.str('label');
      final checked = item.boolean('is_checked') ?? false;
      if (item.boolean('has_checkbox') ?? false) {
        builder.write(checked ? '[x] ' : '[ ] ');
      } else if (label != null && label.isNotEmpty) {
        builder.write('$label ');
      } else {
        builder.write('- ');
      }
      _appendPageBlocks(builder, item.objects('blocks'));
    }
  }

  static void _appendCaption(
    _RichTextBuilder builder,
    Map<String, dynamic>? caption,
  ) {
    if (caption == null) return;
    _appendRichText(builder, caption.obj('text'));
    _appendCredit(builder, caption.obj('credit'));
  }

  static void _appendCredit(
    _RichTextBuilder builder,
    Map<String, dynamic>? credit,
  ) {
    if (credit == null) return;
    if (richTextText(credit).trim().isEmpty) return;
    builder.lineBreak();
    _appendRichText(builder, credit);
  }

  static void _appendRelatedArticles(
    _RichTextBuilder builder,
    List<Map<String, dynamic>>? articles,
  ) {
    if (articles == null) return;
    for (final article in articles) {
      builder.lineBreak();
      final title = article.str('title') ?? article.str('url') ?? '';
      if (title.isNotEmpty) builder.write('- $title');
    }
  }

  static final _publicMentionRegExp = RegExp(r'(?<![\w@])@[A-Za-z0-9_]{4,32}');

  static bool _containsPublicMention(String text) =>
      _publicMentionRegExp.hasMatch(text);

  static final _urlLikeRegExp = RegExp(
    r'(?:https?:\/\/|www\.|t\.me\/|telegram\.me\/|tg:\/\/)\S+',
    caseSensitive: false,
  );

  static bool _containsUrlLike(String text) => _urlLikeRegExp.hasMatch(text);

  static _ParsedMarkdownText? _markdownText(String text) {
    if (!text.contains('*') &&
        !text.contains('_') &&
        !text.contains('~') &&
        !text.contains('`')) {
      return null;
    }
    // Underscores inside t.me / https URLs must not become italic markers.
    if (_containsUrlLike(text) &&
        !text.contains('*') &&
        !text.contains('~') &&
        !text.contains('`') &&
        !text.contains('**') &&
        !text.contains('__')) {
      return null;
    }
    const markers = [
      _MarkdownMarker('```', 'textEntityTypePre'),
      _MarkdownMarker('~~', 'textEntityTypeStrikethrough'),
      _MarkdownMarker('**', 'textEntityTypeBold'),
      _MarkdownMarker('__', 'textEntityTypeUnderline'),
      _MarkdownMarker('`', 'textEntityTypeCode'),
      _MarkdownMarker('*', 'textEntityTypeItalic'),
      _MarkdownMarker('_', 'textEntityTypeItalic'),
    ];
    final buffer = StringBuffer();
    final entities = <MessageTextEntity>[];
    var i = 0;
    var changed = false;
    while (i < text.length) {
      _MarkdownMarker? matched;
      for (final marker in markers) {
        if (text.startsWith(marker.marker, i)) {
          matched = marker;
          break;
        }
      }
      if (matched == null) {
        buffer.write(text[i]);
        i += 1;
        continue;
      }

      final contentStart = i + matched.marker.length;
      final contentEnd = text.indexOf(matched.marker, contentStart);
      if (contentEnd <= contentStart) {
        buffer.write(text[i]);
        i += 1;
        continue;
      }

      final inner = text.substring(contentStart, contentEnd);
      if (inner.trim().isEmpty) {
        buffer.write(text[i]);
        i += 1;
        continue;
      }

      final offset = buffer.length;
      buffer.write(inner);
      entities.add(
        MessageTextEntity(
          offset: offset,
          length: inner.length,
          type: matched.type,
        ),
      );
      i = contentEnd + matched.marker.length;
      changed = true;
    }

    if (!changed || entities.isEmpty) return null;
    return _ParsedMarkdownText(buffer.toString(), entities);
  }

  static ({String text, List<MessageTextEntity> entities})? replyPart({
    MessageChecklist? list,
    int? taskId,
    MessagePoll? poll,
    String? optionId,
  }) {
    if (taskId != null && list != null) {
      for (final task in list.tasks) {
        if (task.id == taskId) {
          return (text: task.text, entities: task.entities);
        }
      }
    }
    if (optionId != null && poll != null) {
      for (final option in poll.options) {
        if (option.id == optionId) {
          return (text: option.text, entities: option.entities);
        }
      }
    }
    return null;
  }

  static MessageProduct? productAttachment(
    TdObject? content, {
    bool canSave = false,
  }) {
    if (content == null) return null;
    final invoice = content.type == 'messageInvoice';
    if (!invoice && content.type != 'messagePaidMedia') return null;
    final product = content.obj('product_info');
    final blocks = <RichMessageBlock>[];
    void addPhoto(MediaAttachment media) {
      if (media.image != null) blocks.add(RichMessageBlock(photo: media));
    }

    void addText(TdObject? formatted) {
      final text = formatted?.str('text') ?? '';
      if (text.trim().isNotEmpty) {
        blocks.add(
          RichMessageBlock(text: text, entities: textEntities(formatted)),
        );
      }
    }

    if (invoice) {
      addPhoto(photoAttachment(product?.obj('photo')));
      addText(product?.obj('description'));
    }
    final paid = invoice
        ? [?content.obj('paid_media')]
        : content.objects('media') ?? const <TdObject>[];
    final media = <MediaAttachment>[];
    var locked = false;
    for (final item in paid) {
      final MediaAttachment attachment;
      switch (item.type) {
        case 'paidMediaPreview':
          locked = true;
          if (invoice) continue;
          attachment = MediaAttachment(
            width: item.integer('width'),
            height: item.integer('height'),
            videoDuration: item.integer('duration'),
            image: previewFileRef(
              null,
              miniThumb: decodeMiniThumb(item.obj('minithumbnail')),
            ),
          );
        case 'paidMediaPhoto':
          attachment = photoAttachment(item.obj('photo'));
        case 'paidMediaVideo':
          final video = videoAttachment(item.obj('video'));
          final cover = photoAttachment(item.obj('cover'));
          attachment = cover.image == null
              ? video
              : MediaAttachment(
                  image: cover.image,
                  video: video.video,
                  videoDuration: video.videoDuration,
                  width: cover.width ?? video.width,
                  height: cover.height ?? video.height,
                );
        default:
          continue;
      }
      if (invoice) {
        addPhoto(attachment);
      } else {
        media.add(attachment);
      }
    }
    if (invoice) addText(content.obj('paid_media_caption'));
    return MessageProduct(
      currency: invoice ? content.str('currency') ?? '' : 'XTR',
      amount: content.int64(invoice ? 'total_amount' : 'star_count') ?? 0,
      locked: locked,
      canSave: invoice || (canSave && !locked),
      media: media,
      isTest: content.boolean('is_test') ?? false,
      blocks: blocks,
    );
  }

  static MessageChecklist? checklistAttachment(Map<String, dynamic>? content) {
    if (content?.type != 'messageChecklist') return null;
    final list = content?.obj('list');
    if (list == null) return null;
    final title = list.obj('title')?.str('text') ?? '';
    final rawTasks = list.objects('tasks') ?? const <Map<String, dynamic>>[];
    final tasks = <MessageChecklistTask>[
      for (final t in rawTasks)
        if (t.int64('id') case final id?)
          MessageChecklistTask(
            id: id,
            text: t.obj('text')?.str('text') ?? '',
            entities: textEntities(t.obj('text')),
            isCompleted:
                (t.integer('completion_date') ?? 0) > 0 ||
                t.obj('completed_by') != null,
            completionDate: t.integer('completion_date') ?? 0,
            completedBy: t.obj('completed_by'),
          ),
    ];
    return MessageChecklist(
      title: title,
      titleEntities: textEntities(list.obj('title')),
      othersCanMarkAsDone:
          list.boolean('others_can_mark_tasks_as_done') ?? false,
      tasks: tasks,
      canMarkAsDone: list.boolean('can_mark_tasks_as_done') ?? false,
      canAddTasks: list.boolean('can_add_tasks') ?? false,
    );
  }

  static MessagePoll? pollAttachment(Map<String, dynamic>? content) {
    if (content?.type != 'messagePoll') return null;
    final poll = content?.obj('poll');
    if (poll == null) return null;
    final type = poll.obj('type');
    final options = <MessagePollOption>[
      for (final o in poll.objects('options') ?? const <Map<String, dynamic>>[])
        () {
          final media = o.obj('media');
          final size = pollMediaSize(media);
          return MessagePollOption(
            id: o.str('id') ?? '',
            text: o.obj('text')?.str('text') ?? o.str('text') ?? '',
            entities: textEntities(o.obj('text')),
            votePercentage: o.integer('vote_percentage'),
            voterCount: o.integer('voter_count') ?? 0,
            isChosen: o.boolean('is_chosen') ?? false,
            isBeingChosen: o.boolean('is_being_chosen') ?? false,
            image: pollMediaImage(media),
            imageWidth: size?.$1,
            imageHeight: size?.$2,
          );
        }(),
    ];
    final rawOrder = poll['option_order'];
    final order = rawOrder is List
        ? rawOrder.whereType<int>().toList()
        : const <int>[];
    final shuffled =
        order.isNotEmpty &&
        order.length == options.length &&
        order.toSet().length == options.length &&
        order.every((i) => i >= 0 && i < options.length);
    final correct = type?['correct_option_ids'];
    final explanation = type?.obj('explanation');
    final pollMedia = content?.obj('media');
    final pollSize = pollMediaSize(pollMedia);
    return MessagePoll(
      question: poll.obj('question')?.str('text') ?? poll.str('question') ?? '',
      options: options,
      questionEntities: textEntities(poll.obj('question')),
      descriptionEntities: textEntities(content?.obj('description')),
      optionOrder: shuffled ? order : const [],
      canSeeResults: poll.boolean('can_see_results'),
      allowsRevoting:
          poll.boolean('allows_revoting') ?? type?.type != 'pollTypeQuiz',
      restricted: poll.obj('vote_restriction_reason') != null,
      correctOptionIds: correct is List
          ? correct.whereType<int>().toList()
          : const [],
      explanation: explanation?.str('text') ?? '',
      explanationEntities: textEntities(explanation),
      explanationImage: pollMediaImage(type?.obj('explanation_media')),
      totalVoterCount: poll.integer('total_voter_count') ?? 0,
      isAnonymous: poll.boolean('is_anonymous') ?? true,
      allowMultipleAnswers:
          poll.boolean('allows_multiple_answers') ??
          (type?.boolean('allow_multiple_answers') ?? false),
      isClosed: poll.boolean('is_closed') ?? false,
      isQuiz: type?.type == 'pollTypeQuiz',
      description: content?.obj('description')?.str('text') ?? '',
      image: pollMediaImage(pollMedia),
      imageWidth: pollSize?.$1,
      imageHeight: pollSize?.$2,
    );
  }

  /// Thumbnail / still image for `PollMedia` (photo, sticker, video cover, …).
  ///
  /// Also accepts legacy `MessageContent` shapes (`messagePhoto`, …) that older
  /// TDLib builds exposed on `pollOption.media`.
  static TdFileRef? pollMediaImage(Map<String, dynamic>? media) {
    if (media == null) return null;
    final attachment = pollMediaAttachment(media);
    return attachment.image;
  }

  static (int, int)? pollMediaSize(Map<String, dynamic>? media) {
    final a = pollMediaAttachment(media);
    if (a.width != null && a.height != null) return (a.width!, a.height!);
    return null;
  }

  static MediaAttachment pollMediaAttachment(Map<String, dynamic>? media) {
    if (media == null) return const MediaAttachment();
    switch (media.type) {
      case 'pollMediaPhoto':
      case 'messagePhoto':
        final photo = photoAttachment(media.obj('photo'));
        if (photo.image != null) return photo;
        // Motion / live photo companion on pollMediaPhoto.
        return videoAttachment(media.obj('video'));
      case 'pollMediaSticker':
      case 'messageSticker':
        return mediaAttachment({
          '@type': 'messageSticker',
          'sticker': media['sticker'],
        });
      case 'pollMediaAnimation':
      case 'messageAnimation':
        return animationAttachment(media.obj('animation'), media);
      case 'pollMediaVideo':
      case 'messageVideo':
        final cover = photoAttachment(media.obj('cover'));
        if (cover.image != null) return cover;
        return videoAttachment(media.obj('video'), media);
      case 'pollMediaDocument':
      case 'messageDocument':
        return mediaAttachment({
          '@type': 'messageDocument',
          'document': media['document'],
        });
      case 'pollMediaAudio':
      case 'messageAudio':
        return mediaAttachment({
          '@type': 'messageAudio',
          'audio': media['audio'],
        });
      case 'pollMediaLink':
        final preview = linkPreview(media.obj('link_preview'));
        return MediaAttachment(
          image: preview?.image,
          width: preview?.imageWidth,
          height: preview?.imageHeight,
        );
      case 'pollMediaLocation':
      case 'messageLocation':
      case 'pollMediaVenue':
      case 'messageVenue':
        return const MediaAttachment();
      default:
        // Unknown wrapper — try common nested photo/video keys.
        final nestedPhoto = photoAttachment(media.obj('photo'));
        if (nestedPhoto.image != null) return nestedPhoto;
        return videoAttachment(media.obj('video'), media);
    }
  }

  static MessageLocation? locationAttachment(Map<String, dynamic>? content) {
    if (content == null) return null;
    switch (content.type) {
      case 'messageLiveLocation':
      case 'messageLocation':
        final live = content.type == 'messageLiveLocation';
        final l = live
            ? content.obj('location')?.obj('location')
            : content.obj('location');
        final lat = l?.dbl('latitude'), lon = l?.dbl('longitude');
        if (lat != null &&
            lon != null &&
            lat.isFinite &&
            lon.isFinite &&
            lat.abs() <= 90 &&
            lon.abs() <= 180) {
          final period = live
              ? content.obj('location')?.integer('live_period')
              : null;
          final remaining = content.integer('expires_in') ?? 0;
          return MessageLocation(
            latitude: lat,
            longitude: lon,
            livePeriod: period,
            expiresAt:
                live && (period != MessageLocation.forever || remaining <= 0)
                ? DateTime.now().add(Duration(seconds: math.max(remaining, 0)))
                : null,
            title: live ? messageText(content) : null,
          );
        }
      case 'messageVenue':
        final v = content.obj('venue');
        final l = v?.obj('location');
        final lat = l?.dbl('latitude'), lon = l?.dbl('longitude');
        if (lat != null && lon != null) {
          return MessageLocation(
            latitude: lat,
            longitude: lon,
            title: v?.str('title'),
            address: v?.str('address'),
          );
        }
    }
    return null;
  }

  static MessageContact? contactAttachment(Map<String, dynamic>? content) {
    if (content == null || content.type != 'messageContact') return null;
    final contact = content.obj('contact');
    if (contact == null) return null;
    return MessageContact(
      firstName: contact.str('first_name') ?? '',
      lastName: contact.str('last_name') ?? '',
      phoneNumber: contact.str('phone_number') ?? '',
      vcard: contact.str('vcard') ?? '',
      userId: contact.int64('user_id') ?? 0,
    );
  }

  static MessageVoice? voiceAttachment(Map<String, dynamic>? content) {
    if (content == null || content.type != 'messageVoiceNote') return null;
    final note = content.obj('voice_note');
    if (note == null) return null;
    return MessageVoice(
      file: fileRef(note.obj('voice')),
      duration: note.integer('duration') ?? 0,
      waveform: decodeVoiceWaveform(note.str('waveform')),
      recognition: VoiceRecognitionResult.fromJson(
        note.obj('speech_recognition_result'),
      ),
    );
  }

  static MessageHtmlWidget? htmlWidgetAttachment(
    Map<String, dynamic>? content,
  ) {
    if (content?.type != 'messageWidget') return null;
    return MessageHtmlWidget(
      html: content?.str('html') ?? '',
      width: content?.integer('width') ?? 0,
      height: content?.integer('height') ?? 0,
      widgetId: content?.int64('widget_id') ?? 0,
      publicData: content?.str('public_data') ?? '',
      chatData: content?.str('chat_data') ?? '',
      isCopy: content?.boolean('is_copy') ?? false,
      canQuery: content?.boolean('can_send_queries') ?? false,
      backgroundQuery: content?.boolean('can_send_background_queries') ?? false,
      captionAbove: content?.boolean('show_caption_above_media') ?? false,
    );
  }

  static MessageGame? gameAttachment(Map<String, dynamic>? content) {
    if (content?.type != 'messageGame') return null;
    final game = content?.obj('game');
    if (game == null) return null;
    final photo = photoAttachment(game.obj('photo'));
    final title = game.str('title') ?? '';
    final description = game.str('description') ?? '';
    final hasScoreboard = game.obj('text')?.str('text')?.isNotEmpty ?? false;
    return MessageGame(
      id: game.int64('id') ?? 0,
      shortName: game.str('short_name') ?? '',
      title: title,
      description: description,
      animation: fileRef(game.obj('animation')?.obj('animation')),
      cover: MessageLinkPreview(
        url: '',
        displayUrl: '',
        siteName: '',
        title: title,
        description: hasScoreboard ? '' : description,
        image: photo.image,
        imageWidth: photo.width,
        imageHeight: photo.height,
        showLargeMedia: true,
        showMediaAboveDescription: true,
      ),
    );
  }

  static MediaAttachment mediaAttachment(Map<String, dynamic>? content) {
    if (content == null) return const MediaAttachment();
    switch (content.type) {
      case 'messagePhoto':
        final photo = content.obj('photo');
        if (photo != null) {
          final mini = decodeMiniThumb(photo.obj('minithumbnail'));
          final sizes = photo.objects('sizes');
          if (sizes != null && sizes.isNotEmpty) {
            final best = bestPhotoSize(sizes);
            final thumbnail = photoThumbnailSize(sizes, best);
            return MediaAttachment(
              image: fileRef(
                best.obj('photo'),
                miniThumb: mini,
                thumbnail: fileRef(thumbnail?.obj('photo'), miniThumb: mini),
              ),
              width: best.integer('width'),
              height: best.integer('height'),
            );
          }
        }
      case 'messageSticker':
        final sticker = content.obj('sticker');
        if (sticker != null) {
          final thumb = fileRef(sticker.obj('thumbnail')?.obj('file'));
          final stickerFile = fileRef(sticker.obj('sticker'));
          final w = sticker.integer('width'), h = sticker.integer('height');
          final fmt = sticker.obj('format')?.type;
          final isTgs = fmt == 'stickerFormatTgs';
          final isWebm = fmt == 'stickerFormatWebm';
          return MediaAttachment(
            // Static (.webp) stickers are shown directly via `image`, so point at
            // the full sticker file — the thumbnail is low-res and looks blurry
            // scaled up. Animated (.tgs) / video (.webm) keep the thumb only as a
            // placeholder behind the rendered animation.
            image: (isTgs || isWebm) ? thumb : (stickerFile ?? thumb),
            width: w,
            height: h,
            animated: isTgs ? stickerFile : null,
            videoSticker: isWebm ? stickerFile : null,
            stickerFileId: stickerFile?.id,
            stickerSetId: sticker.int64('set_id'),
          );
        }
      case 'messageAnimatedEmoji':
        // A lone emoji → TDLib sends its animated sticker (usually .tgs); render
        // it like a sticker so single emoji animate instead of "[动画表情]" text.
        final sticker = content.obj('animated_emoji')?.obj('sticker');
        if (sticker != null) {
          final thumb = fileRef(sticker.obj('thumbnail')?.obj('file'));
          final stickerFile = fileRef(sticker.obj('sticker'));
          final w = sticker.integer('width'), h = sticker.integer('height');
          final fmt = sticker.obj('format')?.type;
          final isTgs = fmt == 'stickerFormatTgs';
          final isWebm = fmt == 'stickerFormatWebm';
          return MediaAttachment(
            image: (isTgs || isWebm) ? thumb : (stickerFile ?? thumb),
            width: w,
            height: h,
            animated: isTgs ? stickerFile : null,
            videoSticker: isWebm ? stickerFile : null,
            stickerFileId: stickerFile?.id,
            stickerSetId: sticker.int64('set_id'),
            isAnimatedEmoji: true,
          );
        }
      case 'messageAnimation':
        final anim = content.obj('animation');
        if (anim != null) {
          return animationAttachment(anim, content);
        }
      case 'messageVideo':
        final video = content.obj('video');
        if (video != null) {
          return videoAttachment(video, content);
        }
      case 'messageAudio':
        final audio = content.obj('audio');
        if (audio != null) {
          final mini = decodeMiniThumb(audio.obj('album_cover_minithumbnail'));
          final title = _cleanString(audio.str('title'));
          final fileName = _cleanString(audio.str('file_name'));
          final performer = _cleanString(audio.str('performer'));
          return MediaAttachment(
            music: MessageMusic(
              title:
                  title ??
                  fileName ??
                  AppStrings.t(AppStringKeys.profileDetailMusic),
              performer: performer,
              cover: fileRef(
                audio.obj('album_cover_thumbnail')?.obj('file'),
                miniThumb: mini,
              ),
              file: fileRef(audio.obj('audio')),
              duration: audio.integer('duration') ?? 0,
            ),
          );
        }
      case 'messageDocument':
        final doc = content.obj('document');
        if (doc != null) {
          final f = doc.obj('document');
          final name =
              doc.str('file_name') ??
              telegramText(AppStringKeys.topicPostContentFile);
          final dot = name.lastIndexOf('.');
          final ext = dot >= 0 ? name.substring(dot + 1).toUpperCase() : '';
          final mini = decodeMiniThumb(doc.obj('minithumbnail'));
          // Prefer the dedicated thumbnail; keep minithumbnail when the
          // downloadable thumb isn't ready yet; for image docs fall back to
          // the file itself so outgoing uploads still show a preview.
          var preview = previewFileRef(
            doc.obj('thumbnail')?.obj('file'),
            miniThumb: mini,
          );
          if (preview == null && _documentExtHasImagePreview(ext)) {
            preview = fileRef(f, miniThumb: mini);
          }
          final local = f?.obj('local');
          final mime = doc.str('mime_type');
          return MediaAttachment(
            image: preview,
            document: MessageDocument(
              fileName: name,
              size: f?.int64('size') ?? 0,
              ext: ext,
              file: fileRef(f),
              mimeType: (mime != null && mime.isNotEmpty) ? mime : null,
              isDownloaded: local?.boolean('is_downloading_completed') == true,
            ),
          );
        }
    }
    return const MediaAttachment();
  }

  static String messageText(Map<String, dynamic> content) {
    if (isServiceContent(content.type)) return serviceText(content);
    switch (content.type) {
      case 'messageText':
        return content.obj('text')?.str('text') ?? '';
      case 'messageRichMessage':
        return _richMessageText(content.obj('message'))?.text ??
            telegramText(AppStringKeys.chatSearchMessageResultLabel);
      case 'messagePhoto':
        final caption = content.obj('caption')?.str('text') ?? '';
        return caption.isEmpty
            ? telegramText(AppStringKeys.composerImagePreview)
            : caption;
      case 'messageVideo':
        final caption = content.obj('caption')?.str('text') ?? '';
        return caption.isEmpty
            ? telegramText(AppStringKeys.chatVideoPlaceholder)
            : caption;
      case 'messageVideoNote':
        return telegramText(AppStringKeys.tdMessageVideoMessage);
      case 'messageVoiceNote':
        final caption = mediaCaption(content) ?? '';
        return caption.isEmpty
            ? telegramText(AppStringKeys.composerVoicePreview)
            : caption;
      case 'messageAudio':
        final caption = content.obj('caption')?.str('text') ?? '';
        return caption.isEmpty
            ? telegramText(AppStringKeys.tdMessageMusic)
            : caption;
      case 'messageDocument':
        final caption = content.obj('caption')?.str('text') ?? '';
        if (caption.isNotEmpty) return caption;
        final name = content.obj('document')?.str('file_name');
        return name != null
            ? telegramText(AppStringKeys.tdMessageFileWithName, {
                'value1': name,
              })
            : telegramText(AppStringKeys.channelsFileAttachment);
      case 'messageSticker':
        final emoji = content.obj('sticker')?.str('emoji') ?? '';
        return emoji.isEmpty
            ? telegramText(AppStringKeys.tdMessageStickerPreview)
            : telegramText(AppStringKeys.tdMessageStickerWithEmoji, {
                'value1': emoji,
              });
      case 'messageAnimation':
        final caption = content.obj('caption')?.str('text') ?? '';
        return caption.isEmpty
            ? telegramText(AppStringKeys.composerAnimatedEmojiPreview)
            : caption;
      case 'messageAnimatedEmoji':
        return content.str('emoji') ??
            content.obj('animated_emoji')?.str('emoji') ??
            telegramText(AppStringKeys.composerAnimatedEmojiPreview);
      case 'messageLiveLocation':
        return telegramText(
          (content.integer('expires_in') ?? 0) > 0
              ? AppStringKeys.navoLiveLocation
              : AppStringKeys.navoLocationEnded,
        );
      case 'messageTonConnectRequest':
        return 'TON Connect · ${content.str("dapp_name") ?? ""}';
      case 'messageTonWalletTransfer':
        return telegramText(AppStringKeys.navoTonTransfer);
      case 'messageStakeDice':
        final value = content.integer('value') ?? 0;
        return value > 0
            ? '🎲 $value'
            : telegramText(AppStringKeys.tdMessageDice);
      case 'messageLocation':
        return telegramText(AppStringKeys.composerLocationPreview);
      case 'messageVenue':
        return telegramText(AppStringKeys.composerLocationPreview);
      case 'messageContact':
        return telegramText(AppStringKeys.tdMessageContactCard);
      case 'messagePoll':
        final question =
            content.obj('poll')?.obj('question')?.str('text') ??
            content.obj('poll')?.str('question') ??
            '';
        return question.isEmpty
            ? telegramText(AppStringKeys.tdMessagePoll)
            : question;
      case 'messageChecklist':
        final title = content.obj('list')?.obj('title')?.str('text') ?? '';
        return title.isEmpty
            ? telegramText(AppStringKeys.tdMessageChecklist)
            : title;
      case 'messageCall':
        return (content.boolean('is_video') ?? false)
            ? telegramText(AppStringKeys.tdMessageVideoCall)
            : telegramText(AppStringKeys.tdMessageVoiceCall);
      case 'messageDice':
        return content.str('emoji') ??
            telegramText(AppStringKeys.tdMessageDice);
      case 'messageWidget':
        final caption = content.obj('caption')?.str('text') ?? '';
        return caption.isEmpty
            ? telegramText(AppStringKeys.tdMessageGame)
            : caption;
      case 'messageGame':
        return content.obj('game')?.str('title') ??
            telegramText(AppStringKeys.tdMessageGame);
      case 'messageInvoice':
        final title = content.obj('product_info')?.str('title') ?? '';
        return title.trim().isEmpty
            ? telegramText(AppStringKeys.tdMessageProduct)
            : title;
      case 'messageStory':
        return telegramText(AppStringKeys.tdMessageForwardedStory);
      case 'messageGiveaway':
      case 'messageGiveawayWinners':
      case 'messageGiveawayCompleted':
        return telegramText(AppStringKeys.tdMessageGiveaway);
      case 'messagePaidMedia':
        final caption = mediaCaption(content) ?? '';
        return caption.isEmpty
            ? telegramText(AppStringKeys.tdMessagePaidContent)
            : caption;
      case 'messagePaidMessagePriceChanged':
      case 'messageDirectMessagePriceChanged':
        return telegramText(AppStringKeys.tdMessagePaidMessageSettingsChanged);
      case 'messageGift':
      case 'messagePremiumGiftCode':
      case 'messageGiftedPremium':
      case 'messageGiftedStars':
      case 'messageGiftedTon':
      case 'messageGiftedGrams':
      case 'messageUpgradedGift':
      case 'messageRefundedUpgradedGift':
        return GiftParse.previewText(content);
      case 'messageSuggestedPostInfo':
      case 'messageSuggestedPostApproved':
      case 'messageSuggestedPostApprovalFailed':
      case 'messageSuggestedPostDeclined':
      case 'messageSuggestedPostPaid':
      case 'messageSuggestedPostRefunded':
        return telegramText(AppStringKeys.tdMessageSubmission);
      case 'messageExpiredPhoto':
        return telegramText(AppStringKeys.tdMessageExpiredPhoto);
      case 'messageExpiredVideo':
        return telegramText(AppStringKeys.tdMessageExpiredVideo);
      case 'messageUnsupported':
        return telegramText(AppStringKeys.tdMessageUnsupportedCurrentVersion);
      default:
        final fallback = _nestedFormattedText(content);
        if (fallback.isNotEmpty) return fallback;
        if (kDebugMode) {
          debugPrint('Unsupported TDLib message content: ${content.type}');
        }
        return telegramText(AppStringKeys.tdMessageUnsupportedCurrentVersion);
    }
  }

  static String _nestedFormattedText(Object? value) {
    if (value is Map<String, dynamic>) {
      if (value.type == 'formattedText') {
        final text = value.str('text')?.trim() ?? '';
        if (text.isNotEmpty) return text;
      }
      if (_isRichTextType(value.type)) {
        final text = richTextText(value).trim();
        if (text.isNotEmpty) return text;
      }
      if (value.type == 'richMessage') {
        final text = _richMessageText(value)?.text.trim() ?? '';
        if (text.isNotEmpty) return text;
      }
      for (final key in const ['text', 'caption', 'title', 'description']) {
        final obj = value.obj(key);
        final nested = _nestedFormattedText(obj ?? value[key]);
        if (nested.isNotEmpty) return nested;
      }
      for (final entry in value.entries) {
        if (entry.key == '@type') continue;
        final nested = _nestedFormattedText(entry.value);
        if (nested.isNotEmpty) return nested;
      }
    } else if (value is List) {
      for (final item in value) {
        final nested = _nestedFormattedText(item);
        if (nested.isNotEmpty) return nested;
      }
    } else if (value is String) {
      final text = value.trim();
      if (text.isNotEmpty && !text.startsWith('message')) return text;
    }
    return '';
  }

  static bool _isRichTextType(String? type) {
    return type == 'textEmpty' ||
        type == 'textPlain' ||
        type == 'textBold' ||
        type == 'textItalic' ||
        type == 'textUnderline' ||
        type == 'textStrike' ||
        type == 'textFixed' ||
        type == 'textUrl' ||
        type == 'textEmail' ||
        type == 'textConcat' ||
        type == 'textSubscript' ||
        type == 'textSuperscript' ||
        type == 'textMarked' ||
        type == 'textPhone' ||
        type == 'textImage' ||
        type == 'textAnchor' ||
        (type?.startsWith('richText') ?? false) ||
        type == 'richTexts';
  }

  static bool isServiceContent(String? type) =>
      ServiceMessageEvent.supports(type) &&
      !ServiceMessageEvent.normalCardTypes.contains(type);

  static String serviceText(
    Map<String, dynamic>? content, {
    bool isChannel = false,
    Map<String, dynamic>? sender,
    String actorName = '',
    Map<int, String> users = const {},
    bool includeActor = false,
  }) {
    if (content == null)
      return telegramText(AppStringKeys.tdMessageSystemMessage);
    final event = ServiceMessageEvent.fromJson(content, sender);
    return ServiceMessagePresentation.resolve(
      event,
      chinese: AppStrings.currentLocaleKey.startsWith('zh'),
      chatId: 0,
      isChannel: isChannel,
      actorName: actorName,
      users: users,
      includeActor: includeActor,
    ).text;
  }

  static String formatDuration(int seconds) {
    if (seconds <= 0) {
      return AppStrings.t(AppStringKeys.chatInfoAutoDeleteOff);
    }
    if (seconds % 86400 == 0) {
      final days = seconds ~/ 86400;
      return days == 1
          ? AppStrings.t(AppStringKeys.chatInfoAutoDeleteOneDay)
          : telegramText(AppStringKeys.tdMessageDaysDuration, {'value1': days});
    }
    if (seconds % 3600 == 0) {
      final hours = seconds ~/ 3600;
      return telegramText(AppStringKeys.tdMessageHoursDuration, {
        'value1': hours,
      });
    }
    if (seconds % 60 == 0) {
      final minutes = seconds ~/ 60;
      return telegramText(AppStringKeys.tdMessageMinutesDuration, {
        'value1': minutes,
      });
    }
    return telegramText(AppStringKeys.tdMessageSecondsDuration, {
      'value1': seconds,
    });
  }

  // MARK: Files

  static TdFileRef? smallPhoto(Map<String, dynamic>? photoInfo) {
    if (photoInfo == null) return null;
    final thumb = decodeMiniThumb(photoInfo.obj('minithumbnail'));
    // Prefer small; fall back to big if TDLib omitted small (rare but seen).
    final file = photoInfo.obj('small') ?? photoInfo.obj('big');
    final id = file?.int64('id') ?? file?.integer('id');
    final animation =
        fileRef(photoInfo.obj('animation')?.obj('file')) ??
        fileRef(photoInfo.obj('small_animation')?.obj('file'));
    if (file == null || id == null || id <= 0) {
      // Minithumbnail-only: still return a ref so PhotoAvatar can paint JPEG.
      if (thumb == null) return null;
      return TdFileRef(id: 0, miniThumb: thumb);
    }
    return fileRef(file, miniThumb: thumb)?.copyWith(animation: animation);
  }

  /// Best available photo for large previews: `profilePhoto.big`, or the
  /// largest `chatPhoto.size` (e.g. `userFullInfo.photo.sizes`). Falls back
  /// to the small variant, then to a minithumbnail-only ref.
  static TdFileRef? bigPhoto(Map<String, dynamic>? photoInfo) {
    if (photoInfo == null) return null;
    final thumb = decodeMiniThumb(photoInfo.obj('minithumbnail'));
    final file =
        photoInfo.obj('big') ??
        photoInfo.obj('small') ??
        _largestChatPhotoFile(photoInfo);
    final id = file?.int64('id') ?? file?.integer('id');
    final animation =
        fileRef(photoInfo.obj('animation')?.obj('file')) ??
        fileRef(photoInfo.obj('small_animation')?.obj('file'));
    if (file == null || id == null || id <= 0) {
      // Minithumbnail-only: still return a ref so PhotoAvatar can paint JPEG.
      if (thumb == null) return null;
      return TdFileRef(id: 0, miniThumb: thumb);
    }
    return fileRef(
      file,
      miniThumb: thumb,
      thumbnail: fileRef(photoInfo.obj('small')),
    )?.copyWith(animation: animation);
  }

  /// Largest `chatPhoto.size` file (width × height); null when the object has
  /// no usable sizes.
  static Map<String, dynamic>? _largestChatPhotoFile(
    Map<String, dynamic>? photoInfo,
  ) {
    final sizes = photoInfo?.objects('sizes') ?? const [];
    if (sizes.isEmpty) return null;
    final file = bestPhotoSize(sizes).obj('photo');
    if (file != null) return file;
    for (final size in sizes) {
      final candidate = size.obj('photo');
      if (candidate != null) return candidate;
    }
    return null;
  }

  static TdFileRef? fileRef(
    Map<String, dynamic>? file, {
    Uint8List? miniThumb,
    TdFileRef? thumbnail,
  }) {
    final id = file?.int64('id') ?? file?.integer('id');
    if (file == null || id == null) return null;
    final normalizedThumbnail = thumbnail?.id == id ? null : thumbnail;
    final localPath = file.obj('local')?.str('path');
    final localIsCompleted =
        file.obj('local')?.boolean('is_downloading_completed') == true;
    final remote = file.obj('remote');
    final localIsUploadSource = remote?.boolean('is_uploading_active') == true;
    final local = file.obj('local');
    final size = file.integer('size') ?? 0;
    return TdFileRef(
      id: id,
      miniThumb: miniThumb,
      thumbnail: normalizedThumbnail,
      localPath: localPath,
      hasLocalState: local != null,
      localIsCompleted: localIsCompleted,
      localIsUploadSource: localIsUploadSource,
      localIsDownloadingActive: local?.boolean('is_downloading_active') == true,
      localDownloadedSize: local?.integer('downloaded_size') ?? 0,
      localDownloadedPrefixSize: local?.integer('downloaded_prefix_size') ?? 0,
      remoteIsUploadCompleted:
          remote?.boolean('is_uploading_completed') == true,
      size: size > 0 ? size : file.integer('expected_size') ?? 0,
    );
  }

  /// Parses one `chatPhoto` from [getUserProfilePhotos] into a still + optional
  /// animation file (`animation` / `small_animation`).
  static ProfilePhotoItem? profilePhotoItem(Map<String, dynamic> chatPhoto) {
    final sizes = chatPhoto.objects('sizes') ?? const <Map<String, dynamic>>[];
    if (sizes.isEmpty) return null;
    final best = bestPhotoSize(sizes);
    final mini = decodeMiniThumb(chatPhoto.obj('minithumbnail'));
    var image = fileRef(
      best.obj('photo'),
      miniThumb: mini,
      thumbnail: fileRef(photoThumbnailSize(sizes, best)?.obj('photo')),
    );
    if (image == null) return null;
    final animation =
        fileRef(chatPhoto.obj('animation')?.obj('file')) ??
        fileRef(chatPhoto.obj('small_animation')?.obj('file'));
    final emojiId = chatPhotoEmojiStickerId(chatPhoto);
    if (emojiId > 0) image = image.copyWith(emojiStickerId: emojiId);
    return ProfilePhotoItem(image: image, animation: animation);
  }

  /// `chatPhotoStickerTypeCustomEmoji.custom_emoji_id` (0 when the photo is a
  /// regular sticker, a video, or a still).
  static int chatPhotoEmojiStickerId(Map<String, dynamic>? chatPhoto) {
    final type = chatPhoto?.obj('sticker')?.obj('type');
    if (type?.type != 'chatPhotoStickerTypeCustomEmoji') return 0;
    return type?.int64('custom_emoji_id') ?? 0;
  }

  /// Parses a `chatPhoto` (userFullInfo.photo / supergroupFullInfo.photo) into
  /// an avatar ref carrying the static image, optional video animation and
  /// optional animated-emoji sticker id.
  static TdFileRef? chatPhotoAvatarRef(Map<String, dynamic>? chatPhoto) {
    if (chatPhoto == null) return null;
    final item = profilePhotoItem(chatPhoto);
    if (item == null) return null;
    return item.image.copyWith(animation: item.animation);
  }

  /// All photos from a [getUserProfilePhotos] response.
  static List<ProfilePhotoItem> profilePhotoItems(Map<String, dynamic> res) {
    final out = <ProfilePhotoItem>[];
    for (final p in res.objects('photos') ?? const <Map<String, dynamic>>[]) {
      final item = profilePhotoItem(p);
      if (item != null) out.add(item);
    }
    return out;
  }

  /// Thumbnail file, or a minithumbnail-only ref when the downloadable thumb
  /// is missing (common for video / document previews mid-download).
  static TdFileRef? previewFileRef(
    Map<String, dynamic>? file, {
    Uint8List? miniThumb,
  }) {
    final preview = fileRef(file, miniThumb: miniThumb);
    if (preview != null) return preview;
    if (miniThumb == null) return null;
    return TdFileRef(id: 0, miniThumb: miniThumb);
  }

  static Map<String, dynamic> bestPhotoSize(List<Map<String, dynamic>> sizes) {
    return sizes.reduce((a, b) => _photoArea(a) >= _photoArea(b) ? a : b);
  }

  static Map<String, dynamic>? photoThumbnailSize(
    List<Map<String, dynamic>> sizes,
    Map<String, dynamic> best,
  ) {
    final candidates =
        sizes
            .where((size) => size.obj('photo')?.integer('id') != null)
            .where(
              (size) =>
                  size.obj('photo')?.integer('id') !=
                  best.obj('photo')?.integer('id'),
            )
            .toList()
          ..sort((a, b) => _photoArea(a).compareTo(_photoArea(b)));
    if (candidates.isEmpty) return null;

    Map<String, dynamic>? preferred;
    for (final candidate in candidates) {
      final longestSide = [
        candidate.integer('width') ?? 0,
        candidate.integer('height') ?? 0,
      ].reduce((a, b) => a > b ? a : b);
      if (longestSide <= 640) preferred = candidate;
    }
    return preferred ?? candidates.first;
  }

  static int _photoArea(Map<String, dynamic> size) {
    final width = size.integer('width') ?? 0;
    final height = size.integer('height') ?? 0;
    return width * height;
  }

  static Uint8List? decodeMiniThumb(Map<String, dynamic>? mini) {
    final b64 = mini?.str('data');
    if (b64 == null) return null;
    try {
      return base64Decode(b64);
    } catch (_) {
      return null;
    }
  }

  /// Extensions where the document file itself can be used as a chat preview.
  static bool _documentExtHasImagePreview(String ext) {
    switch (ext.toUpperCase()) {
      case 'PNG':
      case 'JPG':
      case 'JPEG':
      case 'WEBP':
      case 'GIF':
      case 'HEIC':
      case 'HEIF':
      case 'BMP':
        return true;
      default:
        return false;
    }
  }

  // MARK: Users

  static String userName(Map<String, dynamic> user) {
    final type = user.obj('type')?.type;
    if (type == 'userTypeDeleted' || type == 'userTypeUnknown') {
      return AppStrings.t(AppStringKeys.deletedAccountName);
    }
    final first = user.str('first_name') ?? '';
    final last = user.str('last_name') ?? '';
    final full = [first, last].where((s) => s.isNotEmpty).join(' ');
    if (full.isNotEmpty) return full;
    final username = primaryUsername(user);
    if (username.isNotEmpty) return '@$username';
    return AppStrings.t(AppStringKeys.chatUserFallbackName, {
      'value1': user.int64('id') ?? 0,
    });
  }

  static bool isDeletedUser(Map<String, dynamic> user) {
    final type = user.obj('type')?.type;
    // `userTypeUnknown` does not mean that an account was deleted. TDLib uses
    // it while a peer has not been resolved yet (and it may later become a
    // normal user). Treating it as deleted made the optional "hide deleted
    // accounts" filter remove otherwise valid chats from the list.
    return type == 'userTypeDeleted';
  }

  static final _nonDigitsRegExp = RegExp(r'\D');

  /// Formats a raw TDLib phone number (digits, no +) to international form via
  /// libphonenumber metadata (e.g. `+61 412 345 678`). Falls back to `+<digits>`.
  static String formatPhone(String? raw) {
    final d = (raw ?? '').replaceAll(_nonDigitsRegExp, '');
    if (d.isEmpty) return '';
    try {
      final util = PhoneNumberUtil.instance;
      final number = util.parse('+$d', null);
      return util.format(number, PhoneNumberFormat.international);
    } catch (_) {
      return '+$d';
    }
  }

  static String userStatus(Map<String, dynamic> user) {
    return userStatusFromStatus(user.obj('status'));
  }

  /// Same labels as [userStatus], from a bare `userStatus*` object
  /// (e.g. `updateUserStatus.status`).
  static String userStatusFromStatus(Map<String, dynamic>? status) {
    switch (status?.type) {
      case 'userStatusOnline':
        return AppStrings.t(AppStringKeys.chatOnline);
      case 'userStatusRecently':
        return AppStrings.t(AppStringKeys.chatRecentlyOnline);
      case 'userStatusOffline':
        return _lastOnlineText(status?.integer('was_online') ?? 0);
      case 'userStatusLastWeek':
        return AppStrings.t(AppStringKeys.chatOnlineWithinWeek);
      case 'userStatusLastMonth':
        return AppStrings.t(AppStringKeys.chatOnlineWithinMonth);
      default:
        return '';
    }
  }

  static bool isUserOnline(Map<String, dynamic> user) =>
      user.obj('status')?.type == 'userStatusOnline';

  /// Parses `verification_status` from user / supergroup / chat.
  static ({
    bool verified,
    bool scam,
    bool fake,
    int brandEmojiId,
    String organizationName,
  })
  verificationBadges(Map<String, dynamic>? owner) {
    final vs = owner?.obj('verification_status');
    if (vs == null) {
      // Legacy flat flags on older TDLib builds.
      return (
        verified: owner?.boolean('is_verified') ?? false,
        scam: owner?.boolean('is_scam') ?? false,
        fake: owner?.boolean('is_fake') ?? false,
        brandEmojiId: 0,
        organizationName: '',
      );
    }
    return (
      verified: vs.boolean('is_verified') ?? false,
      scam: vs.boolean('is_scam') ?? false,
      fake: vs.boolean('is_fake') ?? false,
      brandEmojiId: vs.int64('bot_verification_icon_custom_emoji_id') ?? 0,
      organizationName: '',
    );
  }

  /// Extracts bot verification info from a `userFullInfo` or
  /// `supergroupFullInfo` object.
  ///
  /// Returns null if no bot verification is present, otherwise a record
  /// with [botUserId], [customEmojiId], and [displayLabel] (from
  /// `bot_verification.custom_description.text`, or empty if unset).
  static ({int botUserId, int customEmojiId, String displayLabel})?
  botVerificationInfo(Map<String, dynamic>? fullInfo) {
    if (fullInfo == null) return null;
    final botVerif = fullInfo.obj('bot_verification');
    if (botVerif == null) return null;
    final botUserId = botVerif.int64('bot_user_id') ?? 0;
    final customEmojiId = botVerif.int64('icon_custom_emoji_id') ?? 0;
    if (botUserId == 0 && customEmojiId == 0) return null;
    // The verified entity may not be a bot — read the custom
    // description text directly from bot_verification.
    final displayLabel =
        botVerif.obj('custom_description')?.str('text')?.trim() ?? '';
    return (
      botUserId: botUserId,
      customEmojiId: customEmojiId,
      displayLabel: displayLabel,
    );
  }

  /// Full emoji / hung-gift status for a user object.
  static PeerEmojiStatus peerEmojiStatus(Map<String, dynamic>? user) {
    if (user == null) return PeerEmojiStatus.empty;
    final status = user.obj('emoji_status');
    if (status == null) return PeerEmojiStatus.empty;
    final type = status.obj('type');
    final typeName = type?.type ?? status.type;
    switch (typeName) {
      case 'emojiStatusTypeCustomEmoji':
        final id =
            type?.int64('custom_emoji_id') ??
            status.int64('custom_emoji_id') ??
            0;
        if (id == 0) return PeerEmojiStatus.empty;
        return PeerEmojiStatus(
          kind: PeerEmojiStatusKind.customEmoji,
          customEmojiId: id,
        );
      case 'emojiStatusTypeUpgradedGift':
        final modelId = type?.int64('model_custom_emoji_id') ?? 0;
        final giftId = type?.int64('upgraded_gift_id') ?? 0;
        if (modelId == 0 && giftId == 0) return PeerEmojiStatus.empty;
        final colors = type?.obj('backdrop_colors');
        return PeerEmojiStatus(
          kind: PeerEmojiStatusKind.upgradedGift,
          customEmojiId: modelId,
          upgradedGiftId: giftId,
          giftTitle: type?.str('gift_title')?.trim() ?? '',
          giftName: type?.str('gift_name')?.trim() ?? '',
          symbolCustomEmojiId: type?.int64('symbol_custom_emoji_id') ?? 0,
          backdropCenterColor: colors?.integer('center_color'),
          backdropEdgeColor: colors?.integer('edge_color'),
          backdropSymbolColor: colors?.integer('symbol_color'),
          backdropTextColor: colors?.integer('text_color'),
        );
      default:
        // Legacy flat `emoji_status.custom_emoji_id`.
        final id =
            status.int64('custom_emoji_id') ??
            type?.int64('custom_emoji_id') ??
            0;
        if (id == 0) return PeerEmojiStatus.empty;
        return PeerEmojiStatus(
          kind: PeerEmojiStatusKind.customEmoji,
          customEmojiId: id,
        );
    }
  }

  /// Display custom-emoji id (or upgraded-gift model id). 0 = none.
  static int emojiStatusId(Map<String, dynamic>? user) =>
      peerEmojiStatus(user).customEmojiId;

  /// `userTypeBot.active_user_count` — monthly active users when > 0.
  static int botActiveUserCount(Map<String, dynamic> user) {
    final type = user.obj('type');
    if (type?.type != 'userTypeBot' && type?.type != 'userTypeRegularBot') {
      return 0;
    }
    return type?.integer('active_user_count') ?? 0;
  }

  /// Localized bot MAU subtitle, or empty when count is 0 / not a bot.
  /// Bot profiles use the short About text. The long description belongs
  /// to the bot's introductory card in the conversation.
  static String profileAboutText(
    Map<String, dynamic> full, {
    required bool isBot,
  }) {
    if (isBot) return full.obj('bot_info')?.str('short_description') ?? '';
    return full.obj('bio')?.str('text') ?? '';
  }

  static String botMonthlyActiveUsersLabel(Map<String, dynamic> user) {
    final count = botActiveUserCount(user);
    if (count <= 0) return '';
    return botMonthlyActiveUsersLabelForCount(count);
  }

  static String botMonthlyActiveUsersLabelForCount(int count) {
    if (count <= 0) return '';
    return AppStrings.t(AppStringKeys.botMonthlyActiveUsers, {
      'value1': '$count',
    });
  }

  static String _lastOnlineText(int unixSeconds) {
    if (unixSeconds <= 0) {
      return telegramText(AppStringKeys.tdMessageLastSeenUnknown);
    }
    final time = DateTime.fromMillisecondsSinceEpoch(
      unixSeconds * 1000,
    ).toLocal();
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final day = DateTime(time.year, time.month, time.day);
    final hh = time.hour.toString().padLeft(2, '0');
    final mm = time.minute.toString().padLeft(2, '0');
    if (day == today) {
      return telegramText(AppStringKeys.tdMessageLastSeenTodayTime, {
        'value1': hh,
        'value2': mm,
      });
    }
    if (day == today.subtract(const Duration(days: 1))) {
      return telegramText(AppStringKeys.tdMessageLastSeenYesterdayTime, {
        'value1': hh,
        'value2': mm,
      });
    }
    if (time.year == now.year) {
      return telegramText(AppStringKeys.tdMessageLastSeenMonthDay, {
        'value1': time.month,
        'value2': time.day,
      });
    }
    return telegramText(AppStringKeys.tdMessageLastSeenYearMonthDay, {
      'value1': time.year,
      'value2': time.month,
      'value3': time.day,
    });
  }
}

/// Tuple-equivalent for [TDParse.mediaAttachment].
class MediaAttachment {
  const MediaAttachment({
    this.image,
    this.width,
    this.height,
    this.document,
    this.music,
    this.animated,
    this.videoSticker,
    this.video,
    this.videoDuration,
    this.stickerFileId,
    this.stickerSetId,
    this.isAnimatedEmoji = false,
  });
  final TdFileRef? image;
  final int? width;
  final int? height;
  final MessageDocument? document;
  final MessageMusic? music;
  final TdFileRef? animated; // .tgs Lottie sticker
  final TdFileRef? videoSticker; // .webm video sticker
  final TdFileRef? video; // playable video file (messageVideo)
  final int? videoDuration; // seconds
  final int? stickerFileId; // any sticker's file id (for "add to favorites")
  final int? stickerSetId; // the sticker's set id (for 表情详情)
  final bool isAnimatedEmoji; // single-emoji message (messageAnimatedEmoji)
}
