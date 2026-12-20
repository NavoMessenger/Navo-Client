import 'dart:ui';

/// Per transcript, transient and content-free. Neither history ingestion nor
/// delivery receipts enqueue an entrance. Stable row IDs survive server acks.
class LiveMessageMotion {
  LiveMessageMotion({Duration Function()? now}) : _now = now ?? _elapsed;
  static final _watch = Stopwatch()..start();
  static Duration _elapsed() => _watch.elapsed;
  final Duration Function() _now;
  final _local = <int, (Duration, Offset?)>{};
  final _rows = <int, (Duration, Offset?)>{};
  Duration? _last;
  int _burst = 0;
  void clear() {
    _local.clear();
    _rows.clear();
    _last = null;
    _burst = 0;
  }

  Offset? _gestureOrigin;

  // Only synchronous dispatches from this gesture inherit its position.
  void fromGesture(Offset? position, void Function() send) {
    final previous = _gestureOrigin;
    _gestureOrigin = position;
    try {
      send();
    } finally {
      _gestureOrigin = previous;
    }
  }

  void dispatch(int id, {Offset? origin}) {
    if (_local.length >= 32) _local.remove(_local.keys.first);
    _local[id] = (_now(), origin ?? _gestureOrigin);
  }

  void arrive(int row, {required bool outgoing, int? sendingId}) {
    final now = _now();
    final sent = _local.remove(sendingId);
    if (outgoing &&
        (sent == null || now - sent.$1 > const Duration(seconds: 2))) {
      return;
    }
    if (_last == null || now - _last! > const Duration(milliseconds: 120)) {
      _burst = 0;
    }
    _last = now;
    if (++_burst > 3 || _rows.containsKey(row)) return;
    if (_rows.length >= 8) _rows.remove(_rows.keys.first);
    _rows[row] = (now, sent?.$2);
  }

  ({Offset? origin})? take(int row) {
    final cue = _rows.remove(row);
    if (cue == null || _now() - cue.$1 > const Duration(milliseconds: 240)) {
      return null;
    }
    return (origin: cue.$2);
  }
}
