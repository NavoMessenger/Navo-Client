import 'package:flutter/widgets.dart';
import 'thermal_work_metrics.dart';

/// `inactive` is a transient focus/input state on desktop and while a mobile
/// system overlay is shown. It must not tear down visible animation work.
bool isVisualForegroundLifecycle(AppLifecycleState? state) =>
    state == null ||
    state == AppLifecycleState.resumed ||
    state == AppLifecycleState.inactive;

/// Waits for fresh foreground frames even when the engine resumes from a
/// screen-off state with no animation or input already requesting another
/// frame. Calling `endOfFrame` twice without explicitly scheduling each frame
/// can leave visual-resource admission closed indefinitely after wake.
Future<void> waitForVisualFrames([int count = 1]) async {
  for (var index = 0; index < count; index++) {
    WidgetsBinding.instance.ensureVisualUpdate();
    await WidgetsBinding.instance.endOfFrame;
  }
}

enum WorkDemand { userRequest, visibleContent, prefetch, maintenance }

@immutable
class VisualActivityState {
  const VisualActivityState({
    required this.foreground,
    required this.pageActive,
    required this.inViewport,
    required this.mounted,
    this.occluded = false,
  });
  final bool foreground;
  final bool pageActive;
  final bool inViewport;
  final bool mounted;
  final bool occluded;
  bool get active =>
      foreground && pageActive && inViewport && mounted && !occluded;
}

/// Ownership token only; playback and resources stay with their existing owners.
class VisualWorkLease {
  bool _released = false;
  bool _active = false;
  bool get active => !_released && _active;
  void update(VisualActivityState state) {
    if (_released) return;
    _active = state.active;
    ThermalWorkMetrics.shared.setVisualState(
      this,
      !state.foreground
          ? ThermalVisualState.background
          : !state.pageActive
          ? ThermalVisualState.pageInactive
          : state.occluded
          ? ThermalVisualState.routeOffstage
          : !state.inViewport
          ? ThermalVisualState.offscreen
          : ThermalVisualState.visible,
    );
  }

  void markVisibleBehindRoute() {
    if (active)
      ThermalWorkMetrics.shared.setVisualState(
        this,
        ThermalVisualState.visibleBehindRoute,
      );
  }

  void release() {
    _released = true;
    _active = false;
    ThermalWorkMetrics.shared.releaseOwner(this);
  }
}
