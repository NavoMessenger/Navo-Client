import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chat/inline_emoji_warmup_queue.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  tearDown(InlineEmojiWarmupQueue.shared.clear);

  test(
    'starts immediately, bounds active work and skips cancelled rows',
    () async {
      final queue = InlineEmojiWarmupQueue.shared;
      final started = <int>[];
      final releaseFirst = Completer<void>();
      final releaseSecond = Completer<void>();
      queue.enqueue(() async {
        started.add(1);
        await releaseFirst.future;
      });
      queue.enqueue(() async {
        started.add(2);
        await releaseSecond.future;
      });
      final cancelled = queue.enqueue(() async => started.add(3));
      queue.enqueue(() async => started.add(4));
      cancelled.cancel();

      await Future<void>.delayed(Duration.zero);
      expect(started, [1, 2]);
      expect(queue.pendingCount, 1);
      releaseSecond.complete();
      await Future<void>.delayed(Duration.zero);
      expect(started, [1, 2, 4]);
      expect(queue.pendingCount, 0);
      releaseFirst.complete();
    },
  );
}
