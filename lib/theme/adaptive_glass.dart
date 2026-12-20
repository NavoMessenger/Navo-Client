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
    this.avoidBackdrop = false,
    this.motionTier = GlassPerformanceTier.standard,
    this.motionLimited = false,
    required super.child,
  });
  final glass.GlassQuality quality;
  final bool frostEnabled;
  final bool avoidBackdrop;
  final GlassPerformanceTier motionTier;
  final bool motionLimited;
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
      oldWidget.avoidBackdrop != avoidBackdrop ||
      oldWidget.mode != mode ||
      oldWidget.motionTier != motionTier ||
      oldWidget.motionLimited != motionLimited;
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

typedef _GlassRendering = ({
  glass.GlassQuality quality,
  bool frost,
  bool limited,
  bool reduced,
  bool motion,
  GlassPerformanceTier tier,
  bool motionLimited,
});

class _NavoAdaptiveGlassState extends State<NavoAdaptiveGlass>
    with WidgetsBindingObserver {
  final _performance = GlassPerformanceController();
  ui.FlutterView? _view;
  SharedPreferences? _prefs;
  String? _buildIdentity;
  String _display = '';
  String? _saved;
  bool _subscribed = false, _rebuildScheduled = false;
  bool _overBudget = false, _backdropLimited = false;
  bool _lightweight = ui.ImageFilter.isShaderFilterSupported;
  bool _probeStarted = false;
  int _afterMicros = 0, _nextMemoryRead = 0;
  int _samplingGeneration = 0;
  _GlassRendering? _rendered;
  bool get _reduceMotion {
    final features = ui.PlatformDispatcher.instance.accessibilityFeatures;
    return widget.reduceMotion ||
        features.disableAnimations ||
        features.accessibleNavigation;
  }

  _GlassRendering get _material => (
    quality: _performance.quality,
    frost: _performance.frostEnabled,
    limited:
        _backdropLimited ||
        (_performance.memoryLimited &&
            widget.mode == GlassPerformanceMode.auto),
    reduced: _reduced,
    motion: !_reduceMotion,
    tier: _performance.tier,
    motionLimited: _performance.motionLimited,
  );
  bool _memoryReadInFlight = false;
  bool _reportedConfiguration = false;
  Future<void> _writes = Future<void>.value();
  bool get _reduced =>
      widget.style.isReduced ||
      ui.PlatformDispatcher.instance.accessibilityFeatures.highContrast;
  String get _cacheKey => 'glassAdaptive.baseline.v1.${widget.windowRole}';
  // Bump when the rendering recipe or Flutter/shader dependency changes.
  String get _identity => 'navo-glass-navigation-v3|$_buildIdentity|$_display';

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

  // Skia can paint a local fragment shader even without shader image
  // filters. Verify the actual packaged program after the first frame. The
  // engine caches it by asset key for the package's subsequent lazy load.
  Future<void> _probeLightweight() async {
    if (!mounted ||
        !_performance.active ||
        _reduced ||
        widget.mode == GlassPerformanceMode.powerSave) {
      _probeStarted = false;
      return;
    }
    try {
      final program = await ui.FragmentProgram.fromAsset(
        'packages/liquid_glass_widgets/shaders/lightweight_glass.frag',
      );
      program.fragmentShader().dispose();
    } catch (_) {
      return; // Keep the native tint and rim when the program is unavailable.
    }
    if (!mounted) return;
    _lightweight = true;
    _configure();
  }

  void _configure() {
    final size = _view?.physicalSize ?? Size.zero;
    final mobile =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS;
    _overBudget = GlassPerformanceController.exceedsWindowBudget(
      physicalWidth: size.width,
      physicalHeight: size.height,
      wasOverBudget: _overBudget,
      limitMiB: mobile ? 20 : 10,
    );
    _backdropLimited = mobile
        ? _overBudget
        : GlassPerformanceController.exceedsWindowBudget(
            physicalWidth: size.width,
            physicalHeight: size.height,
            wasOverBudget: _backdropLimited,
            limitMiB: 12,
          );
    final ceiling = GlassPerformanceController.windowCeiling(
      platform: defaultTargetPlatform,
      web: kIsWeb,
      lightweight: _lightweight,
      shaderFilters: ui.ImageFilter.isShaderFilterSupported,
      navigationLens: widget.windowRole == 'main' && !_reduceMotion,
      overBudget: _overBudget || size.isEmpty,
    );
    final display = _view?.display;
    final refresh =
        RefreshRateDisplay.nativeHz ??
        RefreshRateDisplay.windowCapabilityHz ??
        display?.refreshRate ??
        60;
    final signature =
        '${RefreshRateDisplay.current.value['displayToken'] ?? display?.id}|${refresh.toStringAsFixed(1)}|${_view?.devicePixelRatio}|${display?.size.width}x${display?.size.height}|${ceiling.name}|${widget.windowRole}';
    final displayChanged = _display.isNotEmpty && signature != _display;
    _display = signature;
    _performance.configure(
      mode: widget.mode,
      ceiling: ceiling,
      refreshRate: refresh,
      reduced: _reduced,
    );
    if (displayChanged) {
      _afterMicros = developer.Timeline.now;
      _samplingGeneration++;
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
    _syncSampling();
  }

  void _syncSampling() {
    if (!_lightweight &&
        !_probeStarted &&
        !_reduced &&
        _performance.active &&
        widget.mode != GlassPerformanceMode.powerSave) {
      _probeStarted = true;
      SchedulerBinding.instance.addPostFrameCallback(
        (_) => unawaited(_probeLightweight()),
      );
      SchedulerBinding.instance.ensureVisualUpdate();
    }
    if (_subscribed == _performance.sampling) return;
    _samplingGeneration++;
    _subscribed = _performance.sampling;
    if (_subscribed) {
      _afterMicros = developer.Timeline.now;
      SchedulerBinding.instance.addTimingsCallback(_frames);
      TransitionCoordinator.shared.addListener(_navigationChanged);
    } else {
      SchedulerBinding.instance.removeTimingsCallback(_frames);
      TransitionCoordinator.shared.removeListener(_navigationChanged);
    }
  }

  void _navigationChanged() {
    // Discard delayed transition frames even if the route has settled by
    // the time the engine reports the batch.
    _afterMicros = developer.Timeline.now;
    _performance.interruptWindow();
  }

  Future<void> _sampleMemory(int generation) async {
    _memoryReadInFlight = true;
    try {
      final bytes = await ProcessMemoryUsage.readBytes();
      if (!mounted || generation != _samplingGeneration) return;
      final limit = ProcessMemoryUsage.limitFor(defaultTargetPlatform);
      _performance.sampleMemory(bytes: bytes, limitBytes: limit);
      _syncSampling();
    } finally {
      _memoryReadInFlight = false;
    }
  }

  @override
  void didHaveMemoryPressure() {
    _performance.handleMemoryPressure();
    _syncSampling();
  }

  @override
  void didChangeAccessibilityFeatures() {
    _configure();
    _changed();
  }

  @override
  void didChangeMetrics() {
    _configure();
    if (_material != _rendered) _changed();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _performance.setActive(isVisualForegroundLifecycle(state));
    _syncSampling();
  }

  void _frames(List<ui.FrameTiming> frames) {
    if (!_subscribed || frames.isEmpty) return;
    // Piggyback on real frames. Idle windows need no periodic process probe.
    final now = developer.Timeline.now;
    if (!kIsWeb && !_memoryReadInFlight && now >= _nextMemoryRead) {
      _nextMemoryRead = now + 4 * Duration.microsecondsPerSecond;
      unawaited(_sampleMemory(_samplingGeneration));
    }
    if (_rendered != _material ||
        TransitionCoordinator.shared.profile.isAnimating) {
      return;
    }
    _performance.sampleBatch(frames, afterMicros: _afterMicros);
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
    if (!mounted ||
        _rebuildScheduled ||
        _rendered == null ||
        _rendered == _material) {
      return;
    }
    _rebuildScheduled = true;
    SchedulerBinding.instance.addPostFrameCallback((_) {
      _rebuildScheduled = false;
      if (mounted && _rendered != _material) setState(() {});
    });
    SchedulerBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    TransitionCoordinator.shared.removeListener(_navigationChanged);
    if (_subscribed) SchedulerBinding.instance.removeTimingsCallback(_frames);
    WidgetsBinding.instance.removeObserver(this);
    RefreshRateDisplay.current.removeListener(_configure);
    _performance.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_rendered != _material) {
      _rendered = _material;
      _afterMicros = developer.Timeline.now;
    }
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
        avoidBackdrop: _material.limited,
        motionTier: _performance.tier,
        motionLimited: _performance.motionLimited,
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
            reduceMotion: _reduceMotion,
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
