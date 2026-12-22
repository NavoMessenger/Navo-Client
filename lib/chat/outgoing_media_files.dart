import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

import '../tdlib/json_helpers.dart';
import '../tdlib/td_client.dart';

/// Explicit ownership: external originals are never registered or deleted.
/// Submitted inputs survive restart until TDLib confirms upload or deletion.
abstract final class OutgoingMediaFiles {
  static final _owned = <String>{};
  static final _submitted = <String>{};
  static final _messages = <String, Set<String>>{};
  // A story's temporary ID is local to its posting identity and account.
  // A lost postStory response may leave only the exact input path to match.
  static final _stories = <String, ({int slot, int poster, int? id})>{};
  static Future<void>? _initializing;
  // This application-wide listener deliberately survives individual routes.
  // ignore: cancel_subscriptions
  static StreamSubscription<TdScopedUpdate>? _subscription;
  static Future<void> _writes = Future.value();
  static bool _saveScheduled = false;
  static final _released = <String>{};
  static final _pendingDelete = <String>{};
  static bool _loaded = false;
  static final _startedAt = DateTime.now();
  static Directory? _root;

  static Future<Directory> root() async {
    final cached = _root;
    // An OS cache cleanup or storage reset invalidates a cached Directory
    // handle. Re-resolve its owner instead of assuming initialization is proof
    // that the directory will exist for the entire engine lifetime.
    if (cached != null && await cached.exists()) return cached;
    Directory base;
    try {
      base = await getApplicationSupportDirectory();
    } catch (_) {
      base = await getTemporaryDirectory();
    }
    return _root = await Directory(
      '${base.path}/navo-outgoing',
    ).create(recursive: true);
  }

  static bool owns(String path) => _owned.contains(path);

  static Future<void> initialize({TdClient? client}) =>
      _initializing ??= _initialize(client ?? TdClient.shared);
  static Future<void> _initialize(TdClient client) async {
    // Don't lose a resumed upload's completion while reading the journal.
    _listen(client);
    _subscription!.pause();
    var safeToClean = true;
    final abandoned = <String>{};
    final active = Set<String>.of(_owned);
    try {
      final directory = await root();
      final recoveryMarker = File('${directory.path}/ownership.recovery');
      final previousDamage = await recoveryMarker.exists();
      Map? data;
      for (final suffix in ['', '.bak']) {
        final file = File('${directory.path}/ownership.json$suffix');
        if (!await file.exists()) continue;
        try {
          data = jsonDecode(await file.readAsString()) as Map;
          safeToClean = true;
          break;
        } catch (_) {
          safeToClean = false;
        }
      }
      if (data != null) {
        for (final path in (data['submitted'] as List? ?? const [])) {
          if (path is String && !_released.contains(path)) {
            _owned.add(path);
            _submitted.add(path);
          }
        }
        _pendingDelete.addAll(
          (data['delete'] as List? ?? const []).whereType<String>(),
        );
        abandoned.addAll(
          (data['staged'] as List? ?? const []).whereType<String>().where(
            (path) => !active.contains(path) && !_submitted.contains(path),
          ),
        );
        final stories = data['stories'];
        if (stories is Map) {
          for (final entry in stories.entries) {
            final path = entry.key;
            if (path is! String || !_submitted.contains(path)) continue;
            if (entry.value case {
              'slot': final int slot,
              'poster': final int poster,
              'id': final int? id,
            }) {
              _stories[path] = (slot: slot, poster: poster, id: id);
            }
          }
        }
        final messages = data['messages'];
        if (messages is Map) {
          for (final entry in messages.entries) {
            _messages[entry.key as String] = (entry.value as List)
                .whereType<String>()
                .toSet();
          }
        }
      }
      if (!safeToClean) {
        await recoveryMarker.writeAsString('Unresolved manifest');
      }
      safeToClean = safeToClean && !previousDamage;
    } catch (_) {
      safeToClean = false;
    }
    _loaded = true;
    _released.clear();
    _subscription!.resume();
    for (final path in {..._pendingDelete, ...abandoned}) {
      _owned.add(path);
      unawaited(release(path));
    }
    if (safeToClean) unawaited(_cleanOrphans());
  }

  static Future<void> _cleanOrphans() async {
    try {
      final directory = await root();
      await for (final entity in directory.list(
        recursive: true,
        followLinks: false,
      )) {
        if (entity is! File ||
            entity.path == '${directory.path}/ownership.json' ||
            entity.path == '${directory.path}/ownership.json.tmp' ||
            entity.path == '${directory.path}/ownership.json.bak' ||
            entity.path == '${directory.path}/ownership.recovery' ||
            owns(entity.path)) {
          continue;
        }
        if ((await entity.stat()).modified.isBefore(_startedAt)) {
          await entity.delete();
        }
      }
    } catch (_) {
      /* Orphan cleanup never touches files outside our own root. */
    }
  }

  static void register(String path) {
    _released.remove(path);
    _owned.add(path);
    unawaited(initialize());
    _save();
  }

  static void _listen(TdClient client) {
    _subscription ??= client.subscribeAll().listen((event) {
      if (_owned.isEmpty) return;
      final data = event.update;
      if (_stories.isNotEmpty && data.type?.startsWith('updateStory') == true) {
        _storyUpdated(event);
      }
      final message = data['message'];
      if (message is Map) {
        final paths = <String>{};
        _collect(message, paths);
        if (_stories.isNotEmpty) paths.removeWhere(_stories.containsKey);
        final chat = message['chat_id'], id = message['id'];
        if (paths.isNotEmpty && chat != null && id != null) {
          _messages['${event.slot}:$chat:$id'] = paths;
          final old = data['old_message_id'];
          if (old != null) _messages.remove('${event.slot}:$chat:$old');
          _save();
        }
      }
      if (data['@type'] == 'updateDeleteMessages' &&
          data['is_permanent'] == true) {
        for (final id in data['message_ids'] as List? ?? const []) {
          final paths = _messages.remove(
            '${event.slot}:${data['chat_id']}:$id',
          );
          if (paths != null) {
            for (final path in paths) {
              unawaited(release(path));
            }
          }
        }
      }
      if (data['@type'] == 'updateFile' || message is Map) {
        _uploaded(data, event.slot);
      }
    });
  }

  static void _collect(Object? value, Set<String> paths) {
    if (value is Map) {
      final local = value['local'];
      if (value['@type'] == 'file' &&
          local is Map &&
          local['path'] is String &&
          owns(local['path'] as String)) {
        paths.add(local['path'] as String);
      }
      for (final child in value.values) {
        if (child is Map || child is List) _collect(child, paths);
      }
    } else if (value is List) {
      for (final child in value) {
        _collect(child, paths);
      }
    }
  }

  static void _uploaded(Object? value, int slot) {
    if (value is Map) {
      final local = value['local'], remote = value['remote'];
      if (value['@type'] == 'file' &&
          local is Map &&
          remote is Map &&
          remote['is_uploading_completed'] == true) {
        final path = local['path'];
        if (path is String &&
            _submitted.contains(path) &&
            (_stories[path]?.slot ?? slot) == slot) {
          unawaited(release(path));
        }
      }
      for (final child in value.values) {
        if (child is Map || child is List) _uploaded(child, slot);
      }
    } else if (value is List) {
      for (final child in value) {
        _uploaded(child, slot);
      }
    }
  }

  static Future<void> handOffStory(
    String path, {
    required int slot,
    required int poster,
  }) async {
    await initialize();
    if (!owns(path) || _submitted.contains(path)) {
      throw StateError('Missing staged story input');
    }
    _stories[path] = (slot: slot, poster: poster, id: null);
    await handOff([path]);
  }

  static Future<void> bindStory(String path, int id) async {
    final story = _stories[path];
    // An upload can complete before postStory returns.
    if (story == null || story.id == id) return;
    _stories[path] = (slot: story.slot, poster: story.poster, id: id);
    // handOffStory already durably recorded ownership before postStory.
    // After acceptance, a failed ID update must not turn a server receipt
    // into a retryable post. The in-memory binding still receives updates.
    await flush();
  }

  static void _storyUpdated(TdScopedUpdate event) {
    final data = event.update;
    final story = data.obj('story');
    final poster = data.type == 'updateStoryDeleted'
        ? data.int64('story_poster_chat_id')
        : story?.int64('poster_chat_id');
    final id = switch (data.type) {
      'updateStoryPostSucceeded' => data.int64('old_story_id'),
      'updateStoryPostFailed' => story?.int64('id'),
      'updateStoryDeleted' => data.int64('story_id'),
      'updateStory' when story?['is_being_posted'] == true => story?.int64(
        'id',
      ),
      _ => null,
    };
    if (poster == null || id == null) return;
    Set<String>? paths;
    for (final entry in _stories.entries.toList()) {
      final owner = entry.value;
      if (owner.slot != event.slot || owner.poster != poster) continue;
      if (owner.id == null) {
        // After a lost reply, only a matching file in this story can identify it.
        if (paths == null) {
          paths = <String>{};
          _collect(story?.obj('content'), paths);
        }
        if (!paths.contains(entry.key)) continue;
        if (data.type == 'updateStory') {
          _stories[entry.key] = (slot: owner.slot, poster: poster, id: id);
          _save();
          continue;
        }
      } else if (owner.id != id || data.type == 'updateStory') {
        continue;
      }
      unawaited(release(entry.key));
    }
  }

  static Future<void> handOff(Iterable<String> paths) async {
    final owned = paths.where(owns).toList();
    if (owned.isEmpty) return;
    await initialize();
    _submitted.addAll(owned);
    await flush(requireDurable: true);
  }

  static Future<String> copy(String source, {String? extension}) async {
    final dir = await (await root()).createTemp('input-');
    final name = source.split(RegExp(r'[/\\]')).last;
    final safeName = name.isEmpty ? 'attachment' : name;
    final dot = safeName.lastIndexOf('.');
    final outputName = extension == null
        ? safeName
        : '${dot > 0 ? safeName.substring(0, dot) : safeName}.$extension';
    final target = '${dir.path}/$outputName';
    try {
      await File(source).copy(target);
      register(target);
      return target;
    } catch (_) {
      await dir.delete(recursive: true);
      rethrow;
    }
  }

  static Future<void> release(String path) async {
    if (!_owned.remove(path)) return;
    if (!_loaded) _released.add(path);
    _submitted.remove(path);
    _stories.remove(path);
    for (final paths in _messages.values) {
      paths.remove(path);
    }
    _messages.removeWhere((_, paths) => paths.isEmpty);
    _save();
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
      final parent = file.parent;
      if (await parent.exists() && await parent.list().isEmpty) {
        await parent.delete();
      }
    } catch (_) {
      _pendingDelete.add(path);
      _save();
      return;
    }
    _pendingDelete.remove(path);
    _save();
  }

  static void _save() {
    if (_saveScheduled) return;
    _saveScheduled = true;
    scheduleMicrotask(() {
      _saveScheduled = false;
      unawaited(flush());
    });
  }

  static Future<void> flush({bool requireDurable = false}) async {
    if (!_loaded) await initialize();
    final contents = jsonEncode({
      'submitted': _submitted.toList(),
      'staged': _owned.difference(_submitted).toList(),
      'delete': _pendingDelete.toList(),
      'messages': {for (final e in _messages.entries) e.key: e.value.toList()},
      'stories': {
        for (final e in _stories.entries)
          e.key: {
            'slot': e.value.slot,
            'poster': e.value.poster,
            'id': e.value.id,
          },
      },
    });
    final operation = _writes.then((_) async {
      final directory = await root();
      final temp = File('${directory.path}/ownership.json.tmp');
      await temp.writeAsString(contents, flush: true);
      final destination = File('${directory.path}/ownership.json');
      if (Platform.isWindows && await destination.exists()) {
        final backup = File('${destination.path}.bak');
        if (await backup.exists()) await backup.delete();
        await destination.rename(backup.path);
      }
      await temp.rename(destination.path);
    });
    _writes = operation.catchError((Object _) {});
    // Submission must fail visibly if its owned inputs cannot be journaled.
    return requireDurable ? operation : _writes;
  }
}
