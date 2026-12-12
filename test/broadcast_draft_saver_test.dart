import 'package:flutter_test/flutter_test.dart';
import 'package:navo/broadcast/broadcast_draft_saver.dart';

void main() {
  testWidgets(
    'rapid edits save once after 300ms and flush immediately at navigation',
    (tester) async {
      var writes = 0;
      final saver = BroadcastDraftSaver(() => writes++);
      addTearDown(saver.close);
      saver.schedule();
      await tester.pump(const Duration(milliseconds: 100));
      saver.schedule();
      await tester.pump(const Duration(milliseconds: 299));
      expect(writes, 0);
      await tester.pump(const Duration(milliseconds: 1));
      expect(writes, 1);
      saver.schedule();
      saver.flush();
      expect(writes, 2);
      await tester.pump(const Duration(seconds: 1));
      expect(writes, 2);
    },
  );
  testWidgets('closing flushes latest edit and cancels stale timer', (
    tester,
  ) async {
    var writes = 0;
    final saver = BroadcastDraftSaver(() => writes++);
    saver.schedule();
    saver.close();
    expect(writes, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(writes, 1);
  });
}
