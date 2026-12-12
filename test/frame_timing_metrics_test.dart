import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/frame_timing_metrics.dart';

void main() {
  test('P95 uses nearest rank and frame budget follows refresh rate', () {
    final frames = FrameTimingMetrics();
    for (var i = 1; i <= 100; i++) {
      frames.record(buildMicros: i * 100, rasterMicros: i * 200);
    }
    final result = frames.drain(refreshRate: 120);
    expect(result['frame_build_p95_ms'], 9.5);
    expect(result['frame_raster_p95_ms'], 19);
    expect(result['frame_build_p99_ms'], 9.9);
    expect(result['frame_raster_p99_ms'], 19.8);
    expect(result['frame_over_budget'], 59);
    expect(result['frame_budget_ms'], closeTo(8.3333, .001));
    expect(frames.drain(refreshRate: 60), {'frame_samples': 0});
  });
  test('rare 200ms stalls remain visible when P95 stays fast', () {
    final frames = FrameTimingMetrics();
    for (var i = 0; i < 100; i++) {
      frames.record(buildMicros: 1000, rasterMicros: 2000);
    }
    frames.record(buildMicros: 201000, rasterMicros: 3000);
    frames.record(buildMicros: 1000, rasterMicros: 250000);
    final result = frames.drain(refreshRate: 120);
    expect(result['frame_build_p95_ms'], 1);
    expect(result['frame_build_max_ms'], 201);
    expect(result['frame_raster_max_ms'], 250);
    expect(result['frame_over_200ms'], 2);
  });
  test('capacity evicts oldest frames and invalid refresh rate falls back', () {
    final frames = FrameTimingMetrics(capacity: 2);
    frames.record(buildMicros: 90000, rasterMicros: 90000);
    frames.record(buildMicros: 1000, rasterMicros: 2000);
    frames.record(buildMicros: 2000, rasterMicros: 3000);
    final result = frames.drain(refreshRate: double.nan);
    expect(result['frame_samples'], 2);
    expect(result['frame_raster_p95_ms'], 3);
    expect(result['frame_over_budget'], 0);
  });
}
