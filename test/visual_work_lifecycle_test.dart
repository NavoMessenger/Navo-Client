import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/app/visual_activity.dart';
import 'package:navo/app/visual_resource_admission.dart';
import 'package:navo/chat/custom_emoji_frame_cache.dart';
import 'package:navo/chat/inline_emoji_warmup_queue.dart';
import 'package:navo/components/viewport_visibility.dart';

void main() {
  testWidgets('stable-frame wait explicitly advances every recovery frame', (
    tester,
  ) async {
    var completed = false;
    unawaited(waitForVisualFrames(2).then((_) => completed = true));

    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pump();
    expect(completed, isFalse);
    expect(tester.binding.hasScheduledFrame, isTrue);
    await tester.pump();
    expect(completed, isTrue);
  });

  test('released work cannot be resurrected by a late update', () {
    final lease = VisualWorkLease();
    const visible = VisualActivityState(
      foreground: true,
      pageActive: true,
      inViewport: true,
      mounted: true,
    );
    lease.update(visible);
    expect(lease.active, isTrue);
    lease.release();
    lease.update(visible);
    expect(lease.active, isFalse);
  });

  test('visual admission notifies mounted media when recovery reopens it', () {
    final admission = VisualResourceAdmission.shared;
    admission.setOpen(true);
    var notifications = 0;
    void listener() => notifications++;
    admission.addListener(listener);
    admission.setOpen(false);
    admission.setOpen(false);
    admission.setOpen(true);
    admission.removeListener(listener);
    expect(notifications, 2);
    expect(admission.isOpen, isTrue);
  });

  testWidgets(
    'shared clock keeps 30fps and stops without demand or in background',
    (tester) async {
      final clock = AnimationFrameClock.shared;
      clock.releaseAll();
      clock.setFrameRateLimit(30);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      var frames = 0;
      final cancel = clock.subscribe((_) => frames++);
      await tester.pump();
      for (var i = 0; i < 60; i++) {
        await tester.pump(const Duration(microseconds: 16667));
      }
      expect(frames, inInclusiveRange(29, 31));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final before = frames;
      await tester.pump(const Duration(seconds: 3));
      expect(frames, before);
      expect(clock.debugSnapshot['running'], 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 34));
      expect(frames, greaterThan(before));
      cancel();
      expect(clock.listenerCount, 0);
      expect(clock.debugSnapshot['running'], 0);
    },
  );

  testWidgets(
    'queued preparation waits in background and cancellation allocates nothing',
    (tester) async {
      final queue = InlineEmojiWarmupQueue.shared;
      queue.clear();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      var called = 0;
      final cancelled = queue.enqueue(() async {
        called += 100;
      });
      queue.enqueue(() async {
        called++;
      });
      cancelled.cancel();
      await tester.pump(const Duration(seconds: 1));
      expect(called, 0);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump(const Duration(milliseconds: 80));
      expect(called, 1);
      expect(queue.pendingCount, 0);
      queue.clear();
    },
  );

  testWidgets(
    'visible content keeps its viewport registration across screen lock',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      var visible = false;
      await tester.pumpWidget(
        MaterialApp(
          home: ViewportVisibility(
            onVisibilityChanged: (value) => visible = value,
            builder: (_, active) => Text('active:$active'),
          ),
        ),
      );
      await tester.pump();
      expect(find.text('active:true'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(visible, isTrue);
      expect(find.text('active:true'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(find.text('active:true'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'desktop inactive focus transition keeps visible animation active',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      var visible = false;
      await tester.pumpWidget(
        MaterialApp(
          home: ViewportVisibility(
            onVisibilityChanged: (value) => visible = value,
            builder: (_, active) => Text('active:$active'),
          ),
        ),
      );
      await tester.pump();
      expect(visible, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      await tester.pump();
      expect(visible, isTrue);
      expect(find.text('active:true'), findsOneWidget);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'transparent route keeps background active; opaque route pauses it',
    (tester) async {
      final navigator = GlobalKey<NavigatorState>();
      var visible = false;
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: navigator,
          home: ViewportVisibility(
            onVisibilityChanged: (value) => visible = value,
            builder: (_, active) => const ColoredBox(color: Colors.blue),
          ),
        ),
      );
      await tester.pump();
      expect(visible, isTrue);
      navigator.currentState!.push(
        PageRouteBuilder<void>(
          opaque: false,
          pageBuilder: (_, _, _) => const Center(child: Text('overlay')),
        ),
      );
      await tester.pumpAndSettle();
      expect(visible, isTrue);
      navigator.currentState!.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('opaque')),
        ),
      );
      await tester.pumpAndSettle();
      expect(visible, isFalse);
      navigator.currentState!.pop();
      await tester.pumpAndSettle();
      expect(visible, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
