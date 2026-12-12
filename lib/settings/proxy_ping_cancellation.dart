import 'dart:async';

class ProxyPingCancelled implements Exception {
  const ProxyPingCancelled();
}

/// A dialog owns its probe; dismissal must not leave a hidden carrier running.
class ProxyPingCancellation {
  final _cancelled = Completer<void>();
  bool get isCancelled => _cancelled.isCompleted;
  void cancel() {
    if (!isCancelled) _cancelled.complete();
  }

  Future<T> race<T>(Future<T> operation) => Future.any([
    operation,
    _cancelled.future.then<T>((_) => throw const ProxyPingCancelled()),
  ]);
}
