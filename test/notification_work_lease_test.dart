import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_work_lease.dart';

void main() {
  final lease = NotificationWorkLease.shared;

  setUp(lease.clear);
  tearDown(lease.clear);

  test('tracks TDLib delayed and unreceived work per client', () async {
    lease.update(11, true);
    lease.update(22, true);
    expect(lease.hasPendingNotifications, isTrue);
    expect(lease.hasPendingForClient(11), isTrue);

    lease.removeClient(11);
    expect(lease.hasPendingNotifications, isTrue);
    lease.update(22, false);
    expect(await lease.waitForIdle(Duration.zero), isTrue);
  });

  test('waitForIdle resolves after the final pending client drains', () async {
    lease.update(11, true);
    final waiting = lease.waitForIdle(const Duration(seconds: 1));
    lease.update(11, false);
    expect(await waiting, isTrue);
  });
}
