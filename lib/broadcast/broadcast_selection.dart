import 'package:flutter/foundation.dart';
import 'broadcast_models.dart';

/// Presentation-only selections. Unresolved group metadata/topic choices never
/// become persisted destinations until the picker is explicitly confirmed.
class BroadcastSelection extends ChangeNotifier {
  BroadcastSelection(Iterable<BroadcastTarget> initial) {
    for (final target in initial) {
      _selected[target.chatId] = target;
    }
  }
  final _selected = <int, BroadcastTarget>{};
  final _forums = <int, bool>{};
  final _metadataErrors = <int>{};
  List<BroadcastTarget> get targets => List.unmodifiable(_selected.values);
  int get count => _selected.length;
  bool contains(int id) => _selected.containsKey(id);
  BroadcastTarget? target(int id) => _selected[id];
  bool needsTopic(int id) =>
      _selected.containsKey(id) &&
      _forums[id] == true &&
      _selected[id]!.topicId == 0;
  bool unresolved(int id) =>
      _selected.containsKey(id) &&
      (_metadataErrors.contains(id) || !_forums.containsKey(id));
  List<BroadcastTarget> get pending => targets
      .where((t) => needsTopic(t.chatId) || unresolved(t.chatId))
      .toList();
  bool get canConfirm => pending.isEmpty;
  void metadataBatch(Iterable<Map<String, dynamic>> rows) {
    var changed = false;
    for (final row in rows) {
      final id = row['id'] as int,
          forum = row['broadcast_is_forum'] == true,
          failed = row['broadcast_metadata_error'] == true;
      if (_forums[id] != forum || _metadataErrors.contains(id) != failed) {
        changed = true;
      }
      if (failed) {
        _metadataErrors.add(id);
      } else {
        _metadataErrors.remove(id);
        _forums[id] = forum;
      }
    }
    if (changed) notifyListeners();
  }

  void metadata(int id, {required bool forum, bool failed = false}) {
    if (_forums[id] == forum && _metadataErrors.contains(id) == failed) return;
    if (failed) {
      _metadataErrors.add(id);
    } else {
      _metadataErrors.remove(id);
      _forums[id] = forum;
    }
    notifyListeners();
  }

  void setTopic(int id, int topicId, String title) {
    final old = _selected[id];
    if (old == null) return;
    _selected[id] = BroadcastTarget(
      chatId: id,
      title: old.title,
      name: old.name,
      topicId: topicId,
      topicTitle: title,
    );
    _forums[id] = true;
    _metadataErrors.remove(id);
    notifyListeners();
  }

  void toggle(BroadcastTarget target) {
    if (_selected.remove(target.chatId) == null) {
      _selected[target.chatId] = target;
    }
    notifyListeners();
  }

  void selectAll(Iterable<BroadcastTarget> scope) {
    for (final t in scope) {
      _selected.putIfAbsent(t.chatId, () => t);
    }
    notifyListeners();
  }

  void invert(Iterable<BroadcastTarget> scope) {
    for (final t in scope) {
      if (_selected.remove(t.chatId) == null) _selected[t.chatId] = t;
    }
    notifyListeners();
  }

  void clearScope(Iterable<BroadcastTarget> scope) {
    for (final t in scope) {
      _selected.remove(t.chatId);
    }
    notifyListeners();
  }

  void clear() {
    _selected.clear();
    notifyListeners();
  }
}
