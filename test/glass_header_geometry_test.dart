import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/app_icons.dart';
import 'package:navo/components/navo_glass_components.dart';
import 'package:navo/profile/peer_profile/peer_profile_shell.dart';

Finder contourOf(Finder button) => find.descendant(
  of: button,
  matching: find.byWidgetPredicate(
    (w) =>
        w is DecoratedBox &&
        w.position == DecorationPosition.foreground &&
        w.decoration is BoxDecoration &&
        (w.decoration as BoxDecoration).border != null,
  ),
);

void expectAlignedContour(
  WidgetTester tester,
  Finder button, {
  double size = 36,
}) {
  final surface = find.descendant(
    of: button,
    matching: find.byType(glass.GlassIconButton),
  );
  final contour = contourOf(button);
  expect(contour, findsNothing, reason: 'The library owns the optical edge');
  expect(tester.getSize(surface), Size.square(size));
}

void main() {
  testWidgets(
    'tight rectangular slots keep circular icon material and contour aligned',
    (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 72,
                height: 56,
                child: NavoGlassIconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => taps++,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expectAlignedContour(tester, find.byType(NavoGlassIconButton));
      await tester.tap(find.byType(glass.GlassIconButton));
      expect(taps, 1);
    },
  );

  for (final brightness in Brightness.values) {
    for (final direction in TextDirection.values) {
      testWidgets(
        'profile header controls share geometry $brightness $direction',
        (tester) async {
          var backs = 0, edits = 0, shares = 0;
          await tester.pumpWidget(
            MaterialApp(
              theme: ThemeData(brightness: brightness),
              home: Directionality(
                textDirection: direction,
                child: Scaffold(
                  body: PeerProfileShell(
                    title: 'Profile',
                    subtitle: 'online',
                    photo: null,
                    actions: const [],
                    onAction: (_) {},
                    infoRows: const [],
                    tabs: const [],
                    tabBuilder: (_, _) => const SizedBox.shrink(),
                    onBack: () => backs++,
                    onAppBarAction: () => edits++,
                    onShareAction: () => shares++,
                  ),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          final buttons = find.byType(NavoGlassIconButton);
          expect(buttons, findsNWidgets(3));
          for (var i = 0; i < 3; i++) {
            expectAlignedContour(tester, buttons.at(i), size: 36);
            final icon = tester.widget<AppIcon>(
              find.descendant(
                of: buttons.at(i),
                matching: find.byType(AppIcon),
              ),
            );
            expect(icon.size, 18);
          }
          final rects = List.generate(
            3,
            (i) => tester.getRect(
              find.descendant(
                of: buttons.at(i),
                matching: find.byType(glass.GlassIconButton),
              ),
            ),
          );
          expect(rects[0].center.dy, rects[1].center.dy);
          expect(rects[1].center.dy, rects[2].center.dy);
          for (var i = 0; i < 3; i++) {
            await tester.tap(
              find.descendant(
                of: buttons.at(i),
                matching: find.byType(glass.GlassIconButton),
              ),
            );
            await tester.pump();
          }
          expect([backs, edits, shares], [1, 1, 1]);
          // The visual shrinks, but taps in the surrounding 44px target
          // still activate once, including the RTL leading slot.
          for (var i = 0; i < 3; i++) {
            await tester.tapAt(Offset(rects[i].left - 2, rects[i].center.dy));
            await tester.pump();
          }
          expect([backs, edits, shares], [2, 2, 2]);
          expect(tester.takeException(), isNull);
        },
      );
    }
  }
}
