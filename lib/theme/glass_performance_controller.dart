import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;

enum GlassPerformanceMode {
  auto,
  effects,
  powerSave;

  static GlassPerformanceMode decode(Object? value) =>
      values.firstWhere((v) => v.name == value, orElse: () => auto);
}

/// Ordered by rendering cost, independently of the upstream enum order.
enum GlassPerformanceTier { minimal, standard, premiumLite, premium }

/// Per-window, bounded frame sampler. It never changes a saved visual preference
/// and never records content, identifiers, paths or device model strings.
class GlassPerformanceController extends ChangeNotifier {
  GlassPerformanceController({DateTime Function()? now})
    : now = now ?? DateTime.now;
  final DateTime Function() now;
  GlassPerformanceMode mode = GlassPerformanceMode.auto;
  GlassPerformanceTier tier = GlassPerformanceTier.standard;
  GlassPerformanceTier ceiling = GlassPerformanceTier.premium;
  // Use physical pixels, not the monitor's logical size. A clipped filter
  // can still allocate a window-sized RGBA target. Leave headroom for the
  // other attachments and avoid switching back and forth during live resize.
  static bool exceedsWindowBudget({
    required double physicalWidth,
    required double physicalHeight,
    required bool wasOverBudget,
    required int limitMiB,
  }) {
    if (!physicalWidth.isFinite ||
        !physicalHeight.isFinite ||
        physicalWidth <= 0 ||
        physicalHeight <= 0) {
      return wasOverBudget;
    }
    final bytes = physicalWidth * physicalHeight * 4;
    final limit = limitMiB << 20;
    return wasOverBudget ? bytes > limit * .8 : bytes >= limit;
  }

  static bool macOSWindowExceedsPremiumBudget({
    required double physicalWidth,
    required double physicalHeight,
    required bool wasOverBudget,
  }) => exceedsWindowBudget(
    physicalWidth: physicalWidth,
    physicalHeight: physicalHeight,
    wasOverBudget: wasOverBudget,
    limitMiB: 10,
  );

  /// A canvas fragment shader doesn't require shader *image filters*.
  /// Only the moving main-window navigation lens needs the latter.
  static GlassPerformanceTier windowCeiling({
    required TargetPlatform platform,
    required bool web,
    required bool lightweight,
    required bool shaderFilters,
    required bool navigationLens,
    required bool overBudget,
  }) {
    if (!lightweight) return GlassPerformanceTier.minimal;
    if (web || !shaderFilters || !navigationLens || overBudget) {
      return GlassPerformanceTier.standard;
    }
    return switch (platform) {
      TargetPlatform.android ||
      TargetPlatform.iOS ||
      TargetPlatform.macOS => GlassPerformanceTier.premium,
      _ => GlassPerformanceTier.standard,
    };
  }

  double budgetMs = 1000 / 60;
  bool active = true;
  bool reduced = false;
  bool _configured = false;
  final _raster = <double>[], _build = <double>[];
  int _skip = 90, _good = 0, _bad = 0, _stable = 0;
  int _highMemorySamples = 0;
  bool _memoryLimited = false;
  bool get memoryLimited => _memoryLimited;
  // CPU pressure should reduce animation work independently of the shader
  // tier. Share the sampler and its startup, navigation and visibility gates.
  int _slowBuilds = 0, _steadyBuilds = 0;
  bool _buildLimited = false;
  bool get motionLimited =>
      mode == GlassPerformanceMode.auto && (_memoryLimited || _buildLimited);

  void _observeBuildBudget() {
    if (buildP95! > budgetMs * 1.2) {
      _steadyBuilds = 0;
      _slowBuilds++;
    } else {
      _slowBuilds = 0;
      _steadyBuilds = buildP95! < budgetMs * .8 ? _steadyBuilds + 1 : 0;
    }
    if ((!_buildLimited && _slowBuilds >= 2) ||
        (_buildLimited && _steadyBuilds >= 5)) {
      _buildLimited = !_buildLimited;
      notifyListeners();
    }
  }

  bool _warming = true;
  GlassPerformanceTier? _trialFrom;
  DateTime? _lastChange, _blockedUpUntil;
  int? _lastVsync;
  bool get sampling =>
      active &&
      !reduced &&
      !_memoryLimited &&
      mode == GlassPerformanceMode.auto &&
      ceiling != GlassPerformanceTier.minimal;
  String reason = 'initial';
  double? rasterP95, buildP95;
  void Function(GlassPerformanceTier)? onSettled;
  glass.GlassQuality get quality {
    if (_memoryLimited && mode == GlassPerformanceMode.auto) {
      return glass.GlassQuality.minimal;
    }
    return switch (tier) {
      GlassPerformanceTier.minimal => glass.GlassQuality.minimal,
      GlassPerformanceTier.standard => glass.GlassQuality.standard,
      _ => glass.GlassQuality.premium,
    };
  }

  bool get frostEnabled => tier == GlassPerformanceTier.premium;
  bool get trial => _trialFrom != null;
  int get bufferedSamples => _raster.length;

  void configure({
    required GlassPerformanceMode mode,
    required GlassPerformanceTier ceiling,
    required double refreshRate,
    required bool reduced,
  }) {
    final rate = refreshRate.isFinite && refreshRate > 0
        ? refreshRate.clamp(30, 240).toDouble()
        : 60.0;
    final budget = 1000 / rate;
    if (_configured &&
        this.mode == mode &&
        this.ceiling == ceiling &&
        this.reduced == reduced &&
        (budget - budgetMs).abs() < .01) {
      return;
    }
    _configured = true;
    _highMemorySamples = 0;
    _buildLimited = false;
    this.mode = mode;
    this.ceiling = ceiling;
    this.reduced = reduced;
    budgetMs = budget;
    _trialFrom = null;
    _lastChange = null;
    _blockedUpUntil = null;
    _resetSamples();
    final initial = reduced || mode == GlassPerformanceMode.powerSave
        ? GlassPerformanceTier.minimal
        : mode == GlassPerformanceMode.effects
        ? ceiling
        : GlassPerformanceTier.standard;
    _set(_cap(initial), 'configuration');
  }

  GlassPerformanceTier _cap(GlassPerformanceTier value) =>
      GlassPerformanceTier.values[math.min(
        value.index,
        _memoryLimited && mode == GlassPerformanceMode.auto
            ? math.min(ceiling.index, GlassPerformanceTier.standard.index)
            : ceiling.index,
      )];

  /// Two consecutive foreground samples reject transient allocation spikes.
  /// Once expensive glass exceeds the budget, keep the cap for this engine
  /// session: a low sample after falling back is not proof premium is safe.
  /// This avoids a standard -> premium -> high-memory oscillation.
  void sampleMemory({required int bytes, required int limitBytes}) {
    if (!active ||
        mode != GlassPerformanceMode.auto ||
        reduced ||
        bytes <= 0 ||
        limitBytes <= 0) {
      _highMemorySamples = 0;
      return;
    }
    _highMemorySamples = bytes >= limitBytes ? _highMemorySamples + 1 : 0;
    if (_memoryLimited || _highMemorySamples < 2) return;
    handleMemoryPressure();
  }

  void handleMemoryPressure() {
    if (!sampling) return;
    _memoryLimited = true;
    _trialFrom = null;
    _set(_cap(tier), 'memoryPressure');
  }

  void restore(GlassPerformanceTier value) {
    if (!sampling || _skip == 0 || trial) {
      return;
    }
    _set(_cap(value), 'cachedBaseline');
  }

  void setActive(bool value) {
    if (active == value) return;
    active = value;
    _highMemorySamples = 0;
    // An interrupted trial is not a proven baseline.
    if (_trialFrom != null) {
      final previous = _trialFrom!;
      _trialFrom = null;
      _set(previous, 'trialInterrupted');
    }
    _resetSamples();
  }

  void resetForDisplay() {
    _buildLimited = false;
    _trialFrom = null;
    _lastChange = null;
    _blockedUpUntil = null;
    _resetSamples();
    _set(
      reduced || mode == GlassPerformanceMode.powerSave
          ? GlassPerformanceTier.minimal
          : mode == GlassPerformanceMode.effects
          ? ceiling
          : _cap(GlassPerformanceTier.standard),
      'displayChanged',
    );
  }

  void _resetSamples() {
    _slowBuilds = _steadyBuilds = 0;
    _raster.clear();
    _build.clear();
    _skip = 90;
    _warming = true;
    _good = 0;
    _bad = 0;
    _stable = 0;
    _lastVsync = null;
    rasterP95 = buildP95 = null;
  }

  void interruptWindow() {
    _slowBuilds = _steadyBuilds = 0;
    _raster.clear();
    _build.clear();
    _good = _bad = _stable = 0;
    _lastVsync = null;
  }

  /// Timings can arrive a second late in a single batch. After a tier change
  /// the remaining frames still belong to the old renderer.
  void sampleBatch(List<ui.FrameTiming> frames, {required int afterMicros}) {
    if (!sampling) return;
    final renderedTier = tier;
    for (final frame in frames) {
      final start = frame.timestampInMicroseconds(ui.FramePhase.vsyncStart);
      if (start <= afterMicros) continue;
      sample(
        buildMs: frame.buildDuration.inMicroseconds / 1000,
        rasterMs: frame.rasterDuration.inMicroseconds / 1000,
        vsyncMicros: start,
      );
      if (tier != renderedTier) break;
    }
  }

  /// Feed only real, visible frames. No synthetic animation is started to score
  /// an idle screen. Navigation/startup spikes do not accumulate a downgrade.
  void sample({
    required double buildMs,
    required double rasterMs,
    bool meaningful = true,
    int? vsyncMicros,
  }) {
    if (!sampling) return;
    if (!buildMs.isFinite ||
        !rasterMs.isFinite ||
        buildMs < 0 ||
        rasterMs < 0) {
      return;
    }
    final at = vsyncMicros ?? now().microsecondsSinceEpoch;
    if (!meaningful ||
        (_lastVsync != null &&
            at - _lastVsync! > Duration.microsecondsPerSecond)) {
      interruptWindow();
    }
    if (!meaningful ||
        (vsyncMicros != null && _lastVsync != null && at <= _lastVsync!)) {
      return;
    }
    _lastVsync = at;
    if (_skip > 0) {
      _skip--;
      return;
    }
    _raster.add(rasterMs);
    _build.add(buildMs);
    final count = trial
        ? 30
        : _warming
        ? 180
        : 120;
    if (_raster.length < count) return;
    // Both quantiles reuse these bounded buffers, with no list copies.
    _raster.sort();
    _build.sort();
    rasterP95 = _percentile(_raster, .95);
    buildP95 = _percentile(_build, .95);
    final rasterP75 = _percentile(_raster, .75);
    final buildP75 = _percentile(_build, .75);
    final over = _raster.where((v) => v > budgetMs).length / count;
    _raster.clear();
    _build.clear();
    if (trial) {
      final previous = _trialFrom!;
      _trialFrom = null;
      if (rasterP95! > budgetMs * 1.1 || buildP95! > budgetMs * 1.1) {
        _blockedUpUntil = now().add(const Duration(seconds: 60));
        _set(previous, 'trialRejected');
      } else {
        reason = 'trialAccepted';
        onSettled?.call(tier);
        notifyListeners();
      }
      return;
    }
    _observeBuildBudget();
    final slow = rasterP95! > budgetMs * 1.25 && over >= .08;
    final good = rasterP95! < budgetMs * .7 && buildP95! < budgetMs * .9;
    if (_warming) {
      _warming = false;
      if (rasterP75 > budgetMs * 1.25 && slow) {
        _down();
      } else if (rasterP75 < budgetMs * .7 &&
          buildP75 < budgetMs * .9 &&
          good) {
        _up();
      } else {
        onSettled?.call(tier);
      }
      return;
    }
    if (slow) {
      _bad++;
      _good = 0;
      _stable = 0;
    } else if (good) {
      _good++;
      _bad = 0;
      _stable++;
    } else {
      _bad = 0;
      _good = math.max(0, _good - 1);
      _stable++;
    }
    if (_bad >= 2) {
      _bad = 0;
      _down();
    } else if (_good >= 10) {
      _good = 0;
      _up();
    } else if (_stable == 3) {
      onSettled?.call(tier);
    }
  }

  bool get _cooled =>
      _lastChange == null ||
      now().difference(_lastChange!) >= const Duration(seconds: 8);
  void _down() {
    if (!_cooled || tier.index == 0) return;
    _set(GlassPerformanceTier.values[tier.index - 1], 'rasterPressure');
  }

  void _up() {
    if (!_cooled ||
        tier.index >= ceiling.index ||
        (_blockedUpUntil != null && now().isBefore(_blockedUpUntil!))) {
      return;
    }
    final candidate = _cap(GlassPerformanceTier.values[tier.index + 1]);
    if (candidate.index <= tier.index) return;
    _trialFrom = tier;
    _set(candidate, 'trialUpgrade');
  }

  void _set(GlassPerformanceTier value, String cause) {
    final changed = tier != value;
    tier = value;
    reason = cause;
    _raster.clear();
    _build.clear();
    _good = 0;
    _bad = 0;
    _stable = 0;
    if (changed) _lastChange = now();
    notifyListeners();
  }

  static double _percentile(List<double> values, double p) {
    return values[(values.length * p).ceil() - 1];
  }

  Map<String, Object?> get diagnostic => {
    'mode': mode.name,
    'tier': tier.name,
    'ceiling': ceiling.name,
    'renderer': quality.name,
    'reason': reason,
    'budget_ms': budgetMs,
    'raster_p95_ms': rasterP95,
    'build_p95_ms': buildP95,
    'trial': trial,
    'memory_limited': _memoryLimited,
  };
}

/// A baseline is only a starting point; real frames are measured again.
abstract final class GlassPerformanceBaseline {
  static String encode({
    required String identity,
    required GlassPerformanceTier tier,
    required DateTime now,
  }) => jsonEncode({
    'identity': identity,
    'tier': tier.name,
    'at': now.millisecondsSinceEpoch,
  });
  static GlassPerformanceTier? read(
    Object? raw, {
    required String identity,
    required DateTime now,
  }) {
    if (raw is! String) return null;
    try {
      final data = jsonDecode(raw) as Map<String, dynamic>;
      final time = DateTime.fromMillisecondsSinceEpoch(data['at'] as int);
      final age = now.difference(time);
      if (data['identity'] != identity ||
          age.isNegative ||
          age > const Duration(days: 7)) {
        return null;
      }
      return GlassPerformanceTier.values.byName(data['tier'] as String);
    } catch (_) {
      return null;
    }
  }
}
