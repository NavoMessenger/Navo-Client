import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/custom_emoji_frame_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'shared animation clock starts only while visible clients subscribe',
    (tester) async {
      final clock = AnimationFrameClock.shared;
      clock.releaseAll();
      var ticks = 0;
      final cancel = clock.subscribe((_) => ticks++);
      expect(clock.listenerCount, 1);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 80));
      expect(ticks, greaterThan(0));
      cancel();
      expect(clock.listenerCount, 0);
      expect(clock.debugSnapshot['running'], 0);
    },
  );
}
