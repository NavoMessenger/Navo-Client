import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/android_notification_channels.dart';
import 'package:navo/notifications/notification_announcement_history.dart';

void main() {
  test('startup entries and later backfill stay quiet beside a new alert', () {
    final history = NotificationAnnouncementHistory();
    history.observe(1, 10, [100, 103, 102]);

    expect(
      history.newAdditions(1, 10, added: [101, 102, 104], removed: [103]),
      {104},
    );
    expect(history.newAdditions(1, 10, added: [104], removed: []), isEmpty);
    expect(history.newAdditions(1, 10, added: [106, 105], removed: []), {
      105,
      106,
    });
  });

  test('a hidden group stays quiet when it returns with older entries', () {
    final history = NotificationAnnouncementHistory();
    expect(
      history.newAdditions(1, 10, added: [], removed: [200, 203]),
      isEmpty,
    );
    expect(
      history.newAdditions(1, 10, added: [201, 202, 203], removed: []),
      isEmpty,
    );
    expect(history.newAdditions(1, 10, added: [204], removed: []), {204});
  });

  test('delayed groups and accounts have independent notification order', () {
    final history = NotificationAnnouncementHistory();
    history.observe(1, 10, [500]);
    expect(history.newAdditions(1, 11, added: [100], removed: []), {100});
    expect(history.newAdditions(2, 10, added: [50], removed: []), {50});
    history.removeClient(1);
    expect(history.newAdditions(1, 10, added: [50], removed: []), {50});
    expect(history.newAdditions(2, 10, added: [50], removed: []), isEmpty);
  });

  test(
    'Android inventory distinguishes account groups and fallback pushes',
    () {
      final detailed = androidDetailedNotificationGroup(2, 37);
      expect(androidDetailedNotificationSlot(detailed), 2);
      expect(
        androidDetailedNotificationSlot(androidGenericNotificationGroup('a')),
        isNull,
      );
      expect(
        androidGenericNotificationGroup('old'),
        isNot(androidGenericNotificationGroup('new')),
      );
    },
  );

  test('saved history applies only to the same account session and group', () {
    final history = NotificationAnnouncementHistory()
      ..restore(1, 'session', 10, 100)
      ..restore(1, 'session', 10, 90);
    expect(history.wasRestored(1, 'session', 10, 99), isTrue);
    expect(history.wasRestored(1, 'session', 10, 100), isTrue);
    expect(history.wasRestored(1, 'session', 10, 101), isFalse);
    expect(history.wasRestored(1, 'session', 11, 99), isFalse);
    expect(history.wasRestored(1, 'replacement session', 10, 99), isFalse);
    expect(history.wasRestored(2, 'session', 10, 99), isFalse);
  });
}
