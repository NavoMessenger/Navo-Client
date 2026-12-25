import 'json_helpers.dart';

/// A short or fully filtered page can still have a continuation. Older
/// libraries returned messages without an explicit cursor.
int chatSearchCursor(Map<String, dynamic> response, int from, int limit) {
  var next = response.int64('next_from_message_id');
  if (next == null) {
    final raw = response.objects('messages') ?? const <Map<String, dynamic>>[];
    next = raw.isNotEmpty && raw.length >= limit ? raw.last.int64('id') : 0;
  }
  return next == null || next <= 0 || (from != 0 && next >= from) ? 0 : next;
}

/// Secret text search uses an opaque offset. Media-only queries, including
/// those in secret chats, use the normal message ID cursor.
Map<String, dynamic> chatSearchRequest({
  required int chatId,
  required bool secret,
  required String query,
  required String filter,
  Map<String, dynamic>? topic,
  int fromMessageId = 0,
  String secretOffset = '',
}) {
  if (chatId == 0) throw ArgumentError.value(chatId, 'chatId');
  final localText = secret && query.trim().isNotEmpty;
  return {
    '@type': localText ? 'searchSecretMessages' : 'searchChatMessages',
    'chat_id': chatId,
    'query': query.trim(),
    'limit': 50,
    'filter': filter == 'searchMessagesFilterEmpty' ? null : {'@type': filter},
    if (localText)
      'offset': secretOffset
    else ...{
      'offset': 0,
      'from_message_id': fromMessageId,
      if (!secret && topic != null) 'topic_id': topic,
    },
  };
}
