/// Fields whose live values must survive an older getChat response.
const chatSyncFields = <String>{
  'last_message',
  'last_read_inbox_message_id',
  'last_read_outbox_message_id',
  'unread_count',
  'unread_mention_count',
  'unread_reaction_count',
  'is_marked_as_unread',
  'positions',
  'draft_message',
  'background',
  'theme',
};

Map<String, dynamic>? mergeLastMessageState(
  Map<String, dynamic>? current,
  Map<String, dynamic>? incoming,
) {
  if (incoming == null) return null;
  if (current != null &&
      current['id'] == incoming['id'] &&
      current['sending_state'] == null &&
      incoming['sending_state'] != null) {
    return {...incoming, 'sending_state': null};
  }
  return incoming;
}

Map<String, dynamic> mergeChatSnapshot(
  Map<String, dynamic> response,
  Map<String, dynamic>? before,
  Map<String, dynamic>? current, {
  Set<String>? changedFields,
}) {
  final result = Map<String, dynamic>.of(response);
  if (current == null) return result;
  for (final field in chatSyncFields) {
    if (current.containsKey(field) &&
        (changedFields?.contains(field) ??
            (before == null || current[field] != before[field]))) {
      result[field] = current[field];
    }
  }
  return result;
}
