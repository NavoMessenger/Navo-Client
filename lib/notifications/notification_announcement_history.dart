/// A removed TDLib group or entry can come back when space opens in the
/// active list. Keep its high-water mark for the lifetime of the TDLib client.
/// Groups advance independently because their delayed updates can interleave.
class NotificationAnnouncementHistory {
  final _highest = <(int, int), int>{};
  final _restored = <(int, String, int), int>{};

  void restore(int accountSlot, String accountKey, int groupId, int id) {
    final key = (accountSlot, accountKey, groupId);
    if (id > (_restored[key] ?? 0)) _restored[key] = id;
  }

  bool wasRestored(int accountSlot, String accountKey, int groupId, int id) =>
      id <= (_restored[(accountSlot, accountKey, groupId)] ?? 0);

  void observe(int clientId, int groupId, Iterable<int> ids) {
    final key = (clientId, groupId);
    var highest = _highest[key] ?? 0;
    for (final id in ids) {
      if (id > highest) highest = id;
    }
    if (highest > 0) _highest[key] = highest;
  }

  Set<int> newAdditions(
    int clientId,
    int groupId, {
    required Iterable<int> added,
    required Iterable<int> removed,
  }) {
    observe(clientId, groupId, removed);
    final highest = _highest[(clientId, groupId)] ?? 0;
    final fresh = {
      for (final id in added)
        if (id > highest) id,
    };
    observe(clientId, groupId, fresh);
    return fresh;
  }

  void removeClient(int clientId) {
    _highest.removeWhere((key, _) => key.$1 == clientId);
  }

  void clear() {
    _highest.clear();
    _restored.clear();
  }
}
