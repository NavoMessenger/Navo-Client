import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/inline_emoji_playback_coordinator.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late InlineEmojiPlaybackCoordinator coordinator;

  setUp(() {
    InlineEmojiPlaybackBudget.shared.setCompact(false);
    coordinator = InlineEmojiPlaybackCoordinator();
  });

  tearDown(() {
    coordinator.dispose();
    InlineEmojiPlaybackBudget.shared.setCompact(false);
  });

  test('all visible glyph placements are granted', () {
    coordinator.update('edge', count: 20, visible: true, distanceToCenter: 400);
    coordinator.update(
      'center',
      count: 20,
      visible: true,
      distanceToCenter: 10,
    );
    coordinator.recomputeNowForTest();

    expect(coordinator.grantFor('center'), 20);
    expect(coordinator.grantFor('edge'), 20);
    expect(coordinator.admittedCount, 40);
    expect(coordinator.staticFallbackCount, 0);
  });

  test('leaving the viewport transfers admission without oversubscription', () {
    coordinator.update('center', count: 8, visible: true, distanceToCenter: 0);
    coordinator.update('edge', count: 8, visible: true, distanceToCenter: 200);
    coordinator.recomputeNowForTest();
    expect(coordinator.grantFor('center'), 8);
    expect(coordinator.grantFor('edge'), 8);

    coordinator.remove('center');
    coordinator.recomputeNowForTest();
    expect(coordinator.grantFor('center'), 0);
    expect(coordinator.grantFor('edge'), 8);
    expect(coordinator.admittedCount, 8);
  });

  test('compact memory budget admits at most four glyphs', () {
    coordinator.update('center', count: 20, visible: true, distanceToCenter: 0);
    coordinator.recomputeNowForTest();
    expect(coordinator.grantFor('center'), 20);

    InlineEmojiPlaybackBudget.shared.setCompact(true);
    coordinator.recomputeNowForTest();
    expect(coordinator.grantFor('center'), 20);
    expect(coordinator.admittedCount, 20);
    expect(coordinator.staticFallbackCount, 0);
  });

  test('repeated occurrences consume one source and bounded placements', () {
    const source = InlineEmojiSourceKey(
      accountSlot: 0,
      fileId: 7,
      format: InlineEmojiSourceFormat.tgs,
      physicalSizeBucket: 32,
    );
    coordinator.updateRegion(
      'repeat',
      visible: true,
      distanceToCenter: 0,
      occurrences: [
        for (var index = 0; index < 100; index++)
          InlineEmojiOccurrenceCandidate(
            source: source,
            distanceToCenter: index.toDouble(),
          ),
      ],
    );
    coordinator.recomputeNowForTest();

    expect(coordinator.admittedSourceCount, 1);
    expect(coordinator.grantForRegion('repeat').placementCount, 100);
    expect(coordinator.staticFallbackCount, 0);
  });

  test('suspension revokes grants and resumes retained candidates', () {
    coordinator.update('visible', count: 6, visible: true, distanceToCenter: 0);
    coordinator.recomputeNowForTest();
    expect(coordinator.grantFor('visible'), 6);

    coordinator.setSuspended(true);
    expect(coordinator.suspended, isTrue);
    expect(coordinator.grantFor('visible'), 0);
    expect(coordinator.candidateOccurrenceCount, 6);

    coordinator.setSuspended(false);
    coordinator.recomputeNowForTest();
    expect(coordinator.grantFor('visible'), 6);
  });
}
