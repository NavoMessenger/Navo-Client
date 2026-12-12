import 'dart:async';

/// A small FIFO used for native resource operations that must never overlap.
///
/// Errors are delivered to the caller that enqueued the operation, but are
/// swallowed by the internal tail so one failed platform call cannot poison
/// every later release attempt.
class AsyncOperationSerial {
  Future<void> _tail = Future<void>.value();
  int _pending = 0;

  int get pending => _pending;

  Future<T> run<T>(Future<T> Function() operation) {
    final result = Completer<T>();
    _pending += 1;
    _tail = _tail.then((_) async {
      try {
        result.complete(await operation());
      } catch (error, stackTrace) {
        result.completeError(error, stackTrace);
      } finally {
        _pending -= 1;
      }
    });
    return result.future;
  }

  /// Snapshot of all work queued before this getter was read.
  Future<void> get drained => _tail;
}
