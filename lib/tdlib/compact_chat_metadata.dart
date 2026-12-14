import 'dart:collection';

/// Chat types and positions stay live even after the full entity expires.
/// Pack these small records before the receive isolate sends the batch. Only
/// exact, ordered schemas are eligible. No user data enters a shared table.
void compactChatMetadata(Map<String, dynamic> event) {
  final Map<String, dynamic> chat;
  switch (event['@type']) {
    case 'updateChat':
    case 'updateNewChat':
      final nested = event['chat'];
      if (nested is! Map<String, dynamic>) return;
      chat = nested;
    case 'chat':
    case 'updateChatLastMessage':
    case 'updateChatDraftMessage':
      chat = event;
    case 'updateChatPosition':
      if (event.containsKey('position')) {
        event['position'] = _packPosition(event['position']);
      }
      return;
    default:
      return;
  }
  if (chat.containsKey('type')) chat['type'] = _pack(chat['type']);
  final positions = chat['positions'];
  if (positions is List) {
    for (var i = 0; i < positions.length; i++) {
      positions[i] = _packPosition(positions[i]);
    }
  }
}

dynamic _packPosition(dynamic position) {
  if (position is Map<String, dynamic> && position.containsKey('list')) {
    position['list'] = _pack(position['list']);
  }
  return _pack(position);
}

const _schemas = <String, List<String>>{
  'chatTypePrivate': ['@type', 'user_id'],
  'chatTypeBasicGroup': ['@type', 'basic_group_id'],
  'chatTypeSupergroup': ['@type', 'supergroup_id', 'is_channel'],
  'chatTypeSecret': ['@type', 'secret_chat_id', 'user_id'],
  'chatListMain': ['@type'],
  'chatListArchive': ['@type'],
  'chatListFolder': ['@type', 'chat_folder_id'],
  'chatPosition': ['@type', 'list', 'order', 'is_pinned'],
};

final _typeNames = _schemas.keys.toSet();

dynamic _pack(dynamic object) {
  if (object is! Map<String, dynamic>) return object;
  final type = _typeNames.lookup(object['@type']);
  final names = _schemas[type];
  if (names == null || names.length != object.length) return object;
  var index = 0;
  for (final key in object.keys) {
    if (names[index++] != key) return object;
  }
  final values = object.values.toList(growable: false);
  values[0] = type;
  return _MetadataMap(names, values);
}

/// A private value array per object, with shared immutable field names. Switch
/// to an ordinary insertion-ordered map if a caller adds or removes a field.
final class _MetadataMap extends MapBase<String, dynamic> {
  _MetadataMap(this._names, this._values);
  final List<String> _names;
  List<dynamic>? _values;
  Map<String, dynamic>? _expanded;

  @override
  int get length => _expanded?.length ?? _names.length;

  @override
  bool containsKey(Object? key) =>
      _expanded?.containsKey(key) ?? _names.contains(key);

  @override
  dynamic operator [](Object? key) {
    final values = _values;
    if (values == null) return _expanded![key];
    if (key is! String) return null;
    final index = _names.indexOf(key);
    return index < 0 ? null : values[index];
  }

  @override
  Iterable<String> get keys sync* {
    final expanded = _expanded;
    if (expanded != null) {
      yield* expanded.keys;
      return;
    }
    for (final name in _names) {
      yield name;
      if (_expanded != null) throw ConcurrentModificationError(this);
    }
  }

  Map<String, dynamic> _expand() {
    final values = _values;
    if (values == null) return _expanded!;
    _expanded = Map<String, dynamic>.fromIterables(_names, values);
    _values = null;
    return _expanded!;
  }

  @override
  void operator []=(String key, dynamic value) {
    final values = _values;
    if (values != null) {
      final index = _names.indexOf(key);
      if (index >= 0) {
        values[index] = value;
        return;
      }
    }
    _expand()[key] = value;
  }

  @override
  dynamic remove(Object? key) =>
      containsKey(key) ? _expand().remove(key) : null;

  @override
  void clear() {
    _expanded ??= <String, dynamic>{};
    _expanded!.clear();
    _values = null;
  }
}
