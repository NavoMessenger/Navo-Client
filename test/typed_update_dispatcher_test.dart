import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/typed_update_dispatcher.dart';
import 'package:navo/tdlib/td_client.dart';

void main() {
  test(
    'closing also completes empty-topic streams and future listeners',
    () async {
      final bus = TypedUpdateDispatcher<String>((event) => event);
      final done = Completer<void>();
      bus
          .watch(types: {})
          .listen(
            (_) => fail('empty topic received data'),
            onDone: done.complete,
          );
      bus.close();
      await done.future;
      expect(await bus.stream.toList(), isEmpty);
      expect(() => bus.add('closed'), throwsStateError);
    },
  );
  test(
    'typed and wildcard subscribers keep registration order and synchronous delivery',
    () async {
      final bus = TypedUpdateDispatcher<String>((event) => event);
      final events = <String>[];
      final first = bus
          .watch(types: {'file'})
          .listen((_) => events.add('first'));
      final all = bus.stream.listen((_) => events.add('all'));
      final last = bus
          .watch(types: {'file', 'message'})
          .listen((_) => events.add('last'));
      bus.add('file');
      expect(events, ['first', 'all', 'last']);
      events.clear();
      bus.add('message');
      expect(events, ['all', 'last']);
      await first.cancel();
      await all.cancel();
      await last.cancel();
      expect(bus.debugSnapshot['listeners'], 0);
      expect(bus.debugSnapshot['topics'], 0);
    },
  );

  test(
    'pause, cancellation during delivery, and mutable input sets are safe',
    () async {
      final bus = TypedUpdateDispatcher<String>((event) => event);
      final received = <String>[];
      late StreamSubscription<String> second;
      final first = bus.stream.listen((_) => unawaited(second.cancel()));
      final selection = {'file'};
      second = bus.watch(types: selection).listen(received.add);
      selection.clear();
      bus.add('file');
      expect(received, isEmpty);
      await first.cancel();
      final paused = bus.watch(types: {'file'}).listen(received.add)..pause();
      bus.add('file');
      bus.add('ignored');
      bus.add('file');
      expect(received, isEmpty);
      paused.resume();
      await Future<void>.delayed(Duration.zero);
      expect(received, ['file', 'file']);
      await paused.cancel();
      expect(bus.debugSnapshot['topics'], 0);
    },
  );

  test('file traffic does not invoke unrelated consumers', () async {
    final bus = TypedUpdateDispatcher<String>((event) => event);
    var calls = 0;
    final subscriptions = [
      for (var i = 0; i < 100; i++)
        bus.watch(types: {'topic-$i'}).listen((_) => calls++),
      bus.watch(types: {'file'}).listen((_) => calls++),
    ];
    for (var i = 0; i < 1000; i++) {
      bus.add('file');
    }
    expect(calls, 1000);
    expect(bus.debugSnapshot['deliveries'], 1000);
    for (final subscription in subscriptions) {
      await subscription.cancel();
    }
  });

  test(
    'TDLib preserves all-account routing, active-only routing and local corrections',
    () async {
      final td = TdClient.forTesting(
        clients: {0: 10, 1: 11},
        activeSlot: 0,
        query: (_, _) async => {'@type': 'ok'},
      );
      final all = <TdScopedUpdate>[];
      final active = <Map<String, dynamic>>[];
      final subscriptions = [
        td.subscribeAll(types: {'updateFile'}).listen(all.add),
        td.subscribe(types: {'updateFile'}).listen(active.add),
      ];
      for (final client in [10, 11]) {
        td.applyUpdateForTesting({
          '@type': 'updateFile',
          '@client_id': client,
          'file': {'id': 1},
        });
      }
      expect(all.map((event) => event.slot), [0, 1]);
      expect(active, hasLength(1));
      td.emitLocalUpdate(
        {
          '@type': 'updateFile',
          'file': {'id': 2},
        },
        sourceSlot: 0,
        sourceClientId: 10,
      );
      await Future<void>.delayed(Duration.zero);
      expect(all, hasLength(3));
      expect(active, hasLength(2));
      for (final subscription in subscriptions) {
        await subscription.cancel();
      }
    },
  );
}
