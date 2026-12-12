import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_surface_style.dart';

Widget host(Widget child) => MaterialApp(
  theme: ThemeData(extensions: [AppColors.light]),
  home: Scaffold(body: Center(child: child)),
);

void main() {
  testWidgets(
    'shared neutral icons preserve taps, sizes and independent optics',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        host(
          NavoSharedIconGlass(
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                NavoGlassIconButton(
                  icon: const Icon(Icons.add),
                  onPressed: () => taps++,
                ),
                NavoGlassIconButton(
                  icon: const Icon(Icons.search),
                  onPressed: () => taps++,
                ),
                NavoGlassIconButton(
                  icon: const Icon(Icons.close),
                  tint: Colors.red,
                  onPressed: () {},
                ),
                glassControlGroup(
                  child: NavoGlassIconButton(
                    icon: const Icon(Icons.mail),
                    onPressed: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final buttons = tester
          .widgetList<glass.GlassIconButton>(find.byType(glass.GlassIconButton))
          .toList();
      expect(buttons.map((b) => b.useOwnLayer), [false, false, true, true]);
      for (final element in find.byType(NavoGlassIconButton).evaluate()) {
        expect(
          tester.getSize(find.byWidget(element.widget)),
          const Size.square(44),
        );
      }
      await tester.tap(find.byType(NavoGlassIconButton).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(NavoGlassIconButton).at(1));
      await tester.pumpAndSettle();
      expect(taps, 2);
    },
  );

  testWidgets('rebuilding the group retains the layer and focus owner', (
    tester,
  ) async {
    final revision = ValueNotifier(0);
    final focus = FocusNode();
    addTearDown(revision.dispose);
    addTearDown(focus.dispose);
    await tester.pumpWidget(
      host(
        ValueListenableBuilder<int>(
          valueListenable: revision,
          builder: (_, value, _) => NavoSharedIconGlass(
            child: NavoGlassIconButton(
              icon: Icon(value == 0 ? Icons.add : Icons.close),
              focusNode: focus,
              onPressed: () {},
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final key = tester
        .widget<glass.AdaptiveLiquidGlassLayer>(
          find.byType(glass.AdaptiveLiquidGlassLayer).first,
        )
        .key;
    focus.requestFocus();
    await tester.pump();
    revision.value++;
    await tester.pumpAndSettle();
    expect(focus.hasFocus, isTrue);
    expect(
      tester
          .widget<glass.AdaptiveLiquidGlassLayer>(
            find.byType(glass.AdaptiveLiquidGlassLayer).first,
          )
          .key,
      key,
    );
  });
  testWidgets(
    'media icon group shares the readable tint and needs no additional backer',
    (tester) async {
      final enabled = ValueNotifier(true);
      addTearDown(enabled.dispose);
      await tester.pumpWidget(
        host(
          ValueListenableBuilder<bool>(
            valueListenable: enabled,
            builder: (_, value, _) => NavoSharedIconGlass(
              semantic: GlassSemantic.mediaControl,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  NavoGlassIconButton.media(
                    icon: const Icon(Icons.play_arrow),
                    onPressed: value ? () {} : null,
                  ),
                  NavoGlassIconButton.media(
                    icon: const Icon(Icons.pause),
                    onPressed: () {},
                  ),
                  NavoGlassIconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () {},
                  ),
                  NavoGlassIconButton.media(
                    tint: Colors.red,
                    icon: const Icon(Icons.call_end),
                    onPressed: () {},
                  ),
                  glassControlGroup(
                    child: NavoGlassIconButton.media(
                      icon: const Icon(Icons.volume_up),
                      onPressed: () {},
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      var buttons = tester
          .widgetList<glass.GlassIconButton>(find.byType(glass.GlassIconButton))
          .toList();
      expect(buttons.map((b) => b.useOwnLayer), [
        false,
        false,
        true,
        true,
        true,
      ]);
      final layer = tester.widget<glass.AdaptiveLiquidGlassLayer>(
        find.byType(glass.AdaptiveLiquidGlassLayer).first,
      );
      expect(layer.settings, buttons.first.settings);
      expect(layer.quality, buttons.first.quality);
      expect(layer.blendAmount, 0);
      expect(layer.settings!.backerColor, isNull);
      final body = layer.settings!.glassColor;
      expect(body.withValues(alpha: 1), Colors.black);
      expect(
        contrastRatio(Colors.white, compositeSurfaceColor(body, Colors.white)),
        greaterThanOrEqualTo(4.5),
      );
      enabled.value = false;
      await tester.pumpAndSettle();
      buttons = tester
          .widgetList<glass.GlassIconButton>(find.byType(glass.GlassIconButton))
          .toList();
      expect(buttons.first.useOwnLayer, isFalse);
      expect(buttons.first.onPressed, isNull);
    },
  );
}
