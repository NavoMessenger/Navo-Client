import 'dart:async';
import 'dart:collection';

/// FIFO bound shared by thumbnail probes and send preparation on all targets.
class MediaWorkPool {
  MediaWorkPool(this.limit) : assert(limit > 0);
  static final shared = MediaWorkPool(2);
  final int limit;
  int _active = 0;
  final _waiting = Queue<Completer<void>>();
  Future<T> run<T>(Future<T> Function() work) async {
    if (_active >= limit) {
      final ready = Completer<void>();
      _waiting.add(ready);
      await ready.future;
    } else {
      _active++;
    }
    try {
      return await work();
    } finally {
      if (_waiting.isNotEmpty) {
        _waiting.removeFirst().complete();
      } else {
        _active--;
      }
    }
  }
}
