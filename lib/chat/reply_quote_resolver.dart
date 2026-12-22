//
//  reply_quote_resolver.dart
//
//  Shared reply-quote hydration for channel discussion / topic comment lists
//  that are not backed by ChatViewModel.
//

import 'dart:async';

import '../l10n/app_localizations.dart';
import '../l10n/telegram_language_controller.dart';
import '../tdlib/td_client.dart';
import '../tdlib/td_models.dart';
import 'reply_hydration_priority.dart';

class ReplyHydrationDiagnostics {
  ReplyHydrationDiagnostics._();

  static int cacheHits = 0;
  static int localQueries = 0;
  static int networkQueries = 0;
  static int retries = 0;
}

final Map<(int, int, int), ChatMessage> _sharedReplyCache = {};
final Map<(int, int, int), Future<ChatMessage?>> _sharedReplyLoads = {};
const int _maxSharedReplyCache = 256;

/// Fills `replyToPreview` / `replyToSender` / `replyToDate` for messages that
/// reply to others. Prefer same-batch lookup, then TDLib fetch.

Future<void> resolveReplyQuotes(
  List<ChatMessage> messages, {
  required int chatId,
  Future<String?> Function(ChatMessage quoted)? resolveSenderName,
  void Function(ChatMessage message)? onUpdated,
  bool Function()? isCurrent,
}) async {
  final client = TdClient.shared.requestClientId;
  bool current() =>
      (isCurrent?.call() ?? true) && TdClient.shared.requestClientId == client;
  final byId = {for (final m in messages) m.id: m};
  final groups = <(int, int), List<ChatMessage>>{};
  for (final m in messages) {
    if (!replyQuoteNeedsHydration(m)) continue;
    (groups[(m.replyToChatId ?? chatId, m.replyToMessageId!)] ??= []).add(m);
  }
  final pending = groups.entries.toList();
  var cursor = 0;
  Future<void> worker() async {
    while (current() && cursor < pending.length) {
      final group = pending[cursor++];
      final local = group.key.$1 == chatId ? byId[group.key.$2] : null;
      final first = group.value.first;
      if (local == null) {
        await _fetchQuote(
          first,
          chatId: chatId,
          resolveSenderName: resolveSenderName,
          onUpdated: onUpdated,
          isCurrent: current,
        );
      }
      if (!current()) return;
      final original =
          local ?? _sharedReplyCache[(client, group.key.$1, group.key.$2)];
      for (final owner in group.value) {
        if (!current()) return;
        if (original != null) {
          await _applyLocalQuote(
            owner,
            original,
            resolveSenderName,
            onUpdated,
            current,
          );
        } else if (first.replyQuoteState == ReplyQuoteState.missing) {
          markReplyQuoteUnavailable(owner);
          onUpdated?.call(owner);
        } else {
          finishReplyQuoteAfterTransientFailure(owner);
          onUpdated?.call(owner);
        }
      }
    }
  }

  await Future.wait(List.generate(pending.length.clamp(0, 6), (_) => worker()));
}

Future<void> _applyLocalQuote(
  ChatMessage m,
  ChatMessage quoted,
  Future<String?> Function(ChatMessage quoted)? resolveSenderName,
  void Function(ChatMessage)? onUpdated,
  bool Function() isCurrent,
) async {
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
  onUpdated?.call(m);
  if ((m.replyToSender == null || m.replyToSender!.isEmpty)) {
    if (quoted.senderName != null) {
      m.replyToSender = quoted.senderName;
      onUpdated?.call(m);
    } else if (resolveSenderName != null) {
      final target = (m.replyToChatId, m.replyToMessageId);
      unawaited(
        resolveSenderName(quoted).timeout(const Duration(seconds: 2)).then((
          sender,
        ) {
          if (!isCurrent() || target != (m.replyToChatId, m.replyToMessageId))
            return;
          m.replyToSender = sender;
          onUpdated?.call(m);
        }, onError: (Object _, StackTrace __) {}),
      );
    }
  }
}

Future<void> _fetchQuote(
  ChatMessage m, {
  required int chatId,
  Future<String?> Function(ChatMessage quoted)? resolveSenderName,
  void Function(ChatMessage)? onUpdated,
  required bool Function() isCurrent,
}) async {
  final rid = m.replyToMessageId;
  if (rid == null) return;
  final requestSlot = TdClient.shared.requestClientId;
  for (var attempt = 0; attempt < 3; attempt++) {
    if (!isCurrent() || TdClient.shared.requestClientId != requestSlot) return;
    try {
      final targetChatId = m.replyToChatId ?? chatId;
      final quoted = await _loadSharedReply(
        m,
        ownerChatId: chatId,
        targetChatId: targetChatId,
      );
      if (!isCurrent() || TdClient.shared.requestClientId != requestSlot)
        return;
      if (quoted == null) {
        if (attempt < 2) {
          ReplyHydrationDiagnostics.retries++;
          await Future<void>.delayed(
            Duration(milliseconds: attempt == 0 ? 500 : 1500),
          );
          continue;
        }
        finishReplyQuoteAfterTransientFailure(m);
        return;
      }
      await _applyLocalQuote(
        m,
        quoted,
        resolveSenderName,
        onUpdated,
        isCurrent,
      );
      return;
    } on TdError catch (error) {
      if (!isCurrent()) return;
      if (isReplyQuoteTerminalError(error)) {
        markReplyQuoteUnavailable(m);
        return;
      }
      if (attempt < 2) {
        ReplyHydrationDiagnostics.retries++;
        await Future<void>.delayed(
          Duration(milliseconds: attempt == 0 ? 500 : 1500),
        );
        continue;
      }
      finishReplyQuoteAfterTransientFailure(m);
    } catch (_) {
      if (!isCurrent()) return;
      if (attempt < 2) {
        ReplyHydrationDiagnostics.retries++;
        await Future<void>.delayed(
          Duration(milliseconds: attempt == 0 ? 500 : 1500),
        );
        continue;
      }
      finishReplyQuoteAfterTransientFailure(m);
    }
  }
}

Future<ChatMessage?> _loadSharedReply(
  ChatMessage reply, {
  required int ownerChatId,
  required int targetChatId,
}) {
  final replyId = reply.replyToMessageId;
  if (replyId == null) return Future<ChatMessage?>.value();
  final slot = TdClient.shared.requestClientId;
  final key = (slot, targetChatId, replyId);
  final cached = _sharedReplyCache.remove(key);
  if (cached != null) {
    _sharedReplyCache[key] = cached;
    ReplyHydrationDiagnostics.cacheHits++;
    return Future<ChatMessage?>.value(cached);
  }
  final pending = _sharedReplyLoads[key];
  if (pending != null) {
    ReplyHydrationDiagnostics.cacheHits++;
    return pending;
  }
  final future =
      _querySharedReply(
        reply,
        ownerChatId: ownerChatId,
        targetChatId: targetChatId,
      ).then((quoted) {
        if (quoted != null && TdClient.shared.requestClientId == slot) {
          _sharedReplyCache[key] = quoted;
          while (_sharedReplyCache.length > _maxSharedReplyCache) {
            _sharedReplyCache.remove(_sharedReplyCache.keys.first);
          }
        }
        return quoted;
      });
  _sharedReplyLoads[key] = future;
  return future.whenComplete(() {
    if (identical(_sharedReplyLoads[key], future)) {
      _sharedReplyLoads.remove(key);
    }
  });
}

Future<ChatMessage?> _querySharedReply(
  ChatMessage reply, {
  required int ownerChatId,
  required int targetChatId,
}) async {
  final clientId = TdClient.shared.requestClientId;
  Map<String, dynamic>? raw;
  // Use the official offline fast path, then the dedicated reply resolver.
  // Never pull chat history for one quote: history pagination belongs to the
  // owning view and can recursively schedule hydration.
  try {
    ReplyHydrationDiagnostics.localQueries++;
    raw = await TdClient.shared.queryTo(
      {
        '@type': 'getMessageLocally',
        'chat_id': targetChatId,
        'message_id': reply.replyToMessageId,
      },
      clientId,
      timeout: const Duration(seconds: 2),
    );
  } catch (_) {
    raw = null;
  }
  if (raw == null) {
    ReplyHydrationDiagnostics.networkQueries++;
    raw = await TdClient.shared.queryTo(
      {
        '@type': 'getRepliedMessage',
        'chat_id': ownerChatId,
        'message_id': reply.id,
      },
      clientId,
      timeout: const Duration(seconds: 12),
    );
  }
  return TDParse.message(raw);
}

bool isReplyQuoteTerminalError(TdError error) {
  if (error.code == 401 || error.code == 403 || error.code == 404) return true;
  final message = error.message.toLowerCase();
  return message.contains('message not found') ||
      message.contains('message_id_invalid') ||
      message.contains('not enough rights') ||
      message.contains('have no access') ||
      message.contains('chat access denied');
}

/// Marks a reply quote as permanently unresolved so the UI stops spinning.
void markReplyQuoteUnavailable(ChatMessage m) {
  m.replyQuoteState = ReplyQuoteState.missing;
  // Keep a stable, non-interactive quote row instead of removing the pending
  // block. Disappearing chrome changes the bubble height and looks like a
  // flash when a deleted or inaccessible original finishes resolving.
  m.replyToPreview = AppStrings.t(AppStringKeys.messageReplyQuoteUnavailable);
  m.replyToSender = null;
  m.replyToImage = null;
  m.replyToEntities = const [];
  m.replyToDate = null;
  m.replyToSenderUserId = null;
}

/// Ends a bounded transient retry cycle without discarding an already useful
/// quote. Only an explicit retry restarts the bounded cycle.
void finishReplyQuoteAfterTransientFailure(ChatMessage m) {
  m.replyQuoteState = ReplyQuoteState.failed;
}

/// Never reuse UTF-16 offsets on a translated media label or another task.
void setReplyPreview(ChatMessage reply, ChatMessage source) {
  final part = TDParse.replyPart(
    list: source.checklist,
    taskId: reply.replyToChecklistTaskId,
    poll: source.poll,
    optionId: reply.replyToPollOptionId,
  );
  final preview = part?.text ?? replyQuotePreview(source);
  reply.replyToPreview = preview;
  reply.replyToEntities =
      part?.entities ??
      (preview == source.text ? source.textEntities : const []);
}

String replyQuotePreview(ChatMessage q) {
  if (q.textEntities.isNotEmpty && q.text.trim().isNotEmpty) return q.text;
  if (q.mediaCaption?.trim().isNotEmpty == true) return q.mediaCaption!;
  if (q.poll != null) {
    return q.poll!.question.isEmpty
        ? telegramText(AppStringKeys.tdMessagePoll)
        : q.poll!.question;
  }
  if (q.checklist != null) {
    return q.checklist!.title.isEmpty
        ? telegramText(AppStringKeys.tdMessageChecklist)
        : q.checklist!.title;
  }
  if (q.music != null) {
    return q.music!.title.isEmpty
        ? telegramText(AppStringKeys.tdMessageMusic)
        : q.music!.title;
  }
  if (q.document != null) {
    return AppStrings.t(AppStringKeys.composerFilePreview, {
      'value1': q.document!.fileName,
    });
  }
  if (q.voice != null) {
    return telegramText(AppStringKeys.composerVoicePreview);
  }
  if (q.location != null) {
    return telegramText(AppStringKeys.composerLocationPreview);
  }
  if (q.isDice) {
    return q.diceEmoji ?? q.text;
  }
  if (q.isAnimatedEmoji) {
    return q.text;
  }
  if (q.animatedSticker != null || q.videoSticker != null) {
    return telegramText(AppStringKeys.composerAnimatedEmojiPreview);
  }
  if (q.video != null) {
    return q.text.trim().isEmpty
        ? telegramText(AppStringKeys.chatVideoPlaceholder)
        : q.text.trim();
  }
  if (q.image != null) {
    return q.text.trim().isEmpty
        ? telegramText(AppStringKeys.composerImagePreview)
        : q.text.trim();
  }
  final text = q.text.trim();
  return text.isEmpty
      ? telegramText(AppStringKeys.chatSearchMessageResultLabel)
      : text;
}
