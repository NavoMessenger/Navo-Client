import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart' as glass;
import 'package:navo/components/fixed_page_chrome.dart';
import 'package:navo/components/page_layout.dart';
import 'package:navo/components/scroll_edge_frost.dart';
import 'package:navo/components/scroll_under_chrome.dart';
import 'package:navo/theme/adaptive_glass.dart';
import 'package:navo/theme/glass_performance_controller.dart';
import 'package:navo/theme/glass_profile.dart';
import 'package:navo/theme/glass_visual_policy.dart';

void main() {
  Finder frostGradients() => find.descendant(
    of: find.byType(ScrollEdgeFrost),
    matching: find.byWidgetPredicate(
      (widget) =>
          widget is DecoratedBox &&
          (widget.decoration as BoxDecoration).gradient is LinearGradient,
    ),
  );

  test('tint and performance mode set scroll edge opacity', () {
    final automatic = GlassStyleSnapshot.forTint(50);
    final effects = automatic.copyWith(mode: GlassPerformanceMode.effects);
    double opacity(GlassStyleSnapshot style) =>
        GlassVisualPolicy.scrollEdgeOpacity(style, Brightness.light);

    expect(opacity(effects), greaterThan(opacity(automatic)));
    expect(opacity(effects.copyWith(tint: 0)), lessThan(opacity(effects)));
    expect(opacity(GlassStyleSnapshot.reduced(50)), 0);
  });

  testWidgets('both edges fade to clear without reading the backdrop', (
    tester,
  ) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(800, 600);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    Future<void> render(GlassPerformanceMode mode) async {
      await tester.pumpWidget(
        MaterialApp(
          home: GlassPerformanceScope(
            quality: glass.GlassQuality.standard,
            frostEnabled: false,
            mode: mode,
            child: const ScrollEdgeFrost(
              insets: EdgeInsets.symmetric(vertical: 60),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    await render(GlassPerformanceMode.effects);
    final gradients = tester
        .widgetList<DecoratedBox>(frostGradients())
        .map(
          (box) =>
              (box.decoration as BoxDecoration).gradient! as LinearGradient,
        )
        .toList();
    expect(gradients.map((gradient) => gradient.begin), [
      Alignment.topCenter,
      Alignment.bottomCenter,
    ]);
    for (final gradient in gradients) {
      expect(gradient.colors.last.a, 0);
      expect(gradient.colors[2].a, lessThan(gradient.colors.first.a * .15));
    }
    expect(find.byType(BackdropFilter), findsNothing);

    expect(find.byType(glass.ProgressiveBlur), findsNothing);

    await render(GlassPerformanceMode.powerSave);
    expect(frostGradients(), findsNothing);
  });

  testWidgets('local blur softens edge pixels and leaves the center sharp', (
    tester,
  ) async {
    // Impeller's shader samples the backdrop in screen coordinates. Capture
    // at the screen origin so the test image uses the same coordinate space.
    tester.view.physicalSize = const Size(120, 180);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    if (ui.ImageFilter.isShaderFilterSupported) {
      await tester.runAsync(glass.ProgressiveBlur.preload);
      expect(glass.ProgressiveBlur.isCachedForTesting, isTrue);
    }
    const dark = Color(0xff000000);
    const light = Color(0xffffffff);
    const captureKey = ValueKey('edge-blur-pixels');
    Future<void> render({
      required bool blur,
      double devicePixelRatio = 1,
      glass.GlassQuality quality = glass.GlassQuality.standard,
      GlassPerformanceMode mode = GlassPerformanceMode.auto,
      bool highContrast = false,
    }) async {
      await tester.pumpWidget(
        MaterialApp(
          home: MediaQuery(
            data: MediaQueryData(
              size: const Size(400, 800),
              devicePixelRatio: devicePixelRatio,
              highContrast: highContrast,
            ),
            child: GlassPerformanceScope(
              quality: quality,
              frostEnabled: false,
              mode: mode,
              child: Center(
                child: RepaintBoundary(
                  key: captureKey,
                  child: SizedBox(
                    width: 120,
                    height: 180,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        const Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: ColoredBox(color: dark)),
                            Expanded(child: ColoredBox(color: light)),
                          ],
                        ),
                        ScrollEdgeFrost(
                          insets: const EdgeInsets.symmetric(vertical: 40),
                          blurBackdrop: blur,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<List<int>> redContrast() async {
      final boundary = tester.renderObject<RenderRepaintBoundary>(
        find.byKey(captureKey),
      );
      return (await tester.runAsync(() async {
        final image = await boundary.toImage();
        try {
          final bytes = (await image.toByteData())!;
          int red(int x, int y) => bytes.getUint8((y * image.width + x) * 4);
          return [
            for (final y in [14, 90, 165]) red(62, y) - red(57, y),
          ];
        } finally {
          image.dispose();
        }
      }))!;
    }

    await render(blur: false);
    final tintOnly = await redContrast();
    await render(blur: true);
    expect(find.byType(glass.ProgressiveBlur), findsNWidgets(2));
    final blurred = await redContrast();
    expect(blurred.first, lessThan(tintOnly.first / 2));
    expect(blurred[1], tintOnly[1]);
    expect(blurred.last, lessThan(tintOnly.last / 2));

    for (final mode in GlassPerformanceMode.values) {
      await render(
        blur: true,
        quality: mode == GlassPerformanceMode.effects
            ? glass.GlassQuality.premium
            : glass.GlassQuality.minimal,
        mode: mode,
      );
      expect(
        find.byType(glass.ProgressiveBlur),
        findsNWidgets(2),
        reason: mode.name,
      );
      final edgePixels = await redContrast();
      expect(edgePixels.first, lessThan(tintOnly.first / 2));
      expect(edgePixels[1], tintOnly[1]);
      expect(edgePixels.last, lessThan(tintOnly.last / 2));
    }
    await render(blur: true, highContrast: true);
    expect(find.byType(glass.ProgressiveBlur), findsNothing);
    await render(blur: true, devicePixelRatio: 5);
    expect(find.byType(glass.ProgressiveBlur), findsNothing);
    expect(frostGradients(), findsNWidgets(2));
  });

  testWidgets('moving image beneath blur keeps both local corners clipped', (
    tester,
  ) async {
    await tester.runAsync(glass.ProgressiveBlur.preload);
    if (ui.ImageFilter.isShaderFilterSupported) {
      expect(glass.ProgressiveBlur.isCachedForTesting, isTrue);
    }
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawRect(
      const Rect.fromLTWH(0, 0, 100, 100),
      Paint()..color = Colors.black,
    );
    final picture = recorder.endRecording();
    final image = picture.toImageSync(100, 100);
    picture.dispose();
    addTearDown(image.dispose);
    final offset = ValueNotifier<double>(84);
    addTearDown(offset.dispose);
    const captureKey = ValueKey('media-under-frost');
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: RepaintBoundary(
            key: captureKey,
            child: SizedBox.square(
              dimension: 100,
              child: ColoredBox(
                color: const Color(0xffff0000),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ValueListenableBuilder<double>(
                      valueListenable: offset,
                      child: RepaintBoundary(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          child: RawImage(image: image, fit: BoxFit.fill),
                        ),
                      ),
                      builder: (_, value, child) => Transform.translate(
                        offset: Offset(0, value),
                        child: child,
                      ),
                    ),
                    const ScrollEdgeFrost(
                      insets: EdgeInsets.symmetric(vertical: 20),
                      blurBackdrop: true,
                      borderRadius: BorderRadius.all(Radius.circular(24)),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(captureKey),
    );
    Future<({int topCorner, int bottomCorner, int content})> pixels() async {
      return (await tester.runAsync(() async {
        final frame = await boundary.toImage();
        try {
          final bytes = (await frame.toByteData())!;
          return (
            topCorner: bytes.getUint32((frame.width + 1) * 4),
            bottomCorner: bytes.getUint32((98 * frame.width + 98) * 4),
            content: bytes.getUint32((15 * frame.width + 50) * 4),
          );
        } finally {
          frame.dispose();
        }
      }))!;
    }

    final before = await pixels();
    expect(before.topCorner, 0xff0000ff);
    expect(before.bottomCorner, 0xff0000ff);
    for (final value in [10.0, -12.0, 0.0]) {
      offset.value = value;
      await tester.pump();
      final after = await pixels();
      expect(after.content, isNot(before.content));
      expect(after.topCorner, before.topCorner);
      expect(after.bottomCorner, before.bottomCorner);
      expect(find.byType(glass.ProgressiveBlur), findsNWidgets(2));
    }
  });

  for (final brightness in Brightness.values) {
    testWidgets(
      'directory toolbar stays clear while rows scroll: $brightness',
      (tester) async {
        await tester.binding.setSurfaceSize(const Size(360, 580));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        final controller = ScrollController();
        addTearDown(controller.dispose);
        final captureKey = GlobalKey();
        const toolbarKey = ValueKey('toolbar');
        const footerKey = ValueKey('list-actions');
        final rows = <int>[];
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness),
            home: Scaffold(
              backgroundColor: Colors.red,
              body: MediaQuery(
                data: const MediaQueryData(padding: EdgeInsets.only(top: 28)),
                child: RepaintBoundary(
                  key: captureKey,
                  child: NavoFixedChrome(
                    header: const NavoPageHeader(
                      key: toolbarKey,
                      title: Text('Contacts'),
                    ),
                    body: ListView.builder(
                      controller: controller,
                      padding: EdgeInsets.zero,
                      itemCount: 30,
                      itemExtent: 44,
                      itemBuilder: (_, index) => GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => rows.add(index),
                        child: ColoredBox(
                          color: Colors.cyan,
                          child: Text('Contact $index'),
                        ),
                      ),
                    ),
                    footer: const SizedBox(key: footerKey, height: 48),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final list = find.byType(ListView);
        final toolbar = tester.getRect(find.byKey(toolbarKey));
        final footer = tester.getRect(find.byKey(footerKey));
        expect(tester.getRect(list).top, toolbar.bottom);
        expect(tester.getRect(list).bottom, footer.top);
        expect(find.byType(glass.ProgressiveBlur), findsNothing);

        Future<int?> toolbarPixel() async {
          final boundary =
              captureKey.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          return tester.runAsync(() async {
            final image = await boundary.toImage();
            try {
              final bytes = (await image.toByteData())!;
              return bytes.getUint32((10 * image.width + 10) * 4);
            } finally {
              image.dispose();
            }
          });
        }

        final initialPixel = await toolbarPixel();
        expect(initialPixel, isNot(0xff0000ff));
        controller.jumpTo(controller.position.maxScrollExtent);
        await tester.pumpAndSettle();
        expect(await toolbarPixel(), initialPixel);
        expect(tester.getRect(find.byKey(toolbarKey)), toolbar);
        expect(tester.getBottomLeft(find.text('Contact 29')).dy, footer.top);
        await tester.tap(find.text('Contact 29'));
        expect(rows, [29]);
      },
    );
  }

  testWidgets('chrome only changes scroll padding and keeps controls usable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1000, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final controller = ScrollController();
    addTearDown(controller.dispose);
    final footerHeight = ValueNotifier<double>(64);
    addTearDown(footerHeight.dispose);
    var taps = 0;
    const header = ValueKey('header');
    const footer = ValueKey('footer');

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ScrollUnderChrome(
            frostFooter: true,
            header: SizedBox(
              key: header,
              height: 72,
              child: Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => taps++,
                  child: const Text('Tool'),
                ),
              ),
            ),
            footer: ValueListenableBuilder<double>(
              valueListenable: footerHeight,
              builder: (context, height, child) =>
                  SizedBox(key: footer, height: height),
            ),
            bodyBuilder: (_, insets) => ListView.builder(
              controller: controller,
              padding: insets,
              itemCount: 30,
              itemExtent: 48,
              itemBuilder: (context, index) => Text('Row $index'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    final list = find.byType(ListView);
    final viewport = tester.getRect(list);
    final frost = frostGradients();
    expect(frost, findsOneWidget);
    final decoration =
        tester.widget<DecoratedBox>(frost).decoration as BoxDecoration;
    expect(
      (decoration.gradient! as LinearGradient).begin,
      Alignment.bottomCenter,
    );
    expect(
      tester.getTopLeft(find.text('Row 0')).dy,
      tester.getBottomLeft(find.byKey(header)).dy,
    );
    final initialPosition = controller.position;
    controller.jumpTo(160);
    await tester.pumpAndSettle();
    expect(tester.getRect(list), viewport);
    expect(
      tester.getTopLeft(find.text('Row 2')).dy,
      lessThan(tester.getBottomLeft(find.byKey(header)).dy),
    );
    await tester.tap(find.text('Tool'));
    expect(taps, 1);

    footerHeight.value = 96;
    await tester.pumpAndSettle();
    expect(tester.getRect(list), viewport);
    expect(controller.position, same(initialPosition));
    expect(controller.offset, 160);
    controller.jumpTo(controller.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(find.text('Row 29')).dy,
      tester.getTopLeft(find.byKey(footer)).dy,
    );
    footerHeight.value = 0;
    await tester.pumpAndSettle();
    expect(frost, findsNothing);
  });
}
