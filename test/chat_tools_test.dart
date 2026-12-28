import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ai/ai_gateway.dart';
import 'package:navo/auth/local_account_scope.dart';
import 'package:navo/chat/poll_composer_view.dart';
import 'package:navo/chat_tools/tools_store.dart';
import 'package:navo/chat_tools/tools_ui.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/l10n/app_localizations.dart';
import 'package:navo/summary/summary_controller.dart';
import 'package:navo/tdlib/td_models.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late LocalAccountScope scope;
  late ToolsStore store;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    scope = LocalAccountScope.forTesting(prefs, 1);
    store = ToolsStore.test(prefs, scope);
  });
  tearDown(() {
    store.dispose();
    scope.dispose();
  });
  test(
    'an injected key and unclaimed old key never authorize a request',
    () async {
      await prefs.setString('summary.apiKey', 'synthetic-legacy');
      await prefs.setBool('summary.enabled', true);
      final ctrl = SummaryController(prefs, scope: scope);
      addTearDown(ctrl.dispose);
      expect(ctrl.hasConfiguration, isFalse);
      final denied = throwsA(
        isA<AiGatewayException>().having(
          (e) => e.kind,
          'kind',
          AiErrorKind.notConfigured,
        ),
      );
      await expectLater(AiGateway.testConnection(ctrl), denied);
      await expectLater(
        AiGateway.complete(controller: ctrl, system: '', user: ''),
        denied,
      );
      await expectLater(
        AiGateway.streamComplete(
          controller: ctrl,
          system: '',
          user: '',
        ).drain<void>(),
        denied,
      );
      expect(ctrl.aiUsageRequests, 0);
      expect(await ctrl.claimLegacy(), isTrue);
      expect(prefs.containsKey('summary.apiKey'), isFalse);
      expect(ctrl.effectiveApiKey, 'synthetic-legacy');
      ctrl.aiRequestsPaused = true;
      expect(ctrl.tryReserveAiRequest(), isFalse);
      ctrl.aiRequestsPaused = false;
      expect(ctrl.tryReserveAiRequest(), isTrue);
      scope.activate(2);
      expect(ctrl.effectiveApiKey, isEmpty);
      expect(ctrl.aiUsageRequests, 0);
      scope.activate(1);
      await Future<void>.delayed(Duration.zero);
      expect(ctrl.aiUsageRequests, 1);
      expect(ctrl.effectiveApiKey, 'synthetic-legacy');
      await scope.clearSlot(1);
      expect(ctrl.hasConfiguration, isFalse);
      expect(
        await const FlutterSecureStorage().read(key: 'ai.personal.account.1'),
        isNull,
      );
    },
  );
  test(
    'old request and character ceilings do not block personal usage',
    () async {
      await prefs.setInt(scope.key('ai.personal.limit'), 1);
      await prefs.setInt(scope.key('ai.usage.requests'), 801);
      await prefs.setInt(scope.key('ai.usage.chars'), 3000001);
      final ctrl = SummaryController(prefs, scope: scope);
      addTearDown(ctrl.dispose);
      expect(ctrl.tryReserveAiRequest(), isTrue);
      expect(ctrl.aiUsageRequests, 802);
      expect(ctrl.aiUsageChars, 3000001);
      ctrl.aiRequestsPaused = true;
      expect(ctrl.tryReserveAiRequest(), isFalse);
      expect(ctrl.aiUsageRequests, 802);
    },
  );

  test('no secrets in plain settings, fails closed after switch', () async {
    final ctrl = SummaryController(prefs, scope: scope);
    addTearDown(ctrl.dispose);
    final save = ctrl.storePersonal(
      baseUrl: 'https://example.org/v1',
      model: 'm',
      apiKey: 'synthetic-key',
    );
    scope.activate(9);
    expect(await save, isFalse);
    expect(ctrl.hasConfiguration, isFalse);
    expect(
      prefs.getKeys().any(
        (k) => prefs.get(k).toString().contains('synthetic-key'),
      ),
      isFalse,
    );
  });
  test('price filter requires explicit RMB and dedup normalizes tracking', () {
    final r = {'word': 'Mac mini', 'cap': 3000};
    for (final t in [
      'mac mini 2999',
      'mac mini 3000元',
      'Mac mini \$2300',
      'Mac mini 2000 USD',
      'Mac mini 2999美元',
      'Mac mini 2400欧元',
    ]) {
      expect(matchesRule(r, t), false, reason: t);
    }
    expect(matchesRule(r, 'Mac Mini ¥2,999'), true);
    expect(matchesRule(r, 'mac mini 2000元'), true);
    expect(
      groupKey('a https://example.com/?a=2&utm_source=x'),
      groupKey('b https://EXAMPLE.com/?a=2'),
    );
    expect(matchesRule({...r, 'paused': true}, 'mac mini 1200元'), false);
  });
  test('per-account persistence, source revocation, edit, manual notes', () {
    final row = {
      'chat': 10,
      'id': 2,
      'date': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'text': 'mac mini 2000元',
    };
    store.changeRule('r', {'chat': 10, 'word': 'Mac mini'});
    store.ingest(row);
    store.ingest(row);
    expect(store.hits.length, 1);
    store.ingest({...row, 'text': 'other'});
    expect(store.hits, isEmpty);
    store.ingest(row);
    store.notes['10:2'] = {...row, 'note': 'mine', 'manual': true};
    store.save();
    scope.activate(2);
    expect(store.notes, isEmpty);
    expect(store.hits, isEmpty);
    scope.activate(1);
    expect(store.hits.length, 1);
    store.revoke(10);
    expect(store.notes['10:2']?['note'], 'mine');
    expect(store.notes['10:2']?['text'], isNull);
    expect(store.hits, isEmpty);
    expect(store.rules, isEmpty);
  });
  test(
    'template contains schema only and rejects executable or sensitive fields',
    () {
      const r = Recipe('People', LayoutKind.table, reverse: true, author: true);
      expect(Recipe.parse(jsonEncode(r)).toJson(), r.toJson());
      for (final entry in [
        {'script': 'run'},
        {'chat': 2},
        {'v': 2},
        {'endpoint': 'url'},
        {'filter': 'sk-demo'},
        {'layout': 'shell'},
        {'name': 'a' * 5000},
      ]) {
        expect(
          () => Recipe.parse(jsonEncode({...r.toJson(), ...entry})),
          throwsA(anything),
        );
      }
    },
  );
  test('poll drafts skip non choices, merge duplicates, and cap options', () {
    expect(pollChoices(['周六 18 点', '周日 12 点', '我都行', '周六 18 点']), [
      '周六 18 点',
      '周日 12 点',
    ]);
    expect(pollChoices(List.generate(15, (i) => 'Option $i')).length, 10);
  });
  ChatMessage msg(int id, {bool blocked = false}) => ChatMessage(
    id: id,
    isOutgoing: false,
    text: 'hello $id',
    date: 1700000000 + id * 3600,
    restrictedForTools: blocked,
  );
  test('restricted, one time and pending messages cannot become inputs', () {
    expect(eligible(msg(1, blocked: true)), false);
    expect(eligible(msg(0)), false);
    expect(
      eligible(
        ChatMessage(
          id: 8,
          isOutgoing: false,
          text: '',
          date: 0,
          isOneTimeNote: true,
        ),
      ),
      false,
    );
  });
  Widget app(Widget child) => ChangeNotifierProvider(
    create: (_) => ThemeController(prefs),
    child: MaterialApp(home: Scaffold(body: child)),
  );
  testWidgets(
    'map previews only loaded eligible messages and returns the target',
    (tester) async {
      int? id;
      await tester.pumpWidget(
        app(
          Builder(
            builder: (ctx) => TextButton(
              onPressed: () async {
                id = await timeMap(ctx, [
                  msg(1),
                  msg(2, blocked: true),
                  msg(3),
                ]);
              },
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.text('hello 2'), findsNothing);
      expect(id, isNull);
      await tester.tap(find.text('hello 3'));
      await tester.pumpAndSettle();
      expect(id, 3);
    },
  );
  testWidgets('poll prefill stays editable and never sends on opening', (
    tester,
  ) async {
    await tester.pumpWidget(
      app(
        const PollComposerView(
          question: 'When?',
          choices: ['Sat', 'Sun', 'Mon'],
        ),
      ),
    );
    expect(find.text('Mon'), findsOneWidget);
    await tester.enterText(find.byType(TextField).first, 'Pick one');
    expect(find.text('Pick one'), findsOneWidget);
  });
  testWidgets('original inbox is still default, tabs do not mix read states', (
    tester,
  ) async {
    await tester.pumpWidget(app(const ToolsInbox(inbox: Text('old'))));
    expect(find.text('old'), findsOneWidget);
    await tester.tap(find.text(tr('Pending')));
    await tester.pumpAndSettle();
    expect(find.text(tr('Empty')), findsOneWidget);
    await tester.tap(find.text(tr('Following')));
    await tester.pumpAndSettle();
    expect(find.text(tr('RadarHint')), findsOneWidget);
  });
  test('all supported languages have feature labels', () {
    for (final locale in [
      'en',
      'de',
      'fr',
      'es',
      'ja',
      'ko',
      'zhHans',
      'zhHant',
    ]) {
      for (final label in [
        'Organize',
        'Remember',
        'Map',
        'Following',
        'Skills',
        'Cost',
      ]) {
        final k = 'tool$label';
        expect(AppStrings.tForLocale(locale, k), isNot(k));
      }
    }
  });
  test('totals use integer cents and mark ambiguous rows unknown', () {
    expect(quantities('2人 99.90元'), (count: 2, cents: 9990));
    expect(quantities('3人还是4人 99元或88元'), (count: null, cents: null));
    expect(quantities('USD 20'), (count: null, cents: null));
    expect(quantities('¥1,029.5').cents, 102950);
  });
  testWidgets(
    'narrow organize panel supports local totals and poll draft with no model provider',
    (tester) async {
      tester.view.physicalSize = const Size(340, 690);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      List<String>? options;
      final rows = [
        for (int i = 1; i <= 3; i++)
          {
            'id': i,
            'date': 1700000000 + i,
            'text': '$i人 10.05元',
            'author': 'name',
          },
      ];
      await tester.pumpWidget(
        app(
          Builder(
            builder: (ctx) => TextButton(
              onPressed: () => showOrganizedRows(
                ctx,
                rows,
                active: () => true,
                verified: () async => true,
                jump: (_) {},
                poll: (q, choices, check) async {
                  options = choices;
                  return false;
                },
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(tr('table')));
      await tester.pumpAndSettle();
      expect(find.textContaining('30.15'), findsOneWidget);
      await tester.ensureVisible(find.text(tr('Draft')));
      await tester.tap(find.text(tr('Draft')));
      await tester.pumpAndSettle();
      expect(options?.length, 3);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('ten thousand loaded messages build a bounded map', (
    tester,
  ) async {
    final data = List.generate(10000, (i) => msg(i + 1));
    await tester.pumpWidget(
      app(
        Builder(
          builder: (ctx) => TextButton(
            onPressed: () => timeMap(ctx, data),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.textContaining('10000'), findsWidgets);
    expect(
      find.byType(LinearProgressIndicator).evaluate().length,
      lessThan(40),
    );
  });

  test('strict amounts, rule edits, topic and template boundaries', () {
    expect(quantities('2人民币').count, isNull);
    expect(quantities('退款 90 元').cents, isNull);
    expect(quantities('-¥10').cents, isNull);
    expect(priceCap('2,999.50'), 2999.5);
    for (final bad in ['3,20', 'NaN', '1e4', '2.333', '0', '-99']) {
      expect(priceCap(bad), isNull);
    }
    final row = source(
      ChatMessage(
        id: 22,
        chatId: -3,
        text: '报名 2人',
        date: DateTime.now().millisecondsSinceEpoch ~/ 1000,
        isOutgoing: false,
        forumTopicId: 7,
      ),
      -3,
      'Events',
      null,
    );
    expect(row['topic'], 7);
    store.changeRule('r', {'word': '报名', 'chat': -3});
    store.ingest(row);
    store.changeRule('r', {'word': '报名', 'chat': -3, 'paused': true});
    expect(store.hits.length, 1);
    store.changeRule('r', {'word': '其他', 'chat': -3});
    expect(store.hits, isEmpty);
    final r = const Recipe('task-list', LayoutKind.list).toJson();
    expect(Recipe.parse(jsonEncode(r)).name, 'task-list');
    for (final bad in [
      {'ai': 'true'},
      {'filter': null},
      {'v': 1.0},
      {'reverse': 0},
    ]) {
      expect(
        () => Recipe.parse(jsonEncode({...r, ...bad})),
        throwsFormatException,
      );
    }
  });
  Future<void> openTool(
    WidgetTester t,
    VoidCallback Function(BuildContext) onOpen,
  ) async {
    await t.pumpWidget(
      app(
        Builder(
          builder: (c) =>
              TextButton(onPressed: onOpen(c), child: const Text('Open')),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
  }

  testWidgets(
    'time bucket lets the user jump to a later message, including links',
    (t) async {
      int? target;
      final data = [
        for (var i = 1; i <= 3; i++)
          ChatMessage(
            id: i,
            text: 'https://test.invalid/$i',
            date: 1700000000 + i,
            isOutgoing: false,
          ),
      ];
      await openTool(
        t,
        (c) => () async {
          target = await timeMap(c, data);
        },
      );
      await t.tap(find.text(AppStrings.t('sharedMediaLinks')));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip(tr('MoreMessages')));
      await t.pumpAndSettle();
      expect(target, isNull);
      await t.tap(find.text('https://test.invalid/3'));
      await t.pumpAndSettle();
      expect(target, 3);
    },
  );
  testWidgets(
    'checklist survives layout changes and editing recalculates totals locally',
    (t) async {
      final rows = <Json>[
        {
          'chat': -1,
          'id': 1,
          'date': 1700000000,
          'text': '2人 10元',
          'author': 'Z',
        },
      ];
      await openTool(
        t,
        (c) =>
            () => showOrganizedRows(
              c,
              rows,
              active: () => true,
              verified: () async => true,
              jump: (_) {},
            ),
      );
      await t.tap(find.byType(Checkbox));
      await t.pumpAndSettle();
      await t.tap(find.text(tr('table')));
      await t.pumpAndSettle();
      await t.tap(find.text('2人 10元'));
      await t.pumpAndSettle();
      await t.tap(find.text(AppStrings.t('messageActionEdit')));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField), '3人 35.25元');
      await t.pumpAndSettle();
      await t.tap(find.text(AppStrings.t('chatAdminsSave')));
      await t.pumpAndSettle();
      expect(find.textContaining('¥35.25'), findsOneWidget);
      expect(rows.single['text'], '2人 10元');
      await t.tap(find.text(tr('list')));
      await t.pumpAndSettle();
      expect(t.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
      expect(find.text('3人 35.25元'), findsOneWidget);
    },
  );
  testWidgets(
    'narrow inbox keeps radar results ahead of 100 rules and clears selection',
    (t) async {
      t.view.physicalSize = const Size(320, 610);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(() {
        tools.rules.clear();
        tools.hits.clear();
        tools.notes.clear();
      });
      for (var i = 1; i <= 100; i++) {
        tools.rules['r$i'] = {
          'word': 'topic $i',
          'chat': -i,
          'title': 'channel $i',
        };
      }
      final row = {
        'chat': -1,
        'id': 1,
        'date': 1700000000,
        'text': 'Offer',
        'title': 'channel 1',
      };
      tools.hits['a'] = row;
      tools.notes['-1:1'] = {
        ...row,
        'note': 'buy milk',
        'kind': 0,
        'done': true,
      };
      await t.pumpWidget(app(const ToolsInbox(inbox: Text('old'))));
      await t.tap(find.text(tr('Pending')));
      await t.pumpAndSettle();
      expect(find.text('buy milk'), findsNothing);
      await t.tap(find.textContaining(AppStrings.t('checklistMarkDone')));
      await t.pumpAndSettle();
      expect(find.text('buy milk'), findsOneWidget);
      await t.tap(find.text(tr('Following')));
      await t.pumpAndSettle();
      expect(find.text('topic 1'), findsNothing);
      expect(find.text('Offer'), findsOneWidget);
      await t.tap(find.byType(Checkbox).last);
      await t.pumpAndSettle();
      expect(find.text('${tr("AI")} · 1'), findsOneWidget);
      await t.tap(find.byIcon(Icons.close));
      await t.pumpAndSettle();
      await t.tap(find.textContaining(tr('Rules')));
      await t.pumpAndSettle();
      expect(find.text('topic 1'), findsOneWidget);
      expect(find.text('topic 100'), findsNothing);
      await t.enterText(find.byType(TextField), 'topic 100');
      await t.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'topic 100'), findsOneWidget);
    },
  );
  testWidgets(
    'map drag is preview only and filtering clears the selected period',
    (t) async {
      int? result;
      await openTool(
        t,
        (c) => () async {
          result = await timeMap(c, List.generate(48, (i) => msg(i + 1)));
        },
      );
      await t.drag(find.byType(Slider), const Offset(-160, 0));
      await t.pumpAndSettle();
      expect(result, isNull);
      await t.tap(find.text(tr('Mention')));
      await t.pumpAndSettle();
      expect(find.byType(Slider), findsNothing);
      expect(find.text(tr('Empty')), findsOneWidget);
    },
  );
  testWidgets(
    'large text and keyboard allow reaching save in narrow watch form',
    (t) async {
      t.view.physicalSize = const Size(320, 600);
      t.view.devicePixelRatio = 1;
      t.view.viewInsets = const FakeViewPadding(bottom: 300);
      t.platformDispatcher.textScaleFactorTestValue = 1.6;
      addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
      addTearDown(t.view.resetPhysicalSize);
      addTearDown(t.view.resetDevicePixelRatio);
      addTearDown(t.view.resetViewInsets);
      await openTool(
        t,
        (c) =>
            () => watchTopic(c, -1, 'My favorite channel'),
      );
      await t.enterText(find.byType(TextField).last, '-5');
      await t.pumpAndSettle();
      expect(find.text(tr('PriceError')), findsOneWidget);
      final save = find.ancestor(
        of: find.text(AppStrings.t('chatAdminsSave')),
        matching: find.byType(NavoGlassButton),
      );
      expect(t.widget<NavoGlassButton>(save).onPressed, isNull);
      // Disabled glass controls ignore pointer input. Validate the corrected
      // form before checking reachability at the same keyboard inset.
      await t.enterText(find.byType(TextField).first, 'watch');
      await t.enterText(find.byType(TextField).last, '5');
      await t.pumpAndSettle();
      expect(find.text(tr('PriceError')), findsNothing);
      expect(t.widget<NavoGlassButton>(save).onPressed, isNotNull);
      await t.ensureVisible(find.text(AppStrings.t('chatAdminsSave')));
      await t.pumpAndSettle();
      expect(
        find.text(AppStrings.t('chatAdminsSave')).hitTestable(),
        findsOneWidget,
      );
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'skill saves to this account and applies immediately, no model needed',
    (t) async {
      tools.initialize(prefs);
      addTearDown(tools.recipes.clear);
      Recipe? result;
      await openTool(
        t,
        (c) => () async {
          result = await skills(c, const Recipe('', LayoutKind.list));
        },
      );
      await t.tap(find.text(tr('SaveSkill')));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, 'Shopping');
      await t.enterText(find.byType(TextField).last, 'coupon');
      await t.tap(find.text(label(LayoutKind.links)).last);
      await t.pumpAndSettle();
      await t.ensureVisible(find.text(tr('Apply')));
      await t.pumpAndSettle();
      await t.tap(find.text(tr('Apply')));
      await t.pumpAndSettle();
      expect(result?.name, 'Shopping');
      expect(result?.filter, 'coupon');
      expect(result?.layout, LayoutKind.links);
      expect(tools.recipes.keys, ['Shopping']);
      expect(result?.ai, false);
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'source removal while editing clears derived text and keeps manual notes safe',
    (t) async {
      tools.initialize(prefs);
      addTearDown(tools.notes.clear);
      final row = <String, dynamic>{
        'chat': -2,
        'id': 6,
        'text': 'original',
        'note': 'original',
        'title': 'Group',
        'kind': 0,
        'date': 1700000000,
      };
      tools.notes['-2:6'] = row;
      await openTool(
        t,
        (c) =>
            () => editNote(c, row),
      );
      await t.tap(find.text(tr('Tomorrow')));
      await t.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      tools.removeSource(-2, 6);
      tools.save();
      await t.pumpAndSettle();
      expect(find.text('original'), findsNothing);
      expect(find.text(tr('Lost')), findsOneWidget);
      expect(find.text(AppStrings.t('chatAdminsSave')), findsNothing);
      expect(t.takeException(), isNull);
    },
  );

  testWidgets(
    'renaming a paused watch keeps it paused and releases the old keyword',
    (t) async {
      tools.initialize(prefs);
      addTearDown(tools.rules.clear);
      tools.rules['-1:old'] = {
        'chat': -1,
        'title': 'Channel',
        'word': 'old',
        'paused': true,
      };
      await openTool(
        t,
        (c) =>
            () => watchTopic(c, -1, 'Channel', id: '-1:old'),
      );
      await t.enterText(find.byType(TextField).first, 'new');
      await t.enterText(find.byType(TextField).last, '2,590.50');
      await t.pumpAndSettle();
      await t.ensureVisible(find.text(AppStrings.t('chatAdminsSave')));
      await t.tap(find.text(AppStrings.t('chatAdminsSave')));
      await t.pumpAndSettle();
      expect(tools.rules.keys, ['-1:new']);
      expect(tools.rules.values.single['paused'], true);
      expect(tools.rules.values.single['cap'], 2590.5);
      expect(t.takeException(), isNull);
      await t.pump(const Duration(seconds: 4));
    },
  );
}
