//
//  wallpaper_tilt.dart
//
//  Accelerometer tilt parallax mirroring official Telegram Android
//  WallpaperParallaxEffect: pitch/roll → ±16dp translation with a smoothed
//  3-sample buffer. The backdrop is pre-scaled by 32dp total margin so the
//  translation never reveals an edge.
//

import '../app/thermal_work_metrics.dart';
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:sensors_plus/sensors_plus.dart';

class WallpaperTilt extends ChangeNotifier {
  WallpaperTilt._();

  static final WallpaperTilt shared = WallpaperTilt._();

  static const int _bufferSize = 3;

  final List<double> _rollBuffer = [];
  final List<double> _pitchBuffer = [];
  // Cancelled both when motion pauses and in dispose; the lint cannot follow
  // the singleton's explicit enable/disable lifecycle.
  // ignore: cancel_subscriptions
  StreamSubscription<AccelerometerEvent>? _subscription;
  final Set<Object> _owners = {};
  bool _listening = false;

  void setOwnerActive(Object owner, bool active, {bool resetOffset = true}) {
    if (active) {
      _owners.add(owner);
    } else {
      _owners.remove(owner);
    }
    setEnabled(_owners.isNotEmpty, resetOffset: resetOffset && _owners.isEmpty);
  }

  double _offsetX = 0;
  double _offsetY = 0;

  /// Translation in logical px (official uses 16dp).
  Offset get offset => Offset(_offsetX, _offsetY);

  bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  void setEnabled(bool enabled, {bool resetOffset = true}) {
    if (!supported) return;
    if (_listening == enabled) {
      if (!enabled && resetOffset && (_offsetX != 0 || _offsetY != 0)) {
        _offsetX = 0;
        _offsetY = 0;
        notifyListeners();
      }
      return;
    }
    _listening = enabled;
    if (enabled) {
      _rollBuffer.clear();
      _pitchBuffer.clear();
      _subscription = accelerometerEventStream().listen(_onEvent);
    } else {
      final subscription = _subscription;
      _subscription = null;
      unawaited(subscription?.cancel());
      if (resetOffset && (_offsetX != 0 || _offsetY != 0)) {
        _offsetX = 0;
        _offsetY = 0;
        notifyListeners();
      }
    }
  }

  void _onEvent(AccelerometerEvent event) {
    if (!_listening) return;
    ThermalWorkMetrics.shared.add(ThermalWorkCounter.tiltEvents);
    const gravity = 9.81;
    final x = event.x / gravity;
    final y = event.y / gravity;
    final z = event.z / gravity;

    var pitch = math.atan2(x, math.sqrt(y * y + z * z)) / math.pi * 2.0;
    var roll = math.atan2(y, math.sqrt(x * x + z * z)) / math.pi * 2.0;

    _pitchBuffer.add(pitch);
    _rollBuffer.add(roll);
    while (_pitchBuffer.length > _bufferSize) {
      _pitchBuffer.removeAt(0);
    }
    while (_rollBuffer.length > _bufferSize) {
      _rollBuffer.removeAt(0);
    }
    pitch = _pitchBuffer.reduce((a, b) => a + b) / _pitchBuffer.length;
    roll = _rollBuffer.reduce((a, b) => a + b) / _rollBuffer.length;

    if (roll > 1) {
      roll = 2 - roll;
    } else if (roll < -1) {
      roll = -2 - roll;
    }
    pitch = pitch.clamp(-1.0, 1.0);
    roll = roll.clamp(-1.0, 1.0);

    final nextX = pitch * 16.0;
    final nextY = roll * 16.0;
    if ((nextX - _offsetX).abs() < 0.05 && (nextY - _offsetY).abs() < 0.05) {
      return;
    }
    ThermalWorkMetrics.shared.add(ThermalWorkCounter.tiltNotifications);
    _offsetX = nextX;
    _offsetY = nextY;
    notifyListeners();
  }

  @override
  void dispose() {
    _listening = false;
    final subscription = _subscription;
    _subscription = null;
    unawaited(subscription?.cancel());
    super.dispose();
  }
}
