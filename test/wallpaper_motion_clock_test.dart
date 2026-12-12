import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/theme/td_background_preview.dart';
import 'package:navo/theme/wallpaper_motion_clock.dart';

void main() {
  testWidgets(
    'a later mounted surface joins the existing phase and reuses its frame',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      FreeformGradientCodec.clearForTesting();
      Widget host(int count) => MaterialApp(
        home: Row(
          children: [
            for (var i = 0; i < count; i++)
              Expanded(
                child: FreeformGradientFill(
                  key: ValueKey(i),
                  colors: const [Colors.red, Colors.green, Colors.blue],
                  isMoving: true,
                ),
              ),
          ],
        ),
      );
      Future<void> flush(bool Function() ready) async {
        for (var i = 0; i < 100 && !ready(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(ready(), true);
      }

      await tester.pumpWidget(host(1));
      await flush(() => find.byType(RawImage).evaluate().length == 1);
      final before =
          FreeformGradientCodec.debugSnapshot['wallpaper_generated']!;
      await tester.pump(const Duration(milliseconds: 100));
      await flush(
        () =>
            FreeformGradientCodec.debugSnapshot['wallpaper_generated']! >
                before &&
            FreeformGradientCodec.debugSnapshot['wallpaper_inflight'] == 0,
      );
      await tester.pumpWidget(host(2));
      await flush(() {
        final frames = tester
            .widgetList<RawImage>(find.byType(RawImage))
            .map((w) => w.image!)
            .toList();
        return frames.length == 2 && frames[0].isCloneOf(frames[1]);
      });
      expect(
        WallpaperMotionClock.shared.debugSnapshot['wallpaper_motion_tickers'],
        1,
      );
      await tester.pumpWidget(const SizedBox());
      FreeformGradientCodec.clearForTesting();
    },
  );
  testWidgets(
    'background pauses shared time and resume does not jump through hidden time',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final clock = WallpaperMotionClock();
      addTearDown(clock.dispose);
      var calls = 0;
      final lease = clock.acquire(() => calls++)..setActive(true);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 48));
      final frame = clock.frame;
      expect(calls, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      expect(clock.debugSnapshot['wallpaper_motion_tickers'], 0);
      await tester.pump(const Duration(seconds: 10));
      expect(calls, 1);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(clock.frame, frame);
      await tester.pump(const Duration(milliseconds: 48));
      expect(calls, 2);
      lease.dispose();
    },
  );
  testWidgets('eight mounted moving surfaces share the same decoded frame', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    FreeformGradientCodec.clearForTesting();
    final before = FreeformGradientCodec.debugSnapshot['wallpaper_generated']!;
    await tester.pumpWidget(
      MaterialApp(
        home: Row(
          children: [
            for (var i = 0; i < 8; i++)
              const Expanded(
                child: FreeformGradientFill(
                  colors: [Colors.red, Colors.green, Colors.blue],
                  isMoving: true,
                ),
              ),
          ],
        ),
      ),
    );
    for (
      var i = 0;
      i < 50 && tester.widgetList<RawImage>(find.byType(RawImage)).length != 8;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    final frames = tester
        .widgetList<RawImage>(find.byType(RawImage))
        .map((w) => w.image!)
        .toList();
    expect(frames, hasLength(8));
    expect(frames.every((image) => image.isCloneOf(frames.first)), true);
    expect(
      FreeformGradientCodec.debugSnapshot['wallpaper_generated'],
      before + 1,
    );
    expect(
      WallpaperMotionClock.shared.debugSnapshot['wallpaper_motion_tickers'],
      1,
    );
    await tester.pumpWidget(const SizedBox());
    expect(
      WallpaperMotionClock.shared.debugSnapshot['wallpaper_motion_owners'],
      0,
    );
    FreeformGradientCodec.clearForTesting();
  });
  testWidgets('eight visible owners share one clock and identical phase', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final clock = WallpaperMotionClock(observeLifecycle: false);
    addTearDown(clock.dispose);
    final calls = List.filled(8, 0);
    final frames = List<Object?>.filled(8, null);
    final leases = [
      for (var i = 0; i < 8; i++)
        clock.acquire(() {
          calls[i]++;
          frames[i] = clock.frame;
        }),
    ];
    for (final lease in leases) {
      lease.setActive(true);
    }
    expect(clock.debugSnapshot['wallpaper_motion_tickers'], 1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 48));
    expect(calls, everyElement(1));
    expect(frames.toSet(), hasLength(1));
    for (final lease in leases) {
      lease.dispose();
    }
    expect(clock.debugSnapshot['wallpaper_motion_tickers'], 0);
    expect(clock.debugSnapshot['wallpaper_motion_owners'], 0);
    await tester.pump(const Duration(seconds: 1));
    expect(calls, everyElement(1));
  });
}
