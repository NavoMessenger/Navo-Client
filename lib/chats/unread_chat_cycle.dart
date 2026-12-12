/// Tracks chat identities, not offsets: rows can move or become read between taps.
class UnreadChatCycle {
  final Set<int> _visited = {};

  int? candidate(Iterable<int> unreadIds) {
    for (final id in unreadIds) {
      if (!_visited.contains(id)) return id;
    }
    return null;
  }

  bool get hasVisited => _visited.isNotEmpty;
  void didLocate(int id) => _visited.add(id);
  void reset() => _visited.clear();
}
