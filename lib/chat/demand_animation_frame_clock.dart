import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import '../app/thermal_work_metrics.dart';
import '../app/visual_activity.dart';

typedef AnimationFrameCallback = void Function(Duration elapsed);

/// Sleeps between delivery deadlines instead of requesting every display
/// frame. The deadline retains phase; the display callback still owns paint.
class AnimationFrameClock with WidgetsBindingObserver {
  AnimationFrameClock._();
  static final shared = AnimationFrameClock._();
  final Set<AnimationFrameCallback> _listeners = {};
  final _callbackWork = Stopwatch();
  int? _frameId;
  Timer? _wakeTimer;
  Duration? _previousTimestamp;
  Duration _elapsed = Duration.zero;
  int _lastDeliveryMicros = 0;
  int _framesPerSecond = 30;
  bool _observing = false;
  bool _foreground = true;
  int get listenerCount => _listeners.length;
  int get elapsedMilliseconds => _elapsed.inMilliseconds;

  VoidCallback subscribe(AnimationFrameCallback callback) {
    _listeners.add(callback);
    if (!_observing) {
      _observing = true;
      WidgetsBinding.instance.addObserver(this);
      _foreground = isVisualForegroundLifecycle(
        WidgetsBinding.instance.lifecycleState,
      );
    }
    _schedule();
    return () {
      _listeners.remove(callback);
      if (_listeners.isEmpty) _stop();
    };
  }

  void _schedule() {
    if (_frameId != null ||
        _wakeTimer != null ||
        !_foreground ||
        _listeners.isEmpty)
      return;
    if (_previousTimestamp == null) {
      _requestFrame();
      return;
    }
    final interval = (1000000 / _framesPerSecond).round();
    final refresh =
        WidgetsBinding
            .instance
            .platformDispatcher
            .implicitView
            ?.display
            .refreshRate ??
        60;
    // Arm before the deadline so the next VSYNC can meet it. Waiting until
    // the exact boundary can miss that VSYNC and turn 30fps into 20fps.
    final lead = (500000 / (refresh > 0 ? refresh : 60)).round();
    final remaining = _lastDeliveryMicros + interval - _elapsed.inMicroseconds;
    final delay = remaining - lead - _callbackWork.elapsedMicroseconds;
    if (delay <= 0) {
      _requestFrame();
    } else {
      _wakeTimer = Timer(Duration(microseconds: delay), () {
        _wakeTimer = null;
        _requestFrame();
      });
    }
  }

  void _requestFrame() {
    if (_frameId != null || !_foreground || _listeners.isEmpty) return;
    _frameId = SchedulerBinding.instance.scheduleFrameCallback(_tick);
  }

  void _tick(Duration timestamp) {
    ThermalWorkMetrics.shared.add(ThermalWorkCounter.clockWakeups);
    _callbackWork
      ..reset()
      ..start();
    _frameId = null;
    if (!_foreground || _listeners.isEmpty) return;
    final previous = _previousTimestamp;
    _previousTimestamp = timestamp;
    if (previous != null) _elapsed += timestamp - previous;
    final interval = (1000000 / _framesPerSecond).round();
    final delta = _elapsed.inMicroseconds - _lastDeliveryMicros;
    // Display timestamps may land a few microseconds before the rational
    // deadline (notably 120Hz). A sub-millisecond tolerance avoids requesting
    // an otherwise redundant display frame without moving the phase anchor.
    const toleranceMicros = 500;
    if (delta >= interval - toleranceMicros) {
      _lastDeliveryMicros += ((delta + toleranceMicros) ~/ interval) * interval;
      ThermalWorkMetrics.shared.add(ThermalWorkCounter.clockDeliveries);
      for (final listener in List<AnimationFrameCallback>.of(_listeners)) {
        if (_listeners.contains(listener)) {
          ThermalWorkMetrics.shared.add(ThermalWorkCounter.clockCallbacks);
          listener(_elapsed);
        }
      }
    }
    _schedule();
  }

  void _cancelPending() {
    _wakeTimer?.cancel();
    _wakeTimer = null;
    if (_frameId != null)
      SchedulerBinding.instance.cancelFrameCallbackWithId(_frameId!);
    _frameId = null;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = isVisualForegroundLifecycle(state);
    _previousTimestamp = null;
    _cancelPending();
    if (_foreground) _schedule();
  }

  void setFrameRateLimit(int value) {
    _framesPerSecond = value.clamp(1, 60);
    _cancelPending();
    _schedule();
  }

  void _stop() {
    _cancelPending();
    _previousTimestamp = null;
    _callbackWork.stop();
    if (_observing) WidgetsBinding.instance.removeObserver(this);
    _observing = false;
  }

  void releaseAll() {
    _listeners.clear();
    _stop();
  }

  Map<String, int> get debugSnapshot => {
    'listeners': listenerCount,
    'running': _frameId == null && _wakeTimer == null ? 0 : 1,
    'framesPerSecond': _framesPerSecond,
  };
}
