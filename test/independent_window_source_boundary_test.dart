import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('desktop_multi_window stays behind desktop infrastructure', () {
    const allowed = <String>{
      'lib/desktop_aux/desktop_aux_peer.dart',
      'lib/desktop_aux/desktop_aux_window_bootstrap_io.dart',
      'lib/desktop_aux/desktop_aux_window_host.dart',
      'lib/desktop_aux/desktop_aux_window_main.dart',
      'lib/desktop_aux/desktop_independent_window_backend.dart',
      'lib/miniapp/mini_app_window_bootstrap_io.dart',
      'lib/miniapp/mini_app_window_host.dart',
      'lib/miniapp/mini_app_window_main.dart',
    };
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll('\\', '/');
      if (!entity.readAsStringSync().contains(
        "package:desktop_multi_window/desktop_multi_window.dart",
      )) {
        continue;
      }
      if (!allowed.contains(path)) offenders.add(path);
    }
    expect(offenders, isEmpty);
  });

  test('business launchers depend on the project coordinator', () {
    for (final path in <String>[
      'lib/app/video_player_host.dart',
      'lib/chat/link_handler.dart',
      'lib/components/desktop.dart',
      'lib/miniapp/mini_app_launcher.dart',
      'lib/moments/moments_view.dart',
    ]) {
      final source = File(path).readAsStringSync();
      expect(
        source,
        contains('independent_window_coordinator.dart'),
        reason: path,
      );
      expect(
        source,
        isNot(contains('desktop_aux_window_host.dart')),
        reason: path,
      );
      expect(
        source,
        isNot(contains('mini_app_window_host.dart')),
        reason: path,
      );
    }
  });

  test('desktop host singletons are owned only by the desktop backend', () {
    final offenders = <String>[];
    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      final path = entity.path.replaceAll('\\', '/');
      if (path == 'lib/desktop_aux/desktop_independent_window_backend.dart') {
        continue;
      }
      final source = entity.readAsStringSync();
      if (source.contains('DesktopAuxWindowHost.instance') ||
          source.contains('MiniAppWindowHost.instance')) {
        offenders.add(path);
      }
    }
    expect(offenders, isEmpty);
  });
}
