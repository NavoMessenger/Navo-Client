import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:navo/tdlib/account_persistence_queue.dart';

void main() {
  test('rapid A to B to A writes finish with the final A snapshot', () async {
    final queue = AccountPersistenceQueue();
    final firstWrite = Completer<void>();
    final persisted = <AccountPersistenceSnapshot>[];

    Future<void> writer(AccountPersistenceSnapshot snapshot) async {
      if (persisted.isEmpty) await firstWrite.future;
      persisted.add(snapshot);
    }

    unawaited(
      queue.enqueue(
        AccountPersistenceSnapshot(slots: const [0, 1], activeSlot: 0),
        writer,
      ),
    );
    unawaited(
      queue.enqueue(
        AccountPersistenceSnapshot(slots: const [0, 1], activeSlot: 1),
        writer,
      ),
    );
    unawaited(
      queue.enqueue(
        AccountPersistenceSnapshot(slots: const [0, 1], activeSlot: 0),
        writer,
      ),
    );

    firstWrite.complete();
    await queue.flush();

    expect(persisted.map((snapshot) => snapshot.activeSlot), [0, 1, 0]);
    expect(persisted.last.slots, [0, 1]);
  });

  test('flush waits for the last queued account write', () async {
    final queue = AccountPersistenceQueue();
    final lastWrite = Completer<void>();
    var flushed = false;

    unawaited(
      queue.enqueue(
        AccountPersistenceSnapshot(slots: const [4, 8], activeSlot: 8),
        (_) => lastWrite.future,
      ),
    );
    final flush = queue.flush().then((_) => flushed = true);

    await Future<void>.delayed(Duration.zero);
    expect(flushed, isFalse);
    lastWrite.complete();
    await flush;
    expect(flushed, isTrue);
  });

  test('snapshot is immutable when the source slot list changes', () async {
    final queue = AccountPersistenceQueue();
    final sourceSlots = <int>[0, 1];
    AccountPersistenceSnapshot? persisted;
    final gate = Completer<void>();

    unawaited(
      queue.enqueue(
        AccountPersistenceSnapshot(slots: sourceSlots, activeSlot: 1),
        (snapshot) async {
          await gate.future;
          persisted = snapshot;
        },
      ),
    );
    sourceSlots
      ..clear()
      ..add(9);
    gate.complete();
    await queue.flush();

    expect(persisted?.slots, [0, 1]);
    expect(() => persisted!.slots.add(2), throwsUnsupportedError);
  });

  test('a later snapshot can repair an earlier failed write', () async {
    final queue = AccountPersistenceQueue();
    final persisted = <int>[];
    final first = queue.enqueue(
      AccountPersistenceSnapshot(slots: const [0], activeSlot: 0),
      (_) => Future<void>.error(StateError('write failed')),
    );
    final second = queue.enqueue(
      AccountPersistenceSnapshot(slots: const [0, 1], activeSlot: 1),
      (snapshot) async => persisted.add(snapshot.activeSlot),
    );

    await expectLater(first, throwsStateError);
    await second;
    await queue.flush();
    expect(persisted, [1]);
  });
}
