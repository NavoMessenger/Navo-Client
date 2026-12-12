import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// Visual size is independent of the accessible pointer/keyboard target.
abstract final class NavoControlMetrics {
  static const target = 44.0;
  static const visual = 36.0;
  static const iconButtonGap = target - visual;
  static const icon = 18.0;
  static const bar = 48.0;

  static bool mediaNeedsScroll(
    Size available, {
    required bool picker,
    required bool thumbnails,
    required bool keyboard,
    required TextScaler textScaler,
  }) {
    if (keyboard) return true;
    if (available.width < 600) return available.height < (picker ? 760 : 620);
    final scaledExtra = (textScaler.scale(16) - 16).clamp(0, 120) * 4;
    return available.height <
        380 + (picker ? 280 : 0) + (thumbnails ? 72 : 0) + scaledExtra;
  }
}

abstract final class NavoControlPalette {
  // Even over pure white, the dimming pad gives white glyphs AA contrast.
  static const mediaBacker = Color(0xB3000000);
  static Color get mediaWorstCase =>
      Color.alphaBlend(mediaBacker, Colors.white);
  static Color mediaForeground(Color? preferred) =>
      readableForeground(mediaWorstCase, preferred: preferred ?? Colors.white);
  static Color brandActionFill(Color brand) =>
      readableAccent(brand, Colors.white);
}
