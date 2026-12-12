import 'package:flutter/scheduler.dart';
import 'package:flutter/widgets.dart';

import 'wallpaper_render_math.dart';
import 'wallpaper_render_policy.dart';

/// One clock for all visible moving wallpaper instances, on every platform.
/// A shared phase lets equal palettes coalesce into one in-flight frame.
class WallpaperMotionClock with WidgetsBindingObserver {
  WallpaperMotionClock({bool observeLifecycle = true})
    : _observes = observeLifecycle {
    _ticker = Ticker(_tick, debugLabel: 'wallpaper-shared-motion');
    if (_observes) WidgetsBinding.instance.addObserver(this);
  }
  static final shared = WallpaperMotionClock();
  final bool _observes;
  late final Ticker _ticker;
  final _owners = <Object, VoidCallback>{};
  Duration _elapsed = Duration.zero;
  Duration _base = Duration.zero;
  Duration _lastEmission = Duration.zero;
  int _emissions = 0;

  bool get _foreground {
    final state = WidgetsBinding.instance.lifecycleState;
    return state == null || state == AppLifecycleState.resumed;
  }

  ({int phase, double progress}) get frame => gradientPhaseAndProgress(
    (_elapsed.inMicroseconds %
            WallpaperRenderPolicy.motionCycle.inMicroseconds) /
        WallpaperRenderPolicy.motionCycle.inMicroseconds,
  );
  Map<String, int> get debugSnapshot => {
    'wallpaper_motion_owners': _owners.length,
    'wallpaper_motion_tickers': _ticker.isActive ? 1 : 0,
    'wallpaper_motion_emissions': _emissions,
  };
  WallpaperMotionLease acquire(VoidCallback callback) =>
      WallpaperMotionLease._(this, callback);

  void _sync() {
    if (_owners.isNotEmpty && _foreground) {
      if (!_ticker.isActive) {
        _base = _elapsed;
        _ticker.start();
      }
    } else if (_ticker.isActive) {
      _ticker.stop();
    }
  }

  void _tick(Duration elapsed) {
    _elapsed = _base + elapsed;
    if (_elapsed - _lastEmission < WallpaperRenderPolicy.frameInterval) return;
    _lastEmission = _elapsed;
    _emissions++;
    for (final entry in _owners.entries.toList(growable: false)) {
      if (_owners.containsKey(entry.key)) entry.value();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();

  void dispose() {
    _owners.clear();
    _ticker.dispose();
    if (_observes) WidgetsBinding.instance.removeObserver(this);
  }
}

class WallpaperMotionLease {
  WallpaperMotionLease._(this._clock, this._callback);
  final WallpaperMotionClock _clock;
  final VoidCallback _callback;
  bool _disposed = false;
  bool _active = false;
  void setActive(bool active) {
    if (_disposed || _active == active) return;
    _active = active;
    if (active) {
      _clock._owners[this] = _callback;
    } else {
      _clock._owners.remove(this);
    }
    _clock._sync();
  }

  void dispose() {
    if (_disposed) return;
    setActive(false);
    _disposed = true;
  }
}
