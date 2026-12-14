import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/child_engine_glass.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_surface_style.dart';
import 'package:navo/theme/glass_theme_bridge.dart';
import 'package:navo/theme/glass_visual_policy.dart';

void main() {
  test('default material is neutral and restrained without density steps', () {
    double alpha = -1;
    for (var tint = 0; tint <= 100; tint++) {
      final style = GlassStyleSnapshot.forTint(tint);
      final nextAlpha = GlassVisualPolicy.opacity(style, Brightness.light);
      final nextBlur = GlassVisualPolicy.blur(style, GlassSurfaceRole.control);
      expect(nextAlpha, greaterThan(alpha));
      expect(nextBlur, 0);
      expect(style.chromaticAberration, 0);
      alpha = nextAlpha;
    }
    final regular = GlassStyleSnapshot.forTint(50);
    expect(
      GlassVisualPolicy.opacity(regular, Brightness.light),
      closeTo(.9412, .0001),
    );
    expect(
      GlassVisualPolicy.blur(regular, GlassSurfaceRole.control),
      lessThanOrEqualTo(10),
    );
    expect(regular.refractiveIndex, greaterThanOrEqualTo(1.2));
    expect(regular.lightIntensity, lessThan(.15));
  });
  testWidgets('root and explicit controls use one continuous optical recipe', (
    tester,
  ) async {
    for (final brightness in Brightness.values) {
      double lastAlpha = -1;
      for (final tint in [0, 25, 50, 75, 100]) {
        final style = GlassStyleSnapshot.forTint(tint);
        final theme = buildGlassThemeData(style);
        final root = (brightness == Brightness.light ? theme.light : theme.dark)
            .settings!;
        late glass.LiquidGlassSettings control, navigation, overlay;
        late Color searchFill;
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(
              brightness: brightness,
              extensions: [
                brightness == Brightness.light
                    ? AppColors.light
                    : AppColors.dark,
              ],
            ),
            home: ChildGlassStyleScope(
              style: style,
              child: Builder(
                builder: (context) {
                  control = glassSettingsFor(
                    context,
                    blur: GlassBlur.regular,
                    factor: 1,
                    enableBlur: true,
                    semantic: GlassSemantic.control,
                  );
                  navigation = glassSettingsFor(
                    context,
                    blur: GlassBlur.thick,
                    factor: 1,
                    enableBlur: true,
                    semantic: GlassSemantic.navigation,
                  );
                  overlay = overlayGlassSettings(context);
                  searchFill = glassFieldFill(context);
                  return const SizedBox();
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(control.glassColor, root.glassColor);
        expect(control.blur, root.blur);
        expect(control.thickness, root.thickness);
        expect(control.lightIntensity, root.lightIntensity);
        expect(control.fresnelStrength, root.fresnelStrength);
        expect(navigation.glassColor, control.glassColor);
        expect(navigation.blur, control.blur);
        expect(control.glassColor, searchFill);
        expect(
          overlay.glassColor.withValues(alpha: 1),
          searchFill.withValues(alpha: 1),
        );
        expect(overlay.glassColor.a, greaterThanOrEqualTo(.95));
        expect(overlay.backerColor!.a, closeTo(.96, .001));
        expect(control.backerColor, isNull);
        expect(control.bodyMode, glass.GlassBodyMode.clear);
        expect(overlay.glowIntensity, 0);
        expect(control.glassColor.a, greaterThan(lastAlpha));
        expect(control.blur, 0);
        if (tint == 0) {
          expect(control.glassColor.a, closeTo(.86, .001));
          expect(control.blur, lessThan(6));
        }
        if (tint == 100) {
          expect(control.glassColor.a, 1);
          expect(control.frost, 0);
          expect(control.blur, lessThan(1));
        }
        expect(control.glowIntensity, 0);
        expect(control.lensModel, glass.GlassLensModel.paraxial);
        expect(control.rimLight, greaterThan(0));
        expect(control.rimShade, greaterThan(0));
        expect(control.frost, root.frost);
        expect(control.frostOpacity, root.frostOpacity);
        expect(control.lensModel, root.lensModel);
        expect(control.refractiveIndex, root.refractiveIndex);
        expect(control.saturation, root.saturation);
        expect(control.saturation, style.saturation);
        expect(navigation.saturation, style.saturation);
        expect(overlay.saturation, style.saturation);
        lastAlpha = control.glassColor.a;
      }
    }
  });

  testWidgets(
    'grouped icon actions share one shell and preserve focus and taps',
    (tester) async {
      var first = 0, second = 0;
      final focus = FocusNode();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavoGlassControlGroup(
                children: [
                  NavoGlassIconButton(
                    icon: const Icon(Icons.ios_share),
                    semanticLabel: 'Share',
                    focusNode: focus,
                    onPressed: () => first++,
                  ),
                  NavoGlassIconButton(
                    icon: const Icon(Icons.more_horiz),
                    semanticLabel: 'More',
                    onPressed: () => second++,
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      expect(find.byType(glass.GlassIconButton), findsNothing);
      expect(find.byType(glass.AdaptiveLiquidGlassLayer), findsOneWidget);
      await tester.tap(find.byTooltip('Share'));
      await tester.tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      expect(first, 1);
      expect(second, 1);
      focus.requestFocus();
      await tester.pump();
      expect(focus.hasFocus, isTrue);
      await tester.pumpAndSettle();
      expect(
        tester.getSize(find.byType(NavoGlassIconButton).first),
        const Size(44, 44),
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      focus.dispose();
    },
  );

  for (final embedded in [false, true]) {
    testWidgets(
      'shared bottom bar keeps typed tab selection; embedded=$embedded',
      (tester) async {
        final minimize = glass.GlassTabBarMinimizeController();
        var selected = -1;
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.bottomCenter,
                child: NavoGlassBottomBar(
                  embedded: embedded,
                  minimizeController: minimize,
                  tabs: const [
                    glass.GlassTab(icon: Icon(Icons.chat), label: 'Chats'),
                    glass.GlassTab(icon: Icon(Icons.call), label: 'Calls'),
                  ],
                  selectedIndex: 0,
                  onSelected: (index) => selected = index,
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        final bar = tester.widget<glass.GlassTabBar>(
          find.byType(glass.GlassTabBar),
        );
        expect(bar.quality, glass.GlassQuality.standard);
        if (!embedded) expect(bar.whitenAtBottom, isFalse);
        // The library paints selected/unselected icon copies in separate lens
        // planes; tap the user-visible location, not a paint-only copy.
        await tester.tapAt(tester.getCenter(find.byIcon(Icons.call).last));
        await tester.pumpAndSettle();
        expect(selected, 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        minimize.dispose();
      },
    );
  }
  testWidgets(
    'library edge has no extra contour; finite feedback stops in background',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: NavoGlassButton(label: 'Press', onPressed: () {}),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final contours = find.byWidgetPredicate(
        (widget) =>
            widget is DecoratedBox &&
            widget.position == DecorationPosition.foreground &&
            widget.decoration is BoxDecoration &&
            (widget.decoration as BoxDecoration).border != null,
      );
      expect(
        contours,
        findsNothing,
        reason: 'Do not stack a flat app border over the library edge',
      );
      final gesture = await tester.startGesture(
        tester.getCenter(find.text('Press')),
      );
      await tester.pump(const Duration(milliseconds: 120));
      final scales = tester.widgetList<AnimatedScale>(
        find.byType(AnimatedScale),
      );
      expect(scales.any((scale) => scale.scale == .98), isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pumpAndSettle();
      expect(
        tester.widgetList<AnimatedScale>(find.byType(AnimatedScale)),
        everyElement(
          isA<AnimatedScale>()
              .having((scale) => scale.scale, 'scale', 1)
              .having((scale) => scale.duration, 'duration', Duration.zero),
        ),
      );
      expect(tester.binding.hasScheduledFrame, isFalse);
      await gesture.up();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(tester.takeException(), isNull);
    },
  );
}
