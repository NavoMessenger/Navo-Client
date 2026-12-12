import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  group('macOS App Review configuration', () {
    const entitlementFiles = <String>[
      'macos/Runner/AdHoc.entitlements',
      'macos/Runner/DebugProfile.entitlements',
      'macos/Runner/DirectDistribution.entitlements',
      'macos/Runner/Release.entitlements',
    ];

    test('calendar entitlement is absent from every distribution profile', () {
      for (final path in entitlementFiles) {
        final contents = File(path).readAsStringSync();
        expect(
          contents,
          isNot(contains('com.apple.security.personal-information.calendars')),
          reason: path,
        );
      }
    });

    test('macOS location uses the platform-specific purpose string', () {
      final info = File('macos/Runner/Info.plist').readAsStringSync();
      expect(info, contains('<key>NSLocationUsageDescription</key>'));
      expect(info, isNot(contains('NSLocationWhenInUseUsageDescription')));
      expect(info, isNot(contains('NSCalendarsUsageDescription')));
      expect(info, isNot(contains('NSRemindersUsageDescription')));
    });

    test('calendar integration on macOS uses an ICS file', () {
      final source = File(
        'lib/platform/calendar_actions.dart',
      ).readAsStringSync();
      expect(source, contains('(Platform.isIOS || Platform.isAndroid)'));
      expect(source, contains('await _openIcs('));
      expect(source, isNot(contains('Platform.isMacOS')));
    });

    test('network server entitlement remains for loopback video streaming', () {
      final release = File(
        'macos/Runner/Release.entitlements',
      ).readAsStringSync();
      final video = File('lib/chat/video_player_view.dart').readAsStringSync();
      expect(release, contains('com.apple.security.network.server'));
      expect(video, contains('HttpServer.bind'));
      expect(video, contains('InternetAddress.loopbackIPv4'));
    });
  });
}
