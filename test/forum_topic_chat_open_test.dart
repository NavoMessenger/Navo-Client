import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/tdlib/telegram_entity_store.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  test('chat-list forum snapshot selects dedicated topic history API', () async {
    final chat = ChatSummary(
      id: -1001,
      title: 'Forum',
      lastMessage: '',
      lastMessageId: 0,
      date: 0,
      unreadCount: 22,
      order: 0,
      isMuted: false,
      kind: ChatKind.group,
      isForum: true,
    );
    final requests = <Map<String, dynamic>>[];
    final model = ChatViewModel(
      chatId: chat.id,
      title: 'Topic',
      markReadOnOpen: true,
      messageThreadId: 42,
      initialChat: chat,
      conversationQuery: (request, _, _) async {
        requests.add(request);
        return {'@type': 'messages', 'messages': <Map<String, dynamic>>[]};
      },
    );
    addTearDown(model.dispose);

    expect(model.isForum, isTrue);
    expect(model.isGroup, isTrue);
    expect(model.unreadCount, 0);
    expect(model.peerTitle, 'Topic');
    expect(await model.loadLatestHistory(), isTrue);
    expect(requests, hasLength(1));
    expect(requests.single['@type'], 'getForumTopicHistory');
    expect(requests.single['forum_topic_id'], 42);
    expect(requests.single['chat_id'], chat.id);
    expect(requests.single.containsKey('message_id'), isFalse);
  });

  test('cached display preference does not erase forum capability', () {
    final store = TelegramEntityStore.shared;
    final slot = TdClient.shared.activeSlot;
    addTearDown(() => store.clearSlot(slot));
    store.put(TelegramEntityType.chat, -1002, {
      '@type': 'chat', 'id': -1002, 'title': 'Forum',
      'type': {'@type': 'chatTypeSupergroup', 'supergroup_id': 2},
      'view_as_topics': false,
    });
    final model = ChatViewModel(chatId: -1002, title: 'Forum',
      markReadOnOpen: false, initialChat: ChatSummary(
        id: -1002, title: 'Forum', lastMessage: '', lastMessageId: 0,
        date: 0, unreadCount: 0, order: 0, isMuted: false,
        kind: ChatKind.group, isForum: true));
    addTearDown(model.dispose);
    expect(model.isForum, isTrue);
  });

  test('ordinary comments still use message thread history', () async {
    final requests = <Map<String, dynamic>>[];
    final model = ChatViewModel(chatId: -1003, title: 'Comments',
      markReadOnOpen: false, messageThreadId: 123,
      conversationQuery: (request, _, _) async {
        requests.add(request);
        return {'@type': 'messages', 'messages': <Map<String, dynamic>>[]};
      });
    addTearDown(model.dispose);
    expect(await model.loadLatestHistory(), isTrue);
    expect(requests.single['@type'], 'getMessageThreadHistory');
    expect(requests.single['message_id'], 123);
  });
}
