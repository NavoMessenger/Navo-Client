import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_view.dart';
import 'package:navo/chat/chat_view_model.dart';
import 'package:navo/chat/message_bubble.dart';
import 'package:navo/chat/reply_hydration_priority.dart';
import 'package:navo/chat/reply_quote_resolver.dart';
import 'package:navo/chat/reply_quote_updates.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

ChatMessage reply(int id, int target) => ChatMessage(
  id: id,
  chatId: 1,
  date: 1,
  text: 'body',
  isOutgoing: false,
  replyToMessageId: target,
);

Map<String, dynamic> original(int id) => {
  '@type': 'message',
  'id': id,
  'chat_id': 1,
  'date': 1,
  'is_outgoing': true,
  'content': {
    '@type': 'messageText',
    'text': {'text': 'instant quote $id'},
  },
};

void main() {
  testWidgets(
    'comment quote publishes before sender and ignores stale sender',
    (tester) async {
      var active = true;
      final sender = Completer<String?>();
      final quoted = ChatMessage(
        id: 9,
        chatId: 1,
        date: 1,
        text: 'local comment',
        isOutgoing: false,
      );
      final message = reply(10, 9);
      var updates = 0;
      final hydration = resolveReplyQuotes(
        [quoted, message],
        chatId: 1,
        resolveSenderName: (_) => sender.future,
        onUpdated: (_) => updates++,
        isCurrent: () => active,
      );
      await tester.idle();
      expect(message.replyToPreview, 'local comment');
      expect(message.replyQuoteState, ReplyQuoteState.resolved);
      expect(updates, 1);
      active = false; // Account/scope no longer owns this response.
      sender.complete('stale account sender');
      await hydration;
      await tester.idle();
      expect(message.replyToSender, isNull);
      expect(updates, 1);
    },
  );

  testWidgets('inactive comment scope starts no hydration', (tester) async {
    final message = reply(10, 9);
    await resolveReplyQuotes(
      [message],
      chatId: 1,
      isCurrent: () => false,
      onUpdated: (_) => fail('stale scope updated'),
    );
    expect(message.replyQuoteState, ReplyQuoteState.resolving);
  });

  testWidgets('late result cannot hydrate a changed reply target', (
    tester,
  ) async {
    final pending = <int, Completer<Map<String, dynamic>>>{};
    final vm = ChatViewModel(
      chatId: 1,
      title: 'Chat',
      markReadOnOpen: false,
      replyQuery: (request, _) =>
          (pending[request['message_id'] as int] ??=
                  Completer<Map<String, dynamic>>())
              .future,
    );
    final old = reply(10, 9);
    vm.hydrateReplyMessagesForTesting([old]);
    final replacement = reply(10, 8);
    vm.hydrateReplyMessagesForTesting([replacement]);
    pending[9]!.complete(original(9));
    await tester.idle();
    expect(replacement.replyToPreview, isNull);
    pending[8]!.complete(original(8));
    await tester.idle();
    expect(replacement.replyToPreview, 'instant quote 8');
    vm.dispose();
  });

  testWidgets('deleted original is terminal without delayed retries', (
    tester,
  ) async {
    final operations = <String>[];
    final vm = ChatViewModel(
      chatId: 1,
      title: 'Chat',
      markReadOnOpen: false,
      replyQuery: (request, timeout) async {
        operations.add(request['@type'] as String);
        if (request['@type'] == 'getRepliedMessage') {
          expectSync(timeout, const Duration(seconds: 12));
          expectSync(
            request['message_id'],
            10,
          ); // ID of replying message, not original.
        }
        throw TdError({'code': 404, 'message': 'Message not found'});
      },
    );
    final message = reply(10, 9);
    vm.hydrateReplyMessagesForTesting([message]);
    await tester.idle();
    await tester.pump(const Duration(seconds: 3));
    expect(message.replyQuoteState, ReplyQuoteState.missing);
    expect(operations, ['getMessageLocally', 'getRepliedMessage']);
    vm.dispose();
  });

  testWidgets('media reply with existing text still fetches small preview', (
    tester,
  ) async {
    var queries = 0;
    final vm = ChatViewModel(
      chatId: 1,
      title: 'Chat',
      markReadOnOpen: false,
      replyQuery: (_, _) async {
        queries++;
        return {
          ...original(9),
          'content': {
            '@type': 'messagePhoto',
            'caption': {'text': 'photo caption'},
            'photo': {
              'sizes': [
                {
                  'type': 's',
                  'width': 40,
                  'height': 40,
                  'photo': {'id': 40},
                },
                {
                  'type': 'x',
                  'width': 1280,
                  'height': 1280,
                  'photo': {'id': 1280},
                },
              ],
            },
          },
        };
      },
    );
    final message = reply(10, 9)..replyToPreview = 'quoted text';
    expect(message.hasReplyQuotePending, isFalse);
    vm.hydrateReplyMessagesForTesting([message]);
    await tester.idle();
    expect(queries, 1);
    expect(message.replyToImage?.id, 40);
    expect(message.replyQuoteState, ReplyQuoteState.resolved);
    vm.hydrateReplyMessagesForTesting([message]);
    await tester.idle();
    expect(queries, 1);
    vm.dispose();
  });

  testWidgets('dispose ignores a late response and schedules no quote frame', (
    tester,
  ) async {
    final response = Completer<Map<String, dynamic>>();
    final vm = ChatViewModel(
      chatId: 1,
      title: 'Chat',
      markReadOnOpen: false,
      replyQuery: (_, _) => response.future,
    );
    final message = reply(10, 9);
    vm.hydrateReplyMessagesForTesting([message]);
    vm.dispose();
    response.complete(original(9));
    await tester.idle();
    expect(message.replyToPreview, isNull);
  });

  testWidgets('idle coalesced notification requests its own frame', (
    tester,
  ) async {
    final signal = ValueNotifier(0);
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: TranscriptCoalescedBuilder(
          listenable: signal,
          coalesce: () => true,
          builder: (_) => Text('${signal.value}'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.binding.hasScheduledFrame, isFalse);
    signal.value++;
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pumpAndSettle();
    expect(find.text('1'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    signal.dispose();
  });

  for (final initialLoaded in [false, true]) {
    testWidgets(
      'real bubble updates without scroll, initialLoaded=$initialLoaded',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final theme = ThemeController(await SharedPreferences.getInstance());
        final response = Completer<Map<String, dynamic>>();
        final vm = ChatViewModel(
          chatId: 1,
          title: 'Chat',
          markReadOnOpen: false,
          replyQuery: (request, timeout) {
            expectSync(timeout, const Duration(seconds: 2));
            return response.future;
          },
        )..initialLoaded = initialLoaded;
        final message = reply(10, 9);
        vm.hydrateReplyMessagesForTesting([message]);
        var transcriptBuilds = 0;
        await tester.pumpWidget(
          ChangeNotifierProvider.value(
            value: theme,
            child: MaterialApp(
              home: Scaffold(
                body: TranscriptCoalescedBuilder(
                  listenable: vm.transcriptListenable,
                  coalesce: () => !vm.initialLoaded,
                  builder: (_) {
                    transcriptBuilds++;
                    return MessageBubble(
                      message: message,
                      peerTitle: 'Chat',
                      isGroup: false,
                      replyQuoteUpdates: vm.replyQuoteUpdates,
                    );
                  },
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(
          find.byKey(const ValueKey('reply-quote-placeholder-10')),
          findsOneWidget,
        );
        final builds = transcriptBuilds;
        response.complete(original(9));
        await tester.idle();
        expect(tester.binding.hasScheduledFrame, isTrue);
        await tester.pump();
        expect(
          find.byKey(const ValueKey('reply-quote-placeholder-10')),
          findsNothing,
        );
        expect(find.byKey(const ValueKey('reply-quote-10')), findsOneWidget);
        expect(
          find.textContaining('instant quote 9', findRichText: true),
          findsWidgets,
        );
        expect(transcriptBuilds, builds);
        await tester.pumpWidget(const SizedBox());
        vm.dispose();
        theme.dispose();
      },
    );
  }

  testWidgets(
    'same target occupies one slot, completion fans out and refills',
    (tester) async {
      final requests = <int, Completer<Map<String, dynamic>>>{};
      final vm = ChatViewModel(
        chatId: 1,
        title: 'Chat',
        markReadOnOpen: false,
        replyQuery: (request, _) =>
            (requests[request['message_id'] as int] ??=
                    Completer<Map<String, dynamic>>())
                .future,
      );
      final values = [
        for (var i = 0; i < 8; i++) reply(300 + i, 1),
        for (var i = 2; i < 9; i++) reply(200 + i, i),
      ];
      vm.hydrateReplyMessagesForTesting(values);
      expect(requests.length, 6);
      final first = requests.keys.first;
      requests[first]!.complete(original(first));
      await tester.idle();
      expect(requests.length, 7);
      for (final entry in requests.entries.toList()) {
        if (!entry.value.isCompleted) entry.value.complete(original(entry.key));
      }
      await tester.idle();
      for (final entry in requests.entries.toList()) {
        if (!entry.value.isCompleted) entry.value.complete(original(entry.key));
      }
      await tester.idle();
      expect(
        values
            .where((m) => m.replyToMessageId == 1)
            .every((m) => m.replyQuoteState == ReplyQuoteState.resolved),
        isTrue,
      );
      vm.dispose();
    },
  );

  test('sparse IDs use positional neighbors', () {
    final values = [for (var i = 1; i <= 100; i++) reply(i << 20, 7)];
    final window = replyHydrationWindow(
      values,
      visibleMinId: 50 << 20,
      visibleMaxId: 51 << 20,
    );
    expect(window.length, 50);
    expect(window.first.id, 26 << 20);
    expect(window.last.id, 75 << 20);
  });

  testWidgets(
    'reconnection resolves failed reply quotes without touching missing ones',
    (tester) async {
      var queries = 0;
      final vm = ChatViewModel(
        chatId: 1,
        title: 'Chat',
        markReadOnOpen: false,
        replyQuery: (request, timeout) async {
          queries++;
          return original(9);
        },
      );
      final failed = reply(10, 9)..replyQuoteState = ReplyQuoteState.failed;
      final missing = reply(11, 8)..replyQuoteState = ReplyQuoteState.missing;
      vm.hydrateReplyMessagesForTesting([failed, missing]);
      await tester.idle();
      expect(queries, 0);
      vm.applyConversationUpdateForTesting({
        '@type': 'updateConnectionState',
        'state': {'@type': 'connectionStateReady'},
      });
      await tester.idle();
      expect(failed.replyQuoteState, ReplyQuoteState.resolved);
      expect(missing.replyQuoteState, ReplyQuoteState.missing);
      expect(queries, 1);
      vm.dispose();
    },
  );

  testWidgets('transient failure stays retryable and never becomes missing', (
    tester,
  ) async {
    var queries = 0;
    var failing = true;
    final vm = ChatViewModel(
      chatId: 1,
      title: 'Chat',
      markReadOnOpen: false,
      replyQuery: (request, timeout) async {
        queries++;
        if (failing) throw TdError({'code': 500, 'message': 'timeout'});
        return original(9);
      },
    );
    final message = reply(10, 9);
    vm.hydrateReplyMessagesForTesting([message]);
    await tester.idle();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pump(const Duration(milliseconds: 1500));
    expect(queries, 6);
    expect(message.replyQuoteState, ReplyQuoteState.failed);
    expect(message.hasReplyQuotePending, isFalse);
    failing = false;
    vm.retryReplyQuote(10);
    await tester.idle();
    expect(message.replyQuoteState, ReplyQuoteState.resolved);
    vm.dispose();
  });

  testWidgets('region reads replacement object rather than captured row', (
    tester,
  ) async {
    final old = reply(10, 9);
    var current = old;
    final updates = ReplyQuoteUpdates(lookup: (_) => current, retry: (_) {});
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: ReplyQuoteRegion(
          message: old,
          updates: updates,
          builder: (m) => Text(m.replyToPreview ?? 'pending'),
        ),
      ),
    );
    current = reply(10, 9)..replyToPreview = 'replacement';
    updates.changed(10);
    await tester.pump();
    expect(find.text('replacement'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    updates.dispose();
  });
}
