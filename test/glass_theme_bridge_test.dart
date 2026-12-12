import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_performance_controller.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_theme_bridge.dart';

void main() {
  test('glass theme bridge uses the selected preset quality', () {
    final theme = buildGlassThemeData(
      GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
    );

    expect(theme.light.quality, GlassQuality.standard);
    expect(theme.dark.quality, GlassQuality.standard);
    expect(theme.light.settings?.glassColor?.a, closeTo(.9412, 0.0001));
    expect(theme.dark.settings?.glassColor?.a, closeTo(.9412, 0.0001));
    expect(theme.dark.glowColors?.primary, Colors.transparent);
    expect(theme.dark.glowColors?.glowOpacity, 0);
    expect(theme.light.borderRadius, AppRadius.card);
    expect(theme.dark.borderRadius, AppRadius.card);
  });

  test('desktop root keeps light lighting and stabilizes dark edges', () {
    final originalPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = originalPlatform);
    final theme = buildGlassThemeData(
      GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
    );

    expect(theme.light.settings?.lightIntensity, 0);
    expect(theme.dark.settings?.lightIntensity, 0);
    expect(theme.dark.settings?.fresnelStrength, 0);
    expect(theme.dark.settings?.lensModel, GlassLensModel.paraxial);
    expect(theme.dark.settings?.rimLight, greaterThan(1));
    expect(
      theme.dark.settings?.specularSharpness,
      GlassSpecularSharpness.medium,
    );
  });

  test('the same tint has distinct optics and interactions in each mode', () {
    final base = GlassStyleSnapshot.forTint(43);
    final auto = buildGlassThemeData(base);
    final effects = buildGlassThemeData(
      base.copyWith(mode: GlassPerformanceMode.effects),
    );
    final simplified = buildGlassThemeData(
      base.copyWith(mode: GlassPerformanceMode.powerSave),
    );
    for (final dark in [false, true]) {
      final regular = dark ? auto.dark : auto.light;
      final enhanced = dark ? effects.dark : effects.light;
      final flat = dark ? simplified.dark : simplified.light;
      expect(flat.quality, GlassQuality.minimal);
      expect(regular.quality, GlassQuality.standard);
      expect(enhanced.quality, GlassQuality.standard);
      expect(flat.settings!.rimLight, 0);
      expect(
        enhanced.settings!.rimLight,
        greaterThan(regular.settings!.rimLight!),
      );
      expect(
        enhanced.settings!.fresnelStrength,
        greaterThan(regular.settings!.fresnelStrength!),
      );
      expect(
        flat.settings!.glassColor!.a,
        greaterThan(regular.settings!.glassColor!.a),
      );
    }
    expect(simplified.interaction.stretch, 0);
    expect(effects.interaction.stretch, greaterThan(auto.interaction.stretch!));
  });

  test('every preset is passed to both brightness variants unchanged', () {
    for (final preset in GlassPreset.values) {
      final style = GlassStyleSnapshot.presetDefaults(preset);
      final theme = buildGlassThemeData(style);
      expect(theme.light.quality, GlassQuality.standard);
      expect(theme.dark.quality, GlassQuality.standard);
    }
  });
  test(
    'reduce motion disables interaction deformation without changing material',
    () {
      final style = GlassStyleSnapshot.forTint(37);
      final regular = buildGlassThemeData(style);
      final reduced = buildGlassThemeData(style, reduceMotion: true);
      expect(reduced.interaction.stretch, 0);
      expect(reduced.interaction.interactionScale, 1);
      expect(
        reduced.light.settings?.glassColor,
        regular.light.settings?.glassColor,
      );
      expect(reduced.dark.settings?.blur, regular.dark.settings?.blur);
    },
  );
}
