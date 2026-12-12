import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/viewport_visibility.dart';

void main() {
  testWidgets('reports hidden for cached-but-off-screen rows', (tester) async {
    final row9Log = <bool>[];

    await tester.pumpWidget(
      MaterialApp(
        home: ListView.builder(
          itemExtent: 80,
          itemCount: 30,
          itemBuilder: (context, index) {
            return ViewportVisibility(
              builder: (context, visible) {
                if (index == 9) row9Log.add(visible);
                return const SizedBox.expand();
              },
            );
          },
        ),
      ),
    );

    // Initial frame: row 9 (top = 720px) is outside the 600px test viewport
    // but inside the ListView cache extent, so it is built and then reported
    // hidden once the first post-frame visibility pass runs.
    await tester.pump();
    expect(row9Log, isNotEmpty);
    expect(row9Log.last, isFalse);

    // Scroll row 9 into the viewport → it becomes visible.
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pump();
    await tester.pump();
    expect(row9Log.last, isTrue);

    // Scroll it just outside the viewport again (still inside the cache
    // extent, so the row stays built) → hidden.
    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pump();
    await tester.pump();
    expect(row9Log.last, isFalse);
  });

  testWidgets('survives a row being removed during a visibility callback', (
    tester,
  ) async {
    var count = 20;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => ListView.builder(
            itemExtent: 48,
            itemCount: count,
            itemBuilder: (context, index) => ViewportVisibility(
              builder: (context, visible) => SizedBox(
                key: ValueKey(index),
                height: 48,
                child: Text('$index:$visible'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    // This mirrors a history-window trim while post-frame visibility work is
    // pending. It must not surface a scheduler exception.
    count = 1;
    await tester.pumpWidget(
      MaterialApp(
        home: ListView.builder(
          itemExtent: 48,
          itemCount: count,
          itemBuilder: (context, index) => ViewportVisibility(
            builder: (context, visible) => SizedBox(
              key: ValueKey(index),
              height: 48,
              child: Text('$index:$visible'),
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
  });

  testWidgets('uses the correct sign for a reverse chat viewport', (
    tester,
  ) async {
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final latest = <int, bool>{};

    await tester.pumpWidget(
      MaterialApp(
        home: ListView.builder(
          controller: controller,
          reverse: true,
          itemExtent: 80,
          itemCount: 30,
          itemBuilder: (context, index) => ViewportVisibility(
            builder: (context, visible) {
              latest[index] = visible;
              return SizedBox(height: 80, child: Text('$index'));
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(latest[0], isTrue);
    expect(latest[9], isFalse);

    controller.jumpTo(500);
    await tester.pump();
    await tester.pump();

    expect(latest[9], isTrue);
  });

  testWidgets('sees lower gift rows in a shrink-wrapped mobile grid', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final latest = <int, bool>{};

    await tester.pumpWidget(
      MaterialApp(
        home: ListView(
          children: [
            const SizedBox(height: 130),
            GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: 30,
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                childAspectRatio: 0.82,
              ),
              itemBuilder: (context, index) => ViewportVisibility(
                useGlobalBounds: true,
                builder: (context, visible) {
                  latest[index] = visible;
                  return ColoredBox(color: Colors.black, child: Text('$index'));
                },
              ),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump();

    expect(latest[6], isTrue);
    expect(latest[24], isFalse);
  });
}
