import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/theme/app_theme.dart';
import 'package:navo/theme/glass_surface_style.dart';

Widget host(Widget child, {Brightness brightness = Brightness.dark}) =>
    MaterialApp(
      theme: ThemeData(
        brightness: brightness,
        extensions: [
          brightness == Brightness.dark ? AppColors.dark : AppColors.light,
        ],
      ),
      home: Scaffold(body: Center(child: child)),
    );
Widget button(IconData icon) =>
    NavoGlassIconButton(icon: Icon(icon), onPressed: () {});

void main() {
  testWidgets(
    'page chrome shares a backdrop while body and overlays stay independent',
    (tester) async {
      BackdropKey? header, footer, body, overlay;
      Widget probe(void Function(BackdropKey?) report) => Builder(
        builder: (context) {
          report(glass.GlassBackdropGroup.keyOf(context));
          return const SizedBox(height: 44);
        },
      );
      await tester.pumpWidget(
        MaterialApp(
          home: NavoGlassScaffold(
            appBar: PreferredSize(
              preferredSize: const Size.fromHeight(44),
              child: probe((key) => header = key),
            ),
            bottomBar: probe((key) => footer = key),
            body: probe((key) => body = key),
            floatingActionButton: probe((key) => overlay = key),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(header, isNotNull);
      expect(footer, same(header));
      expect(body, isNull);
      expect(overlay, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('disjoint control capsules and icons share one exact material', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        NavoActionRow(
          mainAxisSize: MainAxisSize.min,
          children: [
            button(Icons.arrow_back),
            glassSurface(
              semantic: GlassSemantic.control,
              padding: const EdgeInsets.all(8),
              child: const Text('Peer'),
            ),
            glassCard(
              semantic: GlassSemantic.control,
              child: const Text('Composer'),
            ),
            glassControlGroup(child: const Text('Actions')),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(glass.AdaptiveLiquidGlassLayer), findsOneWidget);
    expect(
      tester
          .widget<glass.GlassContainer>(
            find
                .ancestor(
                  of: find.text('Peer'),
                  matching: find.byType(glass.GlassContainer),
                )
                .first,
          )
          .useOwnLayer,
      isFalse,
    );
    expect(
      tester
          .widget<glass.GlassContainer>(
            find
                .ancestor(
                  of: find.text('Composer'),
                  matching: find.byType(glass.GlassContainer),
                )
                .first,
          )
          .useOwnLayer,
      isFalse,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('overlapping nested buttons stay outside the disjoint owner', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        NavoActionRow(
          mainAxisSize: MainAxisSize.min,
          children: [
            button(Icons.add),
            glassSurface(
              semantic: GlassSemantic.control,
              child: button(Icons.search),
            ),
            glassCard(
              semantic: GlassSemantic.control,
              child: button(Icons.close),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final buttons = tester.widgetList<glass.GlassIconButton>(
      find.byType(glass.GlassIconButton),
    );
    expect(buttons.map((b) => b.useOwnLayer), [false, true, true]);
  });

  testWidgets('light-mode shadows keep their independent optical layer', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        NavoActionRow(
          mainAxisSize: MainAxisSize.min,
          children: [
            button(Icons.add),
            glassCard(
              semantic: GlassSemantic.control,
              showShadow: true,
              child: const Text('Shadow'),
            ),
          ],
        ),
        brightness: Brightness.light,
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<glass.GlassContainer>(find.byType(glass.GlassContainer))
          .useOwnLayer,
      isTrue,
    );
  });

  testWidgets('tinted surfaces use their own local material', (tester) async {
    await tester.pumpWidget(
      host(
        NavoActionRow(
          mainAxisSize: MainAxisSize.min,
          children: [
            button(Icons.add),
            glassSurface(
              semantic: GlassSemantic.control,
              fill: Colors.red,
              child: const Text('Tint'),
            ),
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widgetList<glass.GlassContainer>(find.byType(glass.GlassContainer))
          .map((c) => c.useOwnLayer),
      [true],
    );
  });
}
