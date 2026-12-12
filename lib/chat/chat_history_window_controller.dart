import 'dart:math' as math;

/// Computes the part of a transcript that should remain in the in-memory
/// window.  TDLib remains the source of truth; discarded rows are fetched
/// again when the user scrolls back to that boundary.
class ChatHistoryWindowController {
  const ChatHistoryWindowController({
    this.maxMessages = 400,
    this.buffer = 120,
  });

  final int maxMessages;
  final int buffer;

  /// Returns the last retained index after older rows were prepended.
  int olderRetainEnd({
    required int length,
    required int? visibleMaxIndex,
    required Set<int> protectedIndexes,
  }) {
    if (length <= maxMessages) return length;
    final visibleEnd = visibleMaxIndex == null
        ? maxMessages - 1
        : visibleMaxIndex + buffer;
    var end = visibleEnd.clamp(0, length - 1) + 1;
    end = math.max(1, math.min(end, maxMessages));
    for (final index in protectedIndexes) {
      if (index >= 0 && index < length) end = math.max(end, index + 1);
    }
    return end.clamp(1, length);
  }

  /// Returns the first retained index after newer rows were appended.
  int newerRetainStart({
    required int length,
    required int? visibleMinIndex,
    required Set<int> protectedIndexes,
  }) {
    if (length <= maxMessages) return 0;
    final visibleStart = visibleMinIndex == null
        ? length - maxMessages
        : visibleMinIndex - buffer;
    var start = visibleStart.clamp(0, length - 1);
    // The newer-boundary path normally runs near the tail.  If called without
    // a near-tail viewport, retain at most maxMessages rather than allowing a
    // long suffix to grow without bound.
    start = math.max(start, length - maxMessages);
    for (final index in protectedIndexes) {
      if (index >= 0 && index < start) start = index;
    }
    return start.clamp(0, length - 1);
  }
}
