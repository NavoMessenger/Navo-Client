import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_input_bar.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/draft_session_store.dart';
import 'package:navo/chat/force_reply_dismissals.dart';
import 'package:navo/tdlib/td_client.dart';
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

ChatViewModel _model({
  int? topic,
  SharedPreferences? prefs,
  String account = '101',
}) => ChatViewModel(
  accountId: account,
  forceReplyDismissals: prefs == null ? null : ForceReplyDismissals(prefs),
  chatId: _chatId,
  title: 'Appeal bot',
  markReadOnOpen: false,
  messageThreadId: topic,
  conversationQuery: (_, _, _) async => {'@type': 'ok'},
);

Map<String, dynamic> _keyboard(
  int id, {
  bool personal = true,
  bool force = false,
  int? topic,
}) => {
  ..._prompt(id, topic: topic),
  'reply_markup': {
    '@type': 'replyMarkupShowKeyboard',
    'is_personal': personal,
    'one_time': true,
    'force_reply': force,
    'input_field_placeholder': 'Choose one',
    'rows': [
      [
        {
          'text': 'Yes',
          'type': {'@type': 'keyboardButtonTypeText'},
        },
      ],
    ],
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    DraftSessionStore.forScope(
      TdClient.shared.requestClientId,
      'chat',
    ).clear(_chatId, 0);
  });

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

  test(
    'dismissal survives a fresh model, cached history and live replay',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final first = _model(prefs: prefs);
      first.applyConversationUpdateForTesting(_markupUpdate(_prompt(_first)));
      expect(first.composerReplyTo?.id, _first);
      first.setReply(null);
      expect(
        ForceReplyDismissals(prefs).contains(101, _chatId, 0, _first),
        isTrue,
      );
      first.mirrorDraftForLeave();
      first.dispose();

      final reopened = _model(prefs: prefs);
      addTearDown(reopened.dispose);
      reopened.applyChatHeaderForTesting({'reply_markup_message_id': _first});
      reopened.mergeHistoryPageForTesting({
        'messages': [_prompt(_first)],
      });
      expect(reopened.replyTo, isNull);
      expect(reopened.composerReplyTo, isNull);
      await prefs.reload();
      reopened.applyConversationUpdateForTesting(
        _markupUpdate(_prompt(_first)),
      );
      expect(reopened.composerReplyTo, isNull);
      expect(
        reopened.buildOutgoingForTesting({'@type': 'sendMessage'})['reply_to'],
        isNull,
      );
      reopened.applyConversationUpdateForTesting(
        _markupUpdate(_prompt(_second)),
      );
      expect(reopened.composerReplyTo?.id, _second);

      final other = _model(prefs: prefs, account: '102');
      addTearDown(other.dispose);
      other.applyConversationUpdateForTesting(_markupUpdate(_prompt(_first)));
      expect(other.composerReplyTo?.id, _first);
      final store = ForceReplyDismissals(prefs);
      expect(store.contains(101, _chatId, 0, _first), isTrue);
      expect(store.contains(101, _chatId + 1, 0, _first), isFalse);
      expect(store.contains(101, _chatId, _topic, _first), isFalse);
    },
  );

  test('late draft hydration cannot reopen a cancelled reply', () async {
    final message = Completer<Map<String, dynamic>>();
    final vm = ChatViewModel(
      chatId: _chatId,
      title: 'Bot',
      markReadOnOpen: false,
      conversationQuery: (_, _, _) => message.future,
    );
    addTearDown(vm.dispose);
    vm.applyConversationUpdateForTesting(_markupUpdate(_prompt(_first)));
    vm.applyRemoteDraftForTesting(
      TDParse.draftMessagePayload(text: 'keep', replyMessageId: _first),
    );
    expect(vm.replyTo?.id, _first);
    vm.setReply(null);
    message.complete(_prompt(_first));
    await Future<void>.delayed(Duration.zero);
    expect(vm.composerReplyTo, isNull);
    expect(vm.draft, 'keep');
  });

  test(
    'only current keyboard survives history merges and live removal wins',
    () {
      final vm = _model();
      addTearDown(vm.dispose);
      final history = {
        'messages': [_keyboard(_first), _keyboard(_second)],
      };
      vm.mergeHistoryPageForTesting(history);
      expect(vm.activeReplyKeyboard, isNull);
      vm.applyChatHeaderForTesting({'reply_markup_message_id': _first});
      expect(vm.keyboardMessageId, _first);
      expect(vm.inputPlaceholder, 'Choose one');
      vm.applyConversationUpdateForTesting(_markupUpdate(null));
      vm.mergeHistoryPageForTesting(history);
      expect(vm.activeReplyKeyboard, isNull);
      expect(vm.inputPlaceholder, isNot('Choose one'));
      vm.applyConversationUpdateForTesting(_markupUpdate(_keyboard(_second)));
      expect(vm.keyboardMessageId, _second);
      vm.sendKeyboardButtonText('Yes');
      vm.mergeHistoryPageForTesting(history);
      vm.applyConversationUpdateForTesting(_markupUpdate(_keyboard(_second)));
      expect(vm.activeReplyKeyboard, isNull);
      expect(vm.keyboardMessageId, isNull);
    },
  );

  test('keyboard respects recipient and topic, edits and forced replies', () {
    final vm = _model(topic: _topic);
    addTearDown(vm.dispose);
    for (final keyboard in [
      _keyboard(_first, personal: false, topic: _topic),
      _keyboard(_first, topic: _otherTopic),
    ]) {
      vm.applyConversationUpdateForTesting(_markupUpdate(keyboard));
      expect(vm.activeReplyKeyboard, isNull);
    }
    vm.applyConversationUpdateForTesting(
      _markupUpdate(_keyboard(_first, topic: _topic)),
    );
    expect(vm.keyboardMessageId, _first);
    vm.applyConversationUpdateForTesting({
      '@type': 'updateMessageReplyMarkup',
      'chat_id': _chatId,
      'message_id': _first,
      'reply_markup': _keyboard(_first, force: true)['reply_markup'],
    });
    expect(vm.isForceReplyActive, isTrue);
    expect(vm.activeReplyKeyboard?.rows.single.single.text, 'Yes');
    expect(
      vm.buildOutgoingForTesting({'@type': 'sendMessage'})['reply_to'],
      containsPair('message_id', _first),
    );
    expect(vm.activeReplyKeyboard, isNull);
    vm.applyConversationUpdateForTesting(
      _markupUpdate({
        ..._prompt(_second, topic: _topic),
        'reply_markup': {
          '@type': 'replyMarkupInlineKeyboard',
          'force_reply': true,
          'rows': [],
        },
      }),
    );
    expect(vm.composerReplyTo?.id, _second);
    vm.setReply(null);
    expect(vm.composerReplyTo, isNull);
  });

  test(
    'bot block changes restore allowed input without overriding restrictions',
    () {
      final vm = _model()..peerIsBot = true;
      addTearDown(vm.dispose);
      void block(bool value) => vm.applyConversationUpdateForTesting({
        '@type': 'updateChatBlockList',
        'chat_id': _chatId,
        'block_list': value ? {'@type': 'blockListMain'} : null,
      });
      block(true);
      expect(vm.canSendBasicMessages, isFalse);
      block(false);
      expect(vm.canSendBasicMessages, isTrue);
      block(true);
      vm.isPeerRestricted = true;
      block(false);
      expect(vm.canSendBasicMessages, isFalse);
    },
  );

  test('removing bot info clears stale menu, commands and introduction', () {
    final vm = _model()
      ..peerUserId = 42
      ..peerIsBot = true;
    addTearDown(vm.dispose);
    void update(Map<String, dynamic> full) =>
        vm.applyConversationUpdateForTesting({
          '@type': 'updateUserFullInfo',
          'user_id': 42,
          'user_full_info': full,
        });
    update({
      'bot_info': {
        'description': 'Example',
        'menu_button': {
          '@type': 'botMenuButton',
          'text': 'Open',
          'url': 'https://example.org',
        },
        'commands': [
          {'command': 'help', 'description': 'Help'},
        ],
      },
    });
    expect(vm.botMenu?.isWebApp, isTrue);
    expect(vm.botCommands, hasLength(1));
    expect(vm.botDescription, isNotNull);
    update({});
    expect(vm.botMenu, isNull);
    expect(vm.botCommands, isEmpty);
    expect(vm.botDescription, isNull);
  });

  testWidgets(
    'force reply opens a dismissible composer banner and placeholder',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      final vm = _model(prefs: prefs);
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
      final next = _model(prefs: prefs);
      addTearDown(next.dispose);
      next.applyConversationUpdateForTesting(_markupUpdate(_prompt(_first)));
      expect(next.composerReplyTo, isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    },
  );
}
