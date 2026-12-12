import 'dart:async';
import 'dart:collection';

/// Bounded, deduplicated metadata work. Failures are retried on a later visit,
/// never in a timer loop. Callers must validate account/record identity on apply.
class DownloadNameRecoveryQueue<K> {
  DownloadNameRecoveryQueue({this.retryDelay = const Duration(seconds: 30)});
  final Duration retryDelay;
  final _pending = Queue<(K, Future<void> Function())>();
  final _scheduled = <K, Completer<void>>{};
  final _retryAfter = <K, DateTime>{};
  var _running = 0;

  Future<void> schedule(K key, Future<void> Function() task) {
    if (_scheduled[key] case final pending?) return pending.future;
    if (_retryAfter[key]?.isAfter(DateTime.now()) ?? false) {
      return Future.value();
    }
    final completion = Completer<void>();
    _scheduled[key] = completion;
    _pending.add((key, task));
    _drain();
    return completion.future;
  }

  void _drain() {
    while (_running < 2 && _pending.isNotEmpty) {
      final (key, task) = _pending.removeFirst();
      _running++;
      unawaited(
        Future<void>.sync(task)
            .catchError((Object _) {
              // Includes timeouts and offline TDLib errors. A later user visit retries.
            })
            .whenComplete(() {
              _scheduled.remove(key)?.complete();
              _retryAfter[key] = DateTime.now().add(retryDelay);
              _running--;
              _drain();
            }),
      );
    }
  }
}
