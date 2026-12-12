import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/components/adaptive_anchored_surface.dart';

void main() {
  test('prefers above and caps oversized content to the safe viewport', () {
    final result = AnchoredSurfaceGeometry.resolve(
      viewport: const Rect.fromLTWH(0, 0, 800, 240),
      anchor: const Rect.fromLTWH(100, 190, 600, 40),
      desiredSize: const Size(600, 260),
      safeInsets: const EdgeInsets.only(top: 24),
    );

    expect(result.direction, AnchoredVerticalDirection.above);
    expect(result.rect.top, greaterThanOrEqualTo(32));
    expect(result.rect.bottom, lessThanOrEqualTo(182));
    expect(result.safeViewport.contains(result.rect.topLeft), isTrue);
    expect(result.safeViewport.contains(result.rect.bottomRight), isTrue);
  });

  test('flips below when it has more room', () {
    final result = AnchoredSurfaceGeometry.resolve(
      viewport: const Rect.fromLTWH(0, 0, 500, 480),
      anchor: const Rect.fromLTWH(20, 30, 200, 40),
      desiredSize: const Size(300, 220),
    );

    expect(result.direction, AnchoredVerticalDirection.below);
    expect(result.rect.top, 78);
  });

  test('clamps width and horizontal alignment at the right edge', () {
    final result = AnchoredSurfaceGeometry.resolve(
      viewport: const Rect.fromLTWH(0, 0, 320, 480),
      anchor: const Rect.fromLTWH(290, 400, 24, 40),
      desiredSize: const Size(500, 220),
      horizontalAlignment: AnchoredHorizontalAlignment.end,
    );

    expect(result.rect.left, 8);
    expect(result.rect.right, 312);
  });

  test('normalizes minimum constraints for a very short window', () {
    final constraints = normalizeViewportConstraints(
      viewport: const Size(500, 240),
      maxWidth: 480,
      maxHeight: 320,
      minWidth: 420,
      minHeight: 360,
      padding: const EdgeInsets.all(24),
    );

    expect(constraints.minWidth, lessThanOrEqualTo(constraints.maxWidth));
    expect(constraints.minHeight, lessThanOrEqualTo(constraints.maxHeight));
    expect(constraints.maxHeight, 192);
  });

  testWidgets('anchored surface remains above the composer in a short window', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 240);
    addTearDown(tester.view.reset);
    final anchorKey = GlobalKey();
    final link = LayerLink();
    const surfaceKey = ValueKey('surface');
    OverlayEntry? entry;
    var scheduled = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              if (!scheduled) {
                scheduled = true;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  entry = OverlayEntry(
                    builder: (_) => AdaptiveAnchoredSurface(
                      link: link,
                      anchorKey: anchorKey,
                      desiredSize: const Size(0, 260),
                      matchAnchorWidth: true,
                      gap: 4,
                      builder: (context, size, direction) =>
                          const ColoredBox(key: surfaceKey, color: Colors.blue),
                    ),
                  );
                  Overlay.of(context).insert(entry!);
                });
              }
              return Stack(
                children: [
                  Positioned(
                    left: 100,
                    right: 100,
                    bottom: 4,
                    height: 48,
                    child: CompositedTransformTarget(
                      link: link,
                      child: SizedBox(key: anchorKey),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    addTearDown(() => entry?.remove());

    final anchorRect = tester.getRect(find.byKey(anchorKey));
    final surfaceRect = tester.getRect(find.byKey(surfaceKey));
    expect(surfaceRect.bottom, lessThanOrEqualTo(anchorRect.top - 4));
    expect(surfaceRect.top, greaterThanOrEqualTo(8));
    expect(surfaceRect.width, anchorRect.width);
    expect(tester.takeException(), isNull);
  });

  testWidgets('anchored surface follows a scaled composer transform', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(900, 600);
    addTearDown(tester.view.reset);
    final anchorKey = GlobalKey();
    final link = LayerLink();
    const surfaceKey = ValueKey('scaled-surface');
    OverlayEntry? entry;
    var scheduled = false;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              if (!scheduled) {
                scheduled = true;
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  entry = OverlayEntry(
                    builder: (_) => AdaptiveAnchoredSurface(
                      link: link,
                      anchorKey: anchorKey,
                      desiredSize: const Size(0, 220),
                      matchAnchorWidth: true,
                      gap: 4,
                      builder: (context, size, direction) =>
                          const ColoredBox(key: surfaceKey, color: Colors.blue),
                    ),
                  );
                  Overlay.of(context).insert(entry!);
                });
              }
              return Transform.scale(
                scale: 1.5,
                alignment: Alignment.topLeft,
                child: Stack(
                  children: [
                    Positioned(
                      left: 80,
                      bottom: 24,
                      width: 400,
                      height: 48,
                      child: CompositedTransformTarget(
                        link: link,
                        child: SizedBox(key: anchorKey),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    addTearDown(() => entry?.remove());

    final anchorRect = tester.getRect(find.byKey(anchorKey));
    final surfaceRect = tester.getRect(find.byKey(surfaceKey));
    expect(surfaceRect.width, closeTo(anchorRect.width, 0.01));
    expect(surfaceRect.bottom, closeTo(anchorRect.top - 6, 0.01));
    expect(surfaceRect.top, greaterThanOrEqualTo(8));
    expect(tester.takeException(), isNull);
  });

  testWidgets('pane overlay keeps a tall menu inside its local viewport', (
    tester,
  ) async {
    final anchorKey = GlobalKey();
    final link = LayerLink();
    const menuKey = ValueKey('pane-menu');
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Stack(
            children: [
              Positioned(
                left: 200,
                top: 100,
                width: 300,
                height: 300,
                child: MediaQuery(
                  data: const MediaQueryData(size: Size(300, 300)),
                  child: Stack(
                    children: [
                      Positioned(
                        left: 220,
                        top: 250,
                        width: 50,
                        height: 40,
                        child: CompositedTransformTarget(
                          link: link,
                          child: SizedBox(key: anchorKey),
                        ),
                      ),
                      Positioned.fill(
                        child: AdaptiveAnchoredSurface(
                          link: link,
                          anchorKey: anchorKey,
                          desiredSize: const Size(200, 260),
                          horizontalAlignment: AnchoredHorizontalAlignment.end,
                          builder: (_, size, direction) => const ColoredBox(
                            key: menuKey,
                            color: Colors.blue,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    final menu = tester.getRect(find.byKey(menuKey));
    expect(menu.top, greaterThanOrEqualTo(108));
    expect(menu.left, greaterThanOrEqualTo(208));
    expect(menu.right, lessThanOrEqualTo(492));
    expect(tester.takeException(), isNull);
  });
}
