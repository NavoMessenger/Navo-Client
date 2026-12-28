import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Kelivo/core/models/provider_oauth.dart';
import 'package:Kelivo/core/providers/hotkey_provider.dart';
import 'package:Kelivo/core/providers/instruction_injection_provider.dart';
import 'package:Kelivo/core/providers/settings_provider.dart'
    show ProviderConfig, SettingsProvider;
import 'package:Kelivo/core/providers/world_book_provider.dart';
import 'package:Kelivo/core/services/api/chat_api_service.dart';
import 'package:Kelivo/core/services/api/stream/stream_chunk.dart';
import 'package:Kelivo/core/services/auth/claude_oauth_request.dart';
import 'package:Kelivo/core/services/auth/codex_request.dart';
import 'package:Kelivo/core/services/auth/oauth_cancellation.dart';
import 'package:Kelivo/core/services/auth/oauth_pkce.dart';
import 'package:Kelivo/core/services/auth/provider_oauth_adapter.dart';
import 'package:Kelivo/core/services/auth/provider_oauth_service.dart'
    show ProviderOAuthService;
import 'package:Kelivo/core/services/auth/subscription_probe.dart';
import 'package:Kelivo/navo/access.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:jose/jose.dart';
import 'package:navo/ai/client/client_store.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../packages/kelivo_client/test/support/business_preferences_test_harness.dart';

class _Accounts extends Fake implements SettingsProvider {
  @override
  final providerConfigs = <String, ProviderConfig>{};
  @override
  bool get hasAnyActiveModel =>
      providerConfigs.values.any((c) => c.enabledModels.isNotEmpty);
  @override
  String? currentModelProvider;
  @override
  String? currentModelId;
  @override
  Future<void> setCurrentModel(String key, String model) async {
    currentModelProvider = key;
    currentModelId = model;
  }

  @override
  Future<void> setProviderConfig(String key, ProviderConfig config) async {
    providerConfigs[key] = config;
  }
}

// Keep real request routing, headers, streaming and cancellation. Only the
// final socket is redirected to a test server, with no external fallback.
class _FixtureNetwork extends HttpOverrides {
  _FixtureNetwork(this.host, this.port);
  final String host;
  final int port;
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _FixtureClient(super.createHttpClient(context), host, port);
}

class _FixtureClient extends Fake implements HttpClient {
  _FixtureClient(this.inner, this.host, this.port);
  final HttpClient inner;
  final String host;
  final int port;
  @override
  set connectionTimeout(Duration? timeout) => inner.connectionTimeout = timeout;
  @override
  set idleTimeout(Duration timeout) => inner.idleTimeout = timeout;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    if (url.origin != 'https://$host') throw StateError('Unexpected origin');
    return inner.openUrl(
      method,
      url.replace(scheme: 'http', host: '127.0.0.1', port: port),
    );
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory folder;
  late ClientAccess owner;
  late int reservations, allowance;
  late bool paused;
  setUp(() async {
    reservations = 0;
    allowance = 1000;
    paused = false;
    folder = await Directory.systemTemp.createTemp('navo-login-');
    owner = ClientAccess(
      directory: await Directory('${folder.path}/data').create(),
      namespace: 'fixture',
      isCurrent: () => true,
      reserve: () => ++reservations <= allowance,
      paused: () => paused,
    )..activate();
  });
  tearDown(() async {
    owner.revoke();
    await folder.delete(recursive: true);
  });

  test(
    'Closing the AI view during chat startup discards late preference reads',
    () async {
      final storage = await BusinessPreferencesTestHarness.create();
      addTearDown(storage.dispose);
      final session = await storage.open();
      final instructions = InstructionInjectionProvider(
        preferences: session.preferences,
      );
      final books = WorldBookProvider(preferences: session.preferences);
      final pending = Future.wait([
        instructions.initialize(),
        books.initialize(),
      ]);
      instructions.dispose();
      books.dispose();
      await pending;
    },
  );

  test('usage fallbacks retain a five-hour window without duplicates', () {
    final modern = parseClaudeOAuthUsage({
      'five_hour': {'resets_at': '2026-12-01T12:00:00Z'},
      'limits': [
        {'kind': 'session', 'percent': 34},
      ],
    });
    expect(modern.windows.single.usedPercent, 34);
    final raw = {
      'usages': {
        'limit_5h': {'used_ratio': 0.35},
      },
    };
    final fallback = parseKimiUsage(raw);
    expect(fallback.windows.single.duration, const Duration(hours: 5));
    expect(fallback.windows.single.usedPercent, 35);
    final both = parseKimiUsage({
      ...raw,
      'limits': [
        {
          'window': {'duration': 300, 'timeUnit': 'MINUTE'},
          'detail': {'used': 2, 'limit': 10},
        },
      ],
    });
    expect(both.windows.single.usedPercent, 20);
  });

  test(
    'subscription checks require actual text and a successful completion',
    () async {
      for (final chunks in <List<StreamChunk>>[
        [const Finish()],
        [const TextDelta(id: 't', text: 'partial')],
        [
          const TextDelta(id: 't', text: 'blocked'),
          const Finish(finishReason: 'error'),
        ],
      ]) {
        await expectLater(
          requireSubscriptionReply(Stream.fromIterable(chunks)),
          throwsA(isA<ProviderOAuthException>()),
        );
      }
    },
  );

  test('Only subscription control traffic is exempt from the chat budget', () {
    void send(String method, String url, {bool control = true}) =>
        owner.beforeRequest(
          http.Request(method, Uri.parse(url)),
          oauthControl: control,
        );
    const token = 'https://auth.kimi.com/api/oauth/token';
    for (var i = 0; i < 40; i++) {
      send('POST', token);
    }
    send('POST', 'https://platform.claude.com/v1/oauth/token');
    send('GET', 'https://api.anthropic.com/api/oauth/usage');
    expect(reservations, 0);
    send('POST', token, control: false);
    send('GET', token);
    send('POST', token.replaceFirst('.com/', '.com:8001/'));
    send('POST', token.replaceFirst('.com/', '.com.invalid/'));
    send('POST', 'https://api.anthropic.com/v1/messages');
    send('POST', 'https://api.kimi.com/coding/v1/chat/completions');
    expect(reservations, 6);
    paused = true;
    expect(() => send('POST', token), throwsStateError);
    paused = false;
    owner.revoke();
    expect(() => send('POST', token), throwsStateError);
  });

  for (final (provider, protocol, path) in [
    (OAuthProvider.kimi, 'openai', '/coding/v1/chat/completions'),
    (OAuthProvider.kimi, 'anthropic', '/coding/v1/messages'),
    (OAuthProvider.claude, 'anthropic', '/v1/messages'),
  ]) {
    test(
      '${provider.name} $protocol discovery, stream, usage and catalog failure',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final settings = _Accounts();
        final service = ProviderOAuthService.instance..bind(settings);
        addTearDown(() => service.unbind(settings));
        final host = Uri.parse(provider.baseUrl).host;
        owner.networkProxy = _FixtureNetwork(host, server.port);
        final model = provider == OAuthProvider.kimi
            ? 'kimi-for-coding'
            : 'claude-sonnet-4-6';
        final config = ProviderConfig(
          id: 'oauth_${provider.name}_test',
          enabled: true,
          name: provider.displayName,
          apiKey: '',
          baseUrl: provider.baseUrl,
          oauthProvider: provider,
          oauthCredentials: ProviderOAuthCredentials(
            accessToken: 'fixture',
            refreshToken: 'refresh',
            sessionId: 'session',
            expiresAt: DateTime.now().add(const Duration(hours: 1)),
          ),
        );
        settings.providerConfigs[config.id] = config;
        var usageReads = 0;
        var exhausted = false;
        var catalog = true;
        int? refused;
        var posts = 0;
        server.listen((request) async {
          final response = request.response;
          final data = await utf8.decoder.bind(request).join();
          final endpoint = request.uri.path;
          expect(request.headers.value('authorization'), 'Bearer fixture');
          response.headers.contentType = ContentType.json;
          if (endpoint.endsWith('/usage') || endpoint.endsWith('/usages')) {
            usageReads++;
          }
          if (endpoint.endsWith('/models')) {
            response.write(
              jsonEncode({
                'data': [
                  if (catalog) {'id': model, 'protocol': protocol},
                ],
              }),
            );
          } else if (endpoint == '/api/oauth/usage') {
            response.write('{"five_hour":{"utilization":28}}');
          } else if (endpoint == '/coding/v1/usages') {
            response.write('{"usages":{"limit_5h":{"used_ratio":0.28}}}');
          } else if (endpoint == path && request.method == 'POST') {
            posts++;
            expect(request.headers.value('user-agent'), 'Navo');
            if (provider == OAuthProvider.claude) {
              expect(request.headers.value('x-api-key'), isNull);
              expect(
                request.headers.value('anthropic-beta'),
                contains(claudeOAuthBeta),
              );
              expect(request.uri.queryParameters['beta'], 'true');
            } else if (protocol == 'anthropic') {
              expect(request.headers.value('x-api-key'), 'fixture');
            }
            if (refused != null) {
              response.statusCode = refused;
              response.write(
                exhausted
                    ? '{"error":{"code":"insufficient_quota","message":"No quota"}}'
                    : '{"error":{"message":"not authorized"}}',
              );
              await response.close();
              return;
            }
            final body = jsonDecode(data) as Map;
            expect(body['stream'], true);
            expect(body['model'], model);
            expect(body.toString(), contains('Reply only with OK.'));
            expect(body.toString(), isNot(contains('fixture')));
            response.headers.contentType = ContentType('text', 'event-stream');
            if (protocol == 'openai') {
              response.write(
                'data: {"choices":[{"index":0,"delta":{"content":"OK"},"finish_reason":"stop"}]}\n\ndata: [DONE]\n\n',
              );
            } else {
              response.write(
                'event: content_block_start\ndata: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}\n\nevent: content_block_delta\ndata: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"OK"}}\n\nevent: content_block_stop\ndata: {"type":"content_block_stop","index":0}\n\nevent: message_delta\ndata: {"type":"message_delta","delta":{"stop_reason":"end_turn"},"usage":{"output_tokens":2}}\n\nevent: message_stop\ndata: {"type":"message_stop"}\n\n',
              );
            }
          } else {
            response.statusCode = 404;
          }
          await response.close();
        });
        allowance = 1;
        await service.syncModels(config.id);
        expect(settings.currentModelId, model);
        expect(settings.currentModelProvider, config.id);
        final saved = settings.providerConfigs[config.id]!;
        expect(reservations, 0);
        expect(saved.apiKey, isEmpty);
        if (provider == OAuthProvider.kimi) {
          expect(saved.modelOverrides[model]['apiProtocol'], protocol);
          final other = protocol == 'anthropic' ? 'openai' : 'anthropic';
          final legacy = saved.copyWith(
            modelOverrides: {
              model: {'oauthProtocol': other},
            },
          );
          expect(legacy.subscriptionProtocol(model)?.name, other);
          final mixed = saved.copyWith(
            modelOverrides: {
              model: {'oauthProtocol': other, 'apiProtocol': protocol},
            },
          );
          final reopened = ProviderConfig.fromJson(
            jsonDecode(jsonEncode(mixed.toJson())),
          );
          expect(reopened.subscriptionProtocol(model)?.name, protocol);
        }
        expect(posts, 0);
        await checkSubscriptionModel(saved, model, 'test-$protocol');
        expect(posts, 1);
        final usage = await service.fetchUsage(saved);
        expect(usage.windows.first.usedPercent, closeTo(28, 0.01));
        expect(service.cachedUsage(saved), same(usage));
        expect(reservations, 1);
        expect(usageReads, 1);
        allowance = 1000;
        final updated = Completer<void>();
        void onUpdate() {
          if (!updated.isCompleted &&
              !identical(service.cachedUsage(saved), usage)) {
            updated.complete();
          }
        }

        service.addListener(onUpdate);
        addTearDown(() => service.removeListener(onUpdate));
        await requireSubscriptionReply(
          ChatApiService.sendMessageStream(
            config: saved,
            modelId: model,
            conversationId: 'test',
            messages: const [
              {'role': 'user', 'content': 'Reply only with OK.'},
            ],
          ),
        );
        await updated.future.timeout(const Duration(seconds: 4));
        service.refreshAfterChat(saved);
        await Future<void>.delayed(const Duration(milliseconds: 35));
        expect(usageReads, 2);
        expect(posts, 2);
        expect(reservations, 2);
        // An authorization or plan refusal must never trigger a billable fallback.
        for (final code in [403, 429]) {
          refused = code;
          final previous = posts;
          await expectLater(
            checkSubscriptionModel(saved, model, 'rejected-$code'),
            throwsA(
              isA<ProviderOAuthException>()
                  .having((e) => e.statusCode, 'status', code)
                  .having(
                    (e) => e.kind,
                    'reason',
                    ProviderOAuthFailure.requestRejected,
                  ),
            ),
          );
          expect(posts, previous + 1);
          expect(settings.providerConfigs[config.id]!.apiKey, isEmpty);
        }
        exhausted = true;
        final beforeQuota = posts;
        await expectLater(
          checkSubscriptionModel(saved, model, 'quota'),
          throwsA(
            isA<ProviderOAuthException>().having(
              (e) => e.kind,
              'failure',
              ProviderOAuthFailure.quotaExceeded,
            ),
          ),
        );
        expect(posts, beforeQuota + 1);
        catalog = false;
        await expectLater(
          service.syncModels(config.id),
          throwsA(isA<ProviderOAuthException>()),
        );
        expect(settings.providerConfigs[config.id]!.models, [model]);
      },
    );
  }

  for (final provider in [OAuthProvider.kimi, OAuthProvider.claude]) {
    test(
      '${provider.name} refresh is shared, persisted on the owner and usable after reopen',
      () async {
        FlutterSecureStorage.setMockInitialValues({});
        final settings = _Accounts();
        var renewals = 0;
        final service = ProviderOAuthService(
          clientFactory: (c) => MockClient((req) async {
            final claude = provider == OAuthProvider.claude;
            expect(
              req.url.host,
              claude ? 'platform.claude.com' : 'auth.kimi.com',
            );
            expect(req.method, 'POST');
            final payload = claude
                ? jsonDecode(req.body) as Map
                : req.bodyFields;
            expect(payload['refresh_token'], 'old-refresh');
            expect(payload['grant_type'], 'refresh_token');
            renewals++;
            await Future<void>.delayed(Duration.zero);
            return http.Response(
              '{"access_token":"new-bearer","refresh_token":"new-refresh","expires_in":3600}',
              200,
            );
          }),
        )..bind(settings);
        addTearDown(() {
          service.unbind(settings);
          service.dispose();
        });
        final config = ProviderConfig(
          id: provider.name,
          name: provider.displayName,
          enabled: true,
          apiKey: '',
          baseUrl: provider.baseUrl,
          oauthProvider: provider,
          models: const ['model'],
          oauthCredentials: ProviderOAuthCredentials(
            sessionId: 'account',
            accessToken: 'old-bearer',
            refreshToken: 'old-refresh',
            accountId: 'account',
            email: 'fixture@example.org',
            organizationId: 'org',
            deviceId: 'device',
            expiresAt: DateTime.now().subtract(const Duration(minutes: 1)),
          ),
        );
        settings.providerConfigs[config.id] = config;
        final resolved = await Future.wait([
          service.resolve(config),
          service.resolve(config),
        ]);
        expect(renewals, 1);
        expect(
          resolved.map((c) => c.oauthCredentials?.accessToken),
          everyElement('new-bearer'),
        );
        final stored = settings.providerConfigs[config.id]!;
        expect(stored.apiKey, isEmpty);
        expect(stored.oauthCredentials?.refreshToken, 'new-refresh');
        final vault = AccountAiVault(folder, 1);
        const key = 'provider_configs_v1';
        await vault.write({
          key: jsonEncode({stored.id: stored.toJson()}),
        });
        final bytes = await File(
          '${vault.directory.path}/services.bin',
        ).readAsBytes();
        expect(latin1.decode(bytes), isNot(contains('new-bearer')));
        expect(latin1.decode(bytes), isNot(contains('new-refresh')));
        expect(await AccountAiVault(folder, 2).read(), isEmpty);
        final reopened = await AccountAiVault(folder, 1).read();
        final restored = ProviderConfig.fromJson(
          jsonDecode(reopened[key] as String)[stored.id],
        );
        settings.providerConfigs[stored.id] = restored;
        expect(
          (await service.resolve(restored)).oauthCredentials?.accessToken,
          'new-bearer',
        );
        expect(renewals, 1);
        expect(restored.oauthCredentials?.deviceId, 'device');
        expect(restored.models, ['model']);
      },
    );
  }

  for (final provider in [OAuthProvider.kimi, OAuthProvider.claude]) {
    test(
      '${provider.name} uses subscription for chat, blocks foreign origins and account changes',
      () async {
        final settings = _Accounts();
        final service = ProviderOAuthService()..bind(settings);
        addTearDown(() {
          service.unbind(settings);
          service.dispose();
        });
        final config = ProviderConfig(
          id: provider.name,
          name: provider.displayName,
          enabled: true,
          apiKey: '',
          baseUrl: provider.baseUrl,
          oauthProvider: provider,
          oauthCredentials: ProviderOAuthCredentials(
            accessToken: 'fixture',
            refreshToken: 'renew',
            sessionId: 'session',
            expiresAt: DateTime.now().add(const Duration(hours: 1)),
          ),
        );
        settings.providerConfigs[config.id] = config;
        var count = 0;
        final path = provider == OAuthProvider.kimi
            ? 'chat/completions'
            : 'messages';
        final endpoint = Uri.parse('${provider.baseUrl}/$path');
        final client = service.authenticatedClient(
          MockClient((request) async {
            count++;
            expect(request.url.origin, endpoint.origin);
            expect(request.url.path, endpoint.path);
            expect(request.headers['authorization'], 'Bearer fixture');
            expect(request.headers['x-api-key'], isNull);
            expect(request.headers['user-agent'], 'Navo');
            expect(request.followRedirects, isFalse);
            expect(
              jsonDecode(request.body)['messages'].single['content'],
              'hello',
            );
            return http.Response('{"id":"fixture"}', 200);
          }),
          config,
        );
        addTearDown(client.close);
        Future<http.Response> send(Uri url) => client.post(
          url,
          headers: {'content-type': 'application/json'},
          body: jsonEncode({
            'model': 'fixture',
            'messages': [
              {'role': 'user', 'content': 'hello'},
            ],
          }),
        );
        expect((await send(endpoint)).statusCode, 200);
        await expectLater(
          send(endpoint.replace(host: 'example.invalid')),
          throwsA(isA<ProviderOAuthException>()),
        );
        settings.providerConfigs.clear();
        await expectLater(
          send(endpoint),
          throwsA(isA<ProviderOAuthException>()),
        );
        expect(count, 1);
      },
    );
  }
  test(
    'Plan inference never forwards CLI headers or secondary credentials',
    () {
      final headers = {
        'Authorization': 'Bearer fixture',
        'X-Api-Key': 'other',
        'session-id': 'fixture-session',
        'x-codex-turn-state': 'private',
        'chatgpt-account-id': 'fixture-account',
        'OpenAI-Project': 'fixture-project',
      };
      final payload = <String, dynamic>{
        'model': 'fixture',
        'store': true,
        'input': 'hello',
      };
      applyCodexRequest(payload, headers, 'unused');
      expect(headers, {'Authorization': 'Bearer fixture'});
      expect(payload['store'], false);
      expect(payload['stream'], true);
      expect(payload.containsKey('prompt_cache_key'), false);
    },
  );

  test(
    'Grok device consent, profile, partial catalogs and token rotation',
    () async {
      const provider = OAuthProvider.grok;
      final adapter = GrokOAuthAdapter();
      var prompted = false;
      final wire = OAuthWire(
        MockClient((r) async {
          expect(r.followRedirects, false);
          http.Response ok(Map data) => http.Response(jsonEncode(data), 200);
          switch (r.url.path) {
            case '/.well-known/openid-configuration':
              return ok({
                'issuer': 'https://auth.x.ai',
                'token_endpoint': provider.tokenEndpoint,
              });
            case '/oauth2/device/code':
              expect(r.bodyFields['client_id'], isNotEmpty);
              expect(r.bodyFields['referrer'], 'navo');
              expect(r.bodyFields['scope'], provider.scope);
              return ok({
                'device_code': 'fixture',
                'user_code': 'ABCD',
                'verification_uri': 'https://accounts.x.ai/oauth2/device',
                'interval': 1,
              });
            case '/oauth2/token':
              final form = r.bodyFields;
              expect(form['client_id'], provider.clientId);
              final refresh = form['grant_type'] == 'refresh_token';
              expect(prompted, isTrue);
              expect(
                form[refresh ? 'refresh_token' : 'device_code'],
                refresh ? 'renew' : 'fixture',
              );
              return ok({
                'access_token': refresh ? 'second' : 'first',
                'refresh_token': 'renew',
                'expires_in': 3600,
              });
            case '/oauth2/userinfo':
              return ok({'sub': 'synthetic'});
            case '/v1/models-v2':
              return http.Response('{}', 503);
            case '/v1/models':
              expect(r.headers['authorization'], 'Bearer second');
              return ok({
                'data': [
                  {'id': 'grok-test'},
                  {'id': 'other', 'hidden': true},
                ],
              });
            default:
              fail('Unexpected request');
          }
        }),
      );
      final first = await adapter.login(wire, OAuthCancellation(), (
        prompt,
      ) async {
        prompted = true;
        expect(prompt.userCode, 'ABCD');
        expect(prompt.url.host, 'accounts.x.ai');
      });
      expect(first.accountId, 'synthetic');
      final next = await adapter.refresh(wire, first);
      expect(next.sessionId, first.sessionId);
      expect(next.accountId, first.accountId);
      expect((await adapter.models(wire, next)).single['id'], 'grok-test');
    },
  );
  test(
    'Grok never forwards a user to an untrusted verification host',
    () async {
      final wire = OAuthWire(
        MockClient(
          (r) async => http.Response(
            jsonEncode(
              r.url.path.contains('well-known')
                  ? {
                      'issuer': 'https://auth.x.ai',
                      'token_endpoint': OAuthProvider.grok.tokenEndpoint,
                    }
                  : {
                      'device_code': 'test',
                      'user_code': 'test',
                      'verification_uri_complete':
                          'https://accounts.x.ai.example.org/',
                    },
            ),
            200,
          ),
        ),
      );
      await expectLater(
        GrokOAuthAdapter().login(
          wire,
          OAuthCancellation(),
          (prompt) async => fail('unexpected launch'),
        ),
        throwsA(isA<ProviderOAuthException>()),
      );
    },
  );

  test(
    'Kimi device grant preserves the device ID through renewal, models and usage',
    () async {
      const provider = OAuthProvider.kimi;
      final adapter = KimiOAuthAdapter();
      String? device;
      var polls = 0;
      final wire = OAuthWire(
        MockClient((r) async {
          expect(r.followRedirects, isFalse);
          expect(r.headers['x-api-key'], isNull);
          expect(r.headers['user-agent'], 'Navo');
          device ??= r.headers['x-msh-device-id'];
          expect(device, isNotEmpty);
          expect(r.headers['x-msh-device-id'], device);
          http.Response ok(Map body) => http.Response(jsonEncode(body), 200);
          if (r.url.host == 'auth.kimi.com') {
            expect(r.bodyFields['client_id'], isNotEmpty);
            expect(r.bodyFields['client_id'], provider.clientId);
            if (r.url.path == '/api/oauth/device_authorization') {
              return ok({
                'device_code': 'device',
                'user_code': 'ABCD',
                'verification_uri_complete':
                    'https://www.kimi.com/code?user_code=ABCD',
                'interval': 1,
              });
            }
            expect(r.url.toString(), provider.tokenEndpoint);
            final refresh = r.bodyFields['grant_type'] == 'refresh_token';
            if (!refresh) {
              expect(r.bodyFields['device_code'], 'device');
              if (++polls == 1) {
                return http.Response('{"error":"authorization_pending"}', 400);
              }
            } else {
              expect(r.bodyFields['refresh_token'], 'renew');
            }
            return ok({
              'access_token': refresh ? 'second' : 'first',
              'refresh_token': 'renew',
              'expires_in': 3600,
            });
          }
          expect(r.url.host, 'api.kimi.com');
          expect(r.headers['authorization'], 'Bearer second');
          if (r.url.path == '/coding/v1/models') {
            return ok({
              'data': [
                {'id': 'kimi-test'},
              ],
            });
          }
          expect(r.url.path, '/coding/v1/usages');
          return ok({
            'usage': {'limit': 100, 'used': 20},
          });
        }),
      );
      final first = await adapter.login(wire, OAuthCancellation(), (
        prompt,
      ) async {
        expect(prompt.userCode, 'ABCD');
        expect(prompt.url.host, 'www.kimi.com');
        expect(prompt.browserAuthorization, isFalse);
      });
      final next = await adapter.refresh(wire, first);
      expect(polls, 2);
      expect(next.deviceId, device);
      expect(next.sessionId, first.sessionId);
      expect((await adapter.models(wire, next)).single['id'], 'kimi-test');
      expect((await adapter.usage(wire, next)).windows.first.usedPercent, 20);
    },
  );

  test(
    'Claude browser grant checks PKCE, rejects stale callbacks and renews without a key',
    () async {
      const provider = OAuthProvider.claude;
      final adapter = ClaudeOAuthAdapter();
      late Map<String, String> params;
      var exchanges = 0;
      final wire = OAuthWire(
        MockClient((r) async {
          expect(r.followRedirects, isFalse);
          expect(r.headers['x-api-key'], isNull);
          expect(r.headers['user-agent'], 'Navo');
          http.Response ok(Map body) => http.Response(jsonEncode(body), 200);
          if (r.url.path == '/v1/models') {
            expect(r.headers['authorization'], 'Bearer second');
            return ok({
              'data': [
                {'id': 'claude-test'},
              ],
            });
          }
          final body = jsonDecode(r.body) as Map;
          expect(body['client_id'], provider.clientId);
          final refresh = body['grant_type'] == 'refresh_token';
          if (refresh) {
            expect(r.url.host, 'platform.claude.com');
            expect(body['refresh_token'], 'renew');
            expect(body['scope'], provider.scope);
          } else {
            expect(r.url.toString(), provider.tokenEndpoint);
            expect(body['code'], 'fixture');
            expect(body['state'], params['state']);
            expect(body['redirect_uri'], params['redirect_uri']);
            expect(
              oauthPkceChallenge(body['code_verifier']),
              params['code_challenge'],
            );
          }
          exchanges++;
          return ok({
            'access_token': refresh ? 'second' : 'first',
            'refresh_token': 'renew',
            'expires_in': 3600,
            'account': {'uuid': 'owner', 'email_address': 'owner@example.org'},
            'organization': {'uuid': 'org'},
          });
        }),
      );
      final first = await adapter.login(wire, OAuthCancellation(), (
        prompt,
      ) async {
        expect(prompt.url.origin, 'https://claude.ai');
        expect(prompt.url.path, '/oauth/authorize');
        params = prompt.url.queryParameters;
        expect(params['client_id'], isNotEmpty);
        expect(params['scope'], 'user:profile user:inference');
        expect(params['code_challenge_method'], 'S256');
        final input = prompt.submitAuthorizationCode!;
        expect(input('fixture#other'), isFalse);
        expect(
          input('code=fixture&state=bad&state=${params["state"]}'),
          isFalse,
        );
        expect(input('http://localhost/callback?code=fixture'), isFalse);
        expect(input('fixture#${params["state"]}'), isTrue);
        expect(input('fixture'), isFalse);
      });
      final next = await adapter.refresh(wire, first);
      expect(exchanges, 2);
      expect(next.accountId, 'owner');
      expect(next.sessionId, first.sessionId);
      expect((await adapter.models(wire, next)).single['id'], 'claude-test');
      final headers = adapter.headers(next);
      final config = ProviderConfig(
        id: 'test',
        name: 'Claude',
        enabled: true,
        apiKey: '',
        baseUrl: provider.baseUrl,
        oauthProvider: provider,
        oauthCredentials: next,
      );
      final message = encodeClaudeOAuthRequest(
        {'messages': [], 'system': 'hello'},
        config,
        headers,
        'session',
      );
      expect(jsonDecode(message)['system'], [
        {'type': 'text', 'text': 'hello'},
      ]);
      expect(headers['Authorization'], 'Bearer second');
      expect(headers['User-Agent'], 'Navo');
      expect(headers.containsKey('x-app'), isFalse);
      expect(headers['anthropic-beta'], isNot(contains('fallback-credit')));
    },
  );

  test(
    'Claude automatic loopback ignores an old grant and surfaces a real denial',
    () async {
      final wire = OAuthWire(
        MockClient((r) async => fail('denial must not reach token exchange')),
      );
      final completed = <bool>[];
      final login = ClaudeOAuthAdapter().login(
        wire,
        OAuthCancellation(),
        (prompt) async {
          expect(prompt.browserAuthorization, isTrue);
        },
        launcher: (url) async {
          final callback = Uri.parse(url.queryParameters['redirect_uri']!);
          expect(callback.host, 'localhost');
          for (final stale in [true, false]) {
            final request = callback.replace(
              queryParameters: {
                'state': stale ? 'old' : url.queryParameters['state']!,
                if (stale) 'code': 'stale' else 'error': 'access_denied',
              },
            );
            final socket = await Socket.connect(
              InternetAddress.loopbackIPv4,
              callback.port,
            );
            socket.write(
              'GET ${request.path}?${request.query} HTTP/1.1\r\nHost: ${callback.authority}\r\nConnection: close\r\n\r\n',
            );
            await socket.flush();
            final reply = await socket
                .cast<List<int>>()
                .transform(utf8.decoder)
                .join()
                .timeout(const Duration(seconds: 5));
            await socket.close();
            completed.add(reply.startsWith('HTTP/1.1 200'));
          }
          return true;
        },
      );
      await expectLater(
        login.timeout(const Duration(seconds: 10)),
        throwsA(
          isA<ProviderOAuthException>().having(
            (e) => e.kind,
            'kind',
            ProviderOAuthFailure.denied,
          ),
        ),
      );
      expect(completed, [false, true]);
    },
  );

  test(
    'Local authorization, issuer verification, renewal, model filter and disconnect',
    () async {
      const id = 'oaiapp_fixture';
      const provider = OAuthProvider.chatgpt;
      final adapter = ChatGptOAuthAdapter();
      final key = JsonWebKey.fromJson({
        ...JsonWebKey.generate('RS256', keyBitLength: 2048).toJson(),
        'kid': 'fixture',
      });
      var mode = 'login';
      var host = '';
      late Map<String, String> authorization;
      var revoked = false;
      var exchanges = 0;
      final wire = OAuthWire(
        MockClient((request) async {
          http.Response json(Object data) =>
              http.Response(jsonEncode(data), 200);
          expect(request.followRedirects, false);
          if (request.url.host == 'api.openai.com') {
            expect(request.url.path, '/v1/models');
            expect(request.headers['authorization'], 'Bearer renewed');
            return json({
              'models': [
                {'slug': 'visible', 'visibility': 'list'},
                {'slug': 'private', 'visibility': 'hidden'},
              ],
            });
          }
          expect(request.url.host, 'auth.openai.com');
          if (request.url.path == '/.well-known/jwks.json') {
            return json({
              'keys': [
                {
                  for (final field in ['kty', 'kid', 'n', 'e'])
                    field: key.toJson()[field],
                },
              ],
            });
          }
          final form = request.bodyFields;
          expect(form['client_id'], id);
          expect(form.containsKey('client_secret'), false);
          if (request.url.path.endsWith('/revoke')) {
            expect(form['token'], 'second');
            revoked = true;
            return json({});
          }
          expect(request.url.toString(), provider.tokenEndpoint);
          exchanges++;
          if (form['grant_type'] == 'refresh_token') {
            expect(form['refresh_token'], 'first');
            return json({
              'access_token': 'renewed',
              'refresh_token': 'second',
              'expires_in': 3600,
            });
          }
          expect(form['redirect_uri'], authorization['redirect_uri']);
          expect(
            oauthPkceChallenge(form['code_verifier']!),
            authorization['code_challenge'],
          );
          final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
          final signature = JsonWebSignatureBuilder()
            ..jsonContent = {
              'iss': 'https://auth.openai.com',
              'aud': id,
              'sub': 'fixture',
              'nonce': mode == 'wrong_nonce'
                  ? 'different'
                  : authorization['nonce'],
              'iat': now,
              'exp': now + 3600,
            }
            ..addRecipient(key, algorithm: 'RS256');
          return json({
            'id_token': signature.build().toCompactSerialization(),
            'access_token': 'issued',
            'refresh_token': 'first',
            'expires_in': 3600,
            'scope': mode == 'denied' ? 'openid' : provider.scope,
          });
        }),
      );
      Future<ProviderOAuthCredentials> login() => adapter.login(
        wire,
        OAuthCancellation(),
        (prompt) async {
          expect(prompt.browserAuthorization, true);
        },
        launcher: (uri) async {
          expect(uri.host, 'auth.openai.com');
          authorization = uri.queryParameters;
          expect(authorization['client_id'], 'dynamic_agent_client');
          expect(authorization['code_challenge_method'], 'S256');
          if (host.isEmpty) host = authorization['ext_agent_host_id']!;
          expect(authorization['ext_agent_host_id'], host);
          final callback = Uri.parse(authorization['redirect_uri']!);
          expect(callback.host, '127.0.0.1');
          expect(callback.port, greaterThan(0));
          final uriWithCode = callback.replace(
            queryParameters: {
              'state': authorization['state']!,
              'code': 'synthetic',
              'client_id': mode == 'no_registration'
                  ? 'dynamic_agent_client'
                  : id,
            },
          );
          // Flutter test bindings mock HttpClient. Exercise the actual
          // loopback listener without enabling any external HTTP traffic.
          final local = await Socket.connect(
            InternetAddress.loopbackIPv4,
            callback.port,
          );
          local.write(
            'GET ${uriWithCode.path}?${uriWithCode.query} HTTP/1.1\r\nHost: ${callback.authority}\r\nConnection: close\r\n\r\n',
          );
          await local.flush();
          final reply = await local
              .cast<List<int>>()
              .transform(utf8.decoder)
              .join()
              .timeout(const Duration(seconds: 5));
          await local.close();
          expect(reply, startsWith('HTTP/1.1 200'));
          return true;
        },
      );
      final first = await login();
      expect(first.subject, 'fixture');
      final renewed = await adapter.refresh(wire, first);
      expect(renewed.registrationId, id);
      expect(renewed.sessionId, first.sessionId);
      final models = await adapter.models(wire, renewed);
      expect(models.single['id'], 'visible');
      await ChatGptOAuthAdapter.revokeSession(wire, renewed);
      expect(revoked, true);
      for (mode in ['denied', 'wrong_nonce', 'no_registration']) {
        await expectLater(login(), throwsA(isA<ProviderOAuthException>()));
      }
      expect(exchanges, 4);
    },
  );

  test(
    'System shortcut collision preserves binding and revocation releases owner',
    () async {
      if (!Platform.isMacOS && !Platform.isWindows) return;
      SharedPreferences.setMockInitialValues({});
      const channel = MethodChannel('navo/desktop_tray');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final calls = <List>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'setAIHotkey');
        calls.add(call.arguments as List);
        return calls.length != 2;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final keys = HotkeyProvider();
      addTearDown(keys.dispose);
      await keys.initialize();
      const id = 'toggle_app_visibility';
      expect(await keys.setCommand(id, 'ctrl+shift+k'), isNull);
      expect(await keys.setEnabled(id, true), isNull);
      expect(await keys.setCommand(id, 'ctrl+shift+j'), 'systemConflict');
      expect(keys.getById(id).command, 'ctrl+shift+k');
      owner.revoke();
      await Future<void>.delayed(Duration.zero);
      expect(calls.last, [owner.runtimeToken, -1, 0]);
      expect(calls, hasLength(3));
    },
  );
}
