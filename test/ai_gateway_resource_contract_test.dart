import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:navo/ai/ai_gateway.dart';
import 'package:navo/ai/completions_client.dart';
import 'package:navo/auth/local_account_scope.dart';
import 'package:navo/summary/summary_controller.dart';

class _LoopbackHttp extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      super.createHttpClient(context);
}

Future<void> endpoint(
  Future<void> Function(HttpRequest, SummaryController) handle,
  Future<void> Function(SummaryController) verify,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  SharedPreferences.setMockInitialValues({
    'summary.useCustomConfig': true,
    'summary.baseUrl': 'http://127.0.0.1:${server.port}/v1',
    'summary.apiKey': 'synthetic-test-key',
    'summary.model': 'original-model',
  });
  final prefs = await SharedPreferences.getInstance();
  final controller = SummaryController(
    prefs,
    scope: LocalAccountScope.forTesting(prefs, 0),
  );
  controller.saveCustomConfiguration(
    baseUrl: 'http://127.0.0.1:${server.port}/v1',
    model: 'original-model',
    apiKey: 'synthetic-test-key',
  );
  controller.enabled = true;
  final subscription = server.listen((request) {
    unawaited(() async {
      try {
        await handle(request, controller);
      } on IOException {
        /* The client may abort. */
      }
    }());
  });
  try {
    await HttpOverrides.runWithHttpOverrides(
      () => verify(controller),
      _LoopbackHttp(),
    );
  } finally {
    controller.dispose();
    await server.close(force: true);
    await subscription.cancel();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(AiGateway.resetCircuitForTesting);

  test(
    'connection probe works with AI disabled and counts against quota',
    () async {
      await endpoint(
        (request, _) async {
          final body =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          expect(request.uri.path, '/v1/chat/completions');
          expect(
            (body['messages'] as List).last['content'],
            'Connection test.',
          );
          request.response.write(
            '{"choices":[{"message":{"content":"ok"}}],"usage":{"total_tokens":12}}',
          );
          await request.response.close();
        },
        (controller) async {
          controller.enabled = false;
          final used = controller.aiUsageRequests;
          await AiGateway.testConnection(controller);
          expect(controller.aiUsageRequests, used + 1);
          expect(controller.lastTokens, 12);
          expect(controller.enabled, false);
        },
      );
    },
  );

  test('a retry is cancelled on settings edits', () async {
    final seen = <(String, String)>[];
    await endpoint(
      (request, controller) async {
        final body = jsonDecode(await utf8.decoder.bind(request).join()) as Map;
        seen.add((request.uri.path, body['model'] as String));
        if (seen.length == 1) {
          controller.baseUrl = 'http://127.0.0.1:1/changed';
          controller.model = 'changed-model';
          request.response.statusCode = 503;
          request.response.write('{}');
        } else {
          request.response.write(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': 'ok'},
                },
              ],
            }),
          );
        }
        await request.response.close();
      },
      (controller) async {
        await expectLater(
          AiGateway.complete(
            controller: controller,
            system: 'synthetic',
            user: 'synthetic',
            allowRetry: true,
          ),
          throwsA(isA<AiGatewayException>()),
        );
      },
    );
    expect(seen, [('/v1/chat/completions', 'original-model')]);
  });

  test('oversized non-streaming responses stop without retrying', () async {
    var requests = 0;
    await endpoint(
      (request, _) async {
        requests++;
        await request.drain<void>();
        request.response.add(List.filled(AiGateway.maxResponseBytes + 1, 32));
        await request.response.close();
      },
      (controller) async {
        await expectLater(
          AiGateway.complete(
            controller: controller,
            system: 'synthetic',
            user: 'synthetic',
          ),
          throwsA(
            isA<AiGatewayException>().having(
              (error) => error.message,
              'code',
              'response_too_large',
            ),
          ),
        );
      },
    );
    expect(requests, 1);
  });

  test('unterminated SSE events cannot accumulate unbounded buffers', () async {
    await endpoint(
      (request, _) async {
        await request.drain<void>();
        request.response.headers.contentType = ContentType(
          'text',
          'event-stream',
        );
        request.response.write(
          'data:${'x' * (AiGateway.maxSseEventChars + 1)}',
        );
        await request.response.close();
      },
      (controller) async {
        await expectLater(
          AiGateway.streamComplete(
            controller: controller,
            system: 'synthetic',
            user: 'synthetic',
          ).drain<void>(),
          throwsA(
            isA<AiGatewayException>().having(
              (error) => error.message,
              'code',
              'response_too_large',
            ),
          ),
        );
      },
    );
  });

  test(
    'legacy completion timeout reaches the transport and closes the request',
    () async {
      final release = Completer<void>();
      try {
        await endpoint(
          (request, _) async {
            await request.drain<void>();
            await release.future;
            await request.response.close();
          },
          (controller) async {
            await expectLater(
              AiCompletionsClient.complete(
                controller: controller,
                system: 'synthetic',
                user: 'synthetic',
                timeout: const Duration(milliseconds: 100),
              ).timeout(const Duration(seconds: 3)),
              throwsA(
                isA<AiCompletionsException>().having(
                  (error) => error.message,
                  'code',
                  'timeout',
                ),
              ),
            );
          },
        );
      } finally {
        release.complete();
      }
    },
  );
}
