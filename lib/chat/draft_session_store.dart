//
//  draft_session_store.dart
//
//  Process-lifetime cache of unsent chat drafts. TDLib remains the sync
//  backend, but this store covers the race where leave→flush finishes after
//  the next open's getChat, and keeps drafts available within the same run.
//

class DraftSessionEntry {
  const DraftSessionEntry({
    required this.text,
    this.replyMessageId,
    this.replySender,
    this.replyPreview,
    this.serverDate = 0,
    this.entities = const [],
    this.mentions = const [],
  });

  final String text;
  final int? replyMessageId;
  final String? replySender;
  final String? replyPreview;
  final int serverDate;
  final List<Map<String, dynamic>> entities;
  final List<DraftSessionMention> mentions;

  bool get isEmpty => text.trim().isEmpty && replyMessageId == null;

  bool get hasReply => replyMessageId != null && replyMessageId != 0;
}

class DraftSessionMention {
  const DraftSessionMention({required this.text, required this.userId});

  final String text;
  final int userId;
}

/// In-memory drafts keyed by chat + thread. Not persisted across process death
/// (TDLib handles that); survives ChatView dispose/recreate within a session.
class DraftSessionStore {
  DraftSessionStore._();
  static final DraftSessionStore shared = DraftSessionStore._();
  static final Map<(int, String), DraftSessionStore> _scopes = {};
  static DraftSessionStore forScope(int clientId, String kind) =>
      _scopes.putIfAbsent((clientId, kind), DraftSessionStore._);

  final Map<String, DraftSessionEntry> _entries = {};
  final Map<String, ({int clearedThroughDate, String? text, int? replyId})>
  _sentDraftTombstones = {};
  final Map<String, int> _revisions = {};

  static String key(int chatId, int messageThreadId) =>
      '$chatId:$messageThreadId';

  DraftSessionEntry? get(int chatId, int messageThreadId) =>
      _entries[key(chatId, messageThreadId)];

  void put(
    int chatId,
    int messageThreadId, {
    required String text,
    int? replyMessageId,
    String? replySender,
    String? replyPreview,
    int serverDate = 0,
    List<Map<String, dynamic>> entities = const [],
    List<DraftSessionMention> mentions = const [],
  }) {
    final entry = DraftSessionEntry(
      text: text,
      replyMessageId: replyMessageId,
      replySender: replySender,
      replyPreview: replyPreview,
      serverDate: serverDate,
      entities: List<Map<String, dynamic>>.from(entities),
      mentions: List<DraftSessionMention>.from(mentions),
    );
    final k = key(chatId, messageThreadId);
    if (entry.isEmpty) {
      _entries.remove(k);
    } else {
      // New local typing is newer than the send tombstone.
      _sentDraftTombstones.remove(k);
      _revisions[k] = (_revisions[k] ?? 0) + 1;
      _entries[k] = entry;
    }
  }

  void clear(int chatId, int messageThreadId) {
    final k = key(chatId, messageThreadId);
    _entries.remove(k);
    _sentDraftTombstones.remove(k);
  }

  void clearEntry(int chatId, int messageThreadId) {
    _entries.remove(key(chatId, messageThreadId));
  }

  int revision(int chatId, int messageThreadId) =>
      _revisions[key(chatId, messageThreadId)] ?? 0;

  bool hasRecentSent(int chatId, int messageThreadId) =>
      shouldRejectRemoteNonEmpty(chatId, messageThreadId);

  int markSent(int chatId, int messageThreadId) {
    final k = key(chatId, messageThreadId);
    final sent = _entries.remove(k);
    final previous = _sentDraftTombstones[k];
    final sentDate = sent?.serverDate ?? 0;
    final previousDate = previous?.clearedThroughDate ?? 0;
    final fallbackDate = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _sentDraftTombstones[k] = (
      clearedThroughDate: sentDate > previousDate
          ? sentDate
          : previousDate > 0
          ? previousDate
          : fallbackDate,
      text: sent?.text ?? previous?.text,
      replyId: sent?.replyMessageId ?? previous?.replyId,
    );
    return _revisions[k] = (_revisions[k] ?? 0) + 1;
  }

  bool shouldRejectRemoteNonEmpty(
    int chatId,
    int messageThreadId, {
    String? text,
    int? replyMessageId,
    int remoteDate = 0,
  }) {
    final k = key(chatId, messageThreadId);
    final sent = _sentDraftTombstones[k];
    if (sent == null) return false;
    final contentChanged =
        text != null &&
        sent.text != null &&
        (text != sent.text || replyMessageId != sent.replyId);
    if (remoteDate > sent.clearedThroughDate ||
        (remoteDate > 0 &&
            remoteDate == sent.clearedThroughDate &&
            contentChanged)) {
      _sentDraftTombstones.remove(k);
      return false;
    }
    if (remoteDate <= 0 && contentChanged) {
      _sentDraftTombstones.remove(k);
      return false;
    }
    return true;
  }

  int acknowledgeRemoteClear(int chatId, int messageThreadId) {
    final k = key(chatId, messageThreadId);
    final entry = _entries[k];
    final previous = _sentDraftTombstones[k];
    final entryDate = entry?.serverDate ?? 0;
    final previousDate = previous?.clearedThroughDate ?? 0;
    final fallbackDate = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    _sentDraftTombstones[k] = (
      clearedThroughDate: entryDate > previousDate
          ? entryDate
          : previousDate > 0
          ? previousDate
          : fallbackDate,
      text: entry?.text ?? previous?.text,
      replyId: entry?.replyMessageId ?? previous?.replyId,
    );
    return _revisions[k] = (_revisions[k] ?? 0) + 1;
  }
}
