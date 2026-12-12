import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../tdlib/json_helpers.dart';

typedef RecentSearchQuery =
    Future<Map<String, dynamic>> Function(Map<String, dynamic> request);

class _RecentQueue {
  Future<void> tail = Future.value();
  int revision = 0;
}

/// Durable IDs, independent of whether a chat can currently be rendered.
/// Keep the v1 key: replacing the application must not require a migration.
class RecentSearchStore {
  RecentSearchStore({
    required this.accountSlot,
    required this.query,
    required this.isValid,
  });
  final int accountSlot;
  final RecentSearchQuery query;
  final bool Function() isValid;
  static const limit = 30;
  static const prefsPrefix = 'navo.search.recentChats.v1.s';
  static final _queues = <int, _RecentQueue>{};
  _RecentQueue get _queue => _queues.putIfAbsent(accountSlot, _RecentQueue.new);
  String get _key => '$prefsPrefix$accountSlot';
  int get revision => _queue.revision;

  void _check() {
    if (!isValid()) throw StateError('Recent-search account was replaced');
  }

  Future<T> _enqueue<T>(Future<T> Function() action) {
    final queue = _queue;
    final result = queue.tail.then((_) {
      _check();
      return action();
    });
    queue.tail = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  static List<int> _normalize(Iterable<Object?> values) {
    final seen = <int>{};
    for (final value in values) {
      final id = value is int
          ? value
          : value is String
          ? int.tryParse(value)
          : null;
      if (id != null && id != 0) seen.add(id);
      if (seen.length == limit) break;
    }
    return seen.toList(growable: false);
  }

  Future<List<int>> _read() async {
    final prefs = await SharedPreferences.getInstance();
    _check();
    final raw = prefs.getString(_key);
    if (raw == null || raw.isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      return decoded is List ? _normalize(decoded) : [];
    } on FormatException {
      return [];
    }
  }

  Future<void> _write(List<int> ids) async {
    final prefs = await SharedPreferences.getInstance();
    _check();
    if (!await prefs.setString(_key, jsonEncode(ids))) {
      throw StateError('Recent-search persistence failed');
    }
  }

  Future<void> _command(Map<String, dynamic> request) async {
    _check();
    final result = await query(request);
    _check();
    if (result.type != 'ok') throw StateError('Recent-search command failed');
  }

  Future<List<int>> load() {
    final version = revision;
    return _enqueue(() async {
      final local = await _read();
      List<int> remote = [];
      var loaded = false;
      try {
        final result = await query({
          '@type': 'searchRecentlyFoundChats',
          'query': '',
          'type_filter': null,
          'limit': limit,
        });
        _check();
        if (result.type == 'chats' && result['chat_ids'] is List) {
          remote = _normalize(result['chat_ids'] as List);
          loaded = true;
        }
      } catch (_) {
        _check();
      }
      final ids = _normalize([...remote, ...local]);
      // Enrichment and empty/error responses never replace a complete backup.
      if (ids.isNotEmpty) await _write(ids);
      if (loaded && remote.isEmpty && local.isNotEmpty) {
        // Enqueue behind already-requested operations, and cancel if any newer
        // mutation exists. An old restore must never resurrect a cleared item.
        final restore = _enqueue(() async {
          for (final id in local.reversed) {
            if (version != revision) return;
            try {
              await _command({'@type': 'addRecentlyFoundChat', 'chat_id': id});
            } catch (_) {
              _check();
            }
          }
        });
        // Persistence is complete; restoration must not hold up the UI.
        restore.ignore();
      }
      return ids;
    });
  }

  Future<List<int>> add(int chatId) {
    _queue.revision++;
    return _enqueue(() async {
      if (chatId == 0) throw ArgumentError.value(chatId);
      final ids = _normalize([chatId, ...await _read()]);
      await _write(ids);
      try {
        await _command({'@type': 'addRecentlyFoundChat', 'chat_id': chatId});
      } catch (_) {
        _check(); // A failed offline add still keeps its local backup.
      }
      return ids;
    });
  }

  Future<List<int>> remove(int chatId) {
    _queue.revision++;
    return _enqueue(() async {
      await _command({'@type': 'removeRecentlyFoundChat', 'chat_id': chatId});
      final ids = (await _read()).where((id) => id != chatId).toList();
      await _write(ids);
      return ids;
    });
  }

  Future<List<int>> clear() {
    _queue.revision++;
    return _enqueue(() async {
      await _command({'@type': 'clearRecentlyFoundChats'});
      await _write([]);
      return <int>[];
    });
  }
}
