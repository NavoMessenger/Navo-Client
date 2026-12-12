import 'dart:async';

/// Routes updates once at the producer instead of running a predicate in every
/// consumer. Wildcard listeners remain supported. All matching listeners keep
/// their subscription order, including interleaved typed/wildcard listeners.
class TypedUpdateDispatcher<T> {
  TypedUpdateDispatcher(this.typeOf);
  final String Function(T event) typeOf;
  final _wildcards = <_UpdateListener<T>>{};
  final _listeners = <_UpdateListener<T>>{};
  final _topics = <String, Set<_UpdateListener<T>>>{};
  var _nextId = 0;
  var _events = 0;
  var _deliveries = 0;
  bool _closed = false;

  bool get isClosed => _closed;
  Map<String, int> get debugSnapshot => {
    'listeners': _listeners.length,
    'wildcards': _wildcards.length,
    'topics': _topics.length,
    'events': _events,
    'deliveries': _deliveries,
  };

  Stream<T> get stream => watch();

  Stream<T> watch({Set<String>? types}) {
    // Capture configuration now: mutating a caller's Set cannot change an
    // existing subscription or prevent its topic registrations being removed.
    final selected = types == null ? null : Set<String>.unmodifiable(types);
    return Stream<T>.multi((controller) {
      if (_closed) {
        controller.close();
        return;
      }
      final listener = _UpdateListener(++_nextId, controller);
      _listeners.add(listener);
      if (selected == null) {
        _wildcards.add(listener);
      } else {
        for (final type in selected) {
          _topics.putIfAbsent(type, () => {}).add(listener);
        }
      }
      controller.onCancel = () {
        listener.active = false;
        _listeners.remove(listener);
        _wildcards.remove(listener);
        for (final type in selected ?? const <String>{}) {
          final topic = _topics[type];
          topic?.remove(listener);
          if (topic?.isEmpty ?? false) _topics.remove(type);
        }
      };
    }, isBroadcast: true);
  }

  void add(T event) {
    if (_closed) throw StateError('Update dispatcher is closed');
    _events++;
    // Linked sets are already in registration order. Merge snapshots linearly
    // without sorting or scanning listeners of unrelated topics.
    final wildcard = _wildcards.toList(growable: false);
    final typed = _topics[typeOf(event)]?.toList(growable: false) ?? [];
    var i = 0, j = 0;
    while (i < wildcard.length || j < typed.length) {
      final listener =
          j == typed.length ||
              (i < wildcard.length && wildcard[i].id < typed[j].id)
          ? wildcard[i++]
          : typed[j++];
      // An earlier callback may cancel another matching subscription.
      if (!listener.active) continue;
      _deliveries++;
      listener.controller.addSync(event);
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    for (final listener in _listeners.toList(growable: false)) {
      listener.controller.closeSync();
    }
    _wildcards.clear();
    _topics.clear();
    _listeners.clear();
  }
}

class _UpdateListener<T> {
  _UpdateListener(this.id, this.controller);
  final int id;
  final MultiStreamController<T> controller;
  bool active = true;
}
