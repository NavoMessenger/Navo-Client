// Offline protocol and account-scoped regression fixtures, Kelivo 2c9c19d.
import 'dart:io';
import 'dart:convert';
import 'package:Kelivo/core/providers/mcp_provider.dart';
import '../packages/kelivo_client/test/support/business_test_harness.dart';
import 'package:Kelivo/navo/access.dart';
import 'package:flutter_test/flutter_test.dart';
import '../packages/kelivo_client/test/core/services/mcp/mcp_oauth_service_test.dart'
    as v3;
import '../packages/kelivo_client/test/native_input_attachments_test.dart'
    as v13;

import '../packages/kelivo_client/test/provider_manager_custom_request_test.dart'
    as more0;
import '../packages/kelivo_client/test/core/services/mcp/mcp_tool_service_test.dart'
    as more1;

import '../packages/kelivo_client/test/chat_api_custom_request_precedence_test.dart'
    as more3;

void main() {
  setUp(() {
    final tmp = Directory.systemTemp.createTempSync('navo-protocol-');
    final owner = ClientAccess(
      directory: tmp,
      namespace: 'test-host',
      isCurrent: () => true,
      reserve: () => true,
    )..activate();
    addTearDown(() async {
      owner.revoke();
      if (await tmp.exists()) await tmp.delete(recursive: true);
    });
  });
  for (final transport in [McpTransportType.http, McpTransportType.sse]) {
    test(
      'Navo MCP local ${transport.name} discovers and calls a tool',
      () async {
        final prior = HttpOverrides.current;
        HttpOverrides.global = null;
        addTearDown(() => HttpOverrides.global = prior);
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        addTearDown(() => server.close(force: true));
        final base = 'http://127.0.0.1:${server.port}';
        final isSse = transport == McpTransportType.sse;
        HttpResponse? stream;
        final methods = <String>[];
        server.listen((request) async {
          final response = request.response;
          if (request.method == 'GET' && isSse) {
            stream = response;
            response.headers.contentType = ContentType('text', 'event-stream');
            response.bufferOutput = false;
            response.write('event: endpoint\ndata: $base/send\n\n');
            await response.flush();
            return;
          }
          if (request.method != 'POST') {
            response.statusCode = request.method == 'DELETE' ? 200 : 405;
            await response.close();
            return;
          }
          final message =
              jsonDecode(await utf8.decoder.bind(request).join()) as Map;
          final method = message['method'] as String;
          methods.add(method);
          if (isSse || message['id'] == null) {
            response.statusCode = 202;
            await response.close();
            if (message['id'] == null) return;
          }
          final result = switch (method) {
            'initialize' => {
              'protocolVersion': message['params']['protocolVersion'],
              'capabilities': {'tools': <String, dynamic>{}},
              'serverInfo': {'name': 'offline', 'version': '1.0'},
            },
            'tools/list' => {
              'tools': [
                {
                  'name': 'echo',
                  'description': 'Local echo',
                  'inputSchema': {
                    'type': 'object',
                    'properties': {
                      'value': {'type': 'string'},
                    },
                  },
                },
              ],
            },
            'tools/call' => {
              'content': [
                {
                  'type': 'text',
                  'text': message['params']['arguments']['value'],
                },
              ],
            },
            _ => <String, dynamic>{},
          };
          final body = jsonEncode({
            'jsonrpc': '2.0',
            'id': message['id'],
            'result': result,
          });
          if (isSse) {
            stream!.write('event: message\ndata: $body\n\n');
            await stream!.flush();
          } else {
            response.headers.contentType = ContentType.json;
            response.write(body);
            await response.close();
          }
        });
        final store = await createBusinessTestHarness();
        final provider = McpProvider(preferences: store.preferences);
        addTearDown(provider.dispose);
        await provider.loaded;
        final id = await provider.addServer(
          enabled: true,
          name: 'offline',
          transport: transport,
          url: '$base/mcp',
        );
        for (
          var i = 0;
          i < 160 &&
              !provider.isConnected(id) &&
              provider.statusFor(id) != McpStatus.error;
          i++
        ) {
          await Future<void>.delayed(const Duration(milliseconds: 50));
        }
        expect(
          provider.statusFor(id),
          McpStatus.connected,
          reason: 'methods: $methods',
        );
        expect(await provider.refreshTools(id), isTrue);
        final result = await provider.callTool(id, 'echo', {
          'value': 'Navo offline',
        });
        expect(result, isNotNull);
        expect((result!.content.first as dynamic).text, 'Navo offline');
        expect(
          methods,
          containsAllInOrder(['initialize', 'tools/list', 'tools/call']),
        );
        await provider.disconnect(id);
        expect(provider.isConnected(id), isFalse);
      },
    );
  }
  group('chat_api_custom_request_precedence', more3.main);
  group('mcp_oauth_service', v3.main);
  group('native_input_attachments', v13.main);
  group('provider_manager_custom_request', more0.main);
  group('mcp_tool_service', more1.main);
}
