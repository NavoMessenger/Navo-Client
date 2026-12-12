import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/navo_drag_feedback.dart';
import 'package:navo/theme/app_theme.dart';

void main() {
  test('edge snapping preserves intentional placement and clamps overflow', () {
    const bounds = Rect.fromLTRB(16, 32, 600, 700);
    expect(
      navoSnapToEdges(const Offset(30, 500), bounds),
      const Offset(16, 500),
    );
    expect(
      navoSnapToEdges(const Offset(590, 680), bounds),
      const Offset(600, 700),
    );
    expect(
      navoSnapToEdges(const Offset(300, 400), bounds),
      const Offset(300, 400),
    );
    expect(
      navoSnapToEdges(const Offset(-200, 900), bounds),
      const Offset(16, 700),
    );
    expect(navoSnapToEdges(const Offset(4, 4), Rect.zero), Offset.zero);
  });

  testWidgets('drop feedback reverses without blocking the existing target', (
    tester,
  ) async {
    final active = ValueNotifier(false);
    addTearDown(active.dispose);
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ValueListenableBuilder(
            valueListenable: active,
            builder: (context, value, _) => Stack(
              children: [
                Positioned.fill(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: () => taps++,
                    child: const SizedBox.expand(),
                  ),
                ),
                Positioned.fill(
                  child: NavoDropFeedback(active: value, label: 'Drop files'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    active.value = true;
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    active.value = false;
    await tester.pump();
    await tester.pumpAndSettle();
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity,
      0,
    );
    await tester.tapAt(const Offset(200, 200));
    expect(taps, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('reduced motion has no scale or animated drop transition', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: Builder(
            builder: (context) {
              expect(AppMotion.pressScale(context), 1);
              return const NavoDropFeedback(active: true, label: 'Drop files');
            },
          ),
        ),
      ),
    );
    expect(
      tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).duration,
      Duration.zero,
    );
  });
}
