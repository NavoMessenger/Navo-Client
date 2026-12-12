import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/app/app_chrome_layout.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/theme/glass_motion_coordinator.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:navo/theme/glass_visual_policy.dart';
import 'package:navo/theme/theme_controller.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('only the refractive renderer requires an icon backer', () {
    expect(
      GlassVisualPolicy.usesRefraction(glass.GlassQuality.premium),
      isTrue,
    );
    expect(
      GlassVisualPolicy.usesRefraction(glass.GlassQuality.standard),
      isFalse,
    );
    expect(
      GlassVisualPolicy.usesRefraction(glass.GlassQuality.minimal),
      isFalse,
    );
  });
  testWidgets('immersive controls preserve painted size and hit area', (
    tester,
  ) async {
    const surfaceKey = ValueKey('immersive-control-surface');
    for (final brightness in Brightness.values) {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          home: Scaffold(
            body: Center(
              child: SizedBox.square(
                dimension: 80,
                child: RepaintBoundary(
                  key: surfaceKey,
                  child: GlassMotionFocus(
                    enabled: true,
                    borderRadius: BorderRadius.circular(40),
                    child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: () => taps++,
                      child: const ColoredBox(color: Colors.blue),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      final rect = tester.getRect(find.byType(GlassMotionFocus));
      await tester.tapAt(Offset(rect.left + 1, rect.center.dy));
      expect(taps, 1);
      await tester.pump();
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(surfaceKey),
      );
      final alpha = await tester.runAsync(() async {
        final image = await boundary.toImage();
        final bytes = await image.toByteData();
        final result = bytes?.getUint8(((40 * 80) + 1) * 4 + 3);
        image.dispose();
        return result;
      });
      // One pixel inside the horizontal edge must still contain the body.
      // The former 3 px clip made this sample fully transparent.
      expect(alpha, isNotNull);
      expect(alpha, greaterThan(0));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });

  test('navigation has one owner and overlay restores most recent focus', () {
    final arbiter = GlassLightArbiter();
    final first = arbiter.acquireNavigation();
    final second = arbiter.acquireNavigation();
    expect(arbiter.owns(first), isTrue);
    arbiter.focus(second);
    expect(arbiter.owns(first), isFalse);
    final overlay = arbiter.acquireOverlay();
    arbiter.focus(first);
    expect(arbiter.owns(overlay), isTrue);
    arbiter.release(overlay);
    expect(arbiter.owns(first), isTrue);
    arbiter.release(first);
    expect(arbiter.owns(second), isTrue);
    arbiter.release(second);
    arbiter.dispose();
  });

  test('static material remains distinct independently of GPU quality', () {
    for (final brightness in Brightness.values) {
      final alphas = GlassPreset.values
          .map(
            (preset) => GlassVisualPolicy.fillAlpha(
              preset,
              brightness,
              GlassSurfaceRole.control,
            ),
          )
          .toList();
      expect(alphas[0], greaterThan(alphas[1]));
      expect(alphas[1], greaterThan(alphas[2]));
      for (final preset in GlassPreset.values) {
        expect(
          GlassVisualPolicy.fillAlpha(
            preset,
            brightness,
            GlassSurfaceRole.list,
          ),
          1,
        );
      }
    }
  });
  test(
    'top overlay wins, interrupted/out-of-order closes restore the correct owner',
    () {
      final arbiter = GlassLightArbiter();
      expect(arbiter.owns(null), isTrue);
      final sheet = arbiter.acquireOverlay();
      final dialog = arbiter.acquireOverlay();
      expect(arbiter.owns(null), isFalse);
      expect(arbiter.owns(sheet), isFalse);
      expect(arbiter.owns(dialog), isTrue);
      arbiter.release(sheet);
      expect(arbiter.owns(dialog), isTrue);
      arbiter.release(dialog);
      arbiter.release(dialog);
      expect(arbiter.owns(null), isTrue);
      arbiter.dispose();
    },
  );
  testWidgets('migrated frosted controls remain glass and actionable', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'glassPreset.v2': 'powerSave'});
    final theme = ThemeController(await SharedPreferences.getInstance());
    expect(theme.glassPreset, GlassPreset.powerSave);
    var taps = 0;
    await tester.pumpWidget(
      ChangeNotifierProvider.value(
        value: theme,
        child: MaterialApp(
          home: Scaffold(
            body: glassControlGroup(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  NavoGlassButton(label: 'Action', onPressed: () => taps++),
                  glassCard(child: const Text('Reading content')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.byType(glass.GlassContainer), findsNothing);
    expect(find.byType(glass.GlassButton), findsOneWidget);

    await tester.tap(find.text('Action'));
    expect(taps, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    theme.dispose();
  });

  test('chrome uses local materials; reading surfaces stay opaque', () {
    final style = GlassStyleSnapshot.presetDefaults(GlassPreset.immersive);
    for (final role in GlassSurfaceRole.values) {
      expect(
        GlassVisualPolicy.quality(style, role, isolatedNavigation: true) ==
            glass.GlassQuality.standard,
        !GlassVisualPolicy.opaque(style, role),
      );
    }
    for (final preset in GlassPreset.values) {
      final snapshot = GlassStyleSnapshot.presetDefaults(preset);
      expect(GlassVisualPolicy.opaque(snapshot, GlassSurfaceRole.list), isTrue);
      expect(
        GlassVisualPolicy.opaque(snapshot, GlassSurfaceRole.media),
        isTrue,
      );
    }
  });

  test('quality follows local material and accessibility policy', () {
    final style = GlassStyleSnapshot.presetDefaults(GlassPreset.immersive);
    for (final role in GlassSurfaceRole.values) {
      expect(
        GlassVisualPolicy.quality(
          style.copyWith(quality: glass.GlassQuality.minimal),
          role,
        ),
        glass.GlassQuality.minimal,
      );
      expect(
        GlassVisualPolicy.quality(style, role, highContrast: true),
        glass.GlassQuality.minimal,
      );
    }
    expect(
      GlassVisualPolicy.quality(
        style,
        GlassSurfaceRole.navigation,
        isolatedNavigation: true,
      ),
      glass.GlassQuality.standard,
    );
    expect(
      GlassVisualPolicy.opacity(GlassPreset.standard, Brightness.light),
      greaterThan(
        GlassVisualPolicy.opacity(GlassPreset.immersive, Brightness.light),
      ),
    );
  });

  test('responsive breakpoints leave a readable detail pane', () {
    expect(const AppChromeLayout(839).split, isFalse);
    expect(const AppChromeLayout(1400).split, isTrue);
    expect(const AppChromeLayout(1279).supportsInspector, isFalse);
    expect(const AppChromeLayout(1280).supportsInspector, isTrue);
    expect(
      const AppChromeLayout(
        840,
        safeInsets: EdgeInsets.symmetric(horizontal: 24),
      ).supportsInspector,
      isFalse,
    );
    expect(const AppChromeLayout(840).sidebarWidth(800), 322);
  });
}
