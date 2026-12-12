import 'package:flutter_test/flutter_test.dart';
import 'package:navo/ads/video_interstitial_controller.dart';

void main() {
  group('VideoAdSessionTracker', () {
    test('pre-roll shows once per session across surface switches', () {
      var now = DateTime(2026);
      final t = VideoAdSessionTracker(clock: () => now);
      t.enter(1);
      expect(t.preRollShown(1), isFalse);
      t.markPreRollShown(1);
      expect(t.preRollShown(1), isTrue);

      // 模式切换：新播放面 enter，会话未结束 → 不再展示。
      t.enter(1);
      expect(t.preRollShown(1), isTrue);
      // 旧面关闭（交接），计数仍在 → 标记保留。
      t.leave(1);
      expect(t.preRollShown(1), isTrue);
      // 新面也关闭（真正退出）→ 4 秒后清除，重新打开可再展示。
      t.leave(1);
      expect(t.preRollShown(1), isTrue);
      now = now.add(const Duration(seconds: 5));
      expect(t.preRollShown(1), isFalse);
    });

    test('post-roll is independent from pre-roll within a session', () {
      var now = DateTime(2026);
      final t = VideoAdSessionTracker(clock: () => now);
      t.enter(7);
      t.markPreRollShown(7);
      expect(t.postRollShown(7), isFalse);
      t.markPostRollShown(7);
      expect(t.postRollShown(7), isTrue);
      // 会话结束清除两种标记。
      t.leave(7);
      now = now.add(const Duration(seconds: 5));
      expect(t.preRollShown(7), isFalse);
      expect(t.postRollShown(7), isFalse);
    });

    test('re-entering before the clear delay keeps the session flags', () {
      var now = DateTime(2026);
      final t = VideoAdSessionTracker(clock: () => now);
      t.enter(3);
      t.markPreRollShown(3);
      t.leave(3); // 短暂关闭
      t.enter(3); // 4 秒内重新打开（模式切换交接）
      now = now.add(const Duration(seconds: 5));
      expect(t.preRollShown(3), isTrue); // 标记未被清除
      t.leave(3);
      now = now.add(const Duration(seconds: 5));
      expect(t.preRollShown(3), isFalse);
    });

    test('leave without enter clears after the delay', () {
      var now = DateTime(2026);
      final t = VideoAdSessionTracker(clock: () => now);
      t.leave(9);
      now = now.add(const Duration(seconds: 5));
      expect(t.preRollShown(9), isFalse);
      expect(t.postRollShown(9), isFalse);
    });
  });
}
