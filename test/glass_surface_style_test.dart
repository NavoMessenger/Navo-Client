import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/app/memory_budget_controller.dart';
import 'package:navo/app/transition_coordinator.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('opaque list cards provide an unobscured local ink surface', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final theme = ThemeController(await SharedPreferences.getInstance());
    var taps = 0;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 320,
                child: glassCard(
                  padding: EdgeInsets.zero,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      ListTile(
                        title: const Text('Card action'),
                        tileColor: Colors.blue,
                        onTap: () => taps++,
                      ),
                      const ListTile(title: Text('Disabled action')),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Card action'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(taps, 1);
    expect(tester.takeException(), isNull);
    expect(find.byType(BackdropFilter), findsNothing);
    await tester.pumpWidget(const SizedBox());
    theme.dispose();
  });

  Future<ThemeController> themeController() async {
    SharedPreferences.setMockInitialValues({'glassStrength': 100});
    return ThemeController(await SharedPreferences.getInstance());
  }

  Widget host(
    ThemeController theme,
    Widget child, {
    Brightness brightness = Brightness.light,
    bool highContrast = false,
  }) {
    final colors = brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return ChangeNotifierProvider.value(
      value: theme,
      child: MaterialApp(
        theme: ThemeData(
          brightness: brightness,
          extensions: <ThemeExtension<dynamic>>[colors],
        ),
        home: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(highContrast: highContrast),
            child: child,
          ),
        ),
      ),
    );
  }

  testWidgets('glassSettingsFor uses light theme material without blur', (
    tester,
  ) async {
    final theme = await themeController();
    late glass.LiquidGlassSettings settings;

    await tester.pumpWidget(
      host(
        theme,
        Builder(
          builder: (context) {
            settings = glassSettingsFor(
              context,
              blur: GlassBlur.regular,
              factor: 1,
              enableBlur: true,
              material: GlassMaterial.regular,
              semantic: GlassSemantic.control,
            );
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(settings.blur, 0);
    expect(settings.glassColor.a, greaterThan(0));
    expect(settings.thickness, greaterThan(0));
  });

  testWidgets(
    'semantic resolver uses local material on chrome and opaque reading surfaces',
    (tester) async {
      final style = GlassStyleSnapshot.presetDefaults(GlassPreset.standard);
      expect(
        glassQualityForSemantic(style, GlassSemantic.navigation),
        glass.GlassQuality.standard,
      );
      expect(
        glassQualityForSemantic(style, GlassSemantic.list),
        glass.GlassQuality.minimal,
      );
      expect(
        glassQualityForSemantic(style, GlassSemantic.card),
        glass.GlassQuality.minimal,
      );
      expect(
        glassQualityForSurface(
          style,
          semantic: GlassSemantic.card,
          enableBlur: false,
        ),
        glass.GlassQuality.minimal,
      );
    },
  );

  testWidgets('reading overlay enforces a readable floor over caller alpha', (
    tester,
  ) async {
    final theme = await themeController();
    late glass.LiquidGlassSettings settings;
    await tester.pumpWidget(
      host(
        theme,
        Builder(
          builder: (context) {
            settings = glassSettingsFor(
              context,
              blur: GlassBlur.thin,
              factor: 1,
              enableBlur: true,
              semantic: GlassSemantic.overlay,
              fill: Colors.white.withValues(alpha: 0.1),
            );
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(settings.glassColor.a, closeTo(.95, .001));
    expect(settings.specularSharpness, glass.GlassSpecularSharpness.medium);
  });

  testWidgets('glassShapeFor returns a superellipse for symmetric radii', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        await themeController(),
        Builder(
          builder: (context) {
            final shape = glassShapeFor(
              BorderRadius.circular(20),
              context.colors,
            );
            expect(shape, isA<glass.LiquidRoundedSuperellipse>());
            return const SizedBox.shrink();
          },
        ),
      ),
    );
  });

  test(
    'glass shapes share thin static edges and stronger accessible outlines',
    () {
      final light =
          glassShapeFor(BorderRadius.circular(12), AppColors.light)
              as glass.LiquidRoundedSuperellipse;
      expect(light.side, BorderSide.none);

      final dark =
          glassShapeFor(
                BorderRadius.circular(12),
                AppColors.dark,
                brightness: Brightness.dark,
              )
              as glass.LiquidRoundedSuperellipse;
      expect(dark.side, BorderSide.none);

      final highContrastDark =
          glassShapeFor(
                BorderRadius.circular(12),
                AppColors.dark,
                brightness: Brightness.dark,
                highContrast: true,
              )
              as glass.LiquidRoundedSuperellipse;
      expect(highContrastDark.side, isNot(BorderSide.none));
    },
  );

  testWidgets('light and dark surfaces share the material quality policy', (
    tester,
  ) async {
    final theme = await themeController();
    addTearDown(theme.dispose);
    late glass.GlassQuality contextualQuality;
    await tester.pumpWidget(
      host(
        theme,
        Builder(
          builder: (context) {
            contextualQuality = glassQualityFor(
              context,
              glassStyleOf(context),
              semantic: GlassSemantic.control,
            );
            return const SizedBox.shrink();
          },
        ),
        brightness: Brightness.dark,
      ),
    );

    expect(contextualQuality, glass.GlassQuality.standard);
    expect(
      glassQualityForSurface(
        GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
        semantic: GlassSemantic.navigation,
        enableBlur: true,
        brightness: Brightness.dark,
      ),
      glass.GlassQuality.standard,
    );
  });

  testWidgets('dark separators remain subtle without becoming white frames', (
    tester,
  ) async {
    final theme = await themeController();
    addTearDown(theme.dispose);
    late Color border;
    await tester.pumpWidget(
      host(
        theme,
        Builder(
          builder: (context) {
            border = surfaceBorder(context);
            return const SizedBox.shrink();
          },
        ),
        brightness: Brightness.dark,
      ),
    );
    expect(
      border,
      AppColors.dark.divider.withValues(alpha: AppColors.dark.divider.a * .18),
    );
  });

  testWidgets('rimless navigation bar uses local tint', (tester) async {
    final theme = await themeController();
    await tester.pumpWidget(
      host(theme, glassBar(rimless: true, child: const Text('Messages'))),
    );
    final layer = tester.widget<glass.AdaptiveLiquidGlassLayer>(
      find.byType(glass.AdaptiveLiquidGlassLayer).first,
    );
    expect(layer.quality, glass.GlassQuality.minimal);
    expect(layer.settings?.blur, 0);
  });

  testWidgets('shared surface borders keep power save and mute rich presets', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'glassPreset.v2': 'powerSave'});
    final theme = ThemeController(await SharedPreferences.getInstance());
    addTearDown(theme.dispose);
    late Color border;
    await tester.pumpWidget(
      host(
        theme,
        Builder(
          builder: (context) {
            border = surfaceBorder(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(
      border,
      AppColors.light.divider.withValues(alpha: AppColors.light.divider.a * .8),
    );
    theme.glassPreset = GlassPreset.standard;
    await tester.pump();
    expect(
      border,
      AppColors.light.divider.withValues(alpha: AppColors.light.divider.a * .8),
    );
    theme.glassPreset = GlassPreset.immersive;
    await tester.pump();
    expect(
      border,
      AppColors.light.divider.withValues(alpha: AppColors.light.divider.a * .8),
    );
  });

  testWidgets('overlay keeps inline hue with a denser reading surface', (
    tester,
  ) async {
    final theme = await themeController();
    late glass.LiquidGlassSettings overlay;
    late glass.LiquidGlassSettings inline;

    await tester.pumpWidget(
      host(
        theme,
        Builder(
          builder: (context) {
            overlay = overlayGlassSettings(context);
            inline = glassSettingsFor(
              context,
              blur: GlassBlur.regular,
              factor: 1,
              enableBlur: true,
              material: GlassMaterial.regular,
              semantic: GlassSemantic.control,
            );
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(
      overlay.glassColor.withValues(alpha: 1),
      inline.glassColor.withValues(alpha: 1),
    );
    expect(overlay.glassColor.a, greaterThan(inline.glassColor.a));
  });

  testWidgets('light opaque page surface is grounded without transparency', (
    tester,
  ) async {
    final theme = await themeController();
    late Color surface;
    await tester.pumpWidget(
      host(
        theme,
        Builder(
          builder: (context) {
            surface = opaqueSurfaceColor(context);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(surface.a, 1);
    // Keep the daytime canvas visibly below the near-white stock background.
    expect(surface.r * 255, lessThan(245));
    expect(surface.g * 255, lessThan(245));
  });

  testWidgets('navigation transitions do not change glass settings', (
    tester,
  ) async {
    final theme = await themeController();
    late glass.LiquidGlassSettings before;
    late glass.LiquidGlassSettings during;

    await tester.pumpWidget(
      host(
        theme,
        Builder(
          builder: (context) {
            before = glassSettingsFor(
              context,
              blur: GlassBlur.regular,
              factor: 1,
              enableBlur: true,
              showShadow: true,
            );
            final token = TransitionCoordinator.shared.begin(
              TransitionKind.page,
            );
            during = glassSettingsFor(
              context,
              blur: GlassBlur.regular,
              factor: 1,
              enableBlur: true,
              showShadow: true,
            );
            TransitionCoordinator.shared.end(token);
            return const SizedBox.shrink();
          },
        ),
      ),
    );

    expect(during.blur, before.blur);
    expect(during.lightIntensity, before.lightIntensity);
    expect(during.ambientStrength, before.ambientStrength);
    expect(during.shadowElevation, before.shadowElevation);
  });

  test('memory pressure never changes the selected appearance', () async {
    SharedPreferences.setMockInitialValues({'glassPreset.v2': 'immersive'});
    final theme = ThemeController(await SharedPreferences.getInstance());
    final selected = theme.glassStyle;
    final budget = MemoryBudgetController.shared;
    addTearDown(budget.restoreForegroundBudget);

    budget.didHaveMemoryPressure();
    expect(budget.compact, isTrue);
    expect(theme.glassStyle, selected);

    budget.enterBackground();
    expect(theme.glassStyle, selected);

    budget.restoreForegroundBudget();
    expect(theme.glassStyle, selected);
  });

  test('ThemeController discards retired advanced glass values', () async {
    SharedPreferences.setMockInitialValues({
      'glassPreset.v2': 'standard',
      'glassOpacity.v2': 0.8,
      'glassBlurScale.v2': '1.2',
    });
    final prefs = await SharedPreferences.getInstance();
    final controller = ThemeController(prefs);
    expect(controller.glassPreset, GlassPreset.standard);
    await Future<void>.delayed(Duration.zero);
    expect(prefs.containsKey('glassOpacity.v2'), isFalse);
    expect(prefs.containsKey('glassBlurScale.v2'), isFalse);
    expect(
      controller.glassStyle,
      GlassStyleSnapshot.presetDefaults(GlassPreset.standard),
    );
  });

  test(
    'new installations use the same standard glass preset on all platforms',
    () async {
      final originalPlatform = debugDefaultTargetPlatformOverride;
      addTearDown(() => debugDefaultTargetPlatformOverride = originalPlatform);

      for (final platform in TargetPlatform.values) {
        debugDefaultTargetPlatformOverride = platform;
        SharedPreferences.setMockInitialValues({});
        final controller = ThemeController(
          await SharedPreferences.getInstance(),
        );
        expect(controller.glassPreset, GlassPreset.standard);
      }
    },
  );

  test('removes every retired advanced preference', () async {
    SharedPreferences.setMockInitialValues({
      'glassPreset.v2': 'standard',
      'glassAdvanced.v2': true,
      'glassGlow.v2': 1.0,
    });
    final prefs = await SharedPreferences.getInstance();
    final controller = ThemeController(prefs);

    await Future<void>.delayed(Duration.zero);
    expect(controller.glassStyle.shadowElevation, .20);
    expect(prefs.containsKey('glassAdvanced.v2'), isFalse);
    expect(prefs.containsKey('glassGlow.v2'), isFalse);
  });

  test(
    'continuous tint changes density without changing quality or geometry',
    () {
      final clear = GlassStyleSnapshot.forTint(0);
      final middle = GlassStyleSnapshot.forTint(50);
      final frosted = GlassStyleSnapshot.forTint(100);
      expect(clear.blurScale, lessThan(middle.blurScale));
      expect(middle.blurScale, lessThan(frosted.blurScale));
      expect(clear.quality, frosted.quality);
      expect(clear.shadowElevation, frosted.shadowElevation);
      expect(clear.surfaceOpacityScale, frosted.surfaceOpacityScale);
    },
  );
}
