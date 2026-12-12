import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('CocoaPods framework embed phase remains wired into macOS', () {
    final project = File(
      'macos/Runner.xcodeproj/project.pbxproj',
    ).readAsStringSync();
    final marker = RegExp(
      r'[A-F0-9]+ /\* \[CP\] Embed Pods Frameworks \*/ = \{',
    ).firstMatch(project);
    final phaseStart = marker?.start ?? -1;
    expect(phaseStart, greaterThanOrEqualTo(0));
    final phaseEnd = project.indexOf('\n\t\t};', phaseStart);
    expect(phaseEnd, greaterThan(phaseStart));
    final phase = project.substring(phaseStart, phaseEnd);
    expect(phase, contains('Pods-Runner-frameworks.sh'));
    expect(phase, contains(r'Pods-Runner-frameworks-${CONFIGURATION}'));
  });

  test('bundle repair rejects missing dynamic frameworks', () {
    final script = File('scripts/fix-macos-app-bundle.sh').readAsStringSync();
    expect(script, contains('Checking bundled @rpath dependencies'));
    expect(script, contains('missing bundled framework'));
    expect(script, contains('unresolved in-bundle @rpath dependencies'));
    expect(script, contains('libswift*.dylib'));
  });

  test('macOS Dock unread badge has one presenter', () {
    final source = File(
      'macos/Runner/DesktopStatusTray.swift',
    ).readAsStringSync();
    expect(source, contains('NSApp.dockTile.badgeLabel = nil'));
    expect(source, contains('DockBadgeContentView(count: count)'));
    expect(source, isNot(contains('setBadgeCount(')));
    expect(source, isNot(contains('requestBadgeAuthorizationIfNeeded')));
    expect(source, isNot(contains('requestAuthorization(options:')));
  });
}
