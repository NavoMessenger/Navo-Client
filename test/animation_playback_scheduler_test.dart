import 'package:flutter_test/flutter_test.dart';
import 'package:navo/media/animation_playback_scheduler.dart';

void main() {
  test(
    'animation leases admit visible work until the emergency hard limit',
    () {
      final scheduler = AnimationPlaybackScheduler.shared;
      const kind = AnimationPlaybackKind.gif;
      final limit = scheduler.limitFor(kind);
      final leases = <AnimationPlaybackLease>[];

      addTearDown(() {
        for (final lease in leases) {
          lease.release();
        }
      });

      for (var i = 0; i < limit; i++) {
        final lease = scheduler.tryAcquire(kind);
        expect(lease, isNotNull);
        leases.add(lease!);
      }
      expect(scheduler.tryAcquire(kind), isNull);

      leases.first.release();
      final replacement = scheduler.tryAcquire(kind);
      expect(replacement, isNotNull);
      leases.add(replacement!);
    },
  );

  test('TGS leases are independent from video decoder leases', () {
    final scheduler = AnimationPlaybackScheduler.shared;
    final gif = scheduler.tryAcquire(AnimationPlaybackKind.gif);
    final tgs = scheduler.tryAcquire(AnimationPlaybackKind.tgs);
    expect(gif, isNotNull);
    expect(tgs, isNotNull);
    gif!.release();
    tgs!.release();
  });

  test('soft pressure degrades edges while preserving center playback', () {
    final scheduler = AnimationPlaybackScheduler.shared;
    final leases = <AnimationPlaybackLease>[];
    addTearDown(() {
      for (final lease in leases) {
        lease.release();
      }
    });

    final center = scheduler.tryAcquire(
      AnimationPlaybackKind.gif,
      priority: AnimationPlaybackPriority.visibleCenter,
    )!;
    leases.add(center);
    while (leases.length <= scheduler.softLimitFor(AnimationPlaybackKind.gif)) {
      leases.add(scheduler.tryAcquire(AnimationPlaybackKind.gif)!);
    }

    expect(center.quality, AnimationPlaybackQuality.full);
    expect(leases.last.quality, AnimationPlaybackQuality.throttled);
    leases.last.updatePriority(AnimationPlaybackPriority.passive);
    expect(leases.last.quality, AnimationPlaybackQuality.paused);
  });

  test('custom emoji TGS playback is not restricted by normal soft budget', () {
    final scheduler = AnimationPlaybackScheduler.shared;
    final leases = <AnimationPlaybackLease>[];
    final rejectedBefore = scheduler.rejectedFor(
      AnimationPlaybackKind.customEmojiTgs,
    );
    addTearDown(() {
      for (final lease in leases) {
        lease.release();
      }
    });

    expect(
      scheduler.limitFor(AnimationPlaybackKind.customEmojiTgs),
      greaterThan(scheduler.softLimitFor(AnimationPlaybackKind.customEmojiTgs)),
    );
    for (var index = 0; index < 128; index++) {
      final lease = scheduler.tryAcquire(AnimationPlaybackKind.customEmojiTgs);
      expect(lease, isNotNull);
      leases.add(lease!);
    }
    expect(
      scheduler.rejectedFor(AnimationPlaybackKind.customEmojiTgs),
      rejectedBefore,
    );
  });

  test(
    'native decoders share a cap while TGS controllers stay independent',
    () {
      final scheduler = AnimationPlaybackScheduler.shared;
      final leases = <AnimationPlaybackLease>[];
      addTearDown(() {
        for (final lease in leases) {
          lease.release();
        }
      });

      for (var i = 0; i < scheduler.globalLimit; i++) {
        final lease = scheduler.tryAcquire(AnimationPlaybackKind.videoSticker);
        expect(lease, isNotNull);
        leases.add(lease!);
      }
      expect(scheduler.activeTotal, scheduler.globalLimit);
      final customReplacement = scheduler.tryAcquire(
        AnimationPlaybackKind.customEmojiTgs,
      );
      expect(customReplacement, isNotNull);
      leases.add(customReplacement!);
      expect(scheduler.tryAcquire(AnimationPlaybackKind.videoSticker), isNull);
    },
  );
}
