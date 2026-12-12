import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android Firebase Messaging wiring and fallback are present', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();
    final activity = File(
      'android/app/src/main/kotlin/im/navo/app/MainActivity.kt',
    ).readAsStringSync();
    final main = File('lib/main.dart').readAsStringSync();
    final registrar = File(
      'lib/notifications/push_device_registrar.dart',
    ).readAsStringSync();
    final notifications = File(
      'lib/notifications/notification_controller.dart',
    ).readAsStringSync();

    expect(pubspec, contains('firebase_messaging: 16.6.0'));
    expect(manifest, contains('android.permission.POST_NOTIFICATIONS'));
    expect(
      manifest,
      contains('com.google.firebase.messaging.default_notification_icon'),
    );
    expect(
      manifest,
      contains('com.google.firebase.messaging.default_notification_channel_id'),
    );
    expect(manifest, contains('firebase_messaging_auto_init_enabled'));
    expect(manifest, contains('firebase_analytics_collection_enabled'));
    expect(activity, contains('GoogleApiAvailability.getInstance()'));
    expect(activity, contains('navo/google_play_services'));
    expect(activity, contains('navo/android_notifications'));
    expect(activity, contains('cancelRemoteNotifications'));
    expect(activity, contains('activeRemoteNotifications'));
    expect(main, contains('registerAndroidFirebaseBackgroundHandler()'));
    expect(registrar, contains('deviceTokenFirebaseCloudMessaging'));
    expect(registrar, contains('PushRegistrationStatus.localOnly'));
    expect(notifications, contains('notification_group_count_max'));
    expect(notifications, contains('notification_group_size_max'));
    expect(notifications, contains("case 'updateActiveNotifications'"));
    expect(notifications, contains("case 'updateNotificationGroup'"));
    expect(notifications, contains("case 'updateNotification'"));
    expect(notifications, contains("case 'updateHavePendingNotifications'"));
    // Typed routing must retain the all-account domain, rather than switching
    // notification delivery to the currently visible account's stream.
    expect(notifications, contains('subscribeAll('));
    expect(notifications, contains('getActiveNotifications()'));
    expect(notifications, isNot(contains('pendingNotificationRequests()')));
    expect(notifications, contains('NotificationDismissedIsolate.background'));
    final channels = File(
      'lib/notifications/android_notification_channels.dart',
    ).readAsStringSync();
    expect(channels, contains("'push_generic'"));
    expect(channels, contains("'messages_silent'"));
    expect(manifest, contains('@mipmap/ic_launcher_monochrome'));
    expect(
      notifications,
      contains('AndroidInitializationSettings(androidNotificationIcon)'),
    );
    expect(notifications, isNot(contains("update.type != 'updateNewMessage'")));
  });

  test('Windows remains outside Firebase Messaging registration', () {
    final windowsRegistrant = File(
      'windows/flutter/generated_plugin_registrant.cc',
    ).readAsStringSync();
    expect(windowsRegistrant, isNot(contains('firebase_messaging')));
  });
}
