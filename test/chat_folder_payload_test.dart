import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/chat_folder_payload.dart';

void main() {
  test('buildChatFolderPayload keeps rule flags and sorted chat ids', () {
    final payload = buildChatFolderPayload(
      title: 'Work',
      iconName: 'Work',
      colorId: 5,
      includedChatIds: const {30, 10},
      excludedChatIds: const {20},
      includeGroups: true,
      excludeMuted: true,
    );

    expect(payload['@type'], 'chatFolder');
    expect(payload['color_id'], 5);
    expect(payload['include_groups'], isTrue);
    expect(payload['exclude_muted'], isTrue);
    expect(payload['included_chat_ids'], [10, 30]);
    expect(payload['excluded_chat_ids'], [20]);
    expect(payload['icon'], {
      '@type': 'chatFolderIcon',
      'name': 'Work',
    });
    expect(
      (((payload['name'] as Map)['text'] as Map)['text'] as String),
      'Work',
    );
  });

  test('chatFolderPayloadFromExisting preserves title and overrides sets', () {
    final existing = {
      '@type': 'chatFolder',
      'name': chatFolderNameObject('Personal'),
      'icon': {'@type': 'chatFolderIcon', 'name': 'Private'},
      'color_id': 1,
      'include_contacts': true,
      'included_chat_ids': [1],
      'excluded_chat_ids': [2],
    };

    final payload = chatFolderPayloadFromExisting(
      existing,
      includedChatIds: {9},
      excludedChatIds: const {},
    );

    expect(chatFolderDisplayTitle(payload), 'Personal');
    expect(chatFolderIconName(payload), 'Private');
    expect(payload['included_chat_ids'], [9]);
    expect(payload['excluded_chat_ids'], isEmpty);
    expect(payload['include_contacts'], isTrue);
  });
}
