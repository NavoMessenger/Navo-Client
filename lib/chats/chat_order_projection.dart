/// Reuses a valid order while replacing every row with its current model.
/// Membership/rank changes still use the caller's exact comparator.
List<T> projectChatOrder<T, K>({
  required List<T> candidates,
  required List<T> previous,
  required K Function(T) identity,
  required Comparator<T> compare,
}) {
  if (candidates.length == previous.length) {
    final current = {for (final item in candidates) identity(item): item};
    final ordered = <T>[];
    for (final item in previous) {
      final replacement = current.remove(identity(item));
      if (replacement == null) break;
      if (ordered.isNotEmpty && compare(ordered.last, replacement) > 0) break;
      ordered.add(replacement);
    }
    if (ordered.length == candidates.length) return ordered;
  }
  return candidates..sort(compare);
}
