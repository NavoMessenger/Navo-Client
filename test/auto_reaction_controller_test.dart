import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/auto_reaction_controller.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ReactionRuntime extends ChangeNotifier implements AutoReactionRuntime {
  @override
  int slot = 0;
  @override
  int clientId = 10;
  @override
  bool ready = true;
  final events = StreamController<TdScopedUpdate>.broadcast(sync: true);
  final accounts = StreamController<int>.broadcast(sync: true);
  @override
  Listenable get connection => this;
  @override
  Stream<TdScopedUpdate> get updates => events.stream;
  @override
  Stream<int> get accountChanges => accounts.stream;
  @override
  bool owns(int s, int c) => slot == s && clientId == c;
  DateTime now = DateTime.fromMillisecondsSinceEpoch(1000000);
  final calls = <Map<String, dynamic>>[];
  final messages = <(int, int), Map<String, dynamic>>{};
  final chats = <int, Map<String, dynamic>>{};
  final roles = <int, String>{};
  final bots = <int>{};
  final waits = <Duration>[];
  int linkedChat = 0;
  bool knownLink = true, available = true;
  TdError? sendError;
  Completer<void>? chatGate;

  List<Map<String, dynamic>> get sends =>
      calls.where((c) => c['@type'] == 'addMessageReaction').toList();

  void emit(
    int chatId,
    int id, {
    int? sourceSlot,
    int? sourceClient,
    int? date,
    int sender = 43,
    bool outgoing = false,
    bool post = false,
  }) {
    final message = <String, dynamic>{
      'chat_id': chatId,
      'id': id,
      'date': date ?? now.millisecondsSinceEpoch ~/ 1000,
      'sender_id': {'@type': 'messageSenderUser', 'user_id': sender},
      'is_outgoing': outgoing,
      'is_channel_post': post,
      'content': {'@type': 'messageText'},
    };
    messages[(chatId, id)] = message;
    events.add(
      TdScopedUpdate(
        slot: sourceSlot ?? slot,
        clientId: sourceClient ?? clientId,
        update: {'@type': 'updateNewMessage', 'message': message},
      ),
    );
  }

  @override
  Future<Map<String, dynamic>> query(Map<String, dynamic> body, int c) async {
    calls.add({...body, 'client': c});
    switch (body['@type']) {
      case 'getChat':
        await chatGate?.future;
        return chats[body['chat_id']] ??
            {
              'type': {'@type': 'chatTypePrivate', 'user_id': 43},
            };
      case 'getUser':
        return {
          'type': {
            '@type': bots.contains(body['user_id'])
                ? 'userTypeBot'
                : 'userTypeRegular',
          },
        };
      case 'getMe':
        return {'id': 42};
      case 'getSupergroup':
        return {'is_direct_messages_group': false};
      case 'getSupergroupFullInfo':
        return knownLink ? {'linked_chat_id': linkedChat} : {};
      case 'getChatMember':
        final sender = body['member_id'] as Map;
        return {
          'status': {
            '@type': roles[sender['user_id']] ?? 'chatMemberStatusMember',
          },
        };
      case 'getMessage':
        return messages[(body['chat_id'], body['message_id'])]!;
      case 'getMessageAvailableReactions':
        return {
          'top_reactions': available
              ? [
                  {
                    'type': {'@type': 'reactionTypeEmoji', 'emoji': '👍'},
                  },
                ]
              : [],
        };
      case 'addMessageReaction':
        if (sendError != null) throw sendError!;
        return {'@type': 'ok'};
    }
    throw StateError('Unexpected query: ${body['@type']}');
  }

  Future<void> settle() async {
    for (var i = 0; i < 25; i++) {
      await Future<void>.delayed(Duration.zero);
    }
  }

  Future<void> close() async {
    await events.close();
    await accounts.close();
    dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ReactionRuntime runtime;
  late AutoReactionController controller;
  setUp(() async {
    // Reaction delivery tests explicitly opt in for both account slots.
    SharedPreferences.setMockInitialValues({
      for (final slot in [0, 1])
        for (final field in ['private', 'groups', 'channels'])
          'autoReaction.$field.slot.$slot': true,
    });
    runtime = ReactionRuntime();
    controller = AutoReactionController.forTesting(
      runtime,
      now: () => runtime.now,
      wait: (duration) async {
        runtime.waits.add(duration);
        runtime.now = runtime.now.add(duration);
      },
    );
    controller.initialize(await SharedPreferences.getInstance());
    controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
  });
  tearDown(() async {
    controller.dispose();
    await runtime.close();
  });

  test(
    'unset settings default off and do not react to incoming messages',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      expect(controller.privateEnabled, isFalse);
      expect(controller.groupsEnabled, isFalse);
      expect(controller.channelsEnabled, isFalse);
      runtime.emit(20, 1);
      await runtime.settle();
      expect(runtime.calls, isEmpty);
    },
  );

  test(
    'enabling an unset switch persists opt-in and starts reactions',
    () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.clear();
      await controller.setPrivateEnabled(true);
      expect(prefs.getBool('autoReaction.private.slot.0'), isTrue);
      expect(controller.privateEnabled, isTrue);
      expect(controller.groupsEnabled, isFalse);
      expect(controller.channelsEnabled, isFalse);
      runtime.emit(20, 1);
      await runtime.settle();
      expect(runtime.sends.single['message_id'], 1);
    },
  );

  test(
    'reacts to multiple unopened chats without opening or marking read',
    () async {
      runtime.emit(20, 1);
      runtime.emit(21, 2);
      await runtime.settle();
      expect(runtime.sends.map((c) => c['chat_id']), [20, 21]);
      expect(
        runtime.calls.any(
          (c) => [
            'openChat',
            'viewMessages',
            'getChatHistory',
            'setChatMessageSender',
          ].contains(c['@type']),
        ),
        isFalse,
      );
      expect(runtime.sends.every((c) => c['client'] == 10), isTrue);
    },
  );

  test('ordinary members consume no reaction interval', () async {
    runtime.chats[30] = {
      'type': {
        '@type': 'chatTypeSupergroup',
        'supergroup_id': 300,
        'is_channel': false,
      },
    };
    runtime.emit(20, 1);
    await runtime.settle();
    for (var i = 2; i < 12; i++) {
      runtime.emit(30, i);
    }
    await runtime.settle();
    expect(runtime.waits, isEmpty);
    expect(
      runtime.calls.where((c) => c['@type'] == 'getSupergroupFullInfo'),
      isEmpty,
    );
    runtime.emit(21, 12);
    await runtime.settle();
    expect(runtime.sends.length, 2);
    expect(runtime.waits, [const Duration(seconds: 1)]);
  });

  test('bots are excluded even when they administer a group', () async {
    runtime.chats[30] = {
      'type': {'@type': 'chatTypeBasicGroup', 'basic_group_id': 300},
    };
    runtime.roles[43] = 'chatMemberStatusAdministrator';
    runtime.bots.add(43);
    runtime.emit(30, 1);
    runtime.emit(20, 2);
    await runtime.settle();
    expect(runtime.sends, isEmpty);
  });

  test(
    'authorization-ready update opens the live window without a reconnect',
    () async {
      runtime.ready = false;
      runtime.notifyListeners();
      runtime.ready = true;
      runtime.events.add(
        const TdScopedUpdate(
          slot: 0,
          clientId: 10,
          update: {
            '@type': 'updateAuthorizationState',
            'authorization_state': {'@type': 'authorizationStateReady'},
          },
        ),
      );
      runtime.emit(20, 1);
      await runtime.settle();
      expect(runtime.sends.length, 1);
    },
  );

  test(
    'only channel posts are eligible and a manual thumbs-up wins the race',
    () async {
      runtime.chats[40] = {
        'type': {
          '@type': 'chatTypeSupergroup',
          'supergroup_id': 400,
          'is_channel': true,
        },
      };
      runtime.emit(40, 1, post: true);
      runtime.emit(40, 2);
      runtime.emit(40, 3, post: true, outgoing: true);
      await runtime.settle();
      expect(runtime.sends.map((c) => c['message_id']), [1]);
      runtime.chatGate = Completer<void>();
      runtime.emit(20, 4);
      await runtime.settle();
      runtime.messages[(20, 4)]!['interaction_info'] = {
        'reactions': {
          'reactions': [
            {
              'type': {'@type': 'reactionTypeEmoji', 'emoji': '👍'},
              'is_chosen': true,
              'total_count': 1,
            },
          ],
        },
      };
      runtime.chatGate!.complete();
      await runtime.settle();
      expect(runtime.sends.length, 1);
    },
  );

  test('expired queued messages and disabled thumbs-up are skipped', () async {
    runtime.chatGate = Completer<void>();
    runtime.emit(20, 1);
    await runtime.settle();
    runtime.now = runtime.now.add(const Duration(seconds: 61));
    runtime.chatGate!.complete();
    await runtime.settle();
    expect(runtime.sends, isEmpty);
    runtime.available = false;
    runtime.emit(20, 2);
    await runtime.settle();
    expect(runtime.sends, isEmpty);
  });

  test(
    'account switch and late old-account updates cannot send reactions',
    () async {
      runtime.chatGate = Completer<void>();
      runtime.emit(20, 1);
      await runtime.settle();
      runtime.slot = 1;
      runtime.clientId = 11;
      runtime.accounts.add(11);
      runtime.emit(20, 2, sourceSlot: 0, sourceClient: 10);
      runtime.chatGate!.complete();
      await runtime.settle();
      expect(runtime.sends, isEmpty);
      runtime.emit(21, 3);
      await runtime.settle();
      expect(runtime.sends.single['client'], 11);
    },
  );

  test(
    'background and disconnect discard pending messages without catch-up',
    () async {
      runtime.chatGate = Completer<void>();
      runtime.emit(20, 1);
      await runtime.settle();
      controller.didChangeAppLifecycleState(AppLifecycleState.paused);
      runtime.emit(20, 2);
      runtime.chatGate!.complete();
      await runtime.settle();
      expect(runtime.sends, isEmpty);
      runtime.now = runtime.now.add(const Duration(seconds: 10));
      controller.didChangeAppLifecycleState(AppLifecycleState.resumed);
      runtime.emit(20, 3, date: 1000);
      runtime.ready = false;
      runtime.notifyListeners();
      runtime.emit(20, 4);
      runtime.ready = true;
      runtime.notifyListeners();
      runtime.emit(20, 5);
      await runtime.settle();
      expect(runtime.sends.map((c) => c['message_id']), [5]);
    },
  );

  test('settings changes and exclusions cancel in-flight work', () async {
    runtime.chatGate = Completer<void>();
    runtime.emit(20, 1);
    await runtime.settle();
    await controller.setExcludedChatIds({20});
    runtime.chatGate!.complete();
    runtime.emit(20, 2);
    await runtime.settle();
    expect(runtime.sends, isEmpty);
    await controller.setPrivateEnabled(false);
    runtime.emit(21, 3);
    await runtime.settle();
    expect(runtime.sends, isEmpty);
  });

  test('flood wait pauses the account and drops stale queued work', () async {
    runtime.sendError = TdError({'code': 429, 'message': 'FLOOD_WAIT_15'});
    runtime.emit(20, 1);
    runtime.emit(21, 2);
    await runtime.settle();
    expect(runtime.sends.length, 1);
    runtime.emit(21, 3);
    await runtime.settle();
    expect(runtime.sends.length, 1);
    runtime.now = runtime.now.add(const Duration(seconds: 16));
    runtime.sendError = null;
    runtime.notifyListeners();
    runtime.emit(21, 4);
    await runtime.settle();
    expect(runtime.sends.map((c) => c['message_id']), [1, 4]);
  });

  test(
    'admin posts qualify, discussion groups and unknown links do not',
    () async {
      runtime.chats[30] = {
        'type': {
          '@type': 'chatTypeSupergroup',
          'supergroup_id': 300,
          'is_channel': false,
        },
      };
      runtime.roles[43] = 'chatMemberStatusAdministrator';
      runtime.emit(30, 1);
      await runtime.settle();
      expect(runtime.sends.length, 1);
      runtime.linkedChat = 40;
      runtime.emit(30, 2);
      await runtime.settle();
      runtime.knownLink = false;
      runtime.emit(30, 3);
      await runtime.settle();
      expect(runtime.sends.length, 1);
    },
  );
}
