import 'dart:async';

/// For reconstructible snapshots and idempotent reconciliation only. One run
/// may be active and one latest-state run pending; callers in a pending batch
/// share its completion. Never use for payments, sends or ordered mutations.
class CoalescingTaskRunner {
  CoalescingTaskRunner(this.run);
  final Future<void> Function() run;
  Completer<void>? _active;
  Completer<void>? _pending;
  bool _scheduled = false;
  int _runs = 0;
  int _coalesced = 0;

  Map<String, int> get debugSnapshot => {
    'active': _active == null ? 0 : 1,
    'pending': _pending == null ? 0 : 1,
    'runs': _runs,
    'coalesced': _coalesced,
  };

  Future<void> request() {
    if (_pending != null) {
      _coalesced++;
    } else {
      _pending = Completer<void>();
    }
    final future = _pending!.future;
    if (_active == null && !_scheduled) {
      _scheduled = true;
      scheduleMicrotask(_drain);
    }
    return future;
  }

  Future<void> _drain() async {
    _scheduled = false;
    while (_pending != null) {
      final batch = _pending!;
      _pending = null;
      _active = batch;
      _runs++;
      try {
        await run();
        batch.complete();
      } catch (error, stack) {
        batch.completeError(error, stack);
      } finally {
        _active = null;
      }
    }
  }

  Future<void> flush() async {
    while (_pending != null || _active != null) {
      await (_pending ?? _active)!.future;
    }
  }
}
