import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_info_view.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/tdlib/telegram_entity_store.dart';

void main() {
  for (final basic in [true, false]) {
    test(
      'chat and profile reducers converge on shared ${basic ? 'basic group' : 'channel'} count',
      () async {
        final store = TelegramEntityStore.forTesting(
          activeSlot: () => 0,
          query: (_) async => {},
        );
        final chat = ChatViewModel(
          chatId: -1001,
          title: 'Peer',
          markReadOnOpen: false,
        );
        chat.applyChatHeaderForTesting({
          'id': -1001,
          'title': 'Peer',
          'type': basic
              ? {'@type': 'chatTypeBasicGroup', 'basic_group_id': 1}
              : {
                  '@type': 'chatTypeSupergroup',
                  'supergroup_id': 1,
                  'is_channel': true,
                },
        });
        final profile = ChatInfoViewModel(chatId: -1001, title: 'Peer')
          ..isGroup = true
          ..isChannel = !basic
          ..groupNumber = '1'
          ..supergroupId = basic ? null : 1;
        final sub = store.changes.listen((change) {
          final update = store.updateForChange(change);
          if (update == null) return;
          chat.applyConversationUpdateForTesting(update);
          profile.applyEntityUpdateForTesting(update);
        });
        for (final count in [10, 12, 11]) {
          store.applyUpdateForTesting({
            '@type': basic ? 'updateBasicGroup' : 'updateSupergroup',
            basic ? 'basic_group' : 'supergroup': {
              'id': 1,
              'member_count': count,
            },
          }, accountSlot: 0);
          await Future<void>.delayed(Duration.zero);
          expect(chat.memberCount, count);
          expect(profile.memberCount, count);
        }
        store.applyUpdateForTesting({
          '@type': basic
              ? 'updateBasicGroupFullInfo'
              : 'updateSupergroupFullInfo',
          basic ? 'basic_group_id' : 'supergroup_id': 1,
          basic ? 'basic_group_full_info' : 'supergroup_full_info': {
            'member_count': 15,
            'description': 'new bio',
          },
        }, accountSlot: 0);
        await Future<void>.delayed(Duration.zero);
        expect(chat.memberCount, 15);
        expect(profile.memberCount, 15);
        expect(profile.description, 'new bio');
        await sub.cancel();
        chat.dispose();
        profile.dispose();
        store.dispose();
      },
    );
  }
}
