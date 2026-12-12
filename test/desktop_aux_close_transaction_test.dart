import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:navo/desktop_aux/desktop_aux_close_transaction.dart';

void main() {
  test(
    'a lost close reply cannot cancel native retirement that already started',
    () async {
      final transaction = DesktopAuxCloseTransaction();
      final closed = transaction.begin();
      var released = false;
      final waiter = closed.then((_) => released = true);
      transaction.retire();
      transaction.cancel();
      await Future<void>.delayed(Duration.zero);
      expect(released, isFalse);
      expect(transaction.requested, isTrue);
      transaction.complete();
      await waiter;
      expect(released, isTrue);
    },
  );

  test(
    'close acknowledgement fences reuse until native destruction completes',
    () async {
      final transaction = DesktopAuxCloseTransaction();
      final closed = transaction.begin();
      expect(transaction.begin(), same(closed));
      var canReuse = false;
      final waitingOpen = closed.then((_) => canReuse = true);
      await Future<void>.delayed(Duration.zero);
      expect(transaction.requested, isTrue);
      expect(canReuse, isFalse);
      transaction.complete();
      await waitingOpen;
      expect(canReuse, isTrue);
      expect(
        transaction.requested,
        isTrue,
      ); // A user close, not startup failure.
    },
  );
  test(
    'failed close releases the fence and permits a subsequent close',
    () async {
      final transaction = DesktopAuxCloseTransaction();
      final first = transaction.begin();
      transaction.cancel();
      await first;
      expect(transaction.requested, isFalse);
      final next = transaction.begin();
      expect(next, isNot(same(first)));
      transaction.complete();
      await next;
    },
  );
  test(
    'resource teardown waits for host acknowledgement, stale close is rejected',
    () async {
      final acknowledgement = Completer<bool>();
      final events = <String>[];
      final close = runDesktopAuxCloseTransaction(
        begin: () => acknowledgement.future,
        close: () async => events.add('hide and drain'),
        cancel: () async => events.add('cancel'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(events, isEmpty);
      acknowledgement.complete(false);
      await close;
      expect(events, isEmpty);
      await runDesktopAuxCloseTransaction(
        begin: () async => true,
        close: () async => events.add('hide and drain'),
        cancel: () async => events.add('cancel'),
      );
      expect(events, ['hide and drain']);
    },
  );
  test(
    'teardown failure cancels its host fence without masking the original error',
    () async {
      final failure = StateError('hide failed');
      var cancelled = false;
      await expectLater(
        runDesktopAuxCloseTransaction(
          begin: () async => true,
          close: () async => throw failure,
          cancel: () async {
            cancelled = true;
            throw StateError('peer closed');
          },
        ),
        throwsA(same(failure)),
      );
      expect(cancelled, isTrue);
    },
  );
}
