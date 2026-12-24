import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_members_view.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/desktop.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/telegram_entity_store.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final (channel, embedded, managementEnabled) in [
    (false, true, false),
    (true, true, false),
    (false, false, false),
    (false, false, true),
    (true, false, true),
  ]) {
    testWidgets(
      'member list actions follow the route (channel=$channel, embedded=$embedded, management=$managementEnabled)',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final theme = ThemeController(await SharedPreferences.getInstance());
        final writes = [
          Completer<Map<String, dynamic>>(),
          Completer<Map<String, dynamic>>(),
        ];
        var index = 0;
        final requests = <Object?>[];
        const member = {'@type': 'chatMemberStatusMember'};
        Future<Map<String, dynamic>> query(Map<String, dynamic> q) async {
          requests.add(q['@type']);
          switch (q['@type']) {
            case 'getChat':
              return {
                '@type': 'chat',
                'id': -10,
                'type': channel
                    ? {
                        '@type': 'chatTypeSupergroup',
                        'supergroup_id': 10,
                        'is_channel': true,
                      }
                    : {'@type': 'chatTypeBasicGroup', 'basic_group_id': 10},
              };
            case 'getBasicGroup':
              return {'@type': 'basicGroup', 'id': 10, 'member_count': 30};
            case 'getSupergroupFullInfo':
              return {'@type': 'supergroupFullInfo', 'member_count': 30};
            case 'getSupergroupMembers':
            case 'getBasicGroupFullInfo':
              return {
                '@type': channel ? 'chatMembers' : 'basicGroupFullInfo',
                'total_count': 30,
                'members': [
                  for (var i = 2; i <= 31; i++)
                    {
                      '@type': 'chatMember',
                      'member_id': {'@type': 'messageSenderUser', 'user_id': i},
                      'status': member,
                    },
                ],
              };
            case 'getUser':
              return {
                '@type': 'user',
                'id': q['user_id'],
                'first_name':
                    'Person ${q['user_id'].toString().padLeft(2, '0')}',
                'type': {'@type': 'userTypeRegular'},
              };
            case 'getMe':
              return {'id': 1};
            case 'getChatMember':
              return {
                'member_id': q['member_id'],
                'status': q['member_id']['user_id'] == 1
                    ? {'@type': 'chatMemberStatusCreator'}
                    : member,
              };
            case 'setChatMemberStatus':
              return writes[index++].future;
            default:
              throw StateError(q['@type']);
          }
        }

        final td = TdClient.forTesting(
          clients: {0: 42},
          query: (q, _) => query(q),
        );
        final store = TelegramEntityStore.forTesting(
          activeSlot: () => 0,
          query: query,
        );
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: theme,
            child: MaterialApp(
              theme: ThemeData(extensions: [AppColors.light]),
              home: Scaffold(
                body: ChatMembersView(
                  chatId: -10,
                  title: 'G',
                  client: td,
                  store: store,
                  embedded: embedded,
                  managementEnabled: managementEnabled,
                  canRestrictMembers: true,
                  currentUserId: 1,
                  isChannel: channel,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final select = find.text(
          AppStrings.t(AppStringKeys.messageActionMultiSelect),
        );
        final row = tester.widget<DesktopClickable>(
          find.ancestor(
            of: find.text('Person 02'),
            matching: find.byType(DesktopClickable),
          ),
        );
        expect(row.onTap, isNotNull);
        if (!managementEnabled) {
          expect(select, findsNothing);
          expect(row.onLongPress, isNull);
          expect(row.onSecondaryTap, isNull);
          expect(requests, isNot(contains('getMe')));
          expect(requests, isNot(contains('getChatMember')));
          expect(index, 0);
          return;
        }
        expect(row.onLongPress, isNotNull);
        expect(row.onSecondaryTap, isNotNull);
        await tester.tap(select);
        await tester.pumpAndSettle();
        final scroll = tester
            .state<ScrollableState>(find.byType(Scrollable))
            .position;
        scroll.jumpTo(450);
        await tester.pumpAndSettle();
        final first = find.text('Person 11');
        final second = find.text('Person 12');
        await tester.tap(first);
        await tester.pump();
        await tester.tap(second);
        await tester.pump();
        final before = tester.getTopLeft(second);
        final remove = find.text(AppStrings.t(AppStringKeys.chatInfoRemove));
        await tester.tap(remove);
        await tester.pumpAndSettle();
        await tester.tap(remove.last);
        await tester.pumpAndSettle();
        expect(index, 1);
        writes.first.complete({'@type': 'ok'});
        await tester.pump();
        await tester.pump();
        expect(find.text('1 / 2'), findsOneWidget);
        expect(first, findsOneWidget);
        expect(tester.getTopLeft(second), before);
        writes.last.complete({'@type': channel ? 'error' : 'ok'});
        await tester.pumpAndSettle();
        expect(first, findsNothing);
        expect(second, channel ? findsOneWidget : findsNothing);
        if (channel) expect(find.byIcon(NavoGlyph.circleCheck), findsOneWidget);
        expect(scroll.pixels, 450);
        await tester.pump(const Duration(seconds: 5));
      },
    );
  }
}
