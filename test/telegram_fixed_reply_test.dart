import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ai/completions_client.dart';
import 'package:navo/ai/telegram/rules.dart';
import 'package:navo/ai/smart_reply/knowledge_base_store.dart';
import 'package:navo/ai/smart_reply/smart_reply_controller.dart';
import 'package:navo/auth/local_account_scope.dart';
import 'package:navo/summary/summary_controller.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/ai/telegram/preferences.dart';
import 'package:navo/ai/telegram/reply_editor.dart';
import 'package:navo/ai/telegram/settings.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'release_account_safety_test.dart' show ReplyRuntime;

class _Runtime extends ReplyRuntime {
  final recent = <int, Map<String, dynamic>>{};
  bool group = false, bot = false, deleted = false;
  bool copyable = true, protected = false;
  void receive(
    int id, {
    bool outgoing = false,
    bool mention = false,
    int? mentionId,
    String? username,
    int? replyTo,
    int? topic,
    int age = 0,
    double? autoDelete,
    bool viewOnce = false,
    int chat = 42,
  }) {
    final m = <String, dynamic>{
      '@type': 'message',
      'chat_id': chat,
      if (autoDelete != null) 'auto_delete_in': autoDelete,
      if (viewOnce)
        'self_destruct_type': {'@type': 'messageSelfDestructTypeImmediately'},
      'id': id,
      'date': DateTime.now().millisecondsSinceEpoch ~/ 1000 - age,
      'is_outgoing': outgoing,
      if (replyTo != null)
        'reply_to': {
          '@type': 'messageReplyToMessage',
          'message_id': replyTo,
          'chat_id': chat,
        },
      if (topic != null)
        'topic_id': {'@type': 'messageTopicForum', 'forum_topic_id': topic},
      'sender_id': {
        '@type': 'messageSenderUser',
        'user_id': outgoing ? 900 : 99,
      },
      'content': {
        '@type': 'messageText',
        'text': {
          '@type': 'formattedText',
          'text': username == null ? 'hello' : '👀 @$username hello',
          'entities': [
            if (username != null)
              {
                '@type': 'textEntity',
                'offset': 3,
                'length': username.length + 1,
                'type': {'@type': 'textEntityTypeMention'},
              },
            if (mention || mentionId != null)
              {
                '@type': 'textEntity',
                'offset': 0,
                'length': 5,
                'type': {
                  '@type': 'textEntityTypeMentionName',
                  'user_id': mentionId ?? 900,
                },
              },
          ],
        },
      },
    };
    recent[id] = m;
    events.add(
      TdScopedUpdate(
        slot: slot,
        clientId: clientId,
        update: {'@type': 'updateNewMessage', 'message': m},
      ),
    );
  }

  @override
  Future<Map<String, dynamic>> query(
    Map<String, dynamic> request,
    int clientId,
  ) async {
    if (request['@type'] == 'getMessageProperties')
      return {'@type': 'messageProperties', 'can_be_copied': copyable};
    if (request['@type'] == 'getMessage')
      return deleted ? {'@type': 'error'} : recent[request['message_id']]!;
    if (group && request['@type'] == 'getMe') {
      return {
        '@type': 'user',
        'id': 900,
        'usernames': {
          'active_usernames': ['navo_me', 'alias_test'],
        },
      };
    }
    if (group && request['@type'] == 'getChat')
      return {
        '@type': 'chat',
        'id': request['chat_id'],
        'has_protected_content': protected,
        'type': {'@type': 'chatTypeSupergroup', 'is_channel': false},
      };
    if (bot && request['@type'] == 'getUser')
      return {
        '@type': 'user',
        'id': 99,
        'type': {'@type': 'userTypeBot'},
      };
    return super.query(request, clientId);
  }

  List<Map<String, dynamic>> get sent => requests
      .map((r) => r.request)
      .where((r) => r['@type'] == 'sendMessage')
      .toList();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SummaryController s;
  late SmartReplyController smart;
  late _Runtime runtime;
  late List<String> ops;
  int generation = 1;
  int modelCalls = 0;
  int expectedCalls = 0;
  final validations = <bool>[];
  String? deny;
  bool withdrawDuringGeneration = false;
  VoidCallback? duringGeneration;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final scope = LocalAccountScope.forTesting(prefs, 0);
    s = SummaryController(prefs, scope: scope, integrated: true);
    final kb = KnowledgeBaseStore(prefs);
    runtime = _Runtime();
    generation = 1;
    modelCalls = 0;
    expectedCalls = 0;
    validations.clear();
    deny = null;
    withdrawDuringGeneration = false;
    duringGeneration = null;
    ops = [];
    smart = SmartReplyController(
      prefs: prefs,
      summary: s,
      scope: scope,
      runtime: runtime,
      knowledgeBase: kb,
      coordinate: (action, {chat, topic, message, purpose, version}) async {
        ops.add('$action/$purpose/$version');
        if (deny == action) throw StateError('stopped');
        if (action == 'send' && version != generation)
          throw StateError('stale');
        return {'ok': true, 'version': generation};
      },
      replyGenerator: (text, history) async {
        duringGeneration?.call();
        if (withdrawDuringGeneration) generation++;
        validations.add(history.isEmpty && text == 'hello');
        modelCalls++;
        return 'generated';
      },
    );
    await s.telegram.setDevice(1);
    await smart.setBehavior(42, SmartReplyBehavior.fixed, fixed: 'later');
    addTearDown(() async {
      smart.dispose();
      kb.dispose();
      s.dispose();
      scope.dispose();
      await runtime.close();
      expect(validations, everyElement(isTrue));
      expect(modelCalls, expectedCalls);
      expect(
        runtime.requests.where((q) => q.request['@type'] == 'getChatHistory'),
        isEmpty,
      );
    });
  });
  Future<void> tick(WidgetTester t) => t.pump(const Duration(seconds: 1));
  Future<void> enableAI(SmartReplyBehavior mode) async {
    await s.telegram.select(const TaskModel('p', 'id', 'label', 'account'));
    s.enabled = true;
    await smart.setBehavior(42, mode);
    smart.start();
  }

  testWidgets(
    'automatic replies only use the execution device for coordination',
    (t) async {
      await enableAI(SmartReplyBehavior.auto);
      expectedCalls = 1;
      runtime.receive(501);
      await tick(t);
      expect(ops, ['claim/chat_reply/1', 'send/chat_reply/1']);
      expect(
        runtime.sent.single['input_message_content']['text']['text'],
        'generated',
      );
    },
  );
  testWidgets('switching device during generation stops delivery', (t) async {
    await enableAI(SmartReplyBehavior.auto);
    expectedCalls = 1;
    withdrawDuringGeneration = true;
    runtime.receive(502);
    await tick(t);
    expect(ops.last, 'send/chat_reply/1');
    expect(runtime.sent, isEmpty);
  });
  testWidgets('failed claim cannot touch a model', (t) async {
    await enableAI(SmartReplyBehavior.auto);
    deny = 'claim';
    runtime.receive(503);
    await tick(t);
    expect(ops, ['claim/chat_reply/1']);
    expect(runtime.sent, isEmpty);
    expect(smart.issueFor(42), 'device');
    await smart.setBehavior(42, SmartReplyBehavior.off);
    expect(smart.issueFor(42), isNull);
  });
  testWidgets(
    'suggestions need no server, do not send and reject a deleted original',
    (t) async {
      await s.telegram.setDevice(null);
      await enableAI(SmartReplyBehavior.suggest);
      expectedCalls = 1;
      runtime.receive(504);
      await tick(t);
      final suggestion = smart.suggestionsFor(42).single;
      expect(suggestion.replyText, 'generated');
      expect(runtime.sent, isEmpty);
      expect(ops, isEmpty);
      final target = TDParse.message(runtime.recent[504]!)!;
      expect(await smart.suggestionCurrent(suggestion, target), isTrue);
      runtime.deleted = true;
      expect(await smart.suggestionCurrent(suggestion, target), isFalse);
      smart.dismissSuggestion(suggestion);
      expect(smart.suggestionsFor(42), isEmpty);
      expect(ops, isEmpty);
    },
  );
  testWidgets(
    'ordinary seven-day auto-delete supports a suggestion and no delivery',
    (t) async {
      await enableAI(SmartReplyBehavior.suggest);
      expectedCalls = 1;
      final phases = <String?>[];
      smart.addListener(() => phases.add(smart.issueFor(42)));
      runtime.receive(551, autoDelete: 604800);
      await tick(t);
      expect(phases, containsAllInOrder(['checking', 'generating', null]));
      final row = smart.suggestionsFor(42).single;
      final raw = runtime.recent[551]!..['auto_delete_in'] = 604768.5;
      expect(await smart.suggestionCurrent(row, TDParse.message(raw)!), isTrue);
      runtime.copyable = false;
      expect(
        await smart.suggestionCurrent(row, TDParse.message(raw)!),
        isFalse,
      );
      smart.dismissSuggestion(row);
      expect(runtime.sent, isEmpty);
      expect(ops, isEmpty);
    },
  );
  testWidgets(
    'seven-day auto-delete accepts an automatic reply and ignores replay',
    (t) async {
      await enableAI(SmartReplyBehavior.auto);
      expectedCalls = 1;
      runtime.receive(552, autoDelete: 604799.25);
      await tick(t);
      runtime.receive(552, autoDelete: 604798.25);
      await tick(t);
      expect(runtime.sent.single['reply_to']['message_id'], 552);
      expect(ops, ['claim/chat_reply/1', 'send/chat_reply/1']);
    },
  );
  testWidgets(
    'auto-delete cannot override self-destruct, imminent expiry or copy restrictions',
    (t) async {
      await enableAI(SmartReplyBehavior.suggest);
      runtime.receive(553, autoDelete: 604800, viewOnce: true);
      await tick(t);
      expect(smart.issueFor(42), 'excluded');
      runtime.receive(554, autoDelete: 1.4);
      await tick(t);
      expect(smart.issueFor(42), 'excluded');
      runtime.copyable = false;
      runtime.receive(555, autoDelete: 604799);
      await tick(t);
      expect(smart.issueFor(42), 'source');
      expect(smart.suggestionsFor(42), isEmpty);
      expect(runtime.sent, isEmpty);
    },
  );

  testWidgets('a suggestion disappears when its source expires', (t) async {
    await enableAI(SmartReplyBehavior.suggest);
    expectedCalls = 1;
    runtime.receive(505, age: 90);
    await tick(t);
    expect(smart.suggestionsFor(42), hasLength(1));
    await t.pump(const Duration(seconds: 31));
    expect(smart.suggestionsFor(42), isEmpty);
    expect(ops, isEmpty);
    expect(runtime.sent, isEmpty);
  });

  testWidgets('old scoped rules never grow into a broader automatic send', (
    t,
  ) async {
    await enableAI(SmartReplyBehavior.auto);
    await s.telegram.write({
      'replyRevisions': {'42': 'old'},
    });
    expect(smart.behaviorFor(42), SmartReplyBehavior.off);
    runtime.receive(506);
    await tick(t);
    expect(ops, isEmpty);
    expect(runtime.sent, isEmpty);
    await smart.setBehavior(42, SmartReplyBehavior.suggest);
    expect(s.telegram.values['replyRevisions'], isNull);
    expect(smart.behaviorFor(42), SmartReplyBehavior.suggest);
  });
  testWidgets('fixed replies work without model, group grant or chat history', (
    t,
  ) async {
    smart.start();
    expect(s.isConfigured, isFalse);
    runtime.receive(1);
    runtime.receive(2);
    await tick(t);
    expect(ops, ['claim/fixed/1', 'send/fixed/1']);
    final sent = runtime.sent.single;
    expect(sent['reply_to']['message_id'], 2);
    expect(sent['input_message_content']['text']['text'], 'later');
    runtime.receive(3);
    await tick(t);
    expect(runtime.sent.length, 1);
    await smart.setBehavior(42, SmartReplyBehavior.off);
    expect(smart.fixedText(42), isEmpty);
  });
  testWidgets(
    'ignores old, other, bot, deleted, disabled and interrupted messages',
    (t) async {
      smart.start();
      runtime.receive(10, age: 200);
      runtime.receive(11, chat: 90);
      await tick(t);
      runtime.bot = true;
      runtime.receive(12);
      await tick(t);
      runtime.bot = false;
      runtime.deleted = true;
      runtime.receive(13);
      await tick(t);
      runtime.deleted = false;
      runtime.receive(14);
      runtime.receive(15, outgoing: true);
      await tick(t);
      s.aiRequestsPaused = true;
      runtime.receive(16);
      await tick(t);
      s.aiRequestsPaused = false;
      generation = 2;
      runtime.receive(17);
      await tick(t);
      runtime.receive(18);
      runtime.switchAccount(1, 12);
      await tick(t);
      expect(runtime.sent, isEmpty);
      expect(ops.where((e) => e.startsWith('send')), isEmpty);
    },
  );
  testWidgets(
    'rule deletion and device change cancel delayed work and erase saved replies',
    (t) async {
      smart.start();
      runtime.receive(29);
      await smart.setBehavior(42, SmartReplyBehavior.off);
      await tick(t);
      expect(ops, isEmpty);
      await smart.setBehavior(42, SmartReplyBehavior.fixed, fixed: 'away');
      runtime.receive(30);
      await s.telegram.setDevice(null);
      await tick(t);
      expect(smart.fixedText(42), isEmpty);
      expect(smart.behaviorFor(42), SmartReplyBehavior.off);
      expect(runtime.sent, isEmpty);
      expect(ops, isEmpty);
    },
  );
  test(
    'changing the AI provider preserves fixed text and removes funded automation',
    () async {
      await s.telegram.select(const TaskModel('p', 'id', 'provider', 'a'));
      await smart.setBehavior(
        66,
        SmartReplyBehavior.suggest,
        documents: {'private'},
      );
      await s.telegram.select(const TaskModel('p', 'id', 'provider', 'b'));
      expect(s.telegram.automation, isFalse);
      expect(smart.behaviorFor(42), SmartReplyBehavior.fixed);
      expect(smart.fixedText(42), 'later');
      expect(smart.behaviorFor(66), SmartReplyBehavior.off);
      expect(smart.documentsFor(66), isEmpty);
      await expectLater(
        smart.setBehavior(42, SmartReplyBehavior.fixed, fixed: 'password'),
        throwsArgumentError,
      );
      expect(smart.fixedText(42), 'later');
    },
  );
  testWidgets(
    'group auto reply handles an immediate answer after my own post',
    (t) async {
      runtime.group = true;
      await enableAI(SmartReplyBehavior.auto);
      await smart.setBehavior(-42, SmartReplyBehavior.auto);
      expectedCalls = 1;
      runtime.receive(73, chat: -42, outgoing: true);
      runtime.receive(74, chat: -42, replyTo: 73);
      await tick(t);
      expect(runtime.sent.single['reply_to']['message_id'], 74);
      expect(ops, ['claim/chat_reply/1', 'send/chat_reply/1']);
      runtime.receive(75, chat: -42, mention: true);
      await tick(t);
      expect(runtime.sent, hasLength(1));
      expect(smart.issueFor(-42), 'cooldown');
    },
  );
  testWidgets(
    'group other mentions and quotes cannot overwrite an actual mention',
    (t) async {
      runtime.group = true;
      await smart.setBehavior(-42, SmartReplyBehavior.fixed, fixed: 'later');
      smart.start();
      runtime.receive(60, chat: -42);
      runtime.receive(61, chat: -42, username: 'Alias_TEST');
      runtime.receive(62, chat: -42, mentionId: 777);
      runtime.receive(63, chat: -42, replyTo: 60);
      await tick(t);
      expect(runtime.sent.single['reply_to']['message_id'], 61);
    },
  );
  testWidgets(
    'group outgoing cancels only its topic and cooldown is per topic',
    (t) async {
      runtime.group = true;
      await smart.setBehavior(-42, SmartReplyBehavior.fixed, fixed: 'later');
      smart.start();
      runtime.receive(90, chat: -42, topic: 1, mention: true);
      runtime.receive(91, chat: -42, topic: 2, mention: true);
      runtime.receive(92, chat: -42, topic: 2, outgoing: true);
      await tick(t);
      expect(runtime.sent.single['reply_to']['message_id'], 90);
      runtime.receive(93, chat: -42, topic: 2, replyTo: 92);
      runtime.receive(94, chat: -42, topic: 1, mention: true);
      await tick(t);
      expect(runtime.sent.map((r) => r['reply_to']['message_id']), [90, 93]);
    },
  );
  testWidgets(
    'group suggestions survive unrelated topics and ordinary messages',
    (t) async {
      runtime.group = true;
      await enableAI(SmartReplyBehavior.suggest);
      await smart.setBehavior(-42, SmartReplyBehavior.suggest);
      expectedCalls = 1;
      runtime.receive(97, chat: -42, topic: 1, mention: true);
      runtime.receive(98, chat: -42, topic: 1, mentionId: 777);
      await tick(t);
      runtime.receive(99, chat: -42, topic: 2, outgoing: true);
      expect(smart.suggestionsFor(-42).single.replyToMessageId, 97);
      smart.clearSuggestions(-42);
      expect(runtime.sent, isEmpty);
      expect(ops, isEmpty);
    },
  );
  testWidgets(
    'group model failure is visible and dismissible without sending',
    (t) async {
      runtime.group = true;
      await enableAI(SmartReplyBehavior.suggest);
      await smart.setBehavior(-42, SmartReplyBehavior.suggest);
      final waiting = smartReplyNotice(smart, -42);
      expect(waiting, isNotNull);
      duringGeneration = () => throw AiCompletionsException('timeout');
      runtime.receive(109, chat: -42, mention: true);
      await tick(t);
      expect(smart.issueFor(-42), 'timeout');
      expect(smartReplyNotice(smart, -42), isNot(waiting));
      expect(runtime.sent, isEmpty);
      expect(ops, isEmpty);
      smart.dismissIssue(-42);
      expect(smartReplyNotice(smart, -42), waiting);
    },
  );

  testWidgets(
    'explicit model repair resumes suggestions but never auto-sends or shares old documents',
    (t) async {
      runtime.group = true;
      await enableAI(SmartReplyBehavior.suggest);
      await smart.setBehavior(
        -42,
        SmartReplyBehavior.suggest,
        documents: {'doc'},
      );
      await smart.setBehavior(-43, SmartReplyBehavior.suggest);
      await smart.setBehavior(-44, SmartReplyBehavior.auto, documents: {'doc'});
      await smart.setBehavior(-45, SmartReplyBehavior.fixed, fixed: 'away');
      duringGeneration = () => throw AiCompletionsException('model_not_found');
      runtime.receive(200, chat: -42, mention: true);
      await tick(t);
      expect(replyNeedsModel(smart.issueFor(-42)), isTrue);
      expect(ops, isEmpty);
      const replacement = TaskModel('p', 'new', 'label', 'new-session');
      await s.telegram.repairReplyModel(replacement);
      expect(s.telegram.defaultModel!.matches(replacement), isTrue);
      expect(smart.issueFor(-42), isNull);
      expect(smart.behaviorFor(-42), SmartReplyBehavior.suggest);
      expect(smart.behaviorFor(-43), SmartReplyBehavior.suggest);
      expect(smart.behaviorFor(-44), SmartReplyBehavior.off);
      expect(smart.behaviorFor(-45), SmartReplyBehavior.fixed);
      expect(smart.fixedText(-45), 'away');
      expect(smart.documentsFor(-42), isEmpty);
      expect(smart.documentsFor(-44), isEmpty);
      expect(runtime.sent, isEmpty);
      duringGeneration = null;
      expectedCalls = 1;
      runtime.receive(201, chat: -42, mention: true);
      runtime.receive(202, chat: -44, mention: true);
      await tick(t);
      expect(smart.suggestionsFor(-42).single.replyToMessageId, 201);
      expect(runtime.sent, isEmpty);
      expect(ops, isEmpty);
      smart.clearSuggestions(-42);
    },
  );

  test(
    'repair of a reply override keeps the default and same-account documents',
    () async {
      await enableAI(SmartReplyBehavior.suggest);
      final original = s.telegram.defaultModel!;
      await s.telegram.select(
        const TaskModel('p', 'old', 'label', 'account'),
        task: TelegramTask.reply,
      );
      await smart.setBehavior(
        -42,
        SmartReplyBehavior.suggest,
        documents: {'doc'},
      );
      const replacement = TaskModel('p', 'new', 'label', 'account');
      await s.telegram.repairReplyModel(replacement);
      expect(s.telegram.defaultModel!.matches(original), isTrue);
      expect(
        s.telegram.model(TelegramTask.reply)!.matches(replacement),
        isTrue,
      );
      expect(smart.documentsFor(-42), {'doc'});
      expect(smart.behaviorFor(-42), SmartReplyBehavior.suggest);
    },
  );

  testWidgets('group reports content protection without calling the model', (
    t,
  ) async {
    runtime.group = true;
    runtime.protected = true;
    await enableAI(SmartReplyBehavior.suggest);
    await smart.setBehavior(-42, SmartReplyBehavior.suggest);
    runtime.receive(103, chat: -42, mention: true);
    await tick(t);
    expect(smart.issueFor(-42), 'protected');
    expect(smart.suggestionsFor(-42), isEmpty);
    expect(runtime.sent, isEmpty);
    expect(ops, isEmpty);
  });
  testWidgets(
    'group suggestion keeps the source when a reply creates a thread',
    (t) async {
      runtime.group = true;
      await enableAI(SmartReplyBehavior.suggest);
      await smart.setBehavior(-42, SmartReplyBehavior.suggest);
      expectedCalls = 1;
      runtime.receive(110, chat: -42, outgoing: true);
      runtime.receive(111, chat: -42, replyTo: 110);
      runtime.recent[111]!['topic_id'] = {
        '@type': 'messageTopicThread',
        'message_thread_id': 110,
      };
      await tick(t);
      final row = smart.suggestionsFor(-42).single;
      expect(row.topic, 110);
      expect(row.replyToMessageId, 111);
      expect(
        await smart.suggestionCurrent(
          row,
          TDParse.message(runtime.recent[111]!)!,
        ),
        isTrue,
      );
      smart.clearSuggestions(-42);
      expect(runtime.sent, isEmpty);
      expect(ops, isEmpty);
    },
  );

  testWidgets('group first thread reply can target my root post', (t) async {
    runtime.group = true;
    await smart.setBehavior(-42, SmartReplyBehavior.fixed, fixed: 'later');
    smart.start();
    runtime.receive(70, chat: -42, outgoing: true);
    runtime.receive(71, chat: -42, replyTo: 70);
    runtime.recent[71]!['topic_id'] = {
      '@type': 'messageTopicThread',
      'message_thread_id': 70,
    };
    await tick(t);
    expect(runtime.sent.single['reply_to']['message_id'], 71);
    expect(runtime.sent.single['topic_id']['message_thread_id'], 70);
  });
  testWidgets('group edited mention with unchanged text prevents sending', (
    t,
  ) async {
    runtime.group = true;
    await enableAI(SmartReplyBehavior.auto);
    await smart.setBehavior(-42, SmartReplyBehavior.auto);
    expectedCalls = 1;
    duringGeneration = () {
      final latest = Map<String, dynamic>.from(runtime.recent[76]!);
      latest['content'] = {
        '@type': 'messageText',
        'text': {'@type': 'formattedText', 'text': 'hello', 'entities': []},
      };
      runtime.recent[76] = latest;
    };
    runtime.receive(76, chat: -42, mention: true);
    await tick(t);
    expect(runtime.sent, isEmpty);
    expect(ops, ['claim/chat_reply/1']);
  });
  testWidgets('group quote must point to my message in the same topic', (
    t,
  ) async {
    runtime.group = true;
    runtime.receive(80, chat: -42, topic: 10, outgoing: true);
    runtime.receive(81, chat: -42, topic: 10);
    await smart.setBehavior(-42, SmartReplyBehavior.fixed, fixed: 'later');
    smart.start();
    runtime.receive(82, chat: -42, topic: 20, replyTo: 80);
    await tick(t);
    runtime.receive(83, chat: -42, topic: 10, replyTo: 81);
    await tick(t);
    expect(ops, isEmpty);
    runtime.receive(84, chat: -42, topic: 10, replyTo: 80);
    await tick(t);
    expect(runtime.sent.single['topic_id']['forum_topic_id'], 10);
    expect(runtime.sent.single['reply_to']['message_id'], 84);
  });
  testWidgets('group chat only replies to an actual mention', (t) async {
    smart.start();
    runtime.group = true;
    await smart.setBehavior(-42, SmartReplyBehavior.fixed, fixed: 'later');
    runtime.receive(20, chat: -42);
    await tick(t);
    expect(ops, isEmpty);
    runtime.receive(21, mention: true, chat: -42);
    runtime.receive(22, chat: -42);
    await tick(t);
    expect(runtime.sent.single['reply_to']['message_id'], 21);
  });
  testWidgets(
    'fixed text editor works at narrow iPhone width and requires next step',
    (t) async {
      t.view.physicalSize = const Size(375, 667);
      t.view.devicePixelRatio = 1;
      addTearDown(() {
        t.view.resetPhysicalSize();
        t.view.resetDevicePixelRatio();
      });
      String? text;
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (c) => TextButton(
                onPressed: () async {
                  text = await editOwnReply(c, s, fixed: 'later');
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), 'available tomorrow');
      await t.pump();
      await t.tap(find.text(tgText('下一步', 'Next')));
      await t.pumpAndSettle();
      expect(text, 'available tomorrow');
      expect(runtime.sent, isEmpty);
      expect(ops, isEmpty);
    },
  );
}
