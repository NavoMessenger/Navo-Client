import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'td_bindings.dart';
import 'td_update_batch.dart';

/// Runs on its own isolate: opens its own handle to the (process-global)
/// tdjson library and pumps every incoming event back to the main isolate.
/// Events are decoded here so the main isolate never pays for JSON parsing
/// during TDLib bursts (login sync, file progress, …).
Future<void> tdReceiveEntry(SendPort toMain) async {
  final bindings = TdBindings.open();
  final acknowledgements = ReceivePort();
  const activeWait = 0.2;
  final idleWait = Platform.isMacOS ? 1.0 : activeWait;
  var wait = activeWait;
  var stopRequested = false;
  Completer<void>? ack;
  final controlSubscription = acknowledgements.listen((message) {
    if (message == false) stopRequested = true;
    final pendingAck = ack;
    if (pendingAck != null && !pendingAck.isCompleted) pendingAck.complete();
  });
  toMain.send(acknowledgements.sendPort);
  try {
    while (!stopRequested) {
      // td_receive wakes as soon as TDLib queues an event. A longer timeout
      // saves idle wakeups, while any incoming event restores the short wait
      // before the next read, including when the last client reports closed.
      final first = bindings.receive(wait);
      if (first == null) {
        wait = idleWait;
        await Future<void>.delayed(Duration.zero);
        continue;
      }
      wait = activeWait;

      final batchBuilder = TdUpdateBatchBuilder();
      final batchTimer = Stopwatch()..start();

      batchBuilder.addRaw(first);
      while (!batchBuilder.isFull(batchTimer.elapsed)) {
        final event = bindings.receive(0.0);
        if (event == null) break;
        batchBuilder.addRaw(event);
      }

      final batch = batchBuilder.take();
      ack = Completer<void>();
      toMain.send([DateTime.now().microsecondsSinceEpoch, batch]);

      // Backpressure: at most one decoded batch can be queued in the main
      // isolate. TDLib retains subsequent updates until the UI acknowledges.
      await ack.future;
      ack = null;
    }
  } finally {
    await controlSubscription.cancel();
    acknowledgements.close();
  }
}
