import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'APNs text, hidden previews and media labels agree across Apple platforms',
    () {
      for (final locale in ['en', 'zh-Hans', 'zh-Hant']) {
        String strings(String platform) => File(
          '$platform/Runner/$locale.lproj/Localizable.strings',
        ).readAsStringSync();
        final ios = strings('ios');
        expect(strings('macos'), ios);
        final labels = {
          for (final match in RegExp(
            r'^"([^"]+)" = "([^"]+)";',
            multiLine: true,
          ).allMatches(ios))
            match[1]!: match[2]!,
        };
        for (final prefix in ['', 'PUSH_']) {
          expect(labels['${prefix}MESSAGE_TEXT'], r'%1$@: %2$@');
          expect(labels['${prefix}CHAT_MESSAGE_TEXT'], r'%2$@ · %1$@: %3$@');
          for (final peer in ['', 'CHAT_', 'CHANNEL_']) {
            final key = '$prefix${peer}MESSAGE_';
            expect(labels['${key}NOTEXT'], labels['LOCKED_MESSAGE']);
            expect(labels['${key}NOTEXT'], isNot(contains('%')));
            for (final kind in ['PHOTO', 'VIDEO', 'DOC', 'AUDIO', 'STICKER']) {
              expect(labels['$key$kind'], isNotEmpty);
              expect(labels['$key$kind'], labels['${peer}MESSAGE_$kind']);
            }
          }
        }
      }
    },
  );

  test('macOS uses the platform-specific APNs entitlement key', () {
    final debug = File(
      'macos/Runner/DebugProfile.entitlements',
    ).readAsStringSync();
    final release = File(
      'macos/Runner/Release.entitlements',
    ).readAsStringSync();
    final project = File(
      'macos/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    final iosInfo = File('ios/Runner/Info.plist').readAsStringSync();
    final macosInfo = File('macos/Runner/Info.plist').readAsStringSync();

    expect(debug, contains('com.apple.developer.aps-environment'));
    expect(debug, contains('<string>development</string>'));
    expect(release, contains('com.apple.developer.aps-environment'));
    expect(release, contains('<string>production</string>'));
    expect(release, isNot(contains('\n\t<key>aps-environment</key>')));
    expect(project, contains('com.apple.Push'));
    // Xcode rewrites plist indentation and key order without changing values.
    final messagingDisabled = RegExp(
      r'<key>FirebaseMessagingAutoInitEnabled</key>\s*<false\s*/>',
    );
    final delegateProxyDisabled = RegExp(
      r'<key>FirebaseAppDelegateProxyEnabled</key>\s*<false\s*/>',
    );
    expect(iosInfo, contains(messagingDisabled));
    expect(macosInfo, contains(messagingDisabled));
    expect(iosInfo, contains(delegateProxyDisabled));
    expect(macosInfo, contains(delegateProxyDisabled));
    expect(iosInfo, isNot(contains('NavoAPNsEnvironment')));
  });

  test('Apple platforms use TDLib Apple token and process remote payloads', () {
    final registrar = File(
      'lib/notifications/push_device_registrar.dart',
    ).readAsStringSync();
    final ios = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    final macos = File('macos/Runner/AppDelegate.swift').readAsStringSync();

    expect(registrar, isNot(contains('deviceTokenMacOSPush')));
    expect(registrar, isNot(contains('is_app_sandbox\': kDebugMode')));
    expect(registrar, contains("'@type': 'deviceTokenApplePush'"));
    expect(registrar, contains("'@type': 'getPushReceiverId'"));
    expect(registrar, contains("'@type': 'processPushNotification'"));
    expect(ios, contains('didReceiveRemoteNotification userInfo'));
    expect(ios, contains('"pushOpened"'));
    expect(ios, contains('"pushDismissed"'));
    expect(macos, contains('didReceiveRemoteNotification userInfo'));
    expect(macos, contains('UNNotificationDismissActionIdentifier'));
    expect(macos, contains('didReceive response: UNNotificationResponse'));
    expect(ios, contains('removeDeliveredPushNotification'));
    expect(macos, contains('removeDeliveredPushNotification'));
    expect(ios, contains('deliveredPushNotifications'));
    expect(macos, contains('deliveredPushNotifications'));
    expect(ios, contains('presented: false'));
    expect(ios, contains('let center = UNUserNotificationCenter.current()'));
    expect(ios, contains('center.delegate = self'));
    expect(
      ios,
      contains(
        'center.setNotificationCategories(Self.messageActionCategories())',
      ),
    );
    expect(ios, contains('["navo.message.reply", "r", "m", "gr", "gm"]'));
    expect(ios, contains('["navo.message.read", "c"]'));
    expect(ios, contains('category(id, [reply, read])'));
    expect(ios, contains('category("navo.message.replyOnly", [reply])'));
    expect(ios, contains('dictionary(forKey: "navo.notificationActions")'));
    expect(ios, contains('set(flags, forKey: "navo.notificationActions")'));
    expect(ios, contains('category(id, [read])'));
    expect(
      ios,
      contains('FlutterLocalNotificationsPlugin.setPluginRegistrantCallback'),
    );
    expect(ios, contains('notificationBridgeReady'));
    expect(ios, contains('setRemoteNotificationsEnabled'));
    expect(ios, contains('unregisterForRemoteNotifications'));
    expect(ios, contains('try data.write(to: file, options: .atomic)'));
    expect(ios, contains('response as? Bool == true'));
    expect(macos, contains('systemPresented: false'));
    expect(ios, contains('"payloadDigest": Self.pushPayloadDigest(payload)'));
    expect(macos, contains('"payloadDigest": Self.pushPayloadDigest(payload)'));
    expect(ios, contains('requestIdentifier'));
    expect(macos, contains('requestIdentifier'));
    expect(ios, contains('"entitlementPresent"'));
    expect(macos, contains('"entitlementPresent"'));
    expect(ios, isNot(contains('SecTaskCopyValueForEntitlement')));
    expect(ios, contains('withExtension: "mobileprovision"'));
    expect(ios, contains('entitlements["aps-environment"]'));
    expect(ios, contains('return "production"'));
    expect(macos, contains('completionHandler([])'));
    expect(
      macos,
      isNot(contains('let shouldPresent = !mainConversationIsVisible')),
    );
    expect(macos, isNot(contains('[.banner, .list, .sound, .badge]')));
    expect(macos, contains('setRemoteNotificationsEnabled'));
    expect(macos, contains('unregisterForRemoteNotifications'));
    expect(macos, contains('stage=apns_registration result=success'));
    expect(macos, contains('stage=apns_registration result=failed'));
    expect(macos, contains('DesktopStatusTray.activateMainWindow()'));
    expect(ios, contains('#if DEBUG'));
    expect(macos, contains('#if DEBUG'));
    expect(ios, contains('[push_raw] platform=ios'));
    expect(macos, contains('[push_raw] platform=macos'));
    expect(ios, contains('stage: "background_received"'));
    expect(macos, contains('stage: "background_received"'));
    expect(ios, contains('stage: "foreground_received"'));
    expect(macos, contains('stage: "foreground_received"'));
    expect(ios, contains('? "opened" : "dismissed"'));
    expect(macos, contains('stage: "opened"'));
    expect(macos, contains('applicationWillFinishLaunching'));
    expect(ios, contains('!Self.hasVisiblePushAlert(payload)'));
    expect(ios, contains('action == UNNotificationDefaultActionIdentifier'));
    expect(ios, contains('UNTextInputNotificationResponse'));
    expect(ios, contains('channel.invokeMethod("notificationAction"'));
    expect(
      ios,
      isNot(contains('enqueueNotificationEvent("notificationAction"')),
    );
    expect(ios, isNot(contains('opened ? "pushOpened" : "pushPayload"')));
    expect(ios, contains('hasVisiblePushAlert'));
    final controller = File(
      'lib/notifications/notification_controller.dart',
    ).readAsStringSync();
    expect(controller, contains('isMainWindowVisibleAndKey'));
    expect(controller, contains('NotificationViewports.seesIncoming'));
    expect(macos, isNot(contains('NSApplication.shared.isActive')));
    expect(registrar, contains("tdlibResult: 'waiting_for_native'"));
    expect(registrar, contains("tdlibResult: 'registered'"));
  });

  test('Debug Apple configuration maps to TDLib sandbox registration', () {
    final iosEntitlements = File(
      'ios/Runner/Runner.entitlements',
    ).readAsStringSync();
    final macEntitlements = File(
      'macos/Runner/DebugProfile.entitlements',
    ).readAsStringSync();
    final registrar = File(
      'lib/notifications/push_device_registrar.dart',
    ).readAsStringSync();

    expect(iosEntitlements, contains('<string>development</string>'));
    expect(macEntitlements, contains('<string>development</string>'));
    expect(
      registrar,
      contains(
        "'is_app_sandbox': registration.environment == ApplePushEnvironment.sandbox",
      ),
    );
    expect(registrar, contains('_clearRegistrationCaches();'));
  });
}
