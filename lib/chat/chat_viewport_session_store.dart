/// Lightweight, process-lifetime restore point for an evicted chat page.
///
/// Message contents stay in TDLib; retaining only an id lets a rebuilt page
/// reload the needed window without keeping its previous widget tree alive.
class ChatViewportSessionStore {
  ChatViewportSessionStore._();

  static final ChatViewportSessionStore shared = ChatViewportSessionStore._();
  final Map<String, int> _anchors = {};

  String _key(int chatId, int threadId) => '$chatId:$threadId';

  int? get(int chatId, int threadId) => _anchors[_key(chatId, threadId)];

  void put(int chatId, int threadId, int messageId) {
    if (messageId <= 0) return;
    _anchors[_key(chatId, threadId)] = messageId;
  }

  void clear(int chatId, int threadId) =>
      _anchors.remove(_key(chatId, threadId));
}
