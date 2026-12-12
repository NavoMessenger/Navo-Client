import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/miniapp/mini_app_viewport.dart';
import 'package:navo/miniapp/mini_app_window_protocol.dart';
import 'package:navo/miniapp/mini_app_page.dart';

void main() {
  group('miniApp viewport helpers', () {
    test('safe area uses view padding', () {
      expect(
        miniAppSafeAreaInsets(const EdgeInsets.fromLTRB(1, 47, 2, 34)),
        {'top': 47, 'bottom': 34, 'left': 1, 'right': 2},
      );
    });

    test('content safe area adds chrome', () {
      expect(
        miniAppContentSafeAreaInsets(
          viewPadding: const EdgeInsets.fromLTRB(0, 47, 0, 34),
          chromeTop: 48,
          chromeBottom: 60,
        ),
        {'top': 95, 'bottom': 94, 'left': 0, 'right': 0},
      );
    });

    test('viewport payload reports expand state', () {
      expect(
        miniAppViewportPayload(height: 640.4, isExpanded: false),
        {
          'height': 640,
          'is_state_stable': true,
          'is_expanded': false,
        },
      );
      expect(
        miniAppViewportPayload(height: 800, isExpanded: true),
        {
          'height': 800,
          'is_state_stable': true,
          'is_expanded': true,
        },
      );
    });
  });

  group('MiniAppWindowArgs', () {
    test('round-trips launch args', () {
      const launch = MiniAppLaunchArgs(
        url: 'https://example.com/app',
        botUserId: 42,
        kind: MiniAppLaunchKind.session,
        launchId: 99,
        buttonText: 'Go',
        title: 'Demo',
      );
      final encoded = const MiniAppWindowArgs(
        launch: launch,
        themeMode: 'dark',
        localeTag: 'zh_Hans',
      ).encode();
      final parsed = MiniAppWindowArgs.tryParse(encoded);
      expect(parsed, isNotNull);
      expect(parsed!.launch.url, 'https://example.com/app');
      expect(parsed.launch.botUserId, 42);
      expect(parsed.launch.kind, MiniAppLaunchKind.session);
      expect(parsed.launch.launchId, 99);
      expect(parsed.launch.buttonText, 'Go');
      expect(parsed.launch.title, 'Demo');
      expect(parsed.themeMode, 'dark');
      expect(parsed.localeTag, 'zh_Hans');
      expect(isMiniAppWindowArguments(encoded), isTrue);
      expect(isMiniAppWindowArguments(''), isFalse);
      expect(isMiniAppWindowArguments('{"businessId":"other"}'), isFalse);
    });
  });
}
