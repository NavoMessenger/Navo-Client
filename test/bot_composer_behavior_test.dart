import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/chat/bot_description.dart';
import 'package:navo/chat/bot_description_card.dart';
import 'package:navo/chat/chat_input_bar.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/icon_grid.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CommandModel extends ChatViewModel {
  CommandModel() : super(chatId: 1, title: 'bot', markReadOnOpen: false) {
    peerIsBot = true;
    botCommands = const [
      BotCommandOption(command: 'start', description: 'Start'),
    ];
  }
  final sent = <String>[];
  final keyboardSent = <String>[];
  @override
  void sendKeyboardButtonText(String text) => keyboardSent.add(text);

  @override
  void sendTyping() {}
  final completion = Completer<void>();
  @override
  Future<void> submitBotCommand(String command) {
    sent.add(command);
    return completion.future;
  }

  @override
  void setDraft(
    String value, {
    String? formattedText,
    List<Map<String, dynamic>> entities = const [],
  }) {
    draft = value;
  }
}

void main() {
  testWidgets('mixed bot keyboard keeps its rounded shell while scrolling', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    final vm = CommandModel()
      ..activeReplyKeyboard = ReplyKeyboardMarkup(
        oneTime: true,
        rows: [
          for (var i = 0; i < 10; i++)
            [
              MessageButton(
                text: 'Action $i',
                type: 'keyboardButtonTypeText',
                isReplyKeyboard: true,
              ),
              MessageButton(
                text: 'Location $i',
                type: 'keyboardButtonTypeRequestLocation',
                isReplyKeyboard: true,
              ),
            ],
        ],
      );
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: ChatInputBar(vm: vm, onStartCall: (_) {}),
            ),
          ),
        ),
      ),
    );
    final shell = find.ancestor(
      of: find.text('Action 0'),
      matching: find.byWidgetPredicate(
        (widget) => widget is Container && widget.child is Scrollbar,
      ),
    );
    final container = tester.widget<Container>(shell);
    final shape = container.decoration! as BoxDecoration;
    expect(shape.borderRadius, BorderRadius.circular(AppRadius.sheet));
    expect(shape.border!.isUniform, isTrue);
    expect(container.clipBehavior, Clip.antiAlias);
    final before = tester.getRect(shell);
    await tester.drag(find.text('Action 0'), const Offset(0, -450));
    await tester.pumpAndSettle();
    expect(tester.getRect(shell), before);
    await tester.tap(find.text('Action 9'));
    await tester.pumpAndSettle();
    expect(vm.keyboardSent, ['Action 9']);
    await tester.pumpWidget(const SizedBox.shrink());
    vm.dispose();
    theme.dispose();
  });

  testWidgets(
    'bot buttons follow available space and input state without a toggle',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetViewInsets);
      final previousHitTestPolicy =
          WidgetController.hitTestWarningShouldBeFatal;
      WidgetController.hitTestWarningShouldBeFatal = true;
      addTearDown(() {
        WidgetController.hitTestWarningShouldBeFatal = previousHitTestPolicy;
      });
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      final calls = <bool>[];
      final vm = CommandModel()
        ..activeReplyKeyboard = const ReplyKeyboardMarkup(
          isPersistent: true,
          rows: [
            [
              MessageButton(
                text: 'Quick action',
                type: 'keyboardButtonTypeText',
                isReplyKeyboard: true,
              ),
            ],
          ],
        );
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Column(
                  children: [
                    const Expanded(child: Center(child: Text('Transcript'))),
                    ChatInputBar(
                      vm: vm,
                      onStartCall: calls.add,
                      systemKeyboardVisible:
                          MediaQuery.viewInsetsOf(context).bottom > 0,
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      final toggle = find.byWidgetPredicate(
        (widget) => widget is AppIcon && widget.icon == HeroAppIcons.keyboard,
      );
      final action = find.text('Quick action');
      final input = find.byType(TextField);

      expect(toggle, findsNothing);
      expect(action, findsOneWidget);
      await tester.tap(action);
      await tester.pumpAndSettle();
      expect(vm.keyboardSent, ['Quick action']);

      tester.view.physicalSize = const Size(720, 270);
      await tester.pumpAndSettle();
      expect(action, findsNothing);
      tester.view.physicalSize = const Size(720, 640);
      await tester.pumpAndSettle();
      expect(action, findsOneWidget);

      tester.view.viewInsets = const FakeViewPadding(bottom: 220);
      await tester.pumpAndSettle();
      expect(action, findsNothing);
      tester.view.resetViewInsets();
      await tester.pumpAndSettle();
      expect(action, findsOneWidget);

      await tester.tap(input);
      await tester.pumpAndSettle();
      expect(action, findsOneWidget);
      await tester.enterText(input, 'keep my draft');
      await tester.pumpAndSettle();
      expect(action, findsOneWidget);
      for (final size in [const Size(720, 480), const Size(320, 640)]) {
        tester.view.physicalSize = size;
        await tester.pumpAndSettle();
        expect(action, findsNothing);
      }
      await tester.tap(find.text('Transcript'));
      await tester.pumpAndSettle();
      expect(action, findsNothing);
      expect(tester.widget<TextField>(input).controller!.text, 'keep my draft');
      await tester.enterText(input, '');
      await tester.tap(find.text('Transcript'));
      await tester.pumpAndSettle();
      expect(action, findsOneWidget);

      tester.view.physicalSize = const Size(720, 640);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(action, findsNothing);
      final actions = find.byType(IconGridAction);
      expect(actions, findsWidgets);
      final tile = actions.first;
      final surface = tester.widget<IconGridAction>(tile).panelColor!;
      final panel = find.ancestor(
        of: tile,
        matching: find.byWidgetPredicate(
          (widget) => widget is Material && widget.color == surface,
        ),
      );
      expect(panel, findsOneWidget);
      final attachment = tester.widget<Material>(panel);
      expect(attachment.borderRadius, BorderRadius.circular(AppRadius.sheet));
      expect(attachment.clipBehavior, Clip.antiAlias);
      expect(find.descendant(of: panel, matching: input), findsOneWidget);
      expect(
        find.descendant(of: tile, matching: find.byType(Material)),
        findsNothing,
      );
      final label = tester.widget<Text>(
        find.descendant(of: tile, matching: find.byType(Text)).first,
      );
      expect(surface.a, 1);
      expect(
        contrastRatio(label.style!.color!, surface),
        greaterThanOrEqualTo(4.5),
      );
      tester.view.physicalSize = const Size(375, 640);
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(actions.at(4)).dy, tester.getTopLeft(tile).dy);
      expect(
        tester.getTopLeft(actions.at(5)).dy,
        greaterThan(tester.getTopLeft(tile).dy),
      );
      for (final icon in [HeroAppIcons.phone.data, HeroAppIcons.video.data]) {
        expect(
          find.byWidgetPredicate(
            (widget) => widget is IconGridAction && widget.icon == icon,
          ),
          findsNothing,
        );
      }
      expect(calls, isEmpty);
      await tester.tap(input);
      await tester.pumpAndSettle();
      expect(actions, findsNothing);

      vm.activeReplyKeyboard = null;
      vm.notifyChrome();
      await tester.pumpAndSettle();
      expect(toggle, findsNothing);
      expect(action, findsNothing);

      await tester.pumpWidget(const SizedBox.shrink());
      vm.dispose();
      theme.dispose();
    },
  );

  test(
    'command request freezes topic and never consumes reply or edit',
    () async {
      final requests = <Map<String, dynamic>>[];
      final done = Completer<Map<String, dynamic>>();
      final vm = ChatViewModel(
        chatId: 8,
        title: 'bot',
        markReadOnOpen: false,
        messageThreadId: 12,
        conversationQuery: (request, client, timeout) {
          requests.add(request);
          return done.future;
        },
      );
      final message = ChatMessage(
        id: 9,
        isOutgoing: true,
        text: 'draft',
        date: 0,
      );
      vm.replyTo = message;
      vm.editingMessage = message;
      vm.draft = 'preserve';
      final future = vm.submitBotCommand('/start');
      vm.messageThreadId = 13;
      expect(requests.single['topic_id'], {
        '@type': 'messageTopicThread',
        'message_thread_id': 12,
      });
      expect(requests.single.containsKey('reply_to'), isFalse);
      expect(vm.replyTo, same(message));
      expect(vm.editingMessage, same(message));
      expect(vm.draft, 'preserve');
      done.complete({'@type': 'message', 'id': 1});
      await future;
      vm.dispose();
    },
  );
  test(
    'Start waits for empty history, preserves drafts and retries rejection',
    () async {
      var sends = 0;
      final vm =
          ChatViewModel(
              chatId: 888,
              title: 'bot',
              markReadOnOpen: false,
              conversationQuery: (req, _, _) async {
                if (req['@type'] == 'sendMessage') {
                  sends++;
                  return {'@type': sends == 1 ? 'error' : 'message'};
                }
                return {'@type': 'messages', 'messages': []};
              },
            )
            ..peerIsBot = true
            ..initialLoaded = true;
      addTearDown(vm.dispose);
      expect(vm.showBotStart, isFalse);
      await vm.loadLatestHistory();
      expect(vm.showBotStart, isTrue);
      vm.draft = 'unsent';
      expect(await vm.sendBotStart(), isFalse);
      expect(vm.draft, 'unsent');
      vm.draft = '';
      expect(await vm.sendBotStart(), isFalse);
      expect(vm.showBotStart, isTrue);
      final first = vm.sendBotStart();
      expect(await vm.sendBotStart(), isFalse);
      expect(await first, isTrue);
      expect(sends, 2);
    },
  );
  test('description only follows confirmed empty network history', () async {
    var fail = true;
    var response = <String, dynamic>{'@type': 'messages', 'messages': []};
    final vm = ChatViewModel(
      chatId: 8,
      title: 'bot',
      markReadOnOpen: false,
      conversationQuery: (request, client, timeout) async {
        if (fail)
          return {'@type': 'error', 'code': 403, 'message': 'Forbidden'};
        return response;
      },
    );
    vm.peerIsBot = true;
    vm.initialLoaded = true;
    vm.botDescription = const BotDescription(text: 'hello');
    expect(vm.showBotDescription, isFalse);
    await vm.loadLatestHistory();
    expect(vm.showBotDescription, isFalse);
    fail = false;
    await vm.loadLatestHistory();
    expect(vm.showBotDescription, isTrue);
    response = {
      '@type': 'messages',
      'messages': [
        {
          '@type': 'message',
          'id': 99,
          'chat_id': 8,
          'date': 1,
          'content': {
            '@type': 'messageText',
            'text': {'@type': 'formattedText', 'text': 'hello'},
          },
        },
      ],
    };
    await vm.loadLatestHistory();
    expect(vm.showBotDescription, isFalse);
    vm.dispose();
  });
  test(
    'bot profile uses About independently of chat introduction and user bio',
    () {
      final info = {
        'bio': {'text': 'user bio'},
        'bot_info': {
          'short_description': 'About @SageGuard',
          'description': 'Long introduction',
        },
      };
      expect(TDParse.profileAboutText(info, isBot: true), 'About @SageGuard');
      expect(TDParse.profileAboutText(info, isBot: false), 'user bio');
      expect(
        TDParse.profileAboutText({
          'bot_info': {'description': 'Long introduction'},
        }, isBot: true),
        isEmpty,
      );
    },
  );

  test('description picks target-sized photo and does not use profile bio', () {
    final data = BotDescription.fromJson({
      'description': 'hello',
      'short_description': 'bio',
      'photo': {
        'sizes': [
          {
            'width': 160,
            'height': 90,
            'photo': {'id': 1},
          },
          {
            'width': 640,
            'height': 360,
            'photo': {'id': 2},
          },
        ],
      },
    });
    expect(data.text, 'hello');
    expect(data.imageFor(320)?.id, 2);
    expect(data.imageFor(120)?.id, 1);
    expect(data.width / data.height, 640 / 360);
    expect(
      BotDescription.fromJson({'short_description': 'bio'}).isEmpty,
      isTrue,
    );
  });
  for (final menu in [true, false]) {
    testWidgets('command selection sends once; menu=$menu', (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      final vm = CommandModel();
      await tester.pumpWidget(
        ChangeNotifierProvider.value(
          value: theme,
          child: MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: ChatInputBar(vm: vm, onStartCall: (_) {}),
              ),
            ),
          ),
        ),
      );
      await tester.enterText(
        find.byType(TextField),
        menu ? 'keep this draft' : '/st',
      );
      if (menu) {
        await tester.tap(
          find.byWidgetPredicate(
            (w) => w is AppIcon && w.icon == HeroAppIcons.tableCells,
          ),
        );
      }
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 100));
      // Anchored overlays measure their newly mounted render box next frame.
      await tester.pump();
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        menu ? 'keep this draft' : '/st',
      );
      final panel = tester.widget<glass.GlassContainer>(
        find
            .ancestor(
              of: find.text('/start'),
              matching: find.byType(glass.GlassContainer),
            )
            .first,
      );
      expect(panel.settings!.backerColor!.a, greaterThanOrEqualTo(.95));
      expect(panel.settings!.glassColor.a, greaterThanOrEqualTo(.94));
      await tester.tap(find.text('/start'));
      await tester.pump();
      expect(vm.sent, ['/start']);
      vm.completion.complete();
      await tester.pump();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        menu ? 'keep this draft' : '',
      );
      await tester.pumpWidget(const SizedBox());
      vm.dispose();
      theme.dispose();
    });
  }
  testWidgets('long bot description remains readable at narrow width', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 320,
            child: BotDescriptionCard(
              description: BotDescription(
                text: List.filled(50, '机器人说明').join('\n'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(find.byType(SelectableText), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
