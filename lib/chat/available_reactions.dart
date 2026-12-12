import 'dart:async';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

/// Parsed result of TDLib `getMessageAvailableReactions`.
class MessageAvailableReactions {
  const MessageAvailableReactions({
    required this.emojis,
    this.allowCustomEmoji = true,
    this.paidAvailable = false,
  });

  final List<String> emojis;
  final bool allowCustomEmoji;

  /// True when the message exposes the paid (Stars) reaction (channel posts).
  final bool paidAvailable;

  bool get isEmpty => emojis.isEmpty;
}

/// Strip emoji variation selectors (U+FE0F / U+FE0E) for fuzzy matching.
String stripEmojiSelectors(String emoji) =>
    emoji.replaceAll('\uFE0F', '').replaceAll('\uFE0E', '');

/// Map [emoji] to the canonical form present in [active], or null if none.
String? canonicalActiveEmoji(String emoji, Iterable<String> active) {
  if (active.contains(emoji)) return emoji;
  final stripped = stripEmojiSelectors(emoji);
  for (final candidate in active) {
    if (candidate == emoji || stripEmojiSelectors(candidate) == stripped) {
      return candidate;
    }
  }
  return null;
}

/// Loads Telegram's currently active emoji reactions (the only ones valid for
/// `setChatAvailableReactions` with `chatAvailableReactionsSome`).
///
/// Prefers the live cache from `updateActiveEmojiReactions`; recovers via
/// `getCurrentState`, then falls back to Saved Messages'
/// `getMessageAvailableReactions` (private chats expose the full active set).
final _reactionBootstraps = Expando<Map<int, Future<List<String>>>>();

Future<List<String>> loadActiveEmojiReactions({TdClient? tdClient}) {
  final client = tdClient ?? TdClient.shared;
  if (client.hasActiveEmojiReactions)
    return Future.value(List.of(client.activeEmojiReactions));
  final loads = _reactionBootstraps[client] ??= {};
  return loads.putIfAbsent(
    client.requestClientId,
    () => _loadActiveEmojiReactionsOnce(client),
  );
}

Future<List<String>> _loadActiveEmojiReactionsOnce(TdClient client) async {
  final owner = client.requestClientId;
  bool current() =>
      client.requestClientId == owner && client.isRequestClientActive;
  try {
    final state = await client.query({'@type': 'getCurrentState'});
    for (final update
        in state.objects('updates') ?? const <Map<String, dynamic>>[]) {
      if (update.type != 'updateActiveEmojiReactions') continue;
      final emojis = _emojisFromUpdate(update);
      if (!current()) return const [];
      client.cacheActiveEmojiReactions(emojis);
      return emojis;
    }
  } catch (_) {
    // Fall through.
  }

  if (!current()) return const [];
  if (client.hasActiveEmojiReactions)
    return List.of(client.activeEmojiReactions);
  final fromCache = client.activeEmojiReactions;
  if (fromCache.isNotEmpty) return List.of(fromCache);

  try {
    final fromSaved = await _activeEmojisFromSavedMessages(client);
    if (!current()) return const [];
    if (fromSaved.isNotEmpty) {
      client.cacheActiveEmojiReactions(fromSaved);
      return fromSaved;
    }
  } catch (_) {
    // Fall through to empty.
  }

  return List.of(client.activeEmojiReactions);
}

Future<List<String>> _activeEmojisFromSavedMessages(TdClient client) async {
  final me = await client.query({'@type': 'getMe'});
  final userId = me.int64('id');
  if (userId == null || userId == 0) return const [];

  final chat = await client.query({
    '@type': 'createPrivateChat',
    'user_id': userId,
    'force': true,
  });
  final chatId = chat.int64('id');
  if (chatId == null || chatId == 0) return const [];

  final history = await client.query({
    '@type': 'getChatHistory',
    'chat_id': chatId,
    'from_message_id': 0,
    'offset': 0,
    'limit': 10,
    'only_local': false,
  });
  final messages =
      history.objects('messages') ?? const <Map<String, dynamic>>[];
  for (final message in messages) {
    final messageId = message.int64('id');
    if (messageId == null || messageId == 0) continue;
    try {
      final available = await loadMessageAvailableReactions(
        chatId: chatId,
        messageId: messageId,
        rowSize: 50,
      );
      if (available.emojis.isNotEmpty) return available.emojis;
    } catch (_) {
      continue;
    }
  }
  return const [];
}

List<String> _emojisFromUpdate(Map<String, dynamic> update) {
  final raw = update['emojis'];
  if (raw is! List) return const [];
  final out = <String>[];
  for (final e in raw) {
    if (e is String && e.isNotEmpty) out.add(e);
  }
  return out;
}

/// Loads reactions allowed for a specific message (respects group/channel
/// `available_reactions` restrictions).
Future<MessageAvailableReactions> loadMessageAvailableReactions({
  required int chatId,
  required int messageId,
  int rowSize = 25,
}) async {
  final available = await TdClient.shared.query({
    '@type': 'getMessageAvailableReactions',
    'chat_id': chatId,
    'message_id': messageId,
    'row_size': rowSize,
  });
  return MessageAvailableReactions(
    emojis: availableReactionEmojis(available),
    allowCustomEmoji: available.boolean('allow_custom_emoji') ?? true,
    paidAvailable: availableReactionsHavePaid(available),
  );
}

/// True when any of the reaction lists contains `reactionTypePaid`.
bool availableReactionsHavePaid(Map<String, dynamic> available) {
  bool scan(String key) {
    for (final reaction
        in available.objects(key) ?? const <Map<String, dynamic>>[]) {
      if (reaction.obj('type')?.type == 'reactionTypePaid') return true;
    }
    return false;
  }

  return scan('top_reactions') ||
      scan('recent_reactions') ||
      scan('popular_reactions');
}

List<String> availableReactionEmojis(Map<String, dynamic> available) {
  final emojis = <String>[];
  final seen = <String>{};
  void collect(String key) {
    for (final reaction
        in available.objects(key) ?? const <Map<String, dynamic>>[]) {
      final type = reaction.obj('type');
      if (type?.type != 'reactionTypeEmoji') continue;
      final emoji = type?.str('emoji');
      if (emoji == null || emoji.isEmpty || !seen.add(emoji)) continue;
      emojis.add(emoji);
    }
  }

  collect('top_reactions');
  collect('recent_reactions');
  collect('popular_reactions');
  return emojis;
}

/// Prefer the default quick bar order, then fill from [allowed].
List<String> quickReactionsFromAllowed(
  List<String> allowed, {
  List<String> preferred = const ['👍', '❤️', '🔥', '🎉', '😁', '😢', '😡'],
  int limit = 7,
}) {
  if (allowed.isEmpty) return const [];
  final out = <String>[];
  final seen = <String>{};
  for (final emoji in preferred) {
    final canonical = canonicalActiveEmoji(emoji, allowed) ?? emoji;
    if (!allowed.contains(canonical) && !allowed.contains(emoji)) continue;
    final use = allowed.contains(canonical) ? canonical : emoji;
    if (!seen.add(use)) continue;
    out.add(use);
    if (out.length >= limit) return out;
  }
  for (final emoji in allowed) {
    if (!seen.add(emoji)) continue;
    out.add(emoji);
    if (out.length >= limit) break;
  }
  return out;
}
