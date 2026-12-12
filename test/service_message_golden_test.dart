import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/chat/service_message_row.dart';
import 'package:navo/chat/service_message_repository.dart';

void main() {
  final fontPath = Platform.environment['NAVO_TEST_FONT'];
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final emojiPath = Platform.environment['NAVO_TEST_EMOJI_FONT'];
    if (emojiPath != null) {
      final loader = FontLoader('Apple Color Emoji')..addFont(Future.value(
        ByteData.sublistView(File(emojiPath).readAsBytesSync())));
      await loader.load();
    }
  });
  for (final width in [320.0, 380.0]) {
    for (final scale in [1.0, 1.4]) {
      testWidgets('real font service pixels $width / $scale', (tester) async {
        final loader = FontLoader('ServiceFixtureFont')
          ..addFont(
            Future.value(ByteData.sublistView(File(fontPath!).readAsBytesSync())),
          );
        await loader.load();
        SharedPreferences.setMockInitialValues({});
        final theme = ThemeController(await SharedPreferences.getInstance());
        final target = ChatMessage(
          id: 20,
          date: 1,
          isOutgoing: false,
          text: '📎 🚀 Navo 4.0.7 正式发布！这一版，重点…',
        );
        final repo = ServiceMessageRepository(
          query: (_, __) async => throw StateError('cache only'),
          lookup: (_, __) => target,
        );
        final contents = <Map<String, dynamic>>[
          {'@type': 'messagePinMessage', 'message_id': 20},
          {'@type': 'messageForumTopicIsClosedToggled', 'is_closed': false},
          {
            '@type': 'messageChatSetMessageAutoDeleteTime',
            'message_auto_delete_time': 86400,
          },
          {
            '@type': 'messagePaymentSuccessful',
            'currency': 'JPY',
            'total_amount': 1250,
            'invoice_name': '订阅',
          },
        ];
        final messages = [
          for (var i = 0; i < contents.length; i++)
            TDParse.message({
              '@type': 'message',
              'id': i + 1,
              'date': 1,
              'chat_id': 1,
              'content': contents[i],
              'sender_id': {'@type': 'messageSenderUser', 'user_id': 0},
            })!..senderName = 'MTProtoPub - 免费电报代理和 VPN 分享',
        ];
        await tester.binding.setSurfaceSize(Size(width, 680));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: theme,
            child: MaterialApp(
              locale: const Locale('zh'),
              supportedLocales: const [Locale('zh'), Locale('en')],
              localizationsDelegates: const [
                GlobalMaterialLocalizations.delegate,
                GlobalWidgetsLocalizations.delegate,
                GlobalCupertinoLocalizations.delegate,
              ],
              theme: ThemeData(
                fontFamily: 'ServiceFixtureFont',
                extensions: [AppColors.light],
              ),
              home: MediaQuery(
                data: MediaQueryData(
                  size: Size(width, 680),
                  textScaler: TextScaler.linear(scale),
                ),
                child: RepaintBoundary(
                  key: const ValueKey('pixels'),
                  child: Scaffold(
                    backgroundColor: const Color(0xffabcab1),
                    body: ListView(
                      children: [
                        for (final m in messages)
                          ServiceMessageRow(message: m, repository: repo),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await expectLater(
          find.byKey(const ValueKey('pixels')),
          matchesGoldenFile('goldens/service_${width.toInt()}_$scale.png'),
        );
        await tester.pumpWidget(const SizedBox());
        repo.dispose();
        theme.dispose();
      }, skip: fontPath == null);
    }
  }
}
