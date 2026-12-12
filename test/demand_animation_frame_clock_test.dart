import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/demand_animation_frame_clock.dart';
import 'package:navo/app/thermal_work_metrics.dart';

void main() {
  for (final hz in [60, 90, 120]) {
    testWidgets('30fps cadence and bounded frame requests on ${hz}Hz', (
      tester,
    ) async {
      tester.view.display.refreshRate = hz.toDouble();
      addTearDown(tester.view.display.resetRefreshRate);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final clock = AnimationFrameClock.shared..releaseAll();
      clock.setFrameRateLimit(30);
      ThermalWorkMetrics.shared.drain();
      var deliveries = 0;
      final cancel = clock.subscribe((_) => deliveries++);
      await tester.pump();
      for (var i = 0; i < hz; i++) {
        await tester.pump(Duration(microseconds: (1000000 / hz).round()));
      }
      final counters = ThermalWorkMetrics.shared.drain();
      expect(deliveries, inInclusiveRange(29, 31));
      expect(counters['work_clockWakeups_delta'], lessThanOrEqualTo(35));
      final before = clock.elapsedMilliseconds;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump(const Duration(minutes: 2));
      expect(clock.elapsedMilliseconds, before);
      expect(clock.debugSnapshot['running'], 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 34));
      expect(clock.elapsedMilliseconds - before, lessThan(100));
      cancel();
      expect(clock.debugSnapshot['running'], 0);
      await tester.pump(const Duration(seconds: 1));
    });
  }
}
