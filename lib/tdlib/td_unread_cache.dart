import 'json_helpers.dart';

class TdUnreadCounts {
  const TdUnreadCounts({this.chatCount = 0, this.messageCount = 0});
  final int chatCount;
  final int messageCount;

  TdUnreadCounts copyWith({int? chatCount, int? messageCount}) =>
      TdUnreadCounts(
        chatCount: chatCount ?? this.chatCount,
        messageCount: messageCount ?? this.messageCount,
      );
}

/// Authoritative TDLib totals. Never inferred from the loaded chat page.
class TdUnreadCache {
  final _counts = <(int, String), TdUnreadCounts>{};
  final _versions = <(int, String, String), int>{};
  final _generations = <int, int>{};
  final _folders = <int, Set<int>>{};
  int _revision = 0;
  int get revision => _revision;
  int generation(int client) => _generations[client] ?? 0;

  static String? listKey(Map<String, dynamic>? list) => switch (list?.type) {
    'chatListMain' => 'main',
    'chatListArchive' => 'archive',
    'chatListFolder' =>
      list?.integer('chat_folder_id') != null
          ? 'folder:${list!.integer('chat_folder_id')}'
          : null,
    _ => null,
  };

  TdUnreadCounts counts(int client, Map<String, dynamic> list) =>
      _counts[(client, listKey(list) ?? '')] ?? const TdUnreadCounts();

  bool ingest(int client, Map<String, dynamic> update, {int? checkpoint}) {
    final type = update.type;
    if (type != 'updateUnreadChatCount' && type != 'updateUnreadMessageCount') {
      return false;
    }
    final list = listKey(update.obj('chat_list'));
    if (list == null) return false;
    if (list.startsWith('folder:') &&
        _folders[client] != null &&
        !_folders[client]!.contains(int.tryParse(list.substring(7))))
      return false;
    final field = (client, list, type!);
    if (checkpoint != null && (_versions[field] ?? 0) > checkpoint)
      return false;
    // Even an unchanged live total supersedes an older in-flight snapshot.
    _versions[field] = ++_revision;
    final key = (client, list);
    final previous = _counts[key] ?? const TdUnreadCounts();
    final raw = update.integer('unread_unmuted_count') ?? 0;
    final count = raw < 0 ? 0 : raw;
    final next = type == 'updateUnreadChatCount'
        ? previous.copyWith(chatCount: count)
        : previous.copyWith(messageCount: count);
    _counts[key] = next;
    return previous.chatCount != next.chatCount ||
        previous.messageCount != next.messageCount;
  }

  bool retainFolders(int client, Set<int> ids) {
    var changed = false;
    final previous = _folders[client];
    final definitionsChanged =
        previous == null ||
        previous.length != ids.length ||
        !previous.containsAll(ids);
    _folders[client] = Set.of(ids);
    bool obsolete(String key) =>
        key.startsWith('folder:') &&
        !ids.contains(int.tryParse(key.substring(7)));
    _counts.removeWhere((key, _) {
      final remove = key.$1 == client && obsolete(key.$2);
      changed |= remove;
      return remove;
    });
    _versions.removeWhere((key, _) => key.$1 == client && obsolete(key.$2));
    // Invalidate snapshots which may still contain a deleted folder.
    if (definitionsChanged) _generations[client] = generation(client) + 1;
    return changed;
  }

  void removeClient(int client) {
    _folders.remove(client);
    _counts.removeWhere((key, _) => key.$1 == client);
    _versions.removeWhere((key, _) => key.$1 == client);
    _generations[client] = generation(client) + 1;
  }
}
