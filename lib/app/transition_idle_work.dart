import 'dart:collection';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

import 'route_work_owner.dart';
import 'transition_coordinator.dart';

class _IdleTask {
  _IdleTask(this.work, this.isCurrent, this.owner, this.key);
  VoidCallback work;
  bool Function() isCurrent;
  final RouteWorkOwner? owner;
  final Object? key;
  bool get current => (owner?.isCurrent ?? true) && isCurrent();
  bool get runnable => owner?.canRun ?? true;
}

/// Reconstructible UI work runs after motion, at most one launch per frame.
/// Critical history, account mutations and confirmed sends never use this.
class TransitionIdleWork {
  TransitionIdleWork({TransitionCoordinator? coordinator})
    : _coordinator = coordinator ?? TransitionCoordinator.shared {
    _coordinator.addListener(_schedule);
  }

  static final shared = TransitionIdleWork();
  final TransitionCoordinator _coordinator;
  final _pending = Queue<_IdleTask>();
  final _keyed = <(RouteWorkOwner, Object), _IdleTask>{};
  bool _scheduled = false;
  bool _disposed = false;
  int get pendingCount => _pending.length;

  void enqueue(
    VoidCallback work, {
    required bool Function() isCurrent,
    RouteWorkOwner? owner,
    Object? taskKey,
  }) {
    if (_disposed || !isCurrent() || owner?.isCurrent == false) return;
    final identity = owner != null && taskKey != null ? (owner, taskKey) : null;
    final existing = identity == null ? null : _keyed[identity];
    if (existing != null) {
      existing.work = work;
      existing.isCurrent = isCurrent;
    } else {
      final task = _IdleTask(work, isCurrent, owner, taskKey);
      _pending.add(task);
      if (identity != null) _keyed[identity] = task;
    }
    _schedule();
  }

  void _forget(_IdleTask task) {
    final owner = task.owner, key = task.key;
    if (owner != null && key != null && identical(_keyed[(owner, key)], task)) {
      _keyed.remove((owner, key));
    }
  }

  void cancelOwner(RouteWorkOwner owner) {
    _pending.removeWhere((task) {
      if (!identical(task.owner, owner)) return false;
      _forget(task);
      return true;
    });
  }

  /// Route visibility can change without a new animation (replace/remove).
  void resume() => _schedule();

  void _schedule() {
    if (_disposed ||
        _scheduled ||
        _pending.isEmpty ||
        _coordinator.profile.isAnimating)
      return;
    // Do not spin painted frames for an inactive retained route.
    if (!_pending.any((task) => !task.current || task.runnable)) return;
    _scheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (_disposed || _coordinator.profile.isAnimating) return;
      final count = _pending.length;
      for (var i = 0; i < count; i++) {
        final task = _pending.removeFirst();
        if (!task.current) {
          _forget(task);
          continue;
        }
        if (!task.runnable) {
          _pending.add(task);
          continue;
        }
        _forget(task);
        try {
          task.work();
        } finally {
          _schedule();
        }
        return;
      }
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _coordinator.removeListener(_schedule);
    _pending.clear();
    _keyed.clear();
  }
}
