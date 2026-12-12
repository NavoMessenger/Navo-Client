import 'dart:async';

/// TDLib's push result follows its updates, but Dart notification hydration and
/// platform presentation may still be awaiting work. Track that work separately
/// so a background engine cannot shut down immediately after the TDLib result.
class NotificationDeliveryWork {
  NotificationDeliveryWork({this.onPendingChanged});
  final void Function(int clientId, bool pending)? onPendingChanged;
  final _pending = <int, Set<Future<void>>>{};
  final _failures = <int, int>{};

  int failureRevision(int clientId) => _failures[clientId] ?? 0;

  void track(int clientId, Future<void> operation) {
    final work = operation.catchError((Object _) {
      _failures[clientId] = failureRevision(clientId) + 1;
    });
    final pending = _pending.putIfAbsent(clientId, () => {});
    final first = pending.isEmpty;
    pending.add(work);
    if (first) onPendingChanged?.call(clientId, true);
    unawaited(
      work.then((_) {
        pending.remove(work);
        if (pending.isEmpty && identical(_pending[clientId], pending)) {
          _pending.remove(clientId);
          onPendingChanged?.call(clientId, false);
        }
      }),
    );
  }

  Future<bool> drain(
    int clientId, {
    required int sinceFailureRevision,
    Duration timeout = const Duration(seconds: 8),
  }) async {
    final timer = Stopwatch()..start();
    while (_pending[clientId]?.isNotEmpty ?? false) {
      final remaining = timeout - timer.elapsed;
      if (remaining <= Duration.zero) return false;
      try {
        await Future.wait(_pending[clientId]!.toList()).timeout(remaining);
      } on TimeoutException {
        return false;
      }
    }
    return failureRevision(clientId) == sinceFailureRevision;
  }
}
