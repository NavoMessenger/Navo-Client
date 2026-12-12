import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_open_intent.dart';
import 'package:navo/notifications/notification_viewport.dart';

void main() {
  test(
    'foreground notification reuses the visible conversation viewport',
    () async {
      var located = 0;
      final viewport = NotificationViewport(
        slot: 2,
        chatId: 7,
        threadId: () => 11,
        visible: () => true,
        ready: () => true,
        locate: (messageId) async {
          located = messageId;
          return NotificationOpenResult.landedExactly;
        },
        cancel: () {},
      );
      NotificationViewports.register(viewport);
      addTearDown(() => NotificationViewports.unregister(viewport));

      expect(
        await NotificationViewports.locateVisible(2, 7, 11, 99),
        NotificationOpenResult.landedExactly,
      );
      expect(located, 99);
      expect(await NotificationViewports.locateVisible(2, 7, 12, 100), isNull);
    },
  );

  test(
    'an unready viewport remains distinguishable from an absent one',
    () async {
      final viewport = NotificationViewport(
        slot: 1,
        chatId: 3,
        threadId: () => null,
        visible: () => true,
        ready: () => false,
        locate: (_) async => NotificationOpenResult.landedExactly,
        cancel: () {},
      );
      NotificationViewports.register(viewport);
      addTearDown(() => NotificationViewports.unregister(viewport));

      final waiting = NotificationViewports.match(1, 3, null);
      expect(waiting.state, NotificationViewportMatchState.waiting);
      expect(waiting.viewport, same(viewport));
      expect(await NotificationViewports.locateVisible(1, 3, null, 8), isNull);
      expect(
        NotificationViewports.match(1, 4, null).state,
        NotificationViewportMatchState.absent,
      );
    },
  );
}
