import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/app_theme.dart';

/// WCAG relative luminance (sRGB → linear).
double _luminance(Color c) {
  double f(double v) {
    final s = v / 255;
    return s <= 0.04045 ? s / 12.92 : math.pow((s + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * f(c.r * 255) +
      0.7152 * f(c.g * 255) +
      0.0722 * f(c.b * 255);
}

double _contrast(Color a, Color b) {
  final la = _luminance(a);
  final lb = _luminance(b);
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

/// Surface over the palette background (alpha-composited), so translucent
/// glass cards are measured at their effective color.
Color _effective(Color surface, Color background) {
  final a = surface.a;
  return Color.lerp(background, surface, a)!;
}

void main() {
  group('theme text contrast', () {
    final palettes = {
      'light': AppColors.light,
      'dark': AppColors.dark,
    };

    for (final entry in palettes.entries) {
      final name = entry.key;
      final c = entry.value;
      final surfaces = {
        'background': c.background,
        'card': _effective(c.card, c.background),
        'groupedBackground': _effective(
          c.groupedBackground,
          c.background,
        ),
        'inputBarBackground': _effective(
          c.inputBarBackground,
          c.background,
        ),
      };

      test('$name textPrimary ≥ 7:1 on all surfaces', () {
        for (final s in surfaces.entries) {
          expect(
            _contrast(c.textPrimary, s.value),
            greaterThanOrEqualTo(7.0),
            reason: 'textPrimary on ${s.key}',
          );
        }
      });

      test('$name textSecondary ≥ 4.5:1 on all surfaces', () {
        for (final s in surfaces.entries) {
          expect(
            _contrast(c.textSecondary, s.value),
            greaterThanOrEqualTo(4.5),
            reason: 'textSecondary on ${s.key}',
          );
        }
      });

      test('$name textTertiary ≥ 4.0:1 on all surfaces', () {
        for (final s in surfaces.entries) {
          expect(
            _contrast(c.textTertiary, s.value),
            greaterThanOrEqualTo(4.0),
            reason: 'textTertiary on ${s.key}',
          );
        }
      });

      test('$name gray hierarchy is preserved', () {
        final primary = _luminance(c.textPrimary);
        final secondary = _luminance(c.textSecondary);
        final tertiary = _luminance(c.textTertiary);
        // 浅色模式：primary 深、secondary 更深、tertiary 更浅……
        if (name == 'light') {
          expect(primary, lessThan(secondary));
          expect(secondary, lessThan(tertiary));
        } else {
          expect(primary, greaterThan(secondary));
          expect(secondary, greaterThan(tertiary));
        }
      });
    }
  });
}
