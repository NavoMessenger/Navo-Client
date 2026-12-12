import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/memory_budget_controller.dart';
import 'package:navo/app/performance_watchdog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'macOS watchdog uses footprint and compacts stable high memory',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      const channel = MethodChannel('navo/process_memory');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (_) async => 980 << 20);
      final budget = MemoryBudgetController.shared;
      budget.restoreForegroundBudget();
      addTearDown(() {
        budget.restoreForegroundBudget();
        debugDefaultTargetPlatformOverride = null;
        messenger.setMockMethodCallHandler(channel, null);
      });
      final watchdog = PerformanceWatchdog.shared;
      watchdog.resetMemoryBaseline();
      await watchdog.sampleForTesting();
      expect(watchdog.latestSnapshot['process_memory_bytes'], 980 << 20);
      expect(watchdog.latestSnapshot['process_memory_growth_5m_bytes'], 0);
      expect(budget.compact, true);
      expect(budget.lastPressureReason, 'process_memory_high');
    },
  );
  test('memory thresholds are platform specific', () {
    final windows = PerformanceWatchdog.thresholdsFor(TargetPlatform.windows);
    final macos = PerformanceWatchdog.thresholdsFor(TargetPlatform.macOS);
    final android = PerformanceWatchdog.thresholdsFor(TargetPlatform.android);
    final ios = PerformanceWatchdog.thresholdsFor(TargetPlatform.iOS);

    expect(windows.absoluteBytes, 1536 << 20);
    expect(macos.growthBytes, 256 << 20);
    expect(macos.absoluteBytes, 768 << 20);
    expect(android.absoluteBytes, 512 << 20);
    expect(ios.growthBytes, 128 << 20);
  });

  test(
    'high process memory and sustained growth are classified independently',
    () {
      const threshold = MemoryWatchdogThreshold(
        absoluteBytes: 1000,
        growthBytes: 200,
      );
      expect(
        PerformanceWatchdog.classifyMemorySample(
          rssBytes: 1200,
          growthBytes: 0,
          threshold: threshold,
        ),
        MemoryWatchdogKind.high,
      );
      expect(
        PerformanceWatchdog.classifyMemorySample(
          rssBytes: 900,
          growthBytes: 200,
          threshold: threshold,
        ),
        MemoryWatchdogKind.growing,
      );
      expect(
        PerformanceWatchdog.classifyMemorySample(
          rssBytes: 900,
          growthBytes: 50,
          threshold: threshold,
        ),
        MemoryWatchdogKind.none,
      );
    },
  );

  test('watchdog retains only numeric, privacy-safe call counters', () {
    final counters = PerformanceWatchdog.sanitizeCallCountersForTesting({
      'call_generation': 8,
      'call_video_in_flight': 1,
      'call_video_pending': 1,
      'call_pending_bytes': 1382400,
      'call_dropped_frames': 22,
      // These model accidental future native additions. They must never make
      // it into a diagnostic event, even if they are otherwise valid values.
      'chat_id': 123456,
      'media_url': 'https://example.invalid/private.mp4',
      'file_path': '/private/user/video.mp4',
      'unexpected_bool': true,
    });

    expect(counters, {
      'call_generation': 8,
      'call_video_in_flight': 1,
      'call_video_pending': 1,
      'call_pending_bytes': 1382400,
      'call_dropped_frames': 22,
    });
  });
}
