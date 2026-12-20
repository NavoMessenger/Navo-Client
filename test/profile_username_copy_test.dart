import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_info_view.dart';
import 'package:navo/chat/chat_invite.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/profile/peer_profile/profile_info_rows.dart';
import 'package:navo/profile/qr_code_view.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final kind in ['user', 'bot', 'group', 'channel']) {
    test(
      '$kind retains active aliases in TDLib order and clears removed names',
      () {
        final peer = kind == 'user' || kind == 'bot';
        final vm = ChatInfoViewModel(chatId: 77, title: kind)
          ..peerUserId = peer ? 77 : null
          ..supergroupId = peer ? null : 77
          ..isGroup = kind == 'group'
          ..isChannel = kind == 'channel';
        addTearDown(vm.dispose);
        void update(List<String> names) => vm.applyEntityUpdateForTesting({
          '@type': peer ? 'updateUser' : 'updateSupergroup',
          peer ? 'user' : 'supergroup': {
            'id': 77,
            if (peer)
              'type': {
                '@type': kind == 'bot' ? 'userTypeBot' : 'userTypeRegular',
              },
            'usernames': {
              'active_usernames': names,
              'disabled_usernames': ['Hidden'],
            },
          },
        });
        update(['First', 'Second', 'Third']);
        expect(vm.usernames, ['First', 'Second', 'Third']);
        expect(vm.username, 'First');
        expect(vm.invite?.url, 'https://navo.social/First');
        update(['Third', 'Second']);
        expect(vm.username, 'Third');
        expect(vm.usernames, ['Third', 'Second']);
        update([]);
        expect(vm.usernames, isEmpty);
        expect(vm.username, isNull);
        expect(vm.invite, isNull);
        vm.inviteLink = 'https://t.me/+Private';
        expect(vm.invite?.url, vm.inviteLink);
      },
    );
  }
  testWidgets(
    'peer QR renders the selected username without loading the signed-in user',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => ThemeController(prefs),
          child: const MaterialApp(
            home: QRCodeView(
              name: 'Peer',
              invite: ChatInvite.public('ExampleBot'),
            ),
          ),
        ),
      );
      expect(find.text('navo.social/ExampleBot'), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
    },
  );
  for (final invite in [
    const ChatInvite.public('Alias'),
    const ChatInvite.original('https://t.me/+Ab-c_01?x=%2B'),
  ]) {
    testWidgets('group QR keeps the selected link ${invite.display}', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => ThemeController(prefs),
          child: MaterialApp(
            home: QRCodeView(
              name: 'Group',
              chatId: 77,
              isGroup: true,
              invite: invite,
            ),
          ),
        ),
      );
      expect(find.text(invite.display), findsOneWidget);
      expect(find.byType(QrImageView), findsOneWidget);
      String? copied;
      final messenger = tester.binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'Clipboard.setData')
          copied = call.arguments['text'] as String;
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
      );
      await tester.tap(find.text(invite.display));
      await tester.pumpAndSettle(const Duration(seconds: 3));
      expect(copied, invite.url);
    });
  }
  for (final names in [
    ['ExampleBot'],
    ['durov', 'rove', 'paul', 'snow', 'feed', 'lean'],
  ]) {
    testWidgets(
      'profile copy and open use the primary Navo URL for ${names.first}',
      (tester) async {
        final messenger = tester.binding.defaultBinaryMessenger;
        final copied = <String>[];
        messenger.setMockMethodCallHandler(SystemChannels.platform, (
          call,
        ) async {
          if (call.method == 'Clipboard.setData') {
            copied.add(call.arguments['text'] as String);
          }
          return null;
        });
        addTearDown(
          () =>
              messenger.setMockMethodCallHandler(SystemChannels.platform, null),
        );
        var qrOpened = false;
        String? opened;
        final data = ProfileInfoRowData.publicUsernames(
          usernames: names,
          onQr: () => qrOpened = true,
          onOpen: (url) => opened = url,
        );
        expect(data.value, 'navo.social/${names.first}');
        expect(data.title, AppStrings.t(AppStringKeys.chatInfoShareLink));
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: SizedBox(width: 280, child: ProfileInfoRow(data: data)),
            ),
          ),
        );
        final label = find.text('navo.social/${names.first}');
        expect(label, findsOneWidget);
        await tester.tap(find.byType(AppIcon).first);
        expect(qrOpened, isTrue);
        expect(copied, isEmpty);
        await tester.tap(find.byType(AppIcon).last);
        await tester.pump();
        expect(copied, ['https://navo.social/${names.first}']);
        expect(opened, isNull);
        await tester.tap(label);
        expect(opened, copied.single);
        await tester.pumpAndSettle(const Duration(seconds: 3));
        for (final name in names.skip(1)) {
          final alias = find.text('@$name');
          expect(alias, findsOneWidget);
          await tester.tap(alias);
          expect(opened, 'https://navo.social/$name');
        }
        if (names.length > 1) {
          expect(
            tester.getTopLeft(find.text('@${names.last}')).dy,
            greaterThan(tester.getTopLeft(find.text('@${names[1]}')).dy),
          );
          await tester.tap(
            find.text('@${names[1]}'),
            buttons: kSecondaryMouseButton,
            kind: PointerDeviceKind.mouse,
          );
          await tester.pumpAndSettle(const Duration(seconds: 3));
          expect(copied.last, 'https://navo.social/${names[1]}');
          await tester.longPress(find.text('@${names.last}'));
          await tester.pumpAndSettle(const Duration(seconds: 3));
          expect(copied.last, 'https://navo.social/${names.last}');
        }
      },
    );
  }
}
