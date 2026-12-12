import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/settings/proxy_config.dart';
import 'package:navo/settings/proxy_ping.dart';
import 'package:navo/settings/proxy_ping_coordinator.dart';

ProxyConfig config(int index, {String secret = ''}) => ProxyConfig(
  configured: true,
  enabled: false,
  type: secret.isEmpty ? 'socks5' : 'mtproto',
  server: 'proxy-$index.example',
  port: 1000 + index,
  secret: secret,
);

ProxyPingTarget target(int index, {int? originalIndex}) => ProxyPingTarget(
  config: config(index),
  source: ProxyPingTargetSource.catalog,
  originalIndex: originalIndex ?? index,
);

Future<void> flush() => Future<void>.delayed(Duration.zero);

void main() {
  setUp(ProxyPingDiagnostics.reset);

  test('bounded scheduler never runs more than four requests', () async {
    final pending = <Completer<ProxyPingResult>>[];
    var active = 0;
    var peak = 0;
    final coordinator = ProxyPingCoordinator(
      executor: (_, _) {
        active += 1;
        if (active > peak) peak = active;
        final completer = Completer<ProxyPingResult>();
        pending.add(completer);
        return completer.future.whenComplete(() => active -= 1);
      },
    );
    final batch = coordinator.startBatch(
      List.generate(9, target),
      clientId: 7,
      recoveryGeneration: 1,
      pathGeneration: 1,
      force: true,
    );
    await flush();
    expect(pending, hasLength(4));
    pending
        .removeAt(0)
        .complete(const ProxyPingResult.ok(Duration(seconds: 1)));
    await flush();
    await flush();
    expect(pending, hasLength(4));
    expect(peak, 4);
    while (pending.isNotEmpty) {
      pending
          .removeAt(0)
          .complete(const ProxyPingResult.ok(Duration(milliseconds: 100)));
      await flush();
    }
    await batch.done;
    expect(peak, 4);
  });

  test(
    'identical requests share in-flight work and five-minute cache',
    () async {
      expect(ProxyPingCoordinator.cacheTtl, const Duration(minutes: 5));
      var calls = 0;
      final gate = Completer<ProxyPingResult>();
      final coordinator = ProxyPingCoordinator(
        executor: (_, _) {
          calls += 1;
          return gate.future;
        },
      );
      final item = target(1);
      final first = coordinator.measure(
        item,
        clientId: 2,
        recoveryGeneration: 3,
        pathGeneration: 4,
      );
      final second = coordinator.measure(
        item,
        clientId: 2,
        recoveryGeneration: 3,
        pathGeneration: 4,
      );
      await flush();
      expect(calls, 1);
      gate.complete(const ProxyPingResult.ok(Duration(milliseconds: 42)));
      await Future.wait([first, second]);
      final cached = await coordinator.measure(
        item,
        clientId: 2,
        recoveryGeneration: 3,
        pathGeneration: 4,
      );
      expect(cached.fromCache, isTrue);
      expect(calls, 1);
    },
  );

  test('network and recovery generations isolate cached results', () async {
    var calls = 0;
    final coordinator = ProxyPingCoordinator(
      executor: (_, _) async {
        calls += 1;
        return const ProxyPingResult.ok(Duration(milliseconds: 25));
      },
    );
    final item = target(2);
    await coordinator.measure(
      item,
      clientId: 1,
      recoveryGeneration: 1,
      pathGeneration: 1,
    );
    await coordinator.measure(
      item,
      clientId: 1,
      recoveryGeneration: 1,
      pathGeneration: 2,
    );
    await coordinator.measure(
      item,
      clientId: 1,
      recoveryGeneration: 2,
      pathGeneration: 2,
    );
    expect(calls, 3);
  });

  test('priority row test jumps ahead of queued batch work', () async {
    final pending = <String, Completer<ProxyPingResult>>{};
    final starts = <String>[];
    final coordinator = ProxyPingCoordinator(
      executor: (config, _) {
        starts.add(config.server);
        return (pending[config.server] = Completer<ProxyPingResult>()).future;
      },
    );
    final normals = [for (var i = 0; i < 5; i++) target(i)];
    final futures = [
      for (final item in normals)
        coordinator.measure(
          item,
          clientId: 1,
          recoveryGeneration: 1,
          pathGeneration: 1,
          force: true,
        ),
    ];
    final urgent = target(99);
    final urgentFuture = coordinator.measure(
      urgent,
      clientId: 1,
      recoveryGeneration: 1,
      pathGeneration: 1,
      force: true,
      priority: true,
    );
    await flush();
    expect(starts, hasLength(4));
    pending[starts.first]!.complete(
      const ProxyPingResult.ok(Duration(milliseconds: 10)),
    );
    await flush();
    await flush();
    expect(starts[4], urgent.config.server);
    for (final completer in pending.values.toList()) {
      if (!completer.isCompleted) {
        completer.complete(
          const ProxyPingResult.ok(Duration(milliseconds: 10)),
        );
      }
    }
    await flush();
    for (final completer in pending.values.toList()) {
      if (!completer.isCompleted) {
        completer.complete(
          const ProxyPingResult.ok(Duration(milliseconds: 10)),
        );
      }
    }
    await Future.wait([...futures, urgentFuture]);
  });

  test('cancelling a batch prevents queued targets from starting', () async {
    final pending = <Completer<ProxyPingResult>>[];
    var starts = 0;
    final coordinator = ProxyPingCoordinator(
      executor: (_, _) {
        starts += 1;
        final completer = Completer<ProxyPingResult>();
        pending.add(completer);
        return completer.future;
      },
    );
    final batch = coordinator.startBatch(
      List.generate(12, target),
      clientId: 1,
      recoveryGeneration: 1,
      pathGeneration: 1,
      force: true,
    );
    await flush();
    expect(starts, 4);
    batch.cancel();
    for (final completer in pending) {
      completer.complete(const ProxyPingResult.ok(Duration(milliseconds: 20)));
    }
    final results = await batch.done;
    expect(starts, 4);
    expect(results, hasLength(4));
    expect(ProxyPingDiagnostics.cancellations, 1);
  });

  test('stale batches cache results but do not publish UI updates', () async {
    var updates = 0;
    final coordinator = ProxyPingCoordinator(
      executor: (_, _) async =>
          const ProxyPingResult.ok(Duration(milliseconds: 30)),
    );
    final batch = coordinator.startBatch(
      [target(1)],
      clientId: 1,
      recoveryGeneration: 1,
      pathGeneration: 1,
      isCurrent: () => false,
      onUpdate: (_) => updates += 1,
    );
    await batch.done;
    expect(updates, 0);
    expect(ProxyPingDiagnostics.staleRejects, 1);
  });

  test('sorting pins selected then latency and preserves original ties', () {
    final a = target(1, originalIndex: 0);
    final b = target(2, originalIndex: 1);
    final c = target(3, originalIndex: 2);
    final d = target(4, originalIndex: 3);
    final now = DateTime(2026);
    final snapshots = <String, ProxyPingSnapshot>{
      a.key: ProxyPingSnapshot(
        target: a,
        result: const ProxyPingResult.ok(Duration(milliseconds: 300)),
        measuredAt: now,
      ),
      b.key: ProxyPingSnapshot(
        target: b,
        result: const ProxyPingResult.ok(Duration(milliseconds: 100)),
        measuredAt: now,
      ),
      d.key: ProxyPingSnapshot(
        target: d,
        result: const ProxyPingResult.failed(ProxyPingFailure.timeout),
        measuredAt: now,
      ),
    };
    expect(sortProxyPingTargets([a, b, c, d], snapshots, selectedKey: a.key), [
      a,
      b,
      c,
      d,
    ]);
    expect(sortProxyPingTargets([a, b, c, d], snapshots), [b, a, c, d]);
  });

  test('same endpoint with different credentials has a different identity', () {
    final first = config(8, secret: 'aabb');
    final second = first.copy(secret: 'ccdd');
    expect(first.pingIdentity, isNot(second.pingIdentity));
    expect(first.pingIdentity, hasLength(64));
    expect(first.matchesTdProxy(first.tdProxy), isTrue);
    expect(first.matchesTdProxy(second.tdProxy), isFalse);
  });

  test('speed tests cannot mutate TDLib proxy inventory', () {
    final source = File('lib/settings/proxy_ping.dart').readAsStringSync();
    expect(source, isNot(contains("'@type': 'addProxy'")));
    expect(source, isNot(contains("'@type': 'editProxy'")));
    expect(source, isNot(contains("'@type': 'removeProxy'")));
  });

  test('auto switch includes catalog targets and applies only a winner', () {
    final source = File(
      'lib/settings/proxy_auto_switch.dart',
    ).readAsStringSync();
    expect(source, contains('ProxyCatalog.fetch()'));
    expect(source, contains('ProxyPingTargetSource.catalog'));
    expect(source, contains('await _client.applyProxyConfig(config,'));
    expect(source, isNot(contains("'@type': 'addProxy'")));
  });

  test(
    'proxy page exposes progressive states and managed identity matching',
    () {
      final source = File('lib/settings/proxy_view.dart').readAsStringSync();
      expect(source, contains('proxyPingPending'));
      expect(source, contains('proxyFastest'));
      expect(source, contains('matchesTdProxy'));
      expect(source, contains('matchesTdEndpoint'));
      expect(source, contains('ProxyOwnership.catalogManaged'));
      expect(source, contains('adoptCatalogManaged'));
    },
  );
}
