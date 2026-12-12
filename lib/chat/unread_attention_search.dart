import '../tdlib/json_helpers.dart';

/// Search only unread matches, never hydrate the complete chat history.
/// TDLib returns newest first; continue through matching pages to preserve the
/// oldest-first attention navigation even when more than one page is unread.
Future<int?> findUnreadAttention({
  required int chatId,
  required bool reactions,
  required int afterId,
  required Map<String, dynamic>? topic,
  required Future<Map<String, dynamic>> Function(Map<String, dynamic>) query,
  required bool Function() isCurrent,
}) async {
  int? best;
  var from = 0;
  final visited = <int>{};
  while (isCurrent()) {
    final response = await query({
      '@type': 'searchChatMessages',
      'chat_id': chatId,
      if (topic != null) 'topic_id': topic,
      'query': '',
      'sender_id': null,
      'from_message_id': from,
      'offset': 0,
      'limit': 100,
      'filter': {
        '@type': reactions
            ? 'searchMessagesFilterUnreadReaction'
            : 'searchMessagesFilterUnreadMention',
      },
    });
    if (!isCurrent()) return null;
    final ids = [
      for (final raw
          in response.objects('messages') ?? <Map<String, dynamic>>[])
        if (raw.int64('id') case final int id when id > 0) id,
    ];
    if (ids.isEmpty) return best;
    var oldest = ids.first;
    for (final id in ids) {
      if (id < oldest) oldest = id;
      if (id > afterId && (best == null || id < best)) best = id;
    }
    if (oldest <= afterId || !visited.add(oldest) || oldest == from)
      return best;
    from = oldest;
  }
  return null;
}
