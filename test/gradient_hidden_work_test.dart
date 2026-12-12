import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/td_background_preview.dart';

void main() {
  testWidgets(
    'hidden freeform pages do not generate frames or retain live image handles',
    (tester) async {
      FreeformGradientCodec.clearForTesting();
      addTearDown(FreeformGradientCodec.clearForTesting);
      const first = [Colors.red, Colors.green, Colors.blue];
      const second = [Colors.cyan, Colors.purple, Colors.yellow];
      Widget host(bool visible, List<Color> colors) => MaterialApp(
        home: TickerMode(
          enabled: visible,
          child: FreeformGradientFill(
            colors: colors,
            width: 60,
            height: 80,
            isMoving: true,
          ),
        ),
      );
      final before = FreeformGradientCodec.debugSnapshot['wallpaper_generated'];
      await tester.pumpWidget(host(false, first));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        FreeformGradientCodec.debugSnapshot['wallpaper_generated'],
        before,
      );
      expect(find.byType(RawImage), findsNothing);
      await tester.pumpWidget(host(true, first));
      for (var i = 0; i < 50 && find.byType(RawImage).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(find.byType(RawImage), findsOneWidget);
      final image = tester.widget<RawImage>(find.byType(RawImage)).image!;
      await tester.pumpWidget(host(false, first));
      await tester.pump();
      expect(find.byType(RawImage), findsNothing);
      expect(image.debugDisposed, true);
      final hidden = FreeformGradientCodec.debugSnapshot['wallpaper_generated'];
      await tester.pumpWidget(host(false, second));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 30)),
      );
      await tester.pump(const Duration(milliseconds: 100));
      expect(
        FreeformGradientCodec.debugSnapshot['wallpaper_generated'],
        hidden,
      );
      await tester.pumpWidget(host(true, second));
      for (var i = 0; i < 50 && find.byType(RawImage).evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(find.byType(RawImage), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
