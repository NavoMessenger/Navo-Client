import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart';
import 'broadcast_gateway.dart';
import 'broadcast_models.dart';

typedef BroadcastBrowse =
    Future<Map<String, dynamic>> Function(Map<String, dynamic>);

class BroadcastChatPager extends ChangeNotifier {
  BroadcastChatPager({
    required this.query,
    required this.kind,
    bool Function()? isCurrent,
  }) : isCurrent = isCurrent ?? (() => true);
  final BroadcastBrowse query;
  int _activeReads = 0;
  final _waiting = Queue<Completer<void>>();
  Future<Map<String, dynamic>> read(
    Map<String, dynamic> request, {
    BroadcastBrowse? source,
  }) async {
    if (_activeReads >= concurrency) {
      final gate = Completer<void>();
      _waiting.add(gate);
      await gate.future;
    } else {
      _activeReads++;
    }
    try {
      return await (source ?? query)(request);
    } finally {
      if (_waiting.isNotEmpty) {
        _waiting.removeFirst().complete();
      } else {
        _activeReads--;
      }
    }
  }

  final BroadcastKind kind;
  final bool Function() isCurrent;
  static const pageSize = 100, concurrency = 4;
  final _rows = <int, Map<String, dynamic>>{};
  final _groupInfo = <int, Map<String, dynamic>>{};
  final _users = <int, Map<String, dynamic>>{};
  final _projections = <int?, int>{};
  List<Map<String, dynamic>> rows = [];
  int? folder;
  bool loading = false, exhausted = false, _disposed = false;
  String failure = '';
  int _generation = 0;
  int? _me;
  bool _valid(int generation) =>
      !_disposed && generation == _generation && isCurrent();
  void _changed() {
    if (!_disposed) notifyListeners();
  }

  Future<void> load({int? folderId, bool more = false}) async {
    if (loading && folder == folderId && more) return;
    final generation = ++_generation;
    final changedFolder = folder != folderId;
    folder = folderId;
    loading = true;
    failure = '';
    exhausted = false;
    if (changedFolder) rows = [];
    final limit = more
        ? (_projections[folder] ?? 0) + pageSize
        : (_projections[folder] ?? pageSize);
    _projections[folder] = limit;
    final list = folder == null
        ? {'@type': 'chatListMain'}
        : folder == -1
        ? {'@type': 'chatListArchive'}
        : {'@type': 'chatListFolder', 'chat_folder_id': folder};
    _changed();
    try {
      _me ??= TdBroadcastGateway.number((await read({'@type': 'getMe'}))['id']);
      if (!_valid(generation)) return;
      var ids = await _ids(list, limit);
      await _hydrate(ids, generation);
      if (!_valid(generation)) return;
      _project(ids);
      _changed();
      if (ids.length < limit) {
        try {
          await read({
            '@type': 'loadChats',
            'chat_list': list,
            'limit': pageSize,
          });
        } on BroadcastError catch (e) {
          if (e.code == 404) {
            exhausted = true;
          } else {
            rethrow;
          }
        }
        if (!_valid(generation)) return;
        ids = await _ids(list, limit);
        if (ids.length >= limit) exhausted = false;
        await _hydrate(ids, generation);
        if (!_valid(generation)) return;
        _project(ids);
      }
    } catch (e) {
      if (_valid(generation)) {
        failure = e is BroadcastError ? e.reason : 'operationFailed';
      }
    } finally {
      if (_valid(generation)) {
        loading = false;
        _changed();
      }
    }
  }

  Future<List<int>> _ids(Map<String, dynamic> list, int limit) async =>
      ((await read({
                    '@type': 'getChats',
                    'chat_list': list,
                    'limit': limit,
                  }))['chat_ids']
                  as List? ??
              [])
          .map(TdBroadcastGateway.number)
          .toList();
  void _project(List<int> ids) {
    rows = [
      for (final id in ids)
        if (_rows[id]?['broadcast_eligible'] == true) _rows[id]!,
    ];
  }

  Future<void> _hydrate(List<int> ids, int generation) async {
    final missing = ids.where((id) => !_rows.containsKey(id)).toList();
    var cursor = 0;
    Future<void> worker() async {
      while (_valid(generation) && cursor < missing.length) {
        final id = missing[cursor++];
        try {
          final raw = await read({'@type': 'getChat', 'chat_id': id});
          if (!_valid(generation)) return;
          final chat = Map<String, dynamic>.from(raw),
              type = TdBroadcastGateway.object(raw['type']);
          final match = switch (kind) {
            BroadcastKind.private =>
              type['@type'] == 'chatTypePrivate' &&
                  TdBroadcastGateway.number(type['user_id']) != _me,
            BroadcastKind.group =>
              type['@type'] == 'chatTypeBasicGroup' ||
                  (type['@type'] == 'chatTypeSupergroup' &&
                      type['is_channel'] != true),
            BroadcastKind.channel =>
              type['@type'] == 'chatTypeSupergroup' &&
                  type['is_channel'] == true,
          };
          chat['broadcast_eligible'] = match;
          chat['broadcast_is_forum'] = false;
          if (match && kind == BroadcastKind.private) {
            final userId = TdBroadcastGateway.number(type['user_id']);
            final user =
                _users[userId] ??
                await read({'@type': 'getUser', 'user_id': userId});
            if (!_valid(generation)) return;
            _users[userId] = user;
            chat['broadcast_eligible'] =
                TdBroadcastGateway.object(user['type'])['@type'] ==
                'userTypeRegular';
          }
          if (match &&
              kind == BroadcastKind.group &&
              type['@type'] == 'chatTypeSupergroup') {
            final groupId = TdBroadcastGateway.number(type['supergroup_id']);
            try {
              final group =
                  _groupInfo[groupId] ??
                  await read({
                    '@type': 'getSupergroup',
                    'supergroup_id': groupId,
                  });
              if (!_valid(generation)) return;
              _groupInfo[groupId] = group;
              chat['broadcast_is_forum'] = group['is_forum'] == true;
              if (group['is_direct_messages'] == true) {
                chat['broadcast_eligible'] = false;
              }
            } catch (_) {
              chat['broadcast_metadata_error'] = true;
            }
          }
          if (_valid(generation)) _rows[id] = chat;
        } catch (_) {
          /* A removed chat cannot prevent the remaining page loading. */
        }
      }
    }

    await Future.wait(List.generate(concurrency, (_) => worker()));
  }

  // Keep a successful manual retry when later pages re-project cached rows.
  void rememberForum(int id, bool forum) {
    final row = _rows[id];
    if (row == null) return;
    row['broadcast_is_forum'] = forum;
    row.remove('broadcast_metadata_error');
  }

  void invalidate(int id) {
    _rows.remove(id);
    _groupInfo.clear();
  }

  @override
  void dispose() {
    _disposed = true;
    _generation++;
    super.dispose();
  }
}
