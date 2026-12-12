import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_join_requests_view.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> application(int id) => {
  '@type': 'chatJoinRequest',
  'user_id': id,
  'date': 1000 + id,
  'bio': '',
};

void main() {
  const chatId = -100123;
  const dismissedKey = 'navo.joinRequests.dismissed.account.0';

  Future<Widget> page(TdClient client, {ValueChanged<int>? onCount}) async {
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    return ChangeNotifierProvider.value(
      value: theme,
      child: MaterialApp(
        home: ChatJoinRequestsView(
          chatId: chatId,
          title: 'Test group',
          client: client,
          onCountChanged: onCount,
        ),
      ),
    );
  }

  for (final (error, hidden) in [
    (TdError({'code': 400, 'message': 'Have no access to the user'}), true),
    (TdError({'code': 403, 'message': 'CHAT_ADMIN_REQUIRED'}), false),
  ]) {
    testWidgets(
      'deleted request handling preserves server count on ${error.message}',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final counts = <int>[];
        final commands = <Map<String, dynamic>>[];
        final client = TdClient.forTesting(
          clients: {0: 10},
          query: (r, _) async {
            switch (r['@type']) {
              case 'getChatJoinRequests':
                return {
                  'requests': [application(1), application(2)],
                  'total_count': 2,
                };
              case 'getUser':
                return r['user_id'] == 1
                    ? {
                        'type': {'@type': 'userTypeDeleted'},
                      }
                    : {
                        'first_name': 'Active applicant',
                        'type': {'@type': 'userTypeRegular'},
                      };
              case 'processChatJoinRequest':
                commands.add(r);
                throw error;
              default:
                throw StateError('Unexpected request');
            }
          },
        );
        final view = await page(client, onCount: counts.add);
        await tester.pumpWidget(view);
        await tester.pumpAndSettle();
        final deleted = find.text(
          AppStrings.t(AppStringKeys.deletedAccountName),
        );
        expect(deleted, findsOneWidget);
        expect(
          find.byTooltip(AppStrings.t(AppStringKeys.chatJoinRequestApprove)),
          findsOneWidget,
        );
        await tester.tap(
          find.byTooltip(AppStrings.t('chatJoinRequestRemoveDeleted')),
        );
        await tester.pumpAndSettle();
        expect(commands.single, {
          '@type': 'processChatJoinRequest',
          'chat_id': chatId,
          'user_id': 1,
          'approve': false,
        });
        expect(counts, isEmpty);
        expect(deleted, hidden ? findsNothing : findsOneWidget);
        expect(find.text('Active applicant'), findsOneWidget);
        final prefs = await SharedPreferences.getInstance();
        expect(
          prefs.getStringList(dismissedKey),
          hidden ? ['$chatId:1:1001'] : null,
        );
        await tester.pumpWidget(const SizedBox());
        await tester.pumpWidget(view);
        await tester.pumpAndSettle();
        expect(deleted, hidden ? findsNothing : findsOneWidget);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'a fully hidden page still loads later applicants using the server cursor',
    (tester) async {
      SharedPreferences.setMockInitialValues({
        dismissedKey: [
          for (var id = 1; id <= 40; id++) '$chatId:$id:${1000 + id}',
        ],
      });
      final offsets = <Object?>[];
      final client = TdClient.forTesting(
        clients: {0: 10},
        query: (r, _) async {
          if (r['@type'] == 'getUser') return {'first_name': 'Next applicant'};
          expect(r['@type'], 'getChatJoinRequests');
          final offset = r['offset_request'];
          offsets.add(offset);
          return {
            'requests': offset == null
                ? [for (var id = 1; id <= 40; id++) application(id)]
                : [application(41)],
            'total_count': 41,
          };
        },
      );
      await tester.pumpWidget(await page(client));
      await tester.pumpAndSettle();
      expect(offsets, [null, application(40)]);
      expect(find.text('Next applicant'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
