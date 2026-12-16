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
