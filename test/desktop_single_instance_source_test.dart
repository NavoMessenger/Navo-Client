import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('macOS acquires the shared-data lock before Flutter starts', () {
    final window = File(
      'macos/Runner/MainFlutterWindow.swift',
    ).readAsStringSync();
    final delegate = File('macos/Runner/AppDelegate.swift').readAsStringSync();

    final acquire = window.indexOf(
      'guard NavoPrimaryInstance.acquireOrActivateExisting()',
    );
    final engine = window.indexOf('let flutterViewController');
    expect(acquire, greaterThanOrEqualTo(0));
    expect(acquire, lessThan(engine));
    expect(window, contains('lockf(descriptor, F_TLOCK, 0)'));
    expect(window, contains('im.navo.app.activate-primary'));
    expect(window, contains('DesktopStatusTray.activateMainWindow()'));
    expect(delegate, contains('NavoPrimaryInstance.isDuplicateLaunch'));
    expect(delegate, contains('return .terminateNow'));
  });

  test('Windows mutex is path-independent and only marks the main HWND', () {
    final main = File('windows/runner/main.cpp').readAsStringSync();
    final window = File('windows/runner/flutter_window.cpp').readAsStringSync();
    final child = File(
      'windows/runner/navo_miniapp_window.cpp',
    ).readAsStringSync();

    final mutex = main.indexOf('CreateMutexW(');
    final com = main.indexOf('CoInitializeEx(');
    expect(mutex, greaterThanOrEqualTo(0));
    expect(mutex, lessThan(com));
    expect(main, contains('Local\\\\Navo.im.navo.app.PrimaryInstance'));
    expect(main, contains('GetPropW(window, kNavoPrimaryWindowProperty)'));
    expect(main, contains('SendAppLink(window)'));
    expect(main, isNot(contains('SendAppLinkToInstance')));
    expect(window, contains('SetPropW(GetHandle()'));
    expect(window, contains('RemovePropW(GetHandle()'));
    expect(child, isNot(contains('Navo.im.navo.app.PrimaryWindow')));
  });

  test('coordinator owns the only retry prompt and records safe stages', () {
    final coordinator = File(
      'lib/app/independent_window_coordinator.dart',
    ).readAsStringSync();
    final aux = File(
      'lib/desktop_aux/desktop_aux_window_host.dart',
    ).readAsStringSync();
    final mini = File(
      'lib/miniapp/mini_app_window_host.dart',
    ).readAsStringSync();

    expect(coordinator, contains('IndependentWindowOpenRetrier().run('));
    expect(coordinator, contains('IndependentWindowFailureStage.waitReady'));
    expect(
      coordinator,
      contains('IndependentWindowFailureStage.waitContentReady'),
    );
    expect(coordinator, contains('IndependentWindowFailureStage.staleAccount'));
    expect(coordinator, contains('_showRetryFailure('));
    expect(coordinator, contains('_dismissFailurePrompt();'));
    expect(coordinator, contains('identical(_failurePrompt, controller)'));
    expect(coordinator, contains('_failurePrompt = controller;'));
    expect(aux, isNot(contains('void _showFailure(')));
    expect(
      mini,
      contains("stage = 'miniApp.waitReady'"),
      reason: 'Mini App readiness must remain classifiable.',
    );
  });
}
