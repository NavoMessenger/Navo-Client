import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ai/briefing/briefing_controller.dart';
import 'package:navo/ai/briefing/briefing_result.dart';
import 'package:navo/ai/memory/memory_store.dart';
import 'package:navo/ai/smart_reply/knowledge_base_store.dart';
import 'package:navo/ai/smart_reply/smart_reply_controller.dart';
import 'package:navo/ai/smart_reply/smart_reply_settings_view.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/auth/auth_manager.dart';
import 'package:navo/auth/local_account_scope.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_badge_wear.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/read_later/read_later_store.dart';
import 'package:navo/settings/app_lock_controller.dart';
import 'package:navo/settings/app_lock_gate.dart';
import 'package:navo/summary/summary_controller.dart';
import 'package:navo/summary/summary_result.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class ResetAccounts extends AccountStore {
  ResetAccounts(super.prefs);
  final completion = Completer<void>();
  int calls = 0;
  @override
  Future<void> logOutAllForAppLockReset(
    AuthManager auth, {
    required String iCloudAuthenticationReason,
  }) {
    calls++;
    return completion.future;
  }
}

// Exercise the dormant auto-reply implementation independently from Navo's
// production policy. The first-phase denial is asserted separately below.
class _OptedInReplySummary extends SummaryController {
  _OptedInReplySummary(SharedPreferences prefs, LocalAccountScope scope)
    : super(prefs, scope: scope);
  @override
  bool get automaticTelegramAllowed => true;
}

class ReplyRuntime implements SmartReplyRuntime {
  @override
  int slot = 0;
  @override
  int clientId = 10;
  final events = StreamController<TdScopedUpdate>.broadcast(sync: true);
  final changes = StreamController<int>.broadcast(sync: true);
  final requests = <({int client, Map<String, dynamic> request})>[];
  Completer<void>? gate;
  @override
  Stream<TdScopedUpdate> get updates => events.stream;
  @override
  Stream<int> get accountChanges => changes.stream;
  @override
  bool owns(int slot, int clientId) =>
      this.slot == slot && this.clientId == clientId;
  @override
  Future<Map<String, dynamic>> query(
    Map<String, dynamic> request,
    int clientId,
  ) async {
    requests.add((client: clientId, request: request));
    switch (request['@type']) {
      case 'getChat':
        await gate?.future;
        return {
          '@type': 'chat',
          'id': request['chat_id'],
          'title': 'Human',
          'type': {'@type': 'chatTypePrivate', 'user_id': 99},
        };
      case 'getMe':
        return {'@type': 'user', 'id': 900};
      case 'getUser':
        return {
          '@type': 'user',
          'id': 99,
          'type': {'@type': 'userTypeRegular'},
        };
      case 'getChatHistory':
        return {'@type': 'messages', 'messages': []};
      default:
        return {'@type': 'ok'};
    }
  }

  void message(int chat, int id) => events.add(
    TdScopedUpdate(
      slot: slot,
      clientId: clientId,
      update: {
        '@type': 'updateNewMessage',
        'message': {
          '@type': 'message',
          'id': id,
          'chat_id': chat,
          'date': 1,
          'is_outgoing': false,
          'content': {
            '@type': 'messageText',
            'text': {'@type': 'formattedText', 'text': 'hello'},
          },
        },
      },
    ),
  );
  void switchAccount(int slot, int client) {
    this.slot = slot;
    clientId = client;
    changes.add(client);
  }

  Future<void> close() async {
    await events.close();
    await changes.close();
  }
}

Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 30));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  for (final failed in [false, true]) {
    testWidgets(
      'PIN reset stays covered until all accounts leave; failure=$failed',
      (tester) async {
        SharedPreferences.setMockInitialValues({});
        final prefs = await SharedPreferences.getInstance();
        final lock = AppLockController.shared;
        lock.initialize(prefs);
        await lock.setPin('1234');
        lock.lock();
        final accounts = ResetAccounts(prefs);
        final auth = AuthManager();
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: lock),
              ChangeNotifierProvider<AccountStore>.value(value: accounts),
              ChangeNotifierProvider.value(value: auth),
            ],
            child: MaterialApp(
              theme: ThemeData(extensions: [AppColors.light]),
              home: const AppLockGate(child: Scaffold(body: Text('PRIVATE'))),
            ),
          ),
        );
        await tester.tap(
          find.text(AppStrings.t(AppStringKeys.appLockForgotPin)),
        );
        await tester.pump();
        await tester.tap(
          find.text(AppStrings.t(AppStringKeys.appLockForgotPinConfirm)),
        );
        await tester.pump();
        expect(accounts.calls, 1);
        expect(lock.locked, true);
        expect(lock.enabled, true);
        expect(find.text('PRIVATE').hitTestable(), findsNothing);
        if (failed) {
          accounts.completion.completeError(StateError('offline'));
        } else {
          accounts.completion.complete();
        }
        await tester.pumpAndSettle();
        expect(lock.enabled, failed);
        expect(
          find.text('PRIVATE').hitTestable(),
          failed ? findsNothing : findsOneWidget,
        );
        await tester.pumpWidget(const SizedBox());
        accounts.dispose();
        auth.dispose();
      },
    );
  }

  test('A/B/A isolates notes, read-later and both AI caches', () async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final scope = LocalAccountScope.forTesting(prefs, 0);
    final notes = ChatMemoryStore(prefs, scope: scope);
    final later = ReadLaterStore.forTesting()..initialize(prefs, scope: scope);
    final summary = SummaryController(prefs, scope: scope);
    final briefing = BriefingController(prefs, scope: scope);
    await notes.setNote(100, 'A private');
    await later.add(
      const ReadLaterItem(
        chatId: 100,
        messageId: 20,
        chatTitle: 'A',
        preview: 'A message',
        date: 1,
        addedAt: 1,
      ),
    );
    summary.putCache(
      chatId: 100,
      lastMessageId: 20,
      range: SummaryTimeRange.recent80,
      result: const SummaryResult(
        title: 'A summary',
        bullets: [],
        todo: '',
        raw: '',
      ),
    );
    briefing.put(
      chatId: 100,
      lastUnreadId: 20,
      result: const BriefingResult(
        headline: 'A briefing',
        forYou: [],
        fyi: [],
        skip: [],
        raw: '',
      ),
    );
    scope.activate(1);
    expect(notes.noteFor(100), null);
    expect(later.items, isEmpty);
    expect(summary.workMemoryEntries, isEmpty);
    expect(briefing.workMemoryEntries, isEmpty);
    await notes.setNote(100, 'B private');
    scope.activate(0);
    expect(notes.noteFor(100)?.text, 'A private');
    expect(later.items.single.preview, 'A message');
    expect(summary.workMemoryEntries.single.result.title, 'A summary');
    expect(briefing.workMemoryEntries.single.result.headline, 'A briefing');
    await scope.clearSlot(0);
    expect(notes.allNotes, isEmpty);
    expect(later.items, isEmpty);
    scope.activate(1);
    expect(notes.noteFor(100)?.text, 'B private');
    notes.dispose();
    later.dispose();
    summary.dispose();
    briefing.dispose();
    scope.dispose();
  });

  test(
    'ambiguous legacy data is preserved but not exposed; single account migrates once',
    () async {
      final legacy =
          '{"100":{"chatId":100,"text":"old private","updatedAt":1}}';
      SharedPreferences.setMockInitialValues({
        'ai.memory.v1': legacy,
        'drachma.accountSlots': ['0', '1'],
      });
      final prefs = await SharedPreferences.getInstance();
      final scope = LocalAccountScope.forTesting(prefs, 0);
      final notes = ChatMemoryStore(prefs, scope: scope);
      expect(notes.allNotes, isEmpty);
      scope.activate(1);
      expect(notes.allNotes, isEmpty);
      expect(prefs.getString('ai.memory.v1'), legacy);
      await prefs.setStringList('drachma.accountSlots', ['0']);
      scope.activate(0);
      expect(
        notes.allNotes,
        isEmpty,
        reason: 'Previously mixed data stays unassigned',
      );
      notes.dispose();
      scope.dispose();
      SharedPreferences.setMockInitialValues({
        'ai.memory.v1': legacy,
        'drachma.accountSlots': ['0'],
      });
      final singlePrefs = await SharedPreferences.getInstance();
      final singleScope = LocalAccountScope.forTesting(singlePrefs, 0);
      final singleNotes = ChatMemoryStore(singlePrefs, scope: singleScope);
      expect(singleNotes.noteFor(100)?.text, 'old private');
      singleScope.activate(1);
      expect(singleNotes.allNotes, isEmpty);
      singleNotes.dispose();
      singleScope.dispose();
    },
  );

  test(
    'badge requests share in-flight work and split batches at 100',
    () async {
      final barrier = Completer<List<CommunityBadgeWear>>();
      final batches = <List<int>>[];
      final resolver = CommunityBadgeWearResolver.forTesting(
        owner: () => (slot: 0, clientId: 10),
        owns: (s, c) => true,
        lookup: (chat, users) {
          batches.add(users);
          return batches.length == 1 ? barrier.future : Future.value([]);
        },
      );
      final first = resolver.resolve(chatId: 1, userId: 1);
      await settle();
      final again = resolver.resolve(chatId: 1, userId: 1);
      final others = [
        for (var i = 2; i <= 202; i++) resolver.resolve(chatId: 1, userId: i),
      ];
      await settle();
      expect(batches, [
        [1],
      ]);
      expect(identical(first, again), true);
      barrier.complete([]);
      await Future.wait([first, again, ...others]);
      expect(batches.map((b) => b.length), [1, 100, 100, 1]);
      expect(batches.expand((b) => b).toSet().length, 202);
      expect(resolver.pendingCount, 0);
      resolver.dispose();
    },
  );

  test('invalidated badge request cannot fill a replacement cache', () async {
    final barrier = Completer<List<CommunityBadgeWear>>();
    var calls = 0;
    final resolver = CommunityBadgeWearResolver.forTesting(
      owner: () => (slot: 0, clientId: 10),
      owns: (s, c) => true,
      lookup: (chat, users) {
        calls++;
        return calls == 1 ? barrier.future : Future.value([]);
      },
    );
    final old = resolver.resolve(chatId: 1, userId: 1);
    await settle();
    resolver.invalidateCurrentAccount();
    expect(await old, null);
    final fresh = resolver.resolve(chatId: 1, userId: 1);
    barrier.complete([]);
    await fresh;
    expect(calls, 2);
    expect(resolver.cachedCount, 1);
    resolver.dispose();
  });

  Future<SmartReplyController> makeReply(
    ReplyRuntime runtime,
    Future<String> Function(String, List<String>) generate, {
    void Function(SummaryController)? onSummary,
    bool simulateConsent = true,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final scope = LocalAccountScope.forTesting(prefs, 0);
    final summary =
        (simulateConsent
              ? _OptedInReplySummary(prefs, scope)
              : SummaryController(prefs, scope: scope))
          ..apiKey = 'synthetic'
          ..useCustomConfig = true
          ..enabled = true;
    onSummary?.call(summary);
    final kb = KnowledgeBaseStore(prefs);
    final reply =
        SmartReplyController(
            prefs: prefs,
            summary: summary,
            knowledgeBase: kb,
            scope: scope,
            runtime: runtime,
            replyGenerator: generate,
          )
          ..enabled = true
          ..mode = SmartReplyMode.auto
          ..start();
    addTearDown(() async {
      reply.dispose();
      summary.dispose();
      kb.dispose();
      scope.dispose();
      await runtime.close();
    });
    return reply;
  }

  testWidgets(
    'private reply options are exclusive and automatic sending requires confirmation',
    (tester) async {
      final runtime = ReplyRuntime();
      late SummaryController summary;
      final smart = await makeReply(
        runtime,
        (_, __) async => 'reply',
        onSummary: (value) => summary = value,
      );
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      addTearDown(theme.dispose);
      String label(String key) => AppStrings.t(key);
      await tester.pumpWidget(
        MultiProvider(
          providers: [
            ChangeNotifierProvider.value(value: theme),
            ChangeNotifierProvider.value(value: smart),
            ChangeNotifierProvider.value(value: summary),
            ChangeNotifierProvider.value(value: smart.knowledgeBase),
          ],
          child: const MaterialApp(home: SmartReplySettingsView()),
        ),
      );
      await tester.pumpAndSettle();
      final modeGroup = find.byType(RadioGroup<SmartReplyBehavior>);
      expect(
        tester.widget<RadioGroup<SmartReplyBehavior>>(modeGroup).groupValue,
        SmartReplyBehavior.auto,
      );
      await tester.tap(find.text(label('aiReplyModeSuggest')));
      await tester.pumpAndSettle();
      expect(smart.behavior, SmartReplyBehavior.suggest);

      final auto = find.text(label('aiReplyModeAuto'));
      await tester.tap(auto);
      await tester.pumpAndSettle();
      expect(smart.behavior, SmartReplyBehavior.suggest);
      await tester.tap(
        find.text(label(AppStringKeys.countryPickerCancel)).last,
      );
      await tester.pumpAndSettle();
      expect(smart.behavior, SmartReplyBehavior.suggest);

      await tester.tap(auto);
      await tester.pumpAndSettle();
      await tester.tap(find.text(label('aiReplyModeAuto')).last);
      await tester.pumpAndSettle();
      expect(smart.behavior, SmartReplyBehavior.auto);
      await tester.tap(find.text(label('aiReplyModeOff')));
      await tester.pumpAndSettle();
      expect(smart.behavior, SmartReplyBehavior.off);
      expect(prefs.getBool('ai.personal.reply.account.0'), false);
      expect(prefs.getString('ai.personal.mode.account.0'), 'suggest');
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  test(
    'a personal key and old reply toggles never authorize Telegram updates',
    () async {
      final runtime = ReplyRuntime();
      var generated = 0;
      final reply = await makeReply(runtime, (_, __) async {
        generated++;
        return 'unexpected';
      }, simulateConsent: false);
      runtime.message(100, 20);
      await settle();
      expect(reply.available, isFalse);
      expect(generated, 0);
      expect(runtime.requests, isEmpty);
    },
  );

  test(
    'changing AI configuration discards an in-flight automatic reply',
    () async {
      final runtime = ReplyRuntime();
      final result = Completer<String>();
      late SummaryController summary;
      var generating = false;
      await makeReply(runtime, (_, __) {
        generating = true;
        return result.future;
      }, onSummary: (value) => summary = value);
      runtime.message(100, 20);
      await settle();
      expect(generating, true);
      summary.enabled = false;
      summary.enabled = true;
      result.complete('stale reply');
      await settle();
      expect(
        runtime.requests.where((r) => r.request['@type'] == 'sendMessage'),
        isEmpty,
      );
    },
  );

  test(
    'late A reply cannot send after A/B/A; stale suggestions cannot send',
    () async {
      final runtime = ReplyRuntime();
      final barrier = Completer<String>();
      final reply = await makeReply(runtime, (_, __) => barrier.future);
      runtime.message(100, 20);
      await settle();
      runtime.switchAccount(1, 11);
      runtime.switchAccount(0, 10);
      barrier.complete('A secret reply');
      await settle();
      expect(
        runtime.requests.where((r) => r.request['@type'] == 'sendMessage'),
        isEmpty,
      );
      final stale = SmartReplySuggestion(
        chatId: 100,
        replyText: 'old',
        replyToMessageId: 20,
        at: DateTime.now(),
        accountSlot: 1,
        clientId: 11,
        generation: 0,
      );
      expect(await reply.sendSuggestion(stale), false);
    },
  );

  test(
    'burst reserves capacity before gate; same chat cannot duplicate',
    () async {
      final runtime = ReplyRuntime()..gate = Completer<void>();
      final barriers = <Completer<String>>[];
      await makeReply(runtime, (_, __) {
        final b = Completer<String>();
        barriers.add(b);
        return b.future;
      });
      for (var i = 0; i < 20; i++) runtime.message(100 + i, 20 + i);
      runtime.message(100, 999);
      await settle();
      expect(
        runtime.requests.where((r) => r.request['@type'] == 'getChat').length,
        2,
      );
      runtime.gate!.complete();
      await settle();
      expect(barriers.length, 2);
      for (final b in barriers) b.complete('reply');
      await settle();
      expect(
        runtime.requests
            .where((r) => r.request['@type'] == 'sendMessage')
            .length,
        2,
      );
      expect(runtime.requests.every((r) => r.client == 10), true);
    },
  );
}
