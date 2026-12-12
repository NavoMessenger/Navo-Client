import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/refresh_rate_metrics.dart';

void main() {
  for (final hz in [60, 90, 120, 144, 165]) {
    test('$hz Hz continuous frames follow budget without idle FPS', () {
      final metrics = RefreshRateMetrics()..begin(0);
      final interval = (1000000 / hz).round();
      for (var i = 0; i < hz * 2; i++) {
        metrics.record(i * interval, 1000, 2000);
      }
      metrics.end(2000000);
      metrics.record(9000000, 1000, 2000);
      final report = metrics.drain(systemHz: hz.toDouble());
      expect(report['engine_fps'], closeTo(hz, .02));
      expect(report['frame_budget_ms'], closeTo(1000 / hz, .001));
      expect(report['classification'], 'engine_cadence_matches_target');
      expect(metrics.drain()['engine_fps'], isNull);
    });
  }

  test('delayed batches attribute to timestamps and never bridge spans', () {
    final m = RefreshRateMetrics()
      ..begin(0)
      ..end(400000);
    m.begin(2000000);
    m.end(2200000);
    for (final at in [
      100000,
      200000,
      210000,
      400000,
      1000000,
      2000000,
      2010000,
      2200000,
      2300000,
    ]) {
      m.record(at, 1000, 2000);
    }
    final report = m.drain(systemHz: 120);
    expect(report['frame_samples'], 6);
    expect(report['interval_samples'], 4);
    expect(report['classification'], 'insufficient_evidence');
  });

  test('display reset discards old delayed frames and warms up again', () {
    final m = RefreshRateMetrics()..begin(0);
    m.record(300000, 1000, 2000);
    m.clear();
    m.begin(1000000);
    m.record(400000, 1000, 2000);
    m.record(1100000, 1000, 2000);
    m.record(1200000, 1000, 2000);
    expect(m.drain()['frame_samples'], 1);
  });

  test('unknown rate stays unknown rather than claiming measured 60', () {
    final m = RefreshRateMetrics()..begin(0);
    m.record(300000, 1000, 2000);
    final report = m.drain(
      flutterHz: double.nan,
      systemHz: 0,
      requestedHz: double.infinity,
    );
    expect(report['system_hz'], isNull);
    expect(report['flutter_hz'], isNull);
    expect(report['requested_hz'], isNull);
    expect(report['frame_budget_ms'], isNull);
    expect(report['over_budget_ratio'], isNull);
  });

  Map<String, Object?> scenario({
    double system = 120,
    double flutter = 120,
    String source = 'android_display',
    int raster = 2000,
  }) {
    final m = RefreshRateMetrics()..begin(0);
    for (var i = 0; i < 120; i++) {
      m.record(i * 16667, 1000, raster);
    }
    return m.drain(
      systemHz: system,
      flutterHz: flutter,
      requestedHz: 120,
      systemSource: source,
    );
  }

  test('classifies system restriction separately from slow rendering', () {
    expect(scenario(system: 60)['classification'], 'system_selected_60hz');
    expect(scenario(raster: 12000)['classification'], 'render_over_budget');
    expect(
      scenario()['classification'],
      'engine_cadence_near_60_requires_system_trace',
    );
  });

  test(
    'nominal desktop mode is never classified as actual system restriction',
    () {
      expect(
        scenario(system: 60, source: 'windows_nominal_mode')['classification'],
        isNot('system_selected_60hz'),
      );
    },
  );

  test(
    'unknown VRR mode keeps system Hz unknown but uses window capability budget',
    () {
      final m = RefreshRateMetrics()..begin(0);
      final report = m.drain(
        flutterHz: 60,
        windowCapabilityHz: 120,
        systemSource: 'macos_nominal_mode',
      );
      expect(report['system_hz'], isNull);
      expect(report['frame_budget_ms'], closeTo(1000 / 120, .001));
      expect(report['budget_source'], 'window_capability');
    },
  );

  test('independent engines cannot contaminate one another', () {
    final a = RefreshRateMetrics()..begin(0);
    final b = RefreshRateMetrics()..begin(0);
    a.record(300000, 1000, 2000);
    expect(b.drain()['frame_samples'], 0);
    expect(a.drain()['frame_samples'], 1);
  });
}
