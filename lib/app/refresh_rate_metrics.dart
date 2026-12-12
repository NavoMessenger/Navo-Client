import 'dart:collection';

/// Monotonic timestamps only. FrameTiming is an engine sample, not proof of
/// presentation. Never estimate FPS over idle time or across interaction gaps.
class RefreshRateMetrics {
  static const warmupMicros = 200000;
  final _spans = <_Span>[];
  final _samples = Queue<(int, int, int, int)>();
  int _generation = 0;
  int? _readyAt;

  void begin(int at) {
    if (_spans.isNotEmpty && _spans.last.end == null) return;
    if (_spans.length == 128) _spans.removeAt(0);
    _readyAt ??= at + warmupMicros;
    _spans.add(_Span(at, ++_generation));
  }

  void end(int at) {
    if (_spans.isNotEmpty && _spans.last.end == null) _spans.last.end = at;
  }

  void record(int vsync, int build, int raster) {
    for (final span in _spans.reversed) {
      if (vsync >= (_readyAt ?? vsync + 1) &&
          vsync >= span.start &&
          (span.end == null || vsync <= span.end!)) {
        if (_samples.length == 3600) _samples.removeFirst();
        _samples.add((span.id, vsync, build, raster));
        return;
      }
    }
  }

  void clear() {
    _spans.clear();
    _samples.clear();
    _readyAt = null;
  }

  Map<String, Object?> drain({
    double? flutterHz,
    double? systemHz,
    double? requestedHz,
    double? windowCapabilityHz,
    String systemSource = 'unknown',
  }) {
    double? valid(double? rate) =>
        rate != null && rate.isFinite && rate > 1 ? rate : null;
    flutterHz = valid(flutterHz);
    systemHz = valid(systemHz);
    requestedHz = valid(requestedHz);
    windowCapabilityHz = valid(windowCapabilityHz);
    final samples = _samples.toList()..sort((a, b) => a.$2.compareTo(b.$2));
    _samples.clear();
    final intervals = <int>[];
    for (var i = 1; i < samples.length; i++) {
      final a = samples[i - 1], b = samples[i];
      final gap = b.$2 - a.$2;
      if (a.$1 == b.$1 && gap > 0) intervals.add(gap);
    }
    intervals.sort();
    final build = samples.map((s) => s.$3).toList()..sort();
    final raster = samples.map((s) => s.$4).toList()..sort();
    double? percentile(List<int> values, double rank) => values.isEmpty
        ? null
        : values[(values.length * rank).ceil() - 1] / 1000;
    final elapsed = intervals.fold<int>(0, (a, b) => a + b);
    final observed = elapsed == 0 ? null : intervals.length * 1000000 / elapsed;
    // A nominal monitor mode does not establish the current presentation rate.
    final target = requestedHz ?? systemHz ?? windowCapabilityHz ?? flutterHz;
    final over = target == null
        ? null
        : samples
              .where((s) => s.$3 > 1000000 / target || s.$4 > 1000000 / target)
              .length;
    var classification = 'insufficient_evidence';
    if (intervals.length >= 30 && observed != null) {
      if (systemSource == 'android_display' &&
          systemHz != null &&
          systemHz <= 61 &&
          (requestedHz ?? flutterHz ?? 0) > 65) {
        classification = 'system_selected_60hz';
      } else if (over != null && over / samples.length > .1) {
        classification = 'render_over_budget';
      } else if ((systemHz ?? 0) > 65 &&
          observed >= 57 &&
          observed <= 63 &&
          intervals.where((v) => v >= 15000 && v <= 18500).length /
                  intervals.length >=
              .9) {
        classification = 'engine_cadence_near_60_requires_system_trace';
      } else if (target != null && observed >= target * .9) {
        classification = 'engine_cadence_matches_target';
      }
    }
    return {
      'flutter_hz': flutterHz,
      'system_hz': systemHz,
      'system_source': systemSource,
      'requested_hz': requestedHz,
      'frame_samples': samples.length,
      'interval_samples': intervals.length,
      'engine_fps': observed,
      'interval_p95_ms': percentile(intervals, .95),
      'build_p95_ms': percentile(build, .95),
      'raster_p95_ms': percentile(raster, .95),
      'interval_p99_ms': percentile(intervals, .99),
      'build_p99_ms': percentile(build, .99),
      'raster_p99_ms': percentile(raster, .99),
      'frame_budget_ms': target == null ? null : 1000 / target,
      'budget_source': requestedHz != null
          ? 'request'
          : systemHz != null
          ? 'native_mode'
          : windowCapabilityHz != null
          ? 'window_capability'
          : flutterHz != null
          ? 'flutter_reported'
          : 'unknown',
      'over_budget_ratio': over == null || samples.isEmpty
          ? null
          : over / samples.length,
      'classification': classification,
    };
  }
}

class _Span {
  _Span(this.start, this.id);
  final int start, id;
  int? end;
}
