import 'package:flutter/material.dart';
import 'package:navo/chat/composer_enter_handling.dart';
import 'package:navo/chat/emoji_text_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_input_bar.dart';
import 'package:navo/chat/chat_view.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/chats/chat_list_perf.dart';
import 'conversation_chat_page_test.dart' show PageModel, conversationTestHost;
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class InputModel extends ChatViewModel {
  InputModel() : super(chatId: 1, title: 'Chat', markReadOnOpen: false);
  int writes = 0;
  @override
  void sendTyping() {}
  @override
  void setDraft(
    String value, {
    String? formattedText,
    List<Map<String, dynamic>> entities = const [],
  }) {
    writes++;
    super.setDraft(value, formattedText: formattedText, entities: entities);
  }
}

void main() {
  testWidgets(
    'continuous committed typing does not rebuild transcript or composer chrome',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vm = PageModel()..canSendMessages = true;
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          ChatView(chatId: 1, title: 'Chat', modelFactory: () => vm),
        ),
      );
      vm.deliver();
      await tester.pumpAndSettle();
      final field = find.descendant(
        of: find.byType(ChatInputBar),
        matching: find.byType(TextField),
      );
      await tester.tap(field);
      await tester.enterText(field, 'a');
      await tester.pumpAndSettle();
      final transcriptWork = (
        vm.openTrace.builds,
        vm.openTrace.layouts,
        vm.openTrace.paints,
      );
      final transcriptRevision = vm.transcriptListenable.value;
      final composerRevision = vm.composerListenable.value;
      final chromeRevision = vm.chromeListenable.value;
      final bubbles = tester
          .widgetList<MessageBubble>(find.byType(MessageBubble))
          .toList();
      expect(bubbles, isNotEmpty);
      final editor = tester.widget<TextField>(field);
      ChatListPerf.reset();
      for (var i = 2; i <= 21; i++) {
        final text = 'a' * i;
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: i),
          ),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      // Include the cursor blink and the link-preview debounce after typing.
      await tester.pump(const Duration(seconds: 1));
      expect(vm.draft, 'a' * 21);
      expect(vm.transcriptListenable.value, transcriptRevision);
      expect(vm.composerListenable.value, composerRevision);
      expect(vm.chromeListenable.value, chromeRevision);
      expect(
        (vm.openTrace.builds, vm.openTrace.layouts, vm.openTrace.paints),
        transcriptWork,
        reason:
            'single-line typing should not lay out or repaint the transcript',
      );
      expect(tester.widget<TextField>(field), same(editor));
      expect(
        tester.widgetList<MessageBubble>(find.byType(MessageBubble)).toList(),
        orderedEquals(bubbles),
      );
      expect(ChatListPerf.inputEvents['build'] ?? 0, 0);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'unrelated transcript and chrome updates preserve the editor without rebuilds',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vm = InputModel()..messageAutoDeleteTime = 60;
      await tester.pumpWidget(
        ChangeNotifierProvider(
          create: (_) => ThemeController(prefs),
          child: MaterialApp(
            home: Scaffold(
              body: ChatInputBar(vm: vm, onStartCall: (_) {}),
            ),
          ),
        ),
      );
      await tester.tap(find.byType(TextField));
      const composing = TextEditingValue(
        text: 'nihao',
        selection: TextSelection.collapsed(offset: 5),
        composing: TextRange(start: 0, end: 5),
      );
      tester.testTextInput.updateEditingValue(composing);
      await tester.pump();
      final field = tester.widget<TextField>(find.byType(TextField));
      final state = tester.state(find.byType(EditableText));
      vm.notifyTranscript();
      vm.onlineMemberCount++;
      vm.notifyChrome();
      await tester.pump();
      expect(
        identical(tester.widget<TextField>(find.byType(TextField)), field),
        isTrue,
      );
      expect(tester.state(find.byType(EditableText)), same(state));
      expect(field.controller!.value, composing);
      expect(field.focusNode!.hasFocus, isTrue);
      expect(
        vm.writes,
        0,
        reason: 'uncommitted pinyin must not be a remote draft',
      );
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '你好',
          selection: TextSelection.collapsed(offset: 2),
        ),
      );
      await tester.pump();
      expect(vm.draft, '你好');
      final writes = vm.writes;
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: '你好',
          selection: TextSelection.collapsed(offset: 0),
        ),
      );
      await tester.pump();
      expect(
        vm.writes,
        writes,
        reason: 'selection-only events must not save drafts',
      );
      final indicatorVisibility = tester
          .widget<ValueListenableBuilder<bool>>(
            find.byKey(const ValueKey('composer-auto-delete-indicator')),
          )
          .valueListenable;
      expect(indicatorVisibility.value, isFalse);
      var indicatorChanges = 0;
      void changed() => indicatorChanges++;
      indicatorVisibility.addListener(changed);
      final before = (
        vm.transcriptListenable.value,
        vm.chromeListenable.value,
        vm.composerListenable.value,
      );
      ChatListPerf.reset();
      for (var i = 1; i <= 20; i++) {
        final text = '你好' + 'a' * i;
        tester.testTextInput.updateEditingValue(
          TextEditingValue(
            text: text,
            selection: TextSelection.collapsed(offset: text.length),
          ),
        );
        await tester.pump(const Duration(milliseconds: 16));
      }
      expect(vm.writes, writes + 20);
      expect((
        vm.transcriptListenable.value,
        vm.chromeListenable.value,
        vm.composerListenable.value,
      ), before);
      expect(indicatorChanges, 0);
      expect(ChatListPerf.inputEvents['build'] ?? 0, 0);
      indicatorVisibility.removeListener(changed);
      await tester.pumpWidget(const SizedBox());
      vm.dispose();
      await tester.pump(const Duration(seconds: 1));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'full chat preserves composing across incoming message and read updates',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final vm = PageModel()..canSendMessages = true;
      await tester.pumpWidget(
        conversationTestHost(
          prefs,
          ChatView(chatId: 1, title: 'Chat', modelFactory: () => vm),
        ),
      );
      vm.deliver();
      await tester.pumpAndSettle();
      final finder = find.descendant(
        of: find.byType(ChatInputBar),
        matching: find.byType(TextField),
      );
      await tester.tap(finder);
      tester.testTextInput.updateEditingValue(
        const TextEditingValue(
          text: 'zhongwen',
          selection: TextSelection.collapsed(offset: 8),
          composing: TextRange(start: 0, end: 8),
        ),
      );
      await tester.pump();
      final before = tester.widget<TextField>(finder);
      final value = before.controller!.value;
      vm.applyConversationUpdateForTesting({
        '@type': 'updateNewMessage',
        'message': {
          '@type': 'message',
          'id': 41 << 20,
          'chat_id': 1,
          'date': 41,
          'sender_id': {'@type': 'messageSenderUser', 'user_id': 2},
          'content': {
            '@type': 'messageText',
            'text': {
              '@type': 'formattedText',
              'text': 'incoming',
              'entities': [],
            },
          },
        },
      });
      vm.notifyChrome();
      await tester.pump();
      await tester.pump();
      expect(tester.widget<TextField>(finder), same(before));
      expect(before.controller!.value, value);
      expect(before.focusNode!.hasFocus, isTrue);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
    variant: const TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.macOS,
      TargetPlatform.windows,
    }),
  );

  test('newline and send shortcuts preserve active composition', () {
    final controller = EmojiTextEditingController();
    const value = TextEditingValue(
      text: 'nihao',
      selection: TextSelection.collapsed(offset: 5),
      composing: TextRange(start: 0, end: 5),
    );
    controller.value = value;
    var sends = 0;
    insertNewlineAtSelection(controller);
    final actions = composerEnterActions(
      controller: controller,
      onSend: () => sends++,
    );
    (actions[SendComposerIntent]! as Action<SendComposerIntent>).invoke(
      const SendComposerIntent(),
    );
    expect(controller.value, value);
    expect(sends, 0);
    controller.value = value.copyWith(composing: TextRange.empty);
    (actions[SendComposerIntent]! as Action<SendComposerIntent>).invoke(
      const SendComposerIntent(),
    );
    expect(sends, 1);
    controller.dispose();
  });
}
