import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/os_deep_link_controller.dart';
import 'package:navo/community_passport/badge_nft_notices.dart';
import 'package:navo/community_passport/badge_ton.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_passport_views.dart';
import 'package:navo/contacts/contact_picker_view.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
    'private invitation links require a testnet build and valid UUID',
    (tester) async {
      const uuid = '00000000-0000-4000-8000-000000000001';
      const link = 'navo://passport?transfer=$uuid';
      expect(isTransferId(uuid), isTrue);
      expect(isTransferId('$uuid?x'), isFalse);
      final host = OsDeepLinkController();
      addTearDown(host.dispose);
      host.handleUrl('navo://passport?transfer=123');
      host.handleUrl('navo://attacker@passport?transfer=$uuid');
      expect(host.pendingUrls, isEmpty);
      host.handleUrl(link);
      expect(
        host.pendingUrls,
        badgeTestnetOrigin == null ? isEmpty : equals([link]),
      );
      host.handleUrl('navo://passport?token=$uuid');
      expect(host.pendingUrls.last, 'navo://passport?token=$uuid');
      expect(
        transferNoticeTitle(['transfer:invited:$uuid']),
        isNot(contains(uuid)),
      );
      expect(
        transferNoticeTitle(['transfer:ready:$uuid']),
        isNot(transferNoticeTitle(['transfer:binding:$uuid'])),
      );
    },
  );

  testWidgets(
    'contact selection uses scoped regular contacts, exactly one at a time',
    (tester) async {
      int? chosen;
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: MaterialApp(
            theme: ThemeData(extensions: [AppColors.light]),
            home: ContactPickerView(
              title: 'People',
              excludeUserIds: const {1},
              singlePerson: true,
              query: (body) async {
                if (body['@type'] == 'getContacts') {
                  return {
                    'user_ids': [1, 2, 3, 4, 5],
                  };
                }
                final id = body['user_id'] as int;
                return {
                  '@type': 'user',
                  'id': id,
                  'type': {
                    '@type': id == 4 ? 'userTypeBot' : 'userTypeRegular',
                  },
                  'is_contact': id != 5,
                  'first_name': 'Contact$id',
                };
              },
              onDone: (list) {
                chosen = list.single.id;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      for (final id in [1, 4, 5]) {
        expect(find.text('Contact$id'), findsNothing);
      }
      await tester.tap(find.text('Contact2'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Contact3'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(
          AppStrings.t(AppStringKeys.addMembersDoneWithCount, {'value1': 1}),
        ),
      );
      await tester.pumpAndSettle();
      expect(chosen, 3);
    },
  );

  testWidgets(
    'transfer controls and address are restricted to the right role and state',
    (tester) async {
      String? action;
      const address = 'testnet-address-that-must-not-appear-without-consent';
      Future<void> render(
        String state, {
        bool sent = false,
        bool manual = false,
      }) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(extensions: [AppColors.light]),
            home: Scaffold(
              body: SizedBox(
                width: 310,
                child: SingleChildScrollView(
                  child: BadgeTransferCard(
                    record: {
                      'outgoing': sent,
                      'manual': manual,
                      'title': 'Badge',
                      'serial': 7,
                      'state': state,
                      'address': address,
                      'expires_at': '2026-12-26T05:00:00Z',
                    },
                    peer: manual ? null : const Text('Recipient'),
                    onAction: (next) {
                      action = next;
                    },
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Badge #7'), findsOneWidget);
      }

      await render('invited');
      expect(find.text(address), findsNothing);
      await tester.tap(find.text(badgeTonText('同意接收', 'Accept')));
      expect(action, 'accept');
      await render('invited', sent: true);
      await tester.tap(find.text(badgeTonText('分享邀请', 'Share')));
      expect(action, 'share');
      expect(find.text(address), findsNothing);
      await render('ready', sent: true);
      expect(find.text(address), findsOneWidget);
      await tester.tap(find.text(badgeTonText('确认并签名', 'Review and sign')));
      expect(action, 'launch');
      await render('ready');
      expect(find.text(address), findsNothing);
      expect(find.text(badgeTonText('确认并签名', 'Review and sign')), findsNothing);
      for (final state in ['signing', 'submitted', 'moved', 'completed']) {
        await render(state, sent: true);
        expect(find.byType(NavoGlassButton), findsNothing);
        expect(find.byType(TextButton), findsNothing);
      }
      await render('completed', manual: true);
      expect(find.text(address), findsNothing);
      expect(find.text('Recipient'), findsNothing);
    },
  );
}
