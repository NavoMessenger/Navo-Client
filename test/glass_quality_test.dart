import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AppGlassBlur', () {
    testWidgets('high uses mobile sigma by default in tests', (tester) async {
      late double thin;
      late double regular;
      late double thick;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              thin = AppGlassBlur.thin(context);
              regular = AppGlassBlur.regular(context);
              thick = AppGlassBlur.thick(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      // Tests run as Android by default in Flutter test binding.
      expect(thin, 10.0);
      expect(regular, 18.0);
      expect(thick, 28.0);
    });

    testWidgets('factor 0.45 scales mobile platform base', (tester) async {
      late double thin;
      late double regular;
      late double thick;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              thin = AppGlassBlur.thin(context, 0.45);
              regular = AppGlassBlur.regular(context, 0.45);
              thick = AppGlassBlur.thick(context, 0.45);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(thin, closeTo(10.0 * 0.45, 0.001));
      expect(regular, closeTo(18.0 * 0.45, 0.001));
      expect(thick, closeTo(28.0 * 0.45, 0.001));
    });

    testWidgets('factor 0.45 keeps desktop boost', (tester) async {
      late double thin;
      late double regular;
      late double thick;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.macOS),
          home: Builder(
            builder: (context) {
              thin = AppGlassBlur.thin(context, 0.45);
              regular = AppGlassBlur.regular(context, 0.45);
              thick = AppGlassBlur.thick(context, 0.45);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(thin, closeTo(14.0 * 0.45, 0.001));
      expect(regular, closeTo(24.0 * 0.45, 0.001));
      expect(thick, closeTo(36.0 * 0.45, 0.001));
    });

    testWidgets('factor 1.0 uses elevated desktop sigma', (tester) async {
      late double thin;
      late double regular;
      late double thick;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(platform: TargetPlatform.macOS),
          home: Builder(
            builder: (context) {
              thin = AppGlassBlur.thin(context, 1.0);
              regular = AppGlassBlur.regular(context, 1.0);
              thick = AppGlassBlur.thick(context, 1.0);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(thin, 14.0);
      expect(regular, 24.0);
      expect(thick, 36.0);
    });

    testWidgets('factor 0 returns zero sigma', (tester) async {
      late double thick;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              thick = AppGlassBlur.thick(context, 0);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      expect(thick, 0.0);
    });
  });

  group('ThemeController glassStrength', () {
    test('migrates reduceTransparency true to power-save', () async {
      SharedPreferences.setMockInitialValues({'reduceTransparency': true});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      expect(theme.glassStrength, 0);
      expect(theme.glassStrengthFactor, 0);
      expect(theme.glassPreset, GlassPreset.powerSave);
    });

    test('defaults to standard when unset', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      expect(theme.glassStrength, 70);
      expect(theme.glassStrengthFactor, 0.7);
      expect(theme.glassPreset, GlassPreset.standard);
    });

    test('migrates legacy glassQuality strings', () async {
      SharedPreferences.setMockInitialValues({'glassQuality': 'off'});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      expect(theme.glassStrength, 0);
      expect(theme.glassPreset, GlassPreset.powerSave);

      SharedPreferences.setMockInitialValues({'glassQuality': 'low'});
      final prefsLow = await SharedPreferences.getInstance();
      final themeLow = ThemeController(prefsLow);
      expect(themeLow.glassStrength, 45);
      expect(themeLow.glassPreset, GlassPreset.powerSave);

      SharedPreferences.setMockInitialValues({'glassQuality': 'high'});
      final prefsHigh = await SharedPreferences.getInstance();
      final themeHigh = ThemeController(prefsHigh);
      expect(themeHigh.glassStrength, 100);
      expect(themeHigh.glassPreset, GlassPreset.immersive);
    });

    test(
      'legacy preset imports only affect tint, preserving bubble strength',
      () async {
        SharedPreferences.setMockInitialValues({'glassStrength': 70});
        final prefs = await SharedPreferences.getInstance();
        final theme = ThemeController(prefs);
        theme.glassPreset = GlassPreset.powerSave;
        expect(theme.glassTint, 100);
        expect(theme.glassStrength, 70);
        expect(prefs.getInt('glassTint.v1'), 100);
        expect(prefs.getInt('glassStrength'), 70);
        theme.dispose();
      },
    );

    test('removes the retired adaptive quality result', () async {
      SharedPreferences.setMockInitialValues({
        'glassPreset.v2': 'immersive',
        'glass.adaptive.quality.v1': 'minimal',
      });
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);
      await Future<void>.delayed(Duration.zero);

      expect(theme.glassPreset, GlassPreset.immersive);
      expect(theme.glassStyle.quality.name, 'premium');
      expect(prefs.containsKey('glass.adaptive.quality.v1'), isFalse);
    });
  });

  group('Modern appearance defaults', () {
    test('keeps premium identity decoration opt-in', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);

      expect(theme.showPremiumNameColors, isFalse);
      expect(theme.showPremiumEmojiStatus, isFalse);
      expect(theme.showChatPremiumNameColors, isFalse);
      expect(theme.showChatPremiumEmojiStatus, isFalse);
    });

    test('preserves existing premium appearance preferences', () async {
      SharedPreferences.setMockInitialValues({
        'showPremiumNameColors': true,
        'showPremiumEmojiStatus': true,
        'showChatPremiumNameColors': true,
        'showChatPremiumEmojiStatus': true,
      });
      final prefs = await SharedPreferences.getInstance();
      final theme = ThemeController(prefs);

      expect(theme.showPremiumNameColors, isTrue);
      expect(theme.showPremiumEmojiStatus, isTrue);
      expect(theme.showChatPremiumNameColors, isTrue);
      expect(theme.showChatPremiumEmojiStatus, isTrue);
    });
  });

  test('AppMetric.sheetMaxHeightFraction caps detail sheets at 78%', () {
    expect(AppMetric.sheetMaxHeightFraction, 0.78);
    expect(AppMetric.sheetMaxHeightFraction, greaterThan(0.7));
    expect(AppMetric.sheetMaxHeightFraction, lessThanOrEqualTo(0.8));
  });
}
