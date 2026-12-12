import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/inline_query_store.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/games/game_page.dart';
import 'package:navo/gift/local_gift_style_store.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> gameContent({String score = '', bool photo = false}) => {
  '@type': 'messageGame',
  'game': {
    'id': '9876543210123',
    'short_name': 'whack',
    'title': 'Whack-a-Troll',
    'description': 'Tap a troll to score.',
    'text': {
      '@type': 'formattedText',
      'text': score,
      'entities': score.isEmpty
          ? []
          : [
              {
                'offset': 0,
                'length': 3,
                'type': {'@type': 'textEntityTypeBold'},
              },
            ],
    },
    if (photo)
      'photo': {
        'sizes': [
          {
            'width': 320,
            'height': 180,
            'photo': {'id': 11},
          },
          {
            'width': 640,
            'height': 360,
            'photo': {'id': 12},
          },
        ],
      },
  },
};
Map<String, dynamic> rawMessage(Map<String, dynamic> content) => {
  '@type': 'message',
  'id': 101,
  'chat_id': 7,
  'date': 1,
  'content': content,
  'reply_markup': {
    '@type': 'replyMarkupInlineKeyboard',
    'rows': [
      [
        {
          'text': 'Play Whack-a-Troll',
          'type': {'@type': 'inlineKeyboardButtonTypeCallbackGame'},
        },
      ],
    ],
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'parses game identity, cover and launch button without placeholders',
    () {
      final raw = gameContent(photo: true);
      final message = TDParse.message(rawMessage(raw))!;
      expect(message.game!.id, 9876543210123);
      expect(message.game!.shortName, 'whack');
      expect(message.game!.cover.image!.id, 12);
      expect(message.game!.cover.imageWidth, 640);
      expect(message.game!.cover.description, 'Tap a troll to score.');
      expect(message.text, isEmpty);
      expect(message.isService, isFalse);
      expect(TDParse.messageText(raw), 'Whack-a-Troll');
      expect(
        callbackButtonPayload(
          message.buttonRows.single.single,
          gameShortName: message.game!.shortName,
        ),
        {'@type': 'callbackQueryPayloadGame', 'game_short_name': 'whack'},
      );
    },
  );
  test('inline game results expose real title and cover before sending', () {
    final item = InlineQueryStore.shared.parseResult({
      '@type': 'inlineQueryResultGame',
      'id': 'game-result',
      'game': gameContent(photo: true)['game'],
    }, 55)!;
    expect(item.kind, InlineQueryItemKind.game);
    expect(item.title, 'Whack-a-Troll');
    expect(item.description, 'Tap a troll to score.');
    expect(item.thumb!.id, 12);
    expect(item.queryId, 55);
    expect(item.resultId, 'game-result');
  });
  test('scoreboard keeps Telegram formatting and replaces description', () {
    final message = TDParse.message(rawMessage(gameContent(score: 'Ada: 42')))!;
    expect(message.text, 'Ada: 42');
    expect(message.textEntities.single.type, 'textEntityTypeBold');
    expect(message.game!.cover.description, isEmpty);
    expect(message.game!.description, 'Tap a troll to score.');
  });
  test('game animation remains separate from regular video playback', () {
    final content = gameContent();
    (content['game'] as Map)['animation'] = {
      'animation': {'id': 88},
    };
    final message = TDParse.message(rawMessage(content))!;
    expect(message.game!.animation!.id, 88);
    expect(message.playbackVideo, isNull);
  });
  test(
    'ordinary callback bytes survive and missing game identity is rejected',
    () {
      const data = MessageButton(
        text: 'Go',
        type: 'inlineKeyboardButtonTypeCallback',
        data: 'YWJj',
      );
      expect(callbackButtonPayload(data), {
        '@type': 'callbackQueryPayloadData',
        'data': 'YWJj',
      });
      const game = MessageButton(
        text: 'Play',
        type: 'inlineKeyboardButtonTypeCallbackGame',
      );
      expect(() => callbackButtonPayload(game), throwsStateError);
    },
  );
  test('in-game sharing uses original message and in_game_share', () {
    expect(gameShareContent(7, 101), {
      '@type': 'inputMessageForwarded',
      'from_chat_id': 7,
      'message_id': 101,
      'in_game_share': true,
    });
    for (final url in [
      'javascript:alert(1)',
      'file:///tmp/game',
      'tg://x',
      'https://',
      'https://u:p@host/game',
    ]) {
      expect(isGameUrl(url), isFalse);
    }
    expect(isGameUrl('https://example.org/play?token=abc#level=2'), isTrue);
  });
  test(
    'score content updates immediately without refetching old game',
    () async {
      final vm = ChatViewModel(chatId: 7, title: 'Game', markReadOnOpen: false);
      addTearDown(vm.dispose);
      vm.mergeHistoryPageForTesting({
        'messages': [rawMessage(gameContent())],
      });
      vm.applyConversationUpdateForTesting({
        '@type': 'updateMessageContent',
        'chat_id': 7,
        'message_id': 101,
        'new_content': gameContent(score: 'Ada: 99'),
      });
      await Future<void>.delayed(Duration.zero);
      expect(vm.messages.single.text, 'Ada: 99');
      expect(vm.messages.single.game!.cover.description, isEmpty);
      expect(vm.messages.single.textEntities.single.type, 'textEntityTypeBold');
    },
  );
  testWidgets(
    'game bootstrap failure can retry and close without lifecycle errors',
    (tester) async {
      // Widget tests have no native WebView runtime. The resulting bootstrap
      // failure must be recoverable rather than triggering setState during build.
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      await tester.pumpWidget(
        ChangeNotifierProvider<ThemeController>.value(
          value: theme,
          child: MaterialApp(
            home: GamePage(
              url: 'https://example.org/game',
              title: 'Game',
              chatId: 7,
              messageId: 101,
              clientId: 1,
              isCurrent: () => true,
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(find.byType(NavoGlassButton), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.byType(NavoGlassButton));
      await tester.pump();
      await tester.pump();
      expect(find.byType(NavoGlassButton), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(tester.takeException(), isNull);
    },
  );
  for (final width in [320.0, 1000.0]) {
    testWidgets('game card and button launch at width $width', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      addTearDown(theme.dispose);
      await tester.binding.setSurfaceSize(Size(width, 1000));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var launches = 0;
      final message = TDParse.message(rawMessage(gameContent()))!;
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider<ThemeController>.value(value: theme),
            ChangeNotifierProvider<LocalGiftStyleStore>.value(
              value: LocalGiftStyleStore.shared,
            ),
          ],
          child: MaterialApp(
            theme: ThemeData(
              extensions: <ThemeExtension<dynamic>>[AppColors.light],
            ),
            home: Scaffold(
              body: SingleChildScrollView(
                child: MessageBubble(
                  message: message,
                  peerTitle: 'Game',
                  isGroup: false,
                  animationsActive: false,
                  onButtonTap: (m, button) {
                    launches++;
                  },
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('Whack-a-Troll'), findsOneWidget);
      await tester.tap(find.text('Whack-a-Troll'));
      await tester.tap(find.text('Play Whack-a-Troll'));
      expect(launches, 2);
      expect(tester.takeException(), isNull);
    });
  }
}
