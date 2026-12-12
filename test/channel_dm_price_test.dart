import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/channel_management_view.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _channelId = -1000000000100;
const _dmChatId = -1000000000200;

void main() {
  for (final (initialStars, label) in [
    (37, '37 ⭐'),
    (0, '0 = free'),
    (null, '—'),
  ]) {
    testWidgets('channel settings loads the DM price $initialStars', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(const Size(900, 2200));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      var stars = initialStars;
      final client = TdClient.forTesting(
        clients: {0: 10},
        query: (query, _) async {
          if (query['@type'] == 'setChatDirectMessagesGroup') {
            expect(query['chat_id'], _channelId);
            expect(query['is_enabled'], isTrue);
            stars = query['paid_message_star_count'] as int;
            return {'@type': 'ok'};
          }
          return switch (query['@type']) {
            'getOption' => {'@type': 'optionValueInteger', 'value': 10000},
            'getMe' => {'@type': 'user', 'id': 11},
            'getChatMember' => {
              '@type': 'chatMember',
              'status': {'@type': 'chatMemberStatusCreator', 'is_member': true},
            },
            'getChat' => {
              '@type': 'chat',
              'id': query['chat_id'],
              'type': {
                '@type': 'chatTypeSupergroup',
                'supergroup_id': query['chat_id'] == _channelId ? 100 : 200,
              },
            },
            'getSupergroup' when query['supergroup_id'] == 100 => {
              '@type': 'supergroup',
              'id': 100,
              'has_direct_messages_group': true,
              'paid_message_star_count': 0,
            },
            'getSupergroup' when stars != null => {
              '@type': 'supergroup',
              'id': 200,
              'is_direct_messages_group': true,
              'paid_message_star_count': stars,
            },
            'getSupergroupFullInfo' => {
              '@type': 'supergroupFullInfo',
              'direct_messages_chat_id': _dmChatId,
              'can_enable_paid_messages': true,
            },
            _ => throw StateError('Unexpected request ${query['@type']}'),
          };
        },
      );
      Widget page() => ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          home: ChannelManagementView(
            chatId: _channelId,
            title: 'Test channel',
            client: client,
          ),
        ),
      );
      await tester.pumpWidget(page());
      await tester.pumpAndSettle();
      expect(
        find.text(AppStrings.t(AppStringKeys.channelDmSettingsPrice)),
        findsOneWidget,
      );
      expect(find.text(label), findsOneWidget);
      if (stars != 0) expect(find.text('0 = free'), findsNothing);
      if (initialStars == 37) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        final field = find.byType(TextField);
        expect(tester.widget<TextField>(field).controller!.text, '37');
        await tester.enterText(field, '52');
        await tester.tap(find.text(AppStrings.t(AppStringKeys.confirmOk)));
        await tester.pumpAndSettle();
        expect(stars, 52);
        expect(find.text('52 ⭐'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpWidget(page());
        await tester.pumpAndSettle();
        expect(find.text('52 ⭐'), findsOneWidget);
      }
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
