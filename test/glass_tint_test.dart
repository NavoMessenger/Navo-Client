import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_visual_policy.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:navo/theme/theme_pack.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('migration precedence, finite values and historical strengths', () {
    expect(decodeGlassTint(), 50);
    expect(decodeGlassTint(tint: 31, preset: 'immersive', strength: 45), 31);
    expect(decodeGlassTint(tint: double.nan, preset: 'standard'), 50);
    expect(decodeGlassTint(preset: 'powerSave'), 100);
    expect(decodeGlassTint(preset: 'standard'), 50);
    expect(decodeGlassTint(preset: 'immersive'), 0);
    for (final (strength, expected) in [
      (0, 100),
      (45, 100),
      (57.5, 75),
      (70, 50),
      (85, 25),
      (100, 0),
    ]) {
      expect(decodeGlassTint(strength: strength), expected);
    }
    expect(decodeGlassTint(quality: 'off'), 100);
    expect(decodeGlassTint(quality: 'low'), 100);
    expect(decodeGlassTint(quality: 'high'), 0);
    expect(decodeGlassTint(reduceTransparency: true), 100);
    expect(decodeGlassTint(tint: -3), 0);
    expect(decodeGlassTint(tint: 150), 100);
  });

  testWidgets('live value saves, restores and never modifies bubble strength', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'glassPreset.v2': 'immersive',
      'glassStrength': 83,
    });
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    expect(theme.glassTint, 0);
    theme.glassTint = 37;
    expect(theme.glassStyle.tint, 37);
    expect(theme.glassStrength, 83);
    await tester.pump(const Duration(milliseconds: 200));
    expect(prefs.getInt('glassTint.v1'), 37);
    theme.dispose();
    final restored = ThemeController(prefs);
    expect(restored.glassTint, 37);
    expect(restored.glassStrength, 83);
    restored.dispose();
  });

  testWidgets('continuous dragging checkpoints without waiting for a pause', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final theme = ThemeController(prefs);
    theme.glassTint = 10;
    await tester.pump(const Duration(milliseconds: 100));
    theme.glassTint = 20;
    await tester.pump(const Duration(milliseconds: 100));
    expect(prefs.getInt('glassTint.v1'), 20);
    theme.glassTint = 30;
    await tester.pump(const Duration(milliseconds: 100));
    expect(prefs.getInt('glassTint.v1'), 20);
    theme.flushGlassTint();
    expect(prefs.getInt('glassTint.v1'), 30);
    theme.dispose();
  });

  test(
    'every intermediate density is continuous without quality tier changes',
    () {
      for (final brightness in Brightness.values) {
        double last = -1;
        for (var value = 0; value <= 100; value++) {
          final style = GlassStyleSnapshot.forTint(value);
          final alpha = GlassVisualPolicy.fillAlpha(
            style,
            brightness,
            GlassSurfaceRole.control,
          );
          expect(alpha, greaterThan(last));
          expect(alpha, lessThanOrEqualTo(1));
          expect(style.quality, GlassStyleSnapshot.forTint(0).quality);
          expect(style.isReduced, isFalse);
          expect(
            GlassVisualPolicy.fillAlpha(
              style,
              brightness,
              GlassSurfaceRole.card,
            ),
            1,
          );
          expect(
            GlassVisualPolicy.fillAlpha(
              style,
              brightness,
              GlassSurfaceRole.overlay,
            ),
            alpha,
          );
          last = alpha;
        }
      }
    },
  );

  test(
    'v4 theme links preserve exact tint and export an old-client fallback',
    () {
      final pack = ThemePack.fromJson({'v': 4, 'glassTint': 37});
      expect(pack.glassTint, 37);
      expect(pack.toJson()['glassPreset'], 'standard');
      expect(ThemePack.tryParseLink(pack.toShareLink())!.glassTint, 37);
      expect(
        ThemePack.fromJson({'v': 3, 'glassPreset': 'immersive'}).glassTint,
        0,
      );
      expect(ThemePack.fromJson({'v': 2, 'glassStrength': 85}).glassTint, 25);
      expect(
        ThemePack.fromJson({'v': 1, 'glassQuality': 'off'}).glassTint,
        100,
      );
      expect(
        ThemePack.fromJson({
          'v': 4,
          'glassTint': 37,
          'glassPreset': 'immersive',
        }).glassTint,
        37,
      );
    },
  );
}
