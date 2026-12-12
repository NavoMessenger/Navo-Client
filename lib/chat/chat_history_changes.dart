class HistoryMergeDelta {
  const HistoryMergeDelta({
    this.structure = false,
    this.content = false,
    this.interaction = false,
  });
  final bool structure, content, interaction;
  bool get changed => structure || content || interaction;
  HistoryMergeDelta combine(HistoryMergeDelta other) => HistoryMergeDelta(
    structure: structure || other.structure,
    content: content || other.content,
    interaction: interaction || other.interaction,
  );
}

/// Weak snapshots avoid retaining evicted messages. Unknown provenance is
/// conservatively treated as changed, never allowed to hide a live update.
class ChatHistoryChanges {
  Expando<Map<String, dynamic>> _payloads = Expando();
  static bool _equal(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.keys.every((key) => b.containsKey(key) && _equal(a[key], b[key]));
    }
    if (a is List && b is List) {
      return a.length == b.length &&
          List.generate(a.length, (i) => i).every((i) => _equal(a[i], b[i]));
    }
    return a == b;
  }

  void remember(Object message, Map<String, dynamic> raw) =>
      _payloads[message] = raw;
  void invalidate() => _payloads = Expando();
  Map<String, dynamic>? payload(Object message) => _payloads[message];

  HistoryMergeDelta compare(Object? previous, Object next) {
    if (previous == null) return const HistoryMergeDelta(structure: true);
    final previousRaw = _payloads[previous];
    final nextRaw = _payloads[next];
    if (previousRaw == null || nextRaw == null)
      return const HistoryMergeDelta(content: true);
    final a = Map<String, dynamic>.of(previousRaw)
      ..remove('_conversationRevision');
    final b = Map<String, dynamic>.of(nextRaw)..remove('_conversationRevision');
    if (_equal(a, b)) return const HistoryMergeDelta();
    final contentA = Map<String, dynamic>.of(a)..remove('interaction_info');
    final contentB = Map<String, dynamic>.of(b)..remove('interaction_info');
    return HistoryMergeDelta(
      content: !_equal(contentA, contentB),
      interaction: !_equal(a['interaction_info'], b['interaction_info']),
    );
  }
}
