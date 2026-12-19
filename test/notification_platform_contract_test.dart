import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('four platform adapters feed the shared durable open contract', () {
    final controller = File(
      'lib/notifications/notification_controller.dart',
    ).readAsStringSync();
    final registrar = File(
      'lib/notifications/push_device_registrar.dart',
    ).readAsStringSync();
    final ios = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    final macos = File('macos/Runner/AppDelegate.swift').readAsStringSync();

    expect(controller, contains('WindowsInitializationSettings('));
    expect(controller, contains('onDidReceiveNotificationResponse'));
    for (final field in <String>[
      "'account_key'",
      "'account_slot'",
      "'chat_id'",
      "'message_id'",
      "'delivery_id'",
      "'target_kind'",
    ]) {
      expect(controller, contains(field), reason: field);
    }
    expect(registrar, contains('FirebaseMessaging.onMessageOpenedApp'));
    expect(registrar, contains('NotificationOpenIntent('));
    expect(ios, contains('"pushOpened"'));
    expect(ios, contains('"pushDismissed"'));
    expect(macos, contains('deliverOpenedPushPayload'));
    expect(macos, contains('deliverDismissedPushPayload'));
  });

  test('startup only reconciles inventory and live additions can announce', () {
    final controller = File(
      'lib/notifications/notification_controller.dart',
    ).readAsStringSync();
    final snapshot = controller.substring(
      controller.indexOf('Future<void> _applyActiveSnapshot('),
      controller.indexOf('Future<void> _applyGroupDelta('),
    );
    expect(snapshot, contains('_announcementHistory.observe('));
    expect(snapshot, contains('_cancelSystemId('));
    expect(snapshot, isNot(contains('_present(')));
    expect(snapshot, isNot(contains('_queuePresentation(')));

    final live = controller.substring(
      controller.indexOf('Future<void> _applyGroupDelta('),
      controller.indexOf('Future<void> _applyNotificationReplacement('),
    );
    expect(live, contains('_announcementHistory.newAdditions('));
    expect(live, contains('for (final id in newIds)'));
  });

  test(
    'losing the presentation context after show does not withdraw an alert',
    () {
      final source = File(
        'lib/notifications/notification_controller.dart',
      ).readAsStringSync();
      final start = source.indexOf('_plugin.show(');
      final completion = source.substring(
        start,
        source.indexOf('_shownSystemIds.add(systemId)', start),
      );
      expect(completion, isNot(contains('await _cancelSystemId(systemId)')));
      expect(completion, contains('processingContext.commitPresentation('));
    },
  );

  test('Windows edits use the existing toast and keep click activation', () {
    final controller = File(
      'lib/notifications/notification_controller.dart',
    ).readAsStringSync();
    final edit = controller.substring(
      controller.indexOf('if (Platform.isWindows && refresh)'),
      controller.indexOf('final wasAlreadyShown'),
    );
    expect(edit, matches(RegExp(r'updateBindings\(\s*id: systemId')));
    expect(edit, isNot(contains('_plugin.show(')));
    expect(controller, contains('bindings: windowsBindings'));
    expect(controller, contains('timestamp: date > 0'));
    expect(controller, contains('payload: payload'));
  });
}
