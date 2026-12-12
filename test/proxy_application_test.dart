import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/proxy_config.dart';
import 'package:navo/tdlib/proxy_application.dart';

const config = ProxyConfig(
  configured: true,
  enabled: true,
  type: 'socks5',
  server: 'example.invalid',
  port: 1080,
);

Map<String, dynamic> record({bool enabled = true}) => {
  '@type': 'proxy',
  'id': 9,
  'is_enabled': enabled,
  'proxy': config.tdProxy,
};

void main() {
  test('new proxy is added with enable true, never enabled twice', () async {
    final requests = <Map<String, dynamic>>[];
    final app = ProxyApplication(
      isLive: (_) => true,
      query: (request, id) async {
        requests.add(request);
        return request['@type'] == 'getProxies'
            ? {'proxies': <dynamic>[]}
            : record();
      },
    );
    final result = await app.forClient(1, () => app.apply(1, config));
    expect(requests.map((r) => r['@type']), ['getProxies', 'addProxy']);
    expect(requests.last['enable'], true);
    expect(result.created, true);
  });

  test('enabled matching proxy is a no-op', () async {
    final requests = <String>[];
    final app = ProxyApplication(
      isLive: (_) => true,
      query: (request, id) async {
        requests.add(request['@type'] as String);
        return {
          'proxies': [record()],
        };
      },
    );
    await app.forClient(1, () => app.apply(1, config));
    expect(requests, ['getProxies']);
  });

  test('disabled matching proxy enables once without adding', () async {
    final requests = <String>[];
    final app = ProxyApplication(
      isLive: (_) => true,
      query: (request, id) async {
        requests.add(request['@type'] as String);
        return {
          'proxies': [record(enabled: false)],
        };
      },
    );
    await app.forClient(1, () => app.apply(1, config));
    expect(requests, ['getProxies', 'enableProxy']);
  });

  test('direct mode already active does not disable again', () async {
    final requests = <String>[];
    final app = ProxyApplication(
      isLive: (_) => true,
      query: (request, id) async {
        requests.add(request['@type'] as String);
        return {
          'proxies': [record(enabled: false)],
        };
      },
    );
    await app.forClient(1, () => app.apply(1, config.copy(enabled: false)));
    expect(requests, ['getProxies']);
  });

  test('query failure is propagated, never disables user proxy', () async {
    final requests = <String>[];
    final app = ProxyApplication(
      isLive: (_) => true,
      query: (request, id) async {
        requests.add(request['@type'] as String);
        throw TimeoutException('test');
      },
    );
    await expectLater(
      app.forClient(1, () => app.apply(1, config)),
      throwsA(isA<TimeoutException>()),
    );
    expect(requests, ['getProxies']);
  });

  test('manual selection invalidates auto result before mutation', () async {
    var current = true;
    final pending = Completer<Map<String, dynamic>>();
    final requests = <String>[];
    final app = ProxyApplication(
      isLive: (_) => true,
      query: (request, id) {
        requests.add(request['@type'] as String);
        return pending.future;
      },
    );
    final result = app.forClient(
      1,
      () => app.apply(1, config, isCurrent: () => current),
    );
    final expectation = expectLater(result, throwsStateError);
    await Future<void>.delayed(Duration.zero);
    current = false;
    pending.complete({'proxies': <dynamic>[]});
    await expectation;
    expect(requests, ['getProxies']);
  });

  test(
    'accounts progress independently; same client remains ordered after error',
    () async {
      final pending = Completer<void>();
      final order = <String>[];
      final app = ProxyApplication(
        isLive: (_) => true,
        query: (_, id) async => {},
      );
      final first = app.forClient(1, () async {
        order.add('1:start');
        await pending.future;
        throw StateError('test');
      });
      final expectation = expectLater(first, throwsStateError);
      final second = app.forClient(1, () async => order.add('1:next'));
      await app.forClient(2, () async => order.add('2:done'));
      expect(order, ['1:start', '2:done']);
      pending.complete();
      await expectation;
      await second;
      expect(order.last, '1:next');
    },
  );

  test(
    'replaced client rejects late response without activating proxy',
    () async {
      var live = true;
      final pending = Completer<Map<String, dynamic>>();
      final requests = <String>[];
      final app = ProxyApplication(
        isLive: (_) => live,
        query: (request, id) {
          requests.add(request['@type'] as String);
          return pending.future;
        },
      );
      final result = app.forClient(1, () => app.apply(1, config));
      final expectation = expectLater(result, throwsStateError);
      await Future<void>.delayed(Duration.zero);
      live = false;
      pending.complete({'proxies': <dynamic>[]});
      await expectation;
      expect(requests, ['getProxies']);
    },
  );
}
