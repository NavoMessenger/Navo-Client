import 'dart:collection';

/// Timestamp-only attribution of delayed FrameTiming batches to navigation.
/// No route names, account identifiers or UI content are retained.
class TransitionFrameWindows {
  TransitionFrameWindows({this.capacity = 128}) : assert(capacity > 0);
  final int capacity;
  final _active = <Object, int>{};
  final _finished = Queue<(int, int)>();

  void begin(Object token, int timestamp) => _active[token] = timestamp;
  void end(Object token, int timestamp) {
    final start = _active.remove(token);
    if (start == null) return;
    if (_finished.length == capacity) _finished.removeFirst();
    _finished.add((start, timestamp));
  }

  bool overlaps(int start, int end) =>
      _active.values.any((at) => at <= end) ||
      _finished.any((range) => range.$1 <= end && range.$2 >= start);

  void clear() {
    _active.clear();
    _finished.clear();
  }
}
