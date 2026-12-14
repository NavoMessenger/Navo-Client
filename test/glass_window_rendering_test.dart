import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/components/scroll_edge_frost.dart';
import 'package:navo/theme/adaptive_glass.dart';
import 'package:navo/theme/glass_performance_controller.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_visual_policy.dart';

void main() {
  test('local optics track density without stacking opaque lenses', () {
    for (final brightness in Brightness.values) {
      for (final quality in glass.GlassQuality.values) {
        double? rim, alpha;
        for (var tint = 0; tint <= 100; tint++) {
          final style = GlassStyleSnapshot.forTint(
            tint,
          ).copyWith(mode: GlassPerformanceMode.effects, quality: quality);
          final track = GlassVisualPolicy.material(
            style,
            brightness,
            GlassSurfaceRole.navigation,
          );
          final lens = GlassVisualPolicy.indicator(style, track);
          expect(track.blur, 0);
          expect(track.frost, 0);
          expect(lens.blur, 0);
          expect(lens.frost, 0);
          expect(lens.glassColor.a, lessThan(.2));
          if (alpha != null) expect(lens.glassColor.a, greaterThan(alpha));
          if (rim != null) expect(track.rimLight, lessThan(rim));
          rim = track.rimLight;
          alpha = lens.glassColor.a;
        }
      }
    }
  });

  testWidgets('quality transitions retain the editor, selection and focus', (
    tester,
  ) async {
    final focus = FocusNode();
    final text = TextEditingController(text: 'draft');
    addTearDown(focus.dispose);
    addTearDown(text.dispose);
    final child = NavoGlassFlowSurface(
      borderRadius: BorderRadius.circular(20),
      child: TextField(focusNode: focus, controller: text),
    );
    Future<void> render(glass.GlassQuality quality) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: GlassPerformanceScope(
              quality: quality,
              mode: GlassPerformanceMode.auto,
              frostEnabled: false,
              child: child,
            ),
          ),
        ),
      );
      await tester.pump();
    }

    await render(glass.GlassQuality.standard);
    focus.requestFocus();
    const selection = TextSelection(baseOffset: 1, extentOffset: 3);
    text.selection = selection;
    await tester.pump();
    final editor = tester.state(find.byType(EditableText));
    for (final quality in [
      glass.GlassQuality.minimal,
      glass.GlassQuality.standard,
    ]) {
      await render(quality);
      expect(tester.state(find.byType(EditableText)), same(editor));
      expect(focus.hasFocus, isTrue);
      expect(text.selection, selection);
    }
    await tester.pumpWidget(const SizedBox());
  });

  for (final embedded in [false, true]) {
    testWidgets(
      'only the moving selection uses the window lens, embedded=$embedded',
      (tester) async {
        final minimize = glass.GlassTabBarMinimizeController();
        addTearDown(minimize.dispose);
        var selected = 0;
        final capture = GlobalKey();
        Future<glass.GlassTabBar> render({
          glass.GlassQuality quality = glass.GlassQuality.premium,
          bool full = true,
          bool contrast = false,
          bool reduceMotion = false,
          bool enabled = true,
          GlassPerformanceMode mode = GlassPerformanceMode.auto,
        }) async {
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: MediaQuery(
                  data: MediaQueryData(
                    highContrast: contrast,
                    disableAnimations: reduceMotion,
                  ),
                  child: GlassPerformanceScope(
                    quality: quality,
                    frostEnabled: full,
                    mode: mode,
                    child: Center(
                      child: SizedBox(
                        width: 320,
                        child: RepaintBoundary(
                          key: capture,
                          child: StatefulBuilder(
                            builder: (context, update) => NavoGlassBottomBar(
                              embedded: embedded,
                              enableBlur: enabled,
                              minimizeController: minimize,
                              tabs: const [
                                glass.GlassTab(
                                  icon: Icon(Icons.chat),
                                  label: 'Chats',
                                ),
                                glass.GlassTab(
                                  icon: Icon(Icons.call),
                                  label: 'Calls',
                                ),
                              ],
                              selectedIndex: selected,
                              onSelected: (i) => update(() => selected = i),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          return tester.widget<glass.GlassTabBar>(
            find.byType(glass.GlassTabBar),
          );
        }

        final full = await render();
        expect(full.quality, glass.GlassQuality.premium);
        expect(full.indicatorLens!.enabled, isTrue);
        expect(full.backgroundQuality, glass.GlassQuality.standard);
        expect(full.settings!.blur, 0);
        expect(
          full.indicatorSettings!.glassColor.a,
          lessThan(full.settings!.glassColor.a),
        );
        final lite = await render(full: false);
        expect(lite.quality, glass.GlassQuality.premium);
        expect(lite.indicatorLens!.enabled, isFalse);
        final standard = await render(quality: glass.GlassQuality.standard);
        expect(standard.quality, glass.GlassQuality.standard);
        expect(standard.indicatorLens!.enabled, isFalse);
        expect(
          (await render(enabled: false)).quality,
          glass.GlassQuality.minimal,
        );
        final still = await render(reduceMotion: true);
        expect(still.indicatorLens!.enabled, isFalse);
        expect(still.magnification, 1);
        expect(still.maskingQuality, glass.MaskingQuality.high);
        final high = await render(contrast: true);
        expect(high.settings!.glassColor.a, 1);
        expect(high.indicatorLens!.enabled, isFalse);
        expect(high.indicatorSettings!.glassColor.a, 0);
        final simple = await render(mode: GlassPerformanceMode.powerSave);
        expect(simple.quality, glass.GlassQuality.minimal);
        expect(simple.maskingQuality, glass.MaskingQuality.high);
        expect(simple.indicatorExpansion, EdgeInsets.zero);
        expect(simple.pressScale, 1);
        expect(simple.indicatorSettings!.glassColor.a, lessThan(.1));
        expect(simple.indicatorSettings!.effectiveShadow, isEmpty);
        // Hit the visible right-hand tab, independent of paint-only copies.
        final rect = tester.getRect(find.byType(glass.GlassTabBar));
        final gesture = await tester.startGesture(
          rect.center + Offset(rect.width / 4, 0),
        );
        await tester.pump();
        for (var i = 0; i < 18; i++) {
          await tester.pump(const Duration(milliseconds: 16));
        }
        final boundary = tester.renderObject<RenderRepaintBoundary>(
          find.byKey(capture),
        );
        final blue = await tester.runAsync(() async {
          final image = await boundary.toImage();
          try {
            final bytes = (await image.toByteData())!;
            var pixels = 0;
            // An opaque lens can hide both the glyph and label even though
            // semantics, callbacks and widget lookup still work.
            for (var y = 0; y < image.height; y++) {
              for (var x = image.width ~/ 2; x < image.width; x++) {
                final offset = (y * image.width + x) * 4;
                if (bytes.getUint8(offset + 2) - bytes.getUint8(offset) > 100) {
                  pixels++;
                }
              }
            }
            return pixels;
          } finally {
            image.dispose();
          }
        });
        await gesture.up();
        expect(blue, greaterThan(10));
        await tester.pumpAndSettle();
        expect(selected, 1);
        expect(tester.takeException(), isNull);
        expect(tester.binding.hasScheduledFrame, isFalse);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  testWidgets(
    'chat edge capture respects physical window size and memory pressure',
    (tester) async {
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      tester.view.devicePixelRatio = 2;
      Future<void> render(Size pixels, {bool limited = false}) async {
        tester.view.physicalSize = pixels;
        const pane = MediaQuery(
          data: MediaQueryData(size: Size(360, 640)),
          child: ScrollEdgeFrost(
            blurBackdrop: true,
            insets: EdgeInsets.symmetric(vertical: 64),
          ),
        );
        await tester.pumpWidget(
          NavoAdaptiveGlass(
            style: GlassStyleSnapshot.forTint(50),
            mode: GlassPerformanceMode.powerSave,
            child: MaterialApp(
              home: limited
                  ? const GlassPerformanceScope(
                      quality: glass.GlassQuality.minimal,
                      frostEnabled: false,
                      avoidBackdrop: true,
                      mode: GlassPerformanceMode.auto,
                      child: pane,
                    )
                  : pane,
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await render(const Size(3840, 2160));
      expect(find.byType(glass.ProgressiveBlur), findsNothing);
      expect(find.byType(DecoratedBox), findsWidgets);
      await render(const Size(1440, 3200));
      expect(find.byType(glass.ProgressiveBlur), findsNothing);
      await render(const Size(1080, 2400));
      expect(find.byType(glass.ProgressiveBlur), findsNWidgets(2));
      await render(const Size(1080, 2400), limited: true);
      expect(find.byType(glass.ProgressiveBlur), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
