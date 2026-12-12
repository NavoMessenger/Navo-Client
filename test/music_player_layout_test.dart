import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/music_player_controller.dart';
import 'package:navo/theme/app_theme.dart';

void main() {
  group('music player layout', () {
    test('phone with floating tab clears tab bar', () {
      const phone = Size(390, 844);
      expect(
        musicPlayerPhoneUsesFloatingTab(desktopPlatform: false, size: phone),
        isTrue,
      );
      expect(
        musicPlayerBaselineBottom(
          desktopPlatform: false,
          size: phone,
          chatSuppressed: false,
        ),
        AppMetric.floatingTabBarClearance,
      );
      expect(musicPlayerIsWideLayout(phone), isFalse);
      expect(musicPlayerCapsuleWidth(phone.width), phone.width);
    });

    test('fullscreen chat suppresses tab clearance', () {
      const phone = Size(390, 844);
      expect(
        musicPlayerBaselineBottom(
          desktopPlatform: false,
          size: phone,
          chatSuppressed: true,
        ),
        0,
      );
    });

    test('wide / macOS uses limited capsule and capped queue sheet', () {
      const desktop = Size(1280, 800);
      expect(
        musicPlayerPhoneUsesFloatingTab(desktopPlatform: true, size: desktop),
        isFalse,
      );
      expect(
        musicPlayerBaselineBottom(
          desktopPlatform: true,
          size: desktop,
          chatSuppressed: false,
        ),
        0,
      );
      expect(musicPlayerIsWideLayout(desktop), isTrue);
      expect(musicPlayerCapsuleWidth(desktop.width), 460);
      expect(
        musicPlayerQueueSheetHeight(desktop.height),
        closeTo(800 * 0.58, 0.001),
      );
      expect(musicPlayerQueueSheetHeight(1200), 520);
    });

    test('tablet-width phone landscape still clears floating tab', () {
      // shortestSide < 600 → still phone floating tab, even if width is wide.
      const landscapePhone = Size(844, 390);
      expect(
        musicPlayerPhoneUsesFloatingTab(
          desktopPlatform: false,
          size: landscapePhone,
        ),
        isTrue,
      );
      expect(musicPlayerIsWideLayout(landscapePhone), isTrue);
      expect(musicPlayerCapsuleWidth(landscapePhone.width), 460);
    });

    test('default overlay offset anchors to bottom clearance', () {
      const screen = Size(390, 844);
      const player = Size(374, 72);
      final baseline = musicPlayerBaselineBottom(
        desktopPlatform: false,
        size: screen,
        chatSuppressed: false,
      );
      final offset = musicPlayerDefaultOverlayOffset(
        screen: screen,
        playerSize: player,
        baselineBottom: baseline,
        wideLayout: false,
        capsuleWidth: musicPlayerCapsuleWidth(screen.width),
      );
      expect(offset.dx, 8);
      expect(offset.dy, screen.height - (baseline + 8) - player.height);
    });

    test('clamp keeps overlay inside padded bounds', () {
      const screen = Size(390, 844);
      const player = Size(200, 72);
      const padding = EdgeInsets.fromLTRB(0, 47, 0, 34);
      const baseline = 60.0;
      final clamped = musicPlayerClampOverlayOffset(
        offset: const Offset(-40, 2000),
        screen: screen,
        padding: padding,
        playerSize: player,
        baselineBottom: baseline,
      );
      expect(clamped.dx, padding.left + 8);
      expect(
        clamped.dy,
        screen.height - padding.bottom - baseline - 8 - player.height,
      );

      final inner = musicPlayerClampOverlayOffset(
        offset: const Offset(100, 200),
        screen: screen,
        padding: padding,
        playerSize: player,
        baselineBottom: baseline,
      );
      expect(inner, const Offset(100, 200));
    });

    test('floating width is narrower than full phone width', () {
      expect(
        musicPlayerFloatingWidth(390, wideLayout: false),
        lessThan(390),
      );
      expect(musicPlayerFloatingWidth(1280, wideLayout: true), 460);
    });

    test('clamp after drag keeps player inside bounds near edges', () {
      const screen = Size(390, 844);
      const padding = EdgeInsets.fromLTRB(0, 47, 0, 34);
      const floating = Size(320, 72);
      const baseline = 60.0;
      final leftClamped = musicPlayerClampOverlayOffset(
        offset: Offset(padding.left + 8, 200),
        screen: screen,
        padding: padding,
        playerSize: floating,
        baselineBottom: baseline,
      );
      expect(leftClamped.dx, padding.left + 8);

      final rightMinLeft = screen.width - padding.right - 8 - floating.width;
      final rightClamped = musicPlayerClampOverlayOffset(
        offset: Offset(rightMinLeft + 40, 200),
        screen: screen,
        padding: padding,
        playerSize: floating,
        baselineBottom: baseline,
      );
      expect(rightClamped.dx, rightMinLeft);
    });
  });
}
