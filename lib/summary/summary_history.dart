//
//  summary_history.dart
//
//  Shared TDLib history fetch + line extraction for chat summaries.
//

import 'package:intl/intl.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import '../auth/local_account_scope.dart';
import '../tdlib/td_models.dart';
import '../ai/telegram/sources.dart';
import '../chat_tools/tools_store.dart' show topicOf, bodyOf;
import '../ai/ai_safety.dart';
import 'summary_api.dart';
import 'summary_result.dart';

class SummaryHistoryBundle {
  const SummaryHistoryBundle({
    required this.lines,
    required this.lastMessageId,
    required this.sparse,
    required this.inRangeCount,
    required this.truncated,
  });

  final List<String> lines;
  final int lastMessageId;
  final bool sparse;
  final int inRangeCount;

  /// True when the window contained more messages than the AI line budget
  /// (or scanning hit the safety cap), so [lines] are the most recent slice.
  final bool truncated;

  bool get isEmpty => lines.isEmpty;
}

int? summaryMinUnixForRange(SummaryTimeRange range) {
  final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
  return switch (range) {
    SummaryTimeRange.hours24 => now - 24 * 3600,
    SummaryTimeRange.days7 => now - 7 * 24 * 3600,
    SummaryTimeRange.recent80 => null,
  };
}

String summaryUiLanguageCode() {
  final tag = Intl.getCurrentLocale().toLowerCase();
  if (tag.startsWith('zh')) {
    return tag.contains('hant') || tag.contains('tw') || tag.contains('hk')
        ? 'zhHant'
        : 'zhHans';
  }
  if (tag.startsWith('ja')) return 'ja';
  if (tag.startsWith('ko')) return 'ko';
  if (tag.startsWith('fr')) return 'fr';
  if (tag.startsWith('es')) return 'es';
  if (tag.startsWith('de')) return 'de';
  return 'en';
}

String summaryLineForMessage(ChatMessage message) {
  final text = message.text.trim();
  if (text.isNotEmpty) return text;
  switch (message.contentType) {
    case 'messagePhoto':
      return '[image]';
    case 'messageVideo':
      return '[video]';
    case 'messageVoiceNote':
    case 'messageVideoNote':
      return '[voice]';
    case 'messageDocument':
      return '[file]';
    case 'messageSticker':
      return '[sticker]';
    case 'messageAnimation':
      return '[gif]';
    default:
      return '';
  }
}

Future<bool> summaryIsBotSender(
  Map<String, dynamic> raw,
  Map<int, bool> cache, [
  Map<int, String>? names,
]) async {
  final sender = raw.obj('sender_id');
  if (sender?.type != 'messageSenderUser') return false;
  final userId = sender?.int64('user_id');
  if (userId == null || userId <= 0) return false;
  final cached = cache[userId];
  if (cached != null) return cached;
  return _summaryIsBotUser(userId, cache, names);
}

Future<bool> _summaryIsBotUser(
  int userId,
  Map<int, bool> cache,
  Map<int, String>? names,
) async {
  final cached = cache[userId];
  if (cached != null) return cached;
  try {
    final user = await TdClient.shared
        .query({'@type': 'getUser', 'user_id': userId})
        .timeout(const Duration(seconds: 8));
    final isBot =
        user.obj('type')?.type == 'userTypeBot' ||
        user.obj('type')?.type == 'userTypeRegularBot' ||
        user.boolean('is_bot') == true;
    cache[userId] = isBot;
    // Reuse the same getUser round-trip to capture the sender display name —
    // briefing lines then carry "who said what", which the summarizer needs
    // to keep names + asks accurate (zero extra network cost).
    names?[userId] = TDParse.userName(user);
    return isBot;
  } catch (_) {
    cache[userId] = false;
    return false;
  }
}

Future<bool> _summaryIsBotPrivateChat(
  int chatId,
  Map<int, bool> botCache,
) async {
  try {
    final chat = await TdClient.shared
        .query({'@type': 'getChat', 'chat_id': chatId})
        .timeout(const Duration(seconds: 8));
    final type = chat.obj('type');
    if (type?.type != 'chatTypePrivate') return false;
    final userId = type?.int64('user_id');
    if (userId == null || userId <= 0) return false;
    return await _summaryIsBotUser(userId, botCache, null);
  } catch (_) {
    return false;
  }
}

/// Loads recent chat history and builds summary input lines for [range].
Future<SummaryHistoryBundle> fetchSummaryHistory({
  int? topic,
  List<Evidence>? evidence,
  bool incomingOnly = false,
  String title = "",
  required int chatId,
  required SummaryTimeRange range,
  void Function()? assertCurrent,
}) async {
  final slot = TdClient.shared.activeSlot;
  final client = TdClient.shared.requestClientId;
  final revision = LocalAccountScope.shared.revision;
  final botCache = <int, bool>{};
  assertCurrent?.call();
  final includeBotReplies = await _summaryIsBotPrivateChat(chatId, botCache);
  _assertHistoryOwner(slot, client, revision);
  final minUnix = summaryMinUnixForRange(range);
  return fetchHistoryLines(
    topic: topic,
    evidence: evidence,
    incomingOnly: incomingOnly,
    title: title,
    chatId: chatId,
    minUnix: minUnix,
    afterMessageId: null,
    includeBotReplies: includeBotReplies,
    botCache: botCache,
    includeOpaqueMedia: false,
    assertOwner: () {
      _assertHistoryOwner(slot, client, revision);
      assertCurrent?.call();
    },
    lineCap: range == SummaryTimeRange.recent80
        ? 80
        : SummaryApi.summaryMessageCap,
  );
}

/// Shared paginated history walker used by summaries and briefings.
///
/// Walks `getChatHistory` newest → oldest until the time window ([minUnix])
/// or read boundary ([afterMessageId]) is passed, or the safety scan cap is
/// reached. Lines are capped at the AI prompt budget ([SummaryApi.maxMessages])
/// and ordered oldest → newest; [truncated] tells callers the window was
/// bigger than what the model can see.
Future<SummaryHistoryBundle> fetchHistoryLines({
  int? topic,
  List<Evidence>? evidence,
  bool incomingOnly = false,
  String title = "",
  required int chatId,
  required int? minUnix,
  required int? afterMessageId,
  int? throughMessageId,
  void Function()? assertCurrent,
  required bool includeBotReplies,
  required Map<int, bool> botCache,
  int? lineCap = SummaryApi.maxMessages,
  bool includeOpaqueMedia = true,
  Future<Map<String, dynamic>> Function(Map<String, dynamic>)? query,
  void Function()? assertOwner,
}) async {
  final slot = TdClient.shared.activeSlot;
  final client = TdClient.shared.requestClientId;
  final revision = LocalAccountScope.shared.revision;
  void checkOwner() {
    assertCurrent?.call();
    if (assertOwner != null) {
      assertOwner();
    } else if (query == null) {
      _assertHistoryOwner(slot, client, revision);
    }
  }

  Future<Map<String, dynamic>> fetch(Map<String, dynamic> request) =>
      query?.call(request) ?? TdClient.shared.query(request);
  const pageLimit = 100;
  // Briefing has a separate chunked pipeline and still needs its full scan.
  final maxPages = lineCap == null ? 100 : 12;
  final lines = <String>[];
  final nameCache = <int, String>{};
  final seen = <int>{};
  var inRangeCount = 0;
  var truncated = false;
  int? fromMessageId = throughMessageId;
  int? lastId;
  var reachedBoundary = false;

  for (var page = 0; page < maxPages; page++) {
    checkOwner();
    final history = await fetch({
      '@type': 'getChatHistory',
      'chat_id': chatId,
      'from_message_id': fromMessageId ?? 0,
      'offset': 0,
      'limit': pageLimit,
      'only_local': false,
    }).timeout(const Duration(seconds: 20));
    checkOwner();
    final messages = history.objects('messages') ?? const [];
    if (messages.isEmpty) {
      reachedBoundary = true;
      break;
    }

    // getChatHistory may repeat the cursor message on the next page.
    // Hydrate unique senders in a small batch instead of N sequential waits.
    final users = messages
        .where((raw) {
          final message = TDParse.message(raw);
          return message != null &&
              (throughMessageId == null || message.id <= throughMessageId) &&
              (topic == null || (topicOf(raw) ?? 0) == topic) &&
              (!incomingOnly || !message.isOutgoing) &&
              !seen.contains(message.id) &&
              !message.isService &&
              !message.isCall &&
              (includeOpaqueMedia || message.text.trim().isNotEmpty) &&
              summaryLineForMessage(message).isNotEmpty &&
              (minUnix == null || message.date >= minUnix) &&
              (afterMessageId == null || message.id > afterMessageId);
        })
        .map((m) => m.obj('sender_id')?.int64('user_id'))
        .whereType<int>()
        .where((id) => !botCache.containsKey(id))
        .toSet()
        .toList();
    for (var start = 0; start < users.length; start += 6) {
      await Future.wait(
        users.skip(start).take(6).map((id) async {
          try {
            final user = await fetch({
              '@type': 'getUser',
              'user_id': id,
            }).timeout(const Duration(seconds: 2));
            checkOwner();
            botCache[id] =
                user.obj('type')?.type == 'userTypeBot' ||
                user.obj('type')?.type == 'userTypeRegularBot' ||
                user.boolean('is_bot') == true;
            nameCache[id] = TDParse.userName(user);
          } catch (_) {
            checkOwner();
            botCache[id] = false;
          }
        }),
      );
      checkOwner();
    }

    // Newest → oldest within the page; stop at the first out-of-window one.
    for (final raw in messages) {
      final msg = TDParse.message(raw);
      if (msg == null || !seen.add(msg.id) || msg.isService || msg.isCall)
        continue;
      if (throughMessageId != null && msg.id > throughMessageId) continue;
      if (minUnix != null && msg.date > 0 && msg.date < minUnix) {
        reachedBoundary = true;
        break;
      }
      if (afterMessageId != null && msg.id <= afterMessageId) {
        reachedBoundary = true;
        break;
      }
      if (topic != null && (topicOf(raw) ?? 0) != topic) continue;
      if (incomingOnly && msg.isOutgoing) continue;
      if (evidence != null &&
          (!liveAiEligible(msg) ||
              (raw.int64('via_bot_user_id') ?? 0) != 0 ||
              bodyOf(msg).isEmpty ||
              AiSafety.isSensitive(bodyOf(msg)) ||
              raw['forward_info'] != null))
        continue;
      inRangeCount++;
      final senderId = raw.obj('sender_id')?.int64('user_id');
      final isBot = !includeBotReplies && botCache[senderId] == true;
      checkOwner();
      if (isBot) {
        continue;
      }
      final text = !includeOpaqueMedia && msg.text.trim().isEmpty
          ? ''
          : summaryLineForMessage(msg);
      if (text.isEmpty) continue;
      // 带发送者归属（bot 检测时已取回名字，无额外请求）：群聊里
      // “谁要求了什么”是简报准确性的关键。
      final senderName = senderId == null ? '' : (nameCache[senderId] ?? '');
      final senderChat = raw.obj('sender_id')?.int64('chat_id');
      final sender = senderName.trim().isNotEmpty
          ? senderName
          : (senderId == null
                ? 'channel:${senderChat ?? chatId}'
                : 'user:$senderId');
      final timestamp = msg.date > 0
          ? DateFormat(
              'yyyy-MM-dd HH:mm',
            ).format(DateTime.fromMillisecondsSinceEpoch(msg.date * 1000))
          : 'unknown time';
      final reply = msg.replyToMessageId;
      final line =
          '[id=${msg.id}; $timestamp; sender=${sender.replaceAll(RegExp(r'[\r\n]'), ' ')}'
          '${reply == null ? '' : '; reply_to=$reply'}] $text';
      lastId ??= msg.id;
      if (evidence != null) {
        evidence.add(Evidence.live(chatId, topic, title, msg));
        lines.add('[$timestamp] ${bodyOf(msg)}');
      } else {
        lines.add(line);
      }
      if (lineCap != null && lines.length >= lineCap) {
        truncated = minUnix != null || afterMessageId != null;
        reachedBoundary = true;
        break;
      }
    }
    if (reachedBoundary) break;
    // recent80 has no window boundary — stop once the prompt budget is full.
    if (minUnix == null &&
        afterMessageId == null &&
        lineCap != null &&
        lines.length >= lineCap) {
      break;
    }
    final oldest = messages.last;
    final oldestMsg = TDParse.message(oldest);
    if (oldestMsg == null) break;
    if (oldestMsg.id == fromMessageId) {
      // TDLib includes the cursor. A final page containing only the
      // previously seen cursor does not imply content was shortened.
      reachedBoundary = page > 0 && messages.length == 1;
      truncated = !reachedBoundary;
      break;
    }
    fromMessageId = oldestMsg.id;
  }

  // Lines were collected newest-first; present oldest → newest.
  final ordered = lines.reversed.toList();
  return SummaryHistoryBundle(
    lines: ordered,
    lastMessageId: lastId ?? 0,
    sparse: minUnix != null && ordered.length < 8,
    inRangeCount: inRangeCount,
    truncated:
        truncated ||
        (!reachedBoundary &&
            inRangeCount > 0 &&
            (minUnix != null || afterMessageId != null)),
  );
}

void _assertHistoryOwner(int slot, int client, int revision) {
  if (!TdClient.shared.isClientActiveForSlot(slot, client) ||
      LocalAccountScope.shared.revision != revision) {
    throw StateError('History account changed');
  }
}
