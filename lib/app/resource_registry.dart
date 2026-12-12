import 'dart:async';

/// Ordered process resource teardown. Labels must describe resource classes,
/// never user data, paths, URLs or account/media identifiers.
enum ResourceShutdownPhase {
  stopAccepting,
  miniAppsAndCapture,
  calls,
  players,
  tdlib,
}

abstract interface class _ResourceLeaseBase {
  ResourceShutdownPhase get phase;
  String get label;
  Future<void> release();
}

/// A single-owner, idempotently releasable resource.
class ResourceLease<T> implements _ResourceLeaseBase {
  ResourceLease._({
    required this.value,
    required this.phase,
    required this.label,
    required this._disposer,
    required this._timeout,
    required this._onReleased,
  });

  final T value;
  @override
  final ResourceShutdownPhase phase;
  @override
  final String label;
  final FutureOr<void> Function(T value) _disposer;
  final Duration? _timeout;
  final void Function(_ResourceLeaseBase lease) _onReleased;
  Future<void>? _releaseFuture;

  bool get isReleased => _releaseFuture != null;

  @override
  Future<void> release() => _releaseFuture ??= () {
    final operation = Future<void>.sync(() => _disposer(value));
    final timeout = _timeout;
    return (timeout == null ? operation : operation.timeout(timeout))
        .whenComplete(() => _onReleased(this));
  }();
}

/// Prevents new registrations once shutdown starts and drains every lease in a
/// stable phase order. One failed resource does not skip later critical phases.
class ResourceRegistry {
  final Set<_ResourceLeaseBase> _leases = <_ResourceLeaseBase>{};
  Future<void>? _shutdownFuture;
  bool _accepting = true;

  bool get isAccepting => _accepting;
  int get activeLeaseCount => _leases.length;

  ResourceLease<T> register<T>({
    required T value,
    required ResourceShutdownPhase phase,
    required String label,
    required FutureOr<void> Function(T value) dispose,

    /// Null is reserved for process-critical native teardown. A Dart timeout
    /// cannot cancel native work; allowing the process to exit while that work
    /// continues can race C++ static destruction and abort at exit.
    Duration? timeout = const Duration(seconds: 2),
  }) {
    if (!_accepting) {
      throw StateError('ResourceRegistry is shutting down');
    }
    late final ResourceLease<T> lease;
    lease = ResourceLease<T>._(
      value: value,
      phase: phase,
      label: label,
      disposer: dispose,
      timeout: timeout,
      onReleased: _leases.remove,
    );
    _leases.add(lease);
    return lease;
  }

  Future<void> shutdown({
    void Function(String label, Object error, StackTrace stackTrace)? onError,
  }) => _shutdownFuture ??= _runShutdown(onError);

  Future<void> _runShutdown(
    void Function(String label, Object error, StackTrace stackTrace)? onError,
  ) async {
    _accepting = false;
    for (final phase in ResourceShutdownPhase.values) {
      final phaseLeases = _leases
          .where((lease) => lease.phase == phase)
          .toList(growable: false);
      for (final lease in phaseLeases) {
        try {
          await lease.release();
        } catch (error, stackTrace) {
          onError?.call(lease.label, error, stackTrace);
        }
      }
    }
  }
}
