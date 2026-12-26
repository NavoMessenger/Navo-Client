import 'json_helpers.dart';

typedef ForumTopicCursor = (int, int, int);

ForumTopicCursor forumTopicCursor(Map<String, dynamic> response) => (
  response.integer('next_offset_date') ?? 0,
  response.int64('next_offset_message_id') ?? 0,
  response.int64('next_offset_forum_topic_id') ?? 0,
);

/// Topic menus need the complete set, including topics beyond the first page.
Future<List<Map<String, dynamic>>> readForumTopics(
  int chatId,
  Future<Map<String, dynamic>> Function(Map<String, dynamic>) query,
  bool Function() current,
) async {
  final topics = <Map<String, dynamic>>[];
  final seen = <int>{};
  var cursor = (0, 0, 0);
  final visited = <(int, int, int)>{};
  while (current() && visited.add(cursor)) {
    final res = await query({
      '@type': 'getForumTopics',
      'chat_id': chatId,
      'query': '',
      'offset_date': cursor.$1,
      'offset_message_id': cursor.$2,
      'offset_forum_topic_id': cursor.$3,
      'limit': 80,
    });
    if (!current()) break;
    for (final topic
        in res.objects('topics') ?? const <Map<String, dynamic>>[]) {
      final info = topic.obj('info') ?? topic;
      final id =
          info.int64('forum_topic_id') ??
          info.int64('message_thread_id') ??
          topic.int64('forum_topic_id');
      if (id == null || seen.add(id)) topics.add(topic);
    }
    cursor = forumTopicCursor(res);
  }
  return topics;
}
