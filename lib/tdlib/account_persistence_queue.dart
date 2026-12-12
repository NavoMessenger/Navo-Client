import 'dart:async';

class AccountPersistenceSnapshot {
  AccountPersistenceSnapshot({
    required Iterable<int> slots,
    required this.activeSlot,
  }) : slots = List<int>.unmodifiable(slots);

  final List<int> slots;
  final int activeSlot;
}

typedef AccountPersistenceWriter =
    Future<void> Function(AccountPersistenceSnapshot snapshot);

/// Serializes account preference writes while preserving the state captured
/// at the call site. A failed write is reported to its caller but does not
/// prevent a later snapshot from being persisted.
class AccountPersistenceQueue {
  Future<void> _tail = Future<void>.value();

  Future<void> enqueue(
    AccountPersistenceSnapshot snapshot,
    AccountPersistenceWriter writer,
  ) {
    final previous = _tail;
    final queued = () async {
      try {
        await previous;
      } catch (_) {
        // A newer complete snapshot can repair a failed earlier write.
      }
      await writer(snapshot);
    }();
    _tail = queued;
    return queued;
  }

  Future<void> flush() => _tail;
}
