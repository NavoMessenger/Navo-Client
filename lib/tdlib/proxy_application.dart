import 'dart:async';

import '../settings/proxy_config.dart';
import 'json_helpers.dart';

class AppliedProxy {
  const AppliedProxy(this.proxy, {this.created = false});
  final Map<String, dynamic>? proxy;
  final bool created;
}

/// Serializes configuration for one client, never network or sending work.
/// The query callback makes the exact JNI-independent TDLib protocol testable.
class ProxyApplication {
  ProxyApplication({required this.query, required this.isLive});
  final Future<Map<String, dynamic>> Function(Map<String, dynamic>, int) query;
  final bool Function(int) isLive;
  final Map<int, Future<void>> _tails = {};

  Future<T> forClient<T>(int id, Future<T> Function() work) {
    final result = (_tails[id] ?? Future<void>.value()).then((_) {
      if (!isLive(id)) throw StateError('TDLib client replaced');
      return work();
    });
    final tail = result.then<void>(
      (_) {},
      onError: (Object error, StackTrace stack) {},
    );
    _tails[id] = tail;
    unawaited(
      tail.then((_) {
        if (identical(_tails[id], tail)) _tails.remove(id);
      }),
    );
    return result;
  }

  // Call within forClient, including startup preference reads.
  Future<AppliedProxy> apply(
    int id,
    ProxyConfig config, {
    bool Function()? isCurrent,
  }) async {
    void check() {
      if (!isLive(id) || !(isCurrent?.call() ?? true)) {
        throw StateError('Proxy selection superseded');
      }
    }

    check();
    if (config.isWebProxy && config.enabled) {
      throw StateError('WEB requires a runtime adapter');
    }
    if (!config.configured) return const AppliedProxy(null);
    final response = await query({'@type': 'getProxies'}, id);
    check();
    final proxies =
        response.objects('proxies') ?? const <Map<String, dynamic>>[];
    if (!config.enabled) {
      if (proxies.any((proxy) => proxy.boolean('is_enabled') ?? false)) {
        await query({'@type': 'disableProxy'}, id);
      }
      return const AppliedProxy(null);
    }
    if (!config.isUsable) throw StateError('Invalid proxy configuration');
    for (final proxy in proxies) {
      if (!config.matchesTdProxy(proxy)) continue;
      final proxyId = proxy.integer('id');
      if (proxyId == null) throw StateError('Missing proxy ID');
      if (!(proxy.boolean('is_enabled') ?? false)) {
        await query({'@type': 'enableProxy', 'proxy_id': proxyId}, id);
      }
      return AppliedProxy({...proxy, 'is_enabled': true});
    }
    // addProxy(enable:true) is the activation. Never enable a second time.
    final proxy = await query(config.addProxyRequest, id);
    if (proxy.integer('id') == null) throw StateError('Missing proxy ID');
    return AppliedProxy(proxy, created: true);
  }
}
