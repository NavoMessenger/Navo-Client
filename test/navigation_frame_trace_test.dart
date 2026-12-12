import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/navigation_frame_trace.dart';

void main() {
  test(
    'separates motion from 100ms settling and accepts delayed frame batches',
    () {
      final trace = NavigationFrameTrace();
      final token = trace.begin(
        NavigationPageCategory.profile,
        NavigationMotion.enter,
        1000,
      );
      trace.end(token, 261000, NavigationOutcome.completed);
      trace.record(
        vsync: 2000,
        finish: 21000,
        buildMicros: 6000,
        rasterMicros: 9000,
      );
      trace.record(
        vsync: 270000,
        finish: 280000,
        buildMicros: 2000,
        rasterMicros: 4000,
      );
      trace.record(
        vsync: 362000,
        finish: 380000,
        buildMicros: 300000,
        rasterMicros: 300000,
      );
      expect(trace.drain(now: 361000, refreshRate: 60), isEmpty);
      final report = trace.drain(now: 1361000, refreshRate: 60).single;
      expect(report['animation_ms'], 260);
      expect(report['first_frame_delay_ms'], 1);
      expect(report['frame_samples'], 1);
      expect(report['frame_raster_max_ms'], 9);
      expect(report['settle_frame_samples'], 1);
      expect(trace.drain(now: 9999999, refreshRate: 60), isEmpty);
    },
  );
  test(
    'back gesture cancel, overlap and capacity retain only bounded content-free records',
    () {
      final trace = NavigationFrameTrace(capacity: 2);
      trace.begin(NavigationPageCategory.chat, NavigationMotion.enter, 0);
      final gesture = trace.begin(
        NavigationPageCategory.settings,
        NavigationMotion.gesture,
        1000,
      );
      final back = trace.begin(
        NavigationPageCategory.media,
        NavigationMotion.back,
        2000,
      );
      trace.end(gesture, 4000, NavigationOutcome.cancelled);
      trace.end(back, 5000, NavigationOutcome.completed);
      trace.record(
        vsync: 3000,
        finish: 130000,
        buildMicros: 101000,
        rasterMicros: 2000,
      );
      final reports = trace.drain(now: 1200000, refreshRate: 60);
      expect(reports, hasLength(2));
      expect(reports.first['outcome'], 'cancelled');
      expect(reports.last['motion'], 'back');
      expect(reports.last['frame_over_100ms'], 1);
      expect(
        reports.first.keys.any(
          (key) => key.contains('route') || key.contains('account'),
        ),
        isFalse,
      );
    },
  );
}
