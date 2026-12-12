import 'dart:math' as math;

/// Optimistic read layers are independent of transport acknowledgements.
/// Keep successful layers until every overlapping request settles, so a late
/// failure cannot undo a newer read or strand an earlier failed decrement.
class ReadReceiptJournal {
  final _base = <String, Object?>{};
  final _layers = <String, List<_ReadChange>>{};
  final _pending = <int>{};
  var _nextId = 0;

  bool get hasPending => _pending.isNotEmpty;

  int begin() {
    final id = ++_nextId;
    _pending.add(id);
    return id;
  }

  void record(int id, Map<String, Object?> before, Map<String, Object?> after) {
    for (final field in before.keys) {
      final from = before[field];
      final to = after[field];
      if (from == to) continue;
      _base.putIfAbsent(field, () => from);
      final delta =
          (field == 'unread_mention_count' || field == 'unread_reaction_count')
          ? (to as int) - (from as int)
          : null;
      _layers.putIfAbsent(field, () => []).add(_ReadChange(id, to, delta));
    }
  }

  /// A newer authoritative update supersedes all optimistic layers for that
  /// field. Other fields/requests retain their own rollback ownership.
  void supersede(String field, Object? value) {
    if (!_base.containsKey(field)) return;
    _base[field] = value;
    _layers.remove(field);
  }

  Map<String, Object?> complete(int id, {required bool succeeded}) {
    _pending.remove(id);
    if (!succeeded) {
      for (final layers in _layers.values) {
        layers.removeWhere((layer) => layer.id == id);
      }
    }
    return {
      for (final entry in _base.entries)
        entry.key: _project(entry.key, entry.value),
    };
  }

  Object? _project(String field, Object? base) {
    var value = base;
    for (final layer in _layers[field] ?? const <_ReadChange>[]) {
      if (layer.delta != null) {
        value = math.max(0, (value as int) + layer.delta!);
      } else if (field == 'last_read_inbox_message_id') {
        value = math.max(value as int, layer.value as int);
      } else if (field == 'unread_count') {
        // Reading through a newer message also reads the preceding history.
        value = math.min(value as int, layer.value as int);
      } else {
        value = layer.value;
      }
    }
    return value;
  }
}

class _ReadChange {
  const _ReadChange(this.id, this.value, this.delta);
  final int id;
  final Object? value;
  final int? delta;
}
