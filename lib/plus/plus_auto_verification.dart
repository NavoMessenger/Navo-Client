import 'dart:async';

/// One bounded, cancellable operation. Late network replies never commit state.
class PlusAutoVerification {
  Future<void>? _pending;
  Object? _key;
  int _generation = 0;
  Completer<void>? _cancelled;

  void cancel() {
    _generation++;
    _pending = null;
    _key = null;
    final pending = _cancelled;
    _cancelled = null;
    if (pending != null && !pending.isCompleted) pending.complete();
  }

  Future<void> run({
    required Object key,
    required bool Function() isCurrent,
    required Future<void> Function(void Function() check) action,
    Duration timeout = const Duration(seconds: 30),
  }) {
    if (_pending != null && _key == key) return _pending!;
    cancel();
    final generation = _generation;
    final cancelled = _cancelled = Completer<void>();
    _key = key;
    void check() {
      if (generation != _generation || !isCurrent()) {
        throw StateError('plusVerificationCancelled');
      }
    }

    final operation = Future<void>(() async {
      check();
      await action(check);
      check();
    });
    final result =
        Future.any<void>([
          operation,
          cancelled.future.then<void>(
            (_) => throw StateError('plusVerificationCancelled'),
          ),
        ]).timeout(
          timeout,
          onTimeout: () {
            if (generation == _generation) cancel();
            throw StateError('plusVerificationTimeout');
          },
        );
    return _pending = result.whenComplete(() {
      if (generation == _generation) {
        _pending = null;
        _key = null;
        _cancelled = null;
      }
    });
  }
}
