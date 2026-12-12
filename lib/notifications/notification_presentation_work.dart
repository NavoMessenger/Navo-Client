import 'dart:async';

/// Serializes OS presentation for one TDLib notification. TDLib remains free
/// to publish newer content while lookups or a native show are in flight.
class NotificationPresentationWork<K extends Object> {
  final _pending = <K, Future<void>>{};

  bool isPending(K key) => _pending.containsKey(key);

  Future<void> run<T extends Object>(
    K key, {
    required T? Function() latest,
    required Future<void> Function(T) present,
  }) => _pending.putIfAbsent(key, () {
    return Future<void>.microtask(() async {
      T? last;
      while (true) {
        final value = latest();
        if (value == null || identical(last, value)) return;
        last = value;
        await present(value);
      }
    }).whenComplete(() {
      _pending.remove(key);
    });
  });
}
