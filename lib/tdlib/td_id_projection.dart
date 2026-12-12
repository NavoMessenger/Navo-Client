/// Full items are cached independently from an authoritative ID-only update.
/// Metadata responses may fill holes, but never restore removed IDs or old order.
class TdIdProjection<T> {
  final _known = <int, T>{};
  List<int>? _order;
  int revision = 0;
  bool get hasOrder => _order != null;
  List<T> get items => [
    for (final id in _order ?? const <int>[])
      if (_known[id] case final T value) value,
  ];
  Set<int> get missingIds => {
    for (final id in _order ?? const <int>[])
      if (!_known.containsKey(id)) id,
  };
  void seed(Iterable<T> items, int Function(T) idOf, {bool replace = false}) {
    for (final item in items) {
      if (replace) {
        _known[idOf(item)] = item;
      } else {
        _known.putIfAbsent(idOf(item), () => item);
      }
    }
  }

  void setOrder(Iterable<int> ids) {
    _order = ids.toSet().toList();
    revision++;
  }

  void clear() {
    _known.clear();
    _order = null;
    revision++;
  }
}
