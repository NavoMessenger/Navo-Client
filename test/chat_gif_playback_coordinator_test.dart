import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/chat_gif_playback_coordinator.dart';

void main() {
  test('chat scrolling defers work without suspending visible media', () {
    final source = File('lib/chat/chat_view.dart').readAsStringSync();
    final scrollHandlers = source.substring(
      source.indexOf('  void _onTranscriptScrollActivity('),
      source.indexOf('  @override\n  void didChangeAppLifecycleState('),
    );
    expect(scrollHandlers, isNot(contains('setSuspended')));
    expect(scrollHandlers, contains('setHistoryHydrationPaused(true)'));
    expect(scrollHandlers, contains('setAutoTranslateScrolling(true)'));
  });

  for (final isGif in [true, false]) {
    testWidgets('visible media stays active during drag (GIF: $isGif)', (
      tester,
    ) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final coordinator = ChatGifPlaybackCoordinator();
      addTearDown(coordinator.dispose);
      var active = false;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: ListView(
            cacheExtent: 2000,
            children: [
              SizedBox(
                height: 200,
                child: ChatMessagePlaybackRegion(
                  coordinator: coordinator,
                  candidateId: 'media',
                  fileId: 7,
                  isGif: isGif,
                  builder: (_, animationsActive, gifActive) {
                    active = isGif ? gifActive : animationsActive;
                    return const SizedBox.expand();
                  },
                ),
              ),
              const SizedBox(height: 1500),
            ],
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(active, isTrue);
      final gesture = await tester.startGesture(const Offset(100, 160));
      await gesture.moveBy(const Offset(0, -40));
      await tester.pump();
      await tester.pump();
      expect(active, isTrue);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(active, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(active, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(active, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      expect(active, isTrue);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      await tester.pump();
      expect(active, isTrue);
      await tester.drag(find.byType(ListView), const Offset(0, -500));
      await tester.pumpAndSettle();
      expect(active, isFalse);
      await tester.drag(find.byType(ListView), const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(active, isTrue);
      await tester.pumpWidget(const SizedBox());
    });
  }

  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('mobile keeps every visible GIF active', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final coordinator = ChatGifPlaybackCoordinator();
    addTearDown(coordinator.dispose);

    coordinator.update('edge', fileId: 1, visible: true, distanceToCenter: 80);
    coordinator.update('center', fileId: 2, visible: true, distanceToCenter: 5);
    coordinator.update('other', fileId: 3, visible: true, distanceToCenter: 40);
    await tester.pump();

    expect(coordinator.activeCount, 3);
    expect(coordinator.isActive('center'), isTrue);
    expect(coordinator.isActive('edge'), isTrue);
    expect(coordinator.isActive('other'), isTrue);

    // Rebuild/geometry changes must not rotate a still-visible decoder.
    coordinator.update(
      'center',
      fileId: 2,
      visible: true,
      distanceToCenter: 100,
    );
    coordinator.update('other', fileId: 3, visible: true, distanceToCenter: 0);
    await tester.pump();
    expect(coordinator.isActive('center'), isTrue);
    expect(coordinator.isActive('other'), isTrue);

    coordinator.remove('center');
    await tester.pump();
    expect(coordinator.isActive('other'), isTrue);
    expect(coordinator.activeCount, 2);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('desktop admits every visible GIF without rotating them', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final coordinator = ChatGifPlaybackCoordinator();
    addTearDown(coordinator.dispose);

    for (var i = 0; i < 10; i++) {
      coordinator.update(
        i,
        fileId: i + 1,
        visible: true,
        distanceToCenter: i.toDouble(),
      );
    }
    await tester.pump();

    expect(coordinator.registeredCount, 10);
    expect(coordinator.activeCount, 10);
    expect(coordinator.isActive(0), isTrue);
    expect(coordinator.isActive(1), isTrue);

    for (var i = 0; i < 10; i++) {
      coordinator.update(
        i,
        fileId: i + 1,
        visible: true,
        distanceToCenter: 10 - i.toDouble(),
      );
    }
    await tester.pump();
    expect(coordinator.isActive(0), isTrue);
    expect(coordinator.isActive(1), isTrue);
    expect(coordinator.activeCount, 10);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('visible GIF stays registered without measurable scroll box', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final coordinator = ChatGifPlaybackCoordinator();
    addTearDown(coordinator.dispose);
    var active = false;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 80,
          height: 80,
          child: ChatGifPlaybackRegion(
            coordinator: coordinator,
            candidateId: 'gif',
            fileId: 7,
            builder: (_, __, value) {
              active = value;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump();
    expect(coordinator.registeredCount, 1);
    expect(coordinator.activeCount, 1);
    expect(active, isTrue);
  });

  testWidgets('suspension revokes playback but preserves visible candidates', (
    tester,
  ) async {
    final coordinator = ChatGifPlaybackCoordinator();
    addTearDown(coordinator.dispose);
    coordinator.update('gif', fileId: 7, visible: true, distanceToCenter: 0);
    await tester.pump();
    expect(coordinator.isActive('gif'), isTrue);

    coordinator.setSuspended(true);
    expect(coordinator.suspended, isTrue);
    expect(coordinator.activeCount, 0);
    expect(coordinator.registeredCount, 1);

    coordinator.setSuspended(false);
    await tester.pump();
    expect(coordinator.isActive('gif'), isTrue);
  });

  testWidgets('non-GIF message uses a static frame while suspended', (
    tester,
  ) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    final coordinator = ChatGifPlaybackCoordinator();
    addTearDown(coordinator.dispose);
    var active = false;
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: SizedBox(
          width: 80,
          height: 80,
          child: ChatMessagePlaybackRegion(
            coordinator: coordinator,
            candidateId: 'tgs',
            fileId: 8,
            isGif: false,
            builder: (_, animationsActive, __) {
              active = animationsActive;
              return const SizedBox.expand();
            },
          ),
        ),
      ),
    );
    await tester.pump();
    expect(active, isTrue);
    coordinator.setSuspended(true);
    await tester.pump();
    expect(active, isFalse);
  });
}
