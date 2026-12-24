import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_input_bar.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/tdlib/td_read_cache.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _chatId = 321;
const _first = 10 << 20;
const _second = 11 << 20;
const _topic = 8 << 20;
const _otherTopic = 9 << 20;

Map<String, dynamic> _prompt(
  int id, {
  bool personal = true,
  bool outgoing = false,
  int? topic,
}) => {
  '@type': 'message',
  'id': id,
  'chat_id': _chatId,
  'date': 100,
  'is_outgoing': outgoing,
  'sender_id': {'@type': 'messageSenderUser', 'user_id': 42},
  if (topic != null)
    'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': topic},
  'reply_markup': {
    '@type': 'replyMarkupForceReply',
    'is_personal': personal,
    'input_field_placeholder': 'Explain your appeal',
  },
  'content': {
    '@type': 'messageText',
    'text': {'@type': 'formattedText', 'text': 'Reply to this prompt'},
  },
};

Map<String, dynamic> _markupUpdate(Map<String, dynamic>? message) => {
  '@type': 'updateChatReplyMarkup',
  'chat_id': _chatId,
  'reply_markup_message': message,
};

ChatViewModel _model({int? topic}) => ChatViewModel(
  chatId: _chatId,
  title: 'Appeal bot',
  markReadOnOpen: false,
  messageThreadId: topic,
  conversationQuery: (_, _, _) async => {'@type': 'ok'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'active force reply supplies a real outgoing reply without changing draft',
    () {
      final vm = _model();
      addTearDown(vm.dispose);
      vm.setDraft('unsent');
      vm.applyConversationUpdateForTesting(_markupUpdate(_prompt(_first)));
      expect(vm.replyTo, isNull);
      expect(vm.composerReplyTo?.id, _first);
      expect(vm.inputPlaceholder, 'Explain your appeal');
      expect(vm.draft, 'unsent');
      final sent = vm.buildOutgoingForTesting({'@type': 'sendMessage'});
      expect(sent['reply_to'], {
        '@type': 'inputMessageReplyToMessage',
        'message_id': _first,
      });
      expect(vm.composerReplyTo, isNull);
      vm.applyConversationUpdateForTesting(_markupUpdate(_prompt(_first)));
      expect(vm.composerReplyTo, isNull);
      vm.applyConversationUpdateForTesting(_markupUpdate(_prompt(_second)));
      expect(vm.composerReplyTo?.id, _second);
    },
  );

  test('only the active history markup can restore a prompt on reopen', () {
    final vm = _model();
    addTearDown(vm.dispose);
    final history = {
      'messages': [_prompt(_first), _prompt(_second)],
    };
    vm.mergeHistoryPageForTesting(history);
    expect(vm.composerReplyTo, isNull);
    vm.applyChatHeaderForTesting({'reply_markup_message_id': _first});
    expect(vm.composerReplyTo?.id, _first);
    vm.setReply(null);
    vm.applyChatHeaderForTesting({'reply_markup_message_id': _first});
    expect(vm.composerReplyTo, isNull);
    vm.applyChatHeaderForTesting({'reply_markup_message_id': _second});
    expect(vm.composerReplyTo?.id, _second);
    vm.applyConversationUpdateForTesting(_markupUpdate(null));
    vm.mergeHistoryPageForTesting(history);
    expect(vm.composerReplyTo, isNull);
  });

  test(
    'history arriving after the chat header resolves its current prompt',
    () {
      final vm = _model();
      addTearDown(vm.dispose);
      vm.applyChatHeaderForTesting({'reply_markup_message_id': _second});
      expect(vm.composerReplyTo, isNull);
      vm.mergeHistoryPageForTesting({
        'messages': [_prompt(_first), _prompt(_second)],
      });
      expect(vm.composerReplyTo?.id, _second);
      vm.applyConversationUpdateForTesting({
        '@type': 'updateDeleteMessages',
        'chat_id': _chatId,
        'message_ids': [_second],
      });
      expect(vm.composerReplyTo, isNull);
    },
  );

  test(
    'other recipients, outgoing prompts and different topics are ignored',
    () {
      final vm = _model(topic: _topic);
      addTearDown(vm.dispose);
      for (final message in [
        _prompt(_first, personal: false, topic: _topic),
        _prompt(_first, outgoing: true, topic: _topic),
        _prompt(_first, topic: _otherTopic),
        _prompt(_first),
      ]) {
        vm.applyConversationUpdateForTesting(_markupUpdate(message));
        expect(vm.composerReplyTo, isNull);
      }
      vm.applyConversationUpdateForTesting(
        _markupUpdate(_prompt(_first, topic: _topic)),
      );
      expect(vm.composerReplyTo?.id, _first);
      vm.applyConversationUpdateForTesting({
        '@type': 'updateMessageReplyMarkup',
        'chat_id': _chatId,
        'message_id': _first,
        'reply_markup': null,
      });
      expect(vm.composerReplyTo, isNull);
    },
  );

  test('explicit replies and editing take precedence over a bot prompt', () {
    final vm = _model();
    addTearDown(vm.dispose);
    final manual = ChatMessage(
      id: 3,
      isOutgoing: false,
      text: 'manual',
      date: 1,
    );
    vm.setReply(manual);
    vm.applyConversationUpdateForTesting(_markupUpdate(_prompt(_first)));
    expect(vm.composerReplyTo, same(manual));
    expect(vm.inputPlaceholder, isNot('Explain your appeal'));
    vm.setEdit(manual);
    expect(vm.composerReplyTo, isNull);
    vm.setEdit(null);
    expect(vm.composerReplyTo?.id, _first);
  });

  test(
    'TDLib reply markup events update the cached active id, including clears',
    () async {
      final cache = TdReadCache();
      const request = {'@type': 'getChat', 'chat_id': _chatId};
      await cache.read(
        1,
        request,
        () async => {
          '@type': 'chat',
          'id': _chatId,
          'reply_markup_message_id': 0,
        },
      );
      cache.ingest(1, _markupUpdate(_prompt(_first)));
      expect(cache.cached(1, request)?['reply_markup_message_id'], _first);
      cache.ingest(1, _markupUpdate(null));
      expect(cache.cached(1, request)?['reply_markup_message_id'], 0);
    },
  );

  testWidgets(
    'force reply opens a dismissible composer banner and placeholder',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final theme = ThemeController(await SharedPreferences.getInstance());
      final vm = _model();
      addTearDown(theme.dispose);
      addTearDown(vm.dispose);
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
      final input = find.byType(TextField);
      final controller = tester.widget<TextField>(input).controller!;
      vm.applyConversationUpdateForTesting(_markupUpdate(_prompt(_first)));
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(input).decoration?.hintText,
        'Explain your appeal',
      );
      expect(find.textContaining('Reply to this prompt'), findsOneWidget);
      expect(tester.widget<TextField>(input).controller, same(controller));
      await tester.enterText(input, 'unsent appeal');
      await tester.tap(find.byTooltip('Cancel'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Reply to this prompt'), findsNothing);
      expect(vm.composerReplyTo, isNull);
      expect(controller.text, 'unsent appeal');
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );
}
