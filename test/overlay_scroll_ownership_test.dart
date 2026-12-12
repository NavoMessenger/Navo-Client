import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/desktop.dart';
import 'package:navo/components/overlay_frame.dart';

void main() {
  Widget host(Widget child) => MaterialApp(
    scrollBehavior: const DesktopScrollBehavior(),
    home: Scaffold(
      body: Center(child: SizedBox(width: 320, height: 220, child: child)),
    ),
  );

  testWidgets('shell-owned overlay scrolls both ways with a trackpad', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        OverlayScrollRegion(
          mode: OverlayScrollMode.shell,
          child: Column(
            children: [
              for (var index = 0; index < 20; index++)
                SizedBox(height: 44, child: Text('row $index')),
            ],
          ),
        ),
      ),
    );

    final scrollView = find.byType(SingleChildScrollView);
    expect(scrollView, findsOneWidget);
    final position = tester
        .state<ScrollableState>(
          find.descendant(of: scrollView, matching: find.byType(Scrollable)),
        )
        .position;

    await tester.trackpadFling(scrollView, const Offset(0, -260), 1000);
    await tester.pumpAndSettle();
    final downPixels = position.pixels;
    expect(downPixels, greaterThan(0));

    await tester.trackpadFling(scrollView, const Offset(0, 180), 1000);
    await tester.pumpAndSettle();
    expect(position.pixels, lessThan(downPixels));
  });

  testWidgets('content-owned overlay does not add a competing scrollable', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(
        OverlayScrollRegion(
          mode: OverlayScrollMode.content,
          child: ListView.builder(
            itemCount: 20,
            itemExtent: 44,
            itemBuilder: (_, index) => Text('row $index'),
          ),
        ),
      ),
    );

    expect(find.byType(SingleChildScrollView), findsNothing);
    expect(find.byType(Scrollable), findsOneWidget);
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable))
        .position;

    await tester.trackpadFling(
      find.byType(ListView),
      const Offset(0, -260),
      1000,
    );
    await tester.pumpAndSettle();
    expect(position.pixels, greaterThan(0));
  });

  test('known caller-owned overlay lists declare content ownership', () {
    final expected = <String, int>{
      'lib/plus/plus_ad_prompt.dart': 1,
      'lib/resource/resource_plaza_view.dart': 2,
      'lib/chat/music_player_controller.dart': 1,
      'lib/call/group/group_call_ui.dart': 2,
    };
    for (final entry in expected.entries) {
      final source = File(entry.key).readAsStringSync();
      expect(
        RegExp(
          r'scrollMode:\s*OverlayScrollMode\.content',
        ).allMatches(source).length,
        greaterThanOrEqualTo(entry.value),
        reason: entry.key,
      );
    }
  });
}
