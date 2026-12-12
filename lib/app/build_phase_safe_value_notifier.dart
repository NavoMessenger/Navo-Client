import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// A [ValueNotifier] that postpones notifications requested while Flutter is
/// building the current frame.
///
/// Navigator observers can run synchronously from `Navigator.restoreState`.
/// Updating a notifier from that callback would otherwise try to dirty
/// listeners that may already have been built in the same frame.
class BuildPhaseSafeValueNotifier<T> extends ValueNotifier<T> {
  BuildPhaseSafeValueNotifier(super.value);

  T? _pendingValue;
  bool _hasPendingValue = false;
  bool Function()? _pendingShouldCommit;
  bool _commitScheduled = false;
  bool _disposed = false;

  void setValue(T next, {bool Function()? shouldCommit}) {
    if (_disposed || (shouldCommit != null && !shouldCommit())) return;

    if (SchedulerBinding.instance.schedulerPhase !=
        SchedulerPhase.persistentCallbacks) {
      _pendingValue = null;
      _hasPendingValue = false;
      _pendingShouldCommit = null;
      value = next;
      return;
    }

    _pendingValue = next;
    _hasPendingValue = true;
    _pendingShouldCommit = shouldCommit;
    if (_commitScheduled) return;
    _commitScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _commitScheduled = false;
      if (_disposed) return;
      final pending = _pendingValue;
      final hasPending = _hasPendingValue;
      final canCommit = _pendingShouldCommit;
      _pendingValue = null;
      _hasPendingValue = false;
      _pendingShouldCommit = null;
      if (!hasPending || (canCommit != null && !canCommit())) return;
      value = pending as T;
    });
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pendingValue = null;
    _hasPendingValue = false;
    _pendingShouldCommit = null;
    super.dispose();
  }
}
