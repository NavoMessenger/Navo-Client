import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_folder_membership_view.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final (label, chatId, chatType, userType) in [
    ('private chat', 42, 'chatTypePrivate', 'userTypeRegular'),
    ('bot', 43, 'chatTypePrivate', 'userTypeBot'),
    ('Saved Messages', 100, 'chatTypePrivate', 'userTypeRegular'),
    ('secret chat', -2000001001, 'chatTypeSecret', 'userTypeRegular'),
    ('group', -7, 'chatTypeBasicGroup', 'userTypeRegular'),
    ('channel', -1000000000007, 'chatTypeSupergroup', 'userTypeRegular'),
  ]) {
    testWidgets('folder switch edits membership for $label', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      const folderId = 7;
      var included = <int>[];
      final mutations = <String>[];
      final client = TdClient.forTesting(
        clients: {0: 1},
        query: (request, _) async {
          final type = request['@type'];
          switch (type) {
            case 'getChat':
              expect(request['chat_id'], chatId);
              return {
                'type': {
                  '@type': chatType,
                  if (chatType == 'chatTypePrivate' ||
                      chatType == 'chatTypeSecret')
                    'user_id': 42,
                  if (chatType == 'chatTypeSupergroup') 'is_channel': true,
                },
              };
            case 'getUser':
              return {
                'type': {'@type': userType},
              };
            case 'getChatFolder':
              expect(request['chat_folder_id'], folderId);
              return {'title': 'Work', 'included_chat_ids': included};
            case 'addChatToList':
              expect(request['chat_id'], chatId);
              expect(request['chat_list'], {
                '@type': 'chatListFolder',
                'chat_folder_id': folderId,
              });
              included = [chatId];
              mutations.add('add');
              return {'@type': 'ok'};
            case 'editChatFolder':
              expect(request['chat_folder_id'], folderId);
              final folder = request['folder'] as Map<String, dynamic>;
              expect(folder['included_chat_ids'], isEmpty);
              included = [];
              mutations.add('remove');
              return {'@type': 'ok'};
            default:
              throw StateError('Unexpected request: $type');
          }
        },
      );
      client.applyUpdateForTesting({
        '@type': 'updateChatFolders',
        '@client_id': 1,
        'chat_folders': [
          {'id': folderId},
        ],
      });
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            home: ChatFolderMembershipView(chatId: chatId, client: client),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final toggle = find.byType(NavoGlassSwitch);
      expect(tester.widget<NavoGlassSwitch>(toggle).value, isFalse);
      await tester.tap(toggle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(mutations, ['add']);
      expect(tester.widget<NavoGlassSwitch>(toggle).value, isTrue);
      await tester.tap(toggle);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(tester.widget<NavoGlassSwitch>(toggle).value, isFalse);
      expect(mutations, ['add', 'remove']);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
