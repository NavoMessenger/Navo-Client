import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/animated_emoji_interaction.dart';
import 'package:navo/chat/animated_emoji_interaction_controller.dart';
import 'package:navo/chat/animated_sticker_view.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';

const _effect = <String, dynamic>{
  '@type': 'sticker',
  'format': {'@type': 'stickerFormatTgs'},
  'sticker': {'id': 900},
  'width': 512,
  'height': 512,
};

class _Runtime implements AnimatedEmojiInteractionRuntime {
  @override
  int slot = 0;
  @override
  int clientId = 10;
  final _events = StreamController<TdScopedUpdate>.broadcast(sync: true);
  final _accounts = StreamController<int>.broadcast(sync: true);
  @override
  Stream<TdScopedUpdate> get updates => _events.stream;
  @override
  Stream<int> get accountChanges => _accounts.stream;
  @override
  bool owns(int s, int c) => s == slot && c == clientId;
  final calls = <Map<String, dynamic>>[];
  Completer<void>? gate;
  TdError? error;
  DateTime now = DateTime.fromMillisecondsSinceEpoch(100000);

  @override
  Future<Map<String, dynamic>> query(
    Map<String, dynamic> body,
    int client,
  ) async {
    calls.add({...body, 'client': client});
    if (body['@type'] == 'sendChatAction') return {'@type': 'ok'};
    await gate?.future;
    if (error != null) throw error!;
    return _effect;
  }

  void remote({
    int? sourceSlot,
    int? sourceClient,
    int chat = 20,
    int message = 30,
  }) {
    _events.add(
      TdScopedUpdate(
        slot: sourceSlot ?? slot,
        clientId: sourceClient ?? clientId,
        update: {
          '@type': 'updateAnimatedEmojiMessageClicked',
          'chat_id': chat,
          'message_id': message,
          'sticker': _effect,
        },
      ),
    );
  }

  Future<void> close() async {
    await _events.close();
    await _accounts.close();
  }
}

class _Routes extends NavigatorObserver {
  int pushes = 0;
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => pushes++;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Runtime runtime;
  late AnimatedEmojiInteractionController controller;
  setUp(() {
    runtime = _Runtime();
    controller =
        AnimatedEmojiInteractionController(
            runtime: runtime,
            chatId: 20,
            messageId: 30,
            emoji: '😂',
            now: () => runtime.now,
          )
          ..didChangeAppLifecycleState(AppLifecycleState.resumed)
          ..setActive(true);
  });
  tearDown(() async {
    controller.dispose();
    await runtime.close();
  });

  test('click replays locally and requests the official interaction', () async {
    await controller.click();
    expect(controller.replayCycle, greaterThan(0));
    expect(controller.effect, _effect);
    expect(runtime.calls.single['@type'], 'clickAnimatedEmojiMessage');
    expect(runtime.calls.single['chat_id'], 20);
    expect(runtime.calls.single['message_id'], 30);
    expect(runtime.calls.single['client'], 10);
    controller.finishEffect();
    expect(controller.effect, isNull);
  });

  test(
    '404 replays the usual animation and repeated clicks are throttled',
    () async {
      runtime.error = TdError({'code': 404, 'message': 'No interaction'});
      await controller.click();
      final first = controller.replayCycle;
      expect(first, greaterThan(0));
      expect(controller.effect, isNull);
      await controller.click();
      expect(runtime.calls.length, 1);
      runtime.now = runtime.now.add(const Duration(milliseconds: 301));
      await controller.click();
      expect(runtime.calls.length, 2);
      expect(controller.replayCycle, greaterThan(first));
    },
  );

  test('fast repeated clicks create no request or effect backlog', () async {
    runtime.gate = Completer<void>();
    final request = controller.click();
    for (var i = 0; i < 100; i++) {
      await controller.click();
    }
    expect(runtime.calls.length, 1);
    runtime.gate!.complete();
    await request;
    for (var i = 0; i < 100; i++) {
      runtime.now = runtime.now.add(const Duration(seconds: 1));
      await controller.click();
    }
    expect(runtime.calls.length, 1);
  });

  test(
    'only visible matching updates play and watching starts at readiness',
    () async {
      runtime.remote(chat: 21);
      runtime.remote(message: 31);
      runtime.remote(sourceClient: 11);
      expect(controller.effect, isNull);
      runtime.remote();
      expect(controller.effect, _effect);
      expect(runtime.calls, isEmpty);
      controller.effectReady();
      controller.effectReady();
      expect(runtime.calls.length, 1);
      expect(runtime.calls.single['action'], {
        '@type': 'chatActionWatchingAnimations',
        'emoji': '😂',
      });
      controller.setActive(false);
      expect(controller.effect, isNull);
      runtime.remote();
      expect(controller.effect, isNull);
    },
  );

  for (final scenario in ['offscreen', 'background', 'account']) {
    test('$scenario invalidates pending and active effects', () async {
      runtime.gate = Completer<void>();
      final request = controller.click();
      if (scenario == 'offscreen') controller.setActive(false);
      if (scenario == 'background') {
        controller.didChangeAppLifecycleState(AppLifecycleState.paused);
      }
      if (scenario == 'account') {
        runtime.slot = 1;
        runtime.clientId = 11;
        runtime._accounts.add(11);
      }
      runtime.gate!.complete();
      await request;
      expect(controller.effect, isNull);
      runtime.remote(sourceSlot: 0, sourceClient: 10);
      expect(controller.effect, isNull);
    });
  }

  test(
    'effect budget replaces the previous placement rather than stacking',
    () async {
      final budget = AnimatedEmojiEffectBudget();
      final first =
          AnimatedEmojiInteractionController(
              runtime: runtime,
              chatId: 20,
              messageId: 30,
              emoji: '😂',
              budget: budget,
            )
            ..didChangeAppLifecycleState(AppLifecycleState.resumed)
            ..setActive(true);
      final second =
          AnimatedEmojiInteractionController(
              runtime: runtime,
              chatId: 20,
              messageId: 31,
              emoji: '🎉',
              budget: budget,
            )
            ..didChangeAppLifecycleState(AppLifecycleState.resumed)
            ..setActive(true);
      try {
        await first.click();
        expect(first.effect, isNotNull);
        await second.click();
        expect(first.effect, isNull);
        expect(second.effect, isNotNull);
      } finally {
        first.dispose();
        second.dispose();
      }
    },
  );

  test('animated emoji preview preserves the TDLib emoji field', () {
    expect(
      TDParse.messageText({
        '@type': 'messageAnimatedEmoji',
        'emoji': '😂',
        'animated_emoji': {'sticker': _effect},
      }),
      '😂',
    );
  });

  testWidgets(
    'click uses a transient nonblocking effect without pushing a preview route',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final routes = _Routes();
      var replay = 0, otherTaps = 0;
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [routes],
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  AnimatedEmojiInteraction(
                    chatId: 20,
                    messageId: 30,
                    emoji: '😂',
                    active: true,
                    runtime: runtime,
                    onReplay: (_) => replay++,
                    child: const SizedBox(
                      width: 100,
                      height: 100,
                      child: Text('emoji'),
                    ),
                  ),
                  TextButton(
                    onPressed: () => otherTaps++,
                    child: const Text('other'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      final pushes = routes.pushes;
      await tester.tap(find.text('emoji'));
      await tester.pump();
      expect(replay, 1);
      expect(routes.pushes, pushes);
      expect(find.byType(AnimatedStickerView), findsOneWidget);
      await tester.tap(find.text('other'));
      expect(otherTaps, 1);
      tester
          .widget<AnimatedStickerView>(find.byType(AnimatedStickerView))
          .onCompleted!();
      await tester.pump();
      expect(find.byType(AnimatedStickerView), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('unfinished effects expire and release their placement', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pumpWidget(
      MaterialApp(
        home: AnimatedEmojiInteraction(
          chatId: 20,
          messageId: 30,
          emoji: '😂',
          active: true,
          runtime: runtime,
          onReplay: (_) {},
          child: const Text('emoji'),
        ),
      ),
    );
    await tester.tap(find.text('emoji'));
    await tester.pump();
    expect(find.byType(AnimatedStickerView), findsOneWidget);
    await tester.pump(const Duration(seconds: 13));
    expect(find.byType(AnimatedStickerView), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
