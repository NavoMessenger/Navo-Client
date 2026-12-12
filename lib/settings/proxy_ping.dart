//
//  proxy_ping.dart
//
//  TDLib pingProxy helpers for list rows and shared-link testing.
//  Current TDLib only accepts a full `proxy` object (null = direct); proxy_id
//  is ignored and would silently ping without a proxy.
//

import 'dart:async';

import '../tdlib/connection_status.dart';
import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';
import 'proxy_config.dart';
import 'proxy_ping_cancellation.dart';
import 'web_proxy/web_proxy_transport.dart';

const proxyPingTimeout = Duration(seconds: 8);

enum ProxyPingFailure {
  timeout,
  networkUnavailable,
  tdlibRejected,
  invalidConfig,
  cancelled,
  unknown,
}

/// Result of a single proxy latency check.
class ProxyPingResult {
  const ProxyPingResult._({this.latency, this.failure});

  const ProxyPingResult.ok(Duration latency) : this._(latency: latency);

  const ProxyPingResult.failed([
    ProxyPingFailure reason = ProxyPingFailure.unknown,
  ]) : this._(failure: reason);

  final Duration? latency;
  final ProxyPingFailure? failure;

  bool get ok => latency != null && failure == null;

  int get milliseconds => latency?.inMilliseconds ?? -1;
}

Duration? _durationFromSeconds(Map<String, dynamic> result) {
  final seconds = result.dbl('seconds');
  if (seconds == null || seconds < 0) return null;
  return Duration(milliseconds: (seconds * 1000).round());
}

/// Pings a proxy that may not be in TDLib's list yet (e.g. shared links).
Future<ProxyPingResult> pingProxyConfig(
  ProxyConfig config, {
  TdClient? client,
  int? clientId,
  ProxyPingCancellation? cancellation,
}) async {
  if (cancellation?.isCancelled ?? false) {
    return const ProxyPingResult.failed(ProxyPingFailure.cancelled);
  }
  if (config.isWebProxy) {
    if (!config.copy(enabled: true).isUsable) {
      return const ProxyPingResult.failed(ProxyPingFailure.invalidConfig);
    }
    if (ConnectionStatus.shared.state == TdConnectionKind.waitingForNetwork) {
      return const ProxyPingResult.failed(ProxyPingFailure.networkUnavailable);
    }
    try {
      return await WebProxyTransport.shared.withPingRuntime(
        config,
        (runtime) => pingProxyConfig(
          runtime,
          client: client,
          clientId: clientId,
          cancellation: cancellation,
        ),
        cancellation: cancellation,
      );
    } on ProxyPingCancelled {
      return const ProxyPingResult.failed(ProxyPingFailure.cancelled);
    } on TimeoutException {
      return const ProxyPingResult.failed(ProxyPingFailure.timeout);
    } catch (_) {
      return ProxyPingResult.failed(
        (cancellation?.isCancelled ?? false)
            ? ProxyPingFailure.cancelled
            : ProxyPingFailure.networkUnavailable,
      );
    }
  }

  final typeValid =
      config.type == 'socks5' ||
      config.type == 'http' ||
      config.type == 'mtproto';
  if (config.server.trim().isEmpty ||
      config.port <= 0 ||
      config.port > 65535 ||
      !typeValid ||
      (config.type == 'mtproto' && config.secret.trim().isEmpty)) {
    return const ProxyPingResult.failed(ProxyPingFailure.invalidConfig);
  }
  final td = client ?? TdClient.shared;
  if (ConnectionStatus.shared.state == TdConnectionKind.waitingForNetwork) {
    return const ProxyPingResult.failed(ProxyPingFailure.networkUnavailable);
  }

  try {
    final request = {'@type': 'pingProxy', 'proxy': config.tdProxy};
    final operation =
        (clientId == null ? td.query(request) : td.queryTo(request, clientId))
            .timeout(proxyPingTimeout);
    final result = cancellation == null
        ? await operation
        : await cancellation.race(operation);
    final latency = _durationFromSeconds(result);
    if (latency != null) return ProxyPingResult.ok(latency);
    return const ProxyPingResult.failed();
  } on ProxyPingCancelled {
    return const ProxyPingResult.failed(ProxyPingFailure.cancelled);
  } on TimeoutException {
    return const ProxyPingResult.failed(ProxyPingFailure.timeout);
  } on TdError {
    if (ConnectionStatus.shared.state == TdConnectionKind.waitingForNetwork) {
      return const ProxyPingResult.failed(ProxyPingFailure.networkUnavailable);
    }
    return const ProxyPingResult.failed(ProxyPingFailure.tdlibRejected);
  } catch (_) {
    return const ProxyPingResult.failed();
  }
}
