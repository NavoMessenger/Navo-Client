import 'package:flutter/rendering.dart' show BackdropFilterLayer;
import 'dart:ui' show SemanticsAction;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/navo_control_style.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/theme/app_theme.dart';

Widget host(Widget child, {Brightness brightness = Brightness.light}) =>
    MaterialApp(
      theme: ThemeData(
        brightness: brightness,
        extensions: [
          brightness == Brightness.light ? AppColors.light : AppColors.dark,
        ],
      ),
      home: Scaffold(body: Center(child: child)),
    );

void main() {
  testWidgets('tooltip and icon overrides do not enlarge compact controls', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            NavoGlassIconButton(
              icon: const Icon(Icons.close),
              onPressed: () {},
            ),
            NavoGlassIconButton(
              icon: const Icon(Icons.close, size: 32),
              iconSize: 32,
              tooltip: 'Close',
              onPressed: () {},
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (final finder in [
      find.byType(NavoGlassIconButton).first,
      find.byType(NavoGlassIconButton).last,
    ]) {
      expect(tester.getSize(finder), const Size.square(44));
      expect(
        tester.getSize(
          find.descendant(
            of: finder,
            matching: find.byType(glass.GlassIconButton),
          ),
        ),
        const Size.square(36),
      );
    }
    expect(
      tester
          .widget<glass.GlassIconButton>(
            find.byType(glass.GlassIconButton).last,
          )
          .iconSize,
      20,
    );
  });

  for (final tightSlot in [false, true]) {
    for (final direction in TextDirection.values) {
      testWidgets(
        'adjacent dense actions retain visible gutters ($tightSlot, $direction)',
        (tester) async {
          final taps = [0, 0, 0];
          await tester.pumpWidget(
            host(
              Directionality(
                textDirection: direction,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < taps.length; i++)
                      NavoGlassIconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: tightSlot
                            ? const BoxConstraints.tightFor(
                                width: 36,
                                height: 36,
                              )
                            : const BoxConstraints(minWidth: 36, minHeight: 36),
                        icon: const Icon(Icons.edit),
                        onPressed: () => taps[i]++,
                      ),
                  ],
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final buttons = find.byType(NavoGlassIconButton);
          final surfaces = <Rect>[];
          for (var i = 0; i < taps.length; i++) {
            final button = buttons.at(i);
            expect(
              tester.getSize(button),
              Size.square(tightSlot ? 36 : NavoControlMetrics.target),
            );
            surfaces.add(
              tester.getRect(
                find.descendant(
                  of: button,
                  matching: find.byType(glass.GlassIconButton),
                ),
              ),
            );
            // A gutter belongs to its button and keeps the full hit target.
            final target = tester.getRect(button);
            await tester.tapAt(Offset(target.left + 1, target.center.dy));
          }
          surfaces.sort((a, b) => a.left.compareTo(b.left));
          for (var i = 1; i < surfaces.length; i++) {
            expect(
              surfaces[i].left - surfaces[i - 1].right,
              greaterThanOrEqualTo(NavoControlMetrics.iconButtonGap),
            );
          }
          expect(taps, [1, 1, 1]);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }

  for (final brightness in Brightness.values) {
    testWidgets(
      'media actions stay readable through explicit icon wrappers: $brightness',
      (tester) async {
        await tester.pumpWidget(
          host(
            NavoGlassIconButton.media(
              tooltip: 'Copy',
              onPressed: () {},
              icon: IconTheme(
                data: const IconThemeData(color: Colors.black, size: 28),
                child: const Padding(
                  padding: EdgeInsets.zero,
                  child: AppIcon(
                    HeroAppIcons.copy,
                    color: Colors.black,
                    size: 28,
                  ),
                ),
              ),
            ),
            brightness: brightness,
          ),
        );
        await tester.pumpAndSettle();
        final button = tester.widget<glass.GlassIconButton>(
          find.byType(glass.GlassIconButton),
        );
        expect(button.settings!.backerColor, NavoControlPalette.mediaBacker);
        final glyph = tester.widget<AppIcon>(find.byType(AppIcon));
        expect(glyph.color, Colors.white);
        expect(glyph.size, 18);
        expect(
          contrastRatio(glyph.color!, NavoControlPalette.mediaWorstCase),
          greaterThanOrEqualTo(4.5),
        );
      },
    );
  }

  testWidgets(
    'compact target preserves gutter taps, keyboard and one semantics label',
    (tester) async {
      final semantics = tester.ensureSemantics();
      final focus = FocusNode();
      var taps = 0;
      await tester.pumpWidget(
        host(
          NavoGlassIconButton.compact(
            icon: const Icon(Icons.copy),
            tooltip: 'Copy',
            focusNode: focus,
            onPressed: () => taps++,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.bySemanticsLabel('Copy'), findsOneWidget);
      final target = tester.getRect(find.byType(NavoGlassIconButton));
      await tester.tapAt(Offset(target.left + 1, target.center.dy));
      await tester.pumpAndSettle();
      expect(taps, 1);
      focus.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(taps, 2);
      await tester.pumpWidget(const SizedBox());
      focus.dispose();
      semantics.dispose();
    },
  );

  testWidgets('disabled compact actions expose no tap action', (tester) async {
    final handle = tester.ensureSemantics();
    await tester.pumpWidget(
      host(
        const NavoGlassIconButton.compact(
          icon: Icon(Icons.copy),
          tooltip: 'Copy disabled',
          onPressed: null,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.bySemanticsLabel('Copy disabled'), findsOneWidget);
    final node = tester.getSemantics(find.bySemanticsLabel('Copy disabled'));
    expect(node.getSemanticsData().hasAction(SemanticsAction.tap), isFalse);
    handle.dispose();
  });

  testWidgets('media chrome keeps interactive glass without a backdrop pass', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      host(
        NavoMediaToolbar(
          children: [
            NavoGlassIconButton.media(
              icon: const Icon(Icons.close),
              tooltip: 'Close',
              onPressed: () => taps++,
            ),
          ],
        ),
      ),
    );
    final material = tester.widget<glass.GlassIconButton>(
      find.byType(glass.GlassIconButton),
    );
    final group = tester.widget<glass.AdaptiveLiquidGlassLayer>(
      find.byType(glass.AdaptiveLiquidGlassLayer),
    );
    expect(group.settings?.blur, 0);
    expect(find.byType(BackdropFilter), findsNothing);
    expect(tester.layers.whereType<BackdropFilterLayer>(), isEmpty);
    expect(material.quality, glass.GlassQuality.standard);
    await tester.tap(find.byIcon(Icons.close));
    expect(taps, 1);
  });

  testWidgets(
    'narrow media toolbars wrap without clipping the action targets',
    (tester) async {
      await tester.pumpWidget(
        host(
          SizedBox(
            width: 180,
            child: NavoMediaToolbar(
              children: [
                for (var i = 0; i < 6; i++)
                  NavoGlassIconButton.media(
                    icon: const Icon(Icons.copy),
                    onPressed: () {},
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final buttons = find.byType(NavoGlassIconButton);
      expect(
        tester.getTopLeft(buttons.at(5)).dy,
        greaterThan(tester.getTopLeft(buttons.first).dy),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('primary label contrast comes from its actual stable fill', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(NavoGlassButton(label: 'Send', prominent: true, onPressed: () {})),
    );
    await tester.pumpAndSettle();
    final settings = tester
        .widget<glass.GlassButton>(find.byType(glass.GlassButton))
        .settings!;
    final foreground = DefaultTextStyle.of(
      tester.element(find.text('Send')),
    ).style.color!;
    expect(foreground, Colors.white);
    expect(
      contrastRatio(foreground, settings.backerColor!),
      greaterThanOrEqualTo(4.5),
    );
    expect(settings.glassColor, settings.backerColor);
  });
}
