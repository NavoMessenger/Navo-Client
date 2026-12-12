/// Reconciles snapshots requested before a live edit/delete. Message ids are
/// unique within a chat, including forum and discussion scopes.
class ConversationHistoryJournal {
  int revision = 0;
  final Map<
    (int, int, int),
    ({int revision, Map<String, dynamic> fields, bool deleted, DateTime time})
  >
  _patches = {};

  void record(int clientId, Map<String, dynamic> update) {
    final chat = update['chat_id'];
    if (chat is! int) return;
    final type = update['@type'];
    final id = update['message_id'];
    final fields = <String, dynamic>{};
    if (type == 'updateMessageContent')
      fields['content'] = update['new_content'];
    if (type == 'updateMessageInteractionInfo')
      fields['interaction_info'] = update['interaction_info'];
    if (type == 'updateMessageEdited') {
      fields['edit_date'] = update['edit_date'];
      fields['reply_markup'] = update['reply_markup'];
    }
    if (type == 'updateMessageIsPinned')
      fields['is_pinned'] = update['is_pinned'];
    final deleted =
        type == 'updateDeleteMessages' && update['is_permanent'] == true;
    if (fields.isEmpty && !deleted) return;
    final ids = deleted ? (update['message_ids'] as List? ?? const []) : [id];
    final next = ++revision;
    for (final value in ids.whereType<int>()) {
      final key = (clientId, chat, value);
      final previous = _patches[key];
      _patches[key] = (
        revision: next,
        fields: {...?previous?.fields, ...fields},
        deleted: deleted || (previous?.deleted ?? false),
        time: DateTime.now(),
      );
    }
    // Queries have a bounded 25s transaction budget; retain a conservative
    // minute for all staged pages, without retaining message bodies forever.
    if (revision % 256 == 0) {
      final cutoff = DateTime.now().subtract(const Duration(minutes: 1));
      _patches.removeWhere((_, patch) => patch.time.isBefore(cutoff));
    }
  }

  Map<String, dynamic>? reconcile(
    int clientId,
    int chatId,
    Map<String, dynamic> raw,
  ) {
    final requestedAt = raw['_conversationRevision'];
    if (requestedAt is! int) return raw;
    final id = raw['id'];
    if (id is! int) return raw;
    final patch = _patches[(clientId, chatId, id)];
    if (patch == null || patch.revision <= requestedAt) return raw;
    if (patch.deleted) return null;
    return {...raw, ...patch.fields, '_conversationRevision': patch.revision};
  }
}
