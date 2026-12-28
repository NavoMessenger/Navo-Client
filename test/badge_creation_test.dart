import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Kelivo/core/models/media_creation.dart';
import 'package:Kelivo/core/providers/settings_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/intl.dart';
import 'package:navo/ai/client/client_coordinator.dart';
import 'package:navo/ai/telegram/preferences.dart';
import 'package:navo/ai/telegram/runtime.dart';
import 'package:navo/auth/account_store.dart';
import 'package:navo/auth/local_account_scope.dart';
import 'package:navo/community_passport/badge_account.dart';
import 'package:navo/community_passport/badge_ai_session.dart';
import 'package:navo/community_passport/badge_creation.dart';
import 'package:navo/community_passport/community_badge_models.dart';
import 'package:navo/community_passport/community_badge_reference.dart';
import 'package:navo/community_passport/community_badge_studio.dart';
import 'package:navo/community_passport/community_passport_views.dart';
import 'package:navo/resource/owner_session_store.dart';
import 'package:navo/summary/summary_controller.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _base = {
  'title': '摄影周年章',
  'tagline': '四季相伴',
  'supply': 500,
  'expires_days': 30,
  'purpose': 'anniversary',
  'distribution': 'public',
  'recommended': ['supply', 'expires_days'],
  'art': 'Gold camera surrounded by laurel leaves',
};
const _text = TaskModel('studio', 'test', 'Local', 'slot');
const _supply = BadgeStudioField.supply, _tagline = BadgeStudioField.tagline;

class _Account extends BadgeAccount {
  _Account()
    : super(
        AccountSummary(slot: 2, userId: 22, name: 'Badge owner', phone: ''),
      );
  @override
  bool valid = true;
  @override
  int get client => 12;
  @override
  Future<void> requireOwner(int chatId) async {
    check();
  }

  @override
  Future<bool> authorize({
    bool fresh = false,
    Future<bool> Function(Uri)? manualStart,
  }) async => true;
}

class _Ai implements BadgeAiSession {
  int draws = 0, requests = 0;
  final response = Completer<String>();
  bool noModels = false;
  @override
  Future<BadgeModels> models() async => noModels
      ? const BadgeModels(null, null, null, 0, 0)
      : const BadgeModels(_text, 'Image test', 'local', 0, 1);
  @override
  Future<BadgeProposal> propose({
    required TaskModel model,
    required String request,
    required bool create,
    required Map<String, Object> context,
  }) async {
    requests++;
    return BadgeProposal.parse(
      create ? jsonEncode(_base) : await response.future,
      create: create,
      request: request,
    );
  }

  @override
  Future<CommunityBadgeReference> draw(
    String id,
    String prompt,
    CommunityBadgeReference? reference,
  ) async {
    draws++;
    expect(prompt, contains('Gold camera'));
    return CommunityBadgeReference.restore(
      'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    )!;
  }

  @override
  void dispose() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Services extends BadgeStudioServices {
  BadgeImageSource? chosen;
  @override
  Future<CommunityBadgeReference?> choose(
    BuildContext context,
    BadgeImageSource source,
    BadgeAiSession session,
    bool Function() current,
  ) async {
    expect(current(), isTrue);
    chosen = source;
    return CommunityBadgeReference.restore(
      'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
    );
  }

  final ai = _Ai();
  bool failOnce = false;
  final keys = <String>[];
  Map<String, dynamic>? saved;
  @override
  BadgeAiSession assistant(BadgeAccount account, SummaryController summary) =>
      ai;
  @override
  Future<CommunityBadgeStudioDraft?> load(int chat, int owner) async =>
      saved == null
      ? null
      : CommunityBadgeStudioDraft.fromJson({'revision': 2, 'payload': saved});
  @override
  Future<CommunityBadgeStudioDraft> save(
    int chat,
    int owner,
    int revision,
    int step,
    Map<String, dynamic> payload,
  ) async {
    expect(owner, 22);
    saved = payload;
    return CommunityBadgeStudioDraft.fromJson({
      'revision': revision + 1,
      'payload': payload,
    });
  }

  @override
  Future<void> check(int chat, int owner) async {
    expect(owner, 22);
  }

  @override
  Future<CommunityBadgeArtworkJob> upload(
    int chat,
    int owner,
    String key,
    String artwork,
  ) async {
    keys.add(key);
    if (failOnce && keys.length == 1) throw StateError('offline');
    return const CommunityBadgeArtworkJob(
      id: 'art',
      status: 'completed',
      drafts: [
        CommunityBadgeArtworkDraft(
          id: 'emblem',
          url: 'https://example.invalid/badge.png',
        ),
      ],
    );
  }
}

Future<void> _open(
  WidgetTester t,
  _Services svc, {
  double width = 390,
  TargetPlatform platform = TargetPlatform.iOS,
}) async {
  final prefs = await SharedPreferences.getInstance();
  final theme = ThemeController(prefs);
  final summary = SummaryController(
    prefs,
    scope: LocalAccountScope.forTesting(prefs, 2),
    integrated: true,
  );
  addTearDown(summary.dispose);
  addTearDown(theme.dispose);
  final account = _Account();
  await OwnerSessionStore.save(22, 'mock', '', 4102444800);
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = Size(width, 820);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: theme),
        ChangeNotifierProvider.value(value: summary),
      ],
      child: MaterialApp(
        theme: ThemeData(platform: platform),
        home: CommunityBadgeStudioView(
          services: svc,
          account: account,
          chatId: -100,
          title: 'Photography',
          username: 'photo',
          isChannel: false,
        ),
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 150));
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await tester.ensureVisible(target);
  await tester.pump();
  await tester.tap(target);
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
}

class _OnlyLocal extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) {
          if (uri.host != '127.0.0.1') throw StateError('external_request');
          return 'DIRECT';
        };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    final old = Intl.defaultLocale;
    Intl.defaultLocale = 'zh_CN';
    addTearDown(() => Intl.defaultLocale = old);
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
  });
  test('creation keeps literal values and filters recommendations', () {
    final p = BadgeProposal.parse(
      jsonEncode(_base),
      create: true,
      request: '周年限量 200 枚，开放 14 天',
    );
    expect(p.fields[_supply], 200);
    expect(p.fields[BadgeStudioField.expiry], 14);
    expect(p.recommended, isEmpty);
    expect(p.purpose, CommunityBadgePurpose.anniversary);
    for (final purpose in CommunityBadgePurpose.values) {
      final result = BadgeProposal.parse(
        jsonEncode({..._base, 'purpose': purpose.name}),
        create: true,
        request: 'badge',
      );
      expect(result.purpose, purpose);
      expect(result.recommended, contains(_supply));
    }
  });

  test('rejects invalid settings, privilege changes and malformed edits', () {
    for (final output in [
      '{}',
      '[]',
      'bad',
      '{"supply":9}',
      '{"supply":100001}',
      '{"supply":true}',
      '{"expires_days":-1}',
      '{"expires_days":1.5}',
      '{"distribution":"everyone"}',
      '{"title":""}',
      '{"ton_testnet":true}',
      '{"promote":true}',
      '{"issue":true}',
      '{"allow_join":true}',
      '{"theme":"unknown"}',
    ]) {
      expect(
        () => BadgeProposal.parse(output, create: false, request: 'edit'),
        throwsFormatException,
        reason: output,
      );
    }
    expect(
      () => BadgeProposal.parse(
        jsonEncode(_base),
        create: true,
        request: '限量 5 枚',
      ),
      throwsFormatException,
    );
    expect(
      BadgeProposal.parse(
        '{"supply":100}',
        create: false,
        request: '数量改为100枚',
      ).art,
      isNull,
    );
  });

  test('per-field edits survive late answers and undo, including ABA', () {
    final h = BadgeChangeHistory()..recommended.add(_supply);
    final first = h.snapshot();
    h.manual(_tagline);
    expect(
      h.apply(
        {_supply: 500, _tagline: 'new'},
        {_supply: 100, _tagline: 'old'},
        first,
      ),
      {_supply: 100},
    );
    expect(h.undo(), {_supply: 500});
    expect(h.recommended, contains(_supply));
    h.apply(
      {_supply: 500, _tagline: 'new'},
      {_supply: 100, _tagline: 'short'},
      h.snapshot(),
    );
    h.manual(_supply);
    h.manual(_supply);
    expect(h.undo(), {_tagline: 'new'});
    expect(h.undo(), isEmpty);
  });

  test(
    'studio only accepts the active AI account and rejects delayed results after switching back',
    () async {
      final prefs = await SharedPreferences.getInstance();
      final scope = LocalAccountScope.forTesting(prefs, 1);
      final global = SummaryController(prefs, scope: scope, integrated: true);
      final account = _Account();
      final mismatch = BadgeAiSession(account, global);
      await expectLater(mismatch.owner(), throwsStateError);
      mismatch.dispose();
      scope.activate(2);
      final ai = BadgeAiSession(account, global);
      expect(await ai.owner(), same(global));
      scope.activate(1);
      await expectLater(ai.owner(), throwsStateError);
      scope.activate(2);
      await expectLater(ai.owner(), throwsStateError);
      expect(global.aiUsageRequests, 0);
      ai.dispose();
      global.dispose();
      scope.dispose();
    },
  );

  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.android,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    testWidgets(
      'one description creates preview on $platform and retry reuses the upload',
      (t) async {
        final svc = _Services()..failOnce = true;
        await _open(
          t,
          svc,
          width:
              [TargetPlatform.macOS, TargetPlatform.windows].contains(platform)
              ? 1024
              : 375,
          platform: platform,
        );
        expect(find.text('使用已有图片'), findsOneWidget);
        await _tap(t, find.text('周年纪念'));
        await t.enterText(
          find.byType(TextField).first,
          '纪念周年，限量 200 枚，开放 14 天',
        );
        await t.pump();
        await _tap(t, find.text('AI 生成徽章'));
        expect(svc.ai.requests, 1);
        expect(svc.ai.draws, 1);
        await _tap(t, find.text('重试上传'));
        expect(svc.keys, hasLength(2));
        expect(svc.keys.toSet(), hasLength(1));
        expect(svc.ai.draws, 1);
        expect(find.text('摄影周年章'), findsWidgets);
        expect(find.text('200 枚'), findsOneWidget);
        await t.pump(const Duration(seconds: 2));
        expect(svc.saved?['expires_days'], 14);
        expect(svc.saved?['artwork_job_id'], 'art');
        expect(t.takeException(), isNull);
        await t.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'legacy preview, pending edit, manual priority and undo do not redraw',
    (t) async {
      final svc = _Services()
        ..saved = {
          'badge_title': 'Original',
          'tagline': 'Old',
          'supply': 500,
          'expires_days': 30,
          'artwork_job_id': 'art',
          'selected_artwork_id': 'emblem',
          'artwork_drafts': [
            {'id': 'emblem', 'url': 'https://example.invalid/badge.png'},
          ],
        };
      await _open(t, svc);
      expect(svc.ai.requests, 0);
      expect(find.text('Original'), findsWidgets);
      await t.enterText(find.byType(TextField).last, '简介改短，改成 100 枚');
      await _tap(t, find.byIcon(Icons.arrow_circle_up_rounded));
      expect(svc.ai.requests, 1);
      await _tap(t, find.byKey(const ValueKey('badge-setting-supply')));
      await _tap(t, find.text('1000'));
      svc.ai.response.complete('{"tagline":"Short","supply":100}');
      await t.pump();
      await t.pump(const Duration(seconds: 2));
      expect(svc.saved?['supply'], 1000);
      expect(svc.saved?['tagline'], 'Short');
      await _tap(t, find.text('撤销'));
      await t.pump(const Duration(seconds: 2));
      expect(svc.saved?['tagline'], 'Old');
      expect(svc.saved?['supply'], 1000);
      expect(svc.ai.draws, 0);
      expect(svc.keys, isEmpty);
      await t.pumpWidget(const SizedBox());
    },
  );
  for (final source in [BadgeImageSource.file, BadgeImageSource.library]) {
    testWidgets(
      'existing artwork via $source bypasses generation with no image model',
      (t) async {
        final svc = _Services()..ai.noModels = true;
        await _open(t, svc);
        await _tap(t, find.text('贡献感谢'));
        await _tap(t, find.text('使用已有图片'));
        await t.pump(const Duration(milliseconds: 500));
        await _tap(
          t,
          find.text(source == BadgeImageSource.file ? '从文件选择' : 'AI 助手素材库'),
        );
        await t.pump(const Duration(milliseconds: 500));
        await t.pump(const Duration(seconds: 2));
        expect(svc.chosen, source);
        expect(svc.saved?['distribution'], 'targeted');
        expect(svc.keys, hasLength(1));
        expect(svc.ai.draws, 0);
        expect(svc.ai.requests, 0);
        expect(find.text('更换图片'), findsOneWidget);
        await t.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets('refusing to broaden the audience keeps other approved edits', (
    t,
  ) async {
    final svc = _Services()
      ..saved = {
        'badge_title': 'Thanks',
        'distribution': 'targeted',
        'supply': 500,
        'expires_days': 30,
        'artwork_job_id': 'art',
        'selected_artwork_id': 'emblem',
        'artwork_drafts': [
          {'id': 'emblem', 'url': 'https://example.invalid/badge.png'},
        ],
      };
    await _open(t, svc);
    await t.enterText(find.byType(TextField).last, '改为公开，限量 200 枚');
    await _tap(t, find.byIcon(Icons.arrow_circle_up_rounded));
    svc.ai.response.complete('{"distribution":"public","supply":200}');
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('改为公开领取？'), findsOneWidget);
    Navigator.of(t.element(find.text('改为公开领取？'))).pop(false);
    await t.pump();
    await t.pump(const Duration(milliseconds: 500));
    await t.pump();
    expect(find.text('200 枚'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    expect(svc.saved?['distribution'], 'targeted');
    expect(svc.saved?['supply'], 200);
    await t.pumpWidget(const SizedBox());
  });

  test('real text and image transports use only the active account', () async {
    PackageInfo.setMockInitialValues(
      appName: 'Navo',
      packageName: 'im.navo.test',
      version: '1',
      buildNumber: '1',
      buildSignature: '',
    );
    final base = await Directory.systemTemp.createTemp('navo-badge-test-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => base.path);
    final prefs = await SharedPreferences.getInstance();
    final global = SummaryController(
      prefs,
      scope: LocalAccountScope.forTesting(prefs, 2),
      integrated: true,
    );
    final ai = BadgeAiSession(_Account(), global);
    final listener = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final url = 'http://127.0.0.1:${listener.port}/v1';
    final calls = <String>[];
    final sub = listener.listen((req) async {
      final payload = jsonDecode(await utf8.decoder.bind(req).join()) as Map;
      calls.add(req.uri.path);
      expect(req.headers.value('authorization'), 'Bearer badge-fake');
      if (req.uri.path.endsWith('generations')) {
        expect(payload['prompt'], contains('Gold camera'));
        req.response.headers.contentType = ContentType.json;
        req.response.write(
          jsonEncode({
            'data': [
              {
                'b64_json':
                    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
              },
            ],
          }),
        );
      } else {
        expect(payload['tools'], isNull);
        expect(payload['messages'].last['content'], contains('gold medal'));
        req.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        final delta = jsonEncode({
          'choices': [
            {
              'index': 0,
              'delta': {'content': jsonEncode(_base)},
              'finish_reason': null,
            },
          ],
        });
        req.response.write(
          'data: $delta\n\ndata: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n',
        );
      }
      await req.response.close();
    });
    try {
      await HttpOverrides.runWithHttpOverrides(() async {
        expect(await ai.owner(), same(global));
        global.saveCustomConfiguration(
          baseUrl: url,
          model: 'badge-chat',
          apiKey: 'badge-fake',
        );
        global.enabled = true;
        await TelegramRuntime.load(global);
        await ai.use((session, settings, owner) async {
          expect(session.access.namespace, 'navo.ai.v1.2');
          const id = 'badge-test-image';
          await settings.setProviderConfig(
            id,
            ProviderConfig(
              id: id,
              name: 'Badge image',
              enabled: true,
              providerType: ProviderKind.openai,
              apiKey: 'badge-fake',
              baseUrl: url,
              models: const ['gpt-image-1'],
              modelOverrides: const {
                'gpt-image-1': {'type': 'image'},
              },
            ),
          );
          await settings.setCreationModel(CreationModelSlot.image, (
            providerKey: id,
            modelId: 'gpt-image-1',
          ));
        });
        final selected = await ai.models();
        expect(selected.text?.id, 'badge-chat');
        expect(selected.imageId, isNotNull);
        final proposal = await ai.propose(
          model: selected.text!,
          request: 'gold medal',
          create: true,
          context: {'community': 'demo'},
        );
        final art = await ai.draw(selected.imageId!, proposal.art!, null);
        expect(art.bytes, isNotEmpty);
        expect(calls, ['/v1/chat/completions', '/v1/images/generations']);
        expect(global.aiUsageRequests, 2);
        global.accountScope.activate(1);
        expect(global.aiUsageRequests, 0);
        await expectLater(ai.models(), throwsStateError);
        expect(calls, hasLength(2));
      }, _OnlyLocal());
    } finally {
      await sub.cancel();
      await listener.close(force: true);
      ai.dispose();
      await ClientCoordinator.instance.finishIdleTasks();
      global.dispose();
      messenger.setMockMethodCallHandler(channel, null);
      await base.delete(recursive: true);
    }
  });
}
