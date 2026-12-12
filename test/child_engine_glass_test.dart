import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/theme/child_engine_glass.dart';
import 'package:navo/theme/adaptive_glass.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_surface_style.dart';

void main() {
  testWidgets('desktop child engines own adaptive glass infrastructure', (
    tester,
  ) async {
    await tester.pumpWidget(
      wrapChildEngineGlass(const MaterialApp(home: Text('child engine'))),
    );

    expect(find.byType(NavoAdaptiveGlass), findsOneWidget);
    expect(find.byType(glass.GlassAdaptiveScope), findsNothing);
    expect(find.byType(glass.GlassTheme), findsOneWidget);
    expect(find.text('child engine'), findsOneWidget);
  });

  testWidgets('open child updates its preset without replacing content', (
    tester,
  ) async {
    final preset = ValueNotifier(50);
    addTearDown(preset.dispose);
    await tester.pumpWidget(
      wrapChildEngineGlass(
        MaterialApp(
          home: Builder(
            builder: (context) => Text('${glassStyleOf(context).tint}'),
          ),
        ),
        liveTint: preset,
      ),
    );
    expect(find.text('50'), findsOneWidget);
    preset.value = 23;
    await tester.pump();
    expect(find.text('23'), findsOneWidget);
    preset.value = 100;
    await tester.pump();
    expect(find.text('100'), findsOneWidget);
  });

  for (final preset in GlassPreset.values) {
    testWidgets('child engine inherits ${preset.name} without a provider', (
      tester,
    ) async {
      await tester.pumpWidget(
        wrapChildEngineGlass(
          MaterialApp(
            home: Builder(
              builder: (context) {
                expect(glassStyleOf(context).tint, glassTintFromPreset(preset));
                expect(
                  glassStyleOf(context).quality,
                  GlassPerformanceScope.maybeOf(context)!.quality,
                );
                return const Text('child');
              },
            ),
          ),
          preset: preset.name,
        ),
      );
    });
  }
}
