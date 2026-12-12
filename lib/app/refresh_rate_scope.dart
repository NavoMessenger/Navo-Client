import 'dart:async';
import 'dart:developer' as developer;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'refresh_rate_metrics.dart';
import 'transition_coordinator.dart';

/// Isolate-local native display information; child engines never share a score.
class RefreshRateDisplay {
  static final current = ValueNotifier<Map<String, dynamic>>(const {});
  static Map<String, Object?> lastReport = const {};
  static double? get nativeHz {
    final value = current.value['systemHz'];
    return value is num && value.isFinite && value > 1
        ? value.toDouble()
        : null;
  }

  /// On VRR Macs CGDisplayMode can report zero. The window's own maximum
  /// remains a better budget capability than a possibly different main screen.
  static double? get windowCapabilityHz {
    if (current.value['source'] != 'macos_nominal_mode') return null;
    final value = current.value['maximumHz'];
    return value is num && value.isFinite && value > 1
        ? value.toDouble()
        : null;
  }
}

/// Observes real input/scroll/navigation. It never schedules synthetic frames.
class RefreshRateScope extends StatefulWidget {
  const RefreshRateScope({
    super.key,
    required this.child,
    required this.role,
    this.diagnostics =
        kProfileMode || const bool.fromEnvironment('NAVO_REFRESH_TRACE'),
  });
  final Widget child;
  final String role;
  final bool diagnostics;
  @override
  State<RefreshRateScope> createState() => _RefreshRateScopeState();
}

class _RefreshRateScopeState extends State<RefreshRateScope>
    with WidgetsBindingObserver {
  static const _channel = MethodChannel('navo/refresh_rate');
  final _metrics = RefreshRateMetrics();
  final _instance = developer.Timeline.now;
  final _pointers = <int>{};
  bool _scrolling = false, _measuring = false;
  Timer? _scrollEnd;
  Timer? _release, _pulseEnd, _sampling;
  ui.FlutterView? _view;
  bool _foreground = true, _active = false, _pulse = false, _disposed = false;
  Future<void> _operations = Future<void>.value();
  int _boundary = 0;
  String _signature = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    TransitionCoordinator.shared.addListener(_update);
    if (widget.diagnostics) {
      SchedulerBinding.instance.addTimingsCallback(_frames);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _view = View.maybeOf(context);
    final state = WidgetsBinding.instance.lifecycleState;
    _foreground = state == null || state == AppLifecycleState.resumed;
    _snapshot();
  }

  Future<void> _enqueue(String method, [Object? args]) {
    _operations = _operations.then((_) async {
      try {
        final result = await _channel.invokeMapMethod<String, dynamic>(
          method,
          args,
        );
        if (_disposed || result == null) return;
        RefreshRateDisplay.current.value = result;
        final signature =
            '${result['displayToken']}|${result['systemHz']}|${result['maximumHz']}|${_view?.display.refreshRate}';
        if (_signature != signature) {
          _signature = signature;
          _resetBoundary();
        }
      } on MissingPluginException {
        if (!_disposed) RefreshRateDisplay.current.value = const {};
      } on PlatformException {
        // System policy and unavailable surfaces must never block interaction.
      }
    });
    return _operations;
  }

  Future<void> _snapshot() => _enqueue('snapshot');

  void _resetBoundary() {
    _boundary = developer.Timeline.now;
    _metrics.clear();
    RefreshRateDisplay.lastReport = const {};
    if (_measuring && _foreground) _metrics.begin(_boundary);
  }

  bool get _demand =>
      _foreground &&
      (_pointers.isNotEmpty ||
          _scrolling ||
          _pulse ||
          TransitionCoordinator.shared.profile.isAnimating);

  void _update() {
    if (_disposed) return;
    final measuring =
        widget.diagnostics &&
        _foreground &&
        (_scrolling || TransitionCoordinator.shared.profile.isAnimating);
    if (measuring && !_measuring) {
      _metrics.begin(developer.Timeline.now);
    } else if (!measuring && _measuring) {
      _metrics.end(developer.Timeline.now);
    }
    _measuring = measuring;
    if (_demand) {
      _release?.cancel();
      _release = null;
      if (_active) return;
      _active = true;
      _enqueue('setInteraction', true);
      // Poll only during interaction: catches cross-monitor moves even when
      // Flutter does not publish a metrics change. No idle native polling.
      _sampling = Timer.periodic(const Duration(seconds: 1), (_) {
        unawaited(_snapshot().then((_) => _report()));
      });
    } else {
      // End measurement immediately; the grace period is policy, not activity.
      if (_release != null || !_active) return;
      _release = Timer(const Duration(milliseconds: 500), _stop);
    }
  }

  void _stop() {
    _release?.cancel();
    _release = null;
    _sampling?.cancel();
    _sampling = null;
    _metrics.end(developer.Timeline.now);
    _active = false;
    _measuring = false;
    _enqueue('setInteraction', false);
    // FrameTiming batches can arrive after the interaction ended.
    _report();
  }

  void _pulseInput() {
    _pulse = true;
    _pulseEnd?.cancel();
    _pulseEnd = Timer(const Duration(milliseconds: 150), () {
      _pulse = false;
      _update();
    });
    _update();
  }

  bool _scroll(ScrollNotification notification) {
    if (notification is ScrollStartNotification ||
        notification is ScrollUpdateNotification ||
        notification is OverscrollNotification) {
      _scrolling = true;
      _scrollEnd?.cancel();
      // A disposed scrollable need not send ScrollEndNotification.
      _scrollEnd = Timer(const Duration(milliseconds: 150), () {
        _scrolling = false;
        _update();
      });
      _update();
    } else if (notification is ScrollEndNotification) {
      _pulse = false;
      _pulseEnd?.cancel();
      _scrollEnd?.cancel();
      _scrolling = false;
      _update();
    }
    return false;
  }

  void _frames(List<ui.FrameTiming> frames) {
    if (!_foreground) return;
    for (final frame in frames) {
      final at = frame.timestampInMicroseconds(ui.FramePhase.vsyncStart);
      if (at < _boundary) continue;
      _metrics.record(
        at,
        frame.buildDuration.inMicroseconds,
        frame.rasterDuration.inMicroseconds,
      );
    }
    if (!_active) _report();
  }

  void _report() {
    if (!widget.diagnostics || _disposed) return;
    final native = RefreshRateDisplay.current.value;
    final report = _metrics.drain(
      flutterHz: _view?.display.refreshRate,
      systemHz: RefreshRateDisplay.nativeHz,
      windowCapabilityHz: RefreshRateDisplay.windowCapabilityHz,
      requestedHz: (native['requestedHz'] as num?)?.toDouble(),
      systemSource: native['source'] as String? ?? 'unknown',
    );
    if (report['frame_samples'] == 0) return;
    report['window_role'] = widget.role;
    report['window_instance'] = _instance;
    report['sample_at_us'] = developer.Timeline.now;
    report['power_save'] = native['powerSave'] as bool?;
    report['thermal_status'] = native['thermalStatus'] as num?;
    report['maximum_hz'] = native['maximumHz'] as num?;
    report['promotion_enabled'] = native['promotionEnabled'] as bool?;
    RefreshRateDisplay.lastReport = Map.unmodifiable(report);
    developer.postEvent('navo.refresh_rate', report);
    developer.Timeline.instantSync('navo.refresh_rate', arguments: report);
    debugPrint('[navo-refresh] $report');
  }

  @override
  void didChangeMetrics() {
    _resetBoundary();
    _snapshot();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = state == AppLifecycleState.resumed;
    _resetBoundary();
    if (!_foreground) {
      _pointers.clear();
      _scrolling = false;
      _scrollEnd?.cancel();
      _pulse = false;
      _pulseEnd?.cancel();
      _stop();
    } else {
      _snapshot();
      _update();
    }
  }

  @override
  void dispose() {
    _stop();
    _disposed = true;
    _pulseEnd?.cancel();
    _scrollEnd?.cancel();
    TransitionCoordinator.shared.removeListener(_update);
    WidgetsBinding.instance.removeObserver(this);
    if (widget.diagnostics) {
      SchedulerBinding.instance.removeTimingsCallback(_frames);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Listener(
    onPointerDown: (event) {
      _pointers.add(event.pointer);
      _update();
    },
    onPointerUp: (event) {
      _pointers.remove(event.pointer);
      _update();
    },
    onPointerCancel: (event) {
      _pointers.remove(event.pointer);
      _update();
    },
    onPointerSignal: (event) {
      if (event is PointerScrollEvent) _pulseInput();
    },
    onPointerPanZoomStart: (event) {
      _pointers.add(event.pointer);
      _update();
    },
    onPointerPanZoomEnd: (event) {
      _pointers.remove(event.pointer);
      _update();
    },
    child: NotificationListener<ScrollNotification>(
      onNotification: _scroll,
      child: widget.child,
    ),
  );
}
