import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:fvp/src/video_player_mdk.dart';

void main() {
  test('FVP rejects a rate command after its native player was released', () {
    final platform = MdkVideoPlayerPlatform();

    expect(
      () => platform.setPlaybackSpeed(999999, 1.5),
      throwsA(isA<StateError>()),
    );
  });

  test('both video surfaces use bounded playback-rate transactions', () {
    final mainPlayer = File(
      'lib/chat/video_player_view.dart',
    ).readAsStringSync();
    final desktopPlayer = File(
      'lib/desktop_aux/desktop_aux_window_main.dart',
    ).readAsStringSync();

    for (final source in [mainPlayer, desktopPlayer]) {
      expect(source, contains('setPlaybackSpeed('));
      expect(source, contains('.timeout(const Duration(seconds: 3))'));
      expect(source, contains('playbackSpeed -'));
      expect(source, contains('videoPlayerSpeedChangeFailed'));
    }
  });

  test('desktop speed chooser is a compact anchored menu', () {
    final source = File(
      'lib/desktop_aux/desktop_aux_window_main.dart',
    ).readAsStringSync();
    final start = source.indexOf('Widget _speedMenu()');
    final end = source.indexOf('Future<void> _setVolume', start);
    final menu = source.substring(start, end);

    expect(menu, contains('GlassPopupMenu<double>('));
    expect(menu, contains('menuWidth: 148'));
    expect(menu, contains('glass.GlassMenuItem('));
    expect(menu, isNot(contains('showNavoGlassActionSheet')));
  });

  test('startup playback does not await optional controller settings', () {
    final source = File('lib/chat/video_player_view.dart').readAsStringSync();
    final start = source.indexOf('Future<bool> _initializeSource');
    final end = source.indexOf('// Rebuild for play/pause', start);
    final initialization = source.substring(start, end);

    expect(initialization, isNot(contains('await controller\n            .setLooping')));
    expect(initialization, contains('Future.wait<void>'));
    expect(initialization, contains('await controller.play()'));
  });
}
