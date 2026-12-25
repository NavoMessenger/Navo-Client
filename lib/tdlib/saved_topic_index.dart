import 'json_helpers.dart';

typedef SavedTopic = ({int id, int? chatId, int order, bool notes});

/// TDLib returns Ok for loadSavedMessagesTopics. Only the update stream
/// contains the topic identifiers. Never retain the message or draft here.
class SavedTopicIndex {
  final _topics = <int, SavedTopic>{};
  bool exhausted = false;
  Future<void>? _pending;

  List<SavedTopic> get ordered =>
      _topics.values.toList()..sort((a, b) => b.order.compareTo(a.order));
  SavedTopic? fromChat(int chatId) =>
      _topics.values.where((t) => t.chatId == chatId).firstOrNull;
  bool contains(int id) => _topics.containsKey(id);
  bool get isEmpty => _topics.isEmpty;

  void ingest(Map<String, dynamic> topic) {
    final id = topic.int64('id');
    final order = topic.int64('order');
    if (id == null || id == 0 || order == null) return;
    if (order == 0) {
      _topics.remove(id);
      return;
    }
    final type = topic.obj('type');
    _topics[id] = (
      id: id,
      order: order,
      chatId: type?.type == 'savedMessagesTopicTypeSavedFromChat'
          ? type?.int64('chat_id')
          : null,
      notes: type?.type == 'savedMessagesTopicTypeMyNotes',
    );
  }

  Future<void> loadMore(Future<void> Function() load) {
    if (exhausted) return Future.value();
    return _pending ??= Future.sync(load).whenComplete(() => _pending = null);
  }
}
