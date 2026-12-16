import 'dart:convert';
import 'json_helpers.dart';

/// Search offsets are opaque and scoped to one chat list. A null component
/// means that list ended, while an empty string starts its first page.
Future<({List<Map<String, dynamic>> messages, String nextOffset, bool failed})>
searchMessageLists({
  required Future<Map<String, dynamic>> Function(Map<String, dynamic>) query,
  required String term,
  required String filter,
  required int limit,
  required String offset,
}) async {
  final cursors = offset.isEmpty
      ? <String?>['', '']
      : (jsonDecode(offset) as List).cast<String?>();
  final next = <String?>[null, null];
  final seen = <(int?, int?)>{};
  final messages = <Map<String, dynamic>>[];
  Future<Map<String, dynamic>?> read(int index) async {
    try {
      return await query({
        '@type': 'searchMessages',
        'chat_list': {'@type': index == 0 ? 'chatListMain' : 'chatListArchive'},
        'query': term,
        'offset': cursors[index],
        'limit': limit,
        'filter': {'@type': filter},
        'min_date': 0,
        'max_date': 0,
      });
    } catch (_) {
      // Keep the failed source's cursor for retry. The other source can paint.
      return null;
    }
  }

  final pages = await Future.wait([
    for (var i = 0; i < 2; i++)
      if (cursors[i] != null)
        read(i)
      else
        Future<Map<String, dynamic>?>.value(),
  ]);
  var failed = false;
  for (var i = 0; i < 2; i++) {
    if (cursors[i] == null) continue;
    final res = pages[i];
    if (res == null) {
      failed = true;
      next[i] = cursors[i];
      continue;
    }
    final cursor = res.str('next_offset') ?? '';
    if (cursor.isNotEmpty && cursor != cursors[i]) next[i] = cursor;
    for (final item
        in res.objects('messages') ?? const <Map<String, dynamic>>[]) {
      if (seen.add((item.int64('chat_id'), item.int64('id')))) {
        messages.add(item);
      }
    }
  }
  messages.sort(
    (a, b) => (b.integer('date') ?? 0).compareTo(a.integer('date') ?? 0),
  );
  return (
    messages: messages,
    failed: failed,
    nextOffset: next.every((value) => value == null) ? '' : jsonEncode(next),
  );
}
