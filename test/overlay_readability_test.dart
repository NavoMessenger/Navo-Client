import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/child_engine_glass.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_surface_style.dart';

Future<Color> sample(WidgetTester tester, GlobalKey key) async =>
    (await tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final bytes = (await image.toByteData())!;
      final offset = (image.height ~/ 2 * image.width + image.width ~/ 2) * 4;
      final result = Color.fromARGB(
        bytes.getUint8(offset + 3),
        bytes.getUint8(offset),
        bytes.getUint8(offset + 1),
        bytes.getUint8(offset + 2),
      );
      image.dispose();
      return result;
    }))!;

void main() {
  for (final brightness in Brightness.values) {
    for (final tint in [0, 50, 100]) {
      testWidgets(
        'overlay has a reading base before focus: $brightness / $tint',
        (tester) async {
          late glass.LiquidGlassSettings initial;
          late glass.LiquidGlassSettings focused;
          final focus = FocusNode();
          final style = GlassStyleSnapshot.forTint(tint);
          Widget host() => MaterialApp(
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
              child: StatefulBuilder(
                builder: (context, setState) => Focus(
                  focusNode: focus,
                  onFocusChange: (_) => setState(() {}),
                  child: Builder(
                    builder: (context) {
                      final settings = overlayGlassSettings(context);
                      if (focus.hasFocus) {
                        focused = settings;
                      } else {
                        initial = settings;
                      }
                      final generic = glassSettingsFor(
                        context,
                        blur: GlassBlur.regular,
                        factor: 1,
                        enableBlur: true,
                        semantic: GlassSemantic.overlay,
                      );
                      expect(generic.backerColor, settings.backerColor);
                      final control = glassSettingsFor(
                        context,
                        blur: GlassBlur.regular,
                        factor: 1,
                        enableBlur: true,
                        semantic: GlassSemantic.control,
                      );
                      expect(control.backerColor, isNull);
                      return const SizedBox();
                    },
                  ),
                ),
              ),
            ),
          );
          await tester.pumpWidget(host());
          // No settle, hover or pointer interaction is needed to obtain a base.
          expect(initial.backerColor!.a, greaterThanOrEqualTo(.95));
          expect(initial.platformViewFallbackColor!.a, 1);
          expect(initial.glassColor.a, greaterThanOrEqualTo(.94));
          focus.requestFocus();
          await tester.pump();
          expect(focused.backerColor, initial.backerColor);
          expect(focused.glassColor, initial.glassColor);
          await tester.pumpWidget(const SizedBox());
          focus.dispose();
        },
      );
    }

    testWidgets(
      'minimal overlay suppresses busy backdrop before interaction: $brightness',
      (tester) async {
        final key = GlobalKey();
        final background = ValueNotifier<Color>(Colors.black);
        final style = GlassStyleSnapshot.forTint(
          0,
        ).copyWith(quality: glass.GlassQuality.minimal);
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
              child: Center(
                child: RepaintBoundary(
                  key: key,
                  child: SizedBox(
                    width: 200,
                    height: 100,
                    child: ValueListenableBuilder<Color>(
                      valueListenable: background,
                      builder: (context, color, _) => ColoredBox(
                        color: color,
                        child: glassPanel(
                          context,
                          semantic: GlassSemantic.overlay,
                          child: const SizedBox.expand(),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
        final first = await sample(tester, key);
        background.value = Colors.white;
        await tester.pump();
        final second = await sample(tester, key);
        final colors = brightness == Brightness.light
            ? AppColors.light
            : AppColors.dark;
        for (final surface in [first, second]) {
          for (final ink in [
            colors.textPrimary,
            colors.textSecondary,
            colors.textTertiary,
          ]) {
            expect(contrastRatio(ink, surface), greaterThanOrEqualTo(4.5));
          }
        }
        for (final delta in [
          (first.r - second.r).abs(),
          (first.g - second.g).abs(),
          (first.b - second.b).abs(),
        ]) {
          expect(delta, lessThanOrEqualTo(.07));
        }
        await tester.pumpWidget(const SizedBox());
        background.dispose();
      },
    );
  }
}
