import '../media/telegram_video_export.dart';
import '../tdlib/forum_topic_pages.dart';
import '../theme/conversation_appearance.dart';
import '../tdlib/user_read_refresh.dart';
import '../tdlib/td_reports.dart';
import '../tdlib/td_read_cache.dart';
import 'unread_attention_search.dart';
import 'voice_waveform.dart';
import 'outgoing_media_files.dart';
//
//  chat_view_model.dart
//
//  Conversation view model. Opens a chat, loads history, and keeps the message
//  list live by folding TDLib updates. For groups/channels it resolves each
//  incoming message's sender name + photo + role through a small cache so
//  bubbles can show "who said what". Port of the Swift `ChatViewModel`.
//

import 'dart:async';
import 'dart:io' show File;
import 'dart:ui' show Offset;
import 'live_message_motion.dart';
import '../app/transition_idle_work.dart';
import 'bot_description.dart';
import 'force_reply_dismissals.dart';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:navo/l10n/app_localizations.dart';

import '../channels/forum_topic_controller.dart';
import '../l10n/telegram_language_controller.dart';
import '../app/memory_budget_controller.dart';
import '../media/inline_animation_file.dart';
import '../settings/keyword_blocker.dart';
import 'reply_hydration_priority.dart';
import '../settings/translation_api.dart';
import '../settings/translation_controller.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/peer_details.dart';
import '../tdlib/td_client.dart';
import 'invite_preview.dart';
import '../tdlib/td_models.dart';
import '../tdlib/td_request_builders.dart';
import '../tdlib/telegram_entity_store.dart';
import 'auto_translate_chat_store.dart';
import 'auto_translate_gate.dart';
import 'chat_history_window_controller.dart';
import 'chat_history_changes.dart';
import 'chat_metadata_retry.dart';
import 'conversation_history_repository.dart';
import 'conversation_session_controller.dart';
import 'chat_open_trace.dart';
import 'chat_send_permissions.dart';
import 'chat_state_store.dart';
import 'read_receipt_journal.dart';
import 'chat_target_history_window.dart';
import 'composer_local_media.dart';
import 'draft_session_store.dart';
import 'forward_options.dart';
import 'live_location_service.dart';
import 'media_send_prepare.dart';
import 'message_optimistic.dart';
import 'outgoing_send_context.dart';
import 'outgoing_media_queue.dart';
import 'reply_quote_resolver.dart';
import 'reply_quote_updates.dart';
import 'message_metadata_updates.dart';
import 'message_report.dart';
import 'service_message_repository.dart';
import '../tdlib/service_message_event.dart';
import 'schedule_models.dart';
import 'sender_profile_cache.dart';
import 'sticker_item.dart';
import 'sticker_store.dart';
import 'text_entity_enrichment.dart';

class _SenderInfo {
  _SenderInfo(
    this.name,
    this.photo,
    this.role,
    this.title, {
    this.isPremium = false,
    this.accentColorId = -1,
    this.emojiStatusId = 0,
  });
  final String name;
  final TdFileRef? photo;
  final MemberRole role;
  final String? title;
  final bool isPremium;
  final int accentColorId;
  final int emojiStatusId;
}

class _ChatActionInfo {
  const _ChatActionInfo(this.name, this.actionType);

  final String name;
  final String actionType;
}

class MessageSenderOption {
  const MessageSenderOption({
    required this.sender,
    required this.id,
    required this.title,
    this.photo,
    this.needsPremium = false,
  });

  final Map<String, dynamic> sender;
  final int id;
  final String title;
  final TdFileRef? photo;
  final bool needsPremium;

  bool sameSender(Map<String, dynamic>? other) {
    if (other == null || other.type != sender.type) return false;
    return switch (sender.type) {
      'messageSenderUser' => other.int64('user_id') == id,
      'messageSenderChat' => other.int64('chat_id') == id,
      _ => false,
    };
  }
}

class MessageReactionUser {
  const MessageReactionUser({
    required this.senderId,
    required this.title,
    this.photo,
    this.date = 0,
  });

  final int senderId;
  final String title;
  final TdFileRef? photo;
  final int date;
}

class BotCommandOption {
  const BotCommandOption({
    required this.command,
    required this.description,
    this.botUserId,
    this.botUsername = '',
  });

  final String command;
  final String description;

  /// Owning bot user id (from `botCommand.bot_user_id`); null in private chats.
  final int? botUserId;

  /// Public username without `@` (empty when unknown / not a group command).
  final String botUsername;

  /// Case-insensitive prefix filter for `/` composer suggestions.
  static List<BotCommandOption> filterByPrefix(
    List<BotCommandOption> commands,
    String prefix, {
    int limit = 20,
  }) {
    final needle = prefix.trim().toLowerCase();
    final out = <BotCommandOption>[];
    for (final c in commands) {
      final cmd = c.command.trim();
      if (cmd.isEmpty) continue;
      if (needle.isNotEmpty && !cmd.toLowerCase().startsWith(needle)) {
        continue;
      }
      out.add(c);
      if (out.length >= limit) break;
    }
    return out;
  }

  /// Official Android rule (MentionsAdapter): group commands are addressed to
  /// a specific bot with `@username` when the chat is a supergroup or the
  /// command pool spans more than one bot; a private bot chat or a basic group
  /// with a single bot keeps the bare `/command`.
  static bool showUsernameForChat({
    required bool isSupergroup,
    required int distinctBotCount,
  }) {
    return distinctBotCount > 1 || isSupergroup;
  }

  /// Official rendering/insertion text: `/command` or `/command@username`.
  static String formatCommand(
    BotCommandOption command, {
    required bool showUsername,
  }) {
    final base = '/${command.command.trim()}';
    if (!showUsername || command.botUsername.isEmpty) return base;
    return '$base@${command.botUsername}';
  }

  /// Parses TDLib command lists in both shapes:
  /// - private bot `botInfo.commands`: flat `vector<botCommand>` entries;
  /// - group `bot_commands`: `vector<botCommands>` per-bot wrappers with
  ///   `bot_user_id` + nested `commands: vector<botCommand>`.
  static List<BotCommandOption> parseTdList(List<Map<String, dynamic>>? raw) {
    final out = <BotCommandOption>[];
    for (final entry in raw ?? const <Map<String, dynamic>>[]) {
      final nested = entry.objects('commands');
      if (nested != null) {
        final botId = entry.int64('bot_user_id');
        for (final c in nested) {
          final command = c.str('command') ?? '';
          if (command.trim().isEmpty) continue;
          out.add(
            BotCommandOption(
              command: command,
              description: c.str('description') ?? '',
              botUserId: botId,
            ),
          );
        }
      } else {
        final command = entry.str('command') ?? '';
        if (command.trim().isEmpty) continue;
        out.add(
          BotCommandOption(
            command: command,
            description: entry.str('description') ?? '',
          ),
        );
      }
    }
    return out;
  }
}

class BotMenuInfo {
  const BotMenuInfo({required this.type, this.text = '', this.url = ''});

  final String type;
  final String text;
  final String url;

  bool get isWebApp => type == 'botMenuButton' && url.isNotEmpty;
  bool get opensCommands =>
      type == 'botMenuButtonCommands' || type == 'botMenuButtonDefault';
}

/// Stranger account details from `chatActionBarReportAddBlock.account_info`.
class AccountInfoData {
  const AccountInfoData({
    required this.registrationMonth,
    required this.registrationYear,
    required this.phoneNumberCountryCode,
    this.lastNameChangeDate = 0,
    this.lastPhotoChangeDate = 0,
  });

  final int registrationMonth;
  final int registrationYear;
  final String phoneNumberCountryCode;
  final int lastNameChangeDate;
  final int lastPhotoChangeDate;

  bool get hasRegistration =>
      registrationYear > 0 && registrationMonth >= 1 && registrationMonth <= 12;

  bool get hasPhoneCountry => phoneNumberCountryCode.trim().isNotEmpty;

  static AccountInfoData? fromJson(Map<String, dynamic>? json) {
    if (json == null) return null;
    return AccountInfoData(
      registrationMonth: json.integer('registration_month') ?? 0,
      registrationYear: json.integer('registration_year') ?? 0,
      phoneNumberCountryCode: (json.str('phone_number_country_code') ?? '')
          .trim()
          .toUpperCase(),
      lastNameChangeDate: json.integer('last_name_change_date') ?? 0,
      lastPhotoChangeDate: json.integer('last_photo_change_date') ?? 0,
    );
  }
}

/// Stranger DM top strip driven by TDLib `chat.action_bar`.
class ChatActionBarInfo {
  const ChatActionBarInfo({
    required this.type,
    this.canUnarchive = false,
    this.accountInfo,
  });

  final String type;
  final bool canUnarchive;
  final AccountInfoData? accountInfo;

  bool get showAddContact =>
      type == 'chatActionBarAddContact' ||
      type == 'chatActionBarReportAddBlock';
  bool get showBlock => type == 'chatActionBarReportAddBlock';
  bool get showReport =>
      type == 'chatActionBarReportAddBlock' ||
      type == 'chatActionBarReportSpam';
  bool get showSharePhone => type == 'chatActionBarSharePhoneNumber';
  bool get isReportSpamOnly => type == 'chatActionBarReportSpam';

  static ChatActionBarInfo? fromJson(Map<String, dynamic>? json) {
    final type = json?.type;
    if (type == null || type.isEmpty) return null;
    switch (type) {
      case 'chatActionBarReportAddBlock':
      case 'chatActionBarAddContact':
      case 'chatActionBarReportSpam':
      case 'chatActionBarSharePhoneNumber':
        return ChatActionBarInfo(
          type: type,
          canUnarchive: json?.boolean('can_unarchive') ?? false,
          accountInfo: AccountInfoData.fromJson(json?.obj('account_info')),
        );
      default:
        // Join-request / invite bars are handled elsewhere.
        return null;
    }
  }
}

class ForumTopicOption {
  const ForumTopicOption({
    required this.id,
    required this.name,
    this.iconCustomEmojiId = 0,
    this.iconColor = 0,
    this.isClosed = false,
    this.isGeneral = false,
    this.isHidden = false,
    this.isPinned = false,
    this.creatorId = 0,
    this.unreadCount = 0,
    this.lastReadInboxMessageId = 0,
    this.isMarkedAsUnread = false,
  });

  final int id;
  final String name;
  final int iconCustomEmojiId;
  final int iconColor;
  final bool isClosed;
  final bool isGeneral;
  final bool isHidden;
  final bool isPinned;
  final int creatorId;
  final int unreadCount;
  final int lastReadInboxMessageId;
  final bool isMarkedAsUnread;
}

/// One sender conversation inside a channel direct messages group (monoforum).
class DmTopicOption {
  DmTopicOption({
    required this.id,
    required this.senderId,
    this.senderName = '',
    this.senderPhoto,
    this.unreadCount = 0,
    this.unreadReactionCount = 0,
    this.lastReadOutboxMessageId = 0,
    this.lastReadInboxMessageId = 0,
    this.isMarkedAsUnread = false,
    this.canSendUnpaidMessages = false,
  });

  final int id;
  final int senderId;
  String senderName;
  TdFileRef? senderPhoto;
  int unreadCount;
  int unreadReactionCount;
  int lastReadOutboxMessageId;
  int lastReadInboxMessageId;
  bool isMarkedAsUnread;
  bool canSendUnpaidMessages;
}

class _DraftMention {
  const _DraftMention({required this.text, required this.userId});

  final String text;
  final int userId;
}

/// Chosen exactly once after `getChat` supplies authoritative read fields.
/// Keeping this immutable for a view lifetime prevents a late read update from
/// replacing an already-visible latest transcript with an unread window.
enum ChatInitialOpenMode { latest, unreadBoundary, messageTarget }

enum ConversationPagingOutcome {
  progress,
  confirmedEdge,
  transientFailure,
  noProgress,
  cancelled,
}

extension ConversationPagingOutcomeValue on ConversationPagingOutcome {
  bool get madeProgress => this == ConversationPagingOutcome.progress;
}

/// Reconciles one message's unread notification contribution into a chat-level
/// counter. TDLib's later aggregate update remains authoritative.
@visibleForTesting
int reconcileUnreadNotificationCount(
  int current, {
  required int previousContribution,
  required int nextContribution,
}) => math.max(0, current - previousContribution + nextContribution);

ChatInitialOpenMode resolveChatInitialOpenMode({
  required bool openAtLatest,
  required bool isThread,
  bool useThreadUnreadState = false,
  required int unreadCount,
  required int? initialMessageId,
  int smallUnreadThreshold = ChatViewModel.smallUnreadThreshold,
}) {
  if (initialMessageId != null) return ChatInitialOpenMode.messageTarget;
  if (openAtLatest ||
      (isThread && !useThreadUnreadState) ||
      unreadCount <= (useThreadUnreadState ? 0 : smallUnreadThreshold)) {
    return ChatInitialOpenMode.latest;
  }
  return ChatInitialOpenMode.unreadBoundary;
}

Map<String, dynamic> callbackButtonPayload(
  MessageButton button, {
  String? gameShortName,
}) {
  if (button.type == 'inlineKeyboardButtonTypeCallbackGame') {
    if (gameShortName == null || gameShortName.isEmpty) {
      throw StateError('Game identity is missing');
    }
    return {
      '@type': 'callbackQueryPayloadGame',
      'game_short_name': gameShortName,
    };
  }
  return {'@type': 'callbackQueryPayloadData', 'data': button.data ?? ''};
}

typedef _ChatLifecycleToken = ({int slot, int clientId, int generation});

/// Pure account/lifecycle predicate used by the view model and focused tests.
/// A slot match alone is insufficient because logout/login may reuse a slot
/// with a different TDLib client id.
@visibleForTesting
bool chatLifecycleContextMatchesForTesting({
  required bool isDisposed,
  required int generation,
  required int currentGeneration,
  required int slot,
  required int? currentSlot,
  required int clientId,
  required int? currentClientId,
  required int activeSlot,
  required int? activeClientId,
  bool requireActive = true,
}) {
  if (isDisposed ||
      generation != currentGeneration ||
      slot != currentSlot ||
      clientId != currentClientId) {
    return false;
  }
  return !requireActive ||
      (slot == activeSlot && clientId == activeClientId && clientId != 0);
}

Future<Map<String, dynamic>> queryChatHeaderInScope({
  required bool Function() isCurrent,
  required Future<Map<String, dynamic>> Function() query,
}) async {
  if (!isCurrent()) throw StateError('Header scope cancelled');
  final result = await query();
  if (!isCurrent()) throw StateError('Header scope cancelled');
  return result;
}

/// TDLib clears a cloud draft atomically only when the outgoing text content
/// carries `clear_draft`. The local explicit clear remains a fallback for
/// non-text sends and older/racing updates.
@visibleForTesting
Map<String, dynamic> buildComposerInputMessageText({
  required String text,
  List<Map<String, dynamic>> entities = const [],
  Map<String, dynamic>? linkPreviewOptions,
}) => {
  '@type': 'inputMessageText',
  'text': {
    '@type': 'formattedText',
    'text': text,
    if (entities.isNotEmpty) 'entities': entities,
  },
  'link_preview_options': ?linkPreviewOptions,
  'clear_draft': true,
};

/// Keeps cloud draft mutations ordered even though TDLib requests complete
/// asynchronously. A send-time clear queued after an older non-empty write is
/// therefore guaranteed to be the final server mutation for that composer.
@visibleForTesting
class DraftRemoteWriteQueue {
  Future<void> _tail = Future<void>.value();
  int _pending = 0;

  bool get isIdle => _pending == 0;

  Future<T> enqueue<T>(Future<T> Function() operation) {
    _pending++;
    final result = _runAfter(_tail, operation).whenComplete(() => _pending--);
    _tail = result.then<void>((_) {}, onError: (_, _) {});
    return result;
  }

  static Future<T> _runAfter<T>(
    Future<void> previous,
    Future<T> Function() operation,
  ) async {
    try {
      await previous;
    } catch (_) {
      // A failed write must not permanently block the next draft mutation.
    }
    return operation();
  }
}

typedef DraftRemoteWriteScope = ({
  int clientId,
  int chatId,
  int messageThreadId,
  bool directMessages,
});

/// Shares ordering across overlapping/replaced chat views for the same
/// account and topic, so a disposed view's late save can't overwrite a clear.
@visibleForTesting
class DraftRemoteWriteCoordinator {
  DraftRemoteWriteCoordinator();

  static final shared = DraftRemoteWriteCoordinator();
  final Map<DraftRemoteWriteScope, DraftRemoteWriteQueue> _queues = {};

  /// Retry a send-time clear even if the composing view is already disposed.
  /// A newer local draft cancels the retry so it can never be erased.
  Future<void> clearWithRetry(
    DraftRemoteWriteScope scope,
    Future<void> Function() clear,
    bool Function() isCurrent, {
    Duration initialDelay = const Duration(seconds: 1),
  }) async {
    var delay = initialDelay;
    while (isCurrent()) {
      try {
        await enqueue(scope, () async {
          if (isCurrent()) await clear();
        });
        return;
      } catch (error) {
        debugPrint('clearChatDraft failed; retrying: $error');
        await Future<void>.delayed(delay);
        final nextMs = math.min(delay.inMilliseconds * 2, 30000);
        delay = Duration(milliseconds: nextMs);
      }
    }
  }

  Future<T> enqueue<T>(
    DraftRemoteWriteScope scope,
    Future<T> Function() operation,
  ) {
    final queue = _queues.putIfAbsent(scope, DraftRemoteWriteQueue.new);
    final result = queue.enqueue(operation);
    void removeIfIdle() {
      if (queue.isIdle && identical(_queues[scope], queue)) {
        _queues.remove(scope);
      }
    }

    unawaited(
      result.then<void>(
        (_) => removeIfIdle(),
        onError: (Object _, StackTrace __) => removeIfIdle(),
      ),
    );
    return result;
  }
}

class _ReadReceiptBatch {
  _ReadReceiptBatch(Map<String, int> revisions)
    : observedRevisions = Map.of(revisions);
  final journal = ReadReceiptJournal();
  final Map<String, int> observedRevisions;
  final sharedOwners = <String, OptimisticChatMutation>{};
}

class ChatViewModel extends ChangeNotifier {
  ChatViewModel({
    required this.chatId,
    required String title,
    required this.markReadOnOpen,
    this.translationController,
    this.autoTranslateStore,
    this.initialMessageId,
    this.messageThreadId,
    ChatMessage? seedMessage,
    ChatSummary? initialChat,
    this.keepProvidedTitle = false,
    this.directMessagesTopic = false,
    this.replyQuery,
    this.conversationQuery,
    this.accountId,
    this.forceReplyDismissals,
    this.receiptSink,
    this.receiptQuery,
  }) : peerTitle = title {
    if (initialChat != null && initialChat.id == chatId) {
      if (!keepProvidedTitle && !isThreadMode) peerTitle = initialChat.title;
      peerPhoto = initialChat.photo;
      peerUserId = initialChat.peerUserId;
      peerIsPremium = initialChat.peerIsPremium;
      peerIsBot = initialChat.peerIsBot;
      isPeerDeleted = initialChat.peerIsDeleted;
      peerEmojiStatusId = initialChat.peerEmojiStatusId;
      peerEmojiStatusGiftName = initialChat.peerEmojiStatusGiftName;
      peerEmojiStatusIsCollectible = initialChat.peerEmojiStatusIsCollectible;
      peerIsVerified = initialChat.isVerified;
      peerIsScam = initialChat.isScam;
      peerIsFake = initialChat.isFake;
      peerBrandEmojiId = initialChat.brandEmojiId;
      if (!isThreadMode) {
        if (initialChat.lastMessageId > 0) {
          _serverLastMessageId = initialChat.lastMessageId;
          _confirmedChatTipId = initialChat.lastMessageId;
        }
        lastReadOutboxId = initialChat.lastReadOutboxMessageId;
        lastReadInboxId = initialChat.lastReadInboxMessageId;
        unreadCount = initialChat.unreadCount;
        unreadMentionCount = initialChat.unreadMentionCount;
        unreadReactionCount = initialChat.unreadReactionCount;
        isMarkedUnread = initialChat.isMarkedUnread;
        _hasInitialReadSnapshot = true;
      }
      isMuted = initialChat.isMuted;
      isForum = initialChat.isForum;
      isChannel = initialChat.kind == ChatKind.channel;
      isGroup =
          initialChat.kind == ChatKind.group ||
          initialChat.kind == ChatKind.channel;
    }
    if (!isThreadMode) {
      _primeCachedHeaderForFirstFrame();
    }
    if (seedMessage != null && !isThreadMode) {
      _serverLastMessageId = seedMessage.id;
      // Do not paint a one-bubble tip. Official clients open on a full local
      // window in one frame; tip→page→network causes a visible flash.
    }
    translationController?.addListener(_onAutoTranslatePrefsChanged);
    autoTranslateStore?.addListener(_onAutoTranslatePrefsChanged);
    MemoryBudgetController.shared.addListener(_onMemoryBudgetChanged);
  }

  final Future<Map<String, dynamic>> Function(Map<String, dynamic>, Duration)?
  replyQuery;

  final ConversationHistoryQuery? conversationQuery;
  final String? accountId;
  final ForceReplyDismissals? forceReplyDismissals;
  final void Function(Map<String, dynamic> request, int clientId)? receiptSink;

  final Future<bool> Function(Map<String, dynamic> request, int clientId)?
  receiptQuery;

  static int _nextSendingIdValue =
      DateTime.now().millisecondsSinceEpoch & 0x7fffffff;
  final Map<int, (OutgoingReplySnapshot, DateTime)> _pendingOutgoingReplies =
      {};
  final Map<int, int> _sendingIdByTemporaryMessageId = {};

  final liveMotion = LiveMessageMotion();
  int _nextSendingId() {
    _nextSendingIdValue = (_nextSendingIdValue + 1) & 0x7fffffff;
    if (_nextSendingIdValue == 0) _nextSendingIdValue = 1;
    liveMotion.dispatch(_nextSendingIdValue);
    return _nextSendingIdValue;
  }

  final int chatId;
  int? initialMessageId;

  /// Discussion / group-reply thread. When set, history and sends are scoped
  /// to this thread (official comments UX).
  /// Current thread.  This is intentionally mutable: switching a topic or a
  /// channel-DM recipient must keep the chat shell mounted and only replace
  /// the transcript data.
  int? messageThreadId;

  /// DMs topic threads keep the sender name passed in [title] instead of
  /// replacing it with the direct-messages group title.
  final bool keepProvidedTitle;

  /// True when this view is a channel direct messages topic thread (set by the
  /// caller so monoforum history/send APIs are used before supergroup flags
  /// finish loading).
  final bool directMessagesTopic;

  bool get isThreadMode => (messageThreadId ?? 0) != 0;
  int get composerScopeVersion => _lifecycleGeneration;

  /// Switches the transcript scope in place.  The header, composer, topic rail
  /// and route remain mounted; only the history window and its lifecycle
  /// generation are replaced.  This avoids creating a second ChatView/FVP
  /// tree every time the user chooses a topic or reply recipient.
  Future<void> switchMessageThread(int? threadId) async {
    if (_isDisposed || messageThreadId == threadId) return;
    final slot = _client.activeSlot;
    final clientId = _client.clientId(slot);
    if (clientId == null || clientId == 0) return;

    // Snapshot the departing scope synchronously before changing its key.
    _mirrorDraftToSession();
    unawaited(_flushPendingDraftSave(clientId: clientId));
    _draftSaveTimer?.cancel();
    _draftMutationGeneration++;
    _pendingRemoteDraft = null;
    _draftWritePendingGeneration = null;
    _composerIsComposing = false;
    draft = '';
    _draftFormattedText = '';
    _draftFormattedEntities = const [];
    _draftMentions.clear();
    _lastSavedDraftText = null;
    _lastSavedDraftReplyId = null;
    initialMessageId = null;
    messageThreadId = (threadId ?? 0) == 0 ? null : threadId;
    _refreshTopicReadScope();
    _lifecycleGeneration++;
    _readReceiptOperation++;
    _receiptBatch = _ReadReceiptBatch(_receiptRevisions);
    _failedReadExposures.clear();
    _replyHydrationAttempts.clear();
    _replyHydrationInFlight.clear();
    _replyHydrationRetryScheduled.clear();
    _replyMessageLoads.clear();
    _lifecycleSlot = slot;
    _lifecycleClientId = clientId;
    _updateDefaultReplyMarkup(_defaultReplyMarkupId, live: true);
    _postOpenWorkStarted = false;
    _headerEnrichmentStarted = false;
    // Pinned messages belong to the previous transcript scope. Clear them
    // before the new topic starts loading, and invalidate any in-flight
    // topic-pin query so it cannot repopulate this chrome out of order.
    _pinnedLoadGeneration++;
    initialMetadataError = false;
    initialMetadataConnectionError = false;
    threadHistoryError = false;
    historyFailure = null;
    initialTargetFellBackToLatest = false;
    _unavailableTargets.clear();
    _lastVisibleReadMessageId = null;
    _clearPinnedMessages(notify: false);
    initialLoaded = false;
    forumTopicsLoading = false;
    dmTopicsLoading = false;
    _entryBriefing = null;
    _initialOpenModeResolved = false;
    _initialOpenMode = ChatInitialOpenMode.latest;
    unreadDividerAfterMessageId = null;
    unreadDividerCount = 0;
    anchoredHistory = false;
    _beginHistoryWindow();
    _historyHydrationGeneration++;
    _hydrationQueue.clear();
    _hydrationQueuedIds.clear();
    _autoTranslateQueue.clear();
    _autoTranslateQueued.clear();
    _allMessages = <ChatMessage>[];
    messages = <ChatMessage>[];
    // A reply/edit target belongs to the previous topic and must not leak
    // into the newly selected sender/topic composer.
    replyTo = null;
    editingMessage = null;
    _applySessionDraft(notify: false);
    liveMotion.clear();
    _rowIdentity.clear();
    _hasOlderHistory = true;
    historyPagingStalled = false;
    _hasNewerHistory = false;
    _serverLastMessageId = null;

    unawaited(
      TdReports.shared.send(clientId, {'@type': 'openChat', 'chat_id': chatId}),
    );
    notifyListeners();
    _bumpTranscript();

    final lifecycle = (
      slot: slot,
      clientId: clientId,
      generation: _lifecycleGeneration,
    );
    if (isThreadMode) {
      await _loadThreadHistory(lifecycle);
    } else {
      await _loadInitialHistory(lifecycle);
    }
    if (!_isLifecycleCurrent(lifecycle)) return;
    initialLoaded = true;
    notifyListeners();
    unawaited(_loadPinnedMessage(lifecycle));
  }

  /// Thread comments and channel DMs can send without joining the chat.
  bool get _allowSendWithoutJoin => isThreadMode || isDirectMessagesGroup;

  /// Controls initial history loading: when true, load the latest page; when
  /// false, load around [lastReadInboxId] for Telegram-style unread positioning.
  /// Mark-as-read on open is handled separately by ChatView (only when the
  /// user prefers open-at-latest).
  final bool markReadOnOpen;

  static const int smallUnreadThreshold = 5;
  ChatInitialOpenMode _initialOpenMode = ChatInitialOpenMode.latest;
  bool _initialOpenModeResolved = false;
  ChatInitialOpenMode get initialOpenMode => _initialOpenMode;
  bool initialTargetFellBackToLatest = false;
  bool get shouldAnchorUnread =>
      _initialOpenMode == ChatInitialOpenMode.unreadBoundary;

  /// 翻译偏好（自动翻译总开关 / 不翻译语言 / 目标语言）。为空则禁用自动翻译。
  final TranslationController? translationController;

  /// 每聊天的自动翻译开关。为空则视为全部开启。
  final AutoTranslateChatStore? autoTranslateStore;

  static const _maxAutoTranslateConcurrent = 4;

  final List<int> _autoTranslateQueue = [];
  final Set<int> _autoTranslateFailed = {};
  final Set<int> _autoTranslateQueued = {};
  int _autoTranslateInFlight = 0;
  int? _autoTranslateViewportMinId;
  int? _autoTranslateViewportMaxId;
  bool _autoTranslateScrolling = false;

  // History hydration is deliberately cooperative.  Loading a 100-message
  // page must not fan out into hundreds of profile/reply queries while the
  // user is still dragging through a channel.
  final ChatHistoryWindowController _historyWindow =
      const ChatHistoryWindowController();
  final List<ChatMessage> _hydrationQueue = <ChatMessage>[];
  final Set<int> _hydrationQueuedIds = <int>{};
  bool _hydrationDrainScheduled = false;
  bool _historyHydrationPaused = false;
  int _historyHydrationGeneration = 0;
  int? _visibleWindowMinId;
  int? _visibleWindowMaxId;
  int historyHydrationDropped = 0;
  bool _historyWindowWarningLogged = false;

  int get historyWindowSize => _allMessages.length;
  int get visibleWindowMessageCount {
    final minId = _visibleWindowMinId;
    final maxId = _visibleWindowMaxId;
    if (minId == null || maxId == null) return 0;
    return _allMessages
        .where((message) => message.id >= minId && message.id <= maxId)
        .length;
  }

  int get pendingHistoryHydration => _hydrationQueue.length;

  @visibleForTesting
  void hydrateReplyMessagesForTesting(List<ChatMessage> values) {
    _allMessages = values;
    messages = values;
    _resolveRepliesIfNeeded(values);
  }

  List<ChatMessage> _visibleReplyWindow({int padding = 24}) =>
      replyHydrationWindow(
        _allMessages,
        visibleMinId: _visibleWindowMinId,
        visibleMaxId: _visibleWindowMaxId,
        padding: padding,
      );

  void updateVisibleMessageRange(int? minId, int? maxId) {
    final changed =
        minId != _visibleWindowMinId || maxId != _visibleWindowMaxId;
    _visibleWindowMinId = minId;
    _visibleWindowMaxId = maxId;
    // A row can become visible after its page was ingested while hydration
    // was paused during a drag.  Queue that narrow range immediately so reply
    // previews (and sender names) do not remain in the loading state until a
    // later history request happens to touch the row again.
    if (changed && minId != null && maxId != null) {
      final visible = _visibleReplyWindow();
      // Reply chrome is user-visible content rather than optional enrichment.
      // Give it a direct high-priority pass even while sender/profile hydration
      // is paused during a drag; the six-request hard cap still applies.
      _resolveRepliesIfNeeded(visible);
      if (!_historyHydrationPaused) {
        _scheduleHistoryHydration(visible);
      }
    }
  }

  void setHistoryHydrationPaused(bool paused) {
    if (_historyHydrationPaused == paused) return;
    _historyHydrationPaused = paused;
    if (!paused) {
      final minId = _visibleWindowMinId;
      final maxId = _visibleWindowMaxId;
      if (minId != null && maxId != null) {
        _scheduleHistoryHydration(_visibleReplyWindow(padding: 120));
      }
      _scheduleHydrationDrain();
    }
  }

  void _onMemoryBudgetChanged() {
    if (_isDisposed) return;
    if (MemoryBudgetController.shared.compact) {
      _historyHydrationGeneration++;
      _hydrationQueue.clear();
      _hydrationQueuedIds.clear();
      _historyHydrationPaused = true;
      _channelViewsTimer?.cancel();
      _channelViewsTimer = null;
    } else if (_historyHydrationPaused) {
      _historyHydrationPaused = false;
      _startChannelViewsRefresh();
      _scheduleHydrationDrain();
    }
  }

  /// 每次翻译落地（原文→译文导致气泡高度可能变化）自增，供视图做
  /// 视口锚点补偿，避免进入聊天后消息跳动。
  int _translationGeneration = 0;
  int get translationGeneration => _translationGeneration;

  List<ChatMessage> messages = [];
  List<ChatMessage> _allMessages = [];
  String peerTitle;
  TdFileRef? peerPhoto;
  bool isGroup = false;
  int memberCount = 0;

  /// From `updateChatOnlineMemberCount` while this chat is open; 0 if unknown.
  int onlineMemberCount = 0;
  int? peerUserId; // private chat → call target
  int? peerSupergroupId;
  int? peerBasicGroupId;
  String meName = AppStrings.t(AppStringKeys.chatMeLabel);
  int? meId;
  TdFileRef? mePhoto;
  String draft = '';
  String _draftFormattedText = '';
  List<Map<String, dynamic>> _draftFormattedEntities = const [];

  /// TDLib text-entity JSON for the current composer content (used when
  /// restoring a formatted message into the editor).
  List<Map<String, dynamic>> get draftFormattedEntities =>
      _draftFormattedEntities;

  /// Composer text with custom-emoji fallbacks expanded (matches
  /// [draftFormattedEntities] offsets; `draft` itself may carry PUA markers).
  String get draftFormattedText => _draftFormattedText;
  final List<_DraftMention> _draftMentions = [];
  ChatMessage? replyTo;

  /// Message currently being edited in the composer (Telegram-style inline edit).
  ChatMessage? editingMessage;

  /// 编辑媒体消息时待替换的新本地文件（粘贴/拖拽/选择设置）。
  ({ComposerLocalMediaKind kind, String path})? editingReplacementMedia;
  int? editingReplacementMessageId;

  void setEditingReplacement({
    required ComposerLocalMediaKind kind,
    required String path,
  }) {
    editingReplacementMedia = (kind: kind, path: path);
    editingReplacementMessageId = editingMessage?.id;
    notifyListeners();
  }

  void clearEditingReplacement() {
    if (editingReplacementMedia == null &&
        editingReplacementMessageId == null) {
      return;
    }
    editingReplacementMedia = null;
    editingReplacementMessageId = null;
    notifyListeners();
  }

  String? _draftBeforeEdit;
  String? _draftFormattedTextBeforeEdit;
  List<Map<String, dynamic>>? _draftFormattedEntitiesBeforeEdit;
  List<MessageSenderOption> availableMessageSenders = const [];
  MessageSenderOption? selectedMessageSender;

  bool get isSavedMessages =>
      !isGroup &&
      !isSecretChat &&
      peerUserId != null &&
      peerUserId == (meId ?? int.tryParse(accountId ?? ''));

  bool isMessagePinned(int messageId) =>
      pinnedMessages.any((m) => m.id == messageId);

  /// True if [message] or any sibling in the same media album is pinned.
  bool isMessageOrAlbumPinned(ChatMessage message) {
    if (isMessagePinned(message.id)) return true;
    final albumId = message.mediaAlbumId;
    if (albumId == 0) return false;
    if (pinnedMessages.any((m) => m.mediaAlbumId == albumId)) return true;
    final siblingIds = <int>{
      for (final m in _allMessages)
        if (m.mediaAlbumId == albumId) m.id,
    };
    if (siblingIds.isEmpty) return false;
    return pinnedMessages.any((m) => siblingIds.contains(m.id));
  }

  /// Message ids to delete for [message]: the whole media album when it is
  /// part of one (official deletes the entire album), otherwise just the
  /// message itself.
  List<int> idsForDelete(ChatMessage message) {
    if (message.mediaAlbumId == 0) return [message.id];
    final albumId = message.mediaAlbumId;
    final ids = <int>{
      for (final m in _allMessages)
        if (m.mediaAlbumId == albumId) m.id,
    };
    ids.add(message.id);
    return ids.toList();
  }

  /// Message id(s) to unpin for a bubble — albums may pin a sibling, not the
  /// caption/menu target the user long-pressed.
  List<int> pinnedIdsForMessageOrAlbum(ChatMessage message) {
    if (message.mediaAlbumId == 0) return [message.id];
    final albumId = message.mediaAlbumId;
    final siblingIds = <int>{
      for (final m in _allMessages)
        if (m.mediaAlbumId == albumId) m.id,
    };
    siblingIds.add(message.id);
    final ids = <int>[
      for (final pin in pinnedMessages)
        if (pin.mediaAlbumId == albumId || siblingIds.contains(pin.id)) pin.id,
    ];
    if (ids.isEmpty) return [message.id];
    return ids;
  }

  /// Prefer caption bearer, else earliest album item (matches jump primary /
  /// official GroupedMessages.findPrimaryMessageObject).
  ChatMessage pinTargetFor(ChatMessage message) {
    final albumId = message.mediaAlbumId;
    if (albumId == 0) return message;
    final group = <ChatMessage>[
      for (final m in _allMessages)
        if (m.mediaAlbumId == albumId) m,
    ];
    if (group.isEmpty) {
      for (final m in pinnedMessages) {
        if (m.mediaAlbumId == albumId) group.add(m);
      }
    }
    if (group.isEmpty) return message;
    group.sort((a, b) => a.id.compareTo(b.id));
    for (final m in group) {
      if (m.text.trim().isNotEmpty) return m;
    }
    return group.first;
  }

  ChatMessage? messageById(int messageId) {
    for (final m in messages) {
      if (m.id == messageId) return m;
    }
    for (final m in _allMessages) {
      if (m.id == messageId) return m;
    }
    for (final m in pinnedMessages) {
      if (m.id == messageId) return m;
    }
    return null;
  }

  /// Full buffer for album sibling discovery during jumps.
  List<ChatMessage> get allMessagesForJump => _allMessages;

  /// Number of transcript windows evicted during this chat session.
  int messageWindowTrimCount = 0;

  /// Bound the newer tail after older pages are appended at the top. The
  /// discarded tail remains available from TDLib and is restored by the
  /// existing newer-boundary loader when the user scrolls down again.
  bool trimOlderMessageWindow() {
    if (_allMessages.length <= _historyWindow.maxMessages ||
        _allMessages.isEmpty) {
      return false;
    }

    final protectedIds = <int>{
      ?unreadDividerAfterMessageId,
      ?replyTo?.id,
      ?editingMessage?.id,
      for (final message in pinnedMessages) message.id,
    };
    final visibleMaxIndex = _visibleWindowMaxId == null
        ? -1
        : _allMessages.lastIndexWhere(
            (message) => message.id <= _visibleWindowMaxId!,
          );
    var end = _historyWindow.olderRetainEnd(
      length: _allMessages.length,
      visibleMaxIndex: visibleMaxIndex >= 0 ? visibleMaxIndex : null,
      protectedIndexes: {
        for (var i = 0; i < _allMessages.length; i++)
          if (protectedIds.contains(_allMessages[i].id)) i,
      },
    );
    final retainedAlbumIds = <int>{
      for (final message
          in _allMessages
              .take(end)
              .where((message) => message.mediaAlbumId != 0))
        message.mediaAlbumId,
    };
    for (var i = end; i < _allMessages.length; i++) {
      if (_allMessages[i].mediaAlbumId != 0 &&
          retainedAlbumIds.contains(_allMessages[i].mediaAlbumId)) {
        end = i + 1;
      }
    }
    if (end >= _allMessages.length) return false;
    _allMessages = _allMessages.sublist(0, end);
    _hasNewerHistory = true;
    messageWindowTrimCount += 1;
    final retainedIds = {for (final message in _allMessages) message.id};
    _rowIdentity.removeWhere((id, _) => !retainedIds.contains(id));
    _invalidateHistoryHydration(retainedIds);
    messages = _allMessages.where((m) => !_isBlockedMessage(m)).toList()
      ..sort((a, b) => a.id.compareTo(b.id));
    return true;
  }

  /// Releases history that is safely behind the user at the latest end of a
  /// chat. Older pages remain available from TDLib and will be fetched again
  /// if the user scrolls upward, but one long-lived chat can no longer retain
  /// an unbounded transcript in Dart memory.
  bool trimLatestMessageWindow() {
    if (!_trimLatestMessageBuffer()) return false;
    messages =
        _allMessages.where((message) => !_isBlockedMessage(message)).toList()
          ..sort((a, b) => a.id.compareTo(b.id));
    return true;
  }

  bool _trimLatestMessageBuffer() {
    if (_allMessages.length <= _historyWindow.maxMessages ||
        _allMessages.isEmpty) {
      return false;
    }
    final visibleMinIndex = _visibleWindowMinId == null
        ? -1
        : _allMessages.indexWhere(
            (message) => message.id >= _visibleWindowMinId!,
          );
    final protectedIds = <int>{
      ?unreadDividerAfterMessageId,
      ?replyTo?.id,
      ?editingMessage?.id,
      for (final message in pinnedMessages) message.id,
    };
    var firstRetainedIndex = _historyWindow.newerRetainStart(
      length: _allMessages.length,
      visibleMinIndex: visibleMinIndex >= 0 ? visibleMinIndex : null,
      protectedIndexes: {
        for (var i = 0; i < _allMessages.length; i++)
          if (protectedIds.contains(_allMessages[i].id)) i,
      },
    );
    // Never split an album/document group at the window edge. Groups are
    // rendered as one row and must be reloadable as a unit.
    final edgeAlbumId = _allMessages[firstRetainedIndex].mediaAlbumId;
    if (edgeAlbumId != 0) {
      while (firstRetainedIndex > 0 &&
          _allMessages[firstRetainedIndex - 1].mediaAlbumId == edgeAlbumId) {
        firstRetainedIndex--;
      }
    }
    final protectedPrefix = <ChatMessage>[];
    for (var i = 0; i < firstRetainedIndex; i++) {
      if (protectedIds.contains(_allMessages[i].id)) {
        protectedPrefix.add(_allMessages[i]);
      }
    }
    _allMessages = <ChatMessage>[
      ...protectedPrefix,
      ..._allMessages.sublist(firstRetainedIndex),
    ];
    _hasOlderHistory = true;
    messageWindowTrimCount += 1;
    final retainedIds = {for (final message in _allMessages) message.id};
    _rowIdentity.removeWhere((id, _) => !retainedIds.contains(id));
    _invalidateHistoryHydration(retainedIds);
    return true;
  }

  /// Live updates arrive even when the user never scrolls, so the view's
  /// scroll-triggered trim is not sufficient. Retain the fixed newest window
  /// plus only the small set of messages still referenced by visible UI state.
  bool _trimLatestMessageWindowAfterLiveMerge() {
    const limit = MemoryBudgetController.maxBufferedMessages;
    if (_allMessages.length <= limit) return false;

    final firstRetainedIndex = _allMessages.length - limit;
    final retainedAlbumIds = <int>{
      for (final message in _allMessages.skip(firstRetainedIndex))
        if (message.mediaAlbumId != 0) message.mediaAlbumId,
    };
    final visibleMinId = _autoTranslateViewportMinId;
    final visibleMaxId = _autoTranslateViewportMaxId;
    final explicitlyProtected = <int>{
      ?unreadDividerAfterMessageId,
      ?replyTo?.id,
      ?editingMessage?.id,
    };
    final protectedPrefix = <ChatMessage>[];
    for (var i = 0; i < firstRetainedIndex; i++) {
      final message = _allMessages[i];
      final inVisibleRange =
          visibleMinId != null &&
          visibleMaxId != null &&
          message.id >= visibleMinId &&
          message.id <= visibleMaxId;
      if (message.isSending ||
          message.isFailed ||
          explicitlyProtected.contains(message.id) ||
          (message.mediaAlbumId != 0 &&
              retainedAlbumIds.contains(message.mediaAlbumId)) ||
          inVisibleRange) {
        protectedPrefix.add(message);
      }
    }
    _allMessages = <ChatMessage>[
      ...protectedPrefix,
      ..._allMessages.sublist(firstRetainedIndex),
    ];
    _hasOlderHistory = true;
    messageWindowTrimCount += 1;
    final retainedIds = {for (final message in _allMessages) message.id};
    _rowIdentity.removeWhere((id, _) => !retainedIds.contains(id));
    _invalidateHistoryHydration(retainedIds);
    return true;
  }

  // Live header state.
  bool peerOnline = false;
  String peerStatusText = '';
  bool peerIsPremium = false;
  int peerEmojiStatusId = 0;
  String peerEmojiStatusGiftName = '';
  bool peerEmojiStatusIsCollectible = false;
  bool peerIsVerified = false;
  bool peerIsScam = false;
  bool peerIsFake = false;
  int peerBrandEmojiId = 0;
  int lastReadOutboxId = 0; // outgoing messages with id <= this are read
  int lastReadInboxId = 0; // incoming messages with id <= this are read
  int unreadCount = 0; // unread incoming messages on entry (for the divider)

  // Forum topics and channel-DM topics have their own read boundary. Never
  // borrow the enclosing chat's counters: those can belong to another topic
  // and would open an otherwise-read topic in the middle of its history.
  int _topicUnreadCount = 0;
  int _topicLastReadInboxId = 0;
  bool _topicMarkedAsUnread = false;

  bool get _usesTopicReadScope =>
      isThreadMode && (isDirectMessagesTopic || isForum);

  int get activeUnreadCount =>
      _usesTopicReadScope ? _topicUnreadCount : unreadCount;

  int get activeLastReadInboxId =>
      _usesTopicReadScope ? _topicLastReadInboxId : lastReadInboxId;

  // A visible read receipt can clear the unread count before the user
  // gets a chance to open the briefing. Keep only the entry cursors,
  // independent of the divider and never across topic changes.
  ({int count, int after, int through})? _entryBriefing;

  ({int count, int after, int? through}) get briefingWindow {
    final entry = _entryBriefing;
    if (entry != null &&
        (activeUnreadCount == 0 || activeLastReadInboxId < entry.through)) {
      return entry;
    }
    return (
      count: activeUnreadCount,
      after: activeLastReadInboxId,
      through: null,
    );
  }

  bool get activeIsMarkedUnread =>
      _usesTopicReadScope ? _topicMarkedAsUnread : isMarkedUnread;

  /// Frozen at open (official createUnreadMessageAfterId). The "以下为新消息"
  /// divider stays after this id while the user scrolls; live [lastReadInboxId]
  /// may advance without moving the plane. Null = no divider.
  int? unreadDividerAfterMessageId;

  /// Open-time unread snapshot shown on the bottom-right jump-to-bottom badge.
  /// Kept alongside [unreadDividerAfterMessageId] so "打开即已读/徽标清零"
  /// does not kill the in-chat counter; cleared together with the divider once
  /// the user catches up to the tip.
  int unreadDividerCount = 0;

  /// @mentions + replies-to-me still unread in this chat.
  int unreadMentionCount = 0;

  /// Unread reactions on my messages in this chat.
  int unreadReactionCount = 0;
  int _lastJumpedMentionId = 0;
  int _lastJumpedReactionId = 0;
  _ReadReceiptBatch _receiptBatch = _ReadReceiptBatch({});
  bool get _readReceiptPending => _receiptBatch.journal.hasPending;
  int _readReceiptOperation = 0;
  bool _applyingReceipt = false;
  final _receiptRevisions = <String, int>{};
  final _failedReadExposures = <String>{};
  void retryVisibleReceipts() => _failedReadExposures.clear();
  bool Function()? channelExposureIsCurrent;
  List<int> Function()? channelExposureIds;

  bool isMarkedUnread = false; // manual unread marker on the chat row
  bool initialLoaded = false; // first history page (+ unread boundary) is in
  BotDescription? botDescription;
  bool _confirmedEmptyBotHistory = false;
  bool get _emptyBotConversation =>
      peerIsBot &&
      !isGroup &&
      !isThreadMode &&
      initialLoaded &&
      !initialMetadataError &&
      historyFailure == null &&
      _confirmedEmptyBotHistory &&
      _allMessages.isEmpty &&
      messages.isEmpty;
  bool get showBotStart =>
      _emptyBotConversation &&
      !botStartSent &&
      canSendBasicMessages &&
      !isTelegramTosRestricted &&
      !isPeerRestricted &&
      !isPeerBlockedByMe &&
      !isPeerDeleted &&
      draft.isEmpty &&
      composerReplyTo == null &&
      activeReplyKeyboard == null;
  bool get showBotDescription =>
      _emptyBotConversation &&
      botDescription != null &&
      !botDescription!.isEmpty;
  bool anchoredHistory = false; // transcript is centered on an arbitrary target
  /// True when the loaded window is behind the chat tip (unread / around open).
  bool get hasNewerHistory => _hasNewerHistory;

  /// True when the latest loaded message is at or beyond the server tip,
  /// meaning there are no more messages to load.
  bool get atLoadedTip {
    if (_allMessages.isEmpty) return false;
    final tip = _serverLastMessageId;
    if (tip == null || tip <= 0) return false;
    return _allMessages.last.id >= tip;
  }

  // 群公告 / pinned message shown in a bar below the header.
  ChatMessage? pinnedMessage;
  List<ChatMessage> pinnedMessages = const [];
  int pinnedMessageIndex = 0;
  int _pinnedLoadGeneration = 0;
  bool pinnedDismissed = false;
  Map<String, dynamic>? _initialChatSnapshot;
  bool _postOpenWorkStarted = false;
  int _postOpenTaskStarts = 0;
  bool _hasInitialReadSnapshot = false;
  bool _initialLatestPageWasLocal = false;
  bool _headerEnrichmentStarted = false;

  int get postOpenTaskStarts => _postOpenTaskStarts;

  // Membership / send permission. Defaults assume a normal, joined, sendable
  // chat; refined in _loadChatHeader once the chat type + member status load.
  bool canSendMessages = true; // composer enabled
  ChatSendPermissions sendPermissions = const ChatSendPermissions.all();

  bool get canSendBasicMessages =>
      canSendMessages && sendPermissions.basicMessages;
  bool get canSendAudios => canSendMessages && sendPermissions.audios;
  bool get canSendDocuments => canSendMessages && sendPermissions.documents;
  bool get canSendPhotos => canSendMessages && sendPermissions.photos;
  bool get canSendVideos => canSendMessages && sendPermissions.videos;
  bool get canSendVideoNotes => canSendMessages && sendPermissions.videoNotes;
  bool get canSendVoiceNotes => canSendMessages && sendPermissions.voiceNotes;
  bool get canSendPolls => canSendMessages && sendPermissions.polls;
  bool get canSendOtherMessages =>
      canSendMessages && sendPermissions.otherMessages;
  bool get canAddLinkPreviews =>
      canSendBasicMessages && sendPermissions.linkPreviews;
  bool get canSendAnyMessages => canSendMessages && sendPermissions.any;
  // Null until TDLib has supplied the peer's visibility. An empty/loading
  // transcript alone must never classify a public chat as a private invite.
  bool? _isPublicChat;
  bool get isPublicChat => _isPublicChat == true;
  bool get shouldShowJoinPreview =>
      initialLoaded &&
      _isPublicChat == false &&
      !isMember &&
      canJoin &&
      messages.isEmpty &&
      !isThreadMode &&
      !isDirectMessagesGroup;

  void _applySupergroupVisibility(Map<String, dynamic> group) {
    _broadcastGroup = group.boolean('is_broadcast_group') ?? _broadcastGroup;
    final usernames = group.obj('usernames');
    final active = usernames?['active_usernames'];
    // editable_username can be disabled: only active names make a chat public.
    final hasUsername =
        active is List &&
        active.any((name) => name is String && name.isNotEmpty);
    _isPublicChat =
        hasUsername ||
        (group.str('username')?.isNotEmpty ?? false) ||
        (group.boolean('has_location') ?? false);
  }

  bool isMember = true; // gates 退出; false → join affordance
  bool canJoin = false; // not a member but joinable (public super/channel/left)
  bool joining = false;
  bool _groupJoinByRequest = false;
  bool get joinByRequest {
    final owner = _ownedLifecycle();
    if (owner == null) return _groupJoinByRequest;
    return InvitePreviews.shared.approval(
          inviteScope(owner.slot, owner.clientId, chatId),
        ) ??
        _groupJoinByRequest;
  }

  bool joinRequested = false; // a join request was sent (awaiting approval)
  /// Pending join requests visible to admins with invite rights.
  int pendingJoinRequestCount = 0;

  /// Creator / admin with [can_invite_users] may approve join requests.
  bool canManageJoinRequests = false;
  bool isChannel = false; // broadcast channel (members can't post)
  /// Channel direct-messages / monoforum chat (`is_direct_messages_group`).
  bool isDirectMessagesGroup = false;

  /// Current user administers this monoforum (`is_administered_direct_messages_group`).
  bool isAdministeredDirectMessagesGroup = false;

  /// The channel has direct messages enabled (`has_direct_messages_group`).
  bool hasDirectMessages = false;

  /// Direct messages group chat id (`supergroupFullInfo.direct_messages_chat_id`).
  int directMessagesChatId = 0;

  /// Channel owner may set a paid price (`can_enable_paid_messages`).
  bool canEnablePaidMessages = false;

  /// True when this view is a topic inside a channel direct messages group.
  bool get isDirectMessagesTopic =>
      directMessagesTopic || (isDirectMessagesGroup && isThreadMode);

  /// An administered channel-DM group opens on the aggregate "All" view.
  /// That view is intentionally read-only: a reply must be scoped to one
  /// sender topic first, otherwise a message could be delivered to an
  /// ambiguous audience.
  bool get requiresDirectMessagesTopicSelection =>
      isDirectMessagesGroup &&
      isAdministeredDirectMessagesGroup &&
      !isDirectMessagesTopic;

  ForumTopicOption? get currentForumTopic {
    final id = messageThreadId;
    if (id == null) return null;
    for (final topic in forumTopics) {
      if (topic.id == id) return topic;
    }
    return null;
  }

  void _refreshTopicReadScope() {
    if (!isThreadMode) {
      _topicUnreadCount = 0;
      _topicLastReadInboxId = 0;
      _topicMarkedAsUnread = false;
      return;
    }
    final threadId = messageThreadId ?? 0;
    if (threadId == 0) return;

    if (isDirectMessagesTopic) {
      final topic = dmTopics.cast<DmTopicOption?>().firstWhere(
        (item) => item?.id == threadId,
        orElse: () => null,
      );
      _topicUnreadCount = topic?.unreadCount ?? 0;
      unreadMentionCount = 0;
      unreadReactionCount = topic?.unreadReactionCount ?? 0;
      lastReadOutboxId = topic?.lastReadOutboxMessageId ?? 0;
      _topicLastReadInboxId = topic?.lastReadInboxMessageId ?? 0;
      _topicMarkedAsUnread = topic?.isMarkedAsUnread ?? false;
      return;
    }
    if (!isForum) return;

    final cached = ForumTopicController.shared.topicOf(chatId, threadId);
    final fallback = currentForumTopic;
    _topicUnreadCount = cached?.unreadCount ?? fallback?.unreadCount ?? 0;
    unreadMentionCount = cached?.unreadMentionCount ?? 0;
    unreadReactionCount = cached?.unreadReactionCount ?? 0;
    _topicLastReadInboxId =
        cached?.lastReadInboxMessageId ?? fallback?.lastReadInboxMessageId ?? 0;
    _topicMarkedAsUnread = ForumTopicController.shared.isLocallyUnread(
      chatId,
      threadId,
    );
  }

  void _setActiveReadState({
    int? unread,
    int? lastReadInbox,
    bool? markedUnread,
  }) {
    if (_usesTopicReadScope) {
      if (unread != null) _topicUnreadCount = math.max(0, unread);
      if (lastReadInbox != null) {
        _topicLastReadInboxId = math.max(_topicLastReadInboxId, lastReadInbox);
      }
      if (markedUnread != null) _topicMarkedAsUnread = markedUnread;
      if (!_applyingReceipt && isForum && messageThreadId != null) {
        ForumTopicController.shared.applyLocalRead(
          chatId,
          messageThreadId!,
          unread: _topicUnreadCount,
          through: _topicLastReadInboxId,
        );
      }
      return;
    }
    if (unread != null) unreadCount = math.max(0, unread);
    if (lastReadInbox != null) {
      lastReadInboxId = math.max(lastReadInboxId, lastReadInbox);
    }
    if (markedUnread != null) isMarkedUnread = markedUnread;
  }

  /// 当前线程话题已关闭且当前用户无管理权（非管理员/创建者且非话题创建者）。
  bool get currentTopicClosedForMe {
    final topic = currentForumTopic;
    if (topic == null || !topic.isClosed) return false;
    if (isChatStaff) return false;
    return topic.creatorId == 0 || topic.creatorId != meId;
  }

  /// 话题关闭时禁用发送并显示“话题已关闭”，管理员/创建者不受影响。
  void _applyForumTopicSendState() {
    if (!isForum || !isThreadMode) return;
    final closedKey = AppStrings.t(AppStringKeys.forumTopicClosed);
    if (currentTopicClosedForMe) {
      canSendMessages = false;
      sendDisabledReason = closedKey;
    } else if (sendDisabledReason == closedKey) {
      sendDisabledReason = '';
      canSendMessages = sendPermissions.any;
    }
  }

  bool get isChatOwner => _memberStatusType == 'chatMemberStatusCreator';

  /// Creator or administrator of the current chat (channel staff excluded
  /// from the subscriber-side direct-messages button).
  bool get isChatStaff =>
      isChatOwner || _memberStatusType == 'chatMemberStatusAdministrator';

  Map<String, dynamic> get _viewSource => {
    // 与官方一致：按查看场景上报 message_source，影响已读回执/浏览计数。
    '@type': isDirectMessagesTopic
        ? 'messageSourceDirectMessagesChatTopicHistory'
        : (isForum && isThreadMode)
        ? 'messageSourceForumTopicHistory'
        : isThreadMode
        ? 'messageSourceMessageThreadHistory'
        : 'messageSourceChatHistory',
  };
  bool isMuted =
      false; // notifications muted (channel subscribers get a toggle)
  bool canDeleteMessagesBySender = false;

  /// Creator / admin with [can_restrict_members] may ban members from this chat.
  bool canRestrictMembers = false;
  String sendDisabledReason = ''; // shown in the disabled composer bar
  bool isTelegramTosRestricted = false;
  String telegramTosRestrictionText = '';

  /// Peer user restricted by Telegram (e.g. banned bot).
  bool isPeerRestricted = false;

  /// Peer account deleted / inaccessible.
  bool isPeerDeleted = false;

  /// Current user blocked this peer (block_list set).
  bool isPeerBlockedByMe = false;

  /// TDLib chat.action_bar for stranger DMs (null when dismissed / none).
  ChatActionBarInfo? chatActionBar;

  /// Cached account_info for the transcript card — survives action-bar dismiss.
  AccountInfoData? peerAccountInfo;
  ChatSendPermissions _chatSendPermissions = const ChatSendPermissions.all();
  GroupBoostAccess groupBoost = const GroupBoostAccess();
  bool _broadcastGroup = false;
  bool get _boostEligible =>
      peerSupergroupId != null &&
      isGroup &&
      isMember &&
      _memberStatusType == 'chatMemberStatusMember' &&
      !isChannel &&
      !isDirectMessagesGroup &&
      !_broadcastGroup;
  bool get canBoostToSend =>
      _boostEligible &&
      !canSendBasicMessages &&
      groupBoost.missing > 0 &&
      !requiresPaidMessage &&
      !currentTopicClosedForMe &&
      !isPeerRestricted &&
      !isTelegramTosRestricted;

  void _applyMemberDefaults() {
    sendPermissions = isChannel || _broadcastGroup
        ? const ChatSendPermissions.none()
        : _boostEligible && groupBoost.unlocked
        ? const ChatSendPermissions.all()
        : _chatSendPermissions;
    canSendMessages = sendPermissions.any;
    sendDisabledReason = canSendMessages
        ? ''
        : AppStrings.t(
            isChannel || _broadcastGroup
                ? AppStringKeys.chatAdminsOnlyPosting
                : AppStringKeys.chatAllMembersMuted,
          );
    _applyForumTopicSendState();
  }

  void _setBoostAccess(Map<String, dynamic> full) {
    if (!full.containsKey('unrestrict_boost_count')) return;
    groupBoost = GroupBoostAccess.fromFull(full);
    if (_memberStatusType == 'chatMemberStatusMember') _applyMemberDefaults();
  }

  Future<void> refreshGroupBoost() async {
    final id = peerSupergroupId;
    final owner = _ownedLifecycle();
    if (owner == null || id == null || !_isLifecycleCurrent(owner)) return;
    await _loadSupergroupFullInfo(id);
    if (!_isLifecycleCurrent(owner) ||
        id != peerSupergroupId ||
        !_boostEligible ||
        !groupBoost.enabled)
      return;
    // getSupergroupFullInfo can be cached just after a transfer. Verify the
    // account's actual slots before reopening the composer.
    final previous = groupBoost;
    try {
      final status = await _queryHeader(owner, {
        '@type': 'getChatBoostStatus',
        'chat_id': chatId,
      });
      if (!_isLifecycleCurrent(owner) ||
          id != peerSupergroupId ||
          !_boostEligible ||
          !identical(previous, groupBoost) ||
          status.type != 'chatBoostStatus')
        return;
      final slots = status['applied_slot_ids'];
      if (slots is! List || slots.length == previous.applied) return;
      groupBoost = GroupBoostAccess(
        required: previous.required,
        applied: slots.length,
      );
      _applyMemberDefaults();
      notifyListeners();
    } catch (_) {
      // A network error must not be interpreted as a change to permissions.
    }
  }

  bool get _chatCanSend => _chatSendPermissions.any;
  bool _chatCanPin = true; // chat-wide default can_pin_messages
  /// Whether the current user may pin / unpin messages in this chat.
  bool canPinMessages = true;
  bool peerIsBot = false;

  /// `userTypeBot.active_user_count` for private bot peers; 0 if unknown/N/A.
  int peerBotActiveUserCount = 0;
  bool isSecretChat = false;
  bool hasProtectedContent = false;
  bool get canForwardFromChat => !hasProtectedContent && !isSecretChat;
  bool get canReplyHere =>
      canSendAnyMessages &&
      !isPeerDeleted &&
      !isPeerBlockedByMe &&
      !isPeerRestricted &&
      !isTelegramTosRestricted &&
      (!isSecretChat || secretChatState == 'secretChatStateReady');
  bool get _privateSendAllowed =>
      !isPeerDeleted &&
      !isPeerRestricted &&
      !isPeerBlockedByMe &&
      !isTelegramTosRestricted &&
      (!isSecretChat || secretChatState == 'secretChatStateReady');

  int? secretChatId;

  /// TDLib: secretChatStatePending / Ready / Closed.
  String? secretChatState;
  bool botStartSent = false;
  BotMenuInfo? botMenu;
  List<BotCommandOption> botCommands = const [];

  /// Active bot reply keyboard for this chat (composer area).
  ReplyKeyboardMarkup? activeReplyKeyboard;
  int? keyboardMessageId;
  int _defaultReplyMarkupId = 0;
  // A chat has one current markup, independent of the loaded history window.
  Map<String, dynamic>? _currentMarkupSource;
  void _clearMarkupSource() {
    _currentMarkupSource = null;
    _forceReply = null;
    activeReplyKeyboard = null;
    keyboardMessageId = null;
  }

  int _replyMarkupRevision = 0;
  int _dismissedMarkupId = 0;

  int get _forceReplyAccount => meId ?? int.tryParse(accountId ?? '') ?? 0;

  bool _wasDismissed(int id, int topic) {
    final account = _forceReplyAccount;
    return account > 0 &&
        forceReplyDismissals?.contains(account, chatId, topic, id) == true;
  }

  int? _loadingReplyMarkupRevision;
  ({ChatMessage message, int topicId, String placeholder})? _forceReply;

  // A bot prompt is composer context. It must not replace an explicit draft
  // reply, or become a reply-only draft synced to other devices.
  ChatMessage? get _activeForceReply {
    final prompt = _forceReply;
    if (prompt == null ||
        isChannel ||
        !canSendBasicMessages ||
        editingMessage != null ||
        prompt.topicId != (messageThreadId ?? 0) ||
        _isBlockedMessage(prompt.message)) {
      return null;
    }
    final owner = _ownedLifecycle();
    return owner != null && !_isLifecycleCurrent(owner) ? null : prompt.message;
  }

  bool get isForceReplyActive => replyTo == null && _activeForceReply != null;

  ChatMessage? get composerReplyTo => replyTo ?? _activeForceReply;

  void _updateDefaultReplyMarkup(
    int id, {
    Map<String, dynamic>? raw,
    bool live = false,
  }) {
    if (id != _defaultReplyMarkupId || live) {
      _replyMarkupRevision++;
      _defaultReplyMarkupId = id;
      _clearMarkupSource();
    }
    if (id <= 0 || id == _dismissedMarkupId) return;
    if (raw != null) {
      _applyDefaultMarkupSource(raw);
      return;
    }
    if (_currentMarkupSource != null) return;
    final loaded = _messageById(id);
    final payload = loaded == null ? null : _historyChanges.payload(loaded);
    if (payload != null) {
      _applyDefaultMarkupSource(payload, message: loaded);
      return;
    }
    final owner = _ownedLifecycle();
    final revision = _replyMarkupRevision;
    if (owner == null ||
        !_isLifecycleCurrent(owner) ||
        _loadingReplyMarkupRevision == revision) {
      return;
    }
    _loadingReplyMarkupRevision = revision;
    unawaited(() async {
      try {
        final message = await _queryTo({
          '@type': 'getMessage',
          'chat_id': chatId,
          'message_id': id,
        }, owner.clientId);
        if (!_isLifecycleCurrent(owner) ||
            revision != _replyMarkupRevision ||
            _currentMarkupSource != null) {
          return;
        }
        if (_applyDefaultMarkupSource(message)) _publishComposer();
      } catch (_) {
        // The message can have been removed or be unavailable in this chat.
      } finally {
        if (_loadingReplyMarkupRevision == revision) {
          _loadingReplyMarkupRevision = null;
        }
      }
    }());
  }

  bool _applyDefaultMarkupSource(
    Map<String, dynamic> raw, {
    ChatMessage? message,
  }) {
    final id = raw.int64('id');
    if (id == null ||
        id <= 0 ||
        id != _defaultReplyMarkupId ||
        id == _dismissedMarkupId ||
        _deletedMessageIds.contains(id) ||
        raw.int64('chat_id') != chatId) {
      return false;
    }
    final topic = _rawMessageThreadId(raw) ?? 0;
    if (topic != (messageThreadId ?? 0) || _wasDismissed(id, topic)) {
      return false;
    }
    final target = message ?? TDParse.message(raw);
    if (target == null || target.isOutgoing || _isBlockedMessage(target)) {
      return false;
    }
    _currentMarkupSource = raw;
    final markup = raw.obj('reply_markup');
    final keyboard = TDParse.replyKeyboardMarkup(markup);
    activeReplyKeyboard = keyboard?.isPersonal == true ? keyboard : null;
    keyboardMessageId = activeReplyKeyboard == null ? null : id;
    final placeholder = TDParse.forceReplyPlaceholder(markup);
    if (placeholder == null) {
      _forceReply = null;
      return true;
    }
    _forceReply = (message: target, topicId: topic, placeholder: placeholder);
    if (_ownedLifecycle() != null) _resolveSendersIfNeeded([target]);
    return true;
  }

  void _dismissDefaultMarkup(int id) {
    final prompt = _forceReply;
    if (prompt?.message.id != id && keyboardMessageId != id) return;
    final topic = prompt?.topicId ?? messageThreadId ?? 0;
    final account = _forceReplyAccount;
    if (account > 0) {
      unawaited(forceReplyDismissals?.remember(account, chatId, topic, id));
    }
    _clearMarkupSource();
    _dismissedMarkupId = id;
    _replyMarkupRevision++;
    final owner = _ownedLifecycle();
    if (owner == null || !_isLifecycleCurrent(owner)) return;
    unawaited(
      TdReports.shared.send(owner.clientId, {
        '@type': 'deleteChatReplyMarkup',
        'chat_id': chatId,
        'message_id': id,
      }),
    );
  }

  int? get keyboardClientId {
    final owner = _ownedLifecycle();
    return owner != null && _isLifecycleCurrent(owner) ? owner.clientId : null;
  }

  void shareMyContact(TdObject me) {
    if (!canSendBasicMessages ||
        !peerIsBot ||
        isGroup ||
        meId == null ||
        me.int64('id') != meId ||
        (me.str('phone_number') ?? '').isEmpty)
      return;
    _dispatchOutgoing(
      _outgoingSend({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': {
          '@type': 'inputMessageContact',
          'contact': {
            '@type': 'contact',
            'first_name': me.str('first_name') ?? '',
            'last_name': me.str('last_name') ?? '',
            'phone_number': me['phone_number'],
            'user_id': meId,
            'vcard': '',
          },
        },
      }),
    );
  }

  bool isForum = false;
  bool forumTopicsLoading = false;
  Object? _forumTopicsError;
  Object? _dmTopicsError;
  bool get topicListFailed =>
      (isForum ? _forumTopicsError : _dmTopicsError) != null;
  List<ForumTopicOption> forumTopics = const [];
  bool dmTopicsLoading = false;
  List<DmTopicOption> dmTopics = const [];
  int messageAutoDeleteTime = 0;
  bool _groupCanChangeAutoDelete = false;
  bool _savingAutoDelete = false;
  int _autoDeleteRevision = 0;

  bool get canChangeMessageAutoDelete =>
      !isSecretChat &&
      (isGroup
          ? _groupCanChangeAutoDelete
          : meId != null &&
                peerUserId != null &&
                !isSavedMessages &&
                peerUserId != 777000 &&
                !isPeerDeleted);

  bool get canEditGroupInfo => isGroup && _groupCanChangeAutoDelete;

  bool canManageGroupCall = false;

  bool get canCreateGroupWithPeer =>
      !isGroup &&
      !isSecretChat &&
      !isSavedMessages &&
      !isPeerBlockedByMe &&
      !peerIsBot &&
      !isPeerDeleted &&
      !isPeerRestricted &&
      peerUserId != null &&
      peerUserId != 777000 &&
      meId != null;

  var _privateCalls = (voice: false, video: false);
  bool get canOfferPrivateCall =>
      canCreateGroupWithPeer && !isTelegramTosRestricted && _privateCalls.voice;
  bool get canOfferPrivateVideoCall =>
      canOfferPrivateCall && _privateCalls.video;

  bool get canLeaveCurrentGroup =>
      isGroup &&
      !isDirectMessagesGroup &&
      isMember &&
      _memberStatusType != null;

  Future<void> changeChatHistory({
    required bool removeChat,
    required bool revoke,
    required bool leave,
  }) async {
    final owner = _ownedLifecycle();
    if (owner == null || !_isLifecycleCurrent(owner) || isThreadMode) {
      throw StateError('Chat is no longer active');
    }
    await _queryTo({
      '@type': leave ? 'leaveChat' : 'deleteChatHistory',
      'chat_id': chatId,
      if (!leave) 'remove_from_chat_list': removeChat,
      if (!leave) 'revoke': revoke,
    }, owner.clientId);
    if (!leave && _isLifecycleCurrent(owner)) {
      ChatStateStore.shared.applyOptimistic(
        chatId,
        const ChatStatePatch({
          'last_message': null,
          'unread_count': 0,
          'is_marked_as_unread': false,
          'draft_message': null,
        }),
        accountSlot: owner.slot,
      );
    }
    _client.emitLocalUpdate(
      {
        '@type': leave ? 'navoChatLeft' : 'navoChatHistoryCleared',
        'chat_id': chatId,
      },
      sourceSlot: owner.slot,
      sourceClientId: owner.clientId,
    );
  }

  Future<void> setMessageAutoDeleteTime(int seconds) async {
    final owner = _ownedLifecycle();
    if (!canChangeMessageAutoDelete ||
        owner == null ||
        !_isLifecycleCurrent(owner) ||
        _savingAutoDelete ||
        seconds == messageAutoDeleteTime) {
      return;
    }
    final revision = _autoDeleteRevision;
    _savingAutoDelete = true;
    try {
      await _queryTo({
        '@type': 'setChatMessageAutoDeleteTime',
        'chat_id': chatId,
        'message_auto_delete_time': seconds,
      }, owner.clientId);
      if (_isLifecycleCurrent(owner) && revision == _autoDeleteRevision) {
        messageAutoDeleteTime = seconds;
        notifyListeners();
      }
    } finally {
      _savingAutoDelete = false;
    }
  }

  int paidMessageStarCount = 0;
  bool _paidMediaAllowed = false;

  /// Session-level cache of per-sender DMs topics, so reopening a channel
  /// direct-messages chat keeps the topic list (loadDirectMessagesChatTopics
  /// only re-sends updates for topics the client hasn't seen yet).
  static final Map<(int, int, int), List<DmTopicOption>> _dmTopicsByChat = {};
  static final Map<(int, int, int), Map<int, String>> _dmSenderNamesByChat = {};
  (int, int, int) get _dmCacheKey => (
    _lifecycleSlot ?? _client.activeSlot,
    _lifecycleClientId ?? _client.requestClientId,
    chatId,
  );

  final TdClient _client = TdClient.shared;
  StreamSubscription? _sub;
  StreamSubscription<ChatStateChange>? _chatStateSub;
  StreamSubscription<TelegramEntityChange>? _entitySub;
  int _lifecycleGeneration = 0;
  int? _lifecycleSlot;
  int? _lifecycleClientId;
  Future<void>? _prepareDisappearFuture;
  bool _isLoadingOlder = false;
  bool _isLoadingNewer = false;
  bool _hasOlderHistory = true;
  bool _hasNewerHistory = false;

  /// Chat tip message id from getChat / live updates (may be ahead of window).
  int? _serverLastMessageId;
  // Only chat snapshots / authoritative last-message events set this value;
  // pagination and navigation seeds are not proof that all unread is covered.
  int? _confirmedChatTipId;

  /// 窗口代数：loadLatestHistory / loadAroundMessage 重置窗口时自增，
  /// 在途的 loadOlder/loadNewer/补洞结果若代数不符则整体丢弃，避免
  /// “旧窗口较新页 + 最新一页”拼成两簇、再触发补洞把几千条未读全部
  /// 灌进窗口（点击“跳转到最新”时反复跳跃的根因之一）。
  int _windowGeneration = 0;
  void _beginHistoryWindow() {
    _windowGeneration++;
    _isLoadingOlder = false;
    _isLoadingNewer = false;
    _olderPagingStalled = false;
    _newerPagingStalled = false;
  }

  /// Serializes target-window resolvers before they reach the atomic commit.
  /// A newer link/search/reply jump invalidates every older staged result even
  /// when neither request has replaced the visible window yet.
  int _targetWindowRequestGeneration = 0;

  /// 服务端已确认删除、但更早发出的 getChatHistory 结果可能仍会带回的
  /// 消息 id（删除更新与在途抓取的竞态）：合并时跳过，防止已删消息在
  /// 打开/翻页时短暂“复活”。消息 id 永不复用，本集合在当前聊天会话内
  /// 一直保留（窗口重置也不清空，否则重置路径上的同一竞态会复活消息）；
  /// 仅随 ChatViewModel 销毁回收，不持久化。
  final Set<int> _deletedMessageIds = {};

  /// Phase-B unread open: land on the unread divider, not center-jump.
  int? _lastVisibleReadMessageId;
  final Set<int> _blockedSenderIds = {};

  /// 最近入站消息快照（供反垃圾重复/洪水规则统计），有界环形缓冲；
  /// 仅记录实时新消息，历史分页不参与（避免加载旧页误判）。
  final List<SpamSample> _recentIncoming = [];
  static const int _recentIncomingCap = 40;

  // Transient chat actions: sender ids currently acting, auto-cleared shortly.
  final Map<int, _ChatActionInfo> _chatActions = {};
  Timer? _typingTimer;
  Timer? _draftSaveTimer;
  int _draftMutationGeneration = 0;
  int? _draftWritePendingGeneration;

  void _acknowledgeDraftWrite(int generation) {
    if (_isDisposed || generation != _draftMutationGeneration) return;
    if (_draftWritePendingGeneration == generation) {
      _draftWritePendingGeneration = null;
      _drainRemoteDraft();
    }
  }

  void _releaseFailedDraftWrite(int generation) {
    if (_isDisposed || generation != _draftMutationGeneration) return;
    if (_draftWritePendingGeneration == generation) {
      _draftWritePendingGeneration = null;
      _drainRemoteDraft();
      if (!_isDisposed &&
          generation == _draftMutationGeneration &&
          (draft.trim().isNotEmpty || replyTo != null)) {
        _draftWritePendingGeneration = generation;
        _scheduleDraftSave();
      }
    }
  }

  Timer? _senderPatchTimer;

  /// 频道打开期间，周期性上报“已见消息”以触发 TDLib 拉取最新浏览数
  /// （TDLib 内部会按 source=chatHistory 批量调用 messages.getMessagesViews，
  /// 并在聊天保持打开时持续刷新，无需自研轮询）。
  Timer? _channelViewsTimer;
  static const _channelViewsReportPeriod = Duration(seconds: 10);
  static const _channelViewsReportBatch = 100;

  /// chat_view 每次首帧/滚动后写入的当前可见消息区间（索引，含两端）。
  int _channelVisibleTop = -1;
  int _channelVisibleBottom = -1;
  String? _lastSavedDraftText;
  int? _lastSavedDraftReplyId;

  /// Header title: group/channel keep the peer name only; counts go in subtitle.
  String get headerTitle {
    if (isThreadMode) {
      return AppStrings.t(AppStringKeys.messageRepliesTitle);
    }
    return peerTitle;
  }

  /// Subtitle under the title: online/last-seen plus transient chat actions.
  /// Groups/channels show member (and online) counts here.
  /// Private bots show monthly active users when available.
  String get subtitle {
    if (isThreadMode) {
      return peerTitle;
    }
    if (isPeerDeleted) {
      return AppStrings.t(AppStringKeys.deletedAccountStatus);
    }
    if (isPeerRestricted && sendDisabledReason.isNotEmpty) {
      return sendDisabledReason;
    }
    final String base;
    if (isGroup) {
      base = _groupMemberSubtitle;
    } else if (peerIsBot && peerBotActiveUserCount > 0) {
      base = TDParse.botMonthlyActiveUsersLabelForCount(peerBotActiveUserCount);
    } else {
      base = peerOnline
          ? AppStrings.t(AppStringKeys.chatOnline)
          : peerStatusText;
    }
    final action = _chatActionSubtitle;
    if (base.isEmpty) return action;
    if (action.isEmpty) return base;
    return '$base · $action';
  }

  /// Official-style: "N members" or "N members, M online" (groups only).
  String get _groupMemberSubtitle {
    if (memberCount <= 0) return '';
    final members = '$memberCount';
    if (isChannel || onlineMemberCount <= 0) {
      return isChannel
          ? AppStrings.t(AppStringKeys.chatInfoSubscriberCount, {
              'value1': members,
            })
          : AppStrings.t(AppStringKeys.chatMemberCount, {'value1': members});
    }
    return AppStrings.t(AppStringKeys.chatMemberCountOnline, {
      'value1': members,
      'value2': '$onlineMemberCount',
    });
  }

  bool get hasActiveChatAction => _chatActions.isNotEmpty;
  bool get hasTypingAction =>
      _chatActions.values.any((a) => a.actionType == 'chatActionTyping');

  bool isRead(ChatMessage m) =>
      m.isOutgoing && !m.isSending && !m.isFailed && m.id <= lastReadOutboxId;
  bool get canChooseMessageSender => availableMessageSenders.length > 1;
  final historyState = ValueNotifier<int>(0);
  bool _olderPagingStalled = false, _newerPagingStalled = false;
  bool get historyPagingStalled => _olderPagingStalled || _newerPagingStalled;
  Timer? _historyPagingCooldownTimer;

  set historyPagingStalled(bool value) {
    if (_olderPagingStalled == value && (value || !_newerPagingStalled)) return;
    _olderPagingStalled = value;
    if (!value) _newerPagingStalled = false;
    if (!_isDisposed) historyState.value++;
  }

  /// A pagination request is speculative: initial short-page top-up and edge
  /// prefetch must never turn one timeout into a permanent, user-visible chat
  /// failure. Briefly gate duplicate requests, then allow the next natural
  /// viewport exposure/scroll to retry.
  void _coolDownHistoryPaging({required bool older, required bool newer}) {
    if (older) _olderPagingStalled = true;
    if (newer) _newerPagingStalled = true;
    if (!_isDisposed) historyState.value++;
    final windowGeneration = _windowGeneration;
    _historyPagingCooldownTimer?.cancel();
    _historyPagingCooldownTimer = Timer(const Duration(seconds: 2), () {
      if (_isDisposed || windowGeneration != _windowGeneration) return;
      final changed = _olderPagingStalled || _newerPagingStalled;
      _olderPagingStalled = false;
      _newerPagingStalled = false;
      if (changed) historyState.value++;
    });
  }

  Future<void> retryHistoryPaging() async {
    final older = _olderPagingStalled, newer = _newerPagingStalled;
    historyPagingStalled = false;
    if (older) await loadOlder();
    if (newer) await loadNewer();
  }

  bool get canLoadOlder =>
      !_olderPagingStalled &&
      !_isLoadingOlder &&
      _allMessages.isNotEmpty &&
      _hasOlderHistory;
  bool get canLoadNewer =>
      !_newerPagingStalled &&
      !_isLoadingNewer &&
      _allMessages.isNotEmpty &&
      _hasNewerHistory;
  bool get requiresPaidMessage => paidMessageStarCount > 0;
  String get inputPlaceholder {
    final placeholder = isForceReplyActive ? _forceReply?.placeholder : null;
    if (placeholder != null && placeholder.isNotEmpty) return placeholder;
    final hint = activeReplyKeyboard?.inputFieldPlaceholder;
    if (editingMessage == null &&
        replyTo == null &&
        hint != null &&
        hint.isNotEmpty) {
      return hint;
    }
    return isSecretChat && messageAutoDeleteTime > 0
        ? AppStrings.t(AppStringKeys.chatAutoDeleteCountdown, {
            'value1': TDParse.formatDuration(messageAutoDeleteTime),
          })
        : AppStrings.t(AppStringKeys.chatMessageInputPlaceholder);
  }

  final Map<int, _SenderInfo> _senderCache = {};
  final Set<int> _resolvingSenders = {};
  final Set<int> _resolvingContactUsers = {};
  // Reply hydration can race TDLib history delivery.  Keep a small, bounded
  // retry budget instead of permanently marking a transiently unavailable
  // quote as missing (which used to leave the spinner forever when the
  // original arrived a moment later).
  final Map<(int, int), int> _replyHydrationAttempts = {};
  final Set<(int, int)> _replyHydrationInFlight = {};
  final Set<(int, int)> _replyHydrationRetryScheduled = {};
  final Map<(int, int), ChatMessage> _replyMessageCache =
      <(int, int), ChatMessage>{};
  final Map<(int, int), Future<ChatMessage?>> _replyMessageLoads =
      <(int, int), Future<ChatMessage?>>{};
  final Map<int, Future<String?>> _replySenderLoads = <int, Future<String?>>{};
  late final MessageMetadataUpdates messageMetadataUpdates =
      MessageMetadataUpdates(lookup: _messageById, isRead: isRead);
  late final ServiceMessageRepository serviceMessages =
      _createServiceMessages();
  ServiceMessageRepository _createServiceMessages() {
    final clientId = _client.requestClientId;
    return ServiceMessageRepository(
      query: (r, t) => _queryTo(r, clientId, timeout: t),
      lookup: (chat, id) => chat == chatId ? _messageById(id) : null,
    );
  }

  late final ReplyQuoteUpdates replyQuoteUpdates = ReplyQuoteUpdates(
    lookup: _messageById,
    retry: retryReplyQuote,
  );
  bool _replyHydrationRefillScheduled = false;
  static const int _maxReplyHydrationConcurrent = 6;
  static const int _maxReplyMessageCache = 256;
  bool _isDisposed = false;

  /// Bumped when the transcript message list / bubble content should rebuild.
  /// Typing, draft, and online-status chrome updates do not touch this.
  final ValueNotifier<int> transcriptListenable = ValueNotifier<int>(0);
  final ValueNotifier<int> appearanceListenable = ValueNotifier<int>(0);
  final ValueNotifier<int> outgoingThemeMotion = ValueNotifier<int>(0);
  ConversationAppearance _appearance = const ConversationAppearance();
  ConversationAppearance get appearance => _appearance;

  List<Map<String, dynamic>> get emojiChatThemes =>
      _client
          .latestUpdate(
            'updateEmojiChatThemes',
            clientId: _lifecycleClientId ?? _client.requestClientId,
          )
          ?.objects('chat_themes') ??
      const [];

  void _applyConversationAppearance(Map<String, dynamic> fields) {
    final theme = fields.containsKey('theme')
        ? fields.obj('theme')
        : _appearance.theme;
    final background = fields.containsKey('background')
        ? fields.obj('background')
        : _appearance.background;
    if (mapEquals(theme, _appearance.theme) &&
        mapEquals(background, _appearance.background))
      return;
    _appearance = ConversationAppearance(theme: theme, background: background);
    appearanceListenable.value++;
  }

  final ValueNotifier<int> chromeListenable = ValueNotifier<int>(0);
  final ValueNotifier<int> composerListenable = ValueNotifier<int>(0);
  List<Object?>? _composerSnapshot;

  /// Capture only values consumed by bottom chrome, never transcript state.
  /// Call before subscribing so the first unrelated event is also a no-op.
  void primeComposerSnapshot() {
    _composerSnapshot = _captureComposerSnapshot();
  }

  List<Object?> _captureComposerSnapshot() {
    final target = composerReplyTo;
    return [
      messageThreadId,
      draft,
      draftFormattedText,
      editingMessage?.id,
      editingReplacementMedia,
      replyTo?.id,
      target?.id,
      target?.text,
      target?.senderName,
      isForceReplyActive,
      activeReplyKeyboard,
      botCommands,
      botMenu,
      botCommandShowUsername,
      selectedMessageSender,
      availableMessageSenders,
      inputPlaceholder,
      messageAutoDeleteTime,
      canChangeMessageAutoDelete,
      canOfferPrivateCall,
      canOfferPrivateVideoCall,
      canSendMessages,
      sendPermissions,
      groupBoost.applied,
      groupBoost.required,
      canBoostToSend,
      requiresPaidMessage,
      paidMessageStarCount,
      peerIsBot,
      peerTitle,
      meName,
      isMember,
      canJoin,
      joining,
      joinRequested,
      canJoin && joinByRequest,
      isChannel,
      isMuted,
      requiresDirectMessagesTopicSelection,
      isTelegramTosRestricted,
      isPeerRestricted,
      isPeerBlockedByMe,
      sendDisabledReason,
      showBotStart,
    ];
  }

  void _publishComposer() {
    final next = _captureComposerSnapshot();
    if (listEquals(_composerSnapshot, next)) return;
    _composerSnapshot = next;
    composerListenable.value++;
  }

  bool _composerIsComposing = false;
  bool _composerIsRecording = false;
  bool get hasActiveComposerInteraction =>
      _composerIsComposing || _composerIsRecording;
  void setComposerRecording(bool value) {
    _composerIsRecording = value;
  }

  ({
    Map<String, dynamic>? value,
    bool authoritative,
    int generation,
    bool confirmClear,
  })?
  _pendingRemoteDraft;

  int _lastObservedRemoteDraftDate = 0;
  String _lastObservedRemoteDraftText = '';
  int? _lastObservedRemoteDraftReplyId;

  void _traceDraftSync(String event, {String reason = '', int remoteDate = 0}) {
    if (!kDebugMode) return;
    final scope = isDirectMessagesTopic
        ? 'direct'
        : isForum
        ? 'forum'
        : isThreadMode
        ? 'comments'
        : 'chat';
    debugPrint(
      'draft_sync event=$event scope=$scope generation=$_draftMutationGeneration '
      'remote_date=$remoteDate${reason.isEmpty ? '' : ' reason=$reason'}',
    );
  }

  void _drainRemoteDraft() {
    if (_isDisposed || _composerIsComposing) return;
    final pending = _pendingRemoteDraft;
    if (pending == null) return;
    _pendingRemoteDraft = null;
    if (pending.generation != _draftMutationGeneration) return;
    _applyRemoteDraft(
      pending.value,
      authoritative: pending.authoritative,
      confirmRemoteClear: pending.confirmClear,
    );
  }

  void setComposerComposing(bool value) {
    if (_composerIsComposing == value) return;
    _composerIsComposing = value;
    // The controller listener must first publish the committed local revision.
    if (!value) scheduleMicrotask(_drainRemoteDraft);
  }

  final ChatOpenTrace openTrace = ChatOpenTrace();
  final ChatHistoryChanges _historyChanges = ChatHistoryChanges();
  ConversationHistoryStatus? historyFailure;
  bool get initialHistoryError => messages.isEmpty && historyFailure != null;
  final Set<int> _unavailableTargets = {};
  bool isTargetUnavailable(int id) =>
      _unavailableTargets.contains(_supergroupTdlibMessageId(id));
  ConversationLoadResult get windowFailure =>
      historyFailure == ConversationHistoryStatus.unavailable
      ? ConversationLoadResult.unavailable
      : ConversationLoadResult.transientFailure;
  late final ConversationHistoryRepository _historyRepository =
      conversationQuery == null
      ? ConversationHistoryRepository.shared
      : ConversationHistoryRepository(query: conversationQuery!);

  ConversationScope _historyScope(int clientId) => ConversationScope(
    accountId: accountId ?? clientId.toString(),
    clientId: clientId,
    chatId: chatId,
    topicId: messageThreadId ?? 0,
    kind: !isThreadMode
        ? ConversationKind.chat
        : isDirectMessagesTopic
        ? ConversationKind.direct
        : isForum
        ? ConversationKind.forum
        : ConversationKind.comments,
  );

  Future<Map<String, dynamic>> _query(Map<String, dynamic> request) =>
      _queryTo(request, _client.requestClientId);

  Future<Map<String, dynamic>> _queryHeader(
    _ChatLifecycleToken owner,
    Map<String, dynamic> request, {
    bool refreshFullInfo = false,
  }) => queryChatHeaderInScope(
    isCurrent: () => _isLifecycleCurrent(owner),
    query: () => conversationQuery == null
        ? TelegramEntityStore.shared.queryEntity(
                request,
                refreshFullInfo: refreshFullInfo,
              ) ??
              _queryTo(request, owner.clientId)
        : _queryTo(request, owner.clientId),
  );

  Future<Map<String, dynamic>> _queryTo(
    Map<String, dynamic> request,
    int clientId, {
    Duration? timeout,
  }) {
    final history = const {
      'getChatHistory',
      'getForumTopicHistory',
      'getMessageThreadHistory',
      'getDirectMessagesChatTopicHistory',
    }.contains(request['@type']);
    final budget =
        timeout ??
        (history
            ? request['only_local'] == true
                  ? const Duration(milliseconds: 250)
                  : const Duration(seconds: 12)
            : const Duration(seconds: 45));
    Future<Map<String, dynamic>> query() =>
        conversationQuery?.call(request, clientId, budget) ??
        _client.queryTo(request, clientId, timeout: budget);
    if (!history) return query();
    if (!initialLoaded) openTrace.stage('request');
    final lifecycleGeneration = _lifecycleGeneration;
    final windowRequest = _targetWindowRequestGeneration;
    return _historyRepository
        .fetch(
          _historyScope(clientId),
          request,
          isCurrent: () =>
              !_isDisposed &&
              lifecycleGeneration == _lifecycleGeneration &&
              windowRequest == _targetWindowRequestGeneration,
        )
        .then((result) {
          if (result.succeeded) {
            historyFailure = null;
            if (request['from_message_id'] == 0 &&
                result.request['only_local'] != true) {
              _confirmedEmptyBotHistory =
                  result.response?['messages'] is List &&
                  (result.response!['messages'] as List).isEmpty;
            }
            return result.response!;
          }
          if (result.status != ConversationHistoryStatus.cancelled)
            historyFailure = result.status;
          throw result.error ?? StateError('History cancelled');
        });
  }

  /// Maps TDLib message ids → stable transcript row identity so pending →
  /// server id swaps reuse the same ListView element (avoids sticker/GIF flash).
  final Map<int, int> _rowIdentity = {};

  /// Set when the user sends; chat view follows to latest even if scrolled up.
  bool expectOutgoingFollow = false;

  void markExpectOutgoingFollow() {
    expectOutgoingFollow = true;
  }

  void clearExpectOutgoingFollow() {
    expectOutgoingFollow = false;
  }

  int rowIdentityFor(int messageId) => _rowIdentity[messageId] ?? messageId;

  void _rememberRowIdentity(int messageId) {
    _rowIdentity.putIfAbsent(messageId, () => messageId);
  }

  void _migrateRowIdentity(int oldMessageId, int newMessageId) {
    if (oldMessageId == newMessageId) {
      _rememberRowIdentity(newMessageId);
      return;
    }
    final stable = _rowIdentity.remove(oldMessageId) ?? oldMessageId;
    _rowIdentity[newMessageId] = stable;
  }

  void _bumpTranscript() {
    if (_isDisposed) return;
    if (!initialLoaded && messages.isNotEmpty) openTrace.stage('data');
    transcriptListenable.value++;
  }

  @override
  void notifyListeners() {
    if (_isDisposed) return;
    _publishComposer();
    chromeListenable.value++;
    super.notifyListeners();
  }

  /// Header / composer chrome only — does not rebuild the message list.
  void notifyChrome() {
    notifyListeners();
  }

  /// Message list or bubble content changed.
  void notifyTranscript() {
    if (_isDisposed) return;
    _bumpTranscript();
    _publishComposer();
    // Retain model event subscribers without invalidating all chrome regions.
    super.notifyListeners();
  }

  /// Clears anchored mode without reloading history (after default open positioning).
  void clearAnchoredHistory({bool notify = true}) {
    if (!anchoredHistory) return;
    anchoredHistory = false;
    if (notify) notifyListeners();
  }

  /// Unix seconds; when set, the next outgoing send is scheduled then cleared.
  int? pendingScheduleDate;

  /// When true, next send uses messageSchedulingStateSendWhenOnline.
  bool pendingScheduleWhenOnline = false;

  /// Optional inline keyboard for the next outgoing send (bots / best-effort).
  Map<String, dynamic>? pendingReplyMarkup;

  /// Applies [plan] to the next `_outgoingSend` (cleared after one send).
  void applySchedulePlan(SchedulePlan plan) {
    pendingScheduleWhenOnline = plan.whenOnline;
    pendingScheduleDate = plan.whenOnline
        ? null
        : (plan.sendAt?.millisecondsSinceEpoch ?? 0) ~/ 1000;
    if (!plan.whenOnline && (pendingScheduleDate ?? 0) <= 0) {
      pendingScheduleDate = null;
    }
    pendingReplyMarkup = null;
  }

  void clearPendingSchedule() {
    pendingScheduleDate = null;
    pendingScheduleWhenOnline = false;
    pendingReplyMarkup = null;
  }

  Future<List<ChatMessage>> loadScheduledMessages() async {
    try {
      final res = await _query({
        '@type': 'getChatScheduledMessages',
        'chat_id': chatId,
      });
      final raw = res.objects('messages') ?? const <Map<String, dynamic>>[];
      return [for (final m in raw) ?TDParse.message(m)];
    } catch (_) {
      return const [];
    }
  }

  Future<void> cancelScheduledMessage(int messageId) async {
    try {
      await _query({
        '@type': 'deleteMessages',
        'chat_id': chatId,
        'message_ids': [messageId],
        'revoke': true,
      });
    } catch (_) {}
  }

  Future<void> rescheduleMessage(int messageId, DateTime sendAt) async {
    final sendDate = sendAt.millisecondsSinceEpoch ~/ 1000;
    await _query({
      '@type': 'editMessageSchedulingState',
      'chat_id': chatId,
      'message_id': messageId,
      'scheduling_state': {
        '@type': 'messageSchedulingStateSendAtDate',
        'send_date': sendDate,
      },
    });
  }

  Future<void> toggleChecklistTask(
    ChatMessage message,
    int taskId,
    bool completed,
  ) async {
    final checklist = message.checklist;
    if (checklist == null || !checklist.canMarkAsDone) return;
    final taskIndex = checklist.tasks.indexWhere((t) => t.id == taskId);
    if (taskIndex < 0) return;
    final task = checklist.tasks[taskIndex];
    final previous = task.isCompleted;
    if (previous == completed || task.updating) return;
    task.updating = true;
    task.isCompleted = completed;
    notifyTranscript();
    try {
      await _query({
        '@type': 'markChecklistTasksAsDone',
        'chat_id': chatId,
        'message_id': message.id,
        if (completed) 'marked_as_done_task_ids': [taskId],
        if (!completed) 'marked_as_not_done_task_ids': [taskId],
      });
    } catch (_) {
      task.isCompleted = previous;
      rethrow;
    } finally {
      task.updating = false;
      // The task control is disabled while the request is in flight.
      if (_messageById(message.id)?.checklist == checklist) notifyTranscript();
    }
  }

  Future<void> setPollAnswer(ChatMessage message, List<int> optionIds) async {
    final poll = message.poll;
    if (poll == null) return;
    final previous = message.poll;
    message.poll = optimisticPollAnswer(poll, optionIds);
    notifyTranscript();
    try {
      await _query({
        '@type': 'setPollAnswer',
        'chat_id': chatId,
        'message_id': message.id,
        'option_ids': optionIds,
      });
    } catch (_) {
      message.poll = previous;
      notifyTranscript();
      rethrow;
    }
  }

  OutgoingMessageTopicKind get _outgoingTopicKind {
    if (!isThreadMode) return OutgoingMessageTopicKind.none;
    if (isDirectMessagesTopic) {
      return OutgoingMessageTopicKind.directMessages;
    }
    if (isForum) return OutgoingMessageTopicKind.forum;
    return OutgoingMessageTopicKind.thread;
  }

  OutgoingSendContext _snapshotOutgoingSendContext({
    int? clientId,
    int? scheduleDate,
    bool? scheduleWhenOnline,
    bool includeReply = true,
  }) => OutgoingSendContext(
    clientId:
        clientId ?? _ownedLifecycle()?.clientId ?? _client.requestClientId,
    chatId: chatId,
    topicKind: _outgoingTopicKind,
    messageThreadId: messageThreadId,
    reply: includeReply && composerReplyTo != null
        ? OutgoingReplySnapshot.fromMessage(composerReplyTo!)
        : null,
    paidMessageStarCount: paidMessageStarCount,
    scheduleDate: scheduleDate ?? pendingScheduleDate,
    scheduleWhenOnline: scheduleWhenOnline ?? pendingScheduleWhenOnline,
    replyMarkup: pendingReplyMarkup == null
        ? null
        : Map<String, dynamic>.unmodifiable(pendingReplyMarkup!),
    sendingId: _nextSendingId(),
  );

  void _consumeOutgoingComposerState(OutgoingSendContext context) {
    final reply = context.reply;
    if (reply != null) {
      if (replyTo?.id == reply.messageId) replyTo = null;
      if (_activeForceReply?.id == reply.messageId) {
        _dismissDefaultMarkup(reply.messageId);
      }
    }
    pendingScheduleDate = null;
    pendingScheduleWhenOnline = false;
    pendingReplyMarkup = null;
    if (editingMessage != null) {
      editingMessage = null;
      _draftBeforeEdit = null;
      _draftFormattedTextBeforeEdit = null;
      _draftFormattedEntitiesBeforeEdit = null;
    }
    markExpectOutgoingFollow();
    notifyChrome();
  }

  void _consumeOutgoingOptions() {
    pendingScheduleDate = null;
    pendingScheduleWhenOnline = false;
    pendingReplyMarkup = null;
  }

  void _rememberOutgoingReply(OutgoingSendContext context) {
    final reply = context.reply;
    if (reply == null) return;
    final now = DateTime.now();
    _pendingOutgoingReplies.removeWhere(
      (_, entry) => now.difference(entry.$2) >= const Duration(minutes: 10),
    );
    while (_pendingOutgoingReplies.length >= 128) {
      _pendingOutgoingReplies.remove(_pendingOutgoingReplies.keys.first);
    }
    _pendingOutgoingReplies[context.sendingId] = (reply, now);
  }

  Map<String, dynamic> _buildOutgoingRequest(
    Map<String, dynamic> request,
    OutgoingSendContext context,
  ) {
    _rememberOutgoingReply(context);
    return context.attach(request);
  }

  /// Topic scoping for `forwardMessages`: this TDLib version takes only
  /// `topic_id` (no `message_thread_id`), so repeat copies land in the
  /// right forum / comments / channel-DMs thread without the extra field.
  Map<String, dynamic> _attachThreadTopicOnly(Map<String, dynamic> request) {
    if (!isThreadMode) return request;
    if (isDirectMessagesTopic) {
      request['topic_id'] = {
        '@type': 'messageTopicDirectMessages',
        'direct_messages_chat_topic_id': messageThreadId,
      };
    } else if (isForum) {
      request['topic_id'] = {
        '@type': 'messageTopicForum',
        'forum_topic_id': messageThreadId,
      };
    } else {
      request['topic_id'] = {
        '@type': 'messageTopicThread',
        'message_thread_id': messageThreadId,
      };
    }
    return request;
  }

  void _setPaidMessageStarCount(int count, {bool notify = true}) {
    final next = count < 0 ? 0 : count;
    if (paidMessageStarCount == next) return;
    paidMessageStarCount = next;
    if (notify) notifyListeners();
  }

  bool _objectHasPaidMessageStars(Map<String, dynamic> object) {
    return object.containsKey('outgoing_paid_message_star_count') ||
        object.containsKey('paid_message_star_count') ||
        object.containsKey('send_paid_message_star_count') ||
        object.containsKey('paid_messages_star_count') ||
        object.containsKey('paid_message_settings') ||
        object.containsKey('direct_messages_chat_topic');
  }

  void _refreshPaidMessageStarCount() {
    final uid = peerUserId;
    if (!isGroup && uid != null) {
      unawaited(_loadPrivatePaidMessageInfo(uid));
      return;
    }
    final sgid = peerSupergroupId;
    if (sgid != null) {
      unawaited(_loadSupergroupFullInfo(sgid));
    }
  }

  // MARK: - Lifecycle

  bool initialMetadataError = false;
  bool initialMetadataConnectionError = false;

  void retryInitialMetadata() {
    runUserReadRefresh(_restartInitialLoad);
  }

  void _restartInitialLoad() {
    final owner = _ownedLifecycle();
    if (_isDisposed || (owner != null && !_isLifecycleCurrent(owner))) return;
    initialTargetFellBackToLatest = false;
    _unavailableTargets.clear();
    initialMetadataError = false;
    initialMetadataConnectionError = false;
    historyFailure = null;
    threadHistoryError = false;
    initialLoaded = false;
    _initialOpenModeResolved = false;
    _postOpenWorkStarted = false;
    onAppear();
    notifyTranscript();
  }

  void onAppear() {
    _readReceiptOperation++;
    _receiptBatch = _ReadReceiptBatch(_receiptRevisions);
    _failedReadExposures.clear();
    if (_isDisposed) return;
    final slot = _client.activeSlot;
    final clientId = _client.clientId(slot);
    if (clientId == null || clientId == 0) return;
    if (_lifecycleClientId != null && _lifecycleClientId != clientId) {
      _updateDefaultReplyMarkup(0, live: true);
      _dismissedMarkupId = 0;
    }
    final lifecycle = (
      slot: slot,
      clientId: clientId,
      generation: ++_lifecycleGeneration,
    );
    _lifecycleSlot = slot;
    _lifecycleClientId = clientId;
    unawaited(
      TdReports.shared.send(clientId, {'@type': 'openChat', 'chat_id': chatId}),
    );
    _subscribeToUpdates();
    KeywordBlocker.shared.removeListener(_applyKeywordFilter);
    KeywordBlocker.shared.addListener(_applyKeywordFilter);
    // Restore any in-process draft immediately so the composer is filled even
    // before getChat returns (and even if TDLib flush from the previous
    // ChatView has not completed yet).
    _applySessionDraft(notify: false);
    () async {
      // A search/deep-link target has an explicit viewport intent. Do not put
      // it behind getChat + a latest-page fetch: both add a network round trip
      // before the target window can even start loading. Header enrichment can
      // complete independently because the target mode never depends on unread
      // fields. Public post-number ids still wait for the header so their
      // supergroup id conversion remains authoritative.
      final headerFuture = _loadChatHeader(lifecycle);
      final target = initialMessageId;
      if (target != null) {
        _resolveInitialOpenMode();
        const publicPostStep = 1 << 20;
        if (target > 0 && target < publicPostStep) {
          final headerReady = await headerFuture;
          if (!_isLifecycleCurrent(lifecycle)) return;
          if (!headerReady) {
            initialMetadataError = true;
            initialLoaded = true;
            notifyTranscript();
            return;
          }
        } else {
          unawaited(headerFuture);
        }
        await _loadInitialAroundDeepLink(target, lifecycle);
      } else {
        // Normal opens retain their unread-boundary semantics. The header is
        // deliberately still the authority for that choice. While it resolves,
        // prefetch a latest page without mutating the window; most ordinary
        // opens use it immediately after the authoritative decision.
        if (_hasInitialReadSnapshot && !isThreadMode) _resolveInitialOpenMode();
        final latestPrefetch =
            _hasInitialReadSnapshot && !isThreadMode && !shouldAnchorUnread
            ? _prefetchInitialLatestPage(lifecycle)
            : null;
        // The tapped chat-list row already carries TDLib's authoritative read
        // cursors. Start the correct history request immediately and refresh
        // the richer header in parallel instead of serializing first content
        // behind a duplicate getChat round trip.
        if (_hasInitialReadSnapshot && !isThreadMode) {
          _resolveInitialOpenMode();
          unawaited(headerFuture);
          if (shouldAnchorUnread) {
            await _loadInitialHistory(lifecycle);
          } else {
            final page =
                await (latestPrefetch ?? _prefetchInitialLatestPage(lifecycle));
            if (!_isLifecycleCurrent(lifecycle)) return;
            if (page != null) {
              await _commitInitialLatestPrefetch(page, lifecycle);
            }
          }
          if (!_isLifecycleCurrent(lifecycle)) return;
          initialLoaded = true;
          notifyListeners();
          return;
        }
        final headerReady = await headerFuture;
        if (!_isLifecycleCurrent(lifecycle)) return;
        if (!headerReady) {
          initialMetadataError = true;
          initialLoaded = true;
          notifyTranscript();
          return;
        }
        _resolveInitialOpenMode();
        if (isThreadMode) {
          await _loadThreadHistory(lifecycle);
        } else if (shouldAnchorUnread) {
          // A prefetch must never replace the user's unread-boundary open.
          await _loadInitialHistory(lifecycle);
        } else {
          final page =
              await (latestPrefetch ?? _prefetchInitialLatestPage(lifecycle));
          if (!_isLifecycleCurrent(lifecycle)) return;
          if (page != null) {
            await _commitInitialLatestPrefetch(page, lifecycle);
          }
        }
      }
      if (!_isLifecycleCurrent(lifecycle)) return;
      initialLoaded = true;
      notifyListeners();
    }();
  }

  /// Called by ChatView only after the initial transcript has been revealed.
  /// Header enrichment and auxiliary chrome are deliberately outside the
  /// critical history path so they cannot compete with around/latest loading.
  void onInitialContentRevealed() {
    if (_isDisposed || _postOpenWorkStarted) return;
    final lifecycle = _ownedLifecycle();
    if (lifecycle == null || !_isLifecycleCurrent(lifecycle)) return;
    _postOpenWorkStarted = true;
    _postOpenTaskStarts++;
    if (kDebugMode) {
      debugPrint(
        '[chat-open] postOpen start chat=$chatId tasks=$_postOpenTaskStarts',
      );
    }
    bool current() => _isLifecycleCurrent(lifecycle);
    void queue(void Function() work) =>
        TransitionIdleWork.shared.enqueue(work, isCurrent: current);
    queue(() => unawaited(_loadMe(lifecycle)));
    queue(() => unawaited(_completeInitialHistory(lifecycle)));
    queue(() {
      final snapshot = _initialChatSnapshot;
      if (snapshot != null) _startHeaderEnrichment(snapshot);
    });
    queue(() => unawaited(_loadPinnedMessage(lifecycle)));
    queue(() => unawaited(_loadAvailableMessageSenders()));
  }

  Future<void> _completeInitialHistory(_ChatLifecycleToken lifecycle) async {
    if (_initialLatestPageWasLocal) {
      _initialLatestPageWasLocal = false;
      await _refreshInitialLatestPageFromNetwork(lifecycle);
    }
    if (!_isLifecycleCurrent(lifecycle)) return;
    if (initialMessageId == null &&
        messages.length < 12 &&
        _allMessages.isNotEmpty &&
        !shouldAnchorUnread) {
      await loadOlder();
    }
  }

  Future<void>? _targetContextTask;

  /// Every committed target window owns its context loading, independently of
  /// the navigation source and the view's one-time reveal lifecycle.
  Future<void> _warmTargetContext(
    int target,
    _ChatLifecycleToken? lifecycle,
  ) async {
    if (_allMessages.isEmpty) return;
    final windowGeneration = _windowGeneration;
    final wait = Future<void>.delayed;
    const retryDelays = <Duration>[
      Duration.zero,
      Duration(milliseconds: 400),
      Duration(milliseconds: 1200),
    ];

    bool current() =>
        !_isDisposed &&
        windowGeneration == _windowGeneration &&
        (lifecycle == null || _isLifecycleCurrent(lifecycle));
    bool hasOlderContext() =>
        _allMessages.any((message) => message.id < target);
    bool hasNewerContext() =>
        _allMessages.any((message) => message.id > target);

    var olderSatisfied = hasOlderContext() || !_hasOlderHistory;
    var newerSatisfied = hasNewerContext() || !_hasNewerHistory;
    for (
      var attempt = 0;
      attempt < retryDelays.length && !(olderSatisfied && newerSatisfied);
      attempt++
    ) {
      await wait(retryDelays[attempt]);
      if (!current()) return;
      final preserveEdge = attempt < retryDelays.length - 1;
      if (!olderSatisfied && canLoadOlder) {
        final outcome = await _loadOlderPage(
          preserveNoProgressEdge: preserveEdge,
        );
        if (!current() || outcome == ConversationPagingOutcome.cancelled) {
          return;
        }
        olderSatisfied =
            hasOlderContext() ||
            outcome == ConversationPagingOutcome.confirmedEdge;
      }
      if (!newerSatisfied && canLoadNewer) {
        final outcome = await _loadNewerPage(
          preserveNoProgressEdge: preserveEdge,
        );
        if (!current() || outcome == ConversationPagingOutcome.cancelled) {
          return;
        }
        newerSatisfied =
            hasNewerContext() ||
            outcome == ConversationPagingOutcome.confirmedEdge;
      }
    }
  }

  @visibleForTesting
  Future<void> waitForTargetContextForTesting() async {
    await _targetContextTask;
  }

  _ChatLifecycleToken? _ownedLifecycle() {
    final slot = _lifecycleSlot;
    final clientId = _lifecycleClientId;
    if (slot == null || clientId == null) return null;
    return (slot: slot, clientId: clientId, generation: _lifecycleGeneration);
  }

  bool _ownsLifecycle(_ChatLifecycleToken lifecycle) =>
      lifecycle.generation == _lifecycleGeneration &&
      lifecycle.slot == _lifecycleSlot &&
      lifecycle.clientId == _lifecycleClientId;

  bool _isLifecycleCurrent(_ChatLifecycleToken lifecycle) =>
      chatLifecycleContextMatchesForTesting(
        isDisposed: _isDisposed,
        generation: lifecycle.generation,
        currentGeneration: _lifecycleGeneration,
        slot: lifecycle.slot,
        currentSlot: _lifecycleSlot,
        clientId: lifecycle.clientId,
        currentClientId: _lifecycleClientId,
        activeSlot: _client.activeSlot,
        activeClientId: _client.clientId(_client.activeSlot),
      ) &&
      _client.isClientActiveForSlot(lifecycle.slot, lifecycle.clientId);

  /// Publishes one complete optimistic chat-row snapshot.  The list receives
  /// this in addition to TDLib's eventual aggregate updates, so clearing a
  /// visible mention/reaction cannot leave a stale list badge behind.
  OptimisticChatMutation? _commitSharedUnreadState({int? readBoundary}) {
    if (_usesTopicReadScope) return null;
    final values = <String, dynamic>{
      'last_read_inbox_message_id': readBoundary ?? lastReadInboxId,
      'unread_count': unreadCount,
      'unread_mention_count': unreadMentionCount,
      'unread_reaction_count': unreadReactionCount,
      'is_marked_as_unread': isMarkedUnread,
    };
    return ChatStateStore.shared.applyOptimistic(
      chatId,
      ChatStatePatch(values),
      accountSlot: _lifecycleSlot,
    );
  }

  void _startChannelViewsRefresh([_ChatLifecycleToken? lifecycle]) {
    final owner = lifecycle ?? _ownedLifecycle();
    if (_isDisposed ||
        owner == null ||
        !_isLifecycleCurrent(owner) ||
        !isChannel ||
        _channelViewsTimer != null) {
      return;
    }
    _channelViewsTimer = Timer.periodic(_channelViewsReportPeriod, (timer) {
      if (!_isLifecycleCurrent(owner)) {
        timer.cancel();
        if (identical(_channelViewsTimer, timer)) _channelViewsTimer = null;
        return;
      }
      if (channelExposureIsCurrent?.call() != true) return;
      reportChannelMessageViews(_channelVisibleTop, _channelVisibleBottom);
    });
  }

  /// 记录当前可见消息区间（索引，含两端），由 chat_view 在首帧与滚动后更新。
  void updateChannelVisibleRange(int topIndex, int bottomIndex) {
    _channelVisibleTop = topIndex;
    _channelVisibleBottom = bottomIndex;
  }

  /// 上报频道中用户实际看到的消息区间，触发 TDLib 拉取最新浏览数。
  /// 仅频道主会话生效。
  void reportChannelMessageViews(int fromIndex, int toIndex) {
    if (_isDisposed || !isChannel || channelExposureIsCurrent?.call() != true)
      return;
    final lifecycle = _ownedLifecycle();
    if (lifecycle == null || !_isLifecycleCurrent(lifecycle)) return;
    final loaded = messages;
    if (loaded.isEmpty) return;
    final exposed = channelExposureIds?.call().toSet() ?? <int>{};
    final ids = <int>[
      for (final m in loaded)
        if (m.id > 0 && !m.isService && exposed.contains(m.id)) m.id,
    ].take(_channelViewsReportBatch).toList();
    if (ids.isEmpty) return;
    _sendViewReceipt(ids, forceRead: false, clientId: lifecycle.clientId);
  }

  /// Load comments/replies for [messageThreadId] (discussion or in-group thread).
  bool threadHistoryError = false;

  Future<void> retryThreadHistory() async {
    final lifecycle = _ownedLifecycle();
    if (lifecycle == null || !isThreadMode) return;
    await _loadThreadHistory(lifecycle);
    if (_isLifecycleCurrent(lifecycle)) notifyTranscript();
  }

  Future<void> _loadThreadHistory(_ChatLifecycleToken lifecycle) async {
    threadHistoryError = false;
    if (isForum && messageThreadId != null) {
      try {
        await ForumTopicController.shared.ensureTopic(chatId, messageThreadId!);
        if (!_isLifecycleCurrent(lifecycle)) return;
        _refreshTopicReadScope();
        if (draft.isEmpty && replyTo == null && editingMessage == null) {
          _applySessionDraft(notify: false);
        }
        _initialOpenModeResolved = false;
        _resolveInitialOpenMode();
        if (initialMessageId == null && shouldAnchorUnread) {
          await _loadUnreadWindow(activeLastReadInboxId, lifecycle: lifecycle);
          return;
        }
      } catch (error) {
        if (_isLifecycleCurrent(lifecycle)) {
          threadHistoryError = true;
          if (isTransientChatReadError(error)) {
            historyFailure = ConversationHistoryStatus.transientFailure;
          }
        }
        return;
      }
    }
    final threadId = messageThreadId;
    if (threadId == null || threadId == 0) return;
    if (!_isLifecycleCurrent(lifecycle)) return;
    try {
      final response = await _queryThreadHistory(
        fromMessageId: 0,
        offset: 0,
        limit: 100,
        clientId: lifecycle.clientId,
      );
      if (!_isLifecycleCurrent(lifecycle)) return;
      final loaded =
          (response.objects('messages') ?? const <Map<String, dynamic>>[])
              .map(_parseHistoryMessage)
              .whereType<ChatMessage>()
              .toList();
      final visible = loaded;
      _allMessages = [];
      messages = [];
      _rowIdentity.clear();
      _hasOlderHistory = visible.isNotEmpty;
      anchoredHistory = false;
      _merge(visible);
      _scheduleHistoryHydration(visible);
      // 论坛话题线程默认定位到最新：不把话题根消息当滚动目标（根是
      // 服务消息，官方打开话题即最新处）；评论线程保留回退到根的行为。
    } catch (error) {
      if (_isLifecycleCurrent(lifecycle)) threadHistoryError = true;
      if (kDebugMode) {
        debugPrint(
          '[thread-history] failed type=${isForum
              ? "forum"
              : isDirectMessagesTopic
              ? "direct"
              : "comments"} '
          'client=${lifecycle.clientId} scope=${lifecycle.generation} '
          'topic=$threadId cursor=0 code=${error is TdError ? error.code : error.runtimeType}',
        );
      }
    }
  }

  /// Thread history request for the current thread mode: forum topics use the
  /// dedicated getForumTopicHistory endpoint (new TDLib ids: passing the forum
  /// topic id to getMessageThreadHistory returns an empty history), channel
  /// DMs topics use their dedicated endpoint, discussion/in-group threads keep
  /// getMessageThreadHistory.
  Map<String, dynamic> _threadHistoryRequest({
    required int fromMessageId,
    required int offset,
    required int limit,
  }) {
    if (isDirectMessagesTopic) {
      return {
        '@type': 'getDirectMessagesChatTopicHistory',
        'chat_id': chatId,
        'topic_id': messageThreadId,
        'from_message_id': fromMessageId,
        'offset': offset,
        'limit': limit,
      };
    }
    if (isForum) {
      return {
        '@type': 'getForumTopicHistory',
        'chat_id': chatId,
        'forum_topic_id': messageThreadId,
        'from_message_id': fromMessageId,
        'offset': offset,
        'limit': limit,
      };
    }
    return {
      '@type': 'getMessageThreadHistory',
      'chat_id': chatId,
      'message_id': messageThreadId,
      'from_message_id': fromMessageId,
      'offset': offset,
      'limit': limit,
    };
  }

  /// Empty results are valid; never query a different topic type as fallback.
  Future<Map<String, dynamic>> _queryThreadHistory({
    required int fromMessageId,
    required int offset,
    required int limit,
    int? clientId,
  }) async {
    Future<Map<String, dynamic>> query(Map<String, dynamic> request) =>
        clientId == null ? _query(request) : _queryTo(request, clientId);
    final primary = _threadHistoryRequest(
      fromMessageId: fromMessageId,
      offset: offset,
      limit: limit,
    );
    // An empty page is valid. Never reinterpret a forum id as a discussion id.
    return query(primary);
  }

  /// 消息对象中的线程标识：新 TDLib 用 `topic_id`（messageTopicThread /
  /// messageTopicForum / messageTopicDirectMessages），旧版本用
  /// `message_thread_id`；统一取回用于线程过滤。
  int? _rawMessageThreadId(Map<String, dynamic> raw) {
    final legacy = raw.int64('message_thread_id');
    if (legacy != null && legacy != 0) return legacy;
    final topic = raw.obj('topic_id');
    switch (topic?.type) {
      case 'messageTopicThread':
        return topic?.int64('message_thread_id');
      case 'messageTopicForum':
        return topic?.int64('forum_topic_id');
      case 'messageTopicDirectMessages':
        return topic?.int64('direct_messages_chat_topic_id');
      default:
        return null;
    }
  }

  Future<void> _loadMe(_ChatLifecycleToken lifecycle) async {
    if (!_isLifecycleCurrent(lifecycle)) return;
    try {
      final me = await _queryTo({'@type': 'getMe'}, lifecycle.clientId);
      if (!_isLifecycleCurrent(lifecycle)) return;
      meId = me.int64('id');
      final id = _forceReply?.message.id ?? keyboardMessageId;
      if (id != null && _wasDismissed(id, messageThreadId ?? 0)) {
        _dismissedMarkupId = id;
        _clearMarkupSource();
        _publishComposer();
      }
      final name = TDParse.userName(me);
      if (name.isNotEmpty) meName = name;
      mePhoto = TDParse.smallPhoto(me.obj('profile_photo'));
      notifyListeners();
    } catch (_) {}
  }

  Future<void> _loadAvailableMessageSenders() async {
    final owner = _ownedLifecycle();
    if (owner == null || !_isLifecycleCurrent(owner)) return;
    try {
      final res = await _queryHeader(owner, {
        '@type': 'getChatAvailableMessageSenders',
        'chat_id': chatId,
      });
      final raw = res.objects('senders') ?? const <Map<String, dynamic>>[];
      final loaded = <MessageSenderOption>[];
      for (final item in raw) {
        final sender = item.obj('sender');
        if (sender == null) continue;
        final option = await _messageSenderOption(
          sender,
          item.boolean('needs_premium') ?? false,
        );
        if (!_isLifecycleCurrent(owner)) return;
        if (option != null) loaded.add(option);
      }
      availableMessageSenders = loaded;

      // Prefer the chat's current message_sender_id (authoritative), then the
      // previously selected option, then the first available sender.
      Map<String, dynamic>? chatSender;
      try {
        final chat = await _queryHeader(owner, {
          '@type': 'getChat',
          'chat_id': chatId,
        });
        chatSender = chat.obj('message_sender_id');
      } catch (_) {}
      if (!_isLifecycleCurrent(owner)) return;

      MessageSenderOption? match(Map<String, dynamic>? sender) {
        if (sender == null) return null;
        for (final option in loaded) {
          if (option.sameSender(sender)) return option;
        }
        return null;
      }

      selectedMessageSender =
          match(chatSender) ??
          match(selectedMessageSender?.sender) ??
          (loaded.isNotEmpty ? loaded.first : null);
      notifyListeners();
    } catch (_) {}
  }

  /// Clean MessageSender payload for setChatMessageSender (avoids leaking
  /// extra fields from the getChatAvailableMessageSenders response).
  Map<String, dynamic> _messageSenderIdPayload(MessageSenderOption option) {
    return switch (option.sender.type) {
      'messageSenderUser' => {
        '@type': 'messageSenderUser',
        'user_id': option.id,
      },
      'messageSenderChat' => {
        '@type': 'messageSenderChat',
        'chat_id': option.id,
      },
      _ => Map<String, dynamic>.from(option.sender),
    };
  }

  Future<MessageSenderOption?> _messageSenderOption(
    Map<String, dynamic> sender,
    bool needsPremium,
  ) async {
    switch (sender.type) {
      case 'messageSenderUser':
        final userId = sender.int64('user_id');
        if (userId == null) return null;
        if (peerUserId == userId || userId > 0) {
          try {
            final user = await _query({'@type': 'getUser', 'user_id': userId});
            final name = TDParse.userName(user);
            return MessageSenderOption(
              sender: sender,
              id: userId,
              title: name.isEmpty ? meName : name,
              photo: TDParse.smallPhoto(user.obj('profile_photo')),
              needsPremium: needsPremium,
            );
          } catch (_) {}
        }
        return MessageSenderOption(
          sender: sender,
          id: userId,
          title: meName,
          photo: mePhoto,
          needsPremium: needsPremium,
        );
      case 'messageSenderChat':
        final senderChatId = sender.int64('chat_id');
        if (senderChatId == null) return null;
        try {
          final chat = await _query({
            '@type': 'getChat',
            'chat_id': senderChatId,
          });
          return MessageSenderOption(
            sender: sender,
            id: senderChatId,
            title: chat.str('title') ?? AppStrings.t(AppStringKeys.tabChannels),
            photo: TDParse.smallPhoto(chat.obj('photo')),
            needsPremium: needsPremium,
          );
        } catch (_) {
          return MessageSenderOption(
            sender: sender,
            id: senderChatId,
            title: AppStrings.t(AppStringKeys.tabChannels),
            needsPremium: needsPremium,
          );
        }
    }
    return null;
  }

  /// Selects who to send as in this chat.
  ///
  /// Returns `null` on success, or an error message when rejected.
  ///
  /// TDLib applies send-as optimistically and does **not** roll back when the
  /// server rejects (e.g. Premium). We must restore the previous sender so
  /// later sends do not fail with a stale identity.
  Future<String?> selectMessageSender(MessageSenderOption option) async {
    final owner = _ownedLifecycle();
    if (owner == null || !_isLifecycleCurrent(owner)) {
      return AppStrings.t(AppStringKeys.chatInitialRequestRetry);
    }
    if (selectedMessageSender?.sameSender(option.sender) == true) {
      return null;
    }
    final previous = selectedMessageSender;
    final rollback =
        previous ??
        availableMessageSenders
            .where((value) => value.sender.type == 'messageSenderUser')
            .firstOrNull ??
        availableMessageSenders.firstOrNull;
    selectedMessageSender = option;
    notifyListeners();
    try {
      await _queryTo({
        '@type': 'setChatMessageSender',
        'chat_id': chatId,
        'message_sender_id': _messageSenderIdPayload(option),
      }, owner.clientId);
      return null;
    } catch (error) {
      if (_isLifecycleCurrent(owner) &&
          identical(selectedMessageSender, option)) {
        selectedMessageSender = previous;
        notifyListeners();
        await _rollbackMessageSender(rollback, owner.clientId);
      }
      if (error is TdError && error.message.trim().isNotEmpty) {
        return error.message.trim();
      }
      return AppStrings.t(AppStringKeys.premiumFeatureServerDenied);
    }
  }

  Future<void> _rollbackMessageSender(
    MessageSenderOption? rollback,
    int clientId,
  ) async {
    if (rollback == null) return;
    try {
      await _queryTo({
        '@type': 'setChatMessageSender',
        'chat_id': chatId,
        'message_sender_id': _messageSenderIdPayload(rollback),
      }, clientId);
    } catch (error) {
      debugPrint('rollback message sender failed: $error');
    }
  }

  void onDisappear() {
    unawaited(prepareDisappear());
  }

  /// Flush draft to TDLib (awaited), then close the chat. Prefer this over
  /// [onDisappear] when the widget is being disposed so the last keystrokes
  /// cannot race the next chat's getChat.
  Future<void> prepareDisappear() =>
      _prepareDisappearFuture ??= _prepareDisappearOnce();

  Future<void> _prepareDisappearOnce() async {
    final lifecycle = _ownedLifecycle();
    final slot = lifecycle?.slot ?? _client.activeSlot;
    final clientId = lifecycle?.clientId ?? _client.clientId(slot);
    _channelViewsTimer?.cancel();
    _channelViewsTimer = null;
    // Always mirror into the session cache first so a reopen that races the
    // TDLib round-trip still restores text.
    _mirrorDraftToSession();
    // Enqueue a fire-and-forget write immediately, then await a confirming
    // query so closeChat cannot overtake the draft on the TDLib queue.
    await _flushPendingDraftSave(awaitRemote: true, clientId: clientId);
    if (lifecycle != null && !_ownsLifecycle(lifecycle)) return;
    final sub = _sub;
    _sub = null;
    if (sub != null) await sub.cancel();
    ForumTopicController.shared.removeListener(_handleSharedTopicState);
    final entitySub = _entitySub;
    _entitySub = null;
    if (entitySub != null) await entitySub.cancel();
    final chatStateSub = _chatStateSub;
    _chatStateSub = null;
    if (chatStateSub != null) await chatStateSub.cancel();
    if (lifecycle != null && !_ownsLifecycle(lifecycle)) return;
    KeywordBlocker.shared.removeListener(_applyKeywordFilter);
    if (clientId == null || clientId == 0) return;
    try {
      await _queryTo({'@type': 'closeChat', 'chat_id': chatId}, clientId);
    } catch (_) {
      // The captured client may no longer be active, but cleanup must never be
      // redirected to whichever account became active during the awaits.
      _client.sendTo({'@type': 'closeChat', 'chat_id': chatId}, clientId);
    }
  }

  int get _draftMessageThreadId => messageThreadId ?? 0;

  void _mirrorDraftToSession({int serverDate = 0}) {
    if (editingMessage != null && _draftBeforeEdit != null) {
      _draftStore.put(
        chatId,
        _draftMessageThreadId,
        text: _draftFormattedTextBeforeEdit ?? _draftBeforeEdit!,
        serverDate: serverDate,
        entities: _draftFormattedEntitiesBeforeEdit ?? const [],
      );
      return;
    }
    final text = _draftFormattedText;
    final entities = [
      ..._draftFormattedEntities,
      ..._mentionEntitiesFor(text, _draftFormattedEntities),
    ];
    final reply = replyTo;
    _draftStore.put(
      chatId,
      _draftMessageThreadId,
      text: text,
      replyMessageId: reply?.id,
      replySender: reply?.senderName,
      replyPreview: (reply?.text.trim().isNotEmpty ?? false)
          ? reply!.text
          : reply?.editableComposerText,
      serverDate: serverDate,
      entities: entities,
      mentions: [
        for (final m in _draftMentions)
          DraftSessionMention(text: m.text, userId: m.userId),
      ],
    );
  }

  /// Public hook for [ChatView.dispose] to stash the draft before async flush.
  DraftSessionStore get _draftStore => DraftSessionStore.forScope(
    _lifecycleClientId ?? _client.requestClientId,
    isDirectMessagesTopic
        ? 'direct'
        : isForum
        ? 'forum'
        : isThreadMode
        ? 'comments'
        : 'chat',
  );

  void mirrorDraftForLeave() => _mirrorDraftToSession();

  /// Apply a session-cache draft into the composer (used on open before/after
  /// getChat so leave→reopen within the same process never shows an empty box).
  void _applySessionDraft({bool notify = true}) {
    final cached = _draftStore.get(chatId, _draftMessageThreadId);
    if (cached == null || cached.isEmpty) return;
    draft = cached.text;
    _draftFormattedText = cached.text;
    _draftFormattedEntities = List<Map<String, dynamic>>.from(cached.entities);
    _draftMentions
      ..clear()
      ..addAll([
        for (final m in cached.mentions)
          _DraftMention(text: m.text, userId: m.userId),
      ]);
    _lastSavedDraftText = cached.text;
    _lastSavedDraftReplyId = cached.replyMessageId;
    if (!cached.hasReply) {
      replyTo = null;
    } else if (replyTo?.id != cached.replyMessageId) {
      final preview = (cached.replyPreview ?? '').trim();
      replyTo = ChatMessage(
        id: cached.replyMessageId!,
        chatId: chatId,
        isOutgoing: false,
        date: 0,
        text: preview,
        senderName: cached.replySender,
      );
      // Prefer a richer local/history copy when available.
      unawaited(_restoreDraftReply(cached.replyMessageId!));
    }
    if (notify) notifyListeners();
  }

  @override
  void dispose() {
    _isDisposed = true;
    replyQuoteUpdates.dispose();
    messageMetadataUpdates.dispose();
    serviceMessages.dispose();
    MemoryBudgetController.shared.removeListener(_onMemoryBudgetChanged);
    _historyHydrationGeneration++;
    _hydrationQueue.clear();
    _hydrationQueuedIds.clear();
    _replyHydrationAttempts.clear();
    _replyHydrationInFlight.clear();
    _replyHydrationRetryScheduled.clear();
    _replyMessageCache.clear();
    _replyMessageLoads.clear();
    _replySenderLoads.clear();
    _pendingOutgoingReplies.clear();
    _sendingIdByTemporaryMessageId.clear();
    _replyHydrationRefillScheduled = false;
    translationController?.removeListener(_onAutoTranslatePrefsChanged);
    autoTranslateStore?.removeListener(_onAutoTranslatePrefsChanged);
    KeywordBlocker.shared.removeListener(_applyKeywordFilter);
    _sub?.cancel();
    _chatStateSub?.cancel();
    _entitySub?.cancel();
    ForumTopicController.shared.removeListener(_handleSharedTopicState);
    _typingTimer?.cancel();
    _draftSaveTimer?.cancel();
    _senderPatchTimer?.cancel();
    _historyPagingCooldownTimer?.cancel();
    _channelViewsTimer?.cancel();
    _channelViewsTimer = null;
    composerListenable.dispose();
    chromeListenable.dispose();
    appearanceListenable.dispose();
    outgoingThemeMotion.dispose();
    historyState.dispose();
    transcriptListenable.dispose();
    super.dispose();
  }

  /// Tell TDLib the user is typing (drives the peer's typing indicator).
  void sendTyping() {
    final owner = _ownedLifecycle();
    if (owner == null || !_isLifecycleCurrent(owner)) return;
    unawaited(
      TdReports.shared.send(owner.clientId, {
        '@type': 'sendChatAction',
        'chat_id': chatId,
        if (messageTopic != null) 'topic_id': messageTopic,
        'action': {'@type': 'chatActionTyping'},
      }),
    );
  }

  // MARK: - Sending

  void setDraft(
    String value, {
    String? formattedText,
    List<Map<String, dynamic>> entities = const [],
  }) {
    _draftMutationGeneration++;
    _draftWritePendingGeneration = _draftMutationGeneration;
    draft = value;
    _draftFormattedText = formattedText ?? value;
    _draftFormattedEntities = entities;
    _draftMentions.removeWhere((m) => !draft.contains(m.text));
    // Editing uses the composer as a local buffer; never overwrite the real
    // TDLib draft with the in-progress edit text.
    if (editingMessage != null) {
      _draftWritePendingGeneration = null;
      return;
    }
    _mirrorDraftToSession();
    _scheduleDraftSave();
  }

  /// Fills the composer with `@botUsername query` and notifies so the input
  /// bar enters inline-query mode (Switch Inline / via @bot tap).
  void startInlineQuery({required String botUsername, String query = ''}) {
    final name = botUsername.trim().replaceFirst(RegExp(r'^@'), '');
    if (name.isEmpty) return;
    final q = query.trimLeft();
    final text = q.isEmpty ? '@$name ' : '@$name $q';
    _draftMutationGeneration++;
    draft = text;
    _draftFormattedText = text;
    _draftFormattedEntities = const [];
    _draftMentions.clear();
    _scheduleDraftSave();
    notifyListeners();
  }

  /// Writes an inline-query draft into another chat (for Switch Inline that
  /// targets a different conversation). The target chat loads it via getChat.
  static Future<void> writeInlineDraftToChat({
    required int chatId,
    required String botUsername,
    String query = '',
    int messageThreadId = 0,
  }) async {
    final name = botUsername.trim().replaceFirst(RegExp(r'^@'), '');
    if (name.isEmpty) return;
    final q = query.trimLeft();
    final text = q.isEmpty ? '@$name ' : '@$name $q';
    final topicId = TDParse.draftTopicId(messageThreadId);
    await TdClient.shared.query({
      '@type': 'setChatDraftMessage',
      'chat_id': chatId,
      if (topicId != null) 'topic_id': topicId,
      'draft_message': TDParse.draftMessagePayload(text: text),
    });
  }

  Map<String, dynamic> _setChatDraftRequest(
    Map<String, dynamic>? draftMessage,
  ) {
    final topicId = messageTopic;
    return {
      '@type': 'setChatDraftMessage',
      'chat_id': chatId,
      if (topicId != null) 'topic_id': topicId,
      'draft_message': draftMessage,
    };
  }

  DraftRemoteWriteScope _draftRemoteWriteScope(int clientId) => (
    clientId: clientId,
    chatId: chatId,
    messageThreadId: _draftMessageThreadId,
    directMessages: isDirectMessagesTopic,
  );

  Future<T> _enqueueRemoteDraftWrite<T>(
    int clientId,
    Future<T> Function() operation,
  ) => DraftRemoteWriteCoordinator.shared.enqueue(
    _draftRemoteWriteScope(clientId),
    operation,
  );

  void _scheduleDraftSave() {
    if (editingMessage != null) return;
    final lifecycle = _ownedLifecycle();
    final draftGeneration = _draftMutationGeneration;
    _draftSaveTimer?.cancel();
    _draftSaveTimer = Timer(const Duration(milliseconds: 750), () {
      _draftSaveTimer = null;
      _drainRemoteDraft();
      if (lifecycle != null && !_isLifecycleCurrent(lifecycle)) return;
      unawaited(
        _saveDraftNow(
          clientId: lifecycle?.clientId,
          expectedGeneration: draftGeneration,
          awaitRemote: true,
        ),
      );
    });
  }

  /// Flush pending draft to TDLib. Always writes (not only when the debounce
  /// timer is still alive) so leaving a chat cannot drop the last keystrokes
  /// or a reply-only draft.
  Future<void> _flushPendingDraftSave({
    bool awaitRemote = false,
    int? clientId,
  }) async {
    _draftSaveTimer?.cancel();
    _draftSaveTimer = null;
    // Leaving while editing: persist the real unsent draft, not the edit buffer.
    if (editingMessage != null) {
      editingMessage = null;
      if (_draftBeforeEdit != null) {
        draft = _draftBeforeEdit!;
        _draftFormattedText =
            _draftFormattedTextBeforeEdit ?? _draftBeforeEdit!;
        _draftFormattedEntities = _draftFormattedEntitiesBeforeEdit ?? const [];
      } else {
        draft = '';
        _draftFormattedText = '';
        _draftFormattedEntities = const [];
        _draftMentions.clear();
      }
      _draftBeforeEdit = null;
      _draftFormattedTextBeforeEdit = null;
      _draftFormattedEntitiesBeforeEdit = null;
    }
    await _saveDraftNow(awaitRemote: awaitRemote, clientId: clientId);
  }

  void _clearDraft({bool syncRemote = true}) {
    _draftMutationGeneration++;
    _draftWritePendingGeneration = null;
    _pendingRemoteDraft = null;
    draft = '';
    _draftFormattedText = '';
    _draftFormattedEntities = const [];
    _draftMentions.clear();
    _draftSaveTimer?.cancel();
    _draftSaveTimer = null;
    if (syncRemote) {
      final revision = _draftStore.markSent(chatId, _draftMessageThreadId);
      _forceClearRemoteDraft(revision: revision);
    } else {
      _draftStore.clear(chatId, _draftMessageThreadId);
    }
  }

  void _forceClearRemoteDraft({required int revision}) {
    _lastSavedDraftText = '';
    _lastSavedDraftReplyId = null;
    if (!isThreadMode) {
      ChatStateStore.shared.applyOptimistic(
        chatId,
        const ChatStatePatch({'draft_message': null}),
        accountSlot: _lifecycleSlot,
      );
    }
    final clientId = _ownedLifecycle()?.clientId ?? _client.requestClientId;
    final request = _setChatDraftRequest(null);
    final scope = _draftRemoteWriteScope(clientId);
    final store = _draftStore;
    _clearRemoteDraftInScope(scope, request, store, revision);
  }

  void _clearRemoteDraftInScope(
    DraftRemoteWriteScope scope,
    Map<String, dynamic> request,
    DraftSessionStore store,
    int revision,
  ) {
    unawaited(
      DraftRemoteWriteCoordinator.shared.clearWithRetry(scope, () async {
        await _queryTo(request, scope.clientId);
      }, () => store.revision(scope.chatId, scope.messageThreadId) == revision),
    );
  }

  /// Clears text transferred into an attachment caption, but only if the
  /// composer wasn't changed while the media preview was open.
  void clearDraftIfUnchanged(
    String transferredDraft, {
    bool syncRemote = true,
  }) {
    if (draft != transferredDraft) return;
    _clearDraft(syncRemote: syncRemote);
    notifyListeners();
  }

  Future<void> _saveDraftNow({
    bool awaitRemote = false,
    int? clientId,
    int? expectedGeneration,
  }) async {
    if (expectedGeneration != null &&
        expectedGeneration != _draftMutationGeneration) {
      return;
    }
    final writeGeneration = _draftMutationGeneration;
    if (editingMessage != null) return;
    final text = _draftFormattedText;
    final trimmed = text.trim();
    final replyId = replyTo?.id;
    final writeClientId =
        clientId ?? _ownedLifecycle()?.clientId ?? _client.requestClientId;
    Future<bool> submit(Map<String, dynamic> request) {
      return _enqueueRemoteDraftWrite(writeClientId, () async {
        if (writeGeneration != _draftMutationGeneration) return false;
        await _queryTo(request, writeClientId);
        return true;
      });
    }

    void submitInBackground(
      Map<String, dynamic> request, {
      required String failureLabel,
    }) {
      unawaited(
        submit(request).then<void>(
          (applied) {
            if (applied) _acknowledgeDraftWrite(writeGeneration);
          },
          onError: (Object error, StackTrace stackTrace) {
            debugPrint('$failureLabel: $error');
            _releaseFailedDraftWrite(writeGeneration);
          },
        ),
      );
    }

    _mirrorDraftToSession();
    if (trimmed.isEmpty && replyId == null) {
      if (_lastSavedDraftText == '' &&
          _lastSavedDraftReplyId == null &&
          _draftWritePendingGeneration == null)
        return;
      _lastSavedDraftText = '';
      _lastSavedDraftReplyId = null;
      final clearReq = _setChatDraftRequest(null);
      if (!isThreadMode) {
        ChatStateStore.shared.applyOptimistic(
          chatId,
          const ChatStatePatch({'draft_message': null}),
          accountSlot: _lifecycleSlot,
        );
      }
      if (!awaitRemote) {
        submitInBackground(clearReq, failureLabel: 'clearChatDraft failed');
      }
      if (awaitRemote) {
        try {
          if (await submit(clearReq)) {
            _acknowledgeDraftWrite(writeGeneration);
          }
        } catch (e) {
          debugPrint('clearChatDraft failed: $e');
          final revision = _draftStore.acknowledgeRemoteClear(
            chatId,
            _draftMessageThreadId,
          );
          _clearRemoteDraftInScope(
            _draftRemoteWriteScope(writeClientId),
            clearReq,
            _draftStore,
            revision,
          );
          _releaseFailedDraftWrite(writeGeneration);
        }
      }
      return;
    }

    // Drafts keep formatting entities, but skip mention-name entities — those
    // are frequently rejected and used to drop the whole setChatDraftMessage
    // (leaving reply_to with empty text under the new content schema).
    final allEntities = List<Map<String, dynamic>>.from(
      _draftFormattedEntities,
    );
    if (_lastSavedDraftText == text &&
        _lastSavedDraftReplyId == replyId &&
        allEntities.isEmpty &&
        !awaitRemote) {
      // Skip redundant debounce writes; leave-flush always confirms with TDLib.
      return;
    }
    _lastSavedDraftText = text;
    _lastSavedDraftReplyId = replyId;
    final draftMessage = TDParse.draftMessagePayload(
      text: text,
      entities: allEntities,
      replyMessageId: replyId,
    );
    _mirrorDraftToSession(serverDate: draftMessage.integer('date') ?? 0);
    final req = _setChatDraftRequest(draftMessage);
    if (!isThreadMode) {
      ChatStateStore.shared.applyOptimistic(
        chatId,
        ChatStatePatch({'draft_message': draftMessage}),
        accountSlot: _lifecycleSlot,
      );
    }
    if (!awaitRemote) {
      submitInBackground(req, failureLabel: 'setChatDraftMessage failed');
    }
    if (awaitRemote) {
      try {
        if (await submit(req)) {
          _acknowledgeDraftWrite(writeGeneration);
        }
      } catch (e) {
        debugPrint('setChatDraftMessage failed: $e');
        // Retry without entities but always keep reply_to + plain text.
        if (allEntities.isNotEmpty) {
          if (writeGeneration != _draftMutationGeneration ||
              text != _draftFormattedText) {
            return;
          }
          final plain = _setChatDraftRequest(
            TDParse.draftMessagePayload(text: text, replyMessageId: replyId),
          );
          try {
            if (await submit(plain)) {
              _acknowledgeDraftWrite(writeGeneration);
            }
          } catch (e2) {
            debugPrint('setChatDraftMessage plain retry failed: $e2');
            _releaseFailedDraftWrite(writeGeneration);
          }
        } else {
          _releaseFailedDraftWrite(writeGeneration);
        }
      }
    }
  }

  @visibleForTesting
  void applyRemoteDraftForTesting(
    Map<String, dynamic>? value, {
    bool authoritative = true,
  }) => _applyRemoteDraft(value, authoritative: authoritative);

  void _applyRemoteDraft(
    Map<String, dynamic>? remoteDraft, {
    bool force = false,
    bool authoritative = false,
    bool notify = true,
    bool confirmRemoteClear = false,
  }) {
    final remoteText = TDParse.draftComposerText(remoteDraft);
    final remoteReplyId = _draftReplyMessageId(remoteDraft);
    final remoteDate = remoteDraft?.integer('date') ?? 0;
    final remoteEmpty = remoteText.trim().isEmpty && remoteReplyId == null;
    if (!force &&
        (_composerIsComposing ||
            _draftWritePendingGeneration != null ||
            (_draftSaveTimer?.isActive ?? false))) {
      final localDivergedFromRemote =
          _lastObservedRemoteDraftDate <= 0 ||
          _draftFormattedText != _lastObservedRemoteDraftText ||
          replyTo?.id != _lastObservedRemoteDraftReplyId;
      if (remoteEmpty && authoritative && localDivergedFromRemote) {
        _traceDraftSync(
          'remote_clear_rejected',
          reason: 'newer_local_revision',
          remoteDate: remoteDate,
        );
        return;
      }
      final previous = _pendingRemoteDraft;
      // Once a clear is waiting behind a local write, an older non-empty
      // update must not replace it. TDLib explicitly allows stale draft
      // updates for an opened chat.
      if (previous != null &&
          TDParse.draftComposerText(previous.value).trim().isEmpty &&
          _draftReplyMessageId(previous.value) == null &&
          !remoteEmpty &&
          remoteDate > 0 &&
          remoteDate <= _lastObservedRemoteDraftDate) {
        return;
      }
      if (!remoteEmpty && remoteDate > _lastObservedRemoteDraftDate) {
        _lastObservedRemoteDraftDate = remoteDate;
        _lastObservedRemoteDraftText = remoteText;
        _lastObservedRemoteDraftReplyId = remoteReplyId;
      }
      _pendingRemoteDraft = (
        value: remoteDraft,
        authoritative: authoritative,
        generation: _draftMutationGeneration,
        confirmClear:
            remoteEmpty &&
            (_draftWritePendingGeneration != null ||
                (_draftSaveTimer?.isActive ?? false)),
      );
      _traceDraftSync(
        remoteEmpty ? 'remote_clear_deferred' : 'remote_draft_deferred',
        reason: _composerIsComposing ? 'composing' : 'local_write_pending',
        remoteDate: remoteDate,
      );
      return;
    }
    // While editing, ignore remote draft pushes so the edit buffer stays intact.
    if (!force && editingMessage != null) return;
    final text = remoteText;
    final replyId = remoteReplyId;
    final cached = _draftStore.get(chatId, _draftMessageThreadId);

    if (remoteEmpty) {
      if (!authoritative && cached != null && !cached.isEmpty) {
        _applySessionDraft(notify: notify);
        return;
      }
      final revision = _draftStore.acknowledgeRemoteClear(
        chatId,
        _draftMessageThreadId,
      );
      _draftMutationGeneration++;
      _draftWritePendingGeneration = null;
      _draftSaveTimer?.cancel();
      _draftSaveTimer = null;
      draft = '';
      _draftFormattedText = '';
      _draftFormattedEntities = const [];
      _draftMentions.clear();
      _lastSavedDraftText = '';
      _lastSavedDraftReplyId = null;
      replyTo = null;
      _draftStore.clearEntry(chatId, _draftMessageThreadId);
      if (confirmRemoteClear) {
        final clientId = _ownedLifecycle()?.clientId ?? _client.requestClientId;
        _clearRemoteDraftInScope(
          _draftRemoteWriteScope(clientId),
          _setChatDraftRequest(null),
          _draftStore,
          revision,
        );
      }
      _traceDraftSync(
        'remote_clear_applied',
        reason: confirmRemoteClear ? 'confirmation_queued' : 'authoritative',
        remoteDate: remoteDate,
      );
      if (notify) notifyListeners();
      return;
    }

    if (_draftStore.shouldRejectRemoteNonEmpty(
      chatId,
      _draftMessageThreadId,
      text: text,
      replyMessageId: replyId,
      remoteDate: remoteDate,
    )) {
      _traceDraftSync(
        'remote_draft_rejected',
        reason: 'cleared_version',
        remoteDate: remoteDate,
      );
      return;
    }

    if (remoteDate > _lastObservedRemoteDraftDate) {
      _lastObservedRemoteDraftDate = remoteDate;
    }
    _lastObservedRemoteDraftText = text;
    _lastObservedRemoteDraftReplyId = replyId;

    // Prefer in-process session when remote is a partial/stale write:
    // - reply survived but text was dropped (legacy input_message_text ignored)
    // - session still has a reply that remote lost
    if (!authoritative && cached != null && !cached.isEmpty) {
      final sessionHasText = cached.text.trim().isNotEmpty;
      final remoteTextEmpty = text.trim().isEmpty;
      if (sessionHasText && remoteTextEmpty) {
        _applySessionDraft(notify: notify);
        return;
      }
      if (cached.hasReply && replyId == null) {
        _applySessionDraft(notify: notify);
        return;
      }
    }

    if (!force &&
        text == _lastSavedDraftText &&
        replyId == _lastSavedDraftReplyId) {
      return;
    }
    draft = text;
    _draftFormattedText = text;
    _draftFormattedEntities = const [];
    _draftMentions.clear();
    _lastSavedDraftText = text;
    _lastSavedDraftReplyId = replyId;
    final replySender = replyTo?.id == replyId ? replyTo?.senderName : null;
    final replyPreview = replyTo?.id == replyId ? replyTo?.text : null;
    _draftStore.put(
      chatId,
      _draftMessageThreadId,
      text: text,
      replyMessageId: replyId,
      serverDate: remoteDate,
      replySender: cached?.replyMessageId == replyId
          ? (cached?.replySender ?? replySender)
          : replySender,
      replyPreview: cached?.replyMessageId == replyId
          ? (cached?.replyPreview ?? replyPreview)
          : replyPreview,
      mentions: cached?.replyMessageId == replyId
          ? (cached?.mentions ?? const [])
          : const [],
    );
    if (replyId == null) {
      replyTo = null;
    } else {
      if (replyTo?.id != replyId) {
        replyTo = ChatMessage(
          id: replyId,
          chatId: chatId,
          isOutgoing: false,
          date: 0,
          text: cached?.replyMessageId == replyId
              ? (cached?.replyPreview ?? '')
              : '',
          senderName: cached?.replyMessageId == replyId
              ? cached?.replySender
              : null,
        );
      }
      // Always resolve a richer local/history copy (stub → full message).
      unawaited(_restoreDraftReply(replyId));
    }
    if (notify) notifyListeners();
  }

  int? _draftReplyMessageId(Map<String, dynamic>? remoteDraft) {
    final reply = remoteDraft?.obj('reply_to');
    if (reply == null) return null;
    return reply.int64('message_id') ?? reply.integer('message_id');
  }

  Future<void> _restoreDraftReply(int messageId) async {
    final owner = _ownedLifecycle();
    // Instant path: message already in the open transcript.
    for (final m in _allMessages) {
      if (m.id == messageId) {
        if (_isDisposed) return;
        if (replyTo?.id != messageId) {
          return;
        }
        replyTo = m;
        _mirrorDraftToSession();
        notifyListeners();
        return;
      }
    }
    try {
      final raw = await _query({
        '@type': 'getMessage',
        'chat_id': chatId,
        'message_id': messageId,
      });
      if (_isDisposed) return;
      if (owner != null && !_isLifecycleCurrent(owner)) return;
      final msg = TDParse.message(raw);
      if (msg == null) return;
      if (replyTo?.id != messageId) {
        return;
      }
      replyTo = msg;
      _mirrorDraftToSession();
      notifyListeners();
    } catch (_) {}
  }

  /// Appends an "@name " mention to the composer (long-press an avatar), backed
  /// by a user-id entity so Telegram doesn't resolve the text as a public user.
  void insertMention(ChatMessage message) {
    final name = message.senderName?.trim() ?? '';
    final userId = message.senderId;
    if (name.isEmpty || userId == null || userId <= 0) return;
    _insertMention(name, userId);
  }

  /// Registers a mention entity without changing [draft] text (composer already
  /// replaced the `@query` range locally).
  void registerDraftMention(String name, int userId) {
    final mention = '@$name';
    if (userId <= 0 || name.trim().isEmpty) return;
    if (_draftMentions.any((m) => m.text == mention && m.userId == userId)) {
      return;
    }
    _draftMentions.add(_DraftMention(text: mention, userId: userId));
    _scheduleDraftSave();
  }

  /// Replaces `[start, end)` in the draft with `@name ` and registers the entity.
  void insertMentionAt(
    String name,
    int userId, {
    required int start,
    required int end,
  }) {
    final trimmed = name.trim();
    if (trimmed.isEmpty || userId <= 0) return;
    final mention = '@$trimmed';
    final safeStart = start.clamp(0, draft.length);
    final safeEnd = end.clamp(safeStart, draft.length);
    final before = draft.substring(0, safeStart);
    final after = draft.substring(safeEnd);
    final needsSpace = after.isEmpty || !after.startsWith(' ');
    draft = '$before$mention${needsSpace ? ' ' : ''}$after';
    _draftFormattedText = draft;
    _draftFormattedEntities = const [];
    if (!_draftMentions.any((m) => m.text == mention && m.userId == userId)) {
      _draftMentions.add(_DraftMention(text: mention, userId: userId));
    }
    _scheduleDraftSave();
    notifyListeners();
  }

  void _insertMention(String name, int userId) {
    final mention = '@$name';
    if (_draftMentions.any((m) => m.text == mention && m.userId == userId)) {
      return;
    }
    final sep = (draft.isEmpty || draft.endsWith(' ')) ? '' : ' ';
    draft = '$draft$sep$mention ';
    _draftFormattedText = draft;
    _draftFormattedEntities = const [];
    _draftMentions.add(_DraftMention(text: mention, userId: userId));
    _scheduleDraftSave();
    notifyListeners();
  }

  void send() {
    if (!canSendBasicMessages) return;
    final trimmed = draft.trim();
    if (trimmed.isEmpty) return;
    final request = <String, dynamic>{
      '@type': 'sendMessage',
      'chat_id': chatId,
      'input_message_content': buildComposerInputMessageText(
        text: trimmed,
        entities: _entitiesWithTdDetection(trimmed, const []),
      ),
    };
    final outgoing = _outgoingSend(request);
    _clearDraft();
    _dispatchOutgoing(outgoing);
    notifyChrome();
  }

  Future<bool> sendBotStart() async {
    if (!showBotStart || _isDisposed) return false;
    final owner = _ownedLifecycle();
    if (owner != null && !_isLifecycleCurrent(owner)) return false;
    botStartSent = true;
    notifyListeners();
    try {
      await submitBotCommand('/start');
      return true;
    } catch (_) {
      if (!_isDisposed && (owner == null || _isLifecycleCurrent(owner))) {
        botStartSent = false;
        notifyListeners();
      }
      return false;
    }
  }

  void _sendText(String text) {
    if (!canSendBasicMessages) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    final context = _snapshotOutgoingSendContext(includeReply: false);
    final request = context.attach({
      '@type': 'sendMessage',
      'chat_id': chatId,
      'input_message_content': buildComposerInputMessageText(
        text: trimmed,
        entities: _entitiesWithTdDetection(trimmed, const []),
      ),
    });
    _consumeOutgoingOptions();
    markExpectOutgoingFollow();
    _dispatchOutgoing(request);
  }

  /// Sends text that may contain inline custom emoji — [entities] is the list of
  /// TDLib textEntity objects (e.g. textEntityTypeCustomEmoji) over [text]
  /// (offsets in UTF-16 of [text], which already has the fallback chars).
  void sendFormatted(
    String text,
    List<Map<String, dynamic>> entities, {
    bool disableLinkPreview = false,
    String? previewUrl,
    Offset? motionOrigin,
  }) {
    if (text.trim().isEmpty) return;
    if (entities.isEmpty && _sendDiceIfNeeded(text)) return;
    if (!canSendBasicMessages) return;
    final explicitEntities = [
      ...entities,
      ..._mentionEntitiesFor(text, entities),
    ];
    final allEntities = _entitiesWithTdDetection(text, explicitEntities);
    final request = <String, dynamic>{
      '@type': 'sendMessage',
      'chat_id': chatId,
      'input_message_content': buildComposerInputMessageText(
        text: text,
        entities: allEntities,
        linkPreviewOptions: previewUrl != null || disableLinkPreview
            ? {
                '@type': 'linkPreviewOptions',
                'is_disabled': disableLinkPreview,
                'url': previewUrl ?? '',
                'force_small_media': false,
                'force_large_media': false,
                'show_above_text': false,
              }
            : null,
      ),
    };
    final outgoing = _outgoingSend(request);
    final localId = outgoing.obj('options')?.int64('sending_id');
    if (localId != null && motionOrigin != null) {
      liveMotion.dispatch(localId, origin: motionOrigin);
    }
    _clearDraft();
    _dispatchOutgoing(outgoing);
    notifyListeners();
  }

  static const _diceEmojis = {'🎲', '🎯', '🏀', '⚽', '🎳', '🎰'};

  List<Map<String, dynamic>> _entitiesWithTdDetection(
    String text,
    List<Map<String, dynamic>> explicit,
  ) {
    final fromTd = _client.execute({'@type': 'getTextEntities', 'text': text});
    final raw = fromTd?['entities'];
    if (raw is! List) return explicit;
    return mergeDetectedTextEntities(
      explicit,
      raw.whereType<Map>().map(Map<String, dynamic>.from),
    );
  }

  bool _sendDiceIfNeeded(String text) {
    if (!canSendOtherMessages) return false;
    final emoji = text.trim();
    if (!_diceEmojis.contains(emoji)) return false;
    final request = <String, dynamic>{
      '@type': 'sendMessage',
      'chat_id': chatId,
      'input_message_content': {'@type': 'inputMessageDice', 'emoji': emoji},
    };
    final outgoing = _outgoingSend(request);
    _clearDraft();
    _dispatchOutgoing(outgoing);
    notifyListeners();
    return true;
  }

  /// Fills the composer with [text] for human review (e.g. AI drafts).
  /// Never sends. Optionally sets [replyTo] without inserting an @-mention.
  void applyAiDraft(String text, {ChatMessage? replyTo}) {
    if (editingMessage != null) {
      editingMessage = null;
      _draftBeforeEdit = null;
      _draftFormattedTextBeforeEdit = null;
      _draftFormattedEntitiesBeforeEdit = null;
    }
    this.replyTo = replyTo;
    draft = text;
    _draftFormattedText = text;
    _draftFormattedEntities = const [];
    _draftMentions.clear();
    _scheduleDraftSave();
    notifyListeners();
  }

  /// 引用: set (or clear) the reply target without changing draft text.
  void setReply(ChatMessage? message) {
    final prompt = _activeForceReply;
    if (message == null &&
        prompt != null &&
        (replyTo == null || replyTo?.id == prompt.id)) {
      _dismissDefaultMarkup(prompt.id);
      if (replyTo == null) {
        _publishComposer();
        return;
      }
    }
    if (message != null && editingMessage != null) {
      // Reply and edit are mutually exclusive; drop edit without restoring
      // the pre-edit draft (composer content stays as-is for the reply).
      editingMessage = null;
      _draftBeforeEdit = null;
      _draftFormattedTextBeforeEdit = null;
      _draftFormattedEntitiesBeforeEdit = null;
    }
    replyTo = message;
    _scheduleDraftSave();
    _mirrorDraftToSession();
    notifyListeners();
  }

  /// Start or cancel inline message editing in the chat composer.
  void setEdit(ChatMessage? message) {
    if (message == null) {
      editingMessage = null;
      editingReplacementMedia = null;
      editingReplacementMessageId = null;
      if (_draftBeforeEdit != null) {
        draft = _draftBeforeEdit!;
        _draftFormattedText =
            _draftFormattedTextBeforeEdit ?? _draftBeforeEdit!;
        _draftFormattedEntities = _draftFormattedEntitiesBeforeEdit ?? const [];
      }
      _draftBeforeEdit = null;
      _draftFormattedTextBeforeEdit = null;
      _draftFormattedEntitiesBeforeEdit = null;
      // Remote draft was left untouched during edit; keep local in sync.
      _lastSavedDraftText = draft;
      _lastSavedDraftReplyId = replyTo?.id;
      notifyListeners();
      return;
    }
    replyTo = null;
    editingReplacementMedia = null;
    if (editingMessage == null) {
      // Snapshot the unsent draft. Remote TDLib draft stays as-is until leave
      // flush or an explicit clear — edit keystrokes must not overwrite it.
      _draftBeforeEdit = draft;
      _draftFormattedTextBeforeEdit = _draftFormattedText;
      _draftFormattedEntitiesBeforeEdit = List<Map<String, dynamic>>.from(
        _draftFormattedEntities,
      );
      _draftSaveTimer?.cancel();
      _draftSaveTimer = null;
    }
    editingMessage = message;
    editingReplacementMessageId = null;
    final editable = message.editableComposerText;
    draft = editable;
    _draftFormattedText = editable;
    // 把原消息的格式实体（加粗/斜体/链接/代码/自定义表情等）带进编辑框，
    // 避免编辑时只有纯文本、格式全部丢失。
    _draftFormattedEntities = [
      for (final entity in message.textEntities) entity.toTdJson(),
    ];
    _draftMentions.clear();
    notifyListeners();
  }

  /// Starts editing the exact media member selected inside an album. Keeping
  /// this entry point separate prevents a group-level caption host from being
  /// substituted for the file the user actually long-pressed.
  void beginEditingMediaMember(ChatMessage message) {
    setEdit(message);
  }

  /// Capture before a picker/sheet can yield and the user changes topics.
  Future<void> Function(MediaSendResult) captureMediaSend({
    required String transferredDraft,
  }) {
    final clientId = _ownedLifecycle()?.clientId ?? _client.requestClientId;
    final threadId = messageThreadId;
    final generation = _lifecycleGeneration;
    final sourceDraftStore = _draftStore;
    final draftScope = _draftRemoteWriteScope(clientId);
    final clearRequest = _setChatDraftRequest(null);
    final dispatched = <bool>[false];
    var accepted = false;
    final context = _snapshotOutgoingSendContext(clientId: clientId);
    return (result) async {
      final plan = result.schedule;
      final plannedScheduleDate = plan?.sendAt?.millisecondsSinceEpoch;
      final scopedContext = context.copyWith(
        sendingId: _nextSendingId(),
        scheduleWhenOnline: plan?.whenOnline ?? context.scheduleWhenOnline,
        scheduleDate: plan?.whenOnline == true
            ? null
            : plannedScheduleDate == null
            ? context.scheduleDate
            : plannedScheduleDate ~/ 1000,
        clearScheduleDate: plan?.whenOnline == true,
      );
      bool current() =>
          !_isDisposed &&
          generation == _lifecycleGeneration &&
          clientId == _client.requestClientId &&
          threadId == messageThreadId;
      var cleared = false;
      void recordSubmission() {
        dispatched[0] = true;
        if (cleared || transferredDraft.isEmpty) return;
        cleared = true;
        if (current()) {
          clearDraftIfUnchanged(transferredDraft);
        } else if (sourceDraftStore.get(chatId, threadId ?? 0)?.text ==
            transferredDraft) {
          final revision = sourceDraftStore.markSent(chatId, threadId ?? 0);
          _clearRemoteDraftInScope(
            draftScope,
            clearRequest,
            sourceDraftStore,
            revision,
          );
        }
      }

      if (accepted) return;
      accepted = true;
      if (current()) _consumeOutgoingComposerState(context);
      try {
        await runZoned(
          () => sendMediaBundle(result),
          zoneValues: {
            _mediaSendZoneKey: (clientId, threadId, scopedContext),
            _mediaDispatchZoneKey: dispatched,
            _mediaSubmissionCallbackZoneKey: recordSubmission,
          },
        );
      } finally {
        if (dispatched[0]) recordSubmission();
      }
    };
  }

  final Object _mediaSendZoneKey = Object();
  final Object _mediaDispatchZoneKey = Object();
  final Object _mediaSubmissionCallbackZoneKey = Object();

  Future<void> _withMediaSendScope(Future<void> Function() work) {
    if (Zone.current[_mediaSendZoneKey] != null) return work();
    if (_isDisposed) return Future<void>.value();
    final clientId = _ownedLifecycle()?.clientId ?? _client.requestClientId;
    final context = _snapshotOutgoingSendContext(clientId: clientId);
    _consumeOutgoingComposerState(context);
    return runZoned(
      work,
      zoneValues: {_mediaSendZoneKey: (clientId, messageThreadId, context)},
    );
  }

  void _dispatchMedia(Map<String, dynamic> request) {
    final scope =
        Zone.current[_mediaSendZoneKey] as (int, int?, OutgoingSendContext)?;
    final clientId =
        scope?.$1 ?? _ownedLifecycle()?.clientId ?? _client.requestClientId;
    final dispatched = Zone.current[_mediaDispatchZoneKey] as List<bool>?;
    if (dispatched != null) dispatched[0] = true;
    _client.sendTo(request, clientId);
  }

  void _dispatchOutgoing(Map<String, dynamic> request) {
    final lifecycle = _ownedLifecycle();
    if (lifecycle == null || !_isLifecycleCurrent(lifecycle)) return;
    _client.sendTo(request, lifecycle.clientId);
  }

  Map<String, dynamic> _outgoingSend(Map<String, dynamic> request) {
    final scope =
        Zone.current[_mediaSendZoneKey] as (int, int?, OutgoingSendContext)?;
    if (scope != null) {
      final context = scope.$3.copyWith(sendingId: _nextSendingId());
      return _buildOutgoingRequest(request, context);
    }
    final context = _snapshotOutgoingSendContext();
    final outgoing = _buildOutgoingRequest(request, context);
    _consumeOutgoingComposerState(context);
    return outgoing;
  }

  @visibleForTesting
  Map<String, dynamic> buildOutgoingForTesting(Map<String, dynamic> request) =>
      _outgoingSend(request);

  List<Map<String, dynamic>> _mentionEntitiesFor(
    String text,
    List<Map<String, dynamic>> existing,
  ) {
    final out = <Map<String, dynamic>>[];
    final occupied = existing.map((e) {
      final offset = e.integer('offset') ?? 0;
      final length = e.integer('length') ?? 0;
      return (offset, offset + length);
    }).toList();
    for (final mention in _draftMentions) {
      var start = 0;
      while (start < text.length) {
        final offset = text.indexOf(mention.text, start);
        if (offset < 0) break;
        final end = offset + mention.text.length;
        final overlaps = occupied.any((r) => offset < r.$2 && end > r.$1);
        if (!overlaps) {
          out.add({
            '@type': 'textEntity',
            'offset': offset,
            'length': mention.text.length,
            'type': {
              '@type': 'textEntityTypeMentionName',
              'user_id': mention.userId,
            },
          });
          occupied.add((offset, end));
          break;
        }
        start = end;
      }
    }
    return out;
  }

  Future<void> sendPhoto(
    String path, {
    String caption = '',
    List<Map<String, dynamic>>? captionEntities,
  }) => sendMediaBundle(
    MediaSendResult(
      items: [MediaSendItem(path: path, kind: ComposerLocalMediaKind.photo)],
      caption: caption,
      captionEntities: captionEntities ?? const [],
      quality: MediaSendQuality.original,
    ),
  );

  Future<void> sendVideo(
    String path, {
    String caption = '',
    List<Map<String, dynamic>>? captionEntities,
  }) => sendMediaBundle(
    MediaSendResult(
      items: [MediaSendItem(path: path, kind: ComposerLocalMediaKind.video)],
      caption: caption,
      captionEntities: captionEntities ?? const [],
      quality: MediaSendQuality.original,
    ),
  );

  void sendAnimation(
    String path, {
    String caption = '',
    List<Map<String, dynamic>>? captionEntities,
  }) {
    if (!canSendOtherMessages) return;
    _dispatchMedia(
      _outgoingSend({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': _animationContent(
          path,
          caption: caption,
          captionEntities: captionEntities,
        ),
      }),
    );
  }

  /// Send a saved / known animation by TDLib file id (or remote id).
  void sendAnimationFile({
    required int fileId,
    String? remoteId,
    int width = 0,
    int height = 0,
    String caption = '',
  }) {
    if (!canSendOtherMessages) return;
    final input = remoteId != null && remoteId.isNotEmpty
        ? {'@type': 'inputFileRemote', 'id': remoteId}
        : {'@type': 'inputFileId', 'id': fileId};
    final formatted = _formattedCaption(caption);
    _dispatchMedia(
      _outgoingSend({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': {
          '@type': 'inputMessageAnimation',
          'animation': {
            '@type': 'inputAnimation',
            'animation': input,
            if (width > 0) 'width': width,
            if (height > 0) 'height': height,
          },
          'caption': ?formatted,
        },
      }),
    );
  }

  void sendInlineQueryResult({
    required int queryId,
    required String resultId,
    bool hideViaBot = false,
  }) {
    if (!canSendOtherMessages) return;
    _dispatchMedia(
      _outgoingSend({
        '@type': 'sendInlineQueryResultMessage',
        'chat_id': chatId,
        'query_id': queryId,
        'result_id': resultId,
        'hide_via_bot': hideViaBot,
      }),
    );
  }

  void sendSticker(StickerItem sticker) {
    if (!canSendOtherMessages) return;
    _dispatchMedia(
      _outgoingSend({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': sticker.inputMessageContent,
      }),
    );
    StickerStore.shared.recordRecent(sticker);
  }

  void sendDocument(
    String path, {
    String caption = '',
    List<Map<String, dynamic>>? captionEntities,
  }) {
    if (!canSendDocuments) return;
    _dispatchMedia(
      _outgoingSend({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': _documentContent(
          path,
          caption: caption,
          captionEntities: captionEntities,
        ),
      }),
    );
  }

  int get mediaSendClientId =>
      _ownedLifecycle()?.clientId ?? _client.requestClientId;

  Future<int> _loadUnlockLimit(int clientId) async {
    final option = await _queryTo({
      '@type': 'getOption',
      'name': 'paid_media_message_star_count_max',
    }, clientId);
    return option.int64('value') ?? 0;
  }

  MediaSendPermissions get mediaSendPermissions => MediaSendPermissions(
    clientId: mediaSendClientId,
    chatId: chatId,
    threadId: messageThreadId,
    photos: canSendPhotos,
    videos: canSendVideos,
    animations: canSendOtherMessages,
    documents: canSendDocuments,
    paidStars: paidMessageStarCount,
    loadUnlockLimit:
        isChannel &&
            _adminCanPost &&
            _paidMediaAllowed &&
            canSendMessages &&
            !isDirectMessagesGroup
        ? _loadUnlockLimit
        : null,
  );

  /// Confirmed work is owned by the application queue, not this model's route.
  Future<void> sendMediaBundle(MediaSendResult result) => _withMediaSendScope(
    () async {
      final items = List<MediaSendItem>.of(result.items);
      if (items.isEmpty) return;
      final scope =
          Zone.current[_mediaSendZoneKey] as (int, int?, OutgoingSendContext);
      if (result.unlockStars != 0 &&
          (!mediaSendPermissions.canSellMedia ||
              mediaSendClientId != scope.$1 ||
              messageThreadId != scope.$2)) {
        throw const MediaSendPermissionException();
      }
      final sendingIds = List.generate(
        result.unlockStars > 0 ? 1 : items.length,
        (_) {
          final id = _nextSendingId();
          _rememberOutgoingReply(scope.$3.copyWith(sendingId: id));
          return id;
        },
      ).iterator;
      int nextId() {
        sendingIds.moveNext();
        return sendingIds.current;
      }

      final job = OutgoingMediaJob(
        context: scope.$3,
        items: items,
        caption: _formattedCaption(
          result.caption,
          userEntities: result.captionEntities,
        ),
        sendAsFile: result.sendAsFile,
        unlockStars: result.unlockStars,
        quality: result.quality,
        nextSendingId: nextId,
        validate: () {
          if (!_isDisposed &&
              mediaSendClientId == scope.$1 &&
              messageThreadId == scope.$2 &&
              ((result.unlockStars > 0 && !mediaSendPermissions.canSellMedia) ||
                  !items.every(
                    (item) => mediaSendPermissions.allows(
                      item.kind,
                      asFile: result.sendAsFile,
                    ),
                  ))) {
            throw const MediaSendPermissionException();
          }
        },
        onSubmitted:
            Zone.current[_mediaSubmissionCallbackZoneKey] as void Function()?,
      );
      try {
        await OutgoingMediaQueue.shared.enqueue(job);
      } finally {
        final dispatched = Zone.current[_mediaDispatchZoneKey] as List<bool>?;
        if (dispatched != null && job.submittedRequests > 0) {
          dispatched[0] = true;
        }
      }
    },
  );

  /// Public @username tokens (Telegram: 4–32 chars, letters/digits/_).
  static final _captionMentionRegExp = RegExp(r'(?<![\w@])@[A-Za-z0-9_]{3,32}');

  Map<String, dynamic>? _formattedCaption(
    String caption, {
    List<Map<String, dynamic>>? userEntities,
  }) {
    final text = caption.trim();
    if (text.isEmpty) return null;
    final entities = <Map<String, dynamic>>[];
    if (userEntities != null && userEntities.isNotEmpty) {
      for (final item in userEntities) {
        entities.add(Map<String, dynamic>.from(item));
      }
    } else {
      final fromTd = _client.execute({
        '@type': 'getTextEntities',
        'text': text,
      });
      final raw = fromTd?['entities'];
      if (raw is List) {
        for (final item in raw) {
          if (item is Map) {
            entities.add(Map<String, dynamic>.from(item));
          }
        }
      }
    }
    // Always enrich with @mentions / TDLib-detected entities that do not
    // overlap user formatting spans.
    if (userEntities != null && userEntities.isNotEmpty) {
      final fromTd = _client.execute({
        '@type': 'getTextEntities',
        'text': text,
      });
      final raw = fromTd?['entities'];
      if (raw is List) {
        final occupied = entities.map((e) {
          final offset = e.integer('offset') ?? 0;
          final length = e.integer('length') ?? 0;
          return (offset, offset + length);
        }).toList();
        for (final item in raw) {
          if (item is! Map) continue;
          final map = Map<String, dynamic>.from(item);
          final offset = map.integer('offset') ?? 0;
          final length = map.integer('length') ?? 0;
          final end = offset + length;
          final overlaps = occupied.any((r) => offset < r.$2 && end > r.$1);
          if (overlaps) continue;
          entities.add(map);
          occupied.add((offset, end));
        }
      }
    }
    _appendMissingCaptionMentions(text, entities);
    return {
      '@type': 'formattedText',
      'text': text,
      if (entities.isNotEmpty) 'entities': entities,
    };
  }

  /// Ensures `@username` becomes textEntityTypeMention even when TDLib's
  /// getTextEntities is unavailable; also prevents display-side markdown from
  /// eating underscores inside bot usernames (`@foo_bar_bot`).
  void _appendMissingCaptionMentions(
    String text,
    List<Map<String, dynamic>> entities,
  ) {
    final occupied = entities.map((e) {
      final offset = e.integer('offset') ?? 0;
      final length = e.integer('length') ?? 0;
      return (offset, offset + length);
    }).toList();
    for (final match in _captionMentionRegExp.allMatches(text)) {
      final offset = match.start;
      final length = match.end - match.start;
      final end = offset + length;
      final overlaps = occupied.any((r) => offset < r.$2 && end > r.$1);
      if (overlaps) continue;
      entities.add({
        '@type': 'textEntity',
        'offset': offset,
        'length': length,
        'type': {'@type': 'textEntityTypeMention'},
      });
      occupied.add((offset, end));
    }
  }

  Future<Map<String, dynamic>> _photoContent(
    String path, {
    String caption = '',
    List<Map<String, dynamic>>? captionEntities,
    OutgoingMediaGeometryCache? geometryCache,
  }) async {
    final formatted = _formattedCaption(caption, userEntities: captionEntities);
    return buildOutgoingPhotoContent(
      path,
      caption: formatted,
      geometryCache: geometryCache,
    );
  }

  Future<Map<String, dynamic>> _videoContent(
    String path, {
    String caption = '',
    List<Map<String, dynamic>>? captionEntities,
    OutgoingMediaGeometryCache? geometryCache,
  }) async {
    final formatted = _formattedCaption(caption, userEntities: captionEntities);
    return buildOutgoingVideoContent(
      path,
      caption: formatted,
      geometryCache: geometryCache,
    );
  }

  Map<String, dynamic> _animationContent(
    String path, {
    String caption = '',
    List<Map<String, dynamic>>? captionEntities,
  }) {
    final formatted = _formattedCaption(caption, userEntities: captionEntities);
    return {
      '@type': 'inputMessageAnimation',
      'animation': {
        '@type': 'inputAnimation',
        'animation': {'@type': 'inputFileLocal', 'path': path},
      },
      'caption': ?formatted,
    };
  }

  Map<String, dynamic> _documentContent(
    String path, {
    String caption = '',
    List<Map<String, dynamic>>? captionEntities,
  }) {
    final formatted = _formattedCaption(caption, userEntities: captionEntities);
    return {
      '@type': 'inputMessageDocument',
      'document': {
        '@type': 'inputDocument',
        'document': {'@type': 'inputFileLocal', 'path': path},
      },
      'caption': ?formatted,
    };
  }

  Future<void> retrySendingMessage(
    ChatMessage message, {
    int approvedStars = 0,
    bool allowDropReply = false,
  }) async {
    if (!message.isOutgoing || !message.isFailed || !message.canRetrySend)
      return;
    if (message.sendRequiredStars > approvedStars ||
        (message.sendNeedsDropReply && !allowDropReply))
      throw const MediaSendPermissionException();
    final clientId = mediaSendClientId;
    if (message.sendRetryAt?.isAfter(DateTime.now()) ??
        message.sendRetryAfter > 0)
      throw StateError('Retry is not available yet');
    final response = await _client.queryTo({
      '@type': 'resendMessages',
      'chat_id': chatId,
      'message_ids': [message.id],
      'paid_message_star_count': approvedStars,
    }, clientId);
    final messages = response['messages'];
    if (messages is! List || messages.isEmpty || messages.any((m) => m == null))
      throw StateError('Message could not be resent');
  }

  /// Cancel an outgoing pending message (Telegram-style tap-to-cancel upload).
  void cancelSendingMessage(int messageId) {
    _client.send({
      '@type': 'deleteMessages',
      'chat_id': chatId,
      'message_ids': [messageId],
      'revoke': true,
    });
    _removeMessages([messageId]);
  }

  bool get canSendLiveLocation =>
      canSendBasicMessages &&
      !isSecretChat &&
      pendingScheduleDate == null &&
      !pendingScheduleWhenOnline &&
      meId != null;

  Future<bool> sendLiveLocation(
    int seconds, {
    required int approvedStars,
    required bool Function() stillConfirmed,
  }) async {
    final owner = _ownedLifecycle();
    final user = meId;
    if (owner == null || user == null || !_isLifecycleCurrent(owner)) {
      return false;
    }
    return LiveLocationService.shared.send(
      slot: owner.slot,
      clientId: owner.clientId,
      userId: user,
      chatId: chatId,
      seconds: seconds,
      buildRequest: (content) {
        if (!stillConfirmed() ||
            !_isLifecycleCurrent(owner) ||
            !canSendLiveLocation ||
            paidMessageStarCount != approvedStars ||
            meId != user) {
          return null;
        }
        return _outgoingSend({
          '@type': 'sendMessage',
          'chat_id': chatId,
          'input_message_content': content,
        });
      },
    );
  }

  void sendLocation(double latitude, double longitude) {
    if (!canSendBasicMessages) return;
    _dispatchOutgoing(
      _outgoingSend({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': {
          '@type': 'inputMessageLocation',
          'location': {
            '@type': 'location',
            'latitude': latitude,
            'longitude': longitude,
            'horizontal_accuracy': 0,
          },
        },
      }),
    );
  }

  bool get canSendOneTimeNote =>
      !isGroup &&
      !isSecretChat &&
      !isSavedMessages &&
      peerUserId != null &&
      meId != null &&
      !peerIsBot &&
      !isPeerDeleted &&
      !isPeerRestricted &&
      !isPeerBlockedByMe &&
      !isThreadMode &&
      !isTelegramTosRestricted &&
      peerUserId != 777000 &&
      !requiresPaidMessage;

  Future<void> sendVideoNote(
    TelegramVideo video, {
    required bool once,
    required bool Function() stillConfirmed,
  }) async {
    final lifecycle = _ownedLifecycle();
    bool valid() =>
        lifecycle != null &&
        _isLifecycleCurrent(lifecycle) &&
        stillConfirmed() &&
        canSendVideoNotes &&
        (!once || canSendOneTimeNote);
    if (!valid()) return;
    final target = await OutgoingMediaFiles.copy(video.file.path);
    var dispatched = false;
    try {
      if (!valid()) return;
      await OutgoingMediaFiles.handOff([target]);
      if (!valid()) return;
      final outgoing = _snapshotOutgoingSendContext(
        clientId: lifecycle!.clientId,
      );
      final request = _buildOutgoingRequest({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': TelegramVideo(
          File(target),
          video.seconds,
          video.silent,
        ).noteInput(once),
      }, outgoing);
      // An unknown result can still be uploading. An explicit refusal
      // has no later file event to release this application-owned copy.
      dispatched = true;
      final result = await _client.queryTo(request, lifecycle.clientId);
      if (result.type == 'error') throw TdError(result);
      if (result.type == 'message' && _isLifecycleCurrent(lifecycle))
        _consumeOutgoingComposerState(outgoing);
    } on TdError catch (e) {
      if (e.code != 408 && e.code < 500) dispatched = false;
      rethrow;
    } finally {
      if (!dispatched) await OutgoingMediaFiles.release(target);
    }
  }

  void sendVoice(
    String path,
    int duration, {
    String waveform = '',
    bool once = false,
  }) {
    if (!canSendVoiceNotes || (once && !canSendOneTimeNote)) return;
    _dispatchOutgoing(
      _outgoingSend({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': voiceNoteInput(
          path,
          duration,
          waveform,
          once: once,
        ),
      }),
    );
  }

  /// 音频: send a picked audio file as a music message (TDLib computes metadata).
  void sendAudio(String path) {
    if (!canSendAudios) return;
    _dispatchOutgoing(
      _outgoingSend({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': {
          '@type': 'inputMessageAudio',
          'audio': {
            '@type': 'inputAudio',
            'audio': {'@type': 'inputFileLocal', 'path': path},
            'duration': 0,
            'title': '',
            'performer': '',
          },
        },
      }),
    );
  }

  /// 音频搜索: send a clean copy of an existing Telegram audio message.
  Future<void> sendAudioFromMessage(
    int sourceChatId,
    ChatMessage message,
  ) async {
    if (!canSendAudios) {
      throw StateError('Audio messages are not allowed in this chat');
    }
    final music = message.music;
    final fileId = music?.file?.id;
    if (music != null && fileId != null && fileId > 0) {
      final context = _snapshotOutgoingSendContext();
      final request = _buildOutgoingRequest({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': {
          '@type': 'inputMessageAudio',
          'audio': {
            '@type': 'inputAudio',
            'audio': {'@type': 'inputFileId', 'id': fileId},
            'duration': music.duration,
            'title': music.title,
            'performer': music.performer ?? '',
          },
        },
      }, context);
      _consumeOutgoingComposerState(context);
      try {
        await _queryTo(request, context.clientId);
        return;
      } catch (_) {
        // `forwardMessages` has no reply_to field in this TDLib schema. Never
        // silently turn an explicitly quoted audio send into a plain forward.
        if (context.reply != null) rethrow;
      }
    }
    final context = _snapshotOutgoingSendContext(includeReply: false);
    await _query(
      context.attach({
        '@type': 'forwardMessages',
        'chat_id': chatId,
        'from_chat_id': sourceChatId,
        'message_ids': [message.id],
        'options': {'@type': 'messageSendOptions'},
        'send_copy': true,
        'remove_caption': false,
      }),
    );
    _consumeOutgoingOptions();
  }

  /// 清单: send a checklist (to-do list). Creating checklists needs Premium.
  void sendChecklist(
    String title,
    List<String> tasks, {
    bool allowAdd = false,
    bool allowMark = true,
  }) {
    if (!canSendPolls) return;
    final items = tasks
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toList();
    if (title.trim().isEmpty || items.isEmpty) return;
    _dispatchOutgoing(
      _outgoingSend({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': {
          '@type': 'inputMessageChecklist',
          'checklist': {
            '@type': 'inputChecklist',
            'title': {'@type': 'formattedText', 'text': title.trim()},
            'tasks': [
              for (var i = 0; i < items.length; i++)
                {
                  '@type': 'inputChecklistTask',
                  'id': i + 1,
                  'text': {'@type': 'formattedText', 'text': items[i]},
                },
            ],
            'others_can_add_tasks': allowAdd,
            'others_can_mark_tasks_as_done': allowMark,
          },
        },
      }),
    );
  }

  Future<void> sendPoll(
    String question,
    List<String> options, {
    int? correctAnswer,
  }) async {
    if (!canSendPolls) {
      throw StateError('Polls are not allowed in this chat');
    }
    final q = question.trim();
    final opts = options
        .map((o) => o.trim())
        .where((o) => o.isNotEmpty)
        .toList();
    if (q.isEmpty ||
        opts.length < 2 ||
        (correctAnswer != null &&
            (correctAnswer < 0 || correctAnswer >= opts.length))) {
      throw ArgumentError('A poll needs a question and at least two options');
    }
    final lifecycle = _ownedLifecycle();
    if (lifecycle == null || !_isLifecycleCurrent(lifecycle)) {
      throw StateError('The chat is no longer active');
    }
    final context = _snapshotOutgoingSendContext(clientId: lifecycle.clientId);
    final request = _buildOutgoingRequest({
      '@type': 'sendMessage',
      'chat_id': chatId,
      'input_message_content': TdRequestBuilders.inputMessagePoll(
        question: q,
        options: opts,
        correctAnswer: correctAnswer,
      ),
    }, context);
    _consumeOutgoingComposerState(context);
    await _queryTo(request, context.clientId);
  }

  final Set<int> _repeatCooldown = {};
  static const _repeatCooldownDuration = Duration(milliseconds: 600);

  /// Re-sends a copy of [message]. All repeatable
  /// kinds go through `forwardMessages(send_copy)` so text formatting and
  /// media are preserved; kinds the server refuses surface a failure toast.
  Future<bool> repeatMessage(ChatMessage message) async {
    if (!canSendMessageContent(message) ||
        isTelegramTosRestricted ||
        isPeerRestricted ||
        isPeerBlockedByMe) {
      return false;
    }
    if (!message.isRepeatable) return false;
    // 连点保护：同一消息 600ms 内只发一次（复读接力仍可继续点下一条）。
    if (!_repeatCooldown.add(message.id)) return true;
    unawaited(
      Future<void>.delayed(_repeatCooldownDuration, () {
        _repeatCooldown.remove(message.id);
      }),
    );
    markExpectOutgoingFollow();
    final context = _snapshotOutgoingSendContext(includeReply: false);
    final baseRequest = _attachThreadTopicOnly({
      '@type': 'forwardMessages',
      'chat_id': chatId,
      'from_chat_id': chatId,
      'message_ids': [message.id],
      'send_copy': true,
      'remove_caption': false,
    });
    final request = OutgoingSendContext(
      clientId: context.clientId,
      chatId: context.chatId,
      topicKind: OutgoingMessageTopicKind.none,
      sendingId: context.sendingId,
      paidMessageStarCount: context.paidMessageStarCount,
      scheduleDate: context.scheduleDate,
      scheduleWhenOnline: context.scheduleWhenOnline,
      replyMarkup: context.replyMarkup,
    ).attach(baseRequest);
    _consumeOutgoingOptions();
    try {
      await _query(request).timeout(const Duration(seconds: 20));
      return true;
    } catch (_) {
      clearExpectOutgoingFollow();
      return false;
    }
  }

  void sendKeyboardButtonText(String text) {
    if (!canSendBasicMessages) return;
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;
    _dispatchOutgoing(
      _outgoingSend({
        '@type': 'sendMessage',
        'chat_id': chatId,
        'input_message_content': {
          '@type': 'inputMessageText',
          'text': {'@type': 'formattedText', 'text': trimmed},
        },
      }),
    );
    final source = keyboardMessageId;
    if (source != null && activeReplyKeyboard?.oneTime == true) {
      _dismissDefaultMarkup(source);
      _publishComposer();
    }
  }

  void sendCommand(String command) {
    final trimmed = command.trim();
    if (!trimmed.startsWith('/')) return;
    _sendText(trimmed);
  }

  /// A command is independent of the composer draft, attachments and reply.
  /// Freeze routing before the first asynchronous boundary.
  Future<void> submitBotCommand(String command) async {
    if (_isDisposed ||
        !canSendBasicMessages ||
        isTelegramTosRestricted ||
        isPeerRestricted ||
        isPeerBlockedByMe) {
      throw StateError('Command unavailable');
    }
    final text = command.trim();
    if (!RegExp(r'^/[A-Za-z0-9_]+(?:@[A-Za-z0-9_]+)?$').hasMatch(text)) {
      throw ArgumentError('Invalid bot command');
    }
    final clientId = _client.requestClientId;
    final context = _snapshotOutgoingSendContext(
      clientId: clientId,
      includeReply: false,
    );
    final request = context.attach({
      '@type': 'sendMessage',
      'chat_id': chatId,
      'input_message_content': {
        '@type': 'inputMessageText',
        'text': {'@type': 'formattedText', 'text': text},
      },
    });
    _consumeOutgoingOptions();
    final result = await _queryTo(request, clientId);
    if (result['@type'] == 'error') throw StateError('Command rejected');
  }

  bool canSendMessageContent(ChatMessage message) {
    if (!message.isRepeatable) return false;
    return canSendMessages &&
        sendPermissions.allowsContentType(message.contentType);
  }

  Future<Map<String, dynamic>> answerCallbackButton(
    int messageId,
    MessageButton button, {
    String? gameShortName,
  }) {
    final payload = callbackButtonPayload(button, gameShortName: gameShortName);
    return _query({
      '@type': 'getCallbackQueryAnswer',
      'chat_id': chatId,
      'message_id': messageId,
      'payload': payload,
    });
  }

  Future<void> translateMessage(
    int messageId,
    String toLanguageCode, {
    bool auto = false,
  }) async {
    _setTranslationLoading(messageId, true);
    try {
      final formatted = await _query({
        '@type': 'translateMessageText',
        'chat_id': chatId,
        'message_id': messageId,
        'to_language_code': toLanguageCode,
      });
      final text = formatted.str('text') ?? '';
      if (kDebugMode) {
        debugPrint(
          '[translation] tdlib result chat=$chatId message=$messageId '
          'to=$toLanguageCode len=${text.length} '
          'preview=${text.length > 40 ? text.substring(0, 40) : text}',
        );
      }
      if (text.isEmpty) {
        // 服务端对部分消息（如仅含自定义表情/特殊字符被判空）会“成功”
        // 返回空译文；按失败处理，避免自动/手动翻译静默无结果。
        if (kDebugMode) {
          debugPrint(
            '[translation] empty result chat=$chatId message=$messageId '
            'to=$toLanguageCode',
          );
        }
        throw TdError({'message': 'Empty translation result'});
      }
      _replaceTranslation(
        messageId,
        text,
        TDParse.textEntities(formatted),
        toLanguageCode,
        auto: auto,
      );
    } catch (_) {
      _setTranslationLoading(messageId, false);
      rethrow;
    }
  }

  Future<void> translateMessageExternally(
    int messageId,
    String toLanguageCode,
    Future<String> Function() translate, {
    bool showLoading = true,
    bool auto = false,
  }) async {
    if (showLoading) _setTranslationLoading(messageId, true);
    try {
      final translated = await translate();
      _replaceTranslation(
        messageId,
        translated,
        const [],
        toLanguageCode,
        auto: auto,
      );
    } catch (_) {
      if (showLoading) _setTranslationLoading(messageId, false);
      rethrow;
    }
  }

  // MARK: - Message actions (long-press menu)

  Future<void> forward(
    int messageId,
    int targetChatId, {
    ForwardOptions options = const ForwardOptions(),
  }) async {
    await forwardMany([messageId], targetChatId, options: options);
  }

  Future<void> forwardMany(
    List<int> messageIds,
    int targetChatId, {
    ForwardOptions options = const ForwardOptions(),
  }) async {
    await forwardMessagesWithOptions(
      client: _client,
      targetChatId: targetChatId,
      fromChatId: chatId,
      messageIds: messageIds,
      options: options,
    );
  }

  Future<void> saveToFavorites(int messageId) async {
    await saveToFavoritesMany([messageId]);
  }

  Future<void> saveToFavoritesMany(List<int> messageIds) async {
    if (messageIds.isEmpty) return;
    final me = await _query({'@type': 'getMe'});
    final myId = me.int64('id');
    if (myId == null) throw TdError({'message': 'Missing current user id'});
    final saved = await _query({
      '@type': 'createPrivateChat',
      'user_id': myId,
      'force': false,
    });
    final savedChatId = saved.int64('id');
    if (savedChatId == null) {
      throw TdError({'message': 'Missing Saved Messages chat id'});
    }
    await _query({
      '@type': 'forwardMessages',
      'chat_id': savedChatId,
      'from_chat_id': chatId,
      'message_ids': messageIds,
      'options': {'@type': 'messageSendOptions'},
      'send_copy': false,
      'remove_caption': false,
    });
  }

  void saveFavoriteSticker(int fileId) {
    _client.send({
      '@type': 'addFavoriteSticker',
      'sticker': {'@type': 'inputFileId', 'id': fileId},
    });
  }

  void deleteMessage(int id) {
    deleteMessages([id]);
  }

  void deleteMessages(List<int> ids, {bool revoke = true}) {
    if (ids.isEmpty) return;
    _client.send({
      '@type': 'deleteMessages',
      'chat_id': chatId,
      'message_ids': ids,
      'revoke': revoke,
    });
    _removeMessages(ids);
  }

  Future<void> deleteMessagesFromSender(ChatMessage message) async {
    final senderId = message.senderId;
    final sender = _messageSenderFor(message);
    if (senderId == null || sender == null) {
      throw TdError({'message': 'Missing message sender'});
    }
    await _query({
      '@type': 'deleteChatMessagesBySender',
      'chat_id': chatId,
      'sender_id': sender,
    });
    final ids = _allMessages
        .where((candidate) => candidate.senderId == senderId)
        .map((candidate) => candidate.id)
        .toList();
    _removeMessages(ids);
  }

  Future<void> deleteReactionsFromSender(ChatMessage message) async {
    final sender = _messageSenderFor(message);
    if (sender == null) {
      throw TdError({'message': 'Missing message sender'});
    }
    await _query({
      '@type': 'deleteAllRecentMessageReactionsFromSender',
      'chat_id': chatId,
      'sender_id': sender,
    });
  }

  /// Bans [message]'s sender from this group/channel. Replaces personal block
  /// in the admin delete flow.
  Future<void> banSender(
    ChatMessage message, {
    bool revokeMessages = true,
    bool reportToCommunity = false,
  }) async {
    final sender = _messageSenderFor(message);
    if (sender == null) {
      throw TdError({'message': 'Missing message sender'});
    }
    await _query({
      '@type': 'banChatMember',
      'chat_id': chatId,
      'member_id': sender,
      'banned_until_date': 0,
      'revoke_messages': revokeMessages,
    });
    if (revokeMessages) {
      final senderId = message.senderId;
      if (senderId != null) {
        final ids = _allMessages
            .where((candidate) => candidate.senderId == senderId)
            .map((candidate) => candidate.id)
            .toList();
        _removeMessages(ids);
      }
    }
    if (reportToCommunity) {
      await reportSenderToCommunity(message);
    }
  }

  /// Reports messages for Telegram anti-spam ("Banned by community").
  Future<void> reportSenderToCommunity(ChatMessage message) async {
    final sgid = peerSupergroupId;
    if (sgid == null) {
      await _reportTelegramContent(message);
      return;
    }
    try {
      await _query({
        '@type': 'reportSupergroupSpam',
        'supergroup_id': sgid,
        'message_ids': [message.id],
      });
    } catch (_) {
      // Fall back if the server rejects the anti-spam-specific call.
      await _reportTelegramContent(message);
    }
  }

  Future<void> reportMessage(ChatMessage message) async {
    await _reportTelegramContent(message);
  }

  Future<MessageReportStep> submitMessageReport(
    MessageReportDraft draft,
  ) async {
    final result = await _query(draft.toRequest(chatId));
    return parseMessageReportStep(result);
  }

  Future<void> blockSender(ChatMessage message) async {
    final senderId = message.senderId;
    final sender = _messageSenderFor(message);
    if (senderId == null || sender == null) {
      throw TdError({'message': 'Missing message sender'});
    }
    _blockedSenderIds.add(senderId);
    _applyKeywordFilter();
    try {
      await _query({
        '@type': 'setMessageSenderBlockList',
        'sender_id': sender,
        'block_list': {'@type': 'blockListMain'},
      });
    } catch (_) {
      _blockedSenderIds.remove(senderId);
      _applyKeywordFilter();
      rethrow;
    }
  }

  Future<void> blockAndReportSender(ChatMessage message) async {
    await blockSender(message);
    unawaited(_reportTelegramContent(message).catchError((_) {}));
  }

  Future<void> unblockPeer() async {
    final uid = peerUserId;
    if (uid == null) return;
    await _query({
      '@type': 'setMessageSenderBlockList',
      'sender_id': {'@type': 'messageSenderUser', 'user_id': uid},
      'block_list': null,
    });
    _applyBlockListFromFullInfo(const {});
    notifyListeners();
    unawaited(_loadChatHeader());
  }

  Future<void> dismissChatActionBar() async {
    chatActionBar = null;
    notifyListeners();
    try {
      await _query({'@type': 'removeChatActionBar', 'chat_id': chatId});
    } catch (_) {}
  }

  /// Applies action bar; keeps [peerAccountInfo] when dismissing so the
  /// transcript card survives until add-contact / block.
  void _setChatActionBar(ChatActionBarInfo? bar) {
    chatActionBar = bar;
    final info = bar?.accountInfo;
    if (info != null) {
      peerAccountInfo = info;
    } else if (bar == null) {
      // Explicit clear only when caller wants full reset (add/block).
    }
  }

  void clearPeerAccountInfo() {
    peerAccountInfo = null;
  }

  Future<void> actionBarAddContact({
    String? firstName,
    String? lastName,
    bool sharePhoneNumber = false,
    String? note,
  }) async {
    final uid = peerUserId;
    if (uid == null) {
      throw StateError('no peer user to add as contact');
    }
    final user = await _query({'@type': 'getUser', 'user_id': uid});
    final fn = (firstName ?? user.str('first_name') ?? '').trim();
    final ln = (lastName ?? user.str('last_name') ?? '').trim();
    // 本 TDLib 版本的 addContact 要求顶层 user_id + contact 为 importedContact；
    // 旧实现用了 contact 类型且缺少顶层 user_id，请求解析失败被吞掉，
    // 表现为「点完成没反应」。
    await _query(
      TdRequestBuilders.addContact(
        userId: uid,
        phoneNumber: user.str('phone_number') ?? '',
        firstName: fn.isEmpty ? (user.str('first_name') ?? '') : fn,
        lastName: ln,
        sharePhoneNumber: sharePhoneNumber,
        note: note,
      ),
    );
    chatActionBar = null;
    peerAccountInfo = null;
    notifyListeners();
    try {
      await _query({'@type': 'removeChatActionBar', 'chat_id': chatId});
    } catch (_) {}
  }

  /// Blocks the peer. Optionally reports spam and/or deletes the chat.
  /// Returns `true` when the chat was removed and the UI should leave.
  Future<bool> actionBarBlockPeer({
    bool reportSpam = false,
    bool deleteChat = false,
  }) async {
    final uid = peerUserId;
    if (uid == null) return false;

    if (reportSpam) {
      try {
        final base = <String, dynamic>{
          '@type': 'reportChat',
          'chat_id': chatId,
          'message_ids': const <int>[],
          'option_id': '',
          'text': '',
        };
        final result = await _query(base);
        if (result.type == 'reportChatResultOptionRequired') {
          final options =
              result.objects('options') ?? const <Map<String, dynamic>>[];
          if (options.isNotEmpty) {
            await _query({...base, 'option_id': options.first['id'] ?? ''});
          }
        }
      } catch (_) {}
    }

    await _query({
      '@type': 'setMessageSenderBlockList',
      'sender_id': {'@type': 'messageSenderUser', 'user_id': uid},
      'block_list': {'@type': 'blockListMain'},
    });
    isPeerBlockedByMe = true;
    canSendMessages = false;
    sendDisabledReason = AppStrings.t(AppStringKeys.chatPeerBlockedMessage);
    chatActionBar = null;
    peerAccountInfo = null;
    notifyListeners();
    try {
      await _query({'@type': 'removeChatActionBar', 'chat_id': chatId});
    } catch (_) {}

    if (deleteChat) {
      try {
        await _query({
          '@type': 'deleteChatHistory',
          'chat_id': chatId,
          'remove_from_chat_list': true,
          'revoke': false,
        });
      } catch (_) {}
      return true;
    }
    return false;
  }

  Future<void> actionBarReportSpam() async {
    final base = <String, dynamic>{
      '@type': 'reportChat',
      'chat_id': chatId,
      'message_ids': const <int>[],
      'option_id': '',
      'text': '',
    };
    final result = await _query(base);
    if (result.type == 'reportChatResultOptionRequired') {
      final options =
          result.objects('options') ?? const <Map<String, dynamic>>[];
      if (options.isNotEmpty) {
        await _query({...base, 'option_id': options.first['id'] ?? ''});
      }
    }
    await dismissChatActionBar();
  }

  Future<void> actionBarSharePhoneNumber() async {
    final uid = peerUserId;
    if (uid == null) return;
    await _query({'@type': 'sharePhoneNumber', 'user_id': uid});
    await dismissChatActionBar();
  }

  Map<String, dynamic>? _messageSenderFor(ChatMessage message) {
    final senderId = message.senderId;
    if (senderId == null) return null;
    if (senderId > 0) {
      return {'@type': 'messageSenderUser', 'user_id': senderId};
    }
    return {'@type': 'messageSenderChat', 'chat_id': senderId};
  }

  /// True when the message sender is a deleted / unknown Telegram account.
  /// Such accounts cannot be banned (the server rejects `banChatMember`).
  Future<bool> isMessageSenderDeleted(ChatMessage message) async {
    final senderId = message.senderId;
    if (senderId == null || senderId <= 0) return false;
    try {
      final user = await TelegramEntityStore.shared.getUser(senderId);
      return TDParse.isDeletedUser(user);
    } catch (_) {
      return false;
    }
  }

  Future<void> _reportTelegramContent(ChatMessage message) async {
    final base = <String, dynamic>{
      '@type': 'reportChat',
      'chat_id': chatId,
      'message_ids': [message.id],
      'option_id': '',
      'text': 'Objectionable or abusive content reported from Navo.',
    };
    final result = await _query(base);
    if (result.type != 'reportChatResultOptionRequired') return;
    final options = result.objects('options') ?? const <Map<String, dynamic>>[];
    if (options.isEmpty) return;
    await _query({...base, 'option_id': options.first['id'] ?? ''});
  }

  void editMessageText(
    int id,
    String text, {
    List<Map<String, dynamic>> entities = const [],
  }) {
    final value = text.trim();
    ChatMessage? current = editingMessage?.id == id ? editingMessage : null;
    if (current == null) {
      for (final message in _allMessages) {
        if (message.id == id) {
          current = message;
          break;
        }
      }
    }
    final editCaption = current?.supportsCaptionEdit ?? false;
    // Plain text messages cannot be empty; captions may be cleared.
    if (value.isEmpty && !editCaption) return;

    final allEntities = <Map<String, dynamic>>[
      ...entities,
      ..._mentionEntitiesFor(value, entities),
    ];
    if (value.isNotEmpty) {
      _appendMissingCaptionMentions(value, allEntities);
      final enriched = _entitiesWithTdDetection(value, allEntities);
      allEntities
        ..clear()
        ..addAll(enriched);
    }

    final formatted = <String, dynamic>{
      '@type': 'formattedText',
      'text': value,
      if (allEntities.isNotEmpty) 'entities': allEntities,
    };

    if (editCaption) {
      _client.send({
        '@type': 'editMessageCaption',
        'chat_id': chatId,
        'message_id': id,
        'caption': formatted,
      });
    } else {
      _client.send({
        '@type': 'editMessageText',
        'chat_id': chatId,
        'message_id': id,
        'input_message_content': {
          '@type': 'inputMessageText',
          'text': formatted,
          'link_preview_options': {
            '@type': 'linkPreviewOptions',
            'is_disabled': false,
          },
          'clear_draft': false,
        },
      });
    }
    _replaceText(id, value, edited: true);
    if (editingMessage?.id == id) {
      editingMessage = null;
      // Restore the unsent draft that was parked when edit started. Do not
      // clear the remote draft — it was never overwritten during editing.
      if (_draftBeforeEdit != null) {
        draft = _draftBeforeEdit!;
        _draftFormattedText =
            _draftFormattedTextBeforeEdit ?? _draftBeforeEdit!;
        _draftFormattedEntities = _draftFormattedEntitiesBeforeEdit ?? const [];
      } else {
        draft = '';
        _draftFormattedText = '';
        _draftFormattedEntities = const [];
        _draftMentions.clear();
      }
      _draftBeforeEdit = null;
      _draftFormattedTextBeforeEdit = null;
      _draftFormattedEntitiesBeforeEdit = null;
      _lastSavedDraftText = draft;
      _lastSavedDraftReplyId = replyTo?.id;
      notifyListeners();
    }
  }

  /// 替换某条媒体消息的媒体（照片/视频/动图/文档），保留原 caption。
  /// 成功返回 true；失败返回 false（由调用方 toast）。
  Future<bool> replaceMessageMedia(
    int messageId, {
    required ComposerLocalMediaKind kind,
    required String path,
    String? captionText,
    List<Map<String, dynamic>>? captionEntities,
  }) async {
    ChatMessage? message;
    for (final m in _allMessages) {
      if (m.id == messageId) {
        message = m;
        break;
      }
    }
    if (message == null) return false;

    // A document album must remain a document album. Rejecting a mismatched
    // local kind before constructing inputMessageContent avoids a server
    // round-trip that would either fail or detach the member from the group.
    if (message.mediaAlbumId != 0 &&
        message.isAlbumFileMedia &&
        kind != ComposerLocalMediaKind.document) {
      return false;
    }
    if (!message.hasEditableMedia) return false;

    final caption = captionText ?? message.captionText;
    final entities = captionEntities ?? _captionEntityMaps(message);

    var uploadPath = path;
    var handedOff = false;
    try {
      final geometryCache = OutgoingMediaGeometryCache();
      if (kind == ComposerLocalMediaKind.photo) {
        uploadPath = await prepareLocalMediaPath(
          path,
          kind: kind,
          quality: MediaSendQuality.original,
          sendAsFile: false,
          geometryCache: geometryCache,
        );
      }
      final content = switch (kind) {
        ComposerLocalMediaKind.photo => await _photoContent(
          uploadPath,
          caption: caption,
          captionEntities: entities,
          geometryCache: geometryCache,
        ),
        ComposerLocalMediaKind.video => await _videoContent(
          path,
          caption: caption,
          captionEntities: entities,
        ),
        ComposerLocalMediaKind.animation => _animationContent(
          path,
          caption: caption,
          captionEntities: entities,
        ),
        ComposerLocalMediaKind.document => _documentContent(
          path,
          caption: caption,
          captionEntities: entities,
        ),
      };
      if (_isDisposed) return false;
      // Clipboard and prepared inputs must survive while TDLib needs the file.
      await OutgoingMediaFiles.handOff([uploadPath]);
      handedOff = true;
      await _query({
        '@type': 'editMessageMedia',
        'chat_id': chatId,
        'message_id': messageId,
        'input_message_content': content,
      });
      return true;
    } catch (_) {
      return false;
    } finally {
      if (!handedOff && uploadPath != path) {
        await OutgoingMediaFiles.release(uploadPath);
      }
    }
  }

  List<Map<String, dynamic>> _captionEntityMaps(ChatMessage message) => [
    for (final entity in message.textEntities) entity.toTdJson(),
  ];

  // MARK: - Paging

  /// 上滑加载更久的锚点：取窗口内第一条服务端消息（id > 0）。
  /// 本地待发送消息使用负 id，按 id 升序时会排到列表最前；若以其为锚点，
  /// getChatHistory 会错误地拉取“比待发送更早”的消息（即聊天顶部区域），
  /// 导致真正更久的历史整段被跳过。
  int _firstServerMessageId() {
    for (final m in _allMessages) {
      if (m.id > 0) return m.id;
    }
    return 0;
  }

  Future<bool> loadOlder() async => (await _loadOlderPage()).madeProgress;

  Future<ConversationPagingOutcome> _loadOlderPage({
    bool preserveNoProgressEdge = false,
  }) async {
    if (!canLoadOlder) return ConversationPagingOutcome.cancelled;
    final generation = _windowGeneration;
    _isLoadingOlder = true;
    try {
      return await _fetchHistoryPage(
        _firstServerMessageId(),
        0,
        _historyPageSize,
        isOlder: true,
        preserveNoProgressEdge: preserveNoProgressEdge,
      );
    } finally {
      if (generation == _windowGeneration) _isLoadingOlder = false;
    }
  }

  /// Page toward the chat tip after an unread / around-message open.
  Future<bool> loadNewer() async => (await _loadNewerPage()).madeProgress;

  Future<ConversationPagingOutcome> _loadNewerPage({
    bool preserveNoProgressEdge = false,
  }) async {
    if (!canLoadNewer) return ConversationPagingOutcome.cancelled;
    final generation = _windowGeneration;
    _isLoadingNewer = true;
    try {
      final beforeNewest = _allMessages.last.id;
      final beforeCount = _allMessages.length;
      // 纯边界锚定：恒以窗口最新消息为起点取更新页（offset=-99），
      // TDLib 保证返回连续窗口；瞬时空洞由本页自然自愈（一页覆盖 +99）。
      final fromId = beforeNewest;
      final outcome = await _fetchHistoryPage(
        fromId,
        _newerHistoryOffset,
        _historyPageSize,
        isNewer: true,
        preserveNoProgressEdge: preserveNoProgressEdge,
      );
      if (generation != _windowGeneration || _isDisposed) {
        return ConversationPagingOutcome.cancelled;
      }
      _refreshHasNewerHistory();
      if (!outcome.madeProgress) {
        // Keep retryable when still behind tip — one failed fetch must not
        // permanently disable loadNewer.
        notifyListeners();
        return outcome;
      }
      if (_allMessages.isNotEmpty &&
          _allMessages.last.id == beforeNewest &&
          _allMessages.length == beforeCount &&
          _windowBehindTip) {
        // 从最新处追平却一无所获：服务端最新游标已失效（最新消息被删除/
        // TTL 等），回退到窗口内实际最新，避免 _windowBehindTip 永久为
        // true 导致“已无新消息却定位不到底”。
        _serverLastMessageId = _allMessages.last.id;
        _refreshHasNewerHistory();
      }
      if (_allMessages.isNotEmpty &&
          _allMessages.last.id == beforeNewest &&
          _allMessages.length == beforeCount &&
          !_windowBehindTip) {
        _hasNewerHistory = false;
        notifyListeners();
      }
      return outcome;
    } finally {
      if (generation == _windowGeneration) _isLoadingNewer = false;
    }
  }

  Future<bool> loadLatestHistory({bool Function()? canCommit}) =>
      _loadLatestHistory(_ownedLifecycle(), canCommit: canCommit);

  Future<bool> _loadLatestHistory(
    _ChatLifecycleToken? owner, {
    bool Function()? canCommit,
    bool recoverUnreadOpening = false,
  }) async {
    final requestVersion = ++_targetWindowRequestGeneration;
    bool current() =>
        !_isDisposed &&
        requestVersion == _targetWindowRequestGeneration &&
        (owner == null || _isLifecycleCurrent(owner)) &&
        (canCommit?.call() ?? true);
    if (!current()) return false;
    final request = isThreadMode
        ? _threadHistoryRequest(
            fromMessageId: 0,
            offset: 0,
            limit: _historyPageSize,
          )
        : <String, dynamic>{
            '@type': 'getChatHistory',
            'chat_id': chatId,
            'from_message_id': 0,
            'offset': 0,
            'limit': _historyPageSize,
            'only_local': false,
          };
    try {
      final clientId = owner?.clientId ?? _client.requestClientId;
      final Map<String, dynamic> response;
      if (recoverUnreadOpening && !isThreadMode) {
        final result = await _historyRepository.localThenNetwork(
          _historyScope(clientId),
          {...request, 'only_local': true},
          request,
          isCurrent: current,
          minimumLocalMessages: 12,
        );
        if (!current()) return false;
        if (!result.succeeded) {
          historyFailure = result.status;
          return false;
        }
        _initialLatestPageWasLocal = result.fromLocal;
        response = result.response!;
      } else {
        response = await _queryTo(request, clientId);
      }
      if (!current()) return false;
      final page = _parseHistoryPage(response);
      if (recoverUnreadOpening) {
        _initialOpenMode = ChatInitialOpenMode.latest;
        clearUnreadDivider(notify: false);
        historyFailure = null;
        openTrace.stage('unread.recovered');
      }
      // Stage first. A failed request never destroys the readable window.
      _beginHistoryWindow();
      _allMessages = [];
      messages = [];
      anchoredHistory = false;
      _hasOlderHistory = page.isNotEmpty;
      _hasNewerHistory = false;
      _merge(page, notify: false);
      if (_allMessages.isNotEmpty) _serverLastMessageId = _allMessages.last.id;
      notifyTranscript();
      _scheduleHistoryHydration(page);
      return true;
    } catch (_) {
      if (recoverUnreadOpening && current()) {
        historyFailure ??= ConversationHistoryStatus.transientFailure;
      }
      return false;
    }
  }

  /// Fetches a normal latest page without touching the active message window.
  /// This lets getChat decide unread positioning while its common latest-open
  /// counterpart is already in flight.
  Future<List<ChatMessage>?> _prefetchInitialLatestPage(
    _ChatLifecycleToken lifecycle,
  ) async {
    final request = <String, dynamic>{
      '@type': 'getChatHistory',
      'chat_id': chatId,
      'from_message_id': 0,
      'offset': 0,
      'limit': _historyPageSize,
    };
    final result = await _historyRepository.localThenNetwork(
      _historyScope(lifecycle.clientId),
      {...request, 'only_local': true},
      {...request, 'only_local': false},
      isCurrent: () => _isLifecycleCurrent(lifecycle),
      minimumLocalMessages: 12,
    );
    if (!_isLifecycleCurrent(lifecycle)) return null;
    if (!result.succeeded) {
      historyFailure = result.status;
      return null;
    }
    historyFailure = null;
    _initialLatestPageWasLocal = result.request['only_local'] == true;
    if (!_initialLatestPageWasLocal) {
      _confirmedEmptyBotHistory =
          result.response?['messages'] is List &&
          (result.response!['messages'] as List).isEmpty;
    }
    return _parseHistoryPage(result.response!);
  }

  @visibleForTesting
  HistoryMergeDelta mergeHistoryPageForTesting(Map<String, dynamic> response) {
    final delta = _merge(_parseHistoryPage(response), notify: false);
    if (delta.changed) notifyTranscript();
    return delta;
  }

  ChatMessage? _parseHistoryMessage(Map<String, dynamic> raw) {
    final reconciled = _historyRepository.journal.reconcile(
      _lifecycleClientId ?? _client.requestClientId,
      chatId,
      raw,
    );
    if (reconciled == null) return null;
    final message = TDParse.message(reconciled);
    if (message != null) _historyChanges.remember(message, reconciled);
    return message;
  }

  List<ChatMessage> _parseHistoryPage(Map<String, dynamic> response) {
    final result = <ChatMessage>[];
    for (final raw
        in response.objects('messages') ?? const <Map<String, dynamic>>[]) {
      final message = TDParse.message(raw);
      if (message == null) continue;
      _historyChanges.remember(message, raw);
      result.add(message);
    }
    return result;
  }

  Future<void> _refreshInitialLatestPageFromNetwork(
    _ChatLifecycleToken lifecycle,
  ) async {
    if (!_isLifecycleCurrent(lifecycle) ||
        anchoredHistory ||
        shouldAnchorUnread) {
      return;
    }
    try {
      final result = await _historyRepository
          .fetch(_historyScope(lifecycle.clientId), {
            '@type': 'getChatHistory',
            'chat_id': chatId,
            'from_message_id': 0,
            'offset': 0,
            'limit': _historyPageSize,
            'only_local': false,
          }, isCurrent: () => _isLifecycleCurrent(lifecycle));
      if (!result.succeeded) return;
      final response = result.response!;
      if (!_isLifecycleCurrent(lifecycle) ||
          anchoredHistory ||
          shouldAnchorUnread) {
        return;
      }
      final page = _parseHistoryPage(response);
      if (page.isEmpty) return;
      final delta = _merge(page, notify: false);
      if (_allMessages.isNotEmpty) {
        _serverLastMessageId = _allMessages.last.id;
      }
      _hasNewerHistory = false;
      if (delta.changed) notifyTranscript();
      _scheduleHistoryHydration(page);
    } catch (_) {}
  }

  /// Commits the staged latest page after header fields have selected the
  /// latest-open policy. Keep this path equivalent to [_loadLatestHistory],
  /// except its network work has already completed.
  Future<void> _commitInitialLatestPrefetch(
    List<ChatMessage> page,
    _ChatLifecycleToken lifecycle,
  ) async {
    if (!_isLifecycleCurrent(lifecycle)) return;
    _beginHistoryWindow();
    anchoredHistory = false;
    _hasNewerHistory = false;

    _allMessages = [];
    messages = [];
    _rowIdentity.clear();
    _hasOlderHistory = page.isNotEmpty;
    if (page.isEmpty) {
      notifyTranscript();
      return;
    }
    _merge(page, notify: false);
    _serverLastMessageId = _allMessages.last.id;
    _hasNewerHistory = false;
    // Commit the first usable page immediately. A short local window must not
    // hold the entire chat behind a second history round trip.
    notifyTranscript();
    _scheduleHistoryHydration(_allMessages);
    // Short-page top-up is queued after the first readable frame.
  }

  void _refreshHasNewerHistory() {
    if (_allMessages.isEmpty) {
      _hasNewerHistory = false;
      return;
    }
    // 只有窗口真的落后于最新时才表示“有更新的消息可拉”。删除消息留下的
    // id 空洞不代表有更新消息：删除消息很多的聊天如果也把缺口算作
    // hasNewer，底部箭头会永远显示、拉不到底。
    if (_windowBehindTip) {
      _hasNewerHistory = true;
      return;
    }
    final serverLast = _serverLastMessageId;
    if (serverLast != null && serverLast > 0) {
      _hasNewerHistory = false;
      // 已追平到最新：跳转/锚定已完成，解除 anchored 状态，
      // 否则（通知/深链打开的私聊等）右下角箭头永远显示、无法进入
      // “已到底部”状态。
      if (anchoredHistory &&
          _allMessages.isNotEmpty &&
          _allMessages.last.id >= serverLast) {
        anchoredHistory = false;
      }
      return;
    }
    // Unknown tip after around-open: keep paging until an empty newer fetch.
    if (anchoredHistory) _hasNewerHistory = true;
  }

  bool get _windowBehindTip {
    final serverLast = _serverLastMessageId;
    if (serverLast == null || serverLast <= 0 || _allMessages.isEmpty) {
      return false;
    }
    return _allMessages.last.id < serverLast;
  }

  // MARK: - Header

  /// Reuse account-scoped TDLib entities already populated by the chat list.
  /// This makes the subtitle and title badges available in the route's first
  /// frame; authoritative queries still refresh them after content reveal.
  void _primeCachedHeaderForFirstFrame() {
    final entities = TelegramEntityStore.shared;
    final cachedChat = entities.cached(TelegramEntityType.chat, chatId);
    if (cachedChat != null) {
      _applyChatHeaderBasics(cachedChat);
      _initialChatSnapshot = Map<String, dynamic>.from(cachedChat);
      // A full TDLib chat entity already carries the read boundary needed to
      // choose latest vs unread. Routes opened by ID (notification/link/search)
      // must not block history on a duplicate 2-second getChat request.
      if (!isThreadMode) _hasInitialReadSnapshot = true;
    }

    final userId = peerUserId;
    if (userId != null) {
      final user = entities.cached(TelegramEntityType.user, userId);
      if (user != null) {
        final name = TDParse.userName(user);
        if (name.isNotEmpty) peerTitle = name;
        peerIsBot = _isBotUser(user);
        peerBotActiveUserCount = peerIsBot
            ? TDParse.botActiveUserCount(user)
            : 0;
        peerOnline = TDParse.isUserOnline(user);
        peerStatusText = peerIsBot && peerBotActiveUserCount > 0
            ? TDParse.botMonthlyActiveUsersLabelForCount(peerBotActiveUserCount)
            : TDParse.userStatus(user);
        peerPhoto ??= TDParse.smallPhoto(user.obj('profile_photo'));
        _applyPeerUserState(user);
      }
    }

    onlineMemberCount = entities.onlineMemberCount(chatId) ?? onlineMemberCount;
    final basicGroupId = peerBasicGroupId;
    if (basicGroupId != null) {
      memberCount =
          entities.memberCount(TelegramEntityType.basicGroup, basicGroupId) ??
          memberCount;
      final group = entities.cached(
        TelegramEntityType.basicGroup,
        basicGroupId,
      );
      if (group != null) {
        memberCount =
            entities.memberCount(TelegramEntityType.basicGroup, basicGroupId) ??
            group.integer('member_count') ??
            memberCount;
        _applyGroupStatus(group.obj('status'));
      }
    }

    final supergroupId = peerSupergroupId;
    if (supergroupId != null) {
      memberCount =
          entities.memberCount(TelegramEntityType.supergroup, supergroupId) ??
          memberCount;
      final group = entities.cached(
        TelegramEntityType.supergroup,
        supergroupId,
      );
      if (group != null) {
        memberCount =
            entities.memberCount(TelegramEntityType.supergroup, supergroupId) ??
            group.integer('member_count') ??
            memberCount;
        _broadcastGroup =
            group.boolean('is_broadcast_group') ?? _broadcastGroup;
        isChannel = group.boolean('is_channel') ?? isChannel;
        isDirectMessagesGroup =
            group.boolean('is_direct_messages_group') ?? isDirectMessagesGroup;
        if (isDirectMessagesGroup) isChannel = false;
        isForum = isForum || (group.boolean('is_forum') ?? false);
        _applyGroupStatus(group.obj('status'));
      }
    }
  }

  /// Critical path: await [getChat] only, then kick off peer enrichment in
  /// parallel. History load can start as soon as this returns.
  Future<bool> _loadChatHeader([
    _ChatLifecycleToken? requestedLifecycle,
  ]) async {
    final lifecycle = requestedLifecycle ?? _ownedLifecycle();
    if (lifecycle != null && !_isLifecycleCurrent(lifecycle)) return false;
    final markupRevision = _replyMarkupRevision;
    final checkpoint = TelegramEntityStore.shared.chatCheckpoint(chatId);
    Map<String, dynamic> chat;
    try {
      // Join-request approvals update TDLib asynchronously.  A chat page is
      // short-lived, so its initial header must not resurrect a cached
      // `pending_join_requests` value after the user has just handled it.
      // The fresh response also refreshes the shared entity-store entry for
      // the chat list and a subsequent re-entry.
      chat = await queryInitialChatMetadata(
        isCurrent: () =>
            !_isDisposed &&
            (lifecycle == null || _isLifecycleCurrent(lifecycle)),
        query: () => lifecycle == null
            ? TelegramEntityStore.shared.getChat(chatId)
            : _queryTo(
                {'@type': 'getChat', 'chat_id': chatId},
                lifecycle.clientId,
                timeout: const Duration(seconds: 2),
              ),
      );
      initialMetadataConnectionError = false;
      // Topic history requires the supergroup capability, not view_as_topics.
      // Only this routing prerequisite participates in the initial barrier.
      final type = chat.obj('type');
      final groupId = type?.int64('supergroup_id');
      if (isThreadMode &&
          !isDirectMessagesTopic &&
          type?.type == 'chatTypeSupergroup' &&
          groupId != null) {
        final cached = TelegramEntityStore.shared.cached(
          TelegramEntityType.supergroup,
          groupId,
        );
        final group =
            cached ??
            await queryInitialChatMetadata(
              isCurrent: () =>
                  !_isDisposed &&
                  (lifecycle == null || _isLifecycleCurrent(lifecycle)),
              query: () => _queryTo(
                {'@type': 'getSupergroup', 'supergroup_id': groupId},
                lifecycle?.clientId ?? _client.requestClientId,
                timeout: const Duration(seconds: 2),
              ),
            );
        if (group == null ||
            _isDisposed ||
            (lifecycle != null && !_isLifecycleCurrent(lifecycle))) {
          return false;
        }
        TelegramEntityStore.shared.put(
          TelegramEntityType.supergroup,
          groupId,
          group,
        );
        isForum = group.boolean('is_forum') ?? isForum;
      }
    } catch (error) {
      if (_isDisposed) return false;
      if (lifecycle != null && !_isLifecycleCurrent(lifecycle)) return false;
      initialMetadataConnectionError = isTransientChatReadError(error);
      return false;
    }
    if (lifecycle != null && !_isLifecycleCurrent(lifecycle)) return false;
    // Seeding is safe only after confirming that the initiating account is
    // still active; TelegramEntityStore.put scopes values to the active slot.
    if (lifecycle != null) {
      chat = TelegramEntityStore.shared.mergeChatResponse(
        chatId,
        chat,
        checkpoint,
      );
      TelegramEntityStore.shared.put(TelegramEntityType.chat, chatId, chat);
    }
    ChatStateStore.shared.seedChat(chat, accountSlot: lifecycle?.slot);
    chat =
        ChatStateStore.shared
            .state(chatId, accountSlot: lifecycle?.slot)
            ?.raw ??
        chat;
    _applyChatHeaderBasics(
      chat,
      applyReplyMarkup: markupRevision == _replyMarkupRevision,
    );
    notifyListeners();
    _initialChatSnapshot = Map<String, dynamic>.from(chat);
    // Enrichment is not part of the first-readable-content barrier.
    if (_postOpenWorkStarted ||
        (_isPublicChat == null &&
            chat.obj('type')?.type == 'chatTypeSupergroup')) {
      _startHeaderEnrichment(_initialChatSnapshot!);
    }
    // Pinned load deferred to after initialLoaded (see onAppear).
    return true;
  }

  void _startHeaderEnrichment(Map<String, dynamic> chat) {
    if (_headerEnrichmentStarted || _isDisposed) return;
    _headerEnrichmentStarted = true;
    unawaited(_enrichChatHeader(chat));
  }

  void _applyChatHeaderBasics(
    Map<String, dynamic> chat, {
    bool applyReplyMarkup = true,
  }) {
    _applyConversationAppearance(chat);
    hasProtectedContent =
        chat.boolean('has_protected_content') ?? hasProtectedContent;
    final markupId = chat.int64('reply_markup_message_id');
    if (applyReplyMarkup && markupId != null) {
      _updateDefaultReplyMarkup(markupId);
    }
    if (chat.containsKey('last_message')) {
      _confirmedChatTipId = chat.obj('last_message')?.int64('id');
    }
    peerTitle = chat.str('title') ?? peerTitle;
    peerPhoto = TDParse.smallPhoto(chat.obj('photo'));
    lastReadOutboxId = chat.int64('last_read_outbox_message_id') ?? 0;
    lastReadInboxId = chat.int64('last_read_inbox_message_id') ?? 0;
    unreadCount = chat.integer('unread_count') ?? 0;
    unreadMentionCount = chat.integer('unread_mention_count') ?? 0;
    unreadReactionCount = chat.integer('unread_reaction_count') ?? 0;
    isMarkedUnread = chat.boolean('is_marked_as_unread') ?? false;
    isMuted = (chat.obj('notification_settings')?.integer('mute_for') ?? 0) > 0;
    // A presentation preference isn't the supergroup's forum capability.
    // In particular, refreshing a header must not erase the forum identity
    // supplied by the topic-list route before its history request starts.
    final chatType = chat.obj('type');
    Map<String, dynamic>? group;
    if (chatType?.type == 'chatTypeSupergroup') {
      final groupId = chatType?.int64('supergroup_id');
      group = groupId == null
          ? null
          : TelegramEntityStore.shared.cached(
              TelegramEntityType.supergroup,
              groupId,
            );
      if (group != null) _applySupergroupVisibility(group);
      isDirectMessagesGroup =
          group?.boolean('is_direct_messages_group') ?? isDirectMessagesGroup;
      isAdministeredDirectMessagesGroup =
          group?.boolean('is_administered_direct_messages_group') ??
          isAdministeredDirectMessagesGroup;
      hasDirectMessages =
          group?.boolean('has_direct_messages_group') ?? hasDirectMessages;
      // chatTypeSupergroup already carries the channel identity. Never publish
      // an ordinary-group frame while waiting for getSupergroup enrichment.
      isChannel =
          !isDirectMessagesGroup &&
          (chatType?.boolean('is_channel') ??
              group?.boolean('is_channel') ??
              isChannel);
      isForum =
          group?.boolean('is_forum') ??
          (isForum || (chat.boolean('view_as_topics') ?? false));
    } else {
      isForum = false;
      isChannel = false;
    }
    _refreshTopicReadScope();
    messageAutoDeleteTime = _autoDeleteSeconds(chat);
    _setPaidMessageStarCount(_paidMessageStars(chat), notify: false);
    if (!isThreadMode)
      _applyRemoteDraft(chat.obj('draft_message'), force: true);
    final kind = TDParse.chatKind(chat);
    isGroup = kind == ChatKind.group || kind == ChatKind.channel;
    _primeLastMessage(chat);

    _chatSendPermissions = ChatSendPermissions.fromTd(chat.obj('permissions'));
    if (_memberStatusType == null) sendPermissions = _chatSendPermissions;
    _chatCanPin = chat.obj('permissions')?.boolean('can_pin_messages') ?? true;
    // This model belongs to one chat. Keep known membership, peer and send
    // state until authoritative enrichment replaces it, rather than briefly
    // restoring permissive defaults on every lightweight header refresh.
    _setChatActionBar(ChatActionBarInfo.fromJson(chat.obj('action_bar')));

    final type = chat.obj('type');
    switch (type?.type) {
      case 'chatTypePrivate':
        peerUserId = type?.int64('user_id');
        canPinMessages = true;
        final uid = peerUserId;
        if (uid != null && meId != null && uid == meId) {
          peerTitle = AppStrings.t(AppStringKeys.savedMessagesTitle);
        }
      case 'chatTypeSecret':
        isSecretChat = true;
        canPinMessages = false;
        canSendMessages = sendPermissions.any && _privateSendAllowed;
        peerUserId = type?.int64('user_id');
        secretChatId =
            type?.integer('secret_chat_id') ?? type?.int64('secret_chat_id');
      case 'chatTypeBasicGroup':
        _isPublicChat = false;
        peerBasicGroupId = type?.int64('basic_group_id');
        final groupId = peerBasicGroupId;
        group = groupId == null
            ? null
            : TelegramEntityStore.shared.cached(
                TelegramEntityType.basicGroup,
                groupId,
              );
      case 'chatTypeSupergroup':
        peerSupergroupId = type?.int64('supergroup_id');
    }
    final status = group?.obj('status');
    if (status != null) _applyGroupStatus(status);
  }

  @visibleForTesting
  void applyChatHeaderForTesting(Map<String, dynamic> chat) =>
      _applyChatHeaderBasics(chat);

  /// Peer / membership details — not required to start history fetch.
  Future<void> _enrichChatHeader(Map<String, dynamic> chat) async {
    final owner = _ownedLifecycle();
    if (owner == null || !_isLifecycleCurrent(owner)) return;
    Future<Map<String, dynamic>> query(Map<String, dynamic> request) =>
        _queryHeader(owner, request);
    final type = chat.obj('type');
    switch (type?.type) {
      case 'chatTypePrivate':
        final uid = peerUserId ?? type?.int64('user_id');
        peerUserId = uid;
        if (uid != null) {
          try {
            if (meId == null) {
              final me = await query({'@type': 'getMe'});
              meId ??= me.int64('id');
            }
            if (uid == meId) {
              peerTitle = AppStrings.t(AppStringKeys.savedMessagesTitle);
            }
          } catch (_) {}
          if (!_isLifecycleCurrent(owner)) return;
          try {
            final user = await query({'@type': 'getUser', 'user_id': uid});
            peerIsBot = _isBotUser(user);
            peerBotActiveUserCount = peerIsBot
                ? TDParse.botActiveUserCount(user)
                : 0;
            peerOnline = TDParse.isUserOnline(user);
            peerStatusText = peerIsBot && peerBotActiveUserCount > 0
                ? TDParse.botMonthlyActiveUsersLabelForCount(
                    peerBotActiveUserCount,
                  )
                : TDParse.userStatus(user);
            _applyPeerUserState(user);
          } catch (_) {}
          if (!_isLifecycleCurrent(owner)) return;
          unawaited(_loadPrivatePaidMessageInfo(uid));
          unawaited(_loadPrivatePeerFullInfo(uid));
        }
      case 'chatTypeSecret':
        isSecretChat = true;
        canPinMessages = false;
        canSendMessages = sendPermissions.any && _privateSendAllowed;
        peerUserId = type?.int64('user_id') ?? peerUserId;
        secretChatId =
            type?.integer('secret_chat_id') ??
            type?.int64('secret_chat_id') ??
            secretChatId;
        final secretUid = peerUserId;
        if (secretUid != null) {
          try {
            final user = await query({
              '@type': 'getUser',
              'user_id': secretUid,
            });
            final name = TDParse.userName(user);
            if (name.isNotEmpty) peerTitle = name;
            peerOnline = TDParse.isUserOnline(user);
            peerStatusText = TDParse.userStatus(user);
            peerPhoto ??= TDParse.smallPhoto(user.obj('profile_photo'));
            _applyPeerUserState(user);
          } catch (_) {}
          if (!_isLifecycleCurrent(owner)) return;
          unawaited(_loadPrivatePeerFullInfo(secretUid));
        }
        unawaited(_loadSecretChatState());
      case 'chatTypeBasicGroup':
        final gid = type?.int64('basic_group_id') ?? peerBasicGroupId;
        peerBasicGroupId = gid;
        if (gid != null) {
          try {
            final bg = await query({
              '@type': 'getBasicGroup',
              'basic_group_id': gid,
            });
            memberCount =
                TelegramEntityStore.shared.memberCount(
                  TelegramEntityType.basicGroup,
                  gid,
                ) ??
                bg.integer('member_count') ??
                memberCount;
            _applyGroupStatus(bg.obj('status'));
          } catch (_) {}
          if (!_isLifecycleCurrent(owner)) return;
          unawaited(_loadBasicGroupFullInfo(gid));
        }
      case 'chatTypeSupergroup':
        final sgid = type?.int64('supergroup_id') ?? peerSupergroupId;
        peerSupergroupId = sgid;
        if (sgid != null) {
          try {
            final sg = await query({
              '@type': 'getSupergroup',
              'supergroup_id': sgid,
            });
            memberCount =
                TelegramEntityStore.shared.memberCount(
                  TelegramEntityType.supergroup,
                  sgid,
                ) ??
                memberCount;
            _applySupergroupVisibility(sg);
            isChannel = sg.boolean('is_channel') ?? false;
            isDirectMessagesGroup =
                sg.boolean('is_direct_messages_group') ?? false;
            isAdministeredDirectMessagesGroup =
                sg.boolean('is_administered_direct_messages_group') ?? false;
            hasDirectMessages =
                sg.boolean('has_direct_messages_group') ?? false;
            if (isDirectMessagesGroup) isChannel = false;
            isForum = isForum || (sg.boolean('is_forum') ?? false);
            _groupJoinByRequest = sg.boolean('join_by_request') ?? false;
            _setPaidMessageStarCount(_paidMessageStars(sg), notify: false);
            _applyGroupStatus(sg.obj('status'));
            final badges = TDParse.verificationBadges(sg);
            peerIsVerified = badges.verified;
            peerIsScam = badges.scam;
            peerIsFake = badges.fake;
            peerBrandEmojiId = badges.brandEmojiId;
          } catch (_) {}
          if (!_isLifecycleCurrent(owner)) return;
          unawaited(_loadSupergroupFullInfo(sgid));
        }
    }
    if (isForum) {
      unawaited(loadForumTopics());
    } else if (forumTopics.isNotEmpty || forumTopicsLoading) {
      forumTopicsLoading = false;
      forumTopics = const [];
    }
    if (isAdministeredDirectMessagesGroup) {
      unawaited(loadDirectMessagesTopics());
    } else if (dmTopics.isNotEmpty || dmTopicsLoading) {
      dmTopicsLoading = false;
      dmTopics = const [];
    }
    // `is_direct_messages_group` arrives with supergroup enrichment, after
    // the first lightweight chrome pass. Re-evaluate pins now so an aggregate
    // channel-DM view cannot briefly keep a chat-wide pin, and a selected
    // sender topic uses its own topic_id filter.
    if (isForum || isDirectMessagesGroup) {
      unawaited(_loadPinnedMessage(_ownedLifecycle()));
    }
    _applyPendingJoinRequests(chat.obj('pending_join_requests'));
    notifyListeners();
    _startChannelViewsRefresh(_ownedLifecycle());
  }

  void _applyPendingJoinRequests(Map<String, dynamic>? info) {
    if (!canManageJoinRequests) {
      pendingJoinRequestCount = 0;
      return;
    }
    pendingJoinRequestCount = info?.integer('total_count') ?? 0;
  }

  void _primeLastMessage(Map<String, dynamic> chat) {
    final lastRaw = chat.obj('last_message');
    final lastMessage = lastRaw == null ? null : TDParse.message(lastRaw);
    if (lastMessage == null) return;
    _serverLastMessageId = lastMessage.id;
    // Do not merge tip into the transcript here. History load owns the
    // window; early tip merge before around-unread creates middle holes.
  }

  Future<void> _loadSecretChatState() async {
    final owner = _ownedLifecycle();
    if (owner == null || !_isLifecycleCurrent(owner)) return;
    final sid = secretChatId;
    if (sid == null) return;
    try {
      final secret = await _queryHeader(owner, {
        '@type': 'getSecretChat',
        'secret_chat_id': sid,
      });
      _applySecretChat(secret);
    } catch (_) {}
  }

  void _applySecretChat(Map<String, dynamic> secret) {
    secretChatState = secret.obj('state')?.type ?? secret.str('state');
    switch (secretChatState) {
      case 'secretChatStatePending':
        canSendMessages = false;
        sendDisabledReason = AppStrings.t(AppStringKeys.secretChatPending);
        peerStatusText = AppStrings.t(AppStringKeys.secretChatPending);
      case 'secretChatStateClosed':
        canSendMessages = false;
        sendDisabledReason = AppStrings.t(AppStringKeys.secretChatClosed);
        peerStatusText = AppStrings.t(AppStringKeys.secretChatClosed);
      case 'secretChatStateReady':
        canSendMessages = sendPermissions.any && _privateSendAllowed;
        if (sendDisabledReason ==
                AppStrings.t(AppStringKeys.secretChatPending) ||
            sendDisabledReason ==
                AppStrings.t(AppStringKeys.secretChatClosed)) {
          sendDisabledReason = '';
        }
      default:
        break;
    }
  }

  Future<void> _refreshMessageFromContent(
    int messageId,
    Map<String, dynamic> content,
  ) async {
    // Apply recognition updates directly; a failed or late getMessage must not
    // lose a partial/final transcription delivered by updateMessageContent.
    if (content.type == 'messageVoiceNote') {
      final previous = _messageById(messageId);
      if (previous != null && previous.voice != null) {
        previous.voice = TDParse.voiceAttachment(content);
        previous.mediaCaption = TDParse.mediaCaption(content);
        previous.text = TDParse.messageText(content);
        previous.textEntities = TDParse.messageTextEntities(content);
        previous.customEmoji = TDParse.customEmojiEntitiesFrom(
          previous.textEntities,
        );
        messages = List<ChatMessage>.of(messages);
        notifyTranscript();
        return;
      }
    }
    if (content.type == 'messageWidget') {
      final message = _messageById(messageId);
      if (message != null) {
        message.contentType = content.type;
        message.htmlWidget = TDParse.htmlWidgetAttachment(content);
        message.mediaCaption = TDParse.mediaCaption(content);
        message.captionAboveMedia =
            content.boolean('show_caption_above_media') ?? false;
        _replaceText(
          messageId,
          message.mediaCaption ?? '',
          entities: TDParse.messageTextEntities(content),
          customEmoji: TDParse.customEmojiEntitiesForContent(content),
        );
      }
      return;
    }
    // Scoreboards arrive as complete game content; apply the authoritative
    // update immediately instead of racing a second getMessage response.
    if (content.type == 'messageGame') {
      final message = _messageById(messageId);
      if (message != null) {
        message.contentType = content.type;
        message.game = TDParse.gameAttachment(content);
        _replaceText(
          messageId,
          content.obj('game')?.obj('text')?.str('text') ?? '',
          entities: TDParse.messageTextEntities(content),
          customEmoji: TDParse.customEmojiEntitiesForContent(content),
        );
      }
      return;
    }
    // Full re-fetch so media / expired secret content replaces placeholders.
    if (TDParse.isServiceContent(content.type)) {
      final previous = _messageById(messageId);
      if (previous != null) {
        previous.isService = true;
        previous.contentType = content.type;
        previous.serviceEvent = ServiceMessageEvent.fromJson(content, {
          '@type': (previous.senderId ?? 0) < 0
              ? 'messageSenderChat'
              : 'messageSenderUser',
          (previous.senderId ?? 0) < 0 ? 'chat_id' : 'user_id':
              previous.senderId,
        }, topicId: previous.serviceEvent?.topicId);
        previous.text = TDParse.serviceText(content, isChannel: isChannel);
        previous.richBlocks = TDParse.serviceTextBlocks(content);
        messages = List<ChatMessage>.of(messages);
        notifyTranscript();
        return;
      }
    }
    try {
      final raw = await _query({
        '@type': 'getMessage',
        'chat_id': chatId,
        'message_id': messageId,
      });
      final parsed = TDParse.message(raw);
      if (parsed != null) {
        _replaceMessage(messageId, parsed);
        return;
      }
    } catch (_) {}

    if (content.type == 'messageChecklist') {
      final idx = _allMessages.indexWhere((m) => m.id == messageId);
      if (idx >= 0) {
        final m = _allMessages[idx];
        m.checklist = TDParse.checklistAttachment(content);
        m.text = TDParse.messageText(content);
        m.textEntities = TDParse.messageTextEntities(content);
        m.customEmoji = TDParse.customEmojiEntitiesFrom(m.textEntities);
        m.contentType = content.type;
        // 新列表身份使 transcript 的 identical() 缓存失效，内容立即刷新。
        messages = List<ChatMessage>.of(messages);
        notifyTranscript();
      }
      return;
    }
    if (content.type == 'messagePoll') {
      final idx = _allMessages.indexWhere((m) => m.id == messageId);
      if (idx >= 0) {
        final m = _allMessages[idx];
        m.poll = TDParse.pollAttachment(content);
        m.text = TDParse.messageText(content);
        m.textEntities = TDParse.messageTextEntities(content);
        m.customEmoji = TDParse.customEmojiEntitiesFrom(m.textEntities);
        m.contentType = content.type;
        // 新列表身份使 transcript 的 identical() 缓存失效，内容立即刷新。
        messages = List<ChatMessage>.of(messages);
        notifyTranscript();
      }
      return;
    }
    _messageById(messageId)?.captionAboveMedia =
        content.boolean('show_caption_above_media') ?? false;
    _replaceText(
      messageId,
      TDParse.messageText(content),
      entities: TDParse.messageTextEntities(content),
      customEmoji: TDParse.customEmojiEntitiesForContent(content),
      linkPreview: TDParse.linkPreview(content.obj('link_preview')),
      updateLinkPreview: true,
      mediaCaption: TDParse.mediaCaption(content),
      updateMediaCaption: true,
    );
  }

  void _replaceMessage(int messageId, ChatMessage next) {
    final allIndex = _allMessages.indexWhere((m) => m.id == messageId);
    if (allIndex < 0) {
      _merge([next]);
      return;
    }
    final prev = _allMessages[allIndex];
    _inheritOutgoingMediaPath(prev, next);
    next.mergeReplyQuoteSnapshotFrom(prev);
    next
      ..reactions = prev.reactions
      ..forwardOrigin = next.forwardOrigin ?? prev.forwardOrigin
      ..forwardAuthorSignature =
          next.forwardAuthorSignature ?? prev.forwardAuthorSignature
      ..forwardFromUserId = next.forwardFromUserId ?? prev.forwardFromUserId
      ..forwardFromChatId = next.forwardFromChatId ?? prev.forwardFromChatId
      ..forwardFromMessageId =
          next.forwardFromMessageId ?? prev.forwardFromMessageId
      ..senderName = prev.senderName ?? next.senderName
      ..senderPhoto = prev.senderPhoto ?? next.senderPhoto
      ..senderRole = prev.senderRole ?? next.senderRole;
    // updateMessageContent 重解析可能带回更小的照片尺寸（缩略图/占位），
    // 与 _merge 保持一致：保留已展示的较大尺寸，避免气泡/相册布局在
    // 跳转或内容刷新时被“重新约束”导致图片尺寸跳动。
    _preserveMediaLayoutSize(prev, next);
    _allMessages[allIndex] = next;
    _applyKeywordFilter();
  }

  Future<void> _loadSupergroupFullInfo(int supergroupId) async {
    final owner = _ownedLifecycle();
    if (owner == null || !_isLifecycleCurrent(owner)) return;
    Future<Map<String, dynamic>> query(Map<String, dynamic> request) =>
        _queryHeader(owner, request);
    try {
      final full = await query({
        '@type': 'getSupergroupFullInfo',
        'supergroup_id': supergroupId,
      });
      if (!_isLifecycleCurrent(owner) || supergroupId != peerSupergroupId)
        return;
      _setBoostAccess(full);
      memberCount =
          TelegramEntityStore.shared.memberCount(
            TelegramEntityType.supergroup,
            supergroupId,
          ) ??
          full.integer('member_count') ??
          memberCount;
      _setPaidMessageStarCount(_paidMessageStars(full), notify: false);
      directMessagesChatId = full.int64('direct_messages_chat_id') ?? 0;
      _paidMediaAllowed = full.boolean('has_paid_media_allowed') ?? false;
      canEnablePaidMessages = full.boolean('can_enable_paid_messages') ?? false;
      // Official: `/` command suggestions come from the group full info. Pure
      // broadcast channels never get a command pool (Android excludes them).
      final commands = isChannel
          ? const <BotCommandOption>[]
          : _parseBotCommands(full.objects('bot_commands'));
      unawaited(_setGroupBotCommands(commands));
      notifyListeners();
    } catch (_) {}
    if (!_isLifecycleCurrent(owner)) return;
  }

  Future<void> _loadBasicGroupFullInfo(int groupId) async {
    final owner = _ownedLifecycle();
    if (owner == null || !_isLifecycleCurrent(owner)) return;
    Future<Map<String, dynamic>> query(Map<String, dynamic> request) =>
        _queryHeader(owner, request);
    try {
      final full = await query({
        '@type': 'getBasicGroupFullInfo',
        'basic_group_id': groupId,
      });
      memberCount =
          TelegramEntityStore.shared.memberCount(
            TelegramEntityType.basicGroup,
            groupId,
          ) ??
          full.integer('member_count') ??
          memberCount;
      unawaited(
        _setGroupBotCommands(_parseBotCommands(full.objects('bot_commands'))),
      );
      notifyListeners();
    } catch (_) {}
    if (!_isLifecycleCurrent(owner)) return;
  }

  Future<void> _loadPrivatePaidMessageInfo(int userId) async {
    final owner = _ownedLifecycle();
    if (owner == null || !_isLifecycleCurrent(owner)) return;
    Future<Map<String, dynamic>> query(Map<String, dynamic> request) =>
        _queryHeader(owner, request);
    var next = 0;
    var resolved = false;
    try {
      final full = await query({'@type': 'getUserFullInfo', 'user_id': userId});
      next = _paidMessageStars(full);
      resolved = true;
    } catch (_) {}
    if (!_isLifecycleCurrent(owner)) return;
    // Authoritative for "does this peer still require Stars?" — full info can
    // lag behind `updateUser.paid_message_star_count` after they disable it.
    try {
      final result = await query({
        '@type': 'canSendMessageToUser',
        'user_id': userId,
        'only_local': false,
      });
      resolved = true;
      if (result.type == 'canSendMessageToUserResultUserHasPaidMessages') {
        next = _paidMessageStars(result);
      } else {
        next = 0;
      }
    } catch (_) {}
    if (!_isLifecycleCurrent(owner)) return;
    if (resolved) _setPaidMessageStarCount(next);
  }

  Future<void> loadForumTopics() async {
    if (!isForum || forumTopicsLoading) return;
    final owner = _ownedLifecycle();
    if (owner == null || !_isLifecycleCurrent(owner)) return;
    forumTopicsLoading = true;
    _forumTopicsError = null;
    notifyListeners();
    try {
      final raw = await readForumTopics(
        chatId,
        (request) => _queryTo(request, owner.clientId),
        () => _isLifecycleCurrent(owner),
      );
      if (!_isLifecycleCurrent(owner)) return;
      final topics = <ForumTopicOption>[];
      for (final topic in raw) {
        final info = topic.obj('info') ?? topic;
        final id = _forumTopicId(topic, info);
        if (id == null || id == 0) continue;
        final name =
            info.str('name') ??
            topic.str('name') ??
            AppStrings.t(AppStringKeys.topicChatTopicTitle);
        final icon = info.obj('icon') ?? topic.obj('icon');
        topics.add(
          ForumTopicOption(
            id: id,
            name: name,
            iconCustomEmojiId:
                icon?.int64('custom_emoji_id') ??
                info.int64('icon_custom_emoji_id') ??
                topic.int64('icon_custom_emoji_id') ??
                0,
            iconColor:
                icon?.integer('color') ??
                info.integer('icon_color') ??
                topic.integer('icon_color') ??
                0,
            isClosed:
                info.boolean('is_closed') ??
                topic.boolean('is_closed') ??
                false,
            isGeneral:
                info.boolean('is_general') ??
                topic.boolean('is_general') ??
                false,
            isHidden:
                info.boolean('is_hidden') ??
                topic.boolean('is_hidden') ??
                false,
            isPinned: topic.boolean('is_pinned') ?? false,
            creatorId:
                info.obj('creator_id')?.int64('user_id') ??
                info.obj('creator_id')?.int64('chat_id') ??
                topic.obj('creator_id')?.int64('user_id') ??
                topic.obj('creator_id')?.int64('chat_id') ??
                0,
            unreadCount:
                topic.integer('unread_count') ??
                info.integer('unread_count') ??
                0,
            lastReadInboxMessageId:
                topic.int64('last_read_inbox_message_id') ??
                info.int64('last_read_inbox_message_id') ??
                0,
            isMarkedAsUnread:
                topic.boolean('is_marked_as_unread') ??
                info.boolean('is_marked_as_unread') ??
                false,
          ),
        );
      }
      forumTopics = topics;
      _refreshTopicReadScope();
    } catch (error) {
      if (!_isLifecycleCurrent(owner)) return;
      _forumTopicsError = error;
    } finally {
      if (_isLifecycleCurrent(owner)) {
        forumTopicsLoading = false;
        _applyForumTopicSendState();
        notifyListeners();
      }
    }
  }

  /// Loads the per-sender topic list of a channel direct messages group
  /// (owner side). Topics arrive through updateDirectMessagesChatTopic.
  Future<void> loadDirectMessagesTopics() async {
    if (!isAdministeredDirectMessagesGroup || dmTopicsLoading) return;
    final owner = _ownedLifecycle();
    if (owner == null || !_isLifecycleCurrent(owner)) return;
    dmTopicsLoading = true;
    _dmTopicsError = null;
    notifyListeners();
    try {
      final cached = _dmTopicsByChat[_dmCacheKey];
      if (cached != null && cached.isNotEmpty && dmTopics.isEmpty) {
        dmTopics = cached;
        final names = _dmSenderNamesByChat[_dmCacheKey];
        for (final topic in dmTopics) {
          final cachedName = names?[topic.senderId];
          if (cachedName != null && cachedName.isNotEmpty) {
            topic.senderName = cachedName;
          }
        }
        _refreshTopicReadScope();
        notifyListeners();
      }
      await _queryHeader(owner, {
        '@type': 'openChat',
        'chat_id': chatId,
      }).timeout(const Duration(seconds: 5));
      if (!_isLifecycleCurrent(owner)) return;
      await _queryHeader(owner, {
        '@type': 'loadDirectMessagesChatTopics',
        'chat_id': chatId,
        'limit': 50,
      }).timeout(const Duration(seconds: 8));
    } catch (error) {
      if (!_isLifecycleCurrent(owner)) return;
      // TDLib reports 404 at the end of the topic list. A successful load
      // may also precede the first updateDirectMessagesChatTopic.
      if (error is! TdError || error.code != 404) _dmTopicsError = error;
    } finally {
      if (_isLifecycleCurrent(owner)) {
        dmTopicsLoading = false;
        notifyListeners();
      }
    }
  }

  void _upsertDmTopic(Map<String, dynamic> topic) {
    final id = topic.int64('id');
    final sender = topic.obj('sender_id');
    final senderId = sender?.int64('user_id') ?? sender?.int64('chat_id');
    if (id == null || id == 0 || senderId == null) return;
    _dmTopicsError = null;
    final next = DmTopicOption(
      id: id,
      senderId: senderId,
      unreadCount: (topic.int64('unread_count') ?? 0).clamp(0, 1 << 30),
      unreadReactionCount: (topic.int64('unread_reaction_count') ?? 0).clamp(
        0,
        1 << 30,
      ),
      lastReadOutboxMessageId: topic.int64('last_read_outbox_message_id') ?? 0,
      lastReadInboxMessageId: topic.int64('last_read_inbox_message_id') ?? 0,
      isMarkedAsUnread: topic.boolean('is_marked_as_unread') ?? false,
      canSendUnpaidMessages: topic.boolean('can_send_unpaid_messages') ?? false,
    );
    final index = dmTopics.indexWhere((t) => t.id == id);
    if (index >= 0) {
      final existing = dmTopics[index];
      existing.unreadCount = next.unreadCount;
      existing.unreadReactionCount = next.unreadReactionCount;
      existing.lastReadOutboxMessageId = next.lastReadOutboxMessageId;
      existing.lastReadInboxMessageId = next.lastReadInboxMessageId;
      existing.isMarkedAsUnread = next.isMarkedAsUnread;
      existing.canSendUnpaidMessages = next.canSendUnpaidMessages;
    } else {
      dmTopics = [...dmTopics, next];
    }
    _dmTopicsByChat[_dmCacheKey] = dmTopics;
    if (id == messageThreadId) {
      if (_readReceiptPending) {
        for (final field in [
          'unread_count',
          'last_read_inbox_message_id',
          'unread_reaction_count',
        ]) {
          if (topic.containsKey(field))
            _receiptRevisions[field] = (_receiptRevisions[field] ?? 0) + 1;
        }
      }
      _refreshTopicReadScope();
    }
    unawaited(_resolveDmSender(senderId, id));
    notifyListeners();
  }

  Future<void> _resolveDmSender(int senderId, int topicId) async {
    final owner = _ownedLifecycle();
    if (owner == null || !_isLifecycleCurrent(owner)) return;
    final cachedName = _dmSenderNamesByChat[_dmCacheKey]?[senderId];
    if (cachedName != null && cachedName.isNotEmpty) {
      final idx = dmTopics.indexWhere((t) => t.id == topicId);
      if (idx >= 0) dmTopics[idx].senderName = cachedName;
      return;
    }
    String name;
    TdFileRef? photo;
    try {
      if (senderId > 0) {
        final user = await _queryHeader(owner, {
          '@type': 'getUser',
          'user_id': senderId,
        });
        name = TDParse.userName(user);
        photo = TDParse.smallPhoto(user.obj('profile_photo'));
      } else {
        final chat = await _queryHeader(owner, {
          '@type': 'getChat',
          'chat_id': senderId,
        });
        name = chat.str('title') ?? '';
        photo = TDParse.smallPhoto(chat.obj('photo'));
      }
    } catch (_) {
      name = '';
    }
    if (!_isLifecycleCurrent(owner)) return;
    final index = dmTopics.indexWhere((t) => t.id == topicId);
    if (index < 0) return;
    dmTopics[index].senderName = name;
    dmTopics[index].senderPhoto = photo;
    _dmSenderNamesByChat.putIfAbsent(_dmCacheKey, () => {})[senderId] = name;
    notifyListeners();
  }

  int? _forumTopicId(Map<String, dynamic> topic, Map<String, dynamic> info) {
    return info.integer('forum_topic_id') ??
        topic.integer('forum_topic_id') ??
        info.int64('message_thread_id') ??
        topic.int64('message_thread_id');
  }

  int _autoDeleteSeconds(Map<String, dynamic> chat) {
    // `chat.message_auto_delete_time` is a plain int32 in current TDLib.
    return chat.integer('message_auto_delete_time') ??
        chat.obj('message_auto_delete_time')?.integer('time') ??
        chat.integer('auto_delete_time') ??
        0;
  }

  int _paidMessageStars(Map<String, dynamic> object) {
    final direct = object.obj('direct_messages_chat_topic');
    final settings = object.obj('paid_message_settings');
    return object.int64('outgoing_paid_message_star_count') ??
        object.int64('paid_message_star_count') ??
        object.int64('send_paid_message_star_count') ??
        object.int64('paid_messages_star_count') ??
        direct?.int64('outgoing_paid_message_star_count') ??
        direct?.int64('paid_message_star_count') ??
        direct?.int64('send_paid_message_star_count') ??
        settings?.int64('outgoing_paid_message_star_count') ??
        settings?.int64('paid_message_star_count') ??
        settings?.int64('send_paid_message_star_count') ??
        0;
  }

  bool _isBotUser(Map<String, dynamic> user) =>
      user.obj('type')?.type == 'userTypeBot' ||
      user.obj('type')?.type == 'userTypeRegularBot' ||
      user.boolean('is_bot') == true;

  void _applyBotInfo(Map<String, dynamic>? info) {
    botDescription = info == null ? null : BotDescription.fromJson(info);
    botMenu = _parseBotMenu(info?.obj('menu_button'));
    botCommands = _parseBotCommands(info?.objects('commands'));
  }

  List<BotCommandOption> _parseBotCommands(List<Map<String, dynamic>>? raw) =>
      BotCommandOption.parseTdList(raw);

  /// Replaces group `botCommands` and resolves the owning bot usernames so the
  /// composer can render `/command@username` (official group semantics). The
  /// bare list is applied first; usernames arrive asynchronously via a cached
  /// `getUser` and trigger one extra notify when ready.
  Future<void> _setGroupBotCommands(
    List<BotCommandOption> commands, {
    bool resolveUsernames = true,
  }) async {
    botCommands = commands;
    if (!resolveUsernames || commands.isEmpty) {
      notifyListeners();
      return;
    }
    final ids = commands.map((c) => c.botUserId).whereType<int>().toSet();
    if (ids.isEmpty) {
      notifyListeners();
      return;
    }
    final usernames = <int, String>{};
    final owner = _ownedLifecycle();
    final generation = _lifecycleGeneration;
    final clientId = owner?.clientId ?? _client.requestClientId;
    bool current() =>
        !_isDisposed &&
        generation == _lifecycleGeneration &&
        identical(botCommands, commands) &&
        (owner == null
            ? clientId == _client.requestClientId
            : _isLifecycleCurrent(owner));
    for (final id in ids) {
      if (!current()) return;
      try {
        final user = await TelegramEntityStore.shared.getUser(id);
        if (!current()) return;
        usernames[id] = TDParse.primaryUsername(user);
      } catch (_) {}
    }
    if (!current()) return;
    final resolved = commands
        .map(
          (c) => BotCommandOption(
            command: c.command,
            description: c.description,
            botUserId: c.botUserId,
            botUsername: c.botUserId == null
                ? ''
                : (usernames[c.botUserId] ?? ''),
          ),
        )
        .toList();
    botCommands = resolved;
    notifyListeners();
  }

  /// Official Android rule: commands are shown `@username`-qualified in
  /// supergroups and whenever the pool spans multiple bots.
  bool get botCommandShowUsername {
    if (botCommands.isEmpty) return false;
    final distinctBots = botCommands
        .map((c) => c.botUserId)
        .whereType<int>()
        .toSet()
        .length;
    return BotCommandOption.showUsernameForChat(
      isSupergroup: peerSupergroupId != null,
      distinctBotCount: distinctBots,
    );
  }

  Future<void> _loadPrivatePeerFullInfo(int userId) async {
    final lifecycle = _ownedLifecycle();
    if (_isDisposed || (lifecycle != null && !_isLifecycleCurrent(lifecycle)))
      return;
    final clientId = lifecycle?.clientId ?? _client.requestClientId;
    try {
      final full = await TelegramEntityStore.shared.getUserFullInfo(userId);
      if (_isDisposed ||
          _client.requestClientId != clientId ||
          peerUserId != userId ||
          (lifecycle != null && !_isLifecycleCurrent(lifecycle)))
        return;
      _privateCalls = PeerDetailsParser.privateCalls(full);
      _applyBlockListFromFullInfo(full);
      if (peerIsBot) _applyBotInfo(full.obj('bot_info'));
      notifyListeners();
    } catch (_) {}
  }

  void _applyBlockListFromFullInfo(Map<String, dynamic> full) {
    final blocked = full.obj('block_list')?.type == 'blockListMain';
    if (blocked == isPeerBlockedByMe) return;
    isPeerBlockedByMe = blocked;
    if (blocked) {
      canSendMessages = false;
      sendDisabledReason = AppStrings.t(AppStringKeys.chatPeerBlockedMessage);
      botStartSent = true;
      chatActionBar = null;
      peerAccountInfo = null;
    } else if (_privateSendAllowed) {
      canSendMessages = sendPermissions.any;
      sendDisabledReason = '';
      if (peerIsBot) botStartSent = false;
    }
  }

  /// Applies deleted / restricted / have_access state for a private peer.
  void _applyPeerUserState(Map<String, dynamic> user) {
    final deleted = TDParse.isDeletedUser(user);
    final haveAccess = user.boolean('have_access') ?? true;
    final reason = user.str('restriction_reason')?.trim() ?? '';
    final reasons = user.objects('restriction_reasons') ?? const [];
    final hasReasons = reasons.any((r) {
      final text = (r.str('reason') ?? r.str('text') ?? '').trim();
      return text.isNotEmpty;
    });
    final restricted = reason.isNotEmpty || hasReasons;

    peerIsPremium = !deleted && (user.boolean('is_premium') ?? false);
    final emoji = deleted
        ? PeerEmojiStatus.empty
        : TDParse.peerEmojiStatus(user);
    peerEmojiStatusId = emoji.customEmojiId;
    peerEmojiStatusGiftName = emoji.giftName;
    peerEmojiStatusIsCollectible = emoji.isCollectible;
    final badges = TDParse.verificationBadges(user);
    peerIsVerified = !deleted && badges.verified;
    peerIsScam = !deleted && badges.scam;
    peerIsFake = !deleted && badges.fake;
    peerBrandEmojiId = deleted ? 0 : badges.brandEmojiId;

    isPeerDeleted = deleted || !haveAccess;
    isPeerRestricted = !isPeerDeleted && restricted;

    if (isPeerDeleted) {
      peerEmojiStatusId = 0;
      peerEmojiStatusGiftName = '';
      peerEmojiStatusIsCollectible = false;
      peerTitle = AppStrings.t(AppStringKeys.deletedAccountName);
      peerOnline = false;
      peerStatusText = AppStrings.t(AppStringKeys.deletedAccountStatus);
      canSendMessages = false;
      botStartSent = true;
      chatActionBar = null;
      peerAccountInfo = null;
      sendDisabledReason = AppStrings.t(
        AppStringKeys.chatDeletedAccountMessage,
      );
      return;
    }

    if (isPeerRestricted) {
      canSendMessages = false;
      botStartSent = true;
      sendDisabledReason = reason.isNotEmpty
          ? reason
          : AppStrings.t(AppStringKeys.chatPeerUnavailableMessage);
      return;
    }

    // Restriction cleared — restore send unless blocked by us.
    if (_privateSendAllowed && !isGroup) {
      canSendMessages = sendPermissions.any;
      if (sendDisabledReason ==
              AppStrings.t(AppStringKeys.chatPeerUnavailableMessage) ||
          sendDisabledReason ==
              AppStrings.t(AppStringKeys.chatDeletedAccountMessage)) {
        sendDisabledReason = '';
      }
    }
  }

  BotMenuInfo? _parseBotMenu(Map<String, dynamic>? menu) {
    if (menu == null) return null;
    switch (menu.type) {
      case 'botMenuButton':
        return BotMenuInfo(
          type: menu.type!,
          text: menu.str('text') ?? AppStrings.t(AppStringKeys.chatMenu),
          url: menu.str('url') ?? '',
        );
      case 'botMenuButtonCommands':
      case 'botMenuButtonDefault':
        return BotMenuInfo(type: menu.type!);
    }
    return null;
  }

  /// Maps the current user's member status (+ channel-ness / chat defaults) onto
  /// the send / membership / join / pin flags the chat UI reads.
  void _applyChatPermissions(Map<String, dynamic> permissions) {
    _chatSendPermissions = ChatSendPermissions.fromTd(
      permissions,
      fallback: _chatSendPermissions,
    );
    _chatCanPin = permissions.boolean('can_pin_messages') ?? _chatCanPin;
    if (!isGroup) {
      sendPermissions = _chatSendPermissions;
      canSendMessages = sendPermissions.any && _privateSendAllowed;
      canPinMessages = !isSecretChat;
      return;
    }
    switch (_memberStatusType) {
      case 'chatMemberStatusCreator':
        sendPermissions = isMember
            ? const ChatSendPermissions.all()
            : const ChatSendPermissions.none();
        canSendMessages = isMember;
        canPinMessages = isMember;
      case 'chatMemberStatusAdministrator':
        sendPermissions = isChannel && !_adminCanPost
            ? const ChatSendPermissions.none()
            : const ChatSendPermissions.all();
        canSendMessages = sendPermissions.any;
        canPinMessages = _adminCanPin;
      case 'chatMemberStatusMember':
        _applyMemberDefaults();
        canPinMessages = isChannel ? false : _chatCanPin;
      case 'chatMemberStatusLeft':
      case 'chatMemberStatusBanned':
        canPinMessages = false;
      default:
        break;
    }
    _applyForumTopicSendState();
  }

  String? _memberStatusType;
  bool _adminCanPin = false;
  bool _adminCanInvite = false;
  bool _adminCanPost = false;

  /// Maps the current user's member status (+ channel-ness / chat defaults) onto
  /// the send / membership / join / pin flags the chat UI reads.
  void _applyGroupStatus(Map<String, dynamic>? status) {
    if (status == null) return;
    canManageGroupCall =
        (status.type == 'chatMemberStatusCreator' &&
            status.boolean('is_member') != false) ||
        (status.type == 'chatMemberStatusAdministrator' &&
            status.obj('rights')?.boolean('can_manage_video_chats') == true);
    _groupCanChangeAutoDelete =
        (status.type == 'chatMemberStatusCreator' &&
            status.boolean('is_member') != false) ||
        (status.type == 'chatMemberStatusAdministrator' &&
            status.obj('rights')?.boolean('can_change_info') == true);
    // Reset derived rights only with a replacement status, never during the
    // lightweight getChat pass. Real membership changes still take effect.
    canJoin = false;
    canDeleteMessagesBySender = false;
    canRestrictMembers = false;
    sendDisabledReason = '';
    _memberStatusType = status.type;
    _adminCanInvite = false;
    _adminCanPost = false;
    switch (status.type) {
      case 'chatMemberStatusCreator':
        isMember = status.boolean('is_member') != false;
        canDeleteMessagesBySender = isMember;
        canRestrictMembers = isMember;
        canJoin = !isMember && !isDirectMessagesGroup;
        sendPermissions = isMember
            ? const ChatSendPermissions.all()
            : const ChatSendPermissions.none();
        canSendMessages = isMember;
        canPinMessages = isMember;
        _adminCanPin = isMember;
        _adminCanInvite = isMember;
        _adminCanPost = isMember;
        canManageJoinRequests = isMember;
      case 'chatMemberStatusAdministrator':
        final rights = status.obj('rights');
        canDeleteMessagesBySender =
            rights?.boolean('can_delete_messages') ?? false;
        canRestrictMembers = rights?.boolean('can_restrict_members') ?? false;
        isMember = true;
        _adminCanPost = rights?.boolean('can_post_messages') ?? false;
        sendPermissions = isChannel && !_adminCanPost
            ? const ChatSendPermissions.none()
            : const ChatSendPermissions.all();
        canSendMessages = sendPermissions.any;
        _adminCanPin = rights?.boolean('can_pin_messages') ?? false;
        canPinMessages = _adminCanPin;
        _adminCanInvite = rights?.boolean('can_invite_users') ?? false;
        canManageJoinRequests = _adminCanInvite;
      case 'chatMemberStatusMember':
        isMember = true;
        _applyMemberDefaults();
        canPinMessages = isChannel ? false : _chatCanPin;
        _adminCanPin = false;
        canManageJoinRequests = false;

      case 'chatMemberStatusRestricted':
        isMember = status.boolean('is_member') ?? false;
        sendPermissions = ChatSendPermissions.fromTd(
          status.obj('permissions'),
          fallback: const ChatSendPermissions.none(),
        );
        canSendMessages = sendPermissions.any;
        canPinMessages =
            status.obj('permissions')?.boolean('can_pin_messages') ?? false;
        _adminCanPin = false;
        canManageJoinRequests = false;
        if (!isMember) {
          canJoin = !isDirectMessagesGroup;
          canPinMessages = false;
          // A discussion exception never grants rights denied to this user.
          if (!_allowSendWithoutJoin) {
            sendPermissions = const ChatSendPermissions.none();
            canSendMessages = false;
          }
        }
        if (!canSendMessages) {
          sendDisabledReason = AppStrings.t(AppStringKeys.chatYouAreMuted);
        }
      case 'chatMemberStatusLeft':
        isMember = false;
        canPinMessages = false;
        _adminCanPin = false;
        canManageJoinRequests = false;
        canJoin = peerBasicGroupId == null && !isDirectMessagesGroup;
        // Channel discussion threads + monoforum DMs: allow messaging without
        // joining (matches official Telegram).
        if (_allowSendWithoutJoin) {
          sendPermissions = _chatSendPermissions;
          canSendMessages = _chatCanSend;
          sendDisabledReason = canSendMessages
              ? ''
              : AppStrings.t(AppStringKeys.chatAllMembersMuted);
          if (isDirectMessagesGroup) canJoin = false;
        } else {
          sendPermissions = const ChatSendPermissions.none();
          canSendMessages = false;
        }
      case 'chatMemberStatusBanned':
        isMember = false;
        sendPermissions = const ChatSendPermissions.none();
        canSendMessages = false;
        canPinMessages = false;
        _adminCanPin = false;
        canManageJoinRequests = false;
        sendDisabledReason = AppStrings.t(
          AppStringKeys.chatYouWereRemovedFromGroup,
        );
    }
    if (isMember) joinRequested = false;
    _applyForumTopicSendState();
  }

  /// Called after the join-requests sheet closes so the banner count stays in sync.
  void setPendingJoinRequestCount(int count) {
    final next = count < 0 ? 0 : count;
    if (pendingJoinRequestCount == next) {
      // Banner lives under [transcriptListenable]; force a rebuild even when
      // the count is unchanged (e.g. PopScope returned the same total).
      _bumpTranscript();
      return;
    }
    pendingJoinRequestCount = next;
    notifyTranscript();
  }

  /// Re-read pending join requests from TDLib (after approve/decline UI).
  Future<void> refreshPendingJoinRequests() async {
    if (!canManageJoinRequests) {
      if (pendingJoinRequestCount != 0) {
        pendingJoinRequestCount = 0;
        notifyTranscript();
      }
      return;
    }
    try {
      // Go through the entity store so this authoritative refresh updates the
      // cache used by a later ChatView as well as this active view model.
      final chat = await TelegramEntityStore.shared.getChat(
        chatId,
        force: true,
      );
      final before = pendingJoinRequestCount;
      _applyPendingJoinRequests(chat.obj('pending_join_requests'));
      if (before != pendingJoinRequestCount) {
        notifyTranscript();
      } else {
        _bumpTranscript();
      }
    } catch (_) {
      _bumpTranscript();
    }
  }

  /// Mute / unmute notifications — the bottom-bar action for a channel you're
  /// subscribed to but can't post in (mirrors the official client).
  bool _savingMute = false;

  Future<void> toggleMute({bool reportFailure = false}) async {
    final owner = _ownedLifecycle();
    if (owner == null || !_isLifecycleCurrent(owner) || _savingMute) return;
    final wasMuted = isMuted;
    _savingMute = true;
    isMuted = !wasMuted;
    notifyListeners();
    try {
      final chat = await _queryTo({
        '@type': 'getChat',
        'chat_id': chatId,
      }, owner.clientId);
      if (!_isLifecycleCurrent(owner)) return;
      await _queryTo({
        '@type': 'setChatNotificationSettings',
        'chat_id': chatId,
        'notification_settings': TdRequestBuilders.notificationSettingsWithMute(
          chat.obj('notification_settings') ?? const {},
          muted: !wasMuted,
        ),
      }, owner.clientId);
    } catch (_) {
      if (_isLifecycleCurrent(owner)) {
        isMuted = wasMuted;
        notifyListeners();
        if (reportFailure) rethrow;
      }
    } finally {
      _savingMute = false;
    }
  }

  /// Joins (or, for approval-required chats, requests to join) the current chat.
  /// Optimistically updates membership; TDLib updates refine it.
  Future<String?> joinChat() async {
    final owner = _ownedLifecycle();
    if (joining || joinRequested || isMember) return null;
    if (owner == null || !_isLifecycleCurrent(owner)) {
      return AppStringKeys.topicPostContentActionFailed;
    }
    final scope = inviteScope(owner.slot, owner.clientId, chatId);
    joining = true;
    notifyListeners();
    try {
      final joined = await InvitePreviews.shared.join(
        scope,
        (request) => _queryTo(request, owner.clientId),
      );
      if (!_isLifecycleCurrent(owner) ||
          scope.generation != _client.recoveryGeneration ||
          isMember) {
        return null;
      }
      if (!joined) {
        joinRequested = true;
      } else {
        isMember = true;
        canJoin = false;
        _memberStatusType = 'chatMemberStatusMember';
        _applyMemberDefaults();
        canPinMessages = isChannel ? false : _chatCanPin;
        if (!canSendMessages && isChannel) {
          sendDisabledReason = AppStrings.t(
            AppStringKeys.chatAdminsOnlyPosting,
          );
        }
      }
      return null;
    } catch (error) {
      return _isLifecycleCurrent(owner) ? inviteJoinNotice(error) : null;
    } finally {
      joining = false;
      if (_isLifecycleCurrent(owner)) notifyListeners();
    }
  }

  void _clearPinnedMessages({bool notify = true}) {
    pinnedMessages = const [];
    pinnedMessage = null;
    pinnedMessageIndex = 0;
    pinnedDismissed = false;
    if (notify) notifyTranscript();
  }

  Future<void> _loadPinnedMessage([
    _ChatLifecycleToken? requestedLifecycle,
  ]) async {
    final lifecycle = requestedLifecycle ?? _ownedLifecycle();
    final threadId = messageThreadId;
    final loadGeneration = ++_pinnedLoadGeneration;
    final isForumTopic =
        isForum && (threadId ?? 0) != 0 && !isDirectMessagesTopic;
    final isDirectMessagesPinnedTopic =
        isDirectMessagesTopic && (threadId ?? 0) != 0;
    final isScopedPinnedTopic = isForumTopic || isDirectMessagesPinnedTopic;

    bool isCurrent() =>
        !_isDisposed &&
        loadGeneration == _pinnedLoadGeneration &&
        messageThreadId == threadId &&
        (lifecycle == null || _isLifecycleCurrent(lifecycle));

    // Forum chats have per-topic pins. The aggregate "all topics" transcript
    // must not surface a chat-wide pin from an unrelated topic.
    if ((isForum || isDirectMessagesGroup) && !isScopedPinnedTopic) {
      _clearPinnedMessages();
      return;
    }
    if (!isCurrent()) return;
    try {
      // 服务端权威的“最新置顶”：本地 searchChatMessages 可能滞后
      // （换设备/离线期间置顶变更），先取服务端最新一条再与本地列表合并。
      ChatMessage? serverNewest;
      if (!isScopedPinnedTopic) {
        try {
          final request = {'@type': 'getChatPinnedMessage', 'chat_id': chatId};
          final raw = await (lifecycle == null
              ? _query(request)
              : _queryTo(request, lifecycle.clientId));
          if (!isCurrent()) return;
          serverNewest = TDParse.message(raw);
        } catch (_) {
          // 404（无置顶/消息已删除）或网络失败：回退到本地结果。
          serverNewest = null;
        }
      }

      final request = {
        '@type': 'searchChatMessages',
        'chat_id': chatId,
        if (isForumTopic)
          'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': threadId}
        else if (isDirectMessagesPinnedTopic)
          'topic_id': {
            '@type': 'messageTopicDirectMessages',
            'direct_messages_chat_topic_id': threadId,
          },
        'query': '',
        'sender_id': null,
        'from_message_id': 0,
        'offset': 0,
        'limit': 50,
        'filter': {'@type': 'searchMessagesFilterPinned'},
      };
      final res = await (lifecycle == null
          ? _query(request)
          : _queryTo(request, lifecycle.clientId));
      if (!isCurrent()) return;
      final list = res.objects('messages');
      if (list == null || list.isEmpty) {
        _clearPinnedMessages();
        return;
      }
      final parsed = <ChatMessage>[
        for (final raw in list)
          if (!isScopedPinnedTopic ||
              _rawMessageThreadId(raw) == threadId ||
              raw.int64('id') == threadId)
            if (TDParse.message(raw) case final message?) message,
      ];
      final newest = serverNewest;
      if (newest != null) {
        final idx = parsed.indexWhere((m) => m.id == newest.id);
        if (idx >= 0) {
          // 本地缓存里的同一条可能过期（编辑/删除），用服务端副本替换。
          parsed[idx] = newest;
        } else {
          // 本地缓存滞后，服务端最新置顶不在列表里：插到最前。
          parsed.insert(0, newest);
        }
      }
      if (parsed.isEmpty) {
        _clearPinnedMessages();
        return;
      }
      if (!isCurrent()) return;
      pinnedMessages = parsed;
      final keepId = pinnedMessage?.id;
      final keepIndex = keepId == null
          ? -1
          : parsed.indexWhere((m) => m.id == keepId);
      pinnedMessageIndex = keepIndex >= 0
          ? keepIndex
          : pinnedMessageIndex.clamp(0, parsed.length - 1);
      pinnedMessage = parsed[pinnedMessageIndex];
      notifyTranscript();
    } catch (_) {
      // A failed refresh must not clear an already valid pin. Topic switches
      // clear synchronously above, while transient network errors retain the
      // current scope's last known result.
    }
  }

  bool get hasPreviousPinnedMessage => pinnedMessageIndex > 0;
  bool get hasNextPinnedMessage =>
      pinnedMessageIndex < pinnedMessages.length - 1;

  /// Selects a pinned message by id for the top bar (scroll sync / reload).
  void selectPinnedMessage(int messageId) {
    final index = pinnedMessages.indexWhere((m) => m.id == messageId);
    if (index < 0 || index == pinnedMessageIndex) return;
    pinnedMessageIndex = index;
    pinnedMessage = pinnedMessages[index];
    pinnedDismissed = false;
    notifyTranscript();
  }

  ChatMessage? previousPinnedMessage() {
    if (!hasPreviousPinnedMessage) return null;
    pinnedMessageIndex--;
    pinnedMessage = pinnedMessages[pinnedMessageIndex];
    pinnedDismissed = false;
    notifyTranscript();
    return pinnedMessage;
  }

  /// Advances to the next pinned message, wrapping to the first (official UX).
  ChatMessage? nextPinnedMessage() {
    if (pinnedMessages.isEmpty) return null;
    pinnedMessageIndex = pinnedMessageIndex >= pinnedMessages.length - 1
        ? 0
        : pinnedMessageIndex + 1;
    pinnedMessage = pinnedMessages[pinnedMessageIndex];
    pinnedDismissed = false;
    notifyTranscript();
    return pinnedMessage;
  }

  void dismissPinned() {
    pinnedDismissed = true;
    notifyTranscript();
  }

  Future<void> pinTodo(
    ChatMessage message, {
    required bool onlyForSelf,
    bool disableNotification = true,
  }) async {
    final target = pinTargetFor(message);
    final previousPinned = pinnedMessage;
    final previousList = pinnedMessages;
    final previousIndex = pinnedMessageIndex;
    final previousDismissed = pinnedDismissed;
    pinnedMessage = target;
    pinnedMessages = [
      target,
      ...pinnedMessages.where((m) => m.id != target.id),
    ];
    pinnedMessageIndex = 0;
    pinnedDismissed = false;
    notifyTranscript();
    try {
      await _query({
        '@type': 'pinChatMessage',
        'chat_id': chatId,
        'message_id': target.id,
        'disable_notification': disableNotification,
        'only_for_self': onlyForSelf,
      });
    } catch (_) {
      pinnedMessage = previousPinned;
      pinnedMessages = previousList;
      pinnedMessageIndex = previousIndex;
      pinnedDismissed = previousDismissed;
      notifyTranscript();
      rethrow;
    }
  }

  Future<void> unpinTodo(ChatMessage message) async {
    final ids = pinnedIdsForMessageOrAlbum(message);
    final remove = ids.toSet();
    final previousPinned = pinnedMessage;
    final previousList = pinnedMessages;
    final previousIndex = pinnedMessageIndex;
    final previousDismissed = pinnedDismissed;
    final keepId = pinnedMessage != null && !remove.contains(pinnedMessage!.id)
        ? pinnedMessage!.id
        : null;
    pinnedMessages = pinnedMessages
        .where((m) => !remove.contains(m.id))
        .toList();
    if (pinnedMessages.isEmpty) {
      pinnedMessage = null;
      pinnedMessageIndex = 0;
      pinnedDismissed = false;
    } else {
      final keepIndex = keepId == null
          ? -1
          : pinnedMessages.indexWhere((m) => m.id == keepId);
      pinnedMessageIndex = keepIndex >= 0
          ? keepIndex
          : pinnedMessageIndex.clamp(0, pinnedMessages.length - 1);
      pinnedMessage = pinnedMessages[pinnedMessageIndex];
      pinnedDismissed = false;
    }
    notifyTranscript();
    try {
      for (final id in ids) {
        await _query({
          '@type': 'unpinChatMessage',
          'chat_id': chatId,
          'message_id': id,
        });
      }
    } catch (_) {
      pinnedMessage = previousPinned;
      pinnedMessages = previousList;
      pinnedMessageIndex = previousIndex;
      pinnedDismissed = previousDismissed;
      notifyTranscript();
      rethrow;
    }
  }

  // MARK: - History

  /// Total transaction budget: two 12s network attempts plus 500ms backoff.
  /// A timeout is a retryable failure, never permission to change the target.
  static const Duration _networkAroundTimeout = Duration(seconds: 25);

  /// Initial and in-window target requests use the same bounded transaction.
  static const Duration _networkInitialAroundTimeout = Duration(seconds: 25);

  /// 官方服务端单次 getChatHistory 上限（TDLib MAX_GET_HISTORY = 100）。
  /// 首帧/翻页统一按此大小拉取，与官方客户端一致并减少往返次数。
  static const int _historyPageSize = 100;

  /// loadNewer 的 offset 必须 > -limit（TDLib 约束 offset > -100），
  /// 因此“追新”页用 -(page-1) 起点 + page 条。
  static const int _newerHistoryOffset = -(_historyPageSize - 1);

  void _resolveInitialOpenMode() {
    if (_initialOpenModeResolved) return;
    _initialOpenModeResolved = true;
    _refreshTopicReadScope();
    final tip = _confirmedChatTipId;
    if (activeUnreadCount > 0 && tip != null && tip > activeLastReadInboxId) {
      _entryBriefing = (
        count: activeUnreadCount,
        after: activeLastReadInboxId,
        through: tip,
      );
    }
    _initialOpenMode = resolveChatInitialOpenMode(
      openAtLatest: markReadOnOpen,
      isThread: isThreadMode,
      useThreadUnreadState: _usesTopicReadScope,
      unreadCount: activeUnreadCount,
      initialMessageId: initialMessageId,
    );
    if (_initialOpenMode != ChatInitialOpenMode.unreadBoundary) {
      clearUnreadDivider(notify: false);
      return;
    }
    _initialOpenMode = ChatInitialOpenMode.unreadBoundary;
    captureUnreadDividerAnchor();
  }

  Future<void> _loadInitialHistory(_ChatLifecycleToken lifecycle) async {
    if (!_isLifecycleCurrent(lifecycle)) return;
    if (!shouldAnchorUnread) {
      clearUnreadDivider(notify: false);
      await _loadLatestHistory(lifecycle);
      return;
    }
    // Default unread opening is never diverted by an optional mention search.
    // An explicit mention command has its own target-window transaction.
    captureUnreadDividerAnchor();
    await _loadUnreadWindow(activeLastReadInboxId, lifecycle: lifecycle);
  }

  /// Deep link / search jump: load the target window first. The old
  /// latest-page → loadAround sequence doubled the perceived open latency for
  /// every global-search message hit. Only a confirmed unavailable target may
  /// fall back; a transient failure preserves the explicit opening intent.
  Future<void> _loadInitialAroundDeepLink(
    int targetId,
    _ChatLifecycleToken lifecycle,
  ) async {
    final loaded = await _loadAroundMessage(
      targetId,
      timeout: _networkInitialAroundTimeout,
      lifecycle: lifecycle,
    );
    if (!_isLifecycleCurrent(lifecycle) || loaded) return;
    if (!_unavailableTargets.contains(_supergroupTdlibMessageId(targetId))) {
      historyFailure ??= ConversationHistoryStatus.transientFailure;
      return;
    }
    initialTargetFellBackToLatest = true;
    await _loadLatestHistory(lifecycle);
  }

  /// Snapshot the open-time read boundary so the divider does not chase scrolls.
  /// 捕获打开时的未读分隔线快照（对 ChatView 公开，定位决策前兜底调用）。
  void captureUnreadDividerAnchor() {
    if (unreadDividerAfterMessageId != null) return;
    if (activeUnreadCount <= 0) return;
    unreadDividerAfterMessageId = activeLastReadInboxId;
    unreadDividerCount = activeUnreadCount;
  }

  /// Official removeUnreadPlane — hide the divider after catching up to tip.
  void clearUnreadDivider({bool notify = true}) {
    if (unreadDividerAfterMessageId == null) return;
    unreadDividerAfterMessageId = null;
    unreadDividerCount = 0;
    if (notify) notifyTranscript();
  }

  /// `t.me/channel/187` public post numbers map to TDLib ids as `post << 20`
  /// in channels/supergroups only (not basic groups).
  int _supergroupTdlibMessageId(int messageId) {
    const step = 1 << 20;
    if (messageId <= 0 || messageId >= step) return messageId;
    // 只有超级群/频道（chatTypeSupergroup）使用移位消息 id
    // （公开帖子编号 post << 20）；普通群（chatTypeBasicGroup）与私聊
    // 的消息 id 从不位移，否则旧置顶/旧回复按移位 id 拉取会查不到。
    if (peerBasicGroupId != null) return messageId;
    if (peerSupergroupId != null) return messageId << 20;
    // 超级群/频道头尚未就绪时的深链兜底，保留原有 isGroup 行为。
    return isGroup ? messageId << 20 : messageId;
  }

  /// True when [messageId] or any sibling in its media album is loaded.
  bool windowContainsMessageOrAlbum(int messageId) {
    ChatMessage? hit;
    for (final m in messages) {
      if (m.id == messageId) {
        hit = m;
        break;
      }
    }
    if (hit == null) {
      for (final m in _allMessages) {
        if (m.id == messageId) {
          hit = m;
          break;
        }
      }
    }
    if (hit == null) return false;
    if (hit.mediaAlbumId == 0) return true;
    final albumId = hit.mediaAlbumId;
    return messages.any((m) => m.mediaAlbumId == albumId);
  }

  Future<bool> loadAroundMessage(
    int messageId, {
    Duration? timeout,
    bool Function()? canCommit,
  }) => _loadAroundMessage(
    messageId,
    timeout: timeout,
    canCommit: canCommit,
    lifecycle: _ownedLifecycle(),
  );

  Future<bool> _loadAroundMessage(
    int messageId, {
    required Duration? timeout,
    required _ChatLifecycleToken? lifecycle,
    bool Function()? canCommit,
  }) async {
    final owner = lifecycle;
    if (owner != null && !_isLifecycleCurrent(owner)) return false;
    final resolvedId = _supergroupTdlibMessageId(messageId);
    final queryTimeout = timeout ?? _networkAroundTimeout;
    final requestGeneration = ++_targetWindowRequestGeneration;
    final stagedWindowGeneration = _windowGeneration;

    bool isCurrent() {
      return !_isDisposed &&
          (canCommit?.call() ?? true) &&
          requestGeneration == _targetWindowRequestGeneration &&
          stagedWindowGeneration == _windowGeneration &&
          (owner == null || _isLifecycleCurrent(owner));
    }

    final clientId = owner?.clientId ?? _client.requestClientId;
    final result = await _historyRepository.targetWindow(
      _historyScope(clientId),
      messageId: resolvedId,
      historyRequest: (offset) => isThreadMode
          ? _threadHistoryRequest(
              fromMessageId: resolvedId,
              offset: offset,
              limit: _historyPageSize,
            )
          : {
              '@type': 'getChatHistory',
              'chat_id': chatId,
              'from_message_id': resolvedId,
              'offset': offset,
              'limit': _historyPageSize,
              'only_local': false,
            },
      parsePage: _parseHistoryPage,
      isCurrent: isCurrent,
      budget: queryTimeout,
    );
    if (!isCurrent()) return false;
    final validatedWindow = result.window;
    if (validatedWindow == null) {
      if (result.status == ConversationHistoryStatus.unavailable)
        _unavailableTargets.add(resolvedId);
      if (result.status != ConversationHistoryStatus.cancelled)
        historyFailure = result.status;
      return false;
    }
    historyFailure = null;
    final fetchedTarget = result.target;
    if (validatedWindow.authoritativeSingle)
      TargetHistoryWindowDiagnostics.authoritativeSingleWindows++;
    // A centered page can start halfway through an album. Only include
    // verified metadata alongside a matching sibling from this history page.
    // Returning success for a sibling alone leaves no row for the requested
    // id, so the viewport would fetch the same window again and then fail.
    final page = validatedWindow.messages;
    final exact = page.where((m) => m.id == resolvedId).firstOrNull;
    final completeAlbum =
        exact == null &&
        fetchedTarget != null &&
        fetchedTarget.id == resolvedId &&
        fetchedTarget.chatId == chatId &&
        fetchedTarget.mediaAlbumId != 0 &&
        page.any((m) => m.mediaAlbumId == fetchedTarget.mediaAlbumId);
    final target = completeAlbum ? fetchedTarget : exact;
    if (target == null ||
        _deletedMessageIds.contains(resolvedId) ||
        _isBlockedMessage(target)) {
      _unavailableTargets.add(resolvedId);
      return false;
    }
    _unavailableTargets.remove(resolvedId);
    final window = completeAlbum ? [...page, target] : page;

    // Atomic commit: no visible state is touched until the complete target
    // window has passed validation and every generation fence is still current.
    // 窗口将被整体替换：使在途的旧窗口翻页/补洞结果失效，防止其在新
    // 窗口上继续合并（把几千条未读拼进来）。
    _beginHistoryWindow();
    _allMessages = [];
    messages = [];
    _rowIdentity.clear();
    _hasOlderHistory = validatedWindow.hasOlder;
    _hasNewerHistory = validatedWindow.hasNewer;
    anchoredHistory = validatedWindow.hasNewer;
    _merge(window);
    // A known server tip may provide a stronger answer than the staged page.
    // When it is unknown, preserve the directional edge confirmations.
    if (_serverLastMessageId != null) _refreshHasNewerHistory();
    _scheduleHistoryHydration(window);
    _targetContextTask = _warmTargetContext(validatedWindow.targetId, owner);
    unawaited(_targetContextTask);
    return messages.any((message) => message.id == resolvedId);
  }

  /// 未读打开专用：按边界附近加载窗口（含边界上下文），不要求边界消息
  /// 恰好存在——`last_read_inbox_message_id` 指向的消息可能已被删除，此时
  /// 基于 getMessage 的 loadAroundMessage 会误判失败，导致从最新页翻 older。
  Future<bool> loadUnreadWindow(int boundaryId) =>
      _loadUnreadWindow(boundaryId, lifecycle: _ownedLifecycle());

  Future<bool> _loadUnreadWindow(
    int boundaryId, {
    required _ChatLifecycleToken? lifecycle,
  }) async {
    final owner = lifecycle;
    final windowGeneration = _windowGeneration;
    final requestGeneration = ++_targetWindowRequestGeneration;
    bool sameWindow() =>
        !_isDisposed &&
        windowGeneration == _windowGeneration &&
        (owner == null || _isLifecycleCurrent(owner));
    bool current() =>
        sameWindow() && requestGeneration == _targetWindowRequestGeneration;

    if (!current()) return false;
    final from = boundaryId > 0 ? boundaryId : 1;
    final request = isThreadMode
        ? _threadHistoryRequest(
            fromMessageId: from,
            offset: -30,
            limit: _historyPageSize,
          )
        : <String, dynamic>{
            '@type': 'getChatHistory',
            'chat_id': chatId,
            'from_message_id': from,
            'offset': -30,
            'limit': _historyPageSize,
            'only_local': false,
          };
    final result = await _historyRepository.fetch(
      _historyScope(owner?.clientId ?? _client.requestClientId),
      request,
      isCurrent: current,
    );
    if (!current()) return false;
    final error = result.error;
    if (error is TdError &&
        (error.code == 429 ||
            error.code == 401 ||
            error.code == 403 ||
            const {
              'CHAT_ACCESS_DENIED',
              'CHAT_NOT_FOUND',
              'CHANNEL_PRIVATE',
            }.contains(error.message.toUpperCase()))) {
      // A chat-level access error cannot be repaired by changing its cursor.
      historyFailure = result.status;
      openTrace.stage(
        error.code == 429 ? 'unread.rateLimited' : 'unread.accessDenied',
      );
      return false;
    }
    List<ChatMessage> batch = const [];
    if (result.succeeded) {
      try {
        batch = _parseHistoryPage(result.response!);
      } catch (_) {
        openTrace.stage('unread.parseFailed');
      }
    }
    if (!batch.any((message) => !_isBlockedMessage(message))) {
      // The unread cursor is an opening preference. It can be stale, or the
      // account may have no real read cursor yet. Load the latest page of
      // this same conversation before treating the open as failed.
      openTrace.stage('unread.${result.status.name}');
      return _loadLatestHistory(
        owner,
        canCommit: sameWindow,
        recoverUnreadOpening: true,
      );
    }
    historyFailure = null;
    _beginHistoryWindow();
    _allMessages = [];
    messages = [];
    _rowIdentity.clear();
    _hasOlderHistory = true;
    anchoredHistory = true;
    _merge(batch);
    _refreshHasNewerHistory();
    _scheduleHistoryHydration(batch);
    return true;
  }

  Future<bool> _fetchHistory(
    int fromMessageId,
    int offset,
    int limit, {
    bool isOlder = false,
    bool isNewer = false,
    _ChatLifecycleToken? lifecycle,
  }) async => (await _fetchHistoryPage(
    fromMessageId,
    offset,
    limit,
    isOlder: isOlder,
    isNewer: isNewer,
    lifecycle: lifecycle,
  )).madeProgress;

  Future<ConversationPagingOutcome> _fetchHistoryPage(
    int fromMessageId,
    int offset,
    int limit, {
    bool isOlder = false,
    bool isNewer = false,
    _ChatLifecycleToken? lifecycle,
    bool preserveNoProgressEdge = false,
  }) async {
    final owner = lifecycle ?? _ownedLifecycle();
    if (owner != null && !_isLifecycleCurrent(owner)) {
      return ConversationPagingOutcome.cancelled;
    }
    // 查询发起时的窗口代数：等待期间窗口被重置则丢弃本页。
    final windowGeneration = _windowGeneration;
    Map<String, dynamic> response;
    try {
      if (isThreadMode) {
        response = await _queryThreadHistory(
          fromMessageId: fromMessageId,
          offset: offset,
          limit: limit,
          clientId: owner?.clientId,
        ).timeout(_networkInitialAroundTimeout);
      } else {
        final request = {
          '@type': 'getChatHistory',
          'chat_id': chatId,
          'from_message_id': fromMessageId,
          'offset': offset,
          'limit': limit,
          'only_local': false,
        };
        response =
            await (owner == null
                    ? _query(request)
                    : _queryTo(request, owner.clientId))
                .timeout(_networkInitialAroundTimeout);
      }
    } catch (_) {
      if ((owner == null || _isLifecycleCurrent(owner)) &&
          windowGeneration == _windowGeneration) {
        if ((isOlder || isNewer) && !preserveNoProgressEdge) {
          _coolDownHistoryPaging(older: isOlder, newer: isNewer);
        }
      }
      return ConversationPagingOutcome.transientFailure;
    }

    if (owner != null && !_isLifecycleCurrent(owner)) {
      return ConversationPagingOutcome.cancelled;
    }
    if (windowGeneration != _windowGeneration) {
      // 等待期间窗口被 loadLatestHistory / loadAroundMessage 重置：丢弃本页，
      // 避免旧窗口的分页结果合并进新窗口形成两簇，触发补洞灌入全部未读。
      if (kDebugMode) {
        debugPrint(
          '[history] stale page dropped chat=$chatId '
          'from=$fromMessageId isNewer=$isNewer '
          'gen=$windowGeneration/${_windowGeneration}',
        );
      }
      return ConversationPagingOutcome.cancelled;
    }

    final parsed = _parseHistoryPage(response);
    final visibleMessages = parsed;
    if (parsed.isNotEmpty && visibleMessages.isEmpty) {
      notifyListeners();
      return ConversationPagingOutcome.noProgress;
    }
    if (visibleMessages.isEmpty) {
      if (preserveNoProgressEdge && (isOlder || isNewer)) {
        return ConversationPagingOutcome.noProgress;
      }
      if (isOlder) _hasOlderHistory = false;
      if (isNewer) {
        // 空的新页说明当前窗口之后已没有可拉的消息（已到最新）。around
        // 打开时 anchoredHistory 解除后 _serverLastMessageId 仍未知，
        // _refreshHasNewerHistory 无法自行清除陈旧标记，会导致“跳转最新”
        // 徽标/横幅永久显示、滚动到底也不标记已读，并反复发起空分页。
        _hasNewerHistory = false;
        anchoredHistory = false;
        if (_allMessages.isNotEmpty)
          _serverLastMessageId = _allMessages.last.id;
      }
      if (!isOlder && !isNewer && fromMessageId != 0) {
        _hasOlderHistory = false;
      }
      return ConversationPagingOutcome.confirmedEdge;
    }
    if (kDebugMode) {
      debugPrint(
        '[history] page chat=$chatId from=$fromMessageId '
        'offset=$offset limit=$limit older=$isOlder newer=$isNewer '
        'got=${visibleMessages.length}',
      );
    }

    if (isOlder &&
        !visibleMessages.any((m) => m.id < _firstServerMessageId())) {
      // TDLib can return an overlapping terminal page. Retrying that same page
      // cannot make progress and previously surfaced a bogus Refresh button.
      if (!preserveNoProgressEdge) _hasOlderHistory = false;
      return preserveNoProgressEdge
          ? ConversationPagingOutcome.noProgress
          : ConversationPagingOutcome.confirmedEdge;
    }
    if (isNewer && !visibleMessages.any((m) => m.id > _allMessages.last.id)) {
      if (!preserveNoProgressEdge) {
        _hasNewerHistory = false;
        anchoredHistory = false;
      }
      return preserveNoProgressEdge
          ? ConversationPagingOutcome.noProgress
          : ConversationPagingOutcome.confirmedEdge;
    }
    final delta = _merge(visibleMessages, notify: false);
    if (delta.changed) notifyTranscript();
    _scheduleHistoryHydration(visibleMessages);
    return delta.changed
        ? ConversationPagingOutcome.progress
        : ConversationPagingOutcome.noProgress;
  }

  Future<void> leaveChat() async {
    await _query({'@type': 'leaveChat', 'chat_id': chatId});
  }

  /// Sole viewMessages transport. All callers supply actual exposed targets
  /// or an explicit, successfully landed mention/reaction command.
  Future<bool> _sendViewReceipt(
    List<int> ids, {
    bool forceRead = true,
    int? clientId,
  }) async {
    if (_isDisposed) return false;
    final owner = _ownedLifecycle();
    if (owner != null && !_isLifecycleCurrent(owner)) return false;
    final destination = clientId ?? owner?.clientId ?? _client.requestClientId;
    if (destination != _client.requestClientId) return false;
    final targets = ids.where((id) => id > 0).toSet().toList()..sort();
    if (targets.isEmpty) return false;
    final request = <String, dynamic>{
      '@type': 'viewMessages',
      'chat_id': chatId,
      'message_ids': targets,
      'source': _viewSource,
      'force_read': forceRead,
    };
    if (receiptQuery != null) {
      try {
        return await receiptQuery!(request, destination);
      } catch (_) {
        return false;
      }
    }
    if (receiptSink != null) {
      receiptSink!(request, destination);
      return true;
    }
    return TdReports.shared.send(destination, request);
  }

  Map<String, Object?> _receiptSnapshot(Iterable<int> ids) => {
    'unread_count': activeUnreadCount,
    'last_read_inbox_message_id': activeLastReadInboxId,
    'unread_mention_count': unreadMentionCount,
    'unread_reaction_count': unreadReactionCount,
    'divider': (unreadDividerAfterMessageId, unreadDividerCount),
    for (final message in _allMessages.where((m) => ids.contains(m.id)))
      'mention:${message.id}': message.containsUnreadMention,
    for (final message in _allMessages.where((m) => ids.contains(m.id)))
      'reaction:${message.id}': message.unreadReactionCount,
  };

  void _syncReceiptExternalState(_ReadReceiptBatch batch) {
    final fields = _receiptRevisions.keys
        .where(
          (field) => _receiptRevisions[field] != batch.observedRevisions[field],
        )
        .toList();
    if (fields.isEmpty) return;
    final snapshot = _receiptSnapshot(_allMessages.map((m) => m.id).toSet());
    for (final field in fields) {
      batch.observedRevisions[field] = _receiptRevisions[field]!;
      if (snapshot.containsKey(field))
        batch.journal.supersede(field, snapshot[field]);
      batch.sharedOwners.remove(field);
    }
    for (final (countField, prefix, cleared) in [
      ('unread_mention_count', 'mention:', false),
      ('unread_reaction_count', 'reaction:', 0),
    ]) {
      if (fields.contains(countField) && snapshot[countField] == 0) {
        for (final field in snapshot.keys.where(
          (field) => field.startsWith(prefix),
        )) {
          batch.journal.supersede(field, cleared);
        }
      }
    }
    // A remote cursor/count update also owns the unread navigation plane.
    if (fields.contains('unread_count') ||
        fields.contains('last_read_inbox_message_id')) {
      batch.journal.supersede('divider', snapshot['divider']);
    }
  }

  void _reconcileReceiptProjection(
    _ReadReceiptBatch batch,
    Map<String, Object?> values, {
    required bool updateModel,
  }) {
    _applyingReceipt = true;
    var dirty = false;
    if (updateModel) {
      final before = _receiptSnapshot(_allMessages.map((m) => m.id).toSet());
      final unread = values['unread_count'] as int?;
      final cursor = values['last_read_inbox_message_id'] as int?;
      if (_usesTopicReadScope) {
        if (unread != null) _topicUnreadCount = unread;
        if (cursor != null) _topicLastReadInboxId = cursor;
      } else {
        if (unread != null) unreadCount = unread;
        if (cursor != null) lastReadInboxId = cursor;
      }
      if (values['unread_mention_count'] case final int count)
        unreadMentionCount = count;
      if (values['unread_reaction_count'] case final int count)
        unreadReactionCount = count;
      if (values['divider'] case (final int? id, final int count)) {
        unreadDividerAfterMessageId = id;
        unreadDividerCount = count;
      }
      for (final message in _allMessages) {
        if (values['mention:${message.id}'] case final bool flag)
          message.containsUnreadMention = flag;
        if (values['reaction:${message.id}'] case final int count)
          message.unreadReactionCount = count;
      }
      if (activeUnreadCount == 0) clearUnreadDivider(notify: false);
      final after = _receiptSnapshot(_allMessages.map((m) => m.id).toSet());
      dirty = before.keys.any((field) => before[field] != after[field]);
    }
    for (final field in batch.sharedOwners.keys.toList()) {
      if (!values.containsKey(field)) continue;
      final owner = ChatStateStore.shared.rebaseOptimisticField(
        batch.sharedOwners[field]!,
        field,
        values[field],
      );
      if (owner == null) {
        batch.sharedOwners.remove(field);
      } else {
        batch.sharedOwners[field] = owner;
      }
    }
    _applyingReceipt = false;
    if (dirty) {
      messages = List.of(messages);
      notifyChrome();
      notifyTranscript();
    }
  }

  Future<bool> markExposedMessagesRead(
    Iterable<int> exposedIds, {
    bool includeRegularMessages = true,
  }) async {
    if (_isDisposed) return false;
    final visibleIds = exposedIds.where((id) => id > 0).toSet();
    if (visibleIds.isEmpty) return false;
    final messageId = visibleIds.reduce(math.max);
    final lifecycle = _ownedLifecycle();
    if (lifecycle != null && !_isLifecycleCurrent(lifecycle)) return false;
    final visibleIncomingIds = includeRegularMessages
        ? messages
              .where(
                (message) =>
                    !message.isOutgoing &&
                    message.id > activeLastReadInboxId &&
                    visibleIds.contains(message.id),
              )
              .map((message) => message.id)
              .toList()
        : const <int>[];
    final canClearKnownTip =
        includeRegularMessages &&
        !_usesTopicReadScope &&
        activeUnreadCount > 0 &&
        _confirmedChatTipId != null &&
        messages.any(
          (message) =>
              message.id == _confirmedChatTipId &&
              visibleIds.contains(message.id),
        );
    final regularViewIds = includeRegularMessages
        ? messages
              .where(
                (message) =>
                    (message.id > activeLastReadInboxId || canClearKnownTip) &&
                    visibleIds.contains(message.id),
              )
              .map((message) => message.id)
              .toList()
        : const <int>[];
    // Mentions / reactions can sit on already-read rows (e.g. reply-to-me or
    // a reaction on my outgoing message). Do not gate them on lastReadInboxId.
    final mentionIds = [
      for (final message in messages)
        if (message.containsUnreadMention && visibleIds.contains(message.id))
          message.id,
    ];
    final reactionIds = [
      for (final message in messages)
        if (message.unreadReactionCount > 0 && visibleIds.contains(message.id))
          message.id,
    ];
    if (regularViewIds.isEmpty && mentionIds.isEmpty && reactionIds.isEmpty) {
      return false;
    }
    if (regularViewIds.isNotEmpty) {
      if ((_lastVisibleReadMessageId ?? 0) >= messageId &&
          mentionIds.isEmpty &&
          reactionIds.isEmpty &&
          !canClearKnownTip) {
        return false;
      }
    }
    final viewIds = <int>{
      ...regularViewIds,
      ...mentionIds,
      ...reactionIds,
    }.toList()..sort();
    final signature = viewIds.join(',');
    if (_failedReadExposures.contains(signature)) return false;
    if (!_readReceiptPending) {
      _receiptBatch = _ReadReceiptBatch(_receiptRevisions);
    }
    final batch = _receiptBatch;
    _syncReceiptExternalState(batch);
    final operation = _readReceiptOperation;
    final receipt = batch.journal.begin();
    final before = _receiptSnapshot(viewIds);
    if (regularViewIds.isNotEmpty) {
      _lastVisibleReadMessageId = regularViewIds.reduce(math.max);
    }
    _applyingReceipt = true;

    var transcriptDirty = false;
    if (regularViewIds.isNotEmpty) {
      final viewedThrough = regularViewIds.reduce(math.max);
      // TDLib's inbox cursor names an incoming message, even when the visible
      // tip used to prove catch-up is an outgoing row.
      final through = visibleIncomingIds.isEmpty
          ? activeLastReadInboxId
          : visibleIncomingIds.reduce(math.max);
      if (viewedThrough > activeLastReadInboxId || canClearKnownTip) {
        final scopedReadState = _usesTopicReadScope;
        final previousUnread = activeUnreadCount;
        final cleared = visibleIncomingIds.length;
        final reachedKnownTip =
            !scopedReadState &&
            _confirmedChatTipId != null &&
            viewedThrough >= _confirmedChatTipId!;
        final nextUnread = reachedKnownTip
            ? 0
            : previousUnread > 0
            ? math.max(0, previousUnread - cleared)
            : 0;
        _setActiveReadState(lastReadInbox: through, unread: nextUnread);
        if (nextUnread == 0 && unreadDividerAfterMessageId != null) {
          // The open-time unread plane is navigation state, not permanent
          // history. Once the authoritative unread state reaches zero it must
          // never reappear merely because the user scrolls back to old rows.
          clearUnreadDivider(notify: false);
          transcriptDirty = true;
        }
        notifyChrome();
      }
    }

    if (mentionIds.isNotEmpty) {
      var cleared = 0;
      for (final message in _allMessages) {
        if (!mentionIds.contains(message.id) ||
            !message.containsUnreadMention) {
          continue;
        }
        message.containsUnreadMention = false;
        cleared++;
      }
      if (cleared > 0) {
        _decrementUnreadMentionCount(cleared);
        transcriptDirty = true;
      }
    }
    if (reactionIds.isNotEmpty) {
      var cleared = 0;
      for (final message in _allMessages) {
        if (!reactionIds.contains(message.id) ||
            message.unreadReactionCount <= 0) {
          continue;
        }
        cleared++;
        message.unreadReactionCount = 0;
      }
      if (cleared > 0) {
        _decrementUnreadReactionCount(cleared);
        transcriptDirty = true;
      }
    }
    if (!_usesTopicReadScope &&
        (regularViewIds.isNotEmpty ||
            mentionIds.isNotEmpty ||
            reactionIds.isNotEmpty)) {
      final mutation = _commitSharedUnreadState(
        readBoundary: activeLastReadInboxId,
      );
      if (mutation != null) {
        final shared = ChatStateStore.shared
            .state(chatId, accountSlot: lifecycle?.slot)
            ?.raw;
        for (final field in mutation.fields) {
          if (mutation.before[field] != shared?[field])
            batch.sharedOwners[field] = mutation;
        }
      }
    }
    batch.journal.record(receipt, before, _receiptSnapshot(viewIds));
    _applyingReceipt = false;
    if (transcriptDirty) notifyTranscript();
    final ok = await _sendViewReceipt(viewIds, clientId: lifecycle?.clientId);
    final current =
        !_isDisposed &&
        operation == _readReceiptOperation &&
        (lifecycle == null || _isLifecycleCurrent(lifecycle));
    if (current) _syncReceiptExternalState(batch);
    final projection = batch.journal.complete(receipt, succeeded: ok);
    _reconcileReceiptProjection(batch, projection, updateModel: current);
    if (!current) return false;
    if (!batch.journal.hasPending) {
      if (_usesTopicReadScope && isForum && messageThreadId != null) {
        ForumTopicController.shared.applyLocalRead(
          chatId,
          messageThreadId!,
          unread: activeUnreadCount,
          through: activeLastReadInboxId,
        );
        ForumTopicController.shared.applyLocalAttention(
          chatId,
          messageThreadId!,
          mentions: unreadMentionCount,
          reactions: unreadReactionCount,
        );
      }
    }
    if (ok) return true;
    _failedReadExposures.add(signature);
    _lastVisibleReadMessageId = activeLastReadInboxId > 0
        ? activeLastReadInboxId
        : null;
    return false;
  }

  void _applyUnreadMentionCount(int count, {bool emitLocal = true}) {
    final next = count < 0 ? 0 : count;
    if (next == unreadMentionCount) {
      if (unreadMentionCount <= 0) _lastJumpedMentionId = 0;
      return;
    }
    final previous = unreadMentionCount;
    unreadMentionCount = next;
    if (unreadMentionCount <= 0) _lastJumpedMentionId = 0;
    notifyListeners();
    if (!emitLocal || _applyingReceipt) return;
    if (_usesTopicReadScope && isForum && messageThreadId != null) {
      ForumTopicController.shared.applyLocalAttention(
        chatId,
        messageThreadId!,
        mentions: next,
      );
    }
    final shared = ChatStateStore.shared.state(
      chatId,
      accountSlot: _lifecycleSlot,
    );
    final aggregate = _usesTopicReadScope
        ? math.max(0, (shared?.unreadMentionCount ?? 0) + next - previous)
        : next;
    ChatStateStore.shared.applyOptimistic(
      chatId,
      ChatStatePatch({'unread_mention_count': aggregate}),
      accountSlot: _lifecycleSlot,
    );
  }

  void _applyUnreadReactionCount(int count, {bool emitLocal = true}) {
    final next = count < 0 ? 0 : count;
    if (next == unreadReactionCount) {
      if (unreadReactionCount <= 0) _lastJumpedReactionId = 0;
      return;
    }
    final previous = unreadReactionCount;
    unreadReactionCount = next;
    if (unreadReactionCount <= 0) _lastJumpedReactionId = 0;
    notifyListeners();
    if (!emitLocal || _applyingReceipt) return;
    if (_usesTopicReadScope && isForum && messageThreadId != null) {
      ForumTopicController.shared.applyLocalAttention(
        chatId,
        messageThreadId!,
        reactions: next,
      );
    }
    final shared = ChatStateStore.shared.state(
      chatId,
      accountSlot: _lifecycleSlot,
    );
    final aggregate = _usesTopicReadScope
        ? math.max(0, (shared?.unreadReactionCount ?? 0) + next - previous)
        : next;
    ChatStateStore.shared.applyOptimistic(
      chatId,
      ChatStatePatch({'unread_reaction_count': aggregate}),
      accountSlot: _lifecycleSlot,
    );
  }

  void _decrementUnreadMentionCount(int by) {
    if (by <= 0 || unreadMentionCount <= 0) return;
    _applyUnreadMentionCount(unreadMentionCount - by);
  }

  void _decrementUnreadReactionCount(int by) {
    if (by <= 0 || unreadReactionCount <= 0) return;
    _applyUnreadReactionCount(unreadReactionCount - by);
  }

  /// Jump to the next unread @mention / reply-to-me (oldest-first).
  /// Returns the target message id when a jump was scheduled.
  Future<int?> jumpToNextUnreadMention() async {
    final generation = _lifecycleGeneration;
    var id = await _findUnreadMentionId(afterId: _lastJumpedMentionId);
    if (_isDisposed || generation != _lifecycleGeneration) return null;
    if (id == null && _lastJumpedMentionId != 0)
      id = await _findUnreadMentionId(afterId: 0);
    return id;
  }

  /// Commits mention read state only after ChatView confirms that the target
  /// actually entered the viewport. A failed load/position must remain retryable.
  Future<bool> completeUnreadMentionJump(int messageId) async {
    retryVisibleReceipts();
    final ok = await markExposedMessagesRead([
      messageId,
    ], includeRegularMessages: false);
    if (ok) _lastJumpedMentionId = messageId;
    return ok;
  }

  /// Jump to the next message with unread reactions on my content.
  Future<int?> jumpToNextUnreadReaction() async {
    final generation = _lifecycleGeneration;
    var id = await _findUnreadReactionId(afterId: _lastJumpedReactionId);
    if (_isDisposed || generation != _lifecycleGeneration) return null;
    if (id == null && _lastJumpedReactionId != 0)
      id = await _findUnreadReactionId(afterId: 0);
    return id;
  }

  /// Commits reaction read state only after ChatView confirms the landing.
  Future<bool> completeUnreadReactionJump(int id) async {
    retryVisibleReceipts();
    final ok = await markExposedMessagesRead([
      id,
    ], includeRegularMessages: false);
    if (ok) _lastJumpedReactionId = id;
    return ok;
  }

  /// The typed TDLib topic shared by drafts, mentions and attention queries.
  Map<String, dynamic>? get messageTopic {
    final id = messageThreadId;
    if (id == null || id == 0) return null;
    if (isDirectMessagesTopic)
      return {
        '@type': 'messageTopicDirectMessages',
        'direct_messages_chat_topic_id': id,
      };
    if (isForum) return {'@type': 'messageTopicForum', 'forum_topic_id': id};
    return {'@type': 'messageTopicThread', 'message_thread_id': id};
  }

  Future<int?> _findUnreadMentionId({
    required int afterId,
    Duration? timeout,
  }) => _findUnreadAttention(false, afterId, timeout);
  Future<int?> _findUnreadReactionId({
    required int afterId,
    Duration? timeout,
  }) => _findUnreadAttention(true, afterId, timeout);

  Future<int?> _findUnreadAttention(
    bool reactions,
    int afterId,
    Duration? timeout,
  ) async {
    final owner = _ownedLifecycle();
    bool current() =>
        !_isDisposed && (owner == null || _isLifecycleCurrent(owner));
    if (!current()) return null;
    // Do not prefer a loaded newer target over older unread matches outside
    // the current history window. Search pagination only visits unread hits.
    return findUnreadAttention(
      chatId: chatId,
      reactions: reactions,
      afterId: afterId,
      topic: messageTopic,
      isCurrent: current,
      query: (request) =>
          (owner == null ? _query(request) : _queryTo(request, owner.clientId))
              .timeout(timeout ?? const Duration(seconds: 10)),
    );
  }

  // MARK: - Live updates

  void _subscribeToUpdates() {
    ForumTopicController.shared.removeListener(_handleSharedTopicState);
    ForumTopicController.shared.addListener(_handleSharedTopicState);
    _sub ??= _client.subscribe().listen((update) {
      if (!TelegramEntityStore.isEntityUpdate(update.type)) _handle(update);
    });
    _entitySub ??= TelegramEntityStore.shared.changes.listen((change) {
      final owner = _ownedLifecycle();
      if (_isDisposed ||
          owner == null ||
          !_isLifecycleCurrent(owner) ||
          change.accountSlot != owner.slot)
        return;
      if (change.id != peerUserId &&
          change.id != peerBasicGroupId &&
          change.id != peerSupergroupId &&
          !(change.type == TelegramEntityType.chatPresence &&
              change.id == chatId))
        return;
      final update = TelegramEntityStore.shared.updateForChange(change);
      if (update != null) _handle(update);
    });
    _chatStateSub ??= ChatStateStore.shared.changes.listen(
      _handleSharedChatState,
    );
  }

  void _handleSharedTopicState() {
    final lifecycle = _ownedLifecycle();
    if (_isDisposed ||
        !isForum ||
        !isThreadMode ||
        (lifecycle != null && !_isLifecycleCurrent(lifecycle)))
      return;
    final before = (
      activeUnreadCount,
      activeLastReadInboxId,
      activeIsMarkedUnread,
      unreadMentionCount,
      unreadReactionCount,
    );
    _refreshTopicReadScope();
    final after = (
      activeUnreadCount,
      activeLastReadInboxId,
      activeIsMarkedUnread,
      unreadMentionCount,
      unreadReactionCount,
    );
    if (before == after) return;
    if (!_applyingReceipt) {
      final changed = <String>[
        if (before.$1 != after.$1) 'unread_count',
        if (before.$2 != after.$2) 'last_read_inbox_message_id',
        if (before.$4 != after.$4) 'unread_mention_count',
        if (before.$5 != after.$5) 'unread_reaction_count',
      ];
      for (final field in changed)
        _receiptRevisions[field] = (_receiptRevisions[field] ?? 0) + 1;
    }
    if (activeUnreadCount == 0) clearUnreadDivider(notify: false);
    notifyChrome();
    notifyTranscript();
  }

  void _handleSharedChatState(ChatStateChange change) {
    final lifecycle = _ownedLifecycle();
    if (_isDisposed ||
        change.key.chatId != chatId ||
        change.key.accountSlot != _lifecycleSlot ||
        (lifecycle != null && !_isLifecycleCurrent(lifecycle))) {
      return;
    }
    final shared = ChatStateStore.shared.state(
      chatId,
      accountSlot: change.key.accountSlot,
    );
    if (shared == null) return;
    if (_readReceiptPending && !_applyingReceipt) {
      for (final field in change.fields) {
        _receiptRevisions[field] = (_receiptRevisions[field] ?? 0) + 1;
      }
    }
    final raw = shared.raw;
    var chromeChanged = false;
    var transcriptChanged = false;
    if (!_usesTopicReadScope &&
        change.fields.contains('last_read_inbox_message_id')) {
      final inbox = shared.lastReadInboxMessageId;
      if (inbox >= lastReadInboxId && inbox != lastReadInboxId) {
        lastReadInboxId = inbox;
        chromeChanged = true;
      }
    }
    if (!_usesTopicReadScope && change.fields.contains('unread_count')) {
      if (unreadCount != shared.unreadCount) {
        unreadCount = shared.unreadCount;
        chromeChanged = true;
      }
      if (shared.unreadCount == 0 && unreadDividerAfterMessageId != null) {
        // Cross-device reads and list-originated reads must retire the same
        // open-time plane as a locally viewed tip.
        clearUnreadDivider(notify: false);
        transcriptChanged = true;
      }
    }
    if (!_usesTopicReadScope &&
        change.fields.contains('unread_mention_count')) {
      if (unreadMentionCount != shared.unreadMentionCount) {
        unreadMentionCount = shared.unreadMentionCount;
        chromeChanged = true;
      }
    }
    if (!_usesTopicReadScope &&
        change.fields.contains('unread_reaction_count')) {
      if (unreadReactionCount != shared.unreadReactionCount) {
        unreadReactionCount = shared.unreadReactionCount;
        chromeChanged = true;
      }
    }
    if (!_usesTopicReadScope && change.fields.contains('is_marked_as_unread')) {
      if (isMarkedUnread != shared.isMarkedUnread) {
        isMarkedUnread = shared.isMarkedUnread;
        chromeChanged = true;
      }
    }
    // Retire message-level badges as well as aggregate chrome. Otherwise a
    // subsequent visibility receipt can subtract the same mention/reaction twice.
    if (!_usesTopicReadScope) {
      if (change.fields.contains('unread_mention_count') &&
          shared.unreadMentionCount == 0) {
        _lastJumpedMentionId = 0;
      }
      if (change.fields.contains('unread_reaction_count') &&
          shared.unreadReactionCount == 0) {
        _lastJumpedReactionId = 0;
      }
      for (final message in _allMessages) {
        if (change.fields.contains('unread_mention_count') &&
            shared.unreadMentionCount == 0 &&
            message.containsUnreadMention) {
          message.containsUnreadMention = false;
          transcriptChanged = true;
        }
        if (change.fields.contains('unread_reaction_count') &&
            shared.unreadReactionCount == 0 &&
            message.unreadReactionCount > 0) {
          message.unreadReactionCount = 0;
          transcriptChanged = true;
        }
      }
      if (transcriptChanged) messages = List<ChatMessage>.of(messages);
    }
    if (change.fields.contains('last_read_outbox_message_id')) {
      final outbox = shared.lastReadOutboxMessageId;
      if (lastReadOutboxId != outbox) {
        lastReadOutboxId = outbox;
        notifyTranscript();
      }
    }
    if (change.fields.contains('notification_settings')) {
      final muted =
          (raw.obj('notification_settings')?.integer('mute_for') ?? 0) > 0;
      if (isMuted != muted) {
        isMuted = muted;
        chromeChanged = true;
      }
    }
    if (change.fields.contains('title') && !keepProvidedTitle) {
      peerTitle = raw.str('title') ?? peerTitle;
      chromeChanged = true;
    }
    if (change.fields.contains('photo')) {
      peerPhoto = TDParse.smallPhoto(raw.obj('photo'));
      chromeChanged = true;
    }
    if (change.fields.contains('last_message')) {
      _confirmedChatTipId = raw.obj('last_message')?.int64('id');
    }
    if (change.fields.contains('draft_message') && !isThreadMode) {
      _applyRemoteDraft(
        raw.obj('draft_message'),
        notify: false,
        authoritative: change.remoteDraftUpdate,
      );
      chromeChanged = true;
    }
    if (transcriptChanged) notifyTranscript();
    if (chromeChanged) notifyChrome();
  }

  @visibleForTesting
  void subscribeSharedReadStateForTesting(int slot) {
    _lifecycleSlot = slot;
    _chatStateSub ??= ChatStateStore.shared.changes.listen(
      _handleSharedChatState,
    );
  }

  @visibleForTesting
  void applyConversationUpdateForTesting(Map<String, dynamic> update) =>
      _handle(update);

  int? _outgoingSendingId(Map<String, dynamic> raw) {
    final state = raw.obj('sending_state');
    return state?.integer('sending_id') ?? state?.int64('sending_id');
  }

  void _applyPendingOutgoingReply(
    Map<String, dynamic> raw,
    ChatMessage message,
  ) {
    final sendingId = _outgoingSendingId(raw);
    if (sendingId == null || sendingId == 0) return;
    final entry = _pendingOutgoingReplies[sendingId];
    if (entry == null) return;
    entry.$1.applyTo(message);
    _sendingIdByTemporaryMessageId[message.id] = sendingId;
  }

  void _handle(Map<String, dynamic> update) {
    final lifecycle = _ownedLifecycle();
    if (_isDisposed || (lifecycle != null && !_isLifecycleCurrent(lifecycle)))
      return;
    if (update.int64('chat_id') == chatId) {
      _historyRepository.journal.record(
        _lifecycleClientId ?? _client.requestClientId,
        update,
      );
    }
    if (_readReceiptPending && update.int64('chat_id') == chatId) {
      final mid = update.int64('message_id');
      final fields = <String>[
        ...?TdReadCache.chatUpdateFields[update.type],
        if (update.type == 'updateMessageMentionRead') 'mention:$mid',
        if (update.type == 'updateMessageUnreadReactions') 'reaction:$mid',
      ];
      for (final field in fields) {
        _receiptRevisions[field] = (_receiptRevisions[field] ?? 0) + 1;
      }
    }
    switch (update.type) {
      case 'updateConnectionState':
        if (update.obj('state')?.type != 'connectionStateReady') return;
        // Reopen only a blocked, transient first read. Never replay a send,
        // re-anchor a readable conversation or override a permission error.
        if (initialLoaded &&
            !_postOpenWorkStarted &&
            messages.isEmpty &&
            (initialMetadataError
                ? initialMetadataConnectionError
                : historyFailure ==
                      ConversationHistoryStatus.transientFailure)) {
          _restartInitialLoad();
          return;
        }
        final listError = isForum ? _forumTopicsError : _dmTopicsError;
        if (listError != null && isTransientChatReadError(listError)) {
          unawaited(isForum ? loadForumTopics() : loadDirectMessagesTopics());
        }
        final failed = <ChatMessage>[];
        for (final message in _allMessages) {
          if (message.replyQuoteState != ReplyQuoteState.failed ||
              message.replyToMessageId == null) {
            continue;
          }
          _replyHydrationAttempts.remove(_replyKey(message));
          message.replyQuoteState = ReplyQuoteState.resolving;
          replyQuoteUpdates.changed(message.id);
          failed.add(message);
        }
        if (failed.isNotEmpty) _resolveRepliesIfNeeded(failed);
        return;
      case 'updateNewMessage':
        final raw = update.obj('message');
        if (raw == null || raw.int64('chat_id') != chatId) return;
        final message = TDParse.message(raw);
        if (message == null) return;
        _applyPendingOutgoingReply(raw, message);
        if (isThreadMode) {
          final msgThread = _rawMessageThreadId(raw) ?? 0;
          if (msgThread != 0 && msgThread != messageThreadId) return;
          // Root-only posts without thread id: allow if reply_to points at thread.
          if (msgThread == 0 && message.id != messageThreadId) {
            final replyId = message.replyToMessageId;
            if (replyId != messageThreadId) return;
          }
        }
        // Shared chat/topic projections own aggregate unread state. Each
        // mounted transcript must not add its own copy of this event.
        final previousServerLast = _serverLastMessageId ?? 0;
        // While viewing older history (window behind tip), do not splice the
        // live tip into the list — that skips the unread middle.
        // Only advance `_serverLastMessageId` after a successful merge so a
        // dropped tip cannot permanently mark the window "behind" and block
        // every subsequent updateNewMessage (self-lock).
        final windowEnd = _allMessages.isEmpty ? 0 : _allMessages.last.id;
        final atLoadedTip =
            windowEnd <= 0 ||
            previousServerLast <= 0 ||
            windowEnd >= previousServerLast;
        final wasBehindTip = windowEnd > 0 && windowEnd < previousServerLast;
        final visibleMaxId = _autoTranslateViewportMaxId;
        final viewportBehindTip =
            visibleMaxId != null && windowEnd > 0 && visibleMaxId < windowEnd;
        if (windowEnd > 0 &&
            message.id > windowEnd &&
            ((!atLoadedTip && wasBehindTip) ||
                (atLoadedTip &&
                    viewportBehindTip &&
                    _allMessages.length >=
                        MemoryBudgetController.maxBufferedMessages))) {
          if (message.id > previousServerLast) {
            _serverLastMessageId = message.id;
          }
          _hasNewerHistory = true;
          // Bump transcript so jump-to-latest appears; the gap is filled
          // lazily by boundary paging when the user scrolls / jumps to latest.
          notifyTranscript();
          return;
        }
        // Only a just-arrived row at the live edge is eligible. A delayed
        // history update or a send acknowledged on another device is not.
        final live = message.isOutgoing
            ? message.isSending
            : message.id > windowEnd &&
                  (DateTime.now().millisecondsSinceEpoch ~/ 1000 - message.date)
                          .abs() <
                      10;
        if (live &&
            initialLoaded &&
            atLoadedTip &&
            !viewportBehindTip &&
            !message.isService &&
            !message.isFailed &&
            !_rowIdentity.containsKey(message.id) &&
            !_deletedMessageIds.contains(message.id)) {
          liveMotion.arrive(
            rowIdentityFor(message.id),
            outgoing: message.isOutgoing,
            sendingId: _outgoingSendingId(raw),
          );
        }
        _recordIncomingSpamSample(message);
        _merge([message], trimLatestIfSafe: atLoadedTip);
        if (message.id > (_serverLastMessageId ?? 0)) {
          _serverLastMessageId = message.id;
        }
        if (_hasNewerHistory) _refreshHasNewerHistory();
        _resolveSendersIfNeeded([message]);
        _resolveRepliesIfNeeded([message]);
        _resolveForwardsIfNeeded([message]);
        _resolveViaBotsIfNeeded([message]);
        final contentType = raw.obj('content')?.type;
        if (contentType == 'messagePaidMessagePriceChanged' ||
            contentType == 'messageDirectMessagePriceChanged') {
          // Service bubble alone doesn't update composer Stars state.
          _refreshPaidMessageStarCount();
        }

      case 'updateFile':
        _handleUploadProgress(update.obj('file'));

      case 'updateMessageContent':
        if (update.int64('chat_id') != chatId) return;
        final messageId = update.int64('message_id');
        final content = update.obj('new_content');
        if (messageId == null || content == null) return;
        unawaited(_refreshMessageFromContent(messageId, content));

      case 'updateSecretChat':
        final secret = update.obj('secret_chat');
        final sid = secret?.integer('id') ?? secret?.int64('id');
        if (sid == null || secretChatId == null || sid != secretChatId) return;
        _applySecretChat(secret!);
        if (secretChatState == 'secretChatStateReady') {
          unawaited(_fetchHistory(0, 0, _historyPageSize));
        }
        notifyListeners();

      case 'updateChatReplyMarkup':
        if (update.int64('chat_id') != chatId) return;
        final source = update.obj('reply_markup_message');
        _updateDefaultReplyMarkup(
          source?.int64('id') ?? update.int64('reply_markup_message_id') ?? 0,
          raw: source,
          live: true,
        );
        _publishComposer();

      case 'updateMessageReplyMarkup':
        if (update.int64('chat_id') != chatId) return;
        final messageId = update.int64('message_id');
        if (messageId == null) return;
        _replaceReplyMarkup(messageId, update.obj('reply_markup'));

      case 'updateChatPinnedMessage':
        // Removed in modern TDLib (multi-pin); kept for older builds.
        if (update.int64('chat_id') != chatId) return;
        pinnedDismissed = false;
        unawaited(_loadPinnedMessage());

      case 'updateChatPendingJoinRequests':
        if (update.int64('chat_id') != chatId) return;
        _applyPendingJoinRequests(update.obj('pending_join_requests'));
        // Banner is inside the transcript overlay — must bump transcriptListenable.
        notifyTranscript();

      case 'updateMessageIsPinned':
        if (update.int64('chat_id') != chatId) return;
        final pinnedId = update.int64('message_id');
        if (pinnedId == null) return;
        pinnedDismissed = false;
        if (update.boolean('is_pinned') ?? false) {
          unawaited(_loadPinnedMessage());
        } else {
          _removePinnedIds({pinnedId});
        }

      case 'updateChat':
        final chat = update.obj('chat');
        if (chat == null || chat.int64('id') != chatId) return;
        _applyConversationAppearance(chat);
        messageAutoDeleteTime = _autoDeleteSeconds(chat);
        // `chat` usually has no paid-message fields — don't wipe live Stars state.
        if (_objectHasPaidMessageStars(chat)) {
          _setPaidMessageStarCount(_paidMessageStars(chat), notify: false);
        }
        if (!isThreadMode && chat.containsKey('draft_message')) {
          _applyRemoteDraft(chat.obj('draft_message'), notify: false);
        }
        final permissions = chat.obj('permissions');
        if (permissions != null) {
          _applyChatPermissions(permissions);
        }
        if (chat.containsKey('pending_join_requests')) {
          _applyPendingJoinRequests(chat.obj('pending_join_requests'));
          // Count may change without a dedicated pending update.
          _bumpTranscript();
        }
        if (chat.containsKey('action_bar')) {
          _setChatActionBar(ChatActionBarInfo.fromJson(chat.obj('action_bar')));
        }
        notifyListeners();

      case 'updateEmojiChatThemes':
        appearanceListenable.value++;

      case 'updateChatTheme':
        if (update.int64('chat_id') == chatId) {
          _applyConversationAppearance({'theme': update['theme']});
        }

      case 'updateChatBackground':
        if (update.int64('chat_id') == chatId) {
          _applyConversationAppearance({'background': update['background']});
        }

      case 'updateChatBlockList':
        if (isGroup || update.int64('chat_id') != chatId) return;
        _applyBlockListFromFullInfo(update);
        notifyListeners();

      case 'updateChatActionBar':
        if (update.int64('chat_id') != chatId) return;
        _setChatActionBar(ChatActionBarInfo.fromJson(update.obj('action_bar')));
        notifyListeners();

      case 'updateChatHasProtectedContent':
        if (update.int64('chat_id') != chatId) return;
        hasProtectedContent =
            update.boolean('has_protected_content') ?? hasProtectedContent;
        notifyListeners();

      case 'updateChatPermissions':
        if (update.int64('chat_id') != chatId) return;
        final permissions = update.obj('permissions');
        if (permissions != null) {
          _applyChatPermissions(permissions);
          notifyListeners();
        }

      case 'updateChatMessageAutoDeleteTime':
        if (update.int64('chat_id') != chatId) return;
        _autoDeleteRevision++;
        // Update carries a plain int32 `message_auto_delete_time`.
        messageAutoDeleteTime =
            update.integer('message_auto_delete_time') ??
            update.obj('message_auto_delete_time')?.integer('time') ??
            update.integer('time') ??
            0;
        notifyListeners();

      case 'updateChatPaidMessageStarCount':
        if (update.int64('chat_id') != chatId) return;
        _setPaidMessageStarCount(
          update.int64('paid_message_star_count') ??
              update.int64('outgoing_paid_message_star_count') ??
              update.int64('star_count') ??
              0,
        );

      case 'updateDeleteMessages':
        if (update.int64('chat_id') != chatId) return;
        final deletedIds = update.int64Array('message_ids') ?? const <int>[];
        _removeMessages(deletedIds);
        // 记住已删 id：更早发出的 getChatHistory 结果可能仍带回这些消息，
        // _merge 会按本集合跳过，避免“删除后短暂复现”。
        _deletedMessageIds.addAll(deletedIds);

      case 'navoChatHistoryCleared':
        if (update.int64('chat_id') != chatId) return;
        _beginHistoryWindow();
        _targetWindowRequestGeneration++;
        _serverLastMessageId = null;
        _confirmedChatTipId = null;
        _allMessages = [];
        messages = [];
        _rowIdentity.clear();
        activeReplyKeyboard = null;
        _updateDefaultReplyMarkup(0);
        _hasOlderHistory = false;
        _hasNewerHistory = false;

        notifyTranscript();

      case 'navoChatLeft':
        if (update.int64('chat_id') != chatId) return;
        _applyGroupStatus({'@type': 'chatMemberStatusLeft'});
        sendDisabledReason = isChannel
            ? AppStrings.t(AppStringKeys.topicChatLeaveChannel)
            : AppStrings.t(AppStringKeys.chatYouWereRemovedFromGroup);
        notifyListeners();

      case 'updateMessageSendSucceeded':
        if (update.int64('chat_id') != chatId &&
            update.obj('message')?.int64('chat_id') != chatId) {
          return;
        }
        _applySendResult(
          oldMessageId: update.int64('old_message_id'),
          raw: update.obj('message'),
          succeeded: true,
        );

      case 'updateMessageSendFailed':
        if (update.int64('chat_id') != chatId &&
            update.obj('message')?.int64('chat_id') != chatId) {
          return;
        }
        _applySendResult(
          oldMessageId: update.int64('old_message_id'),
          raw: update.obj('message'),
          succeeded: false,
        );

      case 'updateChatOnlineMemberCount':
        if (update.int64('chat_id') != chatId) return;
        final next = update.integer('online_member_count') ?? 0;
        if (next == onlineMemberCount) return;
        onlineMemberCount = next;
        notifyListeners();

      case 'updateMessageMentionRead':
        if (update.int64('chat_id') != chatId) return;
        final mid = update.int64('message_id');
        var locallyCleared = false;
        if (mid != null) {
          for (final m in _allMessages) {
            if (m.id == mid && m.containsUnreadMention) {
              m.containsUnreadMention = false;
              locallyCleared = true;
              break;
            }
          }
        }
        final serverCount = _usesTopicReadScope
            ? null
            : update.integer('unread_mention_count');
        _applyUnreadMentionCount(
          serverCount ??
              (locallyCleared
                  ? reconcileUnreadNotificationCount(
                      unreadMentionCount,
                      previousContribution: 1,
                      nextContribution: 0,
                    )
                  : unreadMentionCount),
          emitLocal: false,
        );
        if (mid != null) {
          // 新列表身份使 transcript 的 identical() 缓存失效，@ 徽标立即刷新。
          messages = List<ChatMessage>.of(messages);
          notifyTranscript();
        }

      case 'updateMessageUnreadReactions':
        if (update.int64('chat_id') != chatId) return;
        final reactionMid = update.int64('message_id');
        final unreadReactions =
            update.objects('unread_reactions') ??
            const <Map<String, dynamic>>[];
        var reactionDelta = 0;
        if (reactionMid != null) {
          for (final m in _allMessages) {
            if (m.id == reactionMid) {
              reactionDelta =
                  (unreadReactions.isNotEmpty ? 1 : 0) -
                  (m.unreadReactionCount > 0 ? 1 : 0);
              m.unreadReactionCount = unreadReactions.length;
              break;
            }
          }
          if (reactionDelta != 0 && _usesTopicReadScope) {
            _applyUnreadReactionCount(
              reconcileUnreadNotificationCount(
                unreadReactionCount,
                previousContribution: reactionDelta < 0 ? -reactionDelta : 0,
                nextContribution: reactionDelta > 0 ? reactionDelta : 0,
              ),
              emitLocal: false,
            );
          }
          // 新列表身份使 transcript 的 identical() 缓存失效，回应角标立即刷新。
          messages = List<ChatMessage>.of(messages);
          notifyTranscript();
        }

      case 'updateChatAction':
        if (update.int64('chat_id') != chatId) return;
        final sender = update.obj('sender_id');
        final sid = sender?.int64('user_id') ?? sender?.int64('chat_id');
        if (sid == null) return;
        final actionType = update.obj('action')?.type;
        if (actionType == 'chatActionCancel') {
          _chatActions.remove(sid);
        } else {
          _chatActions[sid] = _ChatActionInfo(
            _senderCache[sid]?.name ?? '',
            actionType ?? 'chatActionTyping',
          );
          if ((_senderCache[sid]?.name ?? '').isEmpty && isGroup && sid > 0) {
            _resolveSender(sid); // fills the name for the next render
          }
          _restartTypingTimer();
        }
        notifyChrome();

      case 'updateChatMessageSender':
        if (update.int64('chat_id') != chatId) return;
        final sender = update.obj('message_sender_id');
        if (sender == null) {
          selectedMessageSender = null;
          notifyListeners();
          return;
        }
        for (final option in availableMessageSenders) {
          if (option.sameSender(sender)) {
            selectedMessageSender = option;
            notifyListeners();
            return;
          }
        }
        _loadAvailableMessageSenders();

      case 'updateUserFullInfo':
        if (isGroup || update.int64('user_id') != peerUserId) return;
        final full = update.obj('user_full_info') ?? update;
        if (peerIsBot) _applyBotInfo(full.obj('bot_info'));
        _privateCalls = PeerDetailsParser.privateCalls(full);
        _applyBlockListFromFullInfo(full);
        final uid = peerUserId;
        if (uid != null) {
          unawaited(_loadPrivatePaidMessageInfo(uid));
        } else {
          _setPaidMessageStarCount(_paidMessageStars(full));
        }
        notifyListeners();

      case 'updateUser':
        final user = update.obj('user');
        final uid = user?.int64('id');
        if (isGroup || user == null || uid == null || uid != peerUserId) {
          return;
        }
        peerIsBot = _isBotUser(user);
        peerBotActiveUserCount = peerIsBot
            ? TDParse.botActiveUserCount(user)
            : 0;
        peerOnline = TDParse.isUserOnline(user);
        peerStatusText = peerIsBot && peerBotActiveUserCount > 0
            ? TDParse.botMonthlyActiveUsersLabelForCount(peerBotActiveUserCount)
            : TDParse.userStatus(user);
        if (!isPeerDeleted) {
          final name = TDParse.userName(user);
          if (name.isNotEmpty && uid != meId) peerTitle = name;
        }
        _applyPeerUserState(user);
        unawaited(_loadPrivatePaidMessageInfo(uid));
        notifyListeners();

      case 'updateSupergroup':
        final supergroup = update.obj('supergroup');
        if (supergroup == null || supergroup.int64('id') != peerSupergroupId) {
          return;
        }
        _broadcastGroup =
            supergroup.boolean('is_broadcast_group') ?? _broadcastGroup;
        if (supergroup.containsKey('usernames') ||
            supergroup.containsKey('username') ||
            supergroup.containsKey('has_location')) {
          _applySupergroupVisibility(supergroup);
        }
        memberCount = supergroup.integer('member_count') ?? memberCount;
        _setPaidMessageStarCount(_paidMessageStars(supergroup));
        if (supergroup.containsKey('is_direct_messages_group') ||
            supergroup.containsKey('is_administered_direct_messages_group') ||
            supergroup.containsKey('has_direct_messages_group') ||
            supergroup.containsKey('is_channel')) {
          isDirectMessagesGroup =
              supergroup.boolean('is_direct_messages_group') ??
              isDirectMessagesGroup;
          isAdministeredDirectMessagesGroup =
              supergroup.boolean('is_administered_direct_messages_group') ??
              isAdministeredDirectMessagesGroup;
          hasDirectMessages =
              supergroup.boolean('has_direct_messages_group') ??
              hasDirectMessages;
          if (supergroup.containsKey('is_channel')) {
            isChannel =
                (supergroup.boolean('is_channel') ?? false) &&
                !isDirectMessagesGroup;
            if (isChannel && botCommands.isNotEmpty) {
              botCommands = const [];
            }
          } else if (isDirectMessagesGroup) {
            isChannel = false;
          }
        }
        if (supergroup.obj('status') != null) {
          _applyGroupStatus(supergroup.obj('status'));
        } else if (_memberStatusType == 'chatMemberStatusMember' &&
            (supergroup.containsKey('is_broadcast_group') ||
                supergroup.containsKey('is_channel') ||
                supergroup.containsKey('is_direct_messages_group'))) {
          _applyMemberDefaults();
        }
        if (supergroup.containsKey('verification_status') ||
            (supergroup.containsKey('is_verified') ||
                supergroup.containsKey('is_scam') ||
                supergroup.containsKey('is_fake'))) {
          final badges = TDParse.verificationBadges(supergroup);
          peerIsVerified = badges.verified;
          peerIsScam = badges.scam;
          peerIsFake = badges.fake;
          peerBrandEmojiId = badges.brandEmojiId;
        }
        notifyListeners();

      case 'updateBasicGroup':
        final basicGroup = update.obj('basic_group');
        if (basicGroup == null || basicGroup.int64('id') != peerBasicGroupId) {
          return;
        }
        memberCount = basicGroup.integer('member_count') ?? memberCount;
        if (basicGroup.containsKey('status')) {
          _applyGroupStatus(basicGroup.obj('status'));
        }
        notifyListeners();

      case 'updateBasicGroupFullInfo':
        if (update.int64('basic_group_id') != peerBasicGroupId) return;
        final bgFull = update.obj('basic_group_full_info') ?? update;
        memberCount = bgFull.integer('member_count') ?? memberCount;
        unawaited(
          _setGroupBotCommands(
            _parseBotCommands(bgFull.objects('bot_commands')),
          ),
        );
        notifyListeners();

      case 'updateSupergroupFullInfo':
        if (update.int64('supergroup_id') != peerSupergroupId) return;
        _setPaidMessageStarCount(
          _paidMessageStars(update.obj('supergroup_full_info') ?? update),
        );
        final dmFull = update.obj('supergroup_full_info');
        _paidMediaAllowed =
            dmFull?.boolean('has_paid_media_allowed') ?? _paidMediaAllowed;
        _setBoostAccess(dmFull ?? update);
        memberCount = dmFull?.integer('member_count') ?? memberCount;
        notifyListeners();
        final commands = isChannel
            ? const <BotCommandOption>[]
            : _parseBotCommands((dmFull ?? update).objects('bot_commands'));
        unawaited(_setGroupBotCommands(commands));
        if (dmFull != null) {
          final nextDmId =
              dmFull.int64('direct_messages_chat_id') ?? directMessagesChatId;
          final nextCanPaid =
              dmFull.boolean('can_enable_paid_messages') ??
              canEnablePaidMessages;
          if (nextDmId != directMessagesChatId ||
              nextCanPaid != canEnablePaidMessages) {
            directMessagesChatId = nextDmId;
            canEnablePaidMessages = nextCanPaid;
            notifyListeners();
          }
        }

      case 'updateDirectMessagesChatTopic':
        final dmTopic = update.obj('topic');
        if (dmTopic == null || dmTopic.int64('chat_id') != chatId) {
          break;
        }
        final updatedTopicId = dmTopic.int64('id') ?? 0;
        if (isDirectMessagesTopic &&
            updatedTopicId == messageThreadId &&
            dmTopic.containsKey('draft_message')) {
          _applyRemoteDraft(dmTopic.obj('draft_message'), authoritative: true);
        }
        if (isAdministeredDirectMessagesGroup || isDirectMessagesTopic)
          _upsertDmTopic(dmTopic);

      case 'updateUserStatus':
        if (isGroup || update.int64('user_id') != peerUserId) return;
        peerOnline = update.obj('status')?.type == 'userStatusOnline';
        if (!(peerIsBot && peerBotActiveUserCount > 0)) {
          peerStatusText = TDParse.userStatusFromStatus(update.obj('status'));
        }
        notifyListeners();

      case 'updateMessageEdited':
        if (update.int64('chat_id') != chatId) return;
        final mid = update.int64('message_id');
        if (mid == null) return;
        final refs = _messageRefs(mid);
        for (final message in refs) {
          message.isEdited = true;
        }
        // TDLib puts the new inline/reply markup on this update (may be null).
        // Content text arrives separately via updateMessageContent.
        if (update.containsKey('reply_markup')) {
          _replaceReplyMarkup(mid, update.obj('reply_markup'));
        } else if (refs.isNotEmpty) {
          // 新列表身份使 transcript 的 identical() 缓存失效，编辑标记立即刷新。
          messages = List<ChatMessage>.of(messages);
          notifyTranscript();
        }

      case 'updateMessageInteractionInfo':
        if (update.int64('chat_id') != chatId) return;
        final mid = update.int64('message_id');
        if (mid == null) return;
        final refs = _messageRefs(mid);
        if (refs.isEmpty) return;
        final info = update.obj('interaction_info');
        Object signature(ChatMessage m) => (
          m.commentCount,
          m.lastCommentMessageId,
          m.hasCommentThread,
          m.reactions
              .map(
                (r) => (
                  r.emoji,
                  r.customEmojiId,
                  r.count,
                  r.chosen,
                  r.isPaid,
                  r.recentSenders.map((s) => (s.userId, s.chatId)).toString(),
                  r.paidReactors
                      .map(
                        (p) => (
                          p.senderId,
                          p.starCount,
                          p.isTop,
                          p.isMe,
                          p.isAnonymous,
                        ),
                      )
                      .toString(),
                ),
              )
              .toString(),
        );
        final before = signature(refs.first);
        for (final message in refs) {
          TDParse.applyInteractionInfo(message, info);
        }
        // New list identity so chat_view transcript identical() cache invalidates.
        if (signature(refs.first) == before) {
          messageMetadataUpdates.changed(mid);
        } else {
          messages = List<ChatMessage>.of(messages);
          notifyTranscript();
        }

      case 'updateForumTopicInfo':
        if (update.obj('info')?.int64('chat_id') != chatId) return;
        if (isForum) unawaited(loadForumTopics());
        return;

      case 'updateForumTopic':
        if (update.int64('chat_id') != chatId) return;
        final updatedTopic = update.obj('topic') ?? update;
        final updatedInfo = updatedTopic.obj('info');
        final updatedTopicId =
            updatedInfo?.int64('forum_topic_id') ??
            updatedInfo?.int64('message_thread_id') ??
            update.int64('forum_topic_id');
        if (isForum &&
            updatedTopicId == messageThreadId &&
            updatedTopic.containsKey('draft_message')) {
          _applyRemoteDraft(
            updatedTopic.obj('draft_message'),
            authoritative: true,
          );
        }
        if (isForum) unawaited(loadForumTopics());
        return;

      case 'updateChatViewAsTopics':
        if (update.int64('chat_id') != chatId) return;
        final viewAsTopics = update.boolean('view_as_topics') ?? true;
        if (!viewAsTopics) {
          forumTopics = const [];
          if (_memberStatusType == 'chatMemberStatusMember') {
            _applyMemberDefaults();
          } else {
            _applyForumTopicSendState();
          }
          notifyListeners();
        }
        return;
    }
  }

  // MARK: - Reactions

  void addReaction(int messageId, String emoji) {
    _applyOptimisticEmojiReaction(messageId, emoji, choose: true);
    _client.send({
      '@type': 'addMessageReaction',
      'chat_id': chatId,
      'message_id': messageId,
      'reaction_type': {'@type': 'reactionTypeEmoji', 'emoji': emoji},
      'is_big': false,
      'update_recent_reactions': true,
    });
  }

  /// Custom (premium) emoji reaction.
  void addCustomReaction(int messageId, int customEmojiId) {
    _applyOptimisticCustomReaction(messageId, customEmojiId, choose: true);
    _client.send({
      '@type': 'addMessageReaction',
      'chat_id': chatId,
      'message_id': messageId,
      'reaction_type': {
        '@type': 'reactionTypeCustomEmoji',
        'custom_emoji_id': customEmojiId,
      },
      'is_big': false,
      'update_recent_reactions': true,
    });
  }

  void toggleReaction(ChatMessage m, MessageReaction r) {
    final choosing = !r.chosen;
    if (r.customEmojiId != 0) {
      _applyOptimisticCustomReaction(m.id, r.customEmojiId, choose: choosing);
    } else if (r.emoji != null) {
      _applyOptimisticEmojiReaction(m.id, r.emoji!, choose: choosing);
    }
    if (r.chosen) {
      _client.send({
        '@type': 'removeMessageReaction',
        'chat_id': chatId,
        'message_id': m.id,
        'reaction_type': r.type,
      });
    } else {
      _client.send({
        '@type': 'addMessageReaction',
        'chat_id': chatId,
        'message_id': m.id,
        'reaction_type': r.type,
        'is_big': false,
        'update_recent_reactions': true,
      });
    }
  }

  /// 发送/追加频道 Stars 回应（官方语义：addPending + commit 立即生效）。
  /// 返回 null 表示成功，否则为服务端错误文本（透传 toast）。
  Future<String?> addPaidReaction(
    int messageId,
    int starCount, {
    required String paidType,
    int? chatSenderId,
  }) async {
    if (starCount <= 0) return null;
    _applyOptimisticPaidReaction(messageId, starCount: starCount, choose: true);
    final type = switch (paidType) {
      'anonymous' => {'@type': 'paidReactionTypeAnonymous'},
      'chat' => {
        '@type': 'paidReactionTypeChat',
        'chat_id': (chatSenderId ?? 0).toString(),
      },
      _ => {'@type': 'paidReactionTypeRegular'},
    };
    try {
      await _query({
        '@type': 'addPendingPaidMessageReaction',
        'chat_id': chatId.toString(),
        'message_id': messageId.toString(),
        'star_count': starCount.toString(),
        'type': type,
      });
      await _query({
        '@type': 'commitPendingPaidMessageReactions',
        'chat_id': chatId.toString(),
        'message_id': messageId.toString(),
      });
    } catch (e) {
      return '$e';
    }
    return null;
  }

  /// 移除频道 Stars 回应（已选回应官方语义可直接移除）。
  Future<String?> removePaidReaction(int messageId) async {
    _applyOptimisticPaidReaction(messageId, choose: false);
    try {
      await _query({
        '@type': 'removeMessageReaction',
        'chat_id': chatId.toString(),
        'message_id': messageId.toString(),
        'reaction_type': {'@type': 'reactionTypePaid'},
      });
    } catch (e) {
      return '$e';
    }
    return null;
  }

  void _applyOptimisticEmojiReaction(
    int messageId,
    String emoji, {
    required bool choose,
  }) {
    final refs = _messageRefs(messageId);
    if (refs.isEmpty) return;
    final message = refs.first;
    final next = List<MessageReaction>.from(message.reactions);
    final index = next.indexWhere((r) => r.emoji == emoji);
    if (choose) {
      if (index >= 0) {
        final existing = next[index];
        if (existing.chosen) return;
        next[index] = existing.copyWith(
          count: existing.count + 1,
          chosen: true,
          recentSenders: _reactionRecentWithMe(
            existing.recentSenders,
            choose: true,
          ),
        );
      } else {
        next.add(
          MessageReaction(
            emoji: emoji,
            count: 1,
            chosen: true,
            recentSenders: _reactionRecentWithMe(const [], choose: true),
          ),
        );
      }
    } else {
      if (index < 0) return;
      final existing = next[index];
      if (!existing.chosen) return;
      if (existing.count <= 1) {
        next.removeAt(index);
      } else {
        next[index] = existing.copyWith(
          count: existing.count - 1,
          chosen: false,
          recentSenders: _reactionRecentWithMe(
            existing.recentSenders,
            choose: false,
          ),
        );
      }
    }
    for (final ref in refs) {
      ref.reactions = next;
    }
    messages = List<ChatMessage>.of(messages);
    notifyTranscript();
  }

  void _applyOptimisticCustomReaction(
    int messageId,
    int customEmojiId, {
    required bool choose,
  }) {
    final refs = _messageRefs(messageId);
    if (refs.isEmpty) return;
    final message = refs.first;
    final next = List<MessageReaction>.from(message.reactions);
    final index = next.indexWhere((r) => r.customEmojiId == customEmojiId);
    if (choose) {
      if (index >= 0) {
        final existing = next[index];
        if (existing.chosen) return;
        next[index] = existing.copyWith(
          count: existing.count + 1,
          chosen: true,
          recentSenders: _reactionRecentWithMe(
            existing.recentSenders,
            choose: true,
          ),
        );
      } else {
        next.add(
          MessageReaction(
            customEmojiId: customEmojiId,
            count: 1,
            chosen: true,
            recentSenders: _reactionRecentWithMe(const [], choose: true),
          ),
        );
      }
    } else {
      if (index < 0) return;
      final existing = next[index];
      if (!existing.chosen) return;
      if (existing.count <= 1) {
        next.removeAt(index);
      } else {
        next[index] = existing.copyWith(
          count: existing.count - 1,
          chosen: false,
          recentSenders: _reactionRecentWithMe(
            existing.recentSenders,
            choose: false,
          ),
        );
      }
    }
    for (final ref in refs) {
      ref.reactions = next;
    }
    messages = List<ChatMessage>.of(messages);
    notifyTranscript();
  }

  void _applyOptimisticPaidReaction(
    int messageId, {
    required bool choose,
    int starCount = 0,
  }) {
    final refs = _messageRefs(messageId);
    if (refs.isEmpty) return;
    final message = refs.first;
    final next = List<MessageReaction>.from(message.reactions);
    final index = next.indexWhere((r) => r.isPaid);
    if (choose) {
      if (index >= 0) {
        final existing = next[index];
        if (existing.chosen) return;
        next[index] = existing.copyWith(
          count: existing.count + starCount,
          chosen: true,
        );
      } else {
        next.add(MessageReaction(isPaid: true, count: starCount, chosen: true));
      }
    } else {
      if (index < 0) return;
      next[index] = next[index].copyWith(chosen: false);
    }
    for (final ref in refs) {
      ref.reactions = next;
    }
    messages = List<ChatMessage>.of(messages);
    notifyTranscript();
  }

  List<ReactionSenderRef> _reactionRecentWithMe(
    List<ReactionSenderRef> existing, {
    required bool choose,
  }) {
    final myId = meId;
    if (myId == null || myId == 0) {
      return existing.take(3).toList(growable: false);
    }
    final withoutMe = [
      for (final s in existing)
        if (s.userId != myId) s,
    ];
    if (!choose) return withoutMe.take(3).toList(growable: false);
    return [
      ReactionSenderRef(userId: myId),
      ...withoutMe,
    ].take(3).toList(growable: false);
  }

  Future<List<MessageReactionUser>> reactionUsers(
    ChatMessage message,
    MessageReaction reaction,
  ) async {
    final res = await _query({
      '@type': 'getMessageAddedReactions',
      'chat_id': chatId,
      'message_id': message.id,
      'reaction_type': reaction.type,
      'offset': '',
      'limit': 100,
    });
    final added = res.objects('reactions') ?? const <Map<String, dynamic>>[];
    final users = <MessageReactionUser>[];
    for (final item in added) {
      final senderId = _senderIdFromTd(item.obj('sender_id'));
      if (senderId == null) {
        // 匿名付费回应没有 sender_id：占位为「匿名」行。
        if (reaction.isPaid) {
          users.add(
            MessageReactionUser(
              senderId: 0,
              title: AppStrings.t(AppStringKeys.starsReactionAnonymous),
              date: item.integer('date') ?? 0,
            ),
          );
        }
        continue;
      }
      final info = await _reactionSenderInfo(senderId);
      users.add(
        MessageReactionUser(
          senderId: senderId,
          title: info.name,
          photo: info.photo,
          date: item.integer('date') ?? 0,
        ),
      );
    }
    return users;
  }

  int? _senderIdFromTd(Map<String, dynamic>? sender) {
    return switch (sender?.type) {
      'messageSenderUser' => sender?.int64('user_id'),
      'messageSenderChat' => sender?.int64('chat_id'),
      _ => null,
    };
  }

  Future<_SenderInfo> _reactionSenderInfo(int senderId) async {
    final cached = _senderCache[senderId];
    if (cached != null) return cached;
    if (senderId > 0) {
      try {
        final user = await _query({'@type': 'getUser', 'user_id': senderId});
        return _SenderInfo(
          TDParse.userName(user),
          TDParse.smallPhoto(user.obj('profile_photo')),
          MemberRole.member,
          null,
        );
      } catch (_) {
        return _SenderInfo(
          AppStrings.t(AppStringKeys.chatUserFallbackName, {
            'value1': senderId,
          }),
          null,
          MemberRole.member,
          null,
        );
      }
    }
    try {
      final chat = await _query({'@type': 'getChat', 'chat_id': senderId});
      return _SenderInfo(
        chat.str('title') ?? telegramText(AppStringKeys.chatInfoGroupMembers),
        TDParse.smallPhoto(chat.obj('photo')),
        MemberRole.member,
        null,
      );
    } catch (_) {
      return _SenderInfo(
        telegramText(AppStringKeys.chatInfoGroupMembers),
        null,
        MemberRole.member,
        null,
      );
    }
  }

  void _restartTypingTimer() {
    _typingTimer?.cancel();
    _typingTimer = Timer(const Duration(seconds: 6), () {
      if (_chatActions.isNotEmpty) {
        _chatActions.clear();
        notifyListeners();
      }
    });
  }

  String get _chatActionSubtitle {
    if (_chatActions.isEmpty) return '';
    final actions = _chatActions.values.toList(growable: false);
    if (actions.length > 1) {
      final allTyping = actions.every(
        (a) => a.actionType == 'chatActionTyping',
      );
      return AppStrings.t(
        allTyping
            ? AppStringKeys.chatPeopleTyping
            : AppStringKeys.chatPeopleDoingAction,
        {'value1': actions.length},
      );
    }

    final action = actions.first;
    final label = _chatActionLabel(action.actionType);
    if (!isGroup) return label;
    final name = action.name.trim();
    if (name.isEmpty) return label;
    if (action.actionType == 'chatActionTyping') {
      return AppStrings.t(AppStringKeys.chatUserTyping, {'value1': name});
    }
    return AppStrings.t(AppStringKeys.chatUserDoingAction, {
      'value1': name,
      'value2': label,
    });
  }

  String _chatActionLabel(String type) {
    switch (type) {
      case 'chatActionRecordingVideo':
        return AppStrings.t(AppStringKeys.chatActionRecordingVideo);
      case 'chatActionUploadingVideo':
        return AppStrings.t(AppStringKeys.chatActionUploadingVideo);
      case 'chatActionRecordingVoiceNote':
        return AppStrings.t(AppStringKeys.chatActionRecordingVoice);
      case 'chatActionUploadingVoiceNote':
        return AppStrings.t(AppStringKeys.chatActionUploadingVoice);
      case 'chatActionUploadingPhoto':
        return AppStrings.t(AppStringKeys.chatActionUploadingPhoto);
      case 'chatActionUploadingDocument':
        return AppStrings.t(AppStringKeys.chatActionUploadingFile);
      case 'chatActionChoosingSticker':
        return AppStrings.t(AppStringKeys.chatActionChoosingSticker);
      case 'chatActionChoosingLocation':
        return AppStrings.t(AppStringKeys.chatActionChoosingLocation);
      case 'chatActionChoosingContact':
        return AppStrings.t(AppStringKeys.chatActionChoosingContact);
      case 'chatActionStartPlayingGame':
        return AppStrings.t(AppStringKeys.chatActionPlayingGame);
      case 'chatActionRecordingVideoNote':
        return AppStrings.t(AppStringKeys.chatActionRecordingVideoNote);
      case 'chatActionUploadingVideoNote':
        return AppStrings.t(AppStringKeys.chatActionUploadingVideoNote);
      case 'chatActionWatchingAnimations':
        return AppStrings.t(AppStringKeys.chatActionWatchingAnimations);
      case 'chatActionTyping':
      default:
        return AppStrings.t(AppStringKeys.chatTyping);
    }
  }

  // MARK: - 引用 reply-quote resolution

  /// Queue optional row enrichment instead of starting one request fan-out for
  /// every historical page.  The visible range is preferred; older rows are
  /// still enriched after scrolling settles, so no feature is lost.
  void _scheduleHistoryHydration(List<ChatMessage> batch) {
    if (_isDisposed || batch.isEmpty) return;
    final retained = {for (final message in _allMessages) message.id: message};
    batch = [
      for (final message in batch)
        if (retained[message.id] != null) retained[message.id]!,
    ];
    // Reply content is not optional enrichment; start it even while the
    // sender/profile queue is paused.
    _resolveRepliesIfNeeded(
      _visibleWindowMinId == null ? batch : _visibleReplyWindow(),
    );
    final visibleIds = _visibleReplyWindow(
      padding: 120,
    ).map((m) => m.id).toSet();
    final candidates = <ChatMessage>[];
    for (final message in batch) {
      final inVisibleRange = visibleIds.contains(message.id);
      if (!inVisibleRange && _historyHydrationPaused) continue;
      candidates.add(message);
    }
    // Keep only a bounded tail while a user is rapidly paging.  The rows are
    // still in TDLib and will be hydrated when they re-enter the viewport.
    for (final message in candidates) {
      if (_hydrationQueuedIds.add(message.id)) {
        _hydrationQueue.add(message);
      }
    }
    // History is sorted oldest -> newest, while the initial viewport is
    // usually at the newest end. Always reprioritize queued enrichment around
    // the actual viewport so off-screen sender/reply requests cannot occupy all
    // six reply slots before a visible quote gets its turn.
    final prioritized = _prioritizeHydration(_hydrationQueue);
    _hydrationQueue
      ..clear()
      ..addAll(prioritized);
    const maxQueued = 160;
    if (_hydrationQueue.length > maxQueued) {
      final remove = _hydrationQueue.length - maxQueued;
      final start = _hydrationQueue.length - remove;
      for (var i = start; i < _hydrationQueue.length; i++) {
        _hydrationQueuedIds.remove(_hydrationQueue[i].id);
      }
      _hydrationQueue.removeRange(start, _hydrationQueue.length);
      historyHydrationDropped += remove;
    }
    _scheduleHydrationDrain();
  }

  List<ChatMessage> _prioritizeHydration(List<ChatMessage> batch) {
    final indices = {
      for (var i = 0; i < _allMessages.length; i++) _allMessages[i].id: i,
    };
    final visibleMin = indices[_visibleWindowMinId];
    final visibleMax = indices[_visibleWindowMaxId];
    final focus = shouldAnchorUnread
        ? _allMessages.indexWhere((m) => m.id >= activeLastReadInboxId)
        : -1;
    return batch.toList()..sort(
      (a, b) => compareReplyHydrationPriority(
        indices[a.id] ?? -1,
        indices[b.id] ?? -1,
        visibleMinId: visibleMin,
        visibleMaxId: visibleMax,
        focusMessageId: focus >= 0 ? focus : null,
      ),
    );
  }

  void _scheduleHydrationDrain() {
    if (_hydrationDrainScheduled || _historyHydrationPaused || _isDisposed) {
      return;
    }
    _hydrationDrainScheduled = true;
    unawaited(_drainHistoryHydration());
  }

  Future<void> _drainHistoryHydration() async {
    final generation = _historyHydrationGeneration;
    try {
      while (!_historyHydrationPaused &&
          !_isDisposed &&
          generation == _historyHydrationGeneration &&
          _hydrationQueue.isNotEmpty) {
        final take = _hydrationQueue.length < 24 ? _hydrationQueue.length : 24;
        final batch = _hydrationQueue.take(take).toList(growable: false);
        _hydrationQueue.removeRange(0, take);
        for (final message in batch) {
          _hydrationQueuedIds.remove(message.id);
        }
        _resolveSendersIfNeeded(batch);
        _resolveRepliesIfNeeded(batch);
        _resolveForwardsIfNeeded(batch);
        _resolveViaBotsIfNeeded(batch);
        // Give scrolling, painting and user initiated requests a turn before
        // the next enrichment batch.
        await Future<void>.delayed(Duration.zero);
      }
    } finally {
      _hydrationDrainScheduled = false;
      if (!_historyHydrationPaused && _hydrationQueue.isNotEmpty) {
        _scheduleHydrationDrain();
      }
    }
  }

  void _invalidateHistoryHydration(Iterable<int> retainedIds) {
    final retained = retainedIds.toSet();
    _historyHydrationGeneration++;
    _hydrationQueue.removeWhere((message) {
      final remove = !retained.contains(message.id);
      if (remove) _hydrationQueuedIds.remove(message.id);
      return remove;
    });
    _autoTranslateQueue.removeWhere((id) => !retained.contains(id));
    _autoTranslateQueued.removeWhere((id) => !retained.contains(id));
    _autoTranslateFailed.removeWhere((id) => !retained.contains(id));
  }

  bool _messageIsRetained(int messageId) =>
      !_isDisposed && _allMessages.any((message) => message.id == messageId);

  /// For each message that replies to another, resolve the quoted sender +
  /// preview — from the already-loaded list when possible, else via
  /// getRepliedMessage (handles cross-chat / edge cases after an offline lookup).
  void _resolveRepliesIfNeeded(List<ChatMessage> batch) {
    final prioritized = _prioritizeHydration(batch);
    for (final candidate in prioritized) {
      final m = _messageById(candidate.id);
      if (m == null) continue;
      final rid = m.replyToMessageId;
      if (rid == null) continue;
      // TDLib reply metadata is complete without a thumbnail for ordinary
      // text replies. Treat the explicit state as authoritative; requiring an
      // image here caused every resolved text reply to be fetched again after
      // each hydration pass, and each completion recursively rescanned the
      // transcript.
      if (!replyQuoteNeedsHydration(m) &&
          m.replyQuoteState != ReplyQuoteState.failed) {
        final senderId = m.replyToSenderUserId;
        if (m.replyQuoteState == ReplyQuoteState.resolved &&
            (m.replyToSender?.isEmpty ?? true) &&
            senderId != null) {
          unawaited(_resolveQuotedSender(m.id, senderId));
        }
        continue;
      }
      final replyMessageId = m.id;
      final targetChatId = m.replyToChatId ?? chatId;
      final idx = targetChatId == chatId
          ? _allMessages.indexWhere((x) => x.id == rid)
          : -1;
      if (idx >= 0) {
        final target = _messageById(replyMessageId) ?? m;
        _applyReply(target, _allMessages[idx]);
        _replyHydrationAttempts.remove(_replyKey(m));
        replyQuoteUpdates.changed(target.id);
        continue;
      }
      final cached = _replyMessageCache[_replyKey(m)];
      if (cached != null) {
        ReplyHydrationDiagnostics.cacheHits++;
        _applyReply(m, cached);
        replyQuoteUpdates.changed(m.id);
        continue;
      }
      if (m.replyQuoteState == ReplyQuoteState.failed ||
          (_replyHydrationAttempts[_replyKey(m)] ?? 0) >= 3 ||
          _replyHydrationRetryScheduled.contains(_replyKey(m)))
        continue;
      if (!_replyHydrationInFlight.contains(_replyKey(m)) &&
          _replyHydrationInFlight.length < _maxReplyHydrationConcurrent) {
        unawaited(_fetchQuotedMessage(m));
      }
    }
  }

  (int, int) _replyKey(ChatMessage m) =>
      (m.replyToChatId ?? chatId, m.replyToMessageId!);

  Iterable<ChatMessage> _replyOwners((int, int) key) => _allMessages.where(
    (m) => m.replyToMessageId != null && _replyKey(m) == key,
  );

  void retryReplyQuote(int messageId) {
    final message = _messageById(messageId);
    if (message == null || message.replyToMessageId == null || _isDisposed)
      return;
    final key = _replyKey(message);
    if (_replyHydrationInFlight.contains(key) ||
        _replyHydrationRetryScheduled.contains(key))
      return;
    _replyHydrationAttempts.remove(key);
    for (final owner in _replyOwners(key)) {
      if (owner.replyQuoteState != ReplyQuoteState.failed) continue;
      owner.replyQuoteState = ReplyQuoteState.resolving;
      replyQuoteUpdates.changed(owner.id);
    }
    _resolveRepliesIfNeeded([message]);
  }

  Future<void> _fetchQuotedMessage(ChatMessage m) async {
    if (m.replyToMessageId == null || _isDisposed) return;
    final key = _replyKey(m);
    if (_replyHydrationInFlight.contains(key) ||
        _replyHydrationInFlight.length >= _maxReplyHydrationConcurrent)
      return;
    final generation = _lifecycleGeneration;
    final requestClient = _client.requestClientId;
    bool current() =>
        !_isDisposed &&
        generation == _lifecycleGeneration &&
        requestClient == _client.requestClientId;
    _replyHydrationInFlight.add(key);
    final attempt = (_replyHydrationAttempts[key] ?? 0) + 1;
    _replyHydrationAttempts[key] = attempt;
    final elapsed = Stopwatch()..start();
    try {
      final q = await _loadQuotedMessage(m);
      if (!current()) return;
      if (q == null) {
        _scheduleReplyRetry(key, attempt);
        return;
      }
      for (final owner in _replyOwners(key)) {
        _applyReply(owner, q);
        replyQuoteUpdates.changed(owner.id);
      }
      _replyHydrationAttempts.remove(key);
      _replyHydrationRetryScheduled.remove(key);
      if (kDebugMode)
        debugPrint(
          '[reply] resolved in ${elapsed.elapsedMilliseconds}ms owners=${_replyOwners(key).length}',
        );
    } on TdError catch (error) {
      if (!current()) return;
      if (isReplyQuoteTerminalError(error)) {
        for (final owner in _replyOwners(key)) {
          markReplyQuoteUnavailable(owner);
          replyQuoteUpdates.changed(owner.id);
        }
        _replyHydrationAttempts.remove(key);
      } else {
        _scheduleReplyRetry(key, attempt);
      }
    } catch (error) {
      if (kDebugMode)
        debugPrint('[reply] transient error type=${error.runtimeType}');
      if (current()) _scheduleReplyRetry(key, attempt);
    } finally {
      if (generation == _lifecycleGeneration) {
        _replyHydrationInFlight.remove(key);
        if (!_isDisposed) _scheduleReplyHydrationRefill();
      }
    }
  }

  void _scheduleReplyHydrationRefill() {
    if (_isDisposed || _replyHydrationRefillScheduled) return;
    _replyHydrationRefillScheduled = true;
    scheduleMicrotask(() {
      _replyHydrationRefillScheduled = false;
      if (_isDisposed) return;
      final candidates = _visibleReplyWindow();
      _resolveRepliesIfNeeded(candidates);
    });
  }

  Future<ChatMessage?> _loadQuotedMessage(ChatMessage reply) {
    final replyId = reply.replyToMessageId;
    if (replyId == null) return Future<ChatMessage?>.value();
    final targetChatId = reply.replyToChatId ?? chatId;
    final key = (targetChatId, replyId);
    final cached = _replyMessageCache.remove(key);
    if (cached != null) {
      _replyMessageCache[key] = cached;
      ReplyHydrationDiagnostics.cacheHits++;
      return Future<ChatMessage?>.value(cached);
    }
    final pending = _replyMessageLoads[key];
    if (pending != null) {
      ReplyHydrationDiagnostics.cacheHits++;
      return pending;
    }
    final lifecycle = _ownedLifecycle();
    final generation = _lifecycleGeneration;
    final requestClient = _client.requestClientId;
    final future =
        _queryQuotedMessage(
          reply,
          targetChatId: targetChatId,
          lifecycle: lifecycle,
        ).then((quoted) {
          if (quoted != null &&
              !_isDisposed &&
              generation == _lifecycleGeneration &&
              requestClient == _client.requestClientId &&
              (lifecycle == null || _isLifecycleCurrent(lifecycle))) {
            _replyMessageCache[key] = quoted;
            while (_replyMessageCache.length > _maxReplyMessageCache) {
              _replyMessageCache.remove(_replyMessageCache.keys.first);
            }
          }
          return quoted;
        });
    _replyMessageLoads[key] = future;
    return future.whenComplete(() {
      if (identical(_replyMessageLoads[key], future)) {
        _replyMessageLoads.remove(key);
      }
    });
  }

  Future<ChatMessage?> _queryQuotedMessage(
    ChatMessage reply, {
    required int targetChatId,
    required _ChatLifecycleToken? lifecycle,
  }) async {
    final clientId = lifecycle?.clientId ?? _client.requestClientId;
    Future<Map<String, dynamic>> query(Map<String, dynamic> request) {
      final timeout = Duration(
        seconds: request['@type'] == 'getMessageLocally' ? 2 : 12,
      );
      return replyQuery?.call(request, timeout) ??
          _queryTo(request, clientId, timeout: timeout);
    }

    Map<String, dynamic>? raw;
    // Match TDLib's intended pipeline: use the strictly offline lookup first,
    // then ask getRepliedMessage with the *replying* message id. The latter is
    // the canonical API for a non-bundled reply and also handles unknown or
    // cross-chat targets. Never issue getChatHistory per quote: that mutates
    // history loading and can recursively schedule more hydration work.
    try {
      ReplyHydrationDiagnostics.localQueries++;
      raw = await query({
        '@type': 'getMessageLocally',
        'chat_id': targetChatId,
        'message_id': reply.replyToMessageId,
      });
    } catch (_) {}
    if (_isDisposed || (lifecycle != null && !_isLifecycleCurrent(lifecycle)))
      return null;
    if (raw == null) {
      ReplyHydrationDiagnostics.networkQueries++;
      raw = await query({
        '@type': 'getRepliedMessage',
        'chat_id': chatId,
        'message_id': reply.id,
      });
    }
    if (lifecycle != null && !_isLifecycleCurrent(lifecycle)) return null;
    return TDParse.message(raw);
  }

  void _scheduleReplyRetry((int, int) key, int attempt) {
    if (_isDisposed || _replyOwners(key).isEmpty) return;
    final generation = _lifecycleGeneration;
    if (attempt < 3) {
      if (!_replyHydrationRetryScheduled.add(key)) return;
      ReplyHydrationDiagnostics.retries++;
      Future<void>.delayed(
        Duration(milliseconds: attempt == 1 ? 500 : 1500),
        () {
          if (_isDisposed || generation != _lifecycleGeneration) return;
          _replyHydrationRetryScheduled.remove(key);
          _resolveRepliesIfNeeded(_replyOwners(key).toList());
        },
      );
    } else {
      _replyHydrationRetryScheduled.remove(key);
      for (final owner in _replyOwners(key)) {
        if (!replyQuoteNeedsHydration(owner)) continue;
        finishReplyQuoteAfterTransientFailure(owner);
        replyQuoteUpdates.changed(owner.id);
      }
    }
  }

  ChatMessage? _messageById(int id) {
    for (final message in _allMessages) {
      if (message.id == id) return message;
    }
    return null;
  }

  void _applyReply(ChatMessage m, ChatMessage quoted) {
    if (!m.replyToQuoteIsManual ||
        m.replyToPreview == null ||
        m.replyToPreview!.trim().isEmpty) {
      setReplyPreview(m, quoted);
    }
    m.replyToImage ??= TDParse.replyQuoteImage(
      quoted,
      pollOptionId: m.replyToPollOptionId,
    );
    m.replyToDate = quoted.date;
    m.replyQuoteState = ReplyQuoteState.resolved;
    if (quoted.isOutgoing) {
      m.replyToSender = meName;
      return;
    }
    // Name the actual author of the quoted message — never the chat/group name.
    final name = quoted.senderName;
    if (name != null && name.isNotEmpty) {
      m.replyToSender = name;
      return;
    }
    final sid = quoted.senderId ?? m.replyToSenderUserId;
    m.replyToSenderUserId = sid;
    final cached = sid == null ? null : _senderCache[sid];
    if (cached != null) {
      m.replyToSender = cached.name;
    } else if (sid != null) {
      final profile = SenderProfileCache.shared.get(sid);
      if (profile != null) {
        final info = _SenderInfo(
          profile.name,
          profile.photo,
          MemberRole.member,
          null,
          isPremium: profile.isPremium,
          accentColorId: profile.accentColorId,
          emojiStatusId: profile.emojiStatusId,
        );
        _senderCache[sid] = info;
        m.replyToSender = info.name;
      } else {
        m.replyToSender = ''; // resolve in the background, fill on next render
        unawaited(_resolveQuotedSender(m.id, sid));
      }
    } else {
      m.replyToSender = isGroup ? '' : peerTitle;
    }
  }

  /// Resolves a quoted message's author name (user or chat sender) and patches
  /// the reply in place. Reuses the sender cache populated for the transcript.
  Future<void> _resolveQuotedSender(int replyMessageId, int senderId) async {
    final generation = _lifecycleGeneration;
    final requested = _messageById(replyMessageId);
    if (requested?.replyToMessageId == null) return;
    final targetKey = _replyKey(requested!);
    final existing = _senderCache[senderId];
    if (existing != null) {
      final target = _messageById(replyMessageId);
      if (target == null) return;
      target.replyToSender = existing.name;
      replyQuoteUpdates.changed(target.id);
      return;
    }
    final profile = SenderProfileCache.shared.get(senderId);
    if (profile != null && profile.name.isNotEmpty) {
      _senderCache[senderId] = _SenderInfo(
        profile.name,
        profile.photo,
        MemberRole.member,
        null,
        isPremium: profile.isPremium,
        accentColorId: profile.accentColorId,
        emojiStatusId: profile.emojiStatusId,
      );
      final target = _messageById(replyMessageId);
      if (target == null) return;
      target.replyToSender = profile.name;
      replyQuoteUpdates.changed(target.id);
      return;
    }
    var load = _replySenderLoads[senderId];
    if (load == null) {
      load = _loadQuotedSenderName(senderId);
      _replySenderLoads[senderId] = load;
      unawaited(
        load.whenComplete(() {
          if (identical(_replySenderLoads[senderId], load)) {
            _replySenderLoads.remove(senderId);
          }
        }),
      );
    }
    final name = await load;
    final current = _messageById(replyMessageId);
    if (_isDisposed ||
        generation != _lifecycleGeneration ||
        current?.replyToMessageId == null ||
        _replyKey(current!) != targetKey)
      return;
    if (name != null && name.isNotEmpty) {
      for (final message in _allMessages) {
        final isRequested = message.id == replyMessageId;
        final sameSender = message.replyToSenderUserId == senderId;
        if ((isRequested || sameSender) &&
            (message.replyToSender?.isEmpty ?? true)) {
          message.replyToSender = name;
          replyQuoteUpdates.changed(message.id);
        }
      }
    }
  }

  Future<String?> _loadQuotedSenderName(int senderId) async {
    try {
      if (senderId > 0) {
        final user = await _query({'@type': 'getUser', 'user_id': senderId});
        return TDParse.userName(user);
      }
      final chat = await _query({'@type': 'getChat', 'chat_id': senderId});
      return chat.str('title');
    } catch (_) {
      return null;
    }
  }

  // MARK: - Merge / mutate

  void _recordIncomingSpamSample(ChatMessage message) {
    if (message.isOutgoing || message.isService) return;
    _recentIncoming.add(
      SpamSample(
        senderId: message.senderId,
        textHash: message.text.hashCode,
        contentType: message.contentType,
        unixTime: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      ),
    );
    if (_recentIncoming.length > _recentIncomingCap) {
      _recentIncoming.removeRange(
        0,
        _recentIncoming.length - _recentIncomingCap,
      );
    }
  }

  bool _isBlockedMessage(ChatMessage message) {
    if (message.isOutgoing || message.isService) return false;
    final senderId = message.senderId;
    if (senderId != null && _blockedSenderIds.contains(senderId)) return true;
    return KeywordBlocker.shared.matchesMessage(
      message,
      recentSamples: _recentIncoming,
    );
  }

  void _applyKeywordFilter() {
    messages =
        _allMessages.where((message) => !_isBlockedMessage(message)).toList()
          ..sort((a, b) => a.id.compareTo(b.id));
    notifyTranscript();
  }

  HistoryMergeDelta _merge(
    List<ChatMessage> incoming, {
    bool notify = true,
    bool trimLatestIfSafe = false,
  }) {
    var delta = const HistoryMergeDelta();
    if (incoming.isEmpty) return delta;
    final byId = {for (final m in _allMessages) m.id: m};
    for (final incomingMessage in incoming) {
      var message = incomingMessage;
      final raw = _historyChanges.payload(message);
      if (raw != null) {
        final reconciled = _historyRepository.journal.reconcile(
          _lifecycleClientId ?? _client.requestClientId,
          chatId,
          raw,
        );
        if (reconciled == null) continue;
        if (!identical(raw, reconciled)) {
          final latest = TDParse.message(reconciled);
          if (latest == null) continue;
          message = latest;
          _historyChanges.remember(message, reconciled);
        }
      }
      // 服务端已确认删除的消息（删除更新先于在途抓取结果到达）：跳过，
      // 防止已删消息在窗口里短暂“复活”。
      if (_deletedMessageIds.contains(message.id)) continue;
      _rememberRowIdentity(message.id);
      final existing = byId[message.id];
      final change = _historyChanges.compare(existing, message);
      delta = delta.combine(change);
      if (!change.changed) continue;
      if (existing != null) {
        _inheritOutgoingMediaPath(
          existing,
          message,
          allowFileIdChange: existing.isSending,
        );
        message.senderName ??= existing.senderName;
        message.senderPhoto ??= existing.senderPhoto;
        message.senderRole ??= existing.senderRole;
        message.senderTitle ??= existing.senderTitle;
        message.contact?.photo ??= existing.contact?.photo;
        message.uploadProgress ??= existing.uploadProgress;
        // Keep one monotonic reply snapshot across history/content updates.
        message.mergeReplyQuoteSnapshotFrom(
          existing,
          inheritMissingTarget: true,
        );
        _preserveMediaLayoutSize(existing, message);
      }
      if (!message.isSending) message.uploadProgress = null;
      byId[message.id] = message;
    }
    if (!delta.changed) return delta;
    _allMessages = byId.values.toList()..sort((a, b) => a.id.compareTo(b.id));
    if (kDebugMode &&
        _allMessages.length > _historyWindow.maxMessages + 50 &&
        !_historyWindowWarningLogged) {
      _historyWindowWarningLogged = true;
      debugPrint(
        '[history-window] chat=$chatId size=${_allMessages.length} '
        'hydration=${_hydrationQueue.length} '
        'resources=${MemoryBudgetController.shared.debugSnapshot}',
      );
    }
    if (trimLatestIfSafe) _trimLatestMessageWindowAfterLiveMerge();
    final defaultMarkupMessage = byId[_defaultReplyMarkupId];
    final defaultMarkupPayload = defaultMarkupMessage == null
        ? null
        : _historyChanges.payload(defaultMarkupMessage);
    if (defaultMarkupPayload != null && _currentMarkupSource == null) {
      _applyDefaultMarkupSource(
        defaultMarkupPayload,
        message: defaultMarkupMessage,
      );
    }
    if (notify) {
      _applyKeywordFilter();
    } else {
      messages =
          _allMessages.where((message) => !_isBlockedMessage(message)).toList()
            ..sort((a, b) => a.id.compareTo(b.id));
    }
    _maybeAutoTranslate([
      for (final message in incoming)
        if (byId[message.id] != null) byId[message.id]!,
    ]);
    return delta;
  }

  /// Avoid bubble size jumps while a send/upload swaps photo size payloads
  /// (full original → mid thumb, or missing dims → fitted dims).
  void _preserveMediaLayoutSize(ChatMessage existing, ChatMessage next) {
    // Once TDLib has accepted the message, its geometry is authoritative.
    // Keeping a larger local pair after sendSucceeded masked malformed
    // outgoing metadata in Navo while official clients showed the bad ratio.
    if (!existing.isSending) return;
    final ew = existing.imageWidth;
    final eh = existing.imageHeight;
    if (ew == null || eh == null || ew < 64 || eh < 64) return;
    final nw = next.imageWidth;
    final nh = next.imageHeight;
    if (nw == null || nh == null || nw < 64 || nh < 64) {
      next.imageWidth = ew;
      next.imageHeight = eh;
      return;
    }
    // Keep the larger (more original) pair when aspect is roughly unchanged.
    final existingAspect = ew / eh;
    final nextAspect = nw / nh;
    final aspectDelta = (existingAspect - nextAspect).abs() / existingAspect;
    if (aspectDelta > 0.08) return;
    if (ew * eh >= nw * nh) {
      next.imageWidth = ew;
      next.imageHeight = eh;
    }
  }

  void _inheritOutgoingMediaPath(
    ChatMessage previous,
    ChatMessage next, {
    bool allowFileIdChange = false,
  }) {
    if (previous.contentType != next.contentType ||
        (next.contentType != 'messageVideo' &&
            next.contentType != 'messagePhoto')) {
      return;
    }
    final photo = next.contentType == 'messagePhoto';
    final oldFile = photo ? previous.image : previous.video;
    final newFile = photo ? next.image : next.video;
    if (oldFile == null ||
        newFile == null ||
        (!previous.isOutgoing &&
            !previous.isSending &&
            !oldFile.localIsUploadSource &&
            !allowFileIdChange) ||
        (!allowFileIdChange && oldFile.id != newFile.id)) {
      return;
    }
    final retained = retainOutgoingVideoLocalPath(
      oldFile,
      newFile,
      previousWasSending: previous.isSending,
    );
    if (photo) {
      next.image = retained;
    } else {
      next.video = retained;
    }
  }

  void _handleUploadProgress(Map<String, dynamic>? file) {
    if (file == null) return;
    final fileId = file.integer('id');
    final localPath = file.obj('local')?.str('path');
    if ((fileId == null || fileId <= 0) &&
        (localPath == null || localPath.isEmpty)) {
      return;
    }
    final remote = file.obj('remote');
    final uploading = remote?.boolean('is_uploading_active') ?? false;
    final uploaded = remote?.integer('uploaded_size') ?? 0;
    final expected = file.integer('expected_size') ?? file.integer('size') ?? 0;
    final progress = (!uploading || expected <= 0)
        ? null
        : (uploaded / expected).clamp(0.0, 1.0);

    final changedMessageIds = <int>[];
    for (final message in _allMessages) {
      if (!message.isSending ||
          !_messageUsesFile(message, fileId, localPath: localPath)) {
        continue;
      }
      if (message.uploadProgress == progress) continue;
      message.uploadProgress = progress;
      changedMessageIds.add(message.id);
    }
    for (final messageId in changedMessageIds) {
      messageMetadataUpdates.changed(messageId);
    }
    if (kDebugMode && changedMessageIds.isNotEmpty) {
      debugPrint(
        '[upload] chat=$chatId fileId=$fileId matched=true progress=$progress',
      );
    }
  }

  bool _messageUsesFile(ChatMessage message, int? fileId, {String? localPath}) {
    bool matches(TdFileRef? ref) =>
        ref != null &&
        ((fileId != null && fileId > 0 && ref.id == fileId) ||
            (localPath != null &&
                localPath.isNotEmpty &&
                ref.localPath == localPath));
    if (matches(message.video)) return true;
    if (matches(message.image)) return true;
    if (matches(message.image?.thumbnail)) return true;
    if (matches(message.document?.file)) return true;
    if (matches(message.music?.file)) return true;
    if (matches(message.voice?.file)) return true;
    return false;
  }

  void _applySendResult({
    required int? oldMessageId,
    required Map<String, dynamic>? raw,
    required bool succeeded,
  }) {
    final message = raw == null ? null : TDParse.message(raw);
    if (message == null) return;
    final pendingInTranscript =
        oldMessageId != null && _messageById(oldMessageId) != null;
    if (succeeded && message.isOutgoing && pendingInTranscript) {
      outgoingThemeMotion.value++;
    }
    final sendingId = oldMessageId == null
        ? _outgoingSendingId(raw!)
        : _sendingIdByTemporaryMessageId.remove(oldMessageId) ??
              _outgoingSendingId(raw!);
    final replySnapshot = sendingId == null
        ? null
        : _pendingOutgoingReplies.remove(sendingId)?.$1;
    if (oldMessageId != null && oldMessageId != message.id) {
      final pending = _messageById(oldMessageId);
      if (pending != null) {
        _inheritOutgoingMediaPath(pending, message, allowFileIdChange: true);
        // A successful server result is authoritative: only enrich an existing
        // matching reply target. A failed local row can retain the frozen
        // target while it remains retryable.
        if (!succeeded ||
            message.replyToMessageId == pending.replyToMessageId) {
          message.mergeReplyQuoteSnapshotFrom(
            pending,
            inheritMissingTarget: !succeeded,
          );
        }
        _debugCheckOutgoingMediaAspect(pending, message);
      }
      if (replySnapshot != null &&
          (!succeeded || message.replyToMessageId == replySnapshot.messageId)) {
        replySnapshot.applyTo(message, inheritTarget: !succeeded);
      }
      _migrateRowIdentity(oldMessageId, message.id);
      _allMessages.removeWhere((m) => m.id == oldMessageId);
    } else {
      if (replySnapshot != null &&
          (!succeeded || message.replyToMessageId == replySnapshot.messageId)) {
        replySnapshot.applyTo(message, inheritTarget: !succeeded);
      }
      _rememberRowIdentity(message.id);
    }
    _merge([message]);
    _resolveRepliesIfNeeded([message]);
  }

  void _debugCheckOutgoingMediaAspect(ChatMessage pending, ChatMessage sent) {
    final pw = pending.imageWidth;
    final ph = pending.imageHeight;
    final sw = sent.imageWidth;
    final sh = sent.imageHeight;
    if (pw == null || ph == null || sw == null || sh == null) return;
    if (pw <= 0 || ph <= 0 || sw <= 0 || sh <= 0) return;
    final expected = pw / ph;
    final actual = sw / sh;
    final delta = (expected - actual).abs() / expected;
    if (delta <= 0.02) return;
    OutgoingMediaDiagnostics.sendResultAspectMismatch++;
    if (kDebugMode) {
      debugPrint(
        '[outgoing-media] TDLib result aspect mismatch '
        'expected=${expected.toStringAsFixed(4)} '
        'actual=${actual.toStringAsFixed(4)}',
      );
    }
  }

  void _replaceText(
    int messageId,
    String text, {
    bool edited = false,
    List<MessageTextEntity>? entities,
    List<CustomEmojiEntity>? customEmoji,
    MessageLinkPreview? linkPreview,
    bool updateLinkPreview = false,
    String? mediaCaption,
    bool updateMediaCaption = false,
  }) {
    final index = messages.indexWhere((m) => m.id == messageId);
    final allIndex = _allMessages.indexWhere((m) => m.id == messageId);
    if (index < 0 && allIndex < 0) return;
    final target = allIndex >= 0 ? _allMessages[allIndex] : messages[index];
    target.text = text;
    if (updateMediaCaption) {
      target.mediaCaption = mediaCaption;
    } else if (edited && target.supportsCaptionEdit) {
      target.mediaCaption = text;
    }
    if (entities != null) target.textEntities = entities;
    if (customEmoji != null) target.customEmoji = customEmoji;
    if (updateLinkPreview) target.linkPreview = linkPreview;
    if (edited) target.isEdited = true;
    _applyKeywordFilter();
  }

  void _replaceReplyMarkup(int messageId, Map<String, dynamic>? replyMarkup) {
    if (messageId == _defaultReplyMarkupId) {
      final source = _currentMarkupSource;
      if (replyMarkup == null || TDParse.isReplyKeyboardRemove(replyMarkup)) {
        _updateDefaultReplyMarkup(0, live: true);
      } else {
        _updateDefaultReplyMarkup(
          messageId,
          live: true,
          raw: source == null ? null : {...source, 'reply_markup': replyMarkup},
        );
      }
      _publishComposer();
    }
    final index = messages.indexWhere((m) => m.id == messageId);
    final allIndex = _allMessages.indexWhere((m) => m.id == messageId);
    if (index < 0 && allIndex < 0) return;
    final buttonRows = TDParse.messageButtonRows(replyMarkup);
    final replyKeyboard = TDParse.replyKeyboardMarkup(replyMarkup);
    final removes = TDParse.isReplyKeyboardRemove(replyMarkup);
    void apply(ChatMessage target) {
      target.buttonRows = buttonRows;
      target.replyKeyboard = replyKeyboard;
      target.removesReplyKeyboard = removes;
    }

    if (index >= 0) apply(messages[index]);
    if (allIndex >= 0) apply(_allMessages[allIndex]);
    // 新列表身份使 transcript 的 identical() 缓存失效，按钮/键盘立即刷新。
    messages = List<ChatMessage>.of(messages);
    notifyTranscript();
  }

  void _setTranslationLoading(int messageId, bool loading) {
    final target = _messageRefs(messageId);
    if (target.isEmpty) return;
    for (final message in target) {
      message.isTranslating = loading;
    }
    notifyTranscript();
  }

  void _replaceTranslation(
    int messageId,
    String text,
    List<MessageTextEntity> entities,
    String languageCode, {
    bool auto = false,
  }) {
    final target = _messageRefs(messageId);
    if (target.isEmpty) return;
    for (final message in target) {
      message.translationText = text;
      message.translationEntities = entities;
      message.translationLanguageCode = languageCode;
      message.isTranslating = false;
      if (auto) message.autoTranslated = true;
    }
    _translationGeneration++;
    notifyTranscript();
  }

  // MARK: - Auto-translate

  /// 设置当前可见消息区间（按消息 id，升序窗口）。仅区间内的消息会被自动
  /// 翻译，避免屏幕外气泡翻译完成改变高度而把视口内容顶开。
  void setAutoTranslateViewport(int? minId, int? maxId) {
    if (_autoTranslateViewportMinId == minId &&
        _autoTranslateViewportMaxId == maxId) {
      return;
    }
    _autoTranslateViewportMinId = minId;
    _autoTranslateViewportMaxId = maxId;
    _drainAutoTranslate();
  }

  /// 用户正在滚动/惯性滑动时暂停自动翻译，滚动停止后恢复队列。
  void setAutoTranslateScrolling(bool scrolling) {
    if (_autoTranslateScrolling == scrolling) return;
    _autoTranslateScrolling = scrolling;
    if (!scrolling) _drainAutoTranslate();
  }

  int? get chatTranslationAccountId => meId ?? int.tryParse(accountId ?? '');

  bool get chatAutoTranslateEnabled {
    final translation = translationController;
    if (translation == null || !translation.enabled || isSecretChat) {
      return false;
    }
    return autoTranslateStore?.isChatEnabled(
          chatId,
          defaultEnabled: translation.autoTranslateEnabled,
          accountId: chatTranslationAccountId,
        ) ??
        translation.autoTranslateEnabled;
  }

  void _maybeAutoTranslate(List<ChatMessage> incoming) {
    if (incoming.isEmpty) return;
    final translation = translationController;
    if (translation == null || !chatAutoTranslateEnabled) return;
    final target = translation.targetLanguageCode.trim();
    if (target.isEmpty) return;
    final skip = translation.skipLanguages;

    for (final message in incoming) {
      if (!_autoTranslateEligible(message, target, skip)) continue;
      _autoTranslateQueued.add(message.id);
      _autoTranslateQueue.add(message.id);
    }
    _drainAutoTranslate();
  }

  /// 全局/聊天自动翻译偏好变化后重估（监听 TranslationController 与
  /// AutoTranslateChatStore）：开启时把可见区未翻译消息重新入队立即翻译，
  /// 关闭时清除已加载译文并回退原文。
  void reEvaluateAutoTranslate() {
    if (_isDisposed) return;
    final translation = translationController;
    if (translation == null || !chatAutoTranslateEnabled) {
      _clearAutoTranslations();
      return;
    }
    final target = translation.targetLanguageCode.trim();
    if (target.isEmpty) return;
    final skip = translation.skipLanguages;
    _autoTranslateFailed.clear();
    final minId = _autoTranslateViewportMinId;
    final maxId = _autoTranslateViewportMaxId;
    var added = false;
    for (final m in messages) {
      if (minId != null && m.id < minId) continue;
      if (maxId != null && m.id > maxId) continue;
      if (_autoTranslateEligible(m, target, skip)) {
        _autoTranslateQueued.add(m.id);
        _autoTranslateQueue.add(m.id);
        added = true;
      }
    }
    if (added) _drainAutoTranslate();
  }

  void _onAutoTranslatePrefsChanged() => reEvaluateAutoTranslate();

  /// 清除已加载消息的译文并回退原文（关闭聊天/全局自动翻译时）。
  void _clearAutoTranslations() {
    var changed = false;
    for (final m in messages) {
      if (m.translationText != null ||
          m.translationLanguageCode != null ||
          m.isTranslating ||
          m.autoTranslated) {
        m.translationText = null;
        m.translationEntities = const [];
        m.translationLanguageCode = null;
        m.isTranslating = false;
        m.autoTranslated = false;
        m.showOriginal = false;
        changed = true;
      }
    }
    if (!changed &&
        _autoTranslateQueue.isEmpty &&
        _autoTranslateQueued.isEmpty) {
      return;
    }
    _autoTranslateQueue.clear();
    _autoTranslateQueued.clear();
    _autoTranslateFailed.clear();
    _translationGeneration++;
    notifyTranscript();
  }

  bool _autoTranslateEligible(
    ChatMessage message,
    String target,
    Set<String> skip,
  ) {
    if (message.isOutgoing ||
        message.isService ||
        message.id <= 0 ||
        message.isTranslating ||
        (message.translationText?.isNotEmpty ?? false) ||
        _autoTranslateQueued.contains(message.id) ||
        _autoTranslateFailed.contains(message.id)) {
      return false;
    }
    final text = message.text.trim();
    if (text.isEmpty) return false;
    if (!shouldAutoTranslateText(text, target)) return false;
    if (skip.isNotEmpty) {
      final family = dominantScriptFamily(text);
      if (family != null && skip.contains(family)) return false;
    }
    return true;
  }

  void _drainAutoTranslate() {
    if (_autoTranslateScrolling) return;
    if (translationController == null) return;
    // 首帧布局完成、可见区间上报前不启动任何自动翻译。
    if (_autoTranslateViewportMinId == null ||
        _autoTranslateViewportMaxId == null) {
      return;
    }
    // “贴底最新一条”兜底：新消息到达时视口区间可能仍是旧值，若之后没有
    // 滚动/新消息触发重新上报，队列里的最新一条会被一直跳过（旧版表现为
    // “最新一条自动翻译不了”）。贴底时最新一条处于底部边缘，翻译不会
    // 顶开视口内容，允许直接处理。
    final atLoadedTip = !_hasNewerHistory && !anchoredHistory;
    final lastLoadedId = _allMessages.isEmpty ? 0 : _allMessages.last.id;
    final target = translationController!.targetLanguageCode.trim();
    if (target.isEmpty) return;
    var i = 0;
    while (i < _autoTranslateQueue.length &&
        _autoTranslateInFlight < _maxAutoTranslateConcurrent) {
      final messageId = _autoTranslateQueue[i];
      // 等待滚动到该消息附近后再翻译；不阻塞可见区后续消息。
      if (_autoTranslateViewportMinId != null &&
          _autoTranslateViewportMaxId != null &&
          (messageId < _autoTranslateViewportMinId! ||
              messageId > _autoTranslateViewportMaxId!)) {
        final isBottomNewest = atLoadedTip && messageId == lastLoadedId;
        if (!isBottomNewest) {
          i++;
          continue;
        }
      }
      _autoTranslateQueue.removeAt(i);
      _autoTranslateQueued.remove(messageId);
      _autoTranslateInFlight++;
      unawaited(_autoTranslateOne(messageId, target));
    }
  }

  Future<void> _autoTranslateOne(int messageId, String target) async {
    try {
      final translation = translationController;
      if (translation == null) return;
      final index = messages.indexWhere((m) => m.id == messageId);
      if (index < 0) return;
      final message = messages[index];
      final provider = translation.provider;
      if (kDebugMode) {
        debugPrint(
          '[translation] auto start chat=$chatId message=$messageId '
          'provider=${provider.storageValue} target=$target',
        );
      }
      if (provider == TranslationProvider.tdlib) {
        await translateMessage(messageId, target, auto: true);
      } else if (provider == TranslationProvider.iosSystem ||
          provider == TranslationProvider.androidMlKit) {
        await translateMessageExternally(
          messageId,
          target,
          () => NativeTranslationApi.translate(
            text: _autoTranslateSourceText(message),
            sourceLanguageCode: 'autodetect',
            targetLanguageCode: target,
          ),
          auto: true,
        );
      } else {
        await translateMessageExternally(
          messageId,
          target,
          () => ThirdPartyTranslationApi.translate(
            provider: provider,
            text: _autoTranslateSourceText(message),
            sourceLanguageCode: 'autodetect',
            targetLanguageCode: target,
            lingvaEndpoint: translation.lingvaEndpoint,
            libreTranslateEndpoint: translation.libreTranslateEndpoint,
            libreTranslateApiKey: translation.libreTranslateApiKey,
          ),
          auto: true,
        );
      }
    } catch (e) {
      if (kDebugMode) {
        debugPrint(
          '[translation] auto failed chat=$chatId message=$messageId '
          'target=$target: $e',
        );
      }
      _autoTranslateFailed.add(messageId);
      _setTranslationLoading(messageId, false);
    } finally {
      _autoTranslateInFlight--;
      _drainAutoTranslate();
    }
  }

  String _autoTranslateSourceText(ChatMessage message) {
    final parts = [
      message.text,
      message.linkPreview?.title ?? '',
      message.linkPreview?.description ?? '',
    ].where((p) => p.trim().isNotEmpty);
    return _sanitizeTranslationText(parts.join('\n'));
  }

  /// 第三方/本机翻译接口对占位符（U+FFFC 对象替换符）、零宽与控制字符
  /// 敏感，发送前剔除，避免整条文本被判无效而翻译失败。
  String _sanitizeTranslationText(String text) => text
      .replaceAll('\uFFFC', '')
      .replaceAll(
        RegExp(r'[\u0000-\u0008\u000B\u000C\u000E-\u001F\u200B-\u200F\uFEFF]'),
        '',
      )
      .trim();

  List<ChatMessage> _messageRefs(int messageId) {
    final refs = <ChatMessage>[];
    final index = messages.indexWhere((m) => m.id == messageId);
    final allIndex = _allMessages.indexWhere((m) => m.id == messageId);
    if (index >= 0) refs.add(messages[index]);
    if (allIndex >= 0 &&
        (index < 0 || !identical(messages[index], _allMessages[allIndex]))) {
      refs.add(_allMessages[allIndex]);
    }
    return refs;
  }

  void _removeMessages(List<int> ids) {
    if (ids.isEmpty) return;
    final removed = ids.toSet();
    if (removed.contains(_defaultReplyMarkupId)) {
      _updateDefaultReplyMarkup(0);
    }
    for (final id in removed) {
      final sendingId = _sendingIdByTemporaryMessageId.remove(id);
      if (sendingId != null) _pendingOutgoingReplies.remove(sendingId);
    }
    final serverLast = _serverLastMessageId;
    // Allocate new lists so chat_view transcript cache (identical()) invalidates.
    _allMessages = _allMessages.where((m) => !removed.contains(m.id)).toList();
    messages = messages.where((m) => !removed.contains(m.id)).toList();
    // 最新已知服务端消息被删除时回退游标：否则 _windowBehindTip 会一直
    // 为 true（已无新消息却显示跳到底、定位不到底）。
    if (serverLast != null && serverLast > 0 && removed.contains(serverLast)) {
      _serverLastMessageId = _allMessages.isNotEmpty
          ? _allMessages.last.id
          : null;
    }
    // 删除消息后立即重估“是否到最新”（tip 被删则回退游标）。
    _refreshHasNewerHistory();
    _rowIdentity.removeWhere((id, _) => removed.contains(id));
    if (replyTo != null && removed.contains(replyTo!.id)) replyTo = null;
    if (editingMessage != null && removed.contains(editingMessage!.id)) {
      setEdit(null);
    }
    final pinsChanged = pinnedMessages.any((m) => removed.contains(m.id));
    if (pinsChanged) {
      _removePinnedIds(removed, notify: false);
    }
    notifyTranscript();
  }

  /// Drops ids from the local pin list (delete / unpin updates).
  void _removePinnedIds(Set<int> ids, {bool notify = true}) {
    if (ids.isEmpty || !pinnedMessages.any((m) => ids.contains(m.id))) {
      return;
    }
    final keepId = pinnedMessage != null && !ids.contains(pinnedMessage!.id)
        ? pinnedMessage!.id
        : null;
    pinnedMessages = pinnedMessages.where((m) => !ids.contains(m.id)).toList();
    if (pinnedMessages.isEmpty) {
      pinnedMessage = null;
      pinnedMessageIndex = 0;
      pinnedDismissed = false;
    } else {
      final keepIndex = keepId == null
          ? -1
          : pinnedMessages.indexWhere((m) => m.id == keepId);
      pinnedMessageIndex = keepIndex >= 0
          ? keepIndex
          : pinnedMessageIndex.clamp(0, pinnedMessages.length - 1);
      pinnedMessage = pinnedMessages[pinnedMessageIndex];
    }
    if (notify) notifyTranscript();
  }

  void _patchSender(_SenderInfo info, int senderId) {
    var changed = false;
    for (final m in messages) {
      if (m.senderId != senderId) continue;
      // Outgoing personal messages keep meName/mePhoto in the bubble; still
      // patch outgoing chat-identity posts (senderId < 0).
      if (m.isOutgoing && (m.senderId == null || m.senderId! > 0)) continue;
      final nextTitle = info.title ?? m.senderTitle;
      final photoChanged = m.senderPhoto?.id != info.photo?.id;
      if (m.senderName == info.name &&
          m.senderRole == info.role &&
          m.senderTitle == nextTitle &&
          !photoChanged &&
          m.senderIsPremium == info.isPremium &&
          m.senderAccentColorId == info.accentColorId &&
          m.senderEmojiStatusId == info.emojiStatusId) {
        continue;
      }
      m.senderName = info.name;
      if (info.photo != null) m.senderPhoto = info.photo;
      m.senderRole = info.role;
      m.senderTitle = nextTitle;
      m.senderIsPremium = info.isPremium;
      m.senderAccentColorId = info.accentColorId;
      m.senderEmojiStatusId = info.emojiStatusId;
      changed = true;
    }
    final prompt = _forceReply?.message;
    if (prompt != null &&
        prompt.senderId == senderId &&
        prompt.senderName != info.name) {
      prompt.senderName = info.name;
      _publishComposer();
    }
    if (changed) _scheduleSenderPatchNotify();
  }

  void _scheduleSenderPatchNotify() {
    if (_isDisposed) return;
    if (_senderPatchTimer != null) return;
    _senderPatchTimer = Timer(const Duration(milliseconds: 16), () {
      _senderPatchTimer = null;
      notifyTranscript();
    });
  }

  // MARK: - Sender resolution (groups/channels only)

  void _resolveSendersIfNeeded(List<ChatMessage> batch) {
    _resolveContactUsersIfNeeded(batch);
    if (!isGroup) return;
    final pending = <int>{};
    for (final message in batch) {
      if (message.isService) continue;
      final senderId = message.senderId;
      if (senderId == null) continue;
      // Skip ordinary outgoing self messages; still resolve channel identity.
      if (message.isOutgoing && senderId > 0) continue;
      final cached = _senderCache[senderId];
      if (cached != null) {
        _patchSender(cached, senderId);
        continue;
      }
      // Process-lifetime profile: paint avatar/name immediately on re-entry.
      final profile = SenderProfileCache.shared.get(senderId);
      if (profile != null) {
        final early = _SenderInfo(
          profile.name,
          profile.photo,
          MemberRole.member,
          null,
          isPremium: profile.isPremium,
          accentColorId: profile.accentColorId,
          emojiStatusId: profile.emojiStatusId,
        );
        _senderCache[senderId] = early;
        _patchSender(early, senderId);
      }
      if (!_resolvingSenders.contains(senderId)) {
        pending.add(senderId);
      }
    }
    for (final senderId in pending) {
      _resolvingSenders.add(senderId);
      unawaited(_resolveSender(senderId));
    }
  }

  void _resolveContactUsersIfNeeded(List<ChatMessage> batch) {
    final pending = <int>{};
    for (final message in batch) {
      final contact = message.contact;
      if (contact == null || contact.userId <= 0 || contact.photo != null) {
        continue;
      }
      final cached = TelegramEntityStore.shared.cached(
        TelegramEntityType.user,
        contact.userId,
      );
      final cachedPhoto = TDParse.smallPhoto(cached?.obj('profile_photo'));
      if (cachedPhoto != null) {
        contact.photo = cachedPhoto;
        continue;
      }
      if (!_resolvingContactUsers.contains(contact.userId)) {
        pending.add(contact.userId);
      }
    }
    for (final userId in pending) {
      _resolvingContactUsers.add(userId);
      unawaited(_resolveContactUser(userId));
    }
  }

  Future<void> _resolveContactUser(int userId) async {
    try {
      final user = await TelegramEntityStore.shared.getUser(userId);
      final photo = TDParse.smallPhoto(user.obj('profile_photo'));
      if (_isDisposed || photo == null) return;
      var changed = false;
      for (final message in _allMessages) {
        final contact = message.contact;
        if (contact?.userId == userId && contact?.photo?.id != photo.id) {
          contact!.photo = photo;
          changed = true;
        }
      }
      if (changed) notifyTranscript();
    } catch (_) {
      // Initials remain a complete fallback when a referenced user is hidden.
    } finally {
      _resolvingContactUsers.remove(userId);
    }
  }

  /// Fills `forwardOrigin` for forwarded messages whose origin is a user or
  /// chat we can name (hidden-user names already arrive inline).
  /// Re-resolves when the current label is missing or still equal to the
  /// author signature (which must not stay as the primary title).
  void _resolveForwardsIfNeeded(List<ChatMessage> batch) {
    for (final m in batch) {
      final uid = m.forwardFromUserId;
      final cid = m.forwardFromChatId;
      if (uid == null && cid == null) continue;
      final name = m.forwardOrigin?.trim() ?? '';
      final signature = m.forwardAuthorSignature?.trim();
      final needsResolve =
          name.isEmpty || (signature != null && name == signature);
      if (!needsResolve) continue;
      if (uid != null) {
        final cached = _senderCache[uid];
        if (cached != null) {
          m.forwardOrigin = cached.name;
        } else {
          unawaited(_resolveForwardName(m, userId: uid));
        }
      } else if (cid != null) {
        unawaited(_resolveForwardName(m, chatId: cid));
      }
    }
  }

  void _resolveViaBotsIfNeeded(List<ChatMessage> batch) {
    for (final m in batch) {
      final botId = m.viaBotUserId;
      if (botId == null || botId <= 0) continue;
      if ((m.viaBotUsername ?? '').isNotEmpty) continue;
      unawaited(_resolveViaBotUsername(m, botId));
    }
  }

  Future<void> _resolveViaBotUsername(ChatMessage m, int botId) async {
    try {
      final user = await _query({'@type': 'getUser', 'user_id': botId});
      final username = TDParse.primaryUsername(user);
      if (username.isEmpty || !_messageIsRetained(m.id)) return;
      m.viaBotUsername = username;
      notifyTranscript();
    } catch (_) {}
  }

  Future<void> _resolveForwardName(
    ChatMessage m, {
    int? userId,
    int? chatId,
  }) async {
    try {
      if (userId != null) {
        final user = await _query({'@type': 'getUser', 'user_id': userId});
        m.forwardOrigin = TDParse.userName(user);
      } else if (chatId != null) {
        final chat = await _query({'@type': 'getChat', 'chat_id': chatId});
        m.forwardOrigin = chat.str('title');
      }
      if (_messageIsRetained(m.id) &&
          m.forwardOrigin != null &&
          m.forwardOrigin!.isNotEmpty) {
        notifyTranscript();
      }
    } catch (_) {}
  }

  Future<void> _resolveSender(int senderId) async {
    try {
      if (senderId > 0) {
        await _resolveUserSender(senderId);
      } else {
        await _resolveChatSender(senderId);
      }
    } finally {
      _resolvingSenders.remove(senderId);
    }
  }

  Future<void> _resolveUserSender(int senderId) async {
    String name;
    TdFileRef? photo;
    var isPremium = false;
    var accentColorId = -1;
    var emojiStatusId = 0;
    try {
      final user = await TelegramEntityStore.shared.getUser(senderId);
      name = TDParse.userName(user);
      photo = TDParse.smallPhoto(user.obj('profile_photo'));
      isPremium = user.boolean('is_premium') ?? false;
      accentColorId = user.integer('accent_color_id') ?? -1;
      emojiStatusId =
          user.obj('emoji_status')?.obj('type')?.int64('custom_emoji_id') ??
          user.obj('emoji_status')?.int64('custom_emoji_id') ??
          0;
    } catch (_) {
      name = AppStrings.t(AppStringKeys.chatUserFallbackName, {
        'value1': senderId,
      });
      photo = null;
    }
    if (_isDisposed) return;

    SenderProfileCache.shared.put(
      senderId,
      SenderProfile(
        name: name,
        photo: photo,
        isPremium: isPremium,
        accentColorId: accentColorId,
        emojiStatusId: emojiStatusId,
      ),
    );

    // Paint avatar/name immediately — do not wait for getChatMember.
    final existing = _senderCache[senderId];
    var info = _SenderInfo(
      name,
      photo,
      existing?.role ?? MemberRole.member,
      existing?.title,
      isPremium: isPremium,
      accentColorId: accentColorId,
      emojiStatusId: emojiStatusId,
    );
    _senderCache[senderId] = info;
    _updateChatActionName(senderId, info.name);
    _patchSender(info, senderId);

    if (isChannel) return;

    final role = await _resolveRole(senderId);
    if (_isDisposed) return;
    info = _SenderInfo(
      name,
      photo,
      role.$1,
      role.$2,
      isPremium: isPremium,
      accentColorId: accentColorId,
      emojiStatusId: emojiStatusId,
    );
    _senderCache[senderId] = info;
    _patchSender(info, senderId);
  }

  Future<void> _resolveChatSender(int senderId) async {
    _SenderInfo info;
    try {
      final chat = await TelegramEntityStore.shared.getChat(senderId);
      info = _SenderInfo(
        chat.str('title') ?? telegramText(AppStringKeys.chatInfoGroupMembers),
        TDParse.smallPhoto(chat.obj('photo')),
        MemberRole.member,
        null,
      );
    } catch (_) {
      info = _SenderInfo(
        telegramText(AppStringKeys.chatInfoGroupMembers),
        null,
        MemberRole.member,
        null,
      );
    }
    if (_isDisposed) return;
    _senderCache[senderId] = info;
    _updateChatActionName(senderId, info.name);
    _patchSender(info, senderId);
  }

  void _updateChatActionName(int senderId, String name) {
    final activeAction = _chatActions[senderId];
    if (activeAction != null && activeAction.name.isEmpty) {
      _chatActions[senderId] = _ChatActionInfo(name, activeAction.actionType);
    }
  }

  Future<(MemberRole, String?)> _resolveRole(int userId) async {
    try {
      final member = await _query({
        '@type': 'getChatMember',
        'chat_id': chatId,
        'member_id': {'@type': 'messageSenderUser', 'user_id': userId},
      });
      final status = member.obj('status');
      final cleanTitle = _memberTitle(member, status);
      switch (status?.type) {
        case 'chatMemberStatusCreator':
          return (MemberRole.owner, cleanTitle);
        case 'chatMemberStatusAdministrator':
          return (MemberRole.admin, cleanTitle);
        default:
          return (MemberRole.member, cleanTitle);
      }
    } catch (_) {
      return (MemberRole.member, null);
    }
  }

  String? _memberTitle(
    Map<String, dynamic> member,
    Map<String, dynamic>? status,
  ) {
    final raw =
        status?.str('custom_title') ??
        member.str('custom_title') ??
        member.str('tag') ??
        status?.str('title') ??
        member.str('title');
    final title = raw?.trim();
    return title == null || title.isEmpty ? null : title;
  }
}
