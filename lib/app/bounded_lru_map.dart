import 'dart:collection';

/// A small insertion-ordered LRU map for process-lifetime caches.
///
/// Reading through [operator []] promotes an entry. The optional eviction
/// callback makes ownership explicit for caches that hold disposable native
/// resources. This class deliberately has no timers or background work.
class BoundedLruMap<K, V extends Object> {
  BoundedLruMap({required int maximumSize, this.onEvicted})
    : assert(maximumSize > 0),
      _maximumSize = maximumSize;

  final LinkedHashMap<K, V> _entries = LinkedHashMap<K, V>();
  final void Function(K key, V value)? onEvicted;
  int _maximumSize;

  int get length => _entries.length;
  bool get isEmpty => _entries.isEmpty;
  int get maximumSize => _maximumSize;

  Iterable<K> get keys => List<K>.unmodifiable(_entries.keys);

  V? operator [](K key) {
    final value = _entries.remove(key);
    if (value != null) _entries[key] = value;
    return value;
  }

  bool containsKey(K key) => _entries.containsKey(key);

  void operator []=(K key, V value) {
    final previous = _entries.remove(key);
    if (previous != null && !identical(previous, value)) {
      onEvicted?.call(key, previous);
    }
    _entries[key] = value;
    _trimTo(_maximumSize);
  }

  /// Promotes [key] without exposing its value.
  bool touch(K key) {
    final value = _entries.remove(key);
    if (value == null) return false;
    _entries[key] = value;
    return true;
  }

  V? remove(K key) {
    final value = _entries.remove(key);
    if (value != null) onEvicted?.call(key, value);
    return value;
  }

  void removeWhere(bool Function(K key, V value) test) {
    final keysToRemove = <K>[
      for (final entry in _entries.entries)
        if (test(entry.key, entry.value)) entry.key,
    ];
    for (final key in keysToRemove) {
      remove(key);
    }
  }

  /// Shrinks the cache immediately. Increasing the target only changes the
  /// future capacity and never creates entries.
  void resize(int maximumSize) {
    if (maximumSize <= 0) {
      throw ArgumentError.value(maximumSize, 'maximumSize', 'must be positive');
    }
    _maximumSize = maximumSize;
    _trimTo(maximumSize);
  }

  /// Evicts least-recently-used entries until at most [targetSize] remain.
  void trimTo(int targetSize) {
    _trimTo(targetSize.clamp(0, _maximumSize));
  }

  void clear() {
    if (onEvicted == null) {
      _entries.clear();
      return;
    }
    final entries = List<MapEntry<K, V>>.of(_entries.entries);
    _entries.clear();
    for (final entry in entries) {
      onEvicted!.call(entry.key, entry.value);
    }
  }

  void _trimTo(int targetSize) {
    while (_entries.length > targetSize) {
      final key = _entries.keys.first;
      final value = _entries.remove(key);
      if (value != null) onEvicted?.call(key, value);
    }
  }
}
