import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/chats/chat_list_load_singleflight.dart';
import 'package:navo/chats/chat_list_perf.dart';

void main() {
  setUp(ChatListLoadSingleflight.resetForTesting);

  test('shares an in-flight load for the same account and list', () async {
    final gate = Completer<int>();
    var calls = 0;
    Future<int> load() {
      calls++;
      return gate.future;
    }

    final first = ChatListLoadSingleflight.run<int>(
      slot: 2,
      listKey: 'main',
      load: load,
    );
    final second = ChatListLoadSingleflight.run<int>(
      slot: 2,
      listKey: 'main',
      load: load,
    );

    expect(calls, 1);
    expect(ChatListLoadSingleflight.inFlightCount, 1);
    gate.complete(42);
    expect(await Future.wait([first, second]), [42, 42]);
    expect(ChatListLoadSingleflight.inFlightCount, 0);
  });

  test('does not merge different accounts or list keys', () async {
    var calls = 0;
    Future<int> load() async => ++calls;

    final values = await Future.wait([
      ChatListLoadSingleflight.run<int>(slot: 0, listKey: 'main', load: load),
      ChatListLoadSingleflight.run<int>(slot: 1, listKey: 'main', load: load),
      ChatListLoadSingleflight.run<int>(
        slot: 0,
        listKey: 'folder:7',
        load: load,
      ),
    ]);

    expect(values.toSet(), {1, 2, 3});
  });

  test('removes failed operations so retry can run', () async {
    var calls = 0;
    Future<int> load() async {
      calls++;
      if (calls == 1) throw StateError('temporary');
      return 9;
    }

    await expectLater(
      ChatListLoadSingleflight.run<int>(slot: 0, listKey: 'main', load: load),
      throwsStateError,
    );
    expect(
      await ChatListLoadSingleflight.run<int>(
        slot: 0,
        listKey: 'main',
        load: load,
      ),
      9,
    );
  });

  test('records cooperative background scheduling metrics in debug', () {
    ChatListPerf.reset();

    ChatListPerf.recordInteractiveLoad();
    ChatListPerf.recordBackgroundBatch(const Duration(milliseconds: 12));
    ChatListPerf.recordBackgroundYield();

    expect(ChatListPerf.interactiveLoads, 1);
    expect(ChatListPerf.backgroundBatches, 1);
    expect(ChatListPerf.backgroundYields, 1);
    expect(ChatListPerf.backgroundWork, const Duration(milliseconds: 12));
  });
}
