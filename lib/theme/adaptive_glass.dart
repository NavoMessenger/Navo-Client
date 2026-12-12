import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:shared_preferences/shared_preferences.dart';

import '../app/app_version.dart';
import '../app/process_memory_usage.dart';
import '../app/refresh_rate_scope.dart';
import '../app/transition_coordinator.dart';
import '../app/visual_activity.dart';
import 'glass_performance_controller.dart';
import 'glass_profile.dart';
import 'glass_theme_bridge.dart';

/// The same effective material feeds package-owned and Navo-owned surfaces.
class GlassPerformanceScope extends InheritedWidget {
  const GlassPerformanceScope({
    super.key,
    required this.quality,
    required this.frostEnabled,
    required this.mode,
    required super.child,
  });
  final glass.GlassQuality quality;
  final bool frostEnabled;
  final GlassPerformanceMode mode;
  static GlassPerformanceScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassPerformanceScope>();
  static GlassStyleSnapshot apply(
    BuildContext context,
    GlassStyleSnapshot style,
  ) => maybeOf(context)?.resolve(style) ?? style;
  GlassStyleSnapshot resolve(GlassStyleSnapshot style) {
    if (style.isReduced) return style.copyWith(mode: mode);
    final capped =
        style.quality == glass.GlassQuality.minimal ||
            quality == glass.GlassQuality.minimal
        ? glass.GlassQuality.minimal
        : style.quality == glass.GlassQuality.standard ||
              quality == glass.GlassQuality.standard
        ? glass.GlassQuality.standard
        : glass.GlassQuality.premium;
    return style.copyWith(
      mode: mode,
      quality: capped,
      frostEnabled: style.frostEnabled && frostEnabled,
    );
  }

  @override
  bool updateShouldNotify(GlassPerformanceScope oldWidget) =>
      oldWidget.quality != quality ||
      oldWidget.frostEnabled != frostEnabled ||
      oldWidget.mode != mode;
}

/// One instance per engine/window. Preview widgets inherit it rather than
/// starting a second benchmark. No shared process-global performance score.
class NavoAdaptiveGlass extends StatefulWidget {
  const NavoAdaptiveGlass({
    super.key,
    required this.child,
    required this.style,
    required this.mode,
    this.reduceMotion = false,
    this.windowRole = 'main',
  });
  final Widget child;
  final GlassStyleSnapshot style;
  final GlassPerformanceMode mode;
  final bool reduceMotion;
  final String windowRole;
  @override
  State<NavoAdaptiveGlass> createState() => _NavoAdaptiveGlassState();
}

class _NavoAdaptiveGlassState extends State<NavoAdaptiveGlass>
    with WidgetsBindingObserver {
  final _performance = GlassPerformanceController();
  ui.FlutterView? _view;
  SharedPreferences? _prefs;
  String? _buildIdentity;
  String _display = '';
  String? _saved;
  bool _subscribed = false, _rebuildScheduled = false;
  Timer? _memoryTimer;
  bool _memoryReadInFlight = false;
  bool _reportedConfiguration = false;
  Future<void> _writes = Future<void>.value();
  bool get _reduced =>
      widget.style.isReduced ||
      ui.PlatformDispatcher.instance.accessibilityFeatures.highContrast;
  String get _cacheKey => 'glassAdaptive.baseline.v1.${widget.windowRole}';
  // Bump when the rendering recipe or Flutter/shader dependency changes.
  String get _identity =>
      'navo-glass-local-material-v2|$_buildIdentity|$_display';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _performance.addListener(_changed);
    RefreshRateDisplay.current.addListener(_configure);
    _performance.onSettled = _save;
    unawaited(_openCache());
  }

  Future<void> _openCache() async {
    try {
      final version = await AppVersion.load();
      final prefs = await SharedPreferences.getInstance();
      await prefs.reload();
      if (!mounted) return;
      _prefs = prefs;
      _buildIdentity =
          '${version.display}|${kReleaseMode
              ? 'release'
              : kProfileMode
              ? 'profile'
              : 'debug'}|${kIsWeb ? 'web' : Platform.version}';
      _restore();
    } catch (_) {
      // A missing plugin or unreadable preference never blocks the first frame.
    }
  }

  void _restore() {
    if (_prefs == null || _buildIdentity == null) return;
    final raw = _prefs!.get(_cacheKey);
    final tier = GlassPerformanceBaseline.read(
      raw,
      identity: _identity,
      now: DateTime.now(),
    );
    if (tier != null) _performance.restore(tier);
  }

  void _save(GlassPerformanceTier tier) {
    if (_prefs == null ||
        _buildIdentity == null ||
        widget.mode != GlassPerformanceMode.auto ||
        _performance.memoryLimited ||
        _reduced) {
      return;
    }
    final stamp = '$_identity|${tier.name}';
    if (_saved == stamp) return;
    _saved = stamp;
    final key = _cacheKey, prefs = _prefs!;
    final data = GlassPerformanceBaseline.encode(
      identity: _identity,
      tier: tier,
      now: DateTime.now(),
    );
    _writes = _writes
        .then((_) async {
          await prefs.setString(key, data);
        })
        .catchError((Object _) {});
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _view = View.maybeOf(context);
    _configure();
  }

  @override
  void didUpdateWidget(NavoAdaptiveGlass oldWidget) {
    super.didUpdateWidget(oldWidget);
    _configure();
    if (oldWidget.mode != widget.mode ||
        oldWidget.windowRole != widget.windowRole) {
      _restore();
    }
  }

  void _configure() {
    final display = _view?.display;
    final refresh =
        RefreshRateDisplay.nativeHz ??
        RefreshRateDisplay.windowCapabilityHz ??
        display?.refreshRate ??
        60;
    final signature =
        '${RefreshRateDisplay.current.value['displayToken'] ?? display?.id}|${refresh.toStringAsFixed(1)}|${_view?.devicePixelRatio}|${display?.size.width}x${display?.size.height}';
    final displayChanged = _display.isNotEmpty && signature != _display;
    _display = signature;
    final ceiling = !ui.ImageFilter.isShaderFilterSupported
        ? GlassPerformanceTier.minimal
        : GlassPerformanceTier.standard;
    _performance.configure(
      mode: widget.mode,
      ceiling: ceiling,
      refreshRate: refresh,
      reduced: _reduced,
    );
    if (displayChanged) {
      _performance.resetForDisplay();
      _saved = null;
      _restore();
    }
    final state = WidgetsBinding.instance.lifecycleState;
    _performance.setActive(isVisualForegroundLifecycle(state));
    if (!_reportedConfiguration) {
      _reportedConfiguration = true;
      debugPrint(
        'Navo glass policy: ${widget.mode.name}, ceiling ${ceiling.name}, visible ${_performance.active}',
      );
    }
    final needsFrames =
        widget.mode == GlassPerformanceMode.auto &&
        !_reduced &&
        ceiling != GlassPerformanceTier.minimal;
    if (needsFrames && !_subscribed) {
      SchedulerBinding.instance.addTimingsCallback(_frames);
      _subscribed = true;
    } else if (!needsFrames && _subscribed) {
      SchedulerBinding.instance.removeTimingsCallback(_frames);
      _subscribed = false;
    }
    _syncMemorySampling();
  }

  void _syncMemorySampling() {
    final shouldSample =
        !kIsWeb &&
        _performance.active &&
        !_reduced &&
        !_performance.memoryLimited &&
        widget.mode == GlassPerformanceMode.auto &&
        _performance.ceiling.index > GlassPerformanceTier.minimal.index;
    if (!shouldSample) {
      _memoryTimer?.cancel();
      _memoryTimer = null;
      return;
    }
    if (_memoryTimer != null) return;
    _memoryTimer = Timer.periodic(
      const Duration(seconds: 4),
      (_) => unawaited(_sampleMemory()),
    );
    unawaited(_sampleMemory());
  }

  Future<void> _sampleMemory() async {
    if (_memoryReadInFlight || !mounted || !_performance.active) return;
    _memoryReadInFlight = true;
    try {
      final bytes = await ProcessMemoryUsage.readBytes();
      if (!mounted) return;
      final wasLimited = _performance.memoryLimited;
      final limit = ProcessMemoryUsage.limitFor(defaultTargetPlatform);
      _performance.sampleMemory(bytes: bytes, limitBytes: limit);
      if (!wasLimited && _performance.memoryLimited) {
        // One scalar-only local diagnostic per engine session.
        debugPrint(
          'Navo glass memory cap: $bytes bytes (budget $limit), minimal glass',
        );
        _memoryTimer?.cancel();
        _memoryTimer = null;
      }
    } finally {
      _memoryReadInFlight = false;
    }
  }

  @override
  void didChangeAccessibilityFeatures() {
    _configure();
  }

  @override
  void didChangeMetrics() {
    _configure();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _performance.setActive(isVisualForegroundLifecycle(state));
    _syncMemorySampling();
  }

  void _frames(List<ui.FrameTiming> frames) {
    final meaningful = !TransitionCoordinator.shared.profile.isAnimating;
    for (final frame in frames) {
      _performance.sample(
        buildMs: frame.buildDuration.inMicroseconds / 1000,
        rasterMs: frame.rasterDuration.inMicroseconds / 1000,
        meaningful: meaningful,
      );
    }
  }

  void _changed() {
    if (kProfileMode || const bool.fromEnvironment('NAVO_GLASS_DIAGNOSTICS')) {
      developer.Timeline.instantSync(
        'navo.glass.adaptation',
        arguments: {
          'window_role': widget.windowRole,
          ..._performance.diagnostic,
        },
      );
    }
    if (!mounted || _rebuildScheduled) return;
    _rebuildScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _rebuildScheduled = false;
      if (mounted) setState(() {});
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    _memoryTimer?.cancel();
    if (_subscribed) SchedulerBinding.instance.removeTimingsCallback(_frames);
    WidgetsBinding.instance.removeObserver(this);
    RefreshRateDisplay.current.removeListener(_configure);
    _performance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scope = GlassPerformanceScope(
      quality: _performance.quality,
      frostEnabled: _performance.frostEnabled,
      mode: widget.mode,
      child: widget.child,
    );
    return RefreshRateScope(
      role: widget.windowRole,
      child: GlassPerformanceScope(
        quality: scope.quality,
        frostEnabled: scope.frostEnabled,
        mode: widget.mode,
        child: glass.LiquidGlassWidgets.wrap(
          brightnessResolver: Theme.maybeBrightnessOf,
          theme: buildGlassThemeData(
            scope.resolve(
              _reduced
                  ? GlassStyleSnapshot.reduced(widget.style.tint)
                  : widget.style,
            ),
            reduceMotion: widget.reduceMotion,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
