//
//  proxy_ping_coordinator.dart
//
//  Process-wide bounded proxy speed-test scheduler. It keeps proxy credentials
//  out of logs/persistence, coalesces identical work and lets UI/auto-switch
//  share the same four TDLib requests per account.
//

import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import '../tdlib/connection_status.dart';
import '../tdlib/td_client.dart';
import 'proxy_config.dart';
import 'proxy_ping.dart';

enum ProxyPingTargetSource { catalog, user }

class ProxyPingTarget {
  const ProxyPingTarget({
    required this.config,
    required this.source,
    this.tdProxyId,
    this.originalIndex = 0,
  });

  final ProxyConfig config;
  final ProxyPingTargetSource source;
  final int? tdProxyId;
  final int originalIndex;

  String get key => config.pingIdentity;
}

class ProxyPingSnapshot {
  const ProxyPingSnapshot({
    required this.target,
    required this.result,
    required this.measuredAt,
    this.fromCache = false,
  });

  final ProxyPingTarget target;
  final ProxyPingResult result;
  final DateTime measuredAt;
  final bool fromCache;

  ProxyPingSnapshot asCacheHit() => ProxyPingSnapshot(
    target: target,
    result: result,
    measuredAt: measuredAt,
    fromCache: true,
  );
}

class ProxyPingBatchProgress {
  const ProxyPingBatchProgress({
    required this.total,
    required this.completed,
    required this.reachable,
    required this.running,
  });

  final int total;
  final int completed;
  final int reachable;
  final bool running;
}

class ProxyPingBatchUpdate {
  const ProxyPingBatchUpdate({required this.snapshot, required this.progress});

  final ProxyPingSnapshot snapshot;
  final ProxyPingBatchProgress progress;
}

/// Stable ordering used after a batch completes: selected, reachable by
/// latency, untested, then failed. Original catalog/user order breaks ties.
List<ProxyPingTarget> sortProxyPingTargets(
  Iterable<ProxyPingTarget> input,
  Map<String, ProxyPingSnapshot> snapshots, {
  String? selectedKey,
}) {
  final targets = input.toList(growable: false);
  int rank(ProxyPingTarget target) {
    final result = snapshots[target.key]?.result;
    if (result?.ok ?? false) return 0;
    if (result == null) return 1;
    return 2;
  }

  return [...targets]..sort((a, b) {
    final aSelected = a.key == selectedKey;
    final bSelected = b.key == selectedKey;
    if (aSelected != bSelected) return aSelected ? -1 : 1;
    final ranked = rank(a).compareTo(rank(b));
    if (ranked != 0) return ranked;
    final aResult = snapshots[a.key]?.result;
    final bResult = snapshots[b.key]?.result;
    if ((aResult?.ok ?? false) && (bResult?.ok ?? false)) {
      final latency = aResult!.milliseconds.compareTo(bResult!.milliseconds);
      if (latency != 0) return latency;
    }
    return a.originalIndex.compareTo(b.originalIndex);
  });
}

class ProxyPingBatch {
  ProxyPingBatch._(this.done, this._cancel);

  final Future<Map<String, ProxyPingSnapshot>> done;
  final VoidCallback _cancel;

  void cancel() => _cancel();
}

typedef ProxyPingExecutor =
    Future<ProxyPingResult> Function(ProxyConfig config, int clientId);

class ProxyPingDiagnostics {
  ProxyPingDiagnostics._();

  static int batches = 0;
  static int targets = 0;
  static int cacheHits = 0;
  static int sharedRequests = 0;
  static int current = 0;
  static int peak = 0;
  static int successes = 0;
  static int timeouts = 0;
  static int failures = 0;
  static int cancellations = 0;
  static int staleRejects = 0;
  static int totalBatchMs = 0;
  static int lastBatchMs = 0;
  static int peakBatchMs = 0;
  static int uiBatches = 0;
  static int autoSwitchBatches = 0;

  static Map<String, int> get debugSnapshot => {
    'batches': batches,
    'targets': targets,
    'cacheHits': cacheHits,
    'sharedRequests': sharedRequests,
    'current': current,
    'peak': peak,
    'successes': successes,
    'timeouts': timeouts,
    'failures': failures,
    'cancellations': cancellations,
    'staleRejects': staleRejects,
    'totalBatchMs': totalBatchMs,
    'lastBatchMs': lastBatchMs,
    'peakBatchMs': peakBatchMs,
    'uiBatches': uiBatches,
    'autoSwitchBatches': autoSwitchBatches,
    'workers': ProxyPingCoordinator.maxConcurrentPerClient,
  };

  @visibleForTesting
  static void reset() {
    batches = 0;
    targets = 0;
    cacheHits = 0;
    sharedRequests = 0;
    current = 0;
    peak = 0;
    successes = 0;
    timeouts = 0;
    failures = 0;
    cancellations = 0;
    staleRejects = 0;
    totalBatchMs = 0;
    lastBatchMs = 0;
    peakBatchMs = 0;
    uiBatches = 0;
    autoSwitchBatches = 0;
  }
}

class ProxyPingCoordinator {
  ProxyPingCoordinator({ProxyPingExecutor? executor})
    : _executor = executor ?? _defaultExecutor;

  static final ProxyPingCoordinator shared = ProxyPingCoordinator();
  static const maxConcurrentPerClient = 4;
  static const cacheTtl = Duration(minutes: 5);

  final ProxyPingExecutor _executor;
  final Map<int, _ClientPingQueue> _queues = {};
  final Map<_ScopedProxyKey, ProxyPingSnapshot> _cache = {};
  final Map<_ScopedProxyKey, Future<ProxyPingSnapshot>> _inFlight = {};

  static Future<ProxyPingResult> _defaultExecutor(
    ProxyConfig config,
    int clientId,
  ) => pingProxyConfig(config, client: TdClient.shared, clientId: clientId);

  ProxyPingSnapshot? cached(
    ProxyPingTarget target, {
    required int clientId,
    required int recoveryGeneration,
    int? pathGeneration,
  }) {
    final path = pathGeneration ?? ConnectionStatus.shared.pathGeneration;
    _pruneClientScope(
      clientId,
      recoveryGeneration: recoveryGeneration,
      pathGeneration: path,
    );
    final key = _ScopedProxyKey(clientId, recoveryGeneration, path, target.key);
    final value = _cache[key];
    if (value == null) return null;
    if (DateTime.now().difference(value.measuredAt) > cacheTtl) {
      _cache.remove(key);
      return null;
    }
    ProxyPingDiagnostics.cacheHits += 1;
    return ProxyPingSnapshot(
      target: target,
      result: value.result,
      measuredAt: value.measuredAt,
      fromCache: true,
    );
  }

  Future<ProxyPingSnapshot> measure(
    ProxyPingTarget target, {
    required int clientId,
    required int recoveryGeneration,
    int? pathGeneration,
    bool force = false,
    bool priority = false,
  }) {
    final path = pathGeneration ?? ConnectionStatus.shared.pathGeneration;
    _pruneClientScope(
      clientId,
      recoveryGeneration: recoveryGeneration,
      pathGeneration: path,
    );
    final key = _ScopedProxyKey(clientId, recoveryGeneration, path, target.key);
    if (!force) {
      final hit = cached(
        target,
        clientId: clientId,
        recoveryGeneration: recoveryGeneration,
        pathGeneration: path,
      );
      if (hit != null) return Future.value(hit);
    }
    final shared = _inFlight[key];
    if (shared != null) {
      ProxyPingDiagnostics.sharedRequests += 1;
      return shared.then(
        (snapshot) => ProxyPingSnapshot(
          target: target,
          result: snapshot.result,
          measuredAt: snapshot.measuredAt,
          fromCache: snapshot.fromCache,
        ),
      );
    }

    final completer = Completer<ProxyPingSnapshot>();
    final future = completer.future;
    _inFlight[key] = future;
    final task = _QueuedProxyPing(
      key: key,
      target: target,
      completer: completer,
    );
    final queue = _queues.putIfAbsent(clientId, _ClientPingQueue.new);
    (priority ? queue.priority : queue.normal).add(task);
    _drain(clientId, queue);
    return future;
  }

  ProxyPingBatch startBatch(
    Iterable<ProxyPingTarget> input, {
    required int clientId,
    required int recoveryGeneration,
    int? pathGeneration,
    bool force = false,
    String source = 'ui',
    bool Function()? isCurrent,
    ValueChanged<ProxyPingBatchUpdate>? onUpdate,
  }) {
    final targets = input.toList(growable: false);
    var cancelled = false;
    final completer = Completer<Map<String, ProxyPingSnapshot>>();
    final startedAt = DateTime.now();
    ProxyPingDiagnostics.batches += 1;
    ProxyPingDiagnostics.targets += targets.length;
    if (source == 'autoSwitch') {
      ProxyPingDiagnostics.autoSwitchBatches += 1;
    } else {
      ProxyPingDiagnostics.uiBatches += 1;
    }

    Future<void>(() async {
      final results = <String, ProxyPingSnapshot>{};
      var cursor = 0;
      var completed = 0;
      var reachable = 0;
      Future<void> worker() async {
        while (!cancelled && cursor < targets.length) {
          final target = targets[cursor++];
          final snapshot = await measure(
            target,
            clientId: clientId,
            recoveryGeneration: recoveryGeneration,
            pathGeneration: pathGeneration,
            force: force,
          );
          results[target.key] = snapshot;
          completed += 1;
          if (snapshot.result.ok) reachable += 1;
          final current = isCurrent?.call() ?? true;
          if (current && !cancelled) {
            onUpdate?.call(
              ProxyPingBatchUpdate(
                snapshot: snapshot,
                progress: ProxyPingBatchProgress(
                  total: targets.length,
                  completed: completed,
                  reachable: reachable,
                  running: completed < targets.length,
                ),
              ),
            );
          } else if (!current) {
            ProxyPingDiagnostics.staleRejects += 1;
          }
        }
      }

      await Future.wait(
        List.generate(
          targets.length.clamp(0, maxConcurrentPerClient),
          (_) => worker(),
        ),
      );
      if (cancelled) ProxyPingDiagnostics.cancellations += 1;
      final elapsed = DateTime.now().difference(startedAt).inMilliseconds;
      ProxyPingDiagnostics.lastBatchMs = elapsed;
      ProxyPingDiagnostics.totalBatchMs += elapsed;
      if (elapsed > ProxyPingDiagnostics.peakBatchMs) {
        ProxyPingDiagnostics.peakBatchMs = elapsed;
      }
      if (!completer.isCompleted) completer.complete(results);
    });

    return ProxyPingBatch._(completer.future, () => cancelled = true);
  }

  void _drain(int clientId, _ClientPingQueue queue) {
    while (queue.running < maxConcurrentPerClient && queue.hasWork) {
      final task = queue.priority.isNotEmpty
          ? queue.priority.removeFirst()
          : queue.normal.removeFirst();
      queue.running += 1;
      ProxyPingDiagnostics.current += 1;
      if (ProxyPingDiagnostics.current > ProxyPingDiagnostics.peak) {
        ProxyPingDiagnostics.peak = ProxyPingDiagnostics.current;
      }
      unawaited(
        _executor(task.target.config, clientId)
            .then((result) {
              final snapshot = ProxyPingSnapshot(
                target: task.target,
                result: result,
                measuredAt: DateTime.now(),
              );
              _cache[task.key] = snapshot;
              if (result.ok) {
                ProxyPingDiagnostics.successes += 1;
              } else if (result.failure == ProxyPingFailure.timeout) {
                ProxyPingDiagnostics.timeouts += 1;
              } else {
                ProxyPingDiagnostics.failures += 1;
              }
              if (!task.completer.isCompleted) {
                task.completer.complete(snapshot);
              }
            })
            .catchError((Object _) {
              final snapshot = ProxyPingSnapshot(
                target: task.target,
                result: const ProxyPingResult.failed(),
                measuredAt: DateTime.now(),
              );
              _cache[task.key] = snapshot;
              ProxyPingDiagnostics.failures += 1;
              if (!task.completer.isCompleted) {
                task.completer.complete(snapshot);
              }
            })
            .whenComplete(() {
              _inFlight.remove(task.key);
              queue.running -= 1;
              ProxyPingDiagnostics.current -= 1;
              if (!queue.hasWork && queue.running == 0) {
                _queues.remove(clientId);
              } else {
                _drain(clientId, queue);
              }
            }),
      );
    }
  }

  @visibleForTesting
  void clearCache() => _cache.clear();

  void _pruneClientScope(
    int clientId, {
    required int recoveryGeneration,
    required int pathGeneration,
  }) {
    _cache.removeWhere(
      (key, _) =>
          key.clientId == clientId &&
          (key.recoveryGeneration != recoveryGeneration ||
              key.pathGeneration != pathGeneration),
    );
  }
}

class _ScopedProxyKey {
  const _ScopedProxyKey(
    this.clientId,
    this.recoveryGeneration,
    this.pathGeneration,
    this.proxyKey,
  );

  final int clientId;
  final int recoveryGeneration;
  final int pathGeneration;
  final String proxyKey;

  @override
  bool operator ==(Object other) =>
      other is _ScopedProxyKey &&
      other.clientId == clientId &&
      other.recoveryGeneration == recoveryGeneration &&
      other.pathGeneration == pathGeneration &&
      other.proxyKey == proxyKey;

  @override
  int get hashCode =>
      Object.hash(clientId, recoveryGeneration, pathGeneration, proxyKey);
}

class _QueuedProxyPing {
  const _QueuedProxyPing({
    required this.key,
    required this.target,
    required this.completer,
  });

  final _ScopedProxyKey key;
  final ProxyPingTarget target;
  final Completer<ProxyPingSnapshot> completer;
}

class _ClientPingQueue {
  int running = 0;
  final Queue<_QueuedProxyPing> priority = Queue();
  final Queue<_QueuedProxyPing> normal = Queue();

  bool get hasWork => priority.isNotEmpty || normal.isNotEmpty;
}
