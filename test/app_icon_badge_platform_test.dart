import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('Android launcher badge never creates a synthetic notification', () {
    final source = File(
      'android/app/src/main/kotlin/im/navo/app/MainActivity.kt',
    ).readAsStringSync();
    final start = source.indexOf('private fun setLauncherBadge(');
    final end = source.indexOf('private fun launcherAliases()', start);
    expect(start, greaterThanOrEqualTo(0));
    expect(end, greaterThan(start));

    final badgeImplementation = source.substring(start, end);
    expect(
      'clearLegacyLauncherBadgeNotification()'.allMatches(source).length,
      greaterThanOrEqualTo(3),
      reason: 'startup and later badge updates must both clear old artifacts',
    );
    expect(
      badgeImplementation,
      contains('manager.cancel(BADGE_NOTIFICATION_ID)'),
    );
    expect(
      badgeImplementation,
      contains('manager.deleteNotificationChannel(BADGE_CHANNEL_ID)'),
    );
    expect(badgeImplementation, isNot(contains('Notification.Builder')));
    expect(badgeImplementation, isNot(contains('manager.notify(')));
  });

  test('the other three platform badges do not create alert notifications', () {
    final ios = File('ios/Runner/AppDelegate.swift').readAsStringSync();
    final macos = File(
      'macos/Runner/DesktopStatusTray.swift',
    ).readAsStringSync();
    final windows = File(
      'windows/runner/desktop_status_tray.cpp',
    ).readAsStringSync();

    expect(ios, contains('UNUserNotificationCenter.current().setBadgeCount'));
    expect(ios, contains('applicationIconBadgeNumber = value'));
    expect(macos, contains('DockBadgeContentView(count: count)'));
    expect(macos, isNot(contains('UNUserNotificationCenter')));
    expect(windows, contains('taskbar->SetOverlayIcon'));
    expect(windows, isNot(contains('ToastNotification')));
  });
}
