import 'dart:convert';
import 'dart:math' as math;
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
  // Premium backdrop passes can need several window-sized textures. Limit
  // Auto mode before those passes run on larger Retina windows. Separate
  // thresholds keep live resize from switching renderers around one size.
  static bool macOSWindowExceedsPremiumBudget({
    required double physicalWidth,
    required double physicalHeight,
    required bool wasOverBudget,
  }) {
    if (!physicalWidth.isFinite ||
        !physicalHeight.isFinite ||
        physicalWidth <= 0 ||
        physicalHeight <= 0) {
      return wasOverBudget;
    }
    const enterBytes = 10 << 20;
    const leaveBytes = 8 << 20;
    final rgbaBytes = physicalWidth * physicalHeight * 4;
    return wasOverBudget ? rgbaBytes > leaveBytes : rgbaBytes >= enterBytes;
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
  bool _warming = true;
  GlassPerformanceTier? _trialFrom;
  DateTime? _lastChange, _lastFrame, _blockedUpUntil;
  String reason = 'initial';
  double? rasterP95, buildP95;
  void Function(GlassPerformanceTier)? onSettled;
  glass.GlassQuality get quality {
    // The package's standard shader still composes blur and saturation in a
    // backdrop filter, which retains large full-window targets on Impeller.
    // Its minimal renderer is native frosted glass (not transparency-off): it
    // keeps the selected blur, tint and shape without the compound filter.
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
    _memoryLimited = true;
    _trialFrom = null;
    _set(_cap(tier), 'memoryPressure');
  }

  void restore(GlassPerformanceTier value) {
    if (mode != GlassPerformanceMode.auto || reduced || _skip == 0 || trial) {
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
    _raster.clear();
    _build.clear();
    _skip = 90;
    _warming = true;
    _good = 0;
    _bad = 0;
    _stable = 0;
    _lastFrame = null;
  }

  /// Feed only real, visible frames. No synthetic animation is started to score
  /// an idle screen. Navigation/startup spikes do not accumulate a downgrade.
  void sample({
    required double buildMs,
    required double rasterMs,
    bool meaningful = true,
  }) {
    if (!active ||
        mode != GlassPerformanceMode.auto ||
        reduced ||
        ceiling == GlassPerformanceTier.minimal) {
      return;
    }
    if (!buildMs.isFinite ||
        !rasterMs.isFinite ||
        buildMs < 0 ||
        rasterMs < 0) {
      return;
    }
    final time = now();
    if (!meaningful ||
        (_lastFrame != null &&
            time.difference(_lastFrame!) > const Duration(seconds: 1))) {
      _raster.clear();
      _build.clear();
      _good = 0;
      _bad = 0;
    }
    _lastFrame = time;
    if (!meaningful) return;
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
        _blockedUpUntil = time.add(const Duration(seconds: 60));
        _set(previous, 'trialRejected');
      } else {
        reason = 'trialAccepted';
        onSettled?.call(tier);
        notifyListeners();
      }
      return;
    }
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
    final sorted = List<double>.of(values)..sort();
    return sorted[(sorted.length * p).ceil() - 1];
  }

  Map<String, Object?> get diagnostic => {
    'mode': mode.name,
    'tier': tier.name,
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
