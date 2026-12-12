import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/proxy_config.dart';
import 'package:navo/settings/web_proxy/web_proxy_frame.dart';
import 'package:navo/settings/web_proxy/web_proxy_transport.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

const proxy = ProxyConfig(
  configured: true,
  enabled: true,
  type: 'webproxy',
  server: 'proxy.example.com',
  port: 443,
  secret: '000102030405060708090a0b0c0d0e0f',
);
void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('navo/web_proxy');
  const codec = StandardMethodCodec();
  Map<dynamic, dynamic>? started;
  final outgoing = <Map>[];
  Future<void> emit(Map message, {int? generation}) async {
    final done = Completer<void>();
    // Simulate an origin-validated platform callback into the production handler.
    // ignore: deprecated_member_use
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      codec.encodeMethodCall(
        MethodCall('event', {
          'generation': generation ?? started!['generation'],
          'kind': 'message',
          'message': jsonEncode({...message, 'n': started!['nonce']}),
        }),
      ),
      (_) => done.complete(),
    );
    await done.future;
  }

  Future<void> waitReady() async {
    final limit = DateTime.now().add(const Duration(seconds: 5));
    while (WebProxyTransport.shared.state.value != WebProxyState.ready) {
      if (DateTime.now().isAfter(limit)) fail('WEB did not become ready');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    started = null;
    outgoing.clear();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'start') {
        started = call.arguments as Map;
        final script = started!['script'] as String;
        expect(script, contains('TelegramWebProxy'));
        expect(script, isNot(contains(proxy.secret)));
        unawaited(
          Future<void>(
            () => emit({
              'kind': 'control',
              'value': jsonEncode({
                't': 'tproxy-android-init',
                'v': 1,
                'nonce': started!['nonce'],
              }),
            }),
          ),
        );
      }
      if (call.method == 'send') {
        final message =
            jsonDecode((call.arguments as Map)['message'] as String) as Map;
        outgoing.add(message);
        if (message['kind'] == 'frame') {
          final frames = WebProxyFrameDecoder().add(
            base64Decode(message['value'] as String),
          );
          if (frames.single.type == WebProxyFrame.hello) {
            await emit({
              'kind': 'frame',
              'value': base64Encode(
                WebProxyFrame(WebProxyFrame.welcome, 0, Uint8List(0)).encode(),
              ),
            });
          }
          await emit({'kind': 'ack', 'seq': message['seq'], 'value': ''});
        }
      }
      return null;
    });
  });
  tearDown(() async {
    await WebProxyTransport.shared.stop();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
  });

  test(
    'shared carrier handshake, reuse, stale callback rejection and stop',
    () async {
      final runtime = await WebProxyTransport.shared.prepare(proxy);
      await waitReady();
      expect(runtime.server, '127.0.0.1');
      expect(runtime.type, 'mtproto');
      expect(runtime.port, greaterThan(0));
      expect(
        (await WebProxyTransport.shared.prepare(proxy)).port,
        runtime.port,
      );
      await emit({
        'kind': 'control',
        'value': '{"t":"close"}',
      }, generation: (started!['generation'] as int) - 1);
      expect(WebProxyTransport.shared.state.value, WebProxyState.ready);
      await WebProxyTransport.shared.stop();
      expect(WebProxyTransport.shared.runtime, isNull);
      expect(WebProxyTransport.shared.state.value, WebProxyState.stopped);
    },
  );
  test(
    'missing native capabilities retain an unavailable loopback selection',
    () async {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'start') {
          throw PlatformException(code: 'web_proxy_unavailable');
        }
        return null;
      });
      final runtime = await WebProxyTransport.shared.prepare(proxy);
      expect(runtime.server, '127.0.0.1');
      expect(WebProxyTransport.shared.identity, proxy.pingIdentity);
      expect(WebProxyTransport.shared.state.value, WebProxyState.unavailable);
    },
  );

  test(
    'WEB projection gates OS route updates until every client has loopback config',
    () async {
      final requests = <Map<String, dynamic>>[];
      final inventories = <int, List<Map<String, dynamic>>>{1: [], 2: []};
      var nextId = 1;
      final client = TdClient.forTesting(
        clients: {0: 1, 1: 2},
        query: (request, id) async {
          requests.add({...request, 'client': id});
          switch (request['@type']) {
            case 'getProxies':
              return {'proxies': inventories[id]};
            case 'addProxy':
              final record = <String, dynamic>{
                'id': nextId++,
                'proxy': request['proxy'],
                'is_enabled': true,
              };
              inventories[id]!.add(record);
              return record;
            default:
              return {'@type': 'ok'};
          }
        },
      );
      final applied = client.applyProxyConfig(proxy);
      await client.queryTo({
        '@type': 'setNetworkType',
        'type': {'@type': 'networkTypeWiFi'},
      }, 1);
      await applied;
      await waitReady();
      // Background account application must finish independently.
      final limit = DateTime.now().add(const Duration(seconds: 5));
      while (!requests.any(
        (r) =>
            r['client'] == 2 &&
            r['@type'] == 'setNetworkType' &&
            (r['type'] as Map)['@type'] != 'networkTypeNone',
      )) {
        if (DateTime.now().isAfter(limit)) {
          fail('secondary account never released');
        }
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
      for (final id in [1, 2]) {
        final own = requests.where((r) => r['client'] == id).toList();
        final add = own.indexWhere((r) => r['@type'] == 'addProxy');
        final released = own.indexWhere(
          (r) =>
              r['@type'] == 'setNetworkType' &&
              (r['type'] as Map)['@type'] != 'networkTypeNone',
        );
        expect(add, greaterThanOrEqualTo(0));
        expect(released, greaterThan(add));
        final added = own[add]['proxy'] as Map;
        expect(added['server'], '127.0.0.1');
        expect((added['type'] as Map)['@type'], 'proxyTypeMtproto');
      }
      await client.applyProxyConfig(proxy.copy(enabled: false));
      expect(WebProxyTransport.shared.state.value, WebProxyState.stopped);
    },
  );
  test(
    'an offline OS route observed during preparation stays offline after release',
    () async {
      final routes = <String>[];
      final client = TdClient.forTesting(
        clients: {0: 1},
        query: (request, id) async {
          switch (request['@type']) {
            case 'setNetworkType':
              routes.add((request['type'] as Map)['@type'] as String);
              return {'@type': 'ok'};
            case 'getProxies':
              return {'proxies': <Map<String, dynamic>>[]};
            case 'addProxy':
              return {'id': 1, 'proxy': request['proxy'], 'is_enabled': true};
            default:
              return {'@type': 'ok'};
          }
        },
      );
      await client.queryTo({
        '@type': 'setNetworkType',
        'type': {'@type': 'networkTypeWiFi'},
      }, 1);
      final applied = client.applyProxyConfig(proxy);
      await client.queryTo({
        '@type': 'setNetworkType',
        'type': {'@type': 'networkTypeNone'},
      }, 1);
      await applied;
      await waitReady();
      expect(routes.first, 'networkTypeWiFi');
      expect(routes.skip(1), everyElement('networkTypeNone'));
    },
  );

  test(
    'bridge failure keeps selected runtime and invalidates old native frames',
    () async {
      final runtime = await WebProxyTransport.shared.prepare(proxy);
      await waitReady();
      await emit({'kind': 'control', 'value': '{"t":"close"}'});
      expect(WebProxyTransport.shared.state.value, WebProxyState.reconnecting);
      expect(WebProxyTransport.shared.runtime?.port, runtime.port);
      await emit({
        'kind': 'frame',
        'value': base64Encode(
          WebProxyFrame(WebProxyFrame.welcome, 0, Uint8List(0)).encode(),
        ),
      });
      expect(WebProxyTransport.shared.state.value, WebProxyState.reconnecting);
    },
  );
}
