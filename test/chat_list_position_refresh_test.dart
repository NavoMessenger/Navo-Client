import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_state_store.dart';
import 'package:navo/chats/chat_list_view_model.dart';

void main() {
  test('ordered last-message events allow deletion rollback', () {
    final store = ChatStateStore.shared..resetForTesting();
    store.seedChat({
      '@type': 'chat',
      'id': 1,
      'title': 'chat',
      'last_message': {
        'id': 200,
        'chat_id': 1,
        'date': 1,
        'content': {
          '@type': 'messageText',
          'text': {'text': 'new'},
        },
      },
    }, accountSlot: 0);
    store.applyUpdateForTesting({
      '@type': 'updateChatLastMessage',
      'chat_id': 1,
      'last_message': {
        'id': 100,
        'chat_id': 1,
        'date': 1,
        'content': {
          '@type': 'messageText',
          'text': {'text': 'previous'},
        },
      },
    }, accountSlot: 0);
    expect(store.state(1, accountSlot: 0)?.raw['last_message']['id'], 100);
    store.applyUpdateForTesting({
      '@type': 'updateChatLastMessage',
      'chat_id': 1,
      'last_message': null,
    }, accountSlot: 0);
    expect(store.state(1, accountSlot: 0)?.raw['last_message'], isNull);
    store.resetForTesting();
  });

  const main = <String, dynamic>{'@type': 'chatListMain'};
  const archive = <String, dynamic>{'@type': 'chatListArchive'};
  const folder7 = <String, dynamic>{
    '@type': 'chatListFolder',
    'chat_folder_id': 7,
  };

  Map<String, dynamic> chatWith(List<Map<String, dynamic>> positions) => {
    '@type': 'chat',
    'id': 42,
    'positions': positions,
  };

  Map<String, dynamic> position(Map<String, dynamic> list, {int order = 100}) =>
      {'@type': 'chatPosition', 'list': list, 'order': order};

  test('folder-only cached chat does not satisfy the main-list position', () {
    final cached = chatWith([position(folder7)]);

    expect(chatHasPositivePositionInList(cached, main), isFalse);
    expect(chatHasPositivePositionInList(cached, folder7), isTrue);
  });

  test('main and archive positions are matched independently', () {
    final cached = chatWith([position(main), position(archive, order: 80)]);

    expect(chatHasPositivePositionInList(cached, main), isTrue);
    expect(chatHasPositivePositionInList(cached, archive), isTrue);
    expect(chatHasPositivePositionInList(cached, folder7), isFalse);
  });

  test('zero order and another folder do not satisfy the requested list', () {
    final cached = chatWith([
      position(main, order: 0),
      position(const {'@type': 'chatListFolder', 'chat_folder_id': 8}),
    ]);

    expect(chatHasPositivePositionInList(cached, main), isFalse);
    expect(chatHasPositivePositionInList(cached, folder7), isFalse);
  });
}
