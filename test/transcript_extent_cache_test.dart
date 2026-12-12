import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/transcript_extent_cache.dart';

void main() {
  group('TranscriptExtentCache', () {
    test('prefix offsetBefore sums measured heights with padding', () {
      final cache = TranscriptExtentCache();
      final keys = [ValueKey(0), ValueKey(1), ValueKey(2)];
      cache.setOrder(keys);
      cache.report(keys[0], 100);
      cache.report(keys[1], 200);
      cache.report(keys[2], 50);

      expect(
        cache.offsetBefore(
          2,
          paddingTop: 8,
          fallbackHeight: (_) => 999,
        ),
        8 + 100 + 200,
      );
      expect(
        cache.scrollOffsetForIndex(
          1,
          paddingTop: 8,
          alignment: 0.5,
          viewport: 400,
          maxScrollExtent: 1000,
          fallbackHeight: (_) => 999,
        ),
        0.0, // (8+100)-200 = -92 → clamped to 0
      );
      expect(
        cache.scrollOffsetForIndex(
          2,
          paddingTop: 8,
          alignment: 0.1,
          viewport: 400,
          maxScrollExtent: 1000,
          fallbackHeight: (_) => 999,
        ),
        (8 + 100 + 200) - 40,
      );
    });

    test('scrollOffsetForDesiredTop lands entry top at absolute Y', () {
      final cache = TranscriptExtentCache();
      final keys = [ValueKey(0), ValueKey(1), ValueKey(2)];
      cache.setOrder(keys);
      cache.report(keys[0], 100);
      cache.report(keys[1], 200);
      cache.report(keys[2], 50);

      // before(2) = 8+100+200 = 308; desiredTop 72 → 236
      expect(
        cache.scrollOffsetForDesiredTop(
          2,
          paddingTop: 8,
          desiredTop: 72,
          maxScrollExtent: 1000,
          fallbackHeight: (_) => 999,
        ),
        308 - 72,
      );
      // Undershoot clamps to 0.
      expect(
        cache.scrollOffsetForDesiredTop(
          0,
          paddingTop: 8,
          desiredTop: 200,
          maxScrollExtent: 1000,
          fallbackHeight: (_) => 999,
        ),
        0.0,
      );
    });

    test('scrollOffsetForDesiredTop uses fallback for unmeasured rows', () {
      final cache = TranscriptExtentCache();
      final a = ValueKey('a');
      final b = ValueKey('b');
      final c = ValueKey('c');
      cache.setOrder([a, b, c]);
      cache.report(a, 40);

      expect(
        cache.scrollOffsetForDesiredTop(
          2,
          paddingTop: 0,
          desiredTop: 10,
          maxScrollExtent: 500,
          fallbackHeight: (i) => i == 1 ? 55.0 : 60.0,
        ),
        (40 + 55) - 10,
      );
    });

    test('falls back for unmeasured rows and prunes on setOrder', () {
      final cache = TranscriptExtentCache();
      final a = ValueKey('a');
      final b = ValueKey('b');
      final c = ValueKey('c');
      cache.setOrder([a, b, c]);
      cache.report(a, 40);
      cache.report(c, 60);

      expect(
        cache.offsetBefore(
          2,
          paddingTop: 0,
          fallbackHeight: (i) => i == 1 ? 55.0 : 0,
        ),
        40 + 55,
      );

      cache.setOrder([a, b]);
      expect(cache.hasMeasured(c), isFalse);
      expect(cache.hasMeasured(a), isTrue);
    });

    test('approxIndexAtPixels walks the prefix', () {
      final cache = TranscriptExtentCache();
      final keys = [for (var i = 0; i < 4; i++) ValueKey(i)];
      cache.setOrder(keys);
      for (final k in keys) {
        cache.report(k, 100);
      }
      expect(
        cache.approxIndexAtPixels(
          8 + 250,
          paddingTop: 8,
          fallbackHeight: (_) => 100,
        ),
        2,
      );
    });
  });

  group('officialJumpYOffset / desiredTop', () {
    test('centers short message in content band', () {
      // viewport 800, topInset 60, bottomInset 56 → available 684
      // height 100 → yOffset = (684-100)/2 = 292; desiredTop = 60+292 = 352
      expect(
        officialJumpYOffset(
          viewport: 800,
          topInset: 60,
          bottomInset: 56,
          messageHeight: 100,
        ),
        292,
      );
      expect(
        officialJumpDesiredTop(
          viewport: 800,
          topInset: 60,
          bottomInset: 56,
          messageHeight: 100,
        ),
        352,
      );
    });

    test('tall message clamps yOffset to -2', () {
      expect(
        officialJumpYOffset(
          viewport: 800,
          topInset: 60,
          bottomInset: 56,
          messageHeight: 900,
        ),
        -2,
      );
      expect(
        officialJumpDesiredTop(
          viewport: 800,
          topInset: 60,
          bottomInset: 56,
          messageHeight: 900,
        ),
        58,
      );
    });

    test('ensureVisible-style alignment would mis-place tall rows', () {
      // Documents why jump must use desiredTop, not viewport*alignment.
      const viewport = 800.0;
      const topInset = 60.0;
      const bottomInset = 56.0;
      const height = 400.0;
      final desiredTop = officialJumpDesiredTop(
        viewport: viewport,
        topInset: topInset,
        bottomInset: bottomInset,
        messageHeight: height,
      );
      final wrongAlignment = (desiredTop / viewport).clamp(0.0, 1.0);
      // Flutter ensureVisible: top ≈ a * (viewport - height)
      final ensureVisibleTop = wrongAlignment * (viewport - height);
      expect(ensureVisibleTop, isNot(closeTo(desiredTop, 1)));
      // Correct scroll uses absolute desiredTop directly.
      expect(desiredTop, closeTo(topInset + (684 - height) / 2, 0.01));
    });
  });
}
