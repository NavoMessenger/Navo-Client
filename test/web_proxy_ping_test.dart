import 'dart:async';
import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/proxy_config.dart';
import 'package:navo/settings/proxy_ping.dart';
import 'package:navo/settings/proxy_ping_cancellation.dart';
import 'package:navo/settings/web_proxy/web_proxy_frame.dart';
import 'package:navo/settings/web_proxy/web_proxy_transport.dart';
import 'package:navo/tdlib/td_client.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _root = 'navo/web_proxy';
const _proxy = ProxyConfig(
  configured: true,
  enabled: false,
  type: 'webproxy',
  server: 'test.example.com',
  port: 443,
  secret: '000102030405060708090a0b0c0d0e0f',
);

class _Platform {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final starts = <String, Map>{};
  final calls = <String, List<String>>{};
  final created = <String>[];
  final disposed = <String>[];
  final channels = <String>{};
  bool rootWelcome = true, probeWelcome = true, failProbe = false;

  void install([String name = _root]) {
    channels.add(name);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      MethodChannel(name),
      (call) async {
        calls.putIfAbsent(name, () => []).add(call.method);
        switch (call.method) {
          case 'createProbe':
            final child = '$_root/probe/${(call.arguments as Map)['id']}';
            created.add(child);
            install(child);
          case 'disposeProbe':
            final child = '$_root/probe/${(call.arguments as Map)['id']}';
            disposed.add(child);
            binding.defaultBinaryMessenger.setMockMethodCallHandler(
              MethodChannel(child),
              null,
            );
          case 'start':
            if (name != _root && failProbe) {
              throw PlatformException(code: 'web_proxy_unavailable');
            }
            final start = call.arguments as Map;
            starts[name] = start;
            unawaited(
              Future<void>(
                () => emit(name, {
                  'kind': 'control',
                  'value': jsonEncode({
                    't': 'tproxy-android-init',
                    'v': 1,
                    'nonce': start['nonce'],
                  }),
                }, start: start),
              ),
            );
          case 'send':
            final message =
                jsonDecode((call.arguments as Map)['message'] as String) as Map;
            if (message['kind'] == 'frame') {
              final frame = WebProxyFrameDecoder()
                  .add(base64Decode(message['value'] as String))
                  .single;
              if (frame.type == WebProxyFrame.hello &&
                  (name == _root ? rootWelcome : probeWelcome)) {
                await welcome(name);
              }
              await emit(name, {
                'kind': 'ack',
                'seq': message['seq'],
                'value': '',
              });
            }
        }
        return null;
      },
    );
  }

  Future<void> welcome(String name) => emit(name, {
    'kind': 'frame',
    'value': base64Encode(
      WebProxyFrame(WebProxyFrame.welcome, 0, Uint8List(0)).encode(),
    ),
  });
  Future<void> emit(String name, Map message, {Map? start}) async {
    final configuration = start ?? starts[name]!;
    final done = Completer<void>();
    // ignore: deprecated_member_use
    await binding.defaultBinaryMessenger.handlePlatformMessage(
      name,
      const StandardMethodCodec().encodeMethodCall(
        MethodCall('event', {
          'generation': configuration['generation'],
          'kind': 'message',
          'message': jsonEncode({...message, 'n': configuration['nonce']}),
        }),
      ),
      (_) => done.complete(),
    );
    await done.future;
  }

  void dispose() {
    for (final name in channels) {
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        MethodChannel(name),
        null,
      );
    }
  }
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 5));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('probe did not reach expected state');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _Platform platform;
  final requests = <Map<String, dynamic>>[];
  TdClient client({Future<Map<String, dynamic>> Function()? reply}) =>
      TdClient.forTesting(
        clients: {0: 1},
        query: (request, id) async {
          requests.add(request);
          expect(request['@type'], 'pingProxy');
          expect((request['proxy'] as Map)['server'], '127.0.0.1');
          expect(
            ((request['proxy'] as Map)['type'] as Map)['@type'],
            'proxyTypeMtproto',
          );
          return reply == null
              ? {'@type': 'seconds', 'seconds': 0.125}
              : await reply();
        },
      );
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    requests.clear();
    platform = _Platform()..install();
  });
  tearDown(() async {
    await WebProxyTransport.shared.stop();
    platform.dispose();
  });

  test(
    'inactive WEB waits for its own welcome, then measures without saving or selecting',
    () async {
      platform.probeWelcome = false;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('unrelated', 'preserved');
      final before = {for (final key in prefs.getKeys()) key: prefs.get(key)};
      final ping = pingProxyConfig(_proxy, client: client());
      await _until(
        () =>
            platform.created.isNotEmpty &&
            platform.starts.containsKey(platform.created.single),
      );
      expect(requests, isEmpty);
      expect(WebProxyTransport.shared.state.value, WebProxyState.stopped);
      await _until(
        () =>
            platform.calls[platform.created.single]?.contains('send') ?? false,
      );
      await platform.welcome(platform.created.single);
      final result = await ping;
      expect(result.milliseconds, 125);
      expect(requests, hasLength(1));
      expect(platform.disposed, platform.created);
      expect({for (final key in prefs.getKeys()) key: prefs.get(key)}, before);
      expect(WebProxyTransport.shared.identity, isNull);
    },
  );

  test(
    'probing a different WEB never stops or changes the active carrier',
    () async {
      final active = _proxy.copy(server: 'active.example.com', enabled: true);
      final runtime = await WebProxyTransport.shared.prepare(active);
      await _until(
        () => WebProxyTransport.shared.state.value == WebProxyState.ready,
      );
      final rootCalls = platform.calls[_root]!.length;
      final result = await pingProxyConfig(_proxy, client: client());
      expect(result.ok, isTrue);
      expect(WebProxyTransport.shared.identity, active.pingIdentity);
      expect(WebProxyTransport.shared.runtime?.port, runtime.port);
      expect(WebProxyTransport.shared.state.value, WebProxyState.ready);
      expect(platform.calls[_root]!.skip(rootCalls), [
        'createProbe',
        'disposeProbe',
      ]);
      expect((requests.single['proxy'] as Map)['port'], isNot(runtime.port));
    },
  );

  test(
    'ready matching WEB reuses the selected carrier without creating a probe',
    () async {
      final runtime = await WebProxyTransport.shared.prepare(_proxy);
      await _until(
        () => WebProxyTransport.shared.state.value == WebProxyState.ready,
      );
      final result = await pingProxyConfig(_proxy, client: client());
      expect(result.ok, isTrue);
      expect(platform.created, isEmpty);
      expect((requests.single['proxy'] as Map)['port'], runtime.port);
      expect(WebProxyTransport.shared.state.value, WebProxyState.ready);
    },
  );

  test(
    'a selected but not ready WEB can still be tested independently',
    () async {
      platform.rootWelcome = false;
      await WebProxyTransport.shared.prepare(_proxy);
      expect(WebProxyTransport.shared.state.value, WebProxyState.connecting);
      final result = await pingProxyConfig(_proxy, client: client());
      expect(result.ok, isTrue);
      expect(platform.created, hasLength(1));
      expect(WebProxyTransport.shared.state.value, WebProxyState.connecting);
    },
  );

  test(
    'dismissing during handshake cancels and destroys the probe before any TD request',
    () async {
      platform.probeWelcome = false;
      final token = ProxyPingCancellation();
      final ping = pingProxyConfig(
        _proxy,
        client: client(),
        cancellation: token,
      );
      await _until(
        () =>
            platform.created.isNotEmpty &&
            platform.starts.containsKey(platform.created.single),
      );
      token.cancel();
      expect((await ping).failure, ProxyPingFailure.cancelled);
      expect(requests, isEmpty);
      expect(platform.disposed, platform.created);
      expect(WebProxyTransport.shared.state.value, WebProxyState.stopped);
    },
  );

  test(
    'dismissing during measurement releases only the temporary carrier',
    () async {
      final reply = Completer<Map<String, dynamic>>();
      final token = ProxyPingCancellation();
      final ping = pingProxyConfig(
        _proxy,
        client: client(reply: () => reply.future),
        cancellation: token,
      );
      await _until(() => requests.isNotEmpty);
      token.cancel();
      expect((await ping).failure, ProxyPingFailure.cancelled);
      expect(platform.disposed, platform.created);
      reply.complete({'@type': 'seconds', 'seconds': 0.125});
    },
  );

  test(
    'a failed native probe is disposed and leaves an active carrier ready',
    () async {
      await WebProxyTransport.shared.prepare(
        _proxy.copy(server: 'active.example.com'),
      );
      await _until(
        () => WebProxyTransport.shared.state.value == WebProxyState.ready,
      );
      platform.failProbe = true;
      final result = await pingProxyConfig(_proxy, client: client());
      expect(result.ok, isFalse);
      expect(requests, isEmpty);
      expect(platform.disposed, platform.created);
      expect(WebProxyTransport.shared.state.value, WebProxyState.ready);
    },
  );

  test(
    'TD rejection still releases the probe and retains the correct failure type',
    () async {
      final result = await pingProxyConfig(
        _proxy,
        client: client(
          reply: () async =>
              throw TdError({'code': 400, 'message': 'test failure'}),
        ),
      );
      expect(result.failure, ProxyPingFailure.tdlibRejected);
      expect(platform.disposed, platform.created);
    },
  );
}
