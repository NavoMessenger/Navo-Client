import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/theme/glass_performance_controller.dart';

void main() {
  late DateTime clock;
  late GlassPerformanceController controller;
  void frames(
    int count, {
    double raster = 3,
    double build = 2,
    bool meaningful = true,
  }) {
    for (var i = 0; i < count; i++) {
      clock = clock.add(const Duration(milliseconds: 16));
      controller.sample(
        buildMs: build,
        rasterMs: raster,
        meaningful: meaningful,
      );
    }
  }

  void configure({
    GlassPerformanceMode mode = GlassPerformanceMode.auto,
    GlassPerformanceTier ceiling = GlassPerformanceTier.premium,
    double rate = 60,
    bool reduced = false,
  }) => controller.configure(
    mode: mode,
    ceiling: ceiling,
    refreshRate: rate,
    reduced: reduced,
  );
  setUp(() {
    clock = DateTime(2026, 10, 23);
    controller = GlassPerformanceController(now: () => clock);
    configure();
  });
  tearDown(() => controller.dispose());

  test('window capability separates canvas programs and image filters', () {
    for (final platform in TargetPlatform.values) {
      GlassPerformanceTier ceiling({
        bool web = false,
        bool local = true,
        bool filters = true,
        bool lens = true,
        bool large = false,
      }) => GlassPerformanceController.windowCeiling(
        platform: platform,
        web: web,
        lightweight: local,
        shaderFilters: filters,
        navigationLens: lens,
        overBudget: large,
      );
      expect(ceiling(local: false), GlassPerformanceTier.minimal);
      expect(ceiling(filters: false), GlassPerformanceTier.standard);
      expect(ceiling(web: true), GlassPerformanceTier.standard);
      expect(ceiling(large: true), GlassPerformanceTier.standard);
      expect(ceiling(lens: false), GlassPerformanceTier.standard);
      expect(ceiling(), switch (platform) {
        TargetPlatform.android ||
        TargetPlatform.iOS ||
        TargetPlatform.macOS => GlassPerformanceTier.premium,
        _ => GlassPerformanceTier.standard,
      }, reason: platform.name);
    }
  });

  test(
    'mobile pixel budget handles phone, rotation, split screen and tablet',
    () {
      bool large(double w, double h, {bool previous = false}) =>
          GlassPerformanceController.exceedsWindowBudget(
            physicalWidth: w,
            physicalHeight: h,
            wasOverBudget: previous,
            limitMiB: 20,
          );
      expect(large(1440, 3200), isFalse);
      expect(large(3200, 1440), isFalse);
      expect(large(2732, 2048), isTrue);
      expect(large(1440, 3200, previous: true), isTrue);
      expect(large(0, 0, previous: true), isTrue);
      expect(large(double.nan, 3200, previous: true), isTrue);
      expect(large(1366, 2048, previous: true), isFalse);
    },
  );

  List<ui.FrameTiming> batch(int first, int count, {int raster = 2000}) =>
      List.generate(count, (i) {
        final at = (first + i) * 16667;
        return ui.FrameTiming(
          vsyncStart: at,
          buildStart: at,
          buildFinish: at + 1000,
          rasterStart: at + 1000,
          rasterFinish: at + 1000 + raster,
          rasterFinishWallTime: at + 1000 + raster,
        );
      });

  test(
    'a delayed batch cannot validate its own trial or cross a frame boundary',
    () {
      final saved = <GlassPerformanceTier>[];
      controller.onSettled = saved.add;
      controller.sampleBatch(batch(1, 320), afterMicros: 0);
      expect(controller.trial, isTrue);
      expect(saved, isEmpty);
      controller.sampleBatch(
        batch(300, 50, raster: 30000),
        afterMicros: 320 * 16667,
      );
      expect(controller.bufferedSamples, 29);
      controller.sampleBatch(
        batch(349, 2, raster: 30000),
        afterMicros: 320 * 16667,
      );
      expect(controller.reason, 'trialRejected');
      expect(saved, isEmpty);
    },
  );

  test('frame timestamps separate idleness from delivery delay', () {
    controller.sampleBatch(batch(1, 150), afterMicros: 0);
    expect(controller.bufferedSamples, 60);
    clock = clock.add(const Duration(seconds: 5));
    controller.sampleBatch(batch(151, 40), afterMicros: 0);
    expect(controller.bufferedSamples, 100);
    controller.sampleBatch(batch(300, 40), afterMicros: 0);
    expect(controller.bufferedSamples, 40);
    controller.interruptWindow();
    controller.sampleBatch(batch(340, 10), afterMicros: 345 * 16667);
    expect(controller.bufferedSamples, 4);
  });

  test('system pressure stops auto sampling immediately and only once', () {
    frames(270);
    expect(controller.trial, isTrue);
    var changes = 0;
    controller.addListener(() => changes++);
    controller.handleMemoryPressure();
    controller.handleMemoryPressure();
    expect(changes, 1);
    expect(controller.sampling, isFalse);
    expect(controller.trial, isFalse);
    expect(controller.quality, glass.GlassQuality.minimal);
    frames(800);
    expect(controller.bufferedSamples, 0);
    configure(mode: GlassPerformanceMode.effects);
    expect(controller.quality, glass.GlassQuality.premium);
    configure();
    expect(controller.sampling, isFalse);
  });

  test('macOS Retina window premium budget has resize hysteresis', () {
    bool over(double width, double height, {bool wasOver = false}) =>
        GlassPerformanceController.macOSWindowExceedsPremiumBudget(
          physicalWidth: width,
          physicalHeight: height,
          wasOverBudget: wasOver,
        );

    expect(over(1040, 760), isFalse);
    expect(over(2080, 1520), isTrue);
    expect(over(1740, 1360), isFalse);
    expect(over(1740, 1360, wasOver: true), isTrue);
    expect(over(1600, 1200, wasOver: true), isFalse);
    expect(over(0, 0, wasOver: true), isTrue);
  });

  test('a standard ceiling prevents cached and trial premium renderers', () {
    controller.restore(GlassPerformanceTier.premium);
    configure(ceiling: GlassPerformanceTier.standard);
    controller.restore(GlassPerformanceTier.premium);
    frames(1600);
    expect(controller.quality, glass.GlassQuality.standard);
    expect(controller.trial, isFalse);
  });

  test('two high memory samples cap auto without subsequent upgrade loops', () {
    controller.restore(GlassPerformanceTier.premium);
    controller.sampleMemory(bytes: 900, limitBytes: 768);
    expect(controller.tier, GlassPerformanceTier.premium);
    controller.sampleMemory(bytes: 900, limitBytes: 768);
    expect(controller.tier, GlassPerformanceTier.standard);
    expect(controller.memoryLimited, isTrue);
    expect(controller.quality, glass.GlassQuality.minimal);
    expect(controller.trial, isFalse);
    for (var i = 0; i < 10; i++) {
      controller.sampleMemory(bytes: 300, limitBytes: 768);
      clock = clock.add(const Duration(seconds: 10));
      frames(300);
    }
    expect(controller.tier, GlassPerformanceTier.standard);
    controller.restore(GlassPerformanceTier.premium);
    expect(controller.tier, GlassPerformanceTier.standard);
    controller.resetForDisplay();
    expect(controller.tier, GlassPerformanceTier.standard);
  });

  test('standard-only devices notify when memory changes the renderer', () {
    configure(ceiling: GlassPerformanceTier.standard);
    expect(controller.quality, glass.GlassQuality.standard);
    var changes = 0;
    controller.addListener(() => changes++);
    controller.sampleMemory(bytes: 900, limitBytes: 768);
    controller.sampleMemory(bytes: 900, limitBytes: 768);
    expect(controller.tier, GlassPerformanceTier.standard);
    expect(controller.quality, glass.GlassQuality.minimal);
    expect(changes, 1);
  });

  test('transient memory spikes and background samples do not cap glass', () {
    controller.restore(GlassPerformanceTier.premium);
    controller.sampleMemory(bytes: 900, limitBytes: 768);
    controller.sampleMemory(bytes: 500, limitBytes: 768);
    controller.sampleMemory(bytes: 900, limitBytes: 768);
    expect(controller.memoryLimited, isFalse);
    controller.setActive(false);
    controller.sampleMemory(bytes: 900, limitBytes: 768);
    controller.setActive(true);
    controller.sampleMemory(bytes: 900, limitBytes: 768);
    expect(controller.memoryLimited, isFalse);
  });

  test('memory cap leaves explicit effects mode and reduced mode alone', () {
    configure(mode: GlassPerformanceMode.effects);
    controller.sampleMemory(bytes: 900, limitBytes: 768);
    controller.sampleMemory(bytes: 900, limitBytes: 768);
    expect(controller.tier, GlassPerformanceTier.premium);
    expect(controller.memoryLimited, isFalse);
    configure(reduced: true);
    controller.sampleMemory(bytes: 900, limitBytes: 768);
    controller.sampleMemory(bytes: 900, limitBytes: 768);
    expect(controller.memoryLimited, isFalse);
    expect(controller.tier, GlassPerformanceTier.minimal);
  });

  test(
    'a session cap follows auto mode but never changes the effects setting',
    () {
      controller.sampleMemory(bytes: 900, limitBytes: 768);
      controller.sampleMemory(bytes: 900, limitBytes: 768);
      configure(mode: GlassPerformanceMode.effects);
      expect(controller.tier, GlassPerformanceTier.premium);
      expect(controller.quality, glass.GlassQuality.premium);
      configure();
      expect(controller.tier, GlassPerformanceTier.standard);
      expect(controller.quality, glass.GlassQuality.minimal);
      expect(controller.memoryLimited, isTrue);
    },
  );

  test('missing or invalid memory readings never force a downgrade', () {
    controller.restore(GlassPerformanceTier.premium);
    for (final bytes in [0, -1, 0, -1]) {
      controller.sampleMemory(bytes: bytes, limitBytes: 768);
    }
    expect(controller.memoryLimited, isFalse);
    expect(controller.tier, GlassPerformanceTier.premium);
  });

  test(
    'auto skips startup noise and probes premium without frost before accepting it',
    () {
      final saved = <GlassPerformanceTier>[];
      controller.onSettled = saved.add;
      expect(controller.tier, GlassPerformanceTier.standard);
      frames(90, raster: 100, build: 100);
      frames(180);
      expect(controller.tier, GlassPerformanceTier.premiumLite);
      expect(controller.frostEnabled, false);
      expect(controller.trial, true);
      expect(saved, isEmpty);
      frames(30);
      expect(controller.trial, false);
      expect(saved, [GlassPerformanceTier.premiumLite]);
    },
  );
  test(
    'CPU-bound work alone does not lower quality or authorize an upgrade',
    () {
      frames(270, build: 45);
      frames(120 * 12, build: 45);
      expect(controller.tier, GlassPerformanceTier.standard);
      expect(controller.buildP95, 45);
      expect(controller.rasterP95, 3);
    },
  );
  test(
    'motion backs off on sustained CPU load without changing glass or preference',
    () {
      frames(270, build: 45);
      expect(controller.motionLimited, isFalse);
      frames(120, build: 45);
      expect(controller.motionLimited, isTrue);
      expect(controller.tier, GlassPerformanceTier.standard);
      frames(480);
      expect(controller.motionLimited, isTrue);
      frames(120);
      expect(controller.motionLimited, isFalse);
      expect(controller.mode, GlassPerformanceMode.auto);
    },
  );
  test('sustained raster load falls one stage at a time with cooldown', () {
    controller.restore(GlassPerformanceTier.premium);
    frames(270, raster: 18);
    frames(240, raster: 30);
    expect(controller.tier, GlassPerformanceTier.premiumLite);
    expect(controller.quality, glass.GlassQuality.premium);
    expect(controller.frostEnabled, false);
    frames(240, raster: 30);
    expect(controller.tier, GlassPerformanceTier.premiumLite);
    clock = clock.add(const Duration(seconds: 8));
    frames(240, raster: 30);
    expect(controller.tier, GlassPerformanceTier.standard);
    clock = clock.add(const Duration(seconds: 8));
    frames(240, raster: 30);
    expect(controller.tier, GlassPerformanceTier.minimal);
  });
  test('isolated spikes and navigation frames do not trigger a downgrade', () {
    frames(270, raster: 14);
    for (var i = 0; i < 5; i++) {
      frames(119, raster: 14);
      frames(1, raster: 300);
    }
    expect(controller.tier, GlassPerformanceTier.standard);
    frames(300, raster: 100, meaningful: false);
    expect(controller.tier, GlassPerformanceTier.standard);
    expect(controller.bufferedSamples, 0);
  });
  test(
    'a failed upgrade rolls back after a short trial and blocks repeated trials',
    () {
      frames(270);
      frames(30, raster: 30);
      expect(controller.reason, 'trialRejected');
      expect(controller.tier, GlassPerformanceTier.standard);
      frames(1200);
      expect(controller.tier, GlassPerformanceTier.standard);
      clock = clock.add(const Duration(seconds: 60));
      frames(1200);
      expect(
        controller.tier.index,
        greaterThan(GlassPerformanceTier.standard.index),
      );
    },
  );
  test(
    'recovery requires sustained good windows and validates the full premium tier',
    () {
      frames(270, raster: 14);
      frames(120 * 9);
      expect(controller.tier, GlassPerformanceTier.standard);
      frames(120);
      expect(controller.trial, true);
      expect(controller.tier, GlassPerformanceTier.premiumLite);
      frames(30);
      frames(1200);
      expect(controller.tier, GlassPerformanceTier.premium);
      expect(controller.trial, true);
      frames(30);
      expect(controller.frostEnabled, true);
      expect(controller.trial, false);
    },
  );
  test('120 Hz uses an 8.33 ms budget rather than a fixed 16 ms threshold', () {
    frames(270, raster: 12);
    expect(controller.tier, GlassPerformanceTier.standard);
    configure(rate: 120);
    expect(controller.budgetMs, closeTo(8.3333, .001));
    frames(270, raster: 12);
    expect(controller.tier, GlassPerformanceTier.minimal);
  });
  test(
    'idle, hidden and interrupted trials never settle a synthetic score',
    () {
      clock = clock.add(const Duration(days: 1));
      expect(controller.tier, GlassPerformanceTier.standard);
      controller.setActive(false);
      frames(5000, raster: 80);
      expect(controller.bufferedSamples, 0);
      controller.setActive(true);
      frames(270);
      expect(controller.trial, true);
      controller.setActive(false);
      expect(controller.trial, false);
      expect(controller.tier, GlassPerformanceTier.standard);
    },
  );
  test(
    'manual modes and accessibility obey capability ceilings without sampling',
    () {
      configure(
        mode: GlassPerformanceMode.effects,
        ceiling: GlassPerformanceTier.standard,
      );
      frames(1000, raster: 100);
      expect(controller.tier, GlassPerformanceTier.standard);
      configure(mode: GlassPerformanceMode.effects, reduced: true);
      expect(controller.tier, GlassPerformanceTier.minimal);
      configure(mode: GlassPerformanceMode.powerSave);
      expect(controller.tier, GlassPerformanceTier.minimal);
      configure(mode: GlassPerformanceMode.effects);
      expect(controller.tier, GlassPerformanceTier.premium);
    },
  );
  test('window instances adapt independently and keep bounded samples', () {
    final other = GlassPerformanceController(now: () => clock);
    addTearDown(other.dispose);
    other.configure(
      mode: GlassPerformanceMode.auto,
      ceiling: GlassPerformanceTier.premium,
      refreshRate: 60,
      reduced: false,
    );
    frames(270, raster: 50);
    expect(controller.tier, GlassPerformanceTier.minimal);
    expect(other.tier, GlassPerformanceTier.standard);
    for (var i = 0; i < 20000; i++) {
      other.sample(buildMs: 2, rasterMs: 14);
      expect(other.bufferedSamples, lessThanOrEqualTo(180));
    }
    expect(
      controller.diagnostic.keys,
      containsAll(['tier', 'reason', 'raster_p95_ms']),
    );
  });
  test(
    'display changes invalidate a trial and start a fresh conservative baseline',
    () {
      frames(270);
      expect(controller.trial, true);
      controller.resetForDisplay();
      expect(controller.tier, GlassPerformanceTier.standard);
      expect(controller.trial, false);
      expect(controller.bufferedSamples, 0);
    },
  );
  test('cached baselines require matching build/display and expire safely', () {
    expect(
      GlassPerformanceBaseline.read(
        42,
        identity: 'buildA|displayA',
        now: clock,
      ),
      isNull,
    );
    final raw = GlassPerformanceBaseline.encode(
      identity: 'buildA|displayA',
      tier: GlassPerformanceTier.premiumLite,
      now: clock,
    );
    expect(
      GlassPerformanceBaseline.read(
        raw,
        identity: 'buildA|displayA',
        now: clock,
      ),
      GlassPerformanceTier.premiumLite,
    );
    expect(
      GlassPerformanceBaseline.read(
        raw,
        identity: 'buildB|displayA',
        now: clock,
      ),
      isNull,
    );
    expect(
      GlassPerformanceBaseline.read(
        raw,
        identity: 'buildA|displayB',
        now: clock,
      ),
      isNull,
    );
    expect(
      GlassPerformanceBaseline.read(
        raw,
        identity: 'buildA|displayA',
        now: clock.add(const Duration(days: 8)),
      ),
      isNull,
    );
    expect(
      GlassPerformanceBaseline.read(
        raw,
        identity: 'buildA|displayA',
        now: clock.subtract(const Duration(days: 1)),
      ),
      isNull,
    );
    expect(
      GlassPerformanceBaseline.read(
        'broken',
        identity: 'buildA|displayA',
        now: clock,
      ),
      isNull,
    );
  });
}
