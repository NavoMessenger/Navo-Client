import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('notification settings stay simple and scope-only', () {
    final source = File(
      'lib/settings/notification_settings_view.dart',
    ).readAsStringSync();
    expect(source, contains('queryTo'));
    expect(source, contains('_clientId'));
    expect(source, contains('NotificationScopeSettings'));
    final settings = File(
      'lib/notifications/notification_scope_settings.dart',
    ).readAsStringSync();
    expect(settings, contains("'setScopeNotificationSettings'"));
    expect(source, isNot(contains("'setChatNotificationSettings'")));
    expect(source, isNot(contains('resetAllNotificationSettings')));
    expect(source, isNot(contains('getChatNotificationSettingsExceptions')));
    expect(source, isNot(contains('_openScope')));
    expect(source, contains('_openSystemNotificationPermission'));
    expect(source, contains('_scopes.every(_preview)'));
    expect(source, contains('_scopes.every(_hasSound)'));
    expect(source, contains("'允许通知'"));
    expect(source, contains("'消息类型'"));
    expect(source, contains("'显示内容'"));
    expect(source, contains("'高级设置'"));
    expect(source, contains("'应用内通知'"));
    expect(source, contains("'后台远程推送'"));
    expect(source, contains('_setAllNotificationsEnabled'));
    expect(source, contains('RemotePushDeliveryState'));
    expect(source, contains('if (notifications.notificationsAvailable)'));
    expect(source, contains('PermissionSettingsGuide.show'));
    expect(source, contains('PermissionSettingsGuide.openSystemSettings'));
    expect(source, contains('allowWhenNotificationsEnabled: true'));
    expect(source, contains('systemMessageSoundEnabled'));
    expect(source, contains('systemBackgroundSoundEnabled'));
    expect(source, contains('showChevron: onTap != null'));
    expect(source, contains('return NavigationRow('));
    expect(source, contains('NotificationDeliveryPreferences.shared'));
    expect(source, contains('_advancedExpanded'));
  });

  test(
    'delivery controls keep TDLib scope rules and remote registration separate',
    () {
      final controller = File(
        'lib/notifications/notification_controller.dart',
      ).readAsStringSync();
      final registrar = File(
        'lib/notifications/push_device_registrar.dart',
      ).readAsStringSync();
      final background = File(
        'lib/notifications/firebase_push_background.dart',
      ).readAsStringSync();

      expect(controller, contains('localAlertsEnabled'));
      expect(registrar, contains('emptyPushDeviceToken'));
      expect(registrar, isNot(contains("'@type': 'unregisterDevice'")));
      expect(registrar, contains('unregisterRemoteDevices'));
      expect(registrar, contains('deleteToken'));
      expect(registrar, contains('RemotePushSupport'));
      expect(registrar, contains('remotePushEnabled'));
      expect(background, contains('acceptsRemotePush'));
    },
  );

  test('application defaults update all three scopes only', () {
    final source = File(
      'lib/settings/notification_settings_view.dart',
    ).readAsStringSync();
    expect(
      source,
      contains('static const _scopes = [_private, _group, _channel]'),
    );
    expect(source, contains('for (final scope in _scopes)'));
    expect(source, contains("'show_preview': enabled"));
    expect(source, contains('notificationSoundForToggle'));
    expect(
      File(
        'lib/notifications/notification_scope_settings.dart',
      ).readAsStringSync(),
      contains('scopeNotificationSettingsWithOverrides'),
    );
  });

  test('all mute entry points preserve complete notification settings', () {
    for (final path in [
      'lib/chat/chat_view_model.dart',
      'lib/chat/chat_info_view.dart',
      'lib/profile/profile_detail_view.dart',
      'lib/chats/chat_list_view_model.dart',
      'lib/channels/topic_chat_view.dart',
      'lib/channels/forum_topic_controller.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(source, contains('notificationSettingsWithMute'), reason: path);
      expect(
        source,
        isNot(contains("'use_default_show_story_sender'")),
        reason: path,
      );
    }
  });
}
