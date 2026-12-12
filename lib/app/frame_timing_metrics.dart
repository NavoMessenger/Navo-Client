import 'dart:collection';
import 'dart:math' as math;

/// Bounded, content-free samples for Profile acceptance; never an FPS estimate
/// from an idle window. Each snapshot describes only frames since the last drain.
class FrameTimingMetrics {
  FrameTimingMetrics({this.capacity = 1800}) : assert(capacity > 0);
  final int capacity;
  final _samples = ListQueue<(int, int)>();

  void record({required int buildMicros, required int rasterMicros}) {
    if (_samples.length == capacity) _samples.removeFirst();
    _samples.add((buildMicros, rasterMicros));
  }

  Map<String, Object> drain({required double refreshRate}) {
    if (_samples.isEmpty) return {'frame_samples': 0};
    final rate = refreshRate.isFinite && refreshRate > 0 ? refreshRate : 60.0;
    final budget = 1000000 / rate;
    final build = _samples.map((e) => e.$1).toList()..sort();
    final raster = _samples.map((e) => e.$2).toList()..sort();
    final index = math.max(0, (build.length * .95).ceil() - 1);
    final p99 = math.max(0, (build.length * .99).ceil() - 1);
    final result = <String, Object>{
      'frame_samples': _samples.length,
      'frame_budget_ms': budget / 1000,
      'frame_build_p95_ms': build[index] / 1000,
      'frame_raster_p95_ms': raster[index] / 1000,
      'frame_build_p99_ms': build[p99] / 1000,
      'frame_raster_p99_ms': raster[p99] / 1000,
      'frame_build_max_ms': build.last / 1000,
      'frame_raster_max_ms': raster.last / 1000,
      'frame_over_100ms': _samples
          .where((e) => e.$1 > 100000 || e.$2 > 100000)
          .length,
      'frame_over_200ms': _samples
          .where((e) => e.$1 > 200000 || e.$2 > 200000)
          .length,
      'frame_over_budget': _samples
          .where((e) => e.$1 > budget || e.$2 > budget)
          .length,
    };
    _samples.clear();
    return result;
  }

  void clear() => _samples.clear();
}
