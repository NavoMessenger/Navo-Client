import 'package:flutter/scheduler.dart';

import 'route_work_owner.dart';
import 'transition_idle_work.dart';

/// Coalesces presentation mutations without holding up primary data delivery.
/// Supplementary results wait for motion; confirmed business operations do not.
class RoutePresentationBatch {
  RoutePresentationBatch({
    required this.owner,
    required this.commit,
    TransitionIdleWork? scheduler,
  }) : _scheduler = scheduler ?? TransitionIdleWork.shared;
  final RouteWorkOwner owner;
  final void Function(void Function()) commit;
  final TransitionIdleWork _scheduler;
  final _primary = <Object, (void Function(), bool Function())>{};
  final _supplementary = <Object, (void Function(), bool Function())>{};
  int? _primaryFrame;
  bool _disposed = false;

  void add(Object key, void Function() mutation, {bool supplementary = true}) {
    if (_disposed || !owner.isCurrent) return;
    final target = supplementary ? _supplementary : _primary;
    target[key] = (mutation, owner.capture());
    if (supplementary) {
      _scheduler.enqueue(
        () => _flush(_supplementary),
        isCurrent: () => !_disposed && owner.isCurrent,
        owner: owner,
        taskKey: this,
      );
    } else {
      _primaryFrame ??= SchedulerBinding.instance.scheduleFrameCallback((_) {
        _primaryFrame = null;
        _flush(_primary);
      });
    }
  }

  void _flush(Map<Object, (void Function(), bool Function())> pending) {
    final mutations = pending.values
        .where((entry) => entry.$2())
        .map((entry) => entry.$1)
        .toList();
    pending.clear();
    if (_disposed || !owner.isCurrent || mutations.isEmpty) return;
    commit(() {
      for (final mutation in mutations) {
        mutation();
      }
    });
  }

  void dispose() {
    _disposed = true;
    final frame = _primaryFrame;
    if (frame != null) {
      SchedulerBinding.instance.cancelFrameCallbackWithId(frame);
    }
    _primary.clear();
    _supplementary.clear();
    _scheduler.cancelOwner(owner);
  }
}
