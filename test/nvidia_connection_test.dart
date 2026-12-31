import 'dart:convert';
import 'dart:io';

import 'package:Kelivo/core/providers/model_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart'
    show ProviderConfig, SettingsProvider;
import 'package:Kelivo/core/services/api/chat_api_service.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk.dart';
import 'package:Kelivo/navo/access.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ai/client/connect_model.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Settings extends Fake implements SettingsProvider {
  @override
  final providerConfigs = <String, ProviderConfig>{};
  @override
  bool get hasOnlyNvidiaPlaceholder => true;
  @override
  bool hasCustomNvidia = false;
  ProviderConfig? saved;
  @override
  Future<void> saveInitialModel(ProviderConfig config) async => saved = config;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final platform in [
    TargetPlatform.iOS,
    TargetPlatform.android,
    TargetPlatform.windows,
    TargetPlatform.macOS,
  ]) {
    testWidgets(
      'NVIDIA personal key, editable model and invalid selection on $platform',
      (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = Size(
          platform == TargetPlatform.iOS ? 340 : 980,
          740,
        );
        addTearDown(t.view.reset);
        final settings = _Settings();
        var opened = false;
        await t.pumpWidget(
          MaterialApp(
            theme: ThemeData(platform: platform),
            home: Scaffold(
              body: ConnectModel(
                settings: settings,
                openProviders: () {
                  opened = true;
                },
                openBudget: () async {},
              ),
            ),
          ),
        );
        final dropdown = find.byKey(const ValueKey('ai-provider'));
        await t.tap(dropdown);
        await t.pumpAndSettle();
        await t.ensureVisible(find.text('NVIDIA').last);
        await t.tap(find.text('NVIDIA').last);
        await t.pumpAndSettle();
        expect(find.text(ProviderConfig.nvidiaBaseUrl), findsOneWidget);
        final start = find.byKey(const ValueKey('ai-connect-start'));
        final key = find.byKey(const ValueKey('ai-key'));
        final model = find.byKey(const ValueKey('ai-model'));
        await t.ensureVisible(model);
        expect(
          t.widget<TextField>(model).controller!.text,
          ProviderConfig.nvidiaModel,
        );
        Future<void> save() async {
          await t.ensureVisible(start);
          await t.pumpAndSettle();
          await t.tap(start);
          await t.pumpAndSettle();
        }

        await save();
        expect(settings.saved, isNull);
        await t.enterText(key, 'dummy-test');
        await t.enterText(model, 'nvidia/nv-embedqa-mistral-7b-v2');
        await save();
        expect(settings.saved, isNull);
        await t.enterText(model, 'another/custom-chat');
        await save();
        expect(settings.saved!.id, 'NVIDIA');
        expect(settings.saved!.models, ['another/custom-chat']);
        expect(settings.saved!.baseUrl, ProviderConfig.nvidiaBaseUrl);
        expect(opened, isFalse);
        settings.hasCustomNvidia = true;
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ConnectModel(
                settings: settings,
                openProviders: () {
                  opened = true;
                },
                openBudget: () async {},
              ),
            ),
          ),
        );
        await t.tap(dropdown);
        await t.pumpAndSettle();
        await t.tap(find.text('NVIDIA').last);
        await t.pumpAndSettle();
        expect(key, findsNothing);
        await t.tap(find.byKey(const ValueKey('ai-manage-nvidia')));
        expect(opened, isTrue);
        expect(t.takeException(), isNull);
      },
    );
  }

  test(
    'NVIDIA model listing and chat use bearer authentication and separate reasoning from text',
    () async {
      SharedPreferences.setMockInitialValues({});
      final temp = Directory.systemTemp.createTempSync('nv-preset-');
      final access = ClientAccess(
        directory: temp,
        namespace: 'test',
        isCurrent: () => true,
        reserve: () => true,
      )..activate();
      final before = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() async {
        HttpOverrides.global = before;
        access.revoke();
        if (await temp.exists()) await temp.delete(recursive: true);
      });
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      final preset = ProviderConfig.defaultsFor('NVIDIA');
      expect(ProviderManager.modelListPath(preset), '/v1/models');
      expect(
        ProviderManager.connectionTestUrl(preset, ProviderConfig.nvidiaModel),
        'https://integrate.api.nvidia.com/v1/chat/completions',
      );
      final nv = preset.copyWith(
        apiKey: 'fixture',
        baseUrl: 'http://127.0.0.1:${server.port}/v1',
      );
      final calls = <String>[];
      final auth = <String?>[];
      final body = <Map>[];
      server.listen((r) async {
        // Only the local fixture triggers the optional Ollama discovery probe.
        if (r.uri.path == '/api/tags') {
          await r.drain<void>();
          r.response.statusCode = HttpStatus.notFound;
          await r.response.close();
          return;
        }
        calls.add(r.uri.path);
        auth.add(r.headers.value('authorization'));
        final res = r.response;
        if (r.method == 'GET') {
          await r.drain<void>();
          res.headers.contentType = ContentType.json;
          res.write(
            jsonEncode({
              'object': 'list',
              'data': [
                {
                  'id': ProviderConfig.nvidiaModel,
                  'object': 'model',
                  'owned_by': 'nvidia',
                },
              ],
            }),
          );
        } else {
          body.add(jsonDecode(await utf8.decoder.bind(r).join()) as Map);
          if (auth.last != 'Bearer fixture') {
            res.statusCode = HttpStatus.unauthorized;
            res.headers.contentType = ContentType.json;
            res.write('{"error":{"message":"unauthorized"}}');
            await res.close();
            return;
          }
          res.headers.contentType = ContentType('text', 'event-stream');
          for (final delta in [
            {'reasoning_content': 'hidden'},
            {'content': 'hello'},
          ]) {
            res.write(
              'data: ${jsonEncode({
                'choices': [
                  {'index': 0, 'delta': delta},
                ],
              })}\n\n',
            );
          }
          res.write(
            'data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n',
          );
        }
        await res.close();
      });
      final models = await ProviderManager.listModels(nv).timeout(
        const Duration(seconds: 8),
        onTimeout: () => throw StateError("model list timeout $calls"),
      );
      expect(models.map((e) => e.id), [ProviderConfig.nvidiaModel]);
      final events = await ChatApiService.sendMessageStream(
        config: nv,
        modelId: nv.models.single,
        messages: const [
          {'role': 'user', 'content': 'hi'},
        ],
      ).timeout(const Duration(seconds: 8)).toList();
      expect(calls, ['/v1/models', '/v1/chat/completions']);
      expect(auth, ['Bearer fixture', 'Bearer fixture']);
      expect(body.single['model'], ProviderConfig.nvidiaModel);
      expect(body.single['stream'], isTrue);
      expect(events.whereType<TextDelta>().map((e) => e.text).join(), 'hello');
      final wrong = nv.copyWith(apiKey: 'wrong-fixture');
      await expectLater(
        ChatApiService.sendMessageStream(
          config: wrong,
          modelId: wrong.models.single,
          messages: const [
            {'role': 'user', 'content': 'test'},
          ],
        ).toList(),
        throwsA(predicate((e) => e.toString().contains('401'))),
      );
      expect(calls.last, '/v1/chat/completions');
      expect(auth.last, 'Bearer wrong-fixture');
    },
  );
}
