import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/thermal_work_metrics.dart';

void main() {
  test(
    'interval counters drain independently and raw parameters never enter schema',
    () {
      final metrics = ThermalWorkMetrics();
      metrics.add(ThermalWorkCounter.videoReads, 4);
      metrics.recordRequest('downloadFile');
      metrics.recordRequest('some-sensitive-url-or-message');
      metrics.setPage('/secret/chat-id');
      final owner = Object();
      metrics.setVisualState(owner, ThermalVisualState.visibleBehindRoute);
      final first = metrics.drain();
      expect(first['work_videoReads_delta'], 4);
      expect(first['work_tdMediaRequests_delta'], 1);
      expect(first['work_tdUserRequests_delta'], 1);
      expect(first['work_page'], 'other');
      expect(first['work_owners_visibleBehindRoute'], 1);
      expect(first.toString(), isNot(contains('sensitive')));
      expect(metrics.drain()['work_videoReads_delta'], 0);
      metrics.releaseOwner(owner);
      expect(metrics.drain()['work_owners_visibleBehindRoute'], 0);
    },
  );
}
