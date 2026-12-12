import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/candidate_animation_coordinator.dart';

void main() {
  testWidgets('mobile candidates all remain active while visible', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final coordinator = CandidateAnimationCoordinator();
    addTearDown(coordinator.dispose);

    coordinator.update(
      'gif-far',
      kind: CandidateAnimationKind.gif,
      visible: true,
      distanceToCenter: 90,
    );
    coordinator.update(
      'gif-near',
      kind: CandidateAnimationKind.gif,
      visible: true,
      distanceToCenter: 4,
    );
    for (var i = 0; i < 4; i++) {
      coordinator.update(
        'webm-$i',
        kind: CandidateAnimationKind.videoSticker,
        visible: true,
        distanceToCenter: i * 10,
      );
    }
    await tester.pump();
    await tester.pump();

    expect(coordinator.isActive('gif-near'), isTrue);
    expect(coordinator.isActive('gif-far'), isTrue);
    expect(coordinator.isActive('webm-0'), isTrue);
    expect(coordinator.isActive('webm-1'), isTrue);
    expect(coordinator.isActive('webm-2'), isTrue);
    expect(coordinator.isActive('webm-3'), isTrue);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('desktop admits every visible GIF and video sticker', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    final coordinator = CandidateAnimationCoordinator();
    addTearDown(coordinator.dispose);

    for (var i = 0; i < 5; i++) {
      coordinator.update(
        'gif-$i',
        kind: CandidateAnimationKind.gif,
        visible: true,
        distanceToCenter: i.toDouble(),
      );
      coordinator.update(
        'webm-$i',
        kind: CandidateAnimationKind.videoSticker,
        visible: true,
        distanceToCenter: i.toDouble(),
      );
    }
    await tester.pump();
    await tester.pump();

    expect(List.generate(5, (i) => coordinator.isActive('gif-$i')), [
      true,
      true,
      true,
      true,
      true,
    ]);
    expect(List.generate(5, (i) => coordinator.isActive('webm-$i')), [
      true,
      true,
      true,
      true,
      true,
    ]);
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('disabled coordinator releases every candidate immediately', (
    tester,
  ) async {
    await tester.pumpWidget(const SizedBox());
    final coordinator = CandidateAnimationCoordinator();
    addTearDown(coordinator.dispose);
    coordinator.update(
      'gif',
      kind: CandidateAnimationKind.gif,
      visible: true,
      distanceToCenter: 0,
    );
    await tester.pump();
    await tester.pump();
    expect(coordinator.isActive('gif'), isTrue);

    coordinator.setEnabled(false);
    await tester.pump();
    expect(coordinator.isActive('gif'), isFalse);
  });

  testWidgets(
    'visible overlay candidate stays active when geometry is unavailable',
    (tester) async {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      final coordinator = CandidateAnimationCoordinator();
      addTearDown(coordinator.dispose);
      var active = false;
      await tester.pumpWidget(
        Directionality(
          textDirection: TextDirection.ltr,
          child: SizedBox(
            width: 80,
            height: 80,
            child: CandidatePlaybackRegion(
              coordinator: coordinator,
              candidateId: 'overlay-gif',
              kind: CandidateAnimationKind.gif,
              builder: (_, value) {
                active = value;
                return const SizedBox.expand();
              },
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump();
      expect(coordinator.isActive('overlay-gif'), isTrue);
      expect(active, isTrue);
    },
  );
}
