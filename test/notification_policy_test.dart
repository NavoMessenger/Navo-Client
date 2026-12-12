import 'dart:io';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/notifications/notification_controller.dart';
import 'package:navo/notifications/notification_delivery_ledger.dart';
import 'package:navo/notifications/notification_open_intent.dart';
import 'package:navo/notifications/notification_viewport.dart';

void main() {
  test(
    'macOS remote-only background delivery survives loss of focus before a push marker',
    () {
      for (final state in [
        AppLifecycleState.resumed,
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        final background = notificationBackgroundDelivery(
          isMacOS: true,
          mainWindowVisibleAndKey: false,
          state: state,
        );
        expect(background, isTrue);
        expect(
          notificationLocalAlertsEnabledForDelivery(
            localEnabled: false,
            remoteEnabled: true,
            background: background,
            unpresentedPush: true,
          ),
          isTrue,
        );
        expect(
          notificationLocalAlertsEnabledForDelivery(
            localEnabled: false,
            remoteEnabled: false,
            background: background,
            unpresentedPush: true,
          ),
          isFalse,
        );
      }
      expect(
        notificationBackgroundDelivery(
          isMacOS: true,
          mainWindowVisibleAndKey: true,
          state: AppLifecycleState.resumed,
        ),
        isFalse,
      );
      expect(
        notificationBackgroundDelivery(
          isMacOS: false,
          mainWindowVisibleAndKey: false,
          state: AppLifecycleState.inactive,
        ),
        isFalse,
      );
      expect(
        notificationBackgroundDelivery(
          isMacOS: false,
          mainWindowVisibleAndKey: false,
          state: AppLifecycleState.paused,
        ),
        isTrue,
      );
    },
  );

  test('platform lifecycle assigns one local or remote presentation owner', () {
    expect(
      localNotificationPresentationAllowed(
        isAndroid: true,
        isIOS: false,
        isMacOS: false,
        isWindows: false,
        appResumed: false,
        mainWindowVisibleAndKey: false,
        remoteDeliveryOperational: false,
      ),
      isTrue,
    );
    expect(
      localNotificationPresentationAllowed(
        isAndroid: false,
        isIOS: false,
        isMacOS: true,
        isWindows: false,
        appResumed: false,
        mainWindowVisibleAndKey: false,
        remoteDeliveryOperational: true,
      ),
      isTrue,
    );
    expect(
      localNotificationPresentationAllowed(
        isAndroid: false,
        isIOS: false,
        isMacOS: true,
        isWindows: false,
        appResumed: false,
        mainWindowVisibleAndKey: false,
        remoteDeliveryOperational: false,
      ),
      isTrue,
    );
    expect(
      localNotificationPresentationAllowed(
        isAndroid: false,
        isIOS: false,
        isMacOS: false,
        isWindows: true,
        appResumed: false,
        mainWindowVisibleAndKey: false,
        remoteDeliveryOperational: false,
      ),
      isTrue,
    );
  });

  test(
    'data push delegated to a background runtime has a local presentation owner',
    () {
      for (final platform in ['android', 'ios', 'macos']) {
        expect(
          localNotificationPresentationAllowed(
            isAndroid: platform == 'android',
            isIOS: platform == 'ios',
            isMacOS: platform == 'macos',
            isWindows: false,
            appResumed: false,
            mainWindowVisibleAndKey: false,
            remoteDeliveryOperational: true,
            processingUnpresentedPush: true,
          ),
          true,
        );
      }
      expect(
        notificationLocalAlertsEnabledForDelivery(
          localEnabled: false,
          remoteEnabled: true,
          background: true,
          unpresentedPush: true,
        ),
        true,
      );
      expect(
        notificationLocalAlertsEnabledForDelivery(
          localEnabled: false,
          remoteEnabled: true,
          background: false,
          unpresentedPush: true,
        ),
        false,
      );
      expect(
        notificationLocalAlertsEnabledForDelivery(
          localEnabled: false,
          remoteEnabled: false,
          background: true,
          unpresentedPush: true,
        ),
        false,
      );
      expect(
        notificationPresentationPolicy(
          notificationsAvailable: true,
          localAlertsEnabled: true,
          localPresentationAllowed: true,
          visibleConversation: false,
          remoteSystemOwned: true,
        ),
        NotificationPresentationPolicy.remoteSystem,
      );
    },
  );
  test(
    'Windows suppresses a visible chat only in a visible focused window',
    () async {
      expect(
        await notificationDesktopWindowVisibleAndFocused(
          isVisible: () async => true,
          isFocused: () async => true,
        ),
        true,
      );
      expect(
        await notificationDesktopWindowVisibleAndFocused(
          isVisible: () async => false,
          isFocused: () async => true,
        ),
        false,
      );
      expect(
        await notificationDesktopWindowVisibleAndFocused(
          isVisible: () async => true,
          isFocused: () async => false,
        ),
        false,
      );
      expect(
        await notificationDesktopWindowVisibleAndFocused(
          isVisible: () async => throw StateError('native unavailable'),
          isFocused: () async => true,
        ),
        false,
      );
    },
  );
  test(
    'Android socket updates arriving before the FCM wake are not dropped in background',
    () {
      expect(
        localNotificationPresentationAllowed(
          isAndroid: true,
          isIOS: false,
          isMacOS: false,
          isWindows: false,
          appResumed: false,
          mainWindowVisibleAndKey: false,
          remoteDeliveryOperational: true,
        ),
        true,
      );
    },
  );
  test('delivery switches, permission and visible chat form one policy', () {
    expect(
      notificationPresentationPolicy(
        notificationsAvailable: true,
        localAlertsEnabled: true,
        localPresentationAllowed: true,
        visibleConversation: false,
        remoteSystemOwned: false,
      ),
      NotificationPresentationPolicy.detailedLocal,
    );
    expect(
      notificationPresentationPolicy(
        notificationsAvailable: true,
        localAlertsEnabled: false,
        localPresentationAllowed: true,
        visibleConversation: false,
        remoteSystemOwned: false,
      ),
      NotificationPresentationPolicy.suppressed,
    );
    expect(
      notificationPresentationPolicy(
        notificationsAvailable: true,
        localAlertsEnabled: false,
        localPresentationAllowed: false,
        visibleConversation: false,
        remoteSystemOwned: true,
      ),
      NotificationPresentationPolicy.remoteSystem,
    );
    expect(
      notificationPresentationPolicy(
        notificationsAvailable: true,
        localAlertsEnabled: true,
        localPresentationAllowed: true,
        visibleConversation: true,
        remoteSystemOwned: true,
      ),
      NotificationPresentationPolicy.suppressed,
    );
    expect(
      notificationPresentationPolicy(
        notificationsAvailable: false,
        localAlertsEnabled: true,
        localPresentationAllowed: true,
        visibleConversation: false,
        remoteSystemOwned: false,
      ),
      NotificationPresentationPolicy.suppressed,
    );
    expect(
      notificationPresentationPolicy(
        notificationsAvailable: true,
        localAlertsEnabled: true,
        localPresentationAllowed: false,
        visibleConversation: false,
        remoteSystemOwned: false,
      ),
      NotificationPresentationPolicy.suppressed,
    );
    expect(
      notificationPresentationPolicy(
        notificationsAvailable: true,
        localAlertsEnabled: true,
        localPresentationAllowed: false,
        visibleConversation: false,
        remoteSystemOwned: true,
      ),
      NotificationPresentationPolicy.remoteSystem,
    );
  });

  test('preview honors chat overrides, defaults and unavailable settings', () {
    expect(
      notificationPreviewEnabled(
        {'use_default_show_preview': true, 'show_preview': true},
        {'show_preview': false},
      ),
      isFalse,
    );
    expect(
      notificationPreviewEnabled(
        {'use_default_show_preview': false, 'show_preview': false},
        {'show_preview': true},
      ),
      isFalse,
    );
    expect(
      notificationPreviewEnabled(
        {'use_default_show_preview': false, 'show_preview': true},
        {'show_preview': false},
      ),
      isTrue,
    );
    expect(notificationPreviewEnabled(null, null), isFalse);
  });

  test(
    'foreground suppression requires exact account, chat, topic and live visibility',
    () {
      var visible = true;
      final view = NotificationViewport(
        slot: 1,
        chatId: 2,
        threadId: () => 3,
        visible: () => visible,
        ready: () => true,
        locate: (_) async => NotificationOpenResult.landedExactly,
        cancel: () {},
      );
      NotificationViewports.register(view);
      addTearDown(() => NotificationViewports.unregister(view));
      expect(NotificationViewports.visible(1, 2, 3), same(view));
      expect(NotificationViewports.visible(0, 2, 3), isNull);
      expect(NotificationViewports.visible(1, 9, 3), isNull);
      expect(NotificationViewports.visible(1, 2, 4), isNull);
      visible = false;
      expect(NotificationViewports.visible(1, 2, 3), isNull);
    },
  );

  test(
    'same chat and message in different accounts cannot share removal targets',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'navo-notification-policy-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final ledger = NotificationDeliveryLedger(directoryOverride: directory);
      for (final slot in [0, 1]) {
        await ledger.upsert(
          NotificationDeliveryRecord(
            id: NotificationDeliveryLedger.idForPayload('remote-$slot'),
            receiverId: slot + 1,
            accountSlot: slot,
            owner: NotificationPresentationOwner.remoteSystem,
            status: NotificationDeliveryStatus.presented,
            receivedAt: DateTime.now(),
            chatId: 77,
            messageId: 88,
            remoteRequestId: 'system-$slot',
          ),
        );
      }
      final matches = await ledger.forTarget(
        accountSlot: 0,
        chatId: 77,
        messageId: 88,
      );
      expect(matches.map((e) => e.remoteRequestId), ['system-0']);
    },
  );
}
