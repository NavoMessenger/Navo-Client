import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/app_theme.dart';

void main() {
  const palette = <Color>[
    Color(0xFF007AFF),
    Color(0xFF2DC100),
    Color(0xFF00C4B3),
    Color(0xFF4A6CF7),
    Color(0xFF8E7BFF),
    Color(0xFFFF5E7D),
    Color(0xFFFA5151),
    Color(0xFFFF9500),
    Color(0xFFFFCC00),
    Color(0xFF9ACD32),
    Color(0xFF00A884),
    Color(0xFF32ADE6),
    Color(0xFF5E5CE6),
    Color(0xFFAF52DE),
    Color(0xFFFF2D55),
    Color(0xFF8E8E93),
  ];

  test('all selectable brand colors keep readable accent content', () {
    final original = AppTheme.brand;
    addTearDown(() => AppTheme.applyBrand(original));

    for (final color in palette) {
      AppTheme.applyBrand(color);
      expect(AppTheme.brand, color);
      expect(
        contrastRatio(AppTheme.brandForeground, color),
        greaterThanOrEqualTo(4.5),
        reason: 'brand foreground failed for ${color.toARGB32()}',
      );
      expect(
        contrastRatio(AppTheme.brandGradientForeground, color),
        greaterThanOrEqualTo(4.5),
        reason: 'gradient foreground failed for ${color.toARGB32()}',
      );
    }
  });

  test('outgoing palettes soften every brand and meet contrast budgets', () {
    for (final brand in [
      ...palette,
      Colors.black,
      Colors.white,
      const Color(0xFF777777),
    ]) {
      for (final brightness in Brightness.values) {
        final outgoing = OutgoingBubblePalette.derive(brand, brightness);
        final hsl = HSLColor.fromColor(outgoing.fill);
        final light = brightness == Brightness.light;
        expect(outgoing.fill.a, 1);
        expect(
          hsl.lightness,
          inInclusiveRange(light ? 0.839 : 0.339, light ? 0.922 : 0.481),
          reason: '${brand.toARGB32()} $brightness lightness',
        );
        expect(
          hsl.saturation,
          lessThanOrEqualTo((light ? 0.72 : 0.78) + 0.002),
          reason: '${brand.toARGB32()} $brightness saturation',
        );
        expect(
          contrastRatio(outgoing.primary, outgoing.fill),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(outgoing.secondary, outgoing.fill),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(outgoing.link, outgoing.fill),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          contrastRatio(outgoing.border, outgoing.fill),
          greaterThanOrEqualTo(3),
        );
        expect(
          contrastRatio(outgoing.status, outgoing.fill),
          greaterThanOrEqualTo(3),
        );

        for (final underlay in const [Colors.black, Colors.white]) {
          final surface = compositeSurfaceColor(outgoing.glassFill, underlay);
          expect(
            contrastRatio(outgoing.primary, surface),
            greaterThanOrEqualTo(4.5),
            reason: '${brand.toARGB32()} $brightness glass on $underlay',
          );
        }
        expect(outgoing.glassFill.a, inInclusiveRange(light ? 0.88 : 0.90, 1));
      }
    }
  });

  test('outgoing palettes do not mutate the selected accent', () {
    final original = AppTheme.brand;
    addTearDown(() => AppTheme.applyBrand(original));
    const brand = Color(0xFF4A6CF7);
    AppTheme.applyBrand(brand);
    final outgoing = OutgoingBubblePalette.derive(brand, Brightness.light);
    expect(AppTheme.brand, brand);
    expect(outgoing.fill, isNot(brand));
    expect(
      HSLColor.fromColor(outgoing.fill).lightness,
      greaterThan(HSLColor.fromColor(brand).lightness),
    );
  });

  test('light brand colors switch to a dark foreground', () {
    for (final color in const [
      Color(0xFFFFCC00),
      Color(0xFF9ACD32),
      Color(0xFF32ADE6),
      Color(0xFF8E7BFF),
    ]) {
      expect(readableForeground(color), Colors.black);
    }
  });

  test('translucent surfaces resolve against their real underlay', () {
    const tint = Color(0x73FFCC00);
    const underlay = Color(0xFFF2F2F7);
    final surface = compositeSurfaceColor(tint, underlay);
    final foreground = readableForeground(surface);
    expect(surface.a, 1);
    expect(contrastRatio(foreground, surface), greaterThanOrEqualTo(4.5));
  });

  test('gradient foreground is valid at every selectable stop', () {
    for (final first in palette) {
      final foreground = readableForegroundForGradient([first, first]);
      expect(contrastRatio(foreground, first), greaterThanOrEqualTo(4.5));
    }
  });
}
