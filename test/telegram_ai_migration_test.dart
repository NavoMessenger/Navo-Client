import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:navo/ai/telegram/records.dart';
import 'package:navo/ai/telegram/archive.dart';
import 'package:navo/ai/telegram/sources.dart';
import 'package:navo/summary/summary_api.dart';
import 'package:navo/ai/briefing/briefing_api.dart';
import 'package:navo/ai/smart_reply/smart_reply_api.dart';
import 'package:navo/ai/briefing/briefing_controller.dart';
import 'package:navo/ai/memory/memory_store.dart';
import 'package:navo/theme/app_theme.dart';
import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:navo/summary/summary_controller.dart';
import 'package:navo/ai/telegram/runtime.dart';
import 'package:navo/ai/telegram/preferences.dart';
import 'package:navo/ai/smart_reply/smart_reply_controller.dart';
import 'package:navo/ai/ai_gateway.dart';
import 'package:navo/auth/local_account_scope.dart';
import 'package:navo/ai/client/client_coordinator.dart';

class _Loopback extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context)
        ..findProxy = (uri) {
          if (uri.host != '127.0.0.1') throw StateError('nonlocal request');
          return 'DIRECT';
        };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late LocalAccountScope scope;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    scope = LocalAccountScope.forTesting(prefs, 5);
  });
  test(
    'rules require reapproval on funding change and records are scoped',
    () async {
      final t = TelegramPreferences(prefs, scope, () {});
      const a = TaskModel('a', 'model', 'test', 'account1'),
          b = TaskModel('a', 'model', 'test', 'account2');
      await t.select(a);
      await t.write({
        'auto': true,
        'rules': {'3': 'auto'},
      });
      await t.select(b, task: TelegramTask.translate);
      expect(t.automation, isTrue);
      await t.select(b);
      expect(t.automation, isFalse);
      expect(t.values['rules'], isEmpty);
      final record = {
        'id': 12,
        'at': 100,
        'key': 'test',
        'task': 'summary',
        'chat': 2,
        'text': 'sample',
        'title': 'fixture',
        'sources': [
          [12, 'digest'],
        ],
      };
      await t.archive(record);
      await t.archive(record);
      expect(t.records, hasLength(1));
      scope.activate(6);
      expect(t.records, isEmpty);
      expect(t.defaultModel, isNull);
      scope.activate(5);
      await t.removeRecord('test');
      expect(TelegramPreferences(prefs, scope, () {}).records, isEmpty);
    },
  );
  test(
    'exact Telegram mention entities use UTF-16 offsets and reject stale updates',
    () {
      bool match(String text, int offset, int len, [int? id]) =>
          SmartReplyController.mentioned(
            {
              'text': text,
              'entities': [
                {
                  'offset': offset,
                  'length': len,
                  'type': id == null
                      ? {'@type': 'textEntityTypeMention'}
                      : {'@type': 'textEntityTypeMentionName', 'user_id': id},
                },
              ],
            },
            9,
            {'@self'},
          );
      expect(match('🌏 @Self', 3, 5), isTrue);
      expect(match('🌏 @Self2', 3, 6), isFalse);
      expect(match('name', 0, 4, 9), isTrue);
      expect(match('name', 0, 4, 10), isFalse);
      expect(match('name', 0, 5, 9), isFalse);
      expect(SmartReplyController.fresh(0), isFalse);
    },
  );
  test(
    'cold tasks share activation and reach only the selected personal endpoint',
    () async {
      PackageInfo.setMockInitialValues(
        appName: 'Navo',
        packageName: 'im.navo.test',
        version: '1',
        buildNumber: '1',
        buildSignature: '',
      );
      final base = await Directory.systemTemp.createTemp('navo-cold-');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (call) async => base.path,
          );
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final s = SummaryController(prefs, scope: scope, integrated: true);
      final requests = <Map>[];
      server.listen((req) async {
        requests.add(jsonDecode(await utf8.decoder.bind(req).join()) as Map);
        expect(req.headers.value('authorization'), 'Bearer synthetic-secret');
        req.response.headers.contentType = ContentType(
          'text',
          'event-stream',
          charset: 'utf-8',
        );
        req.response.write(
          'data: {"choices":[{"index":0,"delta":{"content":"hello"},"finish_reason":null}]}\n\ndata: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n',
        );
        await req.response.close();
      });
      try {
        s.saveCustomConfiguration(
          baseUrl: 'http://127.0.0.1:${server.port}/v1',
          model: 'demo-chat',
          apiKey: 'synthetic-secret',
        );
        s.enabled = true;
        await HttpOverrides.runWithHttpOverrides(() async {
          await Future.wait([TelegramRuntime.load(s), TelegramRuntime.load(s)]);
          expect(s.telegram.defaultModel?.id, 'demo-chat');
          expect(s.aiUsageRequests, 0);
          final response = await AiGateway.complete(
            controller: s,
            task: TelegramTask.translate,
            system: 'translate',
            user: 'sample',
          );
          expect(response, 'hello');
          expect(s.aiUsageRequests, 1);
          expect(requests, hasLength(1));
          expect(requests.single['tools'], isNull);
          final draft = await AiGateway.complete(
            controller: s,
            task: TelegramTask.draft,
            system: 'write a reply',
            user: 'decline politely',
          );
          expect(draft, 'hello');
          expect(requests.last['messages'], [
            {'role': 'system', 'content': 'write a reply'},
            {'role': 'user', 'content': 'decline politely'},
          ]);
          expect(s.aiUsageRequests, 2);
          const messages = [
            Evidence(
              -2,
              3,
              null,
              'hash',
              'PRIVATE GROUP',
              'direct synthetic text',
              1,
              800001,
            ),
          ];
          final lines = chatModelLines(messages);
          expect(
            await SummaryApi.summarizeStream(
              controller: s,
              lines: lines,
              languageCode: 'en',
            ).join(),
            'hello',
          );
          expect(
            await BriefingApi.generateFullStream(
              controller: s,
              lines: lines,
              languageCode: 'en',
              unreadCount: 1,
            ).join(),
            'hello',
          );
          expect(
            await SmartReplyApi.generate(
              controller: s,
              languageCode: 'en',
              targetMessage: messages.single.snippet,
              contextLines: const [],
            ),
            'hello',
          );
          expect(s.aiUsageRequests, 5);
          for (final request in requests.skip(2)) {
            final body = jsonEncode(request['messages']);
            expect(body, contains('direct synthetic text'));
            expect(body, isNot(contains('800001')));
            expect(body, isNot(contains('PRIVATE GROUP')));
            expect(request['tools'], isNull);
          }
          s.aiRequestsPaused = true;
          await expectLater(
            AiGateway.complete(
              controller: s,
              system: 'test',
              user: 'no network',
            ),
            throwsA(isA<AiGatewayException>()),
          );
          expect(requests, hasLength(5));
        }, _Loopback());
      } finally {
        await server.close(force: true);
        await ClientCoordinator.instance.finishIdleTasks();
        s.dispose();
        await base.delete(recursive: true);
      }
    },
  );

  test(
    'encrypted record backup rejects different account, password, or modified data',
    () async {
      final record = {
        'task': 'briefing',
        'chat': -8,
        'id': 11,
        'title': 'room',
        'text': 'mock text',
        'at': 22,
        'key': '123',
        'sources': [
          [11, 'digest'],
        ],
        'rules': {'1': 'auto'},
      };
      final file = await RecordBackup.encode(701, 'test password', [record]);
      final restored = await RecordBackup.decode(701, 'test password', file);
      expect(restored.single['text'], 'mock text');
      expect(restored.single.containsKey('rules'), isFalse);
      await expectLater(
        RecordBackup.decode(702, 'test password', file),
        throwsFormatException,
      );
      await expectLater(
        RecordBackup.decode(701, 'bad password', file),
        throwsA(anything),
      );
      file.last ^= 1;
      await expectLater(
        RecordBackup.decode(701, 'test password', file),
        throwsA(anything),
      );
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  for (final target in [
    TargetPlatform.iOS,
    TargetPlatform.android,
    TargetPlatform.macOS,
    TargetPlatform.windows,
  ]) {
    testWidgets('archive and selection without requests on $target', (
      tester,
    ) async {
      tester.view.physicalSize =
          target == TargetPlatform.iOS || target == TargetPlatform.android
          ? const Size(320, 568)
          : const Size(780, 610);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final owner = SummaryController(prefs, scope: scope, integrated: true);
      addTearDown(owner.dispose);
      final palette =
          target == TargetPlatform.iOS || target == TargetPlatform.windows
          ? AppColors.dark
          : AppColors.light;
      final record = {
        'task': 'briefing',
        'chat': -8,
        'id': 11,
        'title': 'Test group',
        'text': 'mock text',
        'at': 22,
        'key': '123',
        'sources': [
          [11, 'digest'],
        ],
      };
      await owner.telegram.archive(record);
      Future<void> pump(Widget page) async {
        await tester.pumpWidget(
          MultiProvider(
            providers: [
              ChangeNotifierProvider.value(value: owner),
              ChangeNotifierProvider(
                create: (_) => BriefingController(prefs, scope: scope),
              ),
              ChangeNotifierProvider(
                create: (_) => ChatMemoryStore(prefs, scope: scope),
              ),
            ],
            child: MaterialApp(
              theme: ThemeData(
                platform: target,
                extensions: [palette],
                brightness: palette == AppColors.dark
                    ? Brightness.dark
                    : Brightness.light,
              ),
              home: Builder(
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(
                    context,
                  ).copyWith(textScaler: TextScaler.linear(1.35)),
                  child: page,
                ),
              ),
            ),
          ),
        );
        await tester.pump(const Duration(milliseconds: 400));
      }

      await pump(const TelegramRecordsPage());
      await tester.ensureVisible(find.text('Test group'));
      await tester.tap(find.text('Test group'));
      await tester.pumpAndSettle();
      expect(find.text('mock text'), findsOneWidget);
      await pump(
        const AnalysisPage([
          Evidence(-8, 11, null, 'digest', 'Test group', 'text'),
        ], question: 'sample'),
      );
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      expect(
        tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value,
        isTrue,
      );
      expect(owner.aiUsageRequests, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
