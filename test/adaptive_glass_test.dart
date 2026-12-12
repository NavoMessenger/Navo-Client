import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/theme/adaptive_glass.dart';
import 'package:navo/theme/child_engine_glass.dart';
import 'package:navo/theme/glass_performance_controller.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:navo/theme/glass_visual_policy.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'l10n_completeness_test.dart' show localeTables;

void main() {
  test(
    'effective quality and frost never replace the saved material density',
    () {
      for (final tint in [0, 50, 100]) {
        final preferred = GlassStyleSnapshot.forTint(tint);
        const scope = GlassPerformanceScope(
          quality: glass.GlassQuality.premium,
          frostEnabled: false,
          mode: GlassPerformanceMode.auto,
          child: SizedBox(),
        );
        final effective = scope.resolve(preferred);
        expect(effective.tint, preferred.tint);
        expect(effective.saturation, preferred.saturation);
        expect(effective.refractiveIndex, preferred.refractiveIndex);
        expect(effective.quality, glass.GlassQuality.premium);
        expect(
          GlassVisualPolicy.material(
            effective,
            Brightness.light,
            GlassSurfaceRole.control,
          ).frost,
          0,
        );
        expect(preferred.frostEnabled, true);
        const lower = GlassPerformanceScope(
          quality: glass.GlassQuality.standard,
          frostEnabled: false,
          mode: GlassPerformanceMode.auto,
          child: SizedBox(),
        );
        expect(lower.resolve(effective).quality, glass.GlassQuality.standard);
        expect(lower.resolve(GlassStyleSnapshot.reduced(tint)).isReduced, true);
      }
    },
  );
  test(
    'unknown or legacy mode falls back to automatic, independently of tint migration',
    () async {
      SharedPreferences.setMockInitialValues({
        'glassTint.v1': 27,
        'glassPerformanceMode.v1': 42,
      });
      final theme = ThemeController(await SharedPreferences.getInstance());
      expect(theme.glassPerformanceMode, GlassPerformanceMode.auto);
      expect(theme.glassTint, 27);
      theme.dispose();
    },
  );
  testWidgets(
    'an open child window receives mode updates without replacing content',
    (tester) async {
      final mode = ValueNotifier(GlassPerformanceMode.auto);
      final text = TextEditingController(text: 'retained');
      addTearDown(mode.dispose);
      addTearDown(text.dispose);
      await tester.pumpWidget(
        wrapChildEngineGlass(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: Column(
                  children: [
                    Text(GlassPerformanceScope.maybeOf(context)!.mode.name),
                    Text('${glassStyleOf(context).tint}'),
                    TextField(controller: text),
                  ],
                ),
              ),
            ),
          ),
          tint: 71,
          livePerformanceMode: mode,
          windowRole: 'media',
        ),
      );
      await tester.pumpAndSettle();
      final editor = tester.state(find.byType(EditableText));
      mode.value = GlassPerformanceMode.powerSave;
      await tester.pumpAndSettle();
      expect(find.text('powerSave'), findsOneWidget);
      expect(find.text('71'), findsOneWidget);
      expect(text.text, 'retained');
      expect(tester.state(find.byType(EditableText)), same(editor));
      mode.value = GlassPerformanceMode.effects;
      await tester.pumpAndSettle();
      expect(find.text('effects'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
  test('performance controls have translations in every supported locale', () {
    for (final locale in localeTables.values) {
      for (final key in [
        'appearanceGlassPerformance',
        'appearanceGlassPerformanceHelp',
        'appearancePerformanceSection',
        'appearanceGlassPerformance_autoDescription',
        'appearanceGlassPerformance_effectsDescription',
        'appearanceGlassPerformance_powerSaveDescription',
        'appearanceGlassPerformance_auto',
        'appearanceGlassPerformance_effects',
        'appearanceGlassPerformance_powerSave',
      ]) {
        expect(locale[key], isNotNull);
        expect(locale[key], isNotEmpty);
      }
    }
  });
}
